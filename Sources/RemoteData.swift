import Foundation

extension Cloud {
    private func head(_ who:Account) async throws -> (Int,String) {
        let v = try await request(who,"state",.object([:]))
        guard let n = v["total"].int, (1...60000).contains(n), !v["latest_updated_at"].string.isEmpty
        else { throw Issue.incomplete }
        return (n,v["latest_updated_at"].string)
    }
    func refresh(_ who:Account, library:Library, data:Catalog) async throws -> Catalog {
        let start = try await head(who)
        let (n,stamp) = start
        if n == data.programs.count, stamp == data.stamp { return data }
        if n >= data.programs.count, !data.stamp.isEmpty {
            do {
                let rows = try await request(who,"changes",.strings(["since_at":data.stamp])).array
                if !rows.isEmpty, rows.count < 500, Set(rows.map { $0["id"].string }).count == rows.count {
                    let delta = try await library.apply(rows,to:data,full:false,count:n,stamp:stamp)
                    guard try await head(who) == start else { throw Issue.conflict }
                    return delta
                }
            } catch Issue.incomplete {} catch let e as HTTPFailure where e.status == 404 {}
        }
        var all = [Value]()
        while all.count < n {
            try Task.checkCancellation()
            let v = try await request(who,"page",.object(["page_offset":.count(all.count),"page_size":.count(1000)]))
            let items = v["items"].array
            guard v["total"].int == n, !items.isEmpty, items.count <= 1000, items.count + all.count <= n
            else { throw Issue.incomplete }
            all.append(contentsOf:items)
        }
        guard try await head(who) == start else { throw Issue.conflict }
        return try await library.apply(all,to:data,full:true,count:n,stamp:stamp)
    }
    func details(_ who:Account, programs:[Program]) async throws -> [Detail] {
        var found = [Detail]()
        for start in stride(from:0,to:programs.count,by:20) {
            try Task.checkCancellation()
            let batch = programs[start..<min(programs.count,start+20)]
            let ids = batch.map(\.id)
            let response = try await request(who,"details",.object(["project_ids":.array(ids.map(Value.text))]))
            let rows = response.array
            guard rows.count == ids.count, Set(rows.map { $0["id"].string }) == Set(ids) else { throw Issue.incomplete }
            for item in batch {
                guard let row = rows.first(where:{ $0["id"].string == item.id }),
                      (row["revision"].int ?? 0) >= item.revision else { throw Issue.incomplete }
                found.append(try Detail.make(item,row,teacher:who.teacher))
            }
        }
        return found
    }
    func updates(_ who:Account, program:String?, automatic:Bool, offset:Int = 0,
                 limit:Int = 50) async throws -> [Update] {
        guard who.teacher, offset >= 0, (1...150).contains(limit) else { throw Issue.permission }
        var query = ["select":"*","source_type":automatic ? "in.(guide_sync,project_sync)" : "eq.manual",
                     "order":"is_pinned.desc,updated_at.desc,id.asc","offset":String(offset),"limit":String(limit)]
        if let program { query["project_ids"] = try Update.contains(program) }
        let rows = try await request(who,"news",params:query)
        guard case let .array(list) = rows, list.allSatisfy({ !$0["id"].string.isEmpty }) else { throw Issue.incomplete }
        let updates = list.map(Update.init)
        if let program, !updates.allSatisfy({ $0.projects.contains(program) }) { throw Issue.incomplete }
        return updates
    }
    func write(_ who:Account, change:Change) async throws -> Update {
        guard who.teacher else { throw Issue.permission }
        let fields = try change.validated()
        try await recheck(who)
        var body = fields
        body["id"] = .text(change.id)
        let answer: Value
        do {
            answer = try await request(who,"news",.object(body),returning:true)
        } catch is CancellationError { throw CancellationError() }
          catch Issue.expired { throw Issue.expired }
          catch let failure as HTTPFailure where [400,401,403,422].contains(failure.status) { throw failure }
          catch {
            // An uncertain write is checked by id, never replayed with a new id.
            answer = try await request(who,"news",params:["id":"eq."+change.id,"select":"*"])
        }
        guard answer.array.count == 1, let row = answer.array.first, row["revision"].int == 1,
              row["created_by"].string == who.id, body.allSatisfy({ row[$0.key] == $0.value })
        else { throw Issue.message("保存结果待确认，请刷新项目动态核对。") }
        return Update(row)
    }
    func marks(_ who:Account, program:String) async throws -> Marks {
        guard who.teacher else { throw Issue.permission }
        let v = try await request(who,"cases",params:["select":"project_id,revision,payload","project_id":"eq."+program])
        guard case .array(let rows) = v, rows.count <= 1, rows.allSatisfy({ $0["project_id"].string == program })
        else { throw Issue.incomplete }
        return Marks(rows.first?["payload"]["records"].array ?? [])
    }
    func desk(_ who:Account,_ method:String, _ arguments:[String:Value] = [:]) async throws -> Value {
        guard who.teacher, ["get","save","record","list"].contains(method) else { throw Issue.permission }
        var body = arguments
        body["p_actor"] = .text(who.id)
        return try await request(who,"desk_"+method,.object(body))
    }
}

struct Update: Identifiable, Sendable {
    let raw:Value
    init(_ v:Value) { raw = v }
    var id:String { raw["id"].string }
    var projects:[String] { raw["project_ids"].array.map(\.string) }
    var date:String { raw["effective_at"].string.or(raw["verified_at"].string).or(String(raw["updated_at"].string.prefix(10))) }
    var important:Bool { raw["is_pinned"].bool || ["urgent","important"].contains(raw["priority"].string) }
    var visible:Bool { raw["status"].string == "published" }
    static func contains(_ id:String) throws -> String {
        guard !id.trimmed.isEmpty, id.rangeOfCharacter(from:.controlCharacters) == nil else { throw Issue.incomplete }
        let escaped = id.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        return "cs.{\"" + escaped + "\"}"
    }
}
struct Change:Sendable {
    static let subjects = ["项目更名","课程调整","录取难度","语言要求","申请时间","申请要求","学费与奖学金","其他变化"]
    let id = "manual-" + UUID().uuidString.lowercased()
    var program:Program
    var title = ""
    var text = ""
    var subject = "课程调整"
    var cycle = ""
    var observation = false
    var publish = false
    var source = ""
    var verified = Date()
    var effective:Date?
    var important = false
    func validated() throws -> [String:Value] {
        guard !program.id.isEmpty, (1...150).contains(title.trimmed.count), (1...5000).contains(text.trimmed.count)
        else { throw Issue.message("请完整填写标题和内容，标题至多 150 字，正文至多 5000 字。") }
        guard !(publish && observation) else { throw Issue.message("教师观察仅供内部查看。") }
        guard (!publish && source.trimmed.isEmpty) || source.trimmed.safeLink?.scheme == "https"
        else { throw Issue.message("请提供以 https 开头的官网依据。") }
        guard !publish || verified <= Date() else { throw Issue.message("核实时间不能晚于今天。") }
        return ["title":.text(title.trimmed),"body":.text(text.trimmed),"school":.text(program.school),"cycle":.text(cycle.trimmed),
                "category":.text((observation ? "教师观察 · " : "") + subject),"project_ids":.array([.text(program.id)]),
                "source":.text(source.trimmed),"verified_at":source.trimmed.isEmpty ? .null : .text(dayStamp(verified)),
                "effective_at":effective.map { .text(dayStamp($0)) } ?? .null,
                "priority":.text(important ? "important" : "normal"),"is_pinned":.flag(false),
                "status":.text(publish ? "published" : "draft")]
    }
}
struct Marks:Sendable {
    let values:[Double]
    init(_ rows:[Value]) {
        values = rows.filter { $0["outcome"].string == "admit" }.compactMap { $0["score"].double }
            .filter { (40...100).contains($0) }.sorted()
    }
    var mean:Double? { values.isEmpty ? nil : values.reduce(0,+) / Double(values.count) }
    var median:Double? {
        guard !values.isEmpty else { return nil }
        return (values[(values.count-1)/2] + values[values.count/2]) / 2
    }
    var line:Double? {
        guard values.count > 1, let first = values.first, let mean else { return nil }
        return (first + mean)/2
    }
}
