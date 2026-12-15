import Cocoa
// Without arguments, only count windows. With a bundle ID, temporarily try a phone-sized window and restore it.
typealias AX = AXUIElement
func attr(_ e:AX,_ k:String)->CFTypeRef? {
 var v:CFTypeRef?
 AXUIElementCopyAttributeValue(e,k as CFString,&v)
 return v
}
func rect(_ w:AX)->CGRect?{
 guard let origin=attr(w,"AXPosition"), let size=attr(w,"AXSize"),
 CFGetTypeID(origin)==AXValueGetTypeID(), CFGetTypeID(size)==AXValueGetTypeID() else{return nil}
 var p=CGPoint.zero,s=CGSize.zero
 guard AXValueGetValue(origin as! AXValue,.cgPoint,&p), AXValueGetValue(size as! AXValue,.cgSize,&s) else{return nil}
 return CGRect(origin:p,size:s)
}
func setSize(_ w:AX,_ size:CGSize){
 var s=size
 if let v=AXValueCreate(.cgSize,&s){AXUIElementSetAttributeValue(w,"AXSize" as CFString,v)}
 usleep(400000)
}
guard AXIsProcessTrusted() else{print("AX permission required");exit(1)}
let arg=CommandLine.arguments.dropFirst()
var total=0, adjustable=0,large=0
for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
 let id=app.bundleIdentifier ?? ""
 if !arg.isEmpty && !arg.contains(id){continue}
 let ax=AXUIElementCreateApplication(app.processIdentifier)
 AXUIElementSetMessagingTimeout(ax,0.5)
 guard let w=(attr(ax,"AXWindows") as? [AX])?.first,
 attr(w,"AXMinimized") as? Bool != true,attr(w,"AXFullScreen") as? Bool != true,
 attr(w,"AXModal") as? Bool != true,let before=rect(w),before.width>120,before.height>100 else{continue}
 total+=1
 var writable=DarwinBoolean(false)
 AXUIElementIsAttributeSettable(w,"AXSize" as CFString,&writable)
 if before.width>390 {large+=1}
 if writable.boolValue {adjustable+=1}
 if arg.isEmpty{continue}
 print(id,"start",before.size,"canResize",writable.boolValue)
 if !writable.boolValue {continue}
 defer{
  setSize(w,before.size)
  if rect(w)?.origin != before.origin{
   var pt=before.origin
   if let v=AXValueCreate(.cgPoint,&pt){AXUIElementSetAttributeValue(w,"AXPosition" as CFString,v)}
  }
  usleep(250000)
  print("restored",rect(w)==before)
 }
 for width in [720,390]{
  setSize(w,CGSize(width:width,height:760))
  if let r=rect(w){print(width,"=>",r.size)}
 }
}
print("sample",total,"size writable",adjustable,"wider than 390pt",large)
