import Foundation

enum MediaKind: String, CaseIterable, Codable {
    case video, music, photos, playlists, streams
    var label: String {
        switch self { case .video: return "Videos"; case .music: return "Music"; case .photos: return "Photos"; case .playlists: return "Playlists"; case .streams: return "IPTV / Streams" }
    }
    var icon: String {
        switch self { case .video: return "film"; case .music: return "music.note"; case .photos: return "photo"; case .playlists: return "list.bullet.rectangle"; case .streams: return "tv" }
    }
    static func classify(_ url: URL) -> MediaKind? {
        if !url.isFileURL { return .streams }
        return classifyExtension(url.pathExtension.lowercased(),useRust:LibraryTools.rustExtensionEnabled)
    }
    static func classifyExtension(_ ext:String,useRust:Bool)->MediaKind? {
        #if OMP_RUST_SEARCH
        if useRust{
            var s=ext
            switch s.withUTF8({omp_rust_media_extension($0.baseAddress,$0.count)}){
            case 0:return .video
            case 1:return .music
            case 2:return .photos
            case 3:return .playlists
            case -1:return nil
            default:break
            }
        }
        #endif
        switch ext {
        case "mp4","mkv","mov","avi","webm","m4v","ts","mpeg","mpg","wmv","flv","vob","m2ts","3gp","ogv","iso": return .video
        case "mp3","flac","wav","aac","m4a","ogg","opus","aiff","aif","wma","alac","ape","mka","mid","wv","tta","tak","aifc","caf","w64","dsf","dff","thd","oga": return .music
        case "jpg","jpeg","png","heic","heif","gif","tiff","tif","bmp","webp": return .photos
        case "m3u","m3u8": return .playlists
        default: return nil
        }
    }
}
// Normalize Finder/Launch Services requests before starting a playback session.
// Keep the selection order and reject directories and unrelated documents.
enum OMPExternalOpen{
    static func files(_ urls:[URL])->[URL]{
        var seen=Set<String>()
        return urls.compactMap{url in
            guard url.isFileURL else{return nil}
            let file=url.standardizedFileURL
            var directory:ObjCBool=false
            guard MediaKind.classify(file) != nil,
                  FileManager.default.fileExists(atPath:file.path,isDirectory:&directory),
                  !directory.boolValue,seen.insert(file.path).inserted else{return nil}
            return file
        }
    }
    // Read only immediate sibling media. No recursive library scan, metadata decode,
    // or implicit playlist import; the original selection stays the playback target.
    static func siblings(_ selected:[URL])->[URL]{
        guard !Task.isCancelled else{return []}
        let originals=files(selected).filter{[MediaKind.photos,.music,.video].contains(MediaKind.classify($0) ?? .playlists)}
        var folders=Set<String>(),rows=originals
        let fm=FileManager.default
        for file in originals{
            guard !Task.isCancelled else{return []}
            let parent=file.deletingLastPathComponent()
            guard folders.insert(parent.path).inserted else{continue}
            let children=(try? fm.contentsOfDirectory(at:parent,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles])) ?? []
            for child in children{
                guard !Task.isCancelled else{return []}
                guard [MediaKind.photos,.music,.video].contains(MediaKind.classify(child) ?? .playlists),
                      (try? child.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true else{continue}
                rows.append(child)
            }
        }
        guard !Task.isCancelled else{return []}
        let existing=files(rows)
        guard !Task.isCancelled else{return []}
        return existing.sorted{
            let order=$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path<$1.path : order == .orderedAscending
        }
    }
}
struct MediaEntry: Identifiable, Equatable, Codable {
    let id: String
    let url: URL
    var title: String? = nil
    var group: String? = nil; var logo: String? = nil
    var kindOverride: MediaKind? = nil
    private let classifiedKind: MediaKind
    private let fallbackName: String
    var kind: MediaKind { kindOverride ?? classifiedKind }
    var name: String { title.flatMap{$0.isEmpty ? nil : $0} ?? fallbackName }
    init(url:URL,title:String?=nil,group:String?=nil,kindOverride:MediaKind?=nil,logo:String?=nil){
        self.url=url;self.title=title;self.group=group;self.kindOverride=kindOverride;self.logo=logo
        id=url.absoluteString
        classifiedKind=MediaKind.classify(url) ?? .video
        let filename=url.lastPathComponent
        fallbackName=filename.isEmpty ? (url.host ?? "Media") : filename
    }
    // Keep the existing on-disk schema; derived values are rebuilt on decode.
    private enum CodingKeys:String,CodingKey{case url,title,group,kindOverride,logo}
    init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self)
        self.init(url:try c.decode(URL.self,forKey:.url),title:try c.decodeIfPresent(String.self,forKey:.title),group:try c.decodeIfPresent(String.self,forKey:.group),kindOverride:try c.decodeIfPresent(MediaKind.self,forKey:.kindOverride),logo:try c.decodeIfPresent(String.self,forKey:.logo))
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.url==rhs.url && lhs.title==rhs.title && lhs.group==rhs.group && lhs.kindOverride==rhs.kindOverride && lhs.logo==rhs.logo
    }
}
struct OMPSavedPlaylist: Codable, Identifiable, Equatable {
    var id=UUID()
    var name:String
    var entries:[MediaEntry]=[]
}
enum OMPPlaylistTools {
    // Searching selects a starting item, not a one-result playback queue.
    static func searchPlayback(_ entries:[MediaEntry],starting item:MediaEntry)->[MediaEntry]{
        let rows=unique(entries.filter{$0.kind==item.kind})
        guard let index=rows.firstIndex(where:{$0.id==item.id}) else{return [item]+rows}
        return Array(rows[index...])+Array(rows[..<index])
    }
    static func collectionFiles(_ entries:[MediaEntry],selectedIDs:[String],existingIDs:Set<String>=[])->[MediaEntry]{
        let candidates=unique(entries.filter{[MediaKind.music,.video,.photos].contains($0.kind) && $0.url.isFileURL && !existingIDs.contains($0.id)})
        let byID=Dictionary(uniqueKeysWithValues:candidates.map{($0.id,$0)})
        var seen=Set<String>()
        return selectedIDs.compactMap{seen.insert($0).inserted ? byID[$0]:nil}
    }
    static func unique(_ entries:[MediaEntry])->[MediaEntry]{
        uniqueCandidate(entries,useRust:LibraryTools.rustDedupEnabled)
    }
    static func uniqueCandidate(_ entries:[MediaEntry],useRust:Bool)->[MediaEntry]{
        if useRust,let first=LibraryTools.firstIndices(entries.map(\.id)){
            return entries.enumerated().compactMap{first[$0.offset]==$0.offset ? $0.element:nil}
        }
        var seen=Set<String>()
        return entries.filter{seen.insert($0.id).inserted}
    }
    static func export(_ entries:[MediaEntry])->String{
        func clean(_ value:String)->String{value.components(separatedBy:.newlines).joined(separator:" ").replacingOccurrences(of:"\"",with:"'")}
        var lines=["#EXTM3U"]
        for item in entries {
            let group=item.group.map{" group-title=\""+clean($0)+"\""} ?? ""
            let logo=(item.logo.flatMap{$0.isEmpty ? nil : $0}).map{" tvg-logo=\""+$0.replacingOccurrences(of:"\"",with:"")+"\""} ?? ""; lines.append("#EXTINF:-1"+group+logo+","+clean(item.name))
            lines.append(item.url.absoluteString)
        }
        return lines.joined(separator:"\n")+"\n"
    }
}
struct OMPStreamSource: Codable, Identifiable {
    let url:URL
    var entries:[MediaEntry]
    var customName:String?=nil
    var remoteManifest:Bool?=nil
    var id:String{url.absoluteString}
    var name:String{customName ?? (url.isFileURL ? url.lastPathComponent : (url.host ?? "IPTV / HLS")+(url.lastPathComponent.isEmpty ? "":" / "+url.lastPathComponent))}
}
struct OMPSourceVisibility {
    let known:Set<String>
    let enabled:Set<String>
    static func entries(_ source:OMPStreamSource,groups:[String:Set<String>],channels:[String:Set<String>])->[MediaEntry]{
        let g=groups[source.id] ?? [],c=channels[source.id] ?? []
        return source.entries.filter{!g.contains(OMPChannelFolders.key($0)) && !c.contains($0.id)}
    }
    init(sources:[OMPStreamSource],disabled:Set<String>,groups:[String:Set<String>]=[:],channels:[String:Set<String>]=[:]){
        known=Set(sources.flatMap{$0.entries.map(\.id)})
        enabled=Set(sources.filter{!disabled.contains($0.id)}.flatMap{Self.entries($0,groups:groups,channels:channels).map(\.id)})
    }
    func allows(_ item:MediaEntry)->Bool{!known.contains(item.id) || enabled.contains(item.id)}
}
struct OMPChannelFolder: Identifiable {
    let id: String
    let entries: [MediaEntry]
}
enum OMPChannelFolders {
    static func containsFile(_ url:URL,in folder:String)->Bool{
        guard url.isFileURL else{return false}
        if folder.isEmpty{return true}
        let root=URL(fileURLWithPath:folder,isDirectory:true).standardizedFileURL.path
        let path=url.standardizedFileURL.path
        return path.hasPrefix(root.hasSuffix("/") ? root:root+"/")
    }
    static func localSourceRoots(_ folders:[String],files:[URL])->[String]{
        var roots=folders.map{URL(fileURLWithPath:$0,isDirectory:true).standardizedFileURL.path}
        for file in files where file.isFileURL{
            if !roots.contains(where:{containsFile(file,in:$0)}){roots.append(file.deletingLastPathComponent().standardizedFileURL.path)}
        }
        return Array(Set(roots)).sorted{$0.localizedStandardCompare($1) == .orderedAscending}
    }
    static let ungrouped = "\u{0}"
    static func key(_ item: MediaEntry) -> String {
        let name=(item.group ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        return name.isEmpty ? ungrouped:name
    }
    static func group(_ rows:[MediaEntry],order:[String]=[],alphabetical:Bool=false)->[OMPChannelFolder]{
        groupCandidate(rows,order:order,alphabetical:alphabetical,useRust:LibraryTools.rustGroupEnabled)
    }
    static func groupCandidate(_ rows:[MediaEntry],order:[String]=[],alphabetical:Bool=false,useRust:Bool)->[OMPChannelFolder]{
        var keys:[String]=[]
        var buckets:[String:[MediaEntry]]=[:]
        let names=useRust ? rows.map(Self.key):[]
        if useRust,let first=LibraryTools.firstIndices(names){
            for (i,item) in rows.enumerated(){
                let key=names[first[i]]
                if first[i]==i{keys.append(key)}
                buckets[key,default:[]].append(item)
            }
        }else{
            for item in rows{
                let key=key(item)
                if buckets[key]==nil{keys.append(key)}
                buckets[key,default:[]].append(item)
            }
        }
        if alphabetical{
            keys.sort{a,b in
                if a==ungrouped{return false}
                if b==ungrouped{return true}
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        }else{
            var seen=Set<String>()
            keys=(order.filter{buckets[$0] != nil}+keys).filter{seen.insert($0).inserted}
        }
        return keys.map{OMPChannelFolder(id:$0,entries:buckets[$0] ?? [])}
    }
    static func moved(_ order:[String],from:String,to:String)->[String]{
        guard from != to,let a=order.firstIndex(of:from),let b=order.firstIndex(of:to) else{return order}
        var result=order;result.remove(at:a);result.insert(from,at:b);return result
    }
}
enum OMPRepeatMode:Int,CaseIterable {
    case off=0,all,one,stopAfterCurrent
    var next:Self{Self(rawValue:(rawValue+1)%Self.allCases.count) ?? .off}
    var label:String{switch self{case .off:return "Repeat off";case .all:return "Repeat all";case .one:return "Repeat one";case .stopAfterCurrent:return "Stop after current"}}
    var symbol:String{switch self{case .one:return "repeat.1";case .stopAfterCurrent:return "stop.circle";default:return "repeat"}}
}
// Display-only transform. Coordinates are in view points, positive Y down.
// One navigation action per physical swipe. Momentum cannot trigger a second item.
struct OMPHorizontalSwipe{
    private(set) var x=0.0
    private(set) var y=0.0
    private(set) var fired=false
    private(set) var axis=0
    mutating func reset(){x=0;y=0;fired=false;axis=0}
    mutating func move(dx:Double,dy:Double)->Int{
        guard !fired,dx.isFinite,dy.isFinite else{return 0}
        x+=dx;y+=dy
        if axis==0{
            if abs(x)>=7 && abs(x)>abs(y)*1.4{axis=1}
            else if abs(y)>=7 && abs(y)>abs(x)*1.4{axis=2}
        }
        guard axis==1,abs(x)>=42,abs(x)>abs(y)*1.4 else{return 0}
        fired=true
        return x<0 ? 1:-1
    }
    var consumesHorizontal:Bool{axis==1 || fired}
    mutating func drag(dx:Double,dy:Double){
        guard dx.isFinite,dy.isFinite else{return}
        x+=dx;y+=dy
        if axis==0{
            if abs(x)>=7 && abs(x)>abs(y)*1.4{axis=1}
            else if abs(y)>=7 && abs(y)>abs(x)*1.4{axis=2}
        }
    }
    func progress(width:Double,hasNeighbor:Bool)->Double{
        guard axis==1,width.isFinite,width>0 else{return 0}
        let fraction=max(-1,min(1,x/width))
        return hasNeighbor ? fraction:fraction*0.16
    }
    func releaseDirection(width:Double,distanceScale:Double=1)->Int{
        guard axis==1,width.isFinite,width>0,distanceScale.isFinite,distanceScale>0,abs(x)>=max(40,min(90,width*0.17))*distanceScale else{return 0}
        return x<0 ? 1:-1
    }
}
// Magnetic quarter-turns. Keep raw gesture motion separate from the displayed
// angle so many small trackpad events can release a snap without oscillation.
struct OMPQuarterTurnSnap{
    static let capture=5.0
    static let release=9.0
    private var raw:Double?
    private var shown:Double?
    private var held:Double?
    private var escaped:Double?
    mutating func reset(){raw=nil;shown=nil;held=nil;escaped=nil}
    private static func wrapped(_ angle:Double)->Double{
        var value=angle.truncatingRemainder(dividingBy:360)
        if value>180{value-=360};if value < -180{value+=360}
        return value
    }
    mutating func step(current:Double,delta:Double)->(delta:Double,snapped:Bool){
        guard current.isFinite,delta.isFinite else{return (0,false)}
        if let shown,abs(Self.wrapped(current-shown))>0.0001{reset()}
        if raw==nil{
            raw=current;shown=current
            let nearest=(current/90).rounded()*90
            if abs(current-nearest)<0.0001{held=nearest}
        }
        let previous=raw ?? current
        var candidate=previous+delta
        var output=candidate
        var snapped=false
        if let lock=held{
            let distance=candidate-lock
            if abs(distance)<=Self.release{output=lock}
            else{
                // Spend the held motion on overcoming the magnet, not on
                // jumping the image by the entire release angle at once.
                candidate=lock+distance-(distance>0 ? Self.release:-Self.release)
                output=candidate;held=nil;escaped=lock
            }
        }else{
            if let lock=escaped,abs(candidate-lock)>Self.capture{escaped=nil}
            let nearest=(candidate/90).rounded()*90
            let movingToward=abs(candidate-nearest)<abs(previous-nearest)
            if abs(candidate-nearest)<=Self.capture && (escaped != nearest || movingToward){
                held=nearest;escaped=nil;output=nearest;snapped=true
            }
        }
        raw=candidate;shown=output
        return (Self.wrapped(output-current),snapped)
    }
}
// A vertical gesture moves exactly one level. The caller checks the mounted
// media canvas, modal state, zoom, and transition readiness first.
enum OMPVerticalPlayerNavigation:Equatable{
    case enterFullscreen,exitFullscreen,returnToLibrary,none
    static func action(up:Bool,fullscreen:Bool)->Self{
        if up{return fullscreen ? .none:.enterFullscreen}
        return fullscreen ? .exitFullscreen:.returnToLibrary
    }
}
struct OMPViewportTransform:Equatable{
    static let maximumZoom=30.0
    var zoom=1.0
    var degrees=0.0
    var x=0.0
    var y=0.0
    var isDefault:Bool{zoom==1 && degrees==0 && x==0 && y==0}
    var radians:Double{degrees*Double.pi/180}
    func rotationFit(width:Double,height:Double,viewportWidth:Double,viewportHeight:Double)->Double{
        guard width>0,height>0,viewportWidth>0,viewportHeight>0 else{return 1}
        let w=abs(cos(radians))*width+abs(sin(radians))*height
        let h=abs(sin(radians))*width+abs(cos(radians))*height
        return min(1,viewportWidth/max(1,w),viewportHeight/max(1,h))
    }
    mutating func constrain(width:Double,height:Double,viewportWidth:Double,viewportHeight:Double){
        guard width>0,height>0,viewportWidth>0,viewportHeight>0 else{x=0;y=0;return}
        let fit=rotationFit(width:width,height:height,viewportWidth:viewportWidth,viewportHeight:viewportHeight)
        let w=(abs(cos(radians))*width+abs(sin(radians))*height)*zoom*fit
        let h=(abs(sin(radians))*width+abs(cos(radians))*height)*zoom*fit
        let limitX=max(0,(w-viewportWidth)/2),limitY=max(0,(h-viewportHeight)/2)
        x=min(limitX,max(-limitX,x));y=min(limitY,max(-limitY,y))
    }
    mutating func magnify(_ delta:Double,anchorX:Double=0,anchorY:Double=0){
        guard delta.isFinite,anchorX.isFinite,anchorY.isFinite else{return}
        // Slightly amplify small native pinch increments without changing large gestures.
        let gain=1+0.35*max(0,1-abs(delta))
        // zoomTo clamps to fit and centers the viewport when the gesture closes it.
        zoomTo(zoom*max(0,1+delta*gain),anchorX:anchorX,anchorY:anchorY)
    }
    mutating func zoomByMouseWheel(_ delta:Double,anchorX:Double,anchorY:Double){
        guard delta.isFinite else{return}
        zoomTo(zoom*pow(1.18,min(12,max(-12,delta))),anchorX:anchorX,anchorY:anchorY)
    }
    mutating func zoomTo(_ target:Double,anchorX:Double=0,anchorY:Double=0){
        guard target.isFinite,anchorX.isFinite,anchorY.isFinite else{return}
        let before=zoom
        zoom=max(1,min(Self.maximumZoom,target))
        let ratio=zoom/before
        x=anchorX+(x-anchorX)*ratio;y=anchorY+(y-anchorY)*ratio
        if zoom==1{x=0;y=0}
    }
    // Uniform scaling to the rotated media's full bounding width. Preserve
    // the existing maximum zoom and center the image, leaving pan available.
    mutating func zoomToFitWidth(width:Double,height:Double,viewportWidth:Double,viewportHeight:Double){
        guard width.isFinite,height.isFinite,viewportWidth.isFinite,viewportHeight.isFinite,
              width>0,height>0,viewportWidth>0,viewportHeight>0 else{return}
        let fit=rotationFit(width:width,height:height,viewportWidth:viewportWidth,viewportHeight:viewportHeight)
        let rotatedWidth=(abs(cos(radians))*width+abs(sin(radians))*height)*fit
        guard rotatedWidth>0 else{return}
        zoomTo(viewportWidth/rotatedWidth)
        x=0;y=0
        constrain(width:width,height:height,viewportWidth:viewportWidth,viewportHeight:viewportHeight)
    }
    mutating func rotate(_ delta:Double){
        guard delta.isFinite else{return}
        degrees=(degrees+delta).truncatingRemainder(dividingBy:360)
        if degrees>180{degrees-=360};if degrees < -180{degrees+=360}
        if abs(degrees)<0.0001{degrees=0}
    }
    // Keep the point beneath the gesture fixed while rotating, including the fit-scale change.
    mutating func rotateAround(_ delta:Double,anchorX:Double,anchorY:Double,width:Double,height:Double,viewportWidth:Double,viewportHeight:Double){
        guard delta.isFinite,anchorX.isFinite,anchorY.isFinite else{return}
        let before=rotationFit(width:width,height:height,viewportWidth:viewportWidth,viewportHeight:viewportHeight)
        let dx=x-anchorX,dy=y-anchorY
        rotate(delta)
        let after=rotationFit(width:width,height:height,viewportWidth:viewportWidth,viewportHeight:viewportHeight)
        let ratio=after/max(before,0.000001),angle=delta*Double.pi/180
        x=anchorX+(dx*cos(angle)-dy*sin(angle))*ratio
        y=anchorY+(dx*sin(angle)+dy*cos(angle))*ratio
    }
    mutating func pan(_ dx:Double,_ dy:Double){
        guard dx.isFinite,dy.isFinite else{return}
        x+=dx;y+=dy
    }
    static func fittedSize(width:Double,height:Double,viewportWidth:Double,viewportHeight:Double,mode:String="fit")->(Double,Double){
        guard width>0,height>0,viewportWidth>0,viewportHeight>0 else{return (max(1,viewportWidth),max(1,viewportHeight))}
        if mode=="stretch" || mode=="fill"{return (viewportWidth,viewportHeight)}
        if mode=="original"{return (width,height)}
        let f=min(viewportWidth/width,viewportHeight/height)
        return (width*f,height*f)
    }
}
final class OMPNormalizedSearchIndex{
    private final class Value:NSObject{let text:String;init(_ text:String){self.text=text}}
    private let cache=NSCache<NSString,Value>()
    init(){
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        cache.countLimit=low ? 4096:12000
        cache.totalCostLimit=(low ? 4:12)*1024*1024
    }
    func rank(_ text:String,_ query:LibraryTools.PreparedSearch,useRust:Bool)->Int?{
        let key=text as NSString
        let value:String
        if let prior=cache.object(forKey:key){value=prior.text}
        else{
            value=LibraryTools.normalized(text)
            cache.setObject(Value(value),forKey:key,cost:text.utf8.count+value.utf8.count+128)
        }
        return LibraryTools.normalizedRankCandidate(value,query,useRust:useRust)
    }
}
enum LibraryTools {
    static func nextEntry(_ entries:[MediaEntry],current:MediaEntry,repeatMode:OMPRepeatMode,automatic:Bool,mixed:Bool=false)->MediaEntry?{
        if automatic && repeatMode == .stopAfterCurrent{return nil}
        if automatic && repeatMode == .one{return current}
        let list=entries.filter{mixed || $0.kind==current.kind}
        guard let index=list.firstIndex(where:{$0.id==current.id}) else{return list.first}
        if index+1<list.count{return list[index+1]}
        return repeatMode == .all ? list.first:nil
    }
    // VLC can skip the ended state between polls and reset its clock.
    // An observed finite local playback that reaches stopped is terminal;
    // callers must clear observation before their own intentional stops.
    static func playbackEnded(observed:Bool,pending:Bool,handled:Bool,ended:Bool,stopped:Bool,localFinite:Bool,lastTime:Double,lastLength:Double)->Bool{
        guard observed,!pending,!handled else{return false}
        return ended || (stopped && (localFinite || nearEnd(lastTime,lastLength)))
    }
    // Near-EOF clocks can freeze without a reliable terminal state. Never
    // treat an explicit pause, an active seek or buffering as completion.
    static func audioEndFallback(observed:Bool,handled:Bool,userPaused:Bool,seeking:Bool,buffering:Bool,running:Bool,position:Double,length:Double,stalledFor:Double)->Bool{
        guard observed,!handled,!userPaused,!seeking,!buffering,stalledFor.isFinite,
              position.isFinite,length.isFinite,length>0,position>0,
              position>=length-min(0.30,length*0.10) else{return false}
        return stalledFor >= (running ? 1.2:0.45)
    }
    // A short local video can stop between VLC clock samples near EOF.
    // Keep the wider tolerance restricted to non-running short videos.
    static func shortVideoEndFallback(observed:Bool,handled:Bool,userPaused:Bool,seeking:Bool,terminalOrPaused:Bool,running:Bool,position:Double,length:Double,stalledFor:Double)->Bool{
        guard observed,!handled,!userPaused,!seeking,terminalOrPaused,!running,
              position.isFinite,length.isFinite,stalledFor.isFinite,length>0,length<=3,position>0,
              position>=length-min(0.35,length*0.20) else{return false}
        return stalledFor>=0.45
    }
    static let slideshowEffects=["none","fade","ken-burns","reflections","slide-left","slide-right","slide-up","slide-down","zoom-in","zoom-out","flip-horizontal","flip-vertical","blur","random"]
    static let slideshowVideoAudioModes=["duck","pause-music","mute-video"]
    static func slideshowVideoAudioMode(_ raw:String)->String{
        slideshowVideoAudioModes.contains(raw) ? raw:"duck"
    }
    static func kenBurnsEndpoints(seed:Int)->(startScale:Double,endScale:Double,startX:Double,endX:Double,startY:Double,endY:Double){
        let pattern=abs(seed)%4
        switch pattern{
        case 0:return (1.0,1.10,-0.02,0.02,-0.015,0.015)
        case 1:return (1.10,1.0,0.02,-0.02,0.01,-0.015)
        case 2:return (1.02,1.12,0.02,-0.02,-0.015,0.015)
        default:return (1.11,1.01,-0.02,0.02,0.015,-0.01)
        }
    }
    static func slideshowEffect(_ preference:String,previous:String?=nil)->String{
        if preference=="random"{
            return slideshowEffects.filter{$0 != "none" && $0 != "random" && $0 != previous}.randomElement() ?? "fade"
        }
        return slideshowEffects.contains(preference) ? preference:"fade"
    }
    static func slideshowTransitionDuration(_ seconds:Double,interval:Double)->Double{
        guard seconds.isFinite,interval.isFinite else{return 0.3}
        return max(0.1,min(1.5,seconds,interval*0.45))
    }
    static func slideshowWheelSelection(x:Double,y:Double,radius:Double)->(hue:Double,saturation:Double){
        guard x.isFinite,y.isFinite,radius.isFinite,radius>0 else{return (0,0)}
        let angle=atan2(y,x)/(2*Double.pi)
        return (angle<0 ? angle+1:angle,min(1,hypot(x,y)/radius))
    }
    static func notchInset(contentTop:Double,screenTop:Double,safeTop:Double)->Double{
        guard contentTop.isFinite,screenTop.isFinite,safeTop.isFinite else{return 0}
        return max(0,min(max(0,safeTop),contentTop-(screenTop-max(0,safeTop))))
    }
    static func styledSRT(_ source:String,font:String,size:Int,foreground:String,background:String,opacity:Int,bold:Bool)->String?{
        styledSRTCandidate(source,font:font,size:size,foreground:foreground,background:background,opacity:opacity,bold:bold,useRust:rustSubtitleEnabled)
    }
    static func styledSRTCandidate(_ source:String,font:String,size:Int,foreground:String,background:String,opacity:Int,bold:Bool,useRust:Bool)->String?{
        let text=source.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").replacingOccurrences(of:"\u{FEFF}",with:"")
        let pattern = #"(?m)^\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})[^\n]*\n"#
        guard let re=try? NSRegularExpression(pattern:pattern) else{return nil}
        func assColor(_ hex:String,_ alpha:Int)->String{
            let rgb=UInt32(hex,radix:16) ?? 0
            return String(format:"&H%02X%02X%02X%02X",alpha,Int(rgb&255),Int((rgb>>8)&255),Int((rgb>>16)&255))
        }
        let safeFont=font.replacingOccurrences(of:",",with:" ").replacingOccurrences(of:"\n",with:" ").replacingOccurrences(of:"\r",with:" ")
        let bg=assColor(background,255-min(255,max(0,opacity)))
        var lines=["[Script Info]","ScriptType: v4.00+","PlayResX: 1920","PlayResY: 1080","WrapStyle: 0","ScaledBorderAndShadow: yes","[V4+ Styles]","Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Default,\(safeFont),\(max(18,min(100,size))),\(assColor(foreground,0)),\(assColor(foreground,0)),\(opacity>0 ? bg:"&H00000000"),\(bg),\(bold ? -1:0),0,0,0,100,100,0,0,\(opacity>0 ? 3:1),\(opacity>0 ? 5:2),0,2,48,48,42,1",
            "[Events]","Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
        let headerCount=lines.count
        for block in text.components(separatedBy:"\n\n"){
            var parts:[Int]=[],bodyStart:String.Index?=nil
            #if OMP_RUST_SEARCH
            if useRust{
                var s=block,out=Array(repeating:UInt32(0),count:9)
                let code=s.withUTF8{b in out.withUnsafeMutableBufferPointer{o in omp_rust_srt_header(b.baseAddress,b.count,o.baseAddress)}}
                if code==1,let u=block.utf8.index(block.utf8.startIndex,offsetBy:Int(out[8]),limitedBy:block.utf8.endIndex),let i=String.Index(u,within:block){
                    parts=out.prefix(8).map(Int.init);bodyStart=i
                }
            }
            #endif
            if bodyStart==nil{
                guard let match=re.firstMatch(in:block,range:NSRange(block.startIndex...,in:block)),let range=Range(match.range,in:block) else{continue}
                parts=(1...8).map{i in Range(match.range(at:i),in:block).map{Int(block[$0]) ?? 0} ?? 0}
                bodyStart=range.upperBound
            }
            guard let start=bodyStart else{continue}
            func timestamp(_ offset:Int)->String{
                let i=offset-1
                return String(format:"%d:%02d:%02d.%02d",parts[i],parts[i+1],parts[i+2],parts[i+3]/10)
            }
            let body=String(block[start...]).trimmingCharacters(in:.whitespacesAndNewlines)
                .replacingOccurrences(of:"\\",with:"＼").replacingOccurrences(of:"{",with:"｛").replacingOccurrences(of:"}",with:"｝")
                .replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression).replacingOccurrences(of:"\n",with:"\\N")
            if !body.isEmpty{lines.append("Dialogue: 0,\(timestamp(1)),\(timestamp(5)),Default,,0,0,0,,\(body)")}
        }
        return lines.count>headerCount ? lines.joined(separator:"\n")+"\n":nil
    }
    static func canPinStartupVideo(_ item:MediaEntry)->Bool{
        item.kind == .video && item.url.isFileURL
    }
    static func portraitPhoto(width:Double,height:Double,orientation:Int=1)->Bool{
        guard width.isFinite,height.isFinite,width>0,height>0 else{return false}
        return (5...8).contains(orientation) ? width>height:height>width
    }
    static func photoControlsVisible(now:Double,lastActivity:Double,hovering:Bool,dialogOpen:Bool,timeout:Double=2.5)->Bool{
        hovering || dialogOpen || (now.isFinite && lastActivity.isFinite && now-lastActivity<timeout)
    }
    static func selectedBackgroundMusic(_ entries:[MediaEntry],ids:[String])->[MediaEntry]{
        let byID=Dictionary(uniqueKeysWithValues:OMPPlaylistTools.unique(entries.filter{$0.kind == .music}).map{($0.id,$0)})
        var seen=Set<String>()
        return ids.compactMap{seen.insert($0).inserted ? byID[$0]:nil}
    }
    static func backgroundMusicQueue(_ entries:[MediaEntry],current:MediaEntry)->[MediaEntry]{
        guard current.kind == .music else{return []}
        let music=OMPPlaylistTools.unique(entries.filter{$0.kind == .music})
        return music.contains(where:{$0.id==current.id}) ? music:[current]+music
    }
    static func nextPortraitIndex(after index:Int,count:Int,maximumLookahead:Int=64,isPortrait:(Int)->Bool)->Int?{
        guard index>=0,index<count-1,maximumLookahead>0 else{return nil}
        let end=min(count,index+1+maximumLookahead)
        return ((index+1)..<end).first(where:isPortrait)
    }
    static func slideshowFrameSpan(pairEnabled:Bool,firstPortrait:Bool,nextPortrait:Bool)->Int{
        pairEnabled && firstPortrait && nextPortrait ? 2:1
    }
    static func repeatVideoNearEnd(_ time:Double,_ length:Double)->Bool{
        time.isFinite && length.isFinite && length>0.5 && time>0 && time>=length-min(0.22,length*0.08)
    }
    static func slideshowPhotos(_ entries:[MediaEntry],current:MediaEntry)->[MediaEntry]{
        guard current.kind == .photos else{return []}
        let photos=OMPPlaylistTools.unique(entries.filter{$0.kind == .photos})
        return photos.contains(where:{$0.id==current.id}) ? photos:[current]+photos
    }
    static func slideshowItems(_ entries:[MediaEntry],current:MediaEntry,includeVideos:Bool)->[MediaEntry]{
        if !includeVideos{return slideshowPhotos(entries,current:current)}
        guard current.kind == .photos || current.kind == .video else{return []}
        let items=OMPPlaylistTools.unique(entries.filter{$0.kind == .photos || $0.kind == .video})
        return items.contains(where:{$0.id==current.id}) ? items:[current]+items
    }
    static func nearEnd(_ time:Double,_ length:Double)->Bool{
        time.isFinite && length.isFinite && length>0 && time>0 && time>=length-min(0.65,length*0.15)
    }
    static func shuffleCandidates(_ entries:[MediaEntry],current:MediaEntry,mixed:Bool=false)->[MediaEntry] {
        var seen=Set<String>()
        return entries.filter { (mixed || $0.kind == current.kind) && $0.id != current.id && seen.insert($0.id).inserted }
    }
    static func normalized(_ text:String)->String {
        // ASCII needs only case folding; avoid Foundation Unicode folding and
        // the Vietnamese letter replacement on this common search path.
        // Non-ASCII input retains the complete reference normalization.
        if text.utf8.allSatisfy({$0<128}){return text.lowercased()}
        return text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX")).replacingOccurrences(of:"đ",with:"d")
    }
    // One insertion, deletion, substitution or adjacent transposition.
    private static func oneTypo(_ lhs:String,_ rhs:String)->Bool {
        // Compare grapheme clusters directly; avoid allocating two Character
        // arrays and a difference-index array for every fuzzy candidate.
        let leftCount=lhs.count,rightCount=rhs.count
        guard abs(leftCount-rightCount)<=1 else{return false}
        if leftCount==rightCount{
            var a=lhs.makeIterator(),b=rhs.makeIterator()
            while let x=a.next(),let y=b.next(){
                if x==y{continue}
                guard let nextX=a.next(),let nextY=b.next() else{return true}
                if nextX != nextY && (x != nextY || y != nextX){return false}
                while let tailX=a.next(),let tailY=b.next(){if tailX != tailY{return false}}
                return true
            }
            return true
        }
        var short=(leftCount<rightCount ? lhs:rhs).makeIterator()
        var long=(leftCount<rightCount ? rhs:lhs).makeIterator()
        var skipped=false
        while let x=short.next(){
            guard let y=long.next() else{return false}
            if x==y{continue}
            guard !skipped,let next=long.next(),x==next else{return false}
            skipped=true
        }
        return true
    }
    // Prepare the invariant query once for a whole list, not once per row.
    // Keep the same normalization, literal/initial precedence and typo rules.
    struct PreparedSearch {
        fileprivate let needle:String
        fileprivate let parts:[String]
        fileprivate let abbreviation:String
        fileprivate let abbreviationLength:Int
        fileprivate let checksInitials:Bool
        fileprivate let asciiParts:[[UInt8]]?
    }
    static func prepareSearch(_ query:String)->PreparedSearch{
        let needle=normalized(query).trimmingCharacters(in:.whitespacesAndNewlines)
        let parts=needle.split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init)
        let abbreviation=parts.joined()
        return PreparedSearch(needle:needle,parts:parts,abbreviation:abbreviation,abbreviationLength:abbreviation.count,checksInitials:parts.count==1 || parts.allSatisfy{$0.count==1},asciiParts:abbreviation.utf8.allSatisfy({$0<128}) ? parts.map{Array($0.utf8)}:nil)
    }
    // 0 = literal/initial match, 1 = one likely typo, nil = unrelated.
    static func matchRank(_ text:String,_ query:String)->Int? {
        matchRank(text,prepareSearch(query))
    }
    // Swift retains Unicode normalization and the complete reference path.
    // The native Rust kernel is used only for printable ASCII after folding.
    static func rustModuleEnabled(_ name:String)->Bool {
        #if OMP_RUST_SEARCH
        let env=ProcessInfo.processInfo.environment
        guard env["OMP_RUST_CORE"] != "swift",
              env["OMP_RUST_"+name.uppercased()] != "swift",
              let modules=searchBuildReport["modules"] as? [String:[String:Any]],
              modules[name]?["decision"] as? String == "ENABLE" else{return false}
        return true
        #else
        return false
        #endif
    }
    static let rustSearchEnabled=ProcessInfo.processInfo.environment["OMP_SEARCH_ENGINE"] != "swift" && rustModuleEnabled("search")
    static let rustHLSEnabled=rustModuleEnabled("hls")
    static let rustCommaEnabled=rustModuleEnabled("extinf")
    static let rustExtensionEnabled=rustModuleEnabled("extension")
    static let rustBatchEnabled=ProcessInfo.processInfo.environment["OMP_SEARCH_ENGINE"] != "swift" && rustModuleEnabled("batch")
    static let rustSimilarityEnabled=rustModuleEnabled("similarity")
    static let rustLRCEnabled=rustModuleEnabled("lrc")
    static let rustDedupEnabled=rustModuleEnabled("dedup")
    static let rustGroupEnabled=rustModuleEnabled("group")
    static let rustM3UEnabled=rustModuleEnabled("m3u")
    static let rustSubtitleEnabled=rustModuleEnabled("subtitle")
    static let rustIndexEnabled=ProcessInfo.processInfo.environment["OMP_SEARCH_ENGINE"] != "swift" && rustModuleEnabled("index")
    static func firstIndices(_ strings:[String])->[Int]?{
        #if OMP_RUST_SEARCH
        guard strings.count<=30000 else{return nil}
        if strings.isEmpty{return []}
        var bytes=[UInt8](),ends=[UInt32]()
        for s in strings{
            if s.utf8.count>8*1024*1024-bytes.count{return nil}
            bytes.append(contentsOf:s.utf8);ends.append(UInt32(bytes.count))
        }
        var out=Array(repeating:UInt32(0),count:strings.count)
        let code=bytes.withUnsafeBufferPointer{b in ends.withUnsafeBufferPointer{e in out.withUnsafeMutableBufferPointer{o in
            omp_rust_first_indices(b.baseAddress,b.count,e.baseAddress,e.count,o.baseAddress)
        }}}
        if code==0{return out.map(Int.init)}
        #endif
        return nil
    }
    static var searchEngine:String{rustBatchEnabled ? "rust_batch_swift_unicode":(rustSearchEnabled ? "rust_ascii_swift_unicode":"swift")}
    static let searchBuildReport:[String:Any] = {
        #if arch(arm64)
        let arch="arm64"
        #else
        let arch="x86_64"
        #endif
        guard let url=Bundle.main.url(forResource:"omp-rust-search-"+arch,withExtension:"json"),
              let data=try? Data(contentsOf:url),
              let report=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{return ["status":"NOT_AVAILABLE"]}
        return report
    }()
    static func matchRank(_ text:String,_ query:PreparedSearch)->Int? {
        matchRankCandidate(text,query,useRust:rustSearchEnabled)
    }
    static func matchRankCandidate(_ text:String,_ query:PreparedSearch,useRust:Bool)->Int? {
        if query.needle.isEmpty{return 0}
        return normalizedRankCandidate(normalized(text),query,useRust:useRust)
    }
    static func normalizedRankCandidate(_ normalized:String,_ query:PreparedSearch,useRust:Bool)->Int?{
        if query.needle.isEmpty{return 0}
        var haystack=normalized
        #if OMP_RUST_SEARCH
        if useRust{
            var needle=query.needle
            let rank=haystack.withUTF8{h in
                needle.withUTF8{n in omp_rust_search_rank(h.baseAddress,h.count,n.baseAddress,n.count)}
            }
            if rank==0 || rank==1{return Int(rank)}
            if rank == -1{return nil}
        }
        #endif
        return matchRankReference(haystack,query)
    }
    static func batchRanks(_ texts:[String],_ query:PreparedSearch)->[Int?]{
        batchRankCandidate(texts,query,useRust:rustBatchEnabled,scalarRust:rustSearchEnabled)
    }
    static func batchRankCandidate(_ texts:[String],_ query:PreparedSearch,useRust:Bool,scalarRust:Bool)->[Int?]{
        if query.needle.isEmpty{return Array(repeating:0,count:texts.count)}
        #if OMP_RUST_SEARCH
        if useRust{
            var result:[Int?]=[];result.reserveCapacity(texts.count)
            var needle=query.needle
            for start in stride(from:0,to:texts.count,by:256){
                let chunk=texts[start..<min(start+256,texts.count)]
                let normalized=chunk.map(Self.normalized)
                var bytes=[UInt8](),ends=[UInt32]()
                var valid=true
                for s in normalized{
                    if s.utf8.count>1_048_576-bytes.count{valid=false;break}
                    bytes.append(contentsOf:s.utf8);ends.append(UInt32(bytes.count))
                }
                if !valid{
                    result.append(contentsOf:chunk.map{matchRankCandidate($0,query,useRust:scalarRust)});continue
                }
                var ranks=Array(repeating:Int32(-2),count:ends.count)
                let code=bytes.withUnsafeBufferPointer{b in ends.withUnsafeBufferPointer{e in
                    needle.withUTF8{q in ranks.withUnsafeMutableBufferPointer{o in
                        omp_rust_rank_batch(b.baseAddress,b.count,e.baseAddress,e.count,q.baseAddress,q.count,o.baseAddress)
                    }}
                }}
                for (i,s) in normalized.enumerated(){
                    let rank=code==0 ? ranks[i] : -2
                    if rank==0 || rank==1{result.append(Int(rank))}
                    else if rank == -1{result.append(nil)}
                    else{result.append(matchRankReference(s,query))}
                }
            }
            return result
        }
        #endif
        return texts.map{matchRankCandidate($0,query,useRust:scalarRust)}
    }
    // Compare an ASCII word or initials window without building a String.
    private static func oneASCIIInitialTypo(_ haystack:[UInt8],start:Int,length:Int,_ needle:[UInt8])->Bool{
        let n=needle.count
        guard abs(length-n)<=1 else{return false}
        var i=0,j=0
        while i<length && j<n && haystack[start+i]==needle[j]{i+=1;j+=1}
        if i==length || j==n{return true}
        if length==n{
            if i+1<length && haystack[start+i+1] != needle[j+1]{
                guard haystack[start+i]==needle[j+1],haystack[start+i+1]==needle[j] else{return false}
                i+=2;j+=2
            }else{i+=1;j+=1}
        }else if length>n{i+=1}else{j+=1}
        while i<length && j<n{
            guard haystack[start+i]==needle[j] else{return false}
            i+=1;j+=1
        }
        return i==length && j==n
    }
    // A normalized ASCII roster row can use byte spans instead of allocating
    // a String for every path component. Unicode keeps the reference matcher.
    private static func asciiWordRank(_ bytes:[UInt8],_ parts:[[UInt8]],_ query:PreparedSearch)->Int?{
        var words=[Range<Int>]()
        var start:Int?=nil
        for (i,b) in bytes.enumerated(){
            let word=(b>=48 && b<=57) || (b>=65 && b<=90) || (b>=97 && b<=122)
            if word{if start==nil{start=i}}
            else if let s=start{words.append(s..<i);start=nil}
        }
        if let s=start{words.append(s..<bytes.count)}
        guard !words.isEmpty else{return nil}
        if query.checksInitials{
            let initials=words.map{bytes[$0.lowerBound]},needle=parts.flatMap{$0}
            if needle.count>=2 && needle.count<=initials.count{
                for i in 0...(initials.count-needle.count){
                    if initials[i..<(i+needle.count)].elementsEqual(needle){return 0}
                }
            }
            if needle.count>=4 && needle.count<=32{
                for length in (needle.count-1)...(needle.count+1) where length<=initials.count{
                    for i in 0...(initials.count-length){
                        if oneASCIIInitialTypo(initials,start:i,length:length,needle){return 1}
                    }
                }
            }
        }
        guard parts.count<=words.count,query.abbreviationLength>=4 else{return nil}
        for i in 0...(words.count-parts.count){
            var errors=0,valid=true
            for (offset,part) in parts.enumerated(){
                let word=words[i+offset]
                if bytes[word].elementsEqual(part){continue}
                if errors==0 && part.count>=3 && word.count>=3 && oneASCIIInitialTypo(bytes,start:word.lowerBound,length:word.count,part){errors+=1}
                else{valid=false;break}
            }
            if valid{return errors}
        }
        return nil
    }
    private static func matchRankReference(_ haystack:String,_ query:PreparedSearch)->Int? {
        if haystack.contains(query.needle){return 0}
        let parts=query.parts
        guard !parts.isEmpty else{return nil}
        if let asciiParts=query.asciiParts,haystack.utf8.allSatisfy({$0<128}){
            return asciiWordRank(Array(haystack.utf8),asciiParts,query)
        }
        let words=haystack.split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else{return nil}
        if query.checksInitials{
            let abbreviation=query.abbreviation
            let initials=String(words.compactMap{ $0.first })
            if query.abbreviationLength>=2 && initials.contains(abbreviation){return 0}
            // Short acronyms are too ambiguous for fuzzy matching.
            if query.abbreviationLength>=4 && query.abbreviationLength<=32{
                if initials.utf8.allSatisfy({$0<128}),abbreviation.utf8.allSatisfy({$0<128}){
                    let bytes=Array(initials.utf8),needle=Array(abbreviation.utf8)
                    for length in (needle.count-1)...(needle.count+1) where length<=bytes.count{
                        for start in 0...(bytes.count-length){
                            if oneASCIIInitialTypo(bytes,start:start,length:length,needle){return 1}
                        }
                    }
                }else{
                    for length in (query.abbreviationLength-1)...(query.abbreviationLength+1) where length<=words.count{
                        for start in 0...(words.count-length){
                            let candidate=String(words[start..<(start+length)].compactMap{$0.first})
                            if oneTypo(candidate,abbreviation){return 1}
                        }
                    }
                }
            }
        }
        guard parts.count<=words.count, query.abbreviationLength>=4 else{return nil}
        for start in 0...(words.count-parts.count){
            var errors=0,valid=true
            for (offset,part) in parts.enumerated(){
                let word=words[start+offset]
                if word==part{continue}
                if errors==0 && part.count>=3 && word.count>=3 && oneTypo(word,part){errors+=1}
                else{valid=false;break}
            }
            if valid{return errors}
        }
        return nil
    }
    static func matches(_ text:String,_ query:String)->Bool { matchRank(text,query) != nil }
    static func matches(_ text:String,_ query:PreparedSearch)->Bool { matchRank(text,query) != nil }
    static func resumable(_ seconds:Double,_ duration:Double)->Bool {
        seconds.isFinite && duration.isFinite && seconds >= 5 && duration > 15 && seconds < duration - 8
    }

    // Inspect manifests during scanning/import, never while drawing a card.
    static func localEntry(_ url:URL)->MediaEntry {
        if MediaKind.classify(url) == .playlists,
           let text=try? readLocalPlaylist(url),isHLS(text){
            return MediaEntry(url:url,kindOverride:.streams)
        }
        return MediaEntry(url:url)
    }
    static let maximum = 30000
    static func scan(_ folders: [URL], limit: Int = maximum,excluding:Set<String> = []) -> [MediaEntry] {
        var seen = Set<String>(); var result: [MediaEntry] = []
        let fm = FileManager.default
        func excluded(_ url:URL)->Bool{let path=url.standardizedFileURL.path;return excluding.contains{root in path==root || path.hasPrefix(root.hasSuffix("/") ? root:root+"/")}}
        for root in folders {
            if excluded(root){continue}
            guard let it = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey,.isSymbolicLinkKey], options:[.skipsHiddenFiles,.skipsPackageDescendants], errorHandler:{ _,_ in true }) else { continue }
            for case let url as URL in it {
                if result.count >= limit { return result }
                if excluded(url){it.skipDescendants();continue}
                guard let values = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else { continue }
                if values.isSymbolicLink == true { it.skipDescendants(); continue }
                guard values.isRegularFile == true, MediaKind.classify(url) != nil else { continue }
                let normalized = url.standardizedFileURL
                if seen.insert(normalized.path).inserted { result.append(localEntry(normalized)) }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func networkURL(_ url: URL) -> Bool {
        ["http","https","rtsp","rtmp","rtmps"].contains(url.scheme?.lowercased() ?? "") && url.host != nil && url.user == nil && url.password == nil
    }
    static func isHLS(_ text:String)->Bool{isHLSCandidate(text,useRust:rustHLSEnabled)}
    static func isHLSCandidate(_ text:String,useRust:Bool)->Bool {
        #if OMP_RUST_SEARCH
        if useRust{
            var s=text
            let value=s.withUTF8{omp_rust_hls_prefix($0.baseAddress,$0.count)}
            if value==0 || value==1{return value==1}
        }
        #endif
        return text.components(separatedBy:.newlines).contains { $0.trimmingCharacters(in:.whitespaces).uppercased().hasPrefix("#EXT-X-") }
    }
    static func extinfComma(_ raw:String,useRust:Bool)->String.Index? {
        #if OMP_RUST_SEARCH
        if useRust{
            var s=raw
            let value=s.withUTF8{omp_rust_extinf_comma($0.baseAddress,$0.count)}
            if value == -1{return nil}
            if value>=0,let u=raw.utf8.index(raw.utf8.startIndex,offsetBy:Int(value),limitedBy:raw.utf8.endIndex),
               let i=String.Index(u,within:raw){return i}
        }
        #endif
        var quoted=false
        for i in raw.indices {
            if raw[i] == "\"" {quoted.toggle()}
            if raw[i] == "," && !quoted{return i}
        }
        return nil
    }
    private static func m3uRows(_ text:String)->[(String,Int)]?{
        #if OMP_RUST_SEARCH
        var s=text
        let n=s.utf8.count
        guard n<=25*1024*1024 else{return nil}
        let cap=min(100000,n+1)
        var offsets=Array(repeating:UInt32(0),count:cap*3)
        let count=s.withUTF8{b in offsets.withUnsafeMutableBufferPointer{o in omp_rust_m3u_rows(b.baseAddress,b.count,o.baseAddress,cap)}}
        guard count>=0 else{return nil}
        let bytes=Array(s.utf8)
        return (0..<Int(count)).map{i in
            (String(decoding:bytes[Int(offsets[i*3])..<Int(offsets[i*3+1])],as:UTF8.self),Int(offsets[i*3+2]))
        }
        #else
        return nil
        #endif
    }
    static func parse(_ text:String,base:URL,limit:Int=maximum)->[MediaEntry]{
        parseCandidate(text,base:base,limit:limit,useRust:rustM3UEnabled,hlsRust:rustHLSEnabled,commaRust:rustCommaEnabled)
    }
    static func parseCandidate(_ text:String,base:URL,limit:Int=maximum,useRust:Bool,hlsRust:Bool,commaRust:Bool)->[MediaEntry]{
        guard !isHLSCandidate(text,useRust:hlsRust) else{return []}
        let first=text.trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}"))
        // Reject HTML login/error pages and JSON API responses rather than
        // turning their text into relative channel URLs.
        guard !first.hasPrefix("<"),!first.hasPrefix("{"),!first.hasPrefix("[") else{return []}
        let hasHeader=first.uppercased().hasPrefix("#EXTM3U")
        var result: [MediaEntry] = []; var seen = Set<String>(); var title: String?; var group: String?; var logo: String? = nil
        let lexical=useRust ? m3uRows(text):nil
        let input=lexical ?? text.components(separatedBy:.newlines).map{($0,-1)}
        for (line,kind) in input {
            let raw = kind<0 ? line.trimmingCharacters(in:.whitespacesAndNewlines).trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}")):line
            if kind==1 || (kind<0 && raw.uppercased().hasPrefix("#EXTINF:")) {
                // First comma outside quoted metadata separates the display title.
                let comma=extinfComma(raw,useRust:commaRust)
                title = comma.map { String(raw[raw.index(after:$0)...]).trimmingCharacters(in:.whitespaces) }
                group = nil
                logo = nil; if let r=raw.range(of:"group-title=\""), let e=raw[r.upperBound...].firstIndex(of:"\"") { group=String(raw[r.upperBound..<e]) }; if let r=raw.range(of:"tvg-logo=\""), let e=raw[r.upperBound...].firstIndex(of:"\"") { let v=String(raw[r.upperBound..<e]).trimmingCharacters(in:.whitespaces); if v.lowercased().hasPrefix("http://") || v.lowercased().hasPrefix("https://") { logo=v } }
                continue
            }
            if kind==2 || (kind<0 && raw.uppercased().hasPrefix("#EXTGRP:")) { group=String(raw.dropFirst(8)); continue }
            if raw.isEmpty || raw.hasPrefix("#") { continue }
            defer { title=nil; group=nil; logo=nil }
            if !hasHeader && !base.isFileURL{
                guard let absolute=URL(string:raw),networkURL(absolute) else{continue}
            }
            let candidate: URL?
            if let u=URL(string:raw), u.scheme != nil { candidate=u }
            else if base.isFileURL { candidate=URL(fileURLWithPath:raw,relativeTo:base.deletingLastPathComponent()).standardizedFileURL }
            else { candidate=URL(string:raw,relativeTo:base)?.absoluteURL }
            guard let url=candidate, networkURL(url) || (base.isFileURL && url.isFileURL),
                  MediaKind.classify(url) != .playlists, seen.insert(url.absoluteString).inserted else { continue }
            result.append(MediaEntry(url:url,title:title,group:group,logo:logo))
            if result.count>=limit { break }
        }
        return result
    }
    static func readLocalPlaylist(_ url: URL) throws -> String {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size <= 25*1024*1024 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf:url)
        guard data.count <= 25*1024*1024 else { throw CocoaError(.fileReadTooLarge) }
        return String(decoding:data,as:UTF8.self)
    }
}
