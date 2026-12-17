import ActivityKit
import UserNotifications
import UIKit

typealias WindowLive = Activity<WindowAttributes>

@MainActor final class Notifications:NSObject,UIApplicationDelegate,UNUserNotificationCenterDelegate {
    static weak var desk:Desk?
    static var apns="",registrationError="",pending=false
    func application(_ application:UIApplication,didFinishLaunchingWithOptions opts:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool{
        let center=UNUserNotificationCenter.current()
        center.delegate=self
        let read=UNNotificationAction(identifier:"read",title:"已阅",options:[])
        center.setNotificationCategories([UNNotificationCategory(identifier:"PALM_WATCH",actions:[read],intentIdentifiers:[])])
        return true
    }
    func application(_ application:UIApplication,didRegisterForRemoteNotificationsWithDeviceToken data:Data){
        Self.apns=data.map{String(format:"%02x",$0)}.joined()
        Self.registrationError=""
        Task{await Self.desk?.registerWatch()}
    }
    func application(_ application:UIApplication,didFailToRegisterForRemoteNotificationsWithError error:Error){
        Self.registrationError="此签名未能注册 Apple 推送"
        if Self.desk?.webEnabled==false{Self.desk?.watchInfo="仅前台更新 · 可在首页设置后台提醒"}
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler done:@escaping()->Void){
        let read=response.actionIdentifier=="read"
        Task{@MainActor in
            if read {
                if let a=WindowLive.activities.first{await Desk.markRead(a)}
            }else{
                Self.pending=true;Self.desk?.returnToWatch()
            }
            done()
        }
    }
}

extension Desk {
    static func markRead(_ a:WindowLive) async{
        var state=a.content.state
        guard state.pending else{return}
        if let session=a.attributes.session{
            UserDefaults.standard.set(session+state.fingerprint,forKey:"watchRead")
        }
        state.pending=false;state.state="已阅"
        await a.update(ActivityContent(state:state,staleDate:Date().addingTimeInterval(300)))
    }
    func handleWatchLink(_ url:URL){
        guard url.scheme=="palmdesk" else{return}
        if url.host=="watch"{Notifications.pending=true;returnToWatch();return}
        guard url.host=="read",url.pathComponents.count==3,
              let a=WindowLive.activities.first(where:{$0.attributes.session==url.pathComponents[1]}),
              a.content.state.fingerprint==url.lastPathComponent else{return}
        Task{await Self.markRead(a)}
    }
    func returnToWatch(){
        guard Notifications.pending,!busy else{return}
        Notifications.pending=false
        if !connected,let p=saved{Notifications.pending=true;connect(p,wan:UserDefaults.standard.bool(forKey:"useWAN") && p.remote != nil);return}
        if let target=UserDefaults.standard.dictionary(forKey:"watch"),let id=target["id"] as? String,
           let item=apps.first(where:{$0.id==id}),
           let pid=target["pid"] as? Int,let window=target["window"] as? Int{
            if currentTarget?["pid"] as? Int==pid,currentTarget?["window"] as? Int==window{
                small=false;if inPiP{floating.stop()}
            }else{open(item,focusPID:pid,focusWindow:window)}
        }
    }
    func startWatch(){
        guard let item=active,let target=currentTarget,let win=target["window"] as? Int,ready else{return}
        Task{
            await endWatch()
            followed=target;watchInfo="正在登记提醒…"
            UserDefaults.standard.set(target,forKey:"watch")
            UserDefaults.standard.set(item.name,forKey:"watchName")
            UserDefaults.standard.set(Date().addingTimeInterval(8*3600),forKey:"watchExpires")
            if ActivityAuthorizationInfo().areActivitiesEnabled{
                let attributes=WindowAttributes(name:item.name,appID:item.id,window:win,session:UUID().uuidString)
                let state=WindowAttributes.ContentState(state:"关注中",preview:"等待窗口变化",pending:false)
                let content=ActivityContent(state:state,staleDate:Date().addingTimeInterval(180))
                let a = (try? WindowLive.request(attributes:attributes,content:content,pushType:.token)) ??
                        (try? WindowLive.request(attributes:attributes,content:content,pushType:nil))
                if let a{liveInfo="实时活动已启动";observeToken(a)}
                else{liveInfo="实时活动启动失败，请检查安装包扩展"}
            }else{liveInfo="请在系统设置中允许掌桌实时活动"}
            await registerWatch()
            if !webEnabled,(try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]))==true{
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }
    func observeToken(_ a:WindowLive){
        tokenTask?.cancel()
        tokenTask=Task{
            for await value in a.pushTokenUpdates{
                if Task.isCancelled{return}
                activityToken=value.map{String(format:"%02x",$0)}.joined()
                await registerWatch()
            }
        }
    }
    func restoreWatch(){
        guard let target=UserDefaults.standard.dictionary(forKey:"watch"),
              let expiry=UserDefaults.standard.object(forKey:"watchExpires") as? Date,expiry>Date() else{return}
        followed=target
        if let a=WindowLive.activities.first{liveInfo="实时活动已启动";observeToken(a)}
        else{liveInfo="实时活动已结束，请点铃铛重新关注"}
        Task{await registerWatch();if !webEnabled{UIApplication.shared.registerForRemoteNotifications()}}
    }
    func registerWatch()async{
        guard let client=link,let grant=saved?.grant,let target=followed else{return}
        let name=UserDefaults.standard.string(forKey:"watchName") ?? "Mac"
        do{
            let r=try await client.post(["cmd":"iosWatch","grant":grant,"target":target,
                "bundle":Bundle.main.bundleIdentifier ?? "","name":name,
                "device":Notifications.apns,"activity":activityToken])
            webEnabled=r["web"] as? Bool==true
            if r["ok"] as? Bool==true{watchInfo=webEnabled ? "已关注 · 网页推送":"已登记 Apple 推送"}
        }catch{webEnabled=false;watchInfo=error.localizedDescription}
    }
    func endWatch()async{
        liveInfo="";webEnabled=false;tokenTask?.cancel();activityToken="";watchInfo=""
        let old=followed;followed=nil
        for key in ["watch","watchName","watchExpires","watchRead"]{UserDefaults.standard.removeObject(forKey:key)}
        previousKind=""
        for a in WindowLive.activities{await a.end(nil,dismissalPolicy:.immediate)}
        if old != nil,let client=link,let grant=saved?.grant{
            do{_=try await client.post(["cmd":"iosWatch","grant":grant,"off":true])}
            catch{self.error="未确认 Mac 停止推送，请检查连接"}
        }
    }
    func refreshWatch(_ r:Row) async{
        guard let target=followed else{return}
        guard let a=WindowLive.activities.first else{
            if liveInfo=="实时活动已启动"{liveInfo="实时活动已结束，请点铃铛重新关注"}
            return
        }
        guard a.attributes.window==target["window"] as? Int,a.attributes.appID==target["id"] as? String else{return}
        let row=(r["states"] as? [Row])?.first{row in
            row["window"] as? Int==a.attributes.window && row["pid"] as? Int==target["pid"] as? Int && row["id"] as? String==a.attributes.appID
        } ?? [:]
        let prompt=(r["dialogs"] as? [Row])?.first{($0["pid"] as? Int)==(target["pid"] as? Int) || $0["system"] as? Bool==true}
        var kind=prompt==nil ? row["state"] as? String ?? "unknown":"approval"
        if kind=="idle" && ["busy","done"].contains(previousKind){kind="done"}
        previousKind=kind
        var lines=prompt?["lines"] as? [String] ?? []
        if let title=prompt?["title"] as? String,!title.isEmpty,!lines.contains(title){lines.insert(title,at:0)}
        let text=lines.isEmpty ? (row["preview"] as? String ?? ""):lines.joined(separator:"\n")
        let name=["approval":"等待确认","busy":"进行中","idle":"等待中","question":"需要回答","done":"已完成"][kind] ?? "关注中"
        let summary=String(text.prefix(280))
        var content=WindowAttributes.ContentState(state:name,preview:summary.isEmpty ? a.attributes.name:summary,pending:["approval","question","done"].contains(kind))
        if let session=a.attributes.session,let read=UserDefaults.standard.string(forKey:"watchRead"){
            if read==session+content.fingerprint{content.state="已阅";content.pending=false}
            else{UserDefaults.standard.removeObject(forKey:"watchRead")}
        }
        if content==a.content.state,(a.content.staleDate?.timeIntervalSinceNow ?? 0)>90{return}
        await a.update(ActivityContent(state:content,staleDate:Date().addingTimeInterval(300)))
    }
}
