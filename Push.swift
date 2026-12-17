import Foundation
import CryptoKit

struct Config:Decodable{let team:String,keyID:String,bundle:String,environment:String}
struct Request:Decodable{let token:String,live:Bool,payload:String}
func encode(_ data:Data)->String{
    data.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
}
func jwt(_ cfg:Config,_ key:P256.Signing.PrivateKey)throws->String{
    let header=try JSONSerialization.data(withJSONObject:["alg":"ES256","kid":cfg.keyID])
    let body=try JSONSerialization.data(withJSONObject:["iss":cfg.team,"iat":Int(Date().timeIntervalSince1970)])
    let part=encode(header)+"."+encode(body)
    return try part+"."+encode(key.signature(for:Data(part.utf8)).rawRepresentation)
}
let directory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/palmdesk")
func send()throws{
    let cfg=try JSONDecoder().decode(Config.self,from:Data(contentsOf:directory.appendingPathComponent("apns.json")))
    guard ["sandbox","production"].contains(cfg.environment) else{throw URLError(.badURL)}
    let key=try P256.Signing.PrivateKey(pemRepresentation:String(contentsOf:directory.appendingPathComponent("apns.p8"),encoding:.utf8))
    let host=cfg.environment=="sandbox" ? "api.sandbox.push.apple.com":"api.push.apple.com"
    var last=Date.distantPast,auth=""
    let session=URLSession(configuration:.ephemeral)
    while let line=readLine(){
        let message=try JSONDecoder().decode(Request.self,from:Data(line.utf8))
        if Date().timeIntervalSince(last)>3000{auth=try jwt(cfg,key);last=Date()}
        guard message.token.range(of:"^[a-f0-9]{32,512}$",options:.regularExpression) != nil else{break}
        var req=URLRequest(url:URL(string:"https://\(host)/3/device/"+message.token)!,timeoutInterval:12)
        req.httpMethod="POST"
        req.setValue("bearer "+auth,forHTTPHeaderField:"authorization")
        req.setValue(cfg.bundle+(message.live ? ".push-type.liveactivity":""),forHTTPHeaderField:"apns-topic")
        req.setValue(message.live ? "liveactivity":"alert",forHTTPHeaderField:"apns-push-type")
        req.setValue("0",forHTTPHeaderField:"apns-expiration")
        req.setValue("10",forHTTPHeaderField:"apns-priority")
        req.httpBody=Data(message.payload.utf8)
        let done=DispatchSemaphore(value:0)
        session.dataTask(with:req){_,response,_ in
            print((response as? HTTPURLResponse)?.statusCode ?? 0);fflush(stdout);done.signal()
        }.resume()
        done.wait()
    }
}
do{try send()}catch{exit(1)}
