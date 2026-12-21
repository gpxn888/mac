import Cocoa
import AVFoundation

@main struct CheckIOS {
    static func movie(at url:URL) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:64,AVVideoHeightKey:64])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
        writer.add(input)
        guard writer.startWriting() else{throw Problem("fixture encoder")}
        writer.startSession(atSourceTime:.zero)
        var raw:CVPixelBuffer?
        CVPixelBufferCreate(nil,64,64,kCVPixelFormatType_32BGRA,nil,&raw)
        guard let buffer=raw else{throw Problem("fixture video frame")}
        CVPixelBufferLockBaseAddress(buffer,[])
        memset(CVPixelBufferGetBaseAddress(buffer),127,CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer,[])
        for i in 0..<3{
            guard adaptor.append(buffer,withPresentationTime:CMTime(value:Int64(i),timescale:3)) else{throw Problem("fixture video write")}
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else{throw Problem("fixture video encode")}
    }
    @MainActor static func main() async throws{
        setbuf(stdout,nil)
        _ = NSApplication.shared
        let p=try JSONDecoder().decode(Pair.self,from:Data(readLine()!.utf8))
        var client=try Link(p,wan:false)
        defer{client.close()}
        guard try await client.exchange(["cmd":"clipboardRead"]).0==401 else{throw Problem("unauthorized clipboard")}
        guard try await client.exchange(["cmd":"probe"]).0==401 else{throw Problem("unauthorized probe")}
        let r=try await client.post(["cmd":"iosPair","ticket":p.ticket!])
        guard let grant=r["grant"] as? String else{throw Problem("pair")}
        #if ROUTES
        var staleAddress=p
        staleAddress.host="127.0.0.2"
        let found=try Link(staleAddress,wan:false)
        let moved=try await found.post(["cmd":"resume","grant":grant])
        guard moved["token"] is String,found.url.host?.hasSuffix(".local")==true else{
            throw Problem("stale LAN address")
        }
        found.close()
        print("TLS authenticated after stale address via Bonjour")
        var port=0
        for index in 0..<21 {
            let usb=index%2==0
            if usb{
                let next=try await Direct.usb()
                guard port==0 || next==port else{throw Problem("USB listener replaced")}
                port=next
            }
            let switched=try Link(p,wan:false,loopback:usb ? port:nil,cable:usb)
            let login=try await switched.post(["cmd":"resume","grant":grant])
            guard let auth=login["token"] as? String else{throw Problem("route auth")}
            switched.auth=auth
            let probe=try await switched.post(["cmd":"probe"])
            guard probe["ok"] as? Bool==true else{throw Problem("route probe")}
            switched.close()
            Direct.stop(switching:true)
        }
        Direct.stop()
        print("Control USB to LAN to USB x10 authenticated (simulated mux)")
        #endif
        let resumed=try await client.post(["cmd":"resume","grant":grant])
        client.keys.grant=grant
        client.auth=resumed["token"] as! String
        let missing=try await client.post(["cmd":"monitor","watch":[["id":"test.absent","pid":1,"window":1]]])
        guard let registered=missing["watchRoutes"] as? [String],registered.isEmpty else{throw Problem("watch resync")}
        print("TLS pin, pairing and resume OK")
        #if RTC
        let relay=client
        guard let direct=await Direct.connect(relay,p) else{throw Problem("RTC failed")}
        client=direct
        defer{relay.close();Direct.stop()}
        print("WebRTC peer authenticated")
        #endif
        let sender=Transfers()
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2,pixelsHigh:2,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let image=bitmap.representation(using:.png,properties:[:])!
        for (kind,data) in [("text",Data("掌桌 test🙂".utf8)),("image",image)]{
            try await sender.sendBytes(client,data,name:"",kind:kind)
            let reply=try await client.post(["cmd":"clipboardRead"])
            guard reply["kind"] as? String==kind,reply["data"] as? String==data.base64EncodedString() else{throw Problem("clipboard round trip")}
        }
        try await sender.sendBytes(client,Data(repeating:255,count:260000),name:"test.bin")
        guard let receipt=sender.receipts.first,receipt.name=="test.bin",
              try await client.post(["cmd":"clipboardFile","transfer":receipt.id])["ok"] as? Bool==true else{throw Problem("file receipt")}
        let inboxCatalog=try await client.post(["cmd":"inboxList"])
        guard let files=inboxCatalog["files"] as? [Row],let file=files.first(where:{$0["name"] as? String=="test.bin"}),
              let fileID=file["id"] as? String else{throw Problem("inbox listing")}
        var inboxBytes=Data()
        while inboxBytes.count<260000{
            let reply=try await client.post(["cmd":"inboxRead","id":fileID,"name":"test.bin","offset":inboxBytes.count])
            guard let encoded=reply["data"] as? String,let chunk=Data(base64Encoded:encoded),!chunk.isEmpty else{throw Problem("inbox chunk")}
            inboxBytes.append(chunk)
        }
        guard inboxBytes==Data(repeating:255,count:260000) else{throw Problem("inbox round trip")}
        print("Transfer inbox round trip OK")
        do{
            _=try await client.post(["cmd":"macClipboardRead"])
            throw Problem("raw clipboard access")
        }catch let e as Problem where e.localizedDescription.contains("403"){}
        try await sender.sendBytes(client,image,name:"photo.heic")
        let firstPhoto=sender.receipts[0].id
        let other=try await sender.sendBytes(client,image,name:"second.png")
        let board=NSPasteboard(name:NSPasteboard.Name(ProcessInfo.processInfo.environment["PALM_TEST_BOARD"]!))
        let twoPhotos=try await sender.copyBatch(client,[other,firstPhoto])
        guard twoPhotos["kind"] as? String=="image",let photos=board.pasteboardItems,photos.count==2,
              photos.allSatisfy({$0.data(forType:.png) != nil && $0.string(forType:.string)==nil}) else{throw Problem("batch photos")}
        let mixed=try await sender.copyBatch(client,[other,receipt.id,firstPhoto])
        guard mixed["kind"] as? String=="file",let items=board.pasteboardItems,items.count==3,
              items.compactMap({$0.string(forType:.fileURL).flatMap{URL(string:$0)?.lastPathComponent}})==["second.png","test.bin","photo.heic"],
              items[0].data(forType:.png) != nil,items[1].data(forType:.png)==nil,items[2].data(forType:.png) != nil else{throw Problem("mixed pasteboard")}
        let change=board.changeCount
        do{
            _=try await sender.copyBatch(client,[other,"unknown"])
            throw Problem("should reject a partial batch")
        }catch let e as Problem where e.localizedDescription.contains("传送记录"){}
        guard change==board.changeCount else{throw Problem("clipboard changed")}
        print("Transfer ordered photos, mixed files and incomplete batch OK")
        let copied=try await sender.copyBatch(client,[firstPhoto])
        let reread=try await client.post(["cmd":"clipboardRead"])
        guard let token=copied["pasteToken"] as? String,copied["kind"] as? String=="image",
              reread["kind"] as? String=="image",let png=Data(base64Encoded:reread["data"] as? String ?? ""),
              NSBitmapImageRep(data:png)?.pixelsWide==2 else{throw Problem("received photo")}
        print("Transfer text, PNG and chunked file OK")
        if CommandLine.arguments.contains("--transfers-only"){return}
        let id="test.palm.text"
        let catalog=try await client.post(["cmd":"apps","compactIcons":true,"instances":true,"deferIcons":true,"cachedIcons":[]])
        guard let catalogItems=catalog["apps"] as? [Row],
              catalogItems.contains(where:{$0["id"] as? String==id && $0["iconVersion"] != nil}),
              catalogItems.allSatisfy({($0["icon"] as? String ?? "").isEmpty}),
              let slot=(catalog["instances"] as? [Row])?.first(where:{$0["id"] as? String==id}),
              let pid=slot["pid"] as? Int,let number=slot["window"] as? Int,number>0 else{throw Problem("catalog instance")}
        let monitorList=try await client.post(["cmd":"monitor","instances":true])
        guard (monitorList["instances"] as? [Row])?.contains(where:{$0["pid"] as? Int==pid && $0["window"] as? Int==number})==true else{throw Problem("monitor catalog")}
        // Time to decoder readiness, including open and geometry, never a cached preview.
        func measureFrame(_ row:Row,_ start:TimeInterval,_ label:String) async throws {
            guard let stamp=row["stamp"] as? String else{throw Problem("missing frame stamp")}
            let layer=AVSampleBufferDisplayLayer()
            let decoder=DecoderH264(layer)
            var elapsed:Int?
            decoder.ready={if elapsed==nil{elapsed=Int((ProcessInfo.processInfo.systemUptime-start)*1000)}}
            try client.play(id,stamp,decoder){}
            defer{client.stop()}
            for _ in 0..<300 where elapsed==nil{try await Task.sleep(nanoseconds:20_000_000)}
            guard let elapsed,layer.status != .failed else{throw Problem("no live frame "+label)}
            print("H264",label,"decoder ready ms",elapsed)
        }
        let opened=ProcessInfo.processInfo.systemUptime
        let preparedApp=try await client.post(["cmd":"open","id":id,"picture":true,"targetPid":pid,"targetWindow":number,
                                                "fast":true,"prepare":true,"profile":client.profile,"quality":client.quality.rawValue,"fitW":470,"fitH":880,"fitAspect":470.0/880.0])
        guard let layout=preparedApp["initial"] as? Row,layout["layout"] as? String=="virtual",
              layout["window"] as? Int==number else{throw Problem("catalog standby")}
        try await measureFrame(layout,opened,"first open")
        _=try await client.post(["cmd":"live","id":id,"fit":false])
        print("H264 catalog standby and restore OK")
        print("Remote catalog, deferred icons and per-window opening OK")
        let icons=try await client.post(["cmd":"icons","ids":[id,"unknown"]])
        guard let result=icons["icons"] as? [String:String], result.count==1,
              let png=Data(base64Encoded:result[id] ?? ""),NSBitmapImageRep(data:png)?.pixelsWide==160 else{throw Problem("icon")}
        print("Remote Retina icon 160 OK")
        let live=try await client.post(["cmd":"live","id":id])
        guard let original=live["window"] as? Int,original==number,live["pid"] as? Int==pid else{throw Problem("fixture missing window")}
        let command=CommandLine.arguments[1]+".window"
        var stamp=live["stamp"] as! String
        for op in ["hide","minimize"]{
            try op.write(toFile:command,atomically:true,encoding:.utf8)
            for _ in 0..<50 where FileManager.default.fileExists(atPath:command){
                try await Task.sleep(nanoseconds:50_000_000)
            }
            guard !FileManager.default.fileExists(atPath:command) else{throw Problem("fixture "+op)}
            try await Task.sleep(nanoseconds:400_000_000)
            _=try await client.post(["cmd":"open","id":id,"picture":true,"fast":true])
            var visible=try await client.post(["cmd":"live","id":id])
            for _ in 0..<15 where visible["waitingWindow"] != nil{
                try await Task.sleep(nanoseconds:200_000_000)
                visible=try await client.post(["cmd":"live","id":id])
            }
            guard visible["window"] as? Int==original,let next=visible["stamp"] as? String else{throw Problem("restore "+op)}
            stamp=next
            print("Remote window restored after",op)
        }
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
        if ProcessInfo.processInfo.environment["PALM_STEADY"] != nil{
            let originalTask=client.stream
            for poll in 0..<13{
                try await Task.sleep(nanoseconds:2_000_000_000)
                let still=try await client.post(["cmd":"live","id":id,"videoStamp":stamp,"videoDelay":decoder.feedback()])
                guard still["stamp"] as? String==stamp,client.stream===originalTask,client.stream != nil else{
                    let moved=still["stamp"] as? String != stamp
                    let ended=client.stream==nil || client.stream !== originalTask
                    throw Problem("idle poll=\(poll) geometryChanged=\(moved) taskEnded=\(ended) heartbeats=\(decoder.pulses)")
                }
            }
            print("Idle 26s same task, pulses",decoder.pulses)
            guard !client.stalled(ready:true),decoder.pulses>=4 else{throw Problem("missing heartbeat")}
        }
        let tablet=try Link(p,wan:false)
        defer{tablet.close()}
        for _ in 0..<3 {
            let other=try await tablet.post(["cmd":"resume","grant":"fixture-android"])
            tablet.auth=other["token"] as! String
            do{
                _=try await tablet.post(["cmd":"clipboardRead"])
                throw Problem("wrong device")
            }catch let e as Problem where e.localizedDescription.contains("403"){}
            _=try await tablet.post(["cmd":"apps","compactIcons":true])
            _=try await tablet.post(["cmd":"leave"])
        }
        for device in [client,tablet] {
            let info=try await device.post(["cmd":"monitor","watch":[]])
            guard info["dialogs"] != nil else{throw Problem("passive monitoring failed")}
        }
        let old=client.auth
        _=try await client.post(["cmd":"probe"])
        guard old==client.auth,client.stream != nil else{throw Problem("tablet interrupted iOS")}
        _=try await client.post(["cmd":"resume","grant":grant])
        async let one=client.post(["cmd":"probe"])
        async let two=client.post(["cmd":"probe"])
        let (a,b)=try await (one,two)
        guard a["ok"] as? Bool==true,b["ok"] as? Bool==true,client.auth != old else{throw Problem("renew")}
        _=try await tablet.post(["cmd":"probe"])
        print("Two-device isolation and concurrent renewal OK")
        let second=try await client.post(["cmd":"live","id":id])
        guard second["stamp"] as? String==stamp else{throw Problem("window changed")}
        let f=try await client.post(["cmd":"touch","id":id,"kind":"tap","x":0.25,"y":0.11,"detectEditor":true,"stamp":stamp])
        guard let key=f["focus"] as? String else{throw Problem("focus")}
        let paste:Row=["cmd":"touch","id":id,"kind":"pasteMac","pasteToken":token,"focus":key,"stamp":stamp]
        guard try await client.post(paste)["ok"] as? Bool==true,
              try await client.post(paste)["expired"] as? Bool==true else{throw Problem("paste replay")}
        print("Remote image paste and replay protection OK")
        try await Task.sleep(nanoseconds:120_000_000)
        let left=try await sender.sendBytes(client,image,name:"left.png")
        let note=try await sender.sendBytes(client,Data([1,2,3]),name:"note.bin")
        let right=try await sender.sendBytes(client,image,name:"right.png")
        let clip=URL(fileURLWithPath:command).deletingLastPathComponent().appendingPathComponent("clip.mov")
        try await movie(at:clip)
        let video=try await sender.file(client,clip)
        let group=try await sender.copyBatch(client,[left,note,right,video])
        guard let remoteURL=board.pasteboardItems?.last?.string(forType:.fileURL).flatMap(URL.init(string:)),
              try Data(contentsOf:remoteURL)==Data(contentsOf:clip) else{throw Problem("video file changed")}
        guard let groupToken=group["pasteToken"] as? String else{throw Problem("batch token")}
        guard let target=AttachmentTarget(app:id,stamp:stamp,focus:key,generation:1),
              AttachmentTarget(app:id,stamp:stamp,focus:"secure:example",generation:1)==nil,
              AttachmentTarget(app:nil,stamp:stamp,focus:key,generation:1)==nil,
              target.request(app:id,stamp:stamp,focus:key,generation:2,token:groupToken)==nil,
              target.request(app:id,stamp:stamp,focus:"other",generation:1,token:groupToken)==nil,
              target.request(app:id,stamp:"other",focus:key,generation:1,token:groupToken)==nil,
              let groupPaste=target.request(app:id,stamp:stamp,focus:key,generation:1,token:groupToken)
        else{throw Problem("attachment target validation")}
        guard try await client.post(groupPaste)["ok"] as? Bool==true else{throw Problem("batch paste")}
        try await Task.sleep(nanoseconds:200_000_000)
        guard FileManager.default.fileExists(atPath:command+".mixed") else{throw Problem("mixed Cmd-V order")}
        print("Remote auto-paste delivered photos, document and H264 movie in order")
        _=try await client.post(["cmd":"resume","grant":grant])
        do{
            _=try await client.post(["cmd":"touch","id":id,"kind":"type","stamp":stamp,"focus":key,"text":"DO-NOT-REPLAY"])
            throw Problem("Unexpected mutation retry")
        }catch let e as Problem where e.localizedDescription.contains("连接已恢复"){}
        try await Task.sleep(nanoseconds:100_000_000)
        _=try await client.post(["cmd":"touch","id":id,"kind":"type","stamp":stamp,"focus":key,"text":"Hello连续中文输入检查一下🚀第2段没有丢失"])
        try await Task.sleep(nanoseconds:150_000_000)
        let geometry=try await client.post(["cmd":"live","id":id,"editor":key])
        guard let x=geometry["anchorX"] as? Double,let y=geometry["anchorY"] as? Double,
              (0...1).contains(x),(0...0.3).contains(y) else{throw Problem("keyboard geometry")}
        let stale=try await client.post(["cmd":"live","id":id,"editor":"old"])
        guard stale["anchorX"]==nil else{throw Problem("stale editor")}
        print("Remote caret geometry and focus isolation OK")
        _=try await client.post(["cmd":"touch","id":id,"kind":"selectAll","stamp":stamp,"focus":key])
        try await Task.sleep(nanoseconds:150_000_000)
        let copy=try await client.post(["cmd":"touch","id":id,"kind":"copy","stamp":stamp,"focus":key])
        guard copy["clipboard"] as? String=="Hello连续中文输入检查一下🚀第2段没有丢失" else{throw Problem("round trip")}
        print("Remote tap, typing and copy OK")
        let pw=try await client.post(["cmd":"touch","id":id,"kind":"tap","x":0.25,"y":0.91,"detectEditor":true,"secureKeyboard":true,"stamp":stamp])
        guard let secure=pw["focus"] as? String,secure.hasPrefix("secure:") else{throw Problem("secure focus")}
        let protected:Row=["cmd":"touch","id":id,"stamp":stamp,"focus":secure]
        for k in ["copy","pasteMac","paste","selectAll"]{
            do{
                _=try await client.post(protected.merging(["kind":k]){_,v in v})
                throw Problem("unexpected protected action")
            }catch let e as Problem where e.localizedDescription.contains("仅允许键盘输入"){}
        }
        for operation in [["kind":"type","text":"Test42x"],["kind":"delete"]]{
            _=try await client.post(protected.merging(operation){_,v in v})
            try await Task.sleep(nanoseconds:150_000_000)
        }
        guard FileManager.default.fileExists(atPath:command+".secure") else{throw Problem("masked test field did not receive keystrokes")}
        _=try await client.post(["cmd":"touch","id":id,"kind":"tap","x":0.25,"y":0.11,"detectEditor":true,"stamp":stamp])
        // The renewal above invalidated the old transfer receipts.
        let fresh=try await sender.file(client,clip)
        let late=try await sender.copyBatch(client,[fresh])
        guard let lateRequest=target.request(app:id,stamp:stamp,focus:key,generation:1,token:late["pasteToken"] as! String)
        else{throw Problem("late request")}
        do{
            _=try await client.post(lateRequest)
            throw Problem("accepted stale attachment")
        }catch let e as Problem where e.localizedDescription.contains("输入位置已改变"){}
        print("Remote auto-paste rejected stale field after upload")
        do{
            _=try await client.post(protected.merging(["kind":"type","text":"x"]){_,v in v})
            throw Problem("stale secure focus")
        }catch let e as Problem where e.localizedDescription.contains("输入位置已改变"){}
        print("Remote secure typing, deletion, copy refusal and focus change OK")
        client.stop()
        // Resize the same live window across rotations, including the measured
        // compact iPhone canvas. Verify the encoded aspect ratio and hit testing.
        var prior=stamp
        for (orientation,width,height) in [("portrait",540,960),("landscape",837,450),("portrait",450,905)] {
            let result=try await client.post(["cmd":"live","id":id,"fit":true,"layout":"virtual","fitW":width,"fitH":height,"stamp":prior])
            guard result["layout"] as? String=="virtual",let w=result["width"] as? Int,let h=result["height"] as? Int,
                  abs(w-width)<=2,abs(h-height)<=2,let adapted=result["stamp"] as? String else{throw Problem(orientation)}
            let phone=DecoderH264(layer)
            received=false
            phone.ready={received=true}
            try client.play(id,adapted,phone){}
            for _ in 0..<60 where !received{try await Task.sleep(nanoseconds:100_000_000)}
            guard received,layer.status != .failed else{throw Problem(orientation+" video")}
            guard let format=phone.testFormat else{throw Problem("video format")}
            let pixels=CMVideoFormatDescriptionGetDimensions(format)
            print("H264",orientation,w,h,pixels.width,pixels.height)
            guard pixels.width>=w*2,pixels.height>=h*2,
                  abs(Double(pixels.width)/Double(pixels.height)-Double(w)/Double(h))<0.01 else{throw Problem("scale")}
            if ProcessInfo.processInfo.environment["PALM_STEADY"] != nil && width==540{
                let original=client.quality
                for (quality,cap) in [(Quality.low,960),(.standard,1280),(.high,1920),(.retina,2880)]{
                    client.quality=quality
                    let test=DecoderH264(layer,keepLast:true)
                    received=false
                    test.ready={received=true}
                    try client.play(id,adapted,test){}
                    for _ in 0..<50 where !received{try await Task.sleep(nanoseconds:100_000_000)}
                    guard received,let result=test.testFormat else{throw Problem("quality switch")}
                    let actual=CMVideoFormatDescriptionGetDimensions(result)
                    guard actual.height==min(cap,Int(pixels.height)) else{throw Problem("resolution ceiling")}
                    print("Quality",quality.rawValue,test.dimensions)
                    _=try await client.post(["cmd":"live","id":id])
                }
                client.quality=original
            }
            let tap=try await client.post(["cmd":"touch","id":id,"kind":"tap","x":0.33,"y":60.0/Double(h),"detectEditor":true,"stamp":adapted])
            guard tap["focus"] as? String != nil else{throw Problem(orientation+" tap")}
            print("Remote",orientation,"field OK")
            client.stop()
            prior=adapted
        }
        let prepared=try await client.post(["cmd":"desktop","prepare":true,"profile":client.profile,"quality":client.quality.rawValue])
        guard let desktop=prepared["initial"] as? Row else{throw Problem("desktop geometry")}
        guard desktop["pid"] as? Int==0,let screenStamp=desktop["stamp"] as? String else{throw Problem("desktop")}
        let screen=DecoderH264(layer)
        received=false;screen.ready={received=true}
        try client.play("@desktop",screenStamp,screen){}
        for _ in 0..<60 where !received{try await Task.sleep(nanoseconds:100_000_000)}
        guard received,layer.status != .failed else{throw Problem("desktop video")}
        client.stop()
        let start=ProcessInfo.processInfo.systemUptime
        let back=try await client.post(["cmd":"open","id":id,"picture":true,"fast":true,"prepare":true,"profile":client.profile,"quality":client.quality.rawValue,"fitW":450,"fitH":905,"fitAspect":450.0/905.0])
        guard let first=back["initial"] as? Row,first["layout"] as? String=="virtual",first["window"] as? Int==original,
              first["stamp"] as? String != nil,first["preparedFit"] as? [Int]==[450,905] else{throw Problem("prepared return")}
        print("H264 prepared app ms",Int((ProcessInfo.processInfo.systemUptime-start)*1000))
        try await measureFrame(first,start,"desktop return")
        guard try await client.post(["cmd":"live","id":id])["stamp"] as? String==first["stamp"] as? String else{throw Problem("desktop return")}
        do{
            _=try await client.post(["cmd":"live","id":"@desktop"])
            throw Problem("desktop still accessible")
        }catch let e as Problem where e.localizedDescription.contains("403"){}
        print("H264 full desktop, return to app and revoked desktop stream OK")
        _=try await tablet.post(["cmd":"open","id":id,"picture":true])
        do{
            _=try await client.post(["cmd":"live","id":id])
            throw Problem("stale owner")
        }catch let e as Problem where e.localizedDescription.contains("控制权"){}
        _=try await client.post(["cmd":"probe"])
        _=try await tablet.post(["cmd":"leave"])
        print("Control transfer preserves authentication OK")
    }
}
