import WidgetKit
import SwiftUI
import ActivityKit

@main struct PalmIsland:Widget{
    var body:some WidgetConfiguration{
        ActivityConfiguration(for:WindowAttributes.self){c in
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Image(systemName:"macwindow").foregroundStyle(.mint)
                    Text(c.attributes.name).bold()
                    Spacer()
                    Text(c.state.state).font(.caption.bold()).foregroundStyle(c.state.pending ? .orange:.mint)
                }
                Text(c.state.preview).lineLimit(3).font(.subheadline)
                Text(c.state.pending ? "轻点打开掌桌处理":"掌桌 · 正在关注").font(.caption).foregroundStyle(.secondary)
            }.padding().activityBackgroundTint(Color(red:0.04,green:0.12,blue:0.16)).foregroundColor(.white)
            .widgetURL(URL(string:"palmdesk://watch"))
        }dynamicIsland:{c in
            DynamicIsland{
                DynamicIslandExpandedRegion(.leading){Label(c.attributes.name,systemImage:"macwindow").lineLimit(1).foregroundStyle(.mint)}
                DynamicIslandExpandedRegion(.trailing){Text(c.state.state).font(.caption.bold()).foregroundStyle(c.state.pending ? .orange:.mint)}
                DynamicIslandExpandedRegion(.bottom){
                    VStack(alignment:.leading,spacing:5){
                        Text(c.state.preview).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                        Text(c.state.pending ? "轻点处理":"返回窗口").font(.caption).foregroundStyle(.mint)
                    }.padding(.horizontal,6)
                }
            }compactLeading:{
                HStack(spacing:3){Image(systemName:"macwindow");Text(String(c.attributes.name.prefix(4))).font(.caption2)}.foregroundStyle(.mint)
            }compactTrailing:{
                if c.state.pending{Image(systemName:"bell.badge.fill").foregroundStyle(.orange)}
                else{Text(String(c.state.state.prefix(3))).font(.caption2).foregroundStyle(.mint)}
            }minimal:{Image(systemName:c.state.pending ? "bell.fill":"macwindow").foregroundStyle(.mint)}
            .widgetURL(URL(string:"palmdesk://watch")).keylineTint(.mint)
        }
    }
}
