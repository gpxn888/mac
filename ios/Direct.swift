import Foundation

enum Direct {
    static let queue=DispatchQueue(label:"PalmDesk.RTC")
    static func background<T>(_ work:@escaping()->T)async->T {
        await withCheckedContinuation{ continuation in
            queue.async {continuation.resume(returning:work())}
        }
    }
    static func stop(){queue.async{PalmStop();PalmCableStop()}}
    static func connect(_ relay:Link,_ pair:Pair)async->Link?{
        guard let host=pair.remote else{return nil}
        var local:Link?
        do {
            let offer=await background { ()->Data? in
                var c=Array(host.utf8CString)
                guard let ptr=PalmOffer(&c) else{return nil}
                defer{free(ptr)}
                return Data(String(cString:ptr).utf8)
            }
            guard let offer else{return nil}
            let result=try await relay.post(["cmd":"peer","offer":try JSONSerialization.jsonObject(with:offer)])
            guard let answer=result["answer"] as? Row else{stop();return nil}
            let text=String(decoding:try JSONSerialization.data(withJSONObject:answer),as:UTF8.self)
            let port=await background{var c=Array(text.utf8CString);return Int(PalmAnswer(&c))}
            guard port>0 else{return nil}
            let client=try Link(pair,wan:false,loopback:port)
            local=client;client.keys=relay.keys
            let probe=try await client.post(["cmd":"probe"])
            if probe["ok"] as? Bool==true{return client}
        }catch{local?.close();stop();return nil}
        local?.close();stop();return nil
    }
}
