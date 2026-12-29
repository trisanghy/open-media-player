import SwiftUI
import Combine
import AppKit
import CoreFoundation
import CoreImage
import VLCKit
import UniformTypeIdentifiers
import AVFoundation
import Accelerate
import MediaPlayer
import CoreAudio
import AudioToolbox
import QuickLookThumbnailing
import CryptoKit
import ImageIO
import ServiceManagement
import QuartzCore
import Metal
import MetalKit
import IOKit.pwr_mgt
import Network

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
    struct APIErrorBody:Decodable {let message:String?;let name:String?;let statusCode:Int?}
    struct Existing:Decodable {let id:Int;let plainLyrics:String?;let syncedLyrics:String?;let trackName:String?;let artistName:String?;let albumName:String?;let duration:Double?}
    struct Receipt {let published:Bool;let url:URL;let verifiedID:Bool}
    private struct PendingEntry:Codable {let id:Int;let timestamp:TimeInterval}

    private static let pendingTTL:TimeInterval = 20 * 60
    private static let host = "lrclib.net"
    private static let apiBase = "https" + "://" + host + "/api"
    private static let webBase = "https" + "://" + host
    private static let userAgent = "Open Media Player (" + "https" + "://github.com/trisanghy/open-media-player)"

    static func issue(_ message:String)->NSError {NSError(domain:"LRCLIB",code:1,userInfo:[NSLocalizedDescriptionKey:message])}

    static func errorDetail(from data:Data,status:Int,prefix:String) -> String {
        if let body=try? JSONDecoder().decode(APIErrorBody.self,from:data),
           let msg=body.message?.trimmingCharacters(in:.whitespacesAndNewlines),!msg.isEmpty {
            let tag=(body.name?.trimmingCharacters(in:.whitespacesAndNewlines)).flatMap{$0.isEmpty ? nil : $0}
            return tag != nil ? "\(prefix): HTTP \(status) (\(tag!)) — \(msg)" : "\(prefix): HTTP \(status) — \(msg)"
        }
        return "\(prefix): HTTP \(status)"
    }

    static func request(_ url:URL,method:String="GET",timeout:TimeInterval=30)->URLRequest {
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        req.setValue("no-cache",forHTTPHeaderField:"Cache-Control")
        req.setValue("application/json",forHTTPHeaderField:"Accept")
        req.httpMethod=method
        req.setValue(userAgent,forHTTPHeaderField:"User-Agent")
        return req
    }

    static func send(_ req:URLRequest,maxRetries:Int=3) async throws -> (Data,HTTPURLResponse) {
        var attempt=0
        while true {
            do {
                let (data,response)=try await URLSession.shared.data(for:req)
                guard let http=response as? HTTPURLResponse else{throw URLError(.badServerResponse)}
                if [429,502,503,504].contains(http.statusCode) {
                    if attempt<maxRetries {
                        attempt+=1
                        let retryAfter=http.value(forHTTPHeaderField:"Retry-After").flatMap{Double($0.trimmingCharacters(in:.whitespacesAndNewlines))}
                        let delay=min(max(retryAfter ?? pow(2.0,Double(attempt)),1.0),15.0)
                        NSLog("LRCLIB HTTP %d on %@; retry %d/%d in %.1fs",http.statusCode,req.url?.path ?? "",attempt,maxRetries,delay)
                        try await Task.sleep(nanoseconds:UInt64(delay*1_000_000_000))
                        continue
                    }
                    throw issue(http.statusCode==429 || http.statusCode==503 ? "LRCLIB is busy. Retry later." : errorDetail(from:data,status:http.statusCode,prefix:"LRCLIB"))
                }
                return (data,http)
            } catch let urlErr as URLError where [.timedOut,.networkConnectionLost,.cannotConnectToHost,.notConnectedToInternet].contains(urlErr.code) && attempt<maxRetries {
                attempt+=1
                let delay=pow(2.0,Double(attempt))
                NSLog("LRCLIB network error (%@) on %@; retry %d/%d in %.1fs",urlErr.localizedDescription,req.url?.path ?? "",attempt,maxRetries,delay)
                try await Task.sleep(nanoseconds:UInt64(delay*1_000_000_000))
            }
        }
    }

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
    static func recordURL(_ id:Int)->URL {URL(string:"\(apiBase)/get/\(id)")!}
    static func shareURL(_ id:Int)->URL {URL(string:"\(webBase)/tracks/\(id)")!}
    static func webSearchURL(_ payload:Payload)->URL {
        let q=(payload.trackName+" "+payload.artistName).trimmingCharacters(in:.whitespacesAndNewlines)
        let encoded=q.addingPercentEncoding(withAllowedCharacters:.urlPathAllowed) ?? ""
        return URL(string:"\(webBase)/search/\(encoded)") ?? URL(string:webBase)!
    }
    static func direct(_ id:Int) async throws -> Existing? {
        let (bytes,http)=try await send(request(recordURL(id)))
        NSLog("LRCLIB GET id=%d HTTP %d",id,http.statusCode)
        if http.statusCode==404{return nil}
        guard http.statusCode==200 else{throw issue(errorDetail(from:bytes,status:http.statusCode,prefix:"LRCLIB record"))}
        let row=try JSONDecoder().decode(Existing.self,from:bytes)
        return row.id==id ? row:nil
    }
    static func searchURL(_ payload:Payload,cacheBuster:String?=nil)->URL {
        var query=URLComponents(string:"\(apiBase)/search")!
        var items:[URLQueryItem]=[.init(name:"q",value:payload.trackName+" "+payload.artistName)]
        if let cb=cacheBuster{items.append(.init(name:"_",value:cb))}
        query.queryItems=items
        return query.url!
    }
    static func lookupURL(_ payload:Payload,includeDuration:Bool,includeAlbum:Bool,cacheBuster:String?=nil)->URL {
        var lookup=URLComponents(string:"\(apiBase)/get")!
        var items=[URLQueryItem(name:"track_name",value:payload.trackName),URLQueryItem(name:"artist_name",value:payload.artistName)]
        if includeDuration{items.append(.init(name:"duration",value:String(Int(payload.duration.rounded()))))}
        if includeAlbum && !payload.albumName.isEmpty{items.append(.init(name:"album_name",value:payload.albumName))}
        if let cb=cacheBuster{items.append(.init(name:"_",value:cb))}
        lookup.queryItems=items
        return lookup.url!
    }
    static func lookupRecord(_ url:URL) async throws -> Existing? {
        let (bytes,http)=try await send(request(url))
        NSLog("LRCLIB metadata %@ HTTP %d",url.absoluteString,http.statusCode)
        if http.statusCode==404{return nil}
        guard http.statusCode==200 else{throw issue(errorDetail(from:bytes,status:http.statusCode,prefix:"LRCLIB lookup"))}
        return try JSONDecoder().decode(Existing.self,from:bytes)
    }

    static func candidateIDs(_ payload:Payload,cacheBuster:String?=nil) async throws -> [Int] {
        var candidates=[Existing]()
        var structured=URLComponents(string:"\(apiBase)/search")!
        var sItems:[URLQueryItem]=[.init(name:"track_name",value:payload.trackName),.init(name:"artist_name",value:payload.artistName)]
        if let cb=cacheBuster{sItems.append(.init(name:"_",value:cb))}
        structured.queryItems=sItems
        for (idx,url) in [structured.url!,searchURL(payload,cacheBuster:cacheBuster)].enumerated() {
            if idx>0{try await Task.sleep(nanoseconds:350_000_000)}
            let (results,searchStatus)=try await send(request(url))
            NSLog("LRCLIB search %@ HTTP %d",url.absoluteString,searchStatus.statusCode)
            guard searchStatus.statusCode==200 else{throw issue(errorDetail(from:results,status:searchStatus.statusCode,prefix:"LRCLIB search"))}
            candidates.append(contentsOf:try JSONDecoder().decode([Existing].self,from:results))
        }
        if candidates.filter({metadataMatches($0,payload)}).isEmpty {
            try await Task.sleep(nanoseconds:350_000_000)
            let exactURL=lookupURL(payload,includeDuration:true,includeAlbum:!payload.albumName.isEmpty,cacheBuster:cacheBuster)
            if let row=try await lookupRecord(exactURL),metadataMatches(row,payload){candidates.append(row)}
        }
        var seen=Set<Int>()
        return candidates.filter{metadataMatches($0,payload) && seen.insert($0.id).inserted}.map{$0.id}
    }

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
        let delays:[UInt64]=[2_000_000_000,4_000_000_000,6_000_000_000]
        for (attempt,waitNs) in delays.enumerated() {
            if attempt>0 || knownID==0 {try await Task.sleep(nanoseconds:waitNs)}
            let cb="\(Int(Date().timeIntervalSince1970))\(attempt)"
            if knownID>0,try await verify(knownID){return knownID}
            let broadURLs=[lookupURL(payload,includeDuration:true,includeAlbum:true,cacheBuster:cb),
                           lookupURL(payload,includeDuration:false,includeAlbum:true,cacheBuster:cb),
                           lookupURL(payload,includeDuration:false,includeAlbum:false,cacheBuster:cb)]
            var requested=Set<URL>()
            for url in broadURLs where requested.insert(url).inserted {
                try await Task.sleep(nanoseconds:300_000_000)
                if let row=try await lookupRecord(url),metadataMatches(row,payload),try await verify(row.id){return row.id}
            }
            for id in try await candidateIDs(payload,cacheBuster:cb) where !checked.contains(id){
                if try await verify(id){return id}
            }
        }
        return nil
    }

    static func pendingKey(_ payload:Payload)->String {
        let content=payload.syncedLyrics.isEmpty ? cleanPlain(payload.plainLyrics):songLines(payload.syncedLyrics).map{"\($0.seconds)|\($0.text)"}.joined(separator:"\n")
        let parts=[folded(payload.trackName),folded(payload.artistName),folded(payload.albumName),String(Int(payload.duration.rounded())),content]
        let data=(try? JSONEncoder().encode(parts)) ?? Data()
        return "omp.lrclib.accepted."+SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }

    private static func readPending(_ key:String,defaults:UserDefaults) -> PendingEntry? {
        if let raw=defaults.data(forKey:key),let entry=try? JSONDecoder().decode(PendingEntry.self,from:raw) {
            if entry.id>0 || Date().timeIntervalSince1970 - entry.timestamp < pendingTTL {return entry}
            defaults.removeObject(forKey:key)
            return nil
        }
        if defaults.object(forKey:key) != nil {
            let legacyID=defaults.integer(forKey:key)
            if legacyID>0 {return PendingEntry(id:legacyID,timestamp:Date().timeIntervalSince1970)}
            defaults.removeObject(forKey:key)
        }
        return nil
    }

    private static func savePending(id:Int,forKey key:String,defaults:UserDefaults) {
        if let data=try? JSONEncoder().encode(PendingEntry(id:id,timestamp:Date().timeIntervalSince1970)) {
            defaults.set(data,forKey:key)
        }
    }

    private static func solveChallenge(_ challenge:Challenge) async throws -> String {
        let hex=Array(challenge.target.utf8)
        guard hex.count==64 else{throw issue("Invalid LRCLIB challenge")}
        var target=[UInt8]()
        target.reserveCapacity(32)
        for i in stride(from:0,to:64,by:2){
            guard let byte=UInt8(String(decoding:hex[i...i+1],as:UTF8.self),radix:16) else{throw issue("Invalid LRCLIB challenge")}
            target.append(byte)
        }
        let threshold=target
        let prefixBytes=Array(challenge.prefix.utf8)
        let workerCount=max(1,min(ProcessInfo.processInfo.activeProcessorCount,8))
        let deadline=Date().addingTimeInterval(120)

        return try await withThrowingTaskGroup(of:String?.self) { group in
            for worker in 0..<workerCount {
                group.addTask(priority:.userInitiated) {
                    var base=SHA256()
                    base.update(data:prefixBytes)
                    var nonce=UInt64(worker)
                    let strideStep=UInt64(workerCount)
                    var ascii=[UInt8](repeating:0,count:20)
                    var iter:UInt64=0
                    while true {
                        if (iter & 0x3FFF)==0 {
                            if Task.isCancelled{return nil}
                            if Date()>deadline{throw issue("LRCLIB challenge timed out. Retry later.")}
                        }
                        var n=nonce
                        var idx=20
                        repeat {
                            idx-=1
                            ascii[idx]=UInt8(48 + (n % 10))
                            n/=10
                        } while n>0
                        var hasher=base
                        ascii.withUnsafeBytes { raw in
                            if let basePtr=raw.baseAddress {
                                hasher.update(bufferPointer:UnsafeRawBufferPointer(start:basePtr.advanced(by:idx),count:20-idx))
                            }
                        }
                        let digest=hasher.finalize()
                        if digest.lexicographicallyPrecedes(threshold) {
                            return challenge.prefix+":"+String(nonce)
                        }
                        nonce &+= strideStep
                        iter &+= 1
                    }
                }
            }
            for try await found in group {
                if let token=found {
                    group.cancelAll()
                    return token
                }
            }
            throw CancellationError()
        }
    }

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
        let normalizedAlbum=original.albumName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            ? original.trackName.trimmingCharacters(in:.whitespacesAndNewlines)
            : original.albumName.trimmingCharacters(in:.whitespacesAndNewlines)
        let normalized=Payload(trackName:original.trackName,artistName:original.artistName,albumName:normalizedAlbum,
                               duration:original.duration.rounded(),plainLyrics:original.plainLyrics,syncedLyrics:original.syncedLyrics)

        let defaults=UserDefaults.standard
        let key=pendingKey(normalized)
        if let pending=readPending(key,defaults:defaults) {
            do {
                if let id=try await verifyAccepted(normalized,knownID:pending.id){
                    savePending(id:id,forKey:key,defaults:defaults)
                    return Receipt(published:true,url:shareURL(id),verifiedID:true)
                }
            }catch{NSLog("LRCLIB accepted; verification deferred: %@",error.localizedDescription)}
            return Receipt(published:true,url:webSearchURL(normalized),verifiedID:false)
        }

        var records=[Existing]()
        for id in try await candidateIDs(normalized) {
            try await Task.sleep(nanoseconds:350_000_000)
            if let row=try await direct(id),metadataMatches(row,normalized){records.append(row)}
        }
        if let matched=records.first(where:{matches($0,normalized)}){
            return Receipt(published:false,url:shareURL(matched.id),verifiedID:true)
        }
        let existing:Existing?
        if records.isEmpty{existing=nil}
        else if let preferred=preferredRecord(records,normalized){existing=preferred}
        else{
            let ordered=records.sorted{a,b in
                let da=abs((a.duration ?? -100)-normalized.duration)
                let db=abs((b.duration ?? -100)-normalized.duration)
                return da==db ? a.id<b.id:da<db
            }
            guard let selected=await chooseRecord(ordered),ordered.contains(where:{$0.id==selected.id}) else{throw CancellationError()}
            existing=selected
        }
        if let row=existing {
            let hasSynced = !songLines(row.syncedLyrics ?? "").isEmpty
            let hasPlain = !cleanPlain(row.plainLyrics ?? "").isEmpty
            if hasSynced || (normalized.syncedLyrics.isEmpty && hasPlain){
                return Receipt(published:false,url:shareURL(row.id),verifiedID:true)
            }
        }
        let payload=Payload(trackName:existing?.trackName ?? normalized.trackName,
                            artistName:existing?.artistName ?? normalized.artistName,
                            albumName:(existing?.albumName?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false) ? existing!.albumName! : normalized.albumName,
                            duration:(existing?.duration ?? normalized.duration).rounded(),
                            plainLyrics:normalized.plainLyrics,syncedLyrics:normalized.syncedLyrics)
        if let selected=existing,records.contains(where:{row in
            row.id<selected.id && folded(row.albumName)==folded(selected.albumName) &&
                abs((row.duration ?? -100)-payload.duration.rounded())<=2
        }){
            throw issue("LRCLIB cannot safely distinguish these recordings in the same album. No lyrics were uploaded.")
        }
        let canonicalKey=pendingKey(payload)
        if let pending=readPending(canonicalKey,defaults:defaults){
            savePending(id:pending.id,forKey:key,defaults:defaults)
            return try await publish(normalized,chooseRecord:chooseRecord)
        }
        NSLog("LRCLIB publish target id=%d, album=%@, duration=%.0f",existing?.id ?? 0,payload.albumName,payload.duration)
        try await Task.sleep(nanoseconds:350_000_000)
        let (data,challengeStatus)=try await send(request(URL(string:"\(apiBase)/request-challenge")!,method:"POST",timeout:60))
        guard challengeStatus.statusCode==200 else{throw issue(errorDetail(from:data,status:challengeStatus.statusCode,prefix:"LRCLIB challenge"))}
        let challenge=try JSONDecoder().decode(Challenge.self,from:data)
        let token=try await solveChallenge(challenge)
        try Task.checkCancellation()
        var upload=request(URL(string:"\(apiBase)/publish")!,method:"POST",timeout:60)
        upload.setValue("application/json",forHTTPHeaderField:"Content-Type")
        upload.setValue(token,forHTTPHeaderField:"X-Publish-Token")
        upload.httpBody=try JSONEncoder().encode(payload)
        let (uploadBody,result)=try await send(upload,maxRetries:2)
        guard result.statusCode==201 else{throw issue(errorDetail(from:uploadBody,status:result.statusCode,prefix:"LRCLIB publish"))}
        savePending(id:existing?.id ?? 0,forKey:key,defaults:defaults)
        savePending(id:existing?.id ?? 0,forKey:canonicalKey,defaults:defaults)
        NSLog("LRCLIB HTTP 201 accepted; target id=%d",existing?.id ?? 0)
        do {
            if let id=try await verifyAccepted(payload,knownID:existing?.id ?? 0){
                savePending(id:id,forKey:key,defaults:defaults)
                savePending(id:id,forKey:canonicalKey,defaults:defaults)
                return Receipt(published:true,url:shareURL(id),verifiedID:true)
            }
        }catch{NSLog("LRCLIB accepted; read-back deferred: %@",error.localizedDescription)}
        return Receipt(published:true,url:webSearchURL(payload),verifiedID:false)
    }
}

// The TV uses the existing VLC drawable. Never create a second decoder or
// attach the same NSView to both windows at once.
