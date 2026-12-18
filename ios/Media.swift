import SwiftUI
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers

// The provider may remove its file as soon as the import callback returns.
// Keep a private copy only until the chunked sender finishes this item.
final class MediaFile:Transferable,Sendable {
    let url:URL
    init(copying source:URL,defaultExtension:String)throws{
        guard let size=try source.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size<=512*1024*1024 else{throw Problem("单个文件不能超过 512 MB")}
        let ext=source.pathExtension.isEmpty ? defaultExtension:source.pathExtension
        let name="MEDIA_"+UUID().uuidString
        url=FileManager.default.temporaryDirectory.appendingPathComponent(name).appendingPathExtension(ext)
        try FileManager.default.copyItem(at:source,to:url)
    }
    deinit{try? FileManager.default.removeItem(at:url)}
    static var transferRepresentation:some TransferRepresentation{
        FileRepresentation(importedContentType:.movie){file in
            try MediaFile(copying:file.file,defaultExtension:"mov")
        }
        FileRepresentation(importedContentType:.image){file in
            try MediaFile(copying:file.file,defaultExtension:"jpg")
        }
    }
}

enum CameraMode:String,Identifiable {
    case photo,video
    var id:String{rawValue}
    var type:String{self == .video ? UTType.movie.identifier:UTType.image.identifier}

    @MainActor func authorize() async throws {
        guard UIImagePickerController.isSourceTypeAvailable(.camera),
              UIImagePickerController.availableMediaTypes(for:.camera)?.contains(type)==true
        else{throw Problem("这台设备无法使用相机，请从相册选择")}
        guard await AVCaptureDevice.requestAccess(for:.video) else{
            throw Problem("请在系统设置中允许掌桌使用相机")
        }
        if self == .video{_ = await AVCaptureDevice.requestAccess(for:.audio)}
    }
}

enum Capture {
    case photo(UIImage)
    case video(MediaFile)
}

struct MediaCamera:UIViewControllerRepresentable {
    let mode:CameraMode
    let finish:(Result<Capture,Error>?)->Void

    func makeCoordinator()->Coordinator{Coordinator(finish)}
    func makeUIViewController(context:Context)->UIImagePickerController{
        let picker=UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes=[mode.type]
        picker.cameraCaptureMode=mode == .video ? .video:.photo
        picker.videoQuality = .typeHigh
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ picker:UIImagePickerController,context:Context){}

    final class Coordinator:NSObject,UINavigationControllerDelegate,UIImagePickerControllerDelegate {
        let finish:(Result<Capture,Error>?)->Void
        init(_ callback:@escaping(Result<Capture,Error>?)->Void){finish=callback}
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){finish(nil)}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){
            if let url=info[.mediaURL] as? URL{
                // Retain the picker until its temporary movie is copied.
                Task { @MainActor in
                    let result=await Task.detached(priority:.userInitiated){
                        Result{try MediaFile(copying:url,defaultExtension:"mov")}
                    }.value
                    self.finish(result.map(Capture.video))
                }
            }else if let image=info[.originalImage] as? UIImage{
                finish(.success(.photo(image)))
            }else{finish(.failure(Problem("无法读取拍摄内容，请重试")))}
        }
    }
}
