import Foundation
import Network
import Observation
import SwiftUI

// One ephemeral, non-redirecting task per object. Neither credentials nor a
// remotely supplied URL are retained in defaults or written to a download link.
private final class TransferLimits:NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let limit:Int64
    let progress:@Sendable (Int)->Void
    private var last = -1 // callbacks on the session's serial delegate queue

    init(_ limit:Int, _ progress:@escaping @Sendable (Int)->Void) {
        self.limit = Int64(limit)
        self.progress = progress
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session:URLSession, downloadTask:URLSessionDownloadTask, didWriteData bytesWritten:Int64,
                    totalBytesWritten:Int64, totalBytesExpectedToWrite:Int64) {
        guard totalBytesWritten <= limit, totalBytesExpectedToWrite <= limit else { downloadTask.cancel(); return }
        let percent = Int(totalBytesWritten * 100 / limit)
        if percent > last { last = percent; progress(percent) }
    }
    func urlSession(_ session:URLSession, downloadTask:URLSessionDownloadTask,
                    didFinishDownloadingTo location:URL) { /* download(for:) owns the temporary URL */ }
}

private enum PhoneDelivery {
    static func transfer(_ raw:URLRequest, limit:Int, wifi:Bool, progress:@escaping @Sendable (Int)->Void) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = limit <= 8192 ? 24 : 720
        config.allowsCellularAccess = !wifi
        config.allowsExpensiveNetworkAccess = !wifi
        config.allowsConstrainedNetworkAccess = !wifi
        let session = URLSession(configuration:config)
        defer { session.finishTasksAndInvalidate() }
        var request = raw
        request.allowsCellularAccess = !wifi
        request.allowsExpensiveNetworkAccess = !wifi
        request.allowsConstrainedNetworkAccess = !wifi
        let delegate = TransferLimits(limit,progress)
        let (file,response) = try await session.download(for:request,delegate:delegate)
        do {
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url == request.url, http.statusCode == 200
            else { throw Issue.connectivity }
            let count = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard count > 0, count <= limit,
                  http.expectedContentLength < 0 || http.expectedContentLength == Int64(count)
            else { throw Issue.configuration }
            return file
        } catch {
            try? FileManager.default.removeItem(at:file)
            throw error
        }
    }

    static func manifest(_ request:URLRequest, settings:PhoneDistribution) async throws -> PhoneRelease {
        let file = try await transfer(request,limit:8192,wifi:false) { _ in }
        defer { try? FileManager.default.removeItem(at:file) }
        return try settings.verify(Data(contentsOf:file))
    }

    static func cache(_ item:PhoneRelease) throws -> URL {
        let parent = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("AppDownloads",isDirectory:true)
        try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
        return parent.appendingPathComponent(item.filename)
    }
    static func existing(_ item:PhoneRelease) async throws -> URL? {
        let target = try cache(item)
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at:target.deletingLastPathComponent(),includingPropertiesForKeys:nil)) ?? []
        for other in files where other.lastPathComponent != target.lastPathComponent &&
            other.lastPathComponent.range(of:#"^[0-9]+-[0-9a-f]{64}\.ipa\z"#,options:.regularExpression) != nil {
            try Task.checkCancellation()
            try? fm.removeItem(at:other)
        }
        guard fm.fileExists(atPath:target.path) else { return nil }
        do { try item.verifyFile(target); return target }
        catch { try Task.checkCancellation(); try? fm.removeItem(at:target); return nil }
    }
    static func package(_ request:URLRequest, item:PhoneRelease, wifi:Bool,
                        progress:@escaping @Sendable (Int)->Void) async throws -> URL {
        let file = try await transfer(request,limit:item.size,wifi:wifi,progress:progress)
        let manager = FileManager.default
        defer { if manager.fileExists(atPath:file.path) { try? manager.removeItem(at:file) } }
        try Task.checkCancellation()
        try item.verifyFile(file)
        let target = try cache(item)
        try Task.checkCancellation()
        if manager.fileExists(atPath:target.path) {
            try item.verifyFile(target)
        } else {
            try manager.moveItem(at:file,to:target)
        }
        return target
    }
}

@Observable @MainActor
final class PhoneUpdates {
    enum Stage:Equatable {
        case idle, checking, latest, available, loading, ready, unsupported, failed
        var title:String {
            switch self {
            case .idle: "应用更新"
            case .checking: "正在检查版本"
            case .latest: "已是最新版本"
            case .available: "发现新版"
            case .loading: "正在下载"
            case .ready: "安装包已就绪"
            case .unsupported: "需要更新系统"
            case .failed: "暂时无法检查"
            }
        }
    }
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "–"
    private let build = Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
    private(set) var stage = Stage.idle
    private(set) var item:PhoneRelease?
    private(set) var file:URL?
    private(set) var message = ""
    private(set) var percent = 0
    private(set) var wifi = false
    private(set) var auto = (UserDefaults.standard.object(forKey:"wifiReleaseDownload") as? Bool) ?? true
    var active:Bool { stage == .loading || stage == .checking }
    var notified:Bool { [.available,.loading,.ready].contains(stage) }
    @ObservationIgnored private var session:(account:Account,cloud:Cloud)?
    @ObservationIgnored private var monitor:NWPathMonitor?
    @ObservationIgnored private var job:Task<Void,Never>?
    @ObservationIgnored private var nextCheck = Date.distantPast
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var automatic = false
    @ObservationIgnored private var paused:Int?

    func begin(_ who:Account, cloud:Cloud) {
        reset()
        guard who.teacher, Product.current.distribution != nil, build > 0 else { return }
        session = (who,cloud)
        let watcher = NWPathMonitor()
        watcher.pathUpdateHandler = { [weak self,weak watcher] path in
            let good = path.status == .satisfied && path.usesInterfaceType(.wifi) && !path.isExpensive && !path.isConstrained
            Task { @MainActor [weak self,weak watcher] in
                guard let self,let watcher,self.monitor === watcher else { return }
                self.wifi = good
                if good && self.waiting { self.foreground() }
            }
        }
        monitor = watcher
        watcher.start(queue:DispatchQueue(label:"app.updates.connectivity"))
        foreground()
    }

    func reset() {
        generation = UUID()
        job?.cancel(); job = nil
        monitor?.cancel(); monitor = nil
        session = nil; nextCheck = .distantPast
        item = nil; file = nil; stage = .idle; message = ""; wifi = false
        automatic = false; waiting = false; paused = nil; percent = 0
    }
    func setAuto(_ value:Bool) {
        auto = value
        UserDefaults.standard.set(value,forKey:"wifiReleaseDownload")
        if !value && automatic { cancel() }
        if value && stage == .available { paused = nil; waiting = true; foreground() }
    }
    func foreground() {
        guard !active, session != nil else { return }
        if Date() >= nextCheck { check() }
        else if waiting && wifi && auto && stage == .available { download() }
    }
    func check() {
        guard let session, let settings = Product.current.distribution, !active else { return }
        generation = UUID()
        let token = generation
        waiting = false; file = nil; item = nil; message = ""; stage = .checking
        job = Task {
            do {
                let request = try await session.cloud.authenticatedRelease(session.account,item:nil)
                let latest = try await PhoneDelivery.manifest(request,settings:settings)
                guard generation == token else { return }
                nextCheck = Date().addingTimeInterval(6*3600)
                guard latest.build > build else { stage = .latest; return }
                item = latest
                guard latest.minimum <= ProcessInfo.processInfo.operatingSystemVersion.majorVersion else {
                    message = "需要 iOS \(latest.minimum) 或更高版本。"; stage = .unsupported; return
                }
                let cached = try await PhoneDelivery.existing(latest)
                guard generation == token else { return }
                file = cached
                stage = cached == nil ? .available : .ready
                if cached == nil && auto && latest.build != paused { download() }
            } catch {
                guard generation == token else { return }
                stage = .failed
                message = "未获取到可信的版本信息，稍后可重试。"
                nextCheck = Date().addingTimeInterval(900)
            }
        }
    }
    func cancel() {
        guard stage == .loading else { return }
        generation = UUID()
        job?.cancel(); job = nil
        paused = item?.build; waiting = false; stage = .available
        message = "已取消下载，可以继续使用当前版本。"
    }
    func download(allowData:Bool = false) {
        guard let session, let item, stage == .available else { return }
        guard wifi || allowData else {
            waiting = auto
            message = auto ? "连接非计费 Wi-Fi 后自动下载。" : "可手动下载安装包。"
            return
        }
        waiting = false; paused = nil; automatic = !allowData
        message = ""; percent = 0; stage = .loading
        generation = UUID()
        let token = generation
        job = Task {
            do {
                let request = try await session.cloud.authenticatedRelease(session.account,item:item)
                let local = try await PhoneDelivery.package(request,item:item,wifi:!allowData) { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.generation == token, self.stage == .loading else { return }
                        self.percent = max(value,self.percent)
                    }
                }
                guard generation == token else { return }
                file = local; stage = .ready
            } catch {
                guard generation == token else { return }
                stage = .available; waiting = !allowData && !wifi && auto
                message = "下载或文件校验未完成，请检查网络和剩余空间后重试。"
            }
        }
    }
}

struct PhoneUpdateCard:View {
    let manager:PhoneUpdates
    @State private var askData = false

    var body:some View {
        Plate("应用更新","arrow.down.circle",tone:.cobalt) {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:5) {
                    Text(manager.stage == .idle ? "当前版本 \(manager.version)" : manager.stage.title)
                        .font(.subheadline.weight(.semibold))
                    if let release = manager.item {
                        Text("\(manager.version)  →  \(release.version)   ·   \(Self.size(release))")
                            .font(.caption.monospacedDigit()).foregroundStyle(Color.mutedInk)
                    } else if manager.stage != .idle {
                        Text("当前版本 \(manager.version)").font(.caption).foregroundStyle(Color.mutedInk)
                    }
                }
                Spacer()
                if manager.stage == .checking { ProgressView() }
                else if !manager.active {
                    Button(manager.item == nil ? "检查更新" : "重新检查") { manager.check() }
                        .font(.subheadline.weight(.semibold)).frame(minHeight:44).foregroundStyle(Color.brand)
                }
            }
            if let item = manager.item {
                Text(item.notes).font(.footnote).fixedSize(horizontal:false,vertical:true)
            }
            if !manager.message.isEmpty { Text(manager.message).font(.footnote).foregroundStyle(Color.mutedInk) }
            actions
            Divider()
            Toggle("Wi-Fi 下自动下载",isOn:Binding(get:{ manager.auto },set:{ manager.setAuto($0) }))
                .font(.subheadline.weight(.medium)).tint(.brand)
            Text("仅在非计费 Wi-Fi 下自动下载。个人测试版需要重新签名安装，下载无法延长签名有效期。")
                .font(.caption).foregroundStyle(Color.mutedInk).fixedSize(horizontal:false,vertical:true)
        }
        .confirmationDialog("使用当前网络下载？",isPresented:$askData,titleVisibility:.visible) {
            Button("继续下载") { manager.download(allowData:true) }
            Button("稍后",role:.cancel) {}
        } message:{
            if let item = manager.item { Text("安装包 \(Self.size(item))，可能使用手机流量。仅本次允许。") }
        }
    }
    private static func size(_ item:PhoneRelease) -> String {
        String(format:"%.1f MB",Double(item.size)/1048576)
    }
    @ViewBuilder private var actions:some View {
        switch manager.stage {
        case .available:
            Button {
                if manager.wifi { manager.download() } else { askData = true }
            } label: { Label("下载 IPA 安装包",systemImage:"arrow.down") }.buttonStyle(SolidButton())
        case .loading:
            ProgressView(value:Double(manager.percent),total:100).tint(.brand)
            HStack {
                Text("已下载 \(manager.percent)%").font(.caption.monospacedDigit())
                Spacer()
                Button("取消下载") { manager.cancel() }.font(.footnote).frame(minHeight:44)
            }
        case .ready:
            if let file = manager.file {
                ShareLink(item:file) {
                    Label("保存或分享 IPA",systemImage:"square.and.arrow.up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand)
                        .frame(maxWidth:.infinity,minHeight:46).background(Color.ember.opacity(0.13),in:RoundedRectangle(cornerRadius:13))
                }
                Text("请把文件传到自己的签名设备，沿用原账号安装。请勿公开分享内部包。")
                    .font(.caption).foregroundStyle(Color.mutedInk).fixedSize(horizontal:false,vertical:true)
            }
        default: EmptyView()
        }
    }
}
