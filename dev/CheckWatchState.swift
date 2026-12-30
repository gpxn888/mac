import Foundation

@main struct CheckWatchState {
    static func main() throws {
        let slots=(1...32).map{WatchedWindow(["id":"test.chat","pid":9,"window":$0],name:"Chat")!}
        let restored=try JSONDecoder().decode([WatchedWindow].self,from:JSONEncoder().encode(slots))
        precondition(Set(restored.map{$0.id}).count==slots.count)
        precondition(restored[1].matches(slots[1].target) && !restored[1].matches(slots[2].target))
        var list=[WatchedWindow]()
        for w in slots{WatchList.add(w,to:&list)}
        precondition(list.count==1 && list.first?.id==slots[0].id)
        let changed=WatchedWindow(["id":"test.chat","pid":99,"window":7],name:"Chat")!
        precondition(!WatchList.add(changed,to:&list))
        precondition(WatchList.add(changed,to:&list,replacing:slots[0].id))
        precondition(!WatchList.add(slots[0],to:&list,replacing:slots[0].id))
        let other=WatchedWindow(["id":"test.editor","pid":9,"window":1],name:"Editor")!
        precondition(WatchList.add(other,to:&list) && list.count==2)
        var routes=[String:[String:Any]]()
        for w in slots+list{var row=w.target;row["host"]="one";routes[w.id]=row}
        let merged=WatchList.restore(restored+list,host:"one",routes:routes)
        precondition(merged.map(\.id)==list.map(\.id))
        precondition(WatchList.restore(restored,host:"two",routes:routes).isEmpty)
        precondition(WatchList.restore(restored,host:"one",routes:routes,now:.distantFuture).isEmpty)
        routes[changed.id]?["window"]=10
        precondition(WatchList.restore([changed],host:"one",routes:routes).isEmpty)
        precondition(WatchedWindow(["id":"@desktop","pid":12,"window":1],name:"Test")==nil)
        var seen=WatchSignal()
        let prompt=["state":"question","promptID":"a"]
        precondition(seen.receive(prompt))
        seen.read=true
        precondition(!seen.receive(prompt) && !seen.unread && seen.status=="已阅")
        precondition(!seen.receive(["state":"unknown"]) && seen.read)
        precondition(seen.receive(["state":"question","promptID":"b"]) && seen.unread)
        precondition(!seen.receive(["state":"offline"]) && !seen.unread)
        precondition(!seen.receive(["state":"busy"]) && !seen.pending)
        precondition(seen.receive(["state":"question","preview":"A"]))
        precondition(seen.receive(["state":"question","preview":"B"]))
        print("One follow per app, host isolation, exact replacement, expiry and read state OK")
        var signals=slots.map{_ in WatchSignal()}
        for i in slots.indices {
            precondition(!signals[i].receive(["state":"busy"]))
            let state=i==1 ? "question":"approval"
            let row=["state":state,"promptID":"one"]
            precondition(signals[i].receive(row))
            precondition(!signals[i].receive(["state":"unknown"]) && !signals[i].receive(row))
            precondition(signals[i].receive(["state":state,"promptID":"two"]))
            precondition(!signals[i].receive(["state":"busy"]))
            precondition(signals[i].receive(["state":"idle"]))
            precondition(!signals[i].receive(["state":"idle"]))
        }
        var chat=WatchSignal()
        precondition(!chat.receive(["state":"busy"]))
        precondition(!chat.receive(["state":"idle","resolved":true]))
        precondition(chat.receive(["state":"done","resolved":true]))
        precondition(!chat.receive(["state":"done","resolved":true]))
        var terminal=WatchSignal()
        let denied:[String:Any]=["state":"approval","promptID":"screen-permission"]
        precondition(!terminal.receive(denied) && terminal.kind=="permission" && !terminal.pending)
        precondition(!terminal.receive(["state":"permission"]) && !terminal.pending)
        precondition(!terminal.receive(denied))
        precondition(terminal.receive(["state":"done","completion":"new"]))
        print("Multi-window registration, confirmation and completion OK")
    }
}
