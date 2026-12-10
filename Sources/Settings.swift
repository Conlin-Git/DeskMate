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
    @Published private var profile:Profile
    private var previewYaw:Float
    var draft:Profile {
        get {
            var result=profile
            result.yaw=previewYaw
            return result
        }
        set {
            previewYaw=newValue.yaw
            profile=newValue
        }
    }
    @Published var action="Waving"
    @Published var tab:Int {didSet {if tab==0 {openPreview()}}}
    var onApply:((Profile,ImportedModel?)->Void)?
    var onActiveProfileRemoved:((Profile)->Void)?
    init(library:Library,character:Character,tab:Int) {
        self.library=library;self.character=character;self.tab=tab
        let active=library.profile(library.active)
        profile=active;previewYaw=active.yaw
        if tab==0 {openPreview()}
    }
    private func openPreview() {
        guard preview==nil else {return}
        let view=PetView(character:Character(sharing:character))
        view.preview=true
        view.onCamera={ [weak self] yaw in self?.previewYaw=yaw }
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
                guard self.library.profiles.contains(where:{$0.id==profile.id}) else {
                    self.choose(self.library.profile("original"))
                    return
                }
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
    func removeImportedProfile(_ profile:Profile) {
        let wasActive=library.active==profile.id
        guard library.removeImportedProfile(profile.id) else {return}
        let original=library.profile("original")
        if draft.id==profile.id {choose(original)}
        if wasActive {onActiveProfileRemoved?(original)}
    }
    func play(_ id:String) {
        guard !loading,let preview,preview.animated,let a=PetAction(rawValue:id) else{return}
        if action != id {action=id}
        preview.play(a,at:ProcessInfo.processInfo.systemUptime)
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
    let notify:()->Void,update:()->Void
    @State private var showMap=false
    @State private var removingProfile:Profile?
    @State private var login=SMAppService.mainApp.status
    var body:some View {
        TabView(selection:$studio.tab){
            Group {
                if let preview=studio.preview {
                    HStack(alignment:.top,spacing:16){
                        VStack(alignment:.leading,spacing:12){
                            HStack {
                                Picker("角色",selection:Binding(get:{studio.draft.id},set:{studio.choose(library.profile($0))})) {
                                    ForEach(library.profiles){Text($0.name).tag($0.id)}
                                }
                                Button(library.importing ? "导入中…" : "导入 FBX…"){studio.importModel()}.disabled(library.importing)
                                let imported=library.profiles.filter {$0.id != "original"}
                                if !imported.isEmpty {
                                    Menu {
                                        ForEach(imported) {profile in
                                            Button(profile.name,role:.destructive){removingProfile=profile}
                                        }
                                    } label: {Image(systemName:"trash")}
                                        .fixedSize().accessibilityLabel("移除导入角色").help("移除导入角色")
                                }
                            }
                            PreviewSurface(surface:preview).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:14))
                            HStack{Text("滚轮或触控板横滑旋转").font(.caption).foregroundStyle(.secondary);Spacer()
                                if preview.imported?.joints.isEmpty == false {Button("骨骼映射…"){showMap=true}}
                            }
                            if !preview.animated {Text("当前为静态展示。播放动作需要已蒙皮的人形骨架和完整映射。").font(.callout)}
                        }.frame(minWidth:275)
                        Divider()
                        VStack(alignment:.leading,spacing:10){
                            Text("动作预览").font(.headline)
                            HStack {
                                ActionPicker(selection:$studio.action,label:"预览动作")
                                Button("播放"){studio.play(studio.action)}
                            }
                            .disabled(!preview.animated)
                            Divider()
                            Text("桌面动作（最多 \(Profile.slotCount) 个）").font(.headline)
                            ScrollView {
                                LazyVStack(spacing:8) {
                                    ForEach(studio.draft.slots.indices,id:\.self){ i in
                                        let empty=studio.draft.slots[i].isEmpty
                                        HStack {
                                            Text("\(i+1)").monospacedDigit().foregroundStyle(.secondary).frame(width:20,alignment:.trailing)
                                            ActionPicker(selection:$studio.draft.slots[i],label:"动作槽 \(i+1)",emptyTitle:"未设置")
                                            Button {studio.play(studio.draft.slots[i])} label:{Image(systemName:"play.fill")}
                                                .disabled(empty || !preview.animated)
                                            Button {studio.draft.reminder=i} label:{Image(systemName:studio.draft.reminder==i && !empty ? "bell.fill":"bell")}
                                                .disabled(empty).help("提醒时播放这个动作")
                                        }
                                    }
                                }.padding(.trailing,4)
                            }
                            HStack {
                                Text("桌面播放")
                                ActionPicker(selection:Binding(get:{studio.draft.pinnedAction ?? ""},set:{studio.draft.pinnedAction=$0.isEmpty ? nil:$0}),
                                             label:"桌面播放",emptyTitle:"自动 · 每 15 秒随机",prefix:"固定 · ")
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
            }.formStyle(.grouped).tabItem{Label("通用",systemImage:"gearshape")}.tag(2)
            AboutView(update:update).tabItem{Label("关于",systemImage:"info.circle")}.tag(3)
        }.frame(minWidth:660,minHeight:500)
        .sheet(isPresented:$showMap){MappingView(studio:studio)}
        .confirmationDialog("移除导入角色？",isPresented:Binding(get:{removingProfile != nil},set:{if !$0 {removingProfile=nil}}),
                            titleVisibility:.visible,presenting:removingProfile) {profile in
            Button("移除角色",role:.destructive){studio.removeImportedProfile(profile)}
            Button("取消",role:.cancel){}
        } message: {profile in
            Text("「\(profile.name)」的导入副本将移到废纸篓。")
        }
        .alert("Misaka",isPresented:Binding(get:{!library.error.isEmpty},set:{if !$0{library.error=""}})){Button("好"){library.error=""}} message:{Text(library.error)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in login=SMAppService.mainApp.status}
    }
}

private struct ActionPicker:View {
    @Binding var selection:String
    let label:String
    var emptyTitle:String?
    var prefix=""
    @State private var isPresented=false

    var body:some View {
        let title=PetAction(rawValue:selection).map {prefix+$0.title} ?? emptyTitle ?? "选择动作"
        Button {isPresented=true} label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength:4)
                Image(systemName:"chevron.down").imageScale(.small).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity)
        }.buttonStyle(.bordered)
            .accessibilityLabel(label)
            .accessibilityValue(title)
            .popover(isPresented:$isPresented,arrowEdge:.bottom) {
                ActionChoices(selection:selection,emptyTitle:emptyTitle,prefix:prefix) {key in
                    if selection != key {selection=key}
                    isPresented=false
                }
            }
    }
}

private struct ActionChoices:View {
    let selection:String
    let emptyTitle:String?
    let prefix:String
    let choose:(String)->Void
    @State private var search=""
    @FocusState private var searching:Bool

    var body:some View {
        let query=search.trimmingCharacters(in:.whitespacesAndNewlines)
        let normalized=query.replacingOccurrences(of:"_",with:" ")
        let actions=query.isEmpty ? PetAction.allCases : PetAction.allCases.filter { action in
            action.title.localizedCaseInsensitiveContains(query) ||
            action.rawValue.replacingOccurrences(of:"_",with:" ").localizedCaseInsensitiveContains(normalized)
        }
        let empty=emptyTitle.flatMap { query.isEmpty || $0.localizedCaseInsensitiveContains(query) ? $0:nil }
        VStack(spacing:8) {
            TextField("搜索动作",text:$search)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onSubmit {
                    if query.isEmpty {choose(selection)}
                    else if let action=actions.first {choose(action.rawValue)}
                    else if empty != nil {choose("")}
                }
            Divider()
            if actions.isEmpty && empty==nil {
                Text("没有匹配的动作").foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        if let empty {row(empty,key:"")}
                        ForEach(actions,id:\.rawValue) {action in row(prefix+action.title,key:action.rawValue)}
                    }
                }.id(query)
            }
        }.padding(10).frame(width:300,height:304)
            .onAppear {searching=true}
    }

    private func row(_ title:String,key:String)->some View {
        Button {choose(key)} label: {
            HStack {
                Text(title).lineLimit(2)
                Spacer(minLength:4)
                if key==selection {Image(systemName:"checkmark").foregroundStyle(Color.accentColor).accessibilityHidden(true)}
            }.padding(.horizontal,6).frame(minHeight:26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title)
            .accessibilityAddTraits(key==selection ? .isSelected:[])
    }
}
private struct AboutView:View {
    let update:()->Void
    private let authorURL=URL(string:"https://github.com/Conlin-Git")!
    private let projectURL=URL(string:"https://github.com/Conlin-Git/DeskMate")!
    private var version:String {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        guard let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String else {return version}
        return "\(version) (\(build))"
    }

    var body:some View {
        ScrollView {
            VStack(spacing:22) {
                VStack(spacing:6) {
                    Image(nsImage:NSApp.applicationIconImage)
                        .resizable().interpolation(.high).frame(width:106,height:106)
                        .accessibilityHidden(true)
                    Text("Misaka").font(.system(size:28,weight:.semibold))
                    Text("版本 \(version)").foregroundStyle(.secondary)
                    Button("检查更新",action:update).padding(.top,4)
                }
                Text("macOS 菜单栏桌宠 · 动作互动 · 待办提醒")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Grid(alignment:.leadingFirstTextBaseline,horizontalSpacing:14,verticalSpacing:12) {
                    infoRow("作者") {Text("Conlin")}
                    infoRow("GitHub") {Link("@Conlin-Git",destination:authorURL)}
                    infoRow("项目地址") {
                        HStack(spacing:8) {
                            Link(projectURL.absoluteString,destination:projectURL)
                            Button {
                                let pasteboard=NSPasteboard.general
                                pasteboard.clearContents()
                                pasteboard.setString(projectURL.absoluteString,forType:.string)
                            } label: {
                                Image(systemName:"doc.on.doc").accessibilityLabel("复制项目地址")
                            }.buttonStyle(.borderless).help("复制项目地址")
                        }
                    }
                    infoRow("问题反馈") {Link("GitHub Issues",destination:projectURL.appendingPathComponent("issues"))}
                }
                if let copyright=Bundle.main.object(forInfoDictionaryKey:"NSHumanReadableCopyright") as? String {
                    Text(copyright).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(24).frame(maxWidth:.infinity)
        }
    }

    private func infoRow<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View {
        GridRow {
            Text(title).fontWeight(.medium).gridColumnAlignment(.trailing)
            content()
        }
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
    @State private var title=""
    @State private var edit:PetTask?
    @State private var reminderEdit:ReminderRequest?
    @State private var completedExpanded=false
    @State private var showReminderSettings=false

    var body:some View {
        let alarms=library.tasks.filter(\.isAlarm)
        let pending=library.tasks.filter{!$0.isAlarm && !$0.done}
        let completed=library.tasks.filter{!$0.isAlarm && $0.done}
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                TextField("添加待办…",text:$title).textFieldStyle(.roundedBorder).onSubmit(addTask)
                    .accessibilityLabel("新待办内容")
                Button("添加",action:addTask).buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.controlSize(.large)
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    if !alarms.isEmpty {
                        Text("定时提醒").font(.headline).frame(maxWidth:.infinity,alignment:.leading)
                        ForEach(alarms) {alarm in alarmRow(alarm); Divider()}
                    }
                    if pending.isEmpty && alarms.isEmpty {
                        Text(completed.isEmpty ? "暂无待办" : "没有未完成的待办")
                            .foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,26)
                    }
                    ForEach(pending) {task in
                        row(task)
                        Divider()
                    }
                    if !completed.isEmpty {
                        DisclosureGroup("已完成（\(completed.count)）",isExpanded:$completedExpanded) {
                            ForEach(completed,content:row)
                        }.padding(.vertical,12)
                    }
                }
            }.frame(maxHeight:.infinity)
            Divider()
            HStack {
                Button {showReminderSettings.toggle()} label: {Label("提醒设置…",systemImage:"bell")}
                    .popover(isPresented:$showReminderSettings,arrowEdge:.bottom) {
                        VStack(alignment:.leading,spacing:12) {
                            Toggle("每小时整点提醒",isOn:$library.hourly)
                            if library.hourly {
                                TextField("整点提醒文案",text:$library.hourlyText).textFieldStyle(.roundedBorder)
                            }
                            Divider()
                            Button("允许退出后使用系统通知…") {
                                showReminderSettings=false
                                notify()
                            }
                        }.padding(16).frame(width:280)
                    }
                Spacer()
                Button {reminderEdit=ReminderRequest(task:nil)} label: {Label("添加提醒…",systemImage:"plus")}
                    .buttonStyle(.borderedProminent)
            }
        }.padding(20).sheet(item:$edit){task in TaskEditor(library:library,original:task,task:task)}
            .sheet(item:$reminderEdit){request in ReminderEditor(library:library,target:request.task)}
    }

    private func addTask() {
        let value=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty,library.set(PetTask(title:value,due:nil)) else {return}
        title=""
    }

    private func row(_ task:PetTask)->some View {
        HStack(alignment:.center,spacing:12) {
            Button {
                guard var current=library.tasks.first(where:{$0.id==task.id}) else {return}
                current.done.toggle()
                current.delivered=false
                library.set(current)
            } label: {
                Image(systemName:task.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size:17))
                    .foregroundStyle(task.done ? Color.accentColor : Color.secondary)
            }.buttonStyle(.plain)
                .accessibilityLabel(task.done ? "重新打开 \(task.title)" : "完成 \(task.title)")
                .help(task.done ? "重新打开待办" : "完成待办")
            VStack(alignment:.leading,spacing:4) {
                Text(task.title).strikethrough(task.done)
                    .foregroundStyle(task.done ? Color.secondary : Color.primary)
                    .fixedSize(horizontal:false,vertical:true)
                if let due=task.due {
                    Label(due.formatted(date:.abbreviated,time:.shortened),systemImage:"bell")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Menu {
                Button("编辑待办…"){edit=task}
                if !task.done {
                    Button("设置提醒…"){reminderEdit=ReminderRequest(task:task)}
                }
                Button("删除待办",role:.destructive){library.set(task,delete:true)}
            } label: {
                Image(systemName:"ellipsis.circle").font(.system(size:16))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("\(task.title)的更多操作").help("编辑待办与提醒，或删除待办")
        }.padding(.vertical,10).padding(.horizontal,4)
    }

    private func alarmRow(_ alarm:PetTask)->some View {
        HStack(spacing:12) {
            Image(systemName:"clock").foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:3) {
                Text(alarm.reminder?.timeLabel ?? "定时提醒").font(.title3.monospacedDigit())
                if let plan=alarm.reminder {
                    let days=ReminderEditor.weekdays.enumerated().compactMap {plan.weekdays.contains($0.offset+1) ? $0.element:nil}.joined(separator:"、")
                    let cadence=plan.repeats ? "每周\(days)" : (alarm.delivered ? "已提醒" : "单次提醒")
                    Text(cadence+" · \(plan.duration) 秒").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("编辑…"){reminderEdit=ReminderRequest(task:alarm)}
            Menu {
                Button("删除提醒",role:.destructive){library.set(alarm,delete:true)}
            } label: {Image(systemName:"ellipsis.circle")}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("提醒的更多操作")
        }.padding(.vertical,9).padding(.horizontal,4)
    }
}

private struct ReminderRequest:Identifiable {
    let task:PetTask?
    var id:String {task?.id ?? "new-alarm"}
}

struct ReminderEditor:View {
    static let weekdays=["日","一","二","三","四","五","六"]
    let library:Library
    let target:PetTask?
    @State private var hour:String
    @State private var minute:String
    @State private var repeatDays:Set<Int>
    @State private var duration:Int
    @State private var action:String
    @Environment(\.dismiss) private var dismiss

    init(library:Library,target:PetTask?) {
        self.library=library
        self.target=target
        let components=Calendar.current.dateComponents([.hour,.minute],from:target?.due ?? Date().addingTimeInterval(3600))
        let plan=target?.reminder ?? ReminderPlan(hour:components.hour ?? 0,minute:components.minute ?? 0)
        _hour=State(initialValue:String(format:"%02d",plan.hour))
        _minute=State(initialValue:String(format:"%02d",plan.minute))
        _repeatDays=State(initialValue:plan.weekdays)
        _duration=State(initialValue:plan.duration)
        _action=State(initialValue:plan.action ?? "")
    }

    private var plan:ReminderPlan? {
        guard let h=Int(hour),(0...23).contains(h),let m=Int(minute),(0...59).contains(m) else {return nil}
        return ReminderPlan(hour:h,minute:m,weekdays:repeatDays,duration:duration,action:action.isEmpty ? nil:action)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            Text(target==nil ? "添加定时提醒" : "设置提醒").font(.title3.weight(.semibold))
            VStack(spacing:8) {
                HStack(spacing:8) {
                    timeField("小时",value:$hour)
                    Text(":").foregroundStyle(.secondary)
                    timeField("分钟",value:$minute)
                }.font(.system(size:44,weight:.medium,design:.monospaced))
                Text(repeatDays.isEmpty ? "单次提醒" : "每周重复").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).padding(.vertical,14)
                .background(.quaternary,in:RoundedRectangle(cornerRadius:14))
            HStack(spacing:10) {
                Text("重复")
                Spacer()
                ForEach(1...7,id:\.self) {day in
                    let selected=repeatDays.contains(day)
                    Button {
                        if selected {repeatDays.remove(day)} else {repeatDays.insert(day)}
                    } label: {
                        Text(Self.weekdays[day-1]).font(.callout.weight(.medium)).frame(width:34,height:34)
                            .foregroundStyle(selected ? Color.white:Color.primary)
                            .background(selected ? Color.accentColor:Color.secondary.opacity(0.12),in:Circle())
                            .contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel("星期"+Self.weekdays[day-1])
                        .accessibilityAddTraits(selected ? .isSelected:[])
                }
            }
            Divider()
            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:12) {
                GridRow {
                    Text("提醒持续时间")
                    Picker("提醒持续时间",selection:$duration) {
                        ForEach(ReminderPlan.durations,id:\.self) {seconds in
                            Text(seconds==60 ? "1 分钟" : "\(seconds) 秒").tag(seconds)
                        }
                    }.labelsHidden()
                }
                GridRow {
                    Text("提示动作")
                    ActionPicker(selection:$action,label:"提示动作",emptyTitle:"跟随角色设置")
                }
            }
            HStack {
                if let target,!target.isAlarm,target.due != nil {
                    Button("移除提醒",role:.destructive){if library.saveReminder(nil,for:target){dismiss()}}
                }
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存",action:save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(plan==nil)
            }
        }.padding(24).frame(width:430)
    }

    private func timeField(_ label:String,value:Binding<String>)->some View {
        TextField(label,text:value).textFieldStyle(.plain).multilineTextAlignment(.center)
            .frame(width:76,height:53).background(.background,in:RoundedRectangle(cornerRadius:8))
            .accessibilityLabel(label)
    }

    private func save() {
        guard let plan else {return}
        let saved=target.map {library.saveReminder(plan,for:$0)} ?? library.addAlarm(plan)
        if saved {dismiss()}
    }
}

private struct TaskEditor:View {
    let library:Library
    let original:PetTask
    @State var task:PetTask
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("编辑待办").font(.headline)
            TextField("待办内容",text:$task.title).textFieldStyle(.roundedBorder)
            HStack{Spacer();Button("取消"){dismiss()};Button("保存"){task.title=task.title.trimmingCharacters(in:.whitespacesAndNewlines);if library.saveEdit(task,original:original){dismiss()}}.disabled(task.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)}
        }.padding(20).frame(width:390)
    }
}
