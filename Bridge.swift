import Cocoa
import CoreImage
import UniformTypeIdentifiers
typealias AX = AXUIElement
typealias Row = [String:Any]
let ws=NSWorkspace.shared
func send(_ obj:Row){
 let data=try! JSONSerialization.data(withJSONObject:obj)
 print(String(decoding:data,as:UTF8.self)); fflush(stdout)
}
if CommandLine.arguments.count>1 {
 let f=CIFilter(name:"CIQRCodeGenerator")!
 f.setValue(readLine()!.data(using:.utf8),forKey:"inputMessage")
 let im=f.outputImage!.transformed(by:.init(scaleX:9,y:9))
 let b=NSBitmapImageRep(cgImage:CIContext().createCGImage(im,from:im.extent)!)
 try! b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
 exit(0)
}
func get(_ x:AX,_ key:String)->Any? {
 var v:CFTypeRef?
 AXUIElementCopyAttributeValue(x,key as CFString,&v)
 return v
}
func str(_ x:AX,_ key:String)->String {get(x,key) as? String ?? ""}
func child(_ x:AX)->[AX]{get(x,"AXChildren") as? [AX] ?? []}
func role(_ x:AX)->String{str(x,"AXRole")}
func names(_ x:AX)->[String] {
 var a:CFArray?
 AXUIElementCopyActionNames(x,&a)
 return a as? [String] ?? []
}
var catalog=[String:URL]()
var iconCache=[String:String]()
func appIcon(_ url:URL,_ size:Int)->String{
 let key="\(size):"+url.path+":"+iconRevision(url)
 if let cached=iconCache[key]{return cached}
 let im=ws.icon(forFile:url.path)
 guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),let ctx=NSGraphicsContext(bitmapImageRep:rep) else{return ""}
 NSGraphicsContext.saveGraphicsState()
 NSGraphicsContext.current=ctx
 ctx.imageInterpolation = .high
 im.draw(in:NSRect(x:0,y:0,width:CGFloat(size),height:CGFloat(size)))
 NSGraphicsContext.restoreGraphicsState()
 let b=rep.representation(using:.png,properties:[:])?.base64EncodedString() ?? ""
 iconCache[key]=b
 return b
}
func iconRevision(_ url:URL)->String{
 let info=Bundle(url:url)?.infoDictionary
 return (info?["CFBundleShortVersionString"] as? String ?? "")+"-"+(info?["CFBundleVersion"] as? String ?? "")
}
// Fetch the window table once, without exposing titles or private paths.
// A hidden app can still have a process entry with no on-screen window.
func runningSlots()->[Row]{
 var byPID=[Int32:[Int]]()
 let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0) as? [Row] ?? []
 for entry in list{
  guard let pid=entry["kCGWindowOwnerPID"] as? Int32,entry["kCGWindowLayer"] as? Int==0,
        let n=entry["kCGWindowNumber"] as? Int,n>0,let bounds=entry["kCGWindowBounds"] as? Row,
        let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary),rect.width>=220,rect.height>=140,
        (entry["kCGWindowAlpha"] as? Double ?? 1)>0 else{continue}
  byPID[pid,default:[]].append(n)
 }
 var rows=[Row]()
 for a in ws.runningApplications where a.activationPolicy == .regular && !a.isTerminated{
  guard let id=a.bundleIdentifier,catalog[id] != nil else{continue}
  let pid=a.processIdentifier
  for n in byPID[pid] ?? [0]{rows.append(["id":id,"pid":pid,"window":n])}
 }
 return rows
}
func apps(_ icons:Bool=false,_ compact:Bool=false,_ cached:Set<String>=[])->Row{
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.025))
 var rows=[Row](), seen=Set<String>()
 func add(_ u:URL){
 guard seen.insert(u.path).inserted,let b=Bundle(url:u),b.infoDictionary?["LSUIElement"] as? Bool != true else{return}
 let id=b.bundleIdentifier ?? u.path
 guard catalog[id]==nil else{return}
 catalog[id]=u
 rows.append(["id":id,"iconVersion":iconRevision(u),"icon":icons && !cached.contains(id) ? appIcon(u,compact ? 40:112):"","name":(FileManager.default.displayName(atPath:u.path) as NSString).deletingPathExtension,"running":NSRunningApplication.runningApplications(withBundleIdentifier:id).count>0])
 }
 catalog.removeAll()
 for a in ws.runningApplications where a.activationPolicy == .regular {if let u=a.bundleURL{add(u)}}
 for dir in ["/Applications","/System/Applications",NSHomeDirectory()+"/Applications"] {
 if let e=FileManager.default.enumerator(at:URL(fileURLWithPath:dir),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles,.skipsPackageDescendants]){
 for case let u as URL in e where u.pathExtension=="app"{add(u)}
 }}
 return ["apps":rows,"trusted":AXIsProcessTrusted()]
}
var watched=[pid_t:NSRunningApplication]()
var current:NSRunningApplication?
func dialog(_ app:AX,quick:Bool=false)->AX?{
 var budget=2200
 func find(_ x:AX,_ depth:Int)->AX?{
 if depth>54 || budget<=0{return nil};budget-=1
 let sub=str(x,"AXSubrole")
 if ["AXApplicationDialog","AXApplicationAlertDialog","AXDialog","AXSystemDialog","AXAlertDialog"].contains(sub) || (get(x,"AXModal") as? Bool == true){return x}
 if ["AXStaticText","AXButton","AXTextArea","AXTextField","AXImage","AXLink"].contains(role(x)){return nil}
 for c in child(x){if let hit=find(c,depth+1){return hit}}
 return nil
 }
 for w in get(app,"AXWindows") as? [AX] ?? []{
 if let sheet=child(w).first(where:{role($0)=="AXSheet"}){return sheet}
 if get(w,"AXModal") as? Bool==true || str(w,"AXSubrole").contains("Dialog"){return w}
 if !quick,let web=find(w,0){return web}
 }
 return nil
}
var initialized=Set<pid_t>()
var alertKeys=[String:(AX,AX,AX,String)]()
func alerts(_ q:Row)->Row{
 if let key=q["alert"] as? String{
 guard let (app,w,x,label)=alertKeys[key],let live=dialog(app),CFEqual(w,live),str(x,"AXTitle")==label else{return fail("弹窗已变化，请重新确认")}
 let outcome=AXUIElementPerformAction(x,"AXPress" as CFString)
 if outcome != .success{
 usleep(250000)
 if let visible=dialog(app),CFEqual(visible,w){return fail("未能确认操作结果，请查看 Mac")}
 }
 usleep(240000)
 }
 alertKeys.removeAll()
 watched=watched.filter{!$0.value.isTerminated}
 var targets=Array(watched.values).filter{$0.processIdentifier != current?.processIdentifier}
 if let a=current,!a.isTerminated{targets.insert(a,at:0)}
 for a in targets{
 let app=AXUIElementCreateApplication(a.processIdentifier)
 AXUIElementSetMessagingTimeout(app,0.35)
 if !initialized.contains(a.processIdentifier){
 AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
 initialized.insert(a.processIdentifier)
 }
 if a.processIdentifier != current?.processIdentifier && !a.isActive {
 let ws=get(app,"AXWindows") as? [AX] ?? []
 if !ws.contains(where:{get($0,"AXModal") as? Bool==true || str($0,"AXSubrole").contains("Dialog") || child($0).contains(where:{role($0)=="AXSheet"})}){continue}
 }
 guard let w=dialog(app,quick:q["quick"] as? Bool==true) else{continue}
 var lines=[String](), buttons=[Row](),n=0
 func visit(_ x:AX,_ d:Int){
 if d>14 || n>200{return};n+=1
 let title=str(x,"AXTitle")
 if role(x)=="AXStaticText"{let v=str(x,"AXValue");lines.append(String((v.isEmpty ? title:v).prefix(1200)))}
 if role(x)=="AXButton" && !title.isEmpty && get(x,"AXEnabled") as? Bool != false && names(x).contains("AXPress"){
 let key=String(CFHash(w))+"-"+String(CFHash(x))+"-"+String(title.hashValue)
 alertKeys[key]=(app,w,x,title);buttons.append(["key":key,"title":title])
 }
 for c in child(x){visit(c,d+1)}
 }
 visit(w,0)
 if buttons.count==1 && buttons.first?["title"] as? String=="WindowSharingSessionButton"{continue}
 return ["source":a.localizedName ?? "Mac","lines":lines,"buttons":buttons,"title":str(w,"AXTitle")]
 }
 return [:]
}
func axBox(_ x:AX)->CGRect?{
 guard let v=get(x,"AXPosition"),let s=get(x,"AXSize"),CFGetTypeID(v as CFTypeRef)==AXValueGetTypeID(),CFGetTypeID(s as CFTypeRef)==AXValueGetTypeID() else{return nil}
 var o=CGPoint.zero,z=CGSize.zero
 guard AXValueGetValue(v as! AXValue,.cgPoint,&o),AXValueGetValue(s as! AXValue,.cgSize,&z),o.x.isFinite,o.y.isFinite,z.width.isFinite,z.height.isFinite else{return nil}
 return CGRect(origin:o,size:z)
}
var refs=[String:(AX,String,String)]()
func fail(_ s:String)->Row {["error":s]}
var contextRefs=[String:(AX,String)]()
var menuOpen=false
var webEditors=Set<String>()
var webLocations=Set<String>()
var suggestedTargets=[String:AX]()
var windowRefs=[String:AX]()
func pressLocated(_ a:NSRunningApplication,_ x:AX,_ kind:String="tap",_ delta:Int=0)->Row{
 guard let rect=axBox(x),let win=windowsFor(a.processIdentifier).first,rect.height>3,rect.width>3 else{return fail("目标控件当前不可见")}
 let clipped=rect.intersection(win.rect)
 guard !clipped.isNull,clipped.height>3,clipped.width>3 else{return fail("请滚动到控件所在位置")}
 let p=CGPoint(x:clipped.midX,y:clipped.midY)
 var item:AX?
 guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&item) == .success else{return fail("控件被遮挡，请重新打开应用")}
 var found=false
 for _ in 0..<14{
 guard let el=item else{break}
 if CFEqual(el,x){found=true;break}
 guard let up=get(el,"AXParent"),CFGetTypeID(up as CFTypeRef)==AXUIElementGetTypeID() else{break}
 item=(up as! AX)
 }
 guard found else{return fail("目标控件已改变，请刷新")}
 return interact(a,win,["kind":kind,"x":Double((p.x-win.rect.minX)/win.rect.width),"y":Double((p.y-win.rect.minY)/win.rect.height),"dy":delta],nativePoint:true)
}

// Enumerate only one level per user request. Never invoke a menu by title alone.
func menuPage(_ q:Row,_ a:NSRunningApplication)->Row{
 guard q["pid"] as? Int32==a.processIdentifier,let path=q["path"] as? [String],path.count<=9 else{return fail("应用已切换，请重新打开菜单")}
 let app=AXUIElementCreateApplication(a.processIdentifier)
 guard let ref=get(app,"AXMenuBar"),CFGetTypeID(ref as CFTypeRef)==AXUIElementGetTypeID() else{return fail("应用未公开菜单栏")}
 var root=ref as! AX
 func entries(_ node:AX)->[(String,AX)]{
  let top=role(node)=="AXMenuBar"
  return child(node).prefix(240).enumerated().compactMap{idx,item in
   // The first menu belongs to macOS rather than the selected app.
   if top && idx==0{return nil}
   let title=str(item,"AXTitle")
   guard !title.isEmpty,role(item)==(top ? "AXMenuBarItem":"AXMenuItem"),get(item,"AXHidden") as? Bool != true else{return nil}
   return ("\(idx)-\(CFHash(item))-\(title.hashValue)",item)
  }
 }
 func submenu(_ item:AX)->AX?{child(item).first{role($0)=="AXMenu"}}
 for k in path{
  guard let (_,item)=entries(root).first(where:{$0.0==k}),let next=submenu(item) else{return fail("菜单已更新，请重新打开")}
  root=next
 }
 let options=entries(root)
 if let key=q["execute"] as? String{
  guard !path.isEmpty,ws.frontmostApplication?.processIdentifier==a.processIdentifier,
   let (_,item)=options.first(where:{$0.0==key}),str(item,"AXTitle")==q["title"] as? String,
   submenu(item)==nil,get(item,"AXEnabled") as? Bool==true,names(item).contains("AXPress") else{return fail("菜单或前台窗口已变化，未执行")}
  guard AXUIElementPerformAction(item,"AXPress" as CFString) == .success else{return fail("应用未接受此菜单操作")}
  return ["executed":true]
 }
 let rows:[Row]=options.map{k,item in
  let nested=submenu(item) != nil
  return ["key":k,"text":str(item,"AXTitle"),"nested":nested,"marked":!str(item,"AXMenuItemMarkChar").isEmpty,
   "enabled":get(item,"AXEnabled") as? Bool != false && (nested || (!path.isEmpty && names(item).contains("AXPress")))]
 }
 return ["commands":rows]
}

func screen(_ q:Row)->Row{
 guard AXIsProcessTrusted() else{return fail("请在 Mac 系统设置 → 隐私与安全性 → 辅助功能中允许启动程序，再重新启动掌桌")}
 guard let a=current,!a.isTerminated,a.bundleIdentifier==q["id"] as? String else{return fail("应用已退出或切换，请返回重新打开")}
 let app=AXUIElementCreateApplication(a.processIdentifier)
 AXUIElementSetMessagingTimeout(app,0.6)
 let native=q["native"] as? Bool == true
 if native && q["cmd"] as? String=="visual"{return visualPage(q,a)}
 if native && q["cmd"] as? String=="menu"{return menuPage(q,a)}
 if native && q["escape"] as? Bool==true && menuOpen && ws.frontmostApplication?.processIdentifier==a.processIdentifier{
 for down in [true,false]{CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down)?.postToPid(a.processIdentifier)}
 usleep(110000)
 }
 if let expected=q["windowTitle"] as? String,let focused=get(app,"AXFocusedWindow"),CFGetTypeID(focused as CFTypeRef)==AXUIElementGetTypeID(),str(focused as! AX,"AXTitle") != expected{return fail("窗口已切换，请核对会话")}
 if let check=q["conversation"] as? String,!check.isEmpty{
 guard let (x,old)=contextRefs[check],str(x,"AXValue")+str(x,"AXTitle")==old else{return fail("会话已经切换，请核对后再试")}
 }
 if let k=q["checkField"] as? String{
 guard let (input,kind,_)=refs[k],kind=="edit",str(input,"AXValue")==q["before"] as? String else{return fail("草稿发生变化，未发送")}
 }
 if native,let k=q["window"] as? String{
 guard let target=windowRefs[k] else{return fail("窗口已变化")}
 a.activate(options:[])
 guard AXUIElementPerformAction(target,"AXRaise" as CFString) == .success else{return fail("无法切换窗口")}
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.2))
 }
 if native,let k=q["scroll"] as? String{
 guard let target=suggestedTargets[k],let rect=axBox(target) else{return fail("列表已变化")}
 let delta=Int(min(rect.height*0.78,900))*(q["up"] as? Bool==true ? 1:-1)
 let out=pressLocated(a,target,"scroll",delta)
 if !out.isEmpty{return out}
 usleep(220000)
 }
 if let key=q["key"] as? String {
 guard let (x,op,label)=refs[key], (get(x,"AXEnabled") as? Bool) != false, str(x,"AXTitle")==label else{return fail("控件已变化，请刷新")}
 let result:AXError
 if op=="edit" {
 guard let t=q["text"] as? String,t.count<=12000 else{return fail("文本过长")}
 if let oldValue=q["before"] as? String,oldValue != str(x,"AXValue"){return fail("Mac 上的文本已变化，请刷新后再试")}
 if webEditors.contains(key) && role(x)=="AXTextArea"{
 let old=str(x,"AXValue")
 guard (q["before"] as? String)==old else{return fail("桌面草稿已改变，请刷新后重试")}
 a.activate(options:[.activateIgnoringOtherApps])
 AXUIElementPerformAction(x,"AXPress" as CFString)
 AXUIElementSetAttributeValue(x,"AXFocused" as CFString,kCFBooleanTrue)
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.3))
 guard ws.frontmostApplication?.processIdentifier==a.processIdentifier, let foc=get(app,"AXFocusedUIElement"),CFEqual(foc as CFTypeRef,x) else{return fail("未能聚焦桌面输入框")}
 var range=CFRange(location:0,length:old.utf16.count)
 let sel=AXValueCreate(.cfRange,&range)!
 guard AXUIElementSetAttributeValue(x,"AXSelectedTextRange" as CFString,sel) == .success else{return fail("无法选中原草稿")}
 guard !t.contains("\n"),!t.contains("\r"),!t.contains("\t"),t.utf16.count<=1800 else{return fail("当前编辑器只支持单行草稿，最长 1800 字符")}
 guard let focus=get(app,"AXFocusedUIElement"),CFEqual(focus as CFTypeRef,x),ws.frontmostApplication?.processIdentifier==a.processIdentifier else{return fail("输入焦点已改变")}
 if !t.isEmpty || !old.isEmpty{
 let units=Array(t.utf16)
 for down in [true,false]{
 let ev=CGEvent(keyboardEventSource:nil,virtualKey:t.isEmpty ? 51:0,keyDown:down)!
 ev.flags=[]
 if !units.isEmpty{ev.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)}
 ev.postToPid(a.processIdentifier)
 }
 }
 result = .success
 usleep(260000)
 if str(x,"AXValue").trimmingCharacters(in:.newlines) != t.trimmingCharacters(in:.newlines){return fail("应用未保留输入，草稿仍保留在平板上")}
 }else{
 if native{a.activate(options:[]);AXUIElementSetAttributeValue(x,"AXFocused" as CFString,kCFBooleanTrue)}
 result=AXUIElementSetAttributeValue(x,"AXValue" as CFString,t as CFString)
 if native && role(x)=="AXTextArea"{
 usleep(110000)
 if str(x,"AXValue").trimmingCharacters(in:.newlines) != t.trimmingCharacters(in:.newlines){return fail("无法确认输入，未发送")}
 }
 if native && q["go"] as? Bool==true && webLocations.contains(key) && result == .success{
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.15))
 guard ws.frontmostApplication?.processIdentifier==a.processIdentifier,let focus=get(app,"AXFocusedUIElement"),CFEqual(focus as CFTypeRef,x),str(x,"AXValue")==t,let url=URL(string:t),["https","http"].contains(url.scheme?.lowercased() ?? ""),url.host != nil else{return fail("地址栏未确认，请输入完整的网页网址")}
 for down in [true,false]{CGEvent(keyboardEventSource:nil,virtualKey:36,keyDown:down)?.postToPid(a.processIdentifier)}
 }
 }
 }else if op=="range"{
 guard let v=q["number"] as? Double,let lo=get(x,"AXMinValue") as? Double, let hi=get(x,"AXMaxValue") as? Double,v>=lo,v<=hi else{return fail("数值超出范围")}
 result=AXUIElementSetAttributeValue(x,"AXValue" as CFString,NSNumber(value:v))
 }else if op=="select"{result=AXUIElementSetAttributeValue(x,"AXSelected" as CFString,kCFBooleanTrue)}
 else if op=="point"{
 let response=pressLocated(a,x)
 if !response.isEmpty{return response}
 result = .success
 }
 else if native && ["AXPopUpButton","AXMenuItem"].contains(role(x)),let rect=axBox(x),let win=windowsFor(a.processIdentifier).first,win.rect.contains(CGPoint(x:rect.midX,y:rect.midY)),rect.height>4{
 let response=interact(a,win,["kind":"tap","x":Double((rect.midX-win.rect.minX)/win.rect.width),"y":Double((rect.midY-win.rect.minY)/win.rect.height)],nativePoint:true)
 if response["error"] != nil{return response}
 result = .success
 }
 else{result=AXUIElementPerformAction(x,op as CFString)}
 refs.removeAll()
 if result != .success{return fail("应用未接受此操作，请刷新查看")}
 usleep(160000)
 }
 let windows=get(app,"AXWindows") as? [AX] ?? []
 var root=windows.first
 if let w=get(app,"AXFocusedWindow"),CFGetTypeID(w as CFTypeRef)==AXUIElementGetTypeID(){root=(w as! AX)}
 var modal=false
 for w in windows {
 if let sheet=child(w).first(where:{role($0)=="AXSheet"}){root=sheet;modal=true;break}
 if get(w,"AXModal") as? Bool==true || str(w,"AXSubrole").contains("Dialog"){root=w;modal=true;break}
 }
 var containers=[Row](),windowList=[Row]()
 contextRefs.removeAll();windowRefs.removeAll();webLocations.removeAll();webEditors.removeAll();suggestedTargets.removeAll()
 if native{
 for w in windows where get(w,"AXMinimized") as? Bool != true{
 let k=String(CFHash(w));windowRefs[k]=w
 windowList.append(["key":k,"title":str(w,"AXTitle"),"active":root.map{CFEqual(w,$0)} ?? false])
 }
 }
 var rows=[Row](), next=[String:(AX,String,String)](),count=0
 let frame=root.flatMap(axBox) ?? .zero
 func walk(_ x:AX,_ depth:Int,_ parent:String="",_ sidebar:Bool=false,_ block:Int=0,_ region:String="",_ groupID:Int=0,_ parentBox:Int=0,_ web:Bool=false){
 if depth>62 || count>=3200 || rows.count>=1400{return}
 count+=1
 let r=role(x)
 if r.isEmpty || str(x,"AXSubrole").contains("Secure") || get(x,"AXProtectedContent") as? Bool==true{return}
 var boxID=parentBox
 let isWeb=web || r=="AXWebArea"
 let sub=str(x,"AXSubrole")
 let title=str(x,"AXTitle"), desc=str(x,"AXDescription")
 if native && ["AXGroup","AXScrollArea","AXWebArea","AXTabGroup","AXToolbar","AXList","AXOutline","AXSplitGroup","AXTable","AXMenu","AXRow","AXCell","AXSplitView","AXRadioGroup"].contains(r),let box=axBox(x),box.width>3,box.height>3{
 boxID=count
 let k=String(CFHash(x))
 if ["AXList","AXScrollArea","AXTable","AXOutline","AXWebArea"].contains(r){suggestedTargets[k]=x}
 containers.append(["node":count,"parent":parentBox,"role":r,"sub":sub,"x":Int(box.minX-frame.minX),"y":Int(box.minY-frame.minY),"w":Int(box.width),"h":Int(box.height),"key":k])
 }
 let field=["AXTextField","AXTextArea","AXComboBox"].contains(r)
 let value=field || ["AXStaticText","AXCheckBox","AXRadioButton","AXSlider","AXPopUpButton","AXSwitch","AXValueIndicator","AXProgressIndicator","AXIncrementor"].contains(r) ? get(x,"AXValue") : nil
 let val=(value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
 var label=[title,desc,str(x,"AXPlaceholderValue"),str(x,"AXHelp")].first(where:{!$0.isEmpty}) ?? ""
 if native && label.isEmpty,let ref=get(x,"AXTitleUIElement"),CFGetTypeID(ref as CFTypeRef)==AXUIElementGetTypeID(){
 let l=ref as! AX
 label=[str(l,"AXTitle"),str(l,"AXValue")].first(where:{!$0.isEmpty}) ?? ""
 }
 var op="",settable=DarwinBoolean(false)
 if field {
 AXUIElementIsAttributeSettable(x,"AXValue" as CFString,&settable)
 if settable.boolValue && val.count<=12000{op="edit"}
 }else if r=="AXRow" || r=="AXCell" {
 AXUIElementIsAttributeSettable(x,"AXSelected" as CFString,&settable)
 if settable.boolValue{op="select"}
 }
 if native && r=="AXSlider"{
 AXUIElementIsAttributeSettable(x,"AXValue" as CFString,&settable)
 if settable.boolValue{op="range"}
 }
 if op.isEmpty && !field && ((native && ["AXButton","AXMenuItem","AXMenuItemCheckbox","AXLink","AXRow","AXCheckBox","AXRadioButton","AXPopUpButton"].contains(r)) || names(x).contains("AXPress")){op="AXPress"}
 let region2 = ["AXMenu","AXList","AXTable","AXOutline","AXTabGroup","AXToolbar","AXMenuBar","AXMenuItem"].contains(r) ? r:region
 let groupID2 = r=="AXGroup" || r=="AXRow" ? count:groupID
 if native && !isWeb && !field && (op=="AXPress" || op.isEmpty) && ["AXButton","AXMenuButton","AXSwitch","AXDisclosureTriangle","AXCheckBox","AXRadioButton","AXLink","AXTab"].contains(r){
 op=names(x).contains("AXPress") ? "AXPress":"point"
 }
 let group=native && ["AXParagraph","AXListItem","AXHeading","AXCell","AXRow"].contains(r) ? count : block
 var nextParent=parent
 let inSide=sidebar || (native && ["AXLandmarkNavigation","AXSourceList","AXNavigation"].contains(str(x,"AXSubrole")))
 if (native && r=="AXSlider") || (native && !label.isEmpty && ["AXStaticText","AXValueIndicator","AXProgressIndicator","AXDisclosureTriangle"].contains(r)) || !op.isEmpty || field || !val.isEmpty || (!label.isEmpty && ["AXHeading","AXImage","AXButton","AXLink"].contains(r)){
 let k=native ? "\(CFHash(x))-\(label.hashValue)-\(op)" : String(count)+"-"+String(CFHash(x))
 let enabled=get(x,"AXEnabled") as? Bool != false
 if enabled && !op.isEmpty{next[k]=(x,op,title)}
 var item:Row=["key":k,"role":r,"label":String(label.prefix(300)),"value":String(val.prefix(12000)),"op":enabled ? op:""]
 if native{
 if op=="range"{item["min"]=get(x,"AXMinValue") as? Double ?? 0;item["max"]=get(x,"AXMaxValue") as? Double ?? 1}
 if !isWeb && r=="AXStaticText"{contextRefs[k]=(x,val+title)}
 if field && isWeb{webEditors.insert(k)}
 if field && region2=="AXToolbar" && r=="AXTextField" && sub != "AXSearchField"{webLocations.insert(k)}
 item["container"]=boxID;item["node"]=count;item["web"]=isWeb
 if !isWeb && region2=="AXList" && r=="AXStaticText" && !label.isEmpty && enabled{
 next[k]=(x,"point",title);item["canChoose"]=true
 }
 item["region"]=region2;item["group"]=groupID;item["block"]=group;item["sub"]=str(x,"AXSubrole");item["parent"]=parent;item["enabled"]=enabled;item["side"]=inSide
 item["selected"]=get(x,"AXSelected") as? Bool ?? false
 if let box=axBox(x){
 item["x"]=Int(box.minX-frame.minX);item["y"]=Int(box.minY-frame.minY)
 item["w"]=Int(box.width);item["h"]=Int(box.height)
 }
 if !op.isEmpty && (!label.isEmpty || ["AXButton","AXLink","AXMenuButton"].contains(r)){nextParent=k}
 }
 rows.append(item)
 }
 if !field {for c in child(x){walk(c,depth+1,nextParent,inSide,group,region2,groupID2,boxID,isWeb)}}
 }
 if let w=root{walk(w,0)}
 menuOpen=rows.contains{ ($0["region"] as? String ?? "").hasPrefix("AXMenu") }
 refs=next
 return ["pid":a.processIdentifier,"windows":windowList,"containers":containers,"width":frame.width,"height":frame.height,"name":a.localizedName ?? "","title":root.map{str($0,"AXTitle")} ?? "","modal":modal,"rows":rows,"limited":count>=3200 || rows.count>=1400]
}
import ScreenCaptureKit

struct AppWindow {
 let number:CGWindowID
 let rect:CGRect
 var stamp:String{"\(number):\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))"}
}
func windowsFor(_ pid:pid_t,includeHidden:Bool=false)->[AppWindow]{
 let options:CGWindowListOption=includeHidden ? [.excludeDesktopElements]:[.optionOnScreenOnly,.excludeDesktopElements]
 let info=CGWindowListCopyWindowInfo(options,kCGNullWindowID) as? [Row] ?? []
 var normal=[AppWindow](),panels=[AppWindow]()
 for w in info where w["kCGWindowOwnerPID"] as? Int32==pid{
  guard let layer=w["kCGWindowLayer"] as? Int,layer>=0,layer<20,
        let id=w["kCGWindowNumber"] as? UInt32,let b=w["kCGWindowBounds"] as? Row,
        let r=CGRect(dictionaryRepresentation:b as CFDictionary),r.width>90,r.height>60,
        includeHidden || (w["kCGWindowAlpha"] as? Double ?? 1)>0 else{continue}
  let window=AppWindow(number:id,rect:r)
  if layer==0{normal.append(window)}else{panels.append(window)}
 }
 // Accept an app's floating main panel, never an unrelated overlay.
 if normal.isEmpty,!panels.isEmpty{
  let ax=AXUIElementCreateApplication(pid)
  AXUIElementSetMessagingTimeout(ax,0.1)
  let frames=(get(ax,"AXWindows") as? [AX] ?? []).compactMap(axBox)
  return panels.filter{panel in frames.contains(panel.rect)}
 }
 return normal
}
struct WindowRecovery{
 var since=Date()
 var attempted=false
 var reopened=false
 var opening=true
}
var windowRecovery=WindowRecovery()
func restoreWindow(_ app:NSRunningApplication,target:CGWindowID?=nil){
 let pid=app.processIdentifier
 if app.isHidden{app.unhide()}
 app.activate(options:[])
 let ax=AXUIElementCreateApplication(pid)
 AXUIElementSetMessagingTimeout(ax,0.15)
 var candidates=(get(ax,"AXWindows") as? [AX] ?? []).filter{win in
  guard let rect=axBox(win) else{return get(win,"AXMinimized") as? Bool==true}
  return rect.width>90 && rect.height>60
 }
 if let target{
  guard let rect=windowsFor(pid,includeHidden:true).first(where:{$0.number==target})?.rect else{return}
  candidates=candidates.filter{axBox($0)==rect}
  guard candidates.count==1 else{return}
 }
 let window=candidates.first{get($0,"AXMain") as? Bool==true} ??
            candidates.first{get($0,"AXMinimized") as? Bool==true} ?? candidates.first
 if let win=window{
  if get(win,"AXMinimized") as? Bool==true{
   AXUIElementSetAttributeValue(win,"AXMinimized" as CFString,kCFBooleanFalse)
  }
  AXUIElementPerformAction(win,"AXRaise" as CFString)
 }
}
func recoverWindow(_ app:NSRunningApplication)->Row{
 if !windowRecovery.opening && !windowRecovery.attempted{windowRecovery.since=Date()}
 let age=Date().timeIntervalSince(windowRecovery.since)
 if !windowRecovery.attempted{
  windowRecovery.attempted=true
  restoreWindow(app)
 }else if age>0.8,windowRecovery.opening,!windowRecovery.reopened,app.isFinishedLaunching,
          let url=app.bundleURL{
  // One Dock-style reopen on an explicit launch only. Never create documents
  // or reopen an app after the user has closed the last visible window.
  windowRecovery.reopened=true
  let config=NSWorkspace.OpenConfiguration()
  config.createsNewApplicationInstance=false
  ws.openApplication(at:url,configuration:config,completionHandler:nil)
 }
 if age<(windowRecovery.opening ? 8:2){
  return ["waitingWindow":windowRecovery.opening ? "正在打开窗口…":"正在恢复窗口…"]
 }
 let name=app.localizedName ?? "应用"
 return ["missingWindow":name+" 没有提供可操作的窗口。请稍后重试。仅在菜单栏运行的应用可能没有独立窗口。"]
}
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
var activeFilter:SCContentFilter?
var capturedID:CGWindowID=0
var priorJPEG=Data()
var seq=0
var lastFrame:String=""
var lastTime=Date.distantPast
func captureWindow(_ w:AppWindow,_ a:NSRunningApplication,_ pixels:Int)->CGImage?{
 if capturedID != w.number || activeFilter==nil{
 let window:SCWindow?=waitResult{done in
 SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){content,_ in
 done(content?.windows.first{$0.windowID==w.number && $0.owningApplication?.processID==a.processIdentifier})
 }}
 guard let window=window else{return nil}
 activeFilter=SCContentFilter(desktopIndependentWindow:window)
 capturedID=w.number
 }
 let cfg=SCStreamConfiguration()
 cfg.showsCursor=false
 cfg.ignoreShadowsSingleWindow=true
 cfg.scalesToFit=true
 let r=w.rect
 let scale=min(2.0,CGFloat(max(720,min(2400,pixels)))/max(r.width,r.height))
 cfg.width=Int((r.width*scale).rounded())
 cfg.height=Int((r.height*scale).rounded())
 let image:CGImage?=waitResult{done in
 SCScreenshotManager.captureImage(contentFilter:activeFilter!,configuration:cfg){im,_ in done(im)}
 }
 return image
}
import Vision

// Explicit, local-only fallback for text drawn outside the AX hierarchy.
struct VisualText{
 let text:String
 let box:CGRect
 let stamp:String
 let pid:pid_t
 let created:Date
}
var visualTargets=[String:VisualText]()
func visualPage(_ q:Row,_ a:NSRunningApplication)->Row{
 let pid=a.processIdentifier
 guard q["pid"] as? Int32==pid,ws.frontmostApplication?.processIdentifier==pid,
 let w=windowsFor(pid).first else{return fail("请先把目标窗口切到 Mac 前台")}
 guard CGPreflightScreenCaptureAccess() else{return fail("识别自绘文字需要 Mac 屏幕录制权限，普通控件模式仍可使用")}
 let old=(q["visualKey"] as? String).flatMap{visualTargets[$0]}
 visualTargets.removeAll()
 if q["visualKey"] != nil{
  guard let old=old,old.stamp==w.stamp,old.pid==pid,Date().timeIntervalSince(old.created)<45 else{return fail("窗口或文字已变化，请重新识别")}
 }
 guard let image=captureWindow(w,a,2400) else{return fail("未能读取当前窗口")}
 let req=VNRecognizeTextRequest()
 req.recognitionLevel = .accurate
 req.recognitionLanguages=["zh-Hans","en-US"]
 req.usesLanguageCorrection=false
 do{try VNImageRequestHandler(cgImage:image,options:[:]).perform([req])}catch{return fail("本机文字识别不可用")}
 guard ws.frontmostApplication?.processIdentifier==pid,windowsFor(pid).first?.stamp==w.stamp else{return fail("窗口已切换，请重新识别")}
 var lines=[VisualText]()
 for item in (req.results ?? []).prefix(200){
  guard let r=item.topCandidates(1).first,r.confidence>=0.5,!r.string.isEmpty else{continue}
  let box=item.boundingBox
  lines.append(VisualText(text:r.string,box:box,stamp:w.stamp,pid:pid,created:Date()))
 }
 if let old=old{
  let hits=lines.filter{$0.text==old.text && $0.box.contains(CGPoint(x:old.box.midX,y:old.box.midY)) && old.box.contains(CGPoint(x:$0.box.midX,y:$0.box.midY))}
  guard hits.count==1,let hit=hits.first else{return fail("文字内容或位置已变化，未点击")}
  return interact(a,w,["kind":"tap","x":Double(hit.box.midX),"y":Double(1-hit.box.midY)],nativePoint:true)
 }
 let rows:[Row]=lines.map{t in
  let key=UUID().uuidString;visualTargets[key]=t
  return ["key":key,"text":t.text]
 }
 return ["lines":rows]
}

func windowFrame(_ w:AppWindow,_ a:NSRunningApplication,_ q:Row,_ count:Int)->Row{
 guard CGPreflightScreenCaptureAccess() else{return fail("请在 Mac 系统设置的屏幕与系统音频录制中授权启动程序，然后重新启动")}
 let r=w.rect
 let image=captureWindow(w,a,q["pixels"] as? Int ?? 1920)
 guard let image=image,let jpg=NSBitmapImageRep(cgImage:image).representation(using:.jpeg,properties:[.compressionFactor:0.84]) else{activeFilter=nil;return fail("未能读取窗口，请检查屏幕录制权限")}
 lastFrame=w.stamp;lastTime=Date()
 if jpg != priorJPEG{seq+=1;priorJPEG=jpg}
 var response:Row=["seq":seq,"stamp":w.stamp,"width":r.width,"height":r.height,"count":count]
 if q["known"] as? Int != seq{response["jpeg"]=jpg.base64EncodedString()}
 return response
}
func cycleWindow(_ a:NSRunningApplication,_ target:AppWindow)->Bool{
 let ax=AXUIElementCreateApplication(a.processIdentifier)
 for w in get(ax,"AXWindows") as? [AX] ?? []{
 guard let v=get(w,"AXPosition"),let s=get(w,"AXSize") else{continue}
 var origin=CGPoint.zero,size=CGSize.zero
 AXValueGetValue(v as! AXValue,.cgPoint,&origin)
 AXValueGetValue(s as! AXValue,.cgSize,&size)
 if abs(origin.x-target.rect.minX)<3 && abs(origin.y-target.rect.minY)<3 && abs(size.width-target.rect.width)<3 && abs(size.height-target.rect.height)<3{
 return AXUIElementPerformAction(w,"AXRaise" as CFString) == .success
 }
 }
 return false
}
// Clipboard traffic is explicit. Do not overwrite a newer copy made during paste.
func macKey(_ pid:pid_t,_ code:CGKeyCode,_ flags:CGEventFlags=[]){
 for down in [true,false]{
  let event=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
  event?.flags=flags
  event?.postToPid(pid)
 }
}
func pasteText(_ text:String,_ pid:pid_t,_ field:AX)->Row{
 guard !text.isEmpty,text.utf8.count<=32768,!text.contains("\0") else{return fail("请使用 32 KB 以内的文字")}
 let board=NSPasteboard.general
 let before=board.changeCount
 var saved=[NSPasteboardItem](),total=0
 for item in board.pasteboardItems ?? []{
  let copy=NSPasteboardItem()
  for type in item.types{
   guard let data=item.data(forType:type),data.count<=8*1024*1024-total,copy.setData(data,forType:type)
   else{return fail("Mac 剪贴板内容过大或无法暂存，请改用直接写入")}
   total+=data.count
  }
  saved.append(copy)
 }
 let ax=AXUIElementCreateApplication(pid)
 guard board.changeCount==before,ws.frontmostApplication?.processIdentifier==pid,
       let focused=get(ax,"AXFocusedUIElement"),CFEqual(focused as CFTypeRef,field) else{return fail("焦点或剪贴板已改变，请重试")}
 board.clearContents()
 let copied=board.setString(text,forType:.string)
 let owned=board.changeCount
 defer{
  if board.changeCount==owned{
   board.clearContents()
   if !saved.isEmpty{board.writeObjects(saved)}
  }
 }
 guard copied else{return fail("无法暂存文字")}
 macKey(pid,9,.maskCommand)
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.24))
 return [:]
}
// Remote IME commits are bound to the field, process and window that armed it.
struct TextFocus {
 let pid:pid_t
 let stamp:String
 let field:AX
 let manual:Bool
 let secure:Bool
 let id=UUID().uuidString
 var key:String{(secure ? "secure:":"")+id}
}
var inputFocus:TextFocus?
// A long press on read-only text must never copy a different field's old selection.
var copySource:(pid:pid_t,stamp:String,point:CGPoint,element:AX,expiry:Date)?
func staticLabel(_ point:CGPoint,_ pid:pid_t)->AX?{
 var item:AX?,owner:pid_t=0
 guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&item) == .success,
       let item,role(item)=="AXStaticText",!str(item,"AXSubrole").contains("Secure"),
       get(item,"AXProtectedContent") as? Bool != true,axBox(item)?.contains(point)==true else{return nil}
 AXUIElementGetPid(item,&owner)
 return owner==pid ? item:nil
}
func secureEditor(_ field:AX)->Bool{
 guard role(field)=="AXTextField" else{return false}
 return str(field,"AXSubrole").contains("Secure") || get(field,"AXProtectedContent") as? Bool==true
}
func ordinaryEditor(_ field:AX)->Bool{
 if str(field,"AXSubrole").contains("Secure") || get(field,"AXProtectedContent") as? Bool==true{return false}
 if ["AXTextArea","AXTextField","AXComboBox"].contains(role(field)) || get(field,"AXEditable") as? Bool==true{return true}
 var flag=DarwinBoolean(false)
 return AXUIElementIsAttributeSettable(field,kAXSelectedTextAttribute as CFString,&flag) == .success && flag.boolValue
}
func editorAt(_ pos:CGPoint,_ pid:pid_t)->AX?{
 var item:AX?
 guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pos.x),Float(pos.y),&item) == .success else{return nil}
 for _ in 0..<9{
  guard let el=item else{break}
  var owner:pid_t=0
  AXUIElementGetPid(el,&owner)
  if owner != pid || str(el,"AXSubrole").contains("Secure") || get(el,"AXProtectedContent") as? Bool==true{return nil}
  if ordinaryEditor(el){return el}
  if ["AXWindow","AXButton","AXLink","AXMenuItem"].contains(role(el)){break}
  guard let parent=get(el,"AXParent"),CFGetTypeID(parent as CFTypeRef)==AXUIElementGetTypeID() else{break}
  item=(parent as! AX)
 }
 return nil
}
// Web terminals expose a single-cell textarea at the caret. Its parent
// includes the scrollback, so only accept the focused cell's current line.
func caretLine(_ field:AX)->CGRect?{
 guard role(field)=="AXTextArea",ordinaryEditor(field),
       get(field,"AXFocused") as? Bool==true,
       let box=axBox(field),box.width<=32,box.height>0,box.height<=48,
       let raw=get(field,"AXParent"),CFGetTypeID(raw as CFTypeRef)==AXUIElementGetTypeID(),
       let container=axBox(raw as! AX),container.width>box.width*3 else{return nil}
 let line=CGRect(x:container.minX,y:box.minY,width:container.width,height:box.height)
 return line.insetBy(dx:0,dy:-max(10,box.height)).intersection(container)
}
func allowsInput(_ field:AX,_ manual:Bool)->Bool{
 if ordinaryEditor(field){return true}
 guard manual, !str(field,"AXSubrole").contains("Secure"),
       get(field,"AXProtectedContent") as? Bool != true,
       get(field,"AXFocused") as? Bool == true else{return false}
 return ["AXWebArea","AXGroup","AXScrollArea"].contains(role(field))
}
func matchesCanvas(_ rect:CGRect,_ w:AppWindow,_ pid:pid_t,_ desktop:Bool,_ original:Bool)->Bool{
 if desktop{return rect.intersects(w.rect)}
 let bounds=w.rect.insetBy(dx:-1,dy:-1)
 if bounds.contains(rect) && rect.insetBy(dx:-1,dy:-1).contains(w.rect){return true}
 guard original,bounds.contains(rect),let front=windowsFor(pid).first else{return false}
 return front.number != w.number && front.rect.equalTo(rect)
}
// Ask for geometry only. Do not read the text or the selected string.
func insertionPoint(_ field:AX,_ w:AppWindow)->CGPoint?{
 guard let raw=get(field,"AXSelectedTextRange"),CFGetTypeID(raw as CFTypeRef)==AXValueGetTypeID() else{return nil}
 var selection=CFRange(),rect=CGRect.zero
 guard AXValueGetValue(raw as! AXValue,.cfRange,&selection),selection.location>=0 else{return nil}
 selection.length=0
 var result:CFTypeRef?
 guard let range=AXValueCreate(.cfRange,&selection),
       AXUIElementCopyParameterizedAttributeValue(field,"AXBoundsForRange" as CFString,range,&result) == .success,
       let result,CFGetTypeID(result)==AXValueGetTypeID(),
       AXValueGetValue(result as! AXValue,.cgRect,&rect),rect.height>0,rect.height<200 else{return nil}
 let point=CGPoint(x:rect.midX,y:rect.midY)
 return w.rect.contains(point) ? point:nil
}
func editorGeometry(_ q:Row,_ w:AppWindow,_ pid:pid_t)->Row{
 guard let key=q["editor"] as? String,let focus=inputFocus,key==focus.key,
       focus.pid==pid,focus.stamp==w.stamp,ws.frontmostApplication?.processIdentifier==pid else{return [:]}
 let app=AXUIElementCreateApplication(pid)
 AXUIElementSetMessagingTimeout(app,0.06)
 guard let current=get(app,"AXFocusedUIElement"),CFEqual(current as CFTypeRef,focus.field),
       allowsInput(focus.field,focus.manual) else{return [:]}
 let point=insertionPoint(focus.field,w) ?? caretLine(focus.field).map{CGPoint(x:$0.midX,y:$0.midY)}
 guard let point,w.rect.contains(point) else{return [:]}
 return ["anchorX":(point.x-w.rect.minX)/w.rect.width,"anchorY":(point.y-w.rect.minY)/w.rect.height]
}
func armEditor(_ pid:pid_t,_ w:AppWindow,_ point:CGPoint?,_ desktop:Bool,original:Bool=false,manual:Bool=false,secureKeyboard:Bool=false)->Row {
 inputFocus=nil
 let app=AXUIElementCreateApplication(pid)
 AXUIElementSetMessagingTimeout(app,0.15)
 guard ws.frontmostApplication?.processIdentifier==pid,
 let rawWin=get(app,"AXFocusedWindow"),CFGetTypeID(rawWin as CFTypeRef)==AXUIElementGetTypeID(),
 let rect=axBox(rawWin as! AX),matchesCanvas(rect,w,pid,desktop,original),
 let raw=get(app,"AXFocusedUIElement"),CFGetTypeID(raw as CFTypeRef)==AXUIElementGetTypeID() else{return [:]}
 let field=raw as! AX
 let secure=secureKeyboard && secureEditor(field)
 guard secure || allowsInput(field,manual) else{return [:]}
 if let pos=point{
  guard axBox(field)?.insetBy(dx:-3,dy:-3).contains(pos)==true || caretLine(field)?.contains(pos)==true || editorAt(pos,pid).map({CFEqual($0,field)})==true else{return [:]}
 }
 let focus=TextFocus(pid:pid,stamp:w.stamp,field:field,manual:manual,secure:secure)
 inputFocus=focus
 var data:Row=["focus":focus.key,"editable":true]
 if let b=axBox(field){
  let insertion=secure ? point : insertionPoint(field,w) ?? point
  let x=insertion?.x ?? b.midX,y=insertion?.y ?? b.midY
  data["anchorX"]=Double((x-w.rect.minX)/w.rect.width)
  data["anchorY"]=Double((y-w.rect.minY)/w.rect.height)
 }
 return data
}
func rangeIndex(_ field:AX,_ p:CGPoint)->Int?{
 var pos=p,raw:CFTypeRef?,r=CFRange()
 guard let value=AXValueCreate(.cgPoint,&pos),
 AXUIElementCopyParameterizedAttributeValue(field,kAXRangeForPositionParameterizedAttribute as CFString,value,&raw) == .success,
 let raw=raw,CFGetTypeID(raw)==AXValueGetTypeID(),AXValueGetValue(raw as! AXValue,.cfRange,&r),r.location>=0 else{return nil}
 return r.location
}
// Some AppKit panels report layer zero. Keep the containing window as the
// video canvas so opening a picker does not start a new resize transaction.
func canvas(_ windows:[AppWindow],_ original:Bool)->AppWindow?{
 guard let front=windows.first,original else{return windows.first}
 return windows.dropFirst().first{parent in
  parent.rect.contains(front.rect) && parent.rect.width*parent.rect.height > front.rect.width*front.rect.height*1.2
 } ?? front
}
func interact(_ a:NSRunningApplication,_ w:AppWindow,_ q:Row,nativePoint:Bool=false,desktop:Bool=false)->Row{
 guard AXIsProcessTrusted() else{return fail("请先授予辅助功能权限")}
 guard nativePoint || (lastFrame==w.stamp && q["stamp"] as? String==lastFrame && Date().timeIntervalSince(lastTime)<4) else{return fail("窗口位置已变，请再点一次")}
 let pid=a.processIdentifier
 if q["focus"] != nil && ws.frontmostApplication?.processIdentifier != pid{return fail("已切换应用，请重新点击输入框")}
 if ws.frontmostApplication?.processIdentifier != pid{
 a.activate(options:[])
 // Wait only until the target is frontmost. Never replay the original event.
 let until=ProcessInfo.processInfo.systemUptime+0.45
 while ws.frontmostApplication?.processIdentifier != pid && ProcessInfo.processInfo.systemUptime<until{
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.015))
 }
 }
 guard ws.frontmostApplication?.processIdentifier==pid,desktop || canvas(windowsFor(pid),q["originalUI"] as? Bool==true)?.stamp==w.stamp else{return fail("请等待目标窗口回到前台")}
 let kind=q["kind"] as? String ?? ""
 if desktop && q["native"] as? Bool==true && (kind=="showDesktop" || kind=="allWindows"){
  let task=Process()
  task.executableURL=URL(fileURLWithPath:"/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
  task.arguments=[kind=="showDesktop" ? "1":"0"]
  do{try task.run()}catch{return fail("无法打开 Mac 调度中心")}
  return [:]
 }
 if kind=="copy",let source=copySource{
  copySource=nil
  guard source.pid==pid,source.stamp==w.stamp,source.expiry>Date(),
        let item=staticLabel(source.point,pid),CFEqual(item,source.element) else{return fail("文字已变化，请重新长按")}
  let value=str(item,"AXValue")
  guard !value.isEmpty,value.utf8.count<=32768 else{return fail("请长按后拖选要复制的文字")}
  return ["clipboard":value]
 }
 copySource=nil
 let secureKeyboard=q["secureKeyboard"] as? Bool==true && q["originalUI"] as? Bool==true && q["native"] as? Bool==true
 var secureCommit=false
 var validatedEditor:AX?
 if let key=q["focus"] as? String{
  let ax=AXUIElementCreateApplication(pid)
  guard let focus=inputFocus,focus.key==key,focus.pid==pid,focus.stamp==w.stamp,
   let f=get(ax,"AXFocusedUIElement"),CFEqual(f as CFTypeRef,focus.field),
   focus.secure ? secureEditor(focus.field) : allowsInput(focus.field,focus.manual)
   else{return fail("输入位置已改变，请重新点选")}
  validatedEditor=focus.field
  if focus.secure{
   guard ["type","delete","enter"].contains(kind),q["originalUI"] as? Bool==true else{return fail("密码框仅允许键盘输入")}
   secureCommit=true
  }
 }
 if kind=="keyboard"{
  let result=armEditor(pid,w,nil,desktop,original:q["originalUI"] as? Bool==true,manual:q["manual"] as? Bool==true,secureKeyboard:secureKeyboard)
  return result.isEmpty ? fail("请点选 Mac 输入框，密码输入需要新版掌桌"):result
 }
 if q["native"] as? Bool==true,["copy","paste","pasteMac","selectAll","undo","enter","escape","left","arrowRight","up","down","pageUp","pageDown","tab"].contains(kind){
  let ax=AXUIElementCreateApplication(pid)
  guard let win=get(ax,"AXFocusedWindow"),CFGetTypeID(win as CFTypeRef)==AXUIElementGetTypeID(),
        let bounds=axBox(win as! AX),matchesCanvas(bounds,w,pid,desktop,q["originalUI"] as? Bool==true),
        let item=get(ax,"AXFocusedUIElement"),CFGetTypeID(item as CFTypeRef)==AXUIElementGetTypeID()
        else{return fail("先在目标窗口点选输入位置")}
  let field=item as! AX
  if secureCommit && kind=="enter"{
   guard let focus=inputFocus,CFEqual(field,focus.field),secureEditor(field),ws.frontmostApplication?.processIdentifier==pid else{return fail("密码框焦点已改变")}
   macKey(pid,36,[])
   return [:]
  }
  guard !str(field,"AXSubrole").contains("Secure"),get(field,"AXProtectedContent") as? Bool != true,
        ws.frontmostApplication?.processIdentifier==pid else{return fail("受保护的输入框或已切换焦点")}
  if kind=="pasteMac"{
   // Automatic attachment pastes require the original editor even when
   // the user has moved focus within the same window during the upload.
   if q["attachment"] as? Bool==true{
    guard let focus=inputFocus,let key=q["focus"] as? String,key==focus.key,
          !focus.secure,CFEqual(field,focus.field),ordinaryEditor(field)
    else{return fail("原输入框已失去焦点，请手动粘贴")}
   }
   return pasteTransfer(q,pid)
  }
  if kind=="paste"{return pasteText(q["text"] as? String ?? "",pid,field)}
  if kind=="copy"{
   var text=str(field,"AXSelectedText")
   if text.isEmpty{
    let board=NSPasteboard.general,old=board.changeCount
    macKey(pid,8,.maskCommand)
    for _ in 0..<20{
     RunLoop.current.run(until:Date(timeIntervalSinceNow:0.02))
     if board.changeCount != old{break}
    }
    guard board.changeCount != old,ws.frontmostApplication?.processIdentifier==pid else{return fail("先选中要复制的文字")}
    text=board.string(forType:.string) ?? ""
   }
   guard !text.isEmpty,text.utf8.count<=32768 else{return fail("请选中 32 KB 以内的文字")}
   return ["clipboard":text]
  }
  let keys:[String:CGKeyCode]=["selectAll":0,"undo":6,"enter":36,"escape":53,"left":123,"arrowRight":124,"up":126,"down":125,"pageUp":116,"pageDown":121,"tab":48]
  guard let code=keys[kind] else{return fail("按键不可用")}
  macKey(pid,code,["selectAll","undo"].contains(kind) ? .maskCommand:[])
  return [:]
 }
 if kind=="type" || kind=="delete"{
 let ax=AXUIElementCreateApplication(pid)
 // The token check just verified the exact editor and its role. Keep the
 // final window and focus checks before dispatch, without repeating AX IPC.
 let field:AX
 if let validatedEditor{field=validatedEditor}
 else{
  guard let item=get(ax,"AXFocusedUIElement"),CFGetTypeID(item as CFTypeRef)==AXUIElementGetTypeID(),
        allowsInput(item as! AX,false) else{return fail("请先点击输入框")}
  field=item as! AX
 }
 let text=q["text"] as? String ?? ""
 guard kind=="delete" || (!text.isEmpty && text.utf16.count<=1500 && !text.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)})) else{return fail("请输入 1500 字符以内的单行文字")}
 guard let win=get(ax,"AXFocusedWindow"),CFGetTypeID(win as CFTypeRef)==AXUIElementGetTypeID(),
       let bounds=axBox(win as! AX),matchesCanvas(bounds,w,pid,desktop,q["originalUI"] as? Bool==true),
       let focus=get(ax,"AXFocusedUIElement"),CFEqual(focus as CFTypeRef,field),
       ws.frontmostApplication?.processIdentifier==pid else{return fail("焦点已改变，请重新点选输入框")}
 // Terminal web views may consume only the first character in each key event.
 // Preserve IME commits and composed characters, without touching the clipboard.
 if !secureCommit && kind=="type" && a.bundleIdentifier=="io.github.lee-xeo.claude-cage"{
  for character in text{
   guard ws.frontmostApplication?.processIdentifier==pid,let current=get(ax,"AXFocusedUIElement"),
         CFEqual(current as CFTypeRef,field) else{return fail("焦点已改变，输入已停止，请检查已输入的内容")}
   let units=Array(String(character).utf16)
   guard let down=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:true),
         let up=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:false) else{return fail("无法继续输入")}
   for ev in [down,up]{
    ev.flags=[]
    ev.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
    ev.postToPid(pid)
   }
   usleep(3000)
  }
  return [:]
 }
 if !secureCommit && kind=="type" && q["keyEvents"] as? Bool != true && caretLine(field)==nil{
    var writable=DarwinBoolean(false)
    if AXUIElementIsAttributeSettable(field,kAXSelectedTextAttribute as CFString,&writable) == .success,writable.boolValue{
        let rc=AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,text as CFString)
        if rc == .success{return [:]}
        // A timeout can mean the insertion already happened. Never replay it.
        if rc != .attributeUnsupported && rc != .notImplemented{return fail("未能确认写入，请检查 Mac 输入框")}
    }
 }
 for down in [true,false]{
 guard let ev=CGEvent(keyboardEventSource:nil,virtualKey:kind=="delete" ? 51:0,keyDown:down) else{return fail("无法输入")}
 ev.flags=[]
 if kind=="type"{let units=Array(text.utf16);ev.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)}
 ev.postToPid(pid)
 }
 return [:]
 }
 func point(_ p:Row)->CGPoint?{
 guard let x=p["x"] as? Double,let y=p["y"] as? Double,(0...1).contains(x),(0...1).contains(y) else{return nil}
 return CGPoint(x:w.rect.minX+min(w.rect.width-1,x*w.rect.width),y:w.rect.minY+min(w.rect.height-1,y*w.rect.height))
 }
 guard let start=point(q) else{return fail("坐标超出窗口")}
 var destination=w.number
 var hitControl=false
 let originalUI=q["originalUI"] as? Bool==true
 func hit(_ pt:CGPoint)->Bool{
 if desktop{return w.rect.contains(pt)}
 let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0) as? [Row] ?? []
 let top=list.first{entry in
 guard let layer=entry["kCGWindowLayer"] as? Int,layer>=0,(layer<20 || (originalUI && layer<=101 && entry["kCGWindowOwnerPID"] as? Int32==pid)),let b=entry["kCGWindowBounds"] as? Row,let bounds=CGRect(dictionaryRepresentation:b as CFDictionary),bounds.contains(pt),(entry["kCGWindowAlpha"] as? Double ?? 1)>0 else{return false}
 return true
 }
 guard let number=top?["kCGWindowNumber"] as? UInt32,
       number==w.number || (originalUI && top?["kCGWindowOwnerPID"] as? Int32==pid) else{return false}
 if pt==start{destination=number}
 else if number != destination{return false}
 var item:AX?,owner:pid_t=0
 if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pt.x),Float(pt.y),&item) == .success,let item=item{
 AXUIElementGetPid(item,&owner)
 if owner==pid{
  if q["detectEditor"] as? Bool==true && (kind=="tap" || kind=="double"){
   hitControl=["AXButton","AXCheckBox","AXRadioButton","AXMenuItem","AXLink","AXPopUpButton","AXTab"].contains(role(item))
  }
  return true
 }
 // AppKit file pickers have a system AX service inside the host's CG window.
 return originalUI && NSRunningApplication(processIdentifier:owner)?.bundleIdentifier?.lowercased()=="com.apple.appkit.xpc.openandsavepanelservice"
 }
 return false
 }
 guard hit(start) else{return fail("无法确认点击位置，请检查 Mac 前台窗口后重试")}
 let right=kind=="right"
 func mouse(_ t:CGEventType,_ p:CGPoint,_ n:Int64=1){
 let ev=CGEvent(mouseEventSource:nil,mouseType:t,mouseCursorPosition:p,mouseButton:right ? .right:.left)
 ev?.flags=[]
 ev?.setIntegerValueField(.mouseEventClickState,value:n)
 if !desktop{
 ev?.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(destination))
 ev?.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,value:Int64(destination))
 }
 ev?.post(tap:.cghidEventTap)
 }
 if kind=="move",desktop{mouse(.mouseMoved,start,0);return [:]}
 if kind=="context"{
  if editorAt(start,pid)==nil{
   guard originalUI else{return [:]}
   if let item=staticLabel(start,pid){
    copySource=(pid,w.stamp,start,item,Date().addingTimeInterval(15))
    return [:]
   }
   let focused=armEditor(pid,w,start,desktop,original:true,secureKeyboard:secureKeyboard)
   return focused.isEmpty ? fail("请长按并拖选文字，或长按输入框"):focused
  }
  mouse(.mouseMoved,start,0);mouse(.leftMouseDown,start);mouse(.leftMouseUp,start)
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.07))
  return armEditor(pid,w,start,desktop,original:originalUI)
 }
 if kind=="selectText"{
  guard let target=q["end"] as? Row,let end=point(target),hit(end) else{return fail("请在同一个窗口内选择")}
  if let field=editorAt(start,pid),let a=rangeIndex(field,start),let b=rangeIndex(field,end),a != b{
   var range=CFRange(location:min(a,b),length:abs(a-b))
   AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue)
   if let value=AXValueCreate(.cfRange,&range),AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,value) == .success{
    if originalUI && q["preview"] as? Bool != true{return armEditor(pid,w,start,desktop,original:true)}
    return [:]
   }
  }
  if q["preview"] as? Bool==true{return [:]}
  var hitItem:AX?
  guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(start.x),Float(start.y),&hitItem) == .success,
   let hitItem=hitItem,!str(hitItem,"AXSubrole").contains("Secure"),get(hitItem,"AXProtectedContent") as? Bool != true,
   !["AXButton","AXToolbar","AXTitleBar","AXImage","AXWindow","AXMenuItem","AXLink"].contains(role(hitItem)) else{return fail("此处无法选择文字")}
  mouse(.mouseMoved,start,0);mouse(.leftMouseDown,start)
  for i in 1...10{
   let t=CGFloat(i)/10
   mouse(.leftMouseDragged,CGPoint(x:start.x+(end.x-start.x)*t,y:start.y+(end.y-start.y)*t));usleep(5500)
  }
  mouse(.leftMouseUp,end)
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.045))
  return [:]
 }
 if kind=="scroll"{
 let dy=Int32(clamping:max(-1400,min(1400,q["dy"] as? Int ?? 0)))
 let dx=Int32(clamping:max(-1400,min(1400,q["dx"] as? Int ?? 0)))
 let e=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:dy,wheel2:dx,wheel3:0)
 e?.location=start;e?.flags=[];e?.post(tap:.cghidEventTap)
 }else if ["tap","double","right","drag"].contains(kind){
 mouse(.mouseMoved,start,0)
 mouse(right ? .rightMouseDown:.leftMouseDown,start)
 var end=start
 if kind=="drag",let path=q["path"] as? [Row]{
 for pair in path.prefix(48){if let p=point(pair){end=p;mouse(.leftMouseDragged,end);usleep(7000)}}
 }
 if kind != "tap"{usleep(16000)}
 mouse(right ? .rightMouseUp:.leftMouseUp,end)
 if kind=="double"{usleep(60000);mouse(.leftMouseDown,start,2);mouse(.leftMouseUp,start,2)}
 if q["detectEditor"] as? Bool==true && (kind=="tap" || kind=="double"){
  // Direct control hits should not block subsequent scrolling while waiting
  // for an editor. Unknown web views retain the full focus settling window.
  if hitControl{inputFocus=nil;return [:]}
  let deadline=Date(timeIntervalSinceNow:0.175)
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.022))
  let editorPID=desktop ? (ws.frontmostApplication?.processIdentifier ?? pid):pid
  let first=armEditor(editorPID,w,start,desktop,original:originalUI,secureKeyboard:secureKeyboard)
  if !first.isEmpty{return first}
  RunLoop.current.run(until:deadline)
  return armEditor(editorPID,w,start,desktop,original:originalUI,secureKeyboard:secureKeyboard)
 }
 }
 return [:]
}
// Only inspect geometry on demand. No title, document or input text is sent.
func regions(_ app:NSRunningApplication,_ window:AppWindow)->[Row]{
 let ax=AXUIElementCreateApplication(app.processIdentifier)
 AXUIElementSetMessagingTimeout(ax,0.20)
 let f=window.rect
 guard let root=(get(ax,"AXWindows") as? [AX] ?? []).first(where:{element in
  guard let r=axBox(element) else{return false}
  return abs(r.minX-f.minX)<3 && abs(r.minY-f.minY)<3 && abs(r.width-f.width)<3 && abs(r.height-f.height)<3
 }) else{return []}
 var regions=[CGRect](),budget=280
 let until=Date().addingTimeInterval(0.35)
 func visit(_ element:AX,_ depth:Int){
  if depth>20 || budget<=0 || Date()>until{return}
  budget-=1
  let kind=role(element)
  if ["AXButton","AXStaticText","AXTextArea","AXTextField","AXRow","AXCell","AXImage","AXLink"].contains(kind){return}
  if ["AXGroup","AXList","AXSplitGroup","AXScrollArea","AXOutline","AXWebArea","AXTable"].contains(kind),let box=axBox(element){
   let r=f.intersection(box)
   if r.height>=f.height*0.50 && r.width>=max(100,f.width*0.105) && r.width<=f.width*0.89{
    regions.append(r)
   }
  }
  for e in child(element){if budget<=0 || Date()>until{break};visit(e,depth+1)}
 }
 visit(root,0)
 var selected=[CGRect]()
 for r in regions.sorted(by:{$0.width*$0.height>$1.width*$1.height}){
  if selected.allSatisfy({$0.intersection(r).width<min($0.width,r.width)*0.13}){
   selected.append(r)
   if selected.count==4{break}
  }
 }
 return selected.sorted(by:{$0.minX<$1.minX}).map{r in
  ["x":(r.minX-f.minX)/f.width,"w":r.width/f.width,"y":(r.minY-f.minY)/f.height]
 }
}

func mirror(_ q:Row)->Row{
 if q["native"] as? Bool==true,q["id"] as? String=="@desktop"{
  let main=CGMainDisplayID()
  let others=NSScreen.screens.compactMap{$0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32}
  let displays=([main]+others.filter{$0 != main}).filter{CGDisplayIsActive($0) != 0 && ($0==main || CGDisplayVendorNumber($0) != 19527)}
  let requested=q["display"] as? UInt32 ?? 0
  let did=requested==0 ? main:requested
  guard displays.contains(did) else{return fail("显示器已断开，请重新选择")}
  let r=CGDisplayBounds(did)
  let w=AppWindow(number:did,rect:r)
  guard CGPreflightScreenCaptureAccess(),let front=ws.frontmostApplication,(front.activationPolicy == .regular || ["com.apple.UserNotificationCenter","com.apple.CoreServicesUIAgent","com.apple.SecurityAgent","com.apple.LocalAuthentication.UIAgent","com.apple.accessibility.universalAccessAuthWarn"].contains(front.bundleIdentifier ?? "")) else{return fail("请解锁 Mac 并切换到普通应用")}
  if q["cmd"] as? String=="live"{
   lastFrame=w.stamp;lastTime=Date()
   let frame:Row=["displays":displays,"stamp":w.stamp,"pid":0,"window":did,"width":Int(r.width),"height":Int(r.height)]
   return frame.merging(editorGeometry(q,w,front.processIdentifier)){first,_ in first}
  }
  if q["cmd"] as? String=="touch"{return interact(front,w,q,desktop:true)}
  return fail("桌面模式不支持此操作")
 }

 if q["cmd"] as? String=="live",let a=current,a.isTerminated,a.bundleIdentifier==q["id"] as? String{return ["closed":true]}
 guard let a=current,a.bundleIdentifier==q["id"] as? String,!a.isTerminated else{return fail("应用已关闭，请返回重开")}
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.002))
 let windows=windowsFor(a.processIdentifier)
 guard let w=canvas(windows,q["originalUI"] as? Bool==true) else{
  if q["cmd"] as? String=="live",q["originalUI"] as? Bool==true{return recoverWindow(a)}
  return fail("窗口暂不可用，请稍后重试")
 }
 if q["cmd"] as? String=="live"{windowRecovery=WindowRecovery(opening:false)}
 if q["cmd"] as? String=="live"{
 guard CGPreflightScreenCaptureAccess() else{return fail("请授予 Mac 屏幕录制权限，或切换到控件模式")}
 if q["dimensions"] as? Bool==true{
  let ax=AXUIElementCreateApplication(a.processIdentifier)
  var flag=DarwinBoolean(false)
  if let win=(get(ax,"AXWindows") as? [AX] ?? []).first(where:{axBox($0)==w.rect}),
     get(win,"AXFullScreen") as? Bool != true,get(win,"AXModal") as? Bool != true{
   AXUIElementIsAttributeSettable(win,"AXSize" as CFString,&flag)
  }
  let main=CGDisplayBounds(CGMainDisplayID())
  let point=CGPoint(x:w.rect.midX,y:main.maxY-w.rect.midY)
  let space=NSScreen.screens.first(where:{$0.frame.contains(point)})?.visibleFrame ?? main
  return ["stamp":w.stamp,"writable":flag.boolValue,"maxW":Int(space.width),"maxH":Int(space.height)]
 }
 if q["regions"] as? Bool==true{return ["regions":regions(a,w),"stamp":w.stamp]}
 lastFrame=w.stamp;lastTime=Date()
 let frame:Row=["stamp":w.stamp,"pid":a.processIdentifier,"window":w.number,"x":Int(w.rect.minX),"y":Int(w.rect.minY),"width":Int(w.rect.width),"height":Int(w.rect.height),"count":windows.count]
 return frame.merging(editorGeometry(q,w,a.processIdentifier)){first,_ in first}
 }
 if q["cmd"] as? String=="touch"{return interact(a,w,q)}
 if q["cmd"] as? String=="cycle",let next=windows.last,windows.count>1{
 a.activate(options:[])
 if !cycleWindow(a,next){return fail("无法切换，请在 Mac 选择窗口")}
 return [:]
 }
 return windowFrame(w,a,q,windows.count)
}

// Bind paste to the exact item copied by this bridge, never arbitrary
// contents that another app may have placed on the clipboard meanwhile.
var transferPaste:(token:String,revision:Int)?
func transferBoard()->NSPasteboard{NSPasteboard.general}
func putTransfer(_ board:NSPasteboard,_ item:NSPasteboardWriting,_ kind:String)->Row{
 putBatch(board,[item],kind)
}
func putBatch(_ board:NSPasteboard,_ items:[NSPasteboardWriting],_ kind:String)->Row{
 board.clearContents()
 guard board.writeObjects(items) else{return fail("写入剪贴板失败")}
 let token=UUID().uuidString
 transferPaste=(token,board.changeCount)
 return ["ok":true,"kind":kind,"count":items.count,"pasteToken":token]
}
func pasteTransfer(_ q:Row,_ pid:pid_t)->Row{
 let board=transferBoard()
 guard let last=transferPaste,last.token==q["pasteToken"] as? String,
       last.revision==board.changeCount else{return ["expired":true]}
 transferPaste=nil
 macKey(pid,9,.maskCommand)
 return ["ok":true]
}
// A single photo is a bitmap. Multiple selections use one pasteboard item
// per original, with both file and image representations when available.
func copyReceived(_ urls:[URL],_ board:NSPasteboard)->Row{
 guard !urls.isEmpty,urls.count<=512 else{return fail("文件数量无效")}
 let revision=board.changeCount
 var items=[NSPasteboardWriting](),images=0
 let maxPixels=urls.count==1 ? 4096 : min(3072,Int(sqrt(24_000_000.0/Double(urls.count))))
 for url in urls{
  guard url.deletingLastPathComponent().lastPathComponent=="掌桌接收",
        let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
        info.isRegularFile==true,info.isSymbolicLink != true else{return fail("接收的文件已移动")}
  let item=NSPasteboardItem()
  let photo:Bool=autoreleasepool{
   // Detect actual bytes. A picker may supply JPEG data with a HEIC extension.
   guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
         let type=CGImageSourceGetType(source),UTType(type as String)?.conforms(to:.image)==true else{return false}
   let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
     kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxPixels]
   guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return false}
   let bitmap=NSBitmapImageRep(cgImage:image)
   guard let png=bitmap.representation(using:.png,properties:[:]),item.setData(png,forType:.png) else{return false}
   if urls.count==1,let tiff=bitmap.tiffRepresentation{item.setData(tiff,forType:.tiff)}
   return true
  }
  if photo{images+=1}
  if !photo || urls.count>1{
   guard item.setString(url.absoluteString,forType:.fileURL) else{return fail("文件复制失败")}
  }
  items.append(item)
 }
 guard revision==board.changeCount else{return fail("复制期间 Mac 剪贴板已改变，请重新复制")}
 return putBatch(board,items,images==items.count ? "image":"file")
}
// Only invoked by the paired iOS transfer handler. Never read a file from
// a path supplied by the phone or implicitly open a received item.
func transferClipboard(_ cmd:String,_ q:Row)->Row{
 let board=transferBoard()
 let limit=20*1024*1024
 if cmd=="macClipboardRead"{
  let change=board.changeCount
  let data:Data,kind:String
  if let text=board.string(forType:.string),!text.isEmpty{
   data=Data(text.utf8);kind="text"
  }else if let bytes=board.data(forType:.png) ?? board.data(forType:NSPasteboard.PasteboardType("public.jpeg")) ?? board.data(forType:.tiff){
   data=bytes;kind="image"
  }else{return fail("Mac 剪贴板中没有文字或图片")}
  guard data.count<=limit else{return fail("剪贴板内容超过 20 MB")}
  guard board.changeCount==change else{return fail("Mac 剪贴板已变化，请重试")}
  return ["data":data.base64EncodedString(),"kind":kind]
 }
 if cmd=="macClipboardFile",let path=q["path"] as? String{
  let url=URL(fileURLWithPath:path)
  guard url.deletingLastPathComponent().lastPathComponent=="掌桌接收",FileManager.default.fileExists(atPath:path) else{return fail("接收的文件已移动")}
  return copyReceived([url],board)
 }
 if cmd=="macClipboardFiles",let paths=q["paths"] as? [String]{
  return copyReceived(paths.map{URL(fileURLWithPath:$0)},board)
 }
 guard cmd=="macClipboardWrite",let payload=q["data"] as? String,
       let data=Data(base64Encoded:payload),!data.isEmpty,data.count<=limit else{return fail("剪贴板数据无效")}
 let item=NSPasteboardItem()
 if q["kind"] as? String=="text",let text=String(data:data,encoding:.utf8){
  guard item.setString(text,forType:.string) else{return fail("无法复制文字")}
 }else if q["kind"] as? String=="image",data.starts(with:[137,80,78,71,13,10,26,10]),
          let source=CGImageSourceCreateWithData(data as CFData,nil),
          let info=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
          let w=info[kCGImagePropertyPixelWidth] as? Int,let h=info[kCGImagePropertyPixelHeight] as? Int,
          w>0,h>0,w<=64000000/h{
  guard item.setData(data,forType:.png) else{return fail("无法复制图片")}
 }else{return fail("不支持的剪贴板内容")}
 return putTransfer(board,item,q["kind"] as? String ?? "text")
}
func run(_ q:Row)->Row{
 if let cmd=q["cmd"] as? String,cmd.hasPrefix("macClipboard"){return transferClipboard(cmd,q)}
 if q["cmd"] as? String=="open"{copySource=nil;inputFocus=nil;windowRecovery=WindowRecovery()}
 if let cmd=q["cmd"] as? String,["frame","touch","cycle","live"].contains(cmd){return mirror(q)}
 if q["cmd"] as? String=="watchWindows",q["native"] as? Bool==true,let id=q["id"] as? String,catalog[id] != nil{
  var rows=[Row]()
  for app in NSRunningApplication.runningApplications(withBundleIdentifier:id) where app.activationPolicy == .regular && !app.isTerminated{
   for window in windowsFor(app.processIdentifier) where window.rect.width>=220 && window.rect.height>=140{
    rows.append(["id":id,"pid":app.processIdentifier,"window":window.number,"name":app.localizedName ?? id])
   }
  }
  return ["windows":rows]
 }
 if q["cmd"] as? String=="appState",q["native"] as? Bool==true,let id=q["id"] as? String,catalog[id] != nil{
  let a=NSRunningApplication.runningApplications(withBundleIdentifier:id).first{$0.activationPolicy == .regular && !$0.isTerminated}
  return ["running":a != nil,"pid":a?.processIdentifier ?? 0]
 }
 if q["cmd"] as? String=="quit",q["native"] as? Bool==true,q["fromHome"] as? Bool==true{
  guard let id=q["id"] as? String,catalog[id] != nil,let pid=q["pid"] as? Int32,pid>0,
   let a=NSRunningApplication(processIdentifier:pid),a.bundleIdentifier==id,a.activationPolicy == .regular,!a.isTerminated else{return fail("应用已关闭或已重新启动，请刷新")}
  guard a.terminate() else{return fail("应用未接受关闭请求，请检查 Mac 上的提示")}
  return ["quitting":true]
 }
 if q["cmd"] as? String=="quit"{
 guard let a=current,let id=q["id"] as? String,!id.isEmpty,a.bundleIdentifier==id,let pid=q["pid"] as? Int32,pid==a.processIdentifier,a.activationPolicy == .regular,!a.isTerminated else{return fail("目标程序已经变化，未退出")}
 guard a.terminate() else{return fail("应用未接受退出请求，请检查 Mac 提示")}
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.45))
 return ["quitting":true,"closed":a.isTerminated]
 }
 if q["cmd"] as? String=="nativeSync"{
 RunLoop.current.run(until:Date(timeIntervalSinceNow:0.002))
 if let a=current,a.isTerminated,a.bundleIdentifier==q["id"] as? String{return ["closed":true]}
 let alert=q["observer"] as? Bool==true ? [:]:alerts(q)
 if let msg=alert["error"] as? String{return fail(msg)}
 if !alert.isEmpty{return ["popup":alert]}
 if q["id"] as? String==""{return [:]}
 return screen(q)
 }
 if q["cmd"] as? String=="alerts"{return alerts(q)}
 if q["cmd"] as? String=="icons",q["native"] as? Bool==true{
  var icons=[String:String]()
  for id in (q["ids"] as? [String] ?? []).prefix(10){
   if let url=catalog[id]{icons[id]=appIcon(url,160)}
  }
  return ["icons":icons]
 }
 if q["cmd"] as? String=="runningSlots"{
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.002))
  return ["instances":runningSlots()]
 }
 if q["cmd"] as? String=="apps"{
  let native=q["native"] as? Bool==true
  var result=apps(native && q["deferIcons"] as? Bool != true,q["compactIcons"] as? Bool == true,Set(q["cachedIcons"] as? [String] ?? []))
  if native && q["instances"] as? Bool==true{result["instances"]=runningSlots()}
  return result
 }
 if q["cmd"] as? String=="open"{
 guard let id=q["id"] as? String else{return fail("请刷新应用列表")}
 if q["native"] as? Bool==true,let pid=q["targetPid"] as? Int32{
  guard let target=NSRunningApplication(processIdentifier:pid),target.bundleIdentifier==id,!target.isTerminated,target.activationPolicy == .regular else{return fail("目标应用已关闭")}
  if let n=q["targetWindow"] as? UInt32,n>0 {
   if !windowsFor(pid).contains(where:{$0.number==n}){
    restoreWindow(target,target:n)
    for _ in 0..<25{
     RunLoop.current.run(until:Date(timeIntervalSinceNow:0.04))
     if windowsFor(pid).contains(where:{$0.number==n}){break}
    }
   }
   guard let window=windowsFor(pid).first(where:{$0.number==n}) else{return fail("无法恢复原关注窗口，请从首页打开应用")}
   target.activate(options:[])
   if windowsFor(pid).first?.number != n && !cycleWindow(target,window){return fail("无法定位关注窗口")}
   if q["fast"] as? Bool==true{
    for _ in 0..<16{
     if ws.frontmostApplication?.processIdentifier==pid && windowsFor(pid).first?.number==n{break}
     RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))
    }
   }else{RunLoop.current.run(until:Date(timeIntervalSinceNow:0.16))}
   guard windowsFor(pid).first?.number==n else{return fail("请先在 Mac 切换到关注窗口")}
  }else{target.unhide();target.activate(options:[])}
  current=target;watched[pid]=target;lastFrame="";activeFilter=nil;visualTargets.removeAll();refs.removeAll()
  return ["name":target.localizedName ?? id]
 }
 guard let u=catalog[id] else{return fail("请刷新应用列表")}
 lastFrame="";activeFilter=nil;visualTargets.removeAll()
 refs.removeAll()
 let running=NSRunningApplication.runningApplications(withBundleIdentifier:id).filter{!$0.isTerminated}
 if let a=running.first(where:{!windowsFor($0.processIdentifier).isEmpty}) ?? running.first(where:{$0.activationPolicy == .regular}) ?? running.first{
 current=a
 if windowsFor(a.processIdentifier).isEmpty{
  restoreWindow(a)
  if windowsFor(a.processIdentifier,includeHidden:true).isEmpty && a.isFinishedLaunching{
   windowRecovery.reopened=true
   ws.openApplication(at:u,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
  }
 }else{a.unhide();a.activate(options:[])}
 }else{
 guard let a=try? ws.launchApplication(at:u,options:[],configuration:[:]) else{return fail("无法启动")}
 current=a
 }
 if let a=current {
 watched[a.processIdentifier]=a
 let ax=AXUIElementCreateApplication(a.processIdentifier)
 AXUIElementSetAttributeValue(ax,"AXManualAccessibility" as CFString,kCFBooleanTrue)
 }
 if q["fast"] as? Bool==true,let a=current{
  // Avoid a fixed launch delay, but do not move a window mid-animation.
  let pid=a.processIdentifier,ax=AXUIElementCreateApplication(a.processIdentifier)
  AXUIElementSetMessagingTimeout(ax,0.08)
  for _ in 0..<16{
   RunLoop.current.run(until:Date(timeIntervalSinceNow:0.028))
   if ws.frontmostApplication?.processIdentifier==pid,let w=windowsFor(pid).first,
      (get(ax,"AXWindows") as? [AX] ?? []).contains(where:{axBox($0)==w.rect}){break}
  }
 }else{RunLoop.current.run(until:Date(timeIntervalSinceNow:0.42))}
 }
 if q["mirror"] as? Bool == true{return ["name":current?.localizedName ?? "Mac"]}
 return screen(q)
}
while let line=readLine(){
 autoreleasepool{
 if let q=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Row{send(run(q))}
 }
}
