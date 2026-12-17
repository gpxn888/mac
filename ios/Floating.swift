import AVKit
import UIKit

final class VideoCanvas:UIView{
    override class var layerClass:AnyClass{AVSampleBufferDisplayLayer.self}
    var video:AVSampleBufferDisplayLayer{layer as! AVSampleBufferDisplayLayer}
    init(){
        super.init(frame:.zero)
        isUserInteractionEnabled=false
        var clock:CMTimebase?
        if CMTimebaseCreateWithSourceClock(allocator:kCFAllocatorDefault,sourceClock:CMClockGetHostTimeClock(),timebaseOut:&clock)==noErr,let clock{
            CMTimebaseSetTime(clock,time:CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(clock,rate:1)
            video.controlTimebase=clock
        }
    }
    required init?(coder:NSCoder){fatalError()}
}


// One video layer feeds both the interactive surface and system PiP.
@MainActor final class FloatingPlayer:NSObject,AVPictureInPictureControllerDelegate,AVPictureInPictureSampleBufferPlaybackDelegate {
    weak var desk:Desk?
    private var controller:AVPictureInPictureController?
    private var startTask:Task<Void,Never>?
    private var audioActive=false
    private var paused=false
    init(_ desk:Desk){self.desk=desk}
    func prepare(){
        guard controller==nil,let desk,desk.canvas.window != nil,
              AVPictureInPictureController.isPictureInPictureSupported() else{return}
        let source=AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:desk.layer,playbackDelegate:self)
        let pip=AVPictureInPictureController(contentSource:source)
        pip.delegate=self
        pip.requiresLinearPlayback=true
        controller=pip
    }
    func start(){
        guard let desk,desk.ready,!desk.inPiP else{return}
        prepare()
        guard let pip=controller else{desk.error="系统不支持画中画或视频尚未就绪";return}
        do{
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.moviePlayback,options:[])
            try session.setActive(true)
            audioActive=true
        }catch{desk.error="无法启用画中画音频会话";return}
        desk.focus="";paused=false;desk.inPiP=true
        startTask=Task{[weak self] in
            for _ in 0..<60{
                if Task.isCancelled{return}
                if pip.isPictureInPicturePossible{
                    pip.startPictureInPicture()
                    try? await Task.sleep(nanoseconds:3_000_000_000)
                    if Task.isCancelled || pip.isPictureInPictureActive{return}
                    break
                }
                try? await Task.sleep(nanoseconds:80_000_000)
            }
            self?.finish("画中画未就绪，请确认视频正在播放并检查系统设置")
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
        desk?.inPiP=false;desk?.pipPaused=false;desk?.pipStarted=false
        if let message{desk?.error=message}
        if UIApplication.shared.applicationState == .background{desk?.blankVideo()}
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ pip:AVPictureInPictureController){
        startTask?.cancel();desk?.pipStarted=true
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pip:AVPictureInPictureController){
        if pip===controller{finish(nil)}
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,failedToStartPictureInPictureWithError error:Error){
        if pip===controller{finish("画中画启动失败（\((error as NSError).code)）"+error.localizedDescription)}
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion:@escaping(Bool)->Void){
        completion(desk?.active != nil)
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
    func pictureInPictureController(_ pip:AVPictureInPictureController,skipByInterval interval:CMTime,completion:@escaping()->Void){completion()}
}
