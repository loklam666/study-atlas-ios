import SwiftUI

struct NewsFeed:View {
    @Environment(Model.self) private var model
    let data:Catalog
    var program:Program?
    var visible = true
    @State private var composing:Program?
    @State private var automatic = false
    @State private var rows = [Update]()
    @State private var busy = false
    @State private var all = false
    @State private var problem = ""
    @State private var search = ""
    @State private var refresh = 0
    @State private var generation = UUID()
    private var shown:[Update] {
        let query = search.indexed
        if query.isEmpty { return rows }
        return rows.filter { event in
            ["school","title","body","category"].map { event.raw[$0].string }.joined().indexed.contains(query)
        }
    }
    var body:some View {
        Group {
            if program == nil {
                content.background { CanvasBackground() }.sceneTitle("项目动态")
            } else { content }
        }.sheet(item:$composing) { p in
            ComposeUpdate(program:p) { automatic = false; refresh += 1 }
        }
    }
    private var content:some View {
        VStack(spacing:8) {
            HStack {
                Picker("来源",selection:$automatic) {
                    Text("教师记录").tag(false)
                    Text("资料更新").tag(true)
                }.pickerStyle(.segmented)
                if let p = program {
                    Button { composing = p } label: {
                        Label("写动态",systemImage:"square.and.pencil").font(.subheadline.weight(.semibold)).fixedSize()
                    }.frame(minHeight:44)
                }
            }.padding(.horizontal,16)
            if program == nil {
                SearchBar("搜索已加载的动态",text:$search).padding(.horizontal,16)
            }
            ScrollView {
                LazyVStack(spacing:12) {
                    if program == nil && !automatic {
                        Text("进入对应项目，在「动态」里撰写更新。")
                            .font(.caption).foregroundStyle(Color.mutedInk).padding(11).frame(maxWidth:.infinity).surface(14)
                    }
                    if !problem.isEmpty {
                        Empty(problem,"wifi.exclamationmark")
                        Button("重新加载") { refresh += 1 }.buttonStyle(.bordered)
                    }
                    if shown.isEmpty && !busy && problem.isEmpty {
                        Empty(search.isEmpty ? "暂无项目动态" : "当前列表没有匹配内容","text.bubble",
                              automatic ? "可切换至教师记录查看手动添加的项目变化。" : "")
                    }
                    ForEach(shown) { event in update(event) }
                    if busy { ProgressView().padding(22) }
                    else if !all && !rows.isEmpty { Button("加载更多动态") { Task { await load(append:true) } }.buttonStyle(.bordered) }
                }.padding(.horizontal,14).padding(.bottom,18)
            }.scrollDismissesKeyboard(.interactively).refreshable { await load(append:false) }
        }
        .task(id:"\(automatic)-\(visible)-\(refresh)") {
            if visible { await load(append:false) }
        }
    }
    func update(_ item:Update) -> some View {
        let v = item.raw
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                if item.important { Image(systemName:"pin.fill").font(.caption).foregroundStyle(Color.brand) }
                Tag(v["category"].string.or("项目更新"))
                if !item.visible && !automatic { Tag("内部草稿",.cobalt) }
                Spacer()
                Text(String(item.date.prefix(10))).font(.caption).foregroundStyle(Color.mutedInk)
            }
            Text(v["title"].string).font(.headline)
            if program == nil {
                ForEach(item.projects.compactMap { data.byID[$0] }) { p in
                    NavigationLink(value:Screen.program(p.id)) {
                        HStack(spacing:6) {
                            BadgeImage(school:p.school,size:25)
                            Text([p.school,p.title].joinedNonempty()).font(.caption.weight(.medium))
                            Image(systemName:"arrow.up.right").font(.caption2)
                        }
                    }
                }
            }
            BodyLines(v["body"].string)
            if let url = v["source"].string.safeLink { QuickLink(label:"查看核实来源",url:url) }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface(20,strong:true)
    }
    func load(append:Bool) async {
        guard let who = model.account, who.teacher else { return }
        let key = UUID()
        generation = key
        if !append { rows = []; all = false }
        busy = true; problem = ""
        defer { if generation == key { busy = false } }
        do {
            if model.previews { all = true; return }
            let values = try await model.cloud.updates(who,program:program?.id,automatic:automatic,offset:rows.count)
            guard generation == key, !Task.isCancelled else { return }
            var ids = Set(rows.map(\.id))
            let extra = values.filter { ids.insert($0.id).inserted }
            rows += extra
            all = values.count < 50 || extra.isEmpty
        } catch is CancellationError {} catch Issue.expired { await model.failure(Issue.expired) }
          catch { if generation == key { problem = humanError(error) } }
    }
}
struct ComposeUpdate:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    @State private var value:Change
    @State private var busy = false
    @State private var problem = ""
    @State private var confirm = false
    let finish:()->Void
    init(program:Program,finish:@escaping ()->Void) {
        _value = State(initialValue:Change(program:program))
        self.finish = finish
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("关联项目") {
                    Text([value.program.school,value.program.title].joinedNonempty()).font(.subheadline.weight(.medium))
                    Picker("变动类型",selection:$value.subject) {
                        ForEach(Change.subjects,id:\.self) { Text($0).tag($0) }
                    }
                    Toggle("教师观察，仅作内部记录",isOn:$value.observation)
                        .onChange(of:value.observation) { if value.observation { value.publish = false } }
                }
                Section("变动内容") {
                    TextField("标题",text:$value.title)
                    TextField("写明变动时间、原要求和新要求",text:$value.text,axis:.vertical).lineLimit(4...12)
                    TextField("申请季（选填）",text:$value.cycle)
                    Toggle("指定生效日",isOn:Binding(get:{ value.effective != nil },set:{ value.effective = $0 ? Date() : nil }))
                    if value.effective != nil {
                        DatePicker("生效日",selection:Binding(get:{ value.effective ?? Date() },set:{ value.effective = $0 }),displayedComponents:.date)
                    }
                }
                Section("依据与可见范围") {
                    TextField("官网依据链接",text:$value.source).keyboardType(.URL)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let url = value.program.link { Button("填入当前项目官网") { value.source = url.absoluteString } }
                    if !value.source.isEmpty {
                        DatePicker("核实日",selection:$value.verified,in:...Date(),displayedComponents:.date)
                    }
                    Toggle("标记为重要",isOn:$value.important)
                    Toggle("发布到项目动态",isOn:$value.publish).disabled(value.observation)
                    Text(value.publish ? "请确认官网可核验本次变动，并移除个人信息。" : "仅保存为教师内部草稿。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(Color.brand) }
            }.scrollDismissesKeyboard(.interactively)
                .sceneTitle("写项目动态").interactiveDismissDisabled(busy || !value.text.isEmpty)
                .disabled(busy)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement:.confirmationAction) {
                        Button(value.publish ? "发布" : "存草稿") {
                            do { _ = try value.validated(); confirm = true } catch { problem = humanError(error) }
                        }.disabled(busy)
                    }
                }.alert(value.publish ? "确认发布这条动态？" : "保存到教师端？",isPresented:$confirm) {
                    Button("取消",role:.cancel) {}
                    Button(value.publish ? "确认发布" : "确认保存") { Task { await save() } }
                } message:{
                    Text([value.program.school,value.program.title,value.title,
                          value.publish ? "将写入共享项目动态。" : "仅供教师查看。"].joined(separator:"\n"))
                }
        }
    }
    func save() async {
        guard let who = model.account, !busy else { return }
        guard !model.previews else { problem = "示例预览不连接服务器。"; return }
        busy = true; problem = ""
        defer { busy = false }
        do {
            _ = try await model.cloud.write(who,change:value)
            dismiss(); finish()
        } catch Issue.expired { dismiss(); await model.failure(Issue.expired) }
        catch { problem = humanError(error) }
    }
}
struct ReferenceView:View {
    @Environment(Model.self) var model
    let program:Program
    let visible:Bool
    @State private var marks:Marks?
    @State private var status = ""
    @State private var reload = 0
    var body:some View {
        ScrollView {
            VStack(spacing:14) {
                if let marks {
                    if marks.values.isEmpty {
                        Empty("尚无有效案例","person.2","未找到可用于计算的录取成绩。")
                    } else {
                        Plate("案例参考","person.2") {
                            KeyValue("有效录取",String(marks.values.count))
                            Divider()
                            metric("参考线",marks.line)
                            metric("最低分",marks.values.first)
                            metric("平均分",marks.mean)
                            metric("中位数",marks.median)
                        }
                        Plate("如何理解参考线","info.circle",tone:.cobalt) {
                            Text("仅统计已录取且成绩在 40 至 100 分之间的案例。至少有两个有效成绩时，取最低分与平均分的均值作为参考线。")
                                .font(.subheadline).lineSpacing(5)
                            Text("案例来自内部记录，样本可能较少。校方要求请以官网为准。")
                                .font(.caption).foregroundStyle(Color.mutedInk)
                        }
                    }
                } else if !status.isEmpty {
                    Empty(status,"wifi.exclamationmark")
                    Button("重试") { reload += 1 }.buttonStyle(.bordered)
                } else { ProgressView().padding() }
            }.padding(15)
        }.task(id:"\(visible)-\(reload)") {
            guard visible, let who = model.account, who.teacher else { return }
            status = ""
            if model.previews { marks = Marks([]); return }
            do { marks = try await model.cloud.marks(who,program:program.id) }
            catch is CancellationError {} catch Issue.expired { await model.failure(Issue.expired) }
            catch { status = humanError(error) }
        }
    }
    func metric(_ label:String,_ v:Double?) -> some View {
        KeyValue(label,v?.formatted(.number.precision(.fractionLength(0...1))) ?? "样本不足")
    }
}
