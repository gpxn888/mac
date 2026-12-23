import SwiftUI
import ScreenCaptureKit
import ApplicationServices

@main struct PalmHost: App {
    @NSApplicationDelegateAdaptor(Manager.self) var manager
    var body: some Scene { Settings { EmptyView() } }
}
@MainActor final class Manager:NSObject,NSApplicationDelegate,ObservableObject {
    @Published var capture=false; @Published var access=false; @Published var online=false; @Published var launch=false; @Published var working=false
    @Published var note="正在检查服务"; @Published var detail=""; @Published var screen="正在检查"
    let interactive=Bundle.main.bundleIdentifier=="local.palmdesk.interactive"
    var name:String{interactive ? "掌桌低延迟":"掌桌"}
    var canServe:Bool{!interactive || (access && capture)}
    var ownsService:Bool{service?.isRunning==true}
    var canStart:Bool{canServe && (!interactive || !online || ownsService)}
    private var statusKnown=false
    private func startWhenReady(){
        guard interactive,statusKnown,canServe,!online,service==nil else{return}
        start()
    }
    let root=Bundle.main.resourceURL!.appendingPathComponent("host")
    var panel:NSWindow!, bar:NSStatusItem!, timer:Timer?, service:Process?
    var lastCheck=Date.distantPast
    func applicationDidFinishLaunching(_ notification:Notification){
        NSApp.setActivationPolicy(.accessory)
        bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        bar.button?.image=NSImage(systemSymbolName:"laptopcomputer.and.iphone",accessibilityDescription:name)
        bar.button?.target=self;bar.button?.action=#selector(show)
        panel=NSWindow(contentRect:NSRect(x:0,y:0,width:430,height:500),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        panel.title=name;panel.isReleasedWhenClosed=false
        panel.contentView=NSHostingView(rootView:Dashboard(m:self));panel.center()
        let login=CommandLine.arguments.contains("--login")
        if !login{show()}
        check()
        refresh()
        timer=Timer.scheduledTimer(withTimeInterval:4,repeats:true){[weak self] _ in Task{@MainActor in self?.refresh()}}
        if !interactive{start()}
    }
    func openInbox(_ alternate:Bool){
        let root=FileManager.default.homeDirectoryForCurrentUser
        let url=root.appendingPathComponent(alternate ? "Library/Application Support/PalmDesk/掌桌接收":"Downloads/掌桌接收")
        do{
            try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            if !NSWorkspace.shared.open(url){note="无法打开接收文件夹"}
        }catch{note=error.localizedDescription}
    }
    func applicationWillTerminate(_ notification:Notification){if service?.isRunning==true{let stop=task(["hostctl.py","stop"]);try? stop.run();stop.waitUntilExit();if service?.isRunning==true{service?.terminate()}}}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{show();return true}
    @objc func show(){NSApp.activate(ignoringOtherApps:true);panel.makeKeyAndOrderFront(nil);refresh()}
    private var checkingScreen=false
    func check(_ ask:Bool=false){
        guard !checkingScreen else{return}
        access=AXIsProcessTrusted()
        if !CGPreflightScreenCaptureAccess(){
            capture=false;screen="需要授权"
            if ask{_ = CGRequestScreenCaptureAccess()}
            return
        }
        checkingScreen=true
        SCShareableContent.getExcludingDesktopWindows(true,onScreenWindowsOnly:true){ content,error in
            let ok=content != nil
            let code=(error as NSError?)?.code ?? 0
            Task{@MainActor in
                self.checkingScreen=false
                self.capture=ok
                self.screen=ok ? "可以采集":"采集失败（\(code)）"
                self.startWhenReady()
            }
        }
    }
    func permission(_ ax:Bool){
        if ax && !AXIsProcessTrusted(){_ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)}
        if !ax && !CGPreflightScreenCaptureAccess(){_ = CGRequestScreenCaptureAccess()}
        let name=ax ? "Accessibility":"ScreenCapture"
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+name)!)
    }
    func task(_ args:[String])->Process{
        let p=Process()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-B"]+args;p.currentDirectoryURL=root
        p.standardInput=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        return p
    }
    func start(){
        if !canServe || service?.isRunning==true{return}
        let p=task(["hostctl.py","start"])
        do{try p.run();service=p;note="正在启动"}catch{note="启动失败，请检查命令行工具"}
    }
    func run(_ action:String){
        let p=task(action=="pair" ? ["ios_pair.py"]:["hostctl.py",action])
        if action != "pair"{working=true}
        p.terminationHandler={ p in Task{@MainActor in
            self.working=false
            if p.terminationStatus != 0 {self.detail="操作未完成，请检查服务和网络"}
            else if action=="restart"{self.start()}
            self.refresh()
        }}
        do{try p.run()}catch{working=false;detail=error.localizedDescription}
    }
    var checking=false
    func refresh(){
        access=AXIsProcessTrusted()
        if panel.isVisible && Date().timeIntervalSince(lastCheck)>12{lastCheck=Date();check()}
        guard !checking else{return}
        checking=true
        let p=task(["hostctl.py","status"]),pipe=Pipe()
        p.standardOutput=pipe
        p.terminationHandler={ process in
            let line=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            Task{@MainActor in
                self.checking=false
                guard let row=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else{self.note="无法读取服务状态";return}
                self.online=row["online"] as? Bool==true
                self.statusKnown=true
                self.launch=row["login"] as? Bool==true
                self.note=self.online ? (self.service?.isRunning==true ? "正在运行":"其他启动器正在运行"):(self.canServe ? "服务未启动":"等待两项授权")
                self.detail=row["detail"] as? String ?? ""
                self.startWhenReady()
            }
        }
        do{try p.run()}catch{checking=false;note="无法检查服务"}
    }
}
struct Dashboard:View{
    @ObservedObject var m:Manager
    func row(_ icon:String,_ title:String,_ value:String,_ ok:Bool,_ action:@escaping()->Void)->some View{
        HStack(spacing:12){
            Image(systemName:icon).foregroundStyle(.blue).frame(width:22)
            Text(title);Spacer()
            Button(action:action){HStack{Image(systemName:ok ? "checkmark.circle.fill":"exclamationmark.circle.fill").foregroundColor(ok ? .green:.orange);Text(value);Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.plain)
        }.padding(.vertical,6)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:17){
            HStack(spacing:12){
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:60,height:60)
                VStack(alignment:.leading,spacing:5){
                    Text(m.name).font(.title2.bold())
                    HStack{Circle().fill(m.online ? Color.green:.orange).frame(width:8,height:8);Text(m.note).foregroundStyle(.secondary)}
                }
                Spacer()
                Menu("接收文件夹"){
                    Button("下载 / 掌桌接收"){m.openInbox(false)}
                    Button("备用文件夹"){m.openInbox(true)}
                }.fixedSize()
                Button("配对 iPhone"){m.run("pair")}.buttonStyle(.borderedProminent).disabled(!m.online)
            }
            GroupBox{
                VStack(alignment:.leading,spacing:9){
                    Label("连接状态",systemImage:"network").font(.headline)
                    Text(m.detail).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    HStack{Button(m.online ? "重启服务":"启动服务"){if m.online{m.run("restart")}else{m.start()}}.disabled(!m.canStart)
                        Button("停止服务"){m.run("stop")}.disabled(!m.online || (m.interactive && !m.ownsService))
                        Spacer();Button("重新检查"){m.refresh();m.check(true)}}
                }.padding(9)
            }
            GroupBox{VStack{
                row("rectangle.dashed.badge.record","屏幕录制",m.screen,m.capture){m.permission(false)}
                Divider()
                row("accessibility","辅助功能",m.access ? "可控制":"需要授权",m.access){m.permission(true)}
                Divider()
                Toggle("登录 Mac 时启动掌桌",isOn:Binding(get:{m.launch},set:{m.run($0 ? "enable":"disable")})).toggleStyle(.switch).disabled(m.interactive && !m.ownsService).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(9)}
            Text("更改权限后请重新打开掌桌。重启或停止服务会中断当前控制。").font(.callout).foregroundStyle(.secondary)
            HStack{Text("关闭窗口后可从菜单栏打开").font(.caption).foregroundStyle(.secondary);Spacer();Button("退出掌桌"){NSApp.terminate(nil)}}
        }.disabled(m.working).padding(22).frame(width:430)
    }
}
