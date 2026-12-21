import Foundation

// Only the unsent tail can grow. A click, selection or other input closes it.
final class PendingInput {
    private(set) var row:[String:Any]
    let ticket:Int,epoch:Int
    init(_ row:[String:Any],_ ticket:Int,_ epoch:Int){
        self.row=row
        self.ticket=ticket
        self.epoch=epoch
    }
    func merge(_ next:[String:Any],_ generation:Int,_ revision:Int)->Bool{
        guard ticket==generation,epoch==revision,
              let kind=next["kind"] as? String,kind==row["kind"] as? String,
              next["stamp"] as? String==row["stamp"] as? String,
              next["id"] as? String==row["id"] as? String else{return false}
        switch kind{
        case "scroll":
            for key in ["x","y"]{
                guard let a=row[key] as? NSNumber,let b=next[key] as? NSNumber,a==b else{return false}
            }
            let x=(row["dx"] as? Int ?? 0)+(next["dx"] as? Int ?? 0)
            let y=(row["dy"] as? Int ?? 0)+(next["dy"] as? Int ?? 0)
            guard abs(x)<=1400,abs(y)<=1400 else{return false}
            row["dx"]=x;row["dy"]=y
        case "type":
            guard let focus=row["focus"] as? String,!focus.isEmpty,!focus.hasPrefix("secure:"),
                  next["focus"] as? String==focus,let a=row["text"] as? String,
                  let b=next["text"] as? String,a.utf16.count+b.utf16.count<=16 else{return false}
            row["text"]=a+b
        default:return false
        }
        return true
    }
}
