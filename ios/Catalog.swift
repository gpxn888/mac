import Foundation
import CryptoKit

// A bundle identifies the app and its icon, not the running window.
struct RunningSlot:Equatable {
    let app:String,pid:Int,window:Int
    init?(_ row:[String:Any]){
        guard let id=row["id"] as? String,let task=row["pid"] as? Int,task>0,
              let number=row["window"] as? Int,number>=0 else{return nil}
        app=id;pid=task;window=number
    }
    var key:String{"\(app):\(pid):\(window)"}
    static func grouped(_ rows:[[String:Any]])->[String:[RunningSlot]]{
        var known=Set<String>()
        let list=rows.compactMap(RunningSlot.init).filter{known.insert($0.key).inserted}
        return Dictionary(grouping:list.sorted{($0.pid,$0.window)<($1.pid,$1.window)},by:{$0.app})
    }
}

// Only 160px PNGs are persisted. Screens, titles and session data stay out.
actor AppIconCache {
    private let root:URL
    init(root:URL=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]){
        self.root=root.appendingPathComponent("PalmIcons-v1",isDirectory:true)
    }
    private func digest(_ value:String)->String{
        SHA256.hash(data:Data(value.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    func read(_ host:String)->[String:Data]{
        let dir=root.appendingPathComponent(digest(host))
        guard let files=try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil) else{return [:]}
        var values=[String:Data]()
        for url in files where url.pathExtension=="png"{
            if let bytes=try? Data(contentsOf:url),!bytes.isEmpty{
                values[url.deletingPathExtension().lastPathComponent]=bytes
            }
        }
        return values
    }
    func store(_ host:String,_ values:[String:Data]){
        let dir=root.appendingPathComponent(digest(host))
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        for (id,bytes) in values where !bytes.isEmpty && id.count==64 && id.allSatisfy({$0.isHexDigit}){
            try? bytes.write(to:dir.appendingPathComponent(id+".png"),options:.atomic)
        }
    }
    func clear(){try? FileManager.default.removeItem(at:root)}
    nonisolated static func key(_ id:String,_ version:String)->String{
        SHA256.hash(data:Data((id+"@"+version).utf8)).map{String(format:"%02x",$0)}.joined()
    }
}
