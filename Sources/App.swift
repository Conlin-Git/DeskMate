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
    private var setClockRate: ((Float) -> Void)?
    private var clockRate: Float = 30
    private var lastMouse = NSPoint.zero
    private var mouseMovedAt = 0.0
    private var nextAutoAction = 0.0
    private var lastAction: PetAction?
    private var resizeAfterDrag = false
    private let defaults=UserDefaults.standard
    private let log=Logger(subsystem:"local.misaka.desktop-pet",category:"playback")
    private var library:Library!, reminders:Reminders!, studio:Studio?
    private var settings:NSWindow?, bubble:PetPanel?, bubbleTimer:Timer?
    private var bubbleAnchor = BubbleAnchor()
    private var bubbleTail: BubbleTail?
    private var bubbleSize: CGSize?
    private var taskSubscription:AnyCancellable?
    private var hourlyMessage=""
    private let session = DesktopSession()
    private var companion: CompanionSchedule!
    private let speech = PetSpeech()
    private var occasion: CompanionOccasion?
    private var book: DialogueBook!
    private let words = BubbleWords()
    private var clickRhythm = ClickRhythm()
    private var pendingLine: (line:DialogueLine, source:PetSpeech.Source, readyAt:Double)?
    private var speakingMood: FaceMood?
    private var leftDesktop: Date?, awayDuration: Double?
    private var lastChatSetting = true
    private var shownTasks:[PetTask]=[]
    private var reminderEnds:[String:Double]=[:]
    private var updater:SPUStandardUpdaterController?
    private var activeProfile:Profile {library.profile(library.active)}
    func applicationDidFinishLaunching(_ notification:Notification) {
        do {
            guard let resources=Bundle.main.resourceURL else {throw PetError("无法定位桌宠资源")}
            let support=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            library=try Library(directory:support.appendingPathComponent("Misaka"))
            book = try DialogueBook(resources:resources)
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
            view.onCamera={ [weak self] yaw in
                guard let self else{return};var p=self.activeProfile;p.yaw=yaw;self.library.save(p)
            }
            library.onDesktopSizeChange={ [weak self] in
                self?.resizePet()
                self?.savePosition()
            }
            reminders=Reminders(library)
            reminders.onFire={ [weak self] tasks,message in self?.showBubble(tasks,message) }
            placeWindow(restore:true)
            fitPet(keepOrigin:true)
            panel.delegate=self
            NotificationCenter.default.addObserver(self,selector:#selector(screenLayoutChanged(_:)),name:NSApplication.didChangeScreenParametersNotification,object:nil)
            view.onAction = { [weak self] a in self?.play(a) }
            view.onTap = { [weak self] in self?.desktopTap() }
            view.onMoved = { [weak self] in
                guard let self else { return }
                if self.resizeAfterDrag {
                    self.resizeAfterDrag=false
                    self.resizePet()
                }
                self.savePosition()
            }
            view.onMenu = { [weak self] e in
                guard let self else{return}
                NSMenu.popUpContextMenu(self.makePetMenu(),with:e,for:self.view)
            }
            item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
            guard let glyphURL=Bundle.main.url(forResource:"MisakaStatusTemplate",withExtension:"pdf"),
                  let image=NSImage(contentsOf:glyphURL) else {throw PetError("缺少御坂美琴菜单栏图标")}
            image.size=NSSize(width:18,height:18)
            image.isTemplate=true
            image.accessibilityDescription="御坂美琴"
            item.button?.image=image;item.button?.toolTip="Misaka";item.menu=makeStatusMenu()
            panel.orderFrontRegardless()
            nextAutoAction=ProcessInfo.processInfo.systemUptime+15
            if #available(macOS 14.0, *) {
                let link=panel.displayLink(target:self,selector:#selector(displayFrame))
                link.preferredFrameRateRange=CAFrameRateRange(minimum:15,maximum:30,preferred:30)
                link.add(to:.main,forMode:.common)
                stopClock={link.invalidate()}
                setClockRate={ fps in link.preferredFrameRateRange=CAFrameRateRange(minimum:min(fps,15),maximum:fps,preferred:fps) }
            } else {
                setClockRate={ [weak self] fps in
                    guard let self else { return }
                    self.timer?.invalidate()
                    let clock=Timer(timeInterval:1.0/Double(fps),repeats:true){ [weak self] _ in self?.displayFrame() }
                    RunLoop.main.add(clock,forMode:.common);self.timer=clock
                }
                setClockRate?(30)
            }
            taskSubscription=library.$tasks.sink { [weak self] tasks in
                guard let self, !self.shownTasks.isEmpty else {return}
                self.updateReminders(self.shownTasks.compactMap { shown in
                    tasks.first { $0.id==shown.id && !$0.done && $0.delivered && $0.due==shown.due }
                })
            }
            let boot = DesktopSession.bootID
            companion = CompanionSchedule(now:ProcessInfo.processInfo.systemUptime, available:session.available,
                                          firstBoot:boot != nil && defaults.string(forKey:"welcomedBoot") != boot)
            lastChatSetting = library.chatter
            library.onCompanionChange = { [weak self] in self?.companionSettingsChanged() }
            speech.progressed = { [weak self] source,text in self?.words.update(source,text:text) }
            speech.completed = { [weak self] source in
                guard let self else { return }
                switch source {
                case .task(let id): self.words.tasks.removeValue(forKey:id)
                case .hourly: break
                default: self.armBubbleTimer(seconds:2)
                }
            }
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
        let wasDancing=view.player.isDancing
        expireReminders(at:now)
        if companion != nil {
            checkCompanion(at:now)
            speech.tick(at:now)
            view.mouthOpening = speech.opening
            view.conversationMood = speakingMood
        }
        // Nothing on screen to draw: keep the schedule running, skip the rig and the renderer.
        let petVisible = session.available && panel.occlusionState.contains(.visible)
        if petVisible { view.tick(now) }
        if wasDancing && !view.player.isDancing {nextAutoAction=now+15}
        let previewing = settings?.occlusionState.contains(.visible) == true && studio?.tab == 0
        if previewing { studio?.preview?.tick(now) }
        if bubbleSize != nil {placeBubble()}
        adaptFrameRate(now:now,petVisible:petVisible,previewing:previewing)
        if previous != view.player.action {
            item.button?.toolTip=view.player.action.map { "Misaka · "+$0.title } ?? "Misaka"
        }
        if now >= nextAutoAction, view.player.action == nil, view.animated {
            nextAutoAction=now+15
            let alternatives=view.slots.filter{$0 != lastAction}
            if let action=(alternatives.isEmpty ? view.slots:alternatives).randomElement() {play(action)}
        }

    }
    /// 30 fps while something moves, 15 fps for the idle breath, 5 fps when nothing is visible.
    private func adaptFrameRate(now:Double,petVisible:Bool,previewing:Bool) {
        let mouse=NSEvent.mouseLocation
        if mouse != lastMouse { lastMouse=mouse; mouseMovedAt=now }
        let busy = view.player.action != nil || previewing || speech.opening > 0 || pendingLine != nil
            || bubble?.isVisible == true || now-mouseMovedAt < 0.6
        let rate: Float = !petVisible && !previewing ? 5 : (busy ? 30 : 15)
        guard rate != clockRate else { return }
        clockRate=rate
        setClockRate?(rate)
    }
    private func play(_ action:PetAction, repeating:Bool=false) {
        guard view.animated, repeating || (!view.player.repeating && !view.player.isDancing) else{return}
        if occasion == .click { clearTransient() }
        let now=ProcessInfo.processInfo.systemUptime
        nextAutoAction=now+15;lastAction=action
        view.play(action,at:now,repeating:repeating)
        log.notice("Playing \(action.rawValue, privacy: .public)")
        item?.button?.toolTip="Misaka · "+action.title
    }
    private func addMenuItem(_ title:String,action:Selector,to menu:NSMenu) {
        menu.addItem(withTitle:title,action:action,keyEquivalent:"").target=self
    }
    private func addDanceMenuItem(to menu:NSMenu) {
        guard !PetAction.danceShow.isEmpty else {return}
        addMenuItem("随机跳舞",action:#selector(toggleDancing),to:menu)
    }
    private func makePetMenu()->NSMenu {
        let menu=NSMenu()
        menu.delegate=self
        addPlaybackItems(to:menu)
        menu.addItem(.separator())
        addMenuItem("恢复正面视角",action:#selector(resetCamera),to:menu)
        addMenuItem("设置…",action:#selector(openStudio),to:menu)
        return menu
    }
    private func addPlaybackItems(to menu:NSMenu) {
        let auto=menu.addItem(withTitle:"自动播放",action:#selector(resumeAutomatic),keyEquivalent:"")
        auto.target=self;auto.tag=78
        addDanceMenuItem(to:menu)
        // The rotation can hold fifteen actions; keep them in one submenu.
        let pinned=NSMenu(title:"固定播放");pinned.delegate=self
        var seen=Set<PetAction>()
        for a in view.slots where seen.insert(a).inserted {
            let row=pinned.addItem(withTitle:a.title,action:#selector(choose(_:)),keyEquivalent:"")
            row.target=self;row.representedObject=a.rawValue
        }
        if pinned.items.isEmpty {pinned.addItem(withTitle:"桌面轮播为空",action:nil,keyEquivalent:"").isEnabled=false}
        menu.addItem(withTitle:"固定播放",action:nil,keyEquivalent:"").submenu=pinned
    }
    private func makeStatusMenu()->NSMenu {
        let menu=NSMenu();menu.delegate=self
        let title=menu.addItem(withTitle:"Misaka",action:nil,keyEquivalent:"");title.tag=77
        menu.addItem(.separator())
        addPlaybackItems(to:menu)
        menu.addItem(.separator())
        let settings=menu.addItem(withTitle:"设置…",action:#selector(openStudio),keyEquivalent:",");settings.target=self
        addMenuItem("移回屏幕右下角",action:#selector(moveHome),to:menu)
        menu.addItem(.separator())
        let quit=menu.addItem(withTitle:"退出 Misaka",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q");quit.target=NSApp
        return menu
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        let active=view?.player.action
        let mode = view.player.isDancing ? "随机跳舞" : (view.player.repeating ? "固定播放" : "正在播放")
        menu.item(withTag:78)?.state=(view.player.repeating || view.player.isDancing) ? .off:.on
        menu.item(withTag:77)?.title=active.map{mode+" · "+$0.title} ?? (activeProfile.name+" · 待机")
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
        if occasion == .click { clearTransient() }
        savePin(nil)
        let now=ProcessInfo.processInfo.systemUptime
        view.player.returnToIdle(at:now);nextAutoAction=now+15
        item?.button?.toolTip="Misaka"
    }
    @objc private func toggleDancing() {
        guard view.animated else {return}
        if view.player.isDancing {
            resumeAutomatic()
            return
        }
        if occasion == .click {clearTransient()}
        view.startDancing(at:ProcessInfo.processInfo.systemUptime)
        if view.player.isDancing, let action=view.player.action {
            if activeProfile.pinnedAction != nil {savePin(nil)}
            item?.button?.toolTip="Misaka · "+action.title
        }
    }
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(toggleDancing) {
            item.title=view.player.isDancing ? "停止跳舞" : "随机跳舞"
            return view.animated
        }
        if item.action == #selector(choose(_:)) {return view.animated}
        return true
    }
    private func apply(_ p:Profile)throws {
        let model=p.id=="original" ? nil:try ImportedModel(directory:library.folder(p.id))
        apply(p,model:model)
    }
    private func apply(_ p:Profile,model:ImportedModel?) {
        if occasion == .click { clearTransient() }
        view.show(model,profile:p);library.save(p);library.select(p.id)
        if let key=p.pinnedAction,let action=PetAction(rawValue:key),view.animated {
            play(action,repeating:true)
        } else {
            let now=ProcessInfo.processInfo.systemUptime
            view.player.returnToIdle(at:now);nextAutoAction=now+15
        }
        if item != nil {resizePet();item.menu=makeStatusMenu()}
    }
    private func openSettings(_ tab:Int) {
        if studio==nil || settings==nil {
            let editor=Studio(library:library,character:view.player.character,tab:tab)
            editor.onApply={ [weak self] p,model in self?.apply(p,model:model);self?.settings?.close() }
            editor.onActiveProfileRemoved={ [weak self] p in self?.apply(p,model:nil) }
            let content=SettingsView(studio:editor,library:library,notify:{[weak self] in
                self?.reminders.requestNotifications{[weak self] message in self?.library.error=message}
            },update:{[weak self] in self?.checkUpdates()})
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
    @objc private func showAbout(){openSettings(3)}
    func feedURLString(for updater:SPUUpdater)->String? {configuredFeed}
    private var configuredFeed:String? {
        let bundled=Bundle.main.object(forInfoDictionaryKey:"SUFeedURL") as? String
        for candidate in [defaults.string(forKey:"updateFeed"),bundled].compactMap({$0}) {
            if let url=URL(string:candidate),url.scheme?.lowercased()=="https",url.host != nil {return candidate}
        }
        return nil
    }
    @objc private func checkUpdates(){
        guard configuredFeed != nil else {
            showAbout();library.error="当前版本未配置更新服务。可前往项目页面查看最新版本。";return
        }
        if updater==nil {updater=SPUStandardUpdaterController(startingUpdater:true,updaterDelegate:self,userDriverDelegate:nil)}
        updater?.checkForUpdates(nil)
    }
    private func sessionChanged(_ available: Bool, greetOnReturn: Bool) {
        companion.session(available,now:ProcessInfo.processInfo.systemUptime,greetOnReturn:greetOnReturn)
        if available {
            awayDuration = leftDesktop.map { max(0,Date().timeIntervalSince($0)) }; leftDesktop = nil
            if !shownTasks.isEmpty {
                presentReminders(shownTasks)
                renderBubble()
            }
        } else {
            leftDesktop = Date()
            reminderEnds.removeAll()
            words.tasks.removeAll()
            speech.cancel { _ in true }
            if !hourlyMessage.isEmpty { clearTransient() }
            bubble?.orderOut(nil)
        }
    }
    private func companionSettingsChanged() {
        let now = ProcessInfo.processInfo.systemUptime
        if library.chatter != lastChatSetting {
            lastChatSetting = library.chatter
            companion.resetChat(now:now)
        }
        if let occasion {
            switch occasion {
            case .click where !library.clickReplies, .chat where !library.chatter,
                 .boot where !library.greetings, .unlock where !library.greetings: clearTransient()
            default: break
            }
        }
        checkCompanion(at:now)
    }
    private func checkCompanion(at now: Double) {
        if companion.welcome == .boot, !library.greetings, let boot = DesktopSession.bootID {
            defaults.set(boot,forKey:"welcomedBoot")
        }
        let busy = !shownTasks.isEmpty || !hourlyMessage.isEmpty
        guard let kind = companion.take(now:now,greetings:library.greetings,chat:library.chatter,busy:busy) else { return }
        if kind == .boot, let boot = DesktopSession.bootID { defaults.set(boot,forKey:"welcomedBoot") }
        if let line = selectLine(kind) { showLine(line,occasion:kind) }
    }
    private func selectLine(_ kind: CompanionOccasion, action: PetAction? = nil, pinned: Bool = false, rapid: Bool = false) -> DialogueLine? {
        book.pick(kind,action:action,pinned:pinned,rapid:rapid,hour:Calendar.current.component(.hour,from:Date()),away:awayDuration)
    }
    private func desktopTap() {
        guard session.available else {return}
        let acknowledging = !shownTasks.isEmpty || (occasion == nil && !hourlyMessage.isEmpty)
        if acknowledging {
            closeBubble()
            clickRhythm=ClickRhythm()
        } else if !library.clickReplies {
            view.randomAction()
            return
        }
        let response = clickRhythm.tap(at:ProcessInfo.processInfo.systemUptime)
        guard response != .quiet else { return }
        let rapid = response == .rapid, pinned = view.player.repeating, dancing = view.player.isDancing
        if occasion != nil { clearTransient() }
        let hasSlot = view.animated && !view.slots.isEmpty
        if !rapid && !pinned && !dancing {
            if acknowledging {
                let choices=view.slots.filter {$0 != view.player.action && $0.rawValue != "Breathing_Idle"}
                play(choices.randomElement() ?? (view.player.action == .clap ? .jump:.clap))
            } else if hasSlot {view.randomAction()}
        }
        let action = (pinned || dancing || hasSlot || acknowledging) ? view.player.action : nil
        if let line = selectLine(.click,action:action,pinned:pinned,rapid:rapid) {
            let cue = line.group.clipCues?[line.text].map { view.player.entryDuration + $0 } ?? line.group.delay ?? 0
            showLine(line,occasion:.click,delay:acknowledging || pinned || rapid ? 0 : cue)
        }
    }
    private func showLine(_ line: DialogueLine, occasion kind: CompanionOccasion, delay: Double = 0) {
        occasion = kind
        let source: PetSpeech.Source = kind == .click ? .click : (kind == .chat ? .chat : .welcome)
        pendingLine = (line,source,ProcessInfo.processInfo.systemUptime+delay)
        words.message = ""
        setTransient(line.text)
        renderBubble()
    }
    private func presentReminders(_ tasks:[PetTask]) {
        guard session.available,let first=tasks.first else {return}
        speech.cancel {source in
            if case .task = source {return true}
            return source == .hourly
        }
        words.tasks.removeAll()
        words.message=nil
        let now=ProcessInfo.processInfo.systemUptime
        for task in tasks {
            reminderEnds[task.id]=now+Double(task.reminderDuration)
        }
        let preferred=tasks.lazy.compactMap { $0.reminder?.action.flatMap(PetAction.init(rawValue:)) }.first
        if let action=preferred ?? library.defaultReminderAction {play(action)}
        words.tasks[first.id]=""
        speech.enqueue(PetSpeech.taskIntro+first.title,from:.task(first.id),within:Double(first.reminderDuration)-0.4)
    }
    private func expireReminders(at now:Double) {
        guard let next=reminderEnds.values.min(),next<=now else {return}
        updateReminders(shownTasks.filter { (reminderEnds[$0.id] ?? .infinity)>now })
    }
    private func updateReminders(_ live:[PetTask]) {
        guard live != shownTasks else {return}
        let ids=Set(live.map(\.id))
        speech.cancel {if case .task(let id)=$0 {return !ids.contains(id)};return false}
        words.tasks=words.tasks.filter {ids.contains($0.key)}
        reminderEnds=reminderEnds.filter {ids.contains($0.key)}
        shownTasks=live
        renderBubble()
    }
    private func clearTransient() {
        speech.cancel { if case .task = $0 { return false }; return true }
        pendingLine = nil; speakingMood = nil; words.message = nil
        occasion = nil
        bubbleTimer?.invalidate()
        bubbleTimer = nil
        hourlyMessage = ""
        renderBubble()
    }
    private func armBubbleTimer(seconds: Double) {
        bubbleTimer?.invalidate()
        let timer = Timer(timeInterval:seconds,repeats:false) { [weak self] _ in self?.clearTransient() }
        RunLoop.main.add(timer,forMode:.common)
        bubbleTimer = timer
    }
    private func setTransient(_ text: String) {
        hourlyMessage = text
        armBubbleTimer(seconds:8)
    }
    private func showBubble(_ tasks:[PetTask],_ message:String){
        if occasion != nil { clearTransient() }
        let fresh = tasks.filter { t in !shownTasks.contains(where:{$0.id == t.id}) }
        shownTasks.append(contentsOf:fresh)
        if !message.isEmpty {
            speech.cancel {$0 == .hourly}
            words.message=nil
            hourlyMessage=message
            armBubbleTimer(seconds:Double(ReminderPlan.defaultDuration))
            if shownTasks.isEmpty && session.available {
                words.message = ""
                speech.enqueue(message,from:.hourly)
                if let action=library.defaultReminderAction {play(action)}
            }
        }
        presentReminders(fresh)
        renderBubble()
    }
    private func renderBubble(){
        guard !shownTasks.isEmpty || !hourlyMessage.isEmpty else {closeBubble();return}
        if bubble==nil {
            let b=PetPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            b.backgroundColor = .clear;b.isOpaque=false;b.hasShadow=false;b.hidesOnDeactivate=false
            b.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];b.level = .floating
            panel.addChildWindow(b,ordered:.below);bubble=b
        }
        bubbleSize = BubbleContent.size(tasks:shownTasks,message:hourlyMessage,compact:occasion != nil)
        bubbleTail = nil
        placeBubble()
    }
    private func closeBubble(){
        speech.cancel { _ in true }
        reminderEnds.removeAll()
        pendingLine = nil; speakingMood = nil; words.message = nil; words.tasks.removeAll()
        bubbleAnchor = BubbleAnchor()
        bubbleSize = nil
        bubbleTail = nil
        occasion = nil
        bubbleTimer?.invalidate();bubbleTimer=nil;hourlyMessage="";shownTasks=[];bubble?.orderOut(nil)
    }
    private func placeBubble(){
        guard session.available,let b = bubble, let size = bubbleSize, let screen = panel.screen?.visibleFrame else { return }
        if let pendingLine, ProcessInfo.processInfo.systemUptime < pendingLine.readyAt {
            if b.isVisible { b.orderOut(nil) }
            return
        }
        let petFrame = panel.frame
        let compact = occasion != nil
        let placement = bubbleAnchor.resolve(pet:petFrame,screen:screen,size:size) {
            let head = panel.convertPoint(toScreen:view.convert(view.headPoint,to:nil))
            let character = view.player.character
            // Keep task buttons outside the pet's interactive window. Compact clouds
            // can sit closer to the face, behind any hand that subsequently moves.
            let obstacles: [CGRect]? = compact && view.imported == nil ? character.silhouette.projected(
                joints:character.bones+[character.eyes],camera:view.cameraNode,bounds:view.bounds,flipped:view.isFlipped
            ).map { panel.convertToScreen(view.convert($0,to:nil)) } : nil
            func fit(_ size: CGSize) -> BubblePlacement? {
                BubblePlacement.fit(size:size,pet:petFrame,head:head,screen:screen,obstacles:obstacles)
            }
            let smaller = CGSize(width:min(size.width,218),height:min(size.height,164))
            return fit(size) ?? (compact ? nil : fit(smaller))
        }
        guard let placement else {
            if b.isVisible { b.orderOut(nil) }
            return
        }
        if b.frame != placement.frame { b.setFrame(placement.frame,display:false) }
        if bubbleTail != placement.tail {
            let content = BubbleContent(tasks:shownTasks,message:hourlyMessage,tail:placement.tail,compact:compact,words:words,
                complete:{ [weak self] task in self?.library.completeReminder(task) },
                close:{ [weak self] in self?.closeBubble() })
            let host = NSHostingView(rootView:content)
            host.sizingOptions = []
            host.frame = CGRect(origin:.zero,size:placement.frame.size)
            b.contentView = host
            bubbleTail = placement.tail
        }
        if !b.isVisible { b.order(.below,relativeTo:panel.windowNumber) }
        if let pending = pendingLine {
            pendingLine = nil
            bubbleTimer?.invalidate(); bubbleTimer = nil
            speakingMood = FaceMood(rawValue:pending.line.group.mood)
            book.displayed(pending.line)
            speech.enqueue(pending.line.spoken,from:pending.source,key:pending.line.id)
        }
    }
    @objc private func resetCamera(){view.resetView()}
    @objc private func moveHome(){placeWindow(restore:false);savePosition()}
    func windowDidChangeScreen(_ notification:Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        if view.movedWindow { resizeAfterDrag=true }
        else { resizePet() }
    }
    @objc private func screenLayoutChanged(_ notification:Notification) {resizePet()}
    private func resizePet() {fitPet(keepOrigin:false)}
    private func fitPet(keepOrigin:Bool) {
        guard let panel,let view,let screen=panel.screen ?? NSScreen.main else{return}
        let bounds=screen.visibleFrame, old=panel.frame
        let aspect=153.0/167.0
        let targetHeight=DesktopSize.windowHeight(fraction:library.desktopSize,screenHeight:screen.frame.height,
                                                   characterHeight:view.standingHeight)
        let height=floor(min(bounds.height,bounds.width/aspect,targetHeight))
        let width=round(height*aspect)
        let x=min(bounds.maxX-width,max(bounds.minX,keepOrigin ? old.minX:old.midX-width/2))
        let y=min(bounds.maxY-height,max(bounds.minY,old.minY))
        let frame=NSRect(x:round(x),y:round(y),width:width,height:height)
        if panel.frame != frame {panel.setFrame(frame,display:true)}
        if bubbleSize != nil {placeBubble()}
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
