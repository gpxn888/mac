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
    var session:String?=nil
}

import CryptoKit
import Foundation

extension WindowAttributes.ContentState {
    var fingerprint:String{
        SHA256.hash(data:Data((state+"\u{0}"+preview).utf8)).prefix(12).map{String(format:"%02x",$0)}.joined()
    }
}
