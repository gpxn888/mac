import UIKit
import ActivityKit
import AVFoundation
import VideoToolbox

// Developer launch only. Never select a user's app, copy text, or send input.
enum DeviceCheck {
    static let enabled=CommandLine.arguments.contains("PalmDeskCheck")
    @MainActor static var started=false
    static func log(_ line:String){
        guard enabled else{return}
        print("PDTEST "+line);fflush(stdout)
    }
    @MainActor private static func review(_ d:Desk)async{
        defer{log("done")}
        // This separate model has no transport, persisted list or Mac input.
        let trial=Desk()
        trial.active=AppItem(["id":"test.palm.review","name":"掌桌自检"])
        trial.currentTarget=["id":"test.palm.review","pid":123,"window":7]
        trial.ready=true
        for _ in 0..<50{trial.startWatch()}
        guard let w=trial.watches.first else{log("no follow");return}
        let count=WindowLive.activities.filter{$0.attributes.session==w.id}.count
        log("repeat=50 follows=\(trial.watches.count) activities=\(count)")
        var row=w.target
        row["state"]="question";row["promptID"]="first";row["preview"]="掌桌提醒测试"
        await trial.refreshWatch(["states":[row]])
        let pending=trial.alerts==[w.id]
        trial.acknowledge(w.id)
        try? await Task.sleep(nanoseconds:350_000_000)
        await trial.refreshWatch(["states":[row]])
        let read=trial.alerts.isEmpty && trial.signals[w.id]?.read==true
        row["promptID"]="second"
        await trial.refreshWatch(["states":[row]])
        log("alert=\(pending) read=\(read) next=\(trial.alerts==[w.id])")
        await trial.stopLive(w)
        let off=trial.activity(w)==nil && trial.watches.count==1
        trial.requestLive(w,manual:true)
        try? await Task.sleep(nanoseconds:250_000_000)
        let on=trial.activity(w) != nil
        await trial.endWatch()
        log("islandOff=\(off) on=\(on) cleared=\(trial.watches.isEmpty && trial.alerts.isEmpty && trial.activity(w)==nil && trial.activityJobs.isEmpty && trial.tokenJobs.isEmpty)")
        guard let pair=d.saved else{log("missing pair");return}
        d.connect(pair,route:.usb)
        for _ in 0..<160 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
        guard d.connected else{log("no USB");return}
        func waitForVideo()async{
            for _ in 0..<130 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
        }
        if let fixture=d.apps.first(where:{$0.id=="test.palm.text" && $0.running}){
            d.open(fixture);await waitForVideo()
        }
        let target=d.currentTarget.flatMap(RunningSlot.init)
        d.showDesktop();await waitForVideo()
        guard d.desktop,d.ready,let pad=d.canvas.superview as? Pad else{log("no desktop");d.leaveWindow();return}
        let saved=d.trackpad
        d.trackpad=true
        pad.scale(at:pad.location(pad.motion.position),to:4)
        pad.layoutIfNeeded()
        var visible=true
        for direction:CGFloat in [-1,1,-1]{
            pad.movePointer(CGPoint(x:direction*9000,y:direction*9000))
            let tip=pad.location(pad.motion.position)
            visible = visible && pad.bounds.insetBy(dx:-1,dy:-1).contains(tip) && !pad.pointer.isHidden
        }
        let relative=pad.usingPad
        d.trackpad=false
        pad.panCanvas(CGPoint(x:9000,y:9000))
        let direct = !pad.usingPad && pad.pointer.isHidden
        pad.scale(at:.zero,to:1);pad.layoutIfNeeded()
        log("desktop=\(d.dimensions) zoomPad=\(relative) edges=\(visible) direct=\(direct) reset=\(pad.shift == .zero)")
        d.trackpad=saved
        if let target{
            d.returnFromDesktop();await waitForVideo()
            log("windowBack=\(d.ready && d.currentTarget.flatMap(RunningSlot.init)==target)")
        }
        d.leaveWindow();await d.navigation?.value
    }
    @MainActor static func run(_ d:Desk) async {
        guard enabled,!started else{return}
        started=true
        try? await Task.sleep(nanoseconds:800_000_000)
        if CommandLine.arguments.contains("PalmDeskReview"){await review(d);return}
        if CommandLine.arguments.contains("PalmDeskSharpness"){
            defer{log("done")}
            guard let pair=d.saved else{log("missing pair");return}
            d.connect(pair,route:.usb)
            for _ in 0..<160 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
            guard let fixture=d.apps.first(where:{$0.id=="test.palm.text" && $0.running}),
                  let client=d.link else{log("fixture unavailable");return}
            // Compare edge contrast on the disposable static fixture. No pixels leave the device.
            func contrast()->Int{
                guard #available(iOS 17.4,*),d.active?.id==fixture.id,
                      let pixel=d.layer.sampleBufferRenderer.displayedPixelBuffer() else{return -1}
                var image:CGImage?
                guard VTCreateCGImageFromCVPixelBuffer(pixel,options:nil,imageOut:&image)==noErr,
                      let image else{return -1}
                let width=image.width,height=image.height
                guard width>1,height>0,width<=4096,height<=4096,
                      let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
                          bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
                      else{return -1}
                context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
                guard let data=context.makeImage()?.dataProvider?.data,
                      CFDataGetLength(data)>=width*height,let base=CFDataGetBytePtr(data) else{return -1}
                defer{withExtendedLifetime(data){}}
                var total=0,squares=0
                for y in 0..<height{
                    let row=base.advanced(by:y*width)
                    for x in 1..<width{
                        let delta=abs(Int(row[x])-Int(row[x-1]))
                        if delta>4{total+=delta;squares+=delta*delta}
                    }
                }
                return squares/max(1,total)
            }
            for i in 1...3{
                d.open(fixture)
                for _ in 0..<140 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                let initial=client.stream
                try? await Task.sleep(nanoseconds:160_000_000)
                let before=contrast()
                try? await Task.sleep(nanoseconds:2_340_000_000)
                let settled=client.stream
                try? await Task.sleep(nanoseconds:1_500_000_000)
                log("open=\(i) contrast=\(before)->\(contrast()) virtual=\(d.wasVirtual) ready=\(d.ready) renewed=\(initial != nil && initial !== settled) stable=\(settled != nil && settled===client.stream) pixels=\(d.dimensions)")
                d.leaveWindow();await d.navigation?.value
            }
            return
        }
        let ext=Bundle.main.builtInPlugInsURL?.appendingPathComponent("PalmIsland.appex")
        log("extension=\(ext.map{FileManager.default.fileExists(atPath:$0.path)} ?? false) enabled=\(ActivityAuthorizationInfo().areActivitiesEnabled)")
        var sample:WindowLive?
        if WindowLive.activities.isEmpty{
            do{
                let attrs=WindowAttributes(name:"掌桌测试",appID:"test.palm.text",window:0)
                let content=WindowAttributes.ContentState(state:"测试中",preview:"画中画与实时活动自检",pending:false)
                sample=try WindowLive.request(attributes:attrs,content:ActivityContent(state:content,staleDate:nil),pushType:nil)
            }catch{log("activityError=\(String(describing:error).prefix(110))")}
        }
        if CommandLine.arguments.contains("PalmDeskIsland"){
            defer{log("done")}
            guard let sample else{log("no sample");return}
            for label in ["进行中","需要回答","已完成"]{
                let state=WindowAttributes.ContentState(state:label,preview:"掌桌实时活动自检",pending:label != "进行中")
                await sample.update(ActivityContent(state:state,staleDate:nil))
                try? await Task.sleep(nanoseconds:3_000_000_000)
                log("island "+label+" active=\(sample.activityState == .active) updated=\(sample.content.state == state)")
            }
            await sample.end(nil,dismissalPolicy:.immediate)
            return
        }
        if let pair=d.saved{
            if CommandLine.arguments.contains("PalmDeskRoutes"){
                defer{log("done")}
                for route in [Route.smart,.lan,.usb,.relay,.peer,.automatic,.usb]{
                    d.changeRoute(route)
                    for _ in 0..<450 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
                    guard !d.busy else{log("route timeout");return}
                    guard let link=d.link,d.connected else{log("failed "+route.rawValue);continue}
                    var count=0
                    for _ in 0..<4{
                        if let r=try? await link.post(["cmd":"probe"]),r["ok"] as? Bool==true{count+=1}
                        try? await Task.sleep(nanoseconds:300_000_000)
                    }
                    log(route.rawValue+" via "+link.profile+" probes="+String(count))
                }
                return
            }
            if CommandLine.arguments.contains("PalmDeskMulti"){
                defer{log("done")}
                d.connect(pair,route:.lan)
                for _ in 0..<160 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
                guard let client=d.link,d.connected else{log("lan=false");return}
                let tiles=d.tiles.filter{$0.id=="com.openai.codex"}
                log("catalog=\(tiles.count) unique=\(Set(tiles.map{$0.tileKey}).count) cached=\(d.icons.count)")
                if CommandLine.arguments.contains("PalmDeskWarm"),let fixture=d.apps.first(where:{$0.id=="test.palm.text" && $0.running}),!d.pipEnabled{
                    func ms(_ start:TimeInterval)->Int{Int((ProcessInfo.processInfo.systemUptime-start)*1000)}
                    func timedOpen(_ name:String,_ action:()->Void)async{
                        let start=ProcessInfo.processInfo.systemUptime
                        action()
                        let immediate=ms(start),preview=d.preview != nil,gated = !d.ready
                        for _ in 0..<1000 where !d.ready{try? await Task.sleep(nanoseconds:10_000_000)}
                        log("\(name) uiMs=\(immediate) preview=\(preview) gated=\(gated) liveMs=\(ms(start)) ready=\(d.ready) fit=\(d.wasVirtual)")
                        try? await Task.sleep(nanoseconds:220_000_000)
                    }
                    await timedOpen("first"){d.open(fixture)}
                    let stream=client.stream
                    d.home()
                    try? await Task.sleep(nanoseconds:900_000_000)
                    await timedOpen("home"){d.open(fixture)}
                    log("warm=\(d.ready && !d.parked && stream != nil && client.stream===stream)")
                    await timedOpen("desktop"){d.showDesktop()}
                    if d.ready,d.desktop,let pad=d.canvas.superview as? Pad{
                        let originalMode=d.trackpad
                        d.trackpad=false
                        pad.scale(at:CGPoint(x:pad.bounds.midX,y:pad.bounds.midY),to:5)
                        pad.layoutIfNeeded()
                        pad.panCanvas(CGPoint(x:-9000,y:-9000))
                        let start=pad.shift
                        pad.panCanvas(CGPoint(x:9000,y:9000))
                        log("desktopPan=\(start.x<0 && start.y<0 && pad.shift.x>0 && pad.shift.y>0 && !pad.usingPad)")
                        d.trackpad=originalMode
                    }
                    await timedOpen("back"){d.returnFromDesktop()}
                    d.suspendSession()
                    d.blankVideo()
                    await timedOpen("resume"){d.resumeSession()}
                    d.suspendSession(locked:true)
                    d.resumeSession()
                    log("lockCleared=\(d.preview==nil && !d.ready)")
                    d.leaveWindow();await d.navigation?.value
                }
                var targets=[Row]()
                for bundle in ["com.openai.codex","com.deepseek.dsh","io.github.lee-xeo.claude-cage"]{
                    let r=try? await client.post(["cmd":"watchWindows","id":bundle])
                    if let rows=r?["windows"] as? [Row]{targets.append(contentsOf:rows)}
                }
                log("lan=true targets=\(targets.count)")
                let slots=targets.compactMap{WatchedWindow($0,name:"Test")}
                guard !slots.isEmpty else{return}
                d.watches=slots
                for _ in 0..<140 where d.signals.count<slots.count{try? await Task.sleep(nanoseconds:100_000_000)}
                log("observed=\(d.signals.count) sameLink=\(client===d.link)")
                d.watches=[];d.signals=[:];d.alerts=[]
                return
            }
            d.connect(pair,route:.usb)
            for _ in 0..<150 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
            log("usb=\(d.connected) state=\(d.status)")
            if CommandLine.arguments.contains("PalmDeskLayout"),d.connected,let client=d.link,
               let scene=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where:{$0.activationState == .foregroundActive}){
                if let sample{await sample.end(nil,dismissalPolicy:.immediate)}
                let saved=Quality.load(client.profile)
                let original=scene.interfaceOrientation
                let event:Row=["id":"test.system","route":UUID().uuidString,"pid":1,"system":true]
                if let popup=MacPopup(event){d.viewPopup(popup)}
                for _ in 0..<110 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                log("noticeHD=\(d.notificationHD && d.desktop && d.ready) preset=\(client.quality.rawValue) encoded=\(d.dimensions)")
                // Measure the video layer only. Never take screenshots or post Mac input.
                for orientation:UIInterfaceOrientationMask in [.landscapeRight,.landscapeLeft,.portrait]{
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations:orientation)){_ in log("rotation declined")}
                    try? await Task.sleep(nanoseconds:1_900_000_000)
                    if let win=d.canvas.window {
                        let f=d.canvas.convert(d.canvas.bounds,to:win),size=win.bounds.size
                        log("screen=\(Int(size.width))x\(Int(size.height)) canvas=\(Int(f.width.rounded()))x\(Int(f.height.rounded())) origin=\(Int(f.minX)),\(Int(f.minY))")
                    }
                }
                d.home();await d.navigation?.value
                log("restored=\(!d.notificationHD && saved==client.quality && saved==Quality.load(client.profile))")
                if original.isLandscape{
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations:original == .landscapeLeft ? .landscapeLeft:.landscapeRight))
                }
                log("done")
                return
            }
            if CommandLine.arguments.contains("PalmDeskPopup"){
                defer{log("done")}
                if let sample{await sample.end(nil,dismissalPolicy:.immediate)}
                for _ in 0..<150{
                    if let popup=d.popups.first(where:{$0.app=="test.palm.watch"}){
                        log("popup=true summary=\(!popup.summary.isEmpty) system=\(popup.system)")
                        d.handleWatchLink(URL(string:"palmdesk://watch/"+popup.id)!)
                        for _ in 0..<100 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                        log("popupLink=\(d.active?.id==popup.app && d.ready) exact=\(d.currentTarget?["pid"] as? Int==popup.pid)")
                        if d.active?.id==popup.app,d.ready{
                            d.suspendSession();d.ticket+=1
                            for _ in 0..<100 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                            log("resume=\(d.ready && !d.needsProbe) focusCleared=\(d.focus.isEmpty)")
                            d.home();await d.navigation?.value
                        }
                        return
                    }
                    try? await Task.sleep(nanoseconds:100_000_000)
                }
                log("popup=false")
                return
            }
            if CommandLine.arguments.contains("PalmDeskStability"),!d.busy{
                for route:Route in [.lan,.usb,.lan,.usb,.lan,.usb]{
                    let start=ProcessInfo.processInfo.systemUptime
                    d.changeRoute(route)
                    for _ in 0..<300 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
                    let elapsed=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                    log("switch=\(route.rawValue) profile=\(d.link?.profile ?? "-") ok=\(d.connected) ms=\(elapsed) error=\(d.error.prefix(95))")
                    if d.busy{break}
                    try? await Task.sleep(nanoseconds:450_000_000)
                }
            }
            if !d.connected && !d.busy{
                d.connect(pair,route:.lan)
                for _ in 0..<130 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
            }
            if let fixture=d.apps.first(where:{$0.id=="test.palm.text" && $0.running}){
                d.open(fixture)
                for _ in 0..<140 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                log("video=\(d.ready) attached=\(d.canvas.window != nil) size=\(Int(d.viewport.width))x\(Int(d.viewport.height))")
                if CommandLine.arguments.contains("PalmDeskStability"),d.ready,let client=d.link{
                    let first=client.stream
                    try? await Task.sleep(nanoseconds:26_000_000_000)
                    log("steady=\(first != nil && first===client.stream && d.ready) size=\(d.dimensions) pulses=\(client.decoder?.pulses ?? 0)")
                    let original=client.quality
                    for preset in [Quality.low,Quality.standard,original]{
                        client.quality=preset;client.stop();d.ready=false
                        for _ in 0..<60 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                        log("quality=\(preset.rawValue) ready=\(d.ready) size=\(d.dimensions)")
                    }
                }
                if CommandLine.arguments.contains("PalmDeskFloating"),d.ready,let client=d.link{
                    defer{log("done")}
                    d.floating.setEnabled(true)
                    for _ in 0..<95 where !d.pipStarted && d.inPiP{try? await Task.sleep(nanoseconds:100_000_000)}
                    log("pip=\(d.pipStarted) error=\(d.error.prefix(70))")
                    let original=client.stream
                    d.home()
                    try? await Task.sleep(nanoseconds:1_600_000_000)
                    log("catalog=\(d.parked) same=\(original != nil && client.stream===original) pip=\(d.pipStarted) ready=\(d.ready)")
                    d.open(fixture)
                    try? await Task.sleep(nanoseconds:1_500_000_000)
                    log("back=\(!d.parked && d.ready) same=\(client.stream===original)")
                    d.showDesktop()
                    for _ in 0..<100 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                    log("desktop=\(d.ready && d.desktop) pip=\(d.pipStarted)")
                    d.returnFromDesktop()
                    for _ in 0..<100 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                    try? await Task.sleep(nanoseconds:1_100_000_000)
                    log("switch=\(d.ready && d.active?.id==fixture.id) pip=\(d.pipStarted) connected=\(d.link===client)")
                    d.home();d.floating.setEnabled(false)
                    await d.navigation?.value
                    log("closed=\(d.active==nil && !d.inPiP && !d.pipEnabled && client.stream==nil)")
                    if let sample{await sample.end(nil,dismissalPolicy:.immediate)}
                    return
                }
                if d.ready{d.floating.start()}
                for _ in 0..<90 where !d.pipStarted && d.inPiP{try? await Task.sleep(nanoseconds:100_000_000)}
                try? await Task.sleep(nanoseconds:4_000_000_000)
                log("pip=\(d.pipStarted) error=\(d.error.prefix(100))")
                let target=d.currentTarget
                d.floating.stop();d.home()
                await d.navigation?.value
                if var dest=target,dest["id"] as? String==fixture.id{
                    let key=UUID().uuidString
                    dest["expiry"]=Date().addingTimeInterval(30)
                    let defaults=UserDefaults.standard
                    var routes=defaults.dictionary(forKey:"watchRoutes") ?? [:]
                    routes[key]=dest;defaults.set(routes,forKey:"watchRoutes")
                    d.handleWatchLink(URL(string:"palmdesk://watch/"+key)!)
                    routes.removeValue(forKey:key);defaults.set(routes,forKey:"watchRoutes")
                    for _ in 0..<100 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                    let match=d.currentTarget?["window"] as? Int==dest["window"] as? Int && d.currentTarget?["pid"] as? Int==dest["pid"] as? Int
                    log("watchLink=\(match && d.ready) app=\(d.active?.id==fixture.id)")
                    d.home();await d.navigation?.value
                }
            }else{log("fixture unavailable")}
        }
        log("activities=\(WindowLive.activities.count) active=\(WindowLive.activities.contains{$0.activityState == .active})")
        if let sample{await sample.end(nil,dismissalPolicy:.immediate)}
        log("done")
    }
}
