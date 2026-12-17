import Cocoa
import ScreenCaptureKit
import VideoToolbox

// Length-prefixed Annex B access units. One process per authenticated window stream.
func word(_ n:Int)->Data{
 var v=UInt32(n).bigEndian
 return Data(bytes:&v,count:4)
}
let startCode=word(1)
func packet(_ sample:CMSampleBuffer){
 guard let buffer=sample.dataBuffer,let format=sample.formatDescription else{return}
 var bytes=Data()
 if let attrs=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[String:Any]],attrs.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool==true {}else{
  for i in 0...1{
   var ptr:UnsafePointer<UInt8>?,len=0
   if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:i,parameterSetPointerOut:&ptr,parameterSetSizeOut:&len,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)==noErr,let ptr=ptr{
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
 if !bytes.isEmpty {FileHandle.standardOutput.write(word(bytes.count)+bytes)}
}
final class Encoder:NSObject,SCStreamOutput,SCStreamDelegate{
 var encoder:VTCompressionSession?
 var stream:SCStream?
 func start(_ filter:SCContentFilter,_ frame:CGRect,_ maxSide:Int,_ fps:Int,_ rate:Int){
  let cfg=SCStreamConfiguration()
  let scale=min(CGFloat(filter.pointPixelScale),CGFloat(maxSide)/max(frame.width,frame.height))
  cfg.width=max(16,Int(frame.width*scale)/2*2)
  cfg.height=max(16,Int(frame.height*scale)/2*2)
  cfg.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
  cfg.minimumFrameInterval=CMTime(value:1,timescale:Int32(fps))
  cfg.queueDepth=3;cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true
  let normal=[kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:true]
  var realtime=normal
  if #available(macOS 12.0,*){realtime[kVTVideoEncoderSpecification_EnableLowLatencyRateControl]=true}
  for spec in [realtime,normal]{
  if VTCompressionSessionCreate(allocator:nil,width:Int32(cfg.width),height:Int32(cfg.height),codecType:kCMVideoCodecType_H264,encoderSpecification:spec as CFDictionary,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:{_,_,status,_,sample in
   if status==noErr,let sample=sample{packet(sample)}
  },refcon:nil,compressionSessionOut:&encoder)==noErr{break}
  }
  guard let enc=encoder else{exit(5)}
  let props:[CFString:Any]=[kVTCompressionPropertyKey_RealTime:true,kVTCompressionPropertyKey_AllowFrameReordering:false,kVTCompressionPropertyKey_ExpectedFrameRate:fps,kVTCompressionPropertyKey_MaxKeyFrameInterval:fps,kVTCompressionPropertyKey_AverageBitRate:rate]
  VTSessionSetProperties(enc,propertyDictionary:props as CFDictionary)
  VTSessionSetProperty(enc,key:kVTCompressionPropertyKey_MaxFrameDelayCount,value:1 as NSNumber)
  VTCompressionSessionPrepareToEncodeFrames(enc)
  FileHandle.standardOutput.write(word(cfg.width)+word(cfg.height))
  let capture=SCStream(filter:filter,configuration:cfg,delegate:self)
  stream=capture
  do{try capture.addStreamOutput(self,type:.screen,sampleHandlerQueue:DispatchQueue(label:"screen"))}catch{exit(6)}
  capture.startCapture{err in if err != nil{exit(7)}}
 }
 func stream(_ stream:SCStream,didStopWithError error:Error){exit(8)}
 func stream(_ stream:SCStream,didOutputSampleBuffer s:CMSampleBuffer,of type:SCStreamOutputType){
  guard let image=s.imageBuffer,let enc=encoder else{return}
  if let a=CMSampleBufferGetSampleAttachmentsArray(s,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],let n=a.first?[.status] as? Int,n != SCFrameStatus.complete.rawValue{return}
  VTCompressionSessionEncodeFrame(enc,imageBuffer:image,presentationTimeStamp:s.presentationTimeStamp,duration:.invalid,frameProperties:nil,sourceFrameRefcon:nil,infoFlagsOut:nil)
 }
}
_ = NSApplication.shared
let args=CommandLine.arguments.dropFirst().compactMap{Int($0)}
guard args.count==5,CGPreflightScreenCaptureAccess() else{exit(2)}
let encoder=Encoder()
SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){list,_ in
 if args[0]==0{
  guard let screen=list?.displays.first(where:{$0.displayID==UInt32(args[1]) && $0.displayID==CGMainDisplayID()}) else{exit(3)}
  encoder.start(SCContentFilter(display:screen,excludingWindows:[]),screen.frame,args[2],args[3],args[4])
  return
 }
 guard let w=list?.windows.first(where:{$0.windowID==args[1] && $0.owningApplication?.processID==Int32(args[0])}) else{exit(3)}
 encoder.start(SCContentFilter(desktopIndependentWindow:w),w.frame,args[2],args[3],args[4])
}
RunLoop.main.run()
