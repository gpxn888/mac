import Foundation
import Security
import CryptoKit

typealias Row = [String:Any]
struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ s:String){errorDescription=s}
}
struct Pair: Codable {
    let host:String, remote:String?, pin:String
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
final class Link:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    let url:URL, pin:String, profile:String
    var auth=""
    lazy var session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.httpShouldSetCookies=false
        config.timeoutIntervalForRequest=12
        return URLSession(configuration:config,delegate:self,delegateQueue:.main)
    }()
    var stream:URLSessionDataTask?
    var decoder:DecoderH264?
    var failed:(()->Void)?
    init(_ pair:Pair,wan:Bool,loopback:Int?=nil)throws {
        let host=loopback != nil ? "127.0.0.1":(wan ? pair.remote ?? "":pair.host)
        guard host.range(of:"^[A-Za-z0-9.-]{1,253}$",options:.regularExpression) != nil,
              pair.pin.count==64, let endpoint=URL(string:"https://\(host):\(loopback ?? 18996)/api") else{throw Problem("配对地址无效")}
        url=endpoint;pin=pair.pin;profile=loopback != nil ? "direct":(wan ? "remote":"lan")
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
    func post(_ row:Row) async throws->Row{
        let (bytes,response)=try await session.data(for:request(row))
        guard (response as? HTTPURLResponse)?.statusCode==200,
              let result=try JSONSerialization.jsonObject(with:bytes) as? Row else{throw Problem("会话失效，请重新连接或扫码")}
        if let e=result["error"] as? String{throw Problem(e)}
        return result
    }
    func stop(){
        stream?.cancel();stream=nil;decoder=nil;failed=nil
    }
    func close(){stop();session.invalidateAndCancel()}
    func play(_ id:String,_ stamp:String,_ decoder:DecoderH264,onEnd:@escaping()->Void)throws{
        stop()
        self.decoder=decoder;failed=onEnd
        stream=session.dataTask(with:try request(["cmd":"video","id":id,"stamp":stamp,"profile":profile]))
        stream?.resume()
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data){
        if dataTask===stream,decoder?.feed(data) != true {dataTask.cancel()}
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        guard task===stream else{return}
        let end=failed;stop();end?()
    }
}
