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
        guard let app=target["id"] as? String,let pid=target["pid"] as? Int,let win=target["window"] as? Int,
              pid>0,win>0,UUID(uuidString:id) != nil else{return nil}
        self.id=id;self.name=name;self.app=app;self.pid=pid;window=win;self.expiry=expiry
    }
}

struct WatchSignal {
    var kind="unknown",event=""
    var status:String{
        ["permission":"暂停读取窗口 · 请检查 Mac 掌桌的采集状态","approval":"等待授权或确认","question":"需要回答","done":"已完成","busy":"进行中","idle":"等待中"][kind] ?? "等待窗口状态"
    }
    var pending:Bool{["approval","question","done"].contains(kind)}
    mutating func receive(_ row:[String:Any])->Bool{
        guard var next=row["state"] as? String,next != "unknown" else{return false}
        if next=="approval",row["promptID"] as? String=="screen-permission"{next="permission"}
        if next=="idle" && row["resolved"] as? Bool != true && row["terminal"] as? Bool != true && ["busy","done"].contains(kind){next="done"}
        kind=next
        guard pending else{event="";return false}
        let key=kind+":"+(row["completion"] as? String ?? row["promptID"] as? String ?? "")
        guard event != key else{return false}
        event=key
        return true
    }
}
