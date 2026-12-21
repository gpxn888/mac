import WidgetKit
import SwiftUI
import ActivityKit

func windowURL(_ context:ActivityViewContext<WindowAttributes>)->URL{
    URL(string:"palmdesk://watch/"+(context.attributes.session ?? ""))!
}
struct WatchActions:View{
    let context:ActivityViewContext<WindowAttributes>
    var body:some View{
        HStack(spacing:12){
            if context.isStale{Label("等待更新",systemImage:"clock").foregroundStyle(.secondary)}
            Spacer()
            if context.state.pending,let key=context.attributes.session,
               let url=URL(string:"palmdesk://read/"+key+"/"+context.state.fingerprint){
                Link(destination:url){
                    Label("已阅",systemImage:"checkmark")
                        .padding(.horizontal,12).padding(.vertical,7).background(.white.opacity(0.14),in:Capsule())
                }
            }
            Link(destination:windowURL(context)){
                Label("打开窗口",systemImage:"macwindow").padding(.horizontal,12).padding(.vertical,7)
                    .background(.mint,in:Capsule()).foregroundColor(.black)
            }
        }.font(.caption.bold())
    }
}
@main struct PalmIsland:Widget{
    var body:some WidgetConfiguration{
        ActivityConfiguration(for:WindowAttributes.self){c in
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Image(systemName:"macwindow").foregroundStyle(.mint)
                    Text(c.attributes.name).lineLimit(1).bold()
                    Spacer()
                    Text(c.state.state).font(.caption.bold()).foregroundStyle(c.state.pending ? .orange:.mint)
                }
                Text(c.state.preview).lineLimit(2).font(.subheadline).privacySensitive()
                WatchActions(context:c)
            }.padding().activityBackgroundTint(Color(red:0.04,green:0.12,blue:0.16)).foregroundColor(.white)
            .widgetURL(windowURL(c))
        }dynamicIsland:{c in
            DynamicIsland{
                DynamicIslandExpandedRegion(.leading){Label(c.attributes.name,systemImage:"macwindow").lineLimit(1).foregroundStyle(.mint)}
                DynamicIslandExpandedRegion(.trailing){Text(c.state.state).font(.caption.bold()).foregroundStyle(c.state.pending ? .orange:.mint)}
                DynamicIslandExpandedRegion(.bottom){
                    VStack(alignment:.leading,spacing:7){
                        Text(c.state.preview).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading).privacySensitive()
                        WatchActions(context:c)
                    }.padding(.horizontal,6)
                }
            }compactLeading:{
                HStack(spacing:3){Image(systemName:"macwindow");Text(String(c.attributes.name.prefix(4))).font(.caption2)}.foregroundStyle(.mint)
            }compactTrailing:{
                if c.state.pending{
                    let done=c.state.state=="已完成"
                    let question=c.state.state=="需要回答"
                    Label(done ? "完成":question ? "回答":"确认",systemImage:done ? "checkmark.circle.fill":question ? "questionmark.circle.fill":"exclamationmark.circle.fill")
                        .font(.caption2.bold()).foregroundStyle(done ? Color.mint:Color.orange)
                }
                else{Text(c.isStale ? "待更新":String(c.state.state.prefix(3))).font(.caption2).foregroundStyle(.mint)}
            }minimal:{Image(systemName:c.state.pending ? (c.state.state=="已完成" ? "checkmark.circle.fill":c.state.state=="需要回答" ? "questionmark.circle.fill":"exclamationmark.circle.fill"):"macwindow").foregroundStyle(c.state.pending ? .orange:.mint)}
            .widgetURL(windowURL(c)).keylineTint(.mint)
        }
    }
}
