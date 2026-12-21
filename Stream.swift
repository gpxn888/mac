import Cocoa
import ScreenCaptureKit
import VideoToolbox

// Length-prefixed Annex B access units. One process per authenticated window stream.
func word(_ n:Int)->Data{
 var v=UInt32(n).bigEndian
 return Data(bytes:&v,count:4)
}
let startCode=word(1)
let wantsAudio=CommandLine.arguments.contains("--audio")
let adaptive=CommandLine.arguments.contains("--adaptive")
let wantsHEVC=CommandLine.arguments.contains("--hevc")
// A still ScreenCaptureKit window can go indefinitely without a frame.
// Zero-length records carry no timestamp and never split a video packet.
let bounded=CommandLine.arguments.contains("--bounded")
let writeLock=NSLock()
var lastPacket:TimeInterval=0
func sendRecord(_ data:Data){
 writeLock.lock();defer{writeLock.unlock()}
 FileHandle.standardOutput.write(data)
 lastPacket=ProcessInfo.processInfo.systemUptime
}
let heartbeat=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"video.keepalive"))
if CommandLine.arguments.contains("--heartbeat"){
 heartbeat.schedule(deadline:.now()+3,repeating:2)
 heartbeat.setEventHandler{
  writeLock.lock();defer{writeLock.unlock()}
  if lastPacket>0,ProcessInfo.processInfo.systemUptime-lastPacket>=3{
   FileHandle.standardOutput.write(word(0))
   lastPacket=ProcessInfo.processInfo.systemUptime
  }
 }
 heartbeat.resume()
}
func packet(_ sample:CMSampleBuffer){
 guard let buffer=sample.dataBuffer,let format=sample.formatDescription else{return}
 var bytes=Data()
 if let attrs=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[String:Any]],attrs.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool==true {}else{
  let hevc=CMFormatDescriptionGetMediaSubType(format)==kCMVideoCodecType_HEVC
  for i in 0..<(hevc ? 3:2){
   var ptr:UnsafePointer<UInt8>?,len=0
   let status=hevc ?
    CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format,parameterSetIndex:i,parameterSetPointerOut:&ptr,parameterSetSizeOut:&len,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil) :
    CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:i,parameterSetPointerOut:&ptr,parameterSetSizeOut:&len,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)
   if status==noErr,let ptr=ptr{
    bytes.append(startCode);bytes.append(ptr,count:len)
   }
  }
 }
 let len=CMBlockBufferGetDataLength(buffer)
 var raw=[UInt8](repeating:0,count:len)
 guard CMBlockBufferCopyDataBytes(buffer,atOffset:0,dataLength:len,destination:&raw)==noErr else{return}
 var off=0
 while off+4<=len{
  let n=raw[off..<off+4].reduce(0){$0*256+Int($1)};off+=4
  guard n>0,off+n<=len else{return}
  bytes.append(startCode);bytes.append(contentsOf:raw[off..<off+n]);off+=n
 }
 if !bytes.isEmpty {
  var header=word(bytes.count)
  if adaptive{
   var now=UInt64(DispatchTime.now().uptimeNanoseconds/1000000).bigEndian
   header.append(Data(bytes:&now,count:8))
  }
  sendRecord(header+bytes)
 }
}
final class Encoder:NSObject,SCStreamOutput,SCStreamDelegate{
 private let matte=CGColor(gray:0.96,alpha:1)
 var encoder:VTCompressionSession?
 var stream:SCStream?
 let queue=DispatchQueue(label:"screen")
 var latest:CVPixelBuffer?
 var serial=0
 var rateLimit=0
 var previous:Double=0
 var lastPTS=CMTime.zero
 func tune(_ rate:Int){
  guard let enc=encoder else{return}
  rateLimit=rate
  VTSessionSetProperty(enc,key:kVTCompressionPropertyKey_AverageBitRate,value:rate as NSNumber)
 }
 // Even after the initial frame, VideoToolbox may buffer an entire scroll
 // burst. A static window gives us no next frame to release the last edit.
 func submit(_ enc:VTCompressionSession,_ image:CVPixelBuffer,_ stamp:CMTime,_ options:CFDictionary?=nil){
  let result=VTCompressionSessionEncodeFrame(enc,imageBuffer:image,presentationTimeStamp:stamp,duration:.invalid,frameProperties:options,sourceFrameRefcon:nil,infoFlagsOut:nil)
  if result==kVTVideoEncoderMalfunctionErr || result==kVTVideoEncoderNotAvailableNowErr{exit(9)}
  if result==noErr && VTCompressionSessionCompleteFrames(enc,untilPresentationTimeStamp:stamp) != noErr{exit(9)}
 }
 func refine(_ version:Int){
  guard serial==version,let image=latest,let enc=encoder else{return}
  latest=nil
  let boost=bounded ? rateLimit:max(rateLimit,6000000)
  VTSessionSetProperty(enc,key:kVTCompressionPropertyKey_AverageBitRate,value:boost as NSNumber)
  let opts=[kVTEncodeFrameOptionKey_ForceKeyFrame:true] as CFDictionary
  let stamp=CMTimeAdd(lastPTS,CMTime(value:1,timescale:1000))
  submit(enc,image,stamp,opts)
  tune(rateLimit)
 }
 func start(_ filter:SCContentFilter,_ frame:CGRect,_ maxSide:Int,_ fps:Int,_ rate:Int,source:CGRect?=nil){
  let cfg=SCStreamConfiguration()
  if let source{
   cfg.sourceRect=source
   cfg.backgroundColor=matte
   if #available(macOS 14.2,*){cfg.includeChildWindows=true}
  }
  let scale=min(CGFloat(filter.pointPixelScale),CGFloat(maxSide)/max(frame.width,frame.height))
  if wantsAudio{cfg.capturesAudio=true;cfg.sampleRate=24000;cfg.channelCount=1}
  cfg.width=max(16,Int(frame.width*scale)/2*2)
  cfg.height=max(16,Int(frame.height*scale)/2*2)
  cfg.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
  cfg.minimumFrameInterval=CMTime(value:1,timescale:Int32(fps))
  cfg.queueDepth=3;cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true
  // Low-latency rate control can create successfully but fail every frame
  // with -12912/-12915. Use the real-time session properties below instead.
  let hardware = !CommandLine.arguments.contains("--software")
  // Software HEVC can take several frame intervals per sample. Negotiate
  // H.264 before sending the header when hardware HEVC isn't available.
  let codecs = wantsHEVC && hardware ? [kCMVideoCodecType_HEVC,kCMVideoCodecType_H264]:[kCMVideoCodecType_H264]
  var hevc=false
  for codec in codecs{
  let spec=codec==kCMVideoCodecType_HEVC ?
    [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder:true] :
    [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:hardware]
  if VTCompressionSessionCreate(allocator:nil,width:Int32(cfg.width),height:Int32(cfg.height),codecType:codec,encoderSpecification:spec as CFDictionary,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:{_,_,status,_,sample in
   if status==kVTVideoEncoderMalfunctionErr || status==kVTVideoEncoderNotAvailableNowErr{exit(9)}
   if status==noErr,let sample=sample{packet(sample)}
  },refcon:nil,compressionSessionOut:&encoder)==noErr{hevc=codec==kCMVideoCodecType_HEVC;break}
  }
  guard let enc=encoder else{exit(hardware ? 9:5)}
  let props:[CFString:Any]=[kVTCompressionPropertyKey_RealTime:true,kVTCompressionPropertyKey_AllowFrameReordering:false,kVTCompressionPropertyKey_ExpectedFrameRate:fps,kVTCompressionPropertyKey_MaxKeyFrameInterval:fps,kVTCompressionPropertyKey_AverageBitRate:rate]
  VTSessionSetProperties(enc,propertyDictionary:props as CFDictionary)
  VTSessionSetProperty(enc,key:kVTCompressionPropertyKey_MaxFrameDelayCount,value:1 as NSNumber)
  guard VTCompressionSessionPrepareToEncodeFrames(enc)==noErr else{exit(9)}
  rateLimit=rate
  FileHandle.standardOutput.write(word(cfg.width+(hevc ? 65536:0))+word(cfg.height+(adaptive ? 65536:0)))
  if adaptive{
   DispatchQueue.global().async{[weak self] in
    while let line=readLine(),let rate=Int(line){
     self?.queue.async{[weak self] in self?.tune(max(600000,min(12000000,rate)))}
    }
   }
  }
  let capture=SCStream(filter:filter,configuration:cfg,delegate:self)
  stream=capture
  do{
   if wantsAudio{try capture.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)}
   try capture.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)}catch{exit(6)}
  capture.startCapture{err in if err != nil{exit(7)}}
 }
 func stream(_ stream:SCStream,didStopWithError error:Error){exit(8)}
 func stream(_ stream:SCStream,didOutputSampleBuffer s:CMSampleBuffer,of type:SCStreamOutputType){
  if type == .audio{
   guard wantsAudio,let fmt=s.formatDescription,let info=CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
         info.mFormatID==kAudioFormatLinearPCM,info.mSampleRate==24000,info.mChannelsPerFrame==1,
         info.mBitsPerChannel==32,info.mFormatFlags & kAudioFormatFlagIsFloat != 0,
         let block=s.dataBuffer,s.numSamples>0,s.numSamples<=32768 else{return}
   var samples=[Float](repeating:0,count:s.numSamples)
   let result=samples.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:$0.count,destination:$0.baseAddress!)}
   guard result==noErr else{return}
   let pcm=samples.map{Int16(max(-1,min(1,$0))*32767).littleEndian}
   let bytes=pcm.withUnsafeBytes{Data($0)}
   sendRecord(word(0x80000000+bytes.count)+bytes)
   return
  }
  guard let image=s.imageBuffer,let enc=encoder else{return}
  if let a=CMSampleBufferGetSampleAttachmentsArray(s,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],let n=a.first?[.status] as? Int,n != SCFrameStatus.complete.rawValue{return}
  if adaptive{
   latest=image;serial+=1
   let current=serial
   queue.asyncAfter(deadline:.now()+0.48){[weak self] in self?.refine(current)}
   let seconds=s.presentationTimeStamp.seconds
   let limit=rateLimit<1600000 ? 12.0:rateLimit<3000000 ? 18.0:60.0
   if seconds-previous < 0.97/limit{return}
   previous=seconds;lastPTS=s.presentationTimeStamp
  }
  submit(enc,image,s.presentationTimeStamp)
 }
}
_ = NSApplication.shared
// Start loading the process during AX layout. Even the window lookup waits
// for the host to confirm the final target. EOF cancels an abandoned open.
if CommandLine.arguments.contains("--wait-layout"),readLine() != "ready"{exit(0)}
let args=CommandLine.arguments.dropFirst().compactMap{Int($0)}
guard args.count==5,CGPreflightScreenCaptureAccess() else{exit(2)}
let encoder=Encoder()
SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){list,_ in
 if args[0]==0{
  guard let screen=list?.displays.first(where:{$0.displayID==UInt32(args[1]) && ($0.displayID==CGMainDisplayID() || CGDisplayVendorNumber($0.displayID) != 19527)}) else{exit(3)}
  encoder.start(SCContentFilter(display:screen,excludingWindows:[]),screen.frame,args[2],args[3],args[4])
  return
 }
 guard let w=list?.windows.first(where:{$0.windowID==args[1] && $0.owningApplication?.processID==Int32(args[0])}) else{exit(3)}
 // Keep popovers, sheets and floating panels in their original positions.
 // Restrict capture to the selected process and crop in display-local points.
 if CommandLine.arguments.contains("--app-ui"),let app=w.owningApplication,
    let screen=list?.displays.first(where:{$0.frame.contains(w.frame)}){
  let filter=SCContentFilter(display:screen,including:[app],exceptingWindows:[])
  let crop=w.frame.offsetBy(dx:-screen.frame.minX,dy:-screen.frame.minY)
  encoder.start(filter,w.frame,args[2],args[3],args[4],source:crop)
  return
 }
 encoder.start(SCContentFilter(desktopIndependentWindow:w),w.frame,args[2],args[3],args[4])
}
RunLoop.main.run()
