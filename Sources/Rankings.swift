import SwiftUI
import Charts

extension Ranking {
    var title:String { key == "arwu" ? "软科" : label }
}
struct Ranked:Identifiable {
    let id:Int
    let name:String
    let campus:String
    let country:String
    let rank:String
    let value:Value
    let search:String
    init(_ value:Value,index:Int,data:Catalog) {
        id = index
        self.value = value
        name = value["matchedSchoolCn"].string.or(value["university"].string)
        country = value["country"].string
        rank = value["rank"].string
        let raw = value["campus"].string
        campus = data.schoolIndex[raw] != nil ? raw : ""
        search = [name,country,raw,value["university"].string,value["abbreviation"].string,data.aliases.val(raw)].joined().indexed
    }
}
struct RankingView:View {
    @Environment(Model.self) var model
    let data:Catalog
    @State private var system = "qs"
    @State private var year = 0
    @State private var rows = [Ranked]()
    @State private var term = ""
    @State private var region = ""
    @State private var onlyActive = false
    @State private var notice = ""
    private var years:[Ranking] { data.rankings.filter { $0.key == system }.sorted { $0.year > $1.year } }
    private var list:Ranking? { years.first { $0.year == year } ?? years.first }
    private var visible:[Ranked] {
        let keyword = term.indexed
        return rows.filter { (keyword.isEmpty || $0.search.contains(keyword)) &&
                             (region.isEmpty || region == $0.country) && (!onlyActive || !$0.campus.isEmpty) }
    }
    var body:some View {
        VStack(spacing:9) {
            Picker("榜单",selection:$system) {
                ForEach(["qs","the","arwu","usnews"],id:\.self) { k in Text(Ranking(key:k,year:0).title).tag(k) }
            }.pickerStyle(.segmented).padding(.horizontal,16)
            SearchBar("查院校或简称",text:$term).padding(.horizontal,16)
            HStack(spacing:12) {
                Menu {
                    ForEach(years) { y in Button(String(y.year)) { year = y.year } }
                } label: { Label(String(list?.year ?? 0),systemImage:"calendar") }
                Menu {
                    Picker("地区",selection:$region) {
                        Text("全部地区").tag("")
                        ForEach(rows.map(\.country).filter { !$0.isEmpty }.unique.sorted(),id:\.self) { Text($0).tag($0) }
                    }
                } label: { Text(region.or("全部地区")) }
                Spacer(minLength:0)
                Button { onlyActive.toggle() } label: {
                    Label("有项目",systemImage:onlyActive ? "checkmark.circle.fill" : "circle")
                }
            }.font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal,14).frame(minHeight:44).surface(15).padding(.horizontal,16)
            if !notice.isEmpty { Empty(notice).padding() }
            ScrollView {
                LazyVStack(spacing:9) {
                    ForEach(visible) { entry in
                        if let list {
                            NavigationLink {
                                SchoolRank(data:data,item:entry,system:list)
                            } label: {
                                HStack(spacing:10) {
                                    Text("#" + entry.rank).font(.subheadline.weight(.bold)).monospacedDigit()
                                        .foregroundStyle(entry.id < 3 ? Color.brand : .ink).frame(minWidth:38)
                                    if !entry.campus.isEmpty { BadgeImage(school:entry.campus,size:36) }
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(entry.name).font(.subheadline.weight(.semibold))
                                        Text([entry.country,entry.value["abbreviation"].string].joinedNonempty()).font(.caption)
                                            .foregroundStyle(Color.mutedInk).lineLimit(2)
                                    }
                                    Spacer(minLength:2)
                                    if let school = data.schoolIndex[entry.campus] { Tag("\(school.ids.count) 项",.cobalt) }
                                    Image(systemName:"chevron.right").font(.caption2).foregroundStyle(Color.mutedInk)
                                }.padding(14).surface(16)
                            }.invisibleLink()
                        }
                    }
                    if visible.isEmpty && !rows.isEmpty { Empty("未找到院校") }
                }.padding(.horizontal,14).padding(.bottom,14)
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.top,7).background { CanvasBackground() }.sceneTitle("四大排名")
            .task(id:list?.id) {
                guard let list else { return }
                notice = ""; rows = []; region = ""
                do {
                    let fresh = try await model.library.ranking(list)
                    if !Task.isCancelled { rows = fresh.enumerated().map { Ranked($0.element,index:$0.offset,data:data) } }
                } catch { notice = humanError(error) }
            }
    }
}
struct RankYear:Identifiable {
    let year:Int
    let rank:Int
    var id:Int { year }
}
struct SchoolRank:View {
    @Environment(Model.self) var model
    let data:Catalog
    let item:Ranked
    let system:Ranking
    @State private var points = [RankYear]()
    var body:some View {
        ScrollView {
            VStack(spacing:14) {
                HStack(spacing:13) {
                    if !item.campus.isEmpty { BadgeImage(school:item.campus,size:52) }
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.name).font(.headline)
                        Text([item.country,system.title + " " + String(system.year)].joinedNonempty())
                            .font(.caption).foregroundStyle(Color.mutedInk)
                    }
                    Spacer()
                    Text("#" + item.rank).font(.title2.weight(.bold)).foregroundStyle(Color.brand)
                }.padding(17).surface(strong:true)
                if !item.campus.isEmpty {
                    NavigationLink(value:Screen.school(item.campus,"",Facets())) {
                        Label("查看学院和项目",systemImage:"building.columns")
                    }.buttonStyle(SolidButton())
                }
                if points.count > 1 {
                    Plate("排名趋势","chart.xyaxis.line") {
                        Chart(points) { v in
                            LineMark(x:.value("年份",String(v.year)),y:.value("排名",-v.rank))
                                .foregroundStyle(Color.cobalt)
                            PointMark(x:.value("年份",String(v.year)),y:.value("排名",-v.rank))
                                .foregroundStyle(Color.brand)
                                .annotation(position:.top) {
                                    Text("#" + String(v.rank)).font(.caption2.bold()).foregroundStyle(Color.ink)
                                }
                        }.chartYAxis(.hidden).chartYScale(domain:(-(points.map(\.rank).max() ?? 1)-1)...0)
                            .frame(height:138).padding(.top,9)
                    }
                }
                let metrics = item.value["metrics"].fields
                if !metrics.isEmpty || !item.value["score"].string.isEmpty {
                    Plate("评分指标","chart.bar",tone:.cobalt) {
                        KeyValue("总分",item.value["score"].string)
                        ForEach(metrics.keys.sorted(),id:\.self) { k in KeyValue(k,metrics.val(k)) }
                    }
                }
                if let url = item.value["sourceUrl"].string.safeLink {
                    QuickLink(label:"查看排名来源",url:url).padding(.horizontal,14).surface(15)
                }
            }.padding(16)
        }.listCanvas().sceneTitle(system.title + " " + String(system.year))
            .task {
                var history = [RankYear]()
                for board in data.rankings where board.key == system.key {
                    if Task.isCancelled { return }
                    guard let set = try? await model.library.ranking(board) else { continue }
                    let same = set.first { v in
                        if !item.campus.isEmpty { return item.campus == v["campus"].string }
                        return v["university"].string == item.value["university"].string && v["country"].string == item.country
                    }
                    if let position = same?["rank"].int { history.append(RankYear(year:board.year,rank:position)) }
                }
                points = history.sorted { $0.year < $1.year }
            }
    }
}
