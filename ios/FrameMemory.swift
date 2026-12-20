import UIKit
import AVFoundation
import VideoToolbox

// Session-local only. A still must never enter the PiP renderer or enable input.
@MainActor final class FrameMemory {
    private struct Entry {
        let key:String,image:UIImage,cost:Int,expires:TimeInterval
    }
    private var entries=[Entry]()
    private let budget=40*1024*1024
    private var now:TimeInterval{ProcessInfo.processInfo.systemUptime}
    func clear(){entries.removeAll()}
    func remove(_ key:String){entries.removeAll{$0.key==key}}
    func get(_ key:String)->UIImage?{
        let time=now
        entries.removeAll{$0.expires<=time}
        return entries.first{$0.key==key}?.image
    }
    func store(_ key:String,layer:AVSampleBufferDisplayLayer){
        guard #available(iOS 17.4,*),let pixel=layer.sampleBufferRenderer.displayedPixelBuffer() else{return}
        var cg:CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixel,options:nil,imageOut:&cg)==noErr,let cg else{return}
        let cost=cg.bytesPerRow*cg.height
        guard cost<=budget else{return}
        remove(key)
        entries.append(Entry(key:key,image:UIImage(cgImage:cg),cost:cost,expires:now+75))
        while entries.count>3 || entries.reduce(0,{$0+$1.cost})>budget{entries.removeFirst()}
    }
}

extension Desk {
    var displayedKey:String?{
        if desktop{return "@desktop"}
        guard let row=currentTarget,let slot=RunningSlot(row),slot.app==active?.id,slot.window>0 else{return nil}
        return slot.key
    }
    func cacheKey(_ item:AppItem,_ pid:Int?,_ window:Int?)->String?{
        if item.id=="@desktop"{return item.id}
        if let pid,let window,window>0{return RunningSlot(["id":item.id,"pid":pid,"window":window])?.key}
        guard let slots=instances[item.id],slots.count==1,let slot=slots.first,slot.window>0,
              pid==nil || pid==slot.pid else{return nil}
        return slot.key
    }
    func rememberFrame(){
        guard !desktop || screenID==desktopScreens.first,ready,!needsProbe,!parked,let key=displayedKey else{return}
        guard !secureInput,!childWindow,!inPiP,!menu,UIApplication.shared.isProtectedDataAvailable else{
            frames.remove(key);return
        }
        frames.store(key,layer:layer)
    }
    func purgeFrames(){
        frames.clear();preview=nil;previewKey=nil
    }
}
