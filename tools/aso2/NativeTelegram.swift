import Foundation

// Transitional native JSON transport. No redirects, no token in argv or logs.
final class NativeTelegramRedirectGuard:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}
enum NativeTelegram {
    static let methods:Set<String>=["getMe","getUpdates","sendMessage","answerCallbackQuery","editMessageText","editMessageCaption","setMyCommands","getFile"]
    static func request(_ input:[String:Any]) -> URLRequest? {
        guard let token=input["token"] as? String,
              token.range(of:#"^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$"#,options:.regularExpression) != nil,
              let method=input["method"] as? String,methods.contains(method),
              let params=input["params"] as? [String:Any],
              let url=URL(string:"https://api.telegram.org/bot"+token+"/"+method),
              let data=try? JSONSerialization.data(withJSONObject:params),data.count<=2_000_000 else {return nil}
        var req=URLRequest(url:url,timeoutInterval:18)
        req.httpMethod="POST";req.httpBody=data
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        return req
    }
    static func decode(_ data:Data,status:Int) -> [String:Any] {
        guard data.count<=2_000_000 else {return ["ok":false,"status":0]}
        if !(200...299).contains(status) {return ["ok":false,"status":status]}
        guard let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              obj["ok"] as? Bool == true,let result=obj["result"] else {return ["ok":false,"status":0]}
        return ["ok":true,"result":result]
    }
    static func output(_ value:[String:Any]) {
        guard var data=try? JSONSerialization.data(withJSONObject:value) else {return}
        data.append(10);FileHandle.standardOutput.write(data)
    }
    static func run() async {
        let conf=URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest=18;conf.timeoutIntervalForResource=22
        conf.httpMaximumConnectionsPerHost=2
        let guarder=NativeTelegramRedirectGuard()
        let session=URLSession(configuration:conf,delegate:guarder,delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        while let line=readLine() {
            guard line.utf8.count<=2_500_000,
                  let input=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any],
                  let req=request(input) else {output(["ok":false,"status":0]);continue}
            do {
                let (data,response)=try await session.data(for:req)
                guard let http=response as? HTTPURLResponse else {output(["ok":false,"status":0]);continue}
                output(decode(data,status:http.statusCode))
            } catch {output(["ok":false,"status":0])}
        }
    }
    static func selftest() -> Bool {
        let token="123456:abcdefghijklmnopqrstuvwxyz"
        let input:[String:Any]=["token":token,"method":"getMe","params":[:]]
        guard let req=request(input),req.url?.host=="api.telegram.org",req.httpMethod=="POST",
              request(["token":token,"method":"../getMe","params":[:]])==nil,
              request(["token":"invalid","method":"getMe","params":[:]])==nil,
              decode(Data(#"{"ok":true,"result":{"username":"test_bot"}}"#.utf8),status:200)["ok"] as? Bool == true,
              decode(Data(),status:429)["status"] as? Int == 429,
              decode(Data("bad".utf8),status:200)["ok"] as? Bool == false else {return false}
        print("ASO2_NATIVE_TELEGRAM_JSON_PASS");return true
    }
}
