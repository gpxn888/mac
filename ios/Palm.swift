import SwiftUI
import VisionKit
import AVFoundation

@main struct Palm:App{
    @UIApplicationDelegateAdaptor(Notifications.self) var notifications
    var body:some Scene{WindowGroup{Home()}}
}
struct Home:View{
    @StateObject private var d=Desk()
    @Environment(\.scenePhase) private var phase
    @State private var webAlerts=false
    @State private var scan=false
    @State private var search=""
    @State private var quit:AppItem?
    var taskKey:String {
        let key=d.active?.id ?? ""
        return "\(d.ticket)-\(d.connected)-\(key)-\(phase)"
    }
    var page:some View{
        NavigationStack{
            ZStack{
                Color(uiColor:.systemGroupedBackground).ignoresSafeArea()
                if !d.connected{pairing}
                else if let selected=d.active{control(selected)}
                else{catalog}
                if !d.recovery.isEmpty{Text(d.recovery).font(.caption).padding(8).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
                if d.busy{ProgressView().padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))}
                if phase == .background{Color(uiColor:.systemBackground).ignoresSafeArea()}
            }
        }
        .tint(.teal)
        .onAppear{Notifications.desk=d;d.returnToWatch()}
        .onOpenURL{url in if url.absoluteString=="palmdesk://watch"{Notifications.pending=true;d.returnToWatch()}}
    }
    var monitoredPage:some View{
        page.task(id:taskKey){
            if phase == .active && d.connected{await d.watch()}
        }
        .onChange(of:phase){state in
            if state == .background{d.link?.stop();d.ready=false;d.focus="";d.layer.flushAndRemoveImage()}
        }
    }
    var sheets:some View{
        monitoredPage.sheet(isPresented:$webAlerts){WebAlerts(d:d)}
        .sheet(isPresented:$scan){
            ZStack(alignment:.top){
                Scanner{code in
                    scan=false
                    guard let p=try? JSONDecoder().decode(Pair.self,from:Data(code.dropFirst(10).utf8)),p.ticket != nil else{d.error="请重新扫描掌桌配对码";return}
                    d.connect(p,wan:false)
                }
                Button("取消扫码"){scan=false}.buttonStyle(.borderedProminent).padding()
            }
        }
    }
    var errors:some View{
        let visible=Binding<Bool>(get:{!d.error.isEmpty},set:{if !$0{d.error=""}})
        return sheets.alert("掌桌",isPresented:visible){
            Button("好",role:.cancel){}
        }message:{Text(d.error)}
    }
    var body:some View{
        let title="关闭 "+(quit?.name ?? "")+" 的所有窗口？"
        let visible=Binding<Bool>(get:{quit != nil},set:{if !$0{quit=nil}})
        return errors.confirmationDialog(title,isPresented:visible,titleVisibility:.visible,presenting:quit){item in
            Button("关闭应用",role:.destructive){d.quit(item)}
        }
    }
    var pairing:some View{
        VStack(spacing:20){
            Image(systemName:"macbook.and.iphone").font(.system(size:62)).foregroundStyle(.teal)
            Text("掌桌").font(.largeTitle.bold())
            Text(d.status).foregroundStyle(.secondary)
            if let p=d.saved{
                Button("局域网连接"){d.connect(p,wan:false)}.buttonStyle(.borderedProminent)
                if p.remote != nil{Button("异地连接"){d.connect(p,wan:true)}.buttonStyle(.bordered)}
                Button("移除本机配对",role:.destructive){Pair.clear();d.saved=nil}
            }
            Button{Task{
                guard DataScannerViewController.isSupported,await AVCaptureDevice.requestAccess(for:.video),DataScannerViewController.isAvailable else{d.error="请允许相机权限，并使用支持实况文本扫描的 iPhone 或 iPad";return}
                scan=true
            }}label:{Label("扫描 Mac 配对码",systemImage:"qrcode.viewfinder")}.buttonStyle(.borderedProminent)
            Text("在同一 Wi-Fi 下打开 Mac 上的\n「掌桌 iOS.command」，扫描窗口中的二维码。").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.disabled(d.busy).controlSize(.large)
    }
    var catalog:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                if search.isEmpty{group("正在运行",d.apps.filter{$0.running})}
                group("全部应用",d.apps.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)})
            }.padding()
        }.safeAreaInset(edge:.bottom){
            if let app=d.pendingApp{
                Button{d.open(app)}label:{Label("查看 "+app.name+" 窗口",systemImage:"macwindow")}
                    .buttonStyle(.bordered).padding(6).background(.regularMaterial,in:Capsule())
            }
        }.navigationTitle("掌桌").searchable(text:$search,prompt:"搜索 Mac 应用")
        .toolbar{
            ToolbarItem(placement:.navigationBarLeading){Label(d.status,systemImage:"circle.fill").font(.caption).foregroundStyle(.teal)}
            ToolbarItem(placement:.navigationBarTrailing){Menu{
                Button("后台提醒"){webAlerts=true}
                Button("刷新应用"){d.refreshApps()}
                if d.followed != nil{Button("取消关注"){Task{await d.endWatch()}}}
                Button("断开连接",role:.destructive){Task{await d.endWatch();d.disconnect()}}
            }label:{Image(systemName:"ellipsis.circle")}}
        }
    }
    func group(_ title:String,_ apps:[AppItem])->some View{
        VStack(alignment:.leading,spacing:14){
            Text(title).font(.headline)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:74),spacing:8)],spacing:18){
                ForEach(apps){app in
                    Button{d.open(app)}label:{
                        VStack(spacing:5){
                            Image(uiImage:d.icons[app.id] ?? app.icon ?? UIImage(systemName:"app")!).resizable().interpolation(.high).scaledToFit().frame(width:53,height:53).onAppear{d.iconFor(app.id)}
                            Text(app.name).font(.caption).lineLimit(1).foregroundStyle(.primary)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(.plain).contextMenu{
                        Button("打开应用"){d.open(app)}
                        if app.running{Button("关闭应用",role:.destructive){quit=app}}
                    }
                }
            }
        }.padding(12).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22))
    }
    func control(_ item:AppItem)->some View{
        VStack(spacing:0){
            if d.followed != nil{Text(d.watchInfo).font(.caption).foregroundStyle(.secondary)}
            GeometryReader{geo in
                Surface(desk:d)
                    .onAppear{d.viewport=geo.size}
                    .onChange(of:geo.size){size in
                        if d.focus.isEmpty && (size.width != d.viewport.width || size.height>d.viewport.height){
                            d.viewport=size
                        }
                    }
                    .overlay{if !d.ready && d.recovery.isEmpty{ProgressView(d.autoFit ? "正在适配窗口…":"正在连接窗口…")}}
            }
            .overlay(alignment:.top){
                if !d.notice.isEmpty{Text(d.notice).font(.callout).padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
            }
            HStack{
                Button(d.fill && !d.childWindow ? "全览":"铺满"){d.setFill(!d.fill)}.disabled(d.childWindow)
                Spacer()
                Button("复制"){d.touch("copy")}
                PasteButton(payloadType:String.self){items in if let text=items.first{d.touch("paste",["text":text])}}.labelStyle(.titleOnly).disabled(d.focus.isEmpty)
                Spacer()
                Button(d.focus.isEmpty ? "键盘":"收起"){if d.focus.isEmpty{d.touch("keyboard")}else{d.focus=""}}
            }.disabled(!d.ready).buttonStyle(.bordered).padding(.horizontal,10)
        }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.navigationBarLeading){Button{d.home()}label:{Label("返回",systemImage:"chevron.left")}}
            ToolbarItem(placement:.navigationBarTrailing){Menu{
                Button(d.autoFit ? "恢复原始窗口":"按手机屏幕适配"){d.autoFit.toggle();d.focus="";d.fill=d.autoFit;d.fitKey=""}
                Button("关注当前窗口"){d.startWatch()}.disabled(!d.ready)
                if d.followed != nil{Button("取消关注"){Task{await d.endWatch()}}}
                Button("重连"){d.link?.stop();d.ready=false}
            }label:{Image(systemName:d.followed==nil ? "bell":"bell.fill")}}
        }
    }
}
