import UIKit
import Combine
import AVFoundation

struct AppItem:Identifiable {
    let id:String,name:String,icon:UIImage?
    var running:Bool
    var slot:RunningSlot?
    var number=0
    var tileKey:String{slot?.key ?? id}
    var displayName:String{number>0 ? name+" · "+String(number):name}
    let revision:String
    init?(_ r:Row){
        guard let key=r["id"] as? String,let title=r["name"] as? String else{return nil}
        revision=r["iconVersion"] as? String ?? "legacy";id=key;name=title;running=r["running"] as? Bool ?? false
        icon=Data(base64Encoded:r["icon"] as? String ?? "").flatMap{UIImage(data:$0)}
    }
}

@MainActor final class Desk:ObservableObject {
    var recentWindows:[AppItem]{
        recentKeys.compactMap{key in
            guard let slot=instances.values.joined().first(where:{$0.key==key}),
                  var item=tiles.first(where:{$0.id==slot.app && ($0.slot==nil || $0.slot?.key==key)}) else{return nil}
            item.slot=slot
            return item
        }
    }
    @Published var recentKeys=[String]()
    @Published var favorites=[String]()
    func toggleFavorite(_ id:String){
        if favorites.contains(id){favorites.removeAll{$0==id}}else{favorites.append(id)}
        if let host=link?.pin{UserDefaults.standard.set(favorites,forKey:"pins."+host)}
    }
    func rememberRecent(_ key:String){
        guard !DeviceCheck.enabled,key != "@desktop",let host=link?.pin else{return}
        recentKeys=Array(([key]+recentKeys.filter{$0 != key}).prefix(4))
        UserDefaults.standard.set(recentKeys,forKey:"recent."+host)
    }
    @Published var watches=[WatchedWindow]()
    @Published var signals=[String:WatchSignal]()
    @Published var alerts=[String]()
    @Published var watchInfo=""
    @Published var liveRoutes=Set<String>()
    var popupActivityID:String?
    @Published var islands=[String:String]()
    @Published var windowOptions=[Row]()
    var registration:Task<Void,Never>?
    var watchEpoch=0
    var tokens=[String:String]()
    var activityJobs=[String:Task<Void,Never>]()
    var readMarkers=[String:String]()
    var observedIDs=[String:String]()
    var tokenJobs=[String:Task<Void,Never>]()
    @Published var macCopy:(token:String,label:String)?
    func useMacCopy(_ result:Row){
        guard let token=result["pasteToken"] as? String else{macCopy=nil;return}
        let label=["image":"图片","file":"文件","text":"文字"][result["kind"] as? String ?? ""] ?? "内容"
        let count=result["count"] as? Int ?? 1
        macCopy=(token,count>1 ? "\(count)项":label)
    }
    func pasteMac(){
        guard let value=macCopy else{return}
        touch("pasteMac",["pasteToken":value.token])
    }
    var webEnabled=false
    @Published var currentTarget:Row?
    @Published var saved=Pair.load()
    @Published var apps=[AppItem]()
    @Published var instances=[String:[RunningSlot]]()
    var tiles:[AppItem]{
        apps.flatMap{app -> [AppItem] in
            guard app.running,let slots=instances[app.id],slots.count>1 else{return [app]}
            return slots.enumerated().map{index,slot in
                var tile=app;tile.slot=slot;tile.number=index+1;return tile
            }
        }
    }
    let frames=FrameMemory()
    var previewKey:String?
    @Published var preview:UIImage?
    var openingFrame:Row?
    var warmLease:Task<Void,Never>?
    let iconCache=AppIconCache()
    var iconVersions=[String:String]()
    var iconHost=""
    @Published var active:AppItem?
    @Published var status="尚未连接"
    @Published var error=""
    @Published var connected=false
    @Published var busy=false
    @Published var focus=""
    var secureInput:Bool{focus.hasPrefix("secure:")}
    @Published var ready=false
    @Published var dimensions=""
    @Published var quality=Quality.auto
    @Published var doubleTapZoom=UserDefaults.standard.bool(forKey:"doubleTapZoom")
    @Published var trackpad=UserDefaults.standard.object(forKey:"desktopPad") as? Bool ?? true
    @Published private(set) var notificationHD=false
    func setSessionQuality(_ fromNotification:Bool){
        notificationHD=fromNotification
        guard let client=link else{return}
        let preferred=Quality.load(client.profile)
        applyQuality(fromNotification ? preferred.forNotification(client.profile):preferred,save:false)
    }
    func applyQuality(_ next:Quality,save:Bool=true){
        guard let client=link else{return}
        quality=next
        if save{
            notificationHD=false
            UserDefaults.standard.set(next.rawValue,forKey:"quality."+client.profile)
        }
        let prior=client.streamQuality
        client.quality=next
        if prior != client.streamQuality{
            client.stop();ready=false
        }
    }
    @Published var menu=false
    @Published var editRequest=0
    @Published var notice=""
    var noticeJob:Task<Void,Never>?
    var navigation:Task<Void,Never>?
    @Published var videoRetry=0
    var openPending=false
    // The preference outlives a particular AVKit presentation or Mac window.
    @Published var pipEnabled = !DeviceCheck.enabled && UserDefaults.standard.bool(forKey:"automaticPiP")
    @Published var parked=false
    var atHome:Bool{active==nil || parked}
    var routeInUse=Route.saved
    var suspendJob:Task<Void,Never>?
    @Published var inPiP=false
    @Published var pipPaused=false
    @Published var precisePointer=UserDefaults.standard.bool(forKey:"precisePointer")
    @Published var zoom:CGFloat=1
    @Published var desktopOffer=false
    var previousApp:AppItem?
    @Published var desktopScreens=[UInt32]()
    @Published var screenID:UInt32=0
    @Published var sound=false
    func selectScreen(_ id:UInt32){
        guard desktop,let item=active,desktopScreens.contains(id) else{return}
        guard id != screenID else{return}
        let playing=sound
        screenID=id;parked=false;frames.remove("@desktop")
        open(item,fromNotification:notificationHD)
        sound=playing;link?.sound=playing
    }
    func toggleSound(){
        guard desktop,let client=link else{return}
        sound.toggle();client.sound=sound;client.stop();ready=false;videoRetry &+= 1
    }
    var desktop:Bool{active?.id=="@desktop"}
    lazy var floating=FloatingPlayer(self)
    func blankVideo(){
        link?.stop();ready=false;focus="";layer.flushAndRemoveImage()
    }
    func showDesktop(fromNotification:Bool=false){
        if desktop{
            if parked{previousApp=nil;warmLease?.cancel();warmLease=nil;parked=false}
            if fromNotification{
                setSessionQuality(true)
                if let main=desktopScreens.first,main != screenID{selectScreen(main)}
            }
            return
        }
        guard !desktop,let item=AppItem(["id":"@desktop","name":"Mac 桌面","running":true]) else{return}
        screenID=0;desktopScreens=[]
        previousApp=parked ? nil:(active ?? previousApp)
        if let currentTarget,let slot=RunningSlot(currentTarget),slot.app==previousApp?.id,!childWindow{
            previousApp?.slot=slot
        }
        open(item,fromNotification:fromNotification)
    }
    func returnFromDesktop(){
        if let app=previousApp{open(app)}else{home()}
    }
    func toast(_ value:String){
        noticeJob?.cancel();notice=value
        noticeJob=Task{
            try? await Task.sleep(nanoseconds:1_300_000_000)
            if !Task.isCancelled{notice=""}
        }
    }
    @Published var popups=[MacPopup]()
    @Published var popupWarning=""
    var ignoredPopups=Set<String>()
    var lastFocusHint:TimeInterval = -10
    var inputEpoch=0
    var needsProbe=false
    private var lastWatchRetry:TimeInterval = -100
    var lastRepair:TimeInterval = -100
    func clearInput(){
        inputEpoch &+= 1
        input?.cancel();input=nil;motionSerial &+= 1
        focus="";menu=false
    }
    func resumeSession(){
        suspendJob?.cancel();suspendJob=nil
        if ready && (layer.status == .failed || link?.receiving != true){blankVideo()}
        if !ready,active != nil,link?.stream==nil{videoRetry &+= 1}
        if !ready,!parked,!inPiP,let key=displayedKey{
            previewKey=key;preview=frames.get(key)
        }
        if ready && pipEnabled && !inPiP{floating.presentIfNeeded()}
    }
    func suspendSession(locked:Bool=false){
        suspendJob?.cancel()
        if locked{purgeFrames();openingFrame=nil}
        else if !parked && !inPiP{rememberFrame()}
        clearInput();needsProbe=true
        // Preserve a parked stream through the same short grace as a visible window.
        if locked{floating.stop();if parked{leaveWindow()};blankVideo();return}
        // AVKit can start after the scene changes phase. Keep the same decoder
        // through quick app switches. The scene is covered and input is revoked.
        suspendJob=Task{[weak self] in
            try? await Task.sleep(nanoseconds:3_000_000_000)
            guard !Task.isCancelled,let self,!self.inPiP,UIApplication.shared.applicationState == .background else{return}
            if self.parked && !self.pipEnabled{self.leaveWindow()}else{self.blankVideo()}
        }
    }
    @Published var childWindow=false
    @Published var aspect:CGFloat=1
    @Published var icons=[String:UIImage]()
    var wanted=Set<String>(),iconJob:Task<Void,Never>?
    var viewport=CGSize.zero,fitKey="",wasVirtual=false
    @Published var autoFit=true
    @Published var recovery=""
    @Published var editorAnchor=CGPoint(x:0.5,y:0.8)
    var windowWidth:CGFloat=480
    let canvas=VideoCanvas()
    var layer:AVSampleBufferDisplayLayer{canvas.video}
    var pipStarted=false
    var fallback:Link?
    var link:Link?,stamp=""
    private weak var openingDecoder:DecoderH264?
    private var refreshAfter:TimeInterval=0
    var input:Task<Void,Never>?{didSet{pendingInput=nil}}
    @Published var ticket=0
    private var pendingInput:PendingInput?
    var motionSerial=0
    func report(_ e:Error){error=e.localizedDescription}
    // Probe pinned endpoints before issuing a session, so losing candidates
    // cannot invalidate the chosen connection.
    private func chooseRoute(_ pair:Pair)async->Route{
        if pair.ticket != nil{return .lan}
        for candidate in [Route.usb,.lan]{
            do{
                status="正在检测"+candidate.rawValue
                let port:Int? = candidate == .usb ? try await Direct.usb():nil
                let c=try Link(pair,wan:false,loopback:port,cable:candidate == .usb)
                defer{c.close()}
                var request=try c.request(["cmd":"probe"])
                request.timeoutInterval=candidate == .usb ? 1.6:2.2
                let (_,response)=try await c.session.data(for:request)
                if (response as? HTTPURLResponse)?.statusCode==401{return candidate}
            }catch{}
            if candidate == .usb{Direct.stop()}
        }
        return pair.remote==nil ? .lan:.automatic
    }
    func connect(_ pair:Pair,route preference:Route,restore:Row?=nil,restoreHD:Bool=false){
        guard !busy else{return}
        purgeFrames();busy=true;error="";status="正在连接…"
        Task {
            defer{
                busy=false
                if connected{
                    if Notifications.pending{returnToWatch()}
                    else if let restore,let id=restore["id"] as? String{
                        if id=="@desktop"{showDesktop(fromNotification:restoreHD)}
                        else if let item=apps.first(where:{$0.id==id}),let pid=restore["pid"] as? Int,let win=restore["window"] as? Int{
                            open(item,focusPID:pid,focusWindow:win,fromNotification:restoreHD)
                        }
                    }
                }
            }
            let route=preference == .smart ? await chooseRoute(pair):preference
            do {
                var client:Link
                if route == .usb{
                    status="正在等待 Mac 建立 USB 通道…"
                    let port=try await Direct.usb()
                    client=try Link(pair,wan:false,loopback:port,cable:true)
                }else if route.remote{
                    status="正在连接异地中继…"
                    client=try await Direct.relay(pair)
                }else{client=try Link(pair,wan:false)}
                link?.close();link=client
                var updated=pair
                let r:Row
                if let code=pair.ticket{
                    r=try await client.post(["cmd":"iosPair","ticket":code])
                    guard let grant=r["grant"] as? String else{throw Problem("请重新扫码")}
                    updated.ticket=nil;updated.grant=grant;client.keys.grant=grant
                    try updated.store();saved=updated
                }else{
                    let resume:Row=["cmd":"resume","grant":pair.grant ?? ""]
                    do{r=try await client.post(resume)}
                    catch let e as URLError where route == .usb && [.networkConnectionLost,.timedOut,.cannotConnectToHost,.secureConnectionFailed].contains(e.code){
                        // Rebuild only the wired listener. Never replay input or switch to Wi-Fi.
                        status="正在重新建立 USB 通道…"
                        client.close()
                        let port=try await Direct.usb(rebuild:true)
                        client=try Link(pair,wan:false,loopback:port,cable:true)
                        link=client
                        r=try await client.post(resume)
                    }
                }
                guard let auth=r["token"] as? String else{throw Problem("连接已失效")}
                client.auth=auth
                if let address=r["lanHost"] as? String,address != updated.host,
                   address.range(of:"^[0-9.]{7,15}$",options:.regularExpression) != nil{
                    updated.host=address
                    if (try? updated.store()) != nil{saved=updated}
                }
                if route == .peer || route == .automatic{
                    guard route != .peer || r["peer"] as? Bool==true else{throw Problem("Mac 未开启 P2P 服务")}
                    status="尝试 WebRTC 直连…"
                    if r["peer"] as? Bool==true,let direct=await Direct.connect(client,pair){
                        if route == .automatic{fallback=client}else{client.close()}
                        link=direct
                    }else if route == .peer{throw Problem("P2P 未能直连，请选择异地中继或其他线路")}
                }
                // A known notification target can open before fetching the catalog.
                if Notifications.pending,let routeID=Notifications.routeID,
                   let known=(UserDefaults.standard.dictionary(forKey:"watchRoutes")?[routeID] as? Row),
                   let expiry=known["expiry"] as? Date,expiry>Date(),
                   known["host"] as? String==client.pin,let id=known["id"] as? String,
                   let item=AppItem(["id":id,"name":known["name"] as? String ?? id,"running":true]),
                   let current=link{
                    apps=[item]
                    Task{
                        await Task.yield()
                        await self.navigation?.value
                        guard self.link===current else{return}
                        do{try await self.list(current)}catch{if self.link===current{self.toast("应用列表稍后刷新")}}
                    }
                }else{do{try await list(link ?? client)}catch{
                    guard useRelay() else{throw error}
                    try await list(client)
                }}
                status=link?.profile=="direct" ? "P2P 直连":(route.remote ? "异地中继":route.rawValue)
                setSessionQuality(false)
                routeInUse=preference;connected=true;if !DeviceCheck.enabled{UserDefaults.standard.set(preference.rawValue,forKey:"route");restoreWatch()}
            }catch{
                disconnect(switching:route == .lan);status="连接失败"
                if let e=error as? URLError{
                    if route == .usb{self.error="USB 未连接，请检查数据线、设备信任和 Mac 掌桌服务"}
                    else if route.remote{
                        switch e.code{
                        case .secureConnectionFailed,.cancelled,.serverCertificateUntrusted:
                            self.error="异地安全连接未通过，请检查 Mac 中继是否在线、证书是否匹配（\(e.errorCode)）"
                        default:self.error="无法连接异地服务，请检查网络和 Mac 上的掌桌 iPhone 异地服务（\(e.errorCode)）"
                        }
                    }else{self.error="局域网未连通，请检查掌桌的本地网络权限、Wi-Fi 设备隔离及 Mac 服务（\(e.errorCode)）"}
                }else{report(error)}
            }
        }
    }
    func list(_ client:Link)async throws{
        let host=client.pin
        if host != iconHost{icons.removeAll();iconVersions.removeAll();iconHost=host}
        favorites=UserDefaults.standard.stringArray(forKey:"pins."+host) ?? []
        recentKeys=UserDefaults.standard.stringArray(forKey:"recent."+host) ?? []
        async let disk=iconCache.read(host)
        let r=try await client.post(["cmd":"apps","compactIcons":true,"instances":true,"deferIcons":true,
                                     "keepWindow":active != nil,"cachedIcons":Array(icons.keys)])
        let cache=await disk
        guard link===client else{return}
        let fresh=(r["apps"] as? [Row] ?? []).compactMap(AppItem.init)
        var restored=[String:UIImage](),versions=[String:String]()
        for app in fresh{
            let key=AppIconCache.key(app.id,app.revision)
            versions[app.id]=key
            if iconVersions[app.id]==key,let image=icons[app.id]{restored[app.id]=image}
            else if let bytes=cache[key],let image=UIImage(data:bytes){restored[app.id]=image}
        }
        iconVersions=versions;icons=restored
        instances=RunningSlot.grouped(r["instances"] as? [Row] ?? [])
        apps=fresh
    }
    func reset(switchingWindow:Bool=false){
        warmLease?.cancel();warmLease=nil
        sound=false;link?.sound=false
        if notificationHD{setSessionQuality(false)}
        preview=nil;previewKey=nil;openingFrame=nil
        parked=false;clearInput()
        if !switchingWindow || !pipEnabled{floating.stop()}
        zoom=1;openPending=false;notice="";viewport = .zero;fitKey="";wasVirtual=false;recovery="";currentTarget=nil;windowOptions=[];ticket+=1;input?.cancel();link?.stop();layer.flushAndRemoveImage()
        active=nil;ready=false;dimensions="";stamp="";focus="";childWindow=false;menu=false
    }
    func useRelay()->Bool{
        guard let relay=fallback else{return false}
        iconJob?.cancel();iconJob=nil;link?.close();Direct.stop();link=relay;fallback=nil;setSessionQuality(notificationHD)
        stamp="";ready=false;focus="";status="异地中继";ticket+=1
        return true
    }
    func disconnect(switching:Bool=false){
        pauseWatchObservers();purgeFrames();popups=[];syncPopupActivity();liveRoutes=[];ignoredPopups=[];popupWarning="";needsProbe=false
        macCopy=nil;previousApp=nil;desktopOffer=false
        iconJob?.cancel();iconJob=nil;wanted.removeAll();instances.removeAll();reset();link?.close();fallback?.close();fallback=nil;Direct.stop(switching:switching);link=nil;connected=false;apps=[];status="已断开"
    }
    // Navigation is immediate on the phone. Keep host mutations ordered so
    // a delayed leave cannot close the next app or take another device's lease.
    func home(){
        if sound{sound=false;link?.sound=false;leaveWindow();return}
        guard ready,active != nil else{leaveWindow();return}
        rememberFrame();clearInput();parked=true
        // Returning to the catalog can keep the decoder alive without reset().
        // The temporary notification preset still ends when leaving the window.
        if notificationHD{setSessionQuality(false)}
        if pipEnabled{if !inPiP{floating.start()};return}
        // Retain one live surface through short visits to the catalog. Never
        // accept input while parked. Locking or leaving the app drops it.
        warmLease?.cancel()
        let generation=ticket,seconds:UInt64=link?.profile=="remote" ? 20:60
        warmLease=Task{[weak self] in
            try? await Task.sleep(nanoseconds:seconds*1_000_000_000)
            guard !Task.isCancelled,let self,self.ticket==generation,self.parked,!self.pipEnabled else{return}
            self.leaveWindow()
        }
    }
    func leaveWindow(){
        guard let client=link,active != nil else{return}
        rememberFrame();previousApp=nil;reset()
        let previous=navigation
        navigation=Task{
            await previous?.value
            guard link===client else{return}
            _=try? await client.post(["cmd":"leave","warm":true])
        }
    }
    func refreshApps(){
        guard let client=link,!busy,atHome else{return}
        if parked{leaveWindow()}
        busy=true
        Task{
            defer{busy=false}
            await navigation?.value
            do{try await list(client)}catch{report(error)}
        }
    }
    func open(_ item:AppItem,focusPID:Int?=nil,focusWindow:Int?=nil,fromNotification:Bool=false){
        guard let client=link,!busy else{return}
        let targetPID=focusPID ?? item.slot?.pid
        let targetWindow=focusWindow ?? item.slot?.window
        let sameTarget=targetPID==nil || (currentTarget?["pid"] as? Int==targetPID &&
            (targetWindow==0 || currentTarget?["window"] as? Int==targetWindow))
        if parked,item.id==active?.id,sameTarget,ready,client.receiving,layer.status != .failed{
            warmLease?.cancel();warmLease=nil
            parked=false
            if fromNotification{setSessionQuality(true)}
            return
        }
        if item.id != "@desktop"{previousApp=nil}
        rememberFrame()
        reset(switchingWindow:true);setSessionQuality(fromNotification);active=item;openPending=true
        if item.id != "@desktop" || screenID==0,!inPiP,UIApplication.shared.isProtectedDataAvailable,let key=cacheKey(item,targetPID,targetWindow){
            previewKey=key;preview=frames.get(key)
        }
        desktopOffer=false
        let previous=navigation,g=ticket
        navigation=Task{
            await previous?.value
            guard g==ticket,link===client else{return}
            do{
                var request:Row=["cmd":"open","picture":true,"id":item.id,"fast":true]
                if item.id=="@desktop"{request=["cmd":"desktop","display":screenID]}
                if let targetPID{request["targetPid"]=targetPID;if let targetWindow,targetWindow>0{request["targetWindow"]=targetWindow}}
                request["prepare"]=true
                request["profile"]=client.profile;request["quality"]=client.streamQuality
                if !desktop,autoFit{
                    for _ in 0..<6 where viewport.width<=100{try await Task.sleep(nanoseconds:6_000_000)}
                    guard ticket==g,link===client else{return}
                    if viewport.width>100,viewport.height>100{
                        let size=fitSize()
                        request["fitW"]=size.width;request["fitH"]=size.height
                        request["fitAspect"]=Double(viewport.width/viewport.height)
                    }
                }
                let response=try await client.post(request)
                guard ticket==g,link===client else{return}
                openingFrame=response["initial"] as? Row
                openPending=false
                if let index=apps.firstIndex(where:{$0.id==item.id}){apps[index].running=true}
            }catch{if ticket==g{leaveWindow();report(error)}}
        }
    }
    func quit(_ item:AppItem){
        guard let client=link,!busy else{return}
        if parked{leaveWindow()}
        busy=true
        Task{
            defer{busy=false}
            do{
                await navigation?.value
                let q:Row=["cmd":"appState","id":item.id]
                let s=try await client.post(q)
                guard let pid=item.slot?.pid ?? (s["pid"] as? Int),pid>0 else{throw Problem("应用已关闭")}
                _=try await client.post(["cmd":"quit","fromHome":true,"id":item.id,"pid":pid])
                purgeFrames()
                try await Task.sleep(nanoseconds:500_000_000)
                try await list(client)
            }catch{report(error)}
        }
    }
    private func monitor(_ client:Link,_ generation:Int)async throws{
        let visible=UIApplication.shared.applicationState == .active
        let r=try await client.post(["cmd":"monitor","active":active?.id ?? "","watch":watches.map{$0.target},"instances":atHome,
                                     "popupVersion":1,"visible":visible])
        guard generation==ticket,link===client,!Task.isCancelled else{return}
        if visible{receivePopups(r)}
        let now=ProcessInfo.processInfo.systemUptime
        if !DeviceCheck.enabled,registration==nil,now-lastWatchRetry>20,
           let routes=r["watchRoutes"] as? [String],Set(routes) != Set(watches.map({$0.id})){
            lastWatchRetry=now
            Task{await registerWatch()}
        }
        if !watches.isEmpty,let failure=r["iosPushError"] as? Int,failure != 0{
            watchInfo="推送未送达，请检查 Mac 配置（"+String(failure)+"）"
        }
        await refreshWatch(r)
        guard generation==ticket,!Task.isCancelled,atHome else{return}
        if let rows=r["instances"] as? [Row]{
            let updated=RunningSlot.grouped(rows)
            if updated != instances{instances=updated}
        }
        if let running=r["running"] as? [String]{
            let ids=Set(running)
            for i in apps.indices where apps[i].running != ids.contains(apps[i].id){
                apps[i].running=ids.contains(apps[i].id)
            }
        }
    }
    private func repairTransport(_ client:Link)->Bool{
        let now=ProcessInfo.processInfo.systemUptime
        guard !DeviceCheck.enabled,let pair=saved,client===link,!busy,!openPending,
              UIApplication.shared.applicationState == .active,now-lastRepair>30 else{return false}
        lastRepair=now
        let restore:Row?=desktop ? ["id":"@desktop"]:currentTarget
        let hd=notificationHD,route=routeInUse
        disconnect()
        connect(pair,route:route,restore:restore,restoreHD:hd)
        return true
    }
    func watch()async{
        guard let client=link else{return}
        let generation=ticket
        await navigation?.value
        guard generation==ticket,link===client,!Task.isCancelled else{return}
        if needsProbe,active==nil,!busy,!openPending,UIApplication.shared.applicationState == .active{
            do{
                _=try await client.post(["cmd":"probe"])
                guard !Task.isCancelled,link===client,ticket==generation else{return}
                needsProbe=false
                if !watches.isEmpty{Task{await registerWatch()}}
            }catch{
                guard !Task.isCancelled,link===client,ticket==generation else{return}
                // A stale idle socket is common after suspension. Let live/monitor
                // confirm the failure before replacing the entire session.
            }
        }
        var observation:Task<Void,Never>?
        defer{observation?.cancel()}
        var failures=0
        while !Task.isCancelled && generation==ticket && connected {
            do {
                if busy || openPending {try await Task.sleep(nanoseconds:250_000_000);continue}
                if let item=active {
                    let r=try await frame(client,item.id)
                    guard generation==ticket,!Task.isCancelled else{return}
                    if let message=r["waitingWindow"] as? String{
                        ready=false;focus="";client.stop();layer.flushAndRemoveImage();recovery=message
                        try await Task.sleep(nanoseconds:200_000_000)
                        continue
                    }
                    if let message=r["missingWindow"] as? String{
                        leaveWindow();previousApp=item;desktopOffer=true;error=message;return
                    }
                    guard let key=r["stamp"] as? String,let w=r["width"] as? Double,let h=r["height"] as? Double,h>0 else{leaveWindow();return}
                    if !focus.isEmpty,let x=r["anchorX"] as? Double,let y=r["anchorY"] as? Double{
                        let point=CGPoint(x:x,y:y)
                        if point != editorAnchor{editorAnchor=point}
                    }
                    if desktop,let ids=r["displays"] as? [UInt32],let selected=r["window"] as? UInt32{
                        if desktopScreens != ids{desktopScreens=ids}
                        if screenID != selected{screenID=selected}
                    }
                    if !desktop,let pid=r["pid"] as? Int,let win=r["window"] as? Int{
                        if currentTarget?["window"] as? Int != win || currentTarget?["pid"] as? Int != pid{
                            currentTarget=["id":item.id,"window":win,"pid":pid]
                        }
                    }
                    if preview != nil && (previewKey != displayedKey || r["childWindow"] as? Bool==true || previewKey.flatMap({frames.get($0)})==nil){preview=nil}
                    if !pipPaused,client.stalled(ready:ready) || layer.status == .failed{
                        client.stop()
                        ready=false
                    }
                    // The prepared capturer can start while the window is switching
                    // backing scale. Reopen it once after a stable live geometry poll.
                    // A new decoder (manual switch, reconnect) invalidates this one.
                    let refresh = ready && !parked && !inPiP && !needsProbe &&
                        stamp==key && openingDecoder != nil && openingDecoder===client.decoder &&
                        ProcessInfo.processInfo.systemUptime >= refreshAfter
                    if !pipPaused && (refresh || stamp != key || client.stream==nil){
                        openingDecoder=nil
                        let sameWindow=stamp==key
                        if !sameWindow{
                            focus="";menu=false
                        }
                        childWindow=r["childWindow"] as? Bool == true
                        let settle = !sameWindow && !desktop && !childWindow && r["layout"] as? String=="virtual"
                        stamp=key;ready=false;windowWidth=CGFloat(w);aspect=w/h
                        let decoder=DecoderH264(layer,keepLast:sameWindow)
                        decoder.ready={ [weak self,weak decoder] in
                            guard let self,let decoder,self.ticket==generation,self.link?.decoder===decoder else{return}
                            if settle{
                                self.openingDecoder=decoder
                                self.refreshAfter=ProcessInfo.processInfo.systemUptime+0.45
                            }
                            DeviceCheck.log("stream settle=\(settle) refresh=\(refresh) pixels=\(decoder.dimensions) preset=\(self.link?.streamQuality ?? "-")")
                            self.dimensions=decoder.dimensions
                            if let key=self.displayedKey{self.rememberRecent(key)}
                            self.preview=nil;self.previewKey=nil;self.ready=true
                            if self.pipEnabled,!self.inPiP{self.floating.presentIfNeeded()}
                        }
                        try client.play(item.id,key,decoder){[weak self] in
                            guard let self,self.ticket==generation else{return}
                            let wasLive=self.ready
                            self.ready=false
                            // Wake the geometry loop immediately after an established
                            // stream ends. Failed starts retain normal retry pacing.
                            if wasLive{self.videoRetry &+= 1}
                        }
                    }
                }
                if !menu && active==nil {
                    try await monitor(client,generation)
                }else if !menu,observation==nil{
                    // A slow accessibility scan must not hold up the window lease.
                    observation=Task{
                        defer{observation=nil}
                        try? await monitor(client,generation)
                    }
                }
                if needsProbe,UIApplication.shared.applicationState == .active{
                    needsProbe=false
                    if !watches.isEmpty{Task{await registerWatch()}}
                }
                failures=0;recovery=""
            }catch{
                guard !Task.isCancelled,generation==ticket else{return}
                if let issue=error as? Problem,issue.localizedDescription.contains("控制权"){
                    leaveWindow();report(issue);return
                }
                if let issue=error as? Problem,issue.localizedDescription.contains("重新扫码"){
                    disconnect();report(issue);return
                }
                if error is URLError{
                    // A slow AX monitor need not mean that transport is down.
                    let ok=try? await client.post(["cmd":"probe"])
                    guard !Task.isCancelled,generation==ticket,client===link else{return}
                    if ok?["ok"] as? Bool==true{
                        failures=0;recovery=""
                        if active != nil,!pipPaused,client.stalled(ready:ready){
                            client.stop();ready=false
                        }
                        try? await Task.sleep(nanoseconds:950_000_000)
                        continue
                    }
                }
                failures+=1
                let healthy=client.receiving
                if failures>=2 && error is URLError && !healthy && useRelay(){return}
                if failures>=4,!healthy,error is URLError,repairTransport(client){return}
                recovery=(error is URLError) ? (failures<2 ? "":(healthy ? "控制响应较慢":client.routeName+" 未响应，正在重试…")):error.localizedDescription
                if failures>=2 && !healthy && error is URLError{client.stop();ready=false;focus=""}
                try? await Task.sleep(nanoseconds:UInt64(min(failures,4))*400_000_000)
            }
            try? await Task.sleep(nanoseconds:watches.isEmpty || client.profile=="remote" ? 850_000_000:520_000_000)
        }
    }
    func touch(_ kind:String,_ args:Row=[:]){
        let editing=["type","delete","enter","paste"].contains(kind)
        guard !parked,!needsProbe,preview==nil,let item=active,let client=link,!busy,ready || (editing && !focus.isEmpty) else{return}
        var q:Row=["cmd":"touch","id":item.id,"stamp":stamp,"kind":kind]
        q.merge(args){_,v in v}
        if ["tap","double","keyboard","context"].contains(kind){q["secureKeyboard"]=true}
        if secureInput && ["copy","paste","pasteMac","selectAll","selectText"].contains(kind){return}
        if kind=="tap" || kind=="double"{q["detectEditor"]=true}
        if kind=="keyboard"{q["manual"]=true}
        if kind=="type"{q["keyEvents"]=true}
        if kind=="pasteMac",!focus.isEmpty{q["focus"]=focus}
        if ["escape","tab","left","arrowRight","up","down","pageUp","pageDown","undo","selectAll"].contains(kind){
            guard !secureInput else{return}
            if !focus.isEmpty{q["focus"]=focus}
        }
        if ["type","delete","enter","paste"].contains(kind){
            guard !focus.isEmpty else{return}
            q["focus"]=focus
        }
        if pendingInput?.merge(q,ticket,inputEpoch)==true{return}
        let batch=PendingInput(q,ticket,inputEpoch)
        // Coalesce queued hover updates, never clicks or key events.
        if kind=="move"{motionSerial &+= 1}
        let serial=motionSerial
        let previous=input,g=ticket,window=stamp,epoch=inputEpoch
        input=Task{
            await previous?.value
            if pendingInput===batch{pendingInput=nil}
            let q=batch.row
            if editing && !ready{
                for _ in 0..<24 where !ready && stamp==window && inputEpoch==epoch && !Task.isCancelled{
                    try? await Task.sleep(nanoseconds:50_000_000)
                }
            }
            guard inputEpoch==epoch,ticket==g,stamp==window,!Task.isCancelled else{return}
            guard ready else{
                if editing{clearInput();toast("连接未恢复，请重新点选输入框")}
                return
            }
            if kind=="move",serial != motionSerial{return}
            if let f=q["focus"] as? String,f != focus{return}
            do{
                let r=try await client.post(q)
                guard inputEpoch==epoch,ticket==g,stamp==window else{return}
                if ["keyboard","tap","double","context"].contains(kind) || (kind=="selectText" && r["focus"] != nil){
                    editorAnchor=CGPoint(x:r["anchorX"] as? Double ?? 0.5,y:r["anchorY"] as? Double ?? 0.8)
                    focus=r["focus"] as? String ?? ""
                }
                if !secureInput && ["context","selectText","selectAll"].contains(kind){editRequest &+= 1}
                if kind=="pasteMac"{
                    if r["expired"] as? Bool==true{macCopy=nil;toast("Mac 剪贴板已改变，请重新复制")}
                    else{macCopy=nil;toast("已发送 Mac 粘贴操作")}
                }
                if kind=="paste"{toast("已发送粘贴操作")}
                if let s=r["clipboard"] as? String{macCopy=nil;UIPasteboard.general.string=s;toast("已复制到 iPhone")}
            }catch{if inputEpoch==epoch,ticket==g{
                let message=error.localizedDescription
                if ["已切换应用","输入位置已改变","焦点已改变","请等待目标窗口回到前台","窗口位置已变"].contains(where:message.contains){
                    if q["focus"] != nil{clearInput()}
                    let now=ProcessInfo.processInfo.systemUptime
                    if now-lastFocusHint>5{
                        lastFocusHint=now
                        toast(editing ? "输入已暂停，请重新点选输入框":"窗口已变化，请再点一次")
                    }
                    return
                }
                if editing{clearInput()}
                if ["copy","selectText","context"].contains(kind){toast(error.localizedDescription)}else{report(error)}
            }}
        }
        if kind=="scroll" || (kind=="type" && !secureInput){pendingInput=batch}
    }
}
