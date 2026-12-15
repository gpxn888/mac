import Cocoa
typealias AX=AXUIElement
func g(_ x:AX,_ k:String)->Any?{var v:CFTypeRef?; AXUIElementCopyAttributeValue(x,k as CFString,&v);return v}
for id in CommandLine.arguments.dropFirst(){
guard let a=NSRunningApplication.runningApplications(withBundleIdentifier:id).first else{continue}
let app=AXUIElementCreateApplication(a.processIdentifier)
print(id,AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue).rawValue)
usleep(500000)
var n=0
func walk(_ x:AX,_ d:Int){
 n+=1;if n>6000 || d>70{return}
 let r=g(x,"AXRole") as? String ?? ""
 let sub=g(x,"AXSubrole") as? String ?? ""
 let title=(g(x,"AXTitle") as? String ?? "")+(g(x,"AXDescription") as? String ?? "")
 if ["AXWebArea","AXTextArea","AXTextField","AXWindow","AXSheet"].contains(r) || sub.contains("Dialog") || (r=="AXButton" && title.count<16 && !title.isEmpty && (n<100 || title.contains("发送") || title.contains("Send"))){
 var names:CFArray?; AXUIElementCopyActionNames(x,&names);print(g(x,"AXEnabled") ?? "nil", names as? [String] ?? [],n,d,r,sub,r=="AXWindow" || r=="AXWebArea" ? "" : String(title.prefix(23)),(g(x,"AXValue") as? String ?? "").count)
 }
 for y in g(x,"AXChildren") as? [AX] ?? []{walk(y,d+1)}
}
for w in g(app,"AXWindows") as? [AX] ?? []{walk(w,0)}
print("nodes",n)
}
