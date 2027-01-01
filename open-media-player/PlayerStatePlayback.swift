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
    func mediaDisplay(_ item:MediaEntry)->String{
        if item.kind == .music{return songDisplay(item)}
        return metadataOverrides[item.id]?.first ?? item.name
    }
    func editMediaInformation(_ item:MediaEntry,title:String){
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,item.kind != .music else{return}
        metadataOverrides[item.id]=[name,savedSong(item.id).flatMap{$0.count>1 ? $0[1]:nil} ?? ""]
        UserDefaults.standard.set(metadataOverrides,forKey:"media.metadataOverrides")
        if current?.id==item.id{
            enrichmentTask?.cancel()
            trackTitle=name
        }
    }
    func songArtist(_ item:MediaEntry)->String{
        if current?.id==item.id,!artist.isEmpty{return artist}
        return savedSong(item.id).flatMap{$0.count>1 ? $0[1]:nil} ?? warmMusicInfo[item.id]?.artist ?? ""
    }
    func musicPreviewArtwork(_ item:MediaEntry)->NSImage?{
        guard item.kind == .music else{return nil}
        return warmMusicInfo[item.id]?.cover ?? OMPMediaThumbnail.cached(item.id)
    }
    func storeAutomaticLyrics(_ result:OMPManualLyric,item:MediaEntry,timed:Bool){
        guard selectedLyrics[item.id]==nil else{return}
        if let existing=automaticLyrics[item.id],existing.timed==timed{
            let old=existing.result
            if old.id==result.id && old.title==result.title && old.artist==result.artist &&
                old.album==result.album && old.duration==result.duration &&
                old.synced==result.synced && old.plain==result.plain{return}
        }
        if automaticLyrics.count>=1000,automaticLyrics[item.id]==nil{automaticLyrics.removeValue(forKey:automaticLyrics.keys.sorted().first ?? "")}
        automaticLyrics[item.id]=OMPSelectedLyric(result:result,timed:timed)
        let snapshot=automaticLyrics
        automaticLyricPersistence.async{
            autoreleasepool{
                if let data=try? JSONEncoder().encode(snapshot){UserDefaults.standard.set(data,forKey:"media.automaticLyrics.v2")}
            }
        }
    }
    func applySelectedLyrics(_ selection:OMPSelectedLyric){
        let timed=selection.timed ? EnrichmentTools.lrc(selection.result.synced):[]
        let plain=selection.result.displayText
        if lyrics != timed{lyrics=timed}
        if plainLyrics != plain{plainLyrics=plain}
        if loadingSongInfo{loadingSongInfo=false}
    }
    func selectManualLyrics(_ item:MediaEntry,result:OMPManualLyric,timed:Bool,resetTiming:Bool=false){
        let selection=OMPSelectedLyric(result:result,timed:timed && result.hasTiming)
        selectedLyrics[item.id]=selection
        if var info=warmMusicInfo[item.id]{
            info.timed=selection.timed ? EnrichmentTools.lrc(selection.result.synced):[]
            info.plain=selection.result.displayText;cacheWarmMusic(info,id:item.id)
        }
        if let data=try? JSONEncoder().encode(selectedLyrics){UserDefaults.standard.set(data,forKey:"media.selectedLyrics")}
        if resetTiming{
            lyricOffsets.removeValue(forKey:item.id)
            UserDefaults.standard.set(lyricOffsets,forKey:"media.lyricOffsets.v1")
        }
        if current?.id==item.id{
            enrichmentTask?.cancel()
            if resetTiming{lyricOffset=0}
            applySelectedLyrics(selection)
        }
    }
    func editMetadata(_ item:MediaEntry,title:String,artist:String,findLyrics:Bool=false) {
        guard item.kind == .music,!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        warmMusicInfo.removeValue(forKey:item.id)
        metadataOverrides[item.id]=[title.trimmingCharacters(in:.whitespacesAndNewlines),artist.trimmingCharacters(in:.whitespacesAndNewlines)]
        UserDefaults.standard.set(metadataOverrides,forKey:"media.metadataOverrides")
        if current?.id==item.id{
            if findLyrics{onlineMetadata=true}
            lyrics=[];plainLyrics="";enrich(item,manual:true)
        }
    }
    // A one-shot startup barrier, not a recurring throttle. The deadline
    // also covers an empty launch, a paused/failed video and absent output.
    static func shouldStartSystemControls(force:Bool,pending:Bool,hasItem:Bool,videoLike:Bool,outputReady:Bool)->Bool{
        force || !pending || (hasItem && (!videoLike || outputReady))
    }
    func syncSystemControls(sample:(time:Double,running:Bool)?=nil,forceStartup:Bool=false){
        guard !OMPLaunchFlags.ci else{return}
        if !systemControlsStarted{
            if !forceStartup && !legacyEagerSystemControls && !startupDeferredWorkReady(settleDelay:0.5){return}
            let videoLike=current?.kind == .video || current?.kind == .streams
            guard Self.shouldStartSystemControls(force:forceStartup,pending:systemControlsStartupPending,hasItem:current != nil,videoLike:videoLike,outputReady:videoLike && videoOutputReady) else{return}
            if !forceStartup && OMPStartupVariant.enabled("controlsClockGate") && startupColdVideoAwaitingClock{
                recordStartupElapsed("startup_controls_clock_barrier_elapsed_ms");return
            }
            systemControlsStartupPending=false
            systemControlsStarted=true
            recordStartupElapsed("startup_controls_begin_elapsed_ms")
            let start=ProcessInfo.processInfo.systemUptime
            systemControls.bind(self)
            systemControls.update(self,sample:sample)
            // Preserve the metric as actual bind + first update cost, not
            // the scheduling delay. It is absent until activation completes.
            if OMPBenchmark.directory != nil{benchmarkStartupPhases["startup_system_controls_ms"]=(ProcessInfo.processInfo.systemUptime-start)*1000}
            return
        }
        systemControls.update(self,sample:sample)
    }
    func refreshAirPlayArtwork(){if !systemControlsStarted{syncSystemControls(forceStartup:true)};systemControls.refreshNowPlaying(self)}
    func switchAirPlayArtworkMode(){if !systemControlsStarted{syncSystemControls(forceStartup:true)};systemControls.switchAirPlayArtworkMode(self)}
    var airPlayArtworkMode:String{systemControls.airPlayArtworkMode}
    func copyAirPlayDiagnostics(){NSPasteboard.general.clearContents();NSPasteboard.general.setString(systemControls.airPlayReport(self),forType:.string)}
    func select(_ item: MediaEntry,context:[MediaEntry]? = nil,mixed:Bool=false) {
        if !externalFolderEntries.contains(where:{$0.id==item.id}){clearExternalFolder()}
        if item.kind == .playlists && item.url.isFileURL { add([item.url]); return }
        stopSlideshow()
        setPlaybackList(context ?? (library+items),for:item,mixed:mixed)
        enqueue([item]); load(item)
    }
    func addURL(_ text:String,playFirst:Bool=true,forcePlaylist:Bool=false){
        guard let url=URL(string:text.trimmingCharacters(in:.whitespacesAndNewlines)),LibraryTools.networkURL(url) else{status="Enter a valid HTTP(S), RTSP or RTMP URL";streamImportMessage=I18n.text("Invalid stream URL");return}
        importStream(url,playFirst:playFirst,forcePlaylist:forcePlaylist)
    }
    func refreshStreamSource(_ source:OMPStreamSource){
        if source.url.isFileURL{add([source.url],playFirst:false)}else{importStream(source.url,playFirst:false,forcePlaylist:source.remoteManifest == true || source.entries.contains{$0.url != source.url})}
    }
    func importStream(_ url:URL,playFirst:Bool,forcePlaylist:Bool=false){
        guard !importingStream,consentToSource() else{return}
        streamImportMessage=""
        if forcePlaylist && !["http","https"].contains(url.scheme?.lowercased() ?? ""){streamImportMessage=I18n.text("Invalid stream URL");return}
        if (forcePlaylist || ["m3u","m3u8"].contains(url.pathExtension.lowercased())),["http","https"].contains(url.scheme?.lowercased() ?? ""){
            remoteTask?.cancel();importingStream=true;status="Reading playlist…"
            remoteTask=Task { @MainActor [weak self] in
                guard let self else{return}
                defer{self.importingStream=false}
                do{
                    let (bytes,response)=try await URLSession.shared.bytes(from:url)
                    guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),let base=response.url,LibraryTools.networkURL(base) else{throw URLError(.badServerResponse)}
                    var data=Data()
                    for try await byte in bytes{try Task.checkCancellation();guard data.count<25*1024*1024 else{throw CocoaError(.fileReadTooLarge)};data.append(byte)}
                    let text=String(decoding:data,as:UTF8.self)
                    guard !Task.isCancelled else{return}
                    let hls=LibraryTools.isHLS(text)
                    let entries=hls ? [MediaEntry(url:url,kindOverride:.streams)]:LibraryTools.parse(text,base:base)
                    guard !entries.isEmpty else{self.status="No media found";self.streamImportMessage=I18n.text("No media found");return}
                    self.storeSource(url,entries:entries,remoteManifest:true);self.status="Imported \(entries.count) streams";self.streamImportMessage=I18n.text("Imported {0} streams",String(entries.count))
                    if playFirst,let first=entries.first{self.setPlaybackList(entries,for:first);self.load(first)}
                }catch{if !Task.isCancelled{self.status=error.localizedDescription;self.streamImportMessage=I18n.text("Cannot read playlist")+" ("+String((error as NSError).code)+")"}}
            }
        }else{
            let item=MediaEntry(url:url,kindOverride:.streams)
            storeSource(url,entries:[item])
            streamImportMessage=I18n.text("Imported {0} streams","1")
            if playFirst{setPlaybackList([item],for:item);load(item)}
        }
    }
    func cancelStreamSwitch(){
        streamSwitchTimer?.invalidate();streamSwitchTimer=nil;streamSwitchTarget=nil
    }
    func queueStreamSwitch(_ item:MediaEntry){
        defer{restoreRegularPollingAfterAction()}
        streamSwitchTimer?.invalidate()
        streamSwitchTarget=item
        // Suppress callbacks and EOF from the outgoing channel while key repeat
        // or multiple clicks select a destination. Never open intermediates.
        playbackGeneration=UUID();resetEndDetection()
        status="Opening media…"
        debugEvent("IPTV queued latest channel")
        // Even taps spaced just beyond the debounce must not churn VLC.
        let delay=max(0.06,0.20-(ProcessInfo.processInfo.systemUptime-lastStreamOpenAt))
        let timer=Timer(timeInterval:delay,repeats:false){[weak self] _ in
            guard let self,let target=self.streamSwitchTarget else{return}
            self.cancelStreamSwitch()
            self.loadNow(target)
        }
        streamSwitchTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func load(_ item: MediaEntry) {
        cancelTrackTransition()
        if item.kind == .streams,!casting,sourceVisibility.allows(item),sourceAccepted(item){
            queueStreamSwitch(item);return
        }
        cancelStreamSwitch();loadNow(item)
    }
    // Benchmark-only preparation: hold one decoded local video frame
    // for geometry gestures. Never let an 8-second clip auto-advance
    // while a sequence of independent fullscreen gestures is measured.
    func prepareBenchmarkPausedVideo(_ item:MediaEntry,pauseOnOpen:Bool){
        guard OMPBenchmark.active,item.kind == .video,item.url.isFileURL else{return}
        cancelTrackTransition()
        loadNow(item,restartFromBeginning:true,pauseOnOpen:pauseOnOpen)
    }
    func restartFromBeginning(_ item:MediaEntry){
        cancelTrackTransition()
        loadNow(item,restartFromBeginning:true)
    }
    func loadNow(_ item:MediaEntry,restartFromBeginning:Bool=false,sessionPosition:Double?=nil,pauseOnOpen:Bool=false,visualSwipe:Bool=false,coldDocumentAfterPausedRestore:Bool=false,streamSoftwareRecovery:Bool=false){
        defer{restoreRegularPollingAfterAction()}
        var phase=OMPVideoSwipePhases.clock()
        cancelStreamSwitch()
        streamOpeningDeadline=nil;streamStartupTimedOut=false;streamStartupRetries=0
        streamFaultSince=nil;streamHealthySince=nil;streamRuntimeRetries=0
        streamClockPosition=nil;streamClockProgressAt=nil;streamClockHasAdvanced=false
        cancelKeyboardPhotos()
        musicSwipePresentationID=visualSwipe && item.kind == .music ? item.id:nil
        debugEvent("load "+item.kind.rawValue+" ext="+(item.url.isFileURL ? item.url.pathExtension:"remote"))
        if item.kind == .video || item.kind == .streams{
            libraryMetadataTask?.cancel();warmupTask?.cancel();warmupTask=nil
        }
        guard item.kind != .streams || sourceVisibility.allows(item) else{return}
        if Self.confirmedMissing(item){
            let rows=navigationList(item)
            let index=rows.firstIndex(where:{$0.id==item.id})
            let following=index.map{Array(rows.dropFirst($0+1))} ?? []
            let candidates=following + (repeatMode == .all ? Array(rows.prefix(index ?? 0)):[])
            let next=candidates.first{ !$0.url.isFileURL || FileManager.default.fileExists(atPath:$0.url.path) }
            pruneMissingLocal(Set([item.id]))
            cancelTrackTransition()
            if let next{loadNow(next)}
            return
        }
        if casting,castPhotoMode != (item.kind == .photos){disconnectCast(resumeLocal:item.kind == .photos)}
        if item.kind == .photos{
            preserveMusicForPhotos()
            if current?.kind == .photos || photoMusic != nil || (current==nil && !player.isPlaying && player.media==nil){
                // Viewing and advancing photos must never reset or spin up VLC.
                enrichmentTask?.cancel();subtitleTask?.cancel()
                current=item
                playing=false;elapsed=0;duration=0;pendingResume=nil
                if !openHEICPhotoProgressively(item){
                    photo=photoImage(item)
                    status=photo == nil ? (item.url.ompIsAndroidStream ? "Opening media…":"Cannot open image"):"Photo"
                    notePhotoInteraction()
                    warmPhotoNeighbors(item)
                }
                if castPhotoMode && !slideshowRunning{sendCastPhoto()}
                return
            }
        }else{cancelPhotoHistory();if !slideshowStepping{stopSlideshow();clearPhotoMusic()};photoNativeCache.removeAllObjects();if current?.kind == .photos || item.kind == .video{photoDecodeCache.removeAllObjects()}}
        if item.kind == .playlists && item.url.isFileURL{add([item.url]);return}
        if item.kind == .streams && !sourceAccepted(item){if item.url.isFileURL{add([item.url])}else{addURL(item.url.absoluteString)};return}
        OMPVideoSwipePhases.mark("loadValidateAndCleanup",&phase)
        cancelSeekFade()
        // Capture the old session before changing the decoder, but do not
        // wait on its atomic disk replacement inside the media input handler.
        if !restartFromBeginning{saveProgress(periodic:false,sampledTime:nil,asynchronousCheckpoint:true)}else{
            if resumePositions.removeValue(forKey:item.ompResumeKey) != nil{persistResumePositions()}
        }
        OMPVideoSwipePhases.mark("loadCheckpoint",&phase)
        autoSubtitleAttempted=false;subtitleSourceURL=nil
        pendingResume = sessionPosition.map{max(0,$0)} ?? (!restartFromBeginning && resumeUnfinishedVideos && item.kind == .video && (item.url.isFileURL || item.url.ompIsAndroidStream) ? resumePositions[item.ompResumeKey] : nil)
        if item.kind == .photos{pendingResume=nil}
        enrichmentTask?.cancel(); subtitleTask?.cancel()
        musicNeighborTask?.cancel()
        if let previous=current,previous.kind == .music,previous.id != item.id,!loadingSongInfo{
            cacheWarmMusic(WarmMusicInfo(title:trackTitle,artist:artist,album:warmMusicInfo[previous.id]?.album ?? "",cover:cover,timed:lyrics,plain:plainLyrics),id:previous.id)
        }
        var metadataPhase=OMPVideoSwipePhases.clock()
        let warm=item.kind == .music ? warmMusicInfo[item.id]:nil
        let selection=item.kind == .music ? (selectedLyrics[item.id] ?? (warm==nil ? automaticLyrics[item.id]:nil)):nil
        // Resolve the final incoming presentation once. Avoid publishing
        // intermediate warm lyrics, loading flags or identical empty fields.
        let nextCover=(item.kind == .music ? (warm?.cover ?? OMPSongArt.load(item.id) ?? OMPSongArt.loadFallback(item.id)):nil) ?? OMPMediaThumbnail.cached(item.id)
        let nextTimed:[TimedLyric]
        let nextPlain:String
        if let selection{
            nextTimed=selection.timed ? EnrichmentTools.lrc(selection.result.synced):[]
            nextPlain=selection.result.displayText
        }else{
            nextTimed=warm?.timed ?? [];nextPlain=warm?.plain ?? ""
        }
        let nextLoading=item.kind == .music && selection==nil && nextTimed.isEmpty && nextPlain.isEmpty
        let nextPending=item.kind == .music && item.url.isFileURL && nextCover==nil
        OMPVideoSwipePhases.mark("metadataResolveCoverLyrics",&metadataPhase)
        // Preserve the aggregate phase for cross-version comparison, and
        // subdivide it to identify whether image publication, lyrics, or
        // subtitle/timing resets actually consume the recurring main gap.
        var publishPhase=OMPVideoSwipePhases.clock()
        if cover !== nextCover{cover=nextCover}
        OMPVideoSwipePhases.mark("metadataPublishCover",&publishPhase)
        if lyrics != nextTimed{lyrics=nextTimed}
        if plainLyrics != nextPlain{plainLyrics=nextPlain}
        OMPVideoSwipePhases.mark("metadataPublishLyrics",&publishPhase)
        if loadingSongInfo != nextLoading{loadingSongInfo=nextLoading}
        if musicArtworkPending != nextPending{musicArtworkPending=nextPending}
        OMPVideoSwipePhases.mark("metadataPublishLoading",&publishPhase)
        restoreTiming(item)
        OMPVideoSwipePhases.mark("metadataRestoreTiming",&publishPhase)
        var subtitlePhase=OMPVideoSwipePhases.clock()
        if !subtitleChoices.isEmpty{subtitleChoices=[]}
        OMPVideoSwipePhases.mark("metadataResetSubtitleChoices",&subtitlePhase)
        if !localSubtitles.isEmpty{localSubtitles=[]}
        OMPVideoSwipePhases.mark("metadataResetLocalSubtitles",&subtitlePhase)
        if !selectedSubtitle.isEmpty{selectedSubtitle=""}
        OMPVideoSwipePhases.mark("metadataResetSelectedSubtitle",&subtitlePhase)
        if !metadataStatus.isEmpty{metadataStatus=""}
        OMPVideoSwipePhases.mark("metadataResetStatus",&subtitlePhase)
        OMPVideoSwipePhases.mark("metadataResetSubtitleState",&publishPhase)
        OMPVideoSwipePhases.mark("metadataPublishCoverLyrics",&metadataPhase)
        let saved=savedSong(item.id)
        let nextArtist=saved.flatMap{$0.count>1 ? $0[1]:nil} ?? warm?.artist ?? ""
        let nextTitle=item.kind == .streams ? mediaDisplay(item):(saved?.first ?? warm?.title ?? (item.kind == .music ? EnrichmentTools.songTitle(item.name):EnrichmentTools.cleanTitle(item.url)))
        OMPVideoSwipePhases.mark("metadataResolveTitle",&metadataPhase)
        if artist != nextArtist{artist=nextArtist}
        if trackTitle != nextTitle{trackTitle=nextTitle}
        OMPVideoSwipePhases.mark("metadataPublishTitle",&metadataPhase)
        seekTarget=nil;pausedLocalSeek=nil;playbackGeneration = UUID(); pendingVideo = false
        if !OMPLaunchFlags.ci,OMPLaunchFlags.layoutReport==nil,
           (current==nil && startupVideoPriorityGeneration==nil || coldDocumentAfterPausedRestore),
           item.kind == .video,item.url.isFileURL,!casting,
           ProcessInfo.processInfo.systemUptime-startupVideoPriorityCreatedAt<8{
            startupVideoPriorityGeneration=playbackGeneration
            startupVideoPriorityDeadline=ProcessInfo.processInfo.systemUptime+6
            startupVideoPriorityReleasedAt=nil
            recordStartupElapsed("startup_video_priority_armed_elapsed_ms")
        }
        startupNativeRefresh=nil
        videoPendingSince=nil;videoRecoveryAttempts=0;disarmStartupZeroClock();disarmStartupNativeLoss()
        if videoStartupFailed{videoStartupFailed=false}
        // Prefer native VLC/VideoToolbox for ordinary local video. Keep the CPU callback path for the smoke harness and bounded recovery.
        softwareDecode = OMPLaunchFlags.smokeReport != nil || (streamSoftwareRecovery && item.kind == .streams && !casting)
        videoOutputDeadline = nil; videoOutputRetryPosition = nil; outputFailureReported=false
        let localVideoSession = !casting && item.kind == .video && item.url.isFileURL
        // Isolate first-open decoder initialization from the native drawable.
        // The field recording shows corrupted startup pictures, and same-build
        // CPU recovery restored fixture pixels. Keep native presentation and
        // later local videos on their normal path; allow a hardware A/B control.
        let firstLocalVideo = localVideoSession && (!hasOpenedLocalVideo || coldDocumentAfterPausedRestore)
        if localVideoSession{hasOpenedLocalVideo=true}
        let startupSoftwareDecoder = firstLocalVideo && !pauseOnOpen && !videoHostAway &&
            !OMPLaunchFlags.ci && OMPLaunchFlags.layoutReport==nil &&
            !UserDefaults.standard.bool(forKey:"media.startup.legacyStartupHardwareDecode")
        if Self.fieldTraceEnabled{
            fieldStartupDecoderPolicy = !localVideoSession ? 0 : !firstLocalVideo ? 2 : pauseOnOpen ? 3 : videoHostAway ? 4 : (OMPLaunchFlags.ci || OMPLaunchFlags.layoutReport != nil) ? 5 : startupSoftwareDecoder ? 1 : 6
            if localVideoSession{NSLog("%@","OMP_FIELD_TRACE startup_decoder policy=\(fieldStartupDecoderPolicy)")}
        }
        // The matched software-decoder field A/B found a native marker gap
        // but no gap with callbacks. Limit the workaround to the first eligible
        // local video; subsequent media retain the normal native path.
        let fieldArgs=ProcessInfo.processInfo.arguments
        let fieldNative=Self.fieldTraceEnabled && (fieldArgs.contains("--omp-field-startup-native") || fieldArgs.contains("--omp-field-startup-native-settled"))
        let fieldCPU=Self.fieldTraceEnabled && fieldArgs.contains("--omp-field-startup-cpu")
        let legacyNative=UserDefaults.standard.bool(forKey:"media.startup.legacyStartupNativeOutput")
        if startupSoftwareDecoder && !fieldNative && (fieldCPU || !legacyNative){
            softwareDecode=true
        }
        let leavingFrameSession = !casting && useFrameOutput
        // A live stream may leave native vout, demux or queued callbacks behind.
        // Do not reuse the player for an IPTV switch (or when leaving IPTV).
        let liveStreamSession = !casting && (item.kind == .streams || current?.kind == .streams)
        if item.kind == .streams && !casting{lastStreamOpenAt=ProcessInfo.processInfo.systemUptime}
        OMPVideoSwipePhases.mark("metadataResetFlags",&metadataPhase)
        OMPVideoSwipePhases.mark("loadMetadataAndState",&phase)
        if videoHostInPiP,current?.id != item.id{pipPrepareIncoming?(item)}
        let sameStreamKindSwitch = !casting && current?.kind == .streams && item.kind == .streams
        frameOutput.preserveFrameAcrossSwitch = sameStreamKindSwitch && softwareDecode
        resetPlaybackEngine(replace:localVideoSession || leavingFrameSession || liveStreamSession,
                            forceSoftwareDecoder:startupSoftwareDecoder || softwareDecode,
                            preserveStreamFrame:sameStreamKindSwitch)
        if startupSoftwareDecoder{
            recordStartupElapsed("startup_software_decoder_selected_elapsed_ms")
            NSLog("OMP first local video: software decoder selected")
        }
        OMPVideoSwipePhases.mark("loadEngineReset",&phase)
        startupPausePending=pauseOnOpen && item.kind != .photos
        startupPauseIssued=false
        lastSaved=Date.distantPast
        if useFrameOutput && (!sameStreamKindSwitch || !softwareDecode){useFrameOutput=false}
        tempSubtitles.forEach{try? FileManager.default.removeItem(at:$0)};tempSubtitles=[]
        if photo != nil{photo=nil}
        current = item
        if item.kind == .streams && playing && !sameStreamKindSwitch{playing=false}
        elapsed = 0; if duration != 0{duration=0}; previousState = nil;endHandled=false;observedPlayback=false;lastPlayingPosition=0;lastPlayingLength=0;repeatRewindDeadline = .distantPast; status = "Opening media…"
        if let oid=item.url.ompAndroidObjectID{OMPAndroidStreamProgress.shared.reset(objectID:oid)}
        videoLoadingStartedAt=ProcessInfo.processInfo.systemUptime
        if videoLoadingPercent != 0{videoLoadingPercent=0}
        if videoLoadingVisible != (item.kind == .video && item.url.ompIsAndroidStream){
            videoLoadingVisible = (item.kind == .video && item.url.ompIsAndroidStream)
        }
        if item.kind == .photos {
            playing=false;player.media=nil
            if !openHEICPhotoProgressively(item){
                photo=photoImage(item)
                status=photo == nil ? (item.url.ompIsAndroidStream ? "Opening media…":"Cannot open image"):"Photo"
                notePhotoInteraction();warmPhotoNeighbors(item)
            }
            return
        }
        if item.kind != .music && !casting {
            if softwareDecode{useFrameOutput=frameOutput.attach(player)}
            if !useFrameOutput{player.drawable=nativeDrawable;softwareDecode=false}
            if startupSoftwareDecoder{
                NSLog("%@","OMP first local video: software decoder with \(useFrameOutput ? "CPU" : "native") presentation")
            }
        }
        OMPVideoSwipePhases.mark("loadPresentation",&phase)
        player.media = makeMedia(item)
        OMPVideoSwipePhases.mark("loadAssignMedia",&phase)
        if item.kind == .music || casting {
            beginPlayback()
        } else {
            queueVideoStart()
            let generation = playbackGeneration
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [weak self] in
                guard let self,self.playbackGeneration == generation,self.pendingVideo else{return}
                self.startVideoIfReady()
            }
        }
        if item.kind != .photos{
            if !OMPLaunchFlags.ci,item.url.isFileURL{
                // The incoming checkpoint follows the outgoing one on the
                // same serial queue. Reuse this entry encoding on later ticks.
                if sessionEntryData==nil{sessionEntryData=try? JSONEncoder().encode(item)}
                if let data=sessionEntryData{
                    OMPPlaybackSessionStore.save(data,position:pendingResume ?? 0,asynchronously:true)
                }
            }
            scheduleRecentRecord(item)
        }
        OMPVideoSwipePhases.mark("loadStartAndHistory",&phase)
        if item.url.isFileURL && [.music,.video].contains(item.kind) { enrich(item) }
        if item.kind == .music{scheduleMusicNeighborWarmup()}
        OMPVideoSwipePhases.mark("loadScheduleEnrichment",&phase)
    }
    func scheduleRecentRecord(_ item:MediaEntry){
        pendingHistoryEntries.removeAll{$0.id==item.id}
        pendingHistoryEntries.append(item)
        if pendingHistoryEntries.count>16{pendingHistoryEntries.removeFirst(pendingHistoryEntries.count-16)}
        guard !pendingHistoryQueued else{return}
        pendingHistoryQueued=true
        DispatchQueue.main.async{[weak self] in self?.flushPendingHistory()}
    }
    func flushPendingHistory(){
        pendingHistoryQueued=false
        guard !pendingHistoryEntries.isEmpty else{return}
        let entries=pendingHistoryEntries
        pendingHistoryEntries.removeAll(keepingCapacity:true)
        for entry in entries{
            noteHabit(entry)
            recordRecentItem(entry)
        }
    }
    func recordRecentItem(_ item:MediaEntry){
        let next=[item]+history.filter{$0.id != item.id}
        if history != next{history=next}
        guard !OMPLaunchFlags.ci,item.url.isFileURL else{return}
        let saved=Array(([item]+savedHistory.filter{$0.id != item.id}).prefix(200))
        if savedHistory != saved{
            savedHistory=saved
            persistHistory(asynchronously:true)
        }
    }
    func makeMedia(_ item: MediaEntry) -> VLCMedia {
        if item.kind == .music,preparedMusicURLs[item.id]==item.url,let prepared=preparedMusicMedia.removeValue(forKey:item.id){
            preparedMusicURLs.removeValue(forKey:item.id)
            return prepared
        }
        let media = VLCMedia(url:item.url)
        if item.kind == .streams,!casting,
           let scheme=item.url.scheme?.lowercased(),scheme=="http" || scheme=="https"{
            // Lower cache and HTTP reconnect keep IPTV channel switching responsive.
            media.addOption(":network-caching=2000")
            media.addOption(":live-caching=2000")
            media.addOption(":http-reconnect")
            media.addOption(":http-forward-cookies")
            let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
            let useBrowserUA = streamRuntimeRetries > 0 || streamStartupRetries > 0
            media.addOption(useBrowserUA ? ":http-user-agent=\(browserUA)" : ":http-user-agent=VLC/3.0.21 LibVLC/3.0.21")
                if streamRuntimeRetries == 0,
                   let saved = bestStreamVariants[streamChannelKey(item)], saved.height >= 480 {
                        media.addOption(":preferred-resolution=\(saved.height)")
                } else {
                    media.addOption(":adaptive-logic=predictive")
                }
        }
        if item.kind != .music {
            // libVLC 3 uses the macosx video output for an AppKit NSView drawable.
            if !useFrameOutput && !casting {
                let useCAOpenGLLayer=Self.fieldTraceEnabled && ProcessInfo.processInfo.arguments.contains("--omp-field-vout-caopengllayer")
                media.addOption(useCAOpenGLLayer ? ":vout=caopengllayer":":vout=macosx")
            }
            if softwareDecode { media.addOption(":codec=avcodec"); media.addOption(":avcodec-hw=none") }
        }
        return media
    }
    func beginPlayback() {
        pendingVideo = false;videoPendingSince=nil
        videoStartedAt=Date()
        disarmStartupZeroClock()
        startupZeroClockArmed=current?.kind == .video && current?.url.isFileURL == true &&
            !casting && !userPausedPlayback && !startupPausePending && pendingResume==nil &&
            videoRecoveryAttempts==0
        debugStartupZeroClockStatus=startupZeroClockArmed ? "armed" : (videoRecoveryAttempts>0 ? "recovery_session" : "not_armed")
        disarmStartupNativeLoss()
        startupNativeLossArmed=startupZeroClockArmed && !useFrameOutput
        startupNativeLossBegin=ProcessInfo.processInfo.systemUptime
        if current?.kind == .video && !casting { videoOutputDeadline = Date().addingTimeInterval(8) }
        if current?.kind == .streams && !casting {streamOpeningDeadline=Date().addingTimeInterval(15)}
        armEndDetection();lastAppliedAudio=nil;lastAppliedAudioVolume=nil;applyVolume()
        if let opened=benchmarkExternalOpenStart,benchmarkStartupPhases["external_to_play_call_ms"]==nil,current?.kind == .video{
            let start=ProcessInfo.processInfo.systemUptime
            recordStartupElapsed("startup_play_call_elapsed_ms")
            benchmarkStartupPhases["external_to_play_call_ms"]=(start-opened)*1000
            player.play()
            benchmarkStartupPhases["play_call_ms"]=(ProcessInfo.processInfo.systemUptime-start)*1000
        }else{player.play()}
        applyVolume()
        player.rate = speed
    }
    func startVideoIfReady() {
        guard streamSwitchTarget==nil,pendingVideo,current != nil,!userPausedPlayback else{return}
        // A PiP media switch must not wait for the main representable to
        // update the decoder surface; it may be hidden or unmounted.
        if let host=videoHost,videoHostAway{
            if host.sizingPlayer !== player{host.sizingPlayer=player}
            if host.nativeOutput != !useFrameOutput{host.nativeOutput = !useFrameOutput}
            nativeDrawable=host.native;host.syncVideoSurface()
        }
        // Software callbacks do not require a native drawable to start decoding.
        // Allow a short grace period for SwiftUI to attach the visible surface.
        if !videoSurfaceVisible{
            // A hidden local window keeps its drawable. Let the next queued
            // item start normally, then suspend the picture once audio exists.
            guard (!localVideoDemand && nativeDrawable != nil) ||
                  (useFrameOutput && (videoPendingSince.map{Date().timeIntervalSince($0)>1} ?? false)) else{return}
        }
        if !useFrameOutput && !casting && localVideoDemand && !videoHostAway && Self.fieldTraceEnabled && ProcessInfo.processInfo.arguments.contains("--omp-field-startup-native-settled"), nativeSettledGeneration != playbackGeneration {
            let generation=playbackGeneration
            let engine=player
            guard nativeSettleQueuedGeneration != generation,let drawable=nativeDrawable,drawable.window?.isVisible == true else{return}
            nativeSettleQueuedGeneration=generation
            DispatchQueue.main.async { [weak self, weak drawable] in
                guard let self,self.nativeSettleQueuedGeneration == generation else{return}
                defer{if self.nativeSettleQueuedGeneration == generation{self.nativeSettleQueuedGeneration=nil}}
                guard self.playbackGeneration == generation,self.player === engine,self.pendingVideo,!self.userPausedPlayback,!self.useFrameOutput,!self.casting,self.localVideoDemand,!self.videoHostAway,let drawable,self.nativeDrawable === drawable,let window=drawable.window,window.isVisible else{return}
                window.contentView?.layoutSubtreeIfNeeded()
                guard self.playbackGeneration == generation,self.player === engine,self.pendingVideo,!self.userPausedPlayback,!self.useFrameOutput,!self.casting,self.localVideoDemand,!self.videoHostAway,self.nativeDrawable === drawable,drawable.window === window,window.isVisible else{return}
                self.nativeSettledGeneration=generation
                self.player.drawable=nil
                self.player.drawable=drawable
                self.fieldTraceEvent("settled_rebind")
                self.nativeSettleQueuedGeneration=nil
                self.startVideoIfReady()
            }
            return
        }
        if !useFrameOutput && !casting{player.drawable=nativeDrawable}
        beginPlayback()
    }
    @MainActor func refreshPlayingArtwork(_ item:MediaEntry,title:String,artist:String,duration:Double,force:Bool=false) async {
        guard !OMPSongArt.hasManual(item.id),(force || OMPSongArt.load(item.id)==nil),current?.id==item.id,onlineMetadata,!Task.isCancelled else{return}
        if let image=await OMPCoverLookup.find(title:title,artist:artist,filename:item.name,duration:duration,force:force),
           current?.id==item.id,onlineMetadata,!Task.isCancelled{rememberArtwork(image,item)}
    }
    @MainActor func refreshPlayingPortrait(_ item:MediaEntry,artist:String) async {
        guard cover==nil,current?.id==item.id,onlineMetadata,!Task.isCancelled else{return}
        if let image=await OMPCoverLookup.artistFallback(artist),current?.id==item.id,onlineMetadata,!Task.isCancelled{
            rememberArtistArtwork(image,item)
        }
    }
    func enrich(_ item:MediaEntry,manual:Bool = false) {
        enrichmentTask?.cancel()
        let id=item.id
        enrichmentTask=Task { @MainActor [weak self] in
            guard let self else{return}
            if item.kind == .video && !manual{
                guard await self.waitForStartupVideoPriority(settleDelay:1.45),self.current?.id==id else{return}
            }
            let priorityIDs=item.kind == .music ? [id]:[]
            let workToken=UUID()
            self.reservePriorityMusicWork(priorityIDs,token:workToken)
            defer{
                self.releasePriorityMusicWork(priorityIDs,token:workToken)
                if self.current?.id==id,!Task.isCancelled{
                    if self.loadingSongInfo{self.loadingSongInfo=false}
                    if self.musicArtworkPending{self.musicArtworkPending=false}
                }
            }
            let asset=AVURLAsset(url:item.url)
            let warm=item.kind == .music && !manual ? self.warmMusicInfo[id]:nil
            let tags=warm==nil ? ((try? await asset.load(.commonMetadata)) ?? []):[]
            var title=warm?.title ?? EnrichmentTools.cleanTitle(item.url), performer=warm?.artist ?? "", album=warm?.album ?? ""
            for tag in tags {
                switch tag.commonKey {
                case .commonKeyTitle: if let v=try? await tag.load(.stringValue), !v.isEmpty{title=v}
                case .commonKeyArtist: performer=(try? await tag.load(.stringValue)) ?? ""
                case .commonKeyAlbumName: album=(try? await tag.load(.stringValue)) ?? ""
                case .commonKeyArtwork:
                    if item.kind == .music,self.cover != nil{continue}
                    if let data=try? await tag.load(.dataValue){
                        let cg=await Task.detached(priority:.utility){OMPSongArt.decodeImageData(data)}.value
                        if let image=cg.map({NSImage(cgImage:$0,size:.zero)}) ?? NSImage(data:data),self.current?.id==id,!Task.isCancelled{
                            if item.kind == .music{self.rememberArtwork(image,item)}else{self.cover=image}
                        }
                    }
                default: break
                }
            }
            guard !Task.isCancelled,self.current?.id==id else{return}
            // Do not assume filename order: title - artist is equally common. Keep both parts for fuzzy lookup.
            title=EnrichmentTools.repairMetadata(title);performer=EnrichmentTools.repairMetadata(performer);album=EnrichmentTools.repairMetadata(album)
            if let edited=self.savedSong(id),edited.count==2 {title=edited[0];performer=edited[1]}
            performer=EnrichmentTools.preferredArtist(performer)
            if self.artist != performer{self.artist=performer}
            if self.trackTitle != title{self.trackTitle=title}
            if self.cover==nil {
                let url=item.url,isMusic=item.kind == .music
                // Directory enumeration, file reads and image decoding may block on
                // slow volumes or large covers. Keep only NSImage wrapping on MainActor,
                // and never apply results to a track selected in the meantime.
                let candidates=await Task.detached(priority:.userInitiated){
                    let side=EnrichmentTools.sidecars(url,extensions:["jpg","jpeg","png"]).first
                    let folder=url.deletingLastPathComponent()
                    return isMusic ? [side].compactMap{$0}:[side,folder.appendingPathComponent("cover.jpg"),folder.appendingPathComponent("folder.jpg"),folder.appendingPathComponent("poster.jpg")].compactMap{$0}
                }.value
                guard !Task.isCancelled,self.current?.id==id else{return}
                for candidate in candidates{
                    guard self.cover==nil else{break}
                    let decoded=await Task.detached(priority:.userInitiated){()->(CGImage?,Data?) in
                        guard let bytes=try? Data(contentsOf:candidate) else{return (nil,nil)}
                        if let cg=OMPSongArt.decodeImageData(bytes){return (cg,nil)}
                        return (nil,bytes)
                    }.value
                    guard !Task.isCancelled,self.current?.id==id else{return}
                    guard self.cover==nil else{break}
                    if let image=decoded.0.map({NSImage(cgImage:$0,size:.zero)}) ?? decoded.1.flatMap({NSImage(data:$0)}){
                        if isMusic{self.rememberArtwork(image,item)}else{self.cover=image}
                        break
                    }
                }
            }
            if item.kind == .video {
                let url=item.url
                let sidecars=await Task.detached(priority:.userInitiated){
                    EnrichmentTools.sidecars(url,extensions:["srt","ass","ssa","vtt","sub"])
                }.value
                guard !Task.isCancelled,self.current?.id==id else{return}
                if self.localSubtitles != sidecars{self.localSubtitles=sidecars}
                if !sidecars.isEmpty && self.metadataStatus != "Local subtitles found"{self.metadataStatus="Local subtitles found"}
                if self.onlineMetadata, !self.tmdbKey.isEmpty,self.cover==nil {
                    let (movie,year)=EnrichmentTools.titleYear(item.url)
                    var params=[("query",movie),("include_adult","false"),("language","en-US")]
                    if let year{params.append(("year",year))}
                    if let url=EnrichmentTools.url("https://api.themoviedb.org/3/search/movie",params),
                       let data=try? await EnrichmentTools.json(url,headers:["Authorization":"Bearer "+self.tmdbKey]),
                       let rows=data["results"] as? [[String:Any]],
                       let match=rows.first(where:{($0["title"] as? String)?.caseInsensitiveCompare(movie) == .orderedSame}),
                       let path=match["poster_path"] as? String,path.hasPrefix("/"),let imageURL=URL(string:"https://image.tmdb.org/t/p/w500"+path),
                       let art=try? await EnrichmentTools.request(imageURL,limit:8*1024*1024),self.current?.id==id,!Task.isCancelled {
                        self.cover=NSImage(data:art)
                    }
                }
                if self.onlineMetadata,self.autoFindSubtitles,self.localSubtitles.isEmpty,!Task.isCancelled,self.current?.id==id { self.searchSubtitles() }
                return
            }
            if let selection=self.selectedLyrics[id]{self.applySelectedLyrics(selection)}
            else if !manual,self.lyrics.isEmpty,self.plainLyrics.isEmpty{
                let url=item.url
                let localLyrics=await Task.detached(priority:.userInitiated){()->String? in
                    guard let local=EnrichmentTools.sidecars(url,extensions:["lrc"]).first else{return nil}
                    return try? String(contentsOf:local,encoding:.utf8)
                }.value
                guard !Task.isCancelled,self.current?.id==id else{return}
                // A manual selection made during disk I/O takes precedence.
                if let selection=self.selectedLyrics[id]{self.applySelectedLyrics(selection)}
                else if self.lyrics.isEmpty,self.plainLyrics.isEmpty{
                    if let localLyrics{self.lyrics=EnrichmentTools.lrc(localLyrics)}
                    else if let cached=self.automaticLyrics[id]{self.applySelectedLyrics(cached)}
                }
            }
            if !manual,self.lyrics.isEmpty,self.plainLyrics.isEmpty,item.url.pathExtension.lowercased()=="mp3"{
                let embedded=await Task.detached(priority:.utility){OMPMusicFileTags.readLyrics(item.url)}.value
                guard !Task.isCancelled,self.current?.id==id else{return}
                self.lyrics=embedded.timed;self.plainLyrics=embedded.plain
            }
            guard self.onlineMetadata,!Task.isCancelled,self.current?.id==id else{return}
            let duration=(try? await asset.load(.duration))?.seconds ?? 0
            let artworkTitle=title,artworkArtist=performer
            async let artwork:Void=self.refreshPlayingArtwork(item,title:artworkTitle,artist:artworkArtist,duration:duration,force:manual)
            if performer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,self.metadataOverrides[id]==nil,
               let pair=await OMPCoverLookup.resolveFilenameIdentity(title:title,filename:item.name,duration:duration),
               pair.count>=2,self.current?.id==id,self.onlineMetadata,!Task.isCancelled{
                title=pair[0];performer=pair[1];self.rememberSong(item,pair)
            }
            guard self.current?.id==id,self.onlineMetadata,!Task.isCancelled else{return}
            let originalTitle=title,originalArtist=performer
            async let portrait:Void=self.refreshPlayingPortrait(item,artist:originalArtist)
            if self.selectedLyrics[id]==nil,(manual || (self.lyrics.isEmpty && self.plainLyrics.isEmpty)) {
                let filename=self.metadataOverrides[id] != nil ? title:item.url.deletingPathExtension().lastPathComponent
                if let row=await EnrichmentTools.findLyrics(title:title,filename:filename,artist:performer,album:album,duration:duration),
                   self.current?.id==id,!Task.isCancelled,self.selectedLyrics[id]==nil {
                    if self.metadataOverrides[id]==nil,let pair=EnrichmentTools.canonicalSong(title:title,filename:filename,artist:performer,duration:duration,row:row),pair.count>=2{
                        title=pair[0];performer=pair[1];self.rememberSong(item,pair)
                    }
                    let synced=EnrichmentTools.lrc(row["syncedLyrics"] as? String ?? "")
                    let actual=(row["duration"] as? NSNumber)?.doubleValue ?? 0
                    self.plainLyrics=row["plainLyrics"] as? String ?? ""
                    let titleMatch=EnrichmentTools.titleSimilarity(EnrichmentTools.songTitles(originalTitle,filename,originalArtist),row["trackName"] as? String ?? "")
                    let artistMatch=EnrichmentTools.artistSimilarity(originalArtist,row["artistName"] as? String ?? "")
                    let useTiming = !synced.isEmpty && EnrichmentTools.durationCompatible(duration,actual,title:titleMatch,artist:artistMatch)
                    self.lyrics=useTiming ? synced:[]
                    if !useTiming,self.plainLyrics.isEmpty{self.plainLyrics=synced.map{$0.text}.joined(separator:"\n")}
                    self.debugEvent("lyrics-match auto title="+String(format:"%.2f",titleMatch)+" artist="+String(format:"%.2f",artistMatch)+" duration-diff="+String(format:"%.1f",abs(duration-actual))+" timed="+String(useTiming))
                    if let result=OMPManualLyric(row:row),self.selectedLyrics[id]==nil{
                        self.storeAutomaticLyrics(result,item:item,timed:useTiming)
                    }
                }
            }
            _ = await artwork
            _ = await portrait
            if OMPSongArt.load(id)==nil,!Task.isCancelled,(title != artworkTitle || performer != artworkArtist){
                await self.refreshPlayingArtwork(item,title:title,artist:performer,duration:duration)
            }
            if self.cover==nil,!Task.isCancelled,self.onlineMetadata,let portrait=await OMPCoverLookup.artistFallback(performer),self.current?.id==id,!Task.isCancelled{self.rememberArtistArtwork(portrait,item)}
            if self.current?.id==id,!Task.isCancelled{self.metadataStatus=self.lyrics.isEmpty ? (self.plainLyrics.isEmpty ? "No timed lyrics found":""):"Timed lyrics ready"}
        }
    }
    func searchSubtitles(query:String = "") {
        guard let item=current,item.kind == .video,item.url.isFileURL,onlineMetadata else{metadataStatus="Enable online lookup to find subtitles";return}
        subtitleTask?.cancel();subtitleChoices=[];metadataStatus="Searching subtitles…"
        let (defaultTitle,defaultYear)=EnrichmentTools.titleYear(item.url)
        let entered=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let title=entered.isEmpty ? defaultTitle:entered
        let year=entered.isEmpty ? defaultYear:nil
        let lang=subtitleLanguage,key=subtitleKey,token=subtitleToken,backupKey=subdlKey
        subtitleTask=Task { @MainActor [weak self] in
            guard let self else{return}
            var collected:[SubtitleChoice]=[]
            if !key.isEmpty { do {
                var params=[("query",title),("languages",lang),("order_by","download_count"),("order_direction","desc")]
                if let year{params.append(("year",year))}
                guard let url=EnrichmentTools.url("https://api.opensubtitles.com/api/v1/subtitles",params) else{return}
                var headers=["Api-Key":key,"Accept":"application/json"]
                if !token.isEmpty{headers["Authorization"]="Bearer "+token}
                let data=try await EnrichmentTools.json(url,headers:headers)
                let rows=data["data"] as? [[String:Any]] ?? []
                let choices=rows.flatMap { row -> [SubtitleChoice] in
                    guard let a=row["attributes"] as? [String:Any],let files=a["files"] as? [[String:Any]] else{return[]}
                    return files.compactMap { f in
                        guard let id=f["file_id"] as? Int else{return nil}
                        return SubtitleChoice(id:id,name:f["file_name"] as? String ?? "Subtitle",language:a["language"] as? String ?? lang,release:a["release"] as? String ?? "",downloads:a["download_count"] as? Int ?? 0,hearingImpaired:a["hearing_impaired"] as? Bool ?? false)
                    }
                }
                guard self.current?.id==item.id,!Task.isCancelled else{return}
                collected=choices
            }catch{if Task.isCancelled{return}}
            }
            if !backupKey.isEmpty,!Task.isCancelled {
                let codes=["vi":"VI","en":"EN","zh":"ZH","ja":"JA","ko":"KO","fr":"FR","de":"DE","es":"ES","ru":"RU","th":"TH","id":"ID","ar":"AR"]
                var params=[("api_key",backupKey),("film_name",title),("languages",codes[lang] ?? lang.uppercased()),("subs_per_page","20"),("unpack","1"),("client","custom_integration")]
                if let year{params.append(("year",year))}
                let episodePattern = #"(?i)S(\d{1,2})E(\d{1,3})"#
                let file=item.url.deletingPathExtension().lastPathComponent
                var season:Int?,episode:Int?
                if let match=try? NSRegularExpression(pattern:episodePattern).firstMatch(in:file,range:NSRange(file.startIndex...,in:file)),
                   let sr=Range(match.range(at:1),in:file),let er=Range(match.range(at:2),in:file){
                    season=Int(file[sr]);episode=Int(file[er])
                }
                if let season,let episode {params.append(("type","tv"));params.append(("season_number",String(season)));params.append(("episode_number",String(episode)))}
                else{params.append(("type","movie"))}
                if let u=EnrichmentTools.url("https://api.subdl.com/api/v1/subtitles",params),
                   let row=try? await EnrichmentTools.json(u),let results=row["results"] as? [[String:Any]],let first=results.first,
                   EnrichmentTools.songKey(first["name"] as? String ?? "")==EnrichmentTools.songKey(title),
                   year==nil || (first["year"] as? NSNumber)?.stringValue==year,
                   let subs=row["subtitles"] as? [[String:Any]] {
                    var seen=Set<String>()
                    for sub in subs {
                        for file in sub["unpack_files"] as? [[String:Any]] ?? [] {
                            guard let name=file["name"] as? String,name.lowercased().hasSuffix(".srt"),
                                  let rel=file["url"] as? String,rel.hasPrefix("/subtitle/"),!rel.contains(".."),seen.insert(rel).inserted,
                                  let url=URL(string:"https://dl.subdl.com"+rel),url.host=="dl.subdl.com" else{continue}
                            if let season,let episode {
                                guard (file["season"] as? Int)==season,(file["episode"] as? Int)==episode else{continue}
                            }
                            let language=file["language"] as? String ?? ""
                            guard language.uppercased()==(codes[lang] ?? lang.uppercased()) else{continue}
                            collected.append(SubtitleChoice(id:-1-seen.count,name:"[SubDL] "+name,language:language,release:file["release_name"] as? String ?? "",downloads:0,hearingImpaired:file["hi"] as? Bool ?? false,directURL:url))
                        }
                    }
                }
            }
            // Documented guest API: no registration or credentials, bounded requests.
            if collected.isEmpty,!Task.isCancelled,!title.isEmpty,
               let endpoint=EnrichmentTools.url("https://subtitles.website/strapi/api/search/subtitles",[("title",title),("language",lang),("format","srt")]){
                if let payload=try? await EnrichmentTools.json(endpoint,timeout:12),
                   let rows=payload["data"] as? [[String:Any]]{
                    var ids=Set<String>()
                    let rawFile=item.url.deletingPathExtension().lastPathComponent
                    let episodePattern = #"(?i)S\d{1,2}E\d{1,3}"#
                    let episode=rawFile.range(of:episodePattern,options:.regularExpression).map{String(rawFile[$0]).lowercased()}
                    for row in rows.prefix(100){
                        guard let doc=row["id"] as? String,doc.range(of:#"^[A-Za-z0-9_-]{1,100}$"#,options:.regularExpression) != nil,ids.insert(doc).inserted,
                              let film=row["film_title"] as? String,EnrichmentTools.songKey(film)==EnrichmentTools.songKey(title),
                              let language=row["language"] as? [String:Any],let code=language["code"] as? String,code.lowercased()==lang.lowercased(),
                              (row["format"] as? String)?.lowercased()=="srt" else{continue}
                        let release=row["release"] as? String ?? film
                        if let episode,!release.lowercased().contains(episode){continue}
                        if let year,let range=release.range(of:#"\b(?:19|20)\d{2}\b"#,options:.regularExpression),String(release[range]) != year{continue}
                        collected.append(SubtitleChoice(id:-100000-ids.count,name:"[Subtitle Search] "+release,language:code,release:release,downloads:row["downloads"] as? Int ?? 0,hearingImpaired:false,guestDocumentID:doc))
                    }
                }
            }
            guard self.current?.id==item.id,!Task.isCancelled else{return}
            var seen=Set<Int>();self.subtitleChoices=collected.filter{seen.insert($0.id).inserted}
            self.metadataStatus="Found \(self.subtitleChoices.count) subtitle versions"
        }
    }
}
