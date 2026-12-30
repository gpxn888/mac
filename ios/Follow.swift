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
    func acknowledge(_ id:String){
        alerts.removeAll{$0==id}
        guard let w=watches.first(where:{$0.id==id}),signals[id]?.unread==true else{return}
        signals[id]?.read=true
        if let mark=readMarkers[id]{UserDefaults.standard.set(mark,forKey:"watchRead."+id)}
        if let a=activity(w),a.content.state.pending{
            let fingerprint=a.content.state.fingerprint
            Task{await Self.markRead(a,matching:fingerprint)}
        }
    }
    static func markRead(_ a:WindowLive,matching:String?=nil) async{
        var state=a.content.state
        guard state.pending,matching==nil || matching==state.fingerprint else{return}
        if let session=a.attributes.session{
            if a.attributes.appID=="@popup"{
                if let desk=Notifications.desk,let popup=desk.popups.first(where:{$0.id==session}){desk.dismissPopup(popup)}
                return
            }
            let desk=Notifications.desk
            desk?.alerts.removeAll{$0==session}
            desk?.signals[session]?.read=true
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
        Task{await Self.markRead(a,matching:url.lastPathComponent)}
    }
    func returnToWatch(){
        guard Notifications.pending,!busy,UIApplication.shared.applicationState == .active else{return}
        if !connected{
            guard let p=saved else{Notifications.pending=false;Notifications.routeID=nil;return}
            connect(p,route:.saved);return
        }
        Notifications.pending=false
        let route=Notifications.routeID
        Notifications.routeID=nil
        let defaults=UserDefaults.standard
        let target:Row?
        if let route{
            acknowledge(route)
            if let popup=popups.first(where:{$0.id==route}){viewPopup(popup);return}
            let map=defaults.dictionary(forKey:"watchRoutes") ?? [:]
            let candidate=map[route] as? Row
            guard candidate==nil || DeviceCheck.enabled ||
                    (candidate?["host"] as? String==link?.pin && watches.contains{$0.id==route && $0.matches(candidate ?? [:])}) else{
                error="关注已变更，请从关注列表打开";return
            }
            target=candidate
            if target==nil{resolvePopup(route);return}
        }else{target=watches.first.map{$0.target.merging(["expiry":$0.expiry]){_,v in v}}}
        guard let t=target,(t["expiry"] as? Date ?? defaults.object(forKey:"watchExpires") as? Date ?? .distantPast)>Date(),
              let id=t["id"] as? String,let item=apps.first(where:{$0.id==id}),
              let pid=t["pid"] as? Int,let win=t["window"] as? Int else{
            error="提醒已过期或原应用不可用，请从首页重新打开";return
        }
        if active?.id==id,currentTarget?["pid"] as? Int==pid,currentTarget?["window"] as? Int==win{
            parked=false
            setSessionQuality(true)
        }else{open(item,focusPID:pid,focusWindow:win,fromNotification:true)}
    }
    var currentFollow:WatchedWindow?{watches.first{$0.app==active?.id}}
    var watchingCurrent:Bool{currentFollow?.matches(currentTarget ?? [:])==true}
    func saveWatches(){
        guard !DeviceCheck.enabled,let host=link?.pin ?? saved?.pin else{return}
        let defaults=UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(watches),forKey:"watchList")
        var routes=[String:Row]()
        for w in watches{
            var row=w.target;row["expiry"]=w.expiry;row["name"]=w.name;row["host"]=host;routes[w.id]=row
        }
        defaults.set(routes,forKey:"watchRoutes")
        for key in ["watch","watchName","watchRoute","watchExpires","watchRead"]{defaults.removeObject(forKey:key)}
    }
    func pauseWatchObservers(){
        watchEpoch+=1
        registration?.cancel();registration=nil
        for task in tokenJobs.values{task.cancel()}
        for task in activityJobs.values{task.cancel()}
        tokenJobs=[:];activityJobs=[:];observedIDs=[:];tokens=[:];liveRoutes=[]
        watchInfo="";islands=[:]
    }
    private func discardWatch(_ id:String){
        tokenJobs.removeValue(forKey:id)?.cancel()
        activityJobs.removeValue(forKey:id)?.cancel()
        observedIDs[id]=nil;tokens[id]=nil;signals[id]=nil;islands[id]=nil;readMarkers[id]=nil
        liveRoutes.remove(id);alerts.removeAll{$0==id}
        UserDefaults.standard.removeObject(forKey:"watchRead."+id)
        UserDefaults.standard.removeObject(forKey:"watchLiveOff."+id)
    }
    func clearPairWatches(){
        pauseWatchObservers()
        for w in watches{discardWatch(w.id)}
        watches=[];signals=[:];alerts=[]
        let defaults=UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("watchRead.") || key.hasPrefix("watchLiveOff.") ||
            ["watchList","watchRoutes","watch","watchName","watchRoute","watchExpires","watchRead"].contains(key){
            defaults.removeObject(forKey:key)
        }
        for a in WindowLive.activities{Task{await a.end(nil,dismissalPolicy:.immediate)}}
        Notifications.pending=false;Notifications.routeID=nil
    }
    func activity(_ w:WatchedWindow)->WindowLive?{
        WindowLive.activities.first{$0.attributes.session==w.id && $0.attributes.appID==w.app && $0.attributes.window==w.window && ($0.activityState == .active || $0.activityState == .stale)}
    }
    func stopLive(_ w:WatchedWindow)async{
        guard watches.contains(where:{$0.id==w.id}) else{return}
        let key=w.id
        UserDefaults.standard.set(true,forKey:"watchLiveOff."+key)
        observedIDs[key]=nil
        activityJobs.removeValue(forKey:key)?.cancel()
        tokenJobs.removeValue(forKey:key)?.cancel()
        tokens[key]=nil;liveRoutes.remove(key)
        islands[key]="已关闭灵动岛，继续关注窗口"
        for a in WindowLive.activities where a.attributes.session==key{
            await a.end(nil,dismissalPolicy:.immediate)
        }
        await registerWatch()
    }
    func requestLive(_ w:WatchedWindow,manual:Bool=false){
        guard let slot=watches.first(where:{$0.id==w.id}),slot.expiry>Date() else{return}
        if manual{UserDefaults.standard.removeObject(forKey:"watchLiveOff."+w.id)}
        if UserDefaults.standard.bool(forKey:"watchLiveOff."+w.id){
            islands[w.id]="已关闭灵动岛，继续关注窗口";return
        }
        if let current=activity(slot){observeToken(current,w.id);return}
        guard ActivityAuthorizationInfo().areActivitiesEnabled else{islands[w.id]="系统未允许实时活动";return}
        guard UIApplication.shared.applicationState == .active else{islands[w.id]="返回前台可开启";return}
        let attrs=WindowAttributes(name:w.name,appID:w.app,window:w.window,session:w.id)
        let content=ActivityContent(state:WindowAttributes.ContentState(state:"关注中",preview:"等待窗口变化",pending:false),staleDate:min(w.expiry,Date().addingTimeInterval(300)))
        do{
            let a:WindowLive
            if !DeviceCheck.enabled,let remote=try? WindowLive.request(attributes:attrs,content:content,pushType:.token){a=remote}
            else{a=try WindowLive.request(attributes:attrs,content:content,pushType:nil)}
            observeToken(a,w.id)
        }catch{islands[w.id]="实时活动暂不可用"}
    }
    func observeToken(_ a:WindowLive,_ key:String){
        guard observedIDs[key] != a.id else{return}
        observedIDs[key]=a.id
        islands[key]="实时活动已开启"
        activityJobs[key]?.cancel()
        activityJobs[key]=Task{[weak self] in
            for await state in a.activityStateUpdates{
                guard !Task.isCancelled,let self,self.observedIDs[key]==a.id else{return}
                if state == .ended || state == .dismissed{
                    if state == .dismissed{UserDefaults.standard.set(true,forKey:"watchLiveOff."+key)}
                    self.observedIDs[key]=nil
                    self.tokenJobs.removeValue(forKey:key)?.cancel()
                    self.tokens[key]=nil;self.liveRoutes.remove(key)
                    self.islands[key]="实时活动已结束，关注仍保留"
                    self.activityJobs[key]=nil
                    await self.registerWatch()
                    return
                }
                self.islands[key]=state == .stale ? "等待更新":"实时活动已开启"
            }
        }
        tokenJobs[key]?.cancel()
        if let value=a.pushToken{
            tokens[key]=value.map{String(format:"%02x",$0)}.joined()
            Task{await registerWatch()}
        }
        tokenJobs[key]=Task{[weak self] in
            for await value in a.pushTokenUpdates{
                guard !Task.isCancelled,let self,self.observedIDs[key]==a.id else{return}
                let token=value.map{String(format:"%02x",$0)}.joined()
                guard self.tokens[key] != token else{continue}
                self.tokens[key]=token
                await self.registerWatch()
            }
        }
    }
    func startWatch(_ chosen:Row?=nil,replacing:String?=nil){
        guard let item=active,!desktop,!parked,let t=chosen ?? currentTarget,ready,
              !childWindow || chosen != nil,let w=WatchedWindow(t,name:item.name),w.app==item.id else{return}
        var list=watches
        guard WatchList.add(w,to:&list,replacing:replacing) else{return}
        watches=list
        if let replacing{discardWatch(replacing)}
        saveWatches()
        let old=WindowLive.activities.filter{a in a.attributes.appID==w.app && a.attributes.session != w.id && !DeviceCheck.enabled}
        if old.isEmpty{requestLive(w)}
        Task{
            for a in old{await a.end(nil,dismissalPolicy:.immediate)}
            if !old.isEmpty{requestLive(w)}
            await registerWatch()
            guard !DeviceCheck.enabled,watches.contains(where:{$0.id==w.id}) else{return}
            if (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]))==true{
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }
    func restoreWatch(){
        guard let host=link?.pin else{return}
        let d=UserDefaults.standard
        let routes=d.dictionary(forKey:"watchRoutes") as? [String:Row] ?? [:]
        let stored=d.data(forKey:"watchList").flatMap{try? JSONDecoder().decode([WatchedWindow].self,from:$0)} ?? []
        let list=WatchList.restore(stored,host:host,routes:routes)
        let ids=Set(list.map(\.id))
        for id in Set(routes.keys).union(watches.map(\.id)).subtracting(ids){discardWatch(id)}
        watches=list
        saveWatches()
        var seen=Set<String>()
        for a in WindowLive.activities{
            if let id=a.attributes.session,let w=list.first(where:{$0.id==id}),
               !d.bool(forKey:"watchLiveOff."+id),w.app==a.attributes.appID,w.window==a.attributes.window,
               (a.activityState == .active || a.activityState == .stale),seen.insert(id).inserted{
                observeToken(a,id)
            }else if a.attributes.appID != "@popup" || a.attributes.session != popupActivityID{
                Task{await a.end(nil,dismissalPolicy:.immediate)}
            }
        }
        for w in list where !seen.contains(w.id){requestLive(w)}
        if !list.isEmpty || !stored.isEmpty{Task{await registerWatch()}}
        if !list.isEmpty{UIApplication.shared.registerForRemoteNotifications()}
    }
    func registerWatch()async{
        guard !DeviceCheck.enabled,let client=link,let grant=saved?.grant else{return}
        watchEpoch+=1
        let epoch=watchEpoch,last=registration
        let job=Task{
            await last?.value
            guard epoch==watchEpoch,link===client else{return}
            let rows:[Row]=watches.filter{$0.expiry>Date()}.map{w in
                ["target":w.target,"name":w.name,"route":w.id,"activity":tokens[w.id] ?? "",
                 "ttl":min(28800,max(1,Int(w.expiry.timeIntervalSinceNow)))]
            }
            var q:Row=["cmd":"iosWatch","localActivity":true,"grant":grant,"bundle":Bundle.main.bundleIdentifier ?? "",
                       "device":Notifications.apns,"watches":rows,"onePerApp":true,"off":rows.isEmpty]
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
        let ids=Set(removed.map(\.id))
        for id in ids{discardWatch(id)}
        let old=WindowLive.activities.filter{ids.contains($0.attributes.session ?? "")}
        for a in old{await a.end(nil,dismissalPolicy:.immediate)}
        await registerWatch()
    }
    func inspectWindows()async{
        windowOptions=[]
        guard let client=link,let item=active,!desktop,!parked else{return}
        let g=ticket
        guard let r=try? await client.post(["cmd":"watchWindows","id":item.id]),ticket==g else{return}
        let options=RunningSlot.grouped(r["windows"] as? [Row] ?? [])[item.id] ?? []
        windowOptions=options.filter{$0.window>0}.map{["id":$0.app,"pid":$0.pid,"window":$0.window]}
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
        let host=link
        let running=(r["running"] as? [String]).map{Set($0)}
        for w in watches{
            guard link===host,!Task.isCancelled else{return}
            guard watches.contains(where:{$0.id==w.id}) else{continue}
            if w.expiry<=Date(){await endWatch(w.id);continue}
            let row:Row
            if let sample=(r["states"] as? [Row])?.first(where:{w.matches($0)}),sample["state"] as? String != "unknown"{
                row=sample
            }else if running?.contains(w.app)==false{
                row=["state":"offline","preview":"请打开应用后重新选择关注窗口"]
            }else{continue}
            var signal=signals[w.id] ?? WatchSignal()
            let before=signal.kind
            let announce=signal.receive(row)
            let summary=signal.kind=="permission" ? "监测暂时不可用":String((row["preview"] as? String ?? "").prefix(280))
            var state=WindowAttributes.ContentState(state:signal.label,preview:summary.isEmpty ? w.name:summary,pending:signal.pending)
            let defaults=UserDefaults.standard,key="watchRead."+w.id
            if !signal.pending || (announce && before != "unknown"){
                if defaults.object(forKey:key) != nil{defaults.removeObject(forKey:key)}
            }
            if signal.pending && defaults.string(forKey:key)==state.fingerprint{signal.read=true}
            readMarkers[w.id]=state.fingerprint
            if signal.read{state.state="已阅";state.pending=false}
            if signals[w.id] != signal{signals[w.id]=signal}
            if !signal.unread && alerts.contains(w.id){alerts.removeAll{$0==w.id}}
            if announce && signal.unread{
                alerts.removeAll{$0==w.id}
                if signal.kind=="done"{alerts.append(w.id)}else{alerts.insert(w.id,at:0)}
                if !DeviceCheck.enabled && UIApplication.shared.applicationState == .active{
                    UINotificationFeedbackGenerator().notificationOccurred(signal.kind=="done" ? .success:.warning)
                }
            }
            guard let a=activity(w) else{continue}
            let urgent=announce && state.pending && (before != "unknown" || state != a.content.state)
            if !urgent,state==a.content.state,(a.content.staleDate?.timeIntervalSinceNow ?? 0)>90{continue}
            let score:Double=state.pending ? (signal.kind=="done" ? 80:100):1
            let content=ActivityContent(state:state,staleDate:min(w.expiry,Date().addingTimeInterval(300)),relevanceScore:score)
            let alert:AlertConfiguration?
            switch signal.kind{
            case "done":alert=AlertConfiguration(title:"掌桌",body:"任务已完成",sound:.default)
            case "question":alert=AlertConfiguration(title:"掌桌",body:"需要你回答",sound:.default)
            default:alert=AlertConfiguration(title:"掌桌",body:"等待授权或确认",sound:.default)
            }
            await a.update(content,alertConfiguration:urgent && !DeviceCheck.enabled ? alert:nil)
        }
    }
}
