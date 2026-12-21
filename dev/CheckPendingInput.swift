import Foundation
@main struct CheckPendingInput {
    static func main(){
        typealias Row=[String:Any]
        let wheel:Row=["kind":"scroll","x":CGFloat(0.25),"y":CGFloat(0.75),"dy":5,"id":"a","stamp":"a1"]
        let batch=PendingInput(wheel,1,2)
        for _ in 1..<120{precondition(batch.merge(wheel,1,2))}
        precondition(batch.row["dy"] as? Int==600)
        func changed(_ row:Row,_ key:String,_ value:Any)->Row{
            var copy=row;copy[key]=value;return copy
        }
        precondition(batch.merge(changed(wheel,"x",Double(0.25)),1,2))
        for (k,v) in ["x":0.3,"dy":1000,"stamp":"b","kind":"tap","id":"b"] as Row{
            precondition(!batch.merge(changed(wheel,k,v),1,2))
        }
        precondition(!batch.merge(wheel,2,2) && !batch.merge(wheel,1,3))
        let type:Row=["kind":"type","text":"中","focus":"editor"]
        let text=PendingInput(type,1,2)
        for s in ["文","🙂","abc"]{precondition(text.merge(changed(type,"text",s),1,2))}
        precondition(text.row["text"] as? String=="中文🙂abc")
        for k in ["enter","delete","paste","tap"]{precondition(!text.merge(changed(type,"kind",k),1,2))}
        precondition(!text.merge(changed(type,"focus","other"),1,2))
        precondition(!text.merge(changed(type,"text",String(repeating:"x",count:10)),1,2))
        let secure=changed(type,"focus","secure:test")
        precondition(!PendingInput(secure,1,2).merge(secure,1,2))
        print("120 wheel samples preserved; Unicode, focus, ordering and secure-field checks passed")
    }
}
