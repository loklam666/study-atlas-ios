import SwiftUI

@main
struct StudyAtlasApp:App {
    @State private var model = Model()
    @AppStorage("wallpaper") private var theme = Appearance.auto
    @AppStorage("density") private var density = Density.relaxed
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var size
    #if ATLAS_PREVIEW && targetEnvironment(simulator)
    init() {
        let defaults = UserDefaults.standard
        let route = ProcessInfo.processInfo.environment["ATLAS_SCREEN"] ?? ""
        defaults.set(route == "night" || route == "nightDetail" ? Appearance.night.rawValue : Appearance.alpine.rawValue,forKey:"wallpaper")
        defaults.set((route == "large" ? Density.large : (route == "compact" ? Density.dense : Density.relaxed)).rawValue,forKey:"density")
        defaults.set(Layout.grid.rawValue,forKey:"layout")
    }
    #endif
    private var adjusted:DynamicTypeSize {
        if size > .large { return max(density.size,size) }
        return density.size
    }
    var body:some Scene {
        WindowGroup {
            RootView().environment(model).tint(Color.brand)
                .dynamicTypeSize(adjusted)
                .preferredColorScheme(theme.theme)
                .overlay {
                    if scene != .active && model.phase == .ready {
                        ZStack {
                            Color(uiColor:.systemBackground).ignoresSafeArea()
                            Mark(size:72)
                        }.accessibilityHidden(true)
                    }
                }
                .onChange(of:scene) { _,phase in
                    if phase == .background { model.leave() }
                    if phase == .active { Task { await model.foreground() } }
                }
        }
    }
}
struct RootView:View {
    @Environment(Model.self) private var model
    var body:some View {
        @Bindable var m = model
        ZStack {
            CanvasBackground()
            switch model.phase {
            case .starting:
                VStack(spacing:22) {
                    Mark(size:72)
                    ProgressView().controlSize(.regular)
                }
            case .ready:
                if let catalog = model.catalog {
                    #if ATLAS_PREVIEW && targetEnvironment(simulator)
                    if model.previews { PreviewFlow(data:catalog) }
                    else { MainTabs(data:catalog).id(model.accountEpoch) }
                    #else
                    MainTabs(data:catalog).id(model.accountEpoch)
                    #endif
                }
            case .signedOut: SignIn()
            case .retry,.locked:
                VStack(spacing:18) {
                    Mark(size:60)
                    Text(model.phase == .locked ? "解锁选校工作台" : "重新连接").font(.title2.bold())
                    if !model.loginMessage.isEmpty {
                        Text(model.loginMessage).font(.subheadline).foregroundStyle(Color.mutedInk)
                    }
                    Button { Task { await model.resume() } } label: {
                        if model.busy { ProgressView() }
                        else { Label(model.phase == .locked ? "解锁" : "重试",systemImage:model.phase == .locked ? "lock.open" : "arrow.clockwise") }
                    }.buttonStyle(SolidButton())
                    Button("使用其他账号") { Task { await model.logout() } }.padding(.vertical,8)
                }.multilineTextAlignment(.center).disabled(model.busy).padding(24).surface(30,strong:true)
                    .frame(maxWidth:470).padding(20)
            }
        }
        .alert(item:$m.message) { message in
            Alert(title:Text(message.title),message:Text(message.text),dismissButton:.default(Text("知道了")))
        }
        #if ATLAS_PREVIEW && targetEnvironment(simulator)
        .task(id:model.phase) {
            if model.previews && (model.phase == .signedOut || model.phase == .ready) { await PreviewFlow.signal() }
        }
        #endif
        .task { await model.bootstrap() }
        .task(id:model.accountEpoch) {
            guard model.phase == .ready, !model.previews else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(300)) } catch { return }
                if UIApplication.shared.applicationState == .active, model.phase == .ready {
                    await model.revalidate()
                    if model.sync == .retry { model.queue(instant:true) }
                }
            }
        }
    }
}
struct MainTabs:View {
    @Environment(Model.self) private var model
    let data:Catalog
    @ViewBuilder private func destination(_ s:Screen) -> some View {
        switch s {
        case let .school(name,query,facets): SchoolView(data:data,name:name,query:query,limits:facets)
        case let .projects(school,faculty,query,limits):
            ProjectList(data:data,school:school,faculty:faculty,query:query,limits:limits)
        case let .program(id):
            if let p = data.byID[id] { ProgramView(data:data,project:p).id(id) }
            else { Empty("项目暂不可用","doc.badge.ellipsis","项目可能已更名、合并或下架。请返回院校核对。").padding() }
        case .compare: Comparison(data:data)
        case .rankings: RankingView(data:data)
        case .admissions: AdmissionsView(data:data)
        case .updates:
            if model.teacher { NewsFeed(data:data,program:nil) }
        case .workshop: ToolsView(data:data)
        case .profiles:
            if model.teacher { HistoryView(data:data) }
        case .settings: SettingsView()
        case .home: ExploreView(data:data)
        }
    }
    @ViewBuilder private func stack<V:View>(@ViewBuilder _ content:() -> V) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for:Screen.self) { screen in destination(screen) }
        }
    }
    var body:some View {
        @Bindable var m = model
        TabView(selection:$m.tab) {
            stack { ExploreView(data:data) }.tabItem { Label("选项目",systemImage:"safari") }.tag(Place.catalog)
            stack { SelectedView(data:data) }.tabItem { Label("已选",systemImage:"bookmark") }
                .badge(model.selected.count).tag(Place.selected)
            stack { DataView(data:data) }.tabItem { Label("数据",systemImage:"chart.xyaxis.line") }.tag(Place.data)
            if model.teacher {
                stack { HistoryView(data:data) }.tabItem { Label("档案",systemImage:"folder") }.tag(Place.records)
            }
            stack { ToolsView(data:data) }.tabItem { Label("工作台",systemImage:"square.grid.2x2") }
                .badge(model.phoneUpdates.notified ? 1 : 0).tag(Place.tools)
        }
    }
}
struct SignIn:View {
    @Environment(Model.self) var model
    @AppStorage("rememberRole") private var role = Role.teacher
    @State private var otp = false
    @State private var email = ""
    @State private var credential = ""
    @State private var countdown = 0
    @State private var sending = false
    @State private var sentTo = ""
    @State private var visible = false
    private enum Field { case email, secret }
    @FocusState private var field:Field?
    private var allowed:Bool {
        let pieces = email.trimmed.split(separator:"@",omittingEmptySubsequences:false)
        return pieces.count == 2 && !pieces[0].isEmpty && pieces[1].contains(".") && !email.trimmed.contains(where:\.isWhitespace)
    }
    private func send() {
        guard !sending && countdown == 0 && allowed else { return }
        sending = true; model.loginMessage = ""
        let target = email.trimmed.lowercased()
        Task {
            defer { sending = false }
            do {
                try await model.cloud.code(email:target,role:role)
                countdown = 60; sentTo = target; field = .secret
            } catch { model.loginMessage = humanError(error) }
        }
    }
    private func submit() {
        guard allowed, !credential.isEmpty, !model.busy, !sending else { return }
        field = nil
        Task {
            await model.login(email:email,secret:credential,code:otp,role:role)
            credential = ""
        }
    }
    var body:some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators:false) {
                VStack(alignment:.leading,spacing:22) {
                    HStack(spacing:14) {
                        Mark(size:58)
                        VStack(alignment:.leading,spacing:4) {
                            Text(Product.current.english).font(.caption2.weight(.heavy)).tracking(1.35).foregroundStyle(Color.brand)
                            Text(Product.current.name).font(.title2.weight(.bold))
                        }
                    }
                    VStack(alignment:.leading,spacing:16) {
                        Picker("身份",selection:$role) {
                            ForEach(Role.allCases,id:\.self) { Text($0.title + "端").tag($0) }
                        }.pickerStyle(.segmented)
                        VStack(alignment:.leading,spacing:6) {
                            Text("授权邮箱").font(.subheadline.weight(.semibold))
                            TextField("请输入邮箱",text:$email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                                .textContentType(.username).autocorrectionDisabled().focused($field,equals:.email)
                                .submitLabel(.next).onSubmit { field = .secret }
                                .padding(.horizontal,14).frame(minHeight:50).background(.background.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
                        }
                        VStack(alignment:.leading,spacing:6) {
                            HStack {
                                Text(otp ? "邮箱验证码" : "密码").fontWeight(.semibold)
                                Spacer()
                                Button(otp ? "使用密码" : "使用验证码") { otp.toggle() }
                                    .frame(minHeight:36).fontWeight(.medium)
                            }.font(.subheadline)
                            HStack {
                                if otp {
                                    TextField("输入验证码",text:$credential).keyboardType(.numberPad)
                                        .textContentType(.oneTimeCode).focused($field,equals:.secret)
                                    Button(countdown > 0 ? "\(countdown) 秒" : (sending ? "发送中" : "获取验证码"),action:send)
                                        .font(.subheadline.weight(.semibold)).disabled(sending || !allowed || countdown > 0)
                                } else {
                                    Group {
                                        if visible { TextField("请输入密码",text:$credential).textInputAutocapitalization(.never).autocorrectionDisabled() }
                                        else { SecureField("请输入密码",text:$credential) }
                                    }.textContentType(.password).focused($field,equals:.secret).submitLabel(.go).onSubmit(submit)
                                    Button { visible.toggle() } label: {
                                        Image(systemName:visible ? "eye.slash" : "eye").foregroundStyle(Color.mutedInk)
                                            .frame(width:38,height:44).contentShape(Rectangle())
                                    }.accessibilityLabel(visible ? "隐藏密码" : "显示密码")
                                }
                            }.padding(.horizontal,14).frame(minHeight:50)
                                .background(.background.opacity(0.72),in:RoundedRectangle(cornerRadius:14))
                        }
                        if !model.loginMessage.isEmpty { Text(model.loginMessage).font(.footnote).foregroundStyle(Color.brand) }
                        else if otp && sentTo == email.trimmed.lowercased() && !sentTo.isEmpty {
                            Text("验证码已发送，请查看收件箱和垃圾邮件。").font(.footnote).foregroundStyle(Color.mutedInk)
                        }
                        Button(action:submit) {
                            if model.busy { ProgressView().tint(Color.panel) }
                            else {
                                HStack {
                                    Text("进入" + role.title + "端")
                                    Image(systemName:"arrow.right").font(.body.weight(.semibold)).foregroundStyle(Color.ember)
                                }
                            }
                        }.buttonStyle(SolidButton()).disabled(!allowed || credential.isEmpty || sending)
                        Label("此设备最多保留 30 天登录。仅限已授权账号。",systemImage:"lock")
                            .font(.caption).foregroundStyle(Color.mutedInk)
                    }.padding(20).surface(26,strong:true).disabled(model.busy || sending)
                    if let url = Product.current.portal(role).safeLink { QuickLink(label:"打开网页版",url:url) }
                }.frame(maxWidth:420).padding(22).frame(maxWidth:.infinity,minHeight:proxy.size.height)
                    .foregroundStyle(Color.ink)
            }.scrollDismissesKeyboard(.interactively)
        }
        .onChange(of:otp) { reset() }.onChange(of:role) { reset() }
        .task(id:countdown) {
            guard countdown > 0 else { return }
            do { try await Task.sleep(for:.seconds(1)); countdown -= 1 } catch {}
        }
    }
    func reset() {
        model.loginMessage = ""; sentTo = ""; credential = ""; visible = false
    }
}
