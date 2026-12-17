import AVFoundation

// The host writes one length-prefixed Annex B access unit per frame.
final class DecoderH264 {
    private var buffer=Data(), header=false
    private var format:CMVideoFormatDescription?
    private let layer:AVSampleBufferDisplayLayer
    private let marker=Data([0,0,0,1])
    var ready:(()->Void)?
    init(_ layer:AVSampleBufferDisplayLayer){self.layer=layer;layer.flushAndRemoveImage()}
    func feed(_ data:Data)->Bool{
        buffer.append(data)
        if !header {
            guard buffer.count>=8 else{return true}
            let dimensions=buffer.prefix(8).map{Int($0)}
            guard dimensions[0...1]==[0,0],dimensions[4...5]==[0,0] else{return false}
            buffer.removeFirst(8);header=true
        }
        while buffer.count>=4 {
            let n=buffer.prefix(4).reduce(0){$0*256+Int($1)}
            guard n>4,n<=8_388_608 else{return false}
            guard buffer.count>=4+n else{break}
            let packet=Data(buffer.dropFirst(4).prefix(n))
            buffer.removeFirst(4+n)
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
