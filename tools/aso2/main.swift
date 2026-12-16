import AppKit
import CoreGraphics
import CryptoKit
import IOKit.pwr_mgt
import ServiceManagement
import Foundation


final class AIModelNoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}
enum AIModelCatalog {
    enum Failure:Error {case invalid,network,http(Int),tooManyPages}
    static func validID(_ value:String)->Bool {
        value.range(of:#"^[A-Za-z0-9._-]{1,100}$"#,options:.regularExpression) != nil
    }
    static func parse(_ object:[String:Any],provider:String)->([String],String?) {
        if provider=="openai" {
            let rows=object["data"] as? [[String:Any]] ?? []
            let ids=rows.compactMap{$0["id"] as? String}.filter{ id in
                let lower=id.lowercased()
                return validID(id) && (lower.hasPrefix("gpt-") || lower.hasPrefix("chatgpt-") || lower.range(of:#"^o[0-9]"#,options:.regularExpression) != nil || lower.hasPrefix("ft:gpt-")) &&
                    !["embedding","transcribe","whisper","tts","realtime","audio","image","moderation","search","computer-use","instruct","deprecated"].contains(where:{lower.contains($0)})
            }
            return (ids,nil)
        }
        let rows=object["models"] as? [[String:Any]] ?? []
        let ids=rows.compactMap{ row -> String? in
            guard (row["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent"),
                  (row["outputTokenLimit"] as? Int ?? 1)>0,
                  let name=row["name"] as? String,name.hasPrefix("models/") else {return nil}
            let id=String(name.dropFirst(7)),lower=id.lowercased()
            guard validID(id),!["embedding","tts","image","audio","native-audio","robotics","veo","deprecated"].contains(where:{lower.contains($0)}) else {return nil}
            return id
        }
        return (ids,object["nextPageToken"] as? String)
    }
    static func fetch(provider:String,key:String) async throws -> [String] {
        let cfg=URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest=15;cfg.timeoutIntervalForResource=25
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session=URLSession(configuration:cfg,delegate:AIModelNoRedirect(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        var page:String?=nil,all=Set<String>(),seen=Set<String>()
        for _ in 0..<20 {
            let address=provider=="openai" ? "https://api.openai.com/v1/models" : "https://generativelanguage.googleapis.com/v1beta/models"
            guard var components=URLComponents(string:address) else {throw Failure.invalid}
            if provider=="gemini" {
                var query=[URLQueryItem(name:"pageSize",value:"100")]
                if let page=page {query.append(URLQueryItem(name:"pageToken",value:page))}
                components.queryItems=query
            }
            guard let url=components.url else {throw Failure.invalid}
            var request=URLRequest(url:url)
            if provider=="openai" {request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")}
            else {request.setValue(key,forHTTPHeaderField:"x-goog-api-key")}
            let (data,response)=try await session.data(for:request)
            guard let http=response as? HTTPURLResponse else {throw Failure.network}
            guard (200...299).contains(http.statusCode) else {throw Failure.http(http.statusCode)}
            guard data.count<=4_000_000,let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  object[provider=="openai" ? "data":"models"] is [[String:Any]] else {throw Failure.invalid}
            let (ids,next)=parse(object,provider:provider)
            all.formUnion(ids)
            guard let next=next,!next.isEmpty else {return all.sorted{$0.localizedStandardCompare($1) == .orderedAscending}}
            guard seen.insert(next).inserted else {throw Failure.invalid}
            page=next
        }
        throw Failure.tooManyPages
    }
    static func selftest()->Bool {
        let open:[String:Any]=["data":[["id":"gpt-future"],["id":"o4-mini"],["id":"gpt-image-2"],["id":"text-embedding-3-small"],["id":"../bad"]]]
        let gem:[String:Any]=["models":[["name":"models/gemini-future","supportedGenerationMethods":["generateContent"]],["name":"models/embed","supportedGenerationMethods":["embedContent"]]],"nextPageToken":"next"]
        let p=parse(gem,provider:"gemini")
        return parse(open,provider:"openai").0==["gpt-future","o4-mini"] && p.0==["gemini-future"] && p.1=="next"
    }
}

// A flipped document view keeps the compact dashboard anchored to the top when scrolled.
final class DashboardDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let fm = FileManager.default
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ASO2", isDirectory: true)
    private var window: NSWindow!
    private let accent = NSColor(calibratedRed:0.73,green:0.61,blue:1,alpha:1)
    private let canvas = NSColor(calibratedRed:21/255.0,green:23/255.0,blue:30/255.0,alpha:1)
    private let surfaceColor = NSColor(calibratedRed:36/255.0,green:40/255.0,blue:51/255.0,alpha:1)
    private let pageHost=NSView()
    private var pages:[String:NSView]=[:]
    private var navButtons:[String:NSButton]=[:]
    private var currentPage="home"
    private let homeConnection=NSTextField(labelWithString:"Đang kết nối Telegram…")
    private let homeVersion=NSTextField(labelWithString:"Launcher: —")
    private let homeBot=NSTextField(wrappingLabelWithString:"Chưa kết nối")
    private let homeScreen=NSTextField(labelWithString:"Đang kiểm tra")
    private let homeActivity=NSTextField(wrappingLabelWithString:"Sẵn sàng")
    private let homeUptime=NSTextField(labelWithString:"")
    private let homeReady=NSTextField(labelWithString:"Đang khởi động")
    private let awakeChoice=NSPopUpButton()
    private let awakeDetail=NSTextField(labelWithString:"Tắt")
    private let liveButton=NSButton()
    private let openedAt=Date()
    private var activeLauncherVersion=""
    private let advancedStatus = NSTextField(wrappingLabelWithString: "Sẵn sàng.")
    private let downloadsSwitch = NSSwitch()
    private var item: NSStatusItem!
    private let server = NSTextField(string: "")
    private let key = NSSecureTextField(string: "")
    private let watch = NSTextField(string: "")
    private let token = NSSecureTextField(string: "")
    private let ownerLabel = NSTextField(labelWithString: "Chưa ghép đôi")
    private let status = NSTextField(wrappingLabelWithString: "Sẵn sàng · chưa phát màn hình")
    private let resolution = NSPopUpButton()
    private let rate = NSPopUpButton()
    private let duration = NSPopUpButton()
    private let encoder = NSPopUpButton()
    private let login = NSButton(checkboxWithTitle: "Mở cùng hệ thống", target: nil, action: nil)
    private let hidden = NSButton(checkboxWithTitle: "Ẩn cửa sổ khi mở ứng dụng", target: nil, action: nil)
    private let menuBarVisible = NSSwitch()
    private let aiProvider=NSPopUpButton()
    private let openAIKey=NSSecureTextField(string:"")
    private let geminiKey=NSSecureTextField(string:"")
    private let openAIModel=NSPopUpButton()
    private let geminiModel=NSPopUpButton()
    private let openAIListStatus=NSTextField(wrappingLabelWithString:"Chưa tải danh sách.")
    private let geminiListStatus=NSTextField(wrappingLabelWithString:"Chưa tải danh sách.")
    private var modelRefreshGeneration:[String:Int]=[:]
    private var modelRefreshTasks:[String:Task<Void,Never>]=[:]
    private var modelRefreshAt=Date.distantPast
    private var catalogKeys:[String:String]=[:]
    private var catalogIDs:[String:Set<String>]=[:]
    private var botRetryAt=Date.distantPast
    private let aiStatus=NSTextField(wrappingLabelWithString:"AI đang tắt.")
    private let remote = NSButton(checkboxWithTitle: "Cho phép điều khiển qua bot Telegram riêng", target: nil, action: nil)
    private let screenPermission = NSTextField(wrappingLabelWithString: "Quyền ghi màn hình: đang kiểm tra")
    private var lastScreenPermission: Bool?
    private let mediaConsent = NSSwitch()
    private let autoScreenshot=NSSwitch()
    private let autoDelay=NSPopUpButton()
    private let autoRemoteDelay=NSSwitch()
    private var autoDelayButtons:[NSButton]=[]
    private func refreshAutoDelayGrid() {
        let selected=selectedInt(autoDelay,fallback:30)
        for b in autoDelayButtons {b.bezelColor=b.tag==selected ? accent : nil;b.state=b.tag==selected ? .on : .off}
    }
    private func autoDelayGrid()->NSStackView {
        autoDelayButtons=Self.autoDelays.map {n in
            let b=dashboardButton(n<60 ? "\(n) giây":"\(n/60) phút",#selector(selectAutoDelay(_:)))
            b.tag=n;return b
        }
        let rows=stride(from:0,to:autoDelayButtons.count,by:4).map {i in
            horizontal(Array(autoDelayButtons[i..<min(i+4,autoDelayButtons.count)]),equal:true)
        }
        refreshAutoDelayGrid()
        return vertical(rows,spacing:6)
    }
    @objc private func selectAutoDelay(_ sender:NSButton) {
        guard Self.autoDelays.contains(sender.tag) else{return}
        if let item=autoDelay.itemArray.first(where:{($0.representedObject as? String)==String(sender.tag)}) {autoDelay.select(item)}
        refreshAutoDelayGrid()
    }
    private func autoTelegramPanel(_ uid:Int64, messageID:Int?=nil, notice:String="") {
        let d=autoConfig(),delay=d["delay"] as? Int ?? 30
        let enabled=autoEnabled(d) && autoScreenshot.state == .on && mediaConsent.state == .on
        let label=delay<60 ? "\(delay) giây":"\(delay/60) phút"
        let remoteEdit=enabled && d["remoteDelay"] as? Bool == true
        var rows=[[[String:String]]]()
        if remoteEdit {
            for i in stride(from:0,to:Self.autoDelays.count,by:3) {
                rows.append(Self.autoDelays[i..<min(i+3,Self.autoDelays.count)].map{n in
                    ["text":(n==delay ? "✓ ":"")+(n<60 ? "\(n)s":"\(n/60)p"),"callback_data":"a2auto:"+String(n)]
                })
            }
        }
        rows.append([["text":"Tắt ảnh tự động","callback_data":"a2auto:off"]])
        rows.append([["text":"↻ Làm mới","callback_data":"a2auto:status"]])
        let text="Tự gửi ảnh khi khởi động / thức dậy\nTrạng thái: "+(enabled ? "Bật":"Tắt / chưa xác nhận")+"\nThời gian chờ: "+label+(autoPending != nil ? "\nĐang chờ gửi ảnh.":"")+(remoteEdit ? "\nChọn thời gian cho lần tiếp theo.":"\nBật quyền đổi thời gian từ Telegram trong Cài đặt ASO2 trên Mac.")
        var params:[String:Any]=["chat_id":uid,"text":text+(notice.isEmpty ? "":"\n"+notice),"reply_markup":["inline_keyboard":rows]]
        if let id=messageID,id>0 {params["_aso2_edit_message"]=id}
        botAPI("sendMessage",params:params){_ in}
    }
    private let autoScreenshotStatus=NSTextField(wrappingLabelWithString:"Tự gửi ảnh: tắt.")
    private var autoPending:(owner:Int64,kind:String,id:String,expires:Date,due:Date?)?
    private var autoCaptureUntil=Date.distantPast
    private static let autoDelays=[5,10,15,30,60,120,300,600,1200,1800,3600]
    private static func autoExpiry(_ delay:Int)->TimeInterval {Double(delay+600)}
    static func autoDelaySelftest()->Bool {autoDelays.contains(3600) && autoDelays.allSatisfy{autoExpiry($0)>Double($0)} && autoExpiry(3600)==4200}
    private func autoBinding()->String {SHA256.hash(data:Data(botToken.utf8)).map{String(format:"%02x",$0)}.joined()}
    private func autoConfig()->[String:Any] {read(root.appendingPathComponent("auto-capture.json"))}
    private func autoEnabled(_ d:[String:Any])->Bool {
        guard let owner=botOwner else{return false}
        return d["enabled"] as? Bool == true && (d["owner"] as? NSNumber)?.int64Value==owner &&
            d["binding"] as? String==autoBinding() && Self.autoDelays.contains(d["delay"] as? Int ?? 0) &&
            UUID(uuidString:d["id"] as? String ?? "") != nil
    }
    private func autoDesktopReady()->Bool {
        guard CGPreflightScreenCaptureAccess(),let session=CGSessionCopyCurrentDictionary() as? [String:Any] else{return false}
        return session[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session[kCGSessionLoginDoneKey as String] as? Bool == true &&
            session["CGSSessionScreenIsLocked"] as? Bool != true &&
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.loginwindow"
    }
    private func loadAutoCapture() {
        let d=autoConfig()
        fill(autoDelay,Self.autoDelays.map{($0<60 ? "\($0) giây":"\($0/60) phút",String($0))},selected:String(d["delay"] as? Int ?? 30))
        autoScreenshot.state=(d.isEmpty || autoEnabled(d)) ? .on : .off
        autoScreenshot.target=self;autoScreenshot.action=#selector(saveAutoCapture)
        autoDelay.target=self;autoDelay.action=#selector(saveAutoCapture)
        autoRemoteDelay.state=(autoEnabled(d) && d["remoteDelay"] as? Bool == true) ? .on : .off
        autoRemoteDelay.target=self;autoRemoteDelay.action=#selector(saveAutoRemoteDelay)
        refreshAutoDelayGrid()
        autoScreenshotStatus.stringValue=autoEnabled(d) ? "Bật · một ảnh sau khởi động hoặc thức dậy." : (d.isEmpty ? "Mặc định chọn Bật · cần xác nhận quyền trên Mac trước khi tự gửi." : "Tự gửi ảnh: tắt.")
    }
    @objc private func saveAutoRemoteDelay() {
        var d=autoConfig()
        guard autoEnabled(d), autoScreenshot.state == .on, remote.state == .on, mediaConsent.state == .on else {
            autoRemoteDelay.state = .off
            autoScreenshotStatus.stringValue="Bật và xác nhận tự gửi ảnh trên Mac trước khi cho phép đổi thời gian từ Telegram."
            return
        }
        d["remoteDelay"]=autoRemoteDelay.state == .on
        do {
            try write(d,"auto-capture.json")
            autoScreenshotStatus.stringValue=autoRemoteDelay.state == .on ? "Đã lưu quyền đổi thời gian từ Telegram." : "Đã tắt quyền đổi thời gian từ Telegram."
        } catch {loadAutoCapture();autoScreenshotStatus.stringValue="Không lưu được quyền đổi thời gian."}
    }
    @objc private func disableAutoCapture() {
        autoScreenshot.state = .off
        autoRemoteDelay.state = .off
        cancelAutoCapture()
        do {
            try write(["enabled":false,"delay":selectedInt(autoDelay,fallback:30)],"auto-capture.json")
            autoScreenshotStatus.stringValue="Đã tắt ảnh tự động và hủy lịch đang chờ."
        } catch {autoScreenshotStatus.stringValue="Đã dừng phiên hiện tại; không lưu được trạng thái tắt. Kiểm tra cài đặt trước lần mở lại."}
    }
    @objc private func saveAutoCapture() {
        let enabled=autoScreenshot.state == .on
        if !enabled {disableAutoCapture();return}
        if enabled {
            guard remote.state == .on,mediaConsent.state == .on,botOwner != nil,validToken(botToken) else {
                autoScreenshot.state = .off;autoScreenshotStatus.stringValue="Ghép đôi bot và bật chia sẻ màn hình trước.";return
            }
            if !autoEnabled(autoConfig()) {
                let alert=NSAlert();alert.messageText="Cho phép tự động gửi ảnh màn hình?"
                alert.informativeText="Một ảnh sẽ được gửi tới chủ bot đã ghép đôi sau khi ASO2 khởi động hoặc Mac thức dậy, nếu phiên máy đang mở khóa. Có chỉ báo trên thanh menu; có thể tắt tại đây."
                alert.addButton(withTitle:"Cho phép");alert.addButton(withTitle:"Hủy")
                guard alert.runModal() == .alertFirstButtonReturn else{disableAutoCapture();return}
            }
        }
        do {
            try write(["enabled":enabled,"owner":botOwner ?? 0,"binding":autoBinding(),"delay":selectedInt(autoDelay,fallback:30),"id":UUID().uuidString,"remoteDelay":autoRemoteDelay.state == .on],"auto-capture.json")
            cancelAutoCapture()
            autoScreenshotStatus.stringValue=enabled ? "Đã bật cho lần khởi động/thức dậy tiếp theo." : "Tự gửi ảnh: tắt."
        } catch {loadAutoCapture();autoScreenshotStatus.stringValue="Không lưu được tùy chọn tự gửi ảnh."}
    }
    private func cancelAutoCapture() {
        autoPending=nil;autoCaptureUntil = .distantPast
        if let folder=botFolder {
            for name in ["auto-request.json","auto-ready.json"] {try? fm.removeItem(at:folder.appendingPathComponent(name))}
        }
    }
    private func scheduleAutoCapture(_ kind:String) {
        let d=autoConfig()
        guard autoEnabled(d),autoScreenshot.state == .on,mediaConsent.state == .on,let owner=botOwner,let id=d["id"] as? String else{return}
        cancelAutoCapture()
        autoPending=(owner,kind,id,Date().addingTimeInterval(Self.autoExpiry(d["delay"] as? Int ?? 30)),nil)
    }
    private func tickAutoCapture(_ folder:URL,sharing:Bool) {
        let d=autoConfig(),now=Date()
        guard autoEnabled(d),autoScreenshot.state == .on,remote.state == .on,mediaConsent.state == .on,!quitting,!updateBusy else{cancelAutoCapture();return}
        if now<autoCaptureUntil {
            let ready=folder.appendingPathComponent("auto-ready.json")
            if autoDesktopReady(),let id=d["id"] as? String {
                let data=try? JSONSerialization.data(withJSONObject:["id":id,"time":now.timeIntervalSince1970])
                if let data=data {try? data.write(to:ready,options:.atomic)}
            } else {try? fm.removeItem(at:ready)}
        } else {try? fm.removeItem(at:folder.appendingPathComponent("auto-ready.json"))}
        guard var pending=autoPending else{return}
        guard pending.owner==botOwner,pending.id==d["id"] as? String,now<pending.expires else{cancelAutoCapture();return}
        guard botReady else{pending.due=nil;autoPending=pending;return}
        if pending.due==nil {
            pending.due=now.addingTimeInterval(Double(d["delay"] as? Int ?? 30));autoPending=pending
            autoScreenshotStatus.stringValue="Đã hẹn gửi một ảnh sau khi bot sẵn sàng."
            return
        }
        guard let due=pending.due,now>=due else{return}
        autoPending=nil
        guard !sharing,process?.isRunning != true,autoDesktopReady() else {
            autoScreenshotStatus.stringValue="Đã bỏ qua ảnh tự động: màn hình chưa sẵn sàng hoặc đang Live.";return
        }
        do {
            let ready=try JSONSerialization.data(withJSONObject:["id":pending.id,"time":now.timeIntervalSince1970])
            try ready.write(to:folder.appendingPathComponent("auto-ready.json"),options:.atomic)
            let request=try JSONSerialization.data(withJSONObject:["id":pending.id,"owner":pending.owner,"kind":pending.kind,"expires":now.addingTimeInterval(20).timeIntervalSince1970])
            try request.write(to:folder.appendingPathComponent("auto-request.json"),options:.atomic)
            autoCaptureUntil=now.addingTimeInterval(45)
            autoScreenshotStatus.stringValue="Đã yêu cầu tự gửi một ảnh."
        } catch {cancelAutoCapture();autoScreenshotStatus.stringValue="Không xếp được yêu cầu tự chụp."}
    }
    private let appsStatus = NSTextField(wrappingLabelWithString: "Mở app từ xa: chưa chọn ứng dụng")
    private var appActions: [String:(URL,String,Date)] = [:]
    private var runningActions: [String:(NSRunningApplication,Date,Bool)] = [:]
    private let fileStatus = NSTextField(wrappingLabelWithString: "Chia sẻ file: tắt")
    private let mediaStatus = NSTextField(wrappingLabelWithString: "Chia sẻ ảnh/video: tắt")
    private var displayAssertion: IOPMAssertionID?
    private var displayDeadline: TimeInterval?
    private var updateProcess: Process?
    private var pendingUpdateOwner: Int64?
    private var pendingUpdateSince = Date.distantPast
    private var updateBusy: Bool { pendingUpdateOwner != nil || updateProcess?.isRunning == true }
    private let updateActions: Set<String> = ["/update","/updateaso","/updateaso2","/install"]
    private var config: [String: Any] = [:]
    private var process: Process?
    private var session: URL?
    private var timer: Timer?
    private var lastEvent = ""
    private var botToken = ""
    private var botOwner: Int64?
    private var pairCode = ""
    private var botGeneration = 0
    private var offset: Int64 = 0
    private var botBusy = false
    private var botActive = false
    private var botReady = false
    private var botUsername = ""
    private let botConnection = NSTextField(wrappingLabelWithString: "Bot chưa kết nối.")
    private var pairExpiry = Date.distantPast
    private var botProcess: Process?
    private var botFolder: URL?
    private var lastBotState = ""
    private var stopping = false
    private var stopStarted: Date?
    private var activeRTMPHeight=720
    private var activeRTMPFPS=15
    private var activeRTMPDuration=0
    private var activeRTMPEncoder="sw"
    private var activeRTMPTest=false
    private var activeRTMPDeadline:TimeInterval?
    private var pendingRTMPChange:(owner:Int64,token:String,height:Int,fps:Int,duration:Int,encoder:String,deadline:TimeInterval?)?
    private static func rtmpSessionID(_ folder:URL)->String {
        String(folder.lastPathComponent.dropFirst("session-".count)).replacingOccurrences(of:"-",with:"").lowercased()
    }
    private static func rtmpKeyboard(link:String,sessionID:String,height:Int,fps:Int,quality:Bool)->[[[String:String]]] {
        var rows=[[[String:String]]]()
        if !link.isEmpty {rows.append([["text":"Mở kênh LIVE","url":link]])}
        func button(_ text:String,_ action:String)->[String:String] {
            ["text":text,"callback_data":"a2rt:"+sessionID+":"+action]
        }
        if quality {
            rows.append([480,720,1080].map{button(($0==height ? "✓ " : "")+String($0)+"p","p"+String($0))})
            rows.append([15,30,60].map{button(($0==fps ? "✓ " : "")+String($0)+" FPS","fps"+String($0))})
        }
        rows.append([button("Dừng Live","stop")])
        return rows
    }
    private func liveRTMPKeyboard(_ folder:URL)->[[[String:String]]] {
        let link=trim(watch.stringValue)
        return Self.rtmpKeyboard(link:validWatch(link) ? link : "",sessionID:Self.rtmpSessionID(folder),height:activeRTMPHeight,fps:activeRTMPFPS,quality:!activeRTMPTest)
    }
    static func rtmpKeyboardSelftest()->Bool {
        let sid=String(repeating:"a",count:32)
        let rows=rtmpKeyboard(link:"https://t.me/c/1/2",sessionID:sid,height:720,fps:30,quality:true)
        let test=rtmpKeyboard(link:"",sessionID:sid,height:720,fps:30,quality:false)
        return rows.count==4 && rows[0][0]["url"]=="https://t.me/c/1/2" &&
            rows[1][1]["text"]=="✓ 720p" && rows[2][1]["text"]=="✓ 30 FPS" &&
            rows[3][0]["callback_data"]=="a2rt:"+sid+":stop" &&
            test.count==1 && test[0][0]["text"]=="Dừng Live"
    }
    private let updateStatus = NSTextField(wrappingLabelWithString: "Cập nhật: sẵn sàng")
    private var quitting = false
    private var lifecycleNotices: [[String:Any]] = []
    private var lastWakeNotice = Date.distantPast

    private func read(_ url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }
    private func write(_ obj: [String: Any], _ name: String) throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let url = root.appendingPathComponent(name)
        let temp = root.appendingPathComponent(".tmp-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) }
        else { try fm.moveItem(at: temp, to: url) }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func button(_ title: String, _ action: Selector) -> NSButton { NSButton(title: title, target: self, action: action) }
    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }
    private func row(_ title: String, _ control: NSView) -> NSStackView {
        let l = label(title); l.widthAnchor.constraint(equalToConstant: 126).isActive = true
        let r = NSStackView(views: [l, control]); r.orientation = .horizontal; r.alignment = .centerY; r.spacing = 10
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return r
    }
    private func textMatch(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
    private func validServer(_ value: String) -> Bool {
        guard let u = URLComponents(string: value), let host = u.host, u.scheme == "rtmps", u.user == nil, u.password == nil, u.query == nil, u.fragment == nil, u.port == nil || u.port == 443 else { return false }
        return textMatch(host, #"^[a-z0-9-]+\.rtmp\.t\.me$"#) && (u.path == "/s" || u.path == "/s/")
    }
    private func validWatch(_ value: String) -> Bool { value.isEmpty || textMatch(value, #"^https://t\.me/c/[1-9][0-9]{0,19}/[1-9][0-9]{0,19}$"#) }
    private func validToken(_ value: String) -> Bool { textMatch(value, #"^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$"#) }
    private func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func setStatus(_ s: String) {
        status.stringValue = s
        advancedStatus.stringValue = s
        homeActivity.stringValue = s
        item?.button?.title = process != nil && !stopping ? "● ASO2" : "ASO2"
    }
    private func selectedInt(_ p: NSPopUpButton, fallback: Int) -> Int { Int(p.selectedItem?.representedObject as? String ?? "") ?? fallback }
    private func selectedModel(_ popup:NSPopUpButton)->String {
        popup.selectedItem?.representedObject as? String ?? ""
    }
    private func setModelChoices(_ popup:NSPopUpButton,ids:[String],saved:String) {
        var values=[("Chọn model…","")]
        values += ids.map{($0,$0)}
        fill(popup,values,selected:ids.contains(saved) ? saved : "")
        popup.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    }
    private var sessionTask:Process?
    private func loadAISettings() {
        let d=read(root.appendingPathComponent("ai-chat.json"))
        let saved=d["provider"] as? String ?? "off"
        fill(aiProvider,[("Tắt","off"),("ChatGPT · gói đăng nhập","chatgpt"),("Gemini · Antigravity","gemini_cli")],selected:["chatgpt","gemini_cli"].contains(saved) ? saved:"off")
        setModelChoices(geminiModel,ids:[],saved:"")
        setModelChoices(openAIModel,ids:[],saved:"")
        aiStatus.stringValue="Đăng nhập tài khoản để dùng hạn mức gói hiện tại."
    }
    private func sessionCommand(_ action:String,done:@escaping ([String:Any])->Void) {
        guard sessionTask==nil,let exe=Bundle.main.resourceURL?.appendingPathComponent("engine/RTMPEngine") else {return}
        let p=Process(),pipe=Pipe()
        p.executableURL=exe;p.arguments=["chatgpt-session",root.path,action]
        p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
        p.terminationHandler={ [weak self] _ in
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            let result=(try? JSONSerialization.jsonObject(with:data) as? [String:Any]) ?? [:]
            DispatchQueue.main.async {self?.sessionTask=nil;done(result)}
        }
        do {try p.run();sessionTask=p}
        catch {aiStatus.stringValue="Không mở được module đăng nhập."}
    }
    @objc private func signInChatGPT() {
        aiStatus.stringValue="Hoàn tất đăng nhập và cấp quyền trong trình duyệt."
        sessionCommand("login"){[weak self] result in
            guard let self=self else {return}
            if result["ok"] as? Bool == true {self.aiStatus.stringValue="Đã đăng nhập. Chọn model rồi lưu.";self.refreshAIModels()}
            else {self.aiStatus.stringValue=result["message"] as? String ?? "Đăng nhập chưa thành công."}
        }
    }
    private var geminiTask:Process?
    @objc private func openGeminiSetup() {
        let path=fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy")
        let alert=NSAlert()
        alert.messageText="Kết nối Gemini qua Antigravity"
        if fm.isExecutableFile(atPath:path.path) {
            alert.informativeText="Mở Terminal trên Mac và chạy ~/.local/bin/agy login để đăng nhập Google. Sau đó quay lại ASO2, tải danh sách model. Không nhập API key."
            alert.addButton(withTitle:"Mở Terminal")
            alert.addButton(withTitle:"Đóng")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app"),configuration:NSWorkspace.OpenConfiguration()){_,_ in}
            }
        } else {
            alert.informativeText="Cần cài Antigravity CLI chính thức của Google. Sau khi cài, chạy ~/.local/bin/agy login và tải danh sách model."
            alert.addButton(withTitle:"Trang cài đặt Google")
            alert.addButton(withTitle:"Đóng")
            if alert.runModal() == .alertFirstButtonReturn,let url=URL(string:"https://antigravity.google/docs/getting-started/?tab=cli"){NSWorkspace.shared.open(url)}
        }
    }
    private func refreshGeminiModels() {
        guard geminiTask==nil,let exe=Bundle.main.resourceURL?.appendingPathComponent("engine/RTMPEngine") else{return}
        let previous=selectedModel(geminiModel)
        let p=Process(),pipe=Pipe()
        p.executableURL=exe;p.arguments=["gemini-models"];p.standardOutput=pipe;p.standardError=FileHandle.nullDevice;p.standardInput=FileHandle.nullDevice
        geminiListStatus.stringValue="Đang kiểm tra tài khoản Google…"
        p.terminationHandler={ [weak self] _ in
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            let result=(try? JSONSerialization.jsonObject(with:data) as? [String:Any]) ?? [:]
            DispatchQueue.main.async {
                guard let self=self else{return}
                self.geminiTask=nil
                let rows=result["models"] as? [[String:Any]] ?? []
                let ids=rows.compactMap{$0["id"] as? String}.filter{AIModelCatalog.validID($0)}
                self.catalogIDs["gemini"]=Set(ids)
                let old=self.read(self.root.appendingPathComponent("ai-chat.json"))
                self.setModelChoices(self.geminiModel,ids:ids,saved:previous.isEmpty ? old["gemini_model"] as? String ?? "" : previous)
                self.geminiListStatus.stringValue=result["ok"] as? Bool == true ? "\(ids.count) model · Antigravity" : (result["message"] as? String ?? "Chưa kết nối Gemini.")
            }
        }
        do {try p.run();geminiTask=p}
        catch {geminiListStatus.stringValue="Không kiểm tra được Antigravity."}
    }
    @objc private func refreshAIModels() {
        modelRefreshAt=Date()
        refreshGeminiModels()
        guard sessionTask==nil else {return}
        let previous=selectedModel(openAIModel)
        sessionCommand("models"){[weak self] result in
            guard let self=self else {return}
            let rows=result["models"] as? [[String:Any]] ?? []
            let ids=rows.compactMap{$0["id"] as? String}.filter{AIModelCatalog.validID($0)}
            self.catalogIDs["openai"]=Set(ids)
            let old=self.read(self.root.appendingPathComponent("ai-chat.json"))
            let preferred=previous.isEmpty ? old["openai_model"] as? String ?? "" : previous
            self.setModelChoices(self.openAIModel,ids:ids,saved:preferred)
            self.openAIListStatus.stringValue=result["ok"] as? Bool == true ? "\(ids.count) model · "+(result["email"] as? String ?? "ChatGPT") : (result["message"] as? String ?? "Chưa đăng nhập.")
        }
    }
    @objc private func saveAISettings() {
        let provider=aiProvider.selectedItem?.representedObject as? String ?? "off",model=selectedModel(openAIModel),gmodel=selectedModel(geminiModel)
        guard provider=="off" || (provider=="chatgpt" && catalogIDs["openai"]?.contains(model)==true) || (provider=="gemini_cli" && catalogIDs["gemini"]?.contains(gmodel)==true) else {aiStatus.stringValue="Đăng nhập và chọn model trước.";return}
        let old=read(root.appendingPathComponent("ai-chat.json"))
        do {try write(["provider":provider,"openai_model":model.isEmpty ? old["openai_model"] as? String ?? "" : model,"gemini_model":gmodel.isEmpty ? old["gemini_model"] as? String ?? "" : gmodel],"ai-chat.json");aiStatus.stringValue=provider=="off" ? "Đã tắt AI." : "Đã lưu AI theo tài khoản."}
        catch {aiStatus.stringValue="Không lưu được cài đặt AI."}
    }
    @objc private func clearAISettings() {
        guard sessionTask==nil else {return}
        do {try write(["provider":"off"],"ai-chat.json")}
        catch {aiStatus.stringValue="Không tắt được AI.";return}
        sessionCommand("logout"){[weak self] result in
            self?.loadAISettings()
            self?.aiStatus.stringValue=result["revoked"] as? Bool == true ? "Đã đăng xuất." : "Đã tắt AI; chưa xác nhận thu hồi phiên từ xa."
        }
    }
    private func fill(_ popup: NSPopUpButton, _ values: [(String,String)], selected: String) {
        popup.removeAllItems()
        for (title, value) in values {
            popup.addItem(withTitle: title); popup.lastItem?.representedObject = value
            if value == selected { popup.select(popup.lastItem) }
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        config = read(root.appendingPathComponent("settings.json"))
        let stream = read(root.appendingPathComponent("rtmp.json"))
        server.stringValue = stream["server"] as? String ?? ""
        key.placeholderString = stream["key"] == nil ? "Stream Key Telegram" : "Đã lưu · để trống để giữ khóa cũ"
        watch.stringValue = stream["watch"] as? String ?? ""
        hidden.state = (config["hidden"] as? Bool == true) ? .on : .off
        menuBarVisible.state = Self.menuBarPreference(config) ? .on : .off
        menuBarVisible.target=self;menuBarVisible.action=#selector(changeMenuBarVisibility)
        loadAISettings()
        remote.state = (config["remote"] as? Bool == true) ? .on : .off
        mediaConsent.state = read(root.appendingPathComponent("media-consent.json"))["enabled"] as? Bool == true ? .on : .off
        mediaConsent.target = self; mediaConsent.action = #selector(changeMediaConsent)
        botToken = config["token"] as? String ?? ""
        botOwner = (config["owner"] as? NSNumber)?.int64Value
        loadAutoCapture()
        token.placeholderString = botToken.isEmpty ? "Token bot riêng (tùy chọn)" : "Đã lưu · để trống để giữ token cũ"
        fill(resolution, [("480p","480"),("720p","720"),("1080p","1080")], selected: String(config["height"] as? Int ?? 720))
        fill(rate, [("15 FPS","15"),("30 FPS","30"),("60 FPS","60")], selected: String(config["fps"] as? Int ?? 15))
        fill(duration, [("Không giới hạn","0")] + [1,2,5,10,15,30,60,240,1440].map { ("\($0) phút", String($0*60)) }, selected: String(config["duration"] as? Int ?? 0))
        fill(encoder, [("CPU · libx264","sw"),("GPU · VideoToolbox","hw")], selected: config["encoder"] as? String ?? "sw")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        login.target = self; login.action = #selector(changeLogin)
        hidden.target = self; hidden.action = #selector(savePreferences)
        remote.target = self; remote.action = #selector(savePreferences)
        buildMainMenu(); buildWindow(); buildMenu()
        refreshScreenPermission()
        refreshFileSharing()
        refreshAppSharing()
        updatePairLabel()
        let pollTimer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in self?.tick() }
        timer = pollTimer
        RunLoop.main.add(pollTimer, forMode: .common)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(macDidWake(_:)),name:NSWorkspace.didWakeNotification,object:nil)
        if remote.state == .on {
            queueLifecycleNotice("launch")
            startBot()
        }
        if hidden.state == .on { applyBackgroundActivationPolicy() }
        else { showWindow() }
        writeInstallReceipt()
    }
    private func writeInstallReceipt() {
        let args=CommandLine.arguments
        guard let index=args.firstIndex(of:"--aso2-install-receipt"),index+1<args.count else {return}
        let nonce=args[index+1]
        guard UUID(uuidString:nonce) != nil else {return}
        try? write(["nonce":nonce,"pid":Int(ProcessInfo.processInfo.processIdentifier),"version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "","path":Bundle.main.bundleURL.resolvingSymlinksInPath().path,"screenPermission":CGPreflightScreenCaptureAccess()],"install-receipt.json")
    }
    // Native controls are kept alive; the advanced panel owns its fields separately.
    private func heading(_ text:String, size:CGFloat = 17) -> NSTextField {
        let field=label(text);field.font = .systemFont(ofSize:size,weight:.semibold)
        return field
    }
    private func detail(_ text:String) -> NSTextField {
        let field=NSTextField(wrappingLabelWithString:text)
        field.font = .systemFont(ofSize:12);field.textColor = .secondaryLabelColor
        return field
    }
    private func vertical(_ views:[NSView], spacing:CGFloat=9) -> NSStackView {
        let stack=NSStackView(views:views);stack.orientation = .vertical
        stack.alignment = .leading;stack.spacing=spacing
        for view in views {view.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true}
        return stack
    }
    private func horizontal(_ views:[NSView], equal:Bool=false, spacing:CGFloat=8) -> NSStackView {
        let stack=NSStackView(views:views);stack.orientation = .horizontal
        stack.alignment = .centerY;stack.spacing=spacing
        stack.distribution = equal ? .fillEqually : .fill
        return stack
    }
    private func dashboardButton(_ title:String,_ action:Selector,_ symbol:String?=nil,primary:Bool=false) -> NSButton {
        let b=button(title,action);b.bezelStyle = .rounded;b.controlSize = .large
        b.font = .systemFont(ofSize:13,weight:.medium)
        if let symbol=symbol,let image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil) {
            b.image=image;b.imagePosition = .imageLeading
        }
        b.bezelColor=primary ? accent : surfaceColor
        b.heightAnchor.constraint(greaterThanOrEqualToConstant:32).isActive=true
        return b
    }
    private func sectionTitle(_ title:String,_ symbol:String) -> NSStackView {
        let image=NSImageView(image:NSImage(systemSymbolName:symbol,accessibilityDescription:nil) ?? NSImage(size:NSSize(width:18,height:18)))
        image.contentTintColor = accent
        image.widthAnchor.constraint(equalToConstant:22).isActive=true
        image.heightAnchor.constraint(equalToConstant:22).isActive=true
        let text=heading(title)
        text.setContentHuggingPriority(.defaultLow,for:.horizontal)
        return horizontal([image,text])
    }
    private func card(_ title:String,_ symbol:String,_ views:[NSView]) -> NSView {
        let panel=NSView();panel.wantsLayer=true
        panel.layer?.backgroundColor=surfaceColor.cgColor
        panel.layer?.cornerRadius=12;panel.layer?.borderWidth=0
        let stack=vertical([sectionTitle(title,symbol)]+views,spacing:9)
        stack.translatesAutoresizingMaskIntoConstraints=false;panel.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:panel.leadingAnchor,constant:15),
            stack.trailingAnchor.constraint(equalTo:panel.trailingAnchor,constant:-15),
            stack.topAnchor.constraint(equalTo:panel.topAnchor,constant:13),
            stack.bottomAnchor.constraint(equalTo:panel.bottomAnchor,constant:-13)
        ])
        return panel
    }
    private func settingRow(_ title:String,_ control:NSView) -> NSStackView {
        let text=label(title);text.font = .systemFont(ofSize:13)
        text.setContentHuggingPriority(.defaultLow,for:.horizontal)
        control.setContentHuggingPriority(.defaultHigh,for:.horizontal)
        return horizontal([text,control])
    }
    private func symbol(_ name:String,size:CGFloat=24,color:NSColor = .white) -> NSImageView {
        let image=NSImage(systemSymbolName:name,accessibilityDescription:nil) ?? NSImage(size:NSSize(width:size,height:size))
        let view=NSImageView(image:image)
        view.contentTintColor=color;view.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([view.widthAnchor.constraint(equalToConstant:size),view.heightAnchor.constraint(equalToConstant:size)])
        return view
    }
    private func spacerView() -> NSView {
        let view=NSView()
        view.setContentHuggingPriority(.defaultLow,for:.horizontal)
        view.setContentHuggingPriority(.defaultLow,for:.vertical)
        return view
    }
    private func surface(_ content:NSView,inset:CGFloat=16) -> NSView {
        let view=NSView();view.wantsLayer=true
        view.layer?.backgroundColor=surfaceColor.cgColor
        view.layer?.cornerRadius=14;view.layer?.borderWidth=0
        content.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:inset),
            content.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-inset),
            content.topAnchor.constraint(equalTo:view.topAnchor,constant:inset),
            content.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-inset)
        ])
        return view
    }
    private func tile(_ title:String,_ icon:String,_ control:NSView,_ sub:NSView) -> NSView {
        let text=NSTextField(wrappingLabelWithString:title)
        text.font = .systemFont(ofSize:15,weight:.semibold);text.alignment = .center
        let stack=NSStackView(views:[symbol(icon,size:32),text,control,sub])
        stack.orientation = .vertical;stack.alignment = .centerX;stack.spacing=13
        text.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true
        let view=surface(stack,inset:12)
        view.heightAnchor.constraint(greaterThanOrEqualToConstant:154).isActive=true
        return view
    }
    private func pageScroll(_ stack:NSStackView) -> NSScrollView {
        let scroll=NSScrollView()
        scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        let document=DashboardDocumentView()
        document.translatesAutoresizingMaskIntoConstraints=false
        scroll.documentView=document
        stack.translatesAutoresizingMaskIntoConstraints=false;document.addSubview(stack)
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo:scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo:scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo:document.leadingAnchor,constant:22),
            stack.trailingAnchor.constraint(equalTo:document.trailingAnchor,constant:-22),
            stack.topAnchor.constraint(equalTo:document.topAnchor,constant:22),
            stack.bottomAnchor.constraint(equalTo:document.bottomAnchor,constant:-22)
        ])
        return scroll
    }
    private func addPage(_ name:String,_ content:NSStackView) {
        let page=pageScroll(content)
        page.translatesAutoresizingMaskIntoConstraints=false;pageHost.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo:pageHost.leadingAnchor),
            page.trailingAnchor.constraint(equalTo:pageHost.trailingAnchor),
            page.topAnchor.constraint(equalTo:pageHost.topAnchor),
            page.bottomAnchor.constraint(equalTo:pageHost.bottomAnchor)
        ])
        pages[name]=page;page.isHidden=true
    }
    private func showPage(_ name:String) {
        guard pages[name] != nil else {return}
        // Finish editing the field editor before hiding a page.
        window.makeFirstResponder(nil)
        currentPage=name
        if name=="settings" {refreshAIModels()}
        for (key,page) in pages {page.isHidden = key != name}
        for (key,button) in navButtons {
            button.layer?.backgroundColor=(key==name ? accent.withAlphaComponent(0.20) : surfaceColor.withAlphaComponent(0.50)).cgColor
            button.contentTintColor=key==name ? accent : .secondaryLabelColor
        }
    }
    @objc private func navigate(_ sender:NSButton) {
        guard let name=sender.identifier?.rawValue else {return}
        showPage(name)
    }
    private func navButton(_ key:String,_ title:String,_ icon:String) -> NSButton {
        let b=NSButton(title:title,target:self,action:#selector(navigate(_:)))
        b.identifier=NSUserInterfaceItemIdentifier(key);b.isBordered=false;b.alignment = .left
        b.font = .systemFont(ofSize:14,weight:.semibold)
        b.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil);b.imagePosition = .imageLeading
        b.wantsLayer=true;b.layer?.cornerRadius=9
        b.heightAnchor.constraint(equalToConstant:42).isActive=true
        navButtons[key]=b;return b
    }
    private func buildHomePage() -> NSStackView {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
        let name=Host.current().localizedName ?? "Mac"
        homeConnection.font = .systemFont(ofSize:13);homeConnection.textColor = .secondaryLabelColor
        homeVersion.font = .systemFont(ofSize:12,weight:.medium);homeVersion.textColor = .secondaryLabelColor
        homeVersion.setContentHuggingPriority(.required,for:.horizontal)
        let host=horizontal([symbol("laptopcomputer",size:36),vertical([heading(name,size:22),homeConnection],spacing:4),spacerView(),homeVersion],spacing:14)
        let header=surface(host)
        fill(awakeChoice,[("Tắt","off"),("15 phút","15"),("30 phút","30"),("60 phút","60"),("120 phút","120"),("Luôn bật","always"),("Tùy chỉnh…","custom"),("Đang hẹn giờ","active")],selected:"off")
        awakeChoice.target=self;awakeChoice.action=#selector(changeAwakeChoice)
        awakeDetail.font = .systemFont(ofSize:11);awakeDetail.textColor = .secondaryLabelColor
        awakeChoice.widthAnchor.constraint(equalToConstant:142).isActive=true
        let tiles=horizontal([
            tile("Live ảnh qua bot","play.rectangle",mediaConsent,detail("Cho phép chụp / quay")),
            tile("Nhận file","arrow.down.arrow.up",downloadsSwitch,detail("~/Downloads")),
            tile("Giữ màn hình sáng","sun.max",awakeChoice,awakeDetail)
        ],equal:true,spacing:12)
        tiles.alignment = .top
        liveButton.target=self;liveButton.action=#selector(toggleLiveFromHome)
        liveButton.title="Bắt đầu Live";liveButton.bezelStyle = .rounded
        liveButton.controlSize = .large;liveButton.bezelColor=accent
        liveButton.font = .systemFont(ofSize:18,weight:.semibold)
        liveButton.image=NSImage(systemSymbolName:"play.fill",accessibilityDescription:nil);liveButton.imagePosition = .imageLeading
        liveButton.heightAnchor.constraint(equalToConstant:52).isActive=true
        homeBot.font = .systemFont(ofSize:12);homeBot.textColor = .secondaryLabelColor
        homeScreen.font = .systemFont(ofSize:12);homeScreen.textColor = .secondaryLabelColor
        let telegram=vertical([horizontal([symbol("paperplane.fill",size:19,color:.systemBlue),heading("Telegram",size:14)]),homeBot],spacing:8)
        let files=vertical([horizontal([symbol("folder",size:19),heading("Thư mục nhận file",size:14)]),detail("~/Downloads")],spacing:8)
        let permission=vertical([horizontal([symbol("rectangle.on.rectangle",size:19),heading("Ghi màn hình",size:14)]),homeScreen],spacing:8)
        let summary=surface(horizontal([telegram,files,permission],equal:true,spacing:14))
        homeUptime.font = .systemFont(ofSize:11);homeUptime.textColor = .secondaryLabelColor
        homeActivity.font = .systemFont(ofSize:12);homeActivity.textColor = .secondaryLabelColor
        homeVersion.stringValue="ASO2 "+version+"  |  Launcher —"
        return vertical([header,tiles,liveButton,summary,homeActivity,homeUptime],spacing:16)
    }
    private func buildWindow() {
        let visible=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1000,height:760)
        let width=min(880,max(820,visible.width-50))
        let height=min(550,max(490,visible.height-50))
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title="ASO2 "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?")
        window.contentMinSize=NSSize(width:820,height:490);window.isReleasedWhenClosed=false;window.delegate=self
        window.appearance=NSAppearance(named:.darkAqua)
        // Native traffic lights and resize remain; no separate opaque title bar.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent=true
        window.isMovableByWindowBackground=true
        window.backgroundColor=canvas
        window.titlebarSeparatorStyle = .none
        for field in [server,key,watch,token] {field.isEditable=true;field.isSelectable=true;field.controlSize = .regular}
        server.placeholderString="rtmps://…rtmp.t.me/s/"
        watch.placeholderString="https://t.me/c/…/… (tùy chọn)"
        downloadsSwitch.target=self;downloadsSwitch.action=#selector(toggleDownloads)
        for field in [status,ownerLabel,screenPermission,fileStatus,updateStatus,mediaStatus,appsStatus,advancedStatus] {
            field.font = .systemFont(ofSize:12);field.textColor = .secondaryLabelColor
        }
        botConnection.font = .systemFont(ofSize:14,weight:.medium)
        ownerLabel.lineBreakMode = .byTruncatingTail
        let content=NSView();content.wantsLayer=true
        content.layer?.backgroundColor=canvas.cgColor
        window.contentView=content
        let sidebar=NSView();sidebar.wantsLayer=true
        sidebar.layer?.backgroundColor=canvas.cgColor
        let logo=horizontal([symbol("play.circle.fill",size:34,color:accent),vertical([heading("ASO2",size:25),detail("Mac ↔ Telegram")],spacing:3)],spacing:9)
        homeReady.font = .systemFont(ofSize:12);homeReady.textColor = .secondaryLabelColor
        let nav=vertical([logo,navButton("home","Trang chủ","house"),navButton("live","Live","play.circle"),navButton("files","File","folder"),navButton("apps","Ứng dụng","square.grid.2x2"),navButton("settings","Cài đặt","gearshape"),spacerView(),homeReady],spacing:13)
        sidebar.translatesAutoresizingMaskIntoConstraints=false;pageHost.translatesAutoresizingMaskIntoConstraints=false
        nav.translatesAutoresizingMaskIntoConstraints=false;sidebar.addSubview(nav)
        content.addSubview(sidebar);content.addSubview(pageHost)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo:content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo:content.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant:184),
            nav.leadingAnchor.constraint(equalTo:sidebar.leadingAnchor,constant:12),
            nav.trailingAnchor.constraint(equalTo:sidebar.trailingAnchor,constant:-12),
            nav.topAnchor.constraint(equalTo:sidebar.topAnchor,constant:37),
            nav.bottomAnchor.constraint(equalTo:sidebar.bottomAnchor,constant:-18),
            pageHost.leadingAnchor.constraint(equalTo:sidebar.trailingAnchor),
            pageHost.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            pageHost.topAnchor.constraint(equalTo:content.topAnchor,constant:0),
            pageHost.bottomAnchor.constraint(equalTo:content.bottomAnchor)
        ])
        addPage("home",buildHomePage())
        addPage("live",vertical([
            heading("Live",size:27),detail("Cấu hình phát màn hình lên kênh Telegram riêng."),
            card("Kết nối RTMP","dot.radiowaves.left.and.right",[row("Server URL",server),row("Stream Key",key),row("Link xem",watch)]),
            card("Chất lượng","slider.horizontal.3",[settingRow("Độ phân giải",resolution),settingRow("FPS",rate),settingRow("Thời lượng",duration),settingRow("Bộ mã hóa",encoder)]),
            horizontal([dashboardButton("Lưu cấu hình",#selector(saveRTMPFromUI),"checkmark",primary:true),dashboardButton("Test màu 60s",#selector(startTest)),dashboardButton("Mở kênh LIVE",#selector(openWatch),"arrow.up.right.square")],equal:true),
            detail("Bật hoặc dừng phiên Live tại Trang chủ."),status
        ],spacing:14))
        addPage("files",vertical([
            heading("File",size:27),detail("Quản lý file qua Telegram, nhận tài liệu tự động vào Downloads."),
            card("Thư mục nhận file","arrow.down.to.line",[detail("~/Downloads"),dashboardButton("Mở Downloads",#selector(openDownloadsFolder),"folder")]),
            card("Thư mục chia sẻ","folder",[fileStatus,horizontal([dashboardButton("Bật tất cả thư mục",#selector(chooseFileFolder)),dashboardButton("Tắt chia sẻ",#selector(disableFileSharing))],equal:true)]),
            detail("Chỉ chủ bot đã ghép đôi được truy cập thư mục đã cho phép. Bật hoặc tắt nhận file ở Trang chủ.")
        ],spacing:14))
        addPage("apps",vertical([
            heading("Ứng dụng",size:27),detail("Mở tất cả ứng dụng đã cài từ Telegram, 100 ứng dụng mỗi trang."),
            card("Quyền mở ứng dụng","square.grid.2x2",[appsStatus,dashboardButton("Bật tất cả ứng dụng",#selector(chooseRemoteApps),"plus.circle",primary:true),dashboardButton("Tắt mở app từ xa",#selector(disableRemoteApps))]),
            detail("Danh sách ứng dụng được hiển thị trong menu Ứng dụng Mac của bot.")
        ],spacing:14))
        addPage("settings",vertical([
            heading("Cài đặt",size:27),
            card("Telegram Bot","paperplane.fill",[botConnection,ownerLabel,remote,row("Bot Token",token),horizontal([dashboardButton("Lưu",#selector(savePreferences),primary:true),dashboardButton("Ghép đôi",#selector(pair)),dashboardButton("Mở chat bot",#selector(openBotChat))],equal:true)]),
            card("Ảnh khi khởi động / thức dậy","camera", [settingRow("Tự gửi một ảnh",autoScreenshot),detail("Thời gian chờ sau khi bot sẵn sàng"),autoDelayGrid(),settingRow("Cho phép đổi thời gian qua Telegram",autoRemoteDelay),dashboardButton("Lưu / xác nhận",#selector(saveAutoCapture),primary:true),dashboardButton("Tắt ảnh tự động",#selector(disableAutoCapture)),autoScreenshotStatus,detail("Chỉ gửi cho chủ bot đã ghép đôi khi màn hình mở khóa. Không chụp khi đang Live.")]),
            card("Chat AI","bubble.left.and.bubble.right",[
                settingRow("AI đang sử dụng",aiProvider),
                dashboardButton("Continue with ChatGPT",#selector(signInChatGPT),primary:true),
                row("Model ChatGPT",openAIModel),openAIListStatus,
                dashboardButton("Kết nối Google · Gemini",#selector(openGeminiSetup)),
                row("Model Gemini",geminiModel),geminiListStatus,
                dashboardButton("Tải danh sách model",#selector(refreshAIModels),"arrow.clockwise"),
                horizontal([dashboardButton("Lưu AI",#selector(saveAISettings),primary:true),dashboardButton("Đăng xuất ChatGPT",#selector(clearAISettings))],equal:true),
                aiStatus,detail("Dùng hạn mức gói ChatGPT đủ điều kiện. Không tự chuyển sang API trả phí. Gemini dùng Antigravity chính thức; bản thử nghiệm hỗ trợ chat và file văn bản. Không tự chuyển API trả phí.")
            ]),
            card("Khởi động & giao diện","power",[login,hidden,settingRow("Hiện ASO2 trên thanh menu",menuBarVisible),detail("ASO2 không hiện ở Dock. Mở lại từ Applications. Khi chia sẻ màn hình, thanh menu vẫn báo đang hoạt động."),dashboardButton("Thoát ASO2",#selector(quit),"power")]),
            card("Quyền hệ thống","checkmark.shield",[screenPermission,mediaStatus,dashboardButton("Mở cài đặt quyền ghi màn hình",#selector(openScreenPrivacy)),dashboardButton("Kiểm tra quyền ghi màn hình",#selector(requestScreenPermission))]),
            card("Cập nhật ASO2","arrow.clockwise",[dashboardButton("Kiểm tra và cập nhật",#selector(updateFromUI),"arrow.down.circle",primary:true),updateStatus,advancedStatus])
        ],spacing:14))
        showPage("home");refreshDashboard();window.center()
    }
    @objc private func showAdvanced() {showPage("settings");showWindow()}
    @objc private func openDownloadsFolder() {
        NSWorkspace.shared.open(fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads",isDirectory:true))
    }
    @objc private func toggleLiveFromHome() {
        let sharing=botFolder.map{read($0.appendingPathComponent("media-state.json"))["active"] as? Bool == true} ?? false
        if process?.isRunning == true || sharing {stopAll()}
        else {startScreen()}
        refreshDashboard()
    }
    @objc private func changeAwakeChoice() {
        let value=awakeChoice.selectedItem?.representedObject as? String ?? "off"
        switch value {
        case "off":disableAwake()
        case "always":setStatus(setAwake(nil))
        case "custom":configureAwake()
        case "active":break
        default:if let n=Int(value){setStatus(setAwake(n))}
        }
        refreshDashboard()
    }
    private func refreshDashboard() {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
        let launcher=activeLauncherVersion.isEmpty ? "—" : activeLauncherVersion
        homeVersion.stringValue="ASO2 "+version+"  |  Launcher "+launcher
        homeConnection.stringValue=botReady ? "Đã kết nối Telegram" : (botActive ? "Đang kết nối Telegram…" : "Telegram chưa kết nối")
        homeBot.stringValue=botUsername.isEmpty ? "Chưa kết nối" : "@"+botUsername+" · "+(botReady ? "Đã kết nối" : "Đang kết nối")
        homeReady.stringValue=botReady ? "● Đang hoạt động" : "● Chưa kết nối"
        homeReady.textColor=botReady ? .systemGreen : .secondaryLabelColor
        homeScreen.stringValue=lastScreenPermission == true ? "Đã cấp quyền" : "Chưa cấp quyền"
        homeScreen.textColor=lastScreenPermission == true ? .systemGreen : .secondaryLabelColor
        let sharing=botFolder.map{read($0.appendingPathComponent("media-state.json"))["active"] as? Bool == true} ?? false
        let active=process?.isRunning == true || sharing
        liveButton.title=stopping ? "Đang dừng…" : (active ? "Dừng Live" : "Bắt đầu Live")
        liveButton.image=NSImage(systemSymbolName:active ? "stop.fill" : "play.fill",accessibilityDescription:nil)
        liveButton.bezelColor=active ? .systemRed : accent
        liveButton.isEnabled = !updateBusy && !stopping
        let awakeValue=displayAssertion == nil ? "off" : (displayDeadline == nil ? "always" : "active")
        if awakeChoice.selectedItem?.representedObject as? String != awakeValue,let found=awakeChoice.itemArray.first(where:{$0.representedObject as? String == awakeValue}) {awakeChoice.select(found)}
        awakeDetail.stringValue=displayAssertion == nil ? "Tắt" : (displayDeadline == nil ? "Đến khi tắt" : awakeSummary().replacingOccurrences(of:"Giữ màn hình sáng: ",with:""))
        let uptime=Int(ProcessInfo.processInfo.systemUptime)
        homeUptime.stringValue="Mac hoạt động: \(uptime/3600) giờ \((uptime%3600)/60) phút  ·  Lần mở: "+openedAt.formatted(date:.abbreviated,time:.shortened)
    }
    @objc private func toggleDownloads() {
        if downloadsSwitch.state == .on {enableDownloads()}else{disableDownloads()}
        refreshFileSharing()
    }
    @objc private func saveRTMPFromUI() {
        if save() {setStatus("Đã lưu cấu hình RTMP.")}
    }
    // Native responder-chain editing shortcuts for the field editor.
    // Secure fields retain the system restrictions on copying secrets.
    private func buildMainMenu() {
        let main = NSMenu(title: "Main")
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "ASO2")
        let quitItem = NSMenuItem(title: "Thoát ASO2", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Sửa")
        func command(_ title: String, _ action: String, _ key: String, shift: Bool = false) {
            let item = NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: key)
            item.target = nil
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            edit.addItem(item)
        }
        command("Hoàn tác", "undo:", "z")
        command("Làm lại", "redo:", "z", shift: true)
        edit.addItem(.separator())
        command("Cắt", "cut:", "x")
        command("Sao chép", "copy:", "c")
        command("Dán", "paste:", "v")
        command("Chọn tất cả", "selectAll:", "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
    private func buildMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "ASO2"
        let menu = NSMenu()
        for (title, action) in [("Mở ASO2",#selector(showWindow)),("Bắt đầu phát",#selector(startScreen)),("Test màu 60 giây",#selector(startTest)),("Dừng Live",#selector(stopAll)),("Cập nhật ASO2",#selector(updateFromUI)),("Giữ màn hình sáng",#selector(configureAwake)),("Tắt giữ sáng",#selector(disableAwake)),("Mở kênh LIVE",#selector(openWatch)),("Thoát",#selector(quit))] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: ""); entry.target = self; menu.addItem(entry)
        }
        item.menu = menu
        refreshStatusItemVisibility()
    }
    private static func menuBarPreference(_ settings:[String:Any]) -> Bool {
        settings["menuBarVisible"] as? Bool ?? true
    }
    private static func statusItemVisible(preference:Bool,sharing:Bool)->Bool {
        preference || sharing
    }
    private static func statusItemTitle(sharing:Bool)->String {
        sharing ? "●" : "ASO2"
    }
    private func refreshStatusItemVisibility() {
        let photo=botFolder.map{read($0.appendingPathComponent("media-state.json"))["active"] as? Bool == true} ?? false
        let streaming=process?.isRunning == true
        let automatic=autoPending?.due != nil || Date()<autoCaptureUntil
        let active=photo || streaming || automatic
        item?.isVisible=Self.statusItemVisible(preference:Self.menuBarPreference(config),sharing:active)
        if let button=item?.button {
            let description=photo && streaming ? "ASO2 · Đang chia sẻ ảnh/video và RTMP" : (photo ? "ASO2 · Đang chia sẻ ảnh/video" : (streaming ? "ASO2 · Đang phát RTMP" : "ASO2"))
            button.title=automatic ? "● ASO2 · Tự chụp" : Self.statusItemTitle(sharing:active)
            button.toolTip=automatic ? "ASO2 · Ảnh tự động đã bật cho phiên này" : description
            button.setAccessibilityLabel(automatic ? "ASO2 · Ảnh tự động" : description)
        }
    }
    private func applyBackgroundActivationPolicy() {
        // Accessory activation avoids a Dock icon while keeping the app reopenable.
        NSApp.setActivationPolicy(.accessory)
    }
    @objc private func changeMenuBarVisibility() {
        var next=config
        next["menuBarVisible"]=menuBarVisible.state == .on
        do {
            try write(next,"settings.json");config=next
            refreshStatusItemVisibility()
            if window?.isVisible != true {applyBackgroundActivationPolicy()}
            setStatus(Self.menuBarPreference(config) ? "Đã hiện ASO2 trên thanh menu." : "Đã ẩn biểu tượng ASO2. Ứng dụng vẫn chạy.")
        } catch {
            menuBarVisible.state=Self.menuBarPreference(config) ? .on : .off
            setStatus("Không lưu được tùy chọn thanh menu.")
        }
    }
    static func menuBarSelftest() -> Bool {
        menuBarPreference([:]) && menuBarPreference(["menuBarVisible":true]) &&
        !menuBarPreference(["menuBarVisible":false]) &&
        statusItemVisible(preference:false,sharing:true) &&
        !statusItemVisible(preference:false,sharing:false) &&
        statusItemVisible(preference:true,sharing:false) &&
        statusItemTitle(sharing:true) == "●" &&
        statusItemTitle(sharing:false) == "ASO2"
    }
    @objc func showWindow() {
        let wasVisible=window.isVisible
        NSApp.setActivationPolicy(.accessory); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if !wasVisible && currentPage=="settings" {refreshAIModels()}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil); applyBackgroundActivationPolicy(); return false
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return true }
    @objc private func changeLogin() {
        do {
            if login.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            setStatus(SMAppService.mainApp.status == .requiresApproval ? "Cần cho phép ASO2 trong System Settings → Login Items." : "Đã cập nhật tùy chọn mở cùng hệ thống.")
        } catch { setStatus("Không thay đổi được Login Items. Kiểm tra System Settings.") }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    // Inventory is limited to ordinary installed application directories.
    // A remote action never accepts a filesystem path or launch arguments.
    private func installedApps() -> [(URL,String,String)] {
        let dirs = [URL(fileURLWithPath:"/Applications",isDirectory:true),URL(fileURLWithPath:"/System/Applications",isDirectory:true),fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)]
        var found: [(URL,String,String)] = []
        var seen = Set<String>()
        for dir in dirs {
            guard let en = fm.enumerator(at:dir,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles],errorHandler:{_,_ in true}) else {continue}
            for case let url as URL in en {
                if en.level > 4 { en.skipDescendants();continue }
                guard let values = try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]), values.isSymbolicLink != true else { en.skipDescendants();continue }
                if url.pathExtension.lowercased() != "app" {continue}
                en.skipDescendants()
                guard values.isDirectory == true, let bundle = Bundle(url:url), let id = bundle.bundleIdentifier, !id.isEmpty, bundle.executableURL != nil else {continue}
                let canonical = url.resolvingSymlinksInPath()
                guard seen.insert(canonical.path).inserted else {continue}
                let name = (bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String) ?? (bundle.object(forInfoDictionaryKey:"CFBundleName") as? String) ?? canonical.deletingPathExtension().lastPathComponent
                found.append((canonical,id,name))
                if found.count>=3000 {break}
            }
        }
        return found.sorted { $0.2.localizedStandardCompare($1.2) == .orderedAscending }
    }
    private func allAppsAllowed() -> Bool {
        Self.allAppsAllowed(read(root.appendingPathComponent("remote-apps.json")))
    }
    private static func allAppsAllowed(_ config:[String:Any]) -> Bool {
        if let mode=config["mode"] as? String {return mode=="all"}
        // Migrate an already enabled legacy app-sharing configuration.
        // An absent or explicitly empty allow-list stays off.
        return !(config["allowed"] as? [String:String] ?? [:]).isEmpty
    }
    private func refreshAppSharing() {
        appsStatus.stringValue = allAppsAllowed() ? "Mở từ xa: tất cả ứng dụng đã cài." : "Mở từ xa: tắt."
    }
    @objc private func chooseRemoteApps() {
        guard !updateBusy else {setStatus("Đang cập nhật ASO2.");return}
        let alert=NSAlert()
        alert.messageText="Cho phép mở tất cả ứng dụng?"
        alert.informativeText="Chỉ chủ bot đã ghép đôi được mở các ứng dụng đã cài trong thư mục Applications chuẩn. Có thể tắt bất kỳ lúc nào."
        alert.addButton(withTitle:"Cho phép");alert.addButton(withTitle:"Hủy")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        do {try write(["mode":"all"],"remote-apps.json");appActions.removeAll();runningActions.removeAll();refreshAppSharing()}
        catch {setStatus("Không lưu được quyền mở ứng dụng.")}
    }
    @objc private func disableRemoteApps() {
        do {try write(["mode":"off","allowed":[String:String]()],"remote-apps.json");appActions.removeAll();runningActions.removeAll();refreshAppSharing()}
        catch {setStatus("Không tắt được quyền mở ứng dụng.")}
    }
    private static func appPage(_ count:Int,_ requested:Int) -> (page:Int,total:Int,range:Range<Int>) {
        let count=max(0,count),total=max(1,(count+99)/100)
        let page=max(0,min(requested,total-1)),start=page*100
        return (page,total,start..<min(start+100,count))
    }
    private static func appChunks(_ count:Int) -> [Range<Int>] {
        if count<=0 {return [0..<0]}
        return stride(from:0,to:count,by:50).map{$0..<min($0+50,count)}
    }
    static func appPageSelftest() -> Bool {
        let p=appPage(251,1)
        return p.page==1 && p.total==3 && p.range==100..<200 &&
            appPage(251,10).range==200..<251 && appPage(0,0).range==0..<0 &&
            appChunks(100)==[0..<50,50..<100] && appChunks(51)==[0..<50,50..<51] &&
            allAppsAllowed(["allowed":["/Applications/Test.app":"test"]]) &&
            !allAppsAllowed(["allowed":[String:String]()]) &&
            !allAppsAllowed(["mode":"off","allowed":["test":"test"]]) &&
            allAppsAllowed(["mode":"all"]) && !allAppsAllowed([:])
    }
    private func showApps(_ uid:Int64,page:Int) {
        let apps=installedApps(),permitted=allAppsAllowed()
        let pageInfo=Self.appPage(apps.count,page)
        let entries=Array(apps[pageInfo.range])
        let now=Date()
        appActions=appActions.filter{$0.value.2>now}
        if appActions.count>3000 {appActions.removeAll()}
        let chunks=Self.appChunks(entries.count)
        for (index,range) in chunks.enumerated() {
            var lines=["Ứng dụng Mac · \(apps.count) app","Trang \(pageInfo.page+1)/\(pageInfo.total) · Phần \(index+1)/\(chunks.count)"]
            var rows:[[[String:String]]]=[]
            if permitted {
                for entry in entries[range] {
                    let name=String(entry.2.prefix(60))
                    let key=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
                    appActions[key]=(entry.0,entry.1,now.addingTimeInterval(900))
                    rows.append([["text":name,"callback_data":"a2app:o:"+key]])
                }
                lines.append("Chạm tên ứng dụng để mở.")
            } else {
                lines.append("Mở app từ xa đang tắt. Bật tất cả một lần trên Mac.")
                for entry in entries[range] {lines.append("• "+String(entry.2.prefix(60)))}
            }
            if index==chunks.count-1 {
                var nav:[[String:String]]=[]
                if pageInfo.page>0 {nav.append(["text":"← Trước","callback_data":"a2app:p:"+String(pageInfo.page-1)])}
                if pageInfo.page+1<pageInfo.total {nav.append(["text":"Sau →","callback_data":"a2app:p:"+String(pageInfo.page+1)])}
                if !nav.isEmpty {rows.append(nav)}
                rows.append([["text":"Làm mới","callback_data":"a2app:p:"+String(pageInfo.page)],["text":"Menu","callback_data":"a2:main:main"]])
            }
            botAPI("sendMessage",params:["chat_id":uid,"text":lines.joined(separator:"\n"),"reply_markup":["inline_keyboard":rows]]){_ in}
        }
    }
    private func launchRemoteApp(_ uid:Int64,key:String) {
        func reply(_ text:String){botAPI("sendMessage",params:["chat_id":uid,"text":text]){_ in}}
        guard !updateBusy,remote.state == .on,botOwner==uid,allAppsAllowed(),
              let entry=appActions[key],entry.2>Date(),
              installedApps().contains(where:{$0.0.path==entry.0.path && $0.1==entry.1})
        else {reply("App chưa được phép hoặc nút đã hết hạn. Mở lại danh sách ứng dụng.");return}
        let options=NSWorkspace.OpenConfiguration()
        options.activates=true
        NSWorkspace.shared.openApplication(at:entry.0,configuration:options){app,error in
            DispatchQueue.main.async {
                guard self.remote.state == .on,self.botOwner == uid else {return}
                reply(error == nil && app != nil ? "Đã mở "+entry.0.deletingPathExtension().lastPathComponent+"." : "Không mở được ứng dụng.")
            }
        }
    }
    private func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }.sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }
    private func canCloseRemote(_ app:NSRunningApplication) -> Bool {
        guard !app.isTerminated, app.activationPolicy == .regular,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let id=app.bundleIdentifier, !["com.trisanghy.aso2","com.apple.finder","com.apple.loginwindow","com.apple.dock","com.apple.systemuiserver"].contains(id.lowercased()),
              let url=app.bundleURL?.resolvingSymlinksInPath() else {return false}
        let roots=["/Applications/","/System/Applications/",fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path+"/"]
        return url.pathExtension.lowercased()=="app" && roots.contains(where:{url.path.hasPrefix($0)})
    }
    private func showRunning(_ uid:Int64,page:Int,closing:Bool) {
        let apps=runningApps(),permitted=allAppsAllowed()
        let total=max(1,(apps.count+29)/30),p=max(0,min(page,total-1))
        let now=Date()
        runningActions=runningActions.filter{$0.value.1>now && !$0.value.0.isTerminated}
        if runningActions.count>1000 {runningActions.removeAll()}
        var lines=[closing ? "Đóng ứng dụng Mac" : "Ứng dụng Mac đang mở","\(apps.count) ứng dụng · Trang \(p+1)/\(total)"]
        var rows:[[[String:String]]]=[]
        for app in apps.dropFirst(p*30).prefix(30) {
            let name=String((app.localizedName ?? app.bundleIdentifier ?? "Ứng dụng").prefix(55))
            if closing && permitted && canCloseRemote(app) {
                let key=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
                runningActions[key]=(app,now.addingTimeInterval(300),false)
                rows.append([["text":"Đóng · "+name,"callback_data":"a2app:q:"+key]])
            } else {lines.append("• "+name+(closing && !canCloseRemote(app) ? " (được bảo vệ)" : ""))}
        }
        if closing && !permitted {lines.append("Điều khiển ứng dụng từ xa đang tắt. Bật quyền Ứng dụng trên Mac.")}
        if closing && permitted {lines.append("Chọn ứng dụng, sau đó xác nhận thoát thông thường.")}
        let mode=closing ? "c":"r"
        var nav:[[String:String]]=[]
        if p>0 {nav.append(["text":"← Trước","callback_data":"a2app:"+mode+":"+String(p-1)])}
        if p+1<total {nav.append(["text":"Sau →","callback_data":"a2app:"+mode+":"+String(p+1)])}
        if !nav.isEmpty {rows.append(nav)}
        rows.append([["text":"↻ Làm mới","callback_data":"a2app:"+mode+":"+String(p)],["text":closing ? "Đang mở":"Đóng ứng dụng","callback_data":"a2app:"+(closing ? "r":"c")+":0"]])
        rows.append([["text":"Menu","callback_data":"a2:main:main"]])
        botAPI("sendMessage",params:["chat_id":uid,"text":lines.joined(separator:"\n"),"reply_markup":["inline_keyboard":rows]]){_ in}
    }
    private func closeRunning(_ uid:Int64,key:String,confirm:Bool) {
        func reply(_ text:String){botAPI("sendMessage",params:["chat_id":uid,"text":text]){_ in}}
        guard !updateBusy,remote.state == .on,botOwner==uid,allAppsAllowed(),
              let entry=runningActions.removeValue(forKey:key),entry.1>Date(),entry.2==confirm,
              canCloseRemote(entry.0) else {reply("Không được phép, ứng dụng đã đóng hoặc nút hết hạn. Dùng /close.");return}
        let name=String((entry.0.localizedName ?? "Ứng dụng").prefix(100))
        if !confirm {
            let next=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
            runningActions[next]=(entry.0,Date().addingTimeInterval(60),true)
            let rows=[[["text":"Xác nhận đóng","callback_data":"a2app:x:"+next],["text":"Hủy","callback_data":"a2app:c:0"]]]
            botAPI("sendMessage",params:["chat_id":uid,"text":"Đóng "+name+"? Tài liệu chưa lưu có thể yêu cầu xác nhận trên Mac.","reply_markup":["inline_keyboard":rows]]){_ in}
            return
        }
        guard entry.0.terminate() else {reply("Không gửi được yêu cầu đóng "+name+".");return}
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            guard self.remote.state == .on,self.botOwner==uid else {return}
            reply(entry.0.isTerminated ? "Đã đóng "+name+"." : "Đã yêu cầu đóng "+name+"; ứng dụng vẫn đang chạy, có thể đang chờ lưu tài liệu.")
        }
    }
    private func systemSummary() -> String {
        let info=ProcessInfo.processInfo
        let uptime=Int(info.systemUptime),hours=uptime/3600
        let ram=String(format:"%.1f",Double(info.physicalMemory)/1073741824)
        let thermal:String
        switch info.thermalState {
        case .nominal:thermal="Bình thường"
        case .fair:thermal="Ấm"
        case .serious:thermal="Cao"
        case .critical:thermal="Rất cao"
        @unknown default:thermal="Không rõ"
        }
        var lines=["Thông tin hệ thống Mac","macOS: "+info.operatingSystemVersionString,
                   "CPU: \(info.activeProcessorCount)/\(info.processorCount) lõi logic",
                   "RAM vật lý: "+ram+" GiB","Hoạt động: \(hours/24) ngày \(hours%24) giờ \((uptime/60)%60) phút",
                   "Trạng thái nhiệt: "+thermal,"Ứng dụng đang mở: \(runningApps().count)"]
        if let attrs=try? fm.attributesOfFileSystem(forPath:fm.homeDirectoryForCurrentUser.path),
           let free=attrs[.systemFreeSize] as? NSNumber,let size=attrs[.systemSize] as? NSNumber,size.doubleValue>0 {
            lines.append(String(format:"Ổ đĩa: còn %.1f / %.1f GiB (%.0f%% trống)",free.doubleValue/1073741824,size.doubleValue/1073741824,100*free.doubleValue/size.doubleValue))
        }
        return lines.joined(separator:"\n")
    }
    private let basicFileFolders = ["Downloads","Desktop","Documents","Pictures","Movies","Music"]
    private func approvedFileFolders(_ d:[String:Any]) -> [String] {
        d["enabled"] as? Bool == true ? basicFileFolders : []
    }
    private func refreshFileSharing() {
        let d = read(root.appendingPathComponent("file-share.json"))
        let roots=approvedFileFolders(d)
        downloadsSwitch.state = d["receive_downloads"] as? Bool == true ? .on : .off
        fileStatus.stringValue = roots.isEmpty ? "Chưa chọn thư mục chia sẻ." : "Chia sẻ: "+roots.joined(separator:", ")
    }
    @objc private func enableDownloads() {
        var d = read(root.appendingPathComponent("file-share.json"))
        d["receive_downloads"] = true
        do { try write(d,"file-share.json"); refreshFileSharing() }
        catch { setStatus("Không lưu được quyền nhận file.") }
    }
    @objc private func disableDownloads() {
        var d = read(root.appendingPathComponent("file-share.json"))
        d["receive_downloads"] = false
        do { try write(d,"file-share.json"); refreshFileSharing() }
        catch { setStatus("Không lưu được quyền nhận file.") }
    }
    @objc private func chooseFileFolder() {
        guard !updateBusy else {setStatus("Đang cập nhật ASO2.");return}
        let alert=NSAlert()
        alert.messageText="Chia sẻ tất cả thư mục cơ bản?"
        alert.informativeText="Downloads, Desktop, Documents, Pictures, Movies và Music sẽ được chủ bot đã ghép đôi truy cập. Không chia sẻ Users hoặc thư mục hệ thống."
        alert.addButton(withTitle:"Cho phép tất cả");alert.addButton(withTitle:"Hủy")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        var d=read(root.appendingPathComponent("file-share.json"))
        d["favorites"]=basicFileFolders;d["enabled"]=true;d.removeValue(forKey:"path")
        do {try write(d,"file-share.json");refreshFileSharing()}
        catch {setStatus("Không lưu được quyền thư mục.")}
    }
    @objc private func disableFileSharing() {
        var d = read(root.appendingPathComponent("file-share.json")); d["enabled"] = false
        do { try write(d,"file-share.json"); refreshFileSharing() }
        catch { setStatus("Không tắt được chia sẻ file.") }
    }
    private func awakeSummary() -> String {
        guard displayAssertion != nil else {return "Giữ màn hình sáng: tắt."}
        guard let deadline = displayDeadline else {return "Giữ màn hình sáng: liên tục (khi ASO2 đang chạy)."}
        let seconds = max(0,Int(ceil(deadline-ProcessInfo.processInfo.systemUptime)))
        return "Giữ màn hình sáng: còn \(seconds/60) phút \(seconds%60) giây."
    }
    @discardableResult private func releaseAwake() -> Bool {
        guard let id=displayAssertion else {displayDeadline=nil;return true}
        guard IOPMAssertionRelease(id)==kIOReturnSuccess else {return false}
        displayAssertion=nil;displayDeadline=nil;return true
    }
    private func setAwake(_ minutes:Int?) -> String {
        guard !updateBusy else {return "Đang cập nhật ASO2; chưa đổi chế độ giữ sáng."}
        if let minutes=minutes, !(1...1440).contains(minutes) {return "Thời lượng hợp lệ: 1–1440 phút."}
        if displayAssertion==nil {
            var id:IOPMAssertionID=0
            let result=IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,IOPMAssertionLevel(kIOPMAssertionLevelOn),"ASO2 – giữ màn hình sáng" as CFString,&id)
            guard result==kIOReturnSuccess else {return "Không bật được giữ màn hình sáng (mã \(result))."}
            displayAssertion=id
        }
        displayDeadline=minutes.map{ProcessInfo.processInfo.systemUptime+Double($0)*60}
        return awakeSummary()
    }
    private func tickAwake() {
        if let deadline=displayDeadline,ProcessInfo.processInfo.systemUptime>=deadline {
            if releaseAwake() {
                setStatus("Đã hết thời gian giữ màn hình sáng.")
                if let owner=botOwner,remote.state == .on {
                    botAPI("sendMessage",params:["chat_id":owner,"text":"Đã hết thời gian giữ màn hình sáng; macOS trở lại chế độ ngủ bình thường."]){_ in}
                }
            }
        }
    }
    @objc private func disableAwake() {
        setStatus(releaseAwake() ? awakeSummary() : "Không giải phóng được chế độ giữ sáng.")
    }
    @objc private func configureAwake() {
        let alert=NSAlert()
        alert.messageText="Giữ màn hình sáng"
        alert.informativeText=awakeSummary()+"\nNhập số phút (1–1440), hoặc chọn Luôn bật. Không thay đổi cài đặt khóa màn hình."
        let input=NSTextField(string:"30")
        input.frame=NSRect(x:0,y:0,width:200,height:24)
        alert.accessoryView=input
        alert.addButton(withTitle:"Bật theo phút");alert.addButton(withTitle:"Luôn bật");alert.addButton(withTitle:"Tắt");alert.addButton(withTitle:"Hủy")
        let response=alert.runModal()
        if response == .alertFirstButtonReturn {
            guard let n=Int(input.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)) else {setStatus("Nhập số phút hợp lệ.");return}
            setStatus(setAwake(n))
        } else if response == .alertSecondButtonReturn {setStatus(setAwake(nil))}
        else if response == .alertThirdButtonReturn {disableAwake()}
    }
    private func refreshScreenPermission() {
        let allowed = CGPreflightScreenCaptureAccess()
        if lastScreenPermission != allowed {
            lastScreenPermission = allowed
            screenPermission.stringValue = allowed ? "Quyền ghi màn hình ASO2: macOS xác nhận đã cấp." : "Quyền ghi màn hình ASO2: macOS chưa xác nhận. Bật quyền rồi Quit & Reopen nếu được yêu cầu."
        }
    }
    @objc private func openScreenPrivacy() {
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        setStatus("Bật ASO2 trong Cài đặt hệ thống. Nếu macOS yêu cầu, chọn Quit & Reopen; đóng cửa sổ ASO2 không phải thoát ứng dụng.")
    }
    @objc private func requestScreenPermission() {
        refreshScreenPermission()
        if lastScreenPermission != true {
            _ = CGRequestScreenCaptureAccess()
            refreshScreenPermission()
            if lastScreenPermission != true {
                openScreenPrivacy()
            }
        } else { setStatus("macOS xác nhận ASO2 đã có quyền ghi màn hình.") }
    }
    @objc private func changeMediaConsent() {
        do {
            try write(["enabled": mediaConsent.state == .on], "media-consent.json")
            if mediaConsent.state == .off {disableAutoCapture()}
            mediaStatus.stringValue = mediaConsent.state == .on ? "Chia sẻ ảnh/video: được phép khi chủ bot yêu cầu." : "Chia sẻ ảnh/video: tắt."
        } catch {
            mediaConsent.state = read(root.appendingPathComponent("media-consent.json"))["enabled"] as? Bool == true ? .on : .off
            setStatus("Không lưu được quyền chia sẻ ảnh/video.")
        }
    }
    // Stream settings and bot settings have independent validation.
    @discardableResult private func save() -> Bool {
        let previous=read(root.appendingPathComponent("rtmp.json"))
        let url=trim(server.stringValue),oldKey=previous["key"] as? String ?? ""
        let secret=trim(key.stringValue).isEmpty ? oldKey : trim(key.stringValue)
        let link=trim(watch.stringValue)
        guard (url.isEmpty && secret.isEmpty) || (validServer(url) && textMatch(secret,#"^[A-Za-z0-9:_-]{8,256}$"#)),validWatch(link) else {
            setStatus("Server URL, Stream Key hoặc link riêng không hợp lệ.");return false
        }
        var next=config
        next["height"]=selectedInt(resolution,fallback:720);next["fps"]=selectedInt(rate,fallback:15)
        next["duration"]=selectedInt(duration,fallback:0);next["encoder"]=encoder.selectedItem?.representedObject as? String ?? "sw"
        do {
            try write(["server":url,"key":secret,"watch":link],"rtmp.json")
            try write(next,"settings.json");config=next
            key.stringValue="";key.placeholderString=secret.isEmpty ? "Stream Key Telegram" : "Đã lưu · để trống để giữ khóa cũ"
            return true
        } catch {setStatus("Không lưu được cấu hình RTMP.");return false}
    }
    @discardableResult private func saveBotPreferences() -> Bool {
        let entered=trim(token.stringValue)
        let newToken=entered.isEmpty ? botToken : entered
        guard (newToken.isEmpty && remote.state == .off) || validToken(newToken) else {
            setStatus("Token bot không hợp lệ.")
            hidden.state=config["hidden"] as? Bool == true ? .on : .off
            remote.state=config["remote"] as? Bool == true ? .on : .off
            return false
        }
        var next=config
        next["hidden"]=hidden.state == .on;next["remote"]=remote.state == .on;next["token"]=newToken
        let changed=newToken != botToken
        if changed {next.removeValue(forKey:"owner")}
        do {
            try write(next,"settings.json");config=next
            if changed {botOwner=nil;pairCode="";lifecycleNotices.removeAll();cancelAutoCapture();autoScreenshot.state = .off}
            botToken=newToken;token.stringValue=""
            token.placeholderString=botToken.isEmpty ? "Token bot riêng" : "Đã lưu · để trống để giữ token cũ"
            if remote.state == .on && (changed || !botActive) {startBot()}
            if remote.state == .off {lifecycleNotices.removeAll();disableAutoCapture();stopBot()}
            updatePairLabel();return true
        } catch {
            hidden.state=config["hidden"] as? Bool == true ? .on : .off
            remote.state=config["remote"] as? Bool == true ? .on : .off
            setStatus("Không lưu được cấu hình Telegram.");return false
        }
    }
    @objc private func savePreferences() {
        if saveBotPreferences() {setStatus("Đã lưu cài đặt Telegram và khởi động.")}
    }
    @objc private func openWatch() {
        let link = trim(watch.stringValue)
        guard !link.isEmpty, validWatch(link), let url = URL(string: link) else { setStatus("Chưa có link bài đăng riêng."); return }
        NSWorkspace.shared.open(url)
    }
    @objc private func startScreen() { start(test: false) }
    @objc private func startTest() { start(test: true) }
    private func start(test: Bool, originalDeadline:TimeInterval? = nil) {
        guard !updateBusy else { setStatus("Đang ưu tiên cập nhật ASO2."); return }
        guard process == nil else { setStatus("Đang có phiên phát; dừng trước khi đổi cấu hình."); return }
        if let deadline=originalDeadline,deadline-ProcessInfo.processInfo.systemUptime<1 {setStatus("Đã hết thời lượng RTMP.");return}
        guard save(), let resources = Bundle.main.resourceURL else { return }
        let c = read(root.appendingPathComponent("rtmp.json"))
        guard let u = c["server"] as? String, validServer(u), let k = c["key"] as? String, !k.isEmpty else { setStatus("Nhập Server URL và Stream Key trước."); return }
        let folder = root.appendingPathComponent("session-"+UUID().uuidString)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
            let p = Process(); p.executableURL = resources.appendingPathComponent("engine/RTMPEngine")
            p.arguments = ["run",folder.path,String(selectedInt(resolution,fallback:720)),String(selectedInt(rate,fallback:15))]
            var env = ProcessInfo.processInfo.environment
            env["RTMP_FFMPEG"] = resources.appendingPathComponent("ffmpeg").path
            env["ALLSELF_RTMP_MINUTES530"] = String(selectedInt(duration,fallback:0)/60)
            env["ALLSELF_RTMP_TEST500"] = test ? "1" : "0"
            env["ALLSELF_RTMP_ENCODER501"] = (encoder.selectedItem?.representedObject as? String) == "hw" ? "h264_videotoolbox" : "libx264"
            env.removeValue(forKey:"ASO2_RTMP_REMAINING_SECONDS")
            if let deadline=originalDeadline {
                env["ASO2_RTMP_REMAINING_SECONDS"]=String(max(1,Int(deadline-ProcessInfo.processInfo.systemUptime)))
            }
            p.environment = env
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); process = p; session = folder; lastEvent = ""; stopping = false; stopStarted = nil
            activeRTMPHeight=selectedInt(resolution,fallback:720);activeRTMPFPS=selectedInt(rate,fallback:15)
            activeRTMPDuration=selectedInt(duration,fallback:0);activeRTMPEncoder=encoder.selectedItem?.representedObject as? String ?? "sw"
            activeRTMPTest=test
            activeRTMPDeadline=originalDeadline ?? ((test || activeRTMPDuration>0) ? ProcessInfo.processInfo.systemUptime+Double(test ? 60 : activeRTMPDuration) : nil)
            setStatus(test ? "Đang mở test màu 60 giây…" : "Đang phát qua Python TLS…")
        } catch { try? fm.removeItem(at: folder); setStatus("Không khởi động được bộ stream tích hợp.") }
    }
    @objc private func stopAll() {
        cancelAutoCapture()
        if let folder = botFolder {
            try? Data().write(to:folder.appendingPathComponent("stop-media"),options:.atomic)
        }
        stop()
    }
    @objc private func stop() {
        pendingRTMPChange=nil
        stopRTMPProcess()
    }
    private func stopRTMPProcess() {
        guard let p = process, p.isRunning else { return }
        if let folder = session {
            try? Data().write(to:folder.appendingPathComponent("stop.request"),options:.atomic)
        }
        if !stopping {
            stopping = true; stopStarted = Date(); setStatus("Đang dừng phát…")
            // The session file is checked by the worker even during FFmpeg probes.
            // Signal only as fallback when the worker fails to exit promptly.
            if session == nil { p.terminate() }
        }
    }
    private func tick() {
        defer {
            refreshStatusItemVisibility()
            if window?.isVisible == true {
                refreshDashboard()
                if currentPage=="settings" && Date().timeIntervalSince(modelRefreshAt)>120 {refreshAIModels()}
            }
        }
        tickBot()
        tickUpdate()
        if !quitting && !updateBusy && remote.state == .on && validToken(botToken) && botProcess?.isRunning != true && Date()>=botRetryAt {
            botRetryAt=Date().addingTimeInterval(20)
            startBot()
        }
        tickAwake()
        refreshScreenPermission()
        if stopping, let started = stopStarted, Date().timeIntervalSince(started) > 20, let p = process, p.isRunning {
            // Repeat the scoped request, never kill unrelated FFmpeg processes.
            p.terminate()
            stopStarted = Date()
            setStatus("RTMP đang dọn tiến trình; chưa xác nhận đã dừng.")
        }
        if let p = process, let folder = session {
            let d = read(folder.appendingPathComponent("rtmp-state.json"))
            if let m = d["message"] as? String, m != lastEvent, !stopping || !p.isRunning {
                lastEvent = m; setStatus(m)
                if let owner = botOwner, remote.state == .on, config["quiet"] as? Bool != true {
                    var params: [String:Any] = ["chat_id":owner,"text":m]
                    if d["phase"] as? String == "publishing", p.isRunning, !stopping {
                        params["reply_markup"]=["inline_keyboard":liveRTMPKeyboard(folder)]
                    }
                    botAPI("sendMessage",params:params) { _ in }
                }
            }
            if !p.isRunning {
                let wasStopping = stopping
                let change=pendingRTMPChange;pendingRTMPChange=nil
                process = nil; session = nil; stopping = false; stopStarted = nil
                try? fm.removeItem(at: folder)
                if let next=change,wasStopping,!quitting,!updateBusy,remote.state == .on,botOwner==next.owner,botToken==next.token,CGPreflightScreenCaptureAccess() {
                    resolution.selectItem(withTitle:String(next.height)+"p");rate.selectItem(withTitle:String(next.fps)+" FPS")
                    if let selection=duration.itemArray.first(where:{($0.representedObject as? String)==String(next.duration)}) {duration.select(selection)}
                    encoder.selectItem(at:next.encoder=="hw" ? 1 : 0)
                    start(test:false,originalDeadline:next.deadline)
                    if process==nil {botAPI("sendMessage",params:["chat_id":next.owner,"text":"Không khởi động lại được RTMP: "+status.stringValue]){_ in}}
                    return
                }
                if wasStopping {
                    setStatus("RTMP đã dừng.")
                    if let owner = botOwner, remote.state == .on { botAPI("sendMessage",params:["chat_id":owner,"text":"RTMP đã dừng."]) { _ in } }
                } else if d["phase"] as? String != "error" && d["phase"] as? String != "ended" { setStatus("Đã dừng phát.") }
                else { item.button?.title = "ASO2" }
                if quitting { stopBot(); NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }
    private func updatePairLabel() {
        ownerLabel.stringValue = botOwner == nil ? (pairCode.isEmpty ? "Bot chưa ghép đôi." : "Trong chat @"+botUsername+": /pair "+pairCode) : "Bot đã ghép đôi với chủ sở hữu."
    }
    @objc private func openBotChat() {
        guard textMatch(botUsername, #"^[A-Za-z0-9_]{5,32}$"#), let url = URL(string:"https://t.me/"+botUsername) else { setStatus("Chưa xác định được bot. Lưu Token và kiểm tra kết nối."); return }
        NSWorkspace.shared.open(url)
    }
    @objc private func pair() {
        guard remote.state == .on, saveBotPreferences(), validToken(botToken) else { setStatus("Bật điều khiển từ xa và nhập token bot riêng trước."); return }
        guard botReady, !botUsername.isEmpty else { setStatus("Bot chưa sẵn sàng nhận lệnh. Kiểm tra dòng kết nối bên dưới Token."); return }
        cancelAutoCapture();autoScreenshot.state = .off;try? write(["enabled":false],"auto-capture.json")
        botOwner = nil; config.removeValue(forKey:"owner"); pairCode = String(format:"%06d",Int.random(in:0...999999)); pairExpiry = Date().addingTimeInterval(300); try? write(config,"settings.json"); updatePairLabel()
        openBotChat()
    }
    private func botAPI(_ method: String, params: [String:Any], completion: @escaping (Any?) -> Void) {
        guard method == "sendMessage", botActive, let folder = botFolder else { completion(nil); return }
        let out = folder.appendingPathComponent("out",isDirectory:true)
        guard let count = try? fm.contentsOfDirectory(atPath:out.path).count, count < 128,
              let data = try? JSONSerialization.data(withJSONObject:params) else { completion(nil); return }
        let target = out.appendingPathComponent(String(format:"%020llu",UInt64(Date().timeIntervalSince1970*1000000))+"-"+UUID().uuidString+".json")
        do { try data.write(to:target,options:.atomic); try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path); completion(true) }
        catch { completion(nil) }
    }
    private func stopBot() {
        botActive = false; botReady = false; botUsername = ""; activeLauncherVersion = ""
        botConnection.stringValue = "Bot chưa kết nối."
        if let p = botProcess, p.isRunning { p.terminate() }
        botProcess = nil
        if let folder = botFolder { try? fm.removeItem(at:folder) }
        botFolder = nil; lastBotState = ""
    }
    private func startBot() {
        botRetryAt=Date().addingTimeInterval(20)
        stopBot()
        guard remote.state == .on, validToken(botToken), let resources = Bundle.main.resourceURL else { return }
        let folder = root.appendingPathComponent("bot-"+UUID().uuidString,isDirectory:true)
        do {
            for name in ["in","out","lifecycle"] { try fm.createDirectory(at:folder.appendingPathComponent(name),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:folder.path)
            let p = Process()
            p.executableURL = resources.appendingPathComponent("engine/RTMPEngine")
            p.arguments = ["telegram",root.path,folder.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); botFolder = folder; botProcess = p; botActive = true
            botConnection.stringValue = "Đang kiểm tra Token và kết nối Telegram..."
        } catch { try? fm.removeItem(at:folder); setStatus("Không khởi động được module Telegram.") }
    }
    // A notice is emitted once per process launch or real system wake, not on window focus.
    private func queueLifecycleNotice(_ reason:String) {
        guard remote.state == .on,let owner=botOwner,validToken(botToken) else {return}
        let now=Date()
        if reason=="wake" {
            guard now.timeIntervalSince(lastWakeNotice)>5 else {return}
            lastWakeNotice=now
        }
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
        lifecycleNotices.append(["kind":reason,"owner":owner,"timestamp":now.timeIntervalSince1970,"version":version])
        scheduleAutoCapture(reason)
        if lifecycleNotices.count>20 {lifecycleNotices.removeFirst(lifecycleNotices.count-20)}
    }
    @objc private func macDidWake(_ notification:Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self=self,!self.quitting else {return}
            self.queueLifecycleNotice("wake")
            if self.remote.state == .on && self.botProcess?.isRunning != true && !self.updateBusy {
                self.startBot()
            }
        }
    }
    private func flushLifecycleNotices(_ folder:URL,sharing:Bool) {
        guard remote.state == .on,let owner=botOwner else {lifecycleNotices.removeAll();return}
        let now=Date().timeIntervalSince1970
        lifecycleNotices=lifecycleNotices.filter {
            ($0["owner"] as? NSNumber)?.int64Value==owner &&
            now-($0["timestamp"] as? Double ?? 0)<86400
        }
        let dir=folder.appendingPathComponent("lifecycle",isDirectory:true)
        while !lifecycleNotices.isEmpty {
            guard let count=try? fm.contentsOfDirectory(atPath:dir.path).count,count<20 else {return}
            var notice=lifecycleNotices[0]
            notice["rtmp"]=process?.isRunning==true ? (stopping ? "stopping":"active"):"off"
            notice["photo"]=sharing
            notice["awake"]=displayAssertion != nil
            notice["screen"]=lastScreenPermission == true
            notice["updating"]=updateBusy
            let target=dir.appendingPathComponent(String(format:"%020llu",UInt64((notice["timestamp"] as? Double ?? now)*1000000))+"-"+UUID().uuidString+".json")
            do {
                let data=try JSONSerialization.data(withJSONObject:notice)
                try data.write(to:target,options:.atomic)
                try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
                lifecycleNotices.removeFirst()
            } catch {try? fm.removeItem(at:target);return}
        }
    }
    private func tickBot() {
        guard let folder = botFolder, let p = botProcess else { return }
        let state = read(folder.appendingPathComponent("state.json"))
        let media = read(folder.appendingPathComponent("media-state.json"))
        let sharing = media["active"] as? Bool == true
        mediaStatus.stringValue = (media["message"] as? String) ?? (mediaConsent.state == .on ? "Chia sẻ ảnh/video: được phép." : "Chia sẻ ảnh/video: tắt.")
        if sharing { item.button?.title = "● ASO2 · Ảnh/video" }
        else { item.button?.title = process != nil && !stopping ? "● ASO2" : "ASO2" }
        let name = state["username"] as? String ?? ""
        if textMatch(name, #"^[A-Za-z0-9_]{5,32}$"#) { botUsername = name }
        botReady = state["ready"] as? Bool == true
        if let v=state["launcher_version"] as? String,textMatch(v,#"^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$"#) {activeLauncherVersion=v}
        if p.isRunning { flushLifecycleNotices(folder,sharing:sharing);tickAutoCapture(folder,sharing:sharing) }
        if let s = state["status"] as? String {
            botConnection.stringValue = botUsername.isEmpty || s.contains("@"+botUsername) ? s : "@"+botUsername+" · "+s
        }
        if let s = state["status"] as? String, s != lastBotState {
            lastBotState = s
            if process == nil { setStatus(s) }
        }
        let inbox = folder.appendingPathComponent("in")
        if let urls = try? fm.contentsOfDirectory(at:inbox,includingPropertiesForKeys:nil).filter({$0.pathExtension == "json"}).sorted(by:{$0.lastPathComponent < $1.lastPathComponent}) {
            for url in urls.prefix(32) { let event = read(url); try? fm.removeItem(at:url); receive(event) }
        }
        if botReady, let owner = botOwner {
            let resultURL = root.appendingPathComponent("update-result.json")
            let result = read(resultURL)
            if (result["owner"] as? NSNumber)?.int64Value == owner, let message = result["message"] as? String {
                botAPI("sendMessage",params:["chat_id":owner,"text":message]) { sent in
                    if sent != nil { try? self.fm.removeItem(at:resultURL) }
                }
            }
        }
        if !p.isRunning { stopBot(); if process == nil { setStatus("Module Telegram đã dừng. Sẽ tự thử kết nối lại nếu điều khiển từ xa vẫn bật.") } }
    }
    @objc private func updateFromUI() { requestUpdate(botOwner ?? 0) }
    private func tickUpdate() {
        if let uid = pendingUpdateOwner {
            let sharing = botFolder.map { read($0.appendingPathComponent("media-state.json"))["active"] as? Bool == true || read($0.appendingPathComponent("file-state.json"))["active"] as? Bool == true } ?? false
            if Date().timeIntervalSince(pendingUpdateSince) > 120 {
                finishUpdateGate()
                reportUpdate(uid,"Không thể cập nhật: phiên Live chưa dừng sau 120 giây. Giữ nguyên ứng dụng.")
            } else if process?.isRunning != true && !sharing {
                pendingUpdateOwner = nil
                launchUpdate(uid)
            }
        }
        if let p = updateProcess, !p.isRunning {
            let rc = p.terminationStatus
            updateProcess = nil
            finishUpdateGate()
            if rc != 0 && read(root.appendingPathComponent("update-result.json")).isEmpty {
                reportUpdate(botOwner ?? 0,"Trình cập nhật thoát với mã "+String(rc)+". Kiểm tra trạng thái hoặc thử lại.")
            }
        }
        if let p = updateProcess, p.isRunning {
            let url = root.appendingPathComponent("update-worker.log")
            if let handle = try? FileHandle(forReadingFrom:url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                try? handle.seek(toOffset:size > 8192 ? size-8192 : 0)
                if let data = try? handle.readToEnd(), let log = String(data:data,encoding:.utf8),
                   let line = log.components(separatedBy:.newlines).last(where:{$0.contains("[Tổng")}) {
                    updateStatus.stringValue = line
                }
            }
        }
        let url = root.appendingPathComponent("update-result.json")
        let result = read(url)
        if let message = result["message"] as? String {
            updateStatus.stringValue = message
            if (result["owner"] as? NSNumber)?.int64Value == 0 { try? fm.removeItem(at:url) }
        }
    }
    private func reportUpdate(_ uid: Int64,_ message: String) {
        updateStatus.stringValue = message
        if uid != 0 { botAPI("sendMessage",params:["chat_id":uid,"text":message]) { _ in } }
    }
    private func finishUpdateGate() {
        pendingUpdateOwner = nil
        if let folder = botFolder { try? fm.removeItem(at:folder.appendingPathComponent("update-pending")) }
    }
    private func requestUpdate(_ uid: Int64) {
        guard !updateBusy else { reportUpdate(uid,"ASO2 đang cập nhật. Dùng /status để kiểm tra."); return }
        if let folder = botFolder {
            do { try Data().write(to:folder.appendingPathComponent("update-pending"),options:.atomic) }
            catch { reportUpdate(uid,"Không khóa được hàng đợi cập nhật; giữ nguyên app."); return }
        }
        pendingUpdateOwner = uid; pendingUpdateSince = Date()
        stopAll()
        reportUpdate(uid,"Ưu tiên cập nhật ASO2: đang dừng toàn bộ Live, tạm ngừng các lệnh khác.")
    }
    private func launchUpdate(_ uid: Int64) {
        func reply(_ message:String) { reportUpdate(uid,message) }
        guard let url = Bundle.main.url(forResource:"update-worker",withExtension:"sh"), let script = try? String(contentsOf:url,encoding:.utf8) else { finishUpdateGate(); reply("Bộ cập nhật không khả dụng.");return }
        do {
            let logURL = root.appendingPathComponent("update-worker.log")
            guard fm.createFile(atPath:logURL.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw CocoaError(.fileWriteUnknown) }
            let handle = try FileHandle(forWritingTo:logURL)
            let p = Process(); p.executableURL = URL(fileURLWithPath:"/bin/bash")
            p.arguments = ["-c",script,"aso2-update",root.path,String(uid)]
            p.standardInput = FileHandle.nullDevice; p.standardOutput = handle; p.standardError = handle
            try p.run(); try? handle.close(); updateProcess = p
            reply("Các phiên Live đã dừng. Đang kiểm tra và cập nhật ASO2.")
        } catch { finishUpdateGate(); reply("Không khởi động được bộ cập nhật ASO2.") }
    }
    private func sendBotMenu(to uid: Int64, prefix: String = "") {
        // Transport resolves the current data-only Telegram launcher layout.
        botAPI("sendMessage",params:["chat_id":uid,"text":prefix,"_aso2_menu":true]) { _ in }
    }
    private static func settingsModelID(_ id:String)->String {
        String(SHA256.hash(data:Data(id.utf8)).map{String(format:"%02x",$0)}.joined().prefix(20))
    }
    private func telegramSettings(_ uid:Int64, action:String="home", messageID:Int?=nil) {
        var page="home",notice=""
        let parts=action.split(separator:":").map(String.init)
        func yn(_ v:Bool)->String {v ? "Bật" : "Tắt"}
        func change(_ key:String,_ value:Any)->Bool {
            var next=config;next[key]=value
            do {try write(next,"settings.json");config=next;return true}
            catch {notice="Không lưu được cài đặt.";return false}
        }
        func select(_ popup:NSPopUpButton,_ value:String) {
            if let i=popup.itemArray.first(where:{($0.representedObject as? String)==value}) {popup.select(i)}
        }
        if ["home","general","rtmp","ai","permissions","awake"].contains(action) {page=action}
        else if parts.count==2 {
            let k=parts[0],v=parts[1],on=v=="on"
            switch k {
            case "login":
                page="general"
                if ["on","off"].contains(v) {
                    login.state=on ? .on:.off;changeLogin();notice=status.stringValue
                }
            case "hidden":
                page="general"
                if ["on","off"].contains(v),change("hidden",on) {hidden.state=on ? .on:.off;notice="Đã lưu."}
            case "quiet":
                page="general"
                if ["on","off"].contains(v),change("quiet",on) {notice="Đã lưu."}
            case "menubar":
                page="general"
                if ["on","off"].contains(v) {
                    menuBarVisible.state=on ? .on:.off;changeMenuBarVisibility();notice=status.stringValue
                }
            case "downloads":
                page="permissions"
                if ["on","off"].contains(v) {
                    var d=read(root.appendingPathComponent("file-share.json"));d["receive_downloads"]=on
                    do {try write(d,"file-share.json");refreshFileSharing();notice="Đã lưu."}
                    catch {notice="Không lưu được quyền nhận file."}
                }
            case "media":
                page="permissions"
                if v=="off" {mediaConsent.state = .off;changeMediaConsent();notice=mediaStatus.stringValue}
            case "files":
                page="permissions"
                if v=="off" {disableFileSharing();notice=fileStatus.stringValue}
            case "apps":
                page="permissions"
                if v=="off" {disableRemoteApps();notice=appsStatus.stringValue}
            case "autocapture":
                if v=="status" {autoTelegramPanel(uid,messageID:messageID);return}
                page="permissions"
                if v=="off" {disableAutoCapture();notice=autoScreenshotStatus.stringValue}
            case "height","fps","duration","encoder":
                page="rtmp"
                let allowed:[String:[String]]=["height":["480","720","1080"],"fps":["15","30","60"],"duration":["0","60","120","300","600","900","1800","3600","14400","86400"],"encoder":["sw","hw"]]
                if allowed[k]?.contains(v)==true {
                    let value:Any
                    if k=="encoder" {value=v} else {value=Int(v) ?? 0}
                    if change(k,value) {
                        let popup=k=="height" ? resolution : (k=="fps" ? rate : (k=="duration" ? duration:encoder))
                        select(popup,v);notice="Đã lưu cho lần Live tiếp theo; không tự bật hoặc khởi động lại Live."
                    }
                }
            case "awake":
                page="awake"
                if v=="off" {notice=releaseAwake() ? awakeSummary():"Không tắt được giữ sáng."}
                else if v=="always" {notice=setAwake(nil)}
                else if let n=Int(v),[15,30,60,120].contains(n) {notice=setAwake(n)}
            case "ai":
                page="ai"
                if v=="refresh" {refreshAIModels();notice="Đang tải danh sách model. Bấm Làm mới sau khi tải xong."}
                else if v=="off" {
                    var d=read(root.appendingPathComponent("ai-chat.json"));d["provider"]="off"
                    do {try write(d,"ai-chat.json");select(aiProvider,"off");aiStatus.stringValue="Đã tắt AI.";notice="Đã tắt AI, giữ nguyên phiên đăng nhập."}
                    catch {notice="Không lưu được AI."}
                }
            case "modelsopenai","modelsgemini":
                page=action
            case "modelopenai","modelgemini":
                page="ai"
                let provider=k=="modelopenai" ? "openai":"gemini"
                let matches=(catalogIDs[provider] ?? []).filter{Self.settingsModelID($0)==v}
                if matches.count==1,let model=matches.first {
                    var d=read(root.appendingPathComponent("ai-chat.json"))
                    let chosen=provider=="openai" ? "chatgpt":"gemini_cli"
                    d["provider"]=chosen;d[provider=="openai" ? "openai_model":"gemini_model"]=model
                    do {try write(d,"ai-chat.json");select(aiProvider,chosen);select(provider=="openai" ? openAIModel:geminiModel,model);aiStatus.stringValue="Đã lưu AI theo tài khoản.";notice="Đã chọn "+model}
                    catch {notice="Không lưu được AI."}
                } else {notice="Model không còn trong danh sách đã xác thực. Tải lại danh sách."}
            default:notice="Tùy chọn không hợp lệ."
            }
        }
        var rows=[[[String:String]]]()
        func button(_ title:String,_ cmd:String,_ selected:Bool=false)->[String:String] {
            ["text":(selected ? "✓ ":"")+title,"callback_data":"a2cfg:"+cmd]
        }
        func toggle(_ title:String,_ key:String,_ value:Bool) {
            rows.append([button(title+": Bật",key+":on",value),button("Tắt",key+":off",!value)])
        }
        var text="ASO2 · Cài đặt"
        switch page {
        case "general":
            text += "\nMở cùng hệ thống: "+yn(login.state == .on)+"\nMở ẩn: "+yn(hidden.state == .on)+"\nThông báo RTMP: "+yn(config["quiet"] as? Bool != true)+"\nIcon menu: "+yn(Self.menuBarPreference(config))
            toggle("Khởi động","login",login.state == .on)
            toggle("Mở ẩn","hidden",hidden.state == .on)
            toggle("Icon menu","menubar",Self.menuBarPreference(config))
            toggle("Im lặng RTMP","quiet",config["quiet"] as? Bool == true)
        case "rtmp":
            let h=config["height"] as? Int ?? 720,f=config["fps"] as? Int ?? 15,d=config["duration"] as? Int ?? 0,e=config["encoder"] as? String ?? "sw"
            text += " · RTMP\n\(h)p · \(f) FPS · "+(e=="hw" ? "GPU":"CPU")+"\nThời lượng: "+(d==0 ? "Không giới hạn":"\(d/60) phút")+"\nChỉ lưu cấu hình; không tự phát. Server, khóa phát và link riêng cấu hình trên Mac."
            rows.append([480,720,1080].map{button("\($0)p","height:\($0)",h==$0)})
            rows.append([15,30,60].map{button("\($0) FPS","fps:\($0)",f==$0)})
            rows.append([button("CPU","encoder:sw",e=="sw"),button("GPU","encoder:hw",e=="hw")])
            let times=[0,60,120,300,600,900,1800,3600,14400,86400]
            for i in stride(from:0,to:times.count,by:3) {rows.append(times[i..<min(i+3,times.count)].map{button($0==0 ? "∞":"\($0/60)p","duration:\($0)",d==$0)})}
        case "permissions":
            let files=read(root.appendingPathComponent("file-share.json")),a=autoConfig()
            text += " · Quyền và file\nNhận Downloads: "+yn(files["receive_downloads"] as? Bool == true)+"\nChia sẻ thư mục: "+yn(files["enabled"] as? Bool == true)+"\nẢnh/video: "+yn(mediaConsent.state == .on)+"\nẢnh tự động: "+yn(autoEnabled(a))+"\n"+appsStatus.stringValue+"\n"+screenPermission.stringValue+"\nBật lại quyền chia sẻ, mở app từ xa, ảnh tự động và quyền hệ thống tại Mac."
            toggle("Nhận file","downloads",files["receive_downloads"] as? Bool == true)
            rows.append([button("Tắt chia sẻ file","files:off"),button("Tắt mở app","apps:off")])
            rows.append([button("Tắt ảnh/video","media:off"),button("Ảnh tự động","autocapture:status")])
        case "awake":
            text += "\n"+awakeSummary()
            rows.append([15,30,60].map{button("\($0)p","awake:\($0)")})
            rows.append([button("120p","awake:120"),button("Luôn bật","awake:always"),button("Tắt","awake:off")])
        case "ai":
            let d=read(root.appendingPathComponent("ai-chat.json")),provider=d["provider"] as? String ?? "off"
            text += " · AI\nĐang dùng: "+(provider=="chatgpt" ? "ChatGPT":(provider=="gemini_cli" ? "Gemini":"Tắt"))+"\nModel: "+(provider=="chatgpt" ? d["openai_model"] as? String ?? "—":(provider=="gemini_cli" ? d["gemini_model"] as? String ?? "—":"—"))+"\nĐăng nhập và cấp quyền tài khoản trên Mac."
            rows.append([button("ChatGPT","modelsopenai:0",provider=="chatgpt"),button("Gemini","modelsgemini:0",provider=="gemini_cli"),button("Tắt","ai:off",provider=="off")])
            rows.append([button("Tải danh sách model","ai:refresh")])
        default:
            if parts.count==2,["modelsopenai","modelsgemini"].contains(parts[0]),let n=Int(parts[1]) {
                let provider=parts[0]=="modelsopenai" ? "openai":"gemini"
                let ids=(catalogIDs[provider] ?? []).sorted(),last=max(0,(ids.count-1)/8),idx=max(0,min(last,n))
                text += " · "+(provider=="openai" ? "ChatGPT":"Gemini")+"\n\(ids.count) model · trang \(idx+1)/\(last+1)"
                if ids.isEmpty {text += "\nChưa tải model đã xác thực. Đăng nhập trên Mac hoặc tải danh sách ở mục AI."}
                for model in ids.dropFirst(idx*8).prefix(8) {rows.append([button(model,(provider=="openai" ? "modelopenai:":"modelgemini:")+Self.settingsModelID(model))])}
                var nav=[[String:String]]()
                if idx>0 {nav.append(button("←",parts[0]+":\(idx-1)"))}
                if idx<last {nav.append(button("→",parts[0]+":\(idx+1)"))}
                if !nav.isEmpty {rows.append(nav)}
                rows.append([button("← AI","ai")])
            } else {
                text += "\nChọn nhóm để xem trạng thái và thay đổi cài đặt trực tiếp."
                rows.append([button("Khởi động & giao diện","general"),button("RTMP","rtmp")])
                rows.append([button("AI & model","ai"),button("Quyền & file","permissions")])
                rows.append([button("Giữ sáng","awake"),button("Ảnh tự động","autocapture:status")])
                text += "\nCấu hình bot, đăng nhập, khóa phát và cấp quyền bảo mật thực hiện trên Mac."
                page="home"
            }
        }
        if !notice.isEmpty {text += "\n\n"+notice}
        if page != "home" {rows.append([button("← Cài đặt","home"),button("↻ Làm mới",page)])}
        var params:[String:Any]=["chat_id":uid,"text":text,"reply_markup":["inline_keyboard":rows]]
        if let mid=messageID,mid>0 {params["_aso2_edit_message"]=mid}
        botAPI("sendMessage",params:params){_ in}
    }
    private func receive(_ u: [String:Any]) {
        guard remote.state == .on, let m = u["message"] as? [String:Any], let chat = m["chat"] as? [String:Any], let sender = m["from"] as? [String:Any], chat["type"] as? String == "private", sender["is_bot"] as? Bool != true, let uid = (sender["id"] as? NSNumber)?.int64Value, (chat["id"] as? NSNumber)?.int64Value == uid, let text = m["text"] as? String, let date = m["date"] as? NSNumber, abs(Date().timeIntervalSince1970-date.doubleValue) < 120 else { return }
        func reply(_ s:String) { botAPI("sendMessage",params:["chat_id":uid,"text":s]) { _ in } }
        if botOwner == nil {
            if ["/start","/help","/h","/pair","/menu","/launcher"].contains(text) { reply("Đây là ASO2. Tạo mã trong ứng dụng Mac, rồi gửi /pair kèm mã 6 số tại đây."); return }
            if !pairCode.isEmpty && Date() < pairExpiry && text == "/pair "+pairCode {
                var paired = config; paired["owner"] = uid
                do {
                    try write(paired,"settings.json"); config = paired; botOwner = uid; pairCode = ""; updatePairLabel(); sendBotMenu(to:uid,prefix:"Đã ghép đôi ASO2.")
                } catch { reply("Không lưu được ghép đôi trên Mac. Thử lại.") }
            }; return
        }
        guard uid == botOwner else { return }
        if text.hasPrefix("/rtmpcontrol ") {
            let parts=text.split(separator:" ")
            guard parts.count==3,let folder=session,Self.rtmpSessionID(folder)==String(parts[1]),process?.isRunning==true else {reply("Nút thuộc phiên RTMP cũ hoặc Live đã dừng.");return}
            let action=String(parts[2])
            if action=="stop" {stop();reply("Đã yêu cầu dừng Live RTMP.");return}
            guard !updateBusy,!quitting,!stopping,!activeRTMPTest,CGPreflightScreenCaptureAccess() else {reply("Chưa thể đổi chất lượng trong trạng thái hiện tại.");return}
            var height=activeRTMPHeight,fps=activeRTMPFPS
            if ["p480","p720","p1080"].contains(action),let n=Int(action.dropFirst()) {height=n}
            else if ["fps15","fps30","fps60"].contains(action),let n=Int(action.dropFirst(3)) {fps=n}
            else {return}
            if height==activeRTMPHeight && fps==activeRTMPFPS {reply("RTMP đang phát ở chất lượng này.");return}
            if let deadline=activeRTMPDeadline,deadline-ProcessInfo.processInfo.systemUptime<5 {reply("RTMP sắp hết thời lượng; không khởi động lại.");return}
            pendingRTMPChange=(uid,botToken,height,fps,activeRTMPDuration,activeRTMPEncoder,activeRTMPDeadline)
            stopRTMPProcess()
            reply("Đang chuyển sang "+String(height)+"p · "+String(fps)+" FPS. Live sẽ kết nối lại.")
            return
        }
        if updateActions.contains(text) { requestUpdate(uid); return }
        if updateBusy && !["/status","/stoplive","/liveoff","/rtmpoff"].contains(text) {
            reply("Đang ưu tiên cập nhật ASO2. Lệnh này không được chạy."); return
        }
        if text == "/awake" {reply(setAwake(nil));return}
        if text == "/awakeoff" {reply(releaseAwake() ? awakeSummary() : "Không giải phóng được chế độ giữ sáng.");return}
        if text == "/awakestatus" {reply(awakeSummary());return}
        if text.hasPrefix("/awake") {
            let value=String(text.dropFirst(6)).trimmingCharacters(in:.whitespacesAndNewlines)
            guard let n=Int(value),(1...1440).contains(n) else {reply("Dùng /awake 30, /awake hoặc /awakeoff. Thời lượng 1–1440 phút.");return}
            reply(setAwake(n));return
        }
        if text == "/running" {showRunning(uid,page:0,closing:false);return}
        if text == "/close" {showRunning(uid,page:0,closing:true);return}
        if text.hasPrefix("/running "),let p=Int(text.dropFirst(9)),(0...999).contains(p) {showRunning(uid,page:p,closing:false);return}
        if text.hasPrefix("/close "),let p=Int(text.dropFirst(7)),(0...999).contains(p) {showRunning(uid,page:p,closing:true);return}
        if text.hasPrefix("/appcloseask ") {closeRunning(uid,key:String(text.dropFirst(13)),confirm:false);return}
        if text.hasPrefix("/appcloseconfirm ") {closeRunning(uid,key:String(text.dropFirst(17)),confirm:true);return}
        if text == "/system" {
            let rows=[[["text":"↻ Làm mới","callback_data":"a2:main:system"],["text":"Menu","callback_data":"a2:main:main"]]]
            botAPI("sendMessage",params:["chat_id":uid,"text":systemSummary(),"reply_markup":["inline_keyboard":rows]]){_ in};return
        }
        if text == "/apps" {showApps(uid,page:0);return}
        if text.hasPrefix("/apps "),let p=Int(text.dropFirst(6)),(0...999).contains(p) {showApps(uid,page:p);return}
        if text.hasPrefix("/appopen ") {launchRemoteApp(uid,key:String(text.dropFirst(9)));return}
        if ["/start","/menu"].contains(text) { sendBotMenu(to:uid); return }
        if text == "/status" {
            let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
            reply("ASO2 "+version+" · "+(process == nil ? "Chưa phát RTMP" : (stopping ? "Đang dừng RTMP" : "Đang phát RTMP"))+"\n"+botConnection.stringValue+"\n"+mediaStatus.stringValue+"\n"+screenPermission.stringValue+"\n"+awakeSummary()+"\n"+updateStatus.stringValue); return
        }
        if text == "/stoplive" { stopAll(); reply("Đã yêu cầu dừng toàn bộ Live."); return }
        let autoMessageID=(u["_aso2_auto_message_id"] as? NSNumber)?.intValue
        if text == "/autocapturestatus" {autoTelegramPanel(uid,messageID:autoMessageID);return}
        if text == "/autocaptureoff" {disableAutoCapture();autoTelegramPanel(uid,messageID:autoMessageID,notice:autoScreenshotStatus.stringValue);return}
        if text.hasPrefix("/autocapturedelay ") {
            guard let n=Int(text.dropFirst("/autocapturedelay ".count)),Self.autoDelays.contains(n) else{return}
            var d=autoConfig()
            guard autoEnabled(d),autoScreenshot.state == .on,mediaConsent.state == .on,d["remoteDelay"] as? Bool == true else {
                autoTelegramPanel(uid,messageID:autoMessageID,notice:"Chưa cấp quyền đổi thời gian. Bật tùy chọn trên Mac rồi bấm Làm mới.");return
            }
            if d["delay"] as? Int == n {autoTelegramPanel(uid,messageID:autoMessageID);return}
            d["delay"]=n;d["id"]=UUID().uuidString
            do {
                try write(d,"auto-capture.json");cancelAutoCapture()
                if let item=autoDelay.itemArray.first(where:{($0.representedObject as? String)==String(n)}) {autoDelay.select(item)}
                refreshAutoDelayGrid()
                autoScreenshotStatus.stringValue="Đã lưu thời gian cho lần khởi động/thức dậy tiếp theo."
                autoTelegramPanel(uid,messageID:autoMessageID,notice:autoScreenshotStatus.stringValue)
            } catch {autoTelegramPanel(uid,messageID:autoMessageID,notice:"Không lưu được thời gian.")}
            return
        }
        let settingsMessageID=(u["_aso2_settings_message_id"] as? NSNumber)?.intValue
        if text == "/settings" {telegramSettings(uid,messageID:settingsMessageID);return}
        if text.hasPrefix("/asoconfig ") {
            telegramSettings(uid,action:String(text.dropFirst("/asoconfig ".count)),messageID:settingsMessageID);return
        }
        if ["/loginon","/loginoff"].contains(text) {
            login.state = text == "/loginon" ? .on : .off; changeLogin()
            reply(status.stringValue+"\nMở cùng hệ thống: "+(login.state == .on ? "Bật" : "Tắt")); return
        }
        if ["/hiddenon","/hiddenoff","/quiet","/unquiet"].contains(text) {
            var next = config
            if text == "/hiddenon" || text == "/hiddenoff" { next["hidden"] = text == "/hiddenon" }
            else { next["quiet"] = text == "/quiet" }
            do {
                try write(next,"settings.json"); config = next
                hidden.state = config["hidden"] as? Bool == true ? .on : .off
                reply("Đã cập nhật cài đặt ASO2.")
            } catch { reply("Không lưu được cài đặt.") }
            return
        }
        if text == "/log" {
            let d = read(root.appendingPathComponent("rtmp-last-diagnostic.json"))
            reply("ASO2 · Chẩn đoán\n"+(d["message"] as? String ?? "Chưa có lỗi RTMP.")); return
        }
        if text == "/hide" {
            botAPI("sendMessage",params:["chat_id":uid,"text":"Đã ẩn bàn phím. Gửi /menu để mở lại.","reply_markup":["remove_keyboard":true]]) { _ in }; return
        }
        if text == "/version" { reply("ASO2 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") · Telegram core 1.0.36"); return }
        if ["/help","/h"].contains(text) {
            reply("""
            ASO2 · Toàn bộ lệnh hỗ trợ

            ĐIỀU KHIỂN
            /menu · bảng điều khiển
            /start · bắt đầu
            /status · trạng thái
            /version · phiên bản
            /settings · bảng cài đặt tương tác
            /update · cập nhật ASO2
            /launcher · cập nhật riêng menu Telegram
            /help · hướng dẫn
            /newchat · xóa ngữ cảnh chat AI
            /c = /chat · gửi cả lô file sang AI, tự thêm “Phân tích tài liệu này”, không lưu Downloads
            /c câu hỏi · chat văn bản
            Tin nhắn thường · chat với AI đã chọn trong Cài đặt

            LIVE ẢNH & CHỤP/QUAY
            /live · không giới hạn
            /live5 hoặc /live 5 · số phút (1–1440)
            /livestatus · trạng thái Live ảnh
            /liveoff · dừng Live ảnh
            /livei1 /livei2 /livei5 · khoảng cách ảnh
            /livep480 /livep720 /livep1080 · độ phân giải
            /liveq45 /liveq65 /liveq85 · chất lượng JPEG
            /liveinfo · bật/tắt thông tin ảnh
            /s · chụp màn hình
            /r5 /r15 /r30 /r60 · quay màn hình theo giây
            /stoplive · dừng toàn bộ Live

            RTMP
            /rtmp · phát không giới hạn
            /rtmp5 hoặc /rtmp 5 · số phút (1–1440)
            /rtmpoff · dừng phát
            /rtmpstatus · trạng thái
            /rtmpp480 /rtmpp720 /rtmpp1080 · độ phân giải
            /rtmpfps15 /rtmpfps30 /rtmpfps60 · tốc độ khung hình
            /rtmpsw /rtmphw /rtmpauto · bộ mã hóa
            /rtmptest · test màu 60 giây
            /rtmpdiag · lỗi gần nhất
            /rtmpview · mở kênh LIVE
            /rtmpopen · bắt đầu phát và mở kênh

            FILE & ỨNG DỤNG
            /files · duyệt thư mục cơ bản
            /files Downloads · mở thư mục
            /get Downloads/tên_file · tải file
            /mkdir Downloads/tên_thư_mục · tạo thư mục
            /put · hướng dẫn nhận file; gửi file trực tiếp để lưu Downloads
            /apps · danh sách ứng dụng
            /apps 1 · trang thứ hai (trang đầu là 0)
            /running · ứng dụng đang mở
            /close · chọn ứng dụng để đóng, xác nhận trước khi thoát
            /system · thông tin hệ thống Mac

            GIỮ SÁNG & CÀI ĐẶT
            /awake · giữ sáng liên tục
            /awake30 hoặc /awake 30 · giữ sáng theo phút (1–1440)
            /awakeoff · tắt giữ sáng
            /awakestatus · thời gian còn lại
            /loginon /loginoff · mở cùng hệ thống
            /hiddenon /hiddenoff · mở ẩn cửa sổ
            /quiet /unquiet · tắt/bật thông báo RTMP
            /log · chẩn đoán RTMP
            /hide · ẩn bàn phím
            /pair mã_6_số · ghép đôi khi chưa có chủ sở hữu

            Lệnh tương thích cũ: /updateaso, /updateaso2, /install = /update; /h = /help; /livem5 = /live5.
            """);return
        }
        guard let cmd = u["aso2_rtmp"] as? String else { reply("Lệnh này chưa được tích hợp vào ASO2. Dùng /menu để xem."); return }
        if cmd == "minutes:invalid" { reply("Thời lượng hợp lệ: 1–1440 phút."); return }
        if cmd == "off" { stop(); reply(process?.isRunning == true ? "Đã yêu cầu dừng RTMP; sẽ báo khi đã dừng." : "RTMP đã tắt."); return }
        if cmd == "status" { reply(status.stringValue); return }
        if cmd == "diag" { reply(read(root.appendingPathComponent("rtmp-last-diagnostic.json"))["message"] as? String ?? "Chưa có lỗi."); return }
        if cmd == "view" || cmd == "open" {
            if cmd == "open" && process == nil { duration.selectItem(at:0); start(test:false) }
            let link = trim(watch.stringValue)
            if let folder=session,process?.isRunning==true,!stopping {
                botAPI("sendMessage",params:["chat_id":uid,"text":"Điều khiển Live RTMP","reply_markup":["inline_keyboard":liveRTMPKeyboard(folder)]]){_ in}
            } else if !link.isEmpty && validWatch(link) { botAPI("sendMessage",params:["chat_id":uid,"text":"Mở kênh rồi bấm thanh LIVE.","reply_markup":["inline_keyboard":[[["text":"Mở kênh LIVE","url":link]]]]]) { _ in } }
            else { reply("Chưa cấu hình link bài đăng riêng.") }
            return
        }
        guard process == nil else { reply("Dừng phiên hiện tại bằng /rtmpoff trước khi đổi cấu hình."); return }
        if cmd == "start" { duration.selectItem(at:0) }
        else if cmd.hasPrefix("minutes:"), let n = Int(cmd.dropFirst(8)), (1...1440).contains(n) {
            let val = String(n*60)
            if let item = duration.itemArray.first(where: { ($0.representedObject as? String) == val }) { duration.select(item) }
            else { duration.addItem(withTitle:"\(n) phút"); duration.lastItem?.representedObject = val; duration.select(duration.lastItem) }
        } else if cmd.hasPrefix("fps") { rate.selectItem(withTitle:String(cmd.dropFirst(3))+" FPS") }
        else if ["480","720","1080"].contains(cmd) { resolution.selectItem(withTitle:cmd+"p") }
        else if cmd == "sw" { encoder.selectItem(at:0) }
        else if cmd == "hw" || cmd == "auto" { encoder.selectItem(at:1) }
        else if cmd != "start" && cmd != "test" { return }
        start(test:cmd == "test"); reply(status.stringValue)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        NSWorkspace.shared.notificationCenter.removeObserver(self,name:NSWorkspace.didWakeNotification,object:nil)
        _ = releaseAwake()
        if let p = process, p.isRunning { quitting = true; stopAll(); return .terminateLater }
        stopAll(); stopBot()
        return .terminateNow
    }
}
if CommandLine.arguments.dropFirst().first == "--app-page-selftest" {
    let ok=Controller.appPageSelftest() && Controller.menuBarSelftest() && Controller.rtmpKeyboardSelftest() && Controller.autoDelaySelftest() && AIModelCatalog.selftest()
    if ok {print("ASO2_AI_MODEL_CATALOG_PARSE_PASS")}
    if ok {print("ASO2_MENU_BAR_PREFERENCE_PASS")}
    if ok {print("ASO2_RTMP_INLINE_CONTROLS_PASS")}
    if ok {print("ASO2_APP_PAGE_100_PASS")}
    exit(ok ? 0 : 1)
}
let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
