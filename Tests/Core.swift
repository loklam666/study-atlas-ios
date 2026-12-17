import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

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
        #if canImport(CryptoKit)
        try checkReleases()
        #endif
        let url = URL(fileURLWithPath:CommandLine.arguments[1])
        let reader = Library(url:url)
        let catalog = try await reader.load()
        try expect(catalog.programs.count == 51 && catalog.schools.count == 10 && catalog.rankings.count == 12,"all example rows")
        try expect(catalog.admissions.count == 37,"statistics")
        let precise = await reader.match(catalog,Facets(),"NriT 机器人")
        try expect(precise.programs.count == 1 && precise.programs.first?.school == "北川理工学院","acronym with subject")
        let alias = await reader.match(catalog,Facets(),"cu")
        try expect(alias.programs.count == 6 && alias.programs.allSatisfy { $0.school == "澄湖大学" },"short school alias")
        let row = ["学校中文名":"北川理工学院","QS年份":"QS2023","QS排名":"98"]
        try expect(Program(row).rank == Int.max,"previous season rank not reused")
        let resolved = Program(row,standings:["北川理工学院":["qs":12]])
        try expect(resolved.merging(["QS2027排名":"98"],revision:1).rank == 12,"detail cannot override campus rank")
        let unlisted = Program(row.merging(["QS2027排名":"98"]){ _,b in b },standings:["北川理工学院":["us":13]])
        try expect(unlisted.rank == Int.max && unlisted["QS排名"].isEmpty,"national only")
        let filtered = await reader.match(catalog,Facets(),"金融科技")
        guard let p = filtered.programs.first, let d = try await reader.localDetail(p) else { throw Issue.incomplete }
        try expect(filtered.programs.count > 2 && d.lessons.count == 6,"catalog and course matching")
        try expect(d.lessons.contains{ $0.tracks.count == 2 },"cross-listed courses")
        let courses = Lesson.parse(Program(["课程方向分栏":"策略 (1)；计算；共同要求",
              "课程列表":"算法 / Methods / 选修 / 3 学分 / #策略 / #计算\n分析 / Analysis / 必修 / 共同\n核心课程｜导论"]))
        try expect(courses.count == 3 && courses[0].tracks == ["策略","计算"] && courses[0].note == "3 学分"
            && courses[1].shared && courses[1].tracks.isEmpty && courses[2].title == "导论" && courses[2].group == "核心课程",
            "track tags separated from credit notes and shared rows")
        try expect(catalog.admissions[p.id]?.groups.count == 2,"cohorts")
        try expect(ChanceBand(0.70) == .mid && ChanceBand(0.40) == .mid && ChanceBand(0.701) == .high &&
                   ChanceBand(0.399) == .low,"rate boundaries")
        let rounds = IntakeDate.list(.object(["rounds":.array([
            .strings(["name":"第二轮","deadline":"2027-02-21"]),.strings(["name":"第一轮","deadline":"2027-01-13"]),
            .strings(["name":"错误日期","deadline":"2027-02-29"])])]))
        try expect(rounds.count == 2 && rounds[0].label == "第一轮","older round format sorted and date checked")
        try expect(IntakeDate.list(.strings(["deadline_at":"2028-02-29"])).count == 1,"single leap day")
        let dates = IntakeDate.list(.object(["events":.array([
            .strings(["date":"2027-01-01","kind":"decision"]),.strings(["date":"2027-01-02","kind":"recommendation"]),
            .strings(["date":"2027-01-03","kind":"deadline"]),.strings(["date":"2027-01-03","kind":"deadline"])])]))
        try expect(dates.count == 3 && IntakeDate.upcoming(dates,review:false,day:"2027-01-01")?.date == "2027-01-03"
            && IntakeDate.upcoming(dates,review:true,day:"2027-01-01") == nil,"only verified application deadlines")
        let baseline = Admission(.object(["programmeRatio":.object(["year":.text("2024"),"ratio":.text("6:1"),
            "applications":.count(96),"intake":.count(16)]),"groups":.array([])]))
        try expect(baseline.defaultGroup == nil && baseline.ratio?.intake == 16 && baseline.overview?.value == "6:1",
                   "applications per entrant stays separate from admission rate")
        let yearly = Admission(.object(["groups":.array([.object(["label":.text("全部"),
            "rows":.array([.object(["year":.text("2024"),"totalEnrolment":.count(290)]),
                           .object(["year":.text("2025"),"totalEnrolment":.count(310)])])])])]))
        try expect(yearly.defaultGroup?.latest == nil && yearly.defaultGroup?.series?.points.last?.n == 310 &&
                   yearly.overview?.caption.contains("在读总数") == true,"enrolment-only series")
        let suppressed = Annual(.object(["applications":.count(180),"offers":.text("<5"),
                                         "outcome":.text("*")]),record:.strings(["offerLabel":"无条件录取"]))
        try expect(suppressed.rate == nil && suppressed.summary.contains("无条件录取 <5") &&
                   suppressed.summary.contains("未披露"),"source limits stay visible")
        let published = Annual(.object(["publishedRate":.number(0.23),"applications":.count(80),"offers":.count(8)]),
                               group:.strings(["rateLabel":"原表录取比例","outcomeLabel":"名额"]))
        try expect(published.rate == 0.23 && published.rateLabel == "原表录取比例" && published.outcomeLabel == "名额",
                   "group labels override report defaults and published values take precedence")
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
        if CommandLine.arguments.count > 2 {
            let large = Library(url:URL(fileURLWithPath:CommandLine.arguments[2]))
            let begin = Date()
            let data = try await large.load()
            let loaded = Date()
            try expect(data.programs.count == 10_200 && data.admissions.count == 1_110,"large dataset")
            let filtered = await large.match(data,Facets(region:"英国"),"金融 科技")
            let search = Int(-loaded.timeIntervalSinceNow * 1000)
            try expect(filtered.programs.count == 600,"region plus keywords on large dataset")
            try expect(try await large.localDetail(data.programs[5000])?.lessons.count == 6,"lazy detail on large dataset")
            print("PASS large sample load \(Int(loaded.timeIntervalSince(begin)*1000)) ms, search \(search) ms")
        }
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
        let restored = Cloud(product:product,cache:vault,network:service)
        try expect(try await restored.restore()?.id == a.id,"sign in survives relaunch")
        var isolated = product
        isolated.api = "https://config.invalid"
        let separate = MemoryVault()
        try separate.save(try vault.read() ?? Data())
        do {
            _ = try await Cloud(product:isolated,cache:separate,network:service).restore()
            throw Issue.incomplete
        } catch Issue.expired {}
        try expect(try separate.read() == nil,"session cannot cross deployments")
        await service.outages(true)
        do { _ = try await cloud.restore(); throw Issue.incomplete } catch Issue.connectivity {}
        try expect(try vault.read() != nil,"transport failure does not clear login")
        await service.outages(false)
        await service.disable()
        do { try await cloud.recheck(a); throw Issue.incomplete } catch Issue.permission {}
        try expect(try vault.read() == nil,"disabled account cleared")
    }
}

#if canImport(CryptoKit)
private func checkReleases() throws {
    let privatePart = P256.Signing.PrivateKey()
    let verification = privatePart.publicKey.derRepresentation.base64EncodedString()
    let distribution = PhoneDistribution(verification:verification,channel:"mobile-test",product:"org.example.trial",path:"/test/v1")
    let bytes = Data("synthetic archive".utf8)
    let digest = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    let value = PhoneRelease(schema:1,channel:distribution.channel,product:distribution.product,version:"2.0.0",build:8,
                             minimum:17,size:bytes.count,sha256:digest,notes:"模拟更新")
    let body = try JSONEncoder().encode(value)
    let sig = try privatePart.signature(for:body).derRepresentation
    func envelope(_ data:Data) throws -> Data {
        try JSONEncoder().encode(["payload":data,"signature":sig])
    }
    let verified = try distribution.verify(envelope(body))
    try expect(verified == value,"signed update")
    try expect((try? distribution.verify(envelope(body + Data([32])))) == nil,"modified update")
    try expect((try? distribution.verify(Data(repeating:0,count:8193))) == nil,"oversize update")
    let other = PhoneDistribution(verification:verification,channel:"desktop",product:distribution.product,path:distribution.path)
    try expect((try? other.verify(envelope(body))) == nil,"incorrect channel")
    let root = URL(string:"https://content.example.invalid")!
    let url = try distribution.url(root:root,item:verified)
    try expect(url.path == "/test/v1/mobile-test/8-\(digest).ipa" && url.host == root.host && url.query == nil,"pinned update")
    let escaped = PhoneDistribution(verification:verification,channel:"../bad",product:distribution.product,path:"/test")
    try expect((try? escaped.url(root:root,item:nil)) == nil,"unsafe channel")
    let badRoot = URL(string:"http://other.invalid")!
    try expect((try? distribution.url(root:badRoot,item:verified)) == nil,"insecure update")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:file) }
    try bytes.write(to:file)
    try verified.verifyFile(file)
    for corrupt in [Data(),bytes+Data([0]),Data(repeating:1,count:bytes.count)] {
        try corrupt.write(to:file)
        var rejected = false
        do { try verified.verifyFile(file) } catch { rejected = true }
        try expect(rejected,"wrong file")
    }
    print("PASS signed mobile update, pinned channel and altered package rejection")
}
#endif
