import Foundation

// The Mac keeps the desktop geometry unchanged and caps the long edge of the video.
enum Quality:String,CaseIterable,Identifiable {
    case auto,low,standard,high,retina
    var id:String {rawValue}
    var label:String{
        switch self{
        case .auto:return "自动 · 按线路"
        case .low:return "流畅 · 960"
        case .standard:return "均衡 · 1280"
        case .high:return "高清 · 1920"
        case .retina:return "超清 · 2880"
        }
    }
    static func load(_ profile:String)->Quality{
        Quality(rawValue:UserDefaults.standard.string(forKey:"quality."+profile) ?? "") ?? .auto
    }
}
