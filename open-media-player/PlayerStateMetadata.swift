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
    func restoreTiming(_ item:MediaEntry){
        let lyric=item.kind == .music ? (lyricOffsets[item.id] ?? 0):0
        let subtitle=item.kind == .video ? (subtitleOffsets[item.id] ?? 0):0
        if lyricOffset != lyric{lyricOffset=lyric}
        if subtitleOffset != subtitle{subtitleOffset=subtitle}
    }
    func adjustLyricTiming(_ delta:Double,reset:Bool=false){
        guard let item=current,item.kind == .music else{return}
        lyricOffset = reset ? 0 : max(-3600,min(3600,lyricOffset+delta))
        if lyricOffset == 0{lyricOffsets.removeValue(forKey:item.id)}else{lyricOffsets[item.id]=lyricOffset}
        UserDefaults.standard.set(lyricOffsets,forKey:"media.lyricOffsets.v1")
    }
    func adjustSubtitleTiming(_ delta:Double,reset:Bool=false){
        guard let item=current,item.kind == .video else{return}
        subtitleOffset = reset ? 0 : max(-3600,min(3600,subtitleOffset+delta))
        if subtitleOffset == 0{subtitleOffsets.removeValue(forKey:item.id)}else{subtitleOffsets[item.id]=subtitleOffset}
        UserDefaults.standard.set(subtitleOffsets,forKey:"media.subtitleOffsets.v1")
        applySubtitleTiming()
    }
    func applySubtitleTiming(){
        guard current?.kind == .video,subtitleOffset.isFinite else{return}
        // Match lyrics: positive offset advances the text; VLC delay uses the opposite sign.
        let delay = Int((-subtitleOffset*1_000_000).rounded())
        if player.currentVideoSubTitleDelay != delay{player.currentVideoSubTitleDelay=delay}
    }
    func applyVolume(){
        let remote=casting && !castPhotoMode
        let baseGain=remote ? castVolume:(systemVolumeActive ? 1.0 : max(0,min(1,volume)))
        // Do not drive renderer volume with transient local fade ramps.
        let lanSilence = lanTVAudioActive && current?.kind == .music
        let mutedForSlideshow = slideshowRunning && current?.kind == .video && slideshowVideoAudioMode == "mute-video"
        let target:Int32=remote ? Int32((baseGain*100).rounded()):((startupPausePending || lanSilence || mutedForSlideshow) ? 0:Int32((baseGain*seekGain*trackGain*100).rounded()))
        if let bg=slideshowVideoMusicPlayer{
            let bgFactor=slideshowVideoAudioMode == "duck" ? 0.22 : 1.0
            let bgTarget=Int32(max(0,min(100,(baseGain*bgFactor*100).rounded())))
            if bg.audio?.volume != bgTarget{bg.audio?.volume=bgTarget}
        }
        guard let audio=player.audio else{return}
        if lastAppliedAudio === audio && lastAppliedAudioVolume == target{return}
        audio.volume=target
        lastAppliedAudio=audio
        lastAppliedAudioVolume=target
        if remote{castVolumeReadAfter=ProcessInfo.processInfo.systemUptime+1.0}
    }
    // VLC reports session gain; some renderers do not expose hardware volume.
    // Read only when connected and stable, and never echo it back to the device.
    func refreshCastVolume(){
        guard casting,!castPhotoMode,!castConnecting,!pendingVideo,player.isPlaying,
              ProcessInfo.processInfo.systemUptime>=castVolumeReadAfter,let audio=player.audio,
              lastAppliedAudio === audio else{return}
        castVolumeReadAfter=ProcessInfo.processInfo.systemUptime+1.0
        let reported=audio.volume
        guard reported>=0,reported<=100 else{return}
        let value=Double(reported)/100
        if abs(value-castVolume)>=0.011{castVolume=value;lastAppliedAudioVolume=reported;publishVolume(value)}
    }
    func cancelTrackTransition(){trackTimer?.invalidate();trackTimer=nil;pendingTrack=nil;trackPhase=0;trackGain=1;applyVolume()}
    func finishEffectsImmediately(){
        // Complete a requested track change or seek rather than dropping it.
        let next=pendingTrack
        let target=fadePhase==1 ? fadeRequested:nil
        cancelTrackTransition();cancelSeekFade()
        if let next{loadNow(next)}
        else if let target{commitSeek(target)}
    }
    func transitionTrack(_ item:MediaEntry){
        guard effectsEnabled,current?.kind == .music,item.kind == .music,volume>0,player.isPlaying || trackPhase != 0 else{load(item);return}
        cancelSeekFade()
        if item.id==current?.id,pendingTrack != nil{cancelTrackTransition();return}
        pendingTrack=item
        // Repeated presses update the destination, never extend the original deadline.
        if trackPhase==1{return}
        trackFromGain=trackGain;trackPhase=1;trackStarted=ProcessInfo.processInfo.systemUptime
        if trackTimer==nil{let timer=Timer(timeInterval:0.01,repeats:true){[weak self] _ in self?.tickTrackTransition()};trackTimer=timer;RunLoop.main.add(timer,forMode:.common)}
    }
    func tickTrackTransition(){
        let now=ProcessInfo.processInfo.systemUptime
        let t=now-trackStarted
        switch trackPhase{
        case 1:
            let p=min(1,t/0.05);trackGain=trackFromGain*(1-p*p*(3-2*p));applyVolume()
            if p>=1,let item=pendingTrack{pendingTrack=nil;trackPhase=2;trackStarted=now;loadNow(item);applyVolume()}
        case 2:
            if player.isPlaying {trackPhase=3;trackStarted=now}else if t>4{cancelTrackTransition()}
        case 3:
            let p=min(1,t/0.10);trackGain=p*p*(3-2*p);applyVolume();if p>=1{cancelTrackTransition()}
        default:cancelTrackTransition()
        }
    }
    func cancelSeekFade(){seekFadeTimer?.invalidate();seekFadeTimer=nil;fadeRequested=nil;fadePhase=0;seekGain=1;applyVolume()}
    func commitSeek(_ target:Double){
        if startupNativeRefresh != nil{noteStartupNativeRefresh("seek_committed")}
        startupNativeRefresh=nil
        disarmStartupNativeLoss()
        defer{restoreRegularPollingAfterAction()}
        guard canSeek else{return}
        if current?.kind == .music{lanLyricSeekRevision=UUID()}
        if Self.fieldTraceEnabled,current?.kind == .video,current?.url.isFileURL == true{
            let times=String(format:"uptime=%.3f clock=%.3f target=%.3f",ProcessInfo.processInfo.systemUptime,Double(player.time.intValue)/1000,target)
            NSLog("%@","OMP_FIELD_TRACE seek "+times+" native=\(player.hasVideoOut ? 1:0) cpu=\(useFrameOutput ? 1:0)")
        }
        seekTarget=target;seekDeadline=Date().addingTimeInterval(2)
        // A paused native video may report its old clock until playback resumes.
        // Preserve the requested target across unrelated UI actions just as for music.
        let localSeek=current.map{[MediaKind.music,.video].contains($0.kind) && $0.url.isFileURL} ?? false
        pausedLocalSeek=localSeek && !casting && !player.isPlaying ? target:nil
        player.position=Float(target/duration)
        if !startupPausePending{saveSession()}
    }
    func tickSeekFade(){
        guard let target=fadeRequested,canSeek else{cancelSeekFade();return}
        let now=ProcessInfo.processInfo.systemUptime
        let elapsedPhase=now-fadeStart
        switch fadePhase {
        case 1:
            let p=min(1,max(0,elapsedPhase/seekFadeOut))
            seekGain=fadeStartGain*(1-p*p*(3-2*p));applyVolume()
            if p>=1{commitSeek(target);fadePhase=2;fadeStart=now}
        case 2:
            let actual=Double(player.time.intValue)/1000
            if abs(actual-target)<0.7 || elapsedPhase>=0.4 || !player.isPlaying{fadePhase=3;fadeStart=now}
        case 3:
            let p=min(1,max(0,elapsedPhase/seekFadeIn))
            seekGain=p*p*(3-2*p);applyVolume()
            if p>=1{completedSeekFades+=1;cancelSeekFade()}
        default:cancelSeekFade()
        }
    }
    var metadataStatus:String{
        get{metadataStatusModel.value}
        set{if metadataStatusModel.value != newValue{metadataStatusModel.value=newValue}}
    }
    func bumpArtworkRevision(_ id:String,notifyPlayer:Bool=true){
        if notifyPlayer{objectWillChange.send()}
        artRevisions[id,default:0]+=1
        if !notifyPlayer{OMPArtworkChanges.send(id)}
    }
    func setLocalPresentationVisible(_ visible:Bool){
        guard localPresentationVisible != visible else{return}
        localPresentationVisible=visible
        if sleepDeadline != nil,!legacySleepTimerCadence{configureSleepTimer()}
        if !visible{
            libraryMetadataTask?.cancel()
            warmupTask?.cancel();warmupTask=nil
        }else if legacyResumeMetadataSweep || current?.kind != .music || (legacyPausedResumeSweep && !playing){
            nextLibraryMetadataCheck=Date.distantPast
        }
        // While music continues playing, retain the existing sweep deadline.
        // Brief hide/show cycles must not restart bulk artwork/lyric work
        // ahead of its normal 60-second cadence. Current-track enrichment,
        // explicit library rescans and metadata settings remain independent.
        refreshBackgroundVideo()
        configurePlaybackTimer()
        if visible{refresh()}
        updateDisplayPower()
    }
    var musicTagIdle:Bool{
        localPresentationVisible && !playing && !player.isPlaying && !pendingVideo && !startupPausePending && !casting && !slideshowRunning && !OMPScrollActivity.busy
    }
    func scheduleMusicTagWrite(){
        guard embedMusicMetadata,musicTagIdle,musicTagTask==nil,Date()>=nextMusicTagCheck,
              !OMPLaunchFlags.ci else{return}
        nextMusicTagCheck=Date().addingTimeInterval(8)
        musicTagTask=Task<Void,Never>{@MainActor [weak self] in
            guard let self else{return}
            defer{self.musicTagTask=nil}
            await self.writeNextIdleMusicTag()
        }
    }
    func writeNextIdleMusicTag() async {
        guard embedMusicMetadata,musicTagIdle else{return}
        let candidates:[MediaEntry]=library+items
        for item in candidates{
            guard item.kind == .music,item.url.isFileURL else{continue}
            guard item.url.pathExtension.lowercased()=="mp3",isVisibleInLibrary(item) else{continue}
            let id=item.id
            guard id != current?.id,id != photoMusic?.id else{continue}
            let pair:[String]=savedSong(id) ?? []
            let selection:OMPSelectedLyric?=selectedLyrics[id] ?? automaticLyrics[id]
            let files:[URL]=[OMPSongArt.manualFile(id),OMPSongArt.file(id)]
            let artwork:URL?=files.first(where:{FileManager.default.fileExists(atPath:$0.path)})
            let lyricID:String=selection?.result.id ?? ""
            let isTimed:Bool=selection?.timed ?? false
            let artStamp:String=artwork.map{OMPSongArt.stamp($0)} ?? ""
            let signature=[String(describing:pair),lyricID,String(isTimed),artStamp].joined(separator:"|")
            guard musicTagAttempts[id] != signature else{continue}
            musicTagAttempts[id]=signature
            guard !pair.isEmpty || selection != nil || artwork != nil else{continue}
            let title:String=pair.first ?? ""
            let artist:String=pair.count>1 ? pair[1]:""
            let album:String=selection?.result.album ?? ""
            let plain:String=selection?.result.displayText ?? ""
            let timed:String=isTimed ? (selection?.result.synced ?? ""):""
            let url:URL=item.url
            do{
                let work=Task.detached(priority:.utility){() throws -> OMPMusicFileTags.Staged? in
                    try OMPMusicFileTags.stage(url,title:title,artist:artist,album:album,artwork:artwork,plain:plain,timed:timed)
                }
                if let staged=try await work.value{
                    defer{staged.discard()}
                    guard embedMusicMetadata,musicTagIdle,id != current?.id,id != photoMusic?.id,isVisibleInLibrary(item) else{
                        musicTagAttempts.removeValue(forKey:id)
                        return
                    }
                    try staged.commit()
                    debugEvent("music tags saved ext=mp3")
                }
            }catch{debugEvent("music tags skipped: "+error.localizedDescription)}
            return
        }
    }
    func disableSubtitles(){
        player.currentVideoSubTitleIndex = -1;selectedSubtitle="";autoSubtitleAttempted=true;subtitleSourceURL=nil
    }
    func applySubtitleStyle(){
        guard let source=subtitleSourceURL else{metadataStatus="Select an SRT subtitle to apply custom style";return}
        attachSubtitle(source)
    }
    @MainActor func reservePriorityMusicWork(_ ids:[String],token:UUID){
        for id in ids{priorityMusicWork[id,default:[]].insert(token)}
    }
    @MainActor func releasePriorityMusicWork(_ ids:[String],token:UUID){
        for id in ids{
            priorityMusicWork[id]?.remove(token)
            if priorityMusicWork[id]?.isEmpty==true{priorityMusicWork.removeValue(forKey:id)}
        }
    }
    @MainActor func hasPriorityMusicWork(_ id:String)->Bool{
        !legacyParallelMusicEnrichment && priorityMusicWork[id]?.isEmpty==false
    }
    func cacheWarmMusic(_ info:WarmMusicInfo,id:String){
        warmMusicInfo[id]=info
        warmMusicOrder.removeAll{$0==id};warmMusicOrder.append(id)
        while warmMusicOrder.count>8{warmMusicInfo.removeValue(forKey:warmMusicOrder.removeFirst())}
    }
    var activeLyric: Int? { EnrichmentTools.activeLine(lyrics,elapsed+lyricOffset) }
    var elapsed:Double{
        get{playbackClock.elapsed}
        set{
            // Explicit seeks, loads and recovery paths retain the previous
            // full-state invalidation behavior.
            guard playbackClock.elapsed != newValue else{return}
            objectWillChange.send()
            playbackClock.elapsed=newValue
        }
    }
    func publishVolume(_ value:Double){
        if value>0{lastAudibleVolume=value}
        if volumeState.value != value{volumeState.value=value}
    }
    func systemVolumeChanged(_ actual:Double?){
        latestSystemVolume=actual
        systemVolumeActive=actual != nil
        guard !casting || castPhotoMode else{return}
        publishVolume(actual ?? localVolume)
        // VLC must remain at unity when the hardware is controlling volume.
        // Track/seek fades and startup silence still work independently.
        applyVolume()
    }
    func toggleMute(){
        volume=volume==0 ? lastAudibleVolume:0
    }
    var volume:Double{
        get{volumeState.value}
        set{
            guard newValue.isFinite else{return}
            let desired=max(0,min(1,newValue))
            if casting && !castPhotoMode{
                castVolume=desired;publishVolume(desired);applyVolume();return
            }
            if systemVolumeLink?.request(desired)==true{return}
            if localVolume != desired{
                localVolume=desired
                volumePersistWork?.cancel()
                let work=DispatchWorkItem{[weak self] in
                    self?.volumePersistWork=nil
                    Self.volumePersistence.async{UserDefaults.standard.set(desired,forKey:"media.volume")}
                }
                volumePersistWork=work
                DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
            }
            publishVolume(desired)
            applyVolume()
        }
    }
}
