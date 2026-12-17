import SwiftUI
import Observation

@Observable @MainActor
final class Model {
    let cloud = Cloud()
    let phoneUpdates = PhoneUpdates()
    let library = Library()
    var phase:AppPhase = .starting
    var tab:Place = .catalog
    private(set) var account:Account?
    var teacher:Bool { account?.teacher == true }
    var catalog:Catalog?
    var dataStatus = DataLocation.starting
    var dataNote = ""
    var loginMessage = ""
    var message:Message?
    var busy = false
    var progress = ""
    var isExporting:Bool { !progress.isEmpty }
    var sync = WorkspaceState.local
    var syncNote = ""
    var lastSync:Date?
    var conflict:Revision?
    var workspace = Desk()
    var plan:Plan { workspace.plan }
    private(set) var selected = Set<String>()
    var comparing = [String]()
    var fastUnlock = UserDefaults.standard.bool(forKey:"deviceGuard")
    var previews = false
    var accountEpoch = UUID()
    var credentialsPending = false
    var search = ""
    var filters = Facets()
    var showPrograms = false
    @ObservationIgnored private var saveJob:Task<Void,Never>?
    @ObservationIgnored private var refreshJob:Task<Void,Never>?
    @ObservationIgnored private var validating = false
    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var lastBackground = Date.distantPast
    @ObservationIgnored private var detailMemory = [String:Detail]()
    @ObservationIgnored private var order = [String]()
    @ObservationIgnored private var updating = false
    @ObservationIgnored private var controlledUnlock = false

    func show(_ text:String,_ title:String = "提示") { message = Message(title:title,text:text) }
    func failure(_ error:Error) async {
        if error is CancellationError { return }
        if case Issue.expired = error {
            await lockOrSignOut(error); return
        }
        if case Issue.permission = error, await cloud.identity == nil { await lockOrSignOut(error); return }
        show(humanError(error))
    }
    func bootstrap() async {
        guard phase == .starting, !busy else { return }
        #if ATLAS_PREVIEW && targetEnvironment(simulator)
        if tryPreview() { return }
        #endif
        Task { _ = try? await library.load() }
        do {
            let saved = try await cloud.hasLogin()
            if !saved { phase = .signedOut; return }
            credentialsPending = true
            if fastUnlock { phase = .locked }
            else { await resume() }
        } catch { loginMessage = humanError(error); phase = .retry }
    }
    func resume() async {
        guard !busy else { return }
        busy = true; loginMessage = ""
        defer { busy = false }
        let current = accountEpoch
        do {
            if fastUnlock {
                controlledUnlock = true
                defer { controlledUnlock = false }
                try await Device.unlock()
            }
            if let who = try await cloud.restore() {
                guard accountEpoch == current else { return }
                if who == account, catalog != nil {
                    lastCheck = Date()
                    phase = .ready
                    queue(instant:true)
                } else { try await enter(who) }
            } else { clearSession(); phase = .signedOut }
        } catch {
            if current != accountEpoch { return }
            await lockOrSignOut(error)
        }
    }
    func login(email:String, secret:String, code:Bool, role:Role) async {
        guard !busy else { return }
        loginMessage = ""; busy = true
        defer { busy = false }
        do {
            let who = try await cloud.login(email:email.trimmed.lowercased(),credential:secret,otp:code,role:role)
            credentialsPending = true
            try await enter(who)
        } catch {
            loginMessage = humanError(error)
            if credentialsPending { phase = .retry }
        }
    }
    func enter(_ who:Account) async throws {
        let key = accountEpoch
        async let local = library.load()
        let snapshot = try await Task.detached(priority:.userInitiated) { try Device.read(who) }.value
        let catalog = try await local
        guard key == accountEpoch else { return }
        clearSession()
        account = who
        credentialsPending = true
        workspace = snapshot
        selected = snapshot.plan.ids
        self.catalog = catalog
        dataStatus = .local
        lastCheck = Date()
        phase = .ready
        refreshNow()
        queue(instant:true)
        if !previews { phoneUpdates.begin(who,cloud:cloud) }
    }
    func setLock(_ enabled:Bool) async throws {
        controlledUnlock = true
        defer { controlledUnlock = false }
        try await Device.unlock()
        fastUnlock = enabled
        UserDefaults.standard.set(enabled,forKey:"deviceGuard")
    }
    func leave() {
        if phase == .ready && !controlledUnlock { lastBackground = Date() }
    }
    func foreground() async {
        guard phase == .ready, !controlledUnlock, !previews else { return }
        if fastUnlock, lastBackground > lastCheck, -lastBackground.timeIntervalSinceNow >= 30 {
            phase = .locked; return
        }
        if -lastCheck.timeIntervalSinceNow >= 300 { await revalidate() }
        if phase == .ready { phoneUpdates.foreground() }
        if teacher, sync != .sending, lastSync?.timeIntervalSinceNow ?? -100 < -60 { queue(instant:true) }
    }
    func revalidate() async {
        guard let who = account, !previews, !validating, phase == .ready else { return }
        let key = accountEpoch
        validating = true
        defer { if key == accountEpoch { validating = false } }
        do {
            try await cloud.recheck(who)
            guard key == accountEpoch else { return }
            if let next = await cloud.identity { account = next }
            lastCheck = Date()
        } catch {
            guard key == accountEpoch else { return }
            switch error {
            case Issue.expired, Issue.permission: await lockOrSignOut(error)
            default:
                // Keep an unexpired login on network faults, but do not keep leaving private views open.
                dataNote = "网络暂不可用，正在使用已加载的目录。"
                dataStatus = .retry
                if -lastCheck.timeIntervalSinceNow >= 900 { phase = .retry; loginMessage = humanError(error) }
            }
        }
    }
    func lockOrSignOut(_ error:Error) async {
        let keep = (try? await cloud.hasLogin()) ?? true
        if !keep { clearSession() }
        loginMessage = humanError(error)
        phase = keep ? .retry : .signedOut
    }
    func logout() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        phase = .starting
        clearSession()
        if !previews {
            do { try await cloud.signOut() }
            catch { loginMessage = humanError(error); phase = .retry; return }
        }
        phase = .signedOut
    }
    private func clearSession() {
        phoneUpdates.reset()
        accountEpoch = UUID()
        refreshJob?.cancel(); saveJob?.cancel()
        refreshJob = nil; saveJob = nil
        loginMessage = ""; dataNote = ""; account = nil; catalog = nil; message = nil
        credentialsPending = false; validating = false
        detailMemory.removeAll(); order.removeAll()
        comparing.removeAll(); selected.removeAll(); workspace = Desk()
        progress = ""; updating = false; conflict = nil; sync = .local; syncNote = ""; lastSync = nil
        search = ""; filters = Facets(); showPrograms = false; tab = .catalog
        lastBackground = Date.distantPast
    }

    func refreshNow() {
        guard let who = account, let base = catalog, !previews, refreshJob == nil else { return }
        let key = accountEpoch
        dataStatus = .checking
        refreshJob = Task {
            defer { if accountEpoch == key { refreshJob = nil } }
            do {
                let updated = try await cloud.refresh(who,library:library,data:base)
                guard key == accountEpoch else { return }
                if updated.stamp != base.stamp || updated.programs.count != base.programs.count {
                    catalog = updated
                    detailMemory.removeAll(); order.removeAll()
                }
                dataStatus = .synced
                dataNote = "已核对云端目录，项目详情会在打开时刷新。"
            } catch {
                guard key == accountEpoch, !Task.isCancelled else { return }
                if case Issue.expired = error { await lockOrSignOut(error); return }
                dataStatus = .retry
                dataNote = "目录核对未完成，已保留上一次完整版本。\n" + humanError(error)
            }
        }
    }
    func cached(_ project:Program) -> Detail? {
        guard let d = detailMemory[project.id], d.program.revision >= project.revision else { return nil }
        return d
    }
    func latest(_ project:Program) async throws -> Detail {
        guard let who = account else { throw Issue.expired }
        let key = accountEpoch
        if previews, let d = try await library.localDetail(project) { return d }
        guard let d = try await cloud.details(who,programs:[project]).first else { throw Issue.incomplete }
        guard key == accountEpoch, !Task.isCancelled else { throw CancellationError() }
        order.removeAll { $0 == project.id }
        if order.count >= 28 { detailMemory[order.removeFirst()] = nil }
        detailMemory[project.id] = d; order.append(project.id)
        return d
    }
    func compare(_ id:String) {
        if comparing.contains(id) { comparing.removeAll { $0 == id }; return }
        guard comparing.count < 4 else { show("一次最多对比 4 个项目，先移出一项再添加。"); return }
        comparing.append(id)
    }
    private func store(_ next:Desk) throws {
        guard let who = account else { throw Issue.expired }
        if !previews { try Device.commit(next,who) }
        workspace = next
        selected = next.plan.ids
    }
    @discardableResult func revise(_ plan:Plan, undo:Bool = false) -> Bool {
        guard plan.items.count <= 5000, plan.ids.count == plan.items.count else { show("项目已重复或超过上限。"); return false }
        guard plan != workspace.plan else { return true }
        var next = workspace
        if undo { next.before = next.plan }
        next.plan = plan; next.dirty = teacher
        do { try store(next); queue(); return true }
        catch { show(humanError(error)); return false }
    }
    func set(_ item:Choice) {
        var next = plan
        if let i = next.items.firstIndex(where:{ $0.id == item.id }) { next.items[i] = item }
        else { next.items.append(item) }
        revise(next)
    }
    func toggle(_ program:Program) {
        if selected.contains(program.id) { remove(program.id) }
        else { set(Choice(program)) }
    }
    func remove(_ id:String) {
        var next = plan; next.items.removeAll { $0.id == id }; revise(next,undo:true)
    }
    func archive(_ original:Plan,kind:String) throws {
        guard teacher else { throw Issue.permission }
        var next = workspace
        next.add(try Record(plan:original,kind:kind))
        try store(next)
        queue(instant:true)
    }
    func resolve(keepDevice:Bool) {
        guard let other = conflict else { return }
        var next = workspace
        next.before = keepDevice ? other.plan : next.plan
        if !keepDevice { next.plan = other.plan }
        next.revision = other.value
        next.dirty = keepDevice
        do {
            try store(next); conflict = nil; queue(instant:true)
        } catch { show(humanError(error)) }
    }
    func queue(instant:Bool = false) {
        guard let who = account, who.teacher, !previews else { sync = .local; return }
        guard conflict == nil else { sync = .review; return }
        if updating { return }
        let key = accountEpoch
        saveJob?.cancel()
        sync = .waiting
        saveJob = Task {
            if !instant { try? await Task.sleep(for:.milliseconds(880)) }
            guard !Task.isCancelled, key == accountEpoch else { return }
            await synchronize(who,key:key)
        }
    }
    private func valid(_ key:UUID) throws {
        guard key == accountEpoch, !Task.isCancelled else { throw CancellationError() }
    }
    private func accept(_ state:Value,_ key:UUID,sent:Plan? = nil) throws {
        try valid(key)
        let remote = try Revision(state)
        var next = workspace
        if next.merge(remote,sent:sent) {
            if workspace.revision != next.revision || workspace.dirty != next.dirty || workspace.plan != next.plan {
                try store(next)
            }
        } else { conflict = remote; sync = .review }
    }
    private func synchronize(_ who:Account,key:UUID) async {
        guard key == accountEpoch, !updating else { return }
        updating = true; sync = .sending; syncNote = ""
        defer { if key == accountEpoch { updating = false; if sync == .waiting { queue() } } }
        do {
            let remote = try await cloud.desk(who,"get")
            try accept(remote,key)
            if conflict == nil, workspace.dirty {
                let saved = plan
                let data = try await cloud.desk(who,"save",["p_expected":.count(workspace.revision),"p_snapshot":saved.json])
                try accept(data,key,sent:saved)
            }
            for id in workspace.pending {
                try valid(key)
                guard let r = workspace.records.first(where:{ $0.id == id }) else { throw Issue.incomplete }
                let row = try await cloud.desk(who,"record",["p_id":.text(id),"p_snapshot":r.json])
                try valid(key)
                guard row["id"].string == id else { throw Issue.incomplete }
                var next = workspace
                next.pending.remove(id)
                try store(next)
            }
            while true {
                try valid(key)
                let response = try await cloud.desk(who,"list",["p_after":.count(workspace.after)])
                try valid(key)
                guard case let .array(rows) = response else { throw Issue.incomplete }
                if rows.isEmpty { break }
                var next = workspace
                try next.importRecords(rows)
                try store(next)
                if rows.count < 40 { break }
            }
            lastSync = Date()
            sync = conflict != nil ? .review : (workspace.needsSync ? .waiting : .ready)
        } catch {
            guard key == accountEpoch else { return }
            if case Issue.expired = error { await lockOrSignOut(error); return }
            sync = conflict != nil ? .review : ((error as? HTTPFailure)?.status == 404 ? .unavailable : .retry)
            syncNote = sync == .unavailable ? "服务器尚未启用教师档案，当前修改仅保存在此设备。" :
                "修改已保留在本机。\n" + humanError(error)
        }
    }
}

#if ATLAS_PREVIEW && targetEnvironment(simulator)
// This code is excluded from the device build by the target check, even when
// the preview flag is set accidentally. The preview never accepts a real account.
extension Model {
    func tryPreview() -> Bool {
        guard let route = ProcessInfo.processInfo.environment["ATLAS_SCREEN"], !route.isEmpty else { return false }
        previews = true
        if route == "signin" { phase = .signedOut; return true }
        Task {
            do {
                let data = try await library.load()
                guard data.programs.count == 51, data.byID.keys.allSatisfy({ $0.hasPrefix("sample-") }) else { throw Issue.configuration }
                catalog = data
                let who = Account(id:UUID().uuidString.lowercased(),name:route == "student" ? "示例学员" : "示例老师",
                                  email:route == "student" ? "learner@example.invalid" : "staff@example.invalid",
                                  role:route == "student" ? .student : .teacher,owner:false)
                account = who
                showPrograms = route == "projects" || route == "compact"
                if route == "selected" || route == "tools" || route == "records" || route == "calendar" || route == "proof" {
                    var sample = Plan()
                    sample.items = data.programs.prefix(9).map(Choice.init)
                    sample.learner["name"] = "示例 A"
                    sample.learner["subject"] = "数据科学"
                    sample.learner["average"] = "86"
                    sample.items[0].position = "冲刺"
                    sample.items[1].position = "匹配"
                    _ = revise(sample)
                    if route == "records" {
                        try archive(sample,kind:"pdf")
                        sample.learner["name"] = "示例 B"
                        try archive(sample,kind:"manual")
                    }
                }
                comparing = data.programs.prefix(3).map(\.id)
                if route != "compare" { comparing = [] }
                switch route {
                case "student","tools": tab = .tools
                case "selected": tab = .selected
                case "records": tab = .records
                case "data": tab = .data
                default: break
                }
                phase = .ready
            } catch { loginMessage = "Fixture failed"; phase = .retry }
        }
        return true
    }
}
#endif
