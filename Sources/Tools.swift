import SwiftUI

struct ToolsView:View {
    @Environment(Model.self) var model
    let data:Catalog
    @State private var confirm = false
    @State private var password = false
    @State private var review = false
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                if let account = model.account {
                    identity(account)
                    if account.teacher { SyncView() }
                    Plate("常用工具","square.grid.2x2") {
                        NavigationLink(value:Screen.compare) { row("项目对比","rectangle.split.2x1","已选 \(model.comparing.count) / 4") }
                        Divider()
                        Button { review = true } label:{ row("选校清单核对","checklist","\(model.selected.count) 个项目") }
                            .disabled(model.selected.isEmpty)
                        if account.teacher {
                            Divider()
                            NavigationLink(value:Screen.updates) { row("项目动态","text.bubble","教师记录与资料更新") }
                        }
                    }.buttonStyle(.plain)
                    if !model.previews && account.teacher && Product.current.distribution != nil {
                        PhoneUpdateCard(manager:model.phoneUpdates)
                    }
                    Plate("应用设置","slider.horizontal.3",tone:.cobalt) {
                        NavigationLink(value:Screen.settings) { row("外观与隐私","circle.lefthalf.filled","") }
                        if !model.previews {
                            Divider()
                            Button { password = true } label: { row("设置登录密码","key","") }
                        }
                        Divider()
                        Button { model.refreshNow() } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:5) {
                                    Text("项目目录").font(.subheadline.weight(.semibold))
                                    Text("\(data.programs.count) 个项目 · \(data.schools.count) 所院校").font(.caption).foregroundStyle(Color.mutedInk)
                                }
                                Spacer()
                                if model.dataStatus == .checking { ProgressView() }
                                else { Label(model.dataStatus == .synced ? "已核对" : "刷新",systemImage:"arrow.clockwise").font(.footnote) }
                            }
                        }.disabled(model.dataStatus == .checking || model.previews)
                        if !model.dataNote.isEmpty { Text(model.dataNote).font(.caption).foregroundStyle(Color.mutedInk) }
                    }.buttonStyle(.plain)
                    if !model.previews {
                        Plate("更多资源","safari",tone:.cobalt) {
                            if let url = Product.current.portal(account.role).safeLink {
                                QuickLink(label:account.teacher ? "教师网页版 · 资料维护与权限" : "学员网页版",url:url)
                            }
                            if account.teacher {
                                ForEach(Product.current.links.keys.sorted(),id:\.self) { name in
                                    if let url = Product.current.links.val(name).safeLink { Divider(); QuickLink(label:name,url:url) }
                                }
                            }
                            Text("在 Safari 打开，按网站权限登录。").font(.caption).foregroundStyle(Color.mutedInk)
                        }
                        Button("退出当前账号",role:.destructive) { confirm = true }
                            .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity,minHeight:48).surface(16)
                    }
                    Text("\(Product.current.name) · \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") · \(model.previews ? "预览" : "内部测试")")
                        .font(.caption2.weight(.medium)).foregroundStyle(Color.mutedInk).padding(.vertical,6).padding(.horizontal,12)
                        .background(.thinMaterial,in:Capsule()).frame(maxWidth:.infinity)
                }
            }.padding(16)
        }.listCanvas().navigationTitle("工作台")
            .sheet(isPresented:$password) { PasswordForm() }
            .sheet(isPresented:$review) { PlanReview(data:data) }
            .confirmationDialog("退出当前账号？",isPresented:$confirm,titleVisibility:.visible) {
                Button("退出登录",role:.destructive) { Task { await model.logout() } }
                Button("取消",role:.cancel) {}
            } message:{
                Text(model.workspace.needsSync ? "尚有内容未同步，当前设备会为这个账号保留本机记录。" : "本机档案保留在当前账号下，切换后其他账号不可见。")
            }
    }
    private func identity(_ account:Account) -> some View {
        HStack(spacing:12) {
            Mark(size:53)
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(account.name).font(.headline)
                    Tag(account.role.title + "端")
                }
                Text(account.email).font(.caption).foregroundStyle(Color.mutedInk).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength:0)
        }.padding(17).surface(22,strong:true)
    }
    func row(_ title:String,_ icon:String,_ note:String) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).font(.body).frame(width:25).foregroundStyle(Color.mutedInk)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
            Spacer(minLength:0)
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(Color.mutedInk).multilineTextAlignment(.trailing) }
            Image(systemName:"chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Color.mutedInk)
        }.frame(minHeight:38).contentShape(Rectangle())
    }
}
struct SettingsView:View {
    @Environment(Model.self) var model
    @AppStorage("wallpaper") private var chosen = Appearance.auto
    @AppStorage("layout") private var layout = Layout.grid
    @AppStorage("density") private var density = Density.relaxed
    @State private var validating = false
    @State private var notice = ""
    var body:some View {
        Form {
            Section {
                Picker("院校布局",selection:$layout) {
                    ForEach(Layout.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("显示大小",selection:$density) {
                    ForEach(Density.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            } header:{ Text("浏览布局") } footer:{
                Text("系统字体较大时优先保证文字可读，院校自动改为单列。")
            }
            Section("背景与外观") {
                ForEach(Appearance.allCases,id:\.self) { option in
                    Button { chosen = option } label:{
                        HStack(spacing:12) {
                            if !option.photo.isEmpty, let image = UIImage(named:option.photo), option != .auto {
                                Image(uiImage:image).resizable().scaledToFill().frame(width:58,height:38)
                                    .clipShape(RoundedRectangle(cornerRadius:10))
                            } else {
                                Image(systemName:option.glyph).frame(width:58,height:38).foregroundStyle(Color.mutedInk)
                                    .background(.thinMaterial,in:RoundedRectangle(cornerRadius:10))
                            }
                            Text(option.rawValue).foregroundStyle(Color.ink)
                            Spacer()
                            if chosen == option { Image(systemName:"checkmark") }
                        }
                    }.accessibilityAddTraits(chosen == option ? .isSelected : [])
                }
            }
            if !model.previews {
                Section {
                    Toggle("使用面容、指纹或设备密码",isOn:Binding(get:{ model.fastUnlock },set:{ enabled in
                        validating = true; notice = ""
                        Task {
                            defer { validating = false }
                            do { try await model.setLock(enabled) } catch { notice = humanError(error) }
                        }
                    })).disabled(validating)
                    if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(Color.brand) }
                } header:{ Text("应用锁") } footer:{
                    Text("启用后，启动应用或离开 30 秒后返回时需要解锁。登录最长保留 30 天，账号授权仍由服务器确认。")
                }
            }
        }.listCanvas().sceneTitle("外观与隐私")
    }
}
struct PasswordForm:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    @State private var a = ""
    @State private var b = ""
    @State private var note = ""
    @State private var busy = false
    @State private var confirm = false
    var body:some View {
        NavigationStack {
            Form {
                Section("为当前账号设置新密码") {
                    SecureField("新密码，至少 8 位",text:$a).textContentType(.newPassword)
                    SecureField("再次输入",text:$b).textContentType(.newPassword)
                    if !note.isEmpty { Text(note).foregroundStyle(Color.brand) }
                }
            }.disabled(busy).sceneTitle("登录密码")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("更新") { confirm = true }.disabled(a.count < 8 || a != b || busy)
                    }
                }
                .confirmationDialog("修改当前账号的密码？",isPresented:$confirm,titleVisibility:.visible) {
                    Button("确认更新") {
                        guard let who = model.account else { return }
                        busy = true
                        Task {
                            defer { busy = false; a = ""; b = "" }
                            do { try await model.cloud.setPassword(who,a); dismiss(); model.show("请使用新密码登录其他设备。","更新成功") }
                            catch Issue.expired { dismiss(); await model.failure(Issue.expired) }
                            catch { note = humanError(error) }
                        }
                    }
                    Button("取消",role:.cancel) {}
                }
                .interactiveDismissDisabled(busy)
        }
    }
}
