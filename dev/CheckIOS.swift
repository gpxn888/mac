import Cocoa
import AVFoundation

@main struct CheckIOS {
    @MainActor static func main() async throws{
        _ = NSApplication.shared
        let p=try JSONDecoder().decode(Pair.self,from:Data(readLine()!.utf8))
        var client=try Link(p,wan:false)
        defer{client.close()}
        let r=try await client.post(["cmd":"iosPair","ticket":p.ticket!])
        guard let grant=r["grant"] as? String else{throw Problem("pair")}
        let resumed=try await client.post(["cmd":"resume","grant":grant])
        client.auth=resumed["token"] as! String
        print("TLS pin, pairing and resume OK")
        #if RTC
        let relay=client
        guard let direct=await Direct.connect(relay,p) else{throw Problem("RTC failed")}
        client=direct
        defer{relay.close();Direct.stop()}
        print("WebRTC peer authenticated")
        #endif
        let id="test.palm.text"
        let catalog=try await client.post(["cmd":"apps","compactIcons":true])
        guard (catalog["apps"] as? [Row])?.contains(where:{$0["id"] as? String==id})==true else{throw Problem("fixture missing")}
        _=try await client.post(["cmd":"open","id":id,"picture":true])
        let live=try await client.post(["cmd":"live","id":id])
        let stamp=live["stamp"] as! String
        let layer=AVSampleBufferDisplayLayer()
        let decoder=DecoderH264(layer)
        var received=false
        decoder.ready={received=true}
        try client.play(id,stamp,decoder){}
        for _ in 0..<60{
            try await Task.sleep(nanoseconds:100_000_000)
            if received && layer.isReadyForDisplay{break}
        }
        guard received, layer.status != .failed else{throw Problem("video")}
        print("H264 accepted, ready for display:",layer.isReadyForDisplay)
        let second=try await client.post(["cmd":"live","id":id])
        guard second["stamp"] as? String==stamp else{throw Problem("window changed")}
        let f=try await client.post(["cmd":"touch","id":id,"kind":"tap","x":0.25,"y":0.11,"detectEditor":true,"stamp":stamp])
        guard let key=f["focus"] as? String else{throw Problem("focus")}
        _=try await client.post(["cmd":"touch","id":id,"kind":"type","stamp":stamp,"focus":key,"text":"Hello"])
        _=try await client.post(["cmd":"touch","id":id,"kind":"selectAll","stamp":stamp,"focus":key])
        try await Task.sleep(nanoseconds:150_000_000)
        let copy=try await client.post(["cmd":"touch","id":id,"kind":"copy","stamp":stamp,"focus":key])
        guard copy["clipboard"] as? String=="Hello" else{throw Problem("round trip")}
        print("Remote tap, typing and copy OK")
        _=try await client.post(["cmd":"leave"])
    }
}
