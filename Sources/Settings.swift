import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

final class Studio:ObservableObject {
    let library:Library
    private let character:Character
    @Published private(set) var preview:PetView?
    @Published private(set) var loading=false
    private var selection=UUID()
    @Published var draft:Profile
    @Published var action="Waving"
    @Published var tab:Int {didSet {if tab==0 {openPreview()}}}
    var onApply:((Profile,ImportedModel?)->Void)?
    init(library:Library,character:Character,tab:Int) {
        self.library=library;self.character=character;self.tab=tab
        draft=library.profile(library.active)
        if tab==0 {openPreview()}
    }
    private func openPreview() {
        guard preview==nil else {return}
        let view=PetView(character:Character(sharing:character))
        view.preview=true
        view.onCamera={ [weak self] yaw in self?.draft.yaw=yaw }
        view.onAction={ [weak self] a in self?.play(a.rawValue) }
        preview=view
        choose(draft)
    }
    private func display(_ profile:Profile,model:ImportedModel?) {
        preview?.show(model,profile:profile)
        draft=profile;loading=false
    }
    func choose(_ profile:Profile) {
        let request=UUID()
        selection=request
        guard profile.id != "original" else {display(profile,model:nil);return}
        loading=true
        let folder=library.folder(profile.id)
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result {try ImportedModel(directory:folder)}
            DispatchQueue.main.async { [weak self] in
                guard let self,self.selection==request else {return}
                switch result {
                case .success(let model):self.display(profile,model:model)
                case .failure(let error):
                    self.loading=false
                    if self.preview?.imported==nil {self.display(.original,model:nil)}
                    self.library.error=error.localizedDescription
                }
            }
        }
    }
    func play(_ id:String) {
        guard !loading,let preview,preview.animated,let a=PetAction(rawValue:id) else{return}
        action=id;preview.play(a,at:ProcessInfo.processInfo.systemUptime)
    }
    func importModel(){
        let picker=NSOpenPanel();picker.allowedContentTypes=[UTType(filenameExtension:"fbx") ?? .data]
        picker.prompt="导入角色";picker.allowsMultipleSelection=false
        if picker.runModal() == .OK,let url=picker.url {
            let request=UUID()
            selection=request
            loading=false
            library.importFile(url){[weak self] p,model in
                guard let self,self.selection==request else {return}
                self.display(p,model:model)
            }
        }
    }
    func applyMapping(_ choices:[String:Int]) {
        guard let preview,let model=preview.imported else {return}
        model.bind(to:preview.player.character,overrides:choices)
        model.apply(source:preview.player.character)
        draft.mapping=choices
        preview.needsDisplay=true
    }
    func apply(){guard !loading,let preview else{return};onApply?(draft,preview.imported)}
}
private struct PreviewSurface:NSViewRepresentable {
    let surface:PetView
    func makeNSView(context:Context)->PetView {surface}
    func updateNSView(_ nsView:PetView,context:Context){}
}
struct SettingsView:View {
    @ObservedObject var studio:Studio
    @ObservedObject var library:Library
    let notify:()->Void,update:()->Void,about:()->Void
    @State private var showMap=false
    @State private var login=SMAppService.mainApp.status
    @State private var feed=UserDefaults.standard.string(forKey:"updateFeed") ?? (Bundle.main.object(forInfoDictionaryKey:"SUFeedURL") as? String ?? "")
    var body:some View {
        TabView(selection:$studio.tab){
            Group {
                if let preview=studio.preview {
                    HStack(alignment:.top,spacing:16){
                        VStack(alignment:.leading,spacing:12){
                            HStack{Picker("角色",selection:Binding(get:{studio.draft.id},set:{studio.choose(library.profile($0))})){
                                ForEach(library.profiles){Text($0.name).tag($0.id)}
                            };Button(library.importing ? "导入中…" : "导入 FBX…"){studio.importModel()}.disabled(library.importing)}
                            PreviewSurface(surface:preview).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:14))
                            HStack{Text("滚轮或触控板横滑旋转").font(.caption).foregroundStyle(.secondary);Spacer()
                                if preview.imported?.joints.isEmpty == false {Button("骨骼映射…"){showMap=true}}
                            }
                            if !preview.animated {Text("当前为静态展示。播放动作需要已蒙皮的人形骨架和完整映射。").font(.callout)}
                        }.frame(minWidth:275)
                        Divider()
                        VStack(alignment:.leading,spacing:10){
                            Text("动作预览").font(.headline)
                            HStack {actionPicker($studio.action);Button("播放"){studio.play(studio.action)}}.disabled(!preview.animated)
                            Divider()
                            Text("桌面动作（最多 \(Profile.slotCount) 个）").font(.headline)
                            ScrollView {
                                VStack(spacing:8) {
                                    ForEach(studio.draft.slots.indices,id:\.self){ i in
                                        let empty=studio.draft.slots[i].isEmpty
                                        HStack {
                                            Text("\(i+1)").monospacedDigit().foregroundStyle(.secondary).frame(width:20,alignment:.trailing)
                                            actionPicker($studio.draft.slots[i], allowsEmpty:true)
                                            Button {studio.play(studio.draft.slots[i])} label:{Image(systemName:"play.fill")}
                                                .disabled(empty || !preview.animated)
                                            Button {studio.draft.reminder=i} label:{Image(systemName:studio.draft.reminder==i && !empty ? "bell.fill":"bell")}
                                                .disabled(empty).help("提醒时播放这个动作")
                                        }
                                    }
                                }.padding(.trailing,4)
                            }
                            Picker("桌面播放",selection:$studio.draft.pinnedAction){
                                Text("自动 · 每 15 秒随机").tag(nil as String?)
                                ForEach(PetAction.allCases,id:\.rawValue){Text("固定 · "+$0.title).tag(Optional($0.rawValue))}
                            }.disabled(!preview.animated)
                            Button("放到桌面"){studio.apply()}.buttonStyle(.borderedProminent)
                        }.frame(width:248)
                    }.disabled(studio.loading).overlay {if studio.loading {ProgressView("正在载入角色…")}}
                } else {Color.clear}
            }.padding(18).tabItem{Label("角色与动作",systemImage:"figure.stand")}.tag(0)
            TasksView(library:library,notify:notify).tabItem{Label("待办提醒",systemImage:"checklist")}.tag(1)
            Form {
                Toggle("登录 Mac 时启动 Misaka",isOn:Binding(get:{login == .enabled || login == .requiresApproval},set:{on in
                    do{if on {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}}catch{library.error=error.localizedDescription}
                    login=SMAppService.mainApp.status
                }))
                if login == .requiresApproval {Button("打开系统登录项设置"){SMAppService.openSystemSettingsLoginItems()}}
                Section("桌宠大小") {
                    Slider(value:Binding(get:{ library.desktopSize },set:library.setDesktopSize),
                           in:DesktopSize.minimum...DesktopSize.maximum) {
                        Text("人物高度")
                    } minimumValueLabel: {
                        Text("10%")
                    } maximumValueLabel: {
                        Text("1/3 屏高")
                    }
                    Text("当前占屏高 \(library.desktopSize.formatted(.percent.precision(.fractionLength(1))))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("桌宠陪伴") {
                    Toggle("开机登录和解锁时欢迎我", isOn:$library.greetings)
                    Toggle("每 15 分钟聊一句", isOn:$library.chatter)
                    Toggle("点击美琴时回应", isOn:$library.clickReplies)
                }
                Section("软件更新"){
                    TextField("HTTPS 更新清单地址",text:$feed).textFieldStyle(.roundedBorder)
                    Button("检查更新…"){
                        let value=feed.trimmingCharacters(in:.whitespacesAndNewlines)
                        if !value.isEmpty && URL(string:value)?.scheme?.lowercased() != "https" {library.error="请输入 HTTPS 更新清单地址";return}
                        UserDefaults.standard.set(value,forKey:"updateFeed");update()
                    }
                }
                Button("关于 Misaka"){about()}
            }.formStyle(.grouped).tabItem{Label("通用",systemImage:"gearshape")}.tag(2)
        }.frame(minWidth:660,minHeight:500)
        .sheet(isPresented:$showMap){MappingView(studio:studio)}
        .alert("Misaka",isPresented:Binding(get:{!library.error.isEmpty},set:{if !$0{library.error=""}})){Button("好"){library.error=""}} message:{Text(library.error)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in login=SMAppService.mainApp.status}
    }
    private func actionPicker(_ selected:Binding<String>, allowsEmpty:Bool=false)->some View {
        Picker("",selection:selected){
            if allowsEmpty {Text("未设置").tag("")}
            ForEach(PetAction.allCases,id:\.rawValue){Text($0.title).tag($0.rawValue)}
        }.labelsHidden()
    }
}
private struct MappingView:View {
    @ObservedObject var studio:Studio
    @Environment(\.dismiss) var dismiss
    @State private var choices:[String:Int]=[:]
    var body:some View {
        VStack {Text("人形骨骼映射").font(.headline)
            if let preview=studio.preview,let model=preview.imported {
                ScrollView {Grid(alignment:.leading) {ForEach(ImportedModel.roles,id:\.self){role in GridRow{
                    Text(role+(ImportedModel.required.contains(role) ? " *":""))
                    Picker("",selection:Binding(get:{choices[role] ?? -1},set:{choices[role]=$0})){
                        Text("未指定").tag(-1);ForEach(model.joints,id:\.self){j in Text(model.info.nodes[j].name).tag(j)}
                    }.labelsHidden()
                }}}}
                HStack{Button("取消"){dismiss()};Spacer();Button("应用映射"){
                    let used=choices.values.filter{$0>=0}
                    guard Set(used).count==used.count else {studio.library.error="同一个骨骼不能绑定多个角色部位";return}
                    studio.applyMapping(choices);dismiss()
                }}
            }
        }.padding(18).frame(width:450,height:490).onAppear{
            if let m=studio.preview?.imported {for role in ImportedModel.roles {choices[role]=m.mapping[role] ?? -1}}
        }
    }
}
private struct TasksView:View {
    @ObservedObject var library:Library
    let notify:()->Void
    @State private var edit:PetTask?
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{Text("待办").font(.title2.bold());Spacer();Button("添加待办"){edit=PetTask(title:"",due:nil)}.buttonStyle(.borderedProminent)}
            List {ForEach(library.tasks){t in HStack{
                Button{var v=t;v.done.toggle();v.delivered=false;library.set(v)} label:{Image(systemName:t.done ? "checkmark.circle.fill":"circle")}.buttonStyle(.plain)
                VStack(alignment:.leading){Text(t.title).strikethrough(t.done);if let d=t.due{Text(d.formatted()).font(.caption).foregroundStyle(.secondary)}}
                Spacer();Button("编辑"){edit=t};Button{library.set(t,delete:true)} label:{Image(systemName:"trash")}
            }}}
            Toggle("每小时整点提醒",isOn:$library.hourly)
            TextField("整点提醒文案",text:$library.hourlyText).textFieldStyle(.roundedBorder).disabled(!library.hourly)
            Button("允许退出后使用系统通知…",action:notify)
        }.padding(18).sheet(item:$edit){t in TaskEditor(library:library,original:library.tasks.first(where:{$0.id==t.id}),task:t)}
    }
}
private struct TaskEditor:View {
    let library:Library
    @State var original:PetTask?
    @State var task:PetTask
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("待办事项").font(.headline)
            TextField("待办内容",text:$task.title).textFieldStyle(.roundedBorder)
            Toggle("设置闹钟",isOn:Binding(get:{task.due != nil},set:{task.due=$0 ? Date().addingTimeInterval(3600):nil}))
            if task.due != nil {DatePicker("提醒时间",selection:Binding(get:{task.due ?? Date()},set:{task.due=$0}))}
            HStack{Spacer();Button("取消"){dismiss()};Button("保存"){task.title=task.title.trimmingCharacters(in:.whitespacesAndNewlines);if library.saveEdit(task,original:original){dismiss()}}.disabled(task.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)}
        }.padding(20).frame(width:390)
    }
}
