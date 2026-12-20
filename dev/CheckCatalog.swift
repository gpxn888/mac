import Foundation

@main struct CheckCatalog{
    static func main() async throws{
        let a:[String:Any]=["id":"sample.chat","pid":7,"window":201]
        let b:[String:Any]=["id":"sample.chat","pid":6,"window":122]
        let c:[String:Any]=["id":"sample.chat","pid":7,"window":203]
        let slots=RunningSlot.grouped([c,b,a,b,[:]])["sample.chat"]!
        precondition(slots.map{$0.window}==[122,201,203])
        precondition(Set(slots.map{$0.key}).count==3)
        let location=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:location)}
        let key=AppIconCache.key("sample.chat","1")
        let bytes=Data([1,2,3])
        await AppIconCache(root:location).store("host",[key:bytes,"../outside":bytes])
        let afterRestart=AppIconCache(root:location)
        let first=await afterRestart.read("host"),other=await afterRestart.read("another")
        precondition(first.count==1 && first[key]==bytes && other.isEmpty)
        precondition(first[AppIconCache.key("sample.chat","2")]==nil)
        await afterRestart.clear()
        let cleared=await afterRestart.read("host")
        precondition(cleared.isEmpty)
        print("Catalog identity, deduplication, disk reuse, version and host isolation OK")
    }
}
