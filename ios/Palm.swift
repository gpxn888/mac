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
    @State private var unlocked=UIApplication.shared.isProtectedDataAvailable
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var railLeading=false
    @State private var cutout:CGFloat=0
    @State private var sharing=false
    @State private var destination:AttachmentTarget?
    @State private var showingWatch=false
    @State private var webAlerts=false
    @State private var routes=false
    @State private var scan=false
    @State private var search=""
    @State private var quit:AppItem?
    var taskKey:String {
        let key=d.active?.id ?? ""
        return "\(d.ticket)-\(d.videoRetry)-\(d.connected)-\(key)-\(unlocked && (phase == .active || d.inPiP))"
    }
    var page:some View{
        NavigationStack{
            ZStack{
                Color(uiColor:.systemGroupedBackground).ignoresSafeArea()
                if d.connected,d.active != nil{
                    control.allowsHitTesting(!d.parked).accessibilityHidden(d.parked)
                }
                if !d.connected{pairing}
                else if d.atHome{catalog.background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())}
                if !d.recovery.isEmpty{Text(d.recovery).font(.caption).padding(8).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}
                if d.busy{ProgressView().padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))}
                if phase == .background || !unlocked{Color(uiColor:.systemBackground).ignoresSafeArea()}
            }
        }
        .overlay(alignment:.top){
            if unlocked,phase == .active,d.connected,!d.busy{
                if let popup=d.popups.first,popup.important || d.alerts.isEmpty{
                    PopupBanner(desk:d,popup:popup).id(popup.id)
                }else if let key=d.alerts.first,let window=d.watches.first(where:{$0.id==key}){CompletionBanner(desk:d,window:window)}
            }
        }
        .tint(.blue)
        .onChange(of:d.connected){connected in
            if !connected{showingWatch=false;transfers.job?.cancel();sharing=false;transfers.receipts=[];transfers.result="";transfers.failure=""}
        }
        .onChange(of:d.busy){busy in if !busy && d.connected{d.returnToWatch()}}
        .onAppear{Notifications.desk=d;d.returnToWatch()}
        .task{await DeviceCheck.run(d)}
        .onOpenURL{url in d.handleWatchLink(url)}
    }
    var monitoredPage:some View{
        page.task(id:taskKey){
            if (unlocked && (phase == .active || d.inPiP)) && d.connected{await d.watch()}
        }
        .onChange(of:phase){state in
            if state == .background{d.suspendSession()}
            if state == .active{unlocked=UIApplication.shared.isProtectedDataAvailable;if unlocked{d.resumeSession();d.returnToWatch()
                for w in d.watches where d.islands[w.id]=="返回前台可开启"{d.requestLive(w)}}}
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in d.purgeFrames()}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)){_ in
            unlocked=false;d.suspendSession(locked:true)
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataDidBecomeAvailableNotification)){_ in
            unlocked=true
        }
    }
    var sheets:some View{
        monitoredPage.sheet(isPresented:$webAlerts){WebAlerts(d:d)}
        .sheet(isPresented:$routes){Routes(desk:d)}
        .sheet(isPresented:$showingWatch){WatchPanel(desk:d)}
        .sheet(isPresented:$sharing){TransferSheet(desk:d,model:transfers,destination:destination)}
        .sheet(isPresented:$scan){
            ZStack(alignment:.top){
                Scanner{code in
                    scan=false
                    guard let p=try? JSONDecoder().decode(Pair.self,from:Data(code.dropFirst(10).utf8)),p.ticket != nil else{d.error="请重新扫描掌桌配对码";return}
                    d.connect(p,route:.lan)
                }
                Button("取消扫码"){scan=false}.buttonStyle(.borderedProminent).padding()
            }
        }
    }
    var errors:some View{
        let visible=Binding<Bool>(get:{!d.error.isEmpty},set:{if !$0{d.error=""}})
        return sheets.alert("掌桌",isPresented:visible){
            if d.desktopOffer{Button("查看全屏桌面"){d.showDesktop()}}
            Button("好",role:.cancel){if d.desktopOffer{d.desktopOffer=false;d.previousApp=nil}}
        }message:{Text(d.error)}
    }
    var body:some View{
        let title="关闭 "+(quit?.displayName ?? "")+" 的所有窗口？"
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
            if d.saved != nil{
                Button("连接 · "+Route.saved.rawValue){d.changeRoute(.saved)}.buttonStyle(.borderedProminent)
                Button("选择连接方式"){routes=true}.buttonStyle(.bordered)
                Button("移除本机配对",role:.destructive){d.clearPairWatches();Pair.clear();d.saved=nil;d.icons.removeAll();Task{await d.iconCache.clear()}}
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
                    VStack(spacing:10){
                        if d.parked,d.pipEnabled,let app=d.active{
                            HStack{
                                Button{d.parked=false}label:{
                                    Label("返回 "+app.name,systemImage:"pip.exit").lineLimit(1)
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                }
                                Button("关闭小窗"){d.floating.setEnabled(false)}
                            }.padding(.horizontal,16).frame(minHeight:48)
                            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
                        }
                        watchCard
                    }
                    let pinned=d.favorites.compactMap{id in d.apps.first{$0.id==id}}
                    if !pinned.isEmpty{group("收藏",pinned)}
                    let recent=d.recentWindows
                    if !recent.isEmpty{
                        VStack(alignment:.leading,spacing:10){
                            sectionHeading("最近窗口",recent.count)
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:145),spacing:10)],spacing:10){
                                ForEach(recent,id:\.tileKey){app in
                                    Button{d.open(app)}label:{
                                        VStack(alignment:.leading,spacing:7){
                                            if unlocked,phase == .active,let image=d.frames.get(app.tileKey){
                                                Color.clear.frame(height:86).overlay{Image(uiImage:image).resizable().scaledToFill()}.clipped().allowsHitTesting(false)
                                            }
                                            Label(app.displayName,systemImage:"macwindow").lineLimit(1).font(.subheadline.weight(.medium)).padding(10)
                                        }.frame(maxWidth:.infinity,alignment:.leading)
                                        .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:15))
                                        .clipShape(RoundedRectangle(cornerRadius:15))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    let running=d.tiles.filter{$0.running}
                    if !running.isEmpty{
                        group("正在运行",running,highlighted:true)
                    }
                }
                group(search.isEmpty ? "全部应用":"搜索结果",d.tiles.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)})
            }.padding(.horizontal,18).padding(.vertical,12)
        }.safeAreaInset(edge:.bottom){
            if !d.popupWarning.isEmpty{
                Button{webAlerts=true}label:{Label(d.popupWarning,systemImage:"bell.badge")}
                    .font(.footnote).buttonStyle(.bordered).padding(6).background(.regularMaterial,in:Capsule())
            }
        }.navigationTitle("掌桌").searchable(text:$search,prompt:"搜索 Mac 应用")
        .toolbar{
            ToolbarItem(placement:.navigationBarLeading){Button{routes=true}label:{HStack(spacing:6){Circle().fill(.green).frame(width:8,height:8);Text(d.status).font(.subheadline.weight(.medium));Image(systemName:"chevron.down").font(.caption)}}}
            ToolbarItem(placement:.navigationBarTrailing){
                Button{d.showDesktop()}label:{Label("全屏桌面",systemImage:"desktopcomputer")}
            }
            ToolbarItem(placement:.navigationBarTrailing){Menu{
                qualityMenu
                pipToggle
                Button{destination=nil;sharing=true}label:{Label("传送",systemImage:"arrow.up.arrow.down")}
                Button("连接方式"){routes=true}
                Button("后台提醒"){webAlerts=true}
                Button("刷新应用"){d.refreshApps()}
                if !d.watches.isEmpty{Button("管理关注"){showingWatch=true}}
                Button("断开连接",role:.destructive){Task{await d.endWatch();d.disconnect()}}
            }label:{Image(systemName:"ellipsis.circle")}}
        }
    }
    var watchCard:some View{
        let action=d.alerts.compactMap{key in d.watches.first{$0.id==key}}
        var summary=d.watches.isEmpty ? "关注任务进度、授权和提问":"查看窗口状态与灵动岛"
        if let w=action.first{
            let status=d.signals[w.id]?.status ?? "待处理"
            summary=w.name+" · "+status
            if action.count>1{summary+=" 等 "+String(action.count)+" 项"}
        }
        return Button{showingWatch=true}label:{
            HStack(spacing:14){
                Image(systemName:action.isEmpty ? "eye.fill":"bell.badge.fill")
                    .font(.title3.bold()).foregroundStyle(.white)
                    .frame(width:46,height:46)
                    .background((action.isEmpty ? Color.blue:Color.orange).gradient,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                VStack(alignment:.leading,spacing:5){
                    Text("关注窗口").font(.headline)
                    Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength:0)
                Text(String(d.watches.count)).font(.body.monospacedDigit()).foregroundStyle(.secondary)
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
                    .task(id:app.revision){d.iconFor(app.id)}
                Text(app.displayName).font(.caption).lineLimit(1).minimumScaleFactor(0.82)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu{
            Button{d.open(app)}label:{Label("打开应用",systemImage:"arrow.up.forward.app")}
            Button{d.toggleFavorite(app.id)}label:{Label(d.favorites.contains(app.id) ? "取消收藏":"收藏应用",systemImage:d.favorites.contains(app.id) ? "star.slash":"star")}
            if app.running{Button(role:.destructive){quit=app}label:{Label("关闭应用",systemImage:"xmark.circle")}}
        }
    }
    func group(_ title:String,_ apps:[AppItem],highlighted:Bool=false)->some View{
        VStack(alignment:.leading,spacing:16){
            sectionHeading(title,apps.count)
            if apps.isEmpty{Text("没有匹配的应用").foregroundStyle(.secondary).frame(maxWidth:.infinity).padding()}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:70),spacing:10)],spacing:22){
                ForEach(apps,id:\.tileKey){app in tile(app)}
            }
            .padding(.vertical,highlighted ? 14:0)
            .background{
                if highlighted{RoundedRectangle(cornerRadius:24,style:.continuous).fill(.regularMaterial)}
            }
        }
    }
    private var backLabel:String{
        d.desktop && d.previousApp != nil ? "返回应用":"返回首页"
    }
    private func switchPointerMode(){
        d.trackpad.toggle()
        UserDefaults.standard.set(d.trackpad,forKey:"desktopPad")
        d.toast(d.trackpad ? "触控板 · 单指移动，双指滚动":"直接触摸 · 点按操作，放大后单指平移")
    }
    private func changeZoom(_ scale:CGFloat){
        guard let pad=d.canvas.superview as? Pad else{return}
        let center=pad.usingPad ? pad.location(pad.motion.position):CGPoint(x:pad.bounds.midX,y:pad.bounds.midY)
        pad.scale(at:center,to:scale)
    }
    @ViewBuilder private var desktopKeys:some View{
        Section("窗口"){
            Button("调度中心"){d.touch("allWindows")}
            Button("显示桌面"){d.touch("showDesktop")}
            Button("Esc · 退出"){d.touch("escape")}
            Button("Tab · 切换焦点"){d.touch("tab")}
        }
        Section("移动与编辑"){
            Button("方向键 ↑"){d.touch("up")}
            Button("方向键 ↓"){d.touch("down")}
            Button("方向键 ←"){d.touch("left")}
            Button("方向键 →"){d.touch("arrowRight")}
            Button("上一页"){d.touch("pageUp")}
            Button("下一页"){d.touch("pageDown")}
            Button("全选"){d.touch("selectAll")}
            Button("撤销"){d.touch("undo")}
        }
    }
    private var keyboardButton:some View{
        Button{if d.focus.isEmpty{d.touch("keyboard")}else{d.focus=""}}label:{
            Label(d.focus.isEmpty ? "键盘":"收起",systemImage:d.focus.isEmpty ? "keyboard":"keyboard.chevron.compact.down")
                .frame(maxWidth:.infinity,minHeight:44)
        }.disabled(!d.ready && d.focus.isEmpty)
    }
    private var desktopControls:some View{
        HStack(spacing:0){
            Button{d.returnFromDesktop()}label:{Label(backLabel,systemImage:"chevron.backward").frame(maxWidth:.infinity,minHeight:44)}
            Button{switchPointerMode()}label:{
                Label(d.trackpad ? "触控板，切换为直接触摸":"直接触摸，切换为触控板",
                      systemImage:d.trackpad ? "cursorarrow.motionlines":"hand.point.up.left")
                    .frame(maxWidth:.infinity,minHeight:44)
            }
            Button{changeZoom(d.zoom>1 ? 1:2)}label:{
                Label(d.zoom>1 ? "恢复全图":"放大两倍",systemImage:d.zoom>1 ? "minus.magnifyingglass":"plus.magnifyingglass")
                    .frame(maxWidth:.infinity,minHeight:44)
            }
            keyboardButton
            Menu{desktopKeys}label:{Label("Mac 快捷键",systemImage:"command").frame(maxWidth:.infinity,minHeight:44)}
                .disabled(!d.ready || d.secureInput)
            Menu{railActions}label:{Label("更多操作",systemImage:"ellipsis.circle").frame(maxWidth:.infinity,minHeight:44)}
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal,6)
            .frame(maxWidth:560).background(.regularMaterial,in:Capsule()).padding(.horizontal,6)
    }
    var controls:some View{
        HStack(spacing:0){
            Button{destination=AttachmentTarget(d);sharing=true}label:{Label("传送",systemImage:"arrow.up.arrow.down").frame(maxWidth:.infinity,minHeight:44)}
            Button{d.touch("copy")}label:{Label("复制",systemImage:"doc.on.doc").frame(maxWidth:.infinity,minHeight:44)}.disabled(!d.ready || d.secureInput)
            if let copy=d.macCopy{
                Button{d.pasteMac()}label:{
                    VStack(spacing:1){
                        Image(systemName:copy.label=="图片" ? "photo.fill":"doc.on.clipboard.fill")
                        Text("粘贴"+copy.label).font(.caption2)
                    }.frame(maxWidth:.infinity,minHeight:44)
                }.disabled(!d.ready || d.secureInput).contextMenu{
                    Button("改用手机剪贴板"){d.macCopy=nil}
                }
            }else{
                PasteButton(payloadType:String.self){items in if let text=items.first{d.touch("paste",["text":text])}}
                    .disabled(!d.ready || d.focus.isEmpty || d.secureInput).frame(maxWidth:.infinity,minHeight:44)
            }
            keyboardButton
            followMenu
            windowMenu
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal,6)
            .frame(maxWidth:560).background(.regularMaterial,in:Capsule()).padding(.horizontal,6)
    }
    var qualityMenu:some View{
        Menu{
            if d.notificationHD{Text("通知高清 · 仅本次窗口")}
            if !d.dimensions.isEmpty{Text("当前 "+d.dimensions+" · "+d.status)}
            Picker("视频长边上限（像素）",selection:Binding(get:{d.quality},set:{d.applyQuality($0)})){
                ForEach(Quality.allCases){option in Text(option.label).tag(option)}
            }
        }label:{Label("分辨率 · "+d.quality.label,systemImage:"rectangle.expand.vertical")}
    }
    var windowMenu:some View{
        Menu{windowActions}label:{Label("更多操作",systemImage:"ellipsis.circle").frame(maxWidth:.infinity,minHeight:44)}
    }
    var pipToggle:some View{
        Toggle(isOn:Binding(get:{d.pipEnabled},set:{d.floating.setEnabled($0)})){
            Label("自动系统小窗",systemImage:"pip")
        }
    }
    @ViewBuilder var windowActions:some View{
            Button{if d.desktop{d.returnFromDesktop()}else{d.home()}}label:{
                Label(backLabel,systemImage:"chevron.backward")
            }
            qualityMenu
            if !d.desktop || !d.trackpad{
                Button{
                    d.doubleTapZoom.toggle()
                    UserDefaults.standard.set(d.doubleTapZoom,forKey:"doubleTapZoom")
                    d.toast(d.doubleTapZoom ? "双击缩放已开启":d.desktop ? "双击鼠标 · 双指捏合缩放":"单击立即响应 · 双指捏合缩放")
                }label:{Label(d.doubleTapZoom ? "关闭双击缩放":"开启双击缩放",systemImage:"plus.magnifyingglass")}
            }
            if d.desktop{
                if d.desktopScreens.count>1{
                    Menu{
                        ForEach(d.desktopScreens,id:\.self){id in
                            Button{d.selectScreen(id)}label:{
                                Label("显示器 "+String((d.desktopScreens.firstIndex(of:id) ?? 0)+1),systemImage:id==d.screenID ? "checkmark":"display")
                            }
                        }
                    }label:{Label("切换显示器",systemImage:"display.2")}
                }
                Button{d.toggleSound()}label:{Label(d.sound ? "关闭 Mac 声音":"播放 Mac 系统声音",systemImage:d.sound ? "speaker.wave.2.fill":"speaker.slash")}
                Button{switchPointerMode()}label:{
                    Label(d.trackpad ? "切换为直接触摸":"切换为触控板",systemImage:"hand.point.up.left")
                }
                if d.trackpad{
                    Toggle(isOn:Binding(get:{d.precisePointer},set:{value in
                        d.precisePointer=value
                        UserDefaults.standard.set(value,forKey:"precisePointer")
                    })){Label("精细移动",systemImage:"scope")}
                }
                Menu{
                    Button("完整显示"){changeZoom(1)}
                    Button("放大 2 倍"){changeZoom(2)}
                    Button("放大 3 倍"){changeZoom(3)}
                    Button("放大 5 倍"){changeZoom(5)}
                }label:{Label("缩放 · "+String(Int((d.zoom*100).rounded()))+"%",systemImage:"magnifyingglass")}
                Menu{desktopKeys}label:{Label("Mac 快捷键",systemImage:"command")}.disabled(!d.ready || d.secureInput)
                Menu{
                    Text(d.trackpad ? "单指移动指针，放大后自动跟随":"轻点定位，放大后单指平移")
                    Text(d.trackpad || !d.doubleTapZoom ? "轻点单击，连点两下双击":"双击缩放，再次双击还原")
                    Text("双指滑动滚动，捏合缩放")
                    Text("双指轻点或长按右键，长按后移动并松手拖放")
                }label:{Label("操作手势",systemImage:"hand.draw")}
            }
            pipToggle
            if d.pipEnabled && !d.inPiP{
                Button("立即显示小窗"){d.floating.start()}.disabled(!d.ready)
            }
            if !d.desktop{
                Button{d.showDesktop()}label:{Label("全屏桌面",systemImage:"desktopcomputer")}
                Button(d.autoFit ? "恢复原始窗口":"按手机屏幕适配"){d.autoFit.toggle();d.focus="";d.zoom=1;d.fitKey=""}
            }
            Button("重连视频"){d.link?.stop();d.ready=false;d.videoRetry &+= 1}
    }
    var followMenu:some View{
        Button{
            if d.currentFollow==nil{d.startWatch()}
            showingWatch=true
        }label:{
            VStack(spacing:1){
                Image(systemName:d.watchingCurrent ? "eye.fill":"eye").font(.system(size:18,weight:.medium))
                Text(d.watchingCurrent ? "已关注":d.desktop || d.currentFollow != nil ? "管理":"关注").font(.caption2.weight(.medium)).lineLimit(1)
            }.frame(maxWidth:.infinity,minHeight:44)
        }.accessibilityLabel("窗口关注与灵动岛").disabled(!d.ready && d.watches.isEmpty)
    }
    private func updateEdges(){
        guard let scene=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first(where:{$0.activationState == .foregroundActive}),
              let window=scene.windows.first(where:{$0.isKeyWindow}) else{return}
        let safe=window.safeAreaInsets
        cutout=max(safe.left,safe.right)
        railLeading=cutout>0 && scene.interfaceOrientation == .landscapeLeft
    }
    private func resize(_ size:CGSize){
        if !d.parked && (d.focus.isEmpty || size.width != d.viewport.width){d.viewport=size}
    }
    var remoteSurface:some View{
        GeometryReader{geo in
            Surface(desk:d,transferring:sharing)
                .onAppear{resize(geo.size)}
                .onChange(of:geo.size){resize($0)}
                .onChange(of:d.ticket){_ in resize(geo.size)}
                .onChange(of:d.parked){_ in resize(geo.size)}
                .overlay{
                    if let still=d.preview,!d.ready{
                        Image(uiImage:still).resizable().scaledToFit()
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(Color(uiColor:.systemBackground))
                            .overlay(alignment:.top){Text("上次画面 · 同步中").font(.caption2).padding(6).background(.regularMaterial,in:Capsule()).padding(6)}
                            .contentShape(Rectangle())
                    }else if !d.ready && d.recovery.isEmpty{
                        ProgressView("正在连接窗口…").modifier(DelayedSpinner())
                    }
                }
                .overlay{
                    if !d.notice.isEmpty{
                        Text(d.notice).font(.callout).padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)
                    }
                }
        }
    }
    func railLabel(_ name:String,_ icon:String,_ compact:Bool)->some View{
        VStack(spacing:6){
            Image(systemName:icon).font(.system(size:20,weight:.medium))
            if !compact{
                Text(name).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .contentShape(Rectangle()).accessibilityLabel(name)
    }
    @ViewBuilder var railActions:some View{
        windowActions
        Section("剪贴板与文件"){
            Button{destination=AttachmentTarget(d);sharing=true}label:{Label("传送",systemImage:"arrow.up.arrow.down")}
            Button{d.touch("copy")}label:{Label("复制",systemImage:"doc.on.doc")}.disabled(!d.ready || d.secureInput)
            if let copy=d.macCopy{
                Button("粘贴"+copy.label){d.pasteMac()}.disabled(!d.ready || d.secureInput)
                Button("改用手机剪贴板"){d.macCopy=nil}
            }else{
                Button("粘贴手机文字"){
                    if let text=UIPasteboard.general.string{d.touch("paste",["text":text])}
                }.disabled(!d.ready || d.focus.isEmpty || d.secureInput)
            }
        }
        Button("窗口关注与灵动岛"){showingWatch=true}
    }
    func rail(_ height:CGFloat)->some View{
        let short=height<208
        let compact=height<272
        return VStack(spacing:0){
            Menu{railActions}label:{railLabel("操作","slider.horizontal.3",compact)}
                .buttonStyle(.plain)
            Button{if d.focus.isEmpty{d.touch("keyboard")}else{d.focus=""}}label:{
                railLabel(d.focus.isEmpty ? "键盘":"收起",d.focus.isEmpty ? "keyboard":"keyboard.chevron.compact.down",compact)
            }.disabled(!d.ready && d.focus.isEmpty)
            if d.desktop && !short{
                Button{switchPointerMode()}label:{
                    railLabel(d.trackpad ? "触控板":"触摸",d.trackpad ? "cursorarrow.motionlines":"hand.point.up.left",compact)
                }
                Button{changeZoom(d.zoom>1 ? 1:2)}label:{
                    railLabel(d.zoom>1 ? "还原":"放大",d.zoom>1 ? "minus.magnifyingglass":"plus.magnifyingglass",compact)
                }
                if height>=280{
                    Button{d.returnFromDesktop()}label:{railLabel("返回","chevron.backward",compact)}
                }
            }else if !short{
                Button{destination=AttachmentTarget(d);sharing=true}label:{railLabel("传送","arrow.up.arrow.down",compact)}
                Button{d.floating.setEnabled(!d.pipEnabled)}label:{
                    railLabel(d.pipEnabled ? "关小窗":"小窗",d.pipEnabled ? "pip.fill":"pip",compact)
                }.disabled(!d.ready && !d.pipEnabled)
            }
        }.buttonStyle(.plain).foregroundStyle(Color.white.opacity(0.82))
            .padding(.vertical,min(12,height*0.035))
            .background(Color(white:0.045))
    }
    var control:some View{
        let wide=verticalSize == .compact
        return GeometryReader{geo in
            if wide{
                let layout=LandscapeLayout(size:geo.size,cutout:cutout,leading:railLeading)
                ZStack(alignment:.topLeading){
                    Color.black
                    remoteSurface
                        .frame(width:layout.surface.width,height:layout.surface.height)
                        .position(x:layout.surface.midX,y:layout.surface.midY)
                    rail(layout.rail.height)
                        .frame(width:layout.rail.width,height:layout.rail.height)
                        .position(x:layout.rail.midX,y:layout.rail.midY)
                }.environment(\.colorScheme,.dark)
            }else{
                VStack(spacing:0){
                    remoteSurface
                    if d.desktop{desktopControls}else{controls}
                }
            }
        }
        .ignoresSafeArea(.container,edges:wide ? .all:[])
        .toolbar(d.parked ? .visible:.hidden,for:.navigationBar)
        .statusBarHidden(!d.parked && (wide || d.watches.isEmpty))
        .persistentSystemOverlays(wide && !d.parked ? .hidden:.automatic)
        .onAppear{updateEdges()}
        .onChange(of:wide){_ in updateEdges()}
        .onReceive(NotificationCenter.default.publisher(for:UIDevice.orientationDidChangeNotification)){_ in
            DispatchQueue.main.asyncAfter(deadline:.now()+0.4){updateEdges()}
        }
    }
}


private struct DelayedSpinner:ViewModifier {
    @State private var visible=false
    func body(content:Content)->some View{
        content.opacity(visible ? 1:0).task{
            try? await Task.sleep(nanoseconds:500_000_000)
            if !Task.isCancelled{visible=true}
        }
    }
}
