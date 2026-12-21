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
func walk(_ root:AX,_ limit:Int,_ until:Double,inspectPlaceholder:Bool=false,_ f:(AX,String)->Bool) {
 var left=limit
 func visit(_ x:AX,_ depth:Int){
  guard left>0,depth<48,ProcessInfo.processInfo.systemUptime<until else{return}
  left-=1
  let r=text(x,"AXRole")
  if text(x,"AXSubrole").contains("Secure"){return}
  if ["AXTextField","AXTextArea","AXComboBox","AXImage","AXPasswordField"].contains(r){
   if inspectPlaceholder && (r=="AXTextField" || r=="AXTextArea"){_ = f(x,"placeholder")}
   return
  }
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
let agentIDs:Set<String>=["com.apple.UserNotificationCenter","com.apple.accessibility.universalAccessAuthWarn","com.apple.universalAccessAuthWarn","com.apple.tccd","com.apple.CoreServicesUIAgent","com.apple.securityauthorizationhost","com.apple.SecurityAgent","com.apple.LocalAuthentication.UIAgent"]
let systemIDs:Set<String>=agentIDs.union(["com.apple.SecurityAgent","com.apple.UserNotificationCenter","com.apple.CoreServicesUIAgent","com.apple.notificationcenterui","com.apple.systemevents","com.apple.accessibility.universalAccessAuthWarn","com.apple.LocalAuthentication.UIAgent"])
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
enum CaptureIssue:Error{case denied}
func capture(_ pid:pid_t,_ number:Int)throws->CGImage?{
 guard CGPreflightScreenCaptureAccess() else{throw CaptureIssue.denied}
 guard let id=CGWindowID(exactly:number) else{return nil}
 let lookup:Result<SCWindow?,Error>?=waitResult{done in
  SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:false){c,error in
   if let error{done(.failure(error));return}
   done(.success(c?.windows.first{$0.windowID==id && $0.owningApplication?.processID==pid && $0.owningApplication?.bundleIdentifier=="io.github.lee-xeo.claude-cage"}))
  }
 }
 guard let target=try lookup?.get(),target.frame.width>=300,target.frame.height>=200 else{return nil}
 let filter=SCContentFilter(desktopIndependentWindow:target)
 let cfg=SCStreamConfiguration()
 cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true;cfg.scalesToFit=true
 let scale=min(3.0,3600/target.frame.width,3800/target.frame.height)
 cfg.width=Int(target.frame.width*scale);cfg.height=Int(target.frame.height*scale)
 let image:Result<CGImage?,Error>?=waitResult{done in
  SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg){im,error in
   if let error{done(.failure(error))}else{done(.success(im))}
  }
 }
 return try image?.get()
}
func recognize(_ image:CGImage,accurate:Bool)->[String]{
 let req=VNRecognizeTextRequest()
 req.recognitionLevel = accurate ? .accurate:.fast
 req.recognitionLanguages=accurate ? ["zh-Hans","en-US"]:["en-US"]
 req.usesLanguageCorrection=false
 req.regionOfInterest=CGRect(x:0.10,y:0.02,width:0.90,height:image.width>image.height ? 0.74:0.49)
 do{try VNImageRequestHandler(cgImage:image).perform([req])}catch{return []}
 return (req.results ?? []).compactMap{$0.topCandidates(1).first?.string.lowercased()}
}


let cageID="io.github.lee-xeo.claude-cage"
// Only send a state label and an opaque marker, never terminal text or screenshots.
func signalKey(_ text:String)->String{
 String(SHA256.hash(data:Data(text.utf8)).prefix(8).map{String(format:"%02x",$0)}.joined())
}
func terminalState(_ lines:[String])->Row{
 func match(_ s:String,_ pattern:String)->String?{
  guard let r=s.range(of:pattern,options:.regularExpression) else{return nil}
  return String(s[r])
 }
 var answer:Row=["terminal":true,"state":"unknown","preview":"等待终端状态"]
 let tail=lines.suffix(40).map{$0.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)}
 let text=tail.joined(separator:" ")
 let footerText=String(text.suffix(1050))
 let options=match(footerText,#"\byes\b.{0,260}\bno\b|allow once|don.t ask again|允许一次|仅本次|同意.{0,80}拒绝|确认.{0,80}取消"#) != nil
 let choose=match(footerText,#"enter to (select|confirm|submit)|回车确认|按回车选择"#) != nil
 let request=match(footerText,#"(?:do you want to|would you like to) (?:proceed|allow|make|run|execute|continue|apply|edit|create|delete|use|accept|grant)[^?]{0,260}\?|需要授权|是否(?:允许|执行|继续|确认)|请求权限|确认执行"#)
 let interrupt=match(footerText,#"\besc\s+to\s+(interrupt|stop)\b|按\s*esc\s*中断"#) != nil
 if !interrupt && ((request != nil && (options || choose)) || (options && choose)){
  answer["state"]="approval";answer["preview"]="终端等待授权或确认"
  answer["promptID"]=signalKey(request ?? "approval")
  return answer
 }
 if !interrupt && choose && (footerText.contains("?") || footerText.contains("？") || footerText.contains("请选择")){
  answer["state"]="question";answer["preview"]="终端需要你选择或回答"
  return answer
 }
 if interrupt || match(footerText,#"\besc\s+to\s+cancel\b"#) != nil {
  answer["state"]="busy";answer["preview"]="终端正在执行任务"
  return answer
 }
 let footer=String(text.suffix(1300))
 let span=match(footer,#"\bfor\s+(?:\d+\s*[hms]\s*){1,3}"#)
 let clock=match(footer,#"\bdone\b.{0,10}?\d{1,2}:\d{2}\b"#)
 let recap=match(footer,#"\brecap\s*:"#) != nil || footer.contains("turn off recaps")
 let done=match(footer,#"\bdone\b"#) != nil
 guard (done && footer.contains("turn off recap")) || (clock != nil && (recap || span != nil || footer.contains("bypass permissions"))) ||
       (span != nil && done && (recap || footer.contains("permissions"))) else{return answer}
 // The locale marker between "done" and HH:mm can OCR as digits.
 let key=(match(clock ?? "",#"\d{1,2}:\d{2}$"#) ?? span ?? "").filter{$0.isNumber}
 answer["state"]="done";answer["preview"]="终端任务已完成"
 answer["completion"]=String(SHA256.hash(data:Data(key.utf8)).prefix(8).map{String(format:"%02x",$0)}.joined())
 return answer
}
// ScreenCaptureKit itself can stall when a window is between screens.
// Return the last recent sample while refreshing in the background.
final class TerminalSampler: @unchecked Sendable {
 private let lock=NSLock()
 private var running=Set<String>()
 private var samples=[String:(Double,Row)]()
 private let queue=DispatchQueue(label:"palmdesk.terminal",qos:.utility,attributes:.concurrent)
 func read(_ pid:pid_t,_ win:Int,retention:Double=7)->Row{
  let key="\(pid):\(win)"
  let now=ProcessInfo.processInfo.systemUptime
  lock.lock();defer{lock.unlock()}
  samples=samples.filter{now-$0.value.0<max(7,retention)}
  let previous=samples[key]?.1 ?? terminalState([])
  // A capture failure is service health, never a pending task in Cage.
  if previous["state"] as? String=="permission" && CGPreflightScreenCaptureAccess()==false{return previous}
  // Sample active tasks on the next scan while keeping idle OCR bounded.
  let interval:Double = ["busy","approval","question"].contains(previous["state"] as? String ?? "") ? 0.5 : 1.25
  if let (when,_)=samples[key],now-when<interval{return previous}
  guard running.count<3,running.insert(key).inserted else{return previous}
  queue.async{
   autoreleasepool{
    var state=terminalState([])
    do{
     if let image=try capture(pid,win){
      let lines=recognize(image,accurate:false)
      state=terminalState(lines)
      // Use the same frame. Animated cursors and live network counters
      // change between scans and used to invalidate accurate results.
      if state["state"] as? String=="unknown"{
       state=terminalState(recognize(image,accurate:true))
      }
     }
    }catch{
     if error is CaptureIssue || ((error as NSError).domain == SCStreamErrorDomain && (error as NSError).code == SCStreamError.userDeclined.rawValue){
      state=["terminal":true,"state":"permission","preview":"掌桌暂时无法读取窗口，请检查 Mac 端的采集状态"]
     }
    }
    self.lock.lock();defer{self.lock.unlock()}
    self.samples[key]=(ProcessInfo.processInfo.systemUptime,state)
    self.running.remove(key)
   }
  }
  return previous
 }
}
let terminalSampler=TerminalSampler()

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
 var fileBrowser=false
 // The default action may be disabled until a file is selected.
 // Inspect it separately from the list of remotely actionable buttons.
 var panelLabels=Set<String>()
 func panelLabel(_ x:AX){
  panelLabels.insert(buttonName(x).lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"…."))))
 }
 for key in ["AXDefaultButton","AXCancelButton"]{
  if let raw=readAX(root,key),CFGetTypeID(raw as CFTypeRef)==AXUIElementGetTypeID(){panelLabel(raw as! AX)}
 }
 let until=ProcessInfo.processInfo.systemUptime+0.15
 walk(root,180,until){x,r in
  if ["AXOutline","AXBrowser","AXTable"].contains(r){fileBrowser=true;return false}
  if r=="AXButton"{panelLabel(x)}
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
 let labels=panelLabels
 let identifier=text(root,"AXIdentifier").lowercased()
 let decision = !labels.isDisjoint(with:["替换","replace","覆盖","overwrite","删除","delete","拒绝","deny","不允许","don’t allow","don't allow","允许","allow","打开系统设置","open system settings","不存储","don’t save","don't save","不保存","移到废纸篓","move to trash","保留两者","keep both"])
 let chooser = !labels.isDisjoint(with:["打开","open","存储","保存","save","另存为","save as","选取","choose","选择","select","上传","upload","导入","import","导出","export","选取文件夹","choose folder","选择文件","choose file"])
 let fileUI = fileBrowser || labels.contains("新建文件夹") || labels.contains("new folder") || lines.contains(where:{["iCloud云盘","iCloud Drive","位置","Locations","标签","Tags","存储为：","Save As:"].contains($0)})
 let picker = identifier.contains("nsopenpanel") || identifier.contains("nssavepanel") || id.lowercased().contains("openandsavepanel") || (chooser && (fileUI || !labels.isDisjoint(with:["取消","cancel"]))) || (fileUI && !labels.isDisjoint(with:["取消","cancel"])) || ["打开","存储","另存为","open","save","save as"].contains(title.lowercased())
 if !banner && !protectedIDs.contains(id) && !decision && picker{return nil}
 if lines.isEmpty && buttons.isEmpty && !protectedIDs.contains(id) && !(agentIDs.contains(id) && !title.isEmpty){return nil}
 if lines.isEmpty{
  for key in ["AXDescription","AXHelp"]{
   let label=visibleLabel(text(root,key))
   if !label.isEmpty && label != title && !lines.contains(label){lines.append(String(label.prefix(1600)))}
  }
 }
 lines.reverse();buttons.reverse();elements.reverse()
 if banner && canPress(root){elements.insert(root,at:0);buttons.insert(["title":"打开通知"],at:0)}
 let permission=protectedIDs.contains(id) || (!banner && (agentIDs.contains(id) || !labels.isDisjoint(with:["打开系统设置","open system settings"])) && (decision || ["录屏","屏幕录制","Screen Recording","辅助功能","Accessibility"].contains(title)))
 let permissionTopic = permission && ([title]+lines).contains(where:{$0.contains("屏幕和音频") || $0.contains("录屏") || $0.contains("屏幕录制") || $0.lowercased().contains("screen recording")}) ? "屏幕录制":"系统授权"
 if permission{buttons=[];lines=["轻点进入高清桌面，在原弹窗中确认或拒绝"]}
 let identity="\(pid)-\(win)-\(CFHash(root))-\(([title]+lines+buttons.compactMap{$0["title"] as? String}).hashValue)"
 if (systemIDs.contains(id) || a.activationPolicy != .regular),!permission,
    let action=closeAction(root,banner){closers[identity]=action}
 for i in buttons.indices{
  let key=identity+"-\(CFHash(elements[i]))"
  actions[key]=Action(element:elements[i],label:buttonName(elements[i]),pid:pid)
  buttons[i]["key"]=key
 }
 return ["event":identity,"closable":closers[identity] != nil,"source":a.localizedName ?? "Mac","id":id,"pid":pid,"window":win,"title":permission ? permissionTopic:title,"lines":lines,"buttons":buttons,"system":permission || a.activationPolicy != .regular || systemIDs.contains(id),"banner":banner,"protected":permission,"modal":readAX(root,"AXModal") as? Bool==true || text(root,"AXSubrole").contains("Dialog")]
}
func permissionButton(_ label:String,_ identifier:String)->Bool{
 ["批准","批准一次","同意","授权","允许","允许一次","始终允许","允许本次","仅允许一次","本次允许","允许此次","确认执行","确认","继续执行","同意并继续","批准并运行","确认并运行","approve","allow","allow once","always allow","accept changes","approve once","allow this time","accept and run","confirm","authorize","run command","yes, proceed"].contains(label)
 || ["approve-button","allow-once","confirm-button","permission-allow"].contains(identifier)
}
// A question card can replace the stop control while the agent still
// awaits input. Match the card itself, including disabled submit buttons.
// Never read editor values or expose an answer as a notification.
struct ReplyCard {
 var waiting=false,answer=false,skip=false,submit=false,processing=false
 mutating func observe(_ label:String,button:Bool){
  let t=label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
  if button{
   skip = skip || ["跳过","跳過","skip","skip question"].contains(t)
   submit = submit || ["提交","提交回答","提交答案","submit","submit answer","submit answers"].contains(t)
  }
  if ["等待你的操作","等待你操作","等待您的操作","等待用户操作","等待你的回答","等待你回答","等待你的回复","等待你选择","需要你回答","waiting for your input","waiting for your response","waiting for your action"].contains(where:t.hasPrefix){waiting=true}
  if ["输入你的答案","输入您的答案","请输入你的答案","请输入答案","输入你的回答","type your answer","enter your answer","your answer"].contains(where:t.hasPrefix){answer=true}
  if t.hasPrefix("深度求索中") || t.hasPrefix("正在生成回答"){processing=true}
 }
 var pending:Bool{waiting || answer || (skip && submit)}
}
struct ChatProgress {
 var quietSince:Double?
 var completed=false
 mutating func resolve(_ state:String,now:Double)->String{
  // One incomplete AX snapshot during the transition into an approval
  // sheet must not cause a permanent completion push.
  if state=="busy"{completed=false;quietSince = -1;return state}
  if state=="unknown"{if quietSince != nil{quietSince = -1};return state}
  if state != "idle"{completed=false;quietSince=nil;return state}
  if completed{return "done"}
  guard let t=quietSince else{return state}
  if t<0{quietSince=now;return "unknown"}
  if now-t<0.65{return "unknown"}
  quietSince=nil;completed=true
  return "done"
 }
}
var progressByWindow=[String:ChatProgress]()
func task(_ window:AX,_ id:String)->Row{
 let chat=["com.openai.codex","com.openai.chat","com.deepseek.dsh"].contains(id)
 var composer=false,progress=false,approveKey=""

 var busy=false,approval=false,question=false,done=false,found=false
 var sample=[String](),original=[String](),prompt=""
 let until=ProcessInfo.processInfo.systemUptime+0.24
 var card=ReplyCard()
 let bounds=rect(window)
 func visible(_ x:AX)->Bool{
  guard let bounds,let b=rect(x) else{return true}
  return b.height>2 && b.width>2 && bounds.intersects(b)
 }
 walk(window,700,until,inspectPlaceholder:chat){x,r in
  if r=="placeholder"{
   let placeholder=text(x,"AXPlaceholderValue")
   if !placeholder.isEmpty && visible(x){card.observe(placeholder,button:false)}
   return false
  }
  if text(x,"AXSubrole").contains("Dialog") || r=="AXSheet"{return false}
  if r=="AXProgressIndicator"{progress=true;found=true}
  if r=="AXButton",["stop-button","stop-generating","stop-streaming","composer-stop-button"].contains(text(x,"AXIdentifier").lowercased()){busy=true;found=true}
  guard r=="AXButton" || r=="AXStaticText" || r=="AXHeading" else{return true}
  let value=r=="AXButton" ? buttonName(x):text(x,"AXValue")
  let raw=(value.isEmpty ? text(x,"AXTitle"):value).trimmingCharacters(in:.whitespacesAndNewlines)
  let t=raw.lowercased()
  if t.isEmpty{return true}
  if chat{
   if !visible(x){return true}
   card.observe(t,button:r=="AXButton")
  }
  found=true
  if r=="AXButton"{
   if ["stop","stop generating","stop streaming","stop response","stop processing","interrupt","停止","停止生成","停止回答","停止响应","停止输出","中断"].contains(t){busy=true}
   if ["发送","发送消息","听写","send","send message","dictate"].contains(t) ||
      (id=="com.deepseek.dsh" && (t.contains("语音对话") || t.contains("voice chat"))){composer=true}
   if readAX(x,"AXEnabled") as? Bool != false && permissionButton(t,text(x,"AXIdentifier").lowercased()){
    approval=true
    if approveKey.isEmpty{approveKey=String(CFHash(x))}
   }
   if ["重新生成","重新回答","regenerate","retry response"].contains(t){done=true}
  }else if sample.count<14{
   sample.append(String(t.suffix(240)))
   if !["复制","copy","like","dislike","重新生成","分享","send","发送"].contains(t) && original.count<6{
    original.append(String(raw.prefix(2400)))
   }
   if ["正在生成","正在思考","思考中","thinking","working","generating"].contains(t.trimmingCharacters(in:CharacterSet(charactersIn:"…."))){busy=true}
   if ["本轮回复完成","任务已完成","response complete","task completed"].contains(t){done=true}
   if ["需要审批","等待批准","是否允许","需要你的确认","需要授权","等待授权","请求授权","是否执行以下命令","请确认执行","等待确认","approval required","waiting for approval","permission required","do you want to allow","do you want to run","would you like to run"].contains(where:t.hasPrefix){approval=true;if prompt.isEmpty{prompt=String(raw.prefix(2400))}}
   if ["需要补充信息","等待你的回答","请补充","请选择","请告诉我","请提供","waiting for input","please provide","which option"].contains(where:t.hasPrefix) || (!chat && sample.count<=2 && (t.hasSuffix("？") || t.hasSuffix("?"))){question=true;if prompt.isEmpty{prompt=String(raw.prefix(2400))}}
  }
  return true
 }
 if !chat && progress{busy=true}
 if card.processing{busy=true}
 if card.pending{
  // A visible reply card takes precedence over "confirm" on the card
  // itself and any retained response or progress indicator behind it.
  return ["state":"question","preview":"正在等待你的操作，请打开窗口回答",
          "promptID":signalKey(prompt.isEmpty ? "reply-card":prompt)]
 }
 // Old messages can retain retry buttons while the next turn is running.
 // A partial accessibility scan with no composer must not imply completion.
 let idle=chat ? (composer ? "idle":"unknown"):(done ? "done":found ? "idle":"unknown")
 let state=approval ? "approval":question ? "question":busy ? "busy":idle
 // Retain original casing and line breaks. Never collect text from an editor.
 let body=original.first(where:{$0.count>=12}) ?? original.first ?? ""
 let preview=state=="question" || state=="approval" ? (prompt.isEmpty ? body:prompt):body
 var signal:Row=["state":state,"revision":String(sample.hashValue),"preview":preview]
 if approval || question{
  signal["promptID"]=signalKey(prompt.isEmpty ? approveKey:prompt)
  if prompt.isEmpty{signal["preview"]=approval ? "需要授权或确认":"需要回答"}
 }
 return signal
}
// Bound per-poll AX/OCR work, never the list of subscribed windows.
var watchOffset=0
func watchKey(_ target:Row)->String?{
 guard let app=target["id"] as? String,let pid=target["pid"] as? Int32,let window=target["window"] as? Int else{return nil}
 return "\(app):\(pid):\(window)"
}
func scan(_ q:Row)->Row{
 actions.removeAll();closers.removeAll()
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.002))
 let all=ws.runningApplications.filter{!$0.isTerminated}
 let front=ws.frontmostApplication?.processIdentifier ?? 0
 let running=all.filter{$0.activationPolicy == .regular}.compactMap{$0.bundleIdentifier}.sorted()
 let subscriptions=q["watch"] as? [Row] ?? []
 let keys=Set(subscriptions.compactMap(watchKey))
 let sampled=Set((q["_sampled"] as? [Row] ?? []).compactMap(watchKey))
 let size=min(3,subscriptions.count)
 let wanted=(0..<size).map{subscriptions[(watchOffset+$0)%subscriptions.count]}
 watchOffset=subscriptions.isEmpty ? 0:(watchOffset+size)%subscriptions.count
 let active=q["active"] as? String ?? ""
 let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [Row] ?? []
 let byPid=Dictionary(grouping:list){$0["kCGWindowOwnerPID"] as? Int32 ?? 0}
 var dialogs=[Row](),states=[Row]()
 let start=ProcessInfo.processInfo.systemUptime
 func rank(_ a:NSRunningApplication)->Int{
  if agentIDs.contains(a.bundleIdentifier ?? ""){return -2}
  if wanted.contains(where:{$0["pid"] as? Int32==a.processIdentifier}){return -1}
  if a.processIdentifier==front{return 0}
  if systemIDs.contains(a.bundleIdentifier ?? ""){return 1}
  if wanted.contains(where:{$0["pid"] as? Int32==a.processIdentifier}) || a.bundleIdentifier==active{return 2}
  return 3
 }
 let sorted=all.sorted{rank($0)<rank($1)}
 for a in sorted{
  guard let id=a.bundleIdentifier else{continue}
  if q["watchOnly"] as? Bool==true && !wanted.contains(where:{$0["pid"] as? Int32==a.processIdentifier}){continue}
  let visible=byPid[a.processIdentifier] ?? []
  guard (!visible.isEmpty || agentIDs.contains(id)),a.activationPolicy == .regular || systemIDs.contains(id) || a.processIdentifier==front else{continue}
  if rank(a)>=0 && ProcessInfo.processInfo.systemUptime-start>1.15{break}
  let wlist=wanted.filter{$0["id"] as? String==id && $0["pid"] as? Int32==a.processIdentifier}
  let app=AXUIElementCreateApplication(a.processIdentifier)
  AXUIElementSetMessagingTimeout(app,0.09)
  let banner=id=="com.apple.notificationcenterui"
  if id=="test.palm.text"{continue}
  var windows=children(app,"AXWindows")
  if let raw=readAX(app,"AXFocusedWindow"),CFGetTypeID(raw as CFTypeRef)==AXUIElementGetTypeID(){
   let focus=raw as! AX
   windows.removeAll{CFEqual($0,focus)}
   windows.insert(focus,at:0)
  }
  for w in windows.prefix(wlist.isEmpty ? 24:windows.count){
   if readAX(w,"AXMinimized") as? Bool==true{continue}
   let bounds=rect(w)
   let win=visible.first{v in
    guard let b=bounds,let r=v["kCGWindowBounds"] as? Row,let box=CGRect(dictionaryRepresentation:r as CFDictionary) else{return false}
    return matches(b,box)
   }?["kCGWindowNumber"] as? Int ?? 0
   let followed=win>0 && wlist.contains{$0["window"] as? Int==win}
   var roots=[AX]()
   if text(w,"AXSubrole").contains("Dialog") || text(w,"AXSubrole")=="AXAlert" || readAX(w,"AXModal") as? Bool==true || agentIDs.contains(id) || text(w,"AXRole")=="AXAlert"{roots=[w]}
   else{roots=children(w).filter{["AXSheet","AXAlert"].contains(text($0,"AXRole"))}}
   // A confirmation can be attached to an already modal save panel.
   for parent in roots{
    let nested=children(parent).filter{["AXSheet","AXAlert"].contains(text($0,"AXRole"))}
    if !nested.isEmpty{roots=nested;break}
   }
   if roots.isEmpty && (banner || followed || id==active || a.processIdentifier==front){
    walk(w,350,ProcessInfo.processInfo.systemUptime+0.09){x,r in
     let sub=text(x,"AXSubrole")
     if sub.contains("Dialog") || sub=="AXAlert" || r=="AXAlert" || r=="AXSheet" || (banner && (sub.contains("Notification") || text(x,"AXIdentifier").lowercased().contains("notificationbanner"))){
      roots.append(x);return false
     }
     return true
    }
   }
   if !banner && roots.isEmpty && win>0 && a.processIdentifier==front,
      let b=bounds,b.width<=740,b.height<=480,readAX(w,"AXDefaultButton") != nil,
      readAX(w,"AXCancelButton") != nil,readAX(w,"AXMinimizeButton")==nil{roots=[w]}
   if banner && roots.isEmpty,let b=bounds,b.width<550 && b.height<320{roots=[w]}
   let previousCount=dialogs.count
   for root in roots.prefix(5){
    if var item=popup(a,root,win,banner){
     item["alert"] = !banner && (["AXSheet","AXAlert"].contains(text(root,"AXRole")) || text(root,"AXSubrole")=="AXAlert" || readAX(root,"AXDefaultButton") != nil)
     // An attached sheet may be its own frontmost CG window. Keep the
     // parent for watch matching, but route taps to the actual sheet.
     if let b=rect(root),let n=visible.first(where:{v in
      guard v["kCGWindowLayer"] as? Int==0,let r=v["kCGWindowBounds"] as? Row,
            let box=CGRect(dictionaryRepresentation:r as CFDictionary) else{return false}
      return matches(b,box)
     })?["kCGWindowNumber"] as? Int{item["targetWindow"]=n}
     if !dialogs.contains(where:{$0["event"] as? String==item["event"] as? String}){dialogs.append(item)}
    }
   }
   if followed{
    let cached=sampled.contains("\(id):\(a.processIdentifier):\(win)")
    var state:Row=cached ? ["state":"unknown"] : id==cageID ? ["terminal":true,"state":"unknown"]:task(w,id)
    state["id"]=id;state["pid"]=a.processIdentifier;state["window"]=win
    if dialogs.count>previousCount{state["state"]="approval";state["promptID"]=dialogs[previousCount]["event"];state["preview"]="请查看窗口中的提示"}
    states.append(state)
   }
  }
 }
 var nextProgress=progressByWindow.filter{keys.contains($0.key)}
 for i in states.indices{
  guard let id=states[i]["id"] as? String,["com.openai.codex","com.openai.chat","com.deepseek.dsh"].contains(id),
        let pid=states[i]["pid"] as? Int32,let win=states[i]["window"] as? Int,
        let value=states[i]["state"] as? String else{continue}
  let key="\(id):\(pid):\(win)"
  var progress=progressByWindow[key] ?? ChatProgress()
  states[i]["resolved"]=true
  states[i]["state"]=progress.resolve(value,now:ProcessInfo.processInfo.systemUptime)
  nextProgress[key]=progress
 }
 progressByWindow=nextProgress
 // Capture after AX scans so cold-start OCR cannot starve other windows.
 if q["terminalSignals"] as? Bool==true{
  // AX may lose the window during resize, on another Space or when
  // minimized. Capture still verifies the exact PID, window ID and bundle.
  for target in wanted where target["id"] as? String==cageID{
   guard let key=watchKey(target),!states.contains(where:{watchKey($0)==key}) else{continue}
   let row:Row=["id":cageID,"pid":target["pid"]!,"window":target["window"]!,"state":"unknown"]
   states.append(row)
  }
  for i in states.indices where states[i]["id"] as? String==cageID && states[i]["state"] as? String=="unknown"{
   if let key=watchKey(states[i]),sampled.contains(key){continue}
   if let pid=states[i]["pid"] as? Int32,let win=states[i]["window"] as? Int{
    states[i].merge(terminalSampler.read(pid,win,retention:Double(subscriptions.count)*2+7)){_,new in new}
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
