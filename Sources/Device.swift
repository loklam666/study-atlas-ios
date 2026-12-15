import Foundation
import LocalAuthentication
import CryptoKit

enum Device {
    static func url(_ a:Account) throws -> URL {
        guard UUID(uuidString:a.id) != nil else { throw Issue.expired }
        var dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,
                                              appropriateFor:nil,create:true).appendingPathComponent("Plans",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,
                                                 attributes:[.protectionKey:FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        let name = SHA256.hash(data:Data((Product.current.api + "/" + a.scope).utf8)).map { String(format:"%02x",$0) }.joined()
        return dir.appendingPathComponent(name + ".plan")
    }
    static func read(_ a:Account) throws -> Desk {
        let file = try url(a)
        if !FileManager.default.fileExists(atPath:file.path) { return Desk() }
        do {
            let local = try JSONDecoder().decode(Desk.self,from:Data(contentsOf:file))
            guard local.revision >= 0, local.after >= 0, local.plan.ids.count == local.plan.items.count,
                  Set(local.records.map(\.id)).count == local.records.count else { throw Issue.incomplete }
            return local
        } catch { throw Issue.message("本机记录暂时无法读取，已保留原文件。请解锁设备后重试。") }
    }
    static func commit(_ state:Desk,_ who:Account) throws {
        let data = try JSONEncoder().encode(state)
        do { try data.write(to:try url(who),options:[.atomic,.completeFileProtection]) }
        catch { throw Issue.message("未能写入本机，请解锁手机并确认可用空间。") }
    }
    static func unlock() async throws {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        var error:NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error) else {
            throw Issue.message("请先设置设备密码或生物识别。")
        }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"保护当前账号的选校资料")
            else { throw Issue.cancelled }
        } catch { throw Issue.message("尚未解锁，请重试。") }
    }
}
enum WorkspaceState:String {
    case local = "仅本机"
    case waiting = "等待同步"
    case sending = "同步中"
    case ready = "已同步"
    case retry = "待重试"
    case unavailable = "云端未启用"
    case review = "有版本待核对"
    var icon:String {
        switch self {
        case .local: "iphone"
        case .ready: "checkmark.icloud"
        case .review,.unavailable,.retry: "exclamationmark.icloud"
        default: "arrow.triangle.2.circlepath.icloud"
        }
    }
}
enum DataLocation:Equatable {
    case starting, checking, synced, local, retry
}
enum AppPhase: Equatable { case starting, signedOut, locked, retry, ready }
enum Place: Int, CaseIterable { case catalog, selected, data, records, tools }
enum Screen: Hashable {
    case school(String,String,Facets)
    case projects(String,String?,String,Facets)
    case program(String)
    case compare, rankings, admissions, updates, workshop, profiles, settings, home
}
struct Message:Identifiable {
    let id = UUID()
    let title:String
    let text:String
}
struct Handout:Identifiable {
    let id = UUID()
    let url:URL
}
