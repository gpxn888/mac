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
        if Self.desk?.webEnabled==false{Self.desk?.watchInfo="未注册 Apple 推送 · 掌桌运行时更新"}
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
            UserDefaults.standard.set(state.fingerprint,forKey:"watchRead."+session)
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
            alerts.removeAll{$0==route}
            if let popup=popups.first(where:{$0.id==route}){viewPopup(popup);return}
            let map=defaults.dictionary(forKey:"watchRoutes") ?? [:]
            target=map[route] as? Row
            if target==nil{resolvePopup(route);return}
        }else{target=watches.first.map{$0.target.merging(["expiry":$0.expiry]){_,v in v}}}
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
    var watchingCurrent:Bool{watches.contains{$0.matches(currentTarget ?? [:])}}
    func saveWatches(){
        let defaults=UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(watches),forKey:"watchList")
        var routes=(defaults.dictionary(forKey:"watchRoutes") as? [String:Row] ?? [:]).filter{
            ($0.value["expiry"] as? Date ?? .distantPast)>Date()
        }
        for w in watches{
            var row=w.target;row["expiry"]=w.expiry;row["name"]=w.name;row["host"]=link?.pin;routes[w.id]=row
        }
        let selected=Set(watches.map{$0.id})
        while routes.count>16,let oldest=routes.filter({!selected.contains($0.key)}).min(by:{
            ($0.value["expiry"] as? Date ?? .distantPast)<($1.value["expiry"] as? Date ?? .distantPast)
        }){routes.removeValue(forKey:oldest.key)}
        defaults.set(routes,forKey:"watchRoutes")
        for key in ["watch","watchName","watchRoute","watchExpires","watchRead"]{defaults.removeObject(forKey:key)}
    }
    func activity(_ w:WatchedWindow)->WindowLive?{
        WindowLive.activities.first{$0.attributes.session==w.id && ($0.activityState == .active || $0.activityState == .stale)}
    }
    func requestLive(_ w:WatchedWindow){
        guard let slot=watches.first(where:{$0.id==w.id}) else{return}
        if let current=activity(slot){observeToken(current,w.id);return}
        guard ActivityAuthorizationInfo().areActivitiesEnabled else{islands[w.id]="系统未允许实时活动";return}
        guard UIApplication.shared.applicationState == .active else{islands[w.id]="返回前台可开启";return}
        let attrs=WindowAttributes(name:w.name,appID:w.app,window:w.window,session:w.id)
        let content=ActivityContent(state:WindowAttributes.ContentState(state:"关注中",preview:"等待窗口变化",pending:false),staleDate:nil)
        do{
            let a:WindowLive
            if let remote=try? WindowLive.request(attributes:attrs,content:content,pushType:.token){a=remote}
            else{a=try WindowLive.request(attributes:attrs,content:content,pushType:nil)}
            observeToken(a,w.id)
        }catch{islands[w.id]="实时活动暂不可用"}
    }
    func observeToken(_ a:WindowLive,_ key:String){
        islands[key]="实时活动已开启"
        tokenJobs[key]?.cancel()
        tokenJobs[key]=Task{[weak self] in
            for await value in a.pushTokenUpdates{
                guard !Task.isCancelled,let self,self.watches.contains(where:{$0.id==key}) else{return}
                self.tokens[key]=value.map{String(format:"%02x",$0)}.joined()
                await self.registerWatch()
            }
        }
    }
    func startWatch(_ chosen:Row?=nil){
        guard let item=active,!desktop,let t=chosen ?? currentTarget,ready,
              let w=WatchedWindow(t,name:item.name),w.app==item.id,!watches.contains(where:{$0.matches(t)}) else{return}
        watches.append(w);saveWatches();requestLive(w)
        Task{
            await registerWatch()
            if (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]))==true{
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }
    func restoreWatch(){
        let d=UserDefaults.standard
        if let data=d.data(forKey:"watchList"),let stored=try? JSONDecoder().decode([WatchedWindow].self,from:data){
            watches=stored.filter{$0.expiry>Date()}
        }else if let old=d.dictionary(forKey:"watch"),let expiry=d.object(forKey:"watchExpires") as? Date,expiry>Date(),
                 let w=WatchedWindow(old,name:d.string(forKey:"watchName") ?? "Mac",id:d.string(forKey:"watchRoute") ?? UUID().uuidString,expiry:expiry){
            watches=[w]
        }
        saveWatches()
        for a in WindowLive.activities where !watches.contains(where:{$0.id==a.attributes.session}){
            Task{await a.end(nil,dismissalPolicy:.immediate)}
        }
        guard !watches.isEmpty else{return}
        for w in watches{requestLive(w)}
        Task{await registerWatch();UIApplication.shared.registerForRemoteNotifications()}
    }
    func registerWatch()async{
        guard let client=link,let grant=saved?.grant else{return}
        watchEpoch+=1
        let epoch=watchEpoch,last=registration
        let job=Task{
            await last?.value
            guard epoch==watchEpoch,link===client else{return}
            let rows:[Row]=watches.map{w in
                ["target":w.target,"name":w.name,"route":w.id,"activity":tokens[w.id] ?? "",
                 "ttl":max(1,Int(w.expiry.timeIntervalSinceNow))]
            }
            var q:Row=["cmd":"iosWatch","localActivity":true,"grant":grant,"bundle":Bundle.main.bundleIdentifier ?? "",
                       "device":Notifications.apns,"watches":rows,"off":rows.isEmpty]
            if let first=rows.first{q.merge(first){_,v in v}}
            do{
                let r=try await client.post(q)
                guard epoch==watchEpoch,link===client else{return}
                webEnabled=r["web"] as? Bool==true
                liveRoutes=Set(r["liveRoutes"] as? [String] ?? [])
                if rows.isEmpty{watchInfo=""}
                else if rows.count>1 && r["count"] as? Int != rows.count{watchInfo="请更新 Mac 服务以接收多个窗口的后台提醒"}
                else{
                    let mode=liveRoutes.isEmpty ? "掌桌运行时更新 · 挂起后暂停":"已登记后台实时活动 "+String(liveRoutes.count)+" 个"
                    watchInfo=mode+(webEnabled ? " · 网页提醒已开":" · 网页提醒已关")
                }
            }catch{
                if epoch==watchEpoch,link===client{
                    watchInfo=error.localizedDescription
                    if rows.isEmpty{self.error="未确认 Mac 停止提醒，请检查连接"}
                }
            }
        }
        registration=job
        await job.value
        if watchEpoch==epoch{registration=nil}
    }
    func endWatch(_ id:String?=nil)async{
        let removed=watches.filter{id==nil || $0.id==id}
        guard !removed.isEmpty else{return}
        watches.removeAll{id==nil || $0.id==id}
        saveWatches()
        for w in removed{
            tokenJobs.removeValue(forKey:w.id)?.cancel()
            tokens[w.id]=nil;signals[w.id]=nil;islands[w.id]=nil
            UserDefaults.standard.removeObject(forKey:"watchRead."+w.id)
            alerts.removeAll{$0==w.id}
            if let a=activity(w){await a.end(nil,dismissalPolicy:.immediate)}
        }
        await registerWatch()
    }
    func inspectWindows()async{
        guard let client=link,let item=active,!desktop else{return}
        let g=ticket
        guard let r=try? await client.post(["cmd":"watchWindows","id":item.id]),ticket==g else{return}
        windowOptions=r["windows"] as? [Row] ?? []
    }
    func syncPopupActivity(){
        guard !DeviceCheck.enabled else{return}
        let current=popups.first{popup in
            popup.important && (popup.protected || !watches.contains{
                $0.pid==popup.pid && $0.window==popup.window && activity($0) != nil
            })
        }
        guard popupActivityID != current?.id else{return}
        for a in WindowLive.activities where a.attributes.appID=="@popup"{
            Task{await a.end(nil,dismissalPolicy:.immediate)}
        }
        popupActivityID=nil
        guard let popup=current,UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else{return}
        let attrs=WindowAttributes(name:popup.protected ? "Mac":popup.title,appID:"@popup",window:popup.window,session:popup.id)
        let state=WindowAttributes.ContentState(state:popup.protected ? "需要授权":"需要确认",
                preview:popup.protected ? "轻点打开高清桌面查看授权请求":"轻点打开原窗口处理弹窗",pending:true)
        let content=ActivityContent(state:state,staleDate:Date().addingTimeInterval(90),relevanceScore:110)
        if let a=try? WindowLive.request(attributes:attrs,content:content,pushType:nil){
            popupActivityID=popup.id
            Task{await a.update(content,alertConfiguration:AlertConfiguration(title:"掌桌",body:"Mac 弹窗需要处理",sound:.default))}
        }
    }
    func refreshWatch(_ r:Row)async{
        for w in watches{
            if w.expiry<=Date(){await endWatch(w.id);continue}
            guard let row=(r["states"] as? [Row])?.first(where:{w.matches($0)}) else{continue}
            var signal=signals[w.id] ?? WatchSignal()
            let before=signal.kind
            let announce=signal.receive(row)
            if announce || before != signal.kind || signals[w.id]==nil{signals[w.id]=signal}
            if !signal.pending{if alerts.contains(w.id){alerts.removeAll{$0==w.id}}}
            if announce{
                alerts.removeAll{$0==w.id}
                if signal.kind=="done"{alerts.append(w.id)}else{alerts.insert(w.id,at:0)}
                UserDefaults.standard.removeObject(forKey:"watchRead."+w.id)
                if UIApplication.shared.applicationState == .active{
                    UINotificationFeedbackGenerator().notificationOccurred(signal.kind=="done" ? .success:.warning)
                }
            }
            guard let a=activity(w),row["state"] as? String != "unknown" else{continue}
            let summary=signal.kind=="permission" ? "监测暂时不可用":String((row["preview"] as? String ?? "").prefix(280))
            var state=WindowAttributes.ContentState(state:signal.status,preview:summary.isEmpty ? w.name:summary,pending:signal.pending)
            if UserDefaults.standard.string(forKey:"watchRead."+w.id)==state.fingerprint{
                state.state="已阅";state.pending=false
            }
            let urgent=announce && state.pending && (before != "unknown" || state != a.content.state)
            if !urgent,state==a.content.state,(a.content.staleDate?.timeIntervalSinceNow ?? 0)>90{continue}
            let score:Double=state.pending ? (signal.kind=="done" ? 80:100):1
            let content=ActivityContent(state:state,staleDate:Date().addingTimeInterval(300),relevanceScore:score)
            let alert:AlertConfiguration?
            switch signal.kind{
            case "done":alert=AlertConfiguration(title:"掌桌",body:"任务已完成",sound:.default)
            case "question":alert=AlertConfiguration(title:"掌桌",body:"需要你回答",sound:.default)
            default:alert=AlertConfiguration(title:"掌桌",body:"等待授权或确认",sound:.default)
            }
            await a.update(content,alertConfiguration:urgent ? alert:nil)
        }
    }
}
