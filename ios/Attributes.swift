import ActivityKit

struct WindowAttributes:ActivityAttributes {
    struct ContentState:Codable,Hashable{
        var state:String
        var preview:String
        var pending:Bool
    }
    let name:String
    let appID:String
    let window:Int
}
