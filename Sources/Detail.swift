import SwiftUI

enum Topic:String, Hashable {
    case summary = "概览", apply = "申请", courses = "课程", stats = "招生", changes = "动态", reference = "案例"
}
struct ProgramView:View {
    @Environment(Model.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    let data:Catalog
    let project:Program
    @State var topic = Topic.summary
    @State private var detail:Detail?
    @State private var status = ""
    @State private var loading = false
    @State private var retry = 0
    @State private var remove = false
    @State private var edit:Choice?
    private var item:Program { detail?.program ?? project }
    private var selected:Bool { model.selected.contains(project.id) }
    private var topics:[Topic] {
        var list:[Topic] = [.summary,.apply,.courses]
        if data.admissions[project.id] != nil { list.append(.stats) }
        if model.teacher { list += [.changes,.reference] }
        return list
    }
    var body:some View {
        VStack(spacing:0) {
            header
            selector
            if !status.isEmpty { retryPanel }
            TabView(selection:$topic) {
                ForEach(topics,id:\.self) { part in
                    content(part).tag(part)
                }
            }.tabViewStyle(.page(indexDisplayMode:.never))
            actions
        }.background { CanvasBackground() }
            .navigationTitle(project.school).navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden,for:.tabBar)
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    if let link = item.link {
                        Link(destination:link) { Image(systemName:"safari") }.accessibilityLabel("项目官网")
                    }
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { model.compare(project.id) } label: {
                        let inComparison = model.comparing.contains(project.id)
                        Image(systemName:inComparison ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                            .accessibilityLabel(inComparison ? "移出对比" : "加入对比")
                    }
                }
            }
            .task(id:retry) { await load() }
            .confirmationDialog("从选校清单移出？",isPresented:$remove,titleVisibility:.visible) {
                Button("移出清单", role:.destructive) { model.remove(project.id) }
                Button("取消",role:.cancel) {}
            }
            .sheet(item:$edit) { choice in EditChoice(choice:choice) }
    }
    private var header:some View {
        HStack(alignment:.center,spacing:11) {
            BadgeImage(school:project.school,size:41)
            VStack(alignment:.leading,spacing:3) {
                Text(item.title).font(.headline.weight(.bold)).foregroundStyle(Color.ink).lineLimit(3).minimumScaleFactor(0.83)
                if !item.english.isEmpty && item.english != item.title {
                    Text(item.english).font(.caption).foregroundStyle(Color.mutedInk).lineLimit(2)
                }
            }
            Spacer(minLength:2)
            if loading { ProgressView().controlSize(.small) }
        }.padding(.horizontal,17).padding(.top,7).padding(.bottom,8).accessibilityElement(children:.combine)
    }
    private var selector:some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:1) {
                    ForEach(topics,id:\.self) { part in
                        Button { withAnimation(.easeInOut(duration:0.2)) { topic = part } } label:{
                            VStack(spacing:5) {
                                Text(part.rawValue).font(.subheadline.weight(topic == part ? .bold : .medium))
                                    .foregroundStyle(topic == part ? Color.brand : .mutedInk)
                                Capsule().fill(topic == part ? Color.ember : Color.clear).frame(width:20,height:3)
                            }.padding(.top,7).frame(minWidth:55,minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain).id(part).accessibilityAddTraits(topic == part ? .isSelected : [])
                    }
                }.padding(.horizontal,12)
            }.onChange(of:topic) { _,next in withAnimation { reader.scrollTo(next,anchor:.center) } }
        }
    }
    @ViewBuilder private func content(_ part:Topic) -> some View {
        switch part {
        case .courses: Courses(project:item,loading:loading)
        case .changes:
            if model.teacher { NewsFeed(data:data,program:project,visible:topic == .changes) }
        case .reference:
            if model.teacher { ReferenceView(program:project,visible:topic == .reference) }
        default:
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    switch part {
                    case .summary: overview
                    case .apply: application
                    case .stats:
                        if let stats = data.admissions[project.id] { StatisticsPanel(admission:stats) }
                    default: EmptyView()
                    }
                }.padding(.horizontal,14).padding(.vertical,8)
            }
        }
    }
    private var retryPanel:some View {
        HStack {
            Text(status).font(.caption).lineLimit(3)
            Spacer()
            Button("刷新") { retry += 1 }.font(.caption.weight(.bold)).disabled(loading)
        }.padding(.vertical,7).padding(.horizontal,12).surface(12).padding(.horizontal,14)
    }
    private var actions:some View {
        HStack(spacing:13) {
            if !model.comparing.isEmpty {
                NavigationLink(value:Screen.compare) {
                    Label("对比 \(model.comparing.count)",systemImage:"rectangle.split.2x1")
                }.font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
            }
            if selected && model.teacher {
                Button {
                    edit = model.plan.items.first { $0.id == project.id }
                } label: { Image(systemName:"square.and.pencil").frame(minWidth:44,minHeight:44) }
                    .accessibilityLabel("编辑定位")
            }
            Button {
                if selected { remove = true } else { model.set(Choice(project)) }
            } label: {
                Label(selected ? "已加入清单" : "加入选校清单",systemImage:selected ? "bookmark.fill" : "bookmark")
                    .lineLimit(1).minimumScaleFactor(0.72)
            }.buttonStyle(SolidButton())
        }.padding(.horizontal,16).padding(.vertical,9).background(.regularMaterial)
    }
    @ViewBuilder var overview:some View {
        Plate("项目信息","graduationcap") {
            HStack(spacing:6) {
                Tag(item.region,.mutedInk)
                if let n = data.schoolIndex[item.school]?.qs { Tag("QS #\(n)") }
                if let n = data.schoolIndex[item.school]?.national { Tag("全美 #\(n)",.cobalt) }
                if !item["录取机制"].isEmpty { Tag(item["录取机制"],.mutedInk) }
            }
            Divider()
            KeyValue("学院",item.faculty)
            KeyValue("专业方向",item["专业方向"])
            KeyValue("学制与入学",item.duration)
            KeyValue("授课方式",item["授课方式"])
            KeyValue("学费",item["项目学费"])
            KeyValue("曾用名",item["项目曾用名"])
            if let link = item.link { QuickLink(label:"查看项目官网",url:link) }
        }
        if let stats = data.admissions[item.id], let summary = stats.overview {
            Button { topic = .stats } label: {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:5) {
                        Text("招生统计").font(.subheadline.weight(.semibold))
                        Text(summary.caption).font(.caption).foregroundStyle(Color.mutedInk)
                    }
                    Spacer()
                    if let year = stats.defaultGroup?.latest {
                        RateLabel(row:year,large:true)
                    } else {
                        Text(summary.value).font(.headline).monospacedDigit().foregroundStyle(Color.cobalt)
                    }
                    Image(systemName:"chevron.right").font(.caption)
                }.padding(16).surface(18,strong:true)
            }.buttonStyle(.plain).accessibilityHint("查看招生统计与来源")
        }
        Narrative("培养目标",item["培养目标"].or(item["项目摘要"]),"scope")
        if model.teacher { Narrative("顾问解析",item["顾问解析"],"person.text.rectangle",.cobalt) }
        if !item["资料核对日期"].isEmpty {
            Text("资料核对 · " + item["资料核对日期"]).font(.caption).foregroundStyle(Color.mutedInk).padding(9).surface(12)
        }
    }
    @ViewBuilder var application:some View {
        let events = detail?.events ?? []
        if !events.isEmpty || !item["申请时间"].isEmpty || !item["录取机制"].isEmpty {
            Plate("申请时间","calendar") {
                let season = detail?.season ?? item["申请周期"]
                if !season.isEmpty { Tag(season) }
                if detail?.needsReview == true {
                    Label("本季时间待核实，已有日期仅供参考",systemImage:"calendar.badge.exclamationmark")
                        .font(.footnote.weight(.medium)).foregroundStyle(Color.brand)
                }
                if !events.isEmpty { Deadlines(events:events,review:detail?.needsReview == true) }
                if !item["申请时间"].isEmpty { BodyLines(item["申请时间"]) }
                if !item["录取机制"].isEmpty { KeyValue("录取机制",item["录取机制"]) }
                if !item["录取机制说明"].isEmpty { BodyLines(item["录取机制说明"]) }
                if let source = item["申请时间来源"].safeLink { QuickLink(label:"查看日期来源",url:source) }
            }
        }
        Narrative("申请要求",item["申请要求"],"text.badge.checkmark",.brand)
        Narrative("成绩要求",item["GPA要求"],"chart.bar.xaxis",.cobalt)
        Narrative("语言要求",item["语言要求"],"bubble.left.and.text.bubble.right",.cobalt)
        Narrative("标准化考试",item["标化考试要求"],"doc.text")
        Narrative("面试形式",item["面试形式"],"person.wave.2",.cobalt)
        if item["申请要求"].isEmpty && !loading {
            Empty("申请要求待补充","doc.text.magnifyingglass","现有资料未收录完整要求，请以官网当季说明为准。")
        }
        if let link = item.link { QuickLink(label:"到项目官网核对",url:link).padding(.horizontal,13).surface(16) }
    }
    private func load() async {
        loading = true; status = ""
        defer { loading = false }
        if detail == nil {
            if let d = model.cached(project) { detail = d }
            else if let d = try? await model.library.localDetail(project) { detail = d }
        }
        if model.previews { return }
        do { detail = try await model.latest(project) }
        catch is CancellationError {}
        catch Issue.expired { await model.failure(Issue.expired) }
        catch {
            status = detail == nil ? "详情尚未加载，当前显示目录摘要。" : "暂未取得最新资料，当前显示已保存的版本。"
        }
    }
}
struct Deadlines:View {
    let events:[IntakeDate]
    let review:Bool
    var body:some View {
        let next = IntakeDate.upcoming(events,review:review,day:dayStamp())
        ForEach(events,id:\.self) { event in
            VStack(alignment:.leading,spacing:4) {
                HStack(alignment:.firstTextBaseline,spacing:9) {
                    Circle().fill(event == next ? Color.ember : Color.mutedInk.opacity(0.4)).frame(width:7,height:7)
                    Text(event.date).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(event == next ? Color.brand : .ink)
                    Spacer(minLength:0)
                    if event == next { Tag("最近截止") }
                }
                Text([event.label,event.context,event.clock].joinedNonempty())
                    .font(.subheadline).foregroundStyle(Color.mutedInk).padding(.leading,16)
            }.accessibilityElement(children:.combine)
        }
    }
}
struct BodyLines:View {
    let text:String
    init(_ text:String) { self.text = text }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            ForEach(Array(text.lines.enumerated()),id:\.offset) { _,line in
                Text(line).font(.subheadline).lineSpacing(5).foregroundStyle(Color.ink)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }
        }
    }
}
struct Narrative:View {
    let title:String,text:String,symbol:String
    let tone:Color
    init(_ title:String,_ text:String,_ symbol:String,_ tone:Color = .brand) {
        self.title = title; self.text = text; self.symbol = symbol; self.tone = tone
    }
    var body:some View {
        if !text.isEmpty { Plate(title,symbol,tone:tone) { BodyLines(text) } }
    }
}
struct Courses:View {
    let project:Program
    let loading:Bool
    @State private var track = ""
    @State private var term = ""
    @State private var items = [Lesson]()
    private var tags:[String] {
        let typed = Lesson.declared(project)
        return (typed + items.flatMap(\.tracks)).filter { !$0.isEmpty }.unique
    }
    var body:some View {
        let q = term.indexed
        let list = items.filter { row in
            (track.isEmpty || row.tracks.contains(track) || row.shared) &&
            (q.isEmpty || [row.title,row.english,row.group].joined().indexed.contains(q))
        }
        let byType = Dictionary(grouping:list) { $0.group.or("项目课程") }
        let all = tags
        VStack(spacing:4) {
            if items.count > 8 { SearchBar("课程名或课程代码",text:$term).padding(.horizontal,14) }
            if !all.isEmpty { Choices(values:all,selected:$track,all:"全部方向",tinted:true) }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    Narrative("课程安排",project["课程设置说明"],"books.vertical")
                    if items.isEmpty && !loading {
                        Empty("课程清单待补充","book.closed","也可以访问项目官网查看课程。")
                    } else if !items.isEmpty {
                        HStack {
                            Text("当前 \(list.count) / \(items.count) 门").font(.caption.weight(.semibold))
                            Spacer()
                            if !track.isEmpty { Text("含共同及未分方向课程").font(.caption2) }
                        }.foregroundStyle(Color.ink).padding(.horizontal,10).padding(.vertical,5).surface(12)
                        if list.isEmpty { Empty("没有匹配的课程") }
                        ForEach(list.map { $0.group.or("项目课程") }.unique,id:\.self) { group in
                            Section {
                                ForEach(byType[group] ?? []) { lesson in
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(lesson.title).font(.subheadline.weight(.semibold)).textSelection(.enabled)
                                        if !lesson.english.isEmpty {
                                            Text(lesson.english).font(.footnote).foregroundStyle(Color.mutedInk).textSelection(.enabled)
                                        }
                                        if !lesson.note.isEmpty {
                                            Text(lesson.note).font(.caption).foregroundStyle(Color.mutedInk).textSelection(.enabled)
                                        }
                                        if !lesson.tracks.isEmpty {
                                            let tint = Color.track(all.firstIndex(of:lesson.tracks.first ?? "") ?? 0)
                                            Text(lesson.tracks.joined(separator:" · ")).font(.caption.weight(.medium))
                                                .foregroundStyle(tint).padding(.horizontal,8).padding(.vertical,4)
                                                .background(tint.opacity(0.085),in:RoundedRectangle(cornerRadius:8))
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14).surface(16)
                                }
                            } header:{
                                HStack {
                                    Text(group).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(byType[group]?.count ?? 0) 门").font(.caption)
                                }.foregroundStyle(Color.ink).padding(.horizontal,12).padding(.vertical,9).background(.regularMaterial,in:RoundedRectangle(cornerRadius:13))
                            }
                        }
                    }
                    if let link = project["课程官方来源"].safeLink ?? project["课程资料来源"].safeLink ?? project.link {
                        QuickLink(label:"核对课程来源",url:link).padding(.horizontal,12).surface(14)
                    }
                }.padding(.horizontal,14).padding(.vertical,8)
            }.scrollDismissesKeyboard(.interactively)
        }
        .task(id:[project["课程列表"],project["课程方向分栏"]]) {
            let p = project
            let parsed = await Task.detached { Lesson.parse(p) }.value
            guard !Task.isCancelled else { return }
            items = parsed
            if !track.isEmpty && !tags.contains(track) { track = "" }
        }
    }
}
