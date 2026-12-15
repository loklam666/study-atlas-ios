import UIKit

/// Always-available, low-memory print layout for devices where the optional
/// local stylesheet cannot finish. No account or internal fields enter here.
@MainActor
struct SimpleReport {
    let report:PublicReport
    private let area = CGRect(x:0,y:0,width:842,height:595)
    private let deep = UIColor(red:0.10,green:0.14,blue:0.21,alpha:1)
    private let accent = UIColor(red:0.78,green:0.22,blue:0.06,alpha:1)
    private let grey = UIColor(red:0.32,green:0.37,blue:0.45,alpha:1)
    private let ice = UIColor(red:0.929,green:0.949,blue:0.973,alpha:1)
    private var entries:[Value] { report.programs }
    private var indexes:Int { (entries.count+7)/8 }
    private var total:Int { 1 + indexes + entries.count }
    func render() throws -> Data {
        guard !entries.isEmpty else { throw Issue.incomplete }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String:Product.current.name + " · 选校手册"]
        return UIGraphicsPDFRenderer(bounds:area,format:format).pdfData { context in
            page(context,1)
            cover(context)
            for directory in 0..<indexes {
                page(context,directory+2)
                index(context,directory)
            }
            for (i,item) in entries.enumerated() {
                page(context,i+2+indexes)
                program(context,item,i)
            }
        }
    }
    private func label(_ string:String,_ box:CGRect,_ size:CGFloat,_ weight:UIFont.Weight = .regular,_ color:UIColor? = nil) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.lineSpacing = size * 0.21
        let font = UIFont.systemFont(ofSize:size,weight:weight)
        let attributes:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:color ?? deep,.paragraphStyle:style]
        (string as NSString).draw(with:box,options:[.usesLineFragmentOrigin,.usesFontLeading,.truncatesLastVisibleLine],
                                  attributes:attributes,context:nil)
    }
    private func block(_ box:CGRect,_ fill:UIColor,_ radius:CGFloat = 12) {
        fill.setFill(); UIBezierPath(roundedRect:box,cornerRadius:radius).fill()
    }
    private func page(_ context:UIGraphicsPDFRendererContext,_ index:Int) {
        context.beginPage()
        context.addDestination(withName:"p\(index)",at:CGPoint(x:0,y:0))
        block(area,.white,0)
        block(CGRect(x:28,y:553,width:786,height:0.8),ice,0)
        UIImage(named:"mark.png")?.draw(in:CGRect(x:28,y:560,width:20,height:20))
        label(report.mark,CGRect(x:54,y:563,width:640,height:17),10,.medium,grey)
        label("\(index) / \(total)",CGRect(x:760,y:562,width:60,height:19),11,.semibold,accent)
    }
    private func cover(_ context:UIGraphicsPDFRendererContext) {
        if let logo = UIImage(named:"wordmark.png") {
            logo.draw(in:CGRect(x:36,y:34,width:150,height:150*logo.size.height/logo.size.width))
        } else { label(Product.current.english,CGRect(x:36,y:42,width:300,height:26),15,.semibold,accent) }
        label("研究生",CGRect(x:36,y:132,width:370,height:52),32,.medium,accent)
        label("选校方案",CGRect(x:32,y:183,width:440,height:93),64,.bold)
        label(report.name,CGRect(x:36,y:304,width:348,height:72),25,.semibold)
        label([report.order,dayStamp()].joinedNonempty(),CGRect(x:36,y:414,width:326,height:30),14,.regular,grey)
        block(CGRect(x:414,y:103,width:390,height:355),ice,24)
        label("选校概况",CGRect(x:440,y:132,width:320,height:28),17,.bold)
        let schools = Set(entries.map { $0["row"]["学校中文名"].string })
        label("\(entries.count) 个项目   \(schools.count) 所院校",CGRect(x:440,y:177,width:345,height:45),23,.bold)
        let profile = Learner(values:report.profile.object)
        let byLevel = Dictionary(grouping:entries) { $0["position"].string }
        let counts = Choice.levels.compactMap { key -> String? in
            guard let rows = byLevel[key] else { return nil }
            return key + " " + String(rows.count)
        }
        label(([profile.label,profile.scores.joinedNonempty(),counts.joinedNonempty()]).joinedNonempty("\n\n"),
              CGRect(x:440,y:238,width:338,height:197),14,.regular,grey)
        let button = CGRect(x:36,y:476,width:146,height:41)
        block(button,deep)
        label("查看目录   →",CGRect(x:56,y:486,width:120,height:22),15,.medium,.white)
        context.setDestinationWithName("p2",for:button)
    }
    private func index(_ context:UIGraphicsPDFRendererContext,_ directory:Int) {
        label("选校项目总览",CGRect(x:30,y:19,width:450,height:42),24,.bold)
        label(report.order,CGRect(x:644,y:29,width:170,height:23),12,.medium,accent)
        let start = directory*8
        let count = min(entries.count-start,8)
        let gap = min(76,466/CGFloat(count))
        for j in 0..<count {
            let item = entries[start+j]
            let p = item["row"]
            let y = 72+gap*CGFloat(j)
            let number = 2+indexes+start+j
            let box = CGRect(x:28,y:y,width:786,height:gap-6)
            block(box,ice)
            label(item["position"].string,CGRect(x:39,y:y+13,width:68,height:24),11,.semibold,accent)
            label(p["学校中文名"].string,CGRect(x:114,y:y+7,width:172,height:gap-16),13,.semibold)
            label(p["项目中文名"].string.or(p["项目英文名"].string),CGRect(x:297,y:y+7,width:313,height:gap-16),13,.semibold)
            label(p["学院"].string,CGRect(x:623,y:y+7,width:129,height:gap-17),11,.regular,grey)
            label("P\(number)",CGRect(x:763,y:y+13,width:49,height:24),12,.bold,accent)
            context.setDestinationWithName("p\(number)",for:box)
        }
    }
    private func program(_ context:UIGraphicsPDFRendererContext,_ item:Value,_ index:Int) {
        let p = Program(item["row"].fields)
        let title = p.title
        label([p.school,p.faculty,item["position"].string].joinedNonempty(),CGRect(x:30,y:19,width:688,height:25),13,.semibold,accent)
        label(title,CGRect(x:29,y:48,width:700,height:40),title.count > 28 ? 17 : 23,.bold)
        label(p.english,CGRect(x:30,y:87,width:780,height:26),12,.medium,grey)
        let back = CGRect(x:730,y:17,width:83,height:24)
        label("← 目录",back,12,.semibold,accent)
        context.setDestinationWithName("p\(2+index/8)",for:back)
        if let link = p.link {
            let box = CGRect(x:730,y:51,width:83,height:23)
            label("官网 ↗",box,12,.semibold,accent)
            context.setURL(link,for:box)
        }
        block(CGRect(x:28,y:118,width:786,height:52),ice)
        label([p.duration,p["项目学费"],p["录取机制"],p["专业方向"]].joinedNonempty("    /    "),
              CGRect(x:42,y:130,width:752,height:33),12,.semibold)
        let lessons = Lesson.parse(p)
        let tracks = lessons.flatMap(\.tracks).unique.joinedNonempty("、")
        let pairs = [("项目分支",p["课程方向分栏"].or(tracks)),("申请时间",p["申请时间"]),
                     ("申请要求",p["申请要求"].or(p["项目摘要"])),("语言与标化",[p["语言要求"],p["标化考试要求"]].joinedNonempty()),
                     ("培养目标",p["培养目标"])].filter { !$0.1.isEmpty }
        let width:CGFloat = lessons.isEmpty ? 775 : 335
        let step = 355 / CGFloat(max(pairs.count,1))
        for (j,pair) in pairs.enumerated() {
            let y = 185+CGFloat(j)*step
            label(pair.0,CGRect(x:31,y:y,width:width,height:20),12,.bold,accent)
            label(pair.1,CGRect(x:31,y:y+21,width:width,height:step-23),11)
        }
        if !lessons.isEmpty {
            block(CGRect(x:385,y:184,width:429,height:32),deep)
            label("课程设置     \(min(lessons.count,16)) / \(lessons.count)",CGRect(x:398,y:191,width:406,height:24),13,.bold,.white)
            for (j,lesson) in lessons.prefix(16).enumerated() {
                let x:CGFloat = j%2 == 0 ? 389 : 607
                let y = 225 + CGFloat(j/2)*38
                label(lesson.title,CGRect(x:x,y:y,width:198,height:16),11,.semibold)
                label(lesson.english,CGRect(x:x,y:y+15,width:198,height:16),9,.regular,grey)
            }
        }
        if !p.id.isEmpty { label("ID " + p.id,CGRect(x:418,y:564,width:331,height:16),9,.regular,grey) }
    }
}
