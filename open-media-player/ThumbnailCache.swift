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
import Darwin


enum OMPSongArt {
    private static let hexDigits=Array("0123456789abcdef".utf8)
    private static func filename(_ id:String)->String{
        // Same SHA-256 filename; avoid 32 Foundation format calls per lookup.
        var bytes=[UInt8]();bytes.reserveCapacity(68)
        for byte in SHA256.hash(data:Data(id.utf8)){
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 15)])
        }
        bytes.append(contentsOf:[46,106,112,103])
        return String(decoding:bytes,as:UTF8.self)
    }
    // These user-domain roots are process-stable. Resolve them once, not
    // for every library thumbnail or metadata cache probe.
    private static let cachedDirectory=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("OpenMediaPlayer/SongArtwork",isDirectory:true)
    private static let manualDirectory=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("OpenMediaPlayer/ManualArtwork",isDirectory:true)
    private static func cachedFile(named name:String)->URL{
        cachedDirectory.appendingPathComponent(name)
    }
    private static func manualFile(named name:String)->URL{
        manualDirectory.appendingPathComponent(name)
    }
    static func file(_ id:String)->URL{cachedFile(named:filename(id))}
    static func manualFile(_ id:String)->URL{manualFile(named:filename(id))}
    static func fallbackFile(_ id:String)->URL{file(id).appendingPathExtension("artist.jpg")}
    static func loadFallback(_ id:String)->NSImage?{let url=fallbackFile(id);return pendingNSImage(url) ?? NSImage(contentsOf:url)}
    static func thumbnailURL(_ id:String)->URL?{
        let name=filename(id),cached=cachedFile(named:name)
        return [manualFile(named:name),cached,cached.appendingPathExtension("artist.jpg")].first{FileManager.default.fileExists(atPath:$0.path)}
    }
    static func stamp(_ url:URL)->String{
        let facts=try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        return url.path+"|"+String(facts?.fileSize ?? 0)+"|"+String(facts?.contentModificationDate?.timeIntervalSince1970 ?? 0)
    }
    static func hasManual(_ id:String)->Bool{FileManager.default.fileExists(atPath:manualFile(id).path)}
    static func load(_ id:String)->NSImage?{
        let name=filename(id)
        let cached=cachedFile(named:name)
        return NSImage(contentsOf:manualFile(named:name)) ?? pendingNSImage(cached) ?? NSImage(contentsOf:cached)
    }
    // Cache only a successful validation, not the NSImage itself or a miss.
    // The fingerprint includes filesystem identity so atomic replacements
    // invalidate the result even when size and modification time match.
    private struct ArtworkFingerprint:Equatable{
        let device:UInt64
        let inode:UInt64
        let size:UInt64
        let modified:Date
        let created:Date
        init?(_ attributes:[FileAttributeKey:Any]){
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let device=attributes[.systemNumber] as? NSNumber,
                  let inode=attributes[.systemFileNumber] as? NSNumber,
                  let size=attributes[.size] as? NSNumber,
                  let modified=attributes[.modificationDate] as? Date,
                  let created=attributes[.creationDate] as? Date else{return nil}
            self.device=device.uint64Value;self.inode=inode.uint64Value
            self.size=size.uint64Value;self.modified=modified;self.created=created
        }
    }
    private final class ArtworkValidation{
        let fingerprint:ArtworkFingerprint
        init(_ fingerprint:ArtworkFingerprint){self.fingerprint=fingerprint}
    }
    private static let artworkValidations:NSCache<NSURL,ArtworkValidation>={
        let cache=NSCache<NSURL,ArtworkValidation>()
        cache.countLimit=512
        return cache
    }()
    private static let legacyArtworkProbe=UserDefaults.standard.bool(forKey:"media.artwork.legacyValidation")
    static func hasLoadableArtwork(_ id:String)->Bool{
        let name=filename(id)
        let manager=FileManager.default
        // Preserve manual-before-cached ordering and the same NSImage
        // validation on first access, changed files, and unstatable paths.
        for url in [manualFile(named:name),cachedFile(named:name)]{
            if pendingImage(url) != nil{return true}
            if legacyArtworkProbe{
                if manager.fileExists(atPath:url.path),NSImage(contentsOf:url) != nil{return true}
                continue
            }
            let key=url as NSURL
            guard let attributes=try? manager.attributesOfItem(atPath:url.path),
                  let fingerprint=ArtworkFingerprint(attributes) else{
                artworkValidations.removeObject(forKey:key)
                if manager.fileExists(atPath:url.path),NSImage(contentsOf:url) != nil{return true}
                continue
            }
            if artworkValidations.object(forKey:key)?.fingerprint==fingerprint{return true}
            artworkValidations.removeObject(forKey:key)
            guard NSImage(contentsOf:url) != nil else{continue}
            // Do not cache a validation if the file was replaced during it.
            if let after=try? manager.attributesOfItem(atPath:url.path),
               ArtworkFingerprint(after)==fingerprint{
                artworkValidations.setObject(ArtworkValidation(fingerprint),forKey:key)
            }
            return true
        }
        return false
    }
    static func saveManual(_ image:NSImage,_ id:String)throws{
        guard let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let data=bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.88]) else{throw CocoaError(.fileWriteUnknown)}
        let url=manualFile(id)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
    private static let saveQueue=DispatchQueue(label:"org.openprojects.mediaplayer.songart.save",qos:.utility)
    private final class PendingWrite:@unchecked Sendable{
        let image:CGImage
        init(_ image:CGImage){self.image=image}
    }
    private static let pendingLock=NSLock()
    private static var pendingWrites:[URL:PendingWrite]=[:]
    private static let pendingSlots=DispatchSemaphore(value:8)
    private static func pendingImage(_ url:URL)->CGImage?{
        pendingLock.lock();defer{pendingLock.unlock()}
        return pendingWrites[url]?.image
    }
    private static func pendingNSImage(_ url:URL)->NSImage?{
        pendingImage(url).map{NSImage(cgImage:$0,size:.zero)}
    }
    private static let legacySyncSave=UserDefaults.standard.bool(forKey:"media.artwork.legacySyncSave")
    static func decodeImageData(_ data:Data)->CGImage?{
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        return CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
    }
    static func decodeImageURL(_ url:URL)->CGImage?{
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
        return CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
    }
    static func loadDecoded(_ id:String)->CGImage?{
        let name=filename(id)
        let cached=cachedFile(named:name)
        return decodeImageURL(manualFile(named:name)) ?? pendingImage(cached) ?? decodeImageURL(cached)
    }
    static func loadFallbackDecoded(_ id:String)->CGImage?{
        let url=fallbackFile(id)
        return pendingImage(url) ?? decodeImageURL(url)
    }
    static func save(_ image:NSImage,_ id:String){saveCached(image,to:file(id))}
    static func saveFallback(_ image:NSImage,_ id:String){saveCached(image,to:fallbackFile(id))}
    private static func writeEncoded(_ data:Data,to url:URL){
        guard data.count<=4*1024*1024 else{return}
        try? FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? data.write(to:url,options:.atomic)
    }
    private static func saveCached(_ image:NSImage,to url:URL){
        if !legacySyncSave,let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),pendingSlots.wait(timeout:.now()) == .success{
            let pending=PendingWrite(cg)
            pendingLock.lock();pendingWrites[url]=pending;pendingLock.unlock()
            saveQueue.async{
                defer{
                    pendingLock.lock()
                    if pendingWrites[url] === pending{pendingWrites.removeValue(forKey:url)}
                    pendingLock.unlock();pendingSlots.signal()
                }
                let data=NSMutableData()
                guard let destination=CGImageDestinationCreateWithData(data as CFMutableData,UTType.jpeg.identifier as CFString,1,nil) else{return}
                CGImageDestinationAddImage(destination,pending.image,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else{return}
                writeEncoded(data as Data,to:url)
            }
            return
        }
        guard let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let data=bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.82]) else{return}
        // Preserve ordering if a bounded queue is full or ImageIO cannot be used.
        saveQueue.sync{writeEncoded(data,to:url)}
    }
}
private enum OMPLocalThumb {
    // Decode directly at display resolution on a utility thread.
    static func decode(_ source:CGImageSource,maxPixel:Int=320)->CGImage?{
        var options:[CFString:Any]=[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:maxPixel,
            kCGImageSourceShouldCache:true,
            kCGImageSourceShouldCacheImmediately:true
        ]
        if let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any]{
            let w=props[kCGImagePropertyPixelWidth as String] as? Int ?? 0
            let h=props[kCGImagePropertyPixelHeight as String] as? Int ?? 0
            let largest=max(w,h)
            if largest>=2560{options[kCGImageSourceSubsampleFactor]=8}
            else if largest>=1280{options[kCGImageSourceSubsampleFactor]=4}
            else if largest>=640{options[kCGImageSourceSubsampleFactor]=2}
        }
        return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
    }
    static func fromFile(_ url:URL,maxPixel:Int=320)->CGImage?{
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
        return decode(source,maxPixel:maxPixel)
    }
    static func fromData(_ data:Data,maxPixel:Int=320)->CGImage?{
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        return decode(source,maxPixel:maxPixel)
    }
    static func downscale(_ cg:CGImage,maxPixel:Int)->CGImage{
        let w=cg.width,h=cg.height,largest=max(w,h)
        guard largest>maxPixel,largest>0 else{return cg}
        let scale=CGFloat(maxPixel)/CGFloat(largest)
        let nw=max(1,Int(round(CGFloat(w)*scale))),nh=max(1,Int(round(CGFloat(h)*scale)))
        guard let ctx=CGContext(data:nil,width:nw,height:nh,bitsPerComponent:8,bytesPerRow:0,space:cg.colorSpace ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else{return cg}
        ctx.interpolationQuality = .medium
        ctx.draw(cg,in:CGRect(x:0,y:0,width:nw,height:nh))
        return ctx.makeImage() ?? cg
    }
    // Quick Look can lack a thumbnail provider even for a playable MOV.
    // Decode a real frame off the presentation actor; preserve portrait rotation.
    static func videoFrame(_ url:URL,duration:Double?)->CGImage?{
        let asset=AVURLAsset(url:url)
        let generator=AVAssetImageGenerator(asset:asset)
        generator.appliesPreferredTrackTransform=true
        generator.maximumSize=CGSize(width:320,height:320)
        let length=duration ?? 0
        let usable=length.isFinite && length>0
        let first=usable ? min(1.0,length*0.15):0
        let middle=usable ? min(5.0,length*0.5):0
        let tolerance=CMTime(seconds:usable ? min(0.25,length*0.1):0.1,preferredTimescale:600)
        generator.requestedTimeToleranceBefore=tolerance
        generator.requestedTimeToleranceAfter=tolerance
        for seconds in [first,0,middle]{
            if let image=try? generator.copyCGImage(at:CMTime(seconds:seconds,preferredTimescale:600),actualTime:nil){return image}
        }
        return nil
    }
    // Optional local FFmpeg fallback for containers/codecs unsupported by
    // Apple's decoder. Never download tools or block the UI to decode a frame.
    static func externalVideoFrame(_ url:URL,duration:Double?)->CGImage?{
        let candidates=["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg","/opt/local/bin/ffmpeg"]
        guard let executable=candidates.first(where:{FileManager.default.isExecutableFile(atPath:$0)}) else{return nil}
        let output=FileManager.default.temporaryDirectory.appendingPathComponent("omp-thumb-"+UUID().uuidString+".jpg")
        defer{try? FileManager.default.removeItem(at:output)}
        let process=Process()
        process.executableURL=URL(fileURLWithPath:executable)
        let length=duration ?? 0
        let seek=length.isFinite && length>0 ? min(1.0,length*0.15):0
        process.arguments=["-nostdin","-hide_banner","-loglevel","error","-threads","1","-ss",String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),seek),"-i",url.path,"-map","0:v:0","-an","-sn","-dn","-frames:v","1","-vf","scale=320:320:force_original_aspect_ratio=decrease","-threads","1","-y",output.path]
        process.standardOutput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        let done=DispatchSemaphore(value:0)
        process.terminationHandler={_ in done.signal()}
        do{try process.run()}catch{return nil}
        if done.wait(timeout:.now()+6) == .timedOut{
            if process.isRunning{process.terminate()}
            if done.wait(timeout:.now()+1) == .timedOut,process.isRunning{kill(process.processIdentifier,SIGKILL);_ = done.wait(timeout:.now()+1)}
            return nil
        }
        guard process.terminationStatus==0 else{return nil}
        return fromFile(output)
    }
    static func musicFile(_ url:URL,_ cached:URL)->CGImage?{
        if let image=fromFile(cached){return image}
        let stem=url.deletingPathExtension()
        for ext in ["jpg","jpeg","png"]{
            if let image=fromFile(stem.appendingPathExtension(ext)){return image}
        }
        if let side=EnrichmentTools.sidecars(url,extensions:["jpg","jpeg","png"]).first{return fromFile(side)}
        return nil
    }
}
struct OMPCachedFile:Codable,Equatable {
    let size:Int64
    let modified:Date
    // Foundation JSONEncoder/JSONDecoder round-trips APFS nanosecond Dates with ~1e-7s ULP drift;
    // exact IEEE-754 Date equality falsely rejected valid disk-cache records and triggered scan invalidations.
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.size==rhs.size && abs(lhs.modified.timeIntervalSinceReferenceDate-rhs.modified.timeIntervalSinceReferenceDate)<0.001
    }
    private static let factsLock=NSLock()
    private static var recentFacts:[String:(uptime:Double,facts:OMPCachedFile)]=[:]
    static func cachedRead(_ item:MediaEntry)->Self{
        let now=ProcessInfo.processInfo.systemUptime
        let id=item.id
        factsLock.lock()
        if let hit=recentFacts[id],now-hit.uptime<45{
            factsLock.unlock()
            return hit.facts
        }
        factsLock.unlock()
        let fresh=read(item)
        factsLock.lock()
        if recentFacts.count>=16384{recentFacts.removeAll(keepingCapacity:true)}
        recentFacts[id]=(now,fresh)
        factsLock.unlock()
        return fresh
    }
    static func rememberFacts(_ facts:Self,for id:String){
        let now=ProcessInfo.processInfo.systemUptime
        factsLock.lock()
        if recentFacts.count>=16384{recentFacts.removeAll(keepingCapacity:true)}
        recentFacts[id]=(now,facts)
        factsLock.unlock()
    }
    static func invalidateCached(_ id:String){
        factsLock.lock();recentFacts.removeValue(forKey:id);factsLock.unlock()
    }
    static func clearCached(){
        factsLock.lock();recentFacts.removeAll(keepingCapacity:true);factsLock.unlock()
    }
    static func read(_ item:MediaEntry)->Self{
        let v=try? item.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        return Self(size:Int64(v?.fileSize ?? 0),modified:v?.contentModificationDate ?? .distantPast)
    }
}

/// Deterministic O(1) doubly-linked LRU cache immune to macOS NSCache/libcache auto-purges.
private final class OMPThumbnailLRUCache<Value>:@unchecked Sendable{
    private final class Node{
        let key:String
        var value:Value
        var cost:Int
        weak var prev:Node?
        var next:Node?
        init(key:String,value:Value,cost:Int){
            self.key=key;self.value=value;self.cost=cost
        }
    }
    private let lock=NSLock()
    private let countLimit:Int
    private let costLimit:Int
    private var map:[String:Node]=[:]
    private var head:Node?
    private var tail:Node?
    private var totalCost=0

    init(countLimit:Int,costLimit:Int){
        self.countLimit=max(32,countLimit)
        self.costLimit=max(1024*1024,costLimit)
        map.reserveCapacity(min(countLimit,2048))
    }
    private func unlink(_ node:Node){
        let p=node.prev,n=node.next
        if let p{p.next=n}else{head=n}
        if let n{n.prev=p}else{tail=p}
        node.prev=nil;node.next=nil
    }
    private func insertAtHead(_ node:Node){
        node.prev=nil
        node.next=head
        if let h=head{h.prev=node}else{tail=node}
        head=node
    }
    func get(_ key:String)->Value?{
        lock.lock();defer{lock.unlock()}
        guard let node=map[key] else{return nil}
        if head !== node{unlink(node);insertAtHead(node)}
        return node.value
    }
    func peek(_ key:String)->Value?{
        lock.lock();defer{lock.unlock()}
        return map[key]?.value
    }
    func set(_ value:Value,forKey key:String,cost:Int){
        let safeCost=max(1,cost)
        lock.lock();defer{lock.unlock()}
        if let existing=map[key]{
            totalCost += safeCost-existing.cost
            existing.value=value
            existing.cost=safeCost
            if head !== existing{unlink(existing);insertAtHead(existing)}
        }else{
            let node=Node(key:key,value:value,cost:safeCost)
            map[key]=node
            totalCost += safeCost
            insertAtHead(node)
        }
        while map.count>countLimit || (totalCost>costLimit && map.count>1){
            guard let lru=tail else{break}
            unlink(lru)
            map.removeValue(forKey:lru.key)
            totalCost=max(0,totalCost-lru.cost)
        }
    }
    func remove(_ key:String){
        lock.lock();defer{lock.unlock()}
        guard let node=map.removeValue(forKey:key) else{return}
        unlink(node)
        totalCost=max(0,totalCost-node.cost)
    }
    func trim(toFraction fraction:Double){
        let f=max(0,min(1,fraction))
        let targetCount=Int(Double(countLimit)*f)
        let targetCost=Int(Double(costLimit)*f)
        lock.lock();defer{lock.unlock()}
        while map.count>targetCount || (totalCost>targetCost && !map.isEmpty){
            guard let lru=tail else{break}
            unlink(lru)
            map.removeValue(forKey:lru.key)
            totalCost=max(0,totalCost-lru.cost)
        }
    }
    func removeAll(){
        lock.lock()
        var cur=head
        head=nil;tail=nil;totalCost=0
        map.removeAll(keepingCapacity:true)
        lock.unlock()
        while let n=cur{
            let nxt=n.next
            n.next=nil;n.prev=nil
            cur=nxt
        }
    }
}
struct OMPLibrarySnapshot:Codable,Equatable {
    let roots:[String]
    let excluded:[String]
    let entries:[MediaEntry]
    let facts:[String:OMPCachedFile]
    static var file:URL{FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("OpenMediaPlayer/LibraryIndex-v2.json")}
    static func read(roots:[String],excluded:Set<String>)->Self?{
        guard let data=try? Data(contentsOf:file),data.count<32*1024*1024,
              let value=try? JSONDecoder().decode(Self.self,from:data),
              value.roots==roots.sorted(),value.excluded==excluded.sorted(),value.entries.count<=30000 else{return nil}
        return value
    }
    func save(){guard let data=try? JSONEncoder().encode(self) else{return};try? FileManager.default.createDirectory(at:Self.file.deletingLastPathComponent(),withIntermediateDirectories:true);try? data.write(to:Self.file,options:.atomic)}
}
enum OMPThumbnailDisk {
    struct Record:Codable{
        let facts:OMPCachedFile
        let duration:Double
        let jpeg:Data?
        let created:Date
        var decoderRevision:Int?=nil
        var sidecarJPEG:Bool?=nil
    }
    static let decoderRevision=3
    private static let hexDigits=Array("0123456789abcdef".utf8)
    private static func stem(_ id:String)->String{
        var bytes=[UInt8]();bytes.reserveCapacity(64)
        for byte in SHA256.hash(data:Data(id.utf8)){
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 15)])
        }
        return String(decoding:bytes,as:UTF8.self)
    }
    static let directory:URL=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("OpenMediaPlayer/Thumbnails-v1",isDirectory:true)
    static func file(_ id:String)->URL{directory.appendingPathComponent(stem(id)+".json")}
    static func jpegFile(_ id:String)->URL{directory.appendingPathComponent(stem(id)+".jpg")}
    static func read(_ id:String,facts:OMPCachedFile,retryVisual:Bool)->Record?{
        let stemName=stem(id)
        let metaURL=directory.appendingPathComponent(stemName+".json")
        guard let data=try? Data(contentsOf:metaURL,options:.mappedIfSafe),data.count<2*1024*1024,
              let record=try? JSONDecoder().decode(Record.self,from:data),record.facts==facts else{return nil}
        let age=Date().timeIntervalSince(record.created)
        if record.sidecarJPEG==true{
            guard age<30*86400 else{return nil}
            let rawURL=directory.appendingPathComponent(stemName+".jpg")
            guard let jpg=try? Data(contentsOf:rawURL,options:.mappedIfSafe),!jpg.isEmpty,jpg.count<2*1024*1024 else{return nil}
            return Record(facts:record.facts,duration:record.duration,jpeg:jpg,created:record.created,decoderRevision:record.decoderRevision,sidecarJPEG:true)
        }
        guard age<(record.jpeg==nil ? (retryVisual ? 300:86400):30*86400) else{return nil}
        // Keep successful v1 records, but immediately retry old visual misses.
        if retryVisual,record.jpeg==nil,record.decoderRevision != decoderRevision{return nil}
        return record
    }
    static func save(_ id:String,record:Record){
        let stemName=stem(id)
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let metaURL=directory.appendingPathComponent(stemName+".json")
        let rawURL=directory.appendingPathComponent(stemName+".jpg")
        if let bytes=record.jpeg,!bytes.isEmpty,bytes.count<2*1024*1024{
            guard (try? bytes.write(to:rawURL,options:.atomic)) != nil else{return}
            let slim=Record(facts:record.facts,duration:record.duration,jpeg:nil,created:record.created,decoderRevision:record.decoderRevision,sidecarJPEG:true)
            guard let meta=try? JSONEncoder().encode(slim) else{return}
            try? meta.write(to:metaURL,options:.atomic)
            return
        }
        try? FileManager.default.removeItem(at:rawURL)
        guard let data=try? JSONEncoder().encode(record),data.count<2*1024*1024 else{return}
        try? data.write(to:metaURL,options:.atomic)
    }
    static func prune(){
        let keys:Set<URLResourceKey>=[.fileSizeKey,.contentModificationDateKey]
        let rows=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles])) ?? []
        var groups:[String:(urls:[URL],size:Int,date:Date)]=[:]
        for u in rows{
            guard let v=try? u.resourceValues(forKeys:keys) else{continue}
            let stem=u.deletingPathExtension().lastPathComponent
            let sz=v.fileSize ?? 0
            let dt=v.contentModificationDate ?? .distantPast
            if var cur=groups[stem]{
                cur.urls.append(u);cur.size+=sz;if dt>cur.date{cur.date=dt}
                groups[stem]=cur
            }else{
                groups[stem]=([u],sz,dt)
            }
        }
        let sorted=groups.values.sorted{$0.date>$1.date}
        var bytes=0
        let now=Date()
        for entry in sorted{
            bytes+=entry.size
            if bytes>512*1024*1024 || now.timeIntervalSince(entry.date)>45*86400{
                for u in entry.urls{try? FileManager.default.removeItem(at:u)}
            }
        }
    }
}
// Hover changes only the card under the pointer, not the whole library.
struct OMPLibraryHover<Content:View>:View{
    @OMPState private var hovered=false
    let content:(Bool)->Content
    var body:some View{
        content(hovered).onHover{inside in
            if inside{if !hovered,!OMPScrollActivity.busy{hovered=true}}
            else if hovered{hovered=false}
        }
    }
}
// Artwork discovered for another track must not invalidate the entire
// player. A mounted consumer receives only changes for its own media ID.
enum OMPArtworkChanges{
    // Route artwork events to the matching mounted consumers. Weak values
    // keep the registry from retaining a publisher for every scanned file.
    // The modifier/subscription retains the subject while a consumer exists.
    private static let channels=NSMapTable<NSString,PassthroughSubject<Void,Never>>(keyOptions:.strongMemory,valueOptions:.weakMemory)
    private static let lock=NSLock()
    static func publisher(for id:String)->PassthroughSubject<Void,Never>{
        lock.lock();defer{lock.unlock()}
        let key=id as NSString
        if let existing=channels.object(forKey:key){return existing}
        let subject=PassthroughSubject<Void,Never>()
        channels.setObject(subject,forKey:key)
        return subject
    }
    static func send(_ id:String){
        lock.lock()
        let subject=channels.object(forKey:id as NSString)
        lock.unlock()
        // Do not hold the registry lock during synchronous UI notifications.
        subject?.send(())
    }
}
struct OMPArtworkRevisionReader<Content:View>:View{
    let id:String
    @ViewBuilder var content:()->Content
    @OMPState private var revision:UInt64=0
    var body:some View{
        let _=revision
        content().onReceive(OMPArtworkChanges.publisher(for:id)){_ in revision &+= 1}
    }
}
private enum OMPThumbnailRAM{
    struct CompressedThumb:@unchecked Sendable{
        let jpeg:Data
        let duration:Double
    }
    static let bitmap:OMPThumbnailLRUCache<NSImage>={
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        return OMPThumbnailLRUCache<NSImage>(countLimit:low ? 3000:6000,costLimit:(low ? 220:480)*1024*1024)
    }()
    static let compressed:OMPThumbnailLRUCache<CompressedThumb>={
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        return OMPThumbnailLRUCache<CompressedThumb>(countLimit:low ? 4500:9000,costLimit:(low ? 56:112)*1024*1024)
    }()
    static let micro:OMPThumbnailLRUCache<CGImage>={
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        return OMPThumbnailLRUCache<CGImage>(countLimit:low ? 8000:16000,costLimit:(low ? 96:192)*1024*1024)
    }()
}
struct OMPMediaThumbnail:View,Equatable {
    let item:MediaEntry
    let accent:Color
    let online:Bool
    var revision:Int=0
    // All four callers already specify exact thumbnail dimensions. Use those
    // directly rather than instantiating an additional geometry reader per cell.
    let width:CGFloat
    let height:CGFloat
    let cornerRadius:CGFloat
    let showPlayIcon:Bool
    let showDuration:Bool
    let durationBottomLeading:Bool
    @OMPState private var artworkEvent:UInt64=0
    // One coherent presentation update per completed thumbnail, rather than
    // invalidating the lazy cell separately for identity, image and duration.
    private struct Snapshot{
        let id:String
        let image:NSImage?
        let duration:Double?
        let durationLabel:String?
        @MainActor init(id:String,image:NSImage?,duration:Double?){
            self.id=id;self.image=image;self.duration=duration
            durationLabel=OMPMediaThumbnail.formattedDuration(duration)
        }
    }
    // Recreated lazy cells and shared thumbnail subscribers often format the
    // same integer duration. Keep the original text and a bounded RAM cache.
    @MainActor private static var durationLabels:[Int:String]=[:]
    @MainActor static func cachedDurationLabel(for id:String)->String?{
        formattedDuration(completedDurations[id])
    }
    @MainActor private static func formattedDuration(_ duration:Double?)->String?{
        guard let duration,duration.isFinite,duration>0,duration<8640000 else{return nil}
        let seconds=Int(duration)
        if let label=durationLabels[seconds]{return label}
        let label=String(format:"%02d:%02d",seconds/60,seconds%60)
        if durationLabels.count>=4096{durationLabels.removeAll(keepingCapacity:true)}
        durationLabels[seconds]=label
        return label
    }
    private struct RequestIdentity:Hashable{
        let id:String
        let revision:Int
        let artworkEvent:UInt64
    }
    @OMPState private var snapshot:Snapshot?
    // A recreated lazy cell often already has a complete RAM result. Seed its
    // State before its first body instead of forcing a second layout pass
    // merely to copy that result into State after the task starts.
    @MainActor init(item:MediaEntry,accent:Color,online:Bool,revision:Int=0,width:CGFloat,height:CGFloat,cornerRadius:CGFloat=0,showPlayIcon:Bool=true,showDuration:Bool=true,durationBottomLeading:Bool=false){
        self.item=item;self.accent=accent;self.online=online;self.revision=revision
        self.width=width;self.height=height;self.cornerRadius=cornerRadius
        self.showPlayIcon=showPlayIcon;self.showDuration=showDuration;self.durationBottomLeading=durationBottomLeading
        let id=item.id
        // A fresh negative cache entry is a completed result too. Avoid a
        // second cell layout just to publish the same placeholder/duration.
        let result=Self.completedResult(id)
        _snapshot=OMPState(initialValue:result.map{Snapshot(id:id,image:$0.0,duration:$0.1)})
    }
    // Skip parent-driven updates of unchanged image subtrees, while retaining
    // the cell's own State/task and artwork-change subscription. Every input
    // that affects the rendered content or thumbnail request participates.
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.item==rhs.item && lhs.item.url==rhs.item.url &&
        lhs.item.kind==rhs.item.kind && lhs.item.name==rhs.item.name &&
        lhs.accent==rhs.accent && lhs.online==rhs.online &&
        lhs.revision==rhs.revision && lhs.width==rhs.width && lhs.height==rhs.height && lhs.cornerRadius==rhs.cornerRadius &&
        lhs.showPlayIcon==rhs.showPlayIcon && lhs.showDuration==rhs.showDuration && lhs.durationBottomLeading==rhs.durationBottomLeading
    }

    @MainActor static func trimRAMCache(aggressive:Bool){
        if aggressive{
            purgeRAMCache()
        }else{
            OMPThumbnailRAM.bitmap.trim(toFraction:0.5)
            OMPThumbnailRAM.micro.trim(toFraction:0.5)
        }
    }
    @MainActor static func purgeRAMCache(){
        OMPThumbnailRAM.bitmap.removeAll()
        OMPThumbnailRAM.compressed.removeAll()
        OMPThumbnailRAM.micro.removeAll()
        OMPCachedFile.clearCached()
        localMisses.removeAll(keepingCapacity:true)
        coverStamps.removeAll(keepingCapacity:true)
    }
    private static let maxForegroundLoads=8
    private static let maxHeavyVideoLoads=2
    @MainActor private static var activeLoads=0
    @MainActor private static var heavyVideoLoads=0
    @MainActor private static var heavyVideoWaiters:[(token:UUID,continuation:AsyncStream<Void>.Continuation)]=[]
    @MainActor private static func acquireHeavyVideoSlot() async {
        while !Task.isCancelled{
            if heavyVideoLoads<maxHeavyVideoLoads{
                heavyVideoLoads+=1
                return
            }
            let token=UUID()
            let (stream,cont)=AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
            heavyVideoWaiters.append((token,cont))
            var woke=false
            defer{
                if !woke,let idx=heavyVideoWaiters.firstIndex(where:{$0.token==token}){
                    heavyVideoWaiters.remove(at:idx)
                }
                cont.finish()
            }
            for await _ in stream{woke=true;break}
        }
    }
    @MainActor private static func releaseHeavyVideoSlot(){
        heavyVideoLoads=max(0,heavyVideoLoads-1)
        if heavyVideoLoads<maxHeavyVideoLoads,!heavyVideoWaiters.isEmpty{
            // LIFO: decode most recently scrolled-to visible videos first.
            let next=heavyVideoWaiters.removeLast()
            next.continuation.yield(())
        }
    }
    @MainActor private final class LoadResult{
        let value:(NSImage?,Double?)
        init(_ value:(NSImage?,Double?)){self.value=value}
    }
    @MainActor private static var pending:[String:Task<LoadResult,Never>]=[:]
    @MainActor private static var generations:[String:UUID]=[:]
    @MainActor private static var backgroundLoads=0
    @MainActor private static var completedDurations:[String:Double]=[:]
    @MainActor private static var localMisses:[String:Double]=[:]
    @MainActor private static var coverStamps:[String:String]=[:]
    // Lazy grids can create many subscribers while all decode slots are busy.
    // Wake them on an actual slot release instead of polling every 20 ms.
    private struct SlotWaiter{
        let token:UUID
        let id:String
        let background:Bool
        let continuation:AsyncStream<Void>.Continuation
    }
    @MainActor private static var slotWaiters:[SlotWaiter]=[]
    @MainActor private static func waitForLoadSlot(_ id:String,background:Bool) async{
        let token=UUID()
        let (stream,continuation)=AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        slotWaiters.append(SlotWaiter(token:token,id:id,background:background,continuation:continuation))
        var notified=false
        defer{
            // Every explicit yield follows removal from slotWaiters. Only
            // a cancelled/unfinished wait needs to search the queue again.
            if !notified,let index=slotWaiters.firstIndex(where:{$0.token==token}){
                slotWaiters.remove(at:index)
            }
            continuation.finish()
            // A selected subscriber can disappear during a lazy scroll.
            // Hand its available slot on rather than strand other waiters.
            if Task.isCancelled{notifyLoadSlotReleased()}
        }
        for await _ in stream{notified=true;break}
    }
    @MainActor private static func notifySharedLoadStarted(_ id:String){
        // Starting a load consumes a slot, it never frees one. Only wake
        // subscribers of this newly coalesced ID; do not inspect every
        // waiting cell's image/duration caches on each grid decode start.
        var ready:[SlotWaiter]=[]
        slotWaiters.removeAll{waiter in
            guard waiter.id==id else{return false}
            ready.append(waiter);return true
        }
        for waiter in ready{waiter.continuation.yield(())}
    }
    @MainActor private static func notifyLoadSlotReleased(){
        var ready:[SlotWaiter]=[]
        var readiness:[String:Bool]=[:]
        let free=max(0,maxForegroundLoads-activeLoads)
        // First wake all waiters whose media ID has already finished or coalesced.
        slotWaiters.removeAll{waiter in
            let resolved:Bool
            if let known=readiness[waiter.id]{resolved=known}
            else{
                resolved=pending[waiter.id] != nil || completedResult(waiter.id) != nil
                readiness[waiter.id]=resolved
            }
            if resolved{ready.append(waiter);return true}
            return false
        }
        // Admit foreground waiters in LIFO order so currently visible cells load immediately
        // instead of waiting behind hundreds of cells scrolled past earlier.
        var admitted=0
        if free>0,!slotWaiters.isEmpty{
            var idx=slotWaiters.count-1
            while idx>=0 && admitted<free{
                if !slotWaiters[idx].background{
                    ready.append(slotWaiters.remove(at:idx))
                    admitted+=1
                }
                idx-=1
            }
        }
        if admitted<free,backgroundLoads==0,activeLoads+admitted<2,
           let index=slotWaiters.firstIndex(where:{$0.background}){
            ready.append(slotWaiters.remove(at:index))
        }
        for waiter in ready{waiter.continuation.yield(())}
    }
    @MainActor private static func completedResult(_ id:String)->(NSImage?,Double)?{
        guard let duration=completedDurations[id] else{return nil}
        if let image=cached(id){return(image,duration)}
        if let miss=localMisses[id],ProcessInfo.processInfo.systemUptime<miss{return(nil,duration)}
        return nil
    }
    static func cached(_ id:String)->NSImage?{OMPThumbnailRAM.bitmap.get(id)}
    static func cachedMicroCG(_ id:String)->CGImage?{
        if let cg=OMPThumbnailRAM.micro.get(id){return cg}
        if let img=OMPThumbnailRAM.bitmap.get(id){return img.cgImage(forProposedRect:nil,context:nil,hints:nil)}
        return nil
    }
    @MainActor static func prepareMicro(_ item:MediaEntry) async -> CGImage?{
        let id=item.id
        if let cg=OMPThumbnailRAM.micro.get(id){return cg}
        if item.kind != .music,let mem=OMPThumbnailRAM.compressed.get(id){
            let cg=await Task.detached(priority:.userInitiated){OMPLocalThumb.fromData(mem.jpeg,maxPixel:160)}.value
            if let cg{
                OMPThumbnailRAM.micro.set(cg,forKey:id,cost:max(1,cg.width*cg.height)*4)
                return cg
            }
        }
        let (img,_)=await prepare(item)
        guard !Task.isCancelled else{return nil}
        if let cg=OMPThumbnailRAM.micro.get(id){return cg}
        if let mem=OMPThumbnailRAM.compressed.get(id){
            let cg=await Task.detached(priority:.userInitiated){OMPLocalThumb.fromData(mem.jpeg,maxPixel:160)}.value
            if let cg{
                OMPThumbnailRAM.micro.set(cg,forKey:id,cost:max(1,cg.width*cg.height)*4)
                return cg
            }
        }
        if let raw=img?.cgImage(forProposedRect:nil,context:nil,hints:nil){
            let small=await Task.detached(priority:.userInitiated){OMPLocalThumb.downscale(raw,maxPixel:160)}.value
            OMPThumbnailRAM.micro.set(small,forKey:id,cost:max(1,small.width*small.height)*4)
            return small
        }
        return nil
    }
    static func remember(_ image:NSImage,id:String,decoded:CGImage?=nil){
        if let decoded{
            OMPThumbnailRAM.bitmap.set(image,forKey:id,cost:max(1,decoded.width*decoded.height)*4)
            return
        }
        let repPixels=image.representations.map{max(0,$0.pixelsWide)*max(0,$0.pixelsHigh)}.max() ?? 0
        let pixels=repPixels>0 ? repPixels:(image.cgImage(forProposedRect:nil,context:nil,hints:nil).map{max(1,$0.width*$0.height)} ?? max(1024,Int(max(1,image.size.width*2)*max(1,image.size.height*2))))
        OMPThumbnailRAM.bitmap.set(image,forKey:id,cost:pixels*4)
    }
    @MainActor static func rememberSongArtwork(_ image:NSImage,id:String){
        remember(image,id:id)
        localMisses.removeValue(forKey:id)
        coverStamps[id]=OMPSongArt.thumbnailURL(id).map{OMPSongArt.stamp($0)}
    }
    @MainActor private static func syncSavedCover(_ id:String,generation:UUID?,priority:TaskPriority) async {
        // Filesystem probes and stamp validation can page in data while the
        // lazy grid is scrolling. Do them on the same bounded load worker
        // path as the existing decode, rather than on the presentation actor.
        let candidate=await Task.detached(priority:priority){()->(URL,String)? in
            guard let url=OMPSongArt.thumbnailURL(id) else{return nil}
            return (url,OMPSongArt.stamp(url))
        }.value
        guard !Task.isCancelled,generations[id]==generation,let (url,stamp)=candidate else{return}
        if coverStamps[id]==stamp,cached(id) != nil{return}
        let previousStamp=coverStamps[id]
        let previousImage=cached(id)
        let cg=await Task.detached(priority:priority){()->CGImage? in
            guard let image=OMPLocalThumb.fromFile(url),
                  let current=OMPSongArt.thumbnailURL(id),
                  OMPSongArt.stamp(current)==stamp else{return nil}
            return image
        }.value
        // A manual/newer artwork update or invalidation while suspended must
        // win over a thumbnail decoded from the earlier file.
        guard !Task.isCancelled,generations[id]==generation,
              coverStamps[id]==previousStamp,cached(id) === previousImage,let cg else{return}
        remember(NSImage(cgImage:cg,size:.zero),id:id,decoded:cg)
        localMisses.removeValue(forKey:id)
        coverStamps[id]=stamp
    }
    // Fixed-size thumbnail composition: all children share one proposal.
    // Keep the previous overlay tree as an explicit rollback/A-B candidate.
    static let flatLayers=ProcessInfo.processInfo.environment["OMP_THUMB_LAYOUT"] != "overlays"
        && !UserDefaults.standard.bool(forKey:"media.library.useLegacyThumbnailLayers")
    @ViewBuilder private func thumbnailLayers(_ shown:NSImage?,durationLabel:String?)->some View{
        if Self.flatLayers{
            ZStack{
                if let image=shown{
                    Image(nsImage:image).resizable().scaledToFill()
                        .frame(width:width,height:height)
                        
                }else{
                    LinearGradient(colors:[accent.opacity(0.45),accent.opacity(0.08)],startPoint:.topLeading,endPoint:.bottomTrailing)
                        .frame(width:width,height:height)
                    Image(systemName:item.kind.icon).font(.system(size:30)).foregroundStyle(accent)
                        .frame(width:width,height:height)
                }
                if item.kind == .video && showPlayIcon{
                    Image(systemName:"play.fill").font(.title2).foregroundStyle(.white)
                        .frame(width:width,height:height)
                }
                if showDuration,item.kind == .video,let durationLabel{
                    Text(durationLabel).font(.system(size:11,weight:.medium).monospacedDigit())
                        .padding(.horizontal,6).padding(.vertical,2)
                        .background(.black.opacity(0.68),in:RoundedRectangle(cornerRadius:5,style:.continuous))
                        .foregroundStyle(.white).padding(6)
                        .frame(width:width,height:height,alignment:durationBottomLeading ? .bottomLeading:.bottomTrailing)
                }
            }.frame(width:width,height:height)
        }else{
            LinearGradient(colors:[accent.opacity(0.45),accent.opacity(0.08)],startPoint:.topLeading,endPoint:.bottomTrailing)
                .frame(width:width,height:height)
                .overlay{
                if shown == nil{
                    Image(systemName:item.kind.icon).font(.system(size:30)).foregroundStyle(accent)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                if let image=shown {
                    Image(nsImage:image).resizable().scaledToFill()
                        .frame(width:width,height:height)
                        
                }
                }
                .overlay{
                    if item.kind == .video{Image(systemName:"play.fill").font(.title2).foregroundStyle(.white).frame(maxWidth:.infinity,maxHeight:.infinity)}
                }
                .overlay(alignment:.bottomTrailing){
                    if let durationLabel{
                        Text(durationLabel).font(.caption2.monospacedDigit()).padding(4).background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:4)).foregroundStyle(.white).padding(5)
                    }
                }
        }
    }
    var body:some View{
        let current=snapshot?.id==item.id ? snapshot:nil
        let shown=current?.image ?? Self.cached(item.id)
        let durationLabel=current?.durationLabel
        return Group{ if cornerRadius > 0 { thumbnailLayers(shown,durationLabel:durationLabel).clipShape(RoundedRectangle(cornerRadius:cornerRadius)) } else { thumbnailLayers(shown,durationLabel:durationLabel) } }
            .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
            .onReceive(OMPArtworkChanges.publisher(for:item.id)){_ in artworkEvent &+= 1}
        .task(id:RequestIdentity(id:item.id,revision:revision,artworkEvent:artworkEvent)){
            let id=item.id
            // Remote channels have no local thumbnail work or duration to
            // publish. For a complete RAM hit, avoid a needless async worker
            // hop and State mutation, but still compare the exact image.
            guard item.url.isFileURL else{return}
            if let result=Self.completedResult(id),
               let previous=snapshot,previous.id==id,previous.image === result.0,previous.duration==result.1{return}
            // Incomplete or invalidated results use the existing bounded
            // pipeline; it remains the owner of decode and disk validation.
            let result=await Self.prepare(item)
            guard !Task.isCancelled else{return}
            let previous=snapshot?.id==id ? snapshot:nil
            let nextImage=result.0 ?? Self.cached(id) ?? previous?.image
            let nextDuration=result.1 ?? previous?.duration
            if previous==nil || previous?.image !== nextImage || previous?.duration != nextDuration{
                snapshot=Snapshot(id:id,image:nextImage,duration:nextDuration)
            }
        }
    }
    @MainActor static func invalidate(_ id:String){
        generations[id]=UUID()
        pending.removeValue(forKey:id)?.cancel()
        OMPThumbnailRAM.bitmap.remove(id);OMPThumbnailRAM.compressed.remove(id);OMPThumbnailRAM.micro.remove(id);OMPCachedFile.invalidateCached(id)
        completedDurations.removeValue(forKey:id);localMisses.removeValue(forKey:id);coverStamps.removeValue(forKey:id)
    }
    // The lazy cell is only a subscriber. Once a decode starts, its bounded
    // shared task owns the result, so scrolling away never discards completed work.
    @MainActor static func prepare(_ item:MediaEntry,knownFacts:OMPCachedFile?=nil,background:Bool=false) async -> (NSImage?,Double?) {
        let id=item.id
        if item.url.ompIsAndroidStream{
            if let existing=cached(id){return(existing,nil)}
            if let img=OMPAndroidThumbnailCache.shared.cachedImage(forObjectURL:item.url){
                remember(img,id:id)
                return(img,nil)
            }
            if let img=await OMPAndroidThumbnailCache.shared.loadAsync(forObjectURL:item.url,kind:item.kind){
                remember(img,id:id)
                return(img,nil)
            }
            return(nil,nil)
        }
        guard item.url.isFileURL else{return(nil,nil)}
        while !Task.isCancelled{
            if let result=completedResult(id){return(result.0,result.1)}
            if let task=pending[id]{return (await task.value).value}
            if background{
                guard await OMPScrollActivity.idle(),!Task.isCancelled else{return(nil,nil)}
                // A visible cell may have completed while the background
                // subscriber was waiting for idle. Recheck the finished
                // result before reserving a slot or repeating disk work.
                if let result=completedResult(id){return(result.0,result.1)}
                if let task=pending[id]{return (await task.value).value}
                // Idle indexing never occupies all of the visible-cell slots.
            }
            if activeLoads<maxForegroundLoads && (!background || (backgroundLoads<1 && activeLoads<2)){
                let generation=generations[id]
                activeLoads+=1
                if background{backgroundLoads+=1}
                let task=Task(priority:background ? .utility:.userInitiated){ @MainActor in
                    defer{
                        activeLoads-=1
                        if background{backgroundLoads-=1}
                        if generations[id]==generation{pending.removeValue(forKey:id)}
                        notifyLoadSlotReleased()
                    }
                    return LoadResult(await loadThumbnail(item,knownFacts:knownFacts,generation:generation,background:background))
                }
                pending[id]=task
                // A newly started task only changes eligibility for its
                // own ID. Slot release and cancellation still use the full
                // admission path to preserve foreground/background fairness.
                notifySharedLoadStarted(id)
                return (await task.value).value
            }
            await waitForLoadSlot(id,background:background)
        }
        return(nil,nil)
    }
    @MainActor private static func loadThumbnail(_ item:MediaEntry,knownFacts:OMPCachedFile?,generation:UUID?,background:Bool) async -> (NSImage?,Double?) {
        let id=item.id
        let priority:TaskPriority=background ? .utility:.userInitiated
        if item.kind == .music{await syncSavedCover(id,generation:generation,priority:priority)}
        guard !Task.isCancelled,generations[id]==generation else{return(nil,nil)}
        if let image=cached(id),let duration=completedDurations[id]{return(image,duration)}
        // Disk hits are deliberately not delayed by scroll-idle checks.
        // Resolve file facts and read the matching cache record in one
        // worker hop instead of waking the main actor between disk accesses.
        // Cache validation and its JPEG decode use the same worker. A
        // complete disk hit no longer resumes the main actor twice for each
        // lazy cell. Decode at the same resolution and preserve RAM priority.
        // Tier-2 in-memory compressed JPEG hit: ~0.15ms pure RAM decode, zero SSD stat/open.
        if item.kind != .music,cached(id)==nil,let mem=OMPThumbnailRAM.compressed.get(id){
            let cg=await Task.detached(priority:priority){OMPLocalThumb.fromData(mem.jpeg)}.value
            guard !Task.isCancelled,generations[id]==generation else{return(nil,nil)}
            if let cg{
                let img=NSImage(cgImage:cg,size:.zero)
                completedDurations[id]=mem.duration
                remember(img,id:id,decoded:cg)
                localMisses.removeValue(forKey:id)
                return(img,mem.duration)
            }
        }
        let needsImage=cached(id)==nil
        let (facts,disk,decoded)=await Task.detached(priority:priority){
            let facts:OMPCachedFile
            if let knownFacts{OMPCachedFile.rememberFacts(knownFacts,for:id);facts=knownFacts}
            else{facts=OMPCachedFile.cachedRead(item)}
            let disk=OMPThumbnailDisk.read(id,facts:facts,retryVisual:item.kind == .video || item.kind == .photos)
            let decoded=needsImage ? disk?.jpeg.flatMap{OMPLocalThumb.fromData($0)}:nil
            return (facts,disk,decoded)
        }.value
        guard !Task.isCancelled,generations[id]==generation else{return(nil,nil)}
        var found=cached(id)
        var decodedImage:NSImage?
        var decodedCG:CGImage?
        // Retain the exact worker-produced image pair for cache encoding.
        // Avoid NSImage rasterization on main when it has not been replaced.
        func useDecoded(_ cg:CGImage){
            let image=NSImage(cgImage:cg,size:.zero)
            found=image;decodedImage=image;decodedCG=cg
        }
        var length=completedDurations[id]
        if let disk{
            length=disk.duration
            if let bytes=disk.jpeg,!bytes.isEmpty{
                OMPThumbnailRAM.compressed.set(OMPThumbnailRAM.CompressedThumb(jpeg:bytes,duration:disk.duration),forKey:id,cost:bytes.count)
            }
            if found==nil{
                if let decoded{useDecoded(decoded)}
                else if !needsImage,let bytes=disk.jpeg,
                        let cg=await Task.detached(priority:priority,operation:{OMPLocalThumb.fromData(bytes)}).value{
                    // The RAM hit was evicted while the worker was reading.
                    useDecoded(cg)
                }
            }
        }
        // A corrupt cached JPEG must not become a permanent placeholder.
        let retryDecode=disk==nil || (disk?.jpeg != nil && found==nil)
        // Tier-1/Tier-2/Disk cache hits display immediately during scroll; defer ONLY expensive
        // cold source decodes (raw HEIC/48MP/AVAsset/VLC/QL) until trackpad scrolling settles.
        if retryDecode,!background,OMPScrollActivity.busy{
            guard await OMPScrollActivity.idle(),!Task.isCancelled,generations[id]==generation else{return(nil,nil)}
        }
        if retryDecode,item.kind == .music {
            let url=item.url
            if found==nil,let cg=await Task.detached(priority:priority,operation:{
                let cachedURL=OMPSongArt.hasManual(id) ? OMPSongArt.manualFile(id):OMPSongArt.file(id)
                return OMPLocalThumb.musicFile(url,cachedURL)
            }).value{useDecoded(cg)}
            let asset=AVURLAsset(url:url)
            if found==nil{
                let tags=(try? await asset.load(.commonMetadata)) ?? []
                for tag in tags where tag.commonKey == .commonKeyArtwork{
                    if let data=try? await tag.load(.dataValue),let cg=await Task.detached(priority:priority,operation:{OMPLocalThumb.fromData(data)}).value{useDecoded(cg);break}
                }
            }
            if length==nil{length=(try? await asset.load(.duration))?.seconds}
        }else if retryDecode{
            if found==nil,item.kind == .photos{
                let url=item.url
                if let cg=await Task.detached(priority:priority,operation:{OMPLocalThumb.fromFile(url)}).value{useDecoded(cg)}
            }
            // Use the native frame extractor first for Apple containers.
            // Unsupported containers use the bundled VLC decoder rather than
            // depending on a Homebrew installation or a Quick Look plugin.
            if item.kind == .video{
                await acquireHeavyVideoSlot()
                defer{releaseHeavyVideoSlot()}
                guard !Task.isCancelled,generations[id]==generation else{return(nil,nil)}
                let url=item.url
                let nativeContainer=["mov","mp4","m4v","3gp","3g2"].contains(url.pathExtension.lowercased())
                if nativeContainer{
                    if length==nil || length==0{length=(try? await AVURLAsset(url:url).load(.duration))?.seconds}
                    if found==nil,!Task.isCancelled{
                        let duration=length
                        if let cg=await Task.detached(priority:priority,operation:{OMPLocalThumb.videoFrame(url,duration:duration)}).value{useDecoded(cg)}
                    }
                }
                if found==nil,!Task.isCancelled,generations[id]==generation{
                    if await OMPScrollActivity.idle(),generations[id]==generation{
                        let decoded:(CGImage?,Double)=await withCheckedContinuation{continuation in
                            OMPGenerateVideoThumbnail(url){image,seconds in continuation.resume(returning:(image,seconds))}
                        }
                        if let cg=decoded.0{useDecoded(cg)}
                        if decoded.1>0 && (length==nil || length==0){length=decoded.1}
                    }
                }
                if found==nil,!Task.isCancelled,generations[id]==generation{
                    let duration=length
                    if let cg=await Task.detached(priority:priority,operation:{OMPLocalThumb.externalVideoFrame(url,duration:duration)}).value{useDecoded(cg)}
                }
                if length==nil || length==0{length=(try? await AVURLAsset(url:url).load(.duration))?.seconds}
            }
            if found==nil,!Task.isCancelled{
                let request=QLThumbnailGenerator.Request(fileAt:item.url,size:CGSize(width:320,height:180),scale:1,representationTypes:[.thumbnail,.lowQualityThumbnail])
                if let result=try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request){found=result.nsImage}
            }
        }
        guard !Task.isCancelled,generations[id]==generation else{return(nil,nil)}
        if let latest=cached(id){found=latest}
        let safeLength=(length?.isFinite == true) ? (length ?? 0):0
        if completedDurations.count>=30000{completedDurations.removeAll(keepingCapacity:true);localMisses.removeAll(keepingCapacity:true);coverStamps.removeAll(keepingCapacity:true)}
        if generations.count>=12000 && pending.isEmpty{generations.removeAll(keepingCapacity:true)}
        completedDurations[id]=safeLength
        if let found{
            // Saved cover sync and existing RAM hits already inserted the
            // same image. Do not enumerate representations and reinsert it
            // into NSCache just to complete the accompanying duration.
            let recoveredMiss=localMisses[id] != nil
            if cached(id) !== found{
                remember(found,id:id,decoded:found === decodedImage ? decodedCG:nil)
            }
            localMisses.removeValue(forKey:id)
            // A mounted cell that previously showed a placeholder can receive
            // the successful retry performed by another subscriber.
            if recoveredMiss{OMPArtworkChanges.send(id)}
        }else{localMisses[id]=ProcessInfo.processInfo.systemUptime+(item.kind == .video || item.kind == .photos ? 300:86400)}
        if retryDecode || (disk?.jpeg==nil && found != nil){
            let cg=(found != nil && found === decodedImage) ? decodedCG:found?.cgImage(forProposedRect:nil,context:nil,hints:nil)
            // Persist after committing RAM state; the cell no longer waits for
            // JPEG encoding or filesystem writes before showing its result.
            Task.detached(priority:.utility){
                let bytes:Data?
                if let cg{
                    let data=NSMutableData()
                    if let destination=CGImageDestinationCreateWithData(data as CFMutableData,UTType.jpeg.identifier as CFString,1,nil){
                        CGImageDestinationAddImage(destination,cg,[kCGImageDestinationLossyCompressionQuality:0.78] as CFDictionary)
                        bytes=CGImageDestinationFinalize(destination) ? data as Data:nil
                    }else{bytes=nil}
                }else{bytes=nil}
                if let bytes,!bytes.isEmpty{
                    OMPThumbnailRAM.compressed.set(OMPThumbnailRAM.CompressedThumb(jpeg:bytes,duration:safeLength),forKey:id,cost:bytes.count)
                }
                // A changed file must never acquire an old thumbnail record.
                let latestFacts=OMPCachedFile.read(item)
                OMPCachedFile.rememberFacts(latestFacts,for:id)
                guard latestFacts==facts else{return}
                OMPThumbnailDisk.save(id,record:.init(facts:facts,duration:safeLength,jpeg:bytes,created:Date(),decoderRevision:OMPThumbnailDisk.decoderRevision))
            }
        }
        return(found,safeLength)
    }
}

final class OMPChannelLogoCache {
    static let shared = OMPChannelLogoCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 600
        return c
    }()
    private let lock = NSLock()
    private var inFlight: [String: [(NSImage?) -> Void]] = [:]
    private var failedUntil: [String: Date] = [:]

    func image(for urlString: String) -> NSImage? {
        cache.object(forKey: urlString as NSString)
    }

    func load(_ urlString: String, completion: @escaping (NSImage?) -> Void) {
        let key = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { DispatchQueue.main.async { completion(nil) }; return }
        if let cached = cache.object(forKey: key as NSString) {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        guard let url = URL(string: key),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        lock.lock()
        if let until = failedUntil[key] {
            if until > Date() {
                lock.unlock()
                DispatchQueue.main.async { completion(nil) }
                return
            }
            failedUntil.removeValue(forKey: key)
        }
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        lock.unlock()

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.cachePolicy = .returnCacheDataElseLoad
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let image: NSImage?
            if let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let data = data,
               let cg = OMPLocalThumb.fromData(data, maxPixel: 128) {
                image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                if let image = image {
                    self?.cache.setObject(image, forKey: key as NSString)
                }
            } else {
                image = nil
            }
            guard let self = self else { return }
            self.lock.lock()
            if image != nil {
                self.failedUntil.removeValue(forKey: key)
            } else {
                if self.failedUntil.count > 1000 {
                    self.failedUntil.removeAll()
                }
                self.failedUntil[key] = Date().addingTimeInterval(600)
            }
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for cb in callbacks {
                    cb(image)
                }
            }
        }.resume()
    }
}

struct OMPChannelLogoView: View {
    let title: String
    let logoURL: String?
    let size: CGFloat
    let accent: Color

    @State private var logoImage: NSImage?

    private var badgeText: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.split(whereSeparator: { $0.isWhitespace }).first {
            let word = String(first)
            if word.range(of: "^[A-Za-z]{2,5}\\d{0,2}$", options: .regularExpression) != nil {
                return String(word.prefix(5)).uppercased()
            }
        }
        let compact = trimmed.filter { !$0.isWhitespace }
        return compact.isEmpty ? "TV" : String(compact.prefix(3)).uppercased()
    }

    var body: some View {
        ZStack {
            if let logoImage = logoImage {
                Image(nsImage: logoImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.18), style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: max(4, size * 0.18), style: .continuous)
                    .fill(accent.opacity(0.18))
                    .overlay(
                        Text(badgeText)
                            .font(.system(size: max(8, size * 0.28), weight: .bold, design: .rounded))
                            .foregroundColor(accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, 2)
                    )
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .task(id: logoURL ?? "") {
            guard let url = logoURL?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else {
                logoImage = nil
                return
            }
            if let cached = OMPChannelLogoCache.shared.image(for: url) {
                logoImage = cached
                return
            }
            logoImage = nil
            OMPChannelLogoCache.shared.load(url) { loaded in
                if (logoURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") == url {
                    logoImage = loaded
                }
            }
        }
    }
}
