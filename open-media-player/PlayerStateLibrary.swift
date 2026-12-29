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
    static func readStreamMask(_ key:String)->[String:Set<String>]{
        guard let data=UserDefaults.standard.data(forKey:key) else{return [:]}
        return (try? JSONDecoder().decode([String:Set<String>].self,from:data)) ?? [:]
    }
    func saveStreamMasks(){
        if let data=try? JSONEncoder().encode(disabledStreamGroups){UserDefaults.standard.set(data,forKey:"media.disabledStreamGroups.v1")}
        if let data=try? JSONEncoder().encode(disabledStreamChannels){UserDefaults.standard.set(data,forKey:"media.disabledStreamChannels.v1")}
    }
    func groupEnabled(_ source:String,_ group:String)->Bool{!(disabledStreamGroups[source]?.contains(group) ?? false)}
    func channelEnabled(_ source:String,_ channel:String)->Bool{!(disabledStreamChannels[source]?.contains(channel) ?? false)}
    func setStreamChild(_ source:String,_ key:String,_ enabled:Bool,group:Bool){
        guard streamSources.contains(where:{$0.id==source}) else{return}
        if group{var mask=disabledStreamGroups[source] ?? [];if enabled{mask.remove(key)}else{mask.insert(key)};disabledStreamGroups[source]=mask}
        else{var mask=disabledStreamChannels[source] ?? [];if enabled{mask.remove(key)}else{mask.insert(key)};disabledStreamChannels[source]=mask}
        saveStreamMasks();rebuildSourceVisibility();enforceStreamVisibility()
    }
    func enforceStreamVisibility(){
        if let current,current.kind == .streams,!sourceVisibility.allows(current){stop()}
        cancelTrackTransition()
        playedBack.removeAll{!sourceVisibility.allows($0)}
        playedForward.removeAll{!sourceVisibility.allows($0)}
    }
    // The source masks are rebuilt together with this cache. Reuse the
    // filtered source snapshots across repeated library/manager body reads.
    var enabledStreamSources:[OMPStreamSource]{
        if let cached=enabledStreamSourceCache{return cached}
        let rows=streamSources.filter{sourceEnabled($0.id)}.map{source in
            var copy=source;copy.entries=OMPSourceVisibility.entries(source,groups:disabledStreamGroups,channels:disabledStreamChannels);return copy
        }
        enabledStreamSourceCache=rows
        return rows
    }
    func sourceEnabled(_ id:String)->Bool{!disabledSourceIDs.contains(id)}
    func rebuildSourceVisibility(){enabledStreamSourceCache=nil;sourceVisibility=OMPSourceVisibility(sources:streamSources,disabled:disabledSourceIDs,groups:disabledStreamGroups,channels:disabledStreamChannels);libraryRevision &+= 1}
    func setSourceEnabled(_ id:String,_ enabled:Bool){
        guard streamSources.contains(where:{$0.id==id}),sourceEnabled(id) != enabled else{return}
        if enabled{disabledSourceIDs.remove(id)}else{disabledSourceIDs.insert(id)}
        UserDefaults.standard.set(Array(disabledSourceIDs),forKey:"media.disabledSourceIDs.v1")
        rebuildSourceVisibility()
        if !enabled{enforceStreamVisibility()}
    }
    @discardableResult func createSavedPlaylist(_ name:String,entries:[MediaEntry]=[])->UUID{
        let list=OMPSavedPlaylist(name:name,entries:OMPPlaylistTools.unique(entries.filter{$0.kind != .playlists}))
        savedPlaylists.append(list);return list.id
    }
    func renameSavedPlaylist(_ id:UUID,_ name:String){if let i=savedPlaylists.firstIndex(where:{$0.id==id}){savedPlaylists[i].name=name}}
    func deleteSavedPlaylist(_ id:UUID){savedPlaylists.removeAll{$0.id==id}}
    func appendSavedPlaylist(_ id:UUID,_ entries:[MediaEntry]){
        guard let i=savedPlaylists.firstIndex(where:{$0.id==id}) else{return}
        savedPlaylists[i].entries=OMPPlaylistTools.unique(savedPlaylists[i].entries+entries.filter{$0.kind != .playlists})
    }
    func removeSavedEntry(_ id:UUID,_ item:MediaEntry){
        if let i=savedPlaylists.firstIndex(where:{$0.id==id}){savedPlaylists[i].entries.removeAll{$0.id==item.id}}
    }
    func moveSavedEntry(_ id:UUID,_ item:MediaEntry,_ delta:Int){
        guard let i=savedPlaylists.firstIndex(where:{$0.id==id}),let from=savedPlaylists[i].entries.firstIndex(where:{$0.id==item.id}),savedPlaylists[i].entries.indices.contains(from+delta) else{return}
        var rows=savedPlaylists[i].entries;rows.swapAt(from,from+delta);savedPlaylists[i].entries=rows
    }
    func renameSource(_ id:String,_ name:String){
        guard let i=streamSources.firstIndex(where:{$0.id==id}) else{return}
        streamSources[i].customName=name;persistSources()
    }
    func removeSourceEntry(_ sourceID:String,_ item:MediaEntry){
        guard let i=streamSources.firstIndex(where:{$0.id==sourceID}) else{return}
        streamSources[i].entries.removeAll{$0.id==item.id}
        removeOrphanedStreams(Set([item.id]));persistSources()
    }
    func moveSourceEntry(_ sourceID:String,_ item:MediaEntry,_ delta:Int){
        guard let i=streamSources.firstIndex(where:{$0.id==sourceID}),let from=streamSources[i].entries.firstIndex(where:{$0.id==item.id}),streamSources[i].entries.indices.contains(from+delta) else{return}
        var rows=streamSources[i].entries;rows.swapAt(from,from+delta);streamSources[i].entries=rows;persistSources()
    }
    func exportPlaylist(_ entries:[MediaEntry]){
        let panel=NSSavePanel();panel.nameFieldStringValue="playlist.m3u8";panel.allowedContentTypes=[UTType(filenameExtension:"m3u8") ?? .plainText]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{try OMPPlaylistTools.export(entries).write(to:url,atomically:true,encoding:.utf8)}
        catch{status=error.localizedDescription}
    }
    func sourceAccepted(_ item:MediaEntry)->Bool{streamSources.contains{source in source.entries.contains{$0.id==item.id}}}
    func consentToSource()->Bool{
        let alert=NSAlert()
        alert.messageText=I18n.text("IPTV / M3U usage terms")
        alert.informativeText=I18n.text("Only import streams and playlists you have permission to use. You are responsible for checking copyright and provider terms. This app does not supply channels or bypass access restrictions.")
        alert.addButton(withTitle:I18n.text("Accept and import"))
        alert.addButton(withTitle:I18n.text("Cancel"))
        alert.showsSuppressionButton=true
        alert.suppressionButton?.title=I18n.text("I agree to the usage terms")
        alert.suppressionButton?.state = .off
        let toggle=OMPConsentToggle()
        toggle.accept=alert.buttons.first
        toggle.accept?.isEnabled=false
        alert.suppressionButton?.target=toggle
        alert.suppressionButton?.action=#selector(OMPConsentToggle.changed(_:))
        let result=withExtendedLifetime(toggle){alert.runModal()}
        return result == .alertFirstButtonReturn && alert.suppressionButton?.state == .on
    }
    func storeSource(_ url:URL,entries:[MediaEntry],remoteManifest:Bool?=nil){
        let old=Set(streamSources.first(where:{$0.id==url.absoluteString})?.entries.map(\.id) ?? [])
        let name=streamSources.first(where:{$0.id==url.absoluteString})?.customName
        let source=OMPStreamSource(url:url,entries:entries,customName:name,remoteManifest:remoteManifest)
        if let index=streamSources.firstIndex(where:{$0.id==url.absoluteString}){streamSources[index]=source}else{streamSources.append(source)}
        streamImportRevision &+= 1
        removeOrphanedStreams(old)
        let replacement=Dictionary(entries.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        items=items.map{replacement[$0.id] ?? $0}
        enqueue(entries)
        persistSources()
    }
    func persistSources(){if let data=try? JSONEncoder().encode(streamSources){UserDefaults.standard.set(data,forKey:"media.streamSources.v1")}}
    func removeOrphanedStreams(_ ids:Set<String>){
        let remaining=Set(streamSources.flatMap{$0.entries.map(\.id)})
        let removed=ids.subtracting(remaining)
        guard !removed.isEmpty else{return}
        if let current,removed.contains(current.id){stop()}
        items.removeAll{removed.contains($0.id)}
        playbackList.removeAll{removed.contains($0.id)}
        playedBack.removeAll{removed.contains($0.id)}
        playedForward.removeAll{removed.contains($0.id)}
        history.removeAll{removed.contains($0.id)}
        savedHistory.removeAll{removed.contains($0.id)}
        persistHistory()
    }
    func removeStreamSource(_ source:OMPStreamSource){
        guard !importingStream else{return}
        let alert=NSAlert();alert.messageText=I18n.text("Remove source?");alert.informativeText=I18n.text("Remove the saved source and its exclusive channels. Original files are not deleted.")
        alert.addButton(withTitle:I18n.text("Remove source"));alert.addButton(withTitle:I18n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else{return}
        disabledSourceIDs.remove(source.id);UserDefaults.standard.set(Array(disabledSourceIDs),forKey:"media.disabledSourceIDs.v1")
        disabledStreamGroups.removeValue(forKey:source.id);disabledStreamChannels.removeValue(forKey:source.id);saveStreamMasks()
        streamSources.removeAll{$0.id==source.id};removeOrphanedStreams(Set(source.entries.map(\.id)));persistSources()
    }
    func chooseStreamFiles(){
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        panel.allowedContentTypes=[UTType(filenameExtension:"m3u"),UTType(filenameExtension:"m3u8")].compactMap{$0}
        guard panel.runModal() == .OK else{return}
        add(panel.urls,playFirst:false)
    }
    // Local, bounded implicit-feedback model. A view/open is positive evidence, not a rating.
    func habitWeight(_ row:Habit,now:Double)->Double{
        exp(-max(0,now-row.last)/(30*86400))*row.count
    }
    func noteHabit(_ item:MediaEntry){
        guard !OMPLaunchFlags.ci,item.url.isFileURL else{return}
        let now=Date().timeIntervalSince1970
        var row=habits[item.id] ?? Habit()
        if now-row.last<30{return}
        let decay=exp(-max(0,now-row.last)/(30*86400))
        row.count=min(100,habitWeight(row,now:now)+1)
        row.hours=row.hours.mapValues{$0*decay}
        let slot=Calendar.current.component(.hour,from:Date())/6
        row.hours[slot,default:0]+=1;row.last=now;habits[item.id]=row
        if habits.count>2000{habits=Dictionary(uniqueKeysWithValues:habits.sorted{$0.value.last>$1.value.last}.prefix(2000).map{($0.key,$0.value)})}
        let snapshot=habits
        activityPersistence.async{
            if let data=try? JSONEncoder().encode(snapshot){UserDefaults.standard.set(data,forKey:"media.localHabits.v1")}
        }
        recommendationRevision &+= 1
    }
    func resetLocalHabits(){
        habits.removeAll()
        activityPersistence.sync{UserDefaults.standard.removeObject(forKey:"media.localHabits.v1")}
        recommendationRevision &+= 1
    }
    func recommendationScores(_ candidates:[MediaEntry])->[String:Double]{
        let now=Date().timeIntervalSince1970,slot=Calendar.current.component(.hour,from:Date())/6
        var known=[String:MediaEntry]()
        for item in library+items+savedHistory+history+candidates{known[item.id]=item}
        var folder=[String:Double](),artist=[String:Double](),kind=[String:Double](),personal=[String:Double]()
        func features(_ item:MediaEntry)->(String,String,String){
            (item.url.isFileURL ? item.url.deletingLastPathComponent().path:"",item.kind == .music ? songArtist(item).trimmingCharacters(in:.whitespacesAndNewlines).lowercased():"",item.kind.rawValue)
        }
        var recent=[String:Double]()
        for (i,item) in savedHistory.enumerated(){recent[item.id]=1.0/Double(1+i)}
        for item in known.values{
            let row=habits[item.id]
            let count=row.map{habitWeight($0,now:now)} ?? (recent[item.id] ?? 0)
            let favorite=favorites.contains(item.id) ? 4.0:0
            let time=row.map{($0.hours[slot] ?? 0)*exp(-max(0,now-$0.last)/(30*86400))} ?? 0
            let evidence=count+favorite
            personal[item.id]=evidence+0.5*time
            let (f,a,k)=features(item)
            if !f.isEmpty{folder[f,default:0]+=evidence};if !a.isEmpty{artist[a,default:0]+=evidence};kind[k,default:0]+=evidence
        }
        // Dirichlet-smoothed predictive weights, blended across independent feature groups.
        let total=personal.values.reduce(0,+),n=Double(max(1,known.count))
        let ft=folder.values.reduce(0,+)+Double(max(1,folder.count)),at=artist.values.reduce(0,+)+Double(max(1,artist.count)),kt=kind.values.reduce(0,+)+Double(max(1,kind.count))
        var scores=[String:Double]()
        for item in candidates{
            let (f,a,k)=features(item)
            scores[item.id]=0.65*(1+(personal[item.id] ?? 0))/(n+total)+0.15*(1+(folder[f] ?? 0))/ft+0.15*(1+(artist[a] ?? 0))/at+0.05*(1+(kind[k] ?? 0))/kt
        }
        return scores
    }
    func recommendedMedia(kind:MediaKind?=nil,excluding:Set<String>=[])->[MediaEntry]{
        let rows=OMPPlaylistTools.unique(library+items+enabledStreamSources.flatMap{$0.entries}).filter{
            $0.kind != .playlists && $0.id != current?.id && isVisibleInLibrary($0)
        }
        let scores=recommendationScores(rows)
        let recent=Set((history+savedHistory).prefix(4).map(\.id))
        let ordered=rows.sorted{a,b in
            let lhs=(scores[a.id] ?? 0)*(recent.contains(a.id) ? 0.42:1)
            let rhs=(scores[b.id] ?? 0)*(recent.contains(b.id) ? 0.42:1)
            return abs(lhs-rhs)>1e-12 ? lhs>rhs:a.id<b.id
        }
        return Array(ordered.filter{(kind==nil || $0.kind==kind) && !excluding.contains($0.id) && (!$0.url.isFileURL || FileManager.default.fileExists(atPath:$0.url.path))}.prefix(12))
    }
    func persistResumePositions(asynchronously:Bool=false){
        let snapshot=resumePositions
        let write={UserDefaults.standard.set(snapshot,forKey:"media.resumePositions")}
        if asynchronously{resumePersistence.async(execute:write)}
        else{resumePersistence.sync(execute:write)}
    }
    func setStartupVideo(_ item:MediaEntry?){
        if let item,LibraryTools.canPinStartupVideo(item),let data=try? JSONEncoder().encode(item){
            startupVideo=item;UserDefaults.standard.set(data,forKey:"media.startupVideo.v1")
        }else if item==nil{
            startupVideo=nil;UserDefaults.standard.removeObject(forKey:"media.startupVideo.v1")
        }
    }
    func restorePinnedStartupVideo()->Bool{
        guard !startupRestored,current==nil,!OMPLaunchFlags.ci,
              let item=startupVideo,FileManager.default.fileExists(atPath:item.url.path) else{return false}
        startupRestored=true
        setPlaybackList([item],for:item);enqueue([item]);load(item);pendingResume=nil
        return true
    }
    var startupRestoreReserved:Bool{startupRestored}
    static func shouldPrioritizeColdDocumentAfterRestore(firstExternal:Bool,pausedRestoreCurrent:Bool,elapsed:TimeInterval)->Bool{
        firstExternal && pausedRestoreCurrent && elapsed>=0 && elapsed<8
    }
    static func shouldWaitForExternalFolderScan(initialVideo:Bool,outputReady:Bool,elapsed:TimeInterval,cancelled:Bool)->Bool{
        initialVideo && !outputReady && !cancelled && elapsed < 0.4
    }
    func clearExternalFolder(){
        externalFolderScan?.cancel();externalFolderScan=nil
        if !externalFolderEntries.isEmpty{externalFolderEntries=[]}
    }
    var nowPlayingEntries:[MediaEntry]{
        if let current,externalFolderEntries.contains(where:{$0.id==current.id}){return externalFolderEntries}
        return items
    }
    func reserveExternalOpen(){
        startupRestored=true
        if startupLibraryRefreshPending{startupLibraryExternalPending=true}
    }
    @MainActor func openExternalFiles(_ urls:[URL]){
        defer{startupLibraryExternalPending=false}
        let openBegin=ProcessInfo.processInfo.systemUptime
        recordStartupElapsed("startup_external_open_elapsed_ms")
        let files=OMPExternalOpen.files(urls)
        guard !files.isEmpty else{return}
        // Explicit Finder requests take precedence over pinned media, slideshow and last session.
        startupRestored=true
        startupNativeRefresh=nil
        stopSlideshow()
        clearExternalFolder()
        guard let firstURL=files.first,MediaKind.classify(firstURL) != .playlists else{
            add(files,playFirst:true);externalOpenRevision &+= 1;return
        }
        let selected=files.filter{MediaKind.classify($0) != .playlists}.map{MediaEntry(url:$0)}
        guard let first=selected.first else{return}
        let measure=externalOpenRevision==0 && first.kind == .video && OMPBenchmark.directory != nil
        if measure{benchmarkExternalOpenStart=openBegin}
        defer{if measure{benchmarkStartupPhases["external_open_sync_ms"]=(ProcessInfo.processInfo.systemUptime-openBegin)*1000}}
        externalFolderEntries=selected
        setPlaybackList(selected,for:first)
        enqueue(selected)
        // A late Finder event must not lose the cold-video policy merely
        // because automatic restoration briefly loaded a paused old video.
        let prioritizeDocument=first.kind == .video && first.url.isFileURL && !casting &&
            Self.shouldPrioritizeColdDocumentAfterRestore(firstExternal:externalOpenRevision==0,
                pausedRestoreCurrent:startupPausedRestoreGeneration==playbackGeneration,
                elapsed:openBegin-startupVideoPriorityCreatedAt)
        startupPausedRestoreGeneration=nil
        if prioritizeDocument{cancelTrackTransition();loadNow(first,coldDocumentAfterPausedRestore:true)}
        else{load(first)}
        if externalOpenRevision==0,first.kind == .video,first.url.isFileURL,
           current?.id==first.id,pendingResume==nil,!useFrameOutput,!casting{
            if Self.fieldTraceEnabled && ProcessInfo.processInfo.arguments.contains("--omp-field-disable-startup-refresh"){
                noteStartupNativeRefresh("diagnostic_disabled")
            }else{
                startupNativeRefresh=OMPStartupNativeRefresh(generation:playbackGeneration,deadline:openBegin+6)
                noteStartupNativeRefresh("armed")
            }
        }else if externalOpenRevision != 0{noteStartupNativeRefresh("not_first_external")}
        else if pendingResume != nil{noteStartupNativeRefresh("resume_pending")}
        else{noteStartupNativeRefresh("ineligible_external")}
        let initialVideoScan=externalOpenRevision==0 && first.kind == .video && !legacyEagerExternalFolderScan
        externalOpenRevision &+= 1
        externalFolderScan=Task{@MainActor [weak self] in
            // Enumerating siblings and publishing a larger queue can compete
            // with the first video output. Selected files already play now.
            // Wait only for the first external video, with a bounded fallback;
            // never delay a later open, non-video or an already ready output.
            let scanWaitBegin=ProcessInfo.processInfo.systemUptime
            while Self.shouldWaitForExternalFolderScan(initialVideo:initialVideoScan && self?.current?.kind == .video,outputReady:self?.videoOutputReady ?? true,elapsed:ProcessInfo.processInfo.systemUptime-scanWaitBegin,cancelled:Task.isCancelled){
                do{try await Task.sleep(nanoseconds:25_000_000)}catch{return}
            }
            if initialVideoScan{
                guard let self,await self.waitForStartupVideoPriority(settleDelay:0.9) else{return}
            }
            guard !Task.isCancelled,self != nil else{return}
            let scan=Task.detached(priority:.utility){ () -> [MediaEntry] in
                var entries:[MediaEntry]=[]
                for url in OMPExternalOpen.siblings(files){
                    guard !Task.isCancelled else{return []}
                    entries.append(MediaEntry(url:url))
                }
                return entries
            }
            let rows=await withTaskCancellationHandler {
                await scan.value
            } onCancel: {
                scan.cancel()
            }
            guard !Task.isCancelled,
                  let self,
                  let current=self.current,self.externalFolderEntries.contains(where:{$0.id==current.id}) else{return}
            guard !rows.isEmpty else{return}
            self.applyExternalFolder(rows,current:current)
        }
    }
    @MainActor func applyExternalFolder(_ rows:[MediaEntry],current:MediaEntry){
        // Regression guard: publishing from a cooperative worker can cause
        // AppKit NSMenu itemArray assertion / SIGABRT (0.9.324).
        dispatchPrecondition(condition:.onQueue(.main))
        externalFolderEntries=rows
        setPlaybackList(rows,for:current)
        enqueue(rows)
        if OMPLaunchFlags.ci,
           let path=ProcessInfo.processInfo.environment["OMP_EXTERNAL_OPEN_REPORT"]{
            let proof:[String:Any]=["mainThread":Thread.isMainThread,"selected":current.url.lastPathComponent,
                "entries":rows.map{$0.url.lastPathComponent},"currentPreserved":self.current?.id==current.id]
            if let data=try? JSONSerialization.data(withJSONObject:proof,options:[.sortedKeys]){
                try? data.write(to:URL(fileURLWithPath:path),options:.atomic)
            }
        }
    }
    func restoreStartupSlideshow(source:String,interval:Double,random:Bool,loop:Bool,pairPortraits:Bool,effect:String,includeVideos:Bool=true,videoAudioMode:String="duck")->Bool{
        guard !startupRestored,!OMPLaunchFlags.ci,current==nil else{return false}
        let candidates:[MediaEntry]
        if source=="last"{
            guard let data=UserDefaults.standard.data(forKey:"media.slideshow.lastPhotos.v1"),
                  let rows=try? JSONDecoder().decode([MediaEntry].self,from:data) else{return false}
            candidates=rows
        }else{
            guard let id=UUID(uuidString:source),let collection=savedPlaylists.first(where:{$0.id==id}) else{return false}
            candidates=collection.entries
        }
        let items=OMPPlaylistTools.unique(candidates.filter{
            ($0.kind == .photos || (includeVideos && $0.kind == .video)) && $0.url.isFileURL && isVisibleInLibrary($0) && FileManager.default.fileExists(atPath:$0.url.path)
        })
        guard items.count>1,let first=items.first(where:{$0.kind == .video || NSImage(contentsOf:$0.url) != nil}) else{return false}
        startupRestored=true
        select(first,context:items)
        startSlideshow(interval:interval,random:random,loop:loop,pairPortraits:pairPortraits,effect:effect,includeVideos:includeVideos,videoAudioMode:videoAudioMode)
        return slideshowRunning
    }
    func restoreSession(){
        guard !startupRestored,!OMPLaunchFlags.ci else{return}
        startupRestored=true
        let session=OMPPlaybackSessionStore.read()
        guard reopenLastFile,current==nil,let data=session.entry,let item=try? JSONDecoder().decode(MediaEntry.self,from:data),item.url.isFileURL,FileManager.default.fileExists(atPath:item.url.path),item.kind != .playlists,(item.kind != .streams || sourceAccepted(item)) else{return}
        let pos=restoreLastPosition ? session.position:0
        setPlaybackList([item],for:item);explicitPlaybackList=false;enqueue([item])
        cancelTrackTransition()
        let pausedRestore = !autoplayRestoredFile && item.kind == .video
        loadNow(item,sessionPosition:pos,pauseOnOpen:!autoplayRestoredFile)
        if pausedRestore,current?.id==item.id{startupPausedRestoreGeneration=playbackGeneration}
        saveSession()
    }
    // The media entry remains immutable between assignments to current.
    // Only the position changes during periodic recovery checkpoints.
    func saveSession(periodic:Bool=false){
        saveSession(periodic:periodic,sampledTime:nil)
    }
    func saveSession(periodic:Bool,sampledTime:Double?,asynchronousCheckpoint:Bool=false){
        guard !OMPLaunchFlags.ci,let item=current,item.kind != .photos,item.url.isFileURL else{return}
        if sessionEntryData==nil{sessionEntryData=try? JSONEncoder().encode(item)}
        guard let data=sessionEntryData else{return}
        let time=sampledTime ?? max(0,Double(player.time.intValue)/1000)
        let pos=item.kind == .photos ? 0:(pendingResume ?? pausedLocalSeek ?? seekTarget ?? (duration>0 && time>=duration-0.5 ? 0:time))
        OMPPlaybackSessionStore.save(data,position:pos,asynchronously:periodic || asynchronousCheckpoint)
    }
    func saveProgress(periodic:Bool=false) {
        saveProgress(periodic:periodic,sampledTime:nil)
    }
    func saveProgress(periodic:Bool,sampledTime:Double?,asynchronousCheckpoint:Bool=false) {
        flushPendingHistory()
        saveSession(periodic:periodic,sampledTime:sampledTime,asynchronousCheckpoint:asynchronousCheckpoint)
        guard !OMPLaunchFlags.ci, let item=current,(item.url.isFileURL || item.url.ompIsAndroidStream),item.kind == .video, duration > 15 else{return}
        let resumeKey=item.ompResumeKey
        var changed=false
        if LibraryTools.resumable(elapsed,duration){
            if resumePositions[resumeKey] != elapsed{resumePositions[resumeKey]=elapsed;changed=true}
        }else if elapsed >= duration - 8{
            changed=resumePositions.removeValue(forKey:resumeKey) != nil
        }
        if resumePositions.count > 500{
            let retained=Set(savedHistory.map(\.id))
            let filtered=resumePositions.filter{retained.contains($0.key)}
            if filtered.count != resumePositions.count{resumePositions=filtered;changed=true}
        }
        if changed{persistResumePositions(asynchronously:periodic || asynchronousCheckpoint)}
    }

    func folderVisible(_ path:String)->Bool{!hiddenFolders.contains(path)}
    func folderHiddenByParent(_ path:String)->Bool{hiddenFolders.contains{root in path != root && path.hasPrefix(root.hasSuffix("/") ? root:root+"/")}}
    func childFolders(_ path:String)->[String]{let keys:Set<URLResourceKey>=[.isDirectoryKey,.isSymbolicLinkKey,.isPackageKey];return ((try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:path),includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles])) ?? []).filter{let values=try? $0.resourceValues(forKeys:keys);return values?.isDirectory==true && values?.isSymbolicLink != true && values?.isPackage != true}.map{$0.standardizedFileURL.path}.sorted{ $0.localizedStandardCompare($1) == .orderedAscending }}
    func setFolderVisible(_ path:String,_ visible:Bool){if visible{hiddenFolders.remove(path)}else{hiddenFolders.insert(path)};UserDefaults.standard.set(Array(hiddenFolders),forKey:"media.hiddenFolders");rescan()}
    func removeFolder(_ path:String){folderPaths.removeAll{$0==path};hiddenFolders.remove(path);UserDefaults.standard.set(folderPaths,forKey:"media.scanFolders");UserDefaults.standard.set(Array(hiddenFolders),forKey:"media.hiddenFolders");rescan()}
    func isVisibleInLibrary(_ item:MediaEntry)->Bool{
        if item.kind == .streams && !sourceVisibility.allows(item){return false}
        guard item.url.isFileURL,!hiddenFolderPrefixes.isEmpty else{return true}
        let raw=item.url.path
        let path=(raw.contains("/.") || raw.contains("//")) ? item.url.standardizedFileURL.path:raw
        for prefix in hiddenFolderPrefixes where path.hasPrefix(prefix){return false}
        return true
    }
}
