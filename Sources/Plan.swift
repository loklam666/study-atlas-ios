import Foundation

struct Choice:Codable, Equatable, Sendable, Identifiable {
    static let levels = ["彩票","冲刺","匹配+冲刺","匹配","匹配+保底","保底","未标注"]
    private(set) var fields: Fields
    var id:String { fields.val("id") }
    var title:String { fields.val("cn").or(fields.val("en")).or(id) }
    var school:String { Program.canonical(fields.val("school")) }
    var position:String {
        get { fields.val("position").or("未标注") }
        set { fields.put("position",newValue == "未标注" ? "" : newValue) }
    }
    subscript(_ key:String) -> String {
        get { fields.val(key) }
        set { fields.put(key,newValue) }
    }
    mutating func edit(_ key:String,_ value:String) { fields[key] = value.isEmpty ? nil : value }
    mutating func finish() { fields = fields.mapValues(\.trimmed).filter { !$0.value.isEmpty } }
    init(_ p:Program) {
        fields = ["id":p.id,"cn":p.title,"en":p.english,"school":p.school,"region":p.region,"direction":p["专业方向"]]
            .filter{ !$0.value.isEmpty }
    }
    init(row:Value) throws {
        guard (1...256).contains(row["id"].string.count), row.object.allSatisfy({ pair in
            switch pair.value { case .text,.null: return true; default: return false }
        }) else { throw Issue.incomplete }
        fields = row.fields.filter { !$0.value.isEmpty }
        if fields["position"] == "未标注" { fields["position"] = nil }
    }
    func live(in catalog:Catalog) -> Program? {
        guard let p = catalog.byID[id], school.isEmpty || p.school == school else { return nil }
        return p
    }
    var slot:Int { Self.levels.firstIndex(of:position) ?? 99 }
}

struct Learner:Codable, Equatable, Sendable {
    static let info = [("name","姓名或代号"),("schoolName","本科院校"),("subject","专业"),("cycle","申请季")]
    static let tests = [("average","均分"),("gpa","GPA"),("ielts","雅思"),("toefl","托福"),
                        ("greV","GRE V"),("greQ","GRE Q"),("greAW","GRE AW"),
                        ("y1","大一"),("y2","大二"),("y3","大三"),
                        ("listening","听力"),("reading","阅读"),("writing","写作"),("speaking","口语")]
    var values: [String:Value] = [:]
    subscript(_ key:String) -> String {
        get { values[key]?.string ?? "" }
        set { values[key] = newValue.trimmed.isEmpty ? nil : .text(newValue) }
    }
    var name:String { self["name"] }
    var school:String {
        self["majorCode"].isEmpty ? self["schoolName"] : Product.current.homeUniversity.or(self["schoolName"])
    }
    var subject:String {
        self["majorCode"].isEmpty ? self["subject"].or(self["majorName"]) : self["majorName"].or(self["majorCode"])
    }
    var season:String { self["cycle"].or(self["applySeason"]) }
    var label:String { [school,subject,season].joinedNonempty() }
    var scores:[String] { Self.tests.compactMap { k,v in self[k].isEmpty ? nil : v + " " + self[k] } }
    var searchable:String { ([name,label] + scores).joined(separator:" ").indexed }
    func finished() throws -> Self {
        var data = values
        for (key,title) in Self.tests where !self[key].isEmpty {
            guard let n = Double(self[key]), n.isFinite, n >= 0 else { throw Issue.message("请检查\(title)，只填写数字。") }
            data[key] = .number(n)
        }
        for (key,_) in Self.info where !self[key].isEmpty {
            guard self[key].count <= 120 else { throw Issue.message("个人资料每项至多填写 120 个字。") }
            data[key] = .text(self[key])
        }
        if !data.isEmpty && self["deskKey"].isEmpty && self["studentId"].isEmpty {
            data["deskKey"] = .text(UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:""))
        }
        return Self(values:data)
    }
    func likeness(to other:Self) -> (Double,[String]) {
        var reasons = [String]()
        var weight = 0.0
        if (!subject.isEmpty && subject.indexed == other.subject.indexed) ||
            (!self["majorCode"].isEmpty && self["majorCode"] == other["majorCode"]) {
            weight += 8; reasons.append("同专业")
        }
        if !school.isEmpty && school.indexed == other.school.indexed {
            weight += 5; reasons.append("同院校")
        }
        let checkpoints:[(String,String,Double,Double)] =
            [("average","均分",5,5),("gpa","GPA",0.25,5),("ielts","雅思",0.5,2),("toefl","托福",6,2),
             ("greQ","GRE Q",4,2),("greV","GRE V",4,2)]
        for (key,label,limit,impact) in checkpoints {
            if let a = Double(self[key]), let b = Double(other[key]), abs(a-b) <= limit {
                weight += impact * (1 - 0.6 * abs(a-b) / limit)
                let d = abs(a-b).formatted(.number.precision(.fractionLength(0...2)))
                reasons.append(label + (a == b ? "相同" : "相差 " + d))
            }
        }
        return (weight,reasons)
    }
}
struct Plan: Codable, Equatable, Sendable {
    var learner = Learner()
    var items = [Choice]()
    var sort = "schoolQs"
    init() {}
    init(json:Value) throws {
        guard json["v"].int == 1, case let .object(profile) = json["profile"],
              case let .array(list) = json["items"], list.count <= 5000,
              ["schoolQs","position"].contains(json["sort"].string) else { throw Issue.incomplete }
        learner = Learner(values:profile)
        items = try list.map { try Choice(row:$0) }
        guard Set(items.map(\.id)).count == items.count else { throw Issue.incomplete }
        sort = json["sort"].string
    }
    var json:Value {
        .object(["v":.count(1),"profile":.object(learner.values),"sort":.text(sort),
                 "items":.array(items.map { .strings($0.fields) })])
    }
    var empty:Bool { items.isEmpty && learner.values.isEmpty }
    var ids:Set<String> { Set(items.map(\.id)) }
    var orderLabel:String { sort == "position" ? "按项目定位" : "按院校及 QS 排名" }
    func ordered(_ c:Catalog) -> [Choice] {
        let locale = Locale(identifier:"zh_Hans_CN")
        return items.sorted { a,b in
            if sort == "position", a.slot != b.slot { return a.slot < b.slot }
            let x = a.live(in:c)
            let y = b.live(in:c)
            let xr = x?.rank ?? Int.max
            let yr = y?.rank ?? Int.max
            if xr != yr { return xr < yr }
            for (l,r) in [(x?.school ?? a.school,y?.school ?? b.school),(x?.faculty ?? "",y?.faculty ?? ""),
                          (x?.title ?? a.title,y?.title ?? b.title)] where l != r {
                return l.compare(r,locale:locale) == .orderedAscending
            }
            return false
        }
    }
    // Recreate each choice from the public catalog, never copy another person's identity or private notes.
    mutating func include(_ other:Self, from catalog:Catalog, ids:Set<String>, levels:Bool) {
        var existing = self.ids
        for item in other.items {
            guard ids.contains(item.id), !existing.contains(item.id), let p = item.live(in:catalog) else { continue }
            var clean = Choice(p)
            if levels { clean.position = item.position }
            existing.insert(item.id)
            items.append(clean)
        }
    }
}
struct Record:Identifiable, Equatable, Codable, Sendable {
    let id:String
    let at:String
    let kind:String
    let plan:Plan
    var day:String { String(at.prefix(10)) }
    var label:String {
        switch kind { case "manual":"手动留档"; case "pdf":"PDF 手册"; case "excel":"Excel 清单"; default:"历史版本" }
    }
    var json:Value {
        var f = plan.json.object
        f["kind"] = .text(kind); f["id"] = .text(id); f["at"] = .text(at)
        return .object(f)
    }
    init(plan:Plan,kind:String) throws {
        guard !plan.learner.name.isEmpty, !plan.items.isEmpty else { throw Issue.message("留档前请填写学员姓名或代号，并至少选一个项目。") }
        self.plan = plan; self.kind = kind
        id = UUID().uuidString.lowercased()
        at = ISO8601DateFormatter().string(from:Date())
    }
    init(json:Value) throws {
        plan = try Plan(json:json)
        id = json["id"].string; kind = json["kind"].string; at = json["at"].string
        guard !id.isEmpty, at.count >= 10, !plan.items.isEmpty else { throw Issue.incomplete }
    }
}

struct Revision:Sendable, Equatable {
    let value:Int
    let plan:Plan
    let date:String
    let conflict:Bool
    init(_ v:Value) throws {
        guard let rev = v["revision"].int, rev >= 0 else { throw Issue.incomplete }
        value = rev
        if rev == 0 && v["snapshot"] == .null { plan = Plan() }
        else { plan = try Plan(json:v["snapshot"]) }
        conflict = v["conflict"].bool
        date = String(v["updatedAt"].string.prefix(16)).replacingOccurrences(of:"T",with:" ")
    }
}
struct Desk: Codable, Sendable {
    var plan = Plan()
    var revision = 0
    var pending = Set<String>()
    var dirty = false
    var records = [Record]()
    var after = 0
    var before:Plan?
    var needsSync:Bool { dirty || !pending.isEmpty }
    mutating func add(_ r:Record) {
        if !records.contains(where:{ $0.id == r.id }) {
            records.insert(r,at:0)
            pending.insert(r.id)
        }
    }
    mutating func merge(_ remote:Revision, sent:Plan? = nil) -> Bool {
        if remote.value < revision { return false }
        if let sent, !remote.conflict, remote.plan == sent {
            revision = remote.value
            dirty = sent != plan
        } else if plan == remote.plan {
            revision = remote.value; dirty = false
        } else if remote.conflict || (dirty && revision != remote.value) {
            return false
        } else if !dirty {
            if !plan.empty { before = plan }
            plan = remote.plan; revision = remote.value
        }
        return true
    }
    mutating func importRecords(_ rows:[Value]) throws {
        var cursor = after
        var next = [Record]()
        var seen = Set(records.map(\.id))
        for row in rows {
            guard let seq = row["seq"].int, seq > cursor else { throw Issue.incomplete }
            let r = try Record(json:row["snapshot"])
            if seen.insert(r.id).inserted { next.append(r) }
            cursor = seq
        }
        records.append(contentsOf:next)
        records.sort { $0.at > $1.at }
        after = cursor
    }
}
