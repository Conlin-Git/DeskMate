import AppKit
import SwiftUI
import UserNotifications

final class Reminders:NSObject,UNUserNotificationCenterDelegate {
    let library:Library
    var onFire:(([PetTask],String)->Void)?
    private var timer:Timer?, observers:[NSObjectProtocol]=[]
    private var nextHour:Date?
    private var notificationsEnabled=false
    private let center=UNUserNotificationCenter.current()
    init(_ library:Library) {
        self.library=library
        super.init()
        center.delegate=self
        library.onSchedule={ [weak self] in self?.schedule() }
        library.onChangeTask={ [weak self] t,deleted in self?.sync(t,deleted:deleted) }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){[weak self] _ in self?.wake()})
        for name in [NSNotification.Name.NSSystemClockDidChange,NSNotification.Name.NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in self?.wake()})
        }
        refreshPermission()
    }
    deinit {timer?.invalidate();for o in observers{NotificationCenter.default.removeObserver(o);NSWorkspace.shared.notificationCenter.removeObserver(o)}}
    func requestNotifications(_ reply:@escaping (String)->Void) {
        center.requestAuthorization(options:[.alert,.sound]) {allowed,error in DispatchQueue.main.async {
            self.refreshPermission();reply(error?.localizedDescription ?? (allowed ? "系统通知已开启":"请在系统设置的「通知」中允许 Misaka 发送通知。"))
        }}
    }
    private func refreshPermission(){
        center.getNotificationSettings { settings in DispatchQueue.main.async {
            self.notificationsEnabled=[UNAuthorizationStatus.authorized,.provisional].contains(settings.authorizationStatus)
            for t in self.library.tasks {self.sync(t,deleted:false)}
        }}
    }
    private func sync(_ t:PetTask,deleted:Bool) {
        center.removePendingNotificationRequests(withIdentifiers:[t.id])
        if deleted || t.done || t.delivered {center.removeDeliveredNotifications(withIdentifiers:[t.id])}
        guard notificationsEnabled,!deleted,!t.done,!t.delivered,let due=t.due,due>Date() else{return}
        let content=UNMutableNotificationContent();content.title="Misaka · 待办提醒";content.body=t.title;content.sound = .default
        let trigger=UNTimeIntervalNotificationTrigger(timeInterval:max(1,due.timeIntervalSinceNow),repeats:false)
        center.add(UNNotificationRequest(identifier:t.id,content:content,trigger:trigger)){error in
            if let error {DispatchQueue.main.async {self.library.error=error.localizedDescription}}
        }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void){completionHandler([])}
    static func upcomingHour(_ date:Date)->Date? {Calendar.current.nextDate(after:date,matching:DateComponents(minute:0,second:0),matchingPolicy:.nextTime)}
    func wake(){nextHour=nil;fire()}
    func schedule() {
        timer?.invalidate();timer=nil
        let now=Date()
        if !library.hourly {nextHour=nil} else if nextHour==nil {nextHour=Self.upcomingHour(now)}
        let next=(library.tasks.filter{!$0.done && !$0.delivered}.compactMap(\.due)+[nextHour].compactMap{$0}).min()
        guard let next else{return}
        let clock=Timer(timeInterval:max(0.1,next.timeIntervalSince(now)),repeats:false){[weak self] _ in self?.fire()}
        RunLoop.main.add(clock,forMode:.common);timer=clock
    }
    func fire(now:Date=Date()) {
        let due=library.tasks.filter{!$0.done && !$0.delivered && ($0.due.map{$0<=now} ?? false)}.sorted{($0.due ?? now)<($1.due ?? now)}
        let hour=nextHour.map{$0<=now && now.timeIntervalSince($0)<60} ?? false
        if (nextHour ?? .distantFuture)<=now {nextHour=Self.upcomingHour(now)}
        var delivered:[PetTask]=[]
        for var t in due {t.delivered=true;if library.set(t){delivered.append(t)}}
        let message=hour && library.hourly ? library.hourlyText.trimmingCharacters(in:.whitespacesAndNewlines) : ""
        if !delivered.isEmpty || !message.isEmpty {onFire?(delivered,message)}
        schedule()
    }
}
struct BubbleContent:View {
    let tasks:[PetTask], message:String,act:(PetTask,Bool)->Void,close:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {Text(tasks.isEmpty ? "Misaka" : "待办提醒").font(.caption.bold());Spacer();Button(action:close){Image(systemName:"xmark")}.buttonStyle(.plain)}
            if !message.isEmpty {Text(message).lineLimit(4)}
            if !tasks.isEmpty {ScrollView {VStack(alignment:.leading,spacing:7) {ForEach(tasks){t in
                Text(t.title).fixedSize(horizontal:false,vertical:true)
                HStack {Button("完成"){act(t,true)};Button("10 分钟后"){act(t,false)}}.controlSize(.small)
            }}}}
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
    }
}
