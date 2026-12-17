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
    @StateObject private var transfers=Transfers()
    @State private var sharing=false
    @State private var webAlerts=false
    @State private var chrome=true
    @State private var scan=false
    @State private var search=""
    @State private var quit:AppItem?
    var taskKey:String {
        let key=d.active?.id ?? ""
        return "\(d.ticket)-\(d.connected)-\(key)-\(phase == .active || d.inPiP)"
    }
    var page:some View{
        NavigationStack{
            ZStack{
                Color(uiColor:.systemGroupedBackground).ignoresSafeArea()
                if !d.connected{pairing}
                else if d.small{catalog.overlay{SmallWindow(desk:d)}}
                else if let selected=d.active{control(selected)}
                else{catalog}
                if !d.recovery.isEmpty{Text(d.recovery).font(.caption).padding(8).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
                if d.busy{ProgressView().padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))}
                if phase == .background{Color(uiColor:.systemBackground).ignoresSafeArea()}
            }
        }
        .tint(.blue)
        .onChange(of:d.connected){connected in
            if !connected{transfers.job?.cancel();sharing=false;transfers.receipts=[];transfers.result="";transfers.failure=""}
        }
        .onChange(of:d.ticket){_ in chrome = !d.desktop}
        .onAppear{Notifications.desk=d;d.returnToWatch()}
        .onOpenURL{url in d.handleWatchLink(url)}
    }
    var monitoredPage:some View{
        page.task(id:taskKey){
            if (phase == .active || d.inPiP) && d.connected{await d.watch()}
        }
        .onChange(of:phase){state in
            if state == .background{d.focus="";if !d.inPiP{d.blankVideo()}}
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)){_ in
            d.floating.stop();d.blankVideo()
        }
    }
    var sheets:some View{
        monitoredPage.sheet(isPresented:$webAlerts){WebAlerts(d:d)}
        .sheet(isPresented:$sharing){TransferSheet(desk:d,model:transfers)}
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
            if d.desktopOffer{Button("查看全屏桌面"){d.showDesktop()}}
            Button("好",role:.cancel){d.desktopOffer=false;d.previousApp=nil}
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
        ScrollView{
          VStack(spacing:20){
            Image(systemName:"macbook.and.iphone").font(.system(size:54,weight:.medium))
                .foregroundStyle(.white).frame(width:112,height:112)
                .background(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:28,style:.continuous))
                .shadow(color:.blue.opacity(0.24),radius:18,y:8)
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
          }.padding(24).frame(maxWidth:.infinity).padding(.top,64)
        }.disabled(d.busy).controlSize(.large)
            .background(LinearGradient(colors:[Color.blue.opacity(0.12),Color.clear],startPoint:.top,endPoint:.center).ignoresSafeArea())
    }
    var catalog:some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:24){
                if search.isEmpty{
                    transferCard
                    let running=d.apps.filter{$0.running}
                    if !running.isEmpty{
                        VStack(alignment:.leading,spacing:12){
                            sectionHeading("正在运行",running.count)
                            ScrollView(.horizontal,showsIndicators:false){
                                LazyHStack(alignment:.top,spacing:8){
                                    ForEach(running){app in tile(app).frame(width:78)}
                                }.padding(.horizontal,8)
                            }.padding(.vertical,14)
                                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:24,style:.continuous))
                        }
                    }
                }
                group(search.isEmpty ? "全部应用":"搜索结果",d.apps.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)})
            }.padding(.horizontal,18).padding(.vertical,12)
        }.safeAreaInset(edge:.bottom){
            if let app=d.pendingApp{
                Button{d.open(app)}label:{Label("查看 "+app.name+" 窗口",systemImage:"macwindow")}
                    .buttonStyle(.bordered).padding(6).background(.regularMaterial,in:Capsule())
            }
        }.navigationTitle("掌桌").searchable(text:$search,prompt:"搜索 Mac 应用")
        .toolbar{
            ToolbarItem(placement:.navigationBarLeading){HStack(spacing:6){Circle().fill(.green).frame(width:8,height:8);Text(d.status).font(.subheadline.weight(.medium))}}
            ToolbarItem(placement:.navigationBarTrailing){
                Button{d.showDesktop()}label:{Label("全屏桌面",systemImage:"desktopcomputer")}
            }
            ToolbarItem(placement:.navigationBarTrailing){Menu{
                Button("后台提醒"){webAlerts=true}
                Button("刷新应用"){d.refreshApps()}
                if d.followed != nil{Button("取消关注"){Task{await d.endWatch()}}}
                Button("断开连接",role:.destructive){Task{await d.endWatch();d.disconnect()}}
            }label:{Image(systemName:"ellipsis.circle")}}
        }
    }
    var transferCard:some View{
        Button{sharing=true}label:{
            HStack(spacing:14){
                Image(systemName:"arrow.up.arrow.down").font(.title3.bold()).foregroundStyle(.white)
                    .frame(width:46,height:46).background(.blue.gradient,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                VStack(alignment:.leading,spacing:5){
                    Text("传送").font(.headline)
                    if transfers.running{
                        ProgressView(value:transfers.progress)
                    }else{
                        Text("剪贴板、照片与文件").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName:"chevron.right").font(.subheadline.bold()).foregroundStyle(.tertiary)
            }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:24,style:.continuous))
        }.buttonStyle(.plain)
    }
    func sectionHeading(_ title:String,_ count:Int)->some View{
        HStack(alignment:.firstTextBaseline){
            Text(title).font(.title3.bold())
            Text(String(count)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }.padding(.horizontal,4)
    }
    func tile(_ app:AppItem)->some View{
        Button{d.open(app)}label:{
            VStack(spacing:6){
                Image(uiImage:d.icons[app.id] ?? app.icon ?? UIImage(systemName:"app")!)
                    .resizable().interpolation(.high).scaledToFit().frame(width:58,height:58)
                    .onAppear{d.iconFor(app.id)}
                Text(app.name).font(.caption).lineLimit(1).minimumScaleFactor(0.82)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu{
            Button{d.open(app)}label:{Label("打开应用",systemImage:"arrow.up.forward.app")}
            if app.running{Button(role:.destructive){quit=app}label:{Label("关闭应用",systemImage:"xmark.circle")}}
        }
    }
    func group(_ title:String,_ apps:[AppItem])->some View{
        VStack(alignment:.leading,spacing:16){
            sectionHeading(title,apps.count)
            if apps.isEmpty{Text("没有匹配的应用").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding()}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:70),spacing:10)],spacing:22){
                ForEach(apps){app in tile(app)}
            }
        }
    }
    var controls:some View{
        HStack(spacing:0){
            Button{
                d.zoom=d.zoom<1.45 ? 1.5:(d.zoom<1.95 ? 2:1)
                d.toast(d.zoom==1 ? "全览":"双指平移 · 双击全览")
            }label:{
                Text(String(format:"%g×",Double((d.zoom*10).rounded()/10))).font(.subheadline.bold().monospacedDigit()).frame(maxWidth:.infinity,minHeight:44)
            }.disabled(!d.ready).contextMenu{
                Button("全览"){d.zoom=1}
                Button("放大到 2 倍"){d.zoom=2}
                Button("放大到 3 倍"){d.zoom=3}
            }
            Button{d.touch("copy")}label:{Label("复制",systemImage:"doc.on.doc").frame(maxWidth:.infinity,minHeight:44)}.disabled(!d.ready)
            if let copy=d.macCopy{
                Button{d.pasteMac()}label:{
                    VStack(spacing:1){
                        Image(systemName:copy.label=="图片" ? "photo.fill":"doc.on.clipboard.fill")
                        Text("粘贴"+copy.label).font(.caption2)
                    }.frame(maxWidth:.infinity,minHeight:44)
                }.disabled(!d.ready).contextMenu{
                    Button("改用手机剪贴板"){d.macCopy=nil}
                }
            }else{
                PasteButton(payloadType:String.self){items in if let text=items.first{d.touch("paste",["text":text])}}
                    .disabled(!d.ready || d.focus.isEmpty).frame(maxWidth:.infinity,minHeight:44)
            }
            Button{d.focus="";sharing=true}label:{Label("传送",systemImage:"arrow.up.arrow.down").frame(maxWidth:.infinity,minHeight:44)}
            Button{if d.focus.isEmpty{d.touch("keyboard")}else{d.focus=""}}label:{
                Label(d.focus.isEmpty ? "键盘":"收起",systemImage:d.focus.isEmpty ? "keyboard":"keyboard.chevron.compact.down").frame(maxWidth:.infinity,minHeight:44)
            }.disabled(!d.ready)
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal,8).padding(.vertical,2)
            .background(.regularMaterial,in:Capsule()).padding(.horizontal,12).padding(.top,4)
    }
    func control(_ item:AppItem)->some View{
        VStack(spacing:0){
            if d.followed != nil{Text([d.liveInfo,d.watchInfo].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}
            GeometryReader{geo in
                Surface(desk:d)
                    .onAppear{if d.focus.isEmpty{d.viewport=geo.size}}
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
            if chrome || !d.focus.isEmpty{controls}
        }
        .overlay(alignment:.topTrailing){
            if !chrome{
                HStack(spacing:0){
                    if d.desktop{
                        Button{d.returnFromDesktop()}label:{Image(systemName:"macwindow").frame(width:44,height:40)}
                            .accessibilityLabel("返回单个应用")
                    }
                    Button{chrome=true}label:{Image(systemName:"arrow.down.right.and.arrow.up.left").frame(width:44,height:40)}
                        .accessibilityLabel("显示工具栏")
                }.background(.regularMaterial,in:Capsule()).padding(8)
            }
        }
        .toolbar(chrome ? .visible:.hidden,for:.navigationBar)
        .statusBarHidden(!chrome)
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.navigationBarLeading){
                Button{if d.desktop{d.returnFromDesktop()}else{d.home()}}label:{Label("返回",systemImage:"chevron.left")}
            }
            ToolbarItem(placement:.navigationBarTrailing){
                Menu{
                    Button{d.focus="";d.small=true}label:{Label("应用内小窗",systemImage:"macwindow")}.disabled(!d.ready || d.inPiP)
                    Button{if d.inPiP{d.floating.stop()}else{d.floating.start()}}label:{
                        Label(d.inPiP ? "退出画中画":"系统画中画",systemImage:"pip")
                    }.disabled(!d.ready && !d.inPiP)
                    if d.desktop{
                        Button("返回应用"){d.returnFromDesktop()}
                    }else{
                        Button{d.showDesktop()}label:{Label("全屏桌面",systemImage:"desktopcomputer")}
                    }
                    Button{chrome=false}label:{Label("隐藏工具栏",systemImage:"arrow.up.left.and.arrow.down.right")}
                }label:{Image(systemName:"pip.enter").accessibilityLabel("小窗与全屏桌面")}
            }
            ToolbarItem(placement:.navigationBarTrailing){Menu{
                if !d.desktop{
                    Button(d.autoFit ? "恢复原始窗口":"按手机屏幕适配"){d.autoFit.toggle();d.focus="";d.zoom=1;d.fitKey=""}
                    Button(d.followed==nil ? "关注当前窗口":"重新关注当前窗口"){d.startWatch()}.disabled(!d.ready)
                }
                if d.followed != nil{Button("取消关注"){Task{await d.endWatch()}}}
                Button("重连"){d.link?.stop();d.ready=false}
            }label:{Image(systemName:d.followed==nil ? "bell":"bell.fill")}}
        }
    }
}
