import Foundation
import SQLite3

struct Ranking: Sendable, Identifiable {
    var id: String { key + ":" + year.description }
    let key: String
    let year: Int
    var label: String { key == "usnews" ? "U.S. News" : key.uppercased() }
}

struct Catalog: Sendable {
    let programs: [Program]
    let byID: [String: Program]
    let schools: [School]
    let schoolIndex: [String: School]
    let admissions: [String: Admission]
    let aliases: Fields
    let standings: [String: [String: Int]]
    let rankings: [Ranking]
    let regions: [String]
    let groups: [String]
    let stamp: String
    let keywords: [String:String]
    let exactNames:[String:Set<String>]
    init(_ entries:[Program], stamp:String, aliases:Fields = [:], standings:[String:[String:Int]] = [:],
         admissions:[String:Admission] = [:], rankings:[Ranking] = []) throws {
        guard !entries.isEmpty, entries.allSatisfy({ !$0.id.isEmpty && !$0.school.isEmpty && !$0.title.isEmpty }),
              Set(entries.map(\.id)).count == entries.count else { throw Issue.incomplete }
        let sorted = entries.sorted(by: <)
        byID = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0) })
        programs = sorted
        self.aliases = aliases
        self.stamp = stamp
        self.standings = standings
        self.admissions = admissions
        self.rankings = rankings
        let grouped = Dictionary(grouping: sorted, by: \.school)
        let all = grouped.compactMap { name, rows -> School? in
            guard let first = rows.first else { return nil }
            let ranks = standings[name] ?? [:]
            return School(name:name,english:first["学校英文名"],region:first.region,
                          qs:standings[name] != nil ? ranks["qs"] : (first.rank == Int.max ? nil : first.rank),
                          national:first.region == "美国" ? ranks["us"] : nil,the:(ranks["qs"] == nil && ranks["us"] == nil) ? ranks["the"] : nil,
                          ids:rows.map(\.id),faculties:rows.map(\.faculty).unique.sorted())
        }.sorted { ($0.qs ?? Int.max,$0.name) < ($1.qs ?? Int.max,$1.name) }
        schools = all
        schoolIndex = Dictionary(uniqueKeysWithValues: all.map { ($0.name,$0) })
        let priority = ["英国","中国香港","新加坡","美国","澳大利亚","加拿大","中国澳门"]
        regions = all.map(\.region).unique.filter { !$0.isEmpty }.sorted { a,b in
            (priority.firstIndex(of:a) ?? 99, a) < (priority.firstIndex(of:b) ?? 99, b)
        }
        groups = Set(entries.map(\.group).filter { !$0.isEmpty }).sorted()
        var exact = [String:Set<String>]()
        for s in all {
            let shorts = (aliases[s.name] ?? "").split(separator:" ").map { String($0) }.filter {
                ($0.count < 7 && ($0.allSatisfy(\.isUppercase) || $0.allSatisfy({ !$0.isASCII })))
            }
            for alias in shorts + [s.name,s.english] where !alias.isEmpty { exact[alias.indexed,default:[]].insert(s.name) }
        }
        exactNames = exact
        keywords = Dictionary(uniqueKeysWithValues:all.map { ($0.name,[$0.name,$0.english,aliases[$0.name] ?? ""].joined().indexed) })
    }
    func nameMatches(_ name:String, _ query:String) -> Bool {
        query.isEmpty || (keywords[name] ?? "").contains(query.indexed)
    }
    func refreshed(_ entries:[Program], stamp:String) throws -> Self {
        try Self(entries,stamp:stamp,aliases:aliases,standings:standings,admissions:admissions,rankings:rankings)
    }
}

enum BrowseOrder: String, CaseIterable {
    case qs = "QS 排名", us = "全美排名", name = "院校名称", size = "项目最多"
}
struct Facets: Hashable, Sendable {
    var region = ""
    var group = ""
    var admission = ""
    var duration = ""
    var hasStats = false
    var order = BrowseOrder.qs
    var hasLimits: Bool { !group.isEmpty || !admission.isEmpty || !duration.isEmpty || hasStats }
    var count: Int { [!group.isEmpty,!admission.isEmpty,!duration.isEmpty,hasStats].filter{$0}.count }
    func matches(_ p:Program, _ data:Catalog) -> Bool {
        (region.isEmpty || region == p.region) && (group.isEmpty || group == p.group) &&
        (admission.isEmpty || admission == p["录取机制"]) &&
        (duration.isEmpty || p["项目时长"].contains(duration)) && (!hasStats || data.admissions[p.id] != nil)
    }
    func filter(_ all:[Program], in data:Catalog, query:String, school:String? = nil, faculty:String? = nil) -> [Program] {
        let parts = query.split(whereSeparator: \.isWhitespace).map { String($0).indexed }.filter { !$0.isEmpty }
        let schools = parts.compactMap { data.exactNames[$0] }
        let items = all.filter { p in
            if let school, p.school != school { return false }
            if let faculty, p.faculty != faculty { return false }
            if !schools.allSatisfy({ $0.contains(p.school) }) { return false }
            return matches(p,data) && parts.allSatisfy { p.search.contains($0) }
        }
        switch order {
        case .qs: return items
        case .name: return items.sorted { ($0.school,$0.title) < ($1.school,$1.title) }
        case .size: return items.sorted { (data.schoolIndex[$0.school]?.ids.count ?? 0) > (data.schoolIndex[$1.school]?.ids.count ?? 0) }
        case .us: return items.sorted { (data.schoolIndex[$0.school]?.national ?? Int.max) < (data.schoolIndex[$1.school]?.national ?? Int.max) }
        }
    }
}

struct Results: Sendable {
    var programs: [Program] = []
    var universities: [School] = []
    var counts: [String:Int] = [:]
    init() {}
    init(data:Catalog, filter:Facets, query:String, school:String? = nil, faculty:String? = nil) {
        if filter == Facets(), query.trimmed.isEmpty, school == nil, faculty == nil {
            programs = data.programs
            universities = data.schools
            return
        }
        let subset = school.flatMap { data.schoolIndex[$0]?.ids.compactMap { data.byID[$0] } } ?? data.programs
        programs = filter.filter(subset,in:data,query:query,school:school,faculty:faculty)
        for p in programs {
            if counts[p.school] == nil, let s = data.schoolIndex[p.school] { universities.append(s) }
            counts[p.school,default:0] += 1
        }
        if filter.order == .size {
            let table = counts
            universities.sort { (table[$0.name] ?? 0) > (table[$1.name] ?? 0) }
        }
    }
}

// Reader is never moved between executors. All reads use a read-only SQLite
// handle and parameters, including keys supplied by a remote program list.
private final class CatalogFile {
    private let handle: OpaquePointer
    init(_ url: URL) throws {
        var db: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard result == SQLITE_OK, let opened = db else {
            if let db { sqlite3_close(db) }
            throw Issue.configuration
        }
        handle = opened
    }
    deinit { sqlite3_close(handle) }
    func query(_ sql:String, _ value:String? = nil, _ handler:(OpaquePointer) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle,sql,-1,&stmt,nil) == SQLITE_OK, let stmt else { throw Issue.incomplete }
        defer { sqlite3_finalize(stmt) }
        if let value {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt,1,value,-1,transient) == SQLITE_OK else { throw Issue.incomplete }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try handler(stmt)
            case SQLITE_DONE: return
            default: throw Issue.incomplete
            }
        }
    }
    static func bytes(_ stmt: OpaquePointer, _ index:Int32) -> Data {
        guard let ptr = sqlite3_column_blob(stmt,index) else { return Data() }
        return Data(bytes:ptr,count:Int(sqlite3_column_bytes(stmt,index)))
    }
    func one(_ sql:String, _ key:String) throws -> Data {
        var result = Data()
        try query(sql,key) { result = Self.bytes($0,0) }
        return result
    }
}

actor Library {
    private var db: CatalogFile?
    private let location: URL?
    private var memory: Catalog?
    private var logos: [String:Data] = [:]
    private var readOrder: [String] = []
    private var cachedDetails: [String:Detail] = [:]
    init(url: URL? = Bundle.main.url(forResource:"catalog",withExtension:"sqlite")) { location = url }
    private func file() throws -> CatalogFile {
        if let db { return db }
        guard let location else { throw Issue.configuration }
        let file = try CatalogFile(location)
        db = file
        return file
    }
    func load() throws -> Catalog {
        if let memory { return memory }
        let r = try file()
        let meta = try Value.decode(r.one("SELECT data FROM metadata WHERE key=?", "index"))
        let aliases = meta["aliases"].fields
        let positions = meta["ranks"].object.mapValues { $0.object.compactMapValues(\.int) }
        let seasons = meta["rankings"].array.compactMap { item -> Ranking? in
            guard let year = item["year"].int else { return nil }
            return Ranking(key:item["key"].string,year:year)
        }
        var admissions: [String:Admission] = [:]
        try r.query("SELECT id, data FROM admissions") { stmt in
            let k = String(decoding:CatalogFile.bytes(stmt,0),as:UTF8.self)
            let d = try Value.decode(CatalogFile.bytes(stmt,1))
            admissions[k] = Admission(d)
        }
        var programs: [Program] = []
        programs.reserveCapacity(meta["total"].int ?? 0)
        let decode = JSONDecoder()
        try r.query("SELECT summary,terms FROM summaries") { stmt in
            let fields = try decode.decode(Fields.self,from:CatalogFile.bytes(stmt,0))
            programs.append(Program(fields,aliases:aliases,standings:positions,terms:String(decoding:CatalogFile.bytes(stmt,1),as:UTF8.self)))
        }
        guard meta["total"].int == programs.count else { throw Issue.incomplete }
        let value = try Catalog(programs,stamp:meta["stamp"].string,aliases:aliases,
                                standings:positions,admissions:admissions,rankings:seasons)
        memory = value
        return value
    }
    func match(_ data:Catalog, _ filter:Facets, _ q:String, _ school:String? = nil, _ faculty:String? = nil) -> Results {
        Results(data:data,filter:filter,query:q,school:school,faculty:faculty)
    }
    func localDetail(_ program:Program) throws -> Detail? {
        if let d = cachedDetails[program.id], d.program.revision >= program.revision, d.program.school == program.school {
            return d
        }
        let bytes = try file().one("SELECT detail FROM details WHERE id=?",program.id)
        guard !bytes.isEmpty else { return nil }
        let data = try Value.decode(bytes)
        guard (data["revision"].int ?? 0) >= program.revision, !data["fields"].object.isEmpty else { return nil }
        let d = try Detail.make(program,data,teacher:false)
        if cachedDetails.count >= 32, let id = readOrder.first {
            cachedDetails[id] = nil
            readOrder.removeFirst()
        }
        cachedDetails[program.id] = d
        readOrder.append(program.id)
        return d
    }
    func logo(_ name:String) -> Data? {
        if let d = logos[name] { return d }
        guard let data = try? file().one("SELECT bytes FROM icons WHERE key=?",name), !data.isEmpty else { return nil }
        if logos.count > 96 { logos.removeAll(keepingCapacity:true) }
        logos[name] = data
        return data
    }
    func ranking(_ selection:Ranking) throws -> [Value] {
        try Value.decode(file().one("SELECT data FROM metadata WHERE key=?",selection.id)).array
    }
    func apply(_ rows:[Value], to catalog:Catalog, full:Bool, count:Int, stamp:String) throws -> Catalog {
        var entries = full ? [String:Program]() : catalog.byID
        for item in rows {
            let v = full ? item : item["summary"]
            let id = v["项目ID"].string
            guard !id.isEmpty, full ? entries[id] == nil : id == item["id"].string else { throw Issue.incomplete }
            let fields = v.fields.filter { key,_ in Self.summaryKeys.contains(key) }
            entries[id] = Program(fields,revision:item["revision"].int ?? 0,aliases:catalog.aliases,standings:catalog.standings)
        }
        guard entries.count == count else { throw Issue.incomplete }
        return try catalog.refreshed(Array(entries.values),stamp:stamp)
    }
    static let summaryKeys:Set<String> = [
        "项目ID","学校中文名","学校英文名","区域","学院","项目中文名","项目英文名","QS排名","QS2027排名",
        "专业方向","标签","院校分组","入学时间","项目时长","项目学费","语言要求","录取机制",
        "项目官网","项目摘要","面试形式","录取机制说明","项目曾用名","QS总分","QS年份","US News排名"
    ]
}
