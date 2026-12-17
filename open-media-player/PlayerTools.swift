import Foundation
import SwiftUI
import AppKit
import AVFoundation
import CryptoKit
import Darwin

// Independent utilities: keep expensive audio analysis and settings types
// outside the player UI compilation unit, without changing runtime algorithms.
private typealias OMPState<Value> = SwiftUI.State<Value>

enum OMPModuleInstallEvent:Sendable{
    case stage(String)
    case transfer(Int64,Int64,Double)
    case log(String)
}
private final class OMPModuleDownloadDelegate:NSObject,URLSessionDownloadDelegate,@unchecked Sendable{
    let destination:URL
    let report:@Sendable (OMPModuleInstallEvent)->Void
    private let started=ProcessInfo.processInfo.systemUptime
    private var lastUpdate=0.0
    private var continuation:CheckedContinuation<HTTPURLResponse,Error>?
    private var result:Result<HTTPURLResponse,Error>?
    init(destination:URL,report:@escaping @Sendable (OMPModuleInstallEvent)->Void){
        self.destination=destination;self.report=report
    }
    func download(_ request:URLRequest) async throws->HTTPURLResponse{
        try await withCheckedThrowingContinuation{continuation in
            self.continuation=continuation
            let config=URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest=90;config.timeoutIntervalForResource=180
            let queue=OperationQueue();queue.maxConcurrentOperationCount=1
            let session=URLSession(configuration:config,delegate:self,delegateQueue:queue)
            session.downloadTask(with:request).resume()
        }
    }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64){
        if totalBytesWritten>=16_000_000{downloadTask.cancel();return}
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastUpdate>=0.15 || totalBytesWritten==totalBytesExpectedToWrite{
            lastUpdate=now
            report(.transfer(totalBytesWritten,totalBytesExpectedToWrite,Double(totalBytesWritten)/max(0.01,now-started)))
        }
    }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL){
        do{
            guard let response=downloadTask.response as? HTTPURLResponse else{throw URLError(.badServerResponse)}
            report(.log("HTTP "+String(response.statusCode)+" · "+(response.url?.host ?? "")))
            guard (200...299).contains(response.statusCode),response.url?.scheme=="https" else{throw URLError(.badServerResponse)}
            try FileManager.default.moveItem(at:location,to:destination)
            let bytes=(try FileManager.default.attributesOfItem(atPath:destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            report(.transfer(bytes,response.expectedContentLength,Double(bytes)/max(0.01,ProcessInfo.processInfo.systemUptime-started)))
            result = .success(response)
        }catch{result = .failure(error)}
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        let final:Result<HTTPURLResponse,Error>
        if let error{final = .failure(error)}else{final=result ?? .failure(URLError(.cannotCreateFile))}
        continuation?.resume(with:final);continuation=nil
        session.finishTasksAndInvalidate()
    }
}
enum OMPPhotoMetadataTool {
    struct Output {
        let code:Int32
        let text:String
        let errors:String
        var message:String{[text,errors].filter{!$0.isEmpty}.joined(separator:"\n")}
    }
    static let moduleVersion="13.65"
    private static var moduleRoot:URL?{
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appendingPathComponent("Open Media Player",isDirectory:true)
            .appendingPathComponent("Modules",isDirectory:true)
    }
    private static var moduleDirectory:URL?{
        moduleRoot?.appendingPathComponent("ExifTool-"+moduleVersion,isDirectory:true)
    }
    private static func moduleError(_ description:String)->NSError{
        NSError(domain:"OpenMediaPlayer.ExifTool",code:1,userInfo:[NSLocalizedDescriptionKey:description])
    }
    static func installModule(report:@escaping @Sendable (OMPModuleInstallEvent)->Void) async throws{
        report(.stage("Preparing module installation"))
        report(.log("ExifTool "+moduleVersion))
        let fm=FileManager.default
        guard let root=moduleRoot,let target=moduleDirectory,
              fm.isExecutableFile(atPath:"/usr/bin/perl"),
              let remote=URL(string:"https://downloads.sourceforge.net/project/exiftool/Image-ExifTool-"+moduleVersion+".tar.gz") else{
            throw moduleError(I18n.text("This Mac cannot install the metadata module."))
        }
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let staging=root.appendingPathComponent(".exiftool-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer{try? fm.removeItem(at:staging)}
        var request=URLRequest(url:remote)
        request.timeoutInterval=90
        report(.log(remote.absoluteString))
        report(.stage("Downloading module"))
        let download=staging.appendingPathComponent("module.tar.gz")
        let response=try await OMPModuleDownloadDelegate(destination:download,report:report).download(request)
        guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),
              response.url?.scheme=="https",
              let size=(try fm.attributesOfItem(atPath:download.path)[.size]) as? NSNumber,
              size.int64Value>0,size.int64Value<16_000_000 else{
            throw moduleError(I18n.text("Module download failed. Please try again."))
        }
        report(.stage("Checking SHA-256"))
        let archive=try Data(contentsOf:download)
        let checksum=SHA256.hash(data:archive).map{String(format:"%02x",$0)}.joined()
        guard checksum=="bf3b7b3ab7da81a22245f53b77929cddcb1c5d22aeb9d77bb55905e265338b01" else{
            throw moduleError(I18n.text("Module verification failed. Please try again."))
        }
        report(.log("SHA-256: "+checksum))
        report(.stage("Extracting module"))
        let unpack=Process(),unpackLog=staging.appendingPathComponent("extract.log")
        guard fm.createFile(atPath:unpackLog.path,contents:nil),let handle=try? FileHandle(forWritingTo:unpackLog) else{throw moduleError("Cannot create extraction log")}
        defer{try? handle.close()}
        unpack.executableURL=URL(fileURLWithPath:"/usr/bin/tar")
        unpack.arguments=["-xzf",download.path,"-C",staging.path]
        unpack.standardOutput=FileHandle.nullDevice;unpack.standardError=handle
        try unpack.run();unpack.waitUntilExit()
        try? handle.synchronize()
        report(.log("tar · exit "+String(unpack.terminationStatus)))
        if let detail=try? String(contentsOf:unpackLog,encoding:.utf8),!detail.isEmpty{report(.log(String(detail.prefix(4000))))}
        let extracted=staging.appendingPathComponent("Image-ExifTool-"+moduleVersion,isDirectory:true)
        let script=extracted.appendingPathComponent("exiftool")
        guard unpack.terminationStatus==0,fm.isExecutableFile(atPath:script.path),
              fm.fileExists(atPath:extracted.appendingPathComponent("lib/Image/ExifTool.pm").path) else{
            throw moduleError(I18n.text("Module installation failed. Please try again."))
        }
        report(.stage("Checking installed module version"))
        let test=Process(),output=Pipe()
        test.executableURL=script;test.arguments=["-ver"];test.standardOutput=output;test.standardError=FileHandle.nullDevice
        try test.run()
        let actual=String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        test.waitUntilExit()
        guard test.terminationStatus==0,actual==moduleVersion else{
            throw moduleError(I18n.text("Module verification failed. Please try again."))
        }
        report(.log("exiftool -ver: "+actual+" · exit "+String(test.terminationStatus)))
        report(.stage("Installing verified module"))
        if fm.fileExists(atPath:target.path){try fm.removeItem(at:target)}
        try fm.moveItem(at:extracted,to:target)
        report(.stage("Module installation complete"))
    }
    static func executable()->URL?{
        if let script=moduleDirectory?.appendingPathComponent("exiftool"),
           FileManager.default.isExecutableFile(atPath:script.path){return script}
        let fixed=["/opt/homebrew/bin/exiftool","/usr/local/bin/exiftool","/usr/bin/exiftool","/opt/local/bin/exiftool"]
        let path=(ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator:":").map(String.init).filter{$0.hasPrefix("/")}.map{$0+"/exiftool"}
        return (fixed+path).first(where:{FileManager.default.isExecutableFile(atPath:$0)}).map{URL(fileURLWithPath:$0)}
    }
    static func validTag(_ key:String)->Bool{
        guard key.range(of:"^[A-Za-z0-9_-]+:[A-Za-z0-9_]+$",options:.regularExpression) != nil,
              let group=key.split(separator:":").first?.lowercased(),let tag=key.split(separator:":").last?.lowercased() else{return false}
        return !["file","system","exiftool","composite","icc_profile","quicktime","zip"].contains(group) && tag != "all"
    }
    static func run(_ args:[String],url:URL)->Output{
        guard let tool=executable() else{return Output(code:-1,text:"",errors:I18n.text("ExifTool is not installed."))}
        let process=Process(),out=Pipe(),errURL=FileManager.default.temporaryDirectory.appendingPathComponent("omp-exif-"+UUID().uuidString)
        guard FileManager.default.createFile(atPath:errURL.path,contents:nil),let err=try? FileHandle(forWritingTo:errURL) else{return Output(code:-1,text:"",errors:"Cannot create metadata log")}
        defer{try? err.close();try? FileManager.default.removeItem(at:errURL)}
        process.executableURL=tool;process.arguments=args+["--",url.path];process.standardOutput=out;process.standardError=err
        do{
            try process.run()
            let data=out.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
            let errors=(try? String(contentsOf:errURL,encoding:.utf8)) ?? ""
            return Output(code:process.terminationStatus,text:String(decoding:data,as:UTF8.self),errors:errors)
        }catch{return Output(code:-1,text:"",errors:error.localizedDescription)}
    }
    static func read(_ url:URL)->([String:String],String){
        let result=run(["-j","-G1","-s","-n","-a","-EXIF:all","-XMP:all","-IPTC:all","-MakerNotes:all"],url:url)
        guard result.code==0,let data=result.text.data(using:.utf8),let raw=try? JSONSerialization.jsonObject(with:data) as? [[String:Any]],let values=raw.first else{return([:],result.message)}
        var rows:[String:String]=[:]
        for (key,value) in values where key != "SourceFile" && key.contains(":"){
            rows[key]=(value as? [Any])?.map{String(describing:$0)}.joined(separator:" | ") ?? String(describing:value)
        }
        return(rows,result.errors)
    }
    static func write(_ changes:[String:String],url:URL)->Output{
        guard !changes.isEmpty,changes.keys.allSatisfy({validTag($0) || ($0=="GPS:all" && changes[$0]=="")}) else{return Output(code:-1,text:"",errors:I18n.text("Invalid metadata tag."))}
        // Default ExifTool behavior retains the original _original backup.
        let args=["-n","-sep"," | "]+changes.keys.sorted().map{"-"+$0+"="+(changes[$0] ?? "")}
        return run(args,url:url)
    }
}

enum OMPLyricsCommunity {
    struct Payload:Encodable {
        let trackName:String
        let artistName:String
        let albumName:String
        let duration:Double
        let plainLyrics:String
        let syncedLyrics:String
    }
    struct Challenge:Decodable {let prefix:String;let target:String}
    struct Existing:Decodable {let id:Int;let plainLyrics:String?;let syncedLyrics:String?;let trackName:String?;let artistName:String?;let albumName:String?;let duration:Double?}
    struct Receipt {let published:Bool;let url:URL;let verifiedID:Bool}
    static func issue(_ message:String)->NSError {NSError(domain:"LRCLIB",code:1,userInfo:[NSLocalizedDescriptionKey:message])}
    static func request(_ url:URL,method:String="GET")->URLRequest {
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:30)
        req.setValue("no-cache",forHTTPHeaderField:"Cache-Control")
        req.httpMethod=method
        req.setValue("Open Media Player (https://github.com/trisanghy/open-media-player)",forHTTPHeaderField:"User-Agent")
        return req
    }
    static func send(_ req:URLRequest) async throws -> (Data,HTTPURLResponse) {
        let (data,response)=try await URLSession.shared.data(for:req)
        guard let http=response as? HTTPURLResponse else{throw URLError(.badServerResponse)}
        if http.statusCode==429 || http.statusCode==503 {throw issue("LRCLIB is busy. Retry later.")}
        return (data,http)
    }
    // The server normalizes accented metadata and identifies tracks by album and duration.
    static func folded(_ value:String?) -> String {
        (value ?? "").folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .replacingOccurrences(of:"đ",with:"d").replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func songLines(_ text:String) -> [TimedLyric] {
        EnrichmentTools.lrc(text).filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !OMPLyricExport.isCredit($0.text)}
    }
    static func cleanPlain(_ text:String) -> String {
        OMPLyricExport.withoutCredit(text).components(separatedBy:.newlines)
            .map{$0.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping}
            .filter{!$0.isEmpty}.joined(separator:"\n")
    }
    static func metadataMatches(_ row:Existing,_ payload:Payload) -> Bool {
        row.id>0 && folded(row.trackName)==folded(payload.trackName) && folded(row.artistName)==folded(payload.artistName) &&
            (payload.albumName.isEmpty || folded(row.albumName)==folded(payload.albumName)) &&
            abs((row.duration ?? -100)-payload.duration)<=2
    }
    static func matches(_ row:Existing,_ payload:Payload) -> Bool {
        guard metadataMatches(row,payload) else{return false}
        if payload.syncedLyrics.isEmpty {
            return cleanPlain(row.plainLyrics ?? "")==cleanPlain(payload.plainLyrics) && !cleanPlain(payload.plainLyrics).isEmpty
        }
        let actual=songLines(row.syncedLyrics ?? ""), expected=songLines(payload.syncedLyrics)
        guard !expected.isEmpty,actual.count==expected.count else{return false}
        return zip(actual,expected).allSatisfy{pair in
            abs(pair.0.seconds-pair.1.seconds)<0.005 &&
            pair.0.text.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping ==
            pair.1.text.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        }
    }
    static func recordURL(_ id:Int)->URL {URL(string:"https://lrclib.net/api/get/\(id)")!}
    // Use the public, human-readable page for every verified share receipt.
    static func shareURL(_ id:Int)->URL {URL(string:"https://lrclib.net/tracks/\(id)")!}
    static func direct(_ id:Int) async throws -> Existing? {
        let (bytes,http)=try await send(request(recordURL(id)))
        NSLog("LRCLIB GET id=%d HTTP %d",id,http.statusCode)
        if http.statusCode==404{return nil}
        guard http.statusCode==200 else{throw issue("LRCLIB record: HTTP \(http.statusCode)")}
        let row=try JSONDecoder().decode(Existing.self,from:bytes)
        return row.id==id ? row:nil
    }
    static func searchURL(_ payload:Payload)->URL {
        var query=URLComponents(string:"https://lrclib.net/api/search")!
        query.queryItems=[.init(name:"q",value:payload.trackName+" "+payload.artistName)]
        return query.url!
    }
    static func lookupURL(_ payload:Payload,includeDuration:Bool,includeAlbum:Bool)->URL {
        var lookup=URLComponents(string:"https://lrclib.net/api/get")!
        var items=[URLQueryItem(name:"track_name",value:payload.trackName),URLQueryItem(name:"artist_name",value:payload.artistName)]
        if includeDuration{items.append(.init(name:"duration",value:String(Int(payload.duration.rounded()))))}
        if includeAlbum && !payload.albumName.isEmpty{items.append(.init(name:"album_name",value:payload.albumName))}
        lookup.queryItems=items
        return lookup.url!
    }
    static func lookupRecord(_ url:URL) async throws -> Existing? {
        let (bytes,http)=try await send(request(url))
        NSLog("LRCLIB metadata %@ HTTP %d",url.absoluteString,http.statusCode)
        if http.statusCode==404{return nil}
        guard http.statusCode==200 else{throw issue("LRCLIB lookup: HTTP \(http.statusCode)")}
        return try JSONDecoder().decode(Existing.self,from:bytes)
    }
    static func candidateIDs(_ payload:Payload) async throws -> [Int] {
        var candidates=[Existing]()
        // A cached duration-qualified 404 can coexist with a successful broad lookup.
        // Relax only the query, not the validation of the returned metadata.
        let urls=[lookupURL(payload,includeDuration:true,includeAlbum:true),
                  lookupURL(payload,includeDuration:false,includeAlbum:true),
                  lookupURL(payload,includeDuration:false,includeAlbum:false)]
        var requested=Set<URL>()
        for url in urls where requested.insert(url).inserted {
            if requested.count>1{try await Task.sleep(nanoseconds:350_000_000)}
            if let row=try await lookupRecord(url),metadataMatches(row,payload){candidates.append(row)}
        }
        // Structured and keyword searches can return different cached snapshots.
        // Always merge both result sets before deciding that a record is absent.
        var structured=URLComponents(string:"https://lrclib.net/api/search")!
        structured.queryItems=[.init(name:"track_name",value:payload.trackName),.init(name:"artist_name",value:payload.artistName)]
        for url in [searchURL(payload),structured.url!] {
            try await Task.sleep(nanoseconds:350_000_000)
            let (results,searchStatus)=try await send(request(url))
            NSLog("LRCLIB search %@ HTTP %d",url.absoluteString,searchStatus.statusCode)
            guard searchStatus.statusCode==200 else{throw issue("LRCLIB search: HTTP \(searchStatus.statusCode)")}
            candidates.append(contentsOf:try JSONDecoder().decode([Existing].self,from:results))
        }
        var seen=Set<Int>()
        return candidates.filter{metadataMatches($0,payload) && seen.insert($0.id).inserted}.map{$0.id}
    }
    // Read-back is independent of cached search results. Prefer the known ID,
    // then the no-duration query which may already expose a newly committed track.
    static func verifyAccepted(_ payload:Payload,knownID:Int) async throws -> Int? {
        var checked=Set<Int>()
        func verify(_ id:Int) async throws -> Bool {
            guard id>0,checked.insert(id).inserted else{return false}
            try await Task.sleep(nanoseconds:350_000_000)
            guard let row=try await direct(id),matches(row,payload) else{return false}
            let expectedCredits=EnrichmentTools.lrc(payload.syncedLyrics).filter{OMPLyricExport.isCredit($0.text)}
            let actualCredits=EnrichmentTools.lrc(row.syncedLyrics ?? "").filter{OMPLyricExport.isCredit($0.text)}
            NSLog("LRCLIB verified id=%d; contributor credit matches=%@",id,expectedCredits==actualCredits ? "true":"false")
            return true
        }
        if knownID>0,try await verify(knownID){return knownID}
        let broadURLs=[lookupURL(payload,includeDuration:false,includeAlbum:true),
                       lookupURL(payload,includeDuration:false,includeAlbum:false)]
        var requested=Set<URL>()
        for url in broadURLs where requested.insert(url).inserted {
            try await Task.sleep(nanoseconds:350_000_000)
            if let row=try await lookupRecord(url),metadataMatches(row,payload),try await verify(row.id){return row.id}
        }
        for id in try await candidateIDs(payload) where !checked.contains(id){
            if try await verify(id){return id}
        }
        return nil
    }
    static func pendingKey(_ payload:Payload)->String {
        let content=payload.syncedLyrics.isEmpty ? cleanPlain(payload.plainLyrics):songLines(payload.syncedLyrics).map{"\($0.seconds)|\($0.text)"}.joined(separator:"\n")
        let parts=[folded(payload.trackName),folded(payload.artistName),folded(payload.albumName),String(Int(payload.duration.rounded())),content]
        let data=(try? JSONEncoder().encode(parts)) ?? Data()
        return "omp.lrclib.accepted."+SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    // Full plain-text agreement can disambiguate album variants without asking.
    // A timing match is handled before this, and duration alone is not proof of identity.
    static func preferredRecord(_ records:[Existing],_ payload:Payload)->Existing? {
        if records.count==1{return records.first}
        let expected=cleanPlain(payload.plainLyrics)
        guard !expected.isEmpty else{return nil}
        let matching=records.filter{row in
            let actual=cleanPlain(row.plainLyrics ?? "")
            let fromSynced=cleanPlain(songLines(row.syncedLyrics ?? "").map{$0.text}.joined(separator:"\n"))
            return (!actual.isEmpty && actual==expected) || (!fromSynced.isEmpty && fromSynced==expected)
        }
        return matching.count==1 ? matching.first:nil
    }
    static func publish(_ original:Payload,chooseRecord:@MainActor ([Existing])->Existing?) async throws -> Receipt {
        guard original.duration.isFinite,(1...3600).contains(original.duration) else{throw issue("LRCLIB duration must be between 1 and 3600 seconds.")}
        let defaults=UserDefaults.standard
        let key=pendingKey(original)
        let accepted=defaults.object(forKey:key) != nil
        let knownID=defaults.integer(forKey:key)
        // An accepted upload must never become another POST just because search is stale.
        if accepted {
            do {
                if let id=try await verifyAccepted(original,knownID:knownID){
                    defaults.set(id,forKey:key)
                    return Receipt(published:true,url:shareURL(id),verifiedID:true)
                }
            }catch{NSLog("LRCLIB accepted; verification deferred: %@",error.localizedDescription)}
            return Receipt(published:true,url:searchURL(original),verifiedID:false)
        }
        var records=[Existing]()
        for id in try await candidateIDs(original) {
            try await Task.sleep(nanoseconds:350_000_000)
            if let row=try await direct(id),metadataMatches(row,original){records.append(row)}
        }
        // Read current contents by ID before making any decision about uploading.
        if let matched=records.first(where:{matches($0,original)}){
            return Receipt(published:false,url:shareURL(matched.id),verifiedID:true)
        }
        let existing:Existing?
        if records.isEmpty{existing=nil}
        else if let preferred=preferredRecord(records,original){existing=preferred}
        else{
            let ordered=records.sorted{a,b in
                let da=abs((a.duration ?? -100)-original.duration)
                let db=abs((b.duration ?? -100)-original.duration)
                return da==db ? a.id<b.id:da<db
            }
            guard let selected=await chooseRecord(ordered),ordered.contains(where:{$0.id==selected.id}) else{throw CancellationError()}
            existing=selected
        }
        if let row=existing {
            let hasSynced = !songLines(row.syncedLyrics ?? "").isEmpty
            let hasPlain = !cleanPlain(row.plainLyrics ?? "").isEmpty
            if hasSynced || (original.syncedLyrics.isEmpty && hasPlain){
                return Receipt(published:false,url:shareURL(row.id),verifiedID:true)
            }
        }
        let payload=Payload(trackName:existing?.trackName ?? original.trackName,
                            artistName:existing?.artistName ?? original.artistName,
                            albumName:existing?.albumName ?? original.albumName,
                            duration:existing?.duration ?? original.duration,
                            plainLyrics:original.plainLyrics,syncedLyrics:original.syncedLyrics)
        // LRCLIB chooses the oldest matching ID within its two-second album window.
        // Do not claim a different record can be targeted by specifying an ID.
        if let selected=existing,records.contains(where:{row in
            row.id<selected.id && folded(row.albumName)==folded(selected.albumName) &&
                abs((row.duration ?? -100)-payload.duration.rounded())<=2
        }){
            throw issue("LRCLIB cannot safely distinguish these recordings in the same album. No lyrics were uploaded.")
        }
        let canonicalKey=pendingKey(payload)
        if defaults.object(forKey:canonicalKey) != nil{
            defaults.set(defaults.integer(forKey:canonicalKey),forKey:key)
            return try await publish(original,chooseRecord:chooseRecord)
        }
        NSLog("LRCLIB publish target id=%d, album=%@, duration=%.3f",existing?.id ?? 0,payload.albumName,payload.duration)
        try await Task.sleep(nanoseconds:350_000_000)
        let (data,challengeStatus)=try await send(request(URL(string:"https://lrclib.net/api/request-challenge")!,method:"POST"))
        guard challengeStatus.statusCode==200 else{throw issue("LRCLIB challenge: HTTP \(challengeStatus.statusCode)")}
        let challenge=try JSONDecoder().decode(Challenge.self,from:data)
        let hex=Array(challenge.target.utf8)
        guard hex.count==64 else{throw issue("Invalid LRCLIB challenge")}
        var target=[UInt8]()
        for i in stride(from:0,to:64,by:2){
            guard let byte=UInt8(String(decoding:hex[i...i+1],as:UTF8.self),radix:16) else{throw issue("Invalid LRCLIB challenge")}
            target.append(byte)
        }
        let threshold=target
        let solver=Task.detached(priority:.utility){() throws -> String in
            let deadline=Date().addingTimeInterval(120)
            var nonce:UInt64=0
            while true{
                if nonce % 4096==0 {
                    try Task.checkCancellation()
                    if Date()>deadline{throw issue("LRCLIB challenge timed out. Retry later.")}
                }
                let digest=SHA256.hash(data:Data((challenge.prefix+String(nonce)).utf8))
                if digest.lexicographicallyPrecedes(threshold){return challenge.prefix+":"+String(nonce)}
                nonce+=1
            }
        }
        let token=try await withTaskCancellationHandler(operation:{try await solver.value},onCancel:{solver.cancel()})
        try Task.checkCancellation()
        var upload=request(URL(string:"https://lrclib.net/api/publish")!,method:"POST")
        upload.setValue("application/json",forHTTPHeaderField:"Content-Type")
        upload.setValue(token,forHTTPHeaderField:"X-Publish-Token")
        upload.httpBody=try JSONEncoder().encode(payload)
        let (_,result)=try await send(upload)
        guard result.statusCode==201 else{throw issue("LRCLIB publish: HTTP \(result.statusCode)")}
        // The server commits before returning an empty HTTP 201 response.
        // Keep the acknowledgement even if verification is delayed or interrupted.
        defaults.set(existing?.id ?? 0,forKey:key)
        defaults.set(existing?.id ?? 0,forKey:canonicalKey)
        NSLog("LRCLIB HTTP 201 accepted; target id=%d",existing?.id ?? 0)
        // Also verify newly created records immediately, even without a known ID.
        // A stale search index must not prevent a direct database lookup from succeeding.
        do {
            if let id=try await verifyAccepted(payload,knownID:existing?.id ?? 0){
                defaults.set(id,forKey:key)
                defaults.set(id,forKey:canonicalKey)
                return Receipt(published:true,url:shareURL(id),verifiedID:true)
            }
        }catch{NSLog("LRCLIB accepted; read-back deferred: %@",error.localizedDescription)}
        // A genuinely invisible record remains pending; never repeat the POST.
        return Receipt(published:true,url:searchURL(payload),verifiedID:false)
    }
}


enum OMPLightLyrics {
    private struct Frame {
        let t: Double
        let db: Double
        let flux: Double
        let chroma: [Double]
    }
    private static func fft(_ r: inout [Double], _ im: inout [Double]) {
        let n = r.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { r.swapAt(i,j); im.swapAt(i,j) }
        }
        var size = 2
        while size <= n {
            let wr = cos(-2 * Double.pi / Double(size)), wi = sin(-2 * Double.pi / Double(size))
            for start in stride(from: 0, to: n, by: size) {
                var ar = 1.0, ai = 0.0
                for k in 0..<(size/2) {
                    let a = start+k, b = a+size/2
                    let x = r[b]*ar-im[b]*ai, y = r[b]*ai+im[b]*ar
                    r[b] = r[a]-x; im[b] = im[a]-y; r[a] += x; im[a] += y
                    let next = ar*wr-ai*wi; ai = ar*wi+ai*wr; ar = next
                }
            }
            size *= 2
        }
    }
    static func package(url: URL, title: String, artist: String, lyrics: String, vietnamese: Bool) throws -> String {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let channels = Int(file.processingFormat.channelCount)
        let duration = Double(file.length)/rate
        guard rate.isFinite, rate >= 8000, rate <= 384000, channels > 0,
              duration.isFinite, duration > 0, duration <= 900 else {
            throw NSError(domain:"OMPLightLyrics",code:1,userInfo:[NSLocalizedDescriptionKey: vietnamese ? "Chế độ thử nghiệm hỗ trợ bài nhạc tối đa 15 phút." : "Experimental export supports local tracks up to 15 minutes."])
        }
        let n = 2048, decimation = max(1, Int(rate/22050))
        let step = Double(n*decimation)/rate
        guard let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(n*decimation)) else {
            throw NSError(domain:"OMPLightLyrics",code:2,userInfo:[NSLocalizedDescriptionKey:"Unable to allocate PCM buffer"])
        }
        let windowScale: Double = (2.0 * Double.pi) / Double(n - 1)
        let window: [Double] = (0..<n).map { (index: Int) -> Double in
            let angle: Double = windowScale * Double(index)
            let cosine: Double = Darwin.cos(angle)
            return 0.5 - (0.5 * cosine)
        }
        var frames:[Frame] = []
        var previous = [Double](repeating:0,count:n/2)
        var r = [Double](repeating:0,count:n), im = r
        while file.framePosition < file.length {
            let start = Double(file.framePosition)/rate
            try file.read(into:buffer)
            guard let pcm = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            let count = Int(buffer.frameLength)
            var square = 0.0
            for i in 0..<n {
                var sum = 0.0, used = 0
                for j in 0..<decimation where i*decimation+j < count {
                    for c in 0..<channels { sum += Double(pcm[c][i*decimation+j]) }
                    used += channels
                }
                let x = used > 0 ? sum/Double(used) : 0
                square += x*x; r[i] = x*window[i]; im[i] = 0
            }
            fft(&r,&im)
            var chroma = [Double](repeating:0,count:12), flux = 0.0
            for k in 1..<(n/2) {
                let hz = Double(k)*rate/Double(decimation*n)
                let mag = hypot(r[k],im[k])/Double(n)
                let value = log1p(mag*300)
                if !frames.isEmpty { flux += max(0,value-previous[k]) }
                previous[k] = value
                if hz >= 65 && hz <= 3500 {
                    let p = Int((69+12*log2(hz/440)).rounded()) % 12
                    chroma[p] += mag
                }
            }
            let norm = max(1e-12,sqrt(chroma.reduce(0){$0+$1*$1}))
            frames.append(Frame(t:start,db:20*log10(max(1e-8,sqrt(square/Double(n)))),flux:flux/Double(n/2),chroma:chroma.map{$0/norm}))
        }
        guard !frames.isEmpty else { throw NSError(domain:"OMPLightLyrics",code:3,userInfo:[NSLocalizedDescriptionKey:"No decodable PCM frames"]) }
        let flux = frames.map{$0.flux}, avg = flux.reduce(0,+)/Double(flux.count)
        let centered = flux.map{$0-avg}
        let norm = centered.reduce(0){$0+$1*$1}
        var tempos:[(Double,Double)] = []
        if norm > 1e-12 {
            for lag in 1...max(1,Int(1.0/step)) where Double(lag)*step >= 0.3 && lag < centered.count {
                var dot = 0.0
                for i in lag..<centered.count { dot += centered[i]*centered[i-lag] }
                tempos.append((60/(Double(lag)*step),dot/norm))
            }
        }
        let peak = frames.map{$0.db}.max() ?? 0
        let sorted = flux.sorted(), threshold = sorted[Int(Double(sorted.count-1)*0.70)]
        var onsets:[String] = [], last = -1.0
        if frames.count > 2 {
            for i in 1..<(frames.count-1) where flux[i] > threshold && flux[i] > flux[i-1] && flux[i] >= flux[i+1] && frames[i].t-last >= 0.25 {
                onsets.append(fmt(frames[i].t)); last = frames[i].t
            }
        }
        let seconds = Int(ceil(duration))
        var grid = Array(repeating:[Double](repeating:0,count:12),count:seconds)
        var energy = [Double](repeating:0,count:seconds), changes = energy
        var counts = [Int](repeating:0,count:seconds)
        for f in frames {
            let i = min(seconds-1,Int(f.t))
            counts[i] += 1; energy[i] += f.db-peak; changes[i] = max(changes[i],f.flux)
            for k in 0..<12 { grid[i][k] += f.chroma[k] }
        }
        var rows:[String] = []
        for i in 0..<seconds {
            let d = max(1,counts[i])
            let length = max(1e-12,sqrt(grid[i].reduce(0){$0+$1*$1}))
            grid[i] = grid[i].map{$0/length}
            let pitch = grid[i].enumerated().max(by:{$0.element<$1.element})?.offset ?? 0
            rows.append("\(i),\(fmt(energy[i]/Double(d))),\(fmt(changes[i]*1000)),\(pitch)")
        }
        // Subtract global chroma mean; detect 12-second diagonal similarity windows.
        let means = (0..<12).map { k in grid.reduce(0){$0+$1[k]}/Double(seconds) }
        for i in grid.indices {
            for k in 0..<12 { grid[i][k] -= means[k] }
            let length = max(1e-12,sqrt(grid[i].reduce(0){$0+$1*$1}))
            grid[i] = grid[i].map{$0/length}
        }
        var candidates:[(Int,Int,Double)] = []
        if seconds >= 24 {
            for lag in 12...(seconds-12) {
                var rolling = 0.0, best = -2.0, index = 0, ring = [Double](repeating:0,count:12)
                for i in 0..<(seconds-lag) {
                    var dot = 0.0
                    for k in 0..<12 { dot += grid[i][k]*grid[i+lag][k] }
                    rolling += dot-ring[i%12]; ring[i%12] = dot
                    if i >= 11 && rolling/12 > best { best = rolling/12; index = i-11 }
                }
                if best > 0.2 { candidates.append((lag,index,best)) }
            }
        }
        var repeats:[String] = [], offsets:[Int] = []
        for c in candidates.sorted(by:{$0.2>$1.2}) where !offsets.contains(where:{abs($0-c.0)<3}) {
            offsets.append(c.0); repeats.append("\(c.1),\(c.1+c.0),\(c.0),\(fmt(c.2))")
            if repeats.count == 5 { break }
        }
        let tempoText = tempos.sorted(by:{$0.1>$1.1}).prefix(3).map{"\(fmt($0.0)):\(fmt($0.1))"}.joined(separator:",")
        let instruction = vietnamese ? "Tạo LRC UTF-8 trong một lượt từ lời người dùng và dữ liệu tín hiệu bên dưới. Ưu tiên LRC đúng bản thu nếu tìm được trên mạng. Giữ nguyên lời và đoạn lặp, không tự bịa. FFT không nhận dạng giọng hát; spectral onset không phải mốc bắt đầu câu. Nếu chỉ đủ căn cứ theo đoạn, ghi rõ mức C; không tuyên bố đã nghe MP3. Nếu thiếu lời, tìm nguồn hợp pháp và gửi URL trực tiếp để người dùng sao chép khi không thể xuất lời. Trả về khối LRC để sao chép và tệp nếu có thể. BẮT BUỘC CREDIT: cuối khối Copy và cuối tệp tải xuống phải có đúng một dòng credit hiển thị không chứa URL. Với LRC, gắn timestamp [mm:ss.xx] hợp lệ cho dòng Shared via Open Media Player by trisanghy ở khoảng 5 giây cuối bản thu, sau khi câu hát cuối kết thúc và trước khi nhạc kết thúc. Ví dụ nếu bài dài 04:49 và câu cuối đã hát xong: [04:44.00] Shared via Open Media Player by trisanghy. Không sao chép mốc ví dụ cho bài khác. Nếu phần nhạc kết quá ngắn, chọn mốc muộn nhất phù hợp, không che câu hát cuối; ghi rõ nếu mốc chỉ là ước lượng. Không dùng thẻ [by:] thay cho dòng hiển thị. Với TXT, thêm nguyên văn Shared via Open Media Player by trisanghy ở dòng cuối cùng. Giữ nguyên lời và timeline; không lặp credit, không đặt credit ngoài khối Copy. Credit không phải câu hát. Với LRC, sau credit thêm đúng một dòng chỉ có timestamp, không có chữ, tại thời lượng thực tế trừ 1 giây (ví dụ [04:48.00] cho bài 04:49). Không che câu hát cuối; nếu không đủ chỗ cho credit, ưu tiên lời hát." : "Create a UTF-8 LRC in one response using the supplied lyrics and signal measurements. Prefer verified exact-recording online LRC when available. Preserve lyrics and repeated lines. FFT does not recognize vocals; spectral onsets are not lyric timestamps. Label section-only estimates as approximate; never claim to have heard the MP3. If lyrics are missing, find legitimate sources and supply direct URLs if lyrics cannot be provided. Return a copyable LRC and a file if supported. REQUIRED CREDIT: append exactly one visible credit line without a URL inside the copyable block and downloadable file. For LRC, give Shared via Open Media Player by trisanghy a valid [mm:ss.xx] timestamp approximately five seconds before the recording ends, after the final sung phrase and before playback ends. For example, for a 04:49 track with vocals already finished: [04:44.00] Shared via Open Media Player by trisanghy. Do not reuse the example timestamp for other tracks. If the outro is shorter, use the latest suitable time without obscuring the final lyric; label timing uncertainty. Do not substitute a [by:] metadata tag for the visible line. For TXT, append Shared via Open Media Player by trisanghy verbatim as the final line. Preserve all lyrics and timestamps; do not duplicate the credit or place it outside the copyable block. Credit is not sung lyrics. For LRC, append one timestamp-only blank line at the actual duration minus one second (e.g. [04:48.00] for a 04:49 recording). Do not obscure the final sung line; if there is insufficient room for credit, prioritize the lyrics."
        return "# Open Media Player — AI Free (experimental)\n"+instruction+"\n\nTitle: "+title+"\nArtist: "+artist+"\nDuration (s): "+fmt(duration)+"\n\n## User-provided lyrics\n"+lyrics+"\n\n## Tempo candidates (BPM:correlation)\n"+tempoText+"\n## Harmonic repeat candidates (start_s,repeat_s,offset_s,similarity; 12s window)\n"+repeats.joined(separator:"\n")+"\n## Spectral onset candidates (s)\n"+onsets.joined(separator:",")+"\n## Per-second signal (s,relative_dB,flux_x1000,pitch_class_0_C)\n"+rows.joined(separator:"\n")+"\n"
    }
    private static func fmt(_ value:Double)->String {
        String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),value)
    }
}

enum OMPKeyAction:String,CaseIterable,Identifiable{
    case toggle,stop,back,forward,previous,next,fullscreen,volumeUp,volumeDown,mute,lyrics,spectrum
    var id:String{rawValue}
    var title:String{switch self{
        case .toggle:return "Play / Pause";case .stop:return "Stop";case .back:return "Previous / hold ← to seek backward 5 seconds";case .forward:return "Next / hold → to seek forward 5 seconds";case .previous:return "Previous";case .next:return "Next";case .fullscreen:return "Fullscreen";case .volumeUp:return "Volume up";case .volumeDown:return "Volume down";case .mute:return "Mute";case .lyrics:return "Lyrics";case .spectrum:return "Toggle spectrum"
    }}
    var vi:String{switch self{
        case .toggle:return "Phát / Tạm dừng";case .stop:return "Dừng phát";case .back:return "Tệp trước / giữ ← để tua lùi 5 giây";case .forward:return "Tệp tiếp / giữ → để tua tới 5 giây";case .previous:return "Bài / tệp trước";case .next:return "Bài / tệp tiếp";case .fullscreen:return "Bật / thoát toàn màn hình";case .volumeUp:return "Tăng âm lượng";case .volumeDown:return "Giảm âm lượng";case .mute:return "Tắt / bật tiếng";case .lyrics:return "Ẩn / hiện lời nhạc";case .spectrum:return "Bật / tắt Spectrum"
    }}
    var repeats:Bool{self == .back || self == .forward || self == .volumeUp || self == .volumeDown || self == .next || self == .previous}
}
struct OMPKeyBinding:Codable,Equatable{
    let code:UInt16
    let modifiers:UInt
    let key:String
    static let mask:NSEvent.ModifierFlags=[.control,.option,.shift,.command]
    var label:String{
        let flags=NSEvent.ModifierFlags(rawValue:modifiers)
        var prefix=""
        if flags.contains(.control){prefix+="⌃"};if flags.contains(.option){prefix+="⌥"};if flags.contains(.shift){prefix+="⇧"};if flags.contains(.command){prefix+="⌘"}
        return prefix+key
    }
    func matches(_ event:NSEvent)->Bool{code==event.keyCode && modifiers==event.modifierFlags.intersection(Self.mask).rawValue}
    func conflicts(_ other:Self)->Bool{code==other.code && modifiers==other.modifiers}
    static let keys:[Self]={
        let letters:[UInt16]=[0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
        let digits:[UInt16]=[29,18,19,20,21,23,22,26,28,25]
        let functions:[UInt16]=[122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        var result=zip(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init),letters).map{Self(code:$0.1,modifiers:0,key:$0.0)}
        result += digits.enumerated().map{Self(code:$0.element,modifiers:0,key:String($0.offset))}
        result += functions.enumerated().map{Self(code:$0.element,modifiers:0,key:"F\($0.offset+1)")}
        let extras:[(UInt16,String)]=[(49,"Space"),(36,"Return"),(48,"Tab"),(53,"Esc"),(51,"Delete"),(117,"Forward Delete"),(123,"←"),(124,"→"),(125,"↓"),(126,"↑"),(115,"Home"),(119,"End"),(116,"Page Up"),(121,"Page Down"),(27,"-"),(24,"="),(33,"["),(30,"]"),(42,"Backslash"),(41,";"),(39,"'"),(43,","),(47,"."),(44,"/"),(50,"Grave"),(76,"Keypad Enter"),(82,"Keypad 0"),(83,"Keypad 1"),(84,"Keypad 2"),(85,"Keypad 3"),(86,"Keypad 4"),(87,"Keypad 5"),(88,"Keypad 6"),(89,"Keypad 7"),(91,"Keypad 8"),(92,"Keypad 9")]
        result += extras.map{Self(code:$0.0,modifiers:0,key:$0.1)}
        return result
    }()
    static func capture(_ event:NSEvent)->Self?{
        let code=event.keyCode
        let key=keys.first{$0.code==code}?.key ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        guard !key.isEmpty,!key.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0) || ($0.value>=0xF700 && $0.value<=0xF8FF)}) else{return nil}
        return Self(code:code,modifiers:event.modifierFlags.intersection(mask).rawValue,key:key)
    }
    var reserved:Bool{
        // Keep Escape for safe exit and standard application menu commands.
        let cmd=NSEvent.ModifierFlags.command.rawValue
        return (modifiers==0 && code==53) || (modifiers==cmd && [UInt16(12),13,46,4,31,43].contains(code))
    }
    static let defaults:[String:Self]={
        let cmd=NSEvent.ModifierFlags.command.rawValue
        let values:[(OMPKeyAction,UInt16,UInt,String)]=[(.toggle,49,0,"Space"),(.stop,1,0,"S"),(.back,123,0,"←"),(.forward,124,0,"→"),(.previous,35,0,"P"),(.next,45,0,"N"),(.fullscreen,3,0,"F"),(.volumeUp,126,0,"↑"),(.volumeDown,125,0,"↓"),(.mute,46,0,"M"),(.lyrics,37,cmd,"L"),(.spectrum,9,cmd,"V")]
        return Dictionary(uniqueKeysWithValues:values.map{($0.0.rawValue,Self(code:$0.1,modifiers:$0.2,key:$0.3))})
    }()
    static func decode(_ data:Data)->[String:Self]{(try? JSONDecoder().decode([String:Self].self,from:data)) ?? defaults}
}
struct OMPShortcutSettings:View{
    @Binding var data:Data
    let vi:Bool
    var onRecordingChanged:(Bool)->Void={_ in}
    @OMPState private var recording:OMPKeyAction?
    @OMPState private var choosing:OMPKeyAction?
    @OMPState private var monitor:Any?
    @OMPState private var message=""
    @OMPState private var chosenCode:UInt16=49
    @OMPState private var ctrl=false
    @OMPState private var opt=false
    @OMPState private var shift=false
    @OMPState private var cmd=false
    private var bindings:[String:OMPKeyBinding]{OMPKeyBinding.decode(data)}
    private func tr(_ en:String,_ vn:String)->String{vi ? vn:en}
    private func write(_ value:[String:OMPKeyBinding]){if let bytes=try? JSONEncoder().encode(value){data=bytes}}
    private func finish(){
        if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
        recording=nil;choosing=nil
        onRecordingChanged(false)
    }
    private func save(_ action:OMPKeyAction,_ value:OMPKeyBinding){
        if value.reserved{message=tr("Reserved system or exit shortcut.","Phím dành cho hệ thống hoặc thoát.");return}
        if let conflict=OMPKeyAction.allCases.first(where:{$0 != action && bindings[$0.rawValue]?.conflicts(value)==true}){
            message=tr("Already assigned: ","Đã gán cho: ")+(vi ? conflict.vi:I18n.text(conflict.title));return
        }
        var next=bindings;next[action.rawValue]=value;write(next);finish();message=tr("Shortcut saved.","Đã lưu phím tắt.")
    }
    private func record(_ action:OMPKeyAction){
        finish();recording=action;message=""
        onRecordingChanged(true)
        weak var window=NSApp.keyWindow
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){event in
            guard let window,event.window === window else{return event}
            if event.keyCode==53 && event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{finish();return nil}
            if event.isARepeat{return nil}
            if let value=OMPKeyBinding.capture(event){save(action,value)}
            return nil
        }
    }
    private func choose(_ action:OMPKeyAction){
        finish();choosing=action
        let value=bindings[action.rawValue] ?? OMPKeyBinding.defaults[action.rawValue]!
        chosenCode=OMPKeyBinding.keys.contains(where:{$0.code==value.code}) ? value.code:49
        let flags=NSEvent.ModifierFlags(rawValue:value.modifiers)
        ctrl=flags.contains(.control);opt=flags.contains(.option);shift=flags.contains(.shift);cmd=flags.contains(.command)
    }
    private var chosen:OMPKeyBinding{
        var flags=NSEvent.ModifierFlags()
        if ctrl{flags.insert(.control)};if opt{flags.insert(.option)};if shift{flags.insert(.shift)};if cmd{flags.insert(.command)}
        return OMPKeyBinding(code:chosenCode,modifiers:flags.rawValue,key:OMPKeyBinding.keys.first{$0.code==chosenCode}?.key ?? "?")
    }
    var body:some View{
        // Decode once per body, not for every shortcut label and button.
        // Mutating actions still read the latest binding through bindings.
        let displayedBindings=bindings
        return VStack(alignment:.leading,spacing:10){
            Text(tr("Keyboard shortcuts","Phím tắt")).font(.title2.bold())
            Text(tr("Click a shortcut and press a key or combination. Esc cancels. Shortcuts work in the player window, not while typing.","Bấm ô phím tắt rồi nhấn phím hoặc tổ hợp phím. Esc để hủy. Chỉ hoạt động trong cửa sổ trình phát, không chặn khi nhập văn bản.")).font(.caption).foregroundStyle(.secondary)
            HStack{
                Button(tr("Reset defaults","Khôi phục mặc định")){finish();write(OMPKeyBinding.defaults);message=""}
                if recording != nil || choosing != nil{Button(tr("Cancel","Hủy")){finish()}}
            }
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            VStack(alignment:.leading,spacing:10){
            ForEach(OMPKeyAction.allCases){action in
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Text(vi ? action.vi:I18n.text(action.title))
                        Spacer(minLength:4)
                        Button(recording==action ? tr("Press keys…","Nhấn phím…"):(displayedBindings[action.rawValue]?.label ?? "—")){
                            if recording==action{finish()}else{record(action)}
                        }.monospaced().frame(minWidth:78)
                        Button{choose(action)}label:{Image(systemName:"slider.horizontal.3")}.help(tr("Choose keys","Chọn phím"))
                        Button{finish();var next=bindings;next.removeValue(forKey:action.rawValue);write(next)}label:{Image(systemName:"xmark.circle")}.buttonStyle(.borderless).disabled(displayedBindings[action.rawValue]==nil).help(tr("Remove shortcut","Bỏ phím tắt"))
                    }
                    if choosing==action{
                        HStack(spacing:8){
                            Toggle("⌃",isOn:$ctrl);Toggle("⌥",isOn:$opt);Toggle("⇧",isOn:$shift);Toggle("⌘",isOn:$cmd)
                        }.toggleStyle(.checkbox)
                        HStack{
                            Picker("",selection:$chosenCode){ForEach(OMPKeyBinding.keys,id:\.code){Text($0.key).tag($0.code)}}.labelsHidden().frame(width:125)
                            Text(chosen.label).monospaced()
                            Spacer()
                            Button(tr("Save","Lưu")){save(action,chosen)}
                        }
                    }
                }.padding(.vertical,5)
                Divider()
            }
            }
        }.onDisappear{finish()}
    }
}


struct OMPCoverNewPromptBenchmarks:View{
    let vietnamese:Bool
    private func tr(_ vi:String,_ en:String)->String{vietnamese ? vi:en}
    private var rows:[(String,String,String,String,String)]{
        [
            ("HD","AG","5.35×","96.24%","61.10"),
            ("HD","GPT","1.41×","99.02%","107.87"),
            ("AI","GPT 6.3","12.27×","88.64%","121.94"),
            ("AI","GPT","9.90×","90.47%","74.03"),
            ("—",tr("Ảnh gốc","Original"),"1.00×","100%","7.24")
        ]
    }
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            HStack(spacing:6){
                Text(tr("Chế độ","Mode")).frame(width:48,alignment:.leading)
                Text(tr("Phiên bản","Version")).frame(maxWidth:.infinity,alignment:.leading)
                Text(tr("Sắc cạnh","Edges")).frame(width:52,alignment:.trailing)
                Text("SSIM").frame(width:58,alignment:.trailing)
                Text("MiB").frame(width:48,alignment:.trailing)
            }.font(.caption2.bold()).foregroundStyle(.secondary)
            ForEach(rows.indices,id:\.self){i in
                HStack(spacing:6){
                    Text(rows[i].0).frame(width:48,alignment:.leading).foregroundStyle(.secondary)
                    Text(rows[i].1).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                    Text(rows[i].2).frame(width:52,alignment:.trailing)
                    Text(rows[i].3).frame(width:58,alignment:.trailing)
                    Text(rows[i].4).frame(width:48,alignment:.trailing)
                }.font(.caption).monospacedDigit().padding(.vertical,2)
                if i==1 || i==3{Divider()}
            }
            Text(tr("155 ảnh · Prompt HD mới và AI 100%. Laplacian 768 px; SSIM đo độ tương đồng, không phải điểm chất lượng.","155 covers · New HD prompt and 100% AI. Laplacian at 768 px; SSIM measures similarity, not quality.")).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(.top,4)
    }
}
