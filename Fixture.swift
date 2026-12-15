import Cocoa
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let w=NSWindow(contentRect:NSRect(x:0,y:0,width:340,height:160),styleMask:[.titled,.closable],backing:.buffered,defer:false)
let field=NSTextField(frame:NSRect(x:20,y:90,width:300,height:32))
class Target:NSObject{
 @objc func mark(){field.stringValue="菜单已执行"}
 @objc func ask(){
 let alert=NSAlert();alert.messageText="掌桌测试";alert.informativeText="是否继续测试？";alert.addButton(withTitle:"允许");alert.addButton(withTitle:"拒绝")
 alert.beginSheetModal(for:w){r in field.stringValue = r == .alertFirstButtonReturn ? "已允许":"已拒绝"}
 }
}
let t=Target()
let bar=NSMenu()
let appItem=bar.addItem(withTitle:"Fixture",action:nil,keyEquivalent:"")
appItem.submenu=NSMenu(title:"Fixture")
let section=bar.addItem(withTitle:"操作示例",action:nil,keyEquivalent:"")
let commands=NSMenu(title:"操作示例")
let testAction=commands.addItem(withTitle:"测试回写",action:#selector(Target.mark),keyEquivalent:"")
testAction.target=t
section.submenu=commands
app.mainMenu=bar
let b=NSButton(title:"询问",target:t,action:#selector(Target.ask))
b.frame=NSRect(x:20,y:20,width:110,height:40)
w.contentView!.addSubview(b);w.contentView!.addSubview(field);w.center();w.makeKeyAndOrderFront(nil);app.run()
