import SwiftUI

struct EditChoice:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    @State var choice:Choice
    @State private var original:Choice?
    @State private var warning = ""
    private func text(_ key:String) -> Binding<String> {
        Binding(get:{ choice.fields[key] ?? "" },set:{ choice.edit(key,$0) })
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(choice.school) {
                    Text(choice.title).font(.headline)
                    Picker("项目定位",selection:$choice.position) {
                        ForEach(Choice.levels,id:\.self) { Text($0).tag($0) }
                    }
                }
                Section("教师备注") {
                    TextField("推荐理由",text:text("reason"),axis:.vertical).lineLimit(2...7)
                    TextField("风险提示",text:text("risk"),axis:.vertical).lineLimit(2...7)
                    TextField("群公告备注",text:text("announcementNote"),axis:.vertical).lineLimit(2...7)
                    Text("这些备注仅保留在方案中，导出的学员手册不包含教师备注。").font(.caption).foregroundStyle(.secondary)
                }
                if !warning.isEmpty { Text(warning).foregroundStyle(Color.brand) }
            }.sceneTitle("项目定位与备注")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("保存") {
                            var next = model.plan
                            guard let original, let index = next.items.firstIndex(of:original) else {
                                warning = "清单已有变动，请重新打开核对。"; return
                            }
                            choice.finish()
                            next.items[index] = choice
                            if model.revise(next) { dismiss() } else { warning = "本机写入失败，请稍后重试。" }
                        }
                    }
                }.onAppear { if original == nil { original = choice } }
        }
    }
}
struct ProfileForm:View {
    @Environment(Model.self) var model
    @Environment(\.dismiss) var dismiss
    @State var profile:Learner
    @State private var initial:Learner?
    @State private var warning = ""
    @State private var showAll = false
    private func binding(_ key:String) -> Binding<String> {
        Binding(get:{
            if case let .text(s) = profile.values[key] { return s }
            return profile[key]
        },set:{ profile.values[key] = $0.isEmpty ? nil : .text($0) })
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Learner.info,id:\.0) { key,label in
                        if profile["majorCode"].isEmpty || !["schoolName","subject"].contains(key) {
                            LabeledContent(label) {
                                TextField(key == "name" ? "手册留档用" : "选填",text:binding(key))
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    if !profile["majorCode"].isEmpty {
                        KeyValue("本科院校",profile.school)
                        KeyValue("专业",profile.subject)
                    }
                } header:{ Text("基本资料") } footer:{ Text("建议使用学员代号。只有填入的背景和成绩才会显示在手册封面。") }
                Section("成绩") {
                    ForEach(Array(Learner.tests.prefix(showAll ? Learner.tests.count : 4)),id:\.0) { k,v in
                        LabeledContent(v) {
                            TextField("选填",text:binding(k)).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                    Button(showAll ? "收起更多成绩" : "填写分年成绩、单项和 GRE") { showAll.toggle() }
                }
                if !warning.isEmpty { Text(warning).foregroundStyle(Color.brand) }
            }.sceneTitle("学员背景")
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("保存") {
                            do {
                                var draft = model.plan
                                guard initial == draft.learner else { warning = "其他设备已更新学员资料，请重新打开核对。"; return }
                                draft.learner = try profile.finished()
                                if model.revise(draft) { dismiss() } else { warning = "本机写入失败，请稍后重试。" }
                            } catch { warning = humanError(error) }
                        }
                    }
                }.onAppear { if initial == nil { initial = profile } }
        }
    }
}
