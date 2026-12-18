import UIKit
import ActivityKit
import SwiftUI

extension Desk {
    var watchedName:String{UserDefaults.standard.string(forKey:"watchName") ?? "Mac"}
    var watchingCurrent:Bool{
        guard let target=followed,let current=currentTarget else{return false}
        return target["id"] as? String==current["id"] as? String &&
            target["window"] as? Int==current["window"] as? Int &&
            target["pid"] as? Int==current["pid"] as? Int
    }
    var watchedActivity:WindowLive?{
        guard let target=followed else{return nil}
        let key=UserDefaults.standard.string(forKey:"watchRoute")
        return WindowLive.activities.first{
            $0.attributes.session==key && $0.attributes.window==target["window"] as? Int &&
            $0.attributes.appID==target["id"] as? String &&
            ($0.activityState == .active || $0.activityState == .stale)
        }
    }
    func resumeIsland(){
        guard let target=followed,watchedActivity==nil else{return}
        guard let expiry=UserDefaults.standard.object(forKey:"watchExpires") as? Date,expiry>Date() else{
            liveInfo="关注已到期，请重新关注窗口";return
        }
        activityToken="";tokenTask?.cancel()
        requestLive(target,watchedName)
        Task{await registerWatch()}
    }
}

struct WatchPanel:View {
    @ObservedObject var desk:Desk
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    var body:some View{
        NavigationStack{
            List{
                if desk.followed != nil{
                    Section("正在关注"){
                        Button{
                            dismiss()
                            desk.handleWatchLink(URL(string:"palmdesk://watch")!)
                        }label:{
                            HStack{
                                Label(desk.watchedName,systemImage:"macwindow")
                                Spacer()
                                Image(systemName:"arrow.up.forward")
                            }
                        }
                        if !desk.watchStatus.isEmpty{Label(desk.watchStatus,systemImage:"waveform.path.ecg")}
                        Label(desk.liveInfo.isEmpty ? "正在检查实时活动":desk.liveInfo,systemImage:"iphone.gen3")
                        if !ActivityAuthorizationInfo().areActivitiesEnabled{
                            Button("打开掌桌系统设置"){if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)}}
                        }else if desk.watchedActivity==nil{
                            Button("重新开启灵动岛"){desk.resumeIsland()}
                        }
                    }
                    Section{
                        Label(desk.watchInfo.isEmpty ? "正在检查提醒":desk.watchInfo,systemImage:"bell")
                        Text(desk.remoteLive ? "可通过 Apple 推送更新实时活动":"灵动岛内容仅在掌桌前台更新，网页通知不会刷新灵动岛。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }header:{Text("后台提醒")}
                }
                Section{
                    if let app=desk.active,!desk.desktop{
                        Button{
                            desk.startWatch()
                        }label:{Label((desk.watchingCurrent ? "重新关注 ":"关注 ")+app.name+" 当前窗口",systemImage:"eye")}
                        .disabled(!desk.ready || desk.currentTarget==nil || desk.changingWatch)
                    }else if desk.followed==nil{
                        Text("打开要关注的 Mac 应用，点底栏「关注」，即可开启实时活动。")
                    }
                    if desk.followed != nil{
                        Button("取消关注",role:.destructive){Task{await desk.endWatch();dismiss()}}
                            .disabled(desk.changingWatch)
                    }
                }footer:{
                    Text("切到其他应用或锁屏后查看实时活动。长按灵动岛可展开提示，点「打开窗口」可回到 Mac 原窗口。")
                }
            }
            .navigationTitle("窗口关注与灵动岛").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }.presentationDetents([.medium,.large])
    }
}
