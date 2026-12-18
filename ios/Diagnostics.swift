import UIKit
import ActivityKit

// Developer launch only. Never select a user's app, copy text, or send input.
enum DeviceCheck {
    static let enabled=CommandLine.arguments.contains("PalmDeskCheck")
    @MainActor static var started=false
    static func log(_ line:String){
        guard enabled else{return}
        print("PDTEST "+line);fflush(stdout)
    }
    @MainActor static func run(_ d:Desk) async {
        guard enabled,!started else{return}
        started=true
        try? await Task.sleep(nanoseconds:800_000_000)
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
        if let pair=d.saved{
            d.connect(pair,route:.usb)
            for _ in 0..<150 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
            log("usb=\(d.connected) state=\(d.status)")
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
