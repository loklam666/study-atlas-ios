import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

protocol Vault: Sendable {
    func read() throws -> Data?
    func save(_ bytes:Data) throws
    func clear() throws
}
struct LoginVault: Vault {
    private let label = Bundle.main.bundleIdentifier ?? "org.studyatlas.mobile"
    #if canImport(Security)
    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:label,
         kSecAttrAccount as String:"device-session-v1", kSecAttrSynchronizable as String:false]
    }
    func read() throws -> Data? {
        var attrs = query
        attrs[kSecMatchLimit as String] = kSecMatchLimitOne
        attrs[kSecReturnData as String] = true
        var result:CFTypeRef?
        let status = SecItemCopyMatching(attrs as CFDictionary,&result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw unavailable }
        return data
    }
    func save(_ bytes:Data) throws {
        let update:[String:Any] = [kSecValueData as String:bytes,
                                   kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary,update as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(update){ _,new in new } as CFDictionary,nil) == errSecSuccess else { throw unavailable }
        } else if result != errSecSuccess { throw unavailable }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw unavailable }
    }
    #else
    func read() throws -> Data? { nil }
    func save(_ bytes:Data) throws { throw unavailable }
    func clear() throws {}
    #endif
    private var unavailable:Issue { .message("暂时无法使用钥匙串，请解锁设备后重试。") }
}

struct Session: Codable, Sendable {
    let started: Date
    let token: String
    let refresh: String
    let uid: String
    let role: Role
    let expires: Date
    let origin: String
    static let window:TimeInterval = 30 * 24 * 60 * 60
    func valid(at date:Date) -> Bool {
        let elapsed = date.timeIntervalSince(started)
        return elapsed >= -120 && elapsed < Self.window && UUID(uuidString:uid) != nil &&
               !token.isEmpty && !refresh.isEmpty
    }
    init(_ v:Value, role:Role, origin:String, now:Date, previous:Session? = nil) throws {
        uid = v["user"]["id"].string.lowercased()
        guard UUID(uuidString:uid) != nil, previous == nil || previous?.uid == uid,
              !v["access_token"].string.isEmpty, !v["refresh_token"].string.isEmpty else { throw Issue.expired }
        token = v["access_token"].string
        refresh = v["refresh_token"].string
        started = previous?.started ?? now
        expires = v["expires_at"].double.map { Date(timeIntervalSince1970:$0) } ??
                  now.addingTimeInterval(v["expires_in"].double ?? 3600)
        self.role = role
        self.origin = origin
        guard expires > now, valid(at:now) else { throw Issue.expired }
    }
}
actor Cloud {
    let http:Transport
    let product:Product
    private let cache:any Vault
    private var epoch = 0
    private var session:Session?
    private(set) var identity: Account?
    private var rotating:Task<Session,Error>?
    private var accepted = false
    init(product:Product = .current, cache:any Vault = LoginVault(), network:any Sending = DirectSession()) {
        self.product = product
        self.cache = cache
        self.http = Transport(config:product,network:network)
    }
    private func check(_ expected:Int) throws {
        guard expected == epoch else { throw CancellationError() }
    }
    private func reset() throws {
        epoch += 1
        session = nil
        identity = nil
        rotating?.cancel()
        rotating = nil
        accepted = false
        try cache.clear()
    }
    private func current(_ expected:Int) throws -> Session {
        try check(expected)
        guard let s = session, s.valid(at:Date()) else { try reset(); throw Issue.expired }
        return s
    }
    func hasLogin() throws -> Bool { try cache.read() != nil }
    func restore() async throws -> Account? {
        if let identity, let s = session, s.valid(at:Date()) { return try await validate(first:false,expected:epoch,existing:identity) }
        guard let data = try cache.read() else { return nil }
        guard let s = try? JSONDecoder().decode(Session.self,from:data),
              s.valid(at:Date()), s.origin == product.api else { try reset(); throw Issue.expired }
        epoch += 1
        session = s
        accepted = true
        return try await validate(first:false,expected:epoch)
    }
    func signOut() throws {
        let token = session?.token ?? (try? cache.read()).flatMap{ try? JSONDecoder().decode(Session.self,from:$0) }?.token
        try reset()
        if let token {
            let net = http
            Task { _ = try? await net.call("logout",body:.object([:]),params:["scope":"local"],token:token) }
        }
    }
    private func rotate(_ prior:Session, expected:Int) async throws -> Session {
        guard try current(expected).token == prior.token else { return try current(expected) }
        let job:Task<Session,Error>
        if let rotating { job = rotating }
        else {
            let net = http
            job = Task {
                let answer = try await net.call("token",body:.strings(["refresh_token":prior.refresh]),
                                                params:["grant_type":"refresh_token"])
                return try Session(answer,role:prior.role,origin:prior.origin,now:Date(),previous:prior)
            }
            rotating = job
        }
        do {
            let next = try await job.value
            guard try current(expected).token == prior.token else { return try current(expected) }
            rotating = nil
            if accepted { try cache.save(JSONEncoder().encode(next)) }
            session = next
            return next
        } catch {
            try check(expected)
            rotating = nil
            if let failure = error as? HTTPFailure, [400,401,403].contains(failure.status) {
                try reset()
                throw Issue.expired
            }
            if case Issue.expired = error { try reset() }
            throw error
        }
    }
    private func authenticated(_ name:String, body:Value? = nil, params:Fields = [:],
                               method:String? = nil, returning:Bool = false, expected:Int) async throws -> Value {
        let original = try current(expected)
        let active = original.expires.timeIntervalSinceNow > 80 ? original : try await rotate(original,expected:expected)
        try check(expected)
        try Task.checkCancellation()
        let reply:Value
        do {
            reply = try await http.call(name,body:body,params:params,token:active.token,method:method,returning:returning)
        } catch let error as HTTPFailure where error.status == 401 {
            guard active.token == original.token else { try check(expected); try reset(); throw Issue.expired }
            let next = try await rotate(active,expected:expected)
            try check(expected)
            do {
                reply = try await http.call(name,body:body,params:params,token:next.token,method:method,returning:returning)
            } catch let again as HTTPFailure where again.status == 401 {
                try check(expected); try reset(); throw Issue.expired
            }
        }
        _ = try current(expected)
        return reply
    }
    func request(_ who:Account,_ name:String, _ body:Value? = nil, params:Fields = [:],
                 method:String? = nil, returning:Bool = false) async throws -> Value {
        guard accepted, identity == who else { throw Issue.expired }
        guard who.teacher || ["state","page","changes","details","user"].contains(name) else { throw Issue.permission }
        return try await authenticated(name,body:body,params:params,method:method,returning:returning,expected:epoch)
    }
    func authenticatedRelease(_ who:Account, item:PhoneRelease?) async throws -> URLRequest {
        let expected = epoch
        guard accepted, identity == who, who.teacher, product.distribution != nil else { throw Issue.permission }
        let original = try current(expected)
        let active = original.expires.timeIntervalSinceNow > 80 ? original : try await rotate(original,expected:expected)
        try check(expected)
        try Task.checkCancellation()
        let request = try await http.releaseRequest(token:active.token,item:item)
        try check(expected)
        guard accepted, identity == who else { throw Issue.permission }
        return request
    }
    func code(email:String,role:Role) async throws {
        let input = ["email":email,"role":role.rawValue,"method":"otp","redirectTo":product.portal(role)]
        do {
            let v = try await http.call("begin",body:.strings(input))
            guard v["ok"].bool else { throw Issue.permission }
            return
        } catch let h as HTTPFailure {
            if h.status < 500 { if h.status == 403 { throw Issue.permission }; throw h }
        } catch Issue.connectivity {} // Only a service/transport failure can use existing-account OTP.
        _ = try await http.call("otp",body:.object(["email":.text(email),"create_user":.flag(false)]))
    }
    func login(email:String, credential:String, otp:Bool, role:Role) async throws -> Account {
        try reset()
        let marker = epoch
        let v:Value
        do {
            if otp {
                v = try await http.call("verify",body:.strings(["email":email,"token":credential.trimmed,"type":"email"]))
            } else {
                v = try await http.call("token",body:.strings(["email":email,"password":credential]),
                                        params:["grant_type":"password"])
            }
        } catch let h as HTTPFailure where [400,401,403,422].contains(h.status) {
            throw Issue.message(otp ? "验证码无效或已过期，请检查后重试。" : "邮箱或密码不正确，请重试或使用验证码。")
        }
        try check(marker)
        session = try Session(v,role:role,origin:product.api,now:Date())
        return try await validate(first:true,expected:marker)
    }
    func recheck(_ who:Account) async throws {
        guard who == identity else { throw Issue.expired }
        _ = try await validate(first:false,expected:epoch,existing:who)
    }
    func setPassword(_ who:Account,_ password:String) async throws {
        guard password.count >= 8 else { throw Issue.message("新密码请至少填写 8 位。") }
        try await recheck(who)
        let v = try await request(who,"user",.strings(["password":password]),method:"PUT")
        guard v["id"].string.lowercased() == who.id else { throw Issue.incomplete }
    }
    private func validate(first:Bool, expected:Int, existing:Account? = nil) async throws -> Account {
        do {
            let s = try current(expected)
            var pending = false
            if first {
                do { _ = try await authenticated("invite",body:.object([:]),expected:expected) }
                catch let h as HTTPFailure { pending = h.status >= 500 || h.status == 429 }
                catch Issue.connectivity { pending = true }
            }
            async let user = authenticated("user",expected:expected)
            async let owner = canManage(s,expected:expected)
            let members = try await authenticated("members",params:["user_id":"eq."+s.uid,"select":"role,enabled,display_name"],
                                                   expected:expected)
            guard let m = members.array.first else { throw pending ? Issue.connectivity : Issue.permission }
            guard members.array.count == 1, m["enabled"].bool, m["role"].string == s.role.rawValue else { throw Issue.permission }
            let verified = try await user
            guard verified["id"].string.lowercased() == s.uid else { throw Issue.expired }
            let name = m["display_name"].string.or(s.role.title)
            let who = Account(id:s.uid,name:name,email:verified["email"].string,role:s.role,owner:await owner)
            _ = try current(expected)
            try Task.checkCancellation()
            if let existing, existing.id != who.id || existing.role != who.role { throw Issue.expired }
            if first { try cache.save(JSONEncoder().encode(current(expected))) }
            accepted = true
            identity = who
            return who
        } catch {
            if epoch == expected {
                let denied = (error as? HTTPFailure)?.status == 403
                var clear = first || denied
                if case Issue.expired = error { clear = true }
                if case Issue.permission = error { clear = true }
                if clear { try reset() }
                if denied { throw Issue.permission }
            }
            throw error
        }
    }
    private func canManage(_ prior:Session,expected:Int) async -> Bool {
        guard prior.role == .teacher else { return false }
        return (try? await authenticated("owner",body:.object([:]),expected:expected).bool) == true
    }
}
