import SwiftUI

struct MacPopup:Identifiable,Equatable{
    let id:String,app:String,title:String,summary:String
    let pid:Int,window:Int
    let system:Bool,protected:Bool,closable:Bool,important:Bool
    init?(_ value:Row){
        guard let key=value["route"] as? String,UUID(uuidString:key) != nil,
              let bundle=value["id"] as? String,let process=value["pid"] as? Int else{return nil}
        guard bundle != "test.palm.text" else{return nil}
        id=key;app=bundle;pid=process
        important=value["important"] as? Bool==true
        window=value["window"] as? Int ?? 0
        system=value["system"] as? Bool==true
        closable=value["closable"] as? Bool==true
        protected=value["protected"] as? Bool==true
        title=protected ? "Mac 系统授权 · 查看高清桌面":system ? "Mac 系统提示":value["source"] as? String ?? "Mac"
        summary=value["summary"] as? String ?? "查看原窗口"
    }
}

extension Desk{
    func receivePopups(_ response:Row){
        let warning:String
        if response["trusted"] as? Bool==false{
            warning="请在 Mac 为掌桌开启辅助功能权限"
        }else if let code=response["popupError"] as? Int,code != 0{
            warning=[404,410].contains(code) ? "后台提醒已失效，请重新绑定":"后台提醒暂未送达，点此检查"
        }else{warning=""}
        if popupWarning != warning{popupWarning=warning}
        let current=(response["popups"] as? [Row] ?? []).compactMap(MacPopup.init)
        ignoredPopups.formIntersection(current.map(\.id))
        let fresh=current.filter{!ignoredPopups.contains($0.id)}
        if fresh != popups{
            if fresh.first?.id != popups.first?.id,!fresh.isEmpty,!DeviceCheck.enabled{
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
            popups=fresh
        }
        syncPopupActivity()
    }
    func dismissPopup(_ popup:MacPopup){
        ignoredPopups.insert(popup.id)
        popups.removeAll{$0.id==popup.id}
        syncPopupActivity()
    }
    func closePopup(_ popup:MacPopup){
        guard popups.contains(where:{$0.id==popup.id}) else{return}
        dismissPopup(popup)
        guard popup.system,!popup.protected else{return}
        guard popup.closable,let client=link else{toast("已收起手机提示，Mac 未提供关闭按钮");return}
        Task{
            do{
                let r=try await client.post(["cmd":"dismissPopup","route":popup.id])
                guard r["ok"] as? Bool==true else{throw Problem("未确认 Mac 关闭这条通知")}
            }catch{
                guard link===client else{return}
                ignoredPopups.remove(popup.id)
                report(error)
            }
        }
    }
    func viewPopup(_ popup:MacPopup){
        guard !busy else{return}
        dismissPopup(popup)
        if popup.system || popup.window==0{showDesktop(fromNotification:true);return}
        guard let item=apps.first(where:{$0.id==popup.app}) ??
            AppItem(["id":popup.app,"name":popup.title,"running":true]) else{return}
        if active?.id==popup.app,currentTarget?["pid"] as? Int==popup.pid,currentTarget?["window"] as? Int==popup.window{parked=false;setSessionQuality(true);return}
        open(item,focusPID:popup.pid,focusWindow:popup.window,fromNotification:true)
    }
    func resolvePopup(_ route:String){
        guard let client=link else{return}
        let generation=ticket
        Task{
            do{
                let row=try await client.post(["cmd":"popupTarget","route":route])
                guard link===client,ticket==generation else{return}
                guard let popup=MacPopup(row),popup.id==route else{throw Problem("弹窗已关闭或提醒已过期")}
                if DeviceCheck.enabled && popup.app != "test.palm.watch"{return}
                viewPopup(popup)
            }catch{if link===client,ticket==generation{report(error)}}
        }
    }
}

struct PopupBanner:View{
    @ObservedObject var desk:Desk
    let popup:MacPopup
    @GestureState private var drag=CGSize.zero
    var body:some View{
        HStack(spacing:4){
            Button{desk.viewPopup(popup)}label:{
                HStack(spacing:10){
                    Image(systemName:popup.important ? "exclamationmark.triangle.fill":"bell.badge.fill").foregroundStyle(popup.important ? Color.orange:Color.blue)
                    VStack(alignment:.leading,spacing:2){
                        Text(popup.title+(desk.popups.count>1 ? " · 还有 \(desk.popups.count-1) 条":"")).font(.subheadline.bold()).lineLimit(1)
                        Text(popup.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength:2)
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            Button{desk.closePopup(popup)}label:{
                Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary).frame(width:44,height:44)
            }.accessibilityLabel(popup.closable ? "同时关闭 Mac 系统通知":"收起这条提醒")
        }.buttonStyle(.plain).padding(.leading,14).padding(.vertical,8)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:19))
        .shadow(color:.black.opacity(0.12),radius:8,y:3).padding(.horizontal,12).padding(.top,6)
        .offset(x:drag.width,y:min(0,drag.height))
        .simultaneousGesture(DragGesture(minimumDistance:14).updating($drag){value,state,_ in
            state=value.translation
        }.onEnded{value in
            if value.translation.height < -32 || abs(value.translation.width)>72{desk.closePopup(popup)}
        })
    }
}

struct CompletionBanner:View{
    @ObservedObject var desk:Desk
    let window:WatchedWindow
    var body:some View{
        HStack{
            Button{
                desk.alerts.removeAll{$0==window.id}
                desk.handleWatchLink(URL(string:"palmdesk://watch/"+window.id)!)
            }label:{
                let signal=desk.signals[window.id] ?? WatchSignal()
                let done=signal.kind=="done"
                HStack(spacing:12){
                    Image(systemName:done ? "checkmark.circle.fill":signal.kind=="question" ? "questionmark.circle.fill":"exclamationmark.circle.fill")
                        .font(.title2).foregroundStyle(done ? Color.green:Color.orange)
                    VStack(alignment:.leading,spacing:4){
                        Text(window.name+" · "+signal.status).font(.subheadline.bold()).lineLimit(2)
                        Text(signal.kind=="permission" ? "请在电脑端打开掌桌检查权限":done ? "查看结果":"打开原窗口处理").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            Button{desk.acknowledge(window.id)}label:{
                Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary).frame(width:44,height:44)
            }.accessibilityLabel("标为已阅")
        }.buttonStyle(.plain).padding(.leading,16).padding(6)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18)).padding(.horizontal,12)
    }
}
