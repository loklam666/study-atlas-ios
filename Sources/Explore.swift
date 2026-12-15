import SwiftUI

struct ExploreView:View {
    @Environment(Model.self) var model
    @Environment(\.dynamicTypeSize) var textSize
    @AppStorage("layout") private var layout = Layout.grid
    @AppStorage("density") private var density = Density.relaxed
    @State private var searchResults = Results()
    @State private var filtering = false
    @State private var lastQuery:Request?
    @State private var limit = 40
    @State private var resetKey = UUID()
    let data:Catalog
    private struct Request:Equatable {
        var text:String
        var filters:Facets
        var stamp:String
    }
    private var ask:Request { Request(text:model.search,filters:model.filters,stamp:data.stamp) }
    private var hits:Results {
        if model.search.isEmpty && model.filters == Facets() { return Results(data:data,filter:Facets(),query:"") }
        return searchResults
    }
    private var columns:[GridItem] {
        let two = layout == .grid && textSize < .xxLarge
        return Array(repeating:GridItem(.flexible(),spacing:10),count:two ? 2 : 1)
    }
    var body:some View {
        @Bindable var m = model
        VStack(spacing:0) {
            VStack(spacing:5) {
                heading
                SearchBar(model.showPrograms ? "项目、专业方向或院校" : "学校、中英文名或简称",
                          text:$m.search,count:model.filters.count) { filtering = true }
                    .padding(.horizontal,16)
                Choices(values:data.regions,selected:$m.filters.region)
            }
            .padding(.top,2)
            HStack(spacing:8) {
                if let lastQuery, lastQuery != ask { ProgressView().controlSize(.small) }
                Text("\(hits.universities.count) 所院校 · \(hits.programs.count) 个项目")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.ink).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength:0)
                Menu {
                    Picker("排序",selection:$m.filters.order) {
                        ForEach(BrowseOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack(spacing:4) {
                        Text(model.filters.order.rawValue)
                        Image(systemName:"chevron.down").font(.caption2)
                    }.font(.caption.weight(.medium)).foregroundStyle(Color.ink).frame(minHeight:32)
                }
            }.padding(.horizontal,18)
            resultList
        }
        .background { CanvasBackground() }
        .toolbar(.hidden,for:.navigationBar)
        .task(id:ask) {
            let request = ask
            if !request.text.isEmpty { try? await Task.sleep(for:.milliseconds(190)) }
            guard !Task.isCancelled else { return }
            let result = await model.library.match(data,request.filters,request.text)
            guard !Task.isCancelled, request == ask else { return }
            searchResults = result
            lastQuery = request
            limit = 40
            resetKey = UUID()
        }
        .onChange(of:model.showPrograms) { resetKey = UUID(); limit = 40 }
        .sheet(isPresented:$filtering) { FilterSheet(data:data,original:model.filters) }
    }
    private var heading:some View {
        HStack(spacing:12) {
            Mark(size:34).padding(.trailing,1)
            tab("院校",projects:false)
            tab("项目",projects:true)
            Spacer(minLength:0)
            if model.dataStatus == .retry {
                Button { model.refreshNow() } label: {
                    Image(systemName:"icloud.slash").font(.subheadline).frame(width:32,height:44)
                }.accessibilityLabel("正在使用本机目录，点击重试")
            }
            HStack(spacing:0) {
                NavigationLink(value:Screen.compare) {
                    ZStack(alignment:.topTrailing) {
                        Image(systemName:"rectangle.split.2x1").frame(width:46,height:42)
                        if !model.comparing.isEmpty {
                            Text("\(model.comparing.count)").font(.caption2.bold()).foregroundStyle(.white)
                                .frame(width:17,height:17).background(Color.brand,in:Circle()).padding(2)
                        }
                    }.accessibilityLabel("项目对比，已选 \(model.comparing.count) 项")
                }
                Divider().frame(height:16)
                Menu {
                    if !model.showPrograms {
                        Picker("院校排列",selection:$layout) {
                            ForEach(Layout.allCases,id:\.self) { Label($0.rawValue,systemImage:$0.symbol).tag($0) }
                        }
                    }
                    Picker("显示大小",selection:$density) {
                        ForEach(Density.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    NavigationLink(value:Screen.settings) { Label("字号和外观",systemImage:"textformat.size") }
                } label: {
                    Image(systemName:model.showPrograms ? "textformat.size" : layout.symbol).frame(width:46,height:42).contentShape(Rectangle())
                }.accessibilityLabel("布局方式")
            }.font(.body.weight(.medium)).foregroundStyle(Color.ink).floating()
        }.frame(minHeight:50).padding(.horizontal,16)
    }
    private func tab(_ title:String, projects:Bool) -> some View {
        let selected = model.showPrograms == projects
        return Button { model.showPrograms = projects } label: {
            VStack(spacing:3) {
                Text(title).font(.title3.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? Color.ink : Color.mutedInk).lineLimit(1).minimumScaleFactor(0.75)
                Capsule().fill(selected ? Color.ember : .clear).frame(width:18,height:3)
            }.padding(.top,6).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var resultList:some View {
        let rows = hits
        return ScrollView {
            if rows.programs.isEmpty && lastQuery == ask {
                VStack(spacing:12) {
                    Empty("暂时没有匹配项","magnifyingglass","试试学校简称，或放宽筛选条件。")
                    Button("清空条件") { model.search = ""; model.filters = Facets() }
                        .buttonStyle(.borderedProminent)
                }.padding()
            } else if model.showPrograms {
                LazyVStack(spacing:density == .dense ? 7 : 10) {
                    ForEach(rows.programs.prefix(limit)) { p in
                        ProgramRow(program:p,data:data)
                    }
                    More(current:$limit,total:rows.programs.count)
                }.padding(.horizontal,14).padding(.bottom,14)
            } else {
                LazyVGrid(columns:columns,spacing:10) {
                    ForEach(rows.universities) { school in
                        NavigationLink(value:Screen.school(school.name,model.search,model.filters)) {
                            SchoolCell(school:school,count:rows.counts[school.name] ?? school.ids.count,
                                       single:columns.count == 1,usFirst:model.filters.order == .us)
                        }.invisibleLink()
                    }
                }.padding(.horizontal,14).padding(.bottom,14)
            }
        }.scrollDismissesKeyboard(.interactively).id(resetKey)
    }
}
struct More:View {
    @Binding var current:Int
    let total:Int
    var body:some View {
        if current < total {
            Button("继续显示 · 剩余 \(total - current)") { current += 40 }
                .frame(maxWidth:.infinity,minHeight:48).surface()
        }
    }
}
struct SchoolCell:View {
    let school:School
    let count:Int
    let single:Bool
    let usFirst:Bool
    var body:some View {
        Group {
            if single {
                HStack(spacing:12) {
                    BadgeImage(school:school.name,size:46)
                    VStack(alignment:.leading,spacing:6) {
                        title
                        HStack(spacing:5) { ranks }
                        footer
                    }
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.mutedInk)
                }
            } else {
                VStack(alignment:.leading,spacing:7) {
                    HStack(alignment:.center,spacing:4) {
                        BadgeImage(school:school.name,size:36)
                        Spacer(minLength:0)
                        VStack(alignment:.trailing,spacing:4) { ranks }
                    }.frame(minHeight:42)
                    title.frame(maxWidth:.infinity,alignment:.leading)
                    HStack(spacing:2) {
                        footer
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Color.mutedInk)
                    }
                }
            }
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading).surface(19)
            .accessibilityElement(children:.combine)
    }
    private var title:some View {
        Text(school.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
            .lineLimit(single ? 3 : 2).minimumScaleFactor(single ? 0.9 : 0.82).multilineTextAlignment(.leading)
    }
    @ViewBuilder var ranks:some View {
        if usFirst, let n = school.national { Tag("全美 #\(n)",.cobalt) }
        if let n = school.qs { Tag("QS #\(n)") }
        if !usFirst, let n = school.national { Tag("全美 #\(n)",.cobalt) }
        if let n = school.the { Tag("THE #\(n)",.cobalt) }
        if school.qs == nil && school.national == nil && school.the == nil { Tag(school.region,.mutedInk) }
    }
    private var footer:some View {
        HStack(spacing:7) {
            Text("\(school.faculties.count) 学院").foregroundStyle(Color.mutedInk)
            Text("\(count) 项目").foregroundStyle(Color.brand)
        }.font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.72)
    }
}
struct FilterSheet:View {
    @Environment(\.dismiss) var dismiss
    @Environment(Model.self) var model
    let data:Catalog
    @State private var picked:Facets
    init(data:Catalog,original:Facets) { self.data = data; _picked = State(initialValue:original) }
    var body:some View {
        NavigationStack {
            Form {
                Section("范围") {
                    picker("地区",values:data.regions,selection:$picked.region)
                    picker("院校分组",values:data.groups,selection:$picked.group)
                    Toggle("仅看有招生统计的项目",isOn:$picked.hasStats)
                }
                Section("项目条件") {
                    picker("学制包含",values:["1年","1.5年","2年","3年","12个月","18个月","24个月"],selection:$picked.duration)
                    picker("录取机制",values:["滚动制","轮次制","截止制","固定截止制","优先截止制","滚动录取"],selection:$picked.admission)
                }
                Picker("排序",selection:$picked.order) {
                    ForEach(BrowseOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Button("清空筛选") { picked = Facets() }
            }.sceneTitle("筛选项目")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) { Button("应用") { model.filters = picked; dismiss() } }
                }
        }.presentationDetents([.large])
    }
    func picker(_ label:String,values:[String],selection:Binding<String>) -> some View {
        Picker(label,selection:selection) { Text("不限").tag(""); ForEach(values,id:\.self) { Text($0).tag($0) } }
    }
}
