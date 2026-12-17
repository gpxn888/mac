import UIKit
import Combine
import AVFoundation

struct AppItem:Identifiable {
    let id:String,name:String,running:Bool,icon:UIImage?
    init?(_ r:Row){
        guard let key=r["id"] as? String,let title=r["name"] as? String else{return nil}
        id=key;name=title;running=r["running"] as? Bool ?? false
        icon=Data(base64Encoded:r["icon"] as? String ?? "").flatMap{UIImage(data:$0)}
    }
}

@MainActor final class Desk:ObservableObject {
    @Published var followed:Row?
    @Published var watchInfo=""
    var webEnabled=false
    var currentTarget:Row?,tokenTask:Task<Void,Never>?
    var activityToken="",lastState=""
    @Published var saved=Pair.load()
    @Published var apps=[AppItem]()
    @Published var active:AppItem?
    @Published var status="尚未连接"
    @Published var error=""
    @Published var connected=false
    @Published var busy=false
    @Published var focus=""
    @Published var ready=false
    @Published var menu=false
    @Published var dialog:Row?
    @Published var aspect:CGFloat=1
    @Published var icons=[String:UIImage]()
    var wanted=Set<String>(),iconJob:Task<Void,Never>?
    var viewport=CGSize.zero,fitKey="",wasVirtual=false
    @Published var autoFit=true
    @Published var recovery=""
    @Published var fill=true
    var editorAnchor=CGPoint(x:0.5,y:0.8)
    var windowWidth:CGFloat=480
    let layer=AVSampleBufferDisplayLayer()
    var fallback:Link?
    var link:Link?,stamp="",ignored=""
    var input:Task<Void,Never>?
    @Published var ticket=0
    var scrollPending=false
    func report(_ e:Error){error=e.localizedDescription}
    func connect(_ pair:Pair,wan:Bool){
        guard !busy else{return}
        busy=true;error="";status="正在连接…"
        Task {
            defer{busy=false;if connected{returnToWatch()}else{Notifications.pending=false}}
            do {
                let client=try Link(pair,wan:wan)
                link?.close();link=client
                var updated=pair
                let r:Row
                if let code=pair.ticket{
                    r=try await client.post(["cmd":"iosPair","ticket":code])
                    guard let grant=r["grant"] as? String else{throw Problem("请重新扫码")}
                    updated.ticket=nil;updated.grant=grant;client.keys.grant=grant
                    try updated.store();saved=updated
                }else{
                    r=try await client.post(["cmd":"resume","grant":pair.grant ?? ""])
                }
                guard let auth=r["token"] as? String else{throw Problem("连接已失效")}
                client.auth=auth
                if wan && r["peer"] as? Bool==true{
                    status="尝试 WebRTC 直连…"
                    if let direct=await Direct.connect(client,pair){fallback=client;link=direct}
                }
                do{try await list(link ?? client)}catch{
                    guard useRelay() else{throw error}
                    try await list(client)
                }
                status=fallback != nil ? "WebRTC 直连":(wan ? "异地中继":"局域网")
                connected=true;UserDefaults.standard.set(wan,forKey:"useWAN");restoreWatch()
            }catch{disconnect();status="连接失败";report(error)}
        }
    }
    func list(_ client:Link)async throws{
        let r=try await client.post(["cmd":"apps","compactIcons":true])
        if link===client{apps=(r["apps"] as? [Row] ?? []).compactMap(AppItem.init)}
    }
    func reset(){
        viewport = .zero;fitKey="";wasVirtual=false;recovery="";currentTarget=nil;scrollPending=false;ticket+=1;input?.cancel();link?.stop();layer.flushAndRemoveImage()
        active=nil;ready=false;stamp="";focus="";dialog=nil;menu=false;fill=autoFit
    }
    func useRelay()->Bool{
        guard let relay=fallback else{return false}
        iconJob?.cancel();iconJob=nil;link?.close();Direct.stop();link=relay;fallback=nil
        stamp="";ready=false;focus="";status="异地中继";ticket+=1
        return true
    }
    func disconnect(){
        iconJob?.cancel();iconJob=nil;wanted.removeAll();icons.removeAll();reset();link?.close();fallback?.close();fallback=nil;Direct.stop();link=nil;connected=false;apps=[];status="已断开"
    }
    func home(){
        guard let client=link,!busy else{return}
        reset();busy=true
        Task{
            defer{busy=false}
            do{try await list(client)}catch{report(error)}
        }
    }
    func open(_ item:AppItem,focusPID:Int?=nil,focusWindow:Int?=nil){
        guard let client=link,!busy else{return}
        reset();busy=true
        Task{
            defer{busy=false}
            do{
                var request:Row=["cmd":"open","picture":true,"id":item.id]
                if let focusPID,let focusWindow{request["targetPid"]=focusPID;request["targetWindow"]=focusWindow}
                _=try await client.post(request)
                active=item
            }catch{report(error)}
        }
    }
    func quit(_ item:AppItem){
        guard let client=link,!busy else{return}
        busy=true
        Task{
            defer{busy=false}
            do{
                let q:Row=["cmd":"appState","id":item.id]
                let s=try await client.post(q)
                guard let pid=s["pid"] as? Int,pid>0 else{throw Problem("应用已关闭")}
                _=try await client.post(["cmd":"quit","fromHome":true,"id":item.id,"pid":pid])
                try await Task.sleep(nanoseconds:500_000_000)
                try await list(client)
            }catch{report(error)}
        }
    }
    func watch()async{
        guard let client=link else{return}
        let generation=ticket
        var failures=0
        while !Task.isCancelled && generation==ticket && connected {
            do {
                if busy {try await Task.sleep(nanoseconds:250_000_000);continue}
                if let item=active {
                    let r=try await frame(client,item.id)
                    guard generation==ticket,!Task.isCancelled else{return}
                    guard let key=r["stamp"] as? String,let w=r["width"] as? Double,let h=r["height"] as? Double,h>0 else{home();return}
                    if let pid=r["pid"] as? Int,let win=r["window"] as? Int{currentTarget=["id":item.id,"window":win,"pid":pid]}
                    if stamp != key || client.stream==nil{
                        stamp=key;ready=false;focus="";windowWidth=CGFloat(w);aspect=w/h
                        let decoder=DecoderH264(layer)
                        decoder.ready={ [weak self] in self?.ready=true }
                        try client.play(item.id,key,decoder){[weak self] in self?.ready=false}
                    }
                }
                if !menu {
                    let r=try await client.post(["cmd":"monitor","active":active?.id ?? "","watch":followed.map{[$0]} ?? []])
                    if followed != nil,let failure=r["iosPushError"] as? Int,failure != 0{
                        watchInfo="推送未送达，请检查 Mac 配置（"+String(failure)+"）"
                    }
                    await refreshWatch(r)
                    guard generation==ticket,!Task.isCancelled else{return}
                    let events=r["dialogs"] as? [Row] ?? []
                    if !events.contains(where:{$0["event"] as? String==ignored}){ignored=""}
                    if dialog==nil,let first=events.first(where:{$0["event"] as? String != ignored}){dialog=first;focus=""}
                }
                failures=0;recovery=""
            }catch{
                guard !Task.isCancelled,generation==ticket else{return}
                if let issue=error as? Problem,issue.localizedDescription.contains("控制权"){
                    home();report(issue);return
                }
                if let issue=error as? Problem,issue.localizedDescription.contains("重新扫码"){
                    disconnect();report(issue);return
                }
                failures+=1
                if failures>=2 && error is URLError && useRelay(){return}
                recovery=(error is URLError) ? "网络波动，正在重连…":error.localizedDescription
                if failures>=2 && error is URLError{client.stop();ready=false;focus=""}
                try? await Task.sleep(nanoseconds:UInt64(min(failures,4))*400_000_000)
            }
            try? await Task.sleep(nanoseconds:850_000_000)
        }
    }
    func choose(_ key:String?){
        guard !busy,let client=link else{return}
        guard let key else{ignored=dialog?["event"] as? String ?? "";dialog=nil;return}
        busy=true
        Task{
            do{
                let r=try await client.post(["cmd":"monitor","press":key,"active":active?.id ?? "","watch":followed.map{[$0]} ?? []])
                guard r["ok"] as? Bool==true else{throw Problem("未收到 Mac 确认，请查看原窗口")}
                busy=false;dialog=nil
                if let id=r["jump"] as? String,let app=apps.first(where:{$0.id==id}){open(app)}
            }catch{busy=false;dialog=nil;report(error)}
        }
    }
    func touch(_ kind:String,_ args:Row=[:]){
        guard let item=active,let client=link,ready,!busy,dialog==nil else{return}
        var q:Row=["cmd":"touch","id":item.id,"stamp":stamp,"kind":kind]
        q.merge(args){_,v in v}
        if kind=="tap"{q["detectEditor"]=true}
        if ["type","delete","enter","paste"].contains(kind){
            guard !focus.isEmpty else{error="请先点选普通输入框";return}
            q["focus"]=focus
        }
        if kind=="scroll"{
            if scrollPending{return}
            scrollPending=true
        }
        let previous=input,g=ticket,window=stamp
        input=Task{
            defer{if kind=="scroll" && ticket==g{scrollPending=false}}
            await previous?.value
            guard ticket==g,stamp==window,ready,!Task.isCancelled else{return}
            if dialog != nil{return}
            if let f=q["focus"] as? String,f != focus{return}
            do{
                let r=try await client.post(q)
                guard ticket==g,stamp==window else{return}
                if ["keyboard","tap","context","selectText"].contains(kind){
                    editorAnchor=CGPoint(x:r["anchorX"] as? Double ?? 0.5,y:r["anchorY"] as? Double ?? 0.8)
                    focus=r["focus"] as? String ?? ""
                }
                if kind=="context" || kind=="selectText"{menu=true}
                if let s=r["clipboard"] as? String{UIPasteboard.general.string=s}
            }catch{if ticket==g{focus="";report(error)}}
        }
    }
}
