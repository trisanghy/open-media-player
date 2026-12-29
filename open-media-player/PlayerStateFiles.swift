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

extension PlayerState{
    func openFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func add(_ urls: [URL],playFirst:Bool=true) {
        if playFirst{clearExternalFolder()}
        var added: [MediaEntry] = []
        for url in urls {
            if !url.isFileURL {addURL(url.absoluteString,playFirst:playFirst);continue}
            if MediaKind.classify(url) == .playlists {
                guard consentToSource() else{continue}
                do {
                    let text = try LibraryTools.readLocalPlaylist(url)
                    let entries=LibraryTools.isHLS(text) ? [MediaEntry(url:url,title:url.lastPathComponent,kindOverride:.streams)]:LibraryTools.parse(text,base:url)
                    guard !entries.isEmpty else{status="No media found";streamImportMessage=I18n.text("No media found");continue}
                    storeSource(url,entries:entries);added.append(contentsOf:entries)
                    streamImportMessage=I18n.text("Imported {0} streams",String(entries.count))
                } catch { status = "Cannot read playlist: " + error.localizedDescription;streamImportMessage=I18n.text("Cannot read playlist")+" ("+String((error as NSError).code)+")" }
            } else { added.append(MediaEntry(url:url)) }
        }
        enqueue(added)
        if playFirst,let first=added.first {
            setPlaybackList(added,for:first)
            if added.count==1 && first.kind != .streams && urls.count==1 && MediaKind.classify(urls[0]) != .playlists{explicitPlaybackList=false}
            load(first)
        }
    }
    // Startup rows originate exclusively from the saved sources. Unlike
    // general enqueue, they need no second source-membership validation.
    // Preserve first occurrence, playlist exclusion and disabled-source rows.
    func seedStartupStreamQueue(){
        guard items.isEmpty else{enqueue(streamSources.flatMap{$0.entries});return}
        var seen=Set<String>()
        var fresh:[MediaEntry]=[]
        for source in streamSources{
            for item in source.entries where item.kind != .playlists{
                if seen.insert(item.id).inserted{fresh.append(item)}
            }
        }
        if !fresh.isEmpty{items=fresh}
    }
    func enqueue(_ added: [MediaEntry]) {
        // Single-item opens and swipes normally target an existing entry.
        // Avoid allocating a Set of the entire queue for these requests.
        if added.count==1,let item=added.first{
            var phase=OMPVideoSwipePhases.clock()
            let accepted=item.kind != .playlists && (item.kind != .streams || sourceAccepted(item))
            let fresh=accepted && !items.contains(where:{$0.id==item.id})
            OMPVideoSwipePhases.mark("enqueueLookup",&phase)
            guard fresh else{return}
            // The diagnostic split in .45 forced a separate array copy.
            // Restore the normal in-place append; keep the aggregate metric.
            items.append(item)
            OMPVideoSwipePhases.mark("enqueuePublish",&phase)
            return
        }
        guard !added.isEmpty else{return}
        var seen=Set(items.map(\.id))
        // Bulk startup enqueue can contain thousands of IPTV channels.
        // Build source membership once instead of rescanning every source
        // for every channel. Keep the same ID membership (including disabled
        // channels), playlist exclusion, deduplication and insertion order.
        var acceptedStreamIDs=Set<String>()
        if added.contains(where:{$0.kind == .streams}){
            for source in streamSources{acceptedStreamIDs.formUnion(source.entries.lazy.map(\.id))}
        }
        let fresh=added.filter{ $0.kind != .playlists && ($0.kind != .streams || acceptedStreamIDs.contains($0.id)) && seen.insert($0.id).inserted }
        if !fresh.isEmpty{items.append(contentsOf:fresh)}
    }
    func chooseFolders() {
        let panel=NSOpenPanel(); panel.canChooseFiles=false; panel.canChooseDirectories=true; panel.allowsMultipleSelection=true
        panel.message=I18n.text("Select folders to scan locally. Files are not uploaded or modified.")
        if panel.runModal() == .OK {
            folderPaths=Array(Set(folderPaths+panel.urls.map(\.path))).sorted()
            UserDefaults.standard.set(folderPaths,forKey:"media.scanFolders")
            rescan()
        }
    }
    func addScanFolder(_ path: String) {
        let clean = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        guard !clean.isEmpty else { return }
        if !folderPaths.contains(clean) {
            folderPaths = Array(Set(folderPaths + [clean])).sorted()
            UserDefaults.standard.set(folderPaths, forKey: "media.scanFolders")
        }
        status = I18n.text("Added folder to library")
        rescan()
    }
    static func defaultMediaFolders() -> [String] {
        let fm = FileManager.default
        let dirs: [FileManager.SearchPathDirectory] = [.moviesDirectory,.musicDirectory,.picturesDirectory,.downloadsDirectory]
        return dirs.compactMap { fm.urls(for:$0,in:.userDomainMask).first?.path }.filter { fm.fileExists(atPath:$0) }
    }
    func scanMediaFolders() {
        folderPaths = Array(Set(folderPaths + Self.defaultMediaFolders())).sorted()
        UserDefaults.standard.set(folderPaths,forKey:"media.scanFolders"); rescan()
    }
    // Only prune confirmed missing local files. A failed decoder, an offline
    // volume, or a denied directory listing is not proof of deletion.
    static func confirmedMissing(_ item:MediaEntry)->Bool{
        guard item.url.isFileURL else{return false}
        let url=item.url.standardizedFileURL
        let fm=FileManager.default
        do{_ = try fm.attributesOfItem(atPath:url.path);return false}
        catch{
            let e=error as NSError
            guard e.domain == NSCocoaErrorDomain,
                  e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError else{return false}
        }
        // Require the containing directory to be accessible and the name absent.
        // Preserve entries on disconnected drives or inaccessible folders.
        let parent=url.deletingLastPathComponent()
        guard let names=try? fm.contentsOfDirectory(atPath:parent.path) else{return false}
        return !names.contains(url.lastPathComponent)
    }
    static func recentSourceAvailable(_ item:MediaEntry)->Bool{
        if item.url.isFileURL{
            return FileManager.default.fileExists(atPath:item.url.standardizedFileURL.path)
        }
        if item.url.ompIsAndroidStream{
            return OMPAndroidActiveSources.isAvailable(item.url)
        }
        return true
    }
    func pruneUnavailableRecentHistory(){
        let snapshot=OMPPlaylistTools.unique(history+savedHistory)
        guard !snapshot.isEmpty else{return}
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let gone=Set(snapshot.filter{!Self.recentSourceAvailable($0)}.map(\.id))
            guard !gone.isEmpty else{return}
            DispatchQueue.main.async {
                guard let self else{return}
                let nextHistory=self.history.filter{!gone.contains($0.id)}
                let nextSaved=self.savedHistory.filter{!gone.contains($0.id)}
                if nextHistory != self.history{self.history=nextHistory}
                if nextSaved != self.savedHistory{
                    self.savedHistory=nextSaved
                    self.persistHistory(asynchronously:true)
                }
            }
        }
    }
    func pruneMissingLocal(_ ids:Set<String>){
        guard !ids.isEmpty else{return}
        if let pendingTrack,ids.contains(pendingTrack.id){cancelTrackTransition()}
        if let current,ids.contains(current.id){stop()}
        if let photoMusic,ids.contains(photoMusic.id){stopPhotoMusic()}
        if slideshowRows.contains(where:{ids.contains($0.id)}){stopSlideshow()}
        library.removeAll{ids.contains($0.id)}
        items.removeAll{ids.contains($0.id)}
        playbackList.removeAll{ids.contains($0.id)}
        playedBack.removeAll{ids.contains($0.id)}
        playedForward.removeAll{ids.contains($0.id)}
        photoMusicQueue.removeAll{ids.contains($0.id)}
        history.removeAll{ids.contains($0.id)}
        savedHistory.removeAll{ids.contains($0.id)}
        for i in savedPlaylists.indices where savedPlaylists[i].entries.contains(where:{ids.contains($0.id)}){
            savedPlaylists[i].entries.removeAll{ids.contains($0.id)}
        }
        favorites.subtract(ids)
        if let startupVideo,ids.contains(startupVideo.id){setStartupVideo(nil)}
        for id in ids{
            indexedFacts.removeValue(forKey:id)
            resumePositions.removeValue(forKey:id)
        }
        Task { @MainActor in
            for id in ids{OMPMediaThumbnail.invalidate(id)}
        }
        let defaults=UserDefaults.standard
        defaults.set(Array(favorites),forKey:"media.favorites")
        persistResumePositions()
        persistHistory()
        if let data=OMPPlaybackSessionStore.read().entry,
           let entry=try? JSONDecoder().decode(MediaEntry.self,from:data),ids.contains(entry.id){
            OMPPlaybackSessionStore.clear()
        }
        if let data=defaults.data(forKey:"media.slideshow.lastPhotos.v1"),
           let rows=try? JSONDecoder().decode([MediaEntry].self,from:data),
           let cleaned=try? JSONEncoder().encode(rows.filter{!ids.contains($0.id)}){
            defaults.set(cleaned,forKey:"media.slideshow.lastPhotos.v1")
        }
        status=I18n.text("Removed from playlist")
    }
    static func shouldStartInitialLibraryRefresh(force:Bool,restored:Bool,externalPending:Bool,videoLike:Bool,outputReady:Bool)->Bool{
        force || (restored && !externalPending && (!videoLike || outputReady))
    }
    func startInitialLibraryRefreshIfReady(force:Bool=false){
        guard startupLibraryRefreshPending,!OMPLaunchFlags.ci else{return}
        if !legacyEagerLibraryRefresh && !startupDeferredWorkReady(settleDelay:1.2){return}
        let videoLike=current?.kind == .video || current?.kind == .streams
        guard Self.shouldStartInitialLibraryRefresh(force:force,restored:startupRestored,externalPending:startupLibraryExternalPending,videoLike:videoLike,outputReady:videoLike && videoOutputReady) else{return}
        // Only record an effect when the original gate would have admitted work.
        if !force && OMPStartupVariant.enabled("scanClockGate") && startupColdVideoAwaitingClock{
            recordStartupElapsed("startup_scan_clock_barrier_elapsed_ms");return
        }
        recordStartupElapsed("startup_scan_begin_elapsed_ms")
        startupLibraryRefreshPending=false
        startupLibraryExternalPending=false
        guard !folderPaths.isEmpty else{rescan();return}
        let roots=folderPaths,excluded=hiddenFolders,generation=scanGeneration
        Task { @MainActor [weak self] in
            let cached=await Task.detached(priority:.utility){OMPLibrarySnapshot.read(roots:roots,excluded:excluded)}.value
            // A manual refresh or folder clear supersedes the startup read,
            // even if the user subsequently restores the same paths.
            guard let self,self.scanGeneration==generation,self.folderPaths==roots,self.hiddenFolders==excluded else{return}
            if let cached,self.library.isEmpty{self.indexedFacts=cached.facts;self.library=cached.entries;self.warmThumbnails()}
            self.rescan()
        }
    }
    func rescan() {
        startupLibraryRefreshPending=false;startupLibraryExternalPending=false
        let generation=UUID(); scanGeneration=generation; scanning=true
        let roots=folderPaths.map{URL(fileURLWithPath:$0,isDirectory:true)}
        let excluded=hiddenFolders
        // Capture copy-on-write snapshots on the main thread. Flatten and
        // deduplicate the potentially large library/playlist union off-main.
        let rememberedLists:[[MediaEntry]] = [library,items,playbackList,history,savedHistory]+savedPlaylists.map(\.entries)+[[current,startupVideo].compactMap{$0}]
        let recentLists:[[MediaEntry]] = [history,savedHistory]
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let remembered=OMPPlaylistTools.unique(rememberedLists.flatMap{$0})
            let recentRemembered=OMPPlaylistTools.unique(recentLists.flatMap{$0})
            let found=LibraryTools.scan(roots,excluding:excluded)
            let foundIDs=Set(found.map(\.id))
            let missingRows:[MediaEntry]=remembered.filter{row in
                !foundIDs.contains(row.id) && Self.confirmedMissing(row)
            }
            let missing:Set<String>=Set(missingRows.map{$0.id})
            let unavailableRecent:Set<String>=Set(recentRemembered.filter{row in
                !foundIDs.contains(row.id) && !Self.recentSourceAvailable(row)
            }.map{$0.id})
            let facts=Dictionary(uniqueKeysWithValues:found.map{($0.id,OMPCachedFile.read($0))})
            let snapshot=OMPLibrarySnapshot(roots:roots.map(\.path).sorted(),excluded:excluded.sorted(),entries:found,facts:facts)
            DispatchQueue.main.async {
                guard let self, self.scanGeneration==generation else{return}
                Task { @MainActor [weak self] in
                    guard await OMPScrollActivity.idle(),let self,self.scanGeneration==generation else{return}
                    let changed=self.library != found || self.indexedFacts != facts
                    if changed{
                        // This entire batch publishes the new library below.
                        // One broad notification is sufficient; retain every
                        // per-ID thumbnail invalidation and revision increment.
                        self.objectWillChange.send()
                        for (id,old) in self.indexedFacts where facts[id] != old{
                            OMPMediaThumbnail.invalidate(id)
                            self.artRevisions[id,default:0]+=1
                        }
                        self.indexedFacts=facts;self.library=found
                    }
                    self.pruneMissingLocal(missing)
                    if !unavailableRecent.isEmpty{
                        let nextHistory=self.history.filter{!unavailableRecent.contains($0.id)}
                        let nextSaved=self.savedHistory.filter{!unavailableRecent.contains($0.id)}
                        if nextHistory != self.history{self.history=nextHistory}
                        if nextSaved != self.savedHistory{
                            self.savedHistory=nextSaved
                            self.persistHistory(asynchronously:true)
                        }
                    }
                    self.scanning=false
                    if changed || self.warmupTask==nil{self.warmThumbnails()}
                    self.status="Library: \(found.count) items";self.scheduleLibraryMetadata()
                    if changed{_ = await Task.detached(priority:.utility){snapshot.save();OMPThumbnailDisk.prune()}.value}
                }
            }
        }
    }
    @MainActor func warmThumbnails(){
        warmupTask?.cancel()
        guard localPresentationVisible,current?.kind != .video,current?.kind != .streams else{warmupTask=nil;return}
        let entries=library,facts=indexedFacts
        warmupTask=Task { @MainActor [weak self] in
            for item in entries where item.kind == .music || item.kind == .video || item.kind == .photos {
                guard !Task.isCancelled,let self,self.localPresentationVisible,
                      self.current?.kind != .video,self.current?.kind != .streams else{return}
                // Yield completely while viewing photos or running a slideshow so full-photo decodes have zero contention.
                while !Task.isCancelled && (self.slideshowRunning || self.current?.kind == .photos || self.photoKeyboardBusy || self.photoFullBusy){
                    try? await Task.sleep(nanoseconds:350_000_000)
                }
                guard !Task.isCancelled else{return}
                _=await OMPMediaThumbnail.prepare(item,knownFacts:facts[item.id],background:true)
                try? await Task.sleep(nanoseconds:15_000_000)
            }
            if !Task.isCancelled{self?.warmupTask=nil}
        }
    }
    func clearFolders() {
        startupLibraryRefreshPending=false;startupLibraryExternalPending=false
        warmupTask?.cancel();warmupTask=nil;indexedFacts=[:]
        libraryMetadataTask?.cancel()
        scanGeneration=UUID(); scanning=false; folderPaths=[]; library=[]
        UserDefaults.standard.set([String](),forKey:"media.scanFolders")
    }
    func toggleFavorite(_ item: MediaEntry) {
        if favorites.contains(item.id){favorites.remove(item.id)}else{favorites.insert(item.id)}
        UserDefaults.standard.set(Array(favorites),forKey:"media.favorites")
    }
    func setPlaybackList(_ source:[MediaEntry],for item:MediaEntry,mixed:Bool=false) {
        if item.kind == .photos{preserveMusicForPhotos()}
        var seen=Set<String>()
        explicitPlaybackList=true
        mixedPlaylist=mixed
        var next=source.filter{(mixed || $0.kind==item.kind) && seen.insert($0.id).inserted}
        if !seen.contains(item.id){next.insert(item,at:0)}
        // Publish the complete ordered list once; preserve shuffle reset
        // even when selecting within the same explicit playback context.
        if playbackList != next{playbackList=next}
        playedBack=[];playedForward=[]
    }
    var musicPlaybackList:[MediaEntry] {
        if let cache=musicListCache,cache.revision==libraryRevision,cache.playbackRevision==playbackRevision,cache.current==current{return cache.rows}
        let rows:[MediaEntry]
        if let current,current.kind == .music{rows=navigationList(current).filter{$0.kind == .music}}
        else{rows=playbackList.filter{$0.kind == .music}}
        musicListCache=(libraryRevision,playbackRevision,current,rows)
        return rows
    }
    func inPlaybackList(_ item:MediaEntry)->Bool{playbackList.contains{$0.id==item.id} || items.contains{$0.id==item.id} || (!explicitPlaybackList && current.map{navigationList($0).contains{$0.id==item.id}} == true)}
    func addToPlaybackList(_ item:MediaEntry){
        if !explicitPlaybackList,let current{playbackList=navigationList(current);mixedPlaylist=false}
        explicitPlaybackList=true
        if !playbackList.contains(where:{$0.id==item.id}){playbackList.append(item)}
        enqueue([item]);status="Added to playlist"
    }
    func playFromList(_ item:MediaEntry){addToPlaybackList(item);transitionTrack(item)}
    func removeFromPlaybackList(_ item:MediaEntry){
        cancelTrackTransition()
        if !explicitPlaybackList,let current{playbackList=navigationList(current);mixedPlaylist=false}
        explicitPlaybackList=true
        playbackList.removeAll{$0.id==item.id};items.removeAll{$0.id==item.id}
        playedBack.removeAll{$0.id==item.id};playedForward.removeAll{$0.id==item.id}
        status="Removed from playlist"
    }
    @MainActor func refreshEditedPhoto(_ item:MediaEntry){
        photoDecodeCache.removeObject(forKey:item.id as NSString)
        photoNativeCache.removeObject(forKey:item.id as NSString)
        OMPMediaThumbnail.invalidate(item.id)
        bumpArtworkRevision(item.id)
        if current?.id==item.id{load(item)}
        rescan()
    }
    func copyMediaFile(_ item:MediaEntry){
        guard item.url.isFileURL,FileManager.default.fileExists(atPath:item.url.path) else{status=I18n.text("File unavailable");return}
        let board=NSPasteboard.general;board.clearContents()
        status=I18n.text(board.writeObjects([item.url as NSURL]) ? "File copied":"Cannot copy file")
    }
    func copyPhotoToClipboard(_ item:MediaEntry){
        guard item.kind == .photos,item.url.isFileURL else{return}
        let url=item.url
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let image=Self.decodedPhoto(url,maxPixel:nil)
            let data=image?.tiffRepresentation
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                guard let data else{self.status=I18n.text("Cannot open image");return}
                let pasteboard=NSPasteboard.general;pasteboard.clearContents()
                self.status=I18n.text(pasteboard.setData(data,forType:.tiff) ? "Image copied":"Cannot copy image")
            }
        }
    }
    func openPhotoCaptureLocation(_ item:MediaEntry){
        guard item.kind == .photos,item.url.isFileURL else{return}
        let url=item.url
        DispatchQueue.global(qos:.userInitiated).async{
            var coordinates:String?
            if let source=CGImageSourceCreateWithURL(url as CFURL,nil),
               let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
               let gps=properties[kCGImagePropertyGPSDictionary as String] as? [String:Any],
               let latitude=(gps[kCGImagePropertyGPSLatitude as String] as? NSNumber)?.doubleValue,
               let longitude=(gps[kCGImagePropertyGPSLongitude as String] as? NSNumber)?.doubleValue {
                let latRef=(gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased()
                let lonRef=(gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased()
                let lat=latRef=="S" ? -abs(latitude):latRef=="N" ? abs(latitude):latitude
                let lon=lonRef=="W" ? -abs(longitude):lonRef=="E" ? abs(longitude):longitude
                if lat.isFinite,lon.isFinite,abs(lat)<=90,abs(lon)<=180{
                    coordinates=String(format:"%.7f,%.7f",locale:Locale(identifier:"en_US_POSIX"),lat,lon)
                }
            }
            DispatchQueue.main.async{
                guard let coordinates else{
                    let alert=NSAlert();alert.messageText=I18n.text("No capture location");alert.informativeText=I18n.text("This photo does not contain readable GPS coordinates.");alert.addButton(withTitle:I18n.text("Done"));alert.runModal();return
                }
                var maps=URLComponents(string:"https://maps.apple.com/")
                maps?.queryItems=[URLQueryItem(name:"ll",value:coordinates),URLQueryItem(name:"q",value:coordinates)]
                if let url=maps?.url{NSWorkspace.shared.open(url)}
            }
        }
    }
    func shareMediaFile(_ item:MediaEntry){
        guard item.url.isFileURL,FileManager.default.fileExists(atPath:item.url.path) else{return}
        // Defer until the context menu has closed before presenting the picker.
        DispatchQueue.main.async{[weak self] in
            guard let self,let view=(NSApp.keyWindow ?? NSApp.mainWindow)?.contentView else{return}
            let picker=NSSharingServicePicker(items:[item.url])
            self.fileSharePicker=picker
            let point=view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero,from:nil)
            let anchor=view.bounds.contains(point) ? point:NSPoint(x:view.bounds.midX,y:view.bounds.midY)
            picker.show(relativeTo:NSRect(origin:anchor,size:NSSize(width:1,height:1)),of:view,preferredEdge:.minY)
        }
    }
    func revealSong(_ item:MediaEntry){
        guard item.url.isFileURL,FileManager.default.fileExists(atPath:item.url.path) else{return}
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
    func trashSong(_ item:MediaEntry){
        guard item.url.isFileURL,FileManager.default.fileExists(atPath:item.url.path) else{return}
        let alert=NSAlert();alert.messageText=I18n.text("Delete file from device");alert.informativeText=item.url.path+"\n\n"+I18n.text("Move this file to the Trash?");alert.alertStyle = .warning
        alert.addButton(withTitle:I18n.text("Move to Trash"));alert.addButton(withTitle:I18n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else{return}
        cancelTrackTransition()
        if current?.id==item.id{stop()}
        if photoMusic?.id==item.id{stopPhotoMusic()}
        do{
            try FileManager.default.trashItem(at:item.url,resultingItemURL:nil)
            for id in savedPlaylists.map(\.id){removeSavedEntry(id,item)}
            removeFromPlaybackList(item);library.removeAll{$0.id==item.id};history.removeAll{$0.id==item.id};savedHistory.removeAll{$0.id==item.id}
            favorites.remove(item.id);metadataOverrides.removeValue(forKey:item.id);resumePositions.removeValue(forKey:item.id)
            UserDefaults.standard.set(Array(favorites),forKey:"media.favorites");UserDefaults.standard.set(metadataOverrides,forKey:"media.metadataOverrides");persistResumePositions()
            persistHistory()
            rescan()
        }catch{status=error.localizedDescription}
    }
    func artworkRevision(_ id:String)->Int{artRevisions[id] ?? 0}
    @MainActor func rememberArtwork(_ image:NSImage,_ item:MediaEntry){
        guard !OMPSongArt.hasManual(item.id) else{return}
        OMPSongArt.save(image,item.id);OMPMediaThumbnail.rememberSongArtwork(image,id:item.id)
        if var info=warmMusicInfo[item.id]{info.cover=image;cacheWarmMusic(info,id:item.id)}
        bumpArtworkRevision(item.id,notifyPlayer:current?.id==item.id || photoMusic?.id==item.id)
        if current?.id==item.id{if cover !== image{cover=image};musicArtworkPending=false}
    }
    @MainActor func setManualArtwork(_ image:NSImage,_ item:MediaEntry)throws{
        try OMPSongArt.saveManual(image,item.id)
        OMPMediaThumbnail.rememberSongArtwork(image,id:item.id)
        bumpArtworkRevision(item.id)
        if var info=warmMusicInfo[item.id]{info.cover=image;cacheWarmMusic(info,id:item.id)}
        if current?.id==item.id{cover=image}
    }
    @MainActor func rememberArtistArtwork(_ image:NSImage,_ item:MediaEntry){
        // Do not persist a portrait as an exact song cover; retry exact art later.
        guard OMPSongArt.load(item.id)==nil else{return}
        OMPSongArt.saveFallback(image,item.id)
        OMPMediaThumbnail.rememberSongArtwork(image,id:item.id)
        bumpArtworkRevision(item.id,notifyPlayer:current?.id==item.id || photoMusic?.id==item.id)
        if current?.id==item.id,cover==nil{cover=image;musicArtworkPending=false}
    }
    // Return only a Bool across actors. Bulk cache probes must not decode
    // artwork on the presentation actor; preserve the exact load test.
    static func probeLibraryArtwork(_ id:String) async -> Bool{
        await Task.detached(priority:.utility){
            autoreleasepool{OMPSongArt.hasLoadableArtwork(id)}
        }.value
    }
    func scheduleLibraryMetadata(){
        guard localPresentationVisible,current?.kind != .video,current?.kind != .streams,onlineMetadata,libraryMetadataTask==nil,!OMPLaunchFlags.ci else{return}
        nextLibraryMetadataCheck=Date().addingTimeInterval(60)
        let checkTime=Date()
        let candidates=library.filter{item in item.kind == .music && item.url.isFileURL && (metadataAttempts[item.id].map{checkTime.timeIntervalSince($0)>3600} ?? true)}
        guard !candidates.isEmpty else{return}
        libraryMetadataTask=Task(priority:.utility) { @MainActor [weak self] in
            guard let self else{return}
            defer{self.libraryMetadataTask=nil}
            for item in candidates {
                guard await OMPScrollActivity.idle(),!Task.isCancelled,self.onlineMetadata else{return}
                // Do not record a completed attempt for deferred items.
                // The next ordinary library sweep can fill any missing tags.
                if self.hasPriorityMusicWork(item.id){continue}
                var hasArtwork=await Self.probeLibraryArtwork(item.id)
                guard !Task.isCancelled,self.localPresentationVisible,self.onlineMetadata else{return}
                if self.hasPriorityMusicWork(item.id){continue}
                if hasArtwork && self.savedSong(item.id) != nil && (self.selectedLyrics[item.id] != nil || self.automaticLyrics[item.id] != nil) {
                    // Completed items share the same bounded recheck interval
                    // as other attempts; unhide must not decode them all again.
                    self.metadataAttempts[item.id]=Date()
                    // Avoid a tight chain of filesystem probes and main-actor
                    // resumptions while music is playing. Completed entries
                    // still get validated, and missing metadata retains its
                    // existing lookup path. Idle scans keep their old speed.
                    if self.playing && !UserDefaults.standard.bool(forKey:"media.metadata.legacyCompletedScanCadence"){
                        try? await Task.sleep(nanoseconds:100_000_000)
                    }
                    continue
                }
                let asset=AVURLAsset(url:item.url)
                let tags=(try? await asset.load(.commonMetadata)) ?? []
                var title=EnrichmentTools.cleanTitle(item.url),artist="",album=""
                var embedded:NSImage?
                for tag in tags{
                    if tag.commonKey == .commonKeyTitle,let value=try? await tag.load(.stringValue),!value.isEmpty{title=value}
                    if tag.commonKey == .commonKeyArtist{artist=(try? await tag.load(.stringValue)) ?? ""}
                    if tag.commonKey == .commonKeyAlbumName{album=(try? await tag.load(.stringValue)) ?? ""}
                    if !hasArtwork,tag.commonKey == .commonKeyArtwork,let data=try? await tag.load(.dataValue){embedded=NSImage(data:data)}
                }
                guard !Task.isCancelled,self.onlineMetadata else{return}
                title=EnrichmentTools.repairMetadata(title);artist=EnrichmentTools.repairMetadata(artist)
                if let saved=self.savedSong(item.id),saved.count==2{title=saved[0];artist=saved[1]}
                let duration=(try? await asset.load(.duration))?.seconds ?? 0
                guard !Task.isCancelled,self.localPresentationVisible,self.onlineMetadata else{return}
                if self.hasPriorityMusicWork(item.id){continue}
                if artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,self.metadataOverrides[item.id]==nil,
                   let pair=await OMPCoverLookup.resolveFilenameIdentity(title:title,filename:item.name,duration:duration),
                   pair.count>=2,!Task.isCancelled,self.onlineMetadata,!self.hasPriorityMusicWork(item.id){
                    title=pair[0];artist=pair[1];self.rememberSong(item,pair)
                }
                guard !Task.isCancelled,self.localPresentationVisible,self.onlineMetadata,!self.hasPriorityMusicWork(item.id) else{continue}
                if !hasArtwork {
                    if let embedded{self.rememberArtwork(embedded,item)}
                    else if let side=EnrichmentTools.sidecars(item.url,extensions:["jpg","jpeg","png"]).first,let image=NSImage(contentsOf:side){self.rememberArtwork(image,item)}
                    else if let art=await OMPCoverLookup.find(title:title,artist:artist,filename:item.name,duration:duration),!Task.isCancelled,self.onlineMetadata{if await OMPScrollActivity.idle(),self.onlineMetadata{self.rememberArtwork(art,item)}}
                    hasArtwork=await Self.probeLibraryArtwork(item.id)
                }
                guard !Task.isCancelled,self.localPresentationVisible,self.onlineMetadata else{return}
                // Reuse an identical successful lyric query within this item.
                // If canonical metadata changed, keep the original second lookup.
                var previousLyricRow:[String:Any]?
                let lookupTitle=title,lookupArtist=artist
                if self.metadataOverrides[item.id]==nil,self.resolvedSongs[item.id]==nil {
                    previousLyricRow=await EnrichmentTools.findLyrics(title:title,filename:item.name,artist:artist,album:album,duration:duration)
                    if let row=previousLyricRow,
                       let pair=EnrichmentTools.canonicalSong(title:title,filename:item.name,artist:artist,duration:duration,row:row),pair.count>=2,!Task.isCancelled,self.onlineMetadata{
                        title=pair[0];artist=pair[1];if await OMPScrollActivity.idle(),self.onlineMetadata{self.rememberSong(item,pair)}
                    }
                }
                if self.selectedLyrics[item.id]==nil,self.automaticLyrics[item.id]==nil,
                   !Task.isCancelled,self.onlineMetadata{
                    let lyricRow:[String:Any]?
                    if title==lookupTitle,artist==lookupArtist,let previousLyricRow{lyricRow=previousLyricRow}
                    else{lyricRow=await EnrichmentTools.findLyrics(title:title,filename:item.name,artist:artist,album:album,duration:duration)}
                    if let row=lyricRow,
                       EnrichmentTools.canonicalSong(title:title,filename:item.name,artist:artist,duration:duration,row:row) != nil,
                       let result=OMPManualLyric(row:row),!Task.isCancelled,self.onlineMetadata{
                        let ts=EnrichmentTools.titleSimilarity(EnrichmentTools.songTitles(title,item.name,artist),result.title)
                        let ars=EnrichmentTools.artistSimilarity(artist,result.artist)
                        if result.hasTiming && EnrichmentTools.durationCompatible(duration,result.duration,title:ts,artist:ars){
                            self.storeAutomaticLyrics(result,item:item,timed:true)
                        }else if !result.plain.isEmpty{self.storeAutomaticLyrics(result,item:item,timed:false)}
                    }
                }
                if !hasArtwork,!Task.isCancelled,self.onlineMetadata{
                    if let embedded{self.rememberArtwork(embedded,item)}
                    else if let art=await OMPCoverLookup.find(title:title,artist:artist,filename:item.name,duration:duration),!Task.isCancelled,self.onlineMetadata{if await OMPScrollActivity.idle(),self.onlineMetadata{self.rememberArtwork(art,item)}}
                    hasArtwork=await Self.probeLibraryArtwork(item.id)
                }
                if !hasArtwork,!Task.isCancelled,self.localPresentationVisible,self.onlineMetadata,let image=await OMPCoverLookup.artistFallback(artist),!Task.isCancelled,self.onlineMetadata{if await OMPScrollActivity.idle(),self.onlineMetadata{self.rememberArtistArtwork(image,item)}}
                guard !Task.isCancelled else{return}
                self.metadataAttempts[item.id]=Date()
                try? await Task.sleep(nanoseconds:1_500_000_000)
            }
        }
    }
    func savedSong(_ id:String)->[String]?{metadataOverrides[id] ?? resolvedSongs[id]}
    func rememberSong(_ item:MediaEntry,_ pair:[String]){
        guard metadataOverrides[item.id]==nil,pair.count==2,!pair[0].isEmpty else{return}
        if resolvedSongs[item.id] != pair {
            resolvedSongs[item.id]=pair
            let snapshot=resolvedSongs
            resolvedSongPersistence.async{UserDefaults.standard.set(snapshot,forKey:"media.resolvedSongs")}
        }
        if current?.id==item.id{
            if trackTitle != pair[0]{trackTitle=pair[0]}
            if artist != pair[1]{artist=pair[1]}
        }
    }
    // Filename normalization is pure for a given input. Reuse it across
    // sorting, search and lazy cells; live/edited metadata always takes priority.
    func songDisplay(_ item:MediaEntry)->String{
        if current?.id==item.id,!trackTitle.isEmpty{return trackTitle}
        if let title=savedSong(item.id)?.first ?? warmMusicInfo[item.id]?.title{return title}
        if let title=fallbackSongTitles[item.name]{return title}
        let title=EnrichmentTools.songTitle(item.name)
        if fallbackSongTitles.count>=8192{fallbackSongTitles.removeAll(keepingCapacity:true)}
        fallbackSongTitles[item.name]=title
        return title
    }
}
