import SwiftUI

@MainActor struct WebAlerts:View {
    @ObservedObject var d:Desk
    @Environment(\.dismiss) var dismiss
    @State private var status="正在检查连接…"
    @State private var key=""
    @State private var pending=false
    @State private var preview=false
    @State private var enabled=false
    @State private var bound=false
    @State private var popups=false
    let site=URL(string:"https://gpxn888.github.io/mac/")!
    func call(_ action:String,_ data:String="")async{
        guard let client=d.link,let grant=d.saved?.grant,!pending else{return}
        pending=true
        defer{pending=false}
        do{
            let r=try await client.post(["cmd":"webAlert","grant":grant,"action":action,"data":data,"preview":preview,"enabled":!enabled,"popups":!popups])
            enabled=r["enabled"] as? Bool==true
            popups=r["popups"] as? Bool==true
            key=r["key"] as? String ?? ""
            bound=r["bound"] as? Bool==true
            if bound{preview=r["preview"] as? Bool==true}
            status=r["message"] as? String ?? (bound ? "已绑定":"尚未绑定")
            if action=="bind" || action=="remove" || action=="enabled"{await d.registerWatch()}
        }catch{status=error.localizedDescription}
    }
    var body:some View{
        NavigationStack{
            Form{
                Section("通知状态"){
                    Text(status).foregroundStyle(.secondary)
                    if bound{
                        Toggle("网页提醒",isOn:Binding(get:{enabled},set:{_ in Task{await call("enabled")}}))
                        if enabled{
                        Toggle("Mac 应用和系统弹窗",isOn:Binding(get:{popups},set:{_ in Task{await call("popups")}}))
                        Text("开启后，即使没有关注窗口，Mac 也会在掌桌退到后台时发送弹窗提醒。取消关注不会关闭这项提醒。").font(.footnote)
                        Button("发送测试通知"){Task{await call("test")}}
                        }
                        Button("解除绑定",role:.destructive){Task{await call("remove")}}
                    }
                }
                Section("1 · 添加到主屏幕"){
                    SwiftUI.Link("在 Safari 打开「掌桌提醒」",destination:site)
                    Text("点分享 → 添加到主屏幕。只需添加一次。").font(.footnote)
                }
                Section("2 · 允许通知"){
                    Button("复制 Mac 绑定码"){
                        UIPasteboard.general.string=key
                        status="已复制，请从主屏幕打开「掌桌提醒」"
                    }.disabled(key.isEmpty)
                    Text("从主屏幕打开「掌桌提醒」，粘贴绑定码，允许通知，复制回执后返回这里。").font(.footnote)
                }
                Section("3 · 绑定此 iPhone"){
                    Toggle("在锁屏显示原文摘录",isOn:$preview)
                    Button("绑定并启用网页提醒，发送测试通知"){
                        let text=UIPasteboard.general.string ?? ""
                        guard text.hasPrefix("PalmAlert1:"),text.utf8.count<4096 else{status="请先在「掌桌提醒」复制回执";return}
                        Task{await call("bind",String(text.dropFirst("PalmAlert1:".count)))}
                    }
                    Text("网页提醒可选，关闭后保留绑定。窗口右上角的关注用于跟踪任务进度。默认只发送状态。网页提醒不会更新灵动岛。").font(.footnote)
                }
            }.disabled(pending).navigationTitle("后台提醒").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }.task{await call("status")}
    }
}
