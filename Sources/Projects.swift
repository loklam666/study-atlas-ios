import SwiftUI

struct SchoolView:View {
    let data:Catalog
    let name:String
    @State var query:String
    @State var limits:Facets
    @State private var showingAll = false
    private var filtered:Results { Results(data:data,filter:limits,query:query,school:name) }
    var body:some View {
        ScrollView {
            if let school = data.schoolIndex[name] {
                let subset = filtered.programs
                let byDepartment = Dictionary(grouping:subset,by:\.faculty)
                VStack(spacing:14) {
                    VStack(alignment:.leading,spacing:14) {
                        HStack(alignment:.center,spacing:14) {
                            BadgeImage(school:name,size:57)
                            VStack(alignment:.leading,spacing:5) {
                                Text(name).font(.title3.weight(.bold))
                                if !school.english.isEmpty { Text(school.english).font(.caption).foregroundStyle(Color.mutedInk) }
                            }
                        }
                        HStack {
                            Tag(school.region,.mutedInk)
                            if let n = school.qs { Tag("QS #\(n)") }
                            if let n = school.national { Tag("全美 #\(n)",.cobalt) }
                            if let n = school.the { Tag("THE #\(n)",.cobalt) }
                        }
                        Divider()
                        NavigationLink(value:Screen.projects(name,nil,query,limits)) {
                            HStack {
                                Label("全部项目",systemImage:"books.vertical").font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(subset.count)").monospacedDigit().fontWeight(.semibold)
                                Image(systemName:"arrow.right")
                            }.contentShape(Rectangle()).frame(minHeight:36)
                        }
                    }.padding(18).surface(23,strong:true)
                    if limits.hasLimits || (!query.isEmpty && subset.count != school.ids.count) {
                        Button {
                            query = ""; limits = Facets()
                        } label: {
                            HStack {
                                Text("当前匹配 \(subset.count) / \(school.ids.count) 个项目")
                                Spacer()
                                Label("显示全部",systemImage:"xmark.circle")
                            }.font(.caption.weight(.semibold)).padding(12).surface(14)
                        }
                    }
                    SectionStamp("按学院浏览","\(byDepartment.count) 个学院")
                    ForEach(byDepartment.keys.sorted(),id:\.self) { department in
                        if let programs = byDepartment[department] {
                            NavigationLink(value:Screen.projects(name,department,query,limits)) {
                                HStack(spacing:12) {
                                    Image(systemName:"building.columns").font(.body).foregroundStyle(Color.brand)
                                        .frame(width:34,height:34).background(Color.ember.opacity(0.10),in:Circle())
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(department).font(.body.weight(.semibold))
                                        let subjects = programs.map { $0["专业方向"] }.unique.prefix(3).joinedNonempty("、")
                                        if !subjects.isEmpty { Text(subjects).font(.caption).lineLimit(2).foregroundStyle(Color.mutedInk) }
                                    }
                                    Spacer(minLength:4)
                                    Text("\(programs.count)").font(.subheadline.weight(.medium)).monospacedDigit()
                                    Image(systemName:"chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Color.mutedInk)
                                }.padding(14).surface(17)
                            }.invisibleLink()
                        }
                    }
                }.padding(.horizontal,16).padding(.vertical,12)
            } else { Empty("未找到院校").padding() }
        }.listCanvas().sceneTitle("选择学院")
    }
}
struct ProjectList:View {
    let data:Catalog
    let school:String
    let faculty:String?
    @State var query:String
    @State var limits:Facets
    @State private var limit = 40
    var body:some View {
        let result = Results(data:data,filter:limits,query:query,school:school,faculty:faculty)
        VStack(spacing:10) {
            SearchBar("在当前院校搜索",text:$query).padding(.horizontal,16)
            HStack {
                Text(school).lineLimit(2)
                Spacer()
                Text("\(result.programs.count) 个项目").fontWeight(.medium)
            }.foregroundStyle(Color.ink).font(.caption).padding(.horizontal,18)
            ScrollView {
                LazyVStack(spacing:12) {
                    if result.programs.isEmpty { Empty("未找到项目","magnifyingglass","换个关键词，或返回修改筛选条件。") }
                    ForEach(result.programs.prefix(limit)) { p in ProgramRow(program:p,data:data) }
                    More(current:$limit,total:result.programs.count)
                }.padding(.horizontal,14).padding(.bottom,18)
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.top,5).background { CanvasBackground() }.sceneTitle(faculty ?? "全部项目")
    }
}
struct ProgramRow:View {
    @Environment(Model.self) var model
    @AppStorage("density") private var density = Density.relaxed
    let program:Program
    let data:Catalog
    var asChoice:Choice?
    @State private var editing = false
    @State private var askRemove = false
    private var picked:Bool { model.selected.contains(program.id) }
    @Environment(\.dynamicTypeSize) private var textSize
    var body:some View {
        Group {
            if density == .dense && textSize < .xxLarge { compactRow }
            else { fullRow }
        }
        .sheet(isPresented:$editing) {
            if let item = asChoice { EditChoice(choice:item) }
        }
        .confirmationDialog("从当前清单移出该项目？",isPresented:$askRemove,titleVisibility:.visible) {
            Button("移出清单",role:.destructive) { model.remove(program.id) }
            Button("取消",role:.cancel) {}
        } message: { Text(program.title) }
    }
    private var compactRow:some View {
        HStack(spacing:7) {
            NavigationLink(value:Screen.program(program.id)) {
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:6) {
                        BadgeImage(school:program.school,size:22)
                        Text(program.school).font(.caption.weight(.semibold)).foregroundStyle(Color.brand).lineLimit(1)
                        if program.rank != Int.max { Text("QS #"+String(program.rank)).font(.caption2).foregroundStyle(Color.mutedInk) }
                        Spacer(minLength:0)
                        if let y = data.admissions[program.id]?.defaultGroup?.latest { RateLabel(row:y).fixedSize() }
                    }
                    Text(program.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !program.english.isEmpty && program.english != program.title {
                        Text(program.english).font(.caption).foregroundStyle(Color.mutedInk).lineLimit(1)
                    }
                    Text([program.faculty,program.duration].joinedNonempty())
                        .font(.caption).foregroundStyle(Color.mutedInk).lineLimit(1)
                }.padding(.vertical,10).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.invisibleLink()
            VStack(spacing:1) {
                Button {
                    if picked { askRemove = true } else { model.set(Choice(program)) }
                } label:{
                    Image(systemName:picked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(picked ? Color.brand : Color.ink)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel((picked ? "移出清单，" : "加入清单，") + program.title)
                if let item = asChoice, model.teacher {
                    Button { editing = true } label: {
                        Text(item.position).font(.caption2.weight(.medium)).foregroundStyle(Color.level(item.position))
                            .lineLimit(1).minimumScaleFactor(0.75).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel("定位与备注，" + item.position)
                } else {
                    let added = model.comparing.contains(program.id)
                    Button { model.compare(program.id) } label: {
                        Image(systemName:added ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                            .foregroundStyle(added ? Color.brand : Color.mutedInk)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel((added ? "移出对比，" : "加入对比，") + program.title)
                }
            }.buttonStyle(.plain).font(.body)
        }.padding(.leading,13).padding(.trailing,5).surface(17)
    }
    private var fullRow:some View {
        VStack(alignment:.leading,spacing:0) {
            NavigationLink(value:Screen.program(program.id)) {
                VStack(alignment:.leading,spacing:10) {
                    HStack(spacing:10) {
                        BadgeImage(school:program.school,size:36)
                        VStack(alignment:.leading,spacing:4) {
                            Text(program.school).font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand)
                            Text(program.faculty).font(.caption).lineLimit(2).foregroundStyle(Color.mutedInk)
                        }
                        Spacer(minLength:2)
                        VStack(alignment:.trailing,spacing:3) {
                            if let s = data.schoolIndex[program.school], let n = s.qs { Tag("QS #\(n)",.mutedInk) }
                            if let n = data.schoolIndex[program.school]?.national { Tag("全美 #\(n)",.cobalt) }
                        }
                        Image(systemName:"chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Color.mutedInk)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(program.title).font(.headline).fixedSize(horizontal:false,vertical:true)
                        if program.english != program.title && !program.english.isEmpty {
                            Text(program.english).font(.caption).lineLimit(2).foregroundStyle(Color.mutedInk)
                        }
                    }
                    HStack(spacing:6) {
                        if !program.duration.isEmpty { Text(program.duration).lineLimit(2) }
                        if !program["录取机制"].isEmpty { Tag(program["录取机制"],.mutedInk) }
                        Spacer(minLength:2)
                        if let year = data.admissions[program.id]?.defaultGroup?.latest {
                            RateLabel(row:year).fixedSize()
                        }
                    }.foregroundStyle(Color.mutedInk).font(.caption)
                    if density != .dense && !program["项目学费"].isEmpty {
                        Label(program["项目学费"],systemImage:"wallet.bifold").font(.caption.weight(.medium))
                            .foregroundStyle(Color.ink).lineLimit(2)
                    }
                }.contentShape(Rectangle()).padding(.vertical,13)
            }.invisibleLink()
            Divider()
            HStack(spacing:10) {
                Button {
                    if picked { askRemove = true } else { model.set(Choice(program)) }
                } label: {
                    Label(picked ? "已选" : "加入清单",systemImage:picked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(picked ? Color.brand : Color.ink).frame(minHeight:44)
                }
                Spacer(minLength:0)
                if asChoice != nil, model.teacher {
                    Button { editing = true } label: {
                        let level = asChoice?.position ?? "未标注"
                        Label(level,systemImage:"pencil").foregroundStyle(Color.level(level)).frame(minHeight:44)
                    }
                } else {
                    let adding = !model.comparing.contains(program.id)
                    Button { model.compare(program.id) } label: {
                        Label(adding ? "对比" : "已对比",systemImage:"rectangle.split.2x1")
                            .foregroundStyle(adding ? Color.mutedInk : .brand)
                            .frame(minHeight:44)
                    }
                }
                Divider().frame(height:16)
                NavigationLink(value:Screen.program(program.id)) {
                    HStack(spacing:4) {
                        Text("详情")
                        Image(systemName:"arrow.right").font(.caption)
                    }.foregroundStyle(Color.brand).frame(minHeight:44)
                }
            }.buttonStyle(.plain).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal,15).surface(21)
    }
}
struct CompareCell:Identifiable {
    let key:String
    var id:String { key }
    let text:(Program)->String
}
struct Comparison:View {
    @Environment(Model.self) var model
    let data:Catalog
    @State var onlyChanges = false
    @State private var adding = false
    private let rows = [
        CompareCell(key:"排名") { p in p["QS2027排名"].or(p["QS排名"]).isEmpty ? "" : "QS #" + p["QS2027排名"].or(p["QS排名"]) },
        CompareCell(key:"学院") { $0.faculty },CompareCell(key:"专业方向"){ $0["专业方向"] },
        CompareCell(key:"学制与入学") { $0.duration },CompareCell(key:"学费"){ $0["项目学费"] },
        CompareCell(key:"语言要求"){ $0["语言要求"] },CompareCell(key:"录取机制"){ $0["录取机制"] },
        CompareCell(key:"面试"){ $0["面试形式"] }
    ]
    var body:some View {
        let programs = model.comparing.compactMap { data.byID[$0] }
        GeometryReader { g in
            let w = max(164,(g.size.width - 30) / CGFloat(max(2,programs.count)))
            VStack(spacing:10) {
                HStack {
                    Toggle("只看差异",isOn:$onlyChanges).fixedSize()
                    Spacer()
                    Button { adding = true } label: { Label("加入对比 \(programs.count)/4",systemImage:"plus") }
                        .disabled(programs.count >= 4)
                }.font(.subheadline.weight(.medium)).padding(.horizontal,18)
                if programs.isEmpty {
                    Empty("先选择两个项目","rectangle.split.2x1","最多可对比四个项目。横放手机可同时看更多列。").padding()
                    Spacer()
                } else {
                    ScrollView(.horizontal,showsIndicators:false) {
                        ScrollView {
                            LazyVStack(alignment:.leading,spacing:0,pinnedViews:.sectionHeaders) {
                                Section {
                                    ForEach(rows) { row in
                                        let values = programs.map(row.text)
                                        if (!onlyChanges || Set(values).count > 1) && !values.allSatisfy(\.isEmpty) {
                                            comparisonRow(row.key,values,w)
                                        }
                                    }
                                    let rates = programs.map { p -> String in
                                        if let group = data.admissions[p.id]?.defaultGroup, let year = group.latest, let rate = year.rate {
                                            return "\(year.year) · \(group.name)  \(percent(rate))"
                                        }
                                        return ""
                                    }
                                    if !rates.allSatisfy(\.isEmpty), !onlyChanges || Set(rates).count > 1 {
                                        comparisonRow("Offer 率",rates,w)
                                    }
                                } header: {
                                    HStack(alignment:.top,spacing:0) {
                                        ForEach(programs) { p in
                                            VStack(alignment:.leading,spacing:5) {
                                                HStack {
                                                    BadgeImage(school:p.school,size:29)
                                                    Spacer()
                                                    Button { model.compare(p.id) } label: {
                                                        Image(systemName:"minus.circle").frame(width:36,height:40)
                                                    }.accessibilityLabel("移出对比")
                                                }
                                                Text(p.school).font(.caption.weight(.medium)).foregroundStyle(Color.brand)
                                                NavigationLink(value:Screen.program(p.id)) {
                                                    Text(p.title).font(.subheadline.bold()).multilineTextAlignment(.leading)
                                                        .foregroundStyle(Color.ink).lineLimit(3)
                                                }
                                            }.padding(12).frame(width:w,alignment:.leading).frame(maxHeight:.infinity,alignment:.topLeading)
                                                .overlay(alignment:.trailing) { Rectangle().fill(Color.ink.opacity(0.26)).frame(width:1) }
                                        }
                                    }.background(Color.panel).overlay(alignment:.bottom){ Divider() }
                                }
                            }
                        }.frame(width:w * CGFloat(programs.count))
                    }.background(Color.panel.opacity(0.84)).clipShape(RoundedRectangle(cornerRadius:20)).padding(.horizontal,14)
                }
            }
        }.padding(.top,8).background { CanvasBackground() }.sceneTitle("项目对比")
            .sheet(isPresented:$adding) { ProgramFinder(data:data) { p in model.compare(p.id) } }
    }
    private func comparisonRow(_ title:String,_ values:[String],_ width:CGFloat) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:0) {
                ForEach(values.indices,id:\.self) { index in
                    VStack(alignment:.leading,spacing:5) {
                        Text(title).font(.caption2.weight(.semibold)).foregroundStyle(Color.mutedInk)
                        Text(values[index].or("未收录")).font(.subheadline).lineSpacing(3).textSelection(.enabled)
                            .fixedSize(horizontal:false,vertical:true)
                    }.padding(13).frame(width:width,alignment:.leading).frame(maxHeight:.infinity,alignment:.topLeading)
                        .background(index.isMultiple(of:2) ? Color.clear : Color.cobalt.opacity(0.048))
                        .overlay(alignment:.trailing) { Rectangle().fill(Color.ink.opacity(0.26)).frame(width:1) }
                }
            }
            Divider()
        }
    }
}
struct ProgramFinder:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    let data:Catalog
    var action:(Program)->Void
    @State private var term = ""
    @State private var list:[Program] = []
    var body:some View {
        NavigationStack {
            List {
                if list.isEmpty { Text("没有找到匹配项目") }
                ForEach(list) { p in
                    Button {
                        action(p); dismiss()
                    } label: {
                        HStack(spacing:12) {
                            BadgeImage(school:p.school,size:34)
                            VStack(alignment:.leading,spacing:3) {
                                Text(p.school).font(.caption).foregroundStyle(Color.brand)
                                Text(p.title).font(.subheadline).foregroundStyle(Color.ink)
                                Text(p.english).font(.caption2).foregroundStyle(Color.mutedInk)
                            }
                            Spacer()
                            if model.comparing.contains(p.id) { Image(systemName:"checkmark") }
                        }
                    }
                }
                if list.count == 90 { Text("输入更具体的关键词可继续缩小范围。").font(.footnote) }
            }
            .searchable(text:$term,placement:.navigationBarDrawer(displayMode:.always),prompt:"院校、专业或项目")
            .sceneTitle("选择项目").toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
            }.task(id:term) {
                if !term.isEmpty { try? await Task.sleep(for:.milliseconds(180)) }
                guard !Task.isCancelled else { return }
                let result = await model.library.match(data,Facets(),term)
                guard !Task.isCancelled else { return }
                list = Array(result.programs.prefix(90))
            }
        }
    }
}
