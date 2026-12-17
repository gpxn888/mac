import AVKit
import SwiftUI

// One video layer feeds both the interactive surface and system PiP.
@MainActor final class FloatingPlayer:NSObject,AVPictureInPictureControllerDelegate,AVPictureInPictureSampleBufferPlaybackDelegate {
    weak var desk:Desk?
    private var controller:AVPictureInPictureController?
    private var startTask:Task<Void,Never>?
    private var audioActive=false
    private var paused=false
    init(_ desk:Desk){self.desk=desk}
    func start(){
        guard let desk,desk.ready,!desk.inPiP else{return}
        guard AVPictureInPictureController.isPictureInPictureSupported() else{
            desk.error="此设备不支持系统画中画，可以使用应用内小窗";return
        }
        if controller==nil{
            let source=AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:desk.layer,playbackDelegate:self)
            let pip=AVPictureInPictureController(contentSource:source)
            pip.delegate=self
            pip.requiresLinearPlayback=true
            controller=pip
        }
        guard let pip=controller else{return}
        do{
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.moviePlayback,options:[.mixWithOthers])
            try session.setActive(true)
            audioActive=true
        }catch{desk.error="系统未允许开启画中画，请使用应用内小窗";return}
        desk.focus="";paused=false;desk.inPiP=true
        startTask=Task{[weak self] in
            for _ in 0..<25{
                if Task.isCancelled{return}
                if pip.isPictureInPicturePossible{
                    pip.startPictureInPicture()
                    try? await Task.sleep(nanoseconds:3_000_000_000)
                    if Task.isCancelled || pip.isPictureInPictureActive{return}
                    break
                }
                try? await Task.sleep(nanoseconds:80_000_000)
            }
            self?.finish("画中画暂不可用，请使用应用内小窗")
        }
    }
    func stop(){
        if controller?.isPictureInPictureActive==true{controller?.stopPictureInPicture()}
        finish(nil)
    }
    private func finish(_ message:String?){
        startTask?.cancel();startTask=nil
        if audioActive{
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            audioActive=false
        }
        controller?.delegate=nil;controller=nil;paused=false
        desk?.inPiP=false;desk?.pipPaused=false
        if let message{desk?.error=message}
        if UIApplication.shared.applicationState == .background{desk?.blankVideo()}
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pip:AVPictureInPictureController){
        if pip===controller{finish(nil)}
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,failedToStartPictureInPictureWithError error:Error){
        if pip===controller{finish("无法开启画中画，请使用应用内小窗")}
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion:@escaping(Bool)->Void){
        desk?.small=false;completion(desk?.active != nil)
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,setPlaying playing:Bool){
        paused = !playing;desk?.pipPaused=paused
        if paused{desk?.link?.stop();desk?.ready=false}
        pip.invalidatePlaybackState()
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ pip:AVPictureInPictureController)->CMTimeRange{
        CMTimeRange(start:.zero,duration:.positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ pip:AVPictureInPictureController)->Bool{paused}
    func pictureInPictureController(_ pip:AVPictureInPictureController,didTransitionToRenderSize size:CMVideoDimensions){}
    func pictureInPictureController(_ pip:AVPictureInPictureController,skipByInterval interval:CMTime,completionHandler completion:@escaping()->Void){completion()}
}

// Drag by the title bar. The remote window itself keeps its touch gestures.
struct SmallWindow:View{
    @ObservedObject var desk:Desk
    @State private var position=CGPoint(x:1,y:1)
    @GestureState private var delta=CGSize.zero
    var body:some View{
        GeometryReader{geo in
            let w=min(geo.size.width*0.64,320)
            let h=min(geo.size.height*0.58,max(110,w/max(0.2,desk.aspect)))
            let x=max(0,geo.size.width-w-24),y=max(0,geo.size.height-h-68)
            VStack(spacing:0){
                HStack(spacing:4){
                    Button{desk.home()}label:{Image(systemName:"xmark").frame(width:44,height:44)}
                    Text(desk.active?.name ?? "掌桌").font(.subheadline.bold()).lineLimit(1)
                        .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                        .gesture(DragGesture().updating($delta){g,d,_ in d=g.translation}.onEnded{g in
                            position.x=min(1,max(0,position.x+g.translation.width/max(1,x)))
                            position.y=min(1,max(0,position.y+g.translation.height/max(1,y)))
                        })
                    Button{desk.small=false}label:{Image(systemName:"arrow.up.left.and.arrow.down.right").frame(width:44,height:44)}
                }
                Surface(desk:desk).frame(height:h)
            }
            .frame(width:w).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
            .clipShape(RoundedRectangle(cornerRadius:20)).shadow(color:.black.opacity(0.24),radius:12,y:5)
            .position(x:w/2+12+min(x,max(0,x*position.x+delta.width)),y:h/2+34+min(y,max(0,y*position.y+delta.height)))
        }
    }
}
