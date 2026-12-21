"""Exercise the real VideoToolbox path with one synthetic sample and no display."""
from pathlib import Path
import struct
import subprocess as sp
import tempfile

source = Path("Stream.swift").read_text()
source = source[:source.index(" func start(")] + """
 func once(){
  let cfg=SCStreamConfiguration()
  cfg.width=940
  cfg.height=1760
  let fps=45,rate=24000000
""" + source[source.index("  let hardware ="):source.index("  let capture=SCStream")] + """
  var buffer:CVPixelBuffer?
  precondition(CVPixelBufferCreate(nil,cfg.width,cfg.height,
   kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
   [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,&buffer)==0)
  let image=buffer!
  CVPixelBufferLockBaseAddress(image,[])
  for plane in 0..<2{
   memset(CVPixelBufferGetBaseAddressOfPlane(image,plane)!,plane==0 ? 16:128,
    CVPixelBufferGetBytesPerRowOfPlane(image,plane)*CVPixelBufferGetHeightOfPlane(image,plane))
  }
  CVPixelBufferUnlockBaseAddress(image,[])
  let stamp=CMTime(value:1,timescale:45)
""" + source[source.index("  let result=VTCompressionSessionEncodeFrame"):source.index("_ = NSApplication.shared")].replace("s.presentationTimeStamp","stamp") + """
let encoder=Encoder()
encoder.once()
"""
with tempfile.TemporaryDirectory() as folder:
    main = Path(folder)/"main.swift"
    exe = main.with_suffix("")
    main.write_text(source)
    sp.run(["swiftc",main,"-o",exe],check=True)
    for args in ([],["--software"],["--adaptive","--hevc"]):
        data=sp.check_output([exe,*args],stdin=sp.DEVNULL,timeout=10)
        w,h,size=struct.unpack(">III",data[:12])
        offset=20 if "--adaptive" in args else 12
        assert (w&65535,h&65535)==(940,1760)
        assert size==len(data)-offset and data[offset:offset+4]==b"\0\0\0\1"
        print("Single frame",args,size,"bytes")
