import SwiftUI
import WebKit
import PDFKit
import UniformTypeIdentifiers

enum OutputKind:String,CaseIterable { case pdf = "选校手册", excel = "Excel 清单" }
struct PublicReport:Sendable {
    static let allowed:Set<String> = Set(("项目ID 学校中文名 学校英文名 区域 学院 项目中文名 项目英文名 QS排名 专业方向 院校分组 入学时间 项目时长 " +
        "项目学费 语言要求 录取机制 项目官网 项目摘要 面试形式 申请时间 申请时间来源 申请要求 标化考试要求 " +
        "培养目标 课程设置说明 课程资料来源 课程官方来源 课程列表 课程方向分栏").components(separatedBy:" "))
    let name:String
    let order:String
    let profile:Value
    let programs:[Value]
    let media:[String:Value]

    static func make(_ rows:[Detail], plan:Plan, name:String,scores:Bool,library:Library) async throws -> PublicReport {
        guard !rows.isEmpty, rows.map(\.program.id) == plan.items.map(\.id) else { throw Issue.incomplete }
        var visible:Set<String> = ["schoolName","subject","majorName","majorCode","pathway"]
        if scores { visible.formUnion(Learner.tests.map(\.0)); visible.formUnion(["ieltsStatus","greStatus"]) }
        let profile = plan.learner.values.filter { visible.contains($0.key) && !$0.value.string.isEmpty && $0.value.string != "not_recorded" }
        var media = [String:Value]()
        var stored = [String:Int]()
        var records = [Value]()
        for (index,detail) in rows.enumerated() {
            try Task.checkCancellation()
            let p = detail.program
            let slot = stored[p.school] ?? stored.count
            if stored[p.school] == nil {
                stored[p.school] = slot
                if let badge = await library.logo(p.school) {
                    let type = badge.starts(with:[0x89,0x50,0x4e,0x47]) ? "png" : (badge.starts(with:[0xff,0xd8]) ? "jpeg" : "webp")
                    media["logo/\(slot)"] = .strings(["type":type,"data":badge.base64EncodedString()])
                }
            }
            var f = p.fields.filter { Self.allowed.contains($0.key) }
            if p.rank != Int.max { f["QS排名"] = String(p.rank) }
            for k in ["项目官网","课程资料来源","课程官方来源"] { f[k] = p[k].safeLink?.absoluteString ?? "" }
            var row = Value.strings(f).object
            if !detail.timing.object.isEmpty {
                row["申请截止日期结构化"] = .object(detail.timing.object.filter { ["events","rounds","deadline_text","cycle","intake","deadline_needs_review","deadline_season","deadline_type","deadline_at","timezone","deadline_time"].contains($0.key) })
            }
            records.append(.object(["row":.object(row),"position":.text(plan.items[index].position),"logo":.text(String(slot))]))
        }
        return Self(name:name.trimmed,order:plan.sort == "position" ? "按定位顺序" : "按院校 / QS顺序",
                    profile:.object(profile),programs:records,media:media)
    }
    func encoded() throws -> String {
        let input = Value.object(["studentName":.text(name),"date":.text(dayStamp()),"profile":profile,"sortLabel":.text(order),
                                  "projects":.array(programs),"art":.object(media)])
        return try JSONEncoder().encode(input).base64EncodedString()
    }
    var mark:String { Product.current.noticePrefix + name + Product.current.notice }
}

// The app is native. This ephemeral WebKit document reconciles an optional
// local print stylesheet with the web edition. No site credentials or network.
@MainActor
final class PrintLayout:NSObject, WKNavigationDelegate {
    private let web:WKWebView
    private var loaded = false
    private var failed = false
    private var initial = true
    private let runtime:String
    private let css:String
    struct Jump {
        let from:Int
        let rect:CGRect
        let page:Int?
        let url:URL?
    }
    init(runtime:String,css:String) {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame:CGRect(x:0,y:0,width:1123,height:800),configuration:setup)
        self.runtime = runtime; self.css = css
        super.init()
        web.navigationDelegate = self
        web.isOpaque = true
        web.overrideUserInterfaceStyle = .light
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy) -> Void) {
        if initial, action.targetFrame?.isMainFrame == true,
           ["about","data"].contains(action.request.url?.scheme ?? "about") {
            initial = false; decisionHandler(.allow)
        } else { decisionHandler(.cancel) }
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { loaded = true }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { failed = true }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { failed = true }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { failed = true }
    static var available:Bool { Bundle.main.url(forResource:"print",withExtension:"js") != nil }
    static func bundled() throws -> PrintLayout {
        guard let js = Bundle.main.url(forResource:"print",withExtension:"js"),
              let css = Bundle.main.url(forResource:"print",withExtension:"css") else { throw Issue.configuration }
        return try PrintLayout(runtime:String(contentsOf:js,encoding:.utf8),css:String(contentsOf:css,encoding:.utf8))
    }
    private func load() async throws {
        let csp = "default-src 'none'; img-src data: blob:; style-src 'unsafe-inline'; font-src data:; script-src 'none'; connect-src 'none'; form-action 'none'; base-uri 'none'"
        let doc = """
        <!doctype html><html lang="zh-CN"><head><meta charset="UTF-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="viewport" content="width=1123,initial-scale=1"><style>\(css)</style>
        </head><body></body></html>
        """
        web.loadHTMLString(doc,baseURL:nil)
        let limit = Date().addingTimeInterval(14)
        while !loaded {
            try Task.checkCancellation()
            if failed || Date() >= limit { throw Issue.message("未能启动排版，请重试或选择简洁手册。") }
            try await Task.sleep(for:.milliseconds(35))
        }
        _ = try await web.evaluateJavaScript(runtime)
    }
    private func bridge(_ expression:String,args:[String:Any]) async throws -> Value {
        try Task.checkCancellation()
        let result = try await web.callAsyncJavaScript(expression,arguments:args,in:nil,contentWorld:.page)
        guard let dictionary = result as? [String:Any], JSONSerialization.isValidJSONObject(dictionary) else { throw Issue.incomplete }
        let v = try Value.decode(JSONSerialization.data(withJSONObject:dictionary))
        guard v["failure"] == .null, !failed else { throw Issue.message("页面内容超出玻璃版的排版范围，请试用简洁手册。") }
        return v
    }
    func render(_ report:PublicReport, progress:(String)->Void) async throws -> Data {
        defer { web.stopLoading(); web.navigationDelegate = nil }
        try await load()
        let envelope = try report.encoded()
        let summary = try await bridge("return await window.OfflinePrint.setup(data);",args:["data":envelope])
        let n = report.programs.count
        guard let pages = summary["pages"].int, pages >= 1+n+(n+7)/8, pages <= 1+n*2 else { throw Issue.incomplete }
        let output = PDFDocument()
        var jumps = [Jump]()
        for index in 0..<pages {
            progress("排版 \(index+1) / \(pages)")
            try Task.checkCancellation()
            let info = try await bridge("return await window.OfflinePrint.page(pageIndex);",args:["pageIndex":index])
            guard let w = info["width"].double, let h = info["height"].double, (1100...1140).contains(w),
                  (780...824).contains(h), (info["lines"].int ?? 0) > 0 else { throw Issue.incomplete }
            let config = WKPDFConfiguration()
            config.rect = CGRect(x:info["x"].double ?? 0,y:info["y"].double ?? 0,width:w,height:h)
            let data = try await web.pdf(configuration:config)
            guard let part = PDFDocument(data:data), part.pageCount == 1, let page = part.page(at:0),
                  !(page.string ?? "").trimmed.isEmpty else { throw Issue.incomplete }
            // Strip WebKit's same-page about:blank links and restore real document destinations.
            for original in page.annotations where original.type == "Link" { page.removeAnnotation(original) }
            output.insert(page,at:index)
            let box = page.bounds(for:.mediaBox)
            let sx = box.width/w, sy = box.height/h
            for v in info["links"].array {
                let a = v.array
                guard a.count >= 6, let x = a[0].double, let y = a[1].double, let x2 = a[2].double, let y2 = a[3].double,
                      x2 > x, y2 > y else { continue }
                let rect = CGRect(x:box.minX+x*sx,y:box.maxY-y2*sy,width:(x2-x)*sx,height:(y2-y)*sy).intersection(box)
                guard !rect.isEmpty else { continue }
                jumps.append(Jump(from:index,rect:rect,page:a[4].int,url:a[5].string.safeLink))
            }
        }
        for move in jumps {
            guard let page = output.page(at:move.from) else { throw Issue.incomplete }
            let a = PDFAnnotation(bounds:move.rect,forType:.link,withProperties:nil)
            let border = PDFBorder(); border.lineWidth = 0; a.border = border
            if let to = move.page, to > 0, to <= pages, let target = output.page(at:to-1) {
                a.action = PDFActionGoTo(destination:PDFDestination(page:target,at:CGPoint(x:0,y:target.bounds(for:.mediaBox).maxY)))
            } else if let url = move.url { a.action = PDFActionURL(url:url) }
            else { continue }
            page.addAnnotation(a)
        }
        guard let data = output.dataRepresentation(), PDFDocument(data:data)?.pageCount == pages else { throw Issue.incomplete }
        return data
    }
}

extension PublicReport {
    func spreadsheet() throws -> Data {
        let fields = ["学校中文名","学校英文名","QS排名","项目中文名","项目英文名","学院","专业方向",
                      "入学时间","项目时长","项目学费","语言要求","标化考试要求","申请时间","申请要求","课程方向分栏","课程列表","项目官网","项目ID"]
        var matrix = [["定位"] + fields + ["用途"]]
        for p in programs {
            var row:[String] = [p["position"].string]
            for f in fields { row.append(p["row"][f].string) }
            row.append(mark)
            matrix.append(row)
        }
        return try Workbook.data(matrix)
    }
}
extension Model {
    func generate(_ kind:OutputKind, original:Plan, scores:Bool, glass:Bool, name:String) async throws -> Handout {
        guard !isExporting, let who = account, let catalog, !original.items.isEmpty else { throw Issue.incomplete }
        let epoch = accountEpoch
        guard original == plan, conflict == nil else { throw Issue.conflict }
        guard !name.trimmed.isEmpty else { throw Issue.message("请先填写学员姓名或代号。") }
        guard !who.teacher || original.learner.name == name else { throw Issue.conflict }
        let maxCount = kind == .pdf ? 100 : 500
        guard original.items.count <= maxCount else { throw Issue.message("本次导出最多支持 \(maxCount) 个项目，请分批处理。") }
        let ordered = original.ordered(catalog)
        let items = ordered.compactMap { $0.live(in:catalog) }
        guard items.count == ordered.count else { throw Issue.message("有项目已下架或院校变更，请先检查清单。") }
        progress = "核对项目信息"
        defer { if epoch == accountEpoch { progress = "" } }
        var checked = [Detail]()
        if !previews { try await cloud.recheck(who) }
        if previews {
            for p in items {
                guard let detail = try await library.localDetail(p) else { throw Issue.incomplete }
                checked.append(detail)
            }
        } else {
            checked = try await cloud.details(who,programs:items)
        }
        try Task.checkCancellation()
        guard epoch == accountEpoch, plan == original else { throw Issue.conflict }
        var printable = original
        printable.items = ordered
        let report = try await PublicReport.make(checked,plan:printable,name:name,scores:scores,library:library)
        progress = "准备文件"
        let bytes:Data
        if kind == .excel {
            bytes = try await Task.detached { try report.spreadsheet() }.value
        } else if glass {
            do {
                bytes = try await PrintLayout.bundled().render(report) { [weak self] stage in
                    if self?.accountEpoch == epoch { self?.progress = stage }
                }
            } catch is CancellationError { throw CancellationError() }
              catch { throw Issue.message("玻璃手册未能完成排版。请重试，或在导出设置中改用简洁版。") }
        } else { bytes = try SimpleReport(report:report).render() }
        try Task.checkCancellation()
        guard !bytes.isEmpty, accountEpoch == epoch, who == account, original == plan, conflict == nil else { throw Issue.conflict }
        if kind == .pdf {
            guard let document = PDFDocument(data:bytes), document.pageCount >= items.count+2,
                  document.pageCount <= 1+items.count*2 else { throw Issue.incomplete }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Report-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,
                                               attributes:[.protectionKey:FileProtectionType.complete])
        let clean = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(30))
        let file = folder.appendingPathComponent(Product.current.short+"_"+clean+"_"+kind.rawValue+"_"+dayStamp())
            .appendingPathExtension(kind == .pdf ? "pdf" : "xlsx")
        try bytes.write(to:file,options:[.atomic,.completeFileProtection])
        if who.teacher {
            do { try archive(original,kind:kind == .pdf ? "pdf" : "excel") }
            catch { try? FileManager.default.removeItem(at:file); throw error }
        }
        return Handout(url:file)
    }
}
struct ExportOptions:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    let kind:OutputKind
    let source:Plan
    @State private var includeScores = false
    @State private var glass = PrintLayout.available
    @State private var handout:Handout?
    @State private var note = ""
    @State private var job:Task<Void,Never>?
    var body:some View {
        NavigationStack {
            Form {
                Section("导出内容") {
                    KeyValue("学员",source.learner.name.or(model.account?.name ?? ""))
                    KeyValue("项目","\(source.items.count) 个")
                    KeyValue("排序",source.orderLabel)
                    if kind == .pdf {
                        if PrintLayout.available {
                            Picker("版式",selection:$glass) {
                                Text("玻璃手册").tag(true)
                                Text("简洁手册").tag(false)
                            }
                        }
                        if !source.learner.scores.isEmpty { Toggle("封面显示成绩",isOn:$includeScores) }
                    }
                }
                Section {
                    Text("仅导出可展示的项目资料。学员版不包含教师备注、案例明细和顾问解析。")
                    if model.teacher {
                        Text("成功生成后会在本账号留档一次。取消分享不影响已生成的记录。")
                    }
                    if kind == .pdf { Text("每个项目一页。课程较多时展示节选，可点链接核对官网。") }
                }.font(.footnote).foregroundStyle(.secondary)
                if !note.isEmpty { Section { Text(note).foregroundStyle(Color.brand) } }
                Section {
                    if job != nil {
                        HStack { ProgressView(); Text(model.progress.or("正在处理")) }
                        Button("停止生成",role:.cancel) { job?.cancel() }
                    } else {
                        Button {
                            note = ""
                            job = Task {
                                defer { job = nil }
                                do {
                                    let result = try await model.generate(kind,original:source,scores:includeScores,
                                        glass:glass,name:source.learner.name.or(model.account?.name ?? ""))
                                    handout = result
                                } catch is CancellationError { note = "已取消。" }
                                catch Issue.expired { dismiss(); await model.failure(Issue.expired) }
                                catch { note = humanError(error) }
                            }
                        } label: { Text("生成并选择保存位置").frame(maxWidth:.infinity) }
                    }
                }
            }.sceneTitle("导出" + kind.rawValue)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() }.disabled(job != nil) } }
                .interactiveDismissDisabled(job != nil)
                .sheet(item:$handout,onDismiss:{ dismiss() }) { value in
                    ShareDocument(url:value.url)
                }.onDisappear { job?.cancel() }
        }
    }
}
struct ShareDocument:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context) -> UIActivityViewController {
        let activity = UIActivityViewController(activityItems:[url],applicationActivities:nil)
        activity.completionWithItemsHandler = { _,_,_,_ in
            // Only this in-memory job's temporary share copy is ever removed.
            if url.deletingLastPathComponent().lastPathComponent.hasPrefix("Report-") {
                try? FileManager.default.removeItem(at:url)
            }
        }
        return activity
    }
    func updateUIViewController(_ uiViewController:UIActivityViewController,context:Context) {}
}
