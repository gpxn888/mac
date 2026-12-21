import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CryptoKit

struct Receipt:Identifiable {
    let id:String,name:String,size:Int
    var alternate=false
    var location:String{alternate ? "掌桌备用文件夹":"下载 / 掌桌接收"}
}

@MainActor final class Transfers:ObservableObject {
    @Published var receipts=[Receipt]()
    @Published var running=false
    @Published var result=""
    @Published var failure=""
    @Published var current=""
    @Published var progress=0.0
    var lastCopy:Row=[:]
    var job:Task<Void,Never>?
    func start(_ title:String,_ action:@escaping @MainActor () async throws -> String){
        guard !running else{return}
        failure="";result="";current=title;progress=0;running=true
        job=Task{
            defer{running=false;job=nil}
            do{result=try await action();UINotificationFeedbackGenerator().notificationOccurred(.success)}
            catch{failure=Task.isCancelled ? "已取消，已完成的文件保留在 Mac 上":error.localizedDescription}
        }
    }
    @discardableResult
    func send(_ client:Link,name:String,kind:String,size:Int,read:(Int,Int)throws->Data) async throws -> String {
        let limit=kind=="file" ? 512*1024*1024:20*1024*1024
        guard size<=limit else{throw Problem(kind=="file" ? "单个文件不能超过 512 MB":"剪贴板内容超过 20 MB，请改用文件上传")}
        try Task.checkCancellation()
        progress=0
        let reply=try await client.post(["cmd":"transferBegin","name":name,"kind":kind,"size":size])
        guard let id=reply["transfer"] as? String else{throw Problem("请更新 Mac 端掌桌")}
        var hash=SHA256(),offset=0
        do{
            while offset<size{
                try Task.checkCancellation()
                let bytes=try read(offset,min(120*1024,size-offset))
                guard !bytes.isEmpty else{throw Problem("文件读取中断，请重新选择")}
                hash.update(data:bytes)
                let next=try await client.post(["cmd":"transferChunk","transfer":id,"offset":offset,"data":bytes.base64EncodedString()])
                offset+=bytes.count
                guard next["offset"] as? Int==offset else{throw Problem("传输进度不一致，请重试")}
                progress=Double(offset)/Double(size)
            }
            try Task.checkCancellation()
            let digest=hash.finalize().map{String(format:"%02x",$0)}.joined()
            let done=try await client.post(["cmd":"transferFinish","transfer":id,"sha256":digest])
            guard done["ok"] as? Bool==true else{throw Problem("Mac 未确认接收")}
            if kind != "file"{lastCopy=done}
            if let saved=done["name"] as? String{
                receipts.insert(Receipt(id:id,name:saved,size:size,alternate:done["alternate"] as? Bool == true),at:0)
                receipts=Array(receipts.prefix(20))
            }
            return id
        }catch{
            Task{_=try? await client.post(["cmd":"transferCancel","transfer":id])}
            throw error
        }
    }
    @discardableResult
    func sendBytes(_ client:Link,_ data:Data,name:String,kind:String="file") async throws -> String {
        try await send(client,name:name,kind:kind,size:data.count){offset,n in
            data.subdata(in:offset..<(offset+n))
        }
    }
    func file(_ client:Link,_ url:URL) async throws -> String{
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard info.isRegularFile==true,let size=info.fileSize else{throw Problem("请选取普通文件")}
        let handle=try FileHandle(forReadingFrom:url)
        defer{try? handle.close()}
        return try await send(client,name:url.lastPathComponent,kind:"file",size:size){_,n in
            try handle.read(upToCount:n) ?? Data()
        }
    }
    func copyBatch(_ client:Link,_ ids:[String]) async throws -> Row{
        try Task.checkCancellation()
        guard !ids.isEmpty else{throw Problem("未选择文件")}
        current="已上传，正在复制到 Mac…"
        let r=try await client.post(["cmd":"clipboardFiles","transfers":ids])
        guard r["ok"] as? Bool==true,r["pasteToken"] is String,r["count"] as? Int==ids.count
        else{throw Problem("文件已保存，未能复制整批内容，请更新 Mac 端掌桌")}
        return r
    }
    func toMac(_ client:Link,_ desk:Desk){
        start("正在复制到 Mac"){
            let board=UIPasteboard.general
            if board.hasImages,let image=board.image,let bytes=image.pngData(){
                try await self.sendBytes(client,bytes,name:"",kind:"image")
            }else if let text=board.string,!text.isEmpty{
                try await self.sendBytes(client,Data(text.utf8),name:"",kind:"text")
            }else{throw Problem("请先在手机上复制文字或图片")}
            guard desk.link===client else{throw Problem("连接已改变")}
            desk.useMacCopy(self.lastCopy)
            return (desk.macCopy?.label ?? "内容")+"已复制到 Mac"
        }
    }
    func fromMac(_ client:Link){
        start("正在从 Mac 复制"){
            let change=UIPasteboard.general.changeCount
            let reply=try await client.post(["cmd":"clipboardRead"])
            guard let raw=reply["data"] as? String,let bytes=Data(base64Encoded:raw) else{throw Problem("Mac 剪贴板没有可用的文字或图片")}
            try Task.checkCancellation()
            guard change==UIPasteboard.general.changeCount else{throw Problem("手机剪贴板已变化，请重试")}
            if reply["kind"] as? String=="image",let image=UIImage(data:bytes){
                UIPasteboard.general.image=image
                return "图片已复制到手机"
            }
            guard reply["kind"] as? String=="text",let text=String(data:bytes,encoding:.utf8) else{throw Problem("无法读取剪贴板内容")}
            UIPasteboard.general.string=text
            return "文字已复制到手机"
        }
    }
}

extension AttachmentTarget {
    @MainActor init?(_ desk:Desk){
        guard desk.ready,!desk.busy else{return nil}
        self.init(app:desk.active?.id,stamp:desk.stamp,focus:desk.focus,generation:desk.ticket)
    }
}

@MainActor struct TransferSheet:View {
    @ObservedObject var desk:Desk
    @ObservedObject var model:Transfers
    let destination:AttachmentTarget?
    @State private var camera:CameraMode?
    @State private var requestingCamera=false
    @Environment(\.dismiss) private var dismiss
    @State private var photos=[PhotosPickerItem]()
    @State private var importing=false
    private func copied(_ client:Link,_ ids:[String]) async throws -> String{
        do{
            guard desk.link===client else{throw Problem("连接已改变")}
            let r=try await model.copyBatch(client,ids)
            guard desk.link===client else{throw Problem("连接已改变")}
            desk.useMacCopy(r)
            let copied="已复制到 Mac（\(ids.count) 项）"
            guard let destination,let token=desk.macCopy?.token else{return copied+"，可在目标位置直接粘贴"}
            await desk.input?.value
            guard desk.link===client,desk.ready,!desk.busy,!Task.isCancelled,
                  UIApplication.shared.applicationState == .active,
                  let request=destination.request(app:desk.active?.id,stamp:desk.stamp,focus:desk.focus,
                                                  generation:desk.ticket,token:token)
            else{return copied+"，输入位置已改变，请手动粘贴"}
            do{
                let result=try await client.post(request)
                guard desk.link===client,desk.macCopy?.token==token else{return "请检查 Mac 上的粘贴结果"}
                if result["expired"] as? Bool==true{
                    desk.macCopy=nil
                    return "文件已保存，剪贴板已改变，请重新复制"
                }
                guard result["ok"] as? Bool==true else{return copied+"，请手动粘贴"}
                desk.macCopy=nil
                dismiss()
                desk.toast("已请求粘贴 \(ids.count) 项")
                return copied+"，已请求粘贴"
            }catch{
                return copied+"，未确认粘贴，请检查原输入框"
            }
        }catch{
            if desk.link===client{desk.macCopy=nil}
            throw Problem("文件已保存，未确认整批复制。"+error.localizedDescription)
        }
    }
    private func openCamera(_ mode:CameraMode){
        requestingCamera=true
        Task{
            defer{requestingCamera=false}
            do{try await mode.authorize();camera=mode}
            catch{model.failure=error.localizedDescription}
        }
    }
    private func captured(_ result:Result<Capture,Error>?){
        camera=nil
        guard let result,let client=desk.link else{return}
        model.start("正在发送拍摄内容"){
            let id:String
            switch try result.get(){
            case .video(let movie):
                id=try await sendMedia(client,movie)
            case .photo(let image):
                let jpeg=await Task.detached(priority:.userInitiated){image.jpegData(compressionQuality:0.94)}.value
                guard let jpeg else{throw Problem("照片编码失败，请重试")}
                id=try await model.sendBytes(client,jpeg,name:"IMG_\(Int(Date().timeIntervalSince1970)).jpg")
            }
            return try await copied(client,[id])
        }
    }
    private func sendMedia(_ client:Link,_ media:MediaFile) async throws -> String{
        defer{withExtendedLifetime(media){}}
        return try await model.file(client,media.url)
    }
    var body:some View{
        NavigationStack{
            List{
                if model.running || !model.result.isEmpty || !model.failure.isEmpty{
                    Section{
                        if model.running{
                            VStack(alignment:.leading,spacing:10){
                                Text(model.current).lineLimit(2)
                                ProgressView(value:model.progress)
                            }
                            Button("取消传送",role:.destructive){model.job?.cancel()}
                        }else if !model.failure.isEmpty{
                            Label(model.failure,systemImage:"exclamationmark.circle").foregroundStyle(.orange)
                        }else{
                            Label(model.result,systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
                if let client=desk.link{
                    NavigationLink{MacInbox(client:client)}label:{Label("从 Mac 取回文件",systemImage:"folder")}.disabled(model.running)
                    Section{
                        Button{model.toMac(client,desk)}label:{Label("手机复制到 Mac",systemImage:"desktopcomputer")}
                        Button{model.fromMac(client)}label:{Label("Mac 复制到手机",systemImage:"iphone")}
                    } header:{Text("剪贴板")} footer:{Text("仅在点按时传送文字或图片，并替换接收端的剪贴板。")}.disabled(model.running)
                    Section{
                        PhotosPicker(selection:$photos,maxSelectionCount:20,selectionBehavior:.ordered,matching:.any(of:[.images,.videos]),preferredItemEncoding:.current){
                            Label("照片和视频",systemImage:"photo.on.rectangle.angled")
                        }
                        Button{openCamera(.photo)}label:{Label("拍照",systemImage:"camera")}
                        Button{openCamera(.video)}label:{Label("录制视频",systemImage:"video")}
                        Button{importing=true}label:{Label("选择文件",systemImage:"folder")}
                    } header:{Text("发送到 Mac")} footer:{
                        Text(destination == nil ? "上传后整批复制到 Mac。每项最多 512 MB。" :
                            "上传后整批复制到 Mac 并粘贴到当前输入框，不按回车。每项最多 512 MB。")
                    }.disabled(model.running || requestingCamera)
                    if !model.receipts.isEmpty{
                        Section("最近发送"){
                            ForEach(model.receipts){file in
                                HStack{
                                    Image(systemName:"doc.fill").foregroundStyle(.blue)
                                    VStack(alignment:.leading){
                                        Text(file.name).lineLimit(1).truncationMode(.middle)
                                        Text(file.location+" · "+ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("复制到 Mac"){
                                        model.start("正在复制文件"){
                                            let r=try await client.post(["cmd":"clipboardFile","transfer":file.id])
                                            guard r["ok"] as? Bool==true else{throw Problem("请在 Mac 接收文件夹查看文件")}
                                            guard desk.link===client else{throw Problem("连接已改变")}
                                            desk.useMacCopy(r)
                                            guard let copy=desk.macCopy else{return "已复制文件地址，请更新 Mac 端掌桌"}
                                            return copy.label+"已复制，点选目标位置后轻点底栏的粘贴按钮"
                                        }
                                    }.buttonStyle(.borderless).font(.footnote)
                                }
                            }
                        }.disabled(model.running)
                    }
                }
            }.navigationTitle("传送").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}.disabled(model.running || requestingCamera)}}
                .interactiveDismissDisabled(model.running || requestingCamera)
                .fullScreenCover(item:$camera){mode in
                    MediaCamera(mode:mode,finish:captured).ignoresSafeArea()
                }
                .fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true){result in
                    if case .failure(let error)=result,(error as NSError).code==NSUserCancelledError{return}
                    guard let client=desk.link else{return}
                    model.start("正在读取文件"){
                        let urls=try result.get()
                        guard urls.count<=512 else{throw Problem("请分批选择，每批最多 512 个文件")}
                        var ids=[String]()
                        for (i,url) in urls.enumerated(){
                            model.current="\(i+1) / \(urls.count)  "+url.lastPathComponent
                            ids.append(try await model.file(client,url))
                        }
                        return try await copied(client,ids)
                    }
                }
                .onChange(of:photos){items in
                    guard !items.isEmpty,let client=desk.link else{return}
                    photos=[]
                    model.start("正在读取照片和视频"){
                        var ids=[String]()
                        for (i,item) in items.enumerated(){
                            try Task.checkCancellation()
                            model.current="正在发送  \(i+1) / \(items.count)"
                            model.progress=0
                            guard let media=try await item.loadTransferable(type:MediaFile.self) else{
                                throw Problem("无法读取照片或视频，请检查 iCloud 下载状态")
                            }
                            ids.append(try await sendMedia(client,media))
                        }
                        return try await copied(client,ids)
                    }
                }
        }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
}

@MainActor private struct MacInbox:View {
    let client:Link
    @State private var files=[Receipt]()
    @State private var selection:Receipt?
    @State private var url:URL?
    @State private var loading=false
    @State private var restricted=false
    @State private var message="正在读取…"
    @State private var progress=0.0
    var body:some View{
        List{
            if !message.isEmpty{Text(message).foregroundStyle(.secondary)}
            if let url{ShareLink(item:url){Label("保存或分享 "+url.lastPathComponent,systemImage:"square.and.arrow.up")}}
            Section{
                Text(restricted ? "Mac 无法访问「下载」。请在 Mac 掌桌的「接收文件夹」菜单打开备用文件夹，放入文件后下拉刷新。" : "在 Mac 上把文件放入「下载 → 掌桌接收」，下拉刷新后点文件名。下载完成后，点「保存或分享」并选择「存储到文件」。")
                    .font(.callout).foregroundStyle(.secondary)
            } footer:{Text("只显示最近 100 个文件，每个最多 512 MB。")}
            Section("可取回的文件"){
                ForEach(files){file in
                    Button{selection=file}label:{
                        VStack(alignment:.leading){
                            Text(file.name)
                            Text(file.location+" · "+ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                            if selection?.id==file.id{ProgressView(value:progress)}
                        }
                    }.disabled(selection != nil || loading)
                }
            }
        }.navigationTitle("取回文件")
        .toolbar{Button("刷新"){Task{await reload()}}.disabled(selection != nil || loading)}
        .refreshable{await reload()}
        .task{await reload()}
        .task(id:selection?.id){
            guard let file=selection else{return}
            defer{selection=nil}
            clean();progress=0;message="正在取回文件"
            let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do{
                guard !file.name.isEmpty,!file.name.hasPrefix("."),!file.name.contains("/"),!file.name.contains("\u{0}"),(0...536870912).contains(file.size) else{throw Problem("文件不可用")}
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
                let path=dir.appendingPathComponent(file.name)
                try Data().write(to:path)
                let handle=try FileHandle(forWritingTo:path)
                defer{try? handle.close()}
                var offset=0
                repeat{
                    try Task.checkCancellation()
                    let r=try await client.post(["cmd":"inboxRead","name":file.name,"id":file.id,"offset":offset])
                    guard let encoded=r["data"] as? String,let data=Data(base64Encoded:encoded),data.count<=file.size-offset,!data.isEmpty || file.size==0 else{throw Problem("请重新选择文件")}
                    try handle.write(contentsOf:data);offset+=data.count
                    progress=Double(offset)/Double(max(1,file.size))
                }while offset<file.size
                try Task.checkCancellation()
                url=path;message="已取回，请在离开前保存或分享"
            }catch{try? FileManager.default.removeItem(at:dir);message=error.localizedDescription}
        }.onDisappear{clean()}
    }
    private func reload() async{
        guard !loading,selection==nil else{return}
        loading=true
        defer{loading=false}

        do{
            let reply=try await client.post(["cmd":"inboxList"])
            restricted=reply["restricted"] as? Bool == true
            files=(reply["files"] as? [Row] ?? []).compactMap{
                guard let id=$0["id"] as? String,let name=$0["name"] as? String,let size=$0["size"] as? Int else{return nil}
                return Receipt(id:id,name:name,size:size,alternate:$0["alternate"] as? Bool == true)
            }
            message=files.isEmpty ? "接收文件夹为空":""
        }catch{message=error.localizedDescription}
    }
    private func clean(){
        if let url{try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}
        url=nil
    }
}
