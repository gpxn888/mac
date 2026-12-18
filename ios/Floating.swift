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
    private var starting=false
    private var restoring=false
    private var attemptTicket:Int?
    func setEnabled(_ value:Bool){
        guard let desk else{return}
        desk.pipEnabled=value
        if !DeviceCheck.enabled{UserDefaults.standard.set(value,forKey:"automaticPiP")}
        if value{
            if desk.ready{start()}
        }else{
            stop()
            if desk.parked{desk.leaveWindow()}
        }
    }
    func presentIfNeeded(){
        guard let desk,desk.pipEnabled,desk.ready,!desk.inPiP,UIApplication.shared.applicationState == .active else{return}
        if attemptTicket != desk.ticket{start()}else{arm()}
    }
    func arm(){
        guard let desk,desk.pipEnabled,desk.ready else{return}
        prepare()
        guard let controller else{return}
        controller.canStartPictureInPictureAutomaticallyFromInline=true
        if !audioActive{try? activateAudio()}
    }
    private func activateAudio()throws{
        guard !audioActive else{return}
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playback,mode:.moviePlayback,options:[])
        try session.setActive(true)
        audioActive=true
    }
    init(_ desk:Desk){self.desk=desk}
    func prepare(){
        guard controller==nil,let desk,desk.canvas.window != nil,
              AVPictureInPictureController.isPictureInPictureSupported() else{return}
        let source=AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:desk.layer,playbackDelegate:self)
        let pip=AVPictureInPictureController(contentSource:source)
        pip.delegate=self
        pip.canStartPictureInPictureAutomaticallyFromInline=desk.pipEnabled
        pip.requiresLinearPlayback=true
        controller=pip
    }
    func start(){
        guard let desk,desk.ready,!desk.inPiP else{return}
        prepare()
        attemptTicket=desk.ticket
        guard let pip=controller else{finish("系统不支持画中画或视频尚未就绪");return}
        pip.canStartPictureInPictureAutomaticallyFromInline=desk.pipEnabled
        do{try activateAudio()}catch{finish("无法启用画中画音频会话");return}
        desk.focus="";paused=false;desk.inPiP=true
        startTask=Task{[weak self] in
            // Audio category changes can briefly leave AVKit's platform adapter
            // prohibited even after isPictureInPicturePossible first returns true.
            // Wait for a stable signal. Retry only if AVKit silently ignored start.
            var stable=0,attempts=0
            for _ in 0..<80{
                try? await Task.sleep(nanoseconds:100_000_000)
                guard !Task.isCancelled,self?.controller===pip,!pip.isPictureInPictureActive else{return}
                if self?.starting==true{continue}
                stable=pip.isPictureInPicturePossible ? stable+1:0
                if stable>=3 && attempts<3 {
                    attempts+=1
                    stable = -6
                    pip.startPictureInPicture()
                }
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
        controller?.delegate=nil;controller=nil;paused=false;starting=false
        desk?.inPiP=false;desk?.pipPaused=false;desk?.pipStarted=false
        restoring=false
        if let message{
            desk?.error=message
            if desk?.parked==true{desk?.leaveWindow()}
        }
        if UIApplication.shared.applicationState == .background{desk?.blankVideo()}
    }
    func pictureInPictureControllerWillStartPictureInPicture(_ pip:AVPictureInPictureController){
        if pip===controller{starting=true;desk?.inPiP=true}
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ pip:AVPictureInPictureController){
        guard pip===controller else{return}
        startTask?.cancel();desk?.pipStarted=true
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pip:AVPictureInPictureController){
        guard pip===controller else{return}
        if restoring{
            finish(nil)
            arm()
        }else{
            // The system close button stops automatic floating as well.
            setEnabled(false)
        }
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,failedToStartPictureInPictureWithError error:Error){
        if pip===controller{finish("画中画启动失败（\((error as NSError).code)）"+error.localizedDescription)}
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion:@escaping(Bool)->Void){
        guard pip===controller,let desk,desk.active != nil else{completion(false);return}
        restoring=true
        desk.parked=false
        completion(true)
    }
    func pictureInPictureController(_ pip:AVPictureInPictureController,setPlaying playing:Bool){
        guard pip===controller else{return}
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
