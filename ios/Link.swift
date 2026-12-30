import Foundation
import Security
import CryptoKit

typealias Row = [String:Any]
struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ s:String){errorDescription=s}
}
struct Pair: Codable {
    var host:String
    let remote:String?, pin:String
    var ticket:String?, grant:String?
    static let item:[String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"PalmDesk.ios.v1",kSecAttrAccount as String:"Mac"]
    static func load()->Pair? {
        var q=item, result:CFTypeRef?
        q[kSecReturnData as String]=true
        guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess,let d=result as? Data else{return nil}
        return try? JSONDecoder().decode(Pair.self,from:d)
    }
    static func clear(){SecItemDelete(item as CFDictionary)}
    func store() throws {
        var q=Self.item
        let fields = [kSecValueData as String:try JSONEncoder().encode(self),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as Row
        q.merge(fields){_,b in b}
        let status=SecItemAdd(q as CFDictionary,nil)
        guard status==errSecSuccess || (status==errSecDuplicateItem && SecItemUpdate(Self.item as CFDictionary,fields as CFDictionary)==errSecSuccess) else{throw Problem("钥匙串写入失败，请检查签名")}
    }
}
// Direct and relay URLs represent the same phone. Refresh once for concurrent 401s.
final class SessionKeys {
    var token=""
    var grant:String?
    var renewal:Task<String,Error>?
}
final class Link:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    private(set) var url:URL
    let pin:String, profile:String
    private let numericURL:URL
    private var discovered:URL? {
        // Same opaque mDNS name as the Mac. Trust only the full pinned certificate.
        let suffix=SHA256.hash(data:Data(pin.utf8)).prefix(8).map{String(format:"%02x",$0)}.joined()
        return URL(string:"https://pd-"+suffix+".local:18996/api")
    }
    var keys=SessionKeys()
    var closeTransport:(()->Void)?
    var auth:String {
        get{keys.token}
        set{keys.token=newValue}
    }
    lazy var session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.httpShouldSetCookies=false
        config.timeoutIntervalForRequest=profile=="remote" ? 22:12
        if profile=="usb"{config.httpMaximumConnectionsPerHost=5}
        return URLSession(configuration:config,delegate:self,delegateQueue:.main)
    }()
    var sound=false
    var quality:Quality = .auto
    var streamQuality:String{quality.streamPreset(profile).rawValue}
    var stream:URLSessionDataTask?
    private var lastPacket:TimeInterval=0
    var receiving:Bool{stream != nil && ProcessInfo.processInfo.systemUptime-lastPacket<7}
    private var started:TimeInterval=0
    func stalled(ready:Bool)->Bool{
        guard stream != nil else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        let local=profile=="usb" || profile=="lan"
        // A still desktop sends empty records. A stream with only heartbeats
        // before its first decodable image must also be restarted.
        return ready ? now-max(started,lastPacket) > (local ? 10:17)
                     : now-started > (local ? 14:25)
    }
    var routeName:String{
        switch profile{
        case "usb":return "USB 有线"
        case "lan":return "局域网"
        case "direct":return "P2P 直连"
        default:return "异地中继"
        }
    }
    var decoder:DecoderH264?
    var failed:(()->Void)?
    init(_ pair:Pair,wan:Bool,loopback:Int?=nil,cable:Bool=false)throws {
        let host=loopback != nil ? "127.0.0.1":(wan ? pair.remote ?? "":pair.host)
        guard host.range(of:"^[A-Za-z0-9.-]{1,253}$",options:.regularExpression) != nil,
              pair.pin.count==64, let endpoint=URL(string:"https://\(host):\(loopback ?? 18996)/api") else{throw Problem("配对地址无效")}
        keys.grant=pair.grant
        numericURL=endpoint;url=endpoint;pin=pair.pin;profile=cable ? "usb":wan ? "remote":loopback != nil ? "direct":"lan"
    }
    func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,completionHandler done:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void){
        guard challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust,
              let trust=challenge.protectionSpace.serverTrust,
              let cert=(SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SHA256.hash(data:SecCertificateCopyData(cert) as Data).map({String(format:"%02x",$0)}).joined()==pin
        else{return done(.cancelAuthenticationChallenge,nil)}
        done(.useCredential,URLCredential(trust:trust))
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler done:@escaping(URLRequest?)->Void){done(nil)}
    func request(_ row:Row)throws->URLRequest{
        var r=URLRequest(url:url)
        r.httpMethod="POST"
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        r.setValue("http://127.0.0.1:18995",forHTTPHeaderField:"Origin")
        if !auth.isEmpty{r.setValue("Bearer "+auth,forHTTPHeaderField:"Authorization")}
        r.httpBody=try JSONSerialization.data(withJSONObject:row)
        return r
    }
    @MainActor func exchange(_ row:Row) async throws -> (Int,Row) {
        var req=try request(row)
        let cmd=row["cmd"] as? String ?? ""
        let polling=(cmd=="live" && row["fit"]==nil) || (cmd=="monitor" && row["press"]==nil)
        let locate=profile=="lan" && (cmd=="resume" || cmd=="probe" || polling)
        if locate || (profile=="usb" && polling){req.timeoutInterval=cmd=="resume" ? 3:5}
        if cmd=="probe"{
            // A fresh relay tunnel needs TCP and TLS before the first reply.
            switch profile{
            case "remote":req.timeoutInterval=9
            case "direct":req.timeoutInterval=7
            case "usb":req.timeoutInterval=5
            default:req.timeoutInterval=3
            }
        }
        let bytes:Data,response:URLResponse
        do{(bytes,response)=try await session.data(for:req)}
        catch let error as URLError where locate && !Task.isCancelled{
            guard let other=req.url==numericURL ? discovered:numericURL else{throw error}
            req.url=other
            (bytes,response)=try await session.data(for:req)
            // Only switch after a pinned, authenticated response. Never retry gestures or uploads.
            if (response as? HTTPURLResponse)?.statusCode==200{url=other}
        }
        guard let http=response as? HTTPURLResponse else{throw Problem("没有收到 Mac 响应")}
        if http.statusCode==401{return (401,[:])}
        guard let result=(try? JSONSerialization.jsonObject(with:bytes)) as? Row else{
            throw Problem("服务响应异常（HTTP \(http.statusCode)），请检查连接地址")
        }
        if let e=result["error"] as? String{throw Problem(e)}
        guard http.statusCode==200 else{throw Problem("Mac 拒绝请求（HTTP \(http.statusCode)）")}
        return (http.statusCode,result)
    }
    @MainActor func post(_ row:Row) async throws->Row{
        let original=auth
        let cmd=row["cmd"] as? String ?? ""
        let readOnly=["probe","appState","apps","icons","live","monitor"].contains(cmd) &&
            row["press"]==nil && row["fit"]==nil
        let (status,result):(Int,Row)
        do{(status,result)=try await exchange(row)}
        catch let e as URLError where readOnly && [.networkConnectionLost,.cannotConnectToHost].contains(e.code){
            try await Task.sleep(nanoseconds:180_000_000)
            (status,result)=try await exchange(row)
        }
        if status != 401{return result}
        if cmd=="iosPair"{throw Problem("二维码已使用或过期。已有配对请直接连接，否则在 Mac 重新生成二维码")}
        guard cmd != "resume",let grant=keys.grant,!original.isEmpty else{
            throw Problem("Mac 未接受配对凭据，请确认连接的是原来的 Mac 并重新扫码")
        }
        if auth==original{
            if keys.renewal==nil{
                keys.renewal=Task { @MainActor in
                    defer{keys.renewal=nil}
                    let (_,reply)=try await exchange(["cmd":"resume","grant":grant])
                    guard let fresh=reply["token"] as? String,!fresh.isEmpty else{
                        throw Problem("配对已被替换或过期，请在 Mac 重新生成二维码")
                    }
                    keys.token=fresh
                    return fresh
                }
            }
            _=try await keys.renewal?.value
        }
        try Task.checkCancellation()
        // Never repeat an input, dialog press, app launch or other mutation.
        guard readOnly else{
            throw Problem("连接已恢复，请重新确认刚才的操作")
        }
        let (retry,reply)=try await exchange(row)
        guard retry != 401 else{throw Problem("连接仍未恢复，请返回首页重新连接")}
        return reply
    }
    func stop(){
        stream?.cancel();stream=nil;lastPacket=0;decoder=nil;failed=nil
    }
    func close(){stop();session.invalidateAndCancel();closeTransport?();closeTransport=nil}
    func play(_ id:String,_ stamp:String,_ decoder:DecoderH264,onEnd:@escaping()->Void)throws{
        stop()
        self.decoder=decoder;failed=onEnd
        decoder.sound=sound && id=="@desktop"
        stream=session.dataTask(with:try request(["cmd":"video","originalUI":true,"id":id,"stamp":stamp,"profile":profile,
            "quality":streamQuality,"adaptive":true,"heartbeat":true,"audio":decoder.sound]))
        started=ProcessInfo.processInfo.systemUptime
        stream?.resume()
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data){
        guard dataTask===stream else{return}
        if decoder?.feed(data)==true{lastPacket=ProcessInfo.processInfo.systemUptime}
        else{dataTask.cancel()}
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        guard task===stream else{return}
        let end=failed;stop();end?()
    }
}
