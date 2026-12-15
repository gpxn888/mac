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
 override func scrollWheel(with event:NSEvent){
 if !CommandLine.arguments.contains("--taps-only"){print("scroll");fflush(stdout)}
 }
}
let w=NSWindow(contentRect:NSRect(x:120,y:130,width:800,height:500),styleMask:[.borderless],backing:.buffered,defer:false)
w.contentView=Pad(frame:w.contentView!.bounds)
w.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true);app.run()
