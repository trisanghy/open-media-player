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


private enum OMPModuleInstallEvent:Sendable{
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
private enum OMPPhotoMetadataTool {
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
        guard (200...299).contains(response.statusCode),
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
struct OMPAdvancedPhotoMetadata:View{
    @Binding var isPresented:Bool
    let item:MediaEntry
    let onSaved:()->Void
    @Environment(\.dismiss) private var dismiss
    @OMPState private var rows:[String:String]=[:]
    @OMPState private var changes:[String:String]=[:]
    @OMPState private var search=""
    @OMPState private var tag=""
    @OMPState private var value=""
    @OMPState private var latitude=""
    @OMPState private var longitude=""
    @OMPState private var message=""
    @OMPState private var busy=false
    @OMPState private var ready=false
    @OMPState private var confirmSave=false
    @OMPState private var installing=false
    @OMPState private var installStage=""
    @OMPState private var installLog:[String]=[]
    @OMPState private var receivedBytes:Int64=0
    @OMPState private var totalBytes:Int64=0
    @OMPState private var bytesPerSecond=0.0
    @OMPState private var installFailed=false
    @OMPState private var showInstallLog=false
    private func appendInstallLog(_ line:String){
        let time=Date().formatted(date:.omitted,time:.standard)
        installLog.append(time+"  "+line)
        if installLog.count>150{installLog.removeFirst(installLog.count-150)}
    }
    private func acceptInstallEvent(_ event:OMPModuleInstallEvent){
        switch event{
        case .stage(let key):installStage=key;appendInstallLog(I18n.text(key))
        case .log(let line):appendInstallLog(line)
        case .transfer(let received,let total,let speed):receivedBytes=received;totalBytes=total;bytesPerSecond=speed
        }
    }
    private var installationProgress:some View{
        VStack(alignment:.leading,spacing:8){
            Label(I18n.text(installStage),systemImage:installFailed ? "exclamationmark.triangle":installing ? "arrow.down.circle":"checkmark.circle").font(.headline)
            if installing && installStage=="Downloading module" && totalBytes>0{
                let fraction=min(1,max(0,Double(receivedBytes)/Double(totalBytes)))
                ProgressView(value:fraction)
                Text(String(Int(fraction*100))+"% · "+ByteCountFormatter.string(fromByteCount:receivedBytes,countStyle:.file)+" / "+ByteCountFormatter.string(fromByteCount:totalBytes,countStyle:.file)).monospacedDigit().font(.caption)
            }else if installing{ProgressView().controlSize(.small)}
            if receivedBytes>0{
                HStack{
                    Text(ByteCountFormatter.string(fromByteCount:receivedBytes,countStyle:.file))
                    if installing && installStage=="Downloading module" && bytesPerSecond.isFinite && bytesPerSecond>0{
                        Text("· "+ByteCountFormatter.string(fromByteCount:Int64(min(bytesPerSecond,1_000_000_000)),countStyle:.file)+"/s")
                    }
                    Spacer()
                }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            DisclosureGroup(I18n.text("Installation log"),isExpanded:$showInstallLog){
                ScrollViewReader{proxy in
                    OMPScrollView{
                        LazyVStack(alignment:.leading,spacing:3){
                            ForEach(Array(installLog.enumerated()),id:\.offset){entry in
                                Text(entry.element).font(.system(size:11,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            }
                            Color.clear.frame(height:1).id("module-log-end")
                        }.padding(8)
                    }.frame(height:145).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
                    .onChange(of:installLog.count){_ in proxy.scrollTo("module-log-end",anchor:.bottom)}
                }
                HStack{Spacer();Button(I18n.text("Copy installation log")){
                    NSPasteboard.general.clearContents();NSPasteboard.general.setString(installLog.joined(separator:"\n"),forType:.string)
                }}
            }
        }
    }
    @MainActor private func installAndOpen() async{
        guard !busy else{return}
        busy=true;installing=true;installFailed=false;message="";installLog=[]
        receivedBytes=0;totalBytes=0;bytesPerSecond=0;showInstallLog=true
        installStage="Preparing module installation"
        let (events,continuation)=AsyncStream<OMPModuleInstallEvent>.makeStream()
        let worker=Task.detached(priority:.utility){
            defer{continuation.finish()}
            try await OMPPhotoMetadataTool.installModule{event in continuation.yield(event)}
        }
        for await event in events{acceptInstallEvent(event)}
        do{
            try await worker.value
            installing=false
            await refresh()
        }catch{
            installing=false;busy=false;installFailed=true;message=error.localizedDescription
            installStage="Module installation failed"
            appendInstallLog(I18n.text(installStage)+": "+error.localizedDescription)
        }
    }
    private var keys:[String]{Set(rows.keys).union(changes.keys).filter{search.isEmpty || $0.localizedCaseInsensitiveContains(search) || (changes[$0] ?? rows[$0] ?? "").localizedCaseInsensitiveContains(search)}.sorted()}
    private func refresh() async{
        busy=true;let url=item.url
        let result=await Task.detached(priority:.userInitiated){OMPPhotoMetadataTool.read(url)}.value
        rows=result.0;changes=[:];ready=OMPPhotoMetadataTool.executable() != nil && (result.1.isEmpty || !rows.isEmpty)
        let lat=Double(rows["GPS:GPSLatitude"] ?? "")
        let lon=Double(rows["GPS:GPSLongitude"] ?? "")
        latitude=lat.map{String(rows["GPS:GPSLatitudeRef"]=="S" ? -abs($0):$0)} ?? ""
        longitude=lon.map{String(rows["GPS:GPSLongitudeRef"]=="W" ? -abs($0):$0)} ?? ""
        message=result.1;busy=false
    }
    private func stage(_ remove:Bool=false){
        let key=tag.trimmingCharacters(in:.whitespacesAndNewlines)
        guard OMPPhotoMetadataTool.validTag(key),remove || !value.isEmpty else{message=I18n.text("Invalid metadata tag.");return}
        if key.hasPrefix("GPS:"){changes.removeValue(forKey:"GPS:all")}
        let newValue=remove ? "":value
        if rows[key]==newValue || (rows[key]==nil && newValue.isEmpty){changes.removeValue(forKey:key)}else{changes[key]=newValue}
        message=""
    }
    private func stageLocation(){
        guard let lat=Double(latitude.trimmingCharacters(in:.whitespacesAndNewlines)),
              let lon=Double(longitude.trimmingCharacters(in:.whitespacesAndNewlines)),
              lat.isFinite,lon.isFinite,abs(lat)<=90,abs(lon)<=180 else{message=I18n.text("Enter valid decimal GPS coordinates.");return}
        changes.removeValue(forKey:"GPS:all")
        changes["GPS:GPSLatitude"]=String(abs(lat));changes["GPS:GPSLatitudeRef"]=lat<0 ? "S":"N"
        changes["GPS:GPSLongitude"]=String(abs(lon));changes["GPS:GPSLongitudeRef"]=lon<0 ? "W":"E"
        message=""
    }
    private func clearLocation(){
        for key in Array(changes.keys) where key.hasPrefix("GPS:"){changes.removeValue(forKey:key)}
        changes["GPS:all"]="";latitude="";longitude="";message=""
    }
    private func save() async{
        busy=true;let url=item.url,edits=changes
        let result=await Task.detached(priority:.userInitiated){OMPPhotoMetadataTool.write(edits,url:url)}.value
        if result.code==0{
            onSaved()
            await refresh()
            message=result.message
        }else{message=result.message;busy=false}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Text(I18n.text("Advanced photo metadata")).font(.title2.bold());Spacer();Button(I18n.text("Done")){isPresented=false}.disabled(busy)}
            Text(item.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            if OMPPhotoMetadataTool.executable()==nil{
                VStack(alignment:.leading,spacing:12){
                    Label(I18n.text("Advanced photo editing module"),systemImage:"shippingbox").font(.headline)
                    Text(I18n.text("Download once to edit photo metadata and GPS. Your photos stay on this device. No additional setup is needed."))
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Text(I18n.text("Download size: about {0} MB","8")).font(.callout.bold())
                    if installing || installFailed{installationProgress}
                    if !installing{
                        HStack{
                            Button(I18n.text("Not now")){isPresented=false}
                            Spacer()
                            Button(I18n.text("Download and install")){Task{await installAndOpen()}}.buttonStyle(OMPSidebarActionStyle(prominent:true))
                        }
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            }else{
            if !installLog.isEmpty{installationProgress}
            Group{
                Text(I18n.text("Capture location (GPS)")).font(.headline)
                HStack{
                    TextField(I18n.text("Latitude"),text:$latitude).textFieldStyle(OMPSoftTextFieldStyle())
                    TextField(I18n.text("Longitude"),text:$longitude).textFieldStyle(OMPSoftTextFieldStyle())
                    Button(I18n.text("Set GPS")){stageLocation()}
                    Button(I18n.text("Remove EXIF GPS")){clearLocation()}
                }
                Text(I18n.text("Decimal degrees; negative latitude is south, negative longitude is west.")).font(.caption).foregroundStyle(.secondary)
                Divider()
                TextField(I18n.text("Search metadata tags"),text:$search).textFieldStyle(OMPSoftTextFieldStyle())
                OMPScrollView{
                    LazyVStack(alignment:.leading,spacing:1){
                        ForEach(keys,id:\.self){key in
                            Button{tag=key;value=changes[key] ?? rows[key] ?? ""}label:{
                                HStack(alignment:.top,spacing:10){
                                    Text(key).font(.system(.caption,design:.monospaced)).frame(width:215,alignment:.leading)
                                    Text(changes[key] == "" ? "—":(changes[key] ?? rows[key] ?? "")).font(.caption).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                                    if changes[key] != nil{Image(systemName:"pencil").foregroundStyle(.orange)}
                                }.padding(5).contentShape(Rectangle())
                            }.buttonStyle(.plain).background(tag==key ? Color.secondary.opacity(0.2):Color.clear)
                        }
                    }
                }.frame(minHeight:210,maxHeight:330).border(Color.secondary.opacity(0.25))
                HStack{TextField("IFD0:Make",text:$tag);TextField(I18n.text("Metadata value"),text:$value)}.textFieldStyle(OMPSoftTextFieldStyle())
                HStack{Button(I18n.text("Stage tag change")){stage()};Button(I18n.text("Remove tag")){stage(true)};Spacer();Text(I18n.text("Pending changes: {0}",String(changes.count))).font(.caption)}
                Text(I18n.text("Writable tags only; binary and protected tags may be read-only. Separate list values with |.")).font(.caption).foregroundStyle(.secondary)
                Text(I18n.text("Writes metadata to the original file without recompressing image pixels. ExifTool keeps an _original backup.")).font(.caption).foregroundStyle(.secondary)
                HStack{Button(I18n.text("Reload metadata")){Task{await refresh()}}.buttonStyle(OMPSidebarActionStyle());Spacer();Button(I18n.text("Save metadata")){confirmSave=true}.buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(changes.isEmpty)}
            }.disabled(busy || !ready)
            if busy && !installing{ProgressView().controlSize(.small)}
            }
            if !message.isEmpty{OMPScrollView{Text(message).font(.caption).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(maxHeight:85)}
        }.padding(22).frame(width:720)
        .task{if OMPPhotoMetadataTool.executable() != nil{await refresh()}}
        .interactiveDismissDisabled(busy)
        .ompDismissibleSheet($isPresented,blocked:busy || installing || confirmSave)
        .confirmationDialog(I18n.text("Write changes to the original photo?"),isPresented:$confirmSave){
            Button(I18n.text("Save metadata")){Task{await save()}}
            Button(I18n.text("Cancel"),role:.cancel){}
        }
    }
}


@MainActor enum OMPCoverLookup {
    static let cache:NSCache<NSString,NSImage>={
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        let c=NSCache<NSString,NSImage>()
        c.countLimit=low ? 64:128
        c.totalCostLimit=(low ? 16:32)*1024*1024
        return c
    }()
    static var misses:[String:Date]=[:]
    static var nextRequest=Date.distantPast
    static var pending=0
    static func imageCost(_ image:NSImage)->Int{
        let repPixels=image.representations.map{max(0,$0.pixelsWide)*max(0,$0.pixelsHigh)}.max() ?? 0
        if repPixels>0{return repPixels*4}
        if let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil){return max(1,cg.width*cg.height*4)}
        let w=max(1,Int(image.size.width*2)),h=max(1,Int(image.size.height*2))
        return max(1024,w*h*4)
    }
    static func purgeCaches(){cache.removeAllObjects();misses.removeAll()}
    private static func storeLookup(title:String,artist:String,filename:String,duration:Double) async -> NSImage? {
        let a=EnrichmentTools.artistKey(artist)
        let titles=Set(EnrichmentTools.songTitles(title,filename,artist).map{EnrichmentTools.songKey($0)})
        guard !titles.isEmpty,!a.isEmpty else{return nil}
        let terms=Array(EnrichmentTools.artistQueries(artist).prefix(3)).map{title+" "+$0}+[EnrichmentTools.songKey(title)+" "+a]
        for (term,country) in terms.prefix(4).flatMap({term in ["VN","US"].map{(term,$0)}}) {
            guard !Task.isCancelled,let u=EnrichmentTools.url("https://itunes.apple.com/search",[("term",term),("country",country),("entity","song"),("limit","20")]),
                  let data=try? await EnrichmentTools.json(u,timeout:8),let rows=data["results"] as? [[String:Any]] else{continue}
            // Rank each eligible recording once, not twice per comparison
            // and again when consuming the sorted list. Only Sendable string
            // values and indices cross the actor boundary.
            let candidates=rows.enumerated().compactMap{index,row -> (index:Int,title:String,performer:String)? in
                guard let name=row["trackName"] as? String,let performer=row["artistName"] as? String else{return nil}
                return (index,name,performer)
            }
            let ranking=Task.detached(priority:.utility){()->[Int] in
                var scored:[(index:Int,score:Double)]=[]
                scored.reserveCapacity(candidates.count)
                for candidate in candidates{
                    if Task.isCancelled{return []}
                    if let score=EnrichmentTools.artworkScore(titles:titles,artist:artist,title:candidate.title,performer:candidate.performer){
                        scored.append((candidate.index,score))
                    }
                }
                // Preserve the original stable order for equal scores.
                return scored.sorted{$0.score == $1.score ? $0.index < $1.index:$0.score > $1.score}.map{$0.index}
            }
            let ranked=await withTaskCancellationHandler(operation:{await ranking.value},onCancel:{ranking.cancel()})
            guard !Task.isCancelled else{return nil}
            for index in ranked {
                let row=rows[index]
                guard let art=row["artworkUrl100"] as? String,let url=URL(string:art),url.scheme=="https",
                      let host=url.host,host.hasSuffix(".mzstatic.com") else{continue}
                let large=URL(string:art.replacingOccurrences(of:"100x100bb",with:"300x300bb")) ?? url
                for candidate in [large,url] {
                    if let bytes=try? await EnrichmentTools.request(candidate,limit:2*1024*1024,timeout:8),let image=NSImage(data:bytes),image.isValid,!Task.isCancelled{return image}
                }
            }
        }
        // Album search catches single releases not exposed by the song search.
        for country in ["VN","US"] {
            guard !Task.isCancelled,let u=EnrichmentTools.url("https://itunes.apple.com/search",[("term",title+" "+artist),("country",country),("entity","album"),("limit","15")]),
                  let data=try? await EnrichmentTools.json(u,timeout:8),let rows=data["results"] as? [[String:Any]] else{continue}
            for row in rows {
                guard let name=row["collectionName"] as? String,let performer=row["artistName"] as? String,
                      let raw=row["artworkUrl100"] as? String,let url=URL(string:raw),url.scheme=="https",url.host?.hasSuffix(".mzstatic.com")==true else{continue}
                let albumTitle=name.replacingOccurrences(of:#"(?i)\s*[-–]\s*(single|ep)$"#,with:"",options:.regularExpression)
                guard EnrichmentTools.artworkMatches(titles:titles,artist:artist,title:albumTitle,performer:performer) else{continue}
                if let data=try? await EnrichmentTools.request(url,limit:2*1024*1024,timeout:8),let image=NSImage(data:data),image.isValid,!Task.isCancelled{return image}
            }
        }
        return nil
    }
    private static func deezerTrack(title:String,artist:String,filename:String,duration:Double) async -> NSImage? {
        let a=EnrichmentTools.artistKey(artist)
        let titles=Set(EnrichmentTools.songTitles(title,filename,artist).map{EnrichmentTools.songKey($0)})
        guard !a.isEmpty,!titles.isEmpty else{return nil}
        for term in Array(EnrichmentTools.artistQueries(artist).prefix(3)).map({title+" "+$0})+[EnrichmentTools.songKey(title)+" "+a] {
            guard !Task.isCancelled,let u=EnrichmentTools.url("https://api.deezer.com/search",[("q",term),("limit","15")]),
                  let data=try? await EnrichmentTools.json(u,timeout:8),let rows=data["data"] as? [[String:Any]] else{continue}
            for row in rows {
                guard let name=row["title"] as? String,
                      let ar=row["artist"] as? [String:Any],let performer=ar["name"] as? String,EnrichmentTools.artworkMatches(titles:titles,artist:artist,title:name,performer:performer),
                      let album=row["album"] as? [String:Any] else{continue}
                if let image=await deezerImage(album["cover_medium"] as? String){return image}
            }
        }
        return nil
    }
    private static func deezerImage(_ raw:String?) async -> NSImage? {
        guard let raw,let u=URL(string:raw),u.scheme=="https",let host=u.host,
              host=="api.deezer.com" || host.hasSuffix(".dzcdn.net") else{return nil}
        guard let data=try? await EnrichmentTools.request(u,limit:2*1024*1024,timeout:8),!Task.isCancelled else{return nil}
        return NSImage(data:data)
    }
    static func artistFallback(_ artist:String) async -> NSImage? {
        let a=EnrichmentTools.artistKey(artist)
        guard !a.isEmpty,!Task.isCancelled else{return nil}
        let key="artist|"+a
        if let image=cache.object(forKey:key as NSString){return image}
        // A disk hit is already persisted; re-encoding it wastes time and
        // introduces another lossy JPEG generation.
        if let image=OMPSongArt.load(key){cache.setObject(image,forKey:key as NSString,cost:imageCost(image));return image}
        for term in EnrichmentTools.artistQueries(artist).prefix(4) {
            guard let u=EnrichmentTools.url("https://api.deezer.com/search/artist",[("q",term),("limit","15")]),
                  let data=try? await EnrichmentTools.json(u,timeout:8),let rows=data["data"] as? [[String:Any]],!Task.isCancelled else{continue}
            let exact=rows.filter{EnrichmentTools.artistKey($0["name"] as? String ?? "")==a}
            guard exact.count==1,let image=await deezerImage(exact[0]["picture_medium"] as? String) else{continue}
            cache.setObject(image,forKey:key as NSString,cost:imageCost(image));OMPSongArt.save(image,key);return image
        }
        // Wikimedia portrait only for an exact artist title and musician description.
        for lang in ["vi","en"] {
            guard let u=EnrichmentTools.url("https://"+lang+".wikipedia.org/w/api.php",[("action","query"),("format","json"),("prop","pageimages|pageterms"),("piprop","thumbnail"),("pithumbsize","320"),("wbptterms","description"),("titles",EnrichmentTools.preferredArtist(artist))]),
                  let data=try? await EnrichmentTools.json(u,timeout:8),let query=data["query"] as? [String:Any],let pages=query["pages"] as? [String:Any],!Task.isCancelled else{continue}
            for value in pages.values {
                guard let page=value as? [String:Any],EnrichmentTools.artistKey(page["title"] as? String ?? "")==a,
                      let terms=page["terms"] as? [String:Any],let descriptions=terms["description"] as? [String],
                      descriptions.contains(where:{d in let k=EnrichmentTools.songKey(d);return ["ca si","nhac si","singer","musician","rapper","vocalist","songwriter"].contains(where:{k.contains($0)})}),
                      let thumb=page["thumbnail"] as? [String:Any],let raw=thumb["source"] as? String,let url=URL(string:raw),url.host=="upload.wikimedia.org",
                      let bytes=try? await EnrichmentTools.request(url,limit:2*1024*1024,timeout:8),let image=NSImage(data:bytes),!Task.isCancelled else{continue}
                cache.setObject(image,forKey:key as NSString);OMPSongArt.save(image,key);return image
            }
        }
        return nil
    }
    // Missing artist tags are common in downloaded/local files. Accept only a
    // catalog recording whose full title + performer exactly matches the local
    // combined name, never an arbitrary same-title result.
    static func resolveFilenameIdentity(title:String,filename:String,duration:Double) async -> [String]?{
        guard !OMPLaunchFlags.ci,!Task.isCancelled else{return nil}
        let terms=Array(Set([EnrichmentTools.songTitle(title),EnrichmentTools.songTitle(filename)].filter{!$0.isEmpty})).sorted()
        let names=Set(terms.map{EnrichmentTools.songKey($0)})
        guard !names.isEmpty else{return nil}
        for term in terms{
            for country in ["VN","US"]{
                guard !Task.isCancelled,let url=EnrichmentTools.url("https://itunes.apple.com/search",[("term",term),("country",country),("entity","song"),("limit","25")]),
                      let data=try? await EnrichmentTools.json(url,timeout:8),let rows=data["results"] as? [[String:Any]] else{continue}
                var matches:[String:[String]]=[:]
                for row in rows{
                    guard let name=row["trackName"] as? String,let artist=row["artistName"] as? String else{continue}
                    let t=EnrichmentTools.songKey(EnrichmentTools.songTitle(name)),a=EnrichmentTools.artistKey(artist)
                    guard !t.isEmpty,!a.isEmpty,names.contains(t+" "+a) || names.contains(a+" "+t) else{continue}
                    let seconds=((row["trackTimeMillis"] as? NSNumber)?.doubleValue ?? 0)/1000
                    guard !duration.isFinite || duration<=0 || seconds<=0 || abs(duration-seconds)<=25 else{continue}
                    matches[t+"|"+a]=[name,artist]
                }
                if matches.count==1{return matches.values.first}
            }
        }
        return nil
    }
    static func find(title:String,artist:String,filename:String,duration:Double=0,force:Bool=false) async -> NSImage?{
        let clean=EnrichmentTools.songTitle(title.isEmpty ? filename:title)
        let artistKey=EnrichmentTools.artistKey(artist)
        let titleKey=EnrichmentTools.songKey(clean)
        // Unknown performer must not match unrelated recordings by title alone.
        guard !titleKey.isEmpty,!artistKey.isEmpty,!OMPLaunchFlags.ci else{return nil}
        let key="strict-v2|"+titleKey+"|"+artistKey
        if let image=cache.object(forKey:key as NSString){return image}
        if !force,let miss=misses[key],Date().timeIntervalSince(miss)<1800{return nil}
        guard pending<10 else{return nil}
        pending+=1;defer{pending-=1}
        let start=max(Date(),nextRequest);nextRequest=start.addingTimeInterval(1.1)
        let wait=max(0,start.timeIntervalSinceNow)
        if wait>0{try? await Task.sleep(nanoseconds:UInt64(wait*1_000_000_000))}
        guard !Task.isCancelled else{return nil}
        if let image=cache.object(forKey:key as NSString){return image}
        if let image=await storeLookup(title:clean,artist:artist,filename:filename,duration:duration),!Task.isCancelled{
            cache.countLimit=300;cache.setObject(image,forKey:key as NSString);return image
        }
        if let image=await deezerTrack(title:clean,artist:artist,filename:filename,duration:duration),!Task.isCancelled{
            cache.countLimit=300;cache.setObject(image,forKey:key as NSString);return image
        }
        let quoted=clean.replacingOccurrences(of:"\"",with:"")
        var q="recording:\""+quoted+"\""
        if !artistKey.isEmpty{q+=" AND artist:\""+EnrichmentTools.preferredArtist(artist).replacingOccurrences(of:"\"",with:"")+"\""}
        guard let url=EnrichmentTools.url("https://musicbrainz.org/ws/2/recording",[("query",q),("fmt","json"),("limit","10")]),
              let data=try? await EnrichmentTools.json(url,timeout:8),let rows=data["recordings"] as? [[String:Any]],!Task.isCancelled else{return nil}
        let candidates=Set(EnrichmentTools.songTitles(title,filename,artist).map{EnrichmentTools.songKey($0)})
        func artists(_ row:[String:Any])->[String]{
            (row["artist-credit"] as? [[String:Any]] ?? []).compactMap{($0["artist"] as? [String:Any])?["name"] as? String ?? $0["name"] as? String}.map{EnrichmentTools.artistKey($0)}
        }
        let matches=rows.filter{row in
            guard (row["score"] as? Int ?? 0)>=75,let name=row["title"] as? String else{return false}
            return artists(row).contains{EnrichmentTools.artworkMatches(titles:candidates,artist:artist,title:name,performer:$0)}
        }
        if artistKey.isEmpty,Set(matches.flatMap{artists($0)}).count != 1{return nil}
        var ids=Set<String>()
        for row in matches{
            for release in (row["releases"] as? [[String:Any]] ?? []){
                guard !Task.isCancelled,ids.count<3,let id=release["id"] as? String,UUID(uuidString:id) != nil,ids.insert(id).inserted,let url=URL(string:"https://coverartarchive.org/release/"+id+"/front-250") else{continue}
                if let bytes=try? await EnrichmentTools.request(url,limit:2*1024*1024,timeout:8),let image=NSImage(data:bytes),!Task.isCancelled{
                    cache.countLimit=300;cache.setObject(image,forKey:key as NSString);return image
                }
            }
        }
        if !Task.isCancelled{if misses.count>1000{misses.removeAll()};misses[key]=Date()}
        return nil
    }
}

struct OMPManualCover:Identifiable{
    let id:String
    let title:String
    let artist:String
    let thumbURL:URL
    let fullURL:URL
    static func search(_ query:String)async throws->[Self]{
        var results:[Self]=[]
        var seen=Set<String>()
        for country in ["vn","us"]{
            guard !Task.isCancelled else{return []}
            guard let url=EnrichmentTools.url("https://itunes.apple.com/search",[("term",query),("entity","song"),("country",country),("limit","30")]) else{continue}
            let response=try await EnrichmentTools.json(url)
            for row in response["results"] as? [[String:Any]] ?? []{
                guard let raw=row["artworkUrl100"] as? String,let thumb=URL(string:raw),thumb.scheme=="https",seen.insert(raw).inserted else{continue}
                let full=URL(string:raw.replacingOccurrences(of:"100x100",with:"600x600")) ?? thumb
                results.append(Self(id:raw,title:row["trackName"] as? String ?? row["collectionName"] as? String ?? "",artist:row["artistName"] as? String ?? "",thumbURL:thumb,fullURL:full))
            }
            if results.count>=24{break}
        }
        return Array(results.prefix(36))
    }
}
