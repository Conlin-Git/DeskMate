import AppKit

enum CompanionOccasion {
    case boot, unlock, chat

    var lines: [String] {
        switch self {
        case .boot: return ["开机啦！我抢到了桌面第一排，今天也一起加油吧！",
                            "早一步到岗的是本美琴！今天的第一件小事，交给谁呀？"]
        case .unlock: return ["你回来啦！我有乖乖看家，桌面上的图标一个都没跑。",
                              "抓到一只回来的人！刚给你把桌面的位置捂热啦。",
                              "欢迎回来！刚才那枚硬币我接住了，你没看见好可惜。"]
        case .chat: return ["喝口水嘛，我数三下。三、二……好啦，我也喝！",
                            "盯着屏幕这么久，陪我找找窗外最远的那棵树？",
                            "今天的硬币投得可准了。想看？那你可别眨眼！",
                            "肩膀偷偷抬起来啦？放松一下，我替你看着桌面。",
                            "刚才差一点就打瞌睡了。嘘，这是我们两个的秘密！",
                            "举手！我申请占用你三秒，给今天努力的你比个耶。"]
        }
    }
}

// One deadline per active session. Repeated notifications and missed intervals
// never queue extra greetings or catch-up chatter.
struct CompanionSchedule {
    private(set) var available: Bool
    private(set) var nextChat: Double?
    private(set) var welcome: CompanionOccasion?
    private var firstBoot: Bool
    init(now: Double, available: Bool, firstBoot: Bool) {
        self.available = available
        self.firstBoot = firstBoot
        if available {
            nextChat = now + 900
            welcome = firstBoot ? .boot : nil
        }
    }
    mutating func session(_ active: Bool, now: Double, greetOnReturn: Bool = true) {
        guard active != available else { return }
        available = active
        nextChat = active ? now + 900 : nil
        welcome = active ? (firstBoot ? .boot : (greetOnReturn ? .unlock : nil)) : nil
    }
    mutating func take(now: Double, greetings: Bool, chat: Bool, busy: Bool) -> CompanionOccasion? {
        guard available else { return nil }
        if !greetings { welcome = nil; firstBoot = false }
        if let welcome, !busy {
            self.welcome = nil
            firstBoot = false
            return welcome
        }
        if let nextChat, now >= nextChat {
            self.nextChat = now + 900
            return chat && !busy ? .chat : nil
        }
        return nil
    }
    mutating func resetChat(now: Double) { nextChat = available ? now + 900 : nil }
}

final class DesktopSession {
    private var observers: [(NotificationCenter,NSObjectProtocol)] = []
    private var locked: Bool, inactive: Bool, sleeping = false
    var available: Bool { !locked && !inactive && !sleeping }
    private var returnsFromLock = false
    var changed: ((Bool, Bool) -> Void)?
    private static var session: [String:Any] { CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:] }
    private static var screenLocked: Bool { session["CGSSessionScreenIsLocked"] as? Bool ?? false }
    static var bootID: String? {
        var uuid = [CChar](repeating:0,count:64)
        var count = uuid.count
        if sysctlbyname("kern.bootsessionuuid",&uuid,&count,nil,0) == 0 { return String(cString:uuid) }
        var boot = timeval()
        count = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime",&boot,&count,nil,0) == 0 else { return nil }
        return String(boot.tv_sec)
    }
    init() {
        locked = Self.screenLocked
        inactive = Self.session[kCGSessionOnConsoleKey as String] as? Bool == false
        returnsFromLock = locked || inactive
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ update: @escaping (DesktopSession)->Void) {
            let token = center.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                guard let self else { return }
                let previous = self.available
                update(self)
                if self.locked || self.inactive { self.returnsFromLock = true }
                if previous != self.available {
                    self.changed?(self.available,self.returnsFromLock)
                    if self.available { self.returnsFromLock = false }
                }
            }
            observers.append((center,token))
        }
        observe(distributed,.init("com.apple.screenIsLocked")) { $0.locked = true }
        observe(distributed,.init("com.apple.screenIsUnlocked")) { $0.locked = false }
        observe(workspace,NSWorkspace.sessionDidResignActiveNotification) { $0.inactive = true }
        observe(workspace,NSWorkspace.sessionDidBecomeActiveNotification) { $0.inactive = false; $0.locked = Self.screenLocked }
        observe(workspace,NSWorkspace.willSleepNotification) { $0.sleeping = true }
        observe(workspace,NSWorkspace.didWakeNotification) { $0.sleeping = false; $0.locked = Self.screenLocked }
    }
    deinit { for (center,token) in observers { center.removeObserver(token) } }
}
