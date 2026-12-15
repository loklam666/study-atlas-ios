import SwiftUI

private struct RecordHit:Identifiable, Sendable {
    let record:Record
    let weight:Double
    let hints:[String]
    var id:String { record.id }
    static func search(_ records:[Record],against learner:Learner,term:String,similar:Bool,kind:String) -> [RecordHit] {
        let words = term.split(whereSeparator:\.isWhitespace).map { String($0).indexed }
        var list = [RecordHit]()
        for r in records {
            if !kind.isEmpty && r.kind != kind { continue }
            if !words.isEmpty {
                let keys = [r.plan.learner.searchable,r.day.indexed] + r.plan.items.map { [$0.school,$0.title].joined().indexed }
                if !words.allSatisfy({ token in keys.contains { $0.contains(token) } }) { continue }
            }
            let (score,why) = learner.likeness(to:r.plan.learner)
            if similar && (score <= 0 || (!learner["deskKey"].isEmpty && learner["deskKey"] == r.plan.learner["deskKey"])) { continue }
            list.append(Self(record:r,weight:score,hints:why))
        }
        return list.sorted { a,b in
            if similar && a.weight != b.weight { return a.weight > b.weight }
            return a.record.at > b.record.at
        }
    }
}
struct HistoryView:View {
    @Environment(Model.self) var model
    let data:Catalog
    @State private var term = ""
    @State private var similar = false
    @State private var kind = ""
    @State private var hitList = [RecordHit]()
    @State private var profile = false
    @State private var preview:Record?
    private struct Search:Equatable {
        var keyword:String
        var kind:String
        var similar:Bool
        var student:Learner
        var count:Int
        var latest:String?
    }
    private var request:Search {
        Search(keyword:term,kind:kind,similar:similar,student:model.plan.learner,
               count:model.workspace.records.count,latest:model.workspace.records.first?.id)
    }
    var body:some View {
        VStack(spacing:9) {
            SearchBar("姓名、院校、专业、成绩或项目",text:$term).padding(.horizontal,16)
            HStack(spacing:12) {
                Picker("查看方式",selection:$similar) {
                    Text("我的记录").tag(false)
                    Text("背景相似").tag(true)
                }.pickerStyle(.segmented)
                Menu {
                    Picker("留档类型",selection:$kind) {
                        Text("全部").tag(""); Text("手册").tag("pdf"); Text("Excel").tag("excel"); Text("手动留档").tag("manual")
                    }
                } label:{ Image(systemName:kind.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.title2).frame(width:44,height:44) }.accessibilityLabel("筛选留档类型")
            }.padding(.horizontal,16)
            ScrollView {
                LazyVStack(spacing:12) {
                    SyncView()
                    if similar {
                        Button { profile = true } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:5) {
                                    Text("当前学员背景").font(.caption).foregroundStyle(Color.brand)
                                    Text(model.plan.learner.label.or("填写专业或成绩以查找参考方案")).font(.subheadline.weight(.medium))
                                    if !model.plan.learner.scores.isEmpty {
                                        Text(model.plan.learner.scores.joinedNonempty()).font(.caption).foregroundStyle(Color.mutedInk)
                                    }
                                }
                                Spacer()
                                Image(systemName:"pencil")
                            }.padding(14).surface(16)
                        }.invisibleLink()
                    }
                    if hitList.isEmpty {
                        if model.workspace.records.isEmpty {
                            Empty("还没有留档","folder","导出手册或 Excel 后会自动留档，也可在已选清单中手动保存。")
                        } else {
                            Empty("没有匹配记录","magnifyingglass",similar ? "填写院校、专业或成绩后，将按相似程度排列其他学员的记录。" : "可以尝试项目名称或更短的关键词。")
                        }
                    } else {
                        ForEach(hitList) { hit in
                            Button { preview = hit.record } label: { recordRow(hit) }.invisibleLink()
                        }
                    }
                }.padding(.horizontal,14).padding(.bottom,18)
            }.refreshable { model.queue(instant:true) }.scrollDismissesKeyboard(.interactively)
        }.padding(.top,6).background { CanvasBackground() }.sceneTitle("学员档案")
            .sheet(isPresented:$profile) { ProfileForm(profile:model.plan.learner) }
            .sheet(item:$preview) { item in ReuseView(data:data,record:item) }
            .task(id:request) {
                let query = request
                let records = model.workspace.records
                if !term.isEmpty { try? await Task.sleep(for:.milliseconds(150)) }
                guard !Task.isCancelled else { return }
                let rows = await Task.detached {
                    RecordHit.search(records,against:query.student,term:query.keyword,similar:query.similar,kind:query.kind)
                }.value
                if !Task.isCancelled { hitList = rows }
            }
    }
    private func recordRow(_ hit:RecordHit) -> some View {
        let r = hit.record
        let profile = r.plan.learner
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(profile.name.or("未命名")).font(.headline)
                Tag(r.label,.cobalt)
                Spacer()
                Text(r.day).font(.caption).monospacedDigit().foregroundStyle(Color.mutedInk)
            }
            if !profile.label.isEmpty { Text(profile.label).font(.subheadline) }
            if !profile.scores.isEmpty { Text(profile.scores.joinedNonempty()).font(.caption).foregroundStyle(Color.mutedInk) }
            if similar { Text(hit.hints.joinedNonempty()).font(.caption.weight(.semibold)).foregroundStyle(Color.brand) }
            Divider()
            HStack(spacing:6) {
                ForEach(r.plan.items.map(\.school).filter { !$0.isEmpty }.unique.prefix(4),id:\.self) { name in
                    BadgeImage(school:name,size:27)
                }
                Text("\(r.plan.items.count) 项").font(.footnote)
                Spacer()
                Text("查看并复用").font(.caption.weight(.semibold)).foregroundStyle(Color.brand)
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(Color.brand)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface(19,strong:true)
    }
}
struct ReuseView:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    let data:Catalog
    let record:Record
    @State private var levels = false
    @State private var confirm = false
    @State private var selected:Set<String> = []
    private var available:Set<String> {
        Set(record.plan.items.filter { $0.live(in:data) != nil && !model.selected.contains($0.id) }.map(\.id))
    }
    var body:some View {
        NavigationStack {
            List {
                Section {
                    Text([record.plan.learner.name,record.plan.learner.label].joinedNonempty())
                    if !record.plan.learner.scores.isEmpty { Text(record.plan.learner.scores.joinedNonempty()).font(.subheadline) }
                    Toggle("同时沿用项目定位",isOn:$levels)
                } header:{ Text([record.label,record.day].joinedNonempty()) } footer:{
                    Text("复用会追加到当前学员清单。原学员身份、成绩、推荐理由和风险备注均不会复制。")
                }
                Section {
                    ForEach(record.plan.items) { item in
                        let canAdd = item.live(in:data) != nil && !model.selected.contains(item.id)
                        Button {
                            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                        } label:{
                            HStack {
                                Image(systemName:canAdd && selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment:.leading,spacing:4) {
                                    Text(item.school).font(.caption).foregroundStyle(Color.mutedInk)
                                    Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
                                    if !canAdd {
                                        Text(model.selected.contains(item.id) ? "已在当前清单" : "需重新核对").font(.caption2)
                                    }
                                }
                                Spacer()
                                if levels { Tag(item.position,.level(item.position)) }
                            }
                        }.disabled(!canAdd)
                    }
                } header:{
                    HStack {
                        Text("项目清单")
                        Spacer()
                        Button(selected.isEmpty ? "全选" : "取消全选") { selected = selected.isEmpty ? available : [] }
                    }
                }
            }.sceneTitle("复用历史方案")
                .safeAreaInset(edge:.bottom) {
                    Button { confirm = true } label:{ Text("追加 \(selected.intersection(available).count) 个项目") }
                        .buttonStyle(SolidButton()).disabled(selected.intersection(available).isEmpty || model.conflict != nil)
                        .padding(.horizontal,16).padding(.vertical,9).background(.regularMaterial)
                }
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } } }
                .confirmationDialog("追加到\(model.plan.learner.name.or("当前学员"))的清单？",isPresented:$confirm,titleVisibility:.visible) {
                    Button("确认追加") {
                        var draft = model.plan
                        draft.include(record.plan,from:data,ids:selected.intersection(available),levels:levels)
                        if model.revise(draft,undo:true) { dismiss(); model.tab = .selected }
                    }
                    Button("取消",role:.cancel) {}
                }
                .onAppear { selected = available }
        }
    }
}
