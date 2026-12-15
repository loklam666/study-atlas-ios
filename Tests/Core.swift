import Foundation

private func expect(_ condition:Bool, _ message:String) throws {
    if !condition { throw Issue.message("Failed: " + message) }
}
private final class MemoryVault: Vault, @unchecked Sendable {
    private var data:Data?
    private let mutex = NSLock()
    func read() throws -> Data? { mutex.withLock { data } }
    func save(_ bytes:Data) throws { mutex.withLock { data = bytes } }
    func clear() throws { mutex.withLock { data = nil } }
}
private actor Fixture: Sending {
    let uid = UUID().uuidString.lowercased()
    var enabled = true
    var offline = false
    var rotations = 0
    var denied = false
    func outages(_ value:Bool) { offline = value }
    func disable() { enabled = false }
    func attempts() -> Int { rotations }
    func send(_ request:URLRequest) async throws -> Data {
        if offline { throw Issue.connectivity }
        guard let url = request.url else { throw Issue.configuration }
        if url.host == "portal.invalid" {
            let marker = "sb_publishable_" + String(repeating:"x",count:25)
            return Data("window.CONFIG = { url: \"https://api.invalid\", publishableKey: \"\(marker)\" };".utf8)
        }
        guard url.host == "api.invalid" else { throw Issue.configuration }
        let body:Value
        switch url.path {
        case "/token":
            if url.query?.contains("refresh_token") == true {
                rotations += 1
                try await Task.sleep(for:.milliseconds(60))
            }
            let user = Value.strings(["id":uid])
            body = .object(["access_token":.text(rotations == 0 ? "old" : "updated"),"refresh_token":.text("synthetic"),
                            "user":user,"expires_in":.count(3600)])
        case "/user": body = .strings(["id":uid,"email":"staff@example.invalid"])
        case "/members": body = .array([.object(["enabled":.flag(enabled),"role":.text("teacher")])])
        case "/invite","/owner": body = .flag(false)
        case "/state":
            if request.value(forHTTPHeaderField:"Authorization") == "Bearer old" { throw HTTPFailure(status:401) }
            body = .object(["ok":.flag(true)])
        case "/logout": body = .null
        default: throw Issue.configuration
        }
        return try JSONEncoder().encode(body)
    }
}
@main
struct CoreChecks {
    static func main() async throws {
        let url = URL(fileURLWithPath:CommandLine.arguments[1])
        let reader = Library(url:url)
        let catalog = try await reader.load()
        try expect(catalog.programs.count == 51 && catalog.schools.count == 10 && catalog.rankings.count == 12,"all example rows")
        try expect(catalog.admissions.count == 37,"statistics")
        let filtered = await reader.match(catalog,Facets(),"金融科技")
        guard let p = filtered.programs.first, let d = try await reader.localDetail(p) else { throw Issue.incomplete }
        try expect(filtered.programs.count > 2 && d.lessons.count == 6,"catalog and course matching")
        try expect(d.lessons.contains{ $0.tracks.count == 2 },"cross-listed courses")
        try expect(catalog.admissions[p.id]?.groups.count == 2,"cohorts")
        try expect(ChanceBand(0.70) == .mid && ChanceBand(0.40) == .mid && ChanceBand(0.701) == .high &&
                   ChanceBand(0.399) == .low,"rate boundaries")
        let hidden = Annual(.object(["hideRate":.flag(true),"publishedRate":.number(0.99)]))
        try expect(hidden.rate == nil && Annual(.object(["applications":.count(0),"offers":.count(0)])).rate == nil,"private/empty rates")
        try expect("javascript:alert(1)".safeLink == nil && ("https://" + "abc@example.org").safeLink == nil,"unsafe links")
        let array = try Update.contains("A+9,\"\\")
        try expect(array == "cs.{\"A+9,\\\"\\\\\"}","array syntax")
        var change = Change(program:p)
        change.title = "Topic"; change.text = "Body"; change.observation = true; change.publish = true
        do { _ = try change.validated(); throw Issue.incomplete } catch Issue.message {}
        let extra = Value.object(["id":.text(p.id),"payload":.strings(["项目ID":p.id,"顾问解析":"private","案例备注":"omit","申请要求":"demo"])])
        let asStudent = try Detail.make(p,extra,teacher:false)
        let asTeacher = try Detail.make(p,extra,teacher:true)
        try expect(asStudent.program["顾问解析"].isEmpty && asTeacher.program["案例备注"].isEmpty,"private fields")
        var sample = Plan()
        sample.learner["name"] = "Example A"
        var choice = Choice(p)
        choice.position = "冲刺"; choice["risk"] = "internal"
        sample.items = [choice]
        var target = Plan()
        target.learner["name"] = "Example B"
        target.include(sample,from:catalog,ids:sample.ids,levels:true)
        target.include(sample,from:catalog,ids:sample.ids,levels:false)
        try expect(target.learner.name == "Example B" && target.items.count == 1 && target.items[0]["risk"].isEmpty,"safe reuse")
        var desk = Desk()
        desk.plan = sample; desk.dirty = true
        let newer = try Revision(.object(["revision":.count(3),"snapshot":target.json]))
        try expect(!desk.merge(newer) && desk.plan == sample,"conflicting clients")
        desk.plan = target
        let saved = try Revision(.object(["revision":.count(2),"snapshot":sample.json]))
        try expect(desk.merge(saved,sent:sample) && desk.dirty && desk.plan == target,"changes during save")
        let r = try Record(plan:target,kind:"pdf")
        desk.add(r)
        try desk.importRecords([.object(["seq":.count(1),"snapshot":r.json])])
        try expect(desk.records.count == 1 && desk.after == 1,"deduplicate")
        let from = try JSONDecoder().decode(Desk.self,from:JSONEncoder().encode(desk))
        try expect(from.plan == target && from.records.first == r,"storage roundtrip")
        let spreadsheet = try Workbook.data([["列 A","列 B"],["=1+1","示例 <a> & b"]])
        try spreadsheet.write(to:url.deletingLastPathComponent().appendingPathComponent("sample.xlsx"))
        try await checkLogin()
        print("PASS catalog, filters, statistics, course groups, role separation, concurrency, reuse, credentials")
    }
    static func checkLogin() async throws {
        var product = Product()
        product.api = "https://api.invalid"
        product.teacher = "https://portal.invalid"
        product.student = product.teacher; product.configFile = "config.js"
        for name in ["token","user","members","invite","owner","state","logout"] { product.paths[name] = "/" + name }
        let service = Fixture()
        let vault = MemoryVault()
        let cloud = Cloud(product:product,cache:vault,network:service)
        do {
            _ = try await cloud.login(email:"staff@example.invalid",credential:"fixture",otp:false,role:.student)
            throw Issue.incomplete
        } catch Issue.permission {}
        try expect(try vault.read() == nil,"denied credentials erased")
        let a = try await cloud.login(email:"staff@example.invalid",credential:"fixture",otp:false,role:.teacher)
        guard let bytes = try vault.read() else { throw Issue.incomplete }
        let s = try JSONDecoder().decode(Session.self,from:bytes)
        try expect(!s.valid(at:s.started.addingTimeInterval(Session.window)) && s.valid(at:s.started.addingTimeInterval(2_591_999)),"absolute limit")
        try await withThrowingTaskGroup(of:Void.self) { tasks in
            for _ in 0..<8 {
                tasks.addTask {
                    let reply = try await cloud.request(a,"state",.object([:]))
                    try expect(reply["ok"].bool,"parallel refresh")
                }
            }
            try await tasks.waitForAll()
        }
        try expect(await service.attempts() == 1,"single token rotation")
        let rotation = try JSONDecoder().decode(Session.self,from:vault.read() ?? Data())
        try expect(rotation.started == s.started,"refresh cannot extend sign-in window")
        await service.outages(true)
        do { _ = try await cloud.restore(); throw Issue.incomplete } catch Issue.connectivity {}
        try expect(try vault.read() != nil,"transport failure does not clear login")
        await service.outages(false)
        await service.disable()
        do { try await cloud.recheck(a); throw Issue.incomplete } catch Issue.permission {}
        try expect(try vault.read() == nil,"disabled account cleared")
    }
}
