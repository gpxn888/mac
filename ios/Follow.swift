import ActivityKit
import UserNotifications
import UIKit

typealias WindowLive = Activity<WindowAttributes>

@MainActor final class Notifications:NSObject,UIApplicationDelegate,UNUserNotificationCenterDelegate {
    static weak var desk:Desk?
    static var routeID:String?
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
        let route=response.notification.request.content.userInfo["route"] as? String
        Task{@MainActor in
            if read {
                if let route,let a=WindowLive.activities.first(where:{$0.attributes.session==route}){await Desk.markRead(a)}
            }else{
                Self.routeID=route;Self.pending=true;Self.desk?.returnToWatch()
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
        if url.host=="watch"{
            let key=url.lastPathComponent
            guard key.isEmpty || UUID(uuidString:key) != nil else{return}
            Notifications.routeID=key.isEmpty ? nil:key
            Notifications.pending=true;returnToWatch();return
        }
        guard url.host=="read",url.pathComponents.count==3,
              let a=WindowLive.activities.first(where:{$0.attributes.session==url.pathComponents[1]}),
              a.content.state.fingerprint==url.lastPathComponent else{return}
        Task{await Self.markRead(a)}
    }
    func returnToWatch(){
        guard Notifications.pending,!busy,UIApplication.shared.applicationState == .active else{return}
        if !connected,let p=saved{connect(p,route:.saved);return}
        Notifications.pending=false
        let route=Notifications.routeID
        Notifications.routeID=nil
        let defaults=UserDefaults.standard
        let target:Row?
        if let route{
            let map=defaults.dictionary(forKey:"watchRoutes") ?? [:]
            target=map[route] as? Row
            if target==nil{resolvePopup(route);return}
        }else{target=defaults.dictionary(forKey:"watch")}
        guard let t=target,(t["expiry"] as? Date ?? defaults.object(forKey:"watchExpires") as? Date ?? .distantPast)>Date(),
              let id=t["id"] as? String,let item=apps.first(where:{$0.id==id}),
              let pid=t["pid"] as? Int,let win=t["window"] as? Int else{
            error="提醒已过期或原应用不可用，请从首页重新打开";return
        }
        if currentTarget?["pid"] as? Int==pid,currentTarget?["window"] as? Int==win{
            parked=false
            setSessionQuality(true)
        }else{open(item,focusPID:pid,focusWindow:win,fromNotification:true)}
    }
    func remember(_ target:Row)->String{
        let defaults=UserDefaults.standard
        let key=defaults.string(forKey:"watchRoute") ?? UUID().uuidString
        defaults.set(key,forKey:"watchRoute")
        var map=(defaults.dictionary(forKey:"watchRoutes") as? [String:Row] ?? [:]).filter{
            ($0.value["expiry"] as? Date ?? .distantPast)>Date()
        }
        var dest=target;dest["expiry"]=defaults.object(forKey:"watchExpires") as? Date ?? Date().addingTimeInterval(28800)
        map[key]=dest
        while map.count>16,let oldest=map.min(by:{($0.value["expiry"] as? Date ?? .distantPast)<($1.value["expiry"] as? Date ?? .distantPast)}){map.removeValue(forKey:oldest.key)}
        defaults.set(map,forKey:"watchRoutes")
        return key
    }
    func requestLive(_ target:Row,_ name:String){
        guard let id=target["id"] as? String,let win=target["window"] as? Int else{return}
        let key=remember(target)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else{liveInfo="请在系统设置中允许掌桌实时活动";return}
        guard UIApplication.shared.applicationState == .active else{liveInfo="回到掌桌后可开启实时活动";return}
        let attrs=WindowAttributes(name:name,appID:id,window:win,session:key)
        let content=ActivityContent(state:WindowAttributes.ContentState(state:"关注中",preview:"等待窗口变化",pending:false),staleDate:Date().addingTimeInterval(300))
        do{
            let a:WindowLive
            if !Notifications.apns.isEmpty,let remote=try? WindowLive.request(attributes:attrs,content:content,pushType:.token){a=remote}
            else{a=try WindowLive.request(attributes:attrs,content:content,pushType:nil)}
            liveInfo="实时活动已启动";observeToken(a)
        }catch{liveInfo="实时活动启动失败 · "+error.localizedDescription}
    }
    func startWatch(){
        guard !changingWatch,let item=active,let target=currentTarget,target["window"] is Int,ready else{return}
        changingWatch=true
        let generation=ticket
        Task{
            defer{changingWatch=false}
            await endWatch()
            guard generation==ticket,connected,active?.id==item.id else{return}
            followed=target;watchInfo="正在登记提醒…"
            UserDefaults.standard.set(target,forKey:"watch")
            UserDefaults.standard.set(item.name,forKey:"watchName")
            UserDefaults.standard.set(Date().addingTimeInterval(8*3600),forKey:"watchExpires")
            requestLive(target,item.name)
            toast(liveInfo)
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
        if let a=watchedActivity{liveInfo="实时活动已启动";observeToken(a)}
        else{requestLive(target,UserDefaults.standard.string(forKey:"watchName") ?? "Mac")}
        Task{await registerWatch();if !webEnabled{UIApplication.shared.registerForRemoteNotifications()}}
    }
    func registerWatch()async{
        guard let client=link,let grant=saved?.grant,let target=followed else{return}
        let name=UserDefaults.standard.string(forKey:"watchName") ?? "Mac"
        do{
            let route=remember(target)
            let r=try await client.post(["cmd":"iosWatch","grant":grant,"target":target,
                "route":route,"bundle":Bundle.main.bundleIdentifier ?? "","name":name,
                "device":Notifications.apns,"activity":activityToken])
            guard link===client,followed != nil,UserDefaults.standard.string(forKey:"watchRoute")==route else{return}
            remoteLive=r["live"] as? Bool==true
            webEnabled=r["web"] as? Bool==true
            if r["ok"] as? Bool==true{watchInfo=webEnabled ? "已关注 · 网页推送":"已登记 Apple 推送"}
        }catch{webEnabled=false;watchInfo=error.localizedDescription}
    }
    func endWatch()async{
        liveInfo="";remoteLive=false;webEnabled=false;tokenTask?.cancel();activityToken="";watchInfo=""
        let old=followed;followed=nil
        for key in ["watch","watchName","watchExpires","watchRead","watchRoute"]{UserDefaults.standard.removeObject(forKey:key)}
        previousKind="";completionNotice=false;completedRevision="";watchStatus=""
        for a in WindowLive.activities{await a.end(nil,dismissalPolicy:.immediate)}
        if old != nil,let client=link,let grant=saved?.grant{
            do{_=try await client.post(["cmd":"iosWatch","grant":grant,"off":true])}
            catch{self.error="未确认 Mac 停止推送，请检查连接"}
        }
    }
    func refreshWatch(_ r:Row) async{
        guard let target=followed else{return}
        let row=(r["states"] as? [Row])?.first{row in
            row["window"] as? Int==target["window"] as? Int && row["pid"] as? Int==target["pid"] as? Int && row["id"] as? String==target["id"] as? String
        } ?? [:]
        let prompt=(r["dialogs"] as? [Row])?.first{($0["pid"] as? Int)==(target["pid"] as? Int) || $0["system"] as? Bool==true}
        var kind=prompt==nil ? row["state"] as? String ?? "unknown":"approval"
        if kind=="idle" && ["busy","done"].contains(previousKind) && row["terminal"] as? Bool != true{kind="done"}
        if kind != "unknown"{previousKind=kind}
        var lines=prompt?["lines"] as? [String] ?? []
        if let title=prompt?["title"] as? String,!title.isEmpty,!lines.contains(title){lines.insert(title,at:0)}
        let text=lines.isEmpty ? (row["preview"] as? String ?? ""):lines.joined(separator:"\n")
        let name=["approval":"等待确认","busy":"进行中","idle":"等待中","question":"需要回答","done":"已完成"][kind] ?? "关注中"
        if watchStatus != name{watchStatus=name}
        if kind=="busy"{completedRevision="";completionNotice=false}
        if kind=="done"{
            let revision=row["completion"] as? String ?? "done"
            if revision != completedRevision{
                completedRevision=revision
                completionNotice=true
                if UIApplication.shared.applicationState == .active{UINotificationFeedbackGenerator().notificationOccurred(.success)}
            }
        }
        guard let a=watchedActivity else{
            if liveInfo=="实时活动已启动"{
                liveInfo="实时活动已结束";remoteLive=false
                tokenTask?.cancel();activityToken=""
            }
            return
        }
        if liveInfo != "实时活动已启动"{liveInfo="实时活动已启动"}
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
