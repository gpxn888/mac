// Inspect only window dimensions. No pixels captured. Requires screen recording access.
import Cocoa
import ScreenCaptureKit
_ = NSApplication.shared
guard CGPreflightScreenCaptureAccess() else{print("Screen recording access required");exit(1)}
let targets=Set(CommandLine.arguments.dropFirst())
SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){content,_ in
 guard let content=content else{exit(1)}
 for w in content.windows where w.windowLayer==0 && w.frame.width>150 && w.frame.height>100{
  guard let id=w.owningApplication?.bundleIdentifier,targets.contains(id) else{continue}
  let f=SCContentFilter(desktopIndependentWindow:w)
  print(id,Int(w.frame.width),Int(w.frame.height),"scale",f.pointPixelScale)
 }
 exit(0)
}
RunLoop.main.run()
