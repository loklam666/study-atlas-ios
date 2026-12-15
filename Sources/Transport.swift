import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Product: Codable, Sendable {
    var name = "选校手册"
    var short = "选校"
    var english = "STUDY ATLAS"
    var api = ""
    var teacher = ""
    var student = ""
    var configFile = ""
    var paths = Fields()
    var links = Fields()
    var schoolNames = Fields()
    var homeUniversity = ""
    var catalogDate = ""
    var season = "2027"
    var notice = ""
    var noticePrefix = ""
    static let current: Product = {
        guard let url = Bundle.main.url(forResource:"config",withExtension:"json"),
              let bytes = try? Data(contentsOf:url), let p = try? JSONDecoder().decode(Product.self,from:bytes)
        else { return Product() }
        return p
    }()
    func portal(_ role:Role) -> String { role == .teacher ? teacher : student }
    func https(_ raw:String) throws -> URL {
        guard let url = raw.safeLink, url.scheme == "https", url.port == nil, url.fragment == nil,
              url.query == nil, url.path.isEmpty || url.path == "/" else { throw Issue.configuration }
        return url
    }
    func endpoint(_ name:String, _ query:Fields = [:]) throws -> URL {
        let root = try https(api)
        let path = paths.val(name)
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains(".."),
              path.range(of:"^[a-zA-Z0-9_/-]+$",options:.regularExpression) != nil,
              var c = URLComponents(url:root,resolvingAgainstBaseURL:false) else { throw Issue.configuration }
        c.path = path
        if !query.isEmpty {
            c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name:$0.key,value:$0.value) }
            c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        }
        guard let u = c.url, u.host == root.host else { throw Issue.configuration }
        return u
    }
    func publicKey(in data:Data) throws -> String {
        let text = String(decoding:data,as:UTF8.self)
        func field(_ key:String) -> String? {
            let pattern = #"(?m)(?:^|[\s,{])["']?"# + key + #"["']?\s*:\s*["']([^"']+)["']"#
            guard let regex = try? NSRegularExpression(pattern:pattern),
                  let m = regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
                  let range = Range(m.range(at:1),in:text) else { return nil }
            return String(text[range])
        }
        guard data.count < 16384, field("url") == api, let key = field("publishableKey"),
              key.range(of:"^sb_publishable_[A-Za-z0-9_-]{15,180}$",options:.regularExpression) != nil
        else { throw Issue.configuration }
        return key
    }
}
struct HTTPFailure: LocalizedError, Sendable {
    let status: Int
    var errorDescription: String? {
        switch status {
        case 400,422: "资料校验失败，请检查输入内容。"
        case 401: "登录已失效，请重新登录。"
        case 403: "当前账号无此权限，请联系管理员。"
        case 404,405: "此功能暂未在服务器启用。"
        case 409: "记录已变化，请先刷新。"
        case 429: "操作过于频繁，请稍后再试。"
        default: "服务暂不可用，请稍后重试。"
        }
    }
}
protocol Sending: Sendable {
    func send(_ request:URLRequest) async throws -> Data
}
final class DirectSession: NSObject, URLSessionTaskDelegate, Sending, @unchecked Sendable {
    private let session: URLSession
    override init() {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 14
        c.timeoutIntervalForResource = 36
        c.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration:c)
        super.init()
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func send(_ request:URLRequest) async throws -> Data {
        let answer: (Data,URLResponse)
        do { answer = try await session.data(for:request,delegate:self) }
        catch is CancellationError { throw CancellationError() }
        catch { try Task.checkCancellation(); throw Issue.connectivity }
        guard let http = answer.1 as? HTTPURLResponse, http.url?.host == request.url?.host else { throw Issue.configuration }
        guard (200...299).contains(http.statusCode) else { throw HTTPFailure(status:http.statusCode) }
        guard answer.0.count < 32 * 1024 * 1024 else { throw Issue.incomplete }
        return answer.0
    }
}
actor Transport {
    let config: Product
    let network: any Sending
    private var key: String?
    init(config:Product = .current, network:any Sending = DirectSession()) {
        self.config = config
        self.network = network
    }
    private func fetchKey() async throws -> String {
        if let key { return key }
        guard config.configFile.range(of:"^[a-zA-Z0-9_.-]+$",options:.regularExpression) != nil else { throw Issue.configuration }
        var problem:Error = Issue.configuration
        for site in [config.teacher,config.student].unique {
            let root = try config.https(site)
            var request = URLRequest(url:root.appendingPathComponent(config.configFile))
            request.timeoutInterval = 7
            do {
                let data = try await network.send(request)
                let value = try config.publicKey(in:data)
                key = value
                return value
            } catch { try Task.checkCancellation(); problem = error }
        }
        throw problem
    }
    func call(_ name:String, body:Value? = nil, params:Fields = [:], token:String? = nil,
              method:String? = nil, returning:Bool = false) async throws -> Value {
        let endpoint = try config.endpoint(name,params)
        var request = URLRequest(url:endpoint)
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        if returning { request.setValue("return=representation",forHTTPHeaderField:"Prefer") }
        let k = try await fetchKey()
        request.setValue(k,forHTTPHeaderField:"apikey")
        if let token {
            guard !token.isEmpty, !token.contains(where:\.isWhitespace) else { throw Issue.expired }
            request.setValue("Bearer " + token,forHTTPHeaderField:"Authorization")
        }
        do {
            let bytes = try await network.send(request)
            if bytes.isEmpty { return .null }
            do { return try Value.decode(bytes) } catch { throw Issue.incomplete }
        } catch let error as HTTPFailure {
            if error.status == 401 { key = nil }
            throw error
        }
    }
}
