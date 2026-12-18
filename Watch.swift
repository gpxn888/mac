import Cocoa
typealias Row = [String:Any]
typealias AX = AXUIElement
let ws=NSWorkspace.shared
func readAX(_ x:AX,_ key:String)->Any? {
 var v:CFTypeRef?
 AXUIElementCopyAttributeValue(x,key as CFString,&v)
 return v
}
func text(_ x:AX,_ key:String)->String {readAX(x,key) as? String ?? ""}
func children(_ x:AX,_ key:String="AXChildren")->[AX]{readAX(x,key) as? [AX] ?? []}
func rect(_ x:AX)->CGRect? {
 guard let p=readAX(x,"AXPosition"),let s=readAX(x,"AXSize"),
 CFGetTypeID(p as CFTypeRef)==AXValueGetTypeID(),CFGetTypeID(s as CFTypeRef)==AXValueGetTypeID() else{return nil}
 var origin=CGPoint.zero,size=CGSize.zero
 guard AXValueGetValue(p as! AXValue,.cgPoint,&origin),AXValueGetValue(s as! AXValue,.cgSize,&size) else{return nil}
 return CGRect(origin:origin,size:size)
}
func matches(_ a:CGRect,_ b:CGRect)->Bool{
 abs(a.minX-b.minX)<3 && abs(a.minY-b.minY)<3 && abs(a.width-b.width)<3 && abs(a.height-b.height)<3
}
func walk(_ root:AX,_ limit:Int,_ until:Double,_ f:(AX,String)->Bool) {
 var left=limit
 func visit(_ x:AX,_ depth:Int){
  guard left>0,depth<48,ProcessInfo.processInfo.systemUptime<until else{return}
  left-=1
  let r=text(x,"AXRole")
  if ["AXTextField","AXTextArea","AXComboBox","AXImage","AXPasswordField"].contains(r) || text(x,"AXSubrole").contains("Secure"){return}
  if !f(x,r) || ["AXButton","AXStaticText","AXLink"].contains(r){return}
  for c in children(x).reversed(){
   if left<=0 || ProcessInfo.processInfo.systemUptime>=until{break}
   visit(c,depth+1)
  }
 }
 visit(root,0)
}
func visibleLabel(_ raw:String)->String{
 let label=raw.trimmingCharacters(in:.whitespacesAndNewlines)
 if ["com.apple.keylayout.","com.apple.inputmethod.","com.apple.inputsource.","com.apple.CharacterPalette"].contains(where:label.hasPrefix){return ""}
 return label
}
func buttonName(_ x:AX)->String{
 for k in ["AXTitle","AXDescription","AXHelp"]{let v=visibleLabel(text(x,k));if !v.isEmpty{return v}}
 return ""
}
func canPress(_ x:AX)->Bool {
 var names:CFArray?
 AXUIElementCopyActionNames(x,&names)
 return (names as? [String] ?? []).contains("AXPress") && readAX(x,"AXEnabled") as? Bool != false
}
struct Action {let element:AX;let label:String;let pid:pid_t}
var actions=[String:Action]()
let systemIDs:Set<String>=["com.apple.SecurityAgent","com.apple.UserNotificationCenter","com.apple.CoreServicesUIAgent","com.apple.notificationcenterui","com.apple.systemevents","com.apple.accessibility.universalAccessAuthWarn","com.apple.LocalAuthentication.UIAgent"]
let protectedIDs:Set<String>=["com.apple.SecurityAgent","com.apple.LocalAuthentication.UIAgent"]
func waitResult<T>(_ work:(@escaping (T?)->Void)->Void)->T?{
 let sem=DispatchSemaphore(value:0)
 var result:T?
 work {value in result=value;sem.signal()}
 let until=Date().addingTimeInterval(2.5)
 while sem.wait(timeout:.now()+0.004) == .timedOut {
 if Date()>until{return nil}
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.001))
 }
 return result
}
import CryptoKit
import Cocoa
import ScreenCaptureKit
import Vision
func capture(_ pid:pid_t,_ number:Int)->[String]{
 guard CGPreflightScreenCaptureAccess(),let id=CGWindowID(exactly:number) else{return []}
 let target:SCWindow?=waitResult{done in
  SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){c,_ in
   done(c?.windows.first{$0.windowID==id && $0.owningApplication?.processID==pid && $0.owningApplication?.bundleIdentifier=="io.github.lee-xeo.claude-cage"})
  }
 }
 guard let target,target.frame.width>=300,target.frame.height>=200 else{return []}
 let filter=SCContentFilter(desktopIndependentWindow:target)
 let cfg=SCStreamConfiguration()
 cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true;cfg.scalesToFit=true
 let scale=min(3.0,3600/target.frame.width,3800/target.frame.height)
 cfg.width=Int(target.frame.width*scale);cfg.height=Int(target.frame.height*scale)
 let image:CGImage?=waitResult{done in
  SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg){im,_ in done(im)}
 }
 guard let image else{return []}
 let req=VNRecognizeTextRequest()
 req.recognitionLevel = .fast
 req.recognitionLanguages=["en-US"]
 req.usesLanguageCorrection=false
 req.regionOfInterest=CGRect(x:0.10,y:0.02,width:0.90,height:target.frame.width>target.frame.height ? 0.74:0.49)
 do{try VNImageRequestHandler(cgImage:image).perform([req])}catch{return []}
 return (req.results ?? []).compactMap{$0.topCandidates(1).first?.string.lowercased()}
}


let cageID="io.github.lee-xeo.claude-cage"
// Only recognize a terminal footer. No terminal text, screenshot or user input
// leaves this process. The digest is derived from elapsed time or a clock.
func terminalState(_ lines:[String])->Row{
 func match(_ s:String,_ pattern:String)->String?{
  guard let r=s.range(of:pattern,options:.regularExpression) else{return nil}
  return String(s[r])
 }
 var answer:Row=["terminal":true,"state":"unknown","preview":"等待终端状态"]
 let tail=lines.suffix(40).map{$0.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)}
 let text=tail.joined(separator:" ")
 if match(text,#"\besc\s+to\s+(interrupt|cancel|stop)\b|按\s*esc\s*中断"#) != nil {
  answer["state"]="busy";answer["preview"]="终端正在执行任务"
  return answer
 }
 if match(text,#"\bdo you want to (proceed|allow)\?"#) != nil && text.contains("yes") && text.contains("no"){
  answer["state"]="approval";answer["preview"]="终端等待确认"
  return answer
 }
 let footer=String(text.suffix(1300))
 let span=match(footer,#"\bfor\s+(?:\d+\s*[hms]\s*){1,3}"#)
 let clock=match(footer,#"\bdone\b.{0,10}?\d{1,2}:\d{2}\b"#)
 let recap=match(footer,#"\brecap\s*:"#) != nil || footer.contains("turn off recaps")
 let done=match(footer,#"\bdone\b"#) != nil
 guard (done && footer.contains("turn off recap")) || (clock != nil && (recap || span != nil || footer.contains("bypass permissions"))) ||
       (span != nil && done && (recap || footer.contains("permissions"))) else{return answer}
 let key=(clock ?? span ?? "").filter{$0.isNumber}
 answer["state"]="done";answer["preview"]="终端任务已完成"
 answer["completion"]=String(SHA256.hash(data:Data(key.utf8)).prefix(8).map{String(format:"%02x",$0)}.joined())
 return answer
}
var lastTerminal:(pid:pid_t,window:Int,time:Double,state:Row)?
func terminal(_ pid:pid_t,_ win:Int)->Row{
 let now=ProcessInfo.processInfo.systemUptime
 if let c=lastTerminal,c.pid==pid,c.window==win,now-c.time<1.7{return c.state}
 let state=terminalState(capture(pid,win))
 lastTerminal=(pid,win,now,state)
 return state
}


struct CloseAction{
 let root:AX,element:AX,action:String
}
var closers=[String:CloseAction]()
func isClose(_ name:String)->Bool{
 ["close","close button","dismiss","close notification","dismiss notification","关闭","关闭按钮","关闭通知","忽略通知","關閉","關閉通知"].contains(name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased())
}
func closeAction(_ root:AX,_ banner:Bool)->CloseAction?{
 var candidates=[CloseAction]()
 walk(root,110,ProcessInfo.processInfo.systemUptime+0.075){x,r in
  if !CFEqual(x,root) && (r=="AXSheet" || r=="AXAlert"){return false}
  let sub=text(x,"AXSubrole")
  if r=="AXButton" && (sub=="AXCloseButton" || isClose(buttonName(x))) && canPress(x){
   candidates.append(CloseAction(root:root,element:x,action:"AXPress"))
  }
  if banner && (r=="AXGroup" || CFEqual(root,x)){
   var names:CFArray?
   AXUIElementCopyActionNames(x,&names)
   for action in (names as? [String] ?? []) where action != "AXPress"{
    var desc:CFString?
    AXUIElementCopyActionDescription(x,action as CFString,&desc)
    if action=="AXClose" || action=="Name:Close" || isClose(desc as String? ?? ""){
     candidates.append(CloseAction(root:root,element:x,action:action))
    }
   }
  }
  return true
 }
 if candidates.count==1{return candidates[0]}
 if candidates.isEmpty,let b=readAX(root,"AXCloseButton"),CFGetTypeID(b as CFTypeRef)==AXUIElementGetTypeID(){
  let x=b as! AX
  if text(x,"AXSubrole")=="AXCloseButton" && canPress(x){return CloseAction(root:root,element:x,action:"AXPress")}
 }
 return nil
}
func closeNotification(_ key:String)->Row{
 guard let old=closers[key] else{return ["error":"通知已变化，请重新查看"]}
 let check=scan([:])
 guard (check["dialogs"] as? [Row])?.contains(where:{$0["event"] as? String==key})==true,
       let fresh=closers[key],CFEqual(old.root,fresh.root),CFEqual(old.element,fresh.element),
       old.action==fresh.action else{return ["error":"通知已变化，未关闭其他提示"]}
 guard AXUIElementPerformAction(fresh.element,fresh.action as CFString) == .success else{return ["error":"Mac 未接受关闭通知"]}
 for _ in 0..<4{
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.12))
  var role:CFTypeRef?
  if AXUIElementCopyAttributeValue(fresh.root,"AXRole" as CFString,&role) == .invalidUIElement{return ["ok":true]}
 }
 let after=scan([:])
 guard let dialogs=after["dialogs"] as? [Row],after["trusted"] as? Bool==true,
       !dialogs.contains(where:{$0["event"] as? String==key}) else{return ["error":"这条通知仍在 Mac 上"]}
 return ["ok":true]
}


func popup(_ a:NSRunningApplication,_ root:AX,_ win:Int,_ banner:Bool)->Row?{
 let id=a.bundleIdentifier ?? "",pid=a.processIdentifier
 var lines=[String](),buttons=[Row](),elements=[AX]()
 let title=visibleLabel(text(root,"AXTitle"))
 let until=ProcessInfo.processInfo.systemUptime+0.15
 walk(root,180,until){x,r in
  if ["AXStaticText","AXHeading","AXLink"].contains(r),lines.count<20{
   let t=visibleLabel(text(x,"AXValue")),v=t.isEmpty ? buttonName(x):t
   if !v.isEmpty && !lines.contains(v){lines.append(String(v.prefix(1600)))}
  }
  if r=="AXButton" && buttons.count<10{
   let label=buttonName(x)
   if !label.isEmpty && !["WindowSharingSessionButton","close button","zoom button","minimize button","关闭按钮","最小化按钮"].contains(label) && canPress(x){
    elements.append(x);buttons.append(["title":label])
   }
  }
  return true
 }
 if lines.isEmpty && buttons.isEmpty && !protectedIDs.contains(id){return nil}
 if lines.isEmpty{
  for key in ["AXDescription","AXHelp"]{
   let label=visibleLabel(text(root,key))
   if !label.isEmpty && label != title && !lines.contains(label){lines.append(String(label.prefix(1600)))}
  }
 }
 lines.reverse();buttons.reverse();elements.reverse()
 if banner && canPress(root){elements.insert(root,at:0);buttons.insert(["title":"打开通知"],at:0)}
 if protectedIDs.contains(id){buttons=[];lines=["请在 Mac 上完成安全验证"]}
 let identity="\(pid)-\(win)-\(CFHash(root))-\(([title]+lines+buttons.compactMap{$0["title"] as? String}).hashValue)"
 if (systemIDs.contains(id) || a.activationPolicy != .regular),!protectedIDs.contains(id),
    let action=closeAction(root,banner){closers[identity]=action}
 for i in buttons.indices{
  let key=identity+"-\(CFHash(elements[i]))"
  actions[key]=Action(element:elements[i],label:buttonName(elements[i]),pid:pid)
  buttons[i]["key"]=key
 }
 return ["event":identity,"closable":closers[identity] != nil,"source":a.localizedName ?? "Mac","id":id,"pid":pid,"window":win,"title":title,"lines":lines,"buttons":buttons,"system":a.activationPolicy != .regular || systemIDs.contains(id),"banner":banner,"protected":protectedIDs.contains(id),"modal":readAX(root,"AXModal") as? Bool==true || text(root,"AXSubrole").contains("Dialog")]
}
func task(_ window:AX)->Row{
 var busy=false,approval=false,question=false,done=false,found=false
 var sample=[String](),original=[String](),prompt=""
 let until=ProcessInfo.processInfo.systemUptime+0.24
 walk(window,700,until){x,r in
  if text(x,"AXSubrole").contains("Dialog") || r=="AXSheet"{return false}
  if r=="AXProgressIndicator"{busy=true;found=true}
  if r=="AXButton",["stop-button","stop-generating","stop-streaming","composer-stop-button"].contains(text(x,"AXIdentifier").lowercased()){busy=true;found=true}
  guard r=="AXButton" || r=="AXStaticText" || r=="AXHeading" else{return true}
  let value=r=="AXButton" ? buttonName(x):text(x,"AXValue")
  let raw=(value.isEmpty ? text(x,"AXTitle"):value).trimmingCharacters(in:.whitespacesAndNewlines)
  let t=raw.lowercased()
  if t.isEmpty{return true}
  found=true
  if r=="AXButton"{
   if ["stop","stop generating","stop streaming","stop response","stop processing","interrupt","停止","停止生成","停止回答","停止响应","停止输出","中断"].contains(t){busy=true}
   if ["批准","允许一次","始终允许","允许本次","approve","allow once","accept changes","approve once","allow this time"].contains(t){approval=true}
   if ["重新生成","重新回答","regenerate","retry response"].contains(t){done=true}
  }else if sample.count<14{
   sample.append(String(t.suffix(240)))
   if !["复制","copy","like","dislike","重新生成","分享","send","发送"].contains(t) && original.count<6{
    original.append(String(raw.prefix(2400)))
   }
   if ["正在生成","正在思考","思考中","thinking","working","generating"].contains(t.trimmingCharacters(in:CharacterSet(charactersIn:"…."))){busy=true}
   if ["本轮回复完成","任务已完成","response complete","task completed"].contains(t){done=true}
   if ["需要审批","等待批准","是否允许","需要你的确认","approval required","waiting for approval"].contains(where:t.hasPrefix){approval=true;if prompt.isEmpty{prompt=String(raw.prefix(2400))}}
   if ["需要补充信息","等待你的回答","请补充","请选择","请告诉我","请提供","waiting for input","please provide","which option"].contains(where:t.hasPrefix) || (sample.count<=2 && (t.hasSuffix("？") || t.hasSuffix("?"))){question=true;if prompt.isEmpty{prompt=String(raw.prefix(2400))}}
  }
  return true
 }
 let state=approval ? "approval":busy ? "busy":question ? "question":done ? "done":found ? "idle":"unknown"
 // Retain original casing and line breaks. Never collect text from an editor.
 let body=original.first(where:{$0.count>=12}) ?? original.first ?? ""
 let preview=state=="question" || state=="approval" ? (prompt.isEmpty ? body:prompt):body
 return ["state":state,"revision":String(sample.hashValue),"preview":preview]
}
func scan(_ q:Row)->Row{
 actions.removeAll();closers.removeAll()
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.002))
 let all=ws.runningApplications.filter{!$0.isTerminated}
 let front=ws.frontmostApplication?.processIdentifier ?? 0
 let running=all.filter{$0.activationPolicy == .regular}.compactMap{$0.bundleIdentifier}.sorted()
 let wanted=Array((q["watch"] as? [Row] ?? []).prefix(4))
 let active=q["active"] as? String ?? ""
 let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [Row] ?? []
 let byPid=Dictionary(grouping:list){$0["kCGWindowOwnerPID"] as? Int32 ?? 0}
 var dialogs=[Row](),states=[Row]()
 let start=ProcessInfo.processInfo.systemUptime
 func rank(_ a:NSRunningApplication)->Int{
  if a.processIdentifier==front{return 0}
  if systemIDs.contains(a.bundleIdentifier ?? ""){return 1}
  if wanted.contains(where:{$0["pid"] as? Int32==a.processIdentifier}) || a.bundleIdentifier==active{return 2}
  return 3
 }
 let sorted=all.sorted{rank($0)<rank($1)}
 for a in sorted{
  guard let id=a.bundleIdentifier,let visible=byPid[a.processIdentifier],a.activationPolicy == .regular || systemIDs.contains(id) || a.processIdentifier==front else{continue}
  if ProcessInfo.processInfo.systemUptime-start>1.15{break}
  let wlist=wanted.filter{$0["id"] as? String==id && $0["pid"] as? Int32==a.processIdentifier}
  let app=AXUIElementCreateApplication(a.processIdentifier)
  AXUIElementSetMessagingTimeout(app,0.09)
  let banner=id=="com.apple.notificationcenterui"
  for w in children(app,"AXWindows").prefix(24){
   if readAX(w,"AXMinimized") as? Bool==true{continue}
   let bounds=rect(w)
   let win=visible.first{v in
    guard let b=bounds,let r=v["kCGWindowBounds"] as? Row,let box=CGRect(dictionaryRepresentation:r as CFDictionary) else{return false}
    return matches(b,box)
   }?["kCGWindowNumber"] as? Int ?? 0
   let followed=win>0 && wlist.contains{$0["window"] as? Int==win}
   var roots=[AX]()
   if text(w,"AXSubrole").contains("Dialog") || text(w,"AXSubrole")=="AXAlert" || readAX(w,"AXModal") as? Bool==true || protectedIDs.contains(id){roots=[w]}
   else{roots=children(w).filter{text($0,"AXRole")=="AXSheet"}}
   if roots.isEmpty && (banner || followed || id==active || a.processIdentifier==front){
    walk(w,350,ProcessInfo.processInfo.systemUptime+0.09){x,r in
     let sub=text(x,"AXSubrole")
     if sub.contains("Dialog") || sub=="AXAlert" || r=="AXAlert" || r=="AXSheet" || (banner && (sub.contains("Notification") || text(x,"AXIdentifier").lowercased().contains("notificationbanner"))){
      roots.append(x);return false
     }
     return true
    }
   }
   if banner && roots.isEmpty,let b=bounds,b.width<550 && b.height<320{roots=[w]}
   let previousCount=dialogs.count
   for root in roots.prefix(5){
    if var item=popup(a,root,win,banner){
     // An attached sheet may be its own frontmost CG window. Keep the
     // parent for watch matching, but route taps to the actual sheet.
     if let b=rect(root),let n=visible.first(where:{v in
      guard v["kCGWindowLayer"] as? Int==0,let r=v["kCGWindowBounds"] as? Row,
            let box=CGRect(dictionaryRepresentation:r as CFDictionary) else{return false}
      return matches(b,box)
     })?["kCGWindowNumber"] as? Int{item["targetWindow"]=n}
     dialogs.append(item)
    }
   }
   if followed{
    var state=id==cageID && q["terminalSignals"] as? Bool==true ? terminal(a.processIdentifier,win):task(w)
    state["id"]=id;state["pid"]=a.processIdentifier;state["window"]=win
    if dialogs.count>previousCount{state["state"]="approval"}
    states.append(state)
   }
  }
 }
 return ["dialogs":dialogs,"states":states,"running":running,"trusted":AXIsProcessTrusted()]
}
func respond(_ q:Row)->Row {
 if let key=q["_closeNotification"] as? String{return closeNotification(key)}
 guard let key=q["press"] as? String else{return scan(q)}
 guard let old=actions[key] else{return ["error":"该提示已失效"]}
 let before=ws.frontmostApplication?.processIdentifier
 _=scan(q)
 guard let fresh=actions[key],fresh.pid==old.pid,CFEqual(fresh.element,old.element),buttonName(fresh.element)==old.label,canPress(fresh.element) else{return ["error":"弹窗已变化，请重新确认"]}
 actions.removeValue(forKey:key)
 guard AXUIElementPerformAction(fresh.element,"AXPress" as CFString) == .success else{return ["error":"Mac 未接受操作，请在电脑上确认"]}
 for _ in 0..<14{
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.09))
  if let a=ws.frontmostApplication,a.activationPolicy == .regular,a.processIdentifier != before,a.processIdentifier != old.pid,let id=a.bundleIdentifier{
   let display=a.bundleURL.map{(FileManager.default.displayName(atPath:$0.path) as NSString).deletingPathExtension}
   return ["ok":true,"jump":id,"name":display ?? a.localizedName ?? id,"pid":a.processIdentifier]
  }
 }
 _=scan(q)
 if actions[key] != nil{return ["error":"Mac 上的弹窗仍在，请查看原窗口确认结果"]}
 return ["ok":true]
}
while let line=readLine(){
 autoreleasepool{
  guard let q=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Row else{return}
  let data=try! JSONSerialization.data(withJSONObject:respond(q),options:.sortedKeys)
  print(String(decoding:data,as:UTF8.self));fflush(stdout)
 }
}
