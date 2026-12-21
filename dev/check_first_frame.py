"""Exercise the real VideoToolbox path with isolated edits and a scrolling burst and no display."""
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
  let start=ProcessInfo.processInfo.systemUptime
  for index in 1...13{
  if index==2 || index==3{usleep(180000)}
  if index>3{usleep(22000)}
  var buffer:CVPixelBuffer?
  precondition(CVPixelBufferCreate(nil,cfg.width,cfg.height,
   kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
   [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,&buffer)==0)
  let image=buffer!
  CVPixelBufferLockBaseAddress(image,[])
  for plane in 0..<2{
   memset(CVPixelBufferGetBaseAddressOfPlane(image,plane)!,plane==0 ? Int32(index*14):128,
    CVPixelBufferGetBytesPerRowOfPlane(image,plane)*CVPixelBufferGetHeightOfPlane(image,plane))
  }
  CVPixelBufferUnlockBaseAddress(image,[])
  let now=ProcessInfo.processInfo.systemUptime
  let stamp=CMTime(seconds:now-start,preferredTimescale:1000000)
  submit(enc,image,stamp)
  // No later input may be required to release this frame.
  precondition(lastPacket>=now,"Encoder retained a frame")
  fputs("delay \\(Int((lastPacket-now)*1000))\\n",stderr)
  }
 }
}
let encoder=Encoder()
encoder.once()
"""
with tempfile.TemporaryDirectory() as folder:
    main = Path(folder)/"main.swift"
    exe = main.with_suffix("")
    main.write_text(source)
    sp.run(["swiftc",main,"-o",exe],check=True)
    for args in ([],["--software"],["--adaptive"],["--adaptive","--hevc"],["--software","--adaptive","--hevc"]):
        run=sp.run([exe,*args],stdin=sp.DEVNULL,capture_output=True,timeout=15,check=True)
        data=run.stdout
        w,h=struct.unpack(">II",data[:8])
        assert (w&65535,h&65535)==(940,1760)
        if "--software" in args:assert w==940
        offset=8
        for _ in range(13):
            size,=struct.unpack_from(">I",data,offset)
            offset+=12 if "--adaptive" in args else 4
            assert size>4 and data[offset:offset+4]==b"\0\0\0\1"
            offset+=size
        assert offset==len(data)
        times=[int(line.split()[1]) for line in run.stderr.splitlines() if line.startswith(b"delay ")]
        print("HEVC" if w>65535 else "H264","13 frames",args,"encode ms",times)
