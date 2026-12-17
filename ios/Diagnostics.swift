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
            if !d.connected && !d.busy{
                d.connect(pair,route:.lan)
                for _ in 0..<130 where d.busy{try? await Task.sleep(nanoseconds:100_000_000)}
            }
            if let fixture=d.apps.first(where:{$0.id=="test.palm.text" && $0.running}){
                d.open(fixture)
                for _ in 0..<140 where !d.ready{try? await Task.sleep(nanoseconds:100_000_000)}
                log("video=\(d.ready) attached=\(d.canvas.window != nil) size=\(Int(d.viewport.width))x\(Int(d.viewport.height))")
                if d.ready{d.floating.start()}
                try? await Task.sleep(nanoseconds:6_000_000_000)
                log("pip=\(d.pipStarted) error=\(d.error.prefix(100))")
                d.floating.stop();d.home()
            }else{log("fixture unavailable")}
        }
        log("activities=\(WindowLive.activities.count) active=\(WindowLive.activities.contains{$0.activityState == .active})")
        if let sample{await sample.end(nil,dismissalPolicy:.immediate)}
        log("done")
    }
}
