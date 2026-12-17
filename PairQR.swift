import Cocoa
import CoreImage
guard let code=readLine(),code.hasPrefix("palmdesk1:") else{exit(1)}
let invite=try JSONSerialization.jsonObject(with:Data(code.dropFirst(10).utf8)) as? [String:Any]
let remote=invite?["remote"] as? String
let mode=remote==nil ? "局域网配对":"局域网与异地配对"
let record=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/palmdesk/iphone-pair.json")
func generation()->Date?{try? record.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate}
let before=generation()
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let filter=CIFilter(name:"CIQRCodeGenerator")!
filter.setValue(Data(code.utf8),forKey:"inputMessage")
let qr=filter.outputImage!.transformed(by:CGAffineTransform(scaleX:6,y:6))
let image=CIContext().createCGImage(qr,from:qr.extent)!
let w=CGFloat(image.width)+60
let win=NSWindow(contentRect:NSRect(x:0,y:0,width:w,height:w+58),styleMask:[.titled,.closable],backing:.buffered,defer:false)
win.title="掌桌 · \(mode) · 3 分钟内有效"
win.backgroundColor = .white
let view=NSImageView(frame:NSRect(x:30,y:88,width:w-60,height:w-60))
view.image=NSImage(cgImage:image,size:view.frame.size)
win.contentView?.addSubview(view)
let note=NSTextField(wrappingLabelWithString:"打开掌桌，使用同一局域网扫描此码。\n扫码后可操作这台 Mac，请勿分享。")
note.alignment = .center
note.textColor = .black
note.frame=NSRect(x:8,y:4,width:w-16,height:50)
win.contentView?.addSubview(note)
win.center();win.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
let observer=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:win,queue:nil){_ in app.terminate(nil)}
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in
 if let now=generation(),now != before{app.terminate(nil)}
}
Timer.scheduledTimer(withTimeInterval:180,repeats:false){_ in app.terminate(nil)}
app.run()
