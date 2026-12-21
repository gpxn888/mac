import Foundation

@main struct CheckWatchState {
    static func main() throws {
        let slots=(1...32).map{WatchedWindow(["id":"test.chat","pid":9,"window":$0],name:"Chat")!}
        let restored=try JSONDecoder().decode([WatchedWindow].self,from:JSONEncoder().encode(slots))
        precondition(Set(restored.map{$0.id}).count==slots.count)
        precondition(restored[1].matches(slots[1].target) && !restored[1].matches(slots[2].target))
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
