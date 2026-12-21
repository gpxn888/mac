import UIKit
import ActivityKit
import SwiftUI

struct WatchPanel:View {
    @ObservedObject var desk:Desk
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    private func slot(_ w:WatchedWindow)->some View{
        VStack(alignment:.leading,spacing:9){
            Button{
                dismiss()
                desk.handleWatchLink(URL(string:"palmdesk://watch/"+w.id)!)
            }label:{
                HStack{
                    Label(w.name,systemImage:"macwindow").font(.headline)
                    Spacer()
                    Image(systemName:"arrow.up.forward")
                }
            }
            Text("进程 \(w.pid) · 窗口 \(w.window)").font(.caption).foregroundStyle(.secondary)
            Label(desk.signals[w.id]?.status ?? "等待窗口状态",systemImage:"waveform.path.ecg")
                .foregroundStyle(desk.signals[w.id]?.pending==true ? Color.orange:Color.secondary)
            HStack{
                if desk.activity(w) != nil{
                    Label(desk.liveRoutes.contains(w.id) ? "灵动岛 · 已登记后台推送":"灵动岛 · 本地更新",systemImage:"iphone.gen3")
                }else{
                    VStack(alignment:.leading){
                        Button("开启灵动岛"){desk.requestLive(w)}
                        if let reason=desk.islands[w.id],reason != "实时活动已开启"{
                            Text(reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button("取消关注",role:.destructive){Task{await desk.endWatch(w.id)}}
            }.font(.subheadline)
        }.buttonStyle(.borderless).padding(.vertical,4)
    }
    private var choices:[Row]{
        var list=desk.windowOptions
        if let current=desk.currentTarget,
           !list.contains(where:{$0["pid"] as? Int==current["pid"] as? Int && $0["window"] as? Int==current["window"] as? Int}){
            list.insert(current,at:0)
        }
        return list.filter{row in !desk.watches.contains(where:{$0.matches(row)})}
    }
    var body:some View{
        NavigationStack{
            List{
                Section("正在关注 · \(desk.watches.count)"){
                    ForEach(desk.watches){w in slot(w)}
                    if desk.watches.isEmpty{Text("在应用窗口点「关注」，即可接收任务进度和确认提醒。")}
                }
                if let app=desk.active,!desk.desktop,!desk.parked,!choices.isEmpty{
                    Section("添加 "+app.name+" 窗口"){
                        ForEach(Array(choices.enumerated()),id:\.offset){pair in
                            let option=pair.element
                            Button{desk.startWatch(option)}label:{
                                Label((option["name"] as? String ?? app.name)+" #"+String(option["window"] as? Int ?? 0),systemImage:"plus.circle")
                            }.disabled(!desk.ready)
                        }
                    }
                }
                if !desk.watches.isEmpty{
                    Section("后台提醒"){
                        Label(desk.watchInfo.isEmpty ? "正在登记提醒":desk.watchInfo,systemImage:"bell")
                        if !ActivityAuthorizationInfo().areActivitiesEnabled{
                            Button("打开系统设置"){if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)}}
                        }
                        Text("确认、授权和任务完成分别提醒。点提醒回到原窗口，由你决定是否批准。本地更新需要掌桌保持运行和连接。锁屏后持续更新需配置 Apple 实时活动推送。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .task{await desk.inspectWindows()}
            .navigationTitle("窗口关注与灵动岛").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }.presentationDetents([.medium,.large])
    }
}
