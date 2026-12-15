#if ATLAS_PREVIEW && targetEnvironment(simulator)
import SwiftUI
import PDFKit

struct PreviewFlow:View {
    @Environment(Model.self) var model
    let data:Catalog
    let route = ProcessInfo.processInfo.environment["ATLAS_SCREEN"] ?? ""
    private var counts:Admission {
        let rows = [154,181,174,203,229].enumerated().map { i,count in
            Value.object(["year":.text(String(2021+i)),"totalEnrolment":.count(count)])
        }
        return Admission(.object(["groups":.array([.object(["label":.text("全日制"),"rows":.array(rows)])]),
            "source":.text("示例统计年表"),"note":.text("各年在读人数包括新生与继续就读的学生。")]))
    }
    private var ratio:Admission {
        Admission(.object(["programmeRatio":.object(["year":.text("2024"),"ratio":.text("6:1"),
            "applications":.count(96),"intake":.count(16),"url":.text("https://example.org/"),
            "note":.text("示例口径包含两个培养方向。")])]))
    }
    var body:some View {
        Group {
            if let p = data.byID["sample-00-00"] {
                switch route {
                case "compare": NavigationStack { Comparison(data:data) }
                case "college": NavigationStack { SchoolView(data:data,name:p.school,query:"",limits:Facets()) }
                case "rank": NavigationStack { RankingView(data:data) }
                case "admissions": NavigationStack { AdmissionsView(data:data) }
                case "calendar": PlanReview(data:data,dates:true)
                case "ratio","enrolment":
                    NavigationStack {
                        ScrollView {
                            StatisticsPanel(admission:route == "ratio" ? ratio : counts).padding(14)
                        }.background { CanvasBackground() }.sceneTitle(p.title)
                    }
                case "china":
                    if let a = data.admissions[p.id] {
                        NavigationStack {
                            ScrollView { StatisticsPanel(admission:a,preferChina:true).padding(14) }
                                .background { CanvasBackground() }.sceneTitle(p.title)
                        }
                    }
                case "detail","courses","stats","nightDetail","apply":
                    NavigationStack {
                        ProgramView(data:data,project:p,topic:route == "stats" ? .stats :
                                    (route == "courses" ? .courses : (route == "apply" ? .apply : .summary)))
                    }
                case "proof": Text("Validating").task { await verify() }
                default: MainTabs(data:data)
                }
            }
        }
    }
    static func signal() async {
        let name = ProcessInfo.processInfo.environment["ATLAS_SCREEN"] ?? ""
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter }) else { return }
        do {
            try await Task.sleep(for:.milliseconds(650))
            let folder = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            try "ready".write(to:folder.appendingPathComponent(name+".ready"),atomically:true,encoding:.utf8)
        } catch {}
    }
    @MainActor
    func verify() async {
        let path = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        var stage = "native"
        do {
            let native = try await model.generate(.pdf,original:model.plan,scores:false,glass:false,name:"示例 A")
            guard let pdf = PDFDocument(url:native.url),pdf.pageCount == 12,
                  (pdf.page(at:3)?.string ?? "").count > 10 else { throw Issue.incomplete }
            stage = "sheet"
            let sheet = try await model.generate(.excel,original:model.plan,scores:false,glass:false,name:"示例 A")
            guard try Data(contentsOf:sheet.url).starts(with:[0x50,0x4b]) else { throw Issue.incomplete }
            stage = "allowlist"
            let item = data.programs[0]
            var test = Plan()
            test.items = [Choice(item)]
            test.learner["deskKey"] = "excluded-key"
            test.learner["gpa"] = "3.789012"
            let row = Detail(program:item.merging(["顾问解析":"excluded-value"],revision:1),timing:.null)
            let report = try await PublicReport.make([row],plan:test,name:"Sample",scores:false,library:model.library)
            let serialized = try report.encoded()
            let contents = String(decoding:Data(base64Encoded:serialized) ?? Data(),as:UTF8.self)
            guard !contents.contains("excluded-"), !contents.contains("3.789012") else { throw Issue.incomplete }
            stage = "layout"
            let js = """
              window.OfflinePrint={setup:async()=>({pages:3}),page:async n=>{
                const sheet=document.body;sheet.textContent="Sheet "+n+" Sample Report 选校项目";
                return {width:1123,height:793,x:0,y:0,lines:1,links:[[0,0,100,20,(n+1)%3+1,""]]};
              }};true;
            """
            let output = try await PrintLayout(runtime:js,css:"body{margin:0;}").render(report) { _ in }
            stage = "links"
            guard let file = PDFDocument(data:output),file.pageCount == 3,
                  file.page(at:1)?.string?.contains("Sample") == true,
                  let jump = file.page(at:0)?.annotations.first?.action as? PDFActionGoTo,
                  jump.destination.page == file.page(at:1) else { throw Issue.incomplete }
            try "PASS PDF and spreadsheet, 9 projects, 12 pages, internal links, privacy".write(to:path.appendingPathComponent("proof.txt"),atomically:true,encoding:.utf8)
        } catch {
            try? ("FAIL " + stage + " " + String(describing:error).prefix(200)).write(to:path.appendingPathComponent("proof.txt"),atomically:true,encoding:.utf8)
        }
    }
}
#endif
