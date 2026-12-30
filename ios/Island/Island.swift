import WidgetKit
import SwiftUI
import ActivityKit

private typealias Context = ActivityViewContext<WindowAttributes>

private extension ActivityViewContext where Attributes == WindowAttributes {
    var destination:URL{URL(string:"palmdesk://watch/"+(attributes.session ?? ""))!}
    var status:String{isStale ? "待更新":state.state}
    var symbol:String{
        if isStale{return "clock"}
        switch state.state{
        case "已完成":return "checkmark.circle.fill"
        case "已阅":return "checkmark.circle"
        case "需要回答":return "questionmark.circle.fill"
        case "进行中":return "waveform"
        case "应用已退出":return "pause.circle"
        default:return state.pending ? "exclamationmark.circle.fill":"macwindow"
        }
    }
    var tint:Color{isStale ? .secondary:state.pending && state.state != "已完成" ? .orange:.mint}
    var shortStatus:String{
        switch status{
        case "需要回答":return "回答"
        case "已完成":return "完成"
        case "应用已退出":return "已退出"
        case "等待授权或确认","等待确认","需要确认":return "确认"
        case "需要授权":return "授权"
        default:return String(status.prefix(3))
        }
    }
}

private struct WatchDetails:View{
    let context:Context
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            Text(context.isStale ? "状态可能已变化，打开掌桌查看":context.state.preview)
                .lineLimit(2).font(.subheadline).privacySensitive()
                .frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:10){
                if context.attributes.appID != "@popup",context.attributes.window>0{
                    Text("窗口 #"+String(context.attributes.window)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:0)
                if !context.isStale,context.state.pending,context.attributes.appID != "@popup",
                   let key=context.attributes.session,
                   let url=URL(string:"palmdesk://read/"+key+"/"+context.state.fingerprint){
                    Link(destination:url){
                        Label("已阅",systemImage:"checkmark")
                            .padding(.horizontal,10).padding(.vertical,8).background(.white.opacity(0.14),in:Capsule())
                    }
                }
                Link(destination:context.destination){
                    Label(context.attributes.appID=="@popup" ? "查看提示":"打开窗口",systemImage:"arrow.up.forward")
                        .padding(.horizontal,10).padding(.vertical,8)
                        .background(.mint,in:Capsule()).foregroundColor(.black)
                }
            }.font(.caption.bold()).lineLimit(1)
        }
    }
}
@main struct PalmIsland:Widget{
    var body:some WidgetConfiguration{
        ActivityConfiguration(for:WindowAttributes.self){c in
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Image(systemName:c.symbol).foregroundStyle(c.tint)
                    Text(c.attributes.name).lineLimit(1).bold()
                    Spacer()
                    Text(c.status).font(.caption.bold()).lineLimit(1).foregroundStyle(c.tint)
                }
                WatchDetails(context:c)
            }.padding(14).activityBackgroundTint(Color(red:0.04,green:0.12,blue:0.16)).foregroundColor(.white)
            .widgetURL(c.destination)
        }dynamicIsland:{c in
            DynamicIsland{
                DynamicIslandExpandedRegion(.leading){
                    Label(c.attributes.name,systemImage:c.symbol).lineLimit(1).foregroundStyle(c.tint)
                }
                DynamicIslandExpandedRegion(.trailing){
                    Text(c.status).font(.caption.bold()).lineLimit(1).foregroundStyle(c.tint)
                }
                DynamicIslandExpandedRegion(.bottom){WatchDetails(context:c).padding(.horizontal,6)}
            }compactLeading:{
                Text(String(c.attributes.name.prefix(4))).font(.caption.bold()).lineLimit(1)
                    .minimumScaleFactor(0.7).foregroundStyle(.mint)
            }compactTrailing:{
                HStack(spacing:3){
                    Image(systemName:c.symbol)
                    Text(c.shortStatus).lineLimit(1).minimumScaleFactor(0.75)
                }.font(.caption2.bold()).foregroundStyle(c.tint)
            }minimal:{
                Image(systemName:c.symbol).foregroundStyle(c.tint).accessibilityLabel(c.attributes.name+" "+c.status)
            }
            .widgetURL(c.destination).keylineTint(c.tint)
        }
    }
}
