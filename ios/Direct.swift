import Foundation

enum Direct {
    static let queue=DispatchQueue(label:"PalmDesk.RTC")
    static func background<T>(_ work:@escaping()->T)async->T {
        await withCheckedContinuation{ continuation in
            queue.async {continuation.resume(returning:work())}
        }
    }
    // Only accessed on queue. Allow a quick switch back without racing usbmux
    // teardown. URLSession and its authenticated sockets are still closed.
    private static var cablePort=0
    private static var generation=0
    static func usb(rebuild:Bool=false)async throws->Int{
        let port=await background{()->Int in
            generation+=1
            if rebuild || cablePort==0{cablePort=Int(PalmCable())}
            return cablePort
        }
        guard port>0 else{throw Problem("无法启动 USB，请重试")}
        return port
    }
    static func stop(switching:Bool=false){
        queue.async{
            PalmStop()
            generation+=1
            let current=generation
            guard switching,cablePort>0 else{PalmCableStop();cablePort=0;return}
            queue.asyncAfter(deadline:.now()+20){
                if current==generation{PalmCableStop();cablePort=0}
            }
        }
    }
    static func relay(_ pair:Pair) async throws -> Link {
        guard let host=pair.remote,host.range(of:"^[A-Za-z0-9.-]{1,253}$",options:.regularExpression) != nil else{
            throw Problem("配对码缺少中继地址，请在 Mac 打开掌桌 iPhone 异地重新扫码")
        }
        let port=await background{host.withCString{PalmRelayStart(UnsafeMutablePointer(mutating:$0))}}
        guard port>0 else{throw Problem("无法启动异地连接，请重试")}
        do{
            let client=try Link(pair,wan:true,loopback:Int(port))
            client.closeTransport={queue.async{PalmRelayStop(port)}}
            return client
        }catch{PalmRelayStop(port);throw error}
    }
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
