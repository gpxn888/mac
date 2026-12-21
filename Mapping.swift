import Cocoa
let app=NSApplication.shared
app.setActivationPolicy(.regular)
class Pad:NSView{
 override var isFlipped:Bool{true}
 override func draw(_ rect:NSRect){
 NSColor.systemTeal.setFill();bounds.fill()
 if CommandLine.arguments.contains("--text"){
  NSColor.white.setFill();NSRect(x:180,y:125,width:440,height:75).fill()
  ("PalmDesk Test" as NSString).draw(at:NSPoint(x:245,y:138),withAttributes:[.font:NSFont.systemFont(ofSize:38),.foregroundColor:NSColor.black])
 }
 for x in [40,400,760] {for y in [40,250,460]{
 NSColor.white.setFill();NSBezierPath(ovalIn:NSRect(x:x-10,y:y-10,width:20,height:20)).fill()
 }}
 }
 override func mouseDown(with event:NSEvent){
 let p=convert(event.locationInWindow,from:nil)
 print(Int(p.x.rounded()),Int(p.y.rounded()));fflush(stdout)
 }
 override func rightMouseDown(with event:NSEvent){print("right");fflush(stdout)}
 override func scrollWheel(with event:NSEvent){
 if CommandLine.arguments.contains("--editing"){print(event.scrollingDeltaY>0 ? "positive":"negative");fflush(stdout);return}
 if !CommandLine.arguments.contains("--taps-only"){print("scroll");fflush(stdout)}
 }
}
class TestWindow:NSWindow{override var canBecomeKey:Bool{true}}
let w=TestWindow(contentRect:NSRect(x:120,y:130,width:800,height:500),styleMask:[.borderless],backing:.buffered,defer:false)
w.contentView=Pad(frame:w.contentView!.bounds)
if CommandLine.arguments.contains("--input"){
 let menu=NSMenu(), edit=NSMenu()
 menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu=NSMenu()
 menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu=edit
 edit.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
 edit.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
 app.mainMenu=menu
 let field=NSTextField(frame:NSRect(x:80,y:30,width:300,height:32))
 w.contentView!.addSubview(field)
 _ = NotificationCenter.default.addObserver(forName:NSControl.textDidChangeNotification,object:field,queue:.main){_ in
  let value=field.stringValue
  print(value=="掌桌 Test" ? "inserted" : value=="掌桌 Tes" ? "deleted" : "unexpected")
  fflush(stdout)
 }
}
// Move only the fixture when an accessibility overlay owns the default test points.
if ProcessInfo.processInfo.environment["PALM_MAP_RIGHT"]=="1",let frame=NSScreen.main?.visibleFrame,frame.width>=880 {
 w.setFrameOrigin(NSPoint(x:frame.maxX-840,y:w.frame.minY))
}
w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true);app.run()
