import AVFoundation

// The host writes one length-prefixed Annex B access unit per frame.
final class DecoderH264 {
    private var buffer=Data(), header=false
    private var format:CMVideoFormatDescription?
    var sound=false
    private var audio:DesktopAudio?
    private let layer:AVSampleBufferDisplayLayer
    private let marker=Data([0,0,0,1])
    var ready:(()->Void)?
    private var timed=false
    private var floor:Int64?
    private var delay = -1
    private(set) var dimensions=""
    private(set) var pulses=0
    func feedback()->Int {defer{delay = -1};return delay}
    init(_ layer:AVSampleBufferDisplayLayer,keepLast:Bool=false){
        self.layer=layer
        if keepLast && layer.status != .failed{layer.flush()}else{layer.flushAndRemoveImage()}
    }
    func feed(_ data:Data)->Bool{
        buffer.append(data)
        if !header {
            guard buffer.count>=8 else{return true}
            let dimensions=buffer.prefix(8).map{Int($0)}
            guard dimensions[0...1]==[0,0],dimensions[4]==0,dimensions[5]<=1 else{return false}
            timed=dimensions[5]==1
            let width=dimensions[2]*256+dimensions[3],height=dimensions[6]*256+dimensions[7]
            guard width>0,height>0 else{return false}
            self.dimensions="\(width) × \(height)"
            buffer.removeFirst(8);header=true
        }
        while buffer.count>=4 {
            let n=buffer.prefix(4).reduce(0){$0*256+Int($1)}
            if n==0{buffer.removeFirst(4);pulses+=1;continue}
            if n>=0x80000000{
                let count=n-0x80000000
                guard sound,count>0,count<=65536,count%2==0 else{return false}
                guard buffer.count>=count+4 else{break}
                if audio==nil{audio=DesktopAudio()}
                audio?.play(Data(buffer.dropFirst(4).prefix(count)))
                buffer.removeFirst(count+4);continue
            }
            guard n>4,n<=8_388_608 else{return false}
            let prefix=timed ? 12:4
            guard buffer.count>=prefix+n else{break}
            if timed{
                let stamp=buffer.dropFirst(4).prefix(8).reduce(UInt64(0)){($0<<8)|UInt64($1)}
                guard stamp<=UInt64(Int64.max) else{return false}
                let offset=Int64(DispatchTime.now().uptimeNanoseconds/1_000_000)-Int64(stamp)
                let baseline=min(floor ?? offset,offset)
                floor=baseline
                delay=max(delay,Int(min(10_000,offset &- baseline)))
            }
            let packet=Data(buffer.dropFirst(prefix).prefix(n))
            buffer.removeFirst(prefix+n)
            guard decode(packet) else{return false}
        }
        return true
    }
    func decode(_ bytes:Data)->Bool{
        var offset=4,sps=Data(),pps=Data(),payload=Data()
        guard bytes.starts(with:marker) else{return false}
        while offset<bytes.count {
            let end=bytes.range(of:marker,in:offset..<bytes.count)?.lowerBound ?? bytes.count
            guard end>offset else{return false}
            let unit=bytes[offset..<end]
            switch bytes[offset]&31 {
            case 7:sps=Data(unit)
            case 8:pps=Data(unit)
            default:
                var count=UInt32(unit.count).bigEndian
                payload.append(Data(bytes:&count,count:4));payload.append(unit)
            }
            offset=end+4
        }
        if !sps.isEmpty && !pps.isEmpty {
            let status=sps.withUnsafeBytes{a in pps.withUnsafeBytes{b in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator:nil,parameterSetCount:2,
                    parameterSetPointers:[a.bindMemory(to:UInt8.self).baseAddress!,b.bindMemory(to:UInt8.self).baseAddress!],
                    parameterSetSizes:[a.count,b.count],nalUnitHeaderLength:4,formatDescriptionOut:&format)
            }}
            guard status==0 else{return false}
        }
        var block:CMBlockBuffer?, sample:CMSampleBuffer?
        let n=payload.count
        guard let format,n>0,CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:n,blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:n,flags:0,blockBufferOut:&block)==0,let block else{return false}
        let status=payload.withUnsafeBytes{CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block,offsetIntoDestination:0,dataLength:n)}
        var timing=CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:CMClockGetTime(CMClockGetHostTimeClock()),decodeTimeStamp:.invalid)
        guard status==0,CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:[n],sampleBufferOut:&sample)==0,let sample,
              let attachments=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:true) as? [NSMutableDictionary] else{return false}
        attachments.first?[kCMSampleAttachmentKey_DisplayImmediately]=true
        layer.enqueue(sample)
        if layer.status == .failed{return false}
        ready?();ready=nil
        return true
    }
}

// Mono 24 kHz signed PCM, opt-in only. Bound the queue during link stalls.
private final class DesktopAudio {
    private let engine=AVAudioEngine(),player=AVAudioPlayerNode()
    private let format=AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    private var pending=0
    init(){
        engine.attach(player);engine.connect(player,to:engine.mainMixerNode,format:format)
        do{try engine.start();player.play()}catch{engine.stop()}
    }
    func play(_ data:Data){
        guard engine.isRunning,pending<4800,
              let chunk=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(data.count/2)),
              let dst=chunk.floatChannelData?[0] else{return}
        let n=data.count/2
        for i in 0..<n{dst[i]=Float(Int16(bitPattern:UInt16(data[2*i]) | UInt16(data[2*i+1])<<8))/32768}
        chunk.frameLength=AVAudioFrameCount(n)
        pending+=n
        player.scheduleBuffer(chunk,completionCallbackType:.dataPlayedBack){[weak self] _ in
            DispatchQueue.main.async{[weak self] in self?.pending-=n}
        }
    }
    deinit{engine.stop()}
}
