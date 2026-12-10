import AppKit
import SceneKit
import Combine
import OSLog
import SwiftUI
import Sparkle

final class PetPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}

final class App: NSObject, NSWindowDelegate, NSApplicationDelegate, NSMenuDelegate, SPUUpdaterDelegate, NSMenuItemValidation {
    private var panel:PetPanel!, view:PetView!, item:NSStatusItem!, timer:Timer?
    private var queuedURL:URL?
    private var stopClock: (() -> Void)?
    private var nextAutoAction = 0.0
    private var lastAction: PetAction?
    private let defaults=UserDefaults.standard
    private let log=Logger(subsystem:"local.misaka.desktop-pet",category:"playback")
    private var library:Library!, reminders:Reminders!, studio:Studio?
    private var settings:NSWindow?, bubble:PetPanel?, bubbleTimer:Timer?
    private var taskSubscription:AnyCancellable?
    private var hourlyMessage=""
    private let session = DesktopSession()
    private var companion: CompanionSchedule!
    private let speech = PetSpeech()
    private var occasion: CompanionOccasion?
    private var lastLine = ""
    private var lastChatSetting = true
    private var deferredSpeech = [PetTask]()
    private var shownTasks:[PetTask]=[]
    private var updater:SPUStandardUpdaterController?
    private var activeProfile:Profile {library.profile(library.active)}
    func applicationDidFinishLaunching(_ notification:Notification) {
        do {
            guard let resources=Bundle.main.resourceURL else {throw PetError("无法定位桌宠资源")}
            let support=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            library=try Library(directory:support.appendingPathComponent("DeskMate"))
            view=try PetView(character:Character(resources:resources))
            let panel=PetPanel(contentRect:NSRect(x:0,y:0,width:153,height:167),
                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            self.panel=panel
            panel.title="Misaka";panel.isFloatingPanel=true;panel.level = .floating
            panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false
            panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            panel.contentView=view;view.autoresizingMask=[.width,.height]
            do {try apply(activeProfile)} catch {
                let problem=error.localizedDescription
                try apply(.original);library.error="上次的角色载入失败，已恢复御坂美琴。"+problem
            }
            view.onCamera={ [weak self] yaw,zoom in
                guard let self else{return};var p=self.activeProfile;p.yaw=yaw;p.zoom=zoom;self.library.save(p);self.resizePet()
            }
            reminders=Reminders(library)
            reminders.onFire={ [weak self] tasks,message in self?.showBubble(tasks,message) }
            placeWindow(restore:true)
            fitPet(keepOrigin:true)
            panel.delegate=self
            NotificationCenter.default.addObserver(self,selector:#selector(screenLayoutChanged(_:)),name:NSApplication.didChangeScreenParametersNotification,object:nil)
            view.onAction = { [weak self] a in self?.play(a) }
            view.onMoved = { [weak self] in self?.savePosition() }
            view.onMenu = { [weak self] e in
                guard let self else{return}
                NSMenu.popUpContextMenu(self.makeMenu(),with:e,for:self.view)
            }
            item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
            guard let glyphURL=Bundle.main.url(forResource:"MisakaStatusTemplate",withExtension:"pdf"),
                  let image=NSImage(contentsOf:glyphURL) else {throw PetError("缺少御坂美琴菜单栏图标")}
            image.size=NSSize(width:18,height:18)
            image.isTemplate=true
            image.accessibilityDescription="御坂美琴"
            item.button?.image=image;item.button?.toolTip="Misaka";item.menu=makeMenu()
            panel.orderFrontRegardless()
            nextAutoAction=ProcessInfo.processInfo.systemUptime+15
            if #available(macOS 14.0, *) {
                let link=panel.displayLink(target:self,selector:#selector(displayFrame))
                link.preferredFrameRateRange=CAFrameRateRange(minimum:15,maximum:30,preferred:30)
                link.add(to:.main,forMode:.common)
                stopClock={link.invalidate()}
            } else {
                let clock=Timer(timeInterval:1.0/30,repeats:true){ [weak self] _ in self?.displayFrame() }
                RunLoop.main.add(clock,forMode:.common);timer=clock
            }
            taskSubscription=library.$tasks.sink { [weak self] tasks in
                guard let self, !self.shownTasks.isEmpty else {return}
                let live=self.shownTasks.compactMap { shown in
                    tasks.first { $0.id==shown.id && !$0.done && $0.delivered }
                }
                if live != self.shownTasks {
                    let ids = Set(live.map(\.id))
                    self.speech.cancel { if case .task(let id) = $0 { return !ids.contains(id) }; return false }
                    self.deferredSpeech.removeAll { !ids.contains($0.id) }
                    self.shownTasks=live
                    self.renderBubble()
                }
            }
            let boot = DesktopSession.bootID
            companion = CompanionSchedule(now:ProcessInfo.processInfo.systemUptime, available:session.available,
                                          firstBoot:boot != nil && defaults.string(forKey:"welcomedBoot") != boot)
            lastChatSetting = library.chatter
            library.onCompanionChange = { [weak self] in self?.companionSettingsChanged() }
            speech.unavailable = { [weak self] in self?.log.error("中文系统语音暂不可用，保留气泡提醒") }
            session.changed = { [weak self] available,greet in self?.sessionChanged(available,greetOnReturn:greet) }
            reminders.wake()
            if let url=queuedURL {queuedURL=nil;handleActionURL(url)}
        } catch {
            let alert=NSAlert();alert.messageText="桌宠未能启动";alert.informativeText=error.localizedDescription
            alert.runModal();NSApp.terminate(nil)
        }
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        for url in urls where PetAction.command(url) != nil || url.absoluteString.lowercased()=="misakapet://action/auto" {
            if view == nil {queuedURL=url} else {handleActionURL(url)}
        }
    }
    private func handleActionURL(_ url:URL) {
        if let action=PetAction.command(url) {pin(action)}
        else {resumeAutomatic()}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        panel?.orderFrontRegardless();openStudio();return true
    }
    @objc private func displayFrame() {
        let now=ProcessInfo.processInfo.systemUptime
        let previous=view.player.action
        if companion != nil {
            checkCompanion(at:now)
            view.mouthOpening = speech.opening
            view.conversationMood = occasion == nil ? nil : .smile
        }
        view.tick(now)
        if settings?.isVisible == true,studio?.tab == 0 {studio?.preview?.tick(now)}
        if bubble?.isVisible == true {placeBubble()}
        if previous != nil && view.player.action == nil { item.button?.toolTip="Misaka" }
        if now >= nextAutoAction, view.player.action == nil, view.animated {
            nextAutoAction=now+15
            let alternatives=view.slots.filter{$0 != lastAction}
            if let action=(alternatives.isEmpty ? view.slots:alternatives).randomElement() {play(action)}
        }

    }
    private func play(_ action:PetAction, repeating:Bool=false) {
        guard view.animated, repeating || !view.player.repeating else{return}
        let now=ProcessInfo.processInfo.systemUptime
        nextAutoAction=now+15;lastAction=action
        view.play(action,at:now,repeating:repeating)
        log.notice("Playing \(action.rawValue, privacy: .public)")
        item?.button?.toolTip="Misaka · "+action.title
    }
    private func makeMenu()->NSMenu {
        let menu=NSMenu();menu.delegate=self
        let title=menu.addItem(withTitle:"Misaka",action:nil,keyEquivalent:"");title.tag=77
        menu.addItem(.separator())
        let auto=menu.addItem(withTitle:"自动 · 待机与随机动作",action:#selector(resumeAutomatic),keyEquivalent:"")
        auto.target=self;auto.tag=78
        var seen=Set<PetAction>()
        for a in view.slots where seen.insert(a).inserted {
            let row=menu.addItem(withTitle:a.title,action:#selector(choose(_:)),keyEquivalent:"")
            row.target=self;row.representedObject=a.rawValue
        }
        menu.addItem(.separator())
        func entry(_ name:String,_ action:Selector) {let i=menu.addItem(withTitle:name,action:action,keyEquivalent:"");i.target=self}
        entry("角色与动作…",#selector(openStudio));entry("待办提醒…",#selector(openTasks));entry("通用设置…",#selector(openGeneral))
        menu.addItem(.separator())
        entry("检查更新…",#selector(checkUpdates));entry("关于 Misaka",#selector(showAbout))
        menu.addItem(.separator())
        let random=menu.addItem(withTitle:"随机动作",action:#selector(shuffle),keyEquivalent:"");random.target=self;random.tag=79
        let size=menu.addItem(withTitle:"桌宠大小",action:nil,keyEquivalent:"")
        size.tag=81
        let sizes=NSMenu()
        for (tag,name) in [(0,"小号"),(4,"屏幕高度的 1/4"),(3,"屏幕高度的 1/3")] {
            let choice=sizes.addItem(withTitle:name,action:#selector(chooseSize(_:)),keyEquivalent:"")
            choice.tag=tag;choice.target=self
        }
        size.submenu=sizes
        let reset=menu.addItem(withTitle:"恢复正面视角",action:#selector(resetCamera),keyEquivalent:"");reset.target=self
        let home=menu.addItem(withTitle:"移回屏幕右下角",action:#selector(moveHome),keyEquivalent:"");home.target=self
        let help=menu.addItem(withTitle:"操作与动作指令…",action:#selector(showHelp),keyEquivalent:"");help.target=self
        menu.addItem(.separator())
        let quit=menu.addItem(withTitle:"退出桌宠",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q");quit.target=NSApp
        return menu
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        for choice in menu.item(withTag:81)?.submenu?.items ?? [] {
            choice.state=choice.tag==sizeDivisor ? .on:.off
        }
        let active=view?.player.action
        menu.item(withTag:78)?.state=view.player.repeating ? .off:.on
        menu.item(withTag:77)?.title=active.map{(view.player.repeating ? "固定播放 · ":"正在播放 · ")+$0.title} ?? (activeProfile.name+" · 待机")
        for row in menu.items where row.representedObject != nil {
            row.isEnabled=view.animated
            row.state=(view.player.repeating && active?.rawValue == row.representedObject as? String) ? .on:.off
        }
    }
    @objc private func choose(_ sender:NSMenuItem) {
        if let raw=sender.representedObject as? String,let a=PetAction(rawValue:raw){pin(a)}
    }
    private func pin(_ action:PetAction) {
        guard view.animated else{return}
        play(action,repeating:true)
        savePin(action.rawValue)
    }
    private func savePin(_ key:String?) {
        var profile=activeProfile;profile.pinnedAction=key;library.save(profile)
        if studio?.draft.id==profile.id {studio?.draft.pinnedAction=key}
    }
    @objc private func resumeAutomatic(){
        savePin(nil)
        let now=ProcessInfo.processInfo.systemUptime
        view.player.returnToIdle(at:now);nextAutoAction=now+15
        item?.button?.toolTip="Misaka"
    }
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.tag==79 {return view.animated && !view.slots.isEmpty && !view.player.repeating}
        if item.action == #selector(choose(_:)) {return view.animated}
        return true
    }
    private func apply(_ p:Profile)throws {
        let model=p.id=="original" ? nil:try ImportedModel(directory:library.folder(p.id))
        apply(p,model:model)
    }
    private func apply(_ p:Profile,model:ImportedModel?) {
        view.show(model,profile:p);library.save(p);library.select(p.id)
        if let key=p.pinnedAction,let action=PetAction(rawValue:key),view.animated {
            play(action,repeating:true)
        } else {
            let now=ProcessInfo.processInfo.systemUptime
            view.player.returnToIdle(at:now);nextAutoAction=now+15
        }
        if item != nil {resizePet();item.menu=makeMenu()}
    }
    private func openSettings(_ tab:Int) {
        if studio==nil || settings==nil {
            let editor=Studio(library:library,character:view.player.character,tab:tab)
            editor.onApply={ [weak self] p,model in self?.apply(p,model:model);self?.settings?.close() }
            let content=SettingsView(studio:editor,library:library,notify:{[weak self] in
                self?.reminders.requestNotifications{[weak self] message in self?.library.error=message}
            },update:{[weak self] in self?.checkUpdates()},about:{[weak self] in self?.showAbout()})
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:540),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            w.title="Misaka";w.isReleasedWhenClosed=false;w.contentView=NSHostingView(rootView:content);w.center()
            studio=editor;settings=w;w.delegate=self
        }
        studio?.tab=tab
        NSApp.activate(ignoringOtherApps:true);settings?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification) {
        guard let window=notification.object as? NSWindow,window===settings else {return}
        settings=nil;studio=nil;window.contentView=nil
    }
    @objc private func openStudio(){openSettings(0)}
    @objc private func openTasks(){openSettings(1)}
    @objc private func openGeneral(){openSettings(2)}
    @objc private func showAbout(){
        let author=NSMutableAttributedString(string:"Conlin · GitHub 主页")
        author.addAttribute(.link,value:URL(string:"https://github.com/Conlin-Git")!,range:NSRange(location:0,length:author.length))
        NSApp.activate(ignoringOtherApps:true)
        NSApp.orderFrontStandardAboutPanel(options:[.applicationName:"Misaka",.credits:author,
            NSApplication.AboutPanelOptionKey(rawValue:"Copyright"):"© 2026 Conlin · Mixamo 动作来源见使用说明"])
    }
    func feedURLString(for updater:SPUUpdater)->String? {configuredFeed}
    private var configuredFeed:String? {
        let custom=defaults.string(forKey:"updateFeed") ?? ""
        return custom.isEmpty ? Bundle.main.object(forInfoDictionaryKey:"SUFeedURL") as? String:custom
    }
    @objc private func checkUpdates(){
        guard let feed=configuredFeed, URL(string:feed)?.scheme=="https" else {
            openGeneral();library.error="当前为本地发布。填入项目的 HTTPS appcast.xml 地址后，即可检查和安装签名更新。";return
        }
        if updater==nil {updater=SPUStandardUpdaterController(startingUpdater:true,updaterDelegate:self,userDriverDelegate:nil)}
        updater?.checkForUpdates(nil)
    }
    private func sessionChanged(_ available: Bool, greetOnReturn: Bool) {
        companion.session(available,now:ProcessInfo.processInfo.systemUptime,greetOnReturn:greetOnReturn)
        if available {
            let waiting = deferredSpeech
            deferredSpeech.removeAll()
            speakTasks(waiting)
            if !shownTasks.isEmpty { renderBubble() }
        } else {
            speech.cancel { _ in true }
            if occasion != nil { clearTransient() }
        }
    }
    private func companionSettingsChanged() {
        let now = ProcessInfo.processInfo.systemUptime
        if library.chatter != lastChatSetting {
            lastChatSetting = library.chatter
            companion.resetChat(now:now)
        }
        if !library.readAloud { speech.cancel { _ in true }; deferredSpeech.removeAll() }
        if let occasion, !(occasion == .chat ? library.chatter : library.greetings) { clearTransient() }
        checkCompanion(at:now)
    }
    private func checkCompanion(at now: Double) {
        if companion.welcome == .boot, !library.greetings, let boot = DesktopSession.bootID {
            defaults.set(boot,forKey:"welcomedBoot")
        }
        let busy = !shownTasks.isEmpty || !hourlyMessage.isEmpty
        guard let kind = companion.take(now:now,greetings:library.greetings,chat:library.chatter,busy:busy) else { return }
        if kind == .boot, let boot = DesktopSession.bootID { defaults.set(boot,forKey:"welcomedBoot") }
        let lines = kind.lines.filter { $0 != lastLine }
        let text = lines.randomElement() ?? kind.lines[0]
        lastLine = text
        occasion = kind
        setTransient(text)
        renderBubble()
        if library.readAloud { speech.enqueue(text,from:kind == .chat ? .chat : .welcome) }
    }
    private func speakTasks(_ tasks: [PetTask]) {
        guard library.readAloud else { return }
        if !session.available { deferredSpeech.append(contentsOf:tasks); return }
        for task in tasks { speech.enqueue("叮，你的待办到啦！"+task.title,from:.task(task.id)) }
    }
    private func clearTransient() {
        if occasion != nil { speech.cancel { $0 == .welcome || $0 == .chat } }
        occasion = nil
        bubbleTimer?.invalidate()
        bubbleTimer = nil
        hourlyMessage = ""
        renderBubble()
    }
    private func setTransient(_ text: String) {
        hourlyMessage = text
        bubbleTimer?.invalidate()
        let timer = Timer(timeInterval:occasion == nil ? 8 : 12,repeats:false) { [weak self] _ in self?.clearTransient() }
        RunLoop.main.add(timer,forMode:.common)
        bubbleTimer = timer
    }
    private func showBubble(_ tasks:[PetTask],_ message:String){
        if occasion != nil { clearTransient() }
        let fresh = tasks.filter { t in !shownTasks.contains(where:{$0.id == t.id}) }
        shownTasks.append(contentsOf:fresh)
        if !message.isEmpty { setTransient(message) }
        renderBubble()
        speakTasks(fresh)
        if let action=activeProfile.reminderAction {play(action)}
    }
    private func renderBubble(){
        guard !shownTasks.isEmpty || !hourlyMessage.isEmpty else {closeBubble();return}
        if bubble==nil {
            let b=PetPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            b.backgroundColor = .clear;b.isOpaque=false;b.hasShadow=false;b.hidesOnDeactivate=false
            b.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];b.level = .floating
            panel.addChildWindow(b,ordered:.above);bubble=b
        }
        let content=BubbleContent(tasks:shownTasks,message:hourlyMessage,act:{[weak self] task,done in
            self?.library.respond(to:task,complete:done)
        },close:{[weak self] in self?.closeBubble()})
        let extra=hourlyMessage.isEmpty ? 0:60
        bubble?.setContentSize(NSSize(width:232,height:shownTasks.isEmpty ? 104:min(295,65+extra+shownTasks.count*72)))
        bubble?.contentView=NSHostingView(rootView:content);placeBubble();bubble?.orderFrontRegardless()
    }
    private func closeBubble(){
        speech.cancel { _ in true }
        deferredSpeech.removeAll()
        occasion = nil
        bubbleTimer?.invalidate();bubbleTimer=nil;hourlyMessage="";shownTasks=[];bubble?.orderOut(nil)
    }
    private func placeBubble(){
        guard let b=bubble,let screen=panel.screen?.visibleFrame else{return}
        let head=panel.convertPoint(toScreen:view.convert(view.headPoint,to:nil))
        let size=b.frame.size
        let pos=NSPoint(x:min(screen.maxX-size.width,max(screen.minX,head.x-size.width/2)),y:min(screen.maxY-size.height,max(screen.minY,head.y+12)))
        if b.frame.origin != pos {b.setFrameOrigin(pos)}
    }
    @objc private func shuffle(){view.randomAction()}
    @objc private func resetCamera(){view.resetView()}
    @objc private func moveHome(){placeWindow(restore:false);savePosition()}
    @objc private func showHelp(){
        if let url=Bundle.main.url(forResource:"使用说明",withExtension:"txt"){NSWorkspace.shared.open(url)}
    }
    private var sizeDivisor:Int {
        switch defaults.object(forKey:"desktopSizeDivisor") as? Int {
        case 0:return 0
        case 3:return 3
        default:return 4
        }
    }
    @objc private func chooseSize(_ sender:NSMenuItem) {
        defaults.set(sender.tag,forKey:"desktopSizeDivisor")
        view.zoom=1
        var profile=activeProfile;profile.zoom=1;library.save(profile)
        resizePet();savePosition()
    }
    func windowDidChangeScreen(_ notification:Notification) {
        if (notification.object as? NSWindow) === panel {resizePet()}
    }
    @objc private func screenLayoutChanged(_ notification:Notification) {resizePet()}
    private func resizePet() {fitPet(keepOrigin:false)}
    private func fitPet(keepOrigin:Bool) {
        guard let panel,let view,let screen=panel.screen ?? NSScreen.main else{return}
        let bounds=screen.visibleFrame, old=panel.frame
        let aspect=153.0/167.0
        let baseHeight=sizeDivisor==0 ? 167 : screen.frame.height/Double(sizeDivisor)*PetView.desktopProjectionHeight/view.standingHeight
        let height=round(min(bounds.height,bounds.width/aspect,baseHeight*view.zoom))
        let width=round(height*aspect)
        let x=min(bounds.maxX-width,max(bounds.minX,keepOrigin ? old.minX:old.midX-width/2))
        let y=min(bounds.maxY-height,max(bounds.minY,old.minY))
        let frame=NSRect(x:round(x),y:round(y),width:width,height:height)
        if panel.frame != frame {panel.setFrame(frame,display:true)}
        if bubble?.isVisible==true {placeBubble()}
    }
    private func placeWindow(restore:Bool) {
        let size=panel.frame.size
        if restore,let saved=defaults.string(forKey:"petOrigin") {
            let o=NSPointFromString(saved)
            let rect=NSRect(origin:o,size:size)
            if NSScreen.screens.contains(where:{s in let r=s.visibleFrame.intersection(rect);return r.width>size.width*0.65 && r.height>size.height*0.65}) {
                panel.setFrameOrigin(o);return
            }
        }
        let screen=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x:0,y:0,width:1280,height:800)
        panel.setFrameOrigin(NSPoint(x:screen.maxX-size.width-12,y:screen.minY+6))
    }
    private func savePosition(){ defaults.set(NSStringFromPoint(panel.frame.origin),forKey:"petOrigin") }
    func applicationWillTerminate(_ notification:Notification){speech.cancel { _ in true };stopClock?();timer?.invalidate();if panel != nil {savePosition()}}
}
