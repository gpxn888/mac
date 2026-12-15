// Passive structure counts for running applications. No screen capture or content output.
// Run with swift dev/ax_sample.swift com.apple.calculator
import Cocoa
func get(_ e:AXUIElement,_ key:String)->Any? {
 var v:CFTypeRef?
 AXUIElementCopyAttributeValue(e,key as CFString,&v)
 return v
}
print("bundle nodes webAreas editors candidateControls namedControls elapsedMs")
for id in CommandLine.arguments.dropFirst() {
 guard let pid=NSRunningApplication.runningApplications(withBundleIdentifier:id).first?.processIdentifier else{print(id,"not running");continue}
 let ax=AXUIElementCreateApplication(pid)
 AXUIElementSetMessagingTimeout(ax,0.4)
 guard let win=(get(ax,"AXWindows") as? [AXUIElement])?.first else{print(id,"no window");continue}
 var count=0, actions=0, named=0,web=0,fields=0
 let start=Date()
 func walk(_ x:AXUIElement,_ depth:Int){
 if count>=1400 || depth>48{return}
 count+=1
 let role=get(x,"AXRole") as? String ?? ""
 if role=="AXWebArea"{web+=1}
 if ["AXTextField","AXTextArea"].contains(role){fields+=1;return}
 if ["AXButton","AXLink","AXMenuButton","AXCheckBox","AXRadioButton","AXPopUpButton"].contains(role){
 actions+=1
 if ["AXTitle","AXDescription","AXHelp"].contains(where:{!(get(x,$0) as? String ?? "").isEmpty}){named+=1}
 }
 for c in get(x,"AXChildren") as? [AXUIElement] ?? []{walk(c,depth+1)}
 }
 walk(win,0)
 print(id,count,web,fields,actions,named,Int(Date().timeIntervalSince(start)*1000))
}
