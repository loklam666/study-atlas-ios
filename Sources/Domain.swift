import Foundation

// A small value type at the data boundary. Credentials and private responses never
// participate in view identifiers, diagnostics, catalog indexes or exported rows.
enum Value: Codable, Sendable, Equatable {
    case object([String: Value]), array([Value]), text(String), number(Double), flag(Bool), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let s = try? c.decode(String.self) { self = .text(s) }
        else if let b = try? c.decode(Bool.self) { self = .flag(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let a = try? c.decode([Value].self) { self = .array(a) }
        else { self = .object(try c.decode([String: Value].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .text(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .flag(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    var string: String {
        switch self {
        case .text(let s): s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .number(let n): Int(exactly: n).map(String.init) ?? String(n)
        case .flag(let b): b ? "true" : "false"
        default: ""
        }
    }
    var bool: Bool { self == .flag(true) }
    var int: Int? { Int(string) }
    var double: Double? { Double(string).flatMap { $0.isFinite ? $0 : nil } }
    var array: [Value] { if case let .array(a) = self { return a }; return [] }
    var object: [String: Value] { if case let .object(o) = self { return o }; return [:] }
    var fields: Fields {
        object.compactMapValues { v in
            switch v { case .array, .object: return nil; default: return v.string }
        }
    }
    subscript(key: String) -> Value { object[key] ?? .null }
    static func strings(_ f: Fields) -> Value { .object(f.mapValues(Value.text)) }
    static func count(_ n: Int) -> Value { .number(Double(n)) }
    static func decode(_ data: Data) throws -> Value { try JSONDecoder().decode(Self.self, from: data) }
}
typealias Fields = [String: String]
extension Dictionary where Key == String, Value == String {
    func val(_ key: String) -> String { (self[key] ?? "").trimmed }
    mutating func put(_ key: String, _ text: String) {
        self[key] = text.trimmed.isEmpty ? nil : text.trimmed
    }
}
extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func or(_ alternative: @autoclosure () -> String) -> String { trimmed.isEmpty ? alternative() : self }
    var lines: [String] {
        replacingOccurrences(of: "\\n", with: "\n").split(whereSeparator: \.isNewline)
            .map { String($0).trimmed }.filter { !$0.isEmpty }
    }
    var indexed: String {
        folding(options: [.caseInsensitive,.diacriticInsensitive,.widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
    var safeLink: URL? {
        guard let c = URLComponents(string: trimmed), ["https","http"].contains(c.scheme?.lowercased() ?? ""),
              !(c.host ?? "").isEmpty, c.user == nil, c.password == nil else { return nil }
        return c.url
    }
}
extension Sequence where Element == String {
    func joinedNonempty(_ glue: String = " · ") -> String { filter { !$0.trimmed.isEmpty }.joined(separator: glue) }
}
extension Array where Element: Hashable {
    var unique: [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}
enum Issue: LocalizedError, Sendable {
    case message(String), connectivity, configuration, expired, permission, incomplete, conflict, cancelled
    var errorDescription: String? {
        switch self {
        case .message(let s): s
        case .connectivity: "暂时连不上服务器。请检查网络后重试。"
        case .configuration: "服务配置暂不可用，请重试或联系管理员。"
        case .expired: "登录已过期，请重新登录。"
        case .permission: "所选身份尚未获授权或已停用。请核对登录端。"
        case .incomplete: "返回的资料不完整，请稍后重试。"
        case .conflict: "云端已有新版本，请先核对更改。"
        case .cancelled: "操作已取消。"
        }
    }
}
func humanError(_ error: Error) -> String {
    if let issue = error as? Issue { return issue.localizedDescription }
    if let failure = error as? HTTPFailure { return failure.localizedDescription }
    if error is CancellationError { return "操作已取消" }
    return "暂时无法完成操作，请稍后重试。"
}
enum Role: String, CaseIterable, Sendable, Codable {
    case teacher, student
    var title: String { self == .teacher ? "教师" : "学员" }
}
struct Account: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let email: String
    let role: Role
    let owner: Bool
    var teacher: Bool { role == .teacher }
    var scope: String { role.rawValue + "-" + id }
}
struct Program: Identifiable, Sendable, Hashable {
    let id: String
    let fields: Fields
    let school: String
    let title: String
    let search: String
    let rank: Int
    let revision: Int
    init(_ input: Fields, revision: Int = 0, aliases: Fields = [:], standings:[String:[String:Int]] = [:],terms:String? = nil) {
        var f = input
        let labels = standings[Self.canonical(f.val("学校中文名"))]
        let year = f.val("QS年份").replacingOccurrences(of:"QS",with:"").trimmed
        let explicit = Self.ranking(f.val("QS2027排名"))
        let previous = year.isEmpty || year == Product.current.season ? Self.ranking(f.val("QS排名")) : nil
        let actual = labels != nil ? labels?["qs"] : (explicit ?? previous)
        f["QS排名"] = actual.map { String($0) }
        f["QS2027排名"] = actual.map { String($0) }
        f["QS年份"] = actual == nil ? nil : ("QS" + Product.current.season)
        id = f.val("项目ID")
        fields = f
        let raw = f.val("学校中文名")
        school = Self.canonical(raw)
        title = f.val("项目中文名").or(f.val("项目英文名"))
        self.revision = revision
        rank = Self.ranking(f.val("QS2027排名").or(f.val("QS排名"))) ?? Int.max
        let index = [school,raw,aliases[school] ?? "", f.val("学校英文名"),title,f.val("项目英文名"),
                     f.val("学院"),f.val("专业方向"),f.val("标签"),f.val("项目曾用名"),id]
        search = terms.flatMap { $0.isEmpty ? nil : $0 } ?? index.joined(separator: " ").indexed
    }
    static func canonical(_ name: String) -> String {
        Product.current.schoolNames[name.trimmed] ?? name.trimmed
    }
    static func ranking(_ text: String) -> Int? {
        let raw = text.drop(while: { "#= ".contains($0) })
        guard let i = Double(raw).flatMap({ Int(exactly:$0) }), i > 0, i <= 3000 else { return nil }
        return i
    }
    subscript(key: String) -> String { fields.val(key) }
    var english: String { self["项目英文名"] }
    var region: String { self["区域"] }
    var faculty: String { self["学院"].or("学院待补充") }
    var group: String { self["院校分组"] }
    var duration: String { [self["项目时长"],self["入学时间"]].joinedNonempty() }
    var link: URL? { self["项目官网"].safeLink }
    func merging(_ values: Fields, revision rev: Int) -> Self {
        var incoming = values
        // Campus-level rankings are resolved once by the catalog, not by older detail payloads.
        for k in ["QS排名","QS年份","QS2027排名","US News排名"] { incoming.removeValue(forKey:k) }
        return Self(fields.merging(incoming) { _, b in b }, revision: rev)
    }
    static func <(a: Self, b: Self) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        if a.school != b.school { return a.school < b.school }
        if a.title != b.title { return a.title < b.title }
        return a.id < b.id
    }
    static func ==(a: Self,b: Self) -> Bool { a.id == b.id && a.revision == b.revision && a.fields == b.fields }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
struct Lesson: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let english: String
    let group: String
    let tracks: [String]
    let shared: Bool
    let note: String
    private static func common(_ s:String) -> Bool {
        ["共同","共同要求","共同核心","共同课程","共通要求","项目共同要求","全部","所有方向","全部方向",
         "共同培养路径","all","all tracks","all track"].contains(s.trimmed.lowercased())
    }
    static func declared(_ p:Program) -> [String] {
        p["课程方向分栏"].lines.flatMap {
            $0.components(separatedBy:CharacterSet(charactersIn:";；"))
        }.map {
            $0.replacingOccurrences(of:#"\s*[（(]\s*\d+\s*[）)]\s*$"#,with:"",options:.regularExpression).trimmed
        }.filter { !$0.isEmpty && !common($0) }.unique
    }
    static func parse(_ p: Program) -> [Lesson] {
        let offered = declared(p)
        return p["课程列表"].lines.enumerated().compactMap { n, line in
            let items = line.components(separatedBy:" / ").map(\.trimmed)
            guard var title = items.first else { return nil }
            let english = items.count >= 2 ? items[1] : ""
            var type = items.count >= 3 ? items[2] : ""
            if items.count == 1, title.hasPrefix("核心课程｜") || title.hasPrefix("选修课程｜"),
               let sep = title.firstIndex(of:"｜") {
                type = String(title[..<sep])
                title = String(title[title.index(after:sep)...]).trimmed
            }
            guard !title.isEmpty || !english.isEmpty else { return nil }
            // Direction tags, credit values and comments may all follow the course type.
            // Keep comments as text, and never put them in the direction selector.
            let tail = items.dropFirst(3)
            var tagged = [String]()
            var shared = common(type)
            let exact = Set(offered)
            for part in tail {
                if part.contains("#") {
                    for tag in part.components(separatedBy:"#").map(\.trimmed) where !tag.isEmpty {
                        if common(tag) { shared = true }
                        else { tagged.append(tag) }
                    }
                } else if common(part) { shared = true }
                else if exact.contains(part) { tagged.append(part) }
            }
            if tagged.isEmpty && !shared && !offered.isEmpty {
                let info = items.dropFirst(2).joined(separator:" ")
                tagged = offered.filter { info.localizedCaseInsensitiveContains($0) }
            }
            let tracks = tagged.unique
            let notes = tail.filter { !$0.isEmpty && !$0.contains("#") && !common($0) && !tracks.contains($0) && $0 != type }
            return Lesson(id:n,title:title.or(english),english:title.isEmpty ? "" : english,group:type,
                          tracks:tracks,shared:shared || tracks.isEmpty,note:notes.unique.joinedNonempty())
        }
    }
}
struct Detail: Sendable {
    let program: Program
    let timing: Value
    var events:[IntakeDate] { IntakeDate.list(timing) }
    var needsReview:Bool { timing["deadline_needs_review"].bool }
    var season:String { program["申请周期"].or(timing["deadline_season"].string) }
    var lessons: [Lesson] { Lesson.parse(program) }
    static func make(_ summary: Program, _ row: Value, teacher: Bool) throws -> Self {
        let body = row["payload"] == .null ? row["fields"] : row["payload"]
        guard row["id"].string.or(summary.id) == summary.id,
              body["项目ID"].string.or(summary.id) == summary.id, !body.object.isEmpty else { throw Issue.incomplete }
        let f = body.fields.filter { k, _ in
            !k.lowercased().hasPrefix("case_") && !k.contains("案例") &&
            (teacher || (k != "顾问解析" && !k.lowercased().hasPrefix("advisor_")))
        }
        return Self(program:summary.merging(f,revision:row["revision"].int ?? 0),
                    timing:body["申请截止日期结构化"])
    }
}
struct School: Sendable, Identifiable {
    let name: String
    let english: String
    let region: String
    let qs: Int?
    let national: Int?
    let the: Int?
    let ids: [String]
    let faculties: [String]
    var id: String { name }
}
struct Annual: Identifiable, Sendable {
    let year: String
    let applications: Int?
    let offers: Int?
    let outcome: Int?
    let enrolled: Int?
    let rate: Double?
    let note: String
    let rateLabel: String
    let applicationLabel: String
    let outcomeLabel: String
    let offerLabel: String
    let periodLabel: String
    let figures: [(label:String,value:String)]
    let url: URL?
    var id: String { year }
    init(_ v: Value, record:Value = .null, group:Value = .null) {
        func label(_ key:String,_ fallback:String) -> String {
            group[key].string.or(record[key].string).or(fallback)
        }
        func count(_ key:String) -> Int? { v[key].int.flatMap { $0 < 0 ? nil : $0 } }
        year = v["year"].string
        applications = count("applications")
        offers = count("offers")
        outcome = count("outcome")
        enrolled = count("totalEnrolment")
        note = v["note"].string
        url = v["sourceUrl"].string.safeLink
        applicationLabel = v["applicationLabel"].string.or(label("applicationsLabel","申请"))
        offerLabel = label("offerLabel","Offer 数")
        outcomeLabel = label("outcomeLabel","入学人数")
        rateLabel = label("rateLabel","Offer 率")
        periodLabel = label("periodLabel","")
        if v["hideRate"].bool { rate = nil }
        else if let r = v["publishedRate"].double, (0...1).contains(r) { rate = r }
        else if let n = applications, n > 0, let m = offers, (0...n).contains(m) { rate = Double(m)/Double(n) }
        else { rate = nil }
        // Preserve disclosure limits and ranges verbatim. These strings never enter calculations.
        let labels = [("applications",applicationLabel),("offers",offerLabel),("acceptances","接受 Offer"),
                      ("outcome",outcomeLabel),("totalEnrolment","在读总数")]
        figures = labels.compactMap { key,title -> (String,String)? in
            let raw = v[key].string
            guard !raw.isEmpty else { return nil }
            return (title,raw == "*" ? "未披露（*）" : raw)
        }
    }
    var summary:String { figures.map { $0.label + " " + $0.value }.joinedNonempty() }
    var highlight:(label:String,value:String)? {
        if let rate { return (rateLabel,percent(rate)) }
        if let enrolled { return ("在读总数",String(enrolled)) }
        return figures.first
    }
}
struct IntakeRatio: Sendable {
    let year:String
    let ratio:String
    let applications:Int
    let intake:Int
    let note:String
    let url:URL?
    init?(_ v:Value) {
        guard let applied = v["applications"].int, applied >= 0,
              let admitted = v["intake"].int, admitted > 0, !v["ratio"].string.isEmpty else { return nil }
        year = v["year"].string
        ratio = v["ratio"].string
        applications = applied
        intake = admitted
        note = v["note"].string
        url = v["url"].string.safeLink
    }
}
struct Cohort: Identifiable, Sendable {
    let id: Int
    let name: String
    let values: [Annual]
    var latest: Annual? { values.last { $0.rate != nil } }
    struct Count: Identifiable, Sendable {
        let id: String
        let n: Int
    }
    var series: (label:String,points:[Count])? {
        guard latest == nil, let end = values.last else { return nil }
        let fields:[(String, KeyPath<Annual,Int?>)] = [
            (end.applicationLabel,\.applications),("在读总数",\.enrolled),
            (end.outcomeLabel,\.outcome),(end.offerLabel,\.offers)
        ]
        for (label,field) in fields {
            let points = values.compactMap { row in row[keyPath:field].map { Count(id:row.id,n:$0) } }
            if points.count > 1 { return (label,points) }
        }
        return nil
    }
}
struct Admission: Sendable {
    let source: String
    let link: URL?
    let note: String
    let groups: [Cohort]
    let ratio: IntakeRatio?
    init(_ record: Value) {
        source = record["source"].string
        link = record["url"].string.safeLink
        note = record["note"].string
        ratio = IntakeRatio(record["programmeRatio"])
        groups = record["groups"].array.enumerated().map { i,g in
            let rows = g["rows"].array.map { Annual($0,record:record,group:g) }.sorted { $0.year < $1.year }
            return Cohort(id:i,name:g["label"].string,values:rows)
        }.filter { !$0.values.isEmpty }
    }
    var defaultGroup: Cohort? { groups.first(where: { $0.name.hasPrefix("全体") }) ?? groups.first }
    var overview:(caption:String,value:String)? {
        if let group = defaultGroup, let row = group.latest ?? group.values.last, let metric = row.highlight {
            return ([row.year,group.name,metric.label].joinedNonempty(),metric.value)
        }
        if let ratio { return ([ratio.year,"申请与入学比"].joinedNonempty(),ratio.ratio) }
        return nil
    }
}
enum ChanceBand: String {
    case high, mid, low
    init(_ rate: Double) { self = rate > 0.70 ? .high : (rate >= 0.40 ? .mid : .low) }
}
func percent(_ number: Double) -> String { number.formatted(.percent.precision(.fractionLength(0...1))) }
func dayStamp(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
    return f.string(from:date)
}

struct IntakeDate:Hashable,Sendable {
    let date:String
    let label:String
    let kind:String
    let context:String
    let clock:String
    static func valid(_ day:String) -> Bool {
        let parts = day.split(separator:"-")
        guard parts.count == 3, parts.map(\.count) == [4,2,2],
              let y = Int(parts[0]), (2000...2199).contains(y),
              let m = Int(parts[1]), (1...12).contains(m),
              let d = Int(parts[2]), d > 0 else { return false }
        let leap = y%4 == 0 && (y%100 != 0 || y%400 == 0)
        return d <= [31,leap ? 29 : 28,31,30,31,30,31,31,30,31,30,31][m-1]
    }
    var finalDay:Bool {
        guard kind == "deadline" else { return false }
        let s = label.lowercased()
        let nonDeadlines = ["建议","通知","公布","奖学金","审理","缴费","押金","决定","推荐信","材料补交","开放","审核",
                           "deposit","decision","scholarship","recommend","review","opens"]
        return !nonDeadlines.contains { s.contains($0) }
    }
    static func list(_ v:Value) -> [Self] {
        let defaults = ["open":"开放申请","deadline":"申请截止","recommendation":"建议递交","decision":"公布结果",
                        "document":"材料截止","review":"开始审理","scholarship":"奖学金"]
        var values = v["events"].array.compactMap { event -> Self? in
            let day = event["date"].string
            guard valid(day) else { return nil }
            let kind = event["kind"].string
            let name = event["label"].string.or(defaults[kind] ?? "相关日期")
            let context = [event["season"].string,event["batch"].string].filter { !$0.isEmpty && !name.contains($0) }.joinedNonempty()
            let time = event["time"].string
            let zone = event["timezone"].string.or(v["timezone"].string)
            return Self(date:day,label:name,kind:kind,context:context,clock:time.isEmpty ? "" : [time,zone].joinedNonempty(" "))
        }
        // Explicit events distinguish decisions, financial aid and submission dates.
        // Older records may have only named rounds or just one date.
        if values.isEmpty {
            values = v["rounds"].array.compactMap { row in
                let day = row["deadline"].string
                guard valid(day) else { return nil }
                return Self(date:day,label:row["name"].string.or("申请截止"),kind:"deadline",context:"",clock:"")
            }
            let single = v["deadline_at"].string
            if values.isEmpty && valid(single) {
                let time = v["deadline_time"].string
                values = [Self(date:single,label:"申请截止",kind:"deadline",context:"",
                    clock:time.isEmpty ? "" : [time,v["timezone"].string].joinedNonempty(" "))]
            }
        }
        var seen = Set<Self>()
        return values.filter { seen.insert($0).inserted }.sorted { ($0.date,$0.clock) < ($1.date,$1.clock) }
    }
    static func upcoming(_ items:[Self],review:Bool,day:String) -> Self? {
        review ? nil : items.first { $0.finalDay && $0.date >= day }
    }
}
