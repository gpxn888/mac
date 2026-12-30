import UIKit
import ActivityKit
import SwiftUI

struct WatchPanel:View {
    @ObservedObject var desk:Desk
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    @State private var confirming=false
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
            HStack{
                Label(desk.signals[w.id]?.status ?? "等待窗口状态",systemImage:"waveform.path.ecg")
                    .foregroundStyle(desk.signals[w.id]?.unread==true ? Color.orange:Color.secondary)
                Spacer()
                if desk.signals[w.id]?.unread==true{
                    Button("已阅"){desk.acknowledge(w.id)}
                }
            }
            HStack(spacing:3){Text("到期时间");Text(w.expiry,style:.time)}.font(.caption).foregroundStyle(.secondary)
            HStack{
                if let live=desk.activity(w),desk.observedIDs[w.id]==live.id{
                    Menu{Button("关闭灵动岛，保留关注"){Task{await desk.stopLive(w)}}}label:{
                        if live.activityState == .stale{
                            Label("灵动岛 · 等待更新",systemImage:"clock")
                        }else{
                            Label(desk.liveRoutes.contains(w.id) ? "灵动岛 · 后台推送":"灵动岛 · 本地更新",systemImage:"iphone.gen3")
                        }
                        Image(systemName:"chevron.down").font(.caption2)
                    }
                }else{
                    VStack(alignment:.leading){
                        Button("开启灵动岛"){desk.requestLive(w,manual:true)}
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
        if !desk.childWindow,let current=desk.currentTarget,
           !list.contains(where:{$0["pid"] as? Int==current["pid"] as? Int && $0["window"] as? Int==current["window"] as? Int}){
            list.insert(current,at:0)
        }
        return list.filter{row in
            guard let slot=RunningSlot(row),slot.window>0,slot.app==desk.active?.id,
                  !desk.watches.contains(where:{$0.matches(row)}) else{return false}
            return !desk.childWindow || desk.currentTarget.flatMap(RunningSlot.init) != slot
        }
    }
    var body:some View{
        NavigationStack{
            List{
                Section("正在关注 · \(desk.watches.count)"){
                    ForEach(desk.watches){w in slot(w)}
                    if desk.watches.isEmpty{Text("在应用窗口点「关注」，即可接收任务进度和确认提醒。")}
                }
                if let app=desk.active,!desk.desktop,!desk.parked,!choices.isEmpty{
                    let previous=desk.currentFollow
                    Section{
                        ForEach(Array(choices.enumerated()),id:\.offset){pair in
                            let option=pair.element
                            let current=RunningSlot(option)==desk.currentTarget.flatMap(RunningSlot.init)
                            Button{desk.startWatch(option,replacing:previous?.id)}label:{
                                let action=previous==nil ? "关注":"改为关注"
                                Label(action+(current ? "当前窗口":"窗口")+" · #"+String(option["window"] as? Int ?? 0),
                                      systemImage:previous==nil ? "plus.circle":"arrow.triangle.2.circlepath")
                            }.disabled(!desk.ready)
                        }
                    }header:{Text(app.name)}footer:{
                        Text("每个应用关注一个窗口。切换后，原窗口停止提醒。")
                    }
                }
                if !desk.watches.isEmpty{
                    if desk.watches.count>1{
                        Button("取消全部关注",role:.destructive){confirming=true}
                            .confirmationDialog("停止所有窗口的关注和实时活动？",isPresented:$confirming){
                                Button("取消全部关注",role:.destructive){Task{await desk.endWatch()}}
                            }
                    }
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
