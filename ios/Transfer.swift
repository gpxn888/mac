import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CryptoKit

struct Receipt:Identifiable {
    let id:String,name:String,size:Int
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
                receipts.insert(Receipt(id:id,name:saved,size:size),at:0)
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

struct TransferSheet:View {
    @ObservedObject var desk:Desk
    @ObservedObject var model:Transfers
    @Environment(\.dismiss) private var dismiss
    @State private var photos=[PhotosPickerItem]()
    @State private var importing=false
    private func copied(_ client:Link,_ ids:[String]) async throws -> String{
        do{
            guard desk.link===client else{throw Problem("连接已改变")}
            let r=try await model.copyBatch(client,ids)
            guard desk.link===client else{throw Problem("连接已改变")}
            desk.useMacCopy(r)
            return "已复制到 Mac（\(ids.count) 项），可在目标位置直接粘贴"
        }catch{
            if desk.link===client{desk.macCopy=nil}
            throw Problem("文件已保存，未确认整批复制。"+error.localizedDescription)
        }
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
                    Section{
                        Button{model.toMac(client,desk)}label:{Label("手机复制到 Mac",systemImage:"desktopcomputer")}
                        Button{model.fromMac(client)}label:{Label("Mac 复制到手机",systemImage:"iphone")}
                    } header:{Text("剪贴板")} footer:{Text("仅在点按时传送文字或图片，并替换接收端的剪贴板。")}.disabled(model.running)
                    Section{
                        PhotosPicker(selection:$photos,maxSelectionCount:20,selectionBehavior:.ordered,matching:.images,preferredItemEncoding:.current){
                            Label("选择照片",systemImage:"photo.on.rectangle.angled")
                        }
                        Button{importing=true}label:{Label("选择文件",systemImage:"folder")}
                    } header:{Text("发送到 Mac")} footer:{Text("整批上传成功后自动替换 Mac 剪贴板，可直接粘贴。原件保存在「下载 / 掌桌接收」，单个文件最大 512 MB。")}.disabled(model.running)
                    if !model.receipts.isEmpty{
                        Section("最近发送"){
                            ForEach(model.receipts){file in
                                HStack{
                                    Image(systemName:"doc.fill").foregroundStyle(.blue)
                                    VStack(alignment:.leading){
                                        Text(file.name).lineLimit(1).truncationMode(.middle)
                                        Text(ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("复制到 Mac"){
                                        model.start("正在复制文件"){
                                            let r=try await client.post(["cmd":"clipboardFile","transfer":file.id])
                                            guard r["ok"] as? Bool==true else{throw Problem("请在 Mac 下载目录查看文件")}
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
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
                .fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true){result in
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
                    model.start("正在读取照片"){
                        var ids=[String]()
                        for (i,item) in items.enumerated(){
                            try Task.checkCancellation()
                            model.current="正在发送照片  \(i+1) / \(items.count)"
                            model.progress=0
                            guard let bytes=try await item.loadTransferable(type:Data.self) else{throw Problem("无法读取照片，请检查 iCloud 下载状态")}
                            let ext=item.supportedContentTypes.first(where:{$0.conforms(to:.image)})?.preferredFilenameExtension ?? "img"
                            let name="IMG_\(Int(Date().timeIntervalSince1970))_\(i+1)."+ext
                            ids.append(try await model.sendBytes(client,bytes,name:name))
                        }
                        return try await copied(client,ids)
                    }
                }
        }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
}
