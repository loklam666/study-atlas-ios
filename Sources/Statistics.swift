import SwiftUI
import Charts

struct StatisticsPanel:View {
    let admission:Admission
    @State private var choice:Int?
    @State private var year:String?
    init(admission:Admission,preferChina:Bool = false) {
        self.admission = admission
        let first = preferChina ? admission.groups.first { $0.name.contains("中国") } : admission.defaultGroup
        _choice = State(initialValue:first?.id)
        _year = State(initialValue:first?.latest?.year)
    }
    private var picked:Cohort? { admission.groups.first { $0.id == choice } ?? admission.defaultGroup }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if let group = picked {
                if admission.groups.count > 1 {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:7) {
                            ForEach(admission.groups) { item in
                                Pill(item.name,group.id == item.id) { choice = item.id; year = item.latest?.year }
                            }
                        }
                    }
                }
                if let last = group.values.first(where:{ $0.year == year }) ?? group.values.last {
                    Plate("招生趋势","chart.xyaxis.line") {
                        HStack {
                            Text(group.name).font(.subheadline.weight(.medium)).foregroundStyle(Color.mutedInk)
                            Spacer()
                            Menu {
                                ForEach(group.values.reversed()) { v in
                                    Button(v.year) { year = v.year }
                                }
                            } label: {
                                Label(last.year,systemImage:"calendar").font(.subheadline.weight(.medium))
                            }
                        }
                        if let r = last.rate {
                            HStack(alignment:.firstTextBaseline,spacing:8) {
                                Text(percent(r)).font(.system(.largeTitle,design:.rounded,weight:.bold)).monospacedDigit()
                                Circle().fill(ChanceBand(r).color).frame(width:9,height:9)
                                Text(last.rateLabel).font(.subheadline.weight(.medium)).foregroundStyle(Color.mutedInk)
                            }
                        }
                        if group.values.compactMap(\.rate).count > 1 {
                            graph(group:group,last:last).id(group.id)
                        } else if let series = group.series {
                            countGraph(series.label,series.points,last.year).id(group.id)
                        }
                        Divider()
                        if !last.periodLabel.isEmpty { KeyValue(last.periodLabel,last.year) }
                        ForEach(last.figures.indices,id:\.self) { i in
                            KeyValue(last.figures[i].label,last.figures[i].value)
                        }
                        if last.rate == nil {
                            Text("本期仅展示原表数据，不推算录取率。").font(.caption).foregroundStyle(Color.mutedInk)
                        }
                        if !last.note.isEmpty { Text(last.note).font(.caption).foregroundStyle(Color.mutedInk) }
                        if let url = last.url { QuickLink(label:"查看当年来源",url:url) }
                    }
                }
                if group.values.count > 1 { rows(group) }
            }
            if let ratio = admission.ratio {
                Plate("申请与入学比","person.2",tone:.cobalt) {
                    HStack(alignment:.firstTextBaseline,spacing:12) {
                        Text(ratio.ratio).font(.system(.largeTitle,design:.rounded,weight:.bold)).monospacedDigit()
                        Text([ratio.year,"项目页口径"].joinedNonempty()).font(.subheadline).foregroundStyle(Color.mutedInk)
                    }
                    Divider()
                    KeyValue("申请人数",String(ratio.applications))
                    KeyValue("实际入学",String(ratio.intake))
                    Text("校方按实际入学人数公布此比例，不能据此推算 Offer 率。这一项与人群筛选相互独立。")
                        .font(.caption).lineSpacing(4).foregroundStyle(Color.mutedInk)
                    if !ratio.note.isEmpty { BodyLines(ratio.note) }
                    if let url = ratio.url { QuickLink(label:"查看项目原文",url:url) }
                }
            }
            if !admission.groups.isEmpty {
                Plate("统计口径","info.circle",tone:.cobalt) {
                    if !admission.source.isEmpty { Text(admission.source).font(.subheadline.weight(.medium)) }
                    if !admission.note.isEmpty { BodyLines(admission.note) }
                    if picked?.latest != nil {
                        Text("比例优先采用校方公布值，也可由相同口径的录取数与申请数计算。不同群体分开统计，仅供参考。")
                            .font(.caption).lineSpacing(4).foregroundStyle(Color.mutedInk)
                    }
                    if let url = admission.link { QuickLink(label:"查看数据来源",url:url) }
                }
            } else if admission.ratio == nil {
                Empty("暂无可展示的招生统计")
            }
        }
    }
    private func graph(group:Cohort,last:Annual) -> some View {
        Chart(group.values) { v in
            if let r = v.rate {
                LineMark(x:.value("年份",v.year),y:.value(v.rateLabel,r))
                    .foregroundStyle(Color.ember).lineStyle(StrokeStyle(lineWidth:2.6,lineCap:.round,lineJoin:.round))
                PointMark(x:.value("年份",v.year),y:.value(v.rateLabel,r))
                    .symbolSize(v.year == last.year ? 80 : 32).foregroundStyle(v.year == last.year ? Color.ink : .brand)
            }
        }
        .chartYScale(domain:0.0...1.0)
        .chartYAxis {
            AxisMarks(position:.leading,values:[0.0,0.25,0.5,0.75,1.0]) { tick in
                AxisGridLine().foregroundStyle(Color.ink.opacity(0.10))
                if let number = tick.as(Double.self) {
                    AxisValueLabel { Text(percent(number)).font(.caption2).foregroundStyle(Color.mutedInk) }
                }
            }
        }
        .chartXAxis {
            AxisMarks { mark in
                if let text = mark.as(String.self) {
                    AxisValueLabel { Text(String(text.prefix(4))).font(.caption2).foregroundStyle(Color.mutedInk) }
                }
            }
        }
        .chartXSelection(value:$year)
        .frame(height:166).padding(.top,7)
    }
    private func countGraph(_ label:String,_ points:[Cohort.Count],_ selected:String) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Color.cobalt)
            Chart(points) { row in
                BarMark(x:.value("年度",row.id),y:.value(label,row.n),width:.ratio(0.58))
                    .foregroundStyle(row.id == selected ? Color.cobalt : Color.cobalt.opacity(0.35))
                    .cornerRadius(4)
                    .annotation(position:.top) {
                        if row.id == selected { Text(String(row.n)).font(.caption2.weight(.semibold)).monospacedDigit() }
                    }
            }
            .chartXAxis {
                AxisMarks { tick in
                    if let key = tick.as(String.self) {
                        AxisValueLabel { Text(String(key.prefix(4))).font(.caption2) }
                    }
                }
            }
            .chartXSelection(value:$year)
            .chartYScale(range:.plotDimension(startPadding:0,endPadding:24))
            .frame(height:166)
        }
    }
    private func annualRow(_ v:Annual) -> some View {
        Button { year = v.year } label: {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(v.year).font(.subheadline.weight(.semibold))
                    Text(v.summary).font(.caption).foregroundStyle(Color.mutedInk)
                }
                Spacer()
                RateLabel(row:v)
            }.contentShape(Rectangle()).frame(minHeight:44)
        }.invisibleLink()
    }
    private func rows(_ group:Cohort) -> some View {
        Plate("历年数据","tablecells",tone:.cobalt) {
            ForEach(Array(group.values.reversed())) { v in
                annualRow(v)
                if v.year != group.values.first?.year { Divider() }
            }
        }
    }
}
struct DataView:View {
    let data:Catalog
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                NavigationLink(value:Screen.admissions) {
                    tile("招生统计","chart.xyaxis.line","\(data.admissions.count) 个项目","按院校筛选，查看申请、Offer 与入学人数",.brand)
                }.invisibleLink()
                NavigationLink(value:Screen.rankings) {
                    tile("院校排名","building.columns","\(data.rankings.count) 份榜单","QS、THE、软科与 U.S. News 历年数据",.cobalt)
                }.invisibleLink()
                Plate("Offer 率标记","circle.lefthalf.filled") {
                    ForEach([0.85,0.52,0.3],id:\.self) { rate in
                        HStack(spacing:10) {
                            Circle().fill(ChanceBand(rate).color).frame(width:9,height:9)
                            Text(rate > 0.7 ? "高于 70%" : (rate >= 0.4 ? "40% 至 70%（含边界）" : "低于 40%")).font(.subheadline)
                        }
                    }
                    Text("项目卡片优先展示全体申请人最近可用的校方数据。比例不能直接预测个人录取结果。")
                        .font(.caption).foregroundStyle(Color.mutedInk).lineSpacing(4)
                }
            }.padding(16)
        }.listCanvas().navigationTitle("数据")
    }
    func tile(_ name:String,_ icon:String,_ count:String,_ hint:String,_ tone:Color) -> some View {
        HStack(spacing:16) {
            Image(systemName:icon).font(.title2).foregroundStyle(tone)
                .frame(width:48,height:48).background(tone.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
            VStack(alignment:.leading,spacing:6) {
                Text(name).font(.title3.weight(.semibold))
                Text(count).font(.subheadline.weight(.medium)).foregroundStyle(tone)
                Text(hint).font(.caption).foregroundStyle(Color.mutedInk)
            }
            Spacer(minLength:0)
            Image(systemName:"chevron.right").font(.caption)
        }.padding(18).surface(22,strong:true)
    }
}
struct AdmissionsView:View {
    @Environment(Model.self) var model
    let data:Catalog
    @State private var name = ""
    @State private var search = ""
    @State private var rows = [Program]()
    @State private var groups:[String:Int] = [:]
    @State private var limit = 40
    @State private var onlyChina = false
    @State private var loading = true
    var body:some View {
        VStack(spacing:6) {
            SearchBar("查院校或项目",text:$search).padding(.horizontal,16)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    Pill("全部院校",name.isEmpty) { name = "" }
                    ForEach(data.schools.filter { groups[$0.id] != nil }) { s in
                        Button {
                            name = name == s.name ? "" : s.name
                        } label: {
                            HStack(spacing:8) {
                                BadgeImage(school:s.name,size:29)
                                VStack(alignment:.leading,spacing:2) {
                                    Text(s.name).font(.caption.weight(.semibold))
                                    Text("\(groups[s.name] ?? 0) 个项目").font(.caption2)
                                }.foregroundStyle(name == s.name ? Color.panel : Color.ink)
                            }.padding(.horizontal,10).frame(minHeight:50)
                                .background(name == s.name ? Color.ink : Color.panel.opacity(0.84),in:RoundedRectangle(cornerRadius:15))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal,16)
            }
            HStack {
                Text("\(rows.count) 个项目").font(.caption.weight(.semibold))
                Spacer()
                Toggle("有中国数据",isOn:$onlyChina).fixedSize().font(.caption).tint(Color.cobalt)
            }.padding(.horizontal,18).padding(.vertical,2)
            ScrollView {
                LazyVStack(spacing:10) {
                    if rows.isEmpty && !loading { Empty("没有符合条件的招生统计") }
                    ForEach(rows.prefix(limit)) { p in
                        if let a = data.admissions[p.id] {
                            NavigationLink {
                                ScrollView { StatisticsPanel(admission:a,preferChina:onlyChina).padding(14) }
                                    .listCanvas().sceneTitle(p.title).toolbar {
                                        ToolbarItem(placement:.topBarTrailing) {
                                            NavigationLink(value:Screen.program(p.id)) { Text("项目") }
                                        }
                                    }
                            } label: { admissionRow(p,a) }.invisibleLink()
                        }
                    }
                    More(current:$limit,total:rows.count)
                }.padding(.horizontal,14).padding(.bottom,16)
            }.scrollDismissesKeyboard(.interactively)
        }.background { CanvasBackground() }.sceneTitle("招生统计")
            .task(id:[search,name,String(onlyChina),data.stamp]) {
                let next = await Task.detached { [data,search,name,onlyChina] in
                    var counts = [String:Int]()
                    let programs = Facets(hasStats:true).filter(data.programs,in:data,query:search)
                    let result = programs.filter { p in
                        guard let a = data.admissions[p.id],
                              !onlyChina || a.groups.contains(where:{ $0.name.contains("中国") }) else { return false }
                        counts[p.school,default:0] += 1
                        return name.isEmpty || p.school == name
                    }
                    return (counts,result)
                }.value
                guard !Task.isCancelled else { return }
                rows = next.1; groups = next.0; loading = false; limit = 40
                if !name.isEmpty && groups[name] == nil { name = "" }
            }
    }
    private func admissionRow(_ p:Program,_ a:Admission) -> some View {
        let group = onlyChina ? a.groups.first(where:{ $0.name.contains("中国") }) : a.defaultGroup
        let row = group?.latest ?? group?.values.last
        return HStack(spacing:10) {
            BadgeImage(school:p.school,size:37)
            VStack(alignment:.leading,spacing:4) {
                Text(p.school).font(.caption.weight(.medium)).foregroundStyle(Color.brand)
                Text(p.title).font(.subheadline.weight(.semibold))
                if let g = group, let row {
                    let label = row.rate == nil ? row.summary : (row.rateLabel == "Offer 率" ? "" : row.rateLabel)
                    Text([row.year,g.name,label].joinedNonempty()).font(.caption2).foregroundStyle(Color.mutedInk)
                } else if let ratio = a.ratio {
                    Text([ratio.year,"申请与入学比 " + ratio.ratio].joinedNonempty()).font(.caption2).foregroundStyle(Color.mutedInk)
                }
            }
            Spacer(minLength:0)
            if let row { RateLabel(row:row).fixedSize() }
            Image(systemName:"chevron.right").font(.caption2)
        }.padding(14).surface(18)
    }
}
