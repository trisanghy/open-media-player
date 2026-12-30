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
    func recordStartupElapsed(_ key:String){
        recordStartupDuration(key,(ProcessInfo.processInfo.systemUptime-benchmarkStartupPropertiesBegin)*1000)
    }
    // First synchronous view-value construction only; not SwiftUI graph
    // evaluation, compositor time, or exclusive CPU attribution.
    func startupBuildBegin(_ key:String)->TimeInterval?{
        guard OMPBenchmark.directory != nil,benchmarkStartupPhases[key]==nil else{return nil}
        return ProcessInfo.processInfo.systemUptime
    }
    func startupBuildEnd(_ key:String,_ started:TimeInterval?){
        guard let started else{return}
        recordStartupDuration(key,(ProcessInfo.processInfo.systemUptime-started)*1000)
    }
    func recordStartupDuration(_ key:String,_ milliseconds:Double){
        guard OMPBenchmark.directory != nil,benchmarkStartupPhases[key]==nil,milliseconds.isFinite,milliseconds>=0 else{return}
        benchmarkStartupPhases[key]=milliseconds
    }
    var sharedMediaViewport:OMPSharedMediaViewport{viewportState.value}
    func setMediaViewport(_ transform:OMPViewportTransform,reference:CGSize?=nil){
        let next=OMPSharedMediaViewport(transform:transform,referenceSize:transform.isDefault ? .zero:(reference ?? sharedMediaViewport.referenceSize))
        if next != sharedMediaViewport{
            viewportState.value=next
            if !videoHostAway,let kind=current?.kind,kind == .video || kind == .streams{
                videoHost?.setViewportTransform(next.transform)
            }
        }
    }
    var sleepRemaining:Int{
        get{sleepCountdown.remaining}
        set{if sleepCountdown.remaining != newValue{sleepCountdown.remaining=newValue}}
    }
    func updateDisplayPower(forceRelease: Bool = false) {
        let kind = current?.kind
        let visual = !casting && ((kind == .video || kind == .streams) && localVideoDemand && (playing || player.isPlaying || pendingVideo) && !userPausedPlayback || kind == .photos && slideshowRunning)
        let music = keepDisplayAwakeForMusic && (kind == .music && (playing || player.isPlaying) && !userPausedPlayback || kind == .photos && photoMusicPlaying)
        let desired = !forceRelease && keepDisplayAwake && (visual || music) && !OMPLaunchFlags.ci
        if desired != displayAssertion.active {
            if !desired || Date().timeIntervalSince(lastAssertionAttempt) >= 3 {
                lastAssertionAttempt = Date();displayAssertion.update(desired)
            }
        }
        if displayAssertionActive != displayAssertion.active {displayAssertionActive = displayAssertion.active;systemDisplayAssertion = nil;refreshSystemDisplayAssertion()}
    }
    func refreshSystemDisplayAssertion() {
        guard !assertionProbeRunning else{return}
        assertionProbeRunning = true
        let pid = ProcessInfo.processInfo.processIdentifier
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath:"/usr/bin/pmset")
            process.arguments = ["-g","assertions"];process.standardOutput = pipe;process.standardError = FileHandle.nullDevice
            var active: Bool?
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0,let output = String(data:data,encoding:.utf8) {
                    active = output.split(separator:"\n").contains { line in
                        line.trimmingCharacters(in:.whitespaces).hasPrefix("pid \(pid)(") &&
                        (line.contains("PreventUserIdleDisplaySleep") || line.contains("NoDisplaySleep"))
                    }
                }
            } catch {}
            let result = active
            DispatchQueue.main.async { [weak self] in self?.assertionProbeRunning = false;self?.systemDisplayAssertion = result }
        }
    }
    func startSleepTimer(minutes: Int, action: OMPSleepAction) {
        guard (1...720).contains(minutes) else{return}
        cancelSleepTimer()
        sleepAction = action;sleepResult = "";sleepDeadline = Date().addingTimeInterval(Double(minutes)*60);sleepRemaining = minutes*60
        if !OMPLaunchFlags.ci {sleepTimerAssertion.update(true)}
        configureSleepTimer()
    }
    // The countdown has no visible consumer while the local window is hidden.
    // Keep a deadline timer, not a repeating UI update, in that state.
    func configureSleepTimer(){
        sleepTimer?.invalidate();sleepTimer=nil
        guard let deadline=sleepDeadline else{return}
        let remaining=deadline.timeIntervalSinceNow
        if remaining<=0{tickSleepTimer();return}
        let liveCountdown=localPresentationVisible || legacySleepTimerCadence
        if liveCountdown{
            sleepRemaining=max(0,Int(ceil(remaining)))
        }
        let timer=Timer(timeInterval:liveCountdown ? 1:remaining,repeats:liveCountdown){[weak self] _ in
            guard let self else{return}
            self.tickSleepTimer()
            // Re-arm a one-shot if a wall-clock adjustment moved the deadline.
            if !liveCountdown,self.sleepDeadline != nil{self.configureSleepTimer()}
        }
        sleepTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func cancelSleepTimer() {
        sleepTimer?.invalidate();sleepTimer = nil;sleepDeadline = nil;sleepRemaining = 0;sleepTimerAssertion.update(false)
    }
    func tickSleepTimer() {
        guard let deadline = sleepDeadline else{return}
        let seconds = max(0,Int(ceil(deadline.timeIntervalSinceNow)))
        if sleepRemaining != seconds {sleepRemaining = seconds}
        guard seconds == 0 else{return}
        let action = sleepAction
        cancelSleepTimer()
        saveProgress();stop();updateDisplayPower(forceRelease:true)
        sleepResult = "Sleep timer finished"
        guard action != .stop else{return}
        let process = Process()
        switch action {
        case .stop: return
        case .display:
            process.executableURL = URL(fileURLWithPath:"/usr/bin/pmset");process.arguments = ["displaysleepnow"]
        case .shutdown:
            process.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
            process.arguments = ["-e","tell application \"System Events\" to shut down"]
        }
        process.standardOutput = FileHandle.nullDevice;process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] task in
            let ok = task.terminationStatus == 0
            DispatchQueue.main.async { self?.sleepResult = ok ? "Power request sent" : "Power request failed; playback stopped" }
        }
        do {try process.run()} catch {sleepResult = "Power request failed; playback stopped"}
    }
    // Keep history/habit snapshots in FIFO order, even when a deletion or
    // reset follows a rapid sequence of media opens. Only explicit mutations
    // and graceful termination wait for persistence; ordinary opens do not.
    func persistHistory(asynchronously:Bool=false){
        let snapshot=savedHistory
        let write={
            if let data=try? JSONEncoder().encode(snapshot){UserDefaults.standard.set(data,forKey:"media.history")}
        }
        if asynchronously{activityPersistence.async(execute:write)}
        else{activityPersistence.sync(execute:write)}
    }
    func installMemoryPressureWatchdog(){
        guard memoryPressureSource==nil else{return}
        let source=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        source.setEventHandler{[weak self,weak source] in
            guard let self,let source else{return}
            let critical=source.data.contains(.critical)
            Task{@MainActor [weak self] in self?.purgeInactiveImageCaches(aggressive:critical)}
        }
        memoryPressureSource=source
        source.resume()
    }
    @MainActor func purgeInactiveImageCaches(aggressive:Bool=false){
        photoNativeCache.removeAllObjects()
        if aggressive || current?.kind != .photos{photoDecodeCache.removeAllObjects()}
        OMPMediaThumbnail.trimRAMCache(aggressive:aggressive)
        OMPCoverLookup.purgeCaches()
        OMPCoverBackdropTexture.purgeCaches()
        NotificationCenter.default.post(name:Notification.Name("OMPTrimRecycledViews"),object:nil)
        if aggressive{
            let keepID=current?.id
            warmMusicInfo=warmMusicInfo.filter{$0.key==keepID}
            warmMusicOrder=keepID.flatMap{warmMusicInfo[$0] != nil ? [$0]:nil} ?? []
            preparedMusicMedia=preparedMusicMedia.filter{$0.key==keepID}
            preparedMusicURLs=preparedMusicURLs.filter{$0.key==keepID}
        }
    }
    @MainActor func prepareForTermination() {
        memoryPressureSource?.cancel();memoryPressureSource=nil
        purgeInactiveImageCaches(aggressive:true)
        cancelSleepTimer();updateDisplayPower(forceRelease:true);saveProgress()
        OMPPlaybackSessionStore.flush()
        automaticLyricPersistence.sync{}
        activityPersistence.sync{}
        resumePersistence.sync{}
        resolvedSongPersistence.sync{}
        OMPNavigationPersistence.flush()
    }

    // VLC's VideoToolbox decoder is a distinct module; avcodec-hw=none
    // on an individual media does not by itself exclude that module.
    static func playbackVLCOptions(_ configured:[String]?)->[String]{
        // Preserve VLCKit's macOS defaults on a clean install; an existing
        // VLCParams array takes precedence for every unrelated option.
        let defaults=["--play-and-pause","--no-color","--no-video-title-show","--verbose=4","--no-sout-keep","--vout=macosx","--text-renderer=freetype","--extraintf=macosx_dialog_provider","--audio-resampler=soxr"]
        var options=(configured ?? defaults).filter{option in
            let name=option.split(separator:"=",maxSplits:1).first
            return name != "--volume-save" && name != "--no-volume-save"
        }
        options.append("--no-volume-save")
        return options
    }
    static func makePlaybackPlayer(forceSoftwareDecoder:Bool=false)->VLCMediaPlayer{
        _ = configureVLCVolumePersistence
        let instance=(forceSoftwareDecoder || OMPLaunchFlags.smokeFile != nil)
            ? VLCMediaPlayer(options:["--codec=avcodec","--avcodec-hw=none"]):VLCMediaPlayer()
        if OMPLaunchFlags.smokeFile != nil{
            let logger=VLCConsoleLogger();logger.level = .debug;instance.libraryInstance.loggers=[logger]
        }
        return instance
    }
    // A stopped libVLC player can retain a vout or its old callback opaque.
    // Do not register a new frame generation against that reused native session.
    // Use the same fresh-session path for the first local video as for later
    // videos: the field report describes black output only on the first open.
    func clearOutgoingStreamHandoff(){
        outgoingStreamClearTimer?.invalidate();outgoingStreamClearTimer=nil
        outgoingStreamDeadline=0
        if let outgoing=outgoingStreamPlayer{
            outgoingStreamPlayer=nil
            outgoing.stop();outgoing.drawable=nil;outgoing.media=nil
        }
        videoHost?.clearOutgoingStreamView()
    }
    func resetPlaybackEngine(replace:Bool,forceSoftwareDecoder:Bool=false,preserveStreamFrame:Bool=false){
        var phase=OMPVideoSwipePhases.clock()
        resetEndDetection()
        clearBackgroundVideoState()
        OMPVideoSwipePhases.mark("engineResetState",&phase)
        videoSurfaceGeneration=UUID()
        let old=player
        if preserveStreamFrame && replace && !useFrameOutput && !casting, let host=videoHost {
            clearOutgoingStreamHandoff()
            old.pause()
            _ = host.beginStreamHandoff()
            outgoingStreamPlayer=old
            outgoingStreamDeadline=ProcessInfo.processInfo.systemUptime+8
            player=Self.makePlaybackPlayer(forceSoftwareDecoder:forceSoftwareDecoder)
            nativeDrawable=host.native
            host.sizingPlayer=player;host.invalidateSizing()
            let check=Timer(timeInterval:0.12,repeats:true){[weak self] _ in
                guard let self else{return}
                let expired=ProcessInfo.processInfo.systemUptime >= self.outgoingStreamDeadline
                let ready=self.player.hasVideoOut && self.player.videoSize.width>0 && self.player.isPlaying
                if expired || (ready && (self.videoHost?.bumpOutgoingStreamReadyTicks() ?? 2) >= 2){
                    self.clearOutgoingStreamHandoff()
                }
            }
            outgoingStreamClearTimer=check;RunLoop.main.add(check,forMode:.common)
            return
        }
        clearOutgoingStreamHandoff()
        old.stop();frameOutput.detach(old);old.drawable=nil;old.media=nil
        OMPVideoSwipePhases.mark("engineStopDetach",&phase)
        if replace{
            player=Self.makePlaybackPlayer(forceSoftwareDecoder:forceSoftwareDecoder)
            debugEvent(forceSoftwareDecoder ? "fresh VLC software decoder session":"fresh VLC playback session")
        }
        OMPVideoSwipePhases.mark("engineCreate",&phase)
        if let host=videoHost{host.sizingPlayer=player;host.invalidateSizing()}
        OMPVideoSwipePhases.mark("engineHost",&phase)
    }
    var castPhotoPlayer:VLCMediaPlayer{
        if let existing=castPhotoPlayerStorage{return existing}
        let instance=VLCMediaPlayer()
        castPhotoPlayerStorage=instance
        return instance
    }
    var casting:Bool{!castName.isEmpty}
    func scanCastDevices(){
        guard castScanTimer==nil else{return}
        guard castDiscovery.start() else{castStatus="Cast discovery unavailable";return}
        castDiscoveryStarted=true
        castScanning=true;castScanStarted=Date()
        if !casting{castStatus="Searching for Cast devices"}
        let timer=Timer(timeInterval:1,repeats:true){[weak self] _ in self?.refreshCastDevices()}
        castScanTimer=timer;RunLoop.main.add(timer,forMode:.common);refreshCastDevices()
    }
    // Discovery belongs to the chooser, not to ordinary local playback.
    // Never stop a discoverer supporting an active or connecting renderer.
    func suspendUnusedCastDiscovery(){
        guard !legacyCastDiscoveryLifetime,!casting,!castConnecting,castDiscoveryStarted else{return}
        castScanTimer?.invalidate();castScanTimer=nil
        castDiscovery.stop();castDiscoveryStarted=false
        if castScanning{castScanning=false}
        if !castDevices.isEmpty{castDevices=[]}
        if castStatus=="Searching for Cast devices" || castStatus=="Choose a Cast device"{castStatus=""}
    }
    func refreshCastDevices(){
        castDiscoveryPollCount &+= 1
        let devices=castDiscovery.devices().compactMap{row -> CastDevice? in
            guard let id=row["id"],let name=row["name"] else{return nil}
            return CastDevice(id:id,name:name,flags:Int(row["flags"] ?? "0") ?? 0)
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
        if devices != castDevices{castDevices=devices}
        if Date().timeIntervalSince(castScanStarted)>=12{
            castScanning=false
            if !casting,castStatus=="Searching for Cast devices"{castStatus=devices.isEmpty ? "No Cast devices found":"Choose a Cast device"}
            castScanTimer?.invalidate();castScanTimer=nil
        }
    }
    func canCast(to device:CastDevice)->Bool{
        guard let item=current,item.kind != .playlists else{return false}
        return device.flags & (item.kind == .music ? 1:2) != 0
    }
    func connectCast(_ device:CastDevice){
        guard streamSwitchTarget==nil else{return}
        guard let item=current,item.kind != .playlists else{return}
        guard canCast(to:device) else{castStatus="Unsupported media type on device";return}
        if castDeviceID==device.id{return}
        let position=castConnecting ? max(elapsed,castStartPosition):elapsed
        let switching=casting
        if switching{disconnectCast(resumeLocal:false)}
        let initialVolume=volume
        guard castDiscovery.select(device.id) else{
            if switching,item.kind != .photos{restoreLocalAfterCast(item,position:position)}
            castStatus="Cast device unavailable";return
        }
        castPhotoMode=item.kind == .photos
        if castPhotoMode{
            guard castDiscovery.apply(to:castPhotoPlayer) else{castPhotoMode=false;castDiscovery.clearSelection();castStatus="Cannot start Cast";return}
            castName=device.name;castDeviceID=device.id;castConnecting=true;castConnectionDeadline=Date().addingTimeInterval(25);sendCastPhoto()
        }else{
            cancelTrackTransition();cancelSeekFade();resetEndDetection();player.stop()
            guard castDiscovery.apply(to:player) else{_ = castDiscovery.clear(player);castDiscovery.clearSelection();restoreLocalAfterCast(item,position:position);castStatus="Cannot start Cast";return}
            castName=device.name;castDeviceID=device.id;castConnecting=true;castStartPosition=position;castConnectionDeadline=Date().addingTimeInterval(25);castStatus="Connecting to Cast device"
            localLastAudibleBeforeCast=lastAudibleVolume;castVolume=initialVolume
            castVolumeReadAfter=ProcessInfo.processInfo.systemUptime+2
            lastAppliedAudioVolume=nil;publishVolume(castVolume)
            loadNow(item,restartFromBeginning:true)
            if item.url.isFileURL && position>0{castResume=position}
        }
    }
    func disconnectCast(resumeLocal:Bool=true){
        guard casting else{return}
        let wasPhoto=castPhotoMode,position=castConnecting ? max(elapsed,castStartPosition):elapsed,item=current
        castName="";castDeviceID="";castConnecting=false;castConnectionDeadline=nil;castStartPosition=0;castPhotoMode=false;castResume=nil
        if wasPhoto{
            castPhotoPlayer.stop();_ = castDiscovery.clear(castPhotoPlayer);castPhotoPlayer.media=nil
            if let url=castPhotoURL{try? FileManager.default.removeItem(at:url)};castPhotoURL=nil
        }else{
            resetEndDetection();player.stop();_ = castDiscovery.clear(player)
            lastAudibleVolume=localLastAudibleBeforeCast
            lastAppliedAudioVolume=nil;publishVolume(latestSystemVolume ?? localVolume)
            if resumeLocal,let item,item.kind != .photos{
                restoreLocalAfterCast(item,position:position)
            }
        }
        castDiscovery.clearSelection();castStatus="Cast disconnected"
    }
    func restoreLocalAfterCast(_ item:MediaEntry,position:Double){
        loadNow(item,restartFromBeginning:true)
        if item.url.isFileURL && position>0{castResume=position}
    }
    func failCast(_ message:String){
        disconnectCast()
        castStatus=message
    }
    func updateCastConnection(running:Bool,failed:Bool,photo:Bool){
        guard casting else{return}
        if failed || (castConnecting && !running && (castConnectionDeadline.map{Date()>=$0} ?? false)){
            failCast(photo ? "Photo Cast failed":"Cast playback failed");return
        }
        if running && castConnecting{
            castConnecting=false;castConnectionDeadline=nil
            castStatus=photo ? "Sending photo (experimental)":"Sending media to Cast device"
        }
    }
    func sendCastPhoto(){
        guard casting,castPhotoMode else{return}
        guard let photo else{failCast("Cannot prepare Cast photo");return}
        let canvas=NSImage(size:NSSize(width:1920,height:1080))
        canvas.lockFocus()
        NSColor.black.setFill();NSBezierPath(rect:NSRect(x:0,y:0,width:1920,height:1080)).fill()
        let pictures=[photo]+(slideshowCompanion.map{[$0]} ?? [])
        let width:CGFloat=pictures.count==2 ? 950:1920
        for (index,image) in pictures.enumerated(){
            guard image.size.width>0,image.size.height>0 else{continue}
            let scale=min(width/image.size.width,1080/image.size.height)
            let w=image.size.width*scale,h=image.size.height*scale
            image.draw(in:NSRect(x:CGFloat(index)*(width+20)+(width-w)/2,y:(1080-h)/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1)
        }
        canvas.unlockFocus()
        guard let data=canvas.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),
              let jpeg=bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.9]) else{failCast("Cannot prepare Cast photo");return}
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("omp-cast-"+UUID().uuidString+".jpg")
        do{try jpeg.write(to:url,options:.atomic)}catch{failCast(error.localizedDescription);return}
        castPhotoPlayer.stop()
        if let old=castPhotoURL{try? FileManager.default.removeItem(at:old)}
        castPhotoURL=url
        let media=VLCMedia(url:url)
        media.addOption(":image-duration=-1");media.addOption(":image-fps=25/1")
        castPhotoPlayer.media=media;castPhotoPlayer.play()
        castConnecting=true;castConnectionDeadline=Date().addingTimeInterval(25);castStatus="Connecting to Cast device"
    }
}
