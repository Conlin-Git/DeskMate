import AppKit

func checkReminderPlans(in directory:URL)throws {
    let legacy=try JSONDecoder().decode(PetTask.self,from:Data("{\"id\":\"legacy\",\"title\":\"喝水\",\"due\":0,\"done\":false,\"delivered\":false}".utf8))
    try check(!legacy.isAlarm && legacy.reminder==nil && legacy.reminderDuration==15 && legacy.reminderPending,"旧提醒无需迁移即可读取")
    try check(ReminderPlan.durations==[5,15,25,35,45,55,60],"提醒时长档位")
    let prefs=UserDefaults(suiteName:"local.deskmate.tests.reminders.\(UUID())")!
    let location=directory.appendingPathComponent("reminders-\(UUID())")
    let library=try Library(directory:location,defaults:prefs)
    let reminder=Reminders(library)
    let now=Date()
    let calendar=Calendar.current
    let parts=calendar.dateComponents([.hour,.minute,.weekday],from:now.addingTimeInterval(3600))
    let one=ReminderPlan(hour:parts.hour!,minute:parts.minute!,duration:5,action:"Clap")
    let weekly=ReminderPlan(hour:one.hour,minute:one.minute,weekdays:[parts.weekday!],duration:60,action:"Jump")
    try check(one.nextDate(after:now)==weekly.nextDate(after:now),"同一时刻可指定单次或每周提醒")
    try check(library.addAlarm(one,now:now),"保存独立单次提醒")
    let task=PetTask(title:"起身走走",due:nil)
    library.set(task)
    try check(library.saveReminder(weekly,for:task,now:now),"保存待办的按星期提醒")
    let restored=try Library(directory:location,defaults:prefs)
    try check(restored.tasks.first(where:\.isAlarm)?.reminder==one && restored.tasks.last?.reminder==weekly,
              "重复、动作和持续时长均可从数据库恢复")
    var events=[[PetTask]]()
    reminder.onFire={items,_ in events.append(items)}
    let due=one.nextDate(after:now)!
    reminder.fire(now:due.addingTimeInterval(0.2))
    reminder.fire(now:due.addingTimeInterval(0.2))
    try check(events.count==1 && events[0].count==2,"同分钟提醒合并，重复唤醒不会再次触发")
    let scheduled=library.tasks.last!
    try check(scheduled.delivered && scheduled.reminderPending && scheduled.due==weekly.nextDate(after:due),"每周提醒触发后安排下一周")
    try check(!library.tasks[0].reminderPending,"独立单次提醒只触发一次")
    var adjusted=weekly;adjusted.duration=25;adjusted.action="Waving"
    try check(library.saveReminder(adjusted,for:scheduled,now:due),"可单独调整提示动作和持续时间")
    try check(library.tasks.last?.due==scheduled.due && library.tasks.last?.reminder==adjusted,"更新显示选项时保留下一次安排")
    reminder.fire(now:scheduled.due!)
    try check(events.count==2 && events[1].count==1 && events[1][0].reminderDuration==25,"下一周采用修改后的提醒设置")
    try check(library.saveReminder(nil,for:task,now:now) && library.tasks.last?.due==nil,"移除提醒保留待办")
}

func checkCompanion(_ library: Library, defaults: UserDefaults) throws {
    try check(DesktopSession.bootID != nil && DesktopSession.bootID == DesktopSession.bootID,"可读取稳定的本次开机标识")
    var schedule = CompanionSchedule(now:0,available:true,firstBoot:true)
    func take(_ t: Double, busy: Bool = false) -> CompanionOccasion? {
        schedule.take(now:t,greetings:true,chat:true,busy:busy)
    }
    try check(take(0,busy:true) == nil && take(2) == .boot && take(3) == nil,"开机待办优先，欢迎只出现一次")
    try check(take(899) == nil && take(900) == .chat && take(900) == nil,"15 分钟闲聊一次")
    schedule.session(false,now:910)
    try check(take(4500) == nil,"锁屏期间不补发闲聊")
    schedule.session(true,now:4510)
    schedule.session(true,now:4511)
    try check(take(4511) == .unlock && take(4512) == nil && take(5409) == nil,"解锁去重并重新计时")
    try check(take(5410,busy:true) == nil && take(5411) == nil && take(6310) == .chat,"待办占用时跳过本轮唠嗑")
    schedule.session(false,now:6315)
    schedule.session(true,now:6320,greetOnReturn:false)
    try check(take(6320) == nil,"无锁唤醒不重复欢迎")
    schedule.session(false,now:6321)
    schedule.session(true,now:6322)
    try check(schedule.take(now:6322,greetings:false,chat:false,busy:false) == nil && take(6323) == nil,"关闭后丢弃欢迎")
    try check(schedule.take(now:7300,greetings:false,chat:false,busy:false) == nil,"关闭后不闲聊")
    let restart = CompanionSchedule(now:20,available:true,firstBoot:false)
    try check(restart.welcome == nil,"同一次开机内重启应用不重复欢迎")
    try check(library.greetings && library.chatter && library.clickReplies,"旧配置的陪伴默认值")
    library.greetings = false; library.chatter = false; library.clickReplies = false
    let saved = try Library(directory:library.directory,defaults:defaults)
    try check(!saved.greetings && !saved.chatter && !saved.clickReplies,"三个设置独立持久化")
    try check(FaceMood(action:.annoyed) == .angry && FaceMood(action:.jump) == .smile,"动作与表情对应")
}

func checkBubblePlacement() throws {
    let plain = BubbleContent.size(tasks:[],message:"陪我起来走两步？",compact:true)
    let signed = BubbleContent.size(tasks:[],message:DialogueText.reminderPrefix+"水杯等你好久啦！",compact:true)
    try check(plain.height < signed.height,"普通问候只占一行")
    for screen in [CGRect(x:0,y:55,width:1280,height:720),CGRect(x:-1024,y:-175,width:1024,height:740)] {
        for fx in [0.0,0.5,1.0] {
            for fy in [0.0,0.5,1.0] {
                let pet = CGRect(x:screen.minX+(screen.width-211)*fx,y:screen.minY+(screen.height-231)*fy,
                                 width:211,height:231)
                let head = CGPoint(x:pet.midX,y:pet.maxY-40)
                for size in [BubbleContent.size(tasks:[],message:"起来走走吧！",compact:true),CGSize(width:264,height:320)] {
                    guard let bubble = BubblePlacement.fit(size:size,pet:pet,head:head,screen:screen) else {
                        throw PetError("缺少可用的气泡位置")
                    }
                    try check(screen.insetBy(dx:6,dy:6).contains(bubble.frame) && !pet.intersects(bubble.frame),"边角及多显示器避让")
                    if fx == 0 { try check(bubble.tail == .left,"左边缘向右展示") }
                    if fx == 1 { try check(bubble.tail == .right,"右边缘向左展示") }
                }
            }
        }
    }
    let wide = CGRect(x:0,y:0,width:800,height:600)
    let pet = CGRect(x:460,y:70,width:320,height:360)
    let face = CGRect(x:596,y:305,width:48,height:56)
    let lowHand = CGRect(x:485,y:198,width:38,height:30)
    let raisedHand = lowHand.offsetBy(dx:20,dy:110)
    for hand in [lowHand,raisedHand] {
        let solid = [face,hand]
        let bubble = BubblePlacement.fit(size:CGSize(width:148,height:80),pet:pet,
            head:CGPoint(x:face.midX,y:face.midY),screen:wide,obstacles:solid)
        let nearest = hand == lowHand ? face : hand
        try check(bubble?.tail == .right && bubble?.frame.maxX == nearest.minX-3,
                  "贴近头部，仅在同高度有手或道具时让开")
    }
    var anchor = BubbleAnchor(), fits = 0
    let bubbleSize = CGSize(width:148,height:80)
    func pinned(_ window: CGRect, _ hand: CGRect) -> BubblePlacement? {
        anchor.resolve(pet:window,screen:wide,size:bubbleSize) {
            fits += 1
            let offset = window.minX-pet.minX
            return BubblePlacement.fit(size:bubbleSize,pet:window,head:CGPoint(x:face.midX+offset,y:face.midY),
                screen:wide,obstacles:[face,hand].map { $0.offsetBy(dx:offset,dy:0) })
        }
    }
    let initial = pinned(pet,lowHand)!
    for i in 0..<120 {
        let still = pinned(pet,i.isMultiple(of:2) ? raisedHand : lowHand)
        try check(still?.frame == initial.frame && still?.tail == initial.tail && fits == 1,"同一气泡在动作与逐字期间始终固定")
    }
    let drag = pinned(pet.offsetBy(dx:-20,dy:0),raisedHand)
    try check(drag?.frame == initial.frame.offsetBy(dx:-20,dy:0) && fits == 1,"拖动桌宠保留气泡相对位置")
    let edge = pinned(pet.offsetBy(dx:-460,dy:0),lowHand)
    try check(edge?.tail == .left && wide.contains(edge!.frame) && fits == 2,"移到对侧边界时换边")
    let screen = CGRect(x:0,y:0,width:340,height:400), size = CGSize(width:145,height:68)
    for (y,tail) in [(0.0,BubbleTail.bottom),(200.0,.top)] {
        let pet = CGRect(x:25.5,y:y,width:290,height:200)
        let bubble = BubblePlacement.fit(size:size,pet:pet,head:CGPoint(x:170,y:y+155),screen:screen)
        try check(bubble?.tail == tail,"左右空间不足时上下避让")
    }
    try check(BubblePlacement.fit(size:size,pet:screen,head:.zero,screen:screen) == nil,"空间耗尽时不遮住人物")
}

func checkDialogue(resources: URL, defaults: UserDefaults) throws {
    let groups = try JSONDecoder().decode([DialogueGroup].self,from:Data(contentsOf:resources.appendingPathComponent("companion-lines.json")))
    let all = groups.flatMap(\.lines)
    try check(all.count >= 96 && Set(all).count == all.count,"内置话术数量和唯一性")
    let scores = try JSONDecoder().decode([String:TextScore].self,from:Data(contentsOf:resources.appendingPathComponent("Dialogue/scores.json")))
    try check(all.allSatisfy { scores[DialogueText.key($0)]?.beats.count == DialogueText.body($0).count },"每条内置话术都有对应的逐字时间表")
    var book = try DialogueBook(resources:resources,defaults:defaults)
    for action in PetAction.allCases {
        let reply=book.pick(.click,action:action,hour:14,away:nil)?.group
        if PetAction.danceTitles[action.rawValue] == nil {
            try check(reply?.action == action.rawValue,action.title+" 的专属回应")
        } else {
            try check(reply?.id == "click.any",action.title+" 的通用回应")
        }
    }
    try check(book.pick(.click,action:.peace,pinned:true,hour:14,away:nil)?.group.pinned == true,"比耶固定姿势的续句")
    try check(book.pick(.click,hour:14,away:nil)?.group.id == "click.any","静态角色或空动作槽的回应")
    var used = Set<String>()
    for _ in 0..<28 {
        let line = book.pick(.chat,hour:14,away:nil)!
        try check(used.insert(line.text).inserted,"同轮闲聊不重复")
        book.displayed(line)
        book = try DialogueBook(resources:resources,defaults:defaults)
    }
    let short = (0..<12).map { _ -> DialogueLine in
        let line = book.pick(.unlock,hour:14,away:20)!
        book.displayed(line); return line
    }
    try check(short.contains{$0.group.away == "short"} && !short.contains{$0.group.away == "long" || $0.group.period != nil},"解锁时长与时段过滤")
    var taps = ClickRhythm()
    try check(taps.tap(at:0) == .first && taps.tap(at:0.3) == .quiet && taps.tap(at:0.6) == .rapid &&
              taps.tap(at:6) == .quiet && taps.tap(at:9) == .first,"三连点、冷却及恢复")
    let score = TextScore("啊，咪！"), beats = score.beats
    try check(beats.count == 4 && beats[0].opening > beats[2].opening && beats[2].closedLead > beats[0].closedLead,"字音决定开口幅度与闭唇起音")
    try check(score.frame(at:-0.1).count == 0 && score.frame(at:0).count == 1 &&
              score.frame(at:beats[0].end+0.03).opening == 0 && score.frame(at:score.duration).opening == 0,"标点和句末合嘴")
    let voice = PetSpeech(resources:resources)
    var observed = [String](), ended = [PetSpeech.Source]()
    voice.progressed = { _,text in observed.append(text) }
    voice.completed = { ended.append($0) }
    voice.enqueue("啊，咪！",from:.click)
    let start = ProcessInfo.processInfo.systemUptime+0.01
    for i in 0...120 { voice.tick(at:start+Double(i)/120) }
    try check(observed == ["啊","啊，","啊，咪","啊，咪！"] && ended == [.click] && voice.opening == 0,"静音下完整逐字与收口")
    observed.removeAll()
    voice.enqueue("不该读完",from:.chat)
    voice.cancel { $0 == .chat }
    voice.enqueue("喝水",from:.task("t"))
    for i in 0...120 { voice.tick(at:start+2+Double(i)/120) }
    try check(observed == ["喝","喝水"] && ended.last == .task("t"),"打断旧台词后只呈现待办")
}

func checkTapEntry(_ view: PetView) throws {
    let panel = NSPanel(contentRect:NSRect(x:5,y:5,width:160,height:180),styleMask:.borderless,backing:.buffered,defer:false)
    panel.contentView = view
    var taps = 0, actions = 0, menus = 0
    view.slots = [.clap]
    view.onTap = { taps += 1 }; view.onAction = { _ in actions += 1 }; view.onMenu = { _ in menus += 1 }
    func event(_ type: NSEvent.EventType, _ x: CGFloat = 15, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:16),modifierFlags:flags,timestamp:10,windowNumber:panel.windowNumber,
                           context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    view.mouseDown(with:event(.leftMouseDown)); view.mouseUp(with:event(.leftMouseUp))
    view.rightMouseDown(with:event(.rightMouseDown)); view.rightMouseUp(with:event(.rightMouseUp))
    view.mouseDown(with:event(.leftMouseDown,15,.control)); view.mouseUp(with:event(.leftMouseUp,15,.control))
    view.mouseDown(with:event(.leftMouseDown))
    let press = NSEvent.mouseLocation
    view.drag(to:NSPoint(x:press.x+30,y:press.y))
    view.mouseUp(with:event(.leftMouseUp,45))
    try check(taps == 1 && menus == 2 && actions == 0,"仅普通轻点触发桌面台词，拖动和右键各自独立")
    _ = view.accessibilityPerformPress()
    view.randomAction()
    try check(taps == 2 && actions == 1,"辅助功能轻点可回应，菜单随机动作不触发台词")
    view.onTap = nil
    view.mouseDown(with:event(.leftMouseDown)); view.mouseUp(with:event(.leftMouseUp))
    try check(actions == 2,"未接桌面互动的预览窗口仍能播放动作")
    panel.contentView = nil
}
