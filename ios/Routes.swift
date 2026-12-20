import SwiftUI

enum Route:String,CaseIterable,Identifiable {
    case smart="智能连接",lan="局域网",usb="USB 有线",peer="P2P 直连",relay="异地中继",automatic="异地自动"
    var id:String{rawValue}
    var remote:Bool{self != .smart && self != .lan && self != .usb}
    var detail:String{
        switch self{
        case .smart:return "优先 USB，其次局域网，再尝试 P2P 和中继"
        case .lan:return "优先使用已保存的地址，换网后自动查找配对的 Mac"
        case .usb:return "用数据线连接并信任 Mac，拔线后不切换网络"
        case .peer:return "经中继协商 WebRTC，直连失败时停止"
        case .relay:return "通过已配置的异地中继连接"
        case .automatic:return "优先 P2P，无法直连时自动切到中继"
        }
    }
    static var saved:Route{
        Route(rawValue:UserDefaults.standard.string(forKey:"route") ?? "") ??
          (UserDefaults.standard.bool(forKey:"useWAN") ? .automatic:.lan)
    }
}
extension Desk{
    func changeRoute(_ route:Route){
        guard let p=saved,!busy,atHome else{return}
        if connected{disconnect(switching:true)}
        connect(p,route:route)
    }
}
struct Routes:View{
    @ObservedObject var desk:Desk
    @Environment(\.dismiss) var dismiss
    var body:some View{
        NavigationStack{
            List{
                Section(desk.connected ? "当前线路 · "+desk.status:"选择连接方式"){
                    ForEach(Route.allCases){r in
                        Button{
                            dismiss();desk.changeRoute(r)
                        }label:{
                            HStack{
                                VStack(alignment:.leading,spacing:5){
                                    Text(r.rawValue).font(.headline)
                                    Text(r.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                if r==Route.saved{Spacer();Image(systemName:"checkmark")}
                            }
                        }.disabled(desk.busy || (r.remote && desk.saved?.remote==nil))
                    }
                }
                Section{Text("首次使用请在同一局域网扫码配对。异地线路需要 Mac 端启动异地服务。").font(.footnote)}
            }.navigationTitle("连接方式").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}
