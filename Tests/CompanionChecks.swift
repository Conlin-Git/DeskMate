import Foundation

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
    try check(library.greetings && library.chatter && library.readAloud,"旧配置的陪伴默认值")
    library.greetings = false; library.chatter = false; library.readAloud = false
    let saved = try Library(directory:library.directory,defaults:defaults)
    try check(!saved.greetings && !saved.chatter && !saved.readAloud,"三个设置独立持久化")
    try check(FaceMood(action:.annoyed) == .angry && FaceMood(action:.jump) == .smile,"动作与表情对应")
}
