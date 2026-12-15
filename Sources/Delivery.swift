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
                row["申请截止日期结构化"] = .object(detail.timing.object.filter { ["events","rounds","deadline_text","cycle","intake"].contains($0.key) })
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
