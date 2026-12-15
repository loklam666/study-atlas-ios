import SwiftUI

extension OutputKind:Identifiable { var id:String { rawValue } }
struct SelectedView:View {
    @Environment(Model.self) private var model
    let data:Catalog
    @State private var profile = false
    @State private var clear = false
    @State private var delivery:OutputKind?
    @State private var review = false
    @State private var undo = false
    @State private var save = false
    @State private var limit = 32
    var body:some View {
        let current = model.plan
        let mine = current.ordered(data)
        ScrollView {
            LazyVStack(alignment:.leading,spacing:13) {
                if model.teacher {
                    profileHeader(current)
                    SyncView()
                }
                if !mine.isEmpty {
                    tools(current)
                    HStack {
                        Text("已选 \(mine.count) 项").font(.headline)
                        Spacer()
                        Menu {
                            Button("院校及 QS 排名") { var changed = current; changed.sort = "schoolQs"; model.revise(changed) }
                            Button("项目定位") { var changed = current; changed.sort = "position"; model.revise(changed) }
                        } label: {
                            Label(current.orderLabel,systemImage:"arrow.up.arrow.down").font(.caption.weight(.medium))
                        }
                    }.padding(.horizontal,5)
                    ForEach(mine.prefix(limit)) { choice in
                        if let p = choice.live(in:data) { ProgramRow(program:p,data:data,asChoice:choice) }
                        else {
                            Plate("待核对项目","exclamationmark.triangle") {
                                Text([choice.school,choice.title].joinedNonempty()).font(.subheadline)
                                Text("项目编号或院校归属发生变化，导出前请重新核对。").font(.caption)
                                MissingItem(choice:choice)
                            }
                        }
                    }
                    More(current:$limit,total:mine.count)
                } else {
                    Empty("还没有选择项目","bookmark",model.teacher ? "从院校中添加项目，或复用历史手册的项目清单。" : "在院校和项目详情中点书签，加入你的选校清单。")
                    Button { model.tab = .catalog } label: { Label("去选项目",systemImage:"plus") }.buttonStyle(SolidButton())
                    if model.teacher {
                        Button { model.tab = .records } label:{ Label("从学员档案复用",systemImage:"folder").frame(maxWidth:.infinity,minHeight:44).surface(16) }
                    }
                }
                if model.workspace.before != nil {
                    Button("恢复上一次清单") { undo = true }.font(.subheadline.weight(.medium))
                        .frame(maxWidth:.infinity,minHeight:44).surface(14)
                }
            }.padding(.horizontal,14).padding(.vertical,10)
        }.listCanvas().sceneTitle("已选项目")
            .toolbar {
                if model.teacher {
                    ToolbarItem(placement:.topBarTrailing) {
                        Button { clear = true } label: { Label("新学员",systemImage:"person.badge.plus") }
                            .disabled(model.plan.empty || model.conflict != nil)
                    }
                }
                ToolbarItem(placement:.topBarLeading) {
                    NavigationLink(value:Screen.compare) { Label("对比",systemImage:"rectangle.split.2x1") }
                }
            }.sheet(isPresented:$profile) { ProfileForm(profile:model.plan.learner) }
            .sheet(item:$delivery) { k in ExportOptions(kind:k,source:model.plan) }
            .sheet(isPresented:$review) { PlanReview(data:data) }
            .confirmationDialog("新建学员清单？",isPresented:$clear,titleVisibility:.visible) {
                if !current.learner.name.isEmpty && !current.items.isEmpty {
                    Button("留档当前方案并新建") {
                        do { try model.archive(current,kind:"manual"); model.revise(Plan(),undo:true); profile = true }
                        catch { model.show(humanError(error)) }
                    }
                }
                Button("切换到空白清单",role:.destructive) { if model.revise(Plan(),undo:true) { profile = true } }
                Button("取消",role:.cancel) {}
            } message:{ Text("已留档的手册会保留。空白清单也会同步到同账号的其他设备。") }
            .confirmationDialog("恢复上一次清单？",isPresented:$undo,titleVisibility:.visible) {
                Button("确认恢复") { if let before = model.workspace.before { model.revise(before,undo:true) } }
                Button("取消",role:.cancel) {}
            } message:{ Text("将替换当前清单和学员资料，可再次切换回来。") }
            .confirmationDialog("保存本次方案？",isPresented:$save,titleVisibility:.visible) {
                Button("保存记录") {
                    do { try model.archive(current,kind:"manual"); model.show("已保存在本账号的学员档案。","已留档") }
                    catch { model.show(humanError(error)) }
                }
                Button("取消",role:.cancel) {}
            } message:{ Text("\(current.learner.name) · \(mine.count) 个项目") }
    }
    func profileHeader(_ current:Plan) -> some View {
        Button { profile = true } label:{
            HStack(spacing:13) {
                Image(systemName:"person.crop.circle").font(.title).foregroundStyle(Color.brand)
                VStack(alignment:.leading,spacing:5) {
                    Text(current.learner.name.or("填写学员背景")).font(.headline)
                    Text(current.learner.label.or("姓名或代号 · 本科院校 · 专业")).font(.caption).foregroundStyle(Color.mutedInk)
                    if !current.learner.scores.isEmpty { Text(current.learner.scores.joinedNonempty()).font(.caption).foregroundStyle(Color.mutedInk) }
                }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName:"pencil").font(.body).foregroundStyle(Color.mutedInk)
            }.padding(16).surface(20,strong:true)
        }.invisibleLink()
    }
    func export(_ kind:OutputKind) {
        if model.teacher && model.plan.learner.name.isEmpty { profile = true }
        else if model.conflict != nil { model.show("请先处理两端清单的版本差异。") }
        else { delivery = kind }
    }
    func tools(_ current:Plan) -> some View {
        VStack(spacing:10) {
            Button { export(.pdf) } label: { Label("导出 PDF 手册",systemImage:"book") }.buttonStyle(SolidButton())
            HStack(spacing:5) {
                action("Excel","tablecells") { export(.excel) }
                Divider().frame(height:17)
                action("核对","checklist") { review = true }
                if model.teacher {
                    Divider().frame(height:17)
                    action("留档","folder.badge.plus") {
                        if current.learner.name.isEmpty { profile = true } else { save = true }
                    }
                }
            }.padding(.horizontal,6).surface(16)
        }
    }
    func action(_ title:String,_ symbol:String,_ press:@escaping ()->Void) -> some View {
        Button(action:press) {
            Label(title,systemImage:symbol).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(Color.ink).frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }
    }
}
struct MissingItem:View {
    @Environment(Model.self) var model
    let choice:Choice
    @State private var confirm = false
    var body:some View {
        Button("移出清单") { confirm = true }.confirmationDialog("移出待核对项目？",isPresented:$confirm,titleVisibility:.visible) {
            Button("移出",role:.destructive) { model.remove(choice.id) }
        }
    }
}
struct SyncView:View {
    @Environment(Model.self) var model
    @State private var open = false
    var body:some View {
        Button {
            if model.conflict != nil { open = true }
            else { model.queue(instant:true) }
        } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Label(model.sync.rawValue,systemImage:model.sync.icon).font(.caption.weight(.medium))
                        .foregroundStyle(model.conflict == nil ? Color.mutedInk : .brand)
                    if let date = model.lastSync { Text(date,style:.time).font(.caption2).foregroundStyle(Color.mutedInk) }
                    Spacer()
                    Text(model.conflict == nil ? "同步" : "核对版本").font(.caption.weight(.semibold))
                }
                if !model.syncNote.isEmpty { Text(model.syncNote).font(.caption).foregroundStyle(Color.mutedInk).multilineTextAlignment(.leading) }
            }.padding(.horizontal,13).padding(.vertical,10).frame(minHeight:43).surface(15)
        }.disabled(model.sync == .sending || model.previews).sheet(isPresented:$open) {
            if let other = model.conflict { ConflictView(device:model.plan,remote:other) }
        }
    }
}
struct ConflictView:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    let device:Plan
    let remote:Revision
    @State private var keep = false
    @State private var confirm = false
    var body:some View {
        NavigationStack {
            List {
                Section { Text("两端清单均有变动。核对后选择要同步的版本，另一个版本会暂存为上一次清单。") }
                section("此 iPhone",plan:device,keep:true)
                section("云端 · " + remote.date,plan:remote.plan,keep:false)
            }.sceneTitle("核对版本").toolbar { ToolbarItem(placement:.cancellationAction) { Button("稍后") { dismiss() } } }
                .confirmationDialog(keep ? "用此手机上的清单更新云端？" : "用云端清单替换本机版本？",isPresented:$confirm,titleVisibility:.visible) {
                    Button("确认使用该版本") {
                        guard remote == model.conflict, device == model.plan else { dismiss(); return }
                        model.resolve(keepDevice:keep); dismiss()
                    }
                    Button("取消",role:.cancel) {}
                }
        }
    }
    func section(_ label:String,plan:Plan,keep local:Bool) -> some View {
        Section(label) {
            Text([plan.learner.name.or("未命名"),"\(plan.items.count) 个项目"].joinedNonempty()).font(.headline)
            Text(plan.learner.label).font(.caption)
            ForEach(plan.items) { item in
                Text([item.school,item.title,item.position].joinedNonempty()).font(.footnote)
            }
            Button("使用这一版") { keep = local; confirm = true }
        }
    }
}
struct PlanReview:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    let data:Catalog
    @State var dates = false
    var body:some View {
        NavigationStack {
            VStack(spacing:0) {
                Picker("核对内容",selection:$dates) {
                    Text("定位和资料").tag(false)
                    Text("申请时间表").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal,16).padding(.vertical,8)
                if dates { DeadlineBoard(data:data) }
                else { fields }
            }.sceneTitle("清单核对")
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
    private var fields:some View {
            List {
                Section("项目定位") {
                    ForEach(Choice.levels,id:\.self) { level in
                        let n = model.plan.items.filter { $0.position == level }.count
                        if n > 0 { KeyValue(level,"\(n) 个") }
                    }
                }
                Section {
                    ForEach(model.plan.items) { choice in
                        VStack(alignment:.leading,spacing:7) {
                            Text(choice.title).font(.subheadline.bold())
                            if let p = choice.live(in:data) {
                                let blanks = ["项目时长","项目学费","语言要求","项目官网"].filter { p[$0].isEmpty }
                                Text(blanks.isEmpty ? "基础字段已收录" : "待核对 · " + blanks.joined(separator:"、"))
                                    .font(.caption).foregroundStyle(blanks.isEmpty ? Color.mutedInk : .brand)
                                if let url = p.link { QuickLink(label:"打开官网",url:url) }
                            } else { Text("项目已下架或院校变动").font(.caption).foregroundStyle(Color.brand) }
                        }
                    }
                } header:{ Text("目录字段完整性") } footer:{ Text("这里只核对基础字段是否留空。申请资格和日期请另查最新官网。") }
            }
    }
}

private struct DeadlineBoard:View {
    @Environment(Model.self) private var model
    let data:Catalog
    private struct Row:Identifiable {
        var id:String { choice.id }
        let choice:Choice
        let day:IntakeDate?
        let season:String
        let note:String
        let url:URL?
        init(choice:Choice,project:Program?,detail:Detail?,today:String) {
            self.choice = choice
            let item = detail?.program ?? project
            let events = detail?.events ?? []
            let review = detail?.needsReview ?? true
            self.day = IntakeDate.upcoming(events,review:review,day:today)
            self.season = detail?.season ?? ""
            self.url = item?["申请时间来源"].safeLink ?? item?.link
            if project == nil { note = "院校或项目有变化，请重新核对" }
            else if detail == nil { note = "暂未取得时间资料" }
            else if review { note = "本季日期待核实" }
            else if let day { note = [day.label,day.context,day.clock].joinedNonempty() }
            else if events.contains(where:\.finalDay) { note = "仅收录了较早的截止日期" }
            else if item?["录取机制"].contains("滚动") == true { note = "滚动录取，请确认名额" }
            else { note = "未收录明确的截止日期" }
        }
    }
    @State private var rows = [Row]()
    @State private var loading = true
    @State private var message = ""
    @State private var limit = 60
    @State private var ask = 0
    var body:some View {
        let soon = rows.filter { $0.day != nil }
        let unknown = rows.filter { $0.day == nil }
        let choices = Array(model.plan.ordered(data).prefix(limit))
        List {
            Section {
                HStack {
                    if loading { ProgressView() }
                    Text(loading ? "正在核对日期" : message)
                        .font(.caption).foregroundStyle(Color.mutedInk)
                    Spacer()
                    if !model.previews {
                        Button("核对最新") { ask += 1 }.font(.footnote.weight(.medium)).disabled(loading)
                    }
                }
                Text("每个项目列出最近一个申请截止日，按学校公布的日期排列。不同身份和地区可能适用不同轮次，递交前请核对时区、资格和官网说明。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !soon.isEmpty {
                Section("近期截止 · " + String(soon.count)) {
                    ForEach(soon) { entry in cell(entry) }
                }
            }
            if !unknown.isEmpty {
                Section("需核对或未公布 · " + String(unknown.count)) {
                    ForEach(unknown) { entry in cell(entry) }
                }
            }
            if choices.count < model.plan.items.count {
                Button("已查 \(choices.count) / \(model.plan.items.count) 项，继续查看") { limit += 60 }
                    .disabled(loading)
            }
        }
        .task(id:Check(plan:choices,stamp:data.stamp,nonce:ask)) { await refresh(choices) }
    }
    private struct Check:Equatable { let plan:[Choice]; let stamp:String; let nonce:Int }
    private func cell(_ row:Row) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                if let day = row.day {
                    Text(day.date).font(.headline).monospacedDigit().foregroundStyle(Color.brand)
                }
                if !row.season.isEmpty { Text(row.season).font(.caption).foregroundStyle(Color.mutedInk) }
            }
            HStack(spacing:10) {
                BadgeImage(school:row.choice.school,size:34)
                VStack(alignment:.leading,spacing:3) {
                    Text(row.choice.school).font(.caption.weight(.medium)).foregroundStyle(Color.mutedInk)
                    Text(data.byID[row.id]?.title ?? row.choice.title).font(.subheadline.weight(.semibold))
                }
            }
            Text(row.note).font(.footnote).foregroundStyle(Color.mutedInk)
            if let url = row.url { QuickLink(label:"核对官网",url:url) }
        }.padding(.vertical,5)
    }
    private func refresh(_ choices:[Choice]) async {
        guard let who = model.account else { return }
        let key = model.accountEpoch
        loading = true
        var details = [String:Detail]()
        for choice in choices {
            guard !Task.isCancelled, key == model.accountEpoch else { return }
            if let project = choice.live(in:data) {
                if let cached = model.cached(project) { details[choice.id] = cached }
                else { details[choice.id] = try? await model.library.localDetail(project) }
            }
        }
        var status = "已保存的项目资料 · " + String(choices.count) + " 项"
        if ask > 0 && !model.previews {
            do {
                let projects = choices.compactMap { $0.live(in:data) }
                let live = try await model.cloud.details(who,programs:projects)
                for item in live { details[item.program.id] = item }
                status = "刚刚核对了 " + String(live.count) + " 个在库项目"
            } catch is CancellationError { return }
            catch Issue.expired { if key == model.accountEpoch { await model.failure(Issue.expired) }; return }
            catch { status = "暂未连上，显示已保存的资料" }
        }
        guard key == model.accountEpoch, !Task.isCancelled else { return }
        let today = dayStamp()
        let computed = choices.map { choice in
            Row(choice:choice,project:choice.live(in:data),detail:details[choice.id],today:today)
        }
        rows = computed.sorted { ($0.day?.date ?? "9999",$0.choice.school) < ($1.day?.date ?? "9999",$1.choice.school) }
        message = status
        loading = false
    }
}
