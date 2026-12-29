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

// The TV uses the existing VLC drawable. Never create a second decoder or
// attach the same NSView to both windows at once.
