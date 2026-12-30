import Foundation

struct WatchedWindow:Codable,Identifiable {
    let id:String,app:String,name:String
    let pid:Int,window:Int
    let expiry:Date
    var target:[String:Any]{["id":app,"pid":pid,"window":window]}
    func matches(_ row:[String:Any])->Bool{
        row["id"] as? String==app && row["pid"] as? Int==pid && row["window"] as? Int==window
    }
    init?(_ target:[String:Any],name:String,id:String=UUID().uuidString,expiry:Date=Date().addingTimeInterval(28800)){
        guard let app=target["id"] as? String,!app.isEmpty,app != "@desktop",let pid=target["pid"] as? Int,let win=target["window"] as? Int,
              pid>0,win>0,UUID(uuidString:id) != nil else{return nil}
        self.id=id;self.name=name;self.app=app;self.pid=pid;window=win;self.expiry=expiry
    }
}

// A route belongs to one exact window. A follow belongs to one application.
// A window switch gets a fresh route so a previous prompt can never jump to it.
enum WatchList {
    static func restore(_ rows:[WatchedWindow],host:String,routes:[String:[String:Any]],now:Date=Date())->[WatchedWindow]{
        var seenApps=Set<String>(),seenIDs=Set<String>()
        return rows.reversed().filter{w in
            guard w.expiry>now,let route=routes[w.id],route["host"] as? String==host,w.matches(route),
                  WatchedWindow(w.target,name:w.name,id:w.id) != nil,
                  !seenApps.contains(w.app),!seenIDs.contains(w.id) else{return false}
            seenApps.insert(w.app);seenIDs.insert(w.id)
            return true
        }.reversed()
    }
    @discardableResult static func add(_ w:WatchedWindow,to list:inout [WatchedWindow],replacing:String?=nil)->Bool{
        if let i=list.firstIndex(where:{$0.app==w.app}){
            guard list[i].id==replacing,!list[i].matches(w.target) else{return false}
            list[i]=w
        }else{
            guard replacing==nil else{return false}
            list.append(w)
        }
        return true
    }
}

struct WatchSignal:Equatable {
    var kind="unknown",event=""
    var read=false
    var unread:Bool{pending && !read}
    var status:String{read ? "已阅":label}
    var label:String{
        return ["offline":"应用已退出","permission":"暂停读取窗口 · 请检查 Mac 掌桌的采集状态","approval":"等待授权或确认","question":"需要回答","done":"已完成","busy":"进行中","idle":"等待中"][kind] ?? "等待窗口状态"
    }
    var pending:Bool{["approval","question","done"].contains(kind)}
    mutating func receive(_ row:[String:Any])->Bool{
        guard var next=row["state"] as? String,next != "unknown" else{return false}
        if next=="approval",row["promptID"] as? String=="screen-permission"{next="permission"}
        if next=="idle" && row["resolved"] as? Bool != true && row["terminal"] as? Bool != true && ["busy","done"].contains(kind){next="done"}
        kind=next
        guard pending else{event="";read=false;return false}
        let marker=row["completion"] as? String ?? row["promptID"] as? String ??
            (next=="done" ? "":String((row["preview"] as? String ?? "").prefix(280)))
        let key=kind+":"+marker
        guard event != key else{return false}
        event=key;read=false
        return true
    }
}
