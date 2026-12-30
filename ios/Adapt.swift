import UIKit

extension Desk {
    func iconFor(_ id:String){
        guard icons[id]==nil,let client=link else{return}
        wanted.insert(id)
        guard iconJob==nil else{return}
        iconJob=Task{
            defer{if link===client{iconJob=nil}}
            try? await Task.sleep(nanoseconds:50_000_000)
            while !wanted.isEmpty && link===client && !Task.isCancelled {
                if !atHome{wanted.removeAll();break}
                let batch=Array(wanted.prefix(10))
                wanted.subtract(batch)
                guard let r=try? await client.post(["cmd":"icons","ids":batch]),
                      link===client,let data=r["icons"] as? [String:String] else{continue}
                var files=[String:Data](),loaded=[String:UIImage]()
                for (key,value) in data where batch.contains(key){
                    guard let version=iconVersions[key],let bytes=Data(base64Encoded:value),
                          let image=UIImage(data:bytes) else{continue}
                    files[version]=bytes;loaded[key]=image
                }
                icons.merge(loaded){_,v in v}
                await iconCache.store(client.pin,files)
            }
        }
    }

    func fitSize()->(width:Int,height:Int){
        let ratio=Double(viewport.width/viewport.height)
        // A 2x Mac window at 1.3x the viewport supplies 2.6 pixels per point
        // on 3x phones. Keep the previous layout for lower caps and 2x screens.
        let scale=canvas.window?.screen.scale ?? UIScreen.main.scale
        let fitScale:CGFloat=scale>=3 && (quality == .auto || quality == .retina) ? 1.30:1.12
        let width=min(1700,max(440,Int(viewport.width*fitScale),Int(410*ratio)))
        let height=min(1440,max(380,Int(Double(width)/ratio)))
        return (width,height)
    }

    func frame(_ client:Link,_ id:String) async throws -> Row {
        var request:Row=["cmd":"live","id":id]
        if let decoder=client.decoder{
            let delay=decoder.feedback()
            if delay>=0{request["videoDelay"]=delay;request["videoStamp"]=stamp}
        }
        if !focus.isEmpty{request["editor"]=focus}
        let g=ticket
        var r:Row
        if let initial=openingFrame{openingFrame=nil;r=initial}
        else{r=try await client.post(request)}
        guard id != "@desktop",!parked,UIApplication.shared.applicationState == .active,g==ticket,!Task.isCancelled,r["childWindow"] as? Bool != true,!menu,focus.isEmpty,
              let win=r["window"] as? Int,viewport.width>100,viewport.height>100 else{return r}
        let layout=r["layout"] as? String ?? "original"
        let key="\(win)-\(Int(viewport.width))-\(Int(viewport.height))-\(autoFit)"
        if key==fitKey && !(wasVirtual && layout=="original"){return r}
        let ratio=Double(viewport.width/viewport.height)
        if !autoFit {
            if layout != "original"{ready=false;client.stop();r=try await client.post(["cmd":"live","id":id,"fit":false])}
            fitKey=key;wasVirtual=false
            return r
        }
        func resize(_ width:Int,_ height:Int,_ stamp:String) async throws -> Row {
            try await client.post(["cmd":"live","id":id,"fit":true,"layout":"virtual",
                                   "fitW":width,"fitH":height,"stamp":stamp])
        }
        let (width,height)=fitSize()
        guard let stamp=r["stamp"] as? String else{return r}
        do{
            if r["preparedFit"] as? [Int] != [width,height]{
                ready=false;client.stop()
                r=try await resize(width,height,stamp)
            }else if layout != "virtual"{
                fitKey=key;wasVirtual=false;return r
            }
            if r["fitExtended"] as? Bool==true{fitKey=key;wasVirtual=r["layout"] as? String=="virtual";return r}
            // Some apps impose a minimum width. Extend the canvas to match it.
            if ticket==g,!Task.isCancelled,r["window"] as? Int==win,
               let w=r["width"] as? Double,let h=r["height"] as? Double,
               let next=r["stamp"] as? String,w>Double(width)+8,w<=1440,
               h+12<min(1900,w/ratio){
                r=try await resize(Int(w),min(1900,Int(w/ratio)),next)
            }else if ticket==g,!Task.isCancelled,r["window"] as? Int==win,
                     let w=r["width"] as? Double,let h=r["height"] as? Double,
                     let next=r["stamp"] as? String,h>Double(height)+8,w+12<min(1840,h*ratio){
                r=try await resize(min(1840,Int(h*ratio)),Int(min(h,1900)),next)
            }
        }catch let problem as Problem where problem.localizedDescription.contains("不支持此次调整"){
            r=try await client.post(request)
        }
        if ticket==g{fitKey=key;wasVirtual=r["layout"] as? String=="virtual"}
        return r
    }
}
