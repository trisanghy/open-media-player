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
    func disarmStartupNativeLoss(){
        startupNativeLossArmed=false;startupNativeLoss=OMPStartupNativeLoss()
    }
    func startupNativeLossNeedsRecovery(actual:Double,length:Double,running:Bool)->Bool{
        guard startupNativeLossArmed else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        guard now-startupNativeLossBegin<8,videoRecoveryAttempts==0,
              let item=current,item.kind == .video,item.url.isFileURL,
              !useFrameOutput,!casting,!videoHostAway,tvPresentationWindow==nil,
              !userPausedPlayback,!startupPausePending,pendingResume==nil,
              seekTarget==nil,pausedLocalSeek==nil,pendingTrack==nil,castResume==nil,
              videoOutputRetryPosition==nil,fadePhase==0,!endHandled,Date()>=audioSeekUntil,
              suspendedVideo==nil,videoRestoreRetry==nil,now>=videoRestoreGraceUntil else{
            disarmStartupNativeLoss();return false
        }
        // A SwiftUI drawable can temporarily detach during startup. Keep
        // the bounded watchdog armed, but never count invisible samples.
        guard localVideoDemand,videoSurfaceVisible else{
            startupNativeLoss.interrupt();return false
        }
        let nativeOutput=player.hasVideoOut
        let selectedVideo=player.currentVideoTrackIndex>=0
        // VLCKit may report buffering while isPlaying and its clock advances.
        // A stationary clock cannot satisfy the observer's progress guard.
        // Retain prior vout evidence across transient state/length changes.
        guard !pendingVideo,running,(player.state == .playing || player.state == .buffering),
              selectedVideo,actual.isFinite,actual>=0,
              length.isFinite,length>3,actual<length-1.5 else{
            startupNativeLoss.interrupt(output:running && selectedVideo && nativeOutput);return false
        }
        guard startupNativeLoss.observe(now:now,clock:actual,output:nativeOutput) else{return false}
        disarmStartupNativeLoss()
        recordStartupElapsed("startup_native_loss_recovery_elapsed_ms")
        return true
    }
    func noteStartupNativeRefresh(_ status:String){
        guard Self.fieldTraceEnabled,status != startupNativeRefreshTraceStatus else{return}
        startupNativeRefreshTraceStatus=status
        NSLog("%@","OMP_FIELD_TRACE startup_refresh status="+status)
    }
    func refreshStartupNativeDrawable(actual:Double,length:Double,running:Bool){
        guard var probe=startupNativeRefresh else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard now<probe.deadline else{
            noteStartupNativeRefresh("expired");startupNativeRefresh=nil;return
        }
        guard probe.generation==playbackGeneration else{
            noteStartupNativeRefresh("generation_changed");startupNativeRefresh=nil;return
        }
        guard let item=current,item.kind == .video,item.url.isFileURL,
              videoRecoveryAttempts==0,!useFrameOutput,!casting,!videoHostAway,tvPresentationWindow==nil,
              !userPausedPlayback,!startupPausePending else{
            noteStartupNativeRefresh("session_excluded");startupNativeRefresh=nil;return
        }
        guard pendingResume==nil else{
            noteStartupNativeRefresh("resume_pending");startupNativeRefresh=nil;return
        }
        guard seekTarget==nil,pausedLocalSeek==nil,pendingTrack==nil,castResume==nil,
              videoOutputRetryPosition==nil,fadePhase==0,!endHandled,Date()>=audioSeekUntil else{
            noteStartupNativeRefresh("interaction");startupNativeRefresh=nil;return
        }
        guard suspendedVideo==nil,videoRestoreRetry==nil else{
            noteStartupNativeRefresh("suspended");startupNativeRefresh=nil;return
        }
        // VLCKit can report buffering even while its native clock advances.
        // Allow only a measured advance between consecutive buffering samples.
        let state=player.state
        let playbackReady=probe.allowsPlayback(playing:state == .playing,buffering:state == .buffering,
                                               running:running,pending:pendingVideo,actual:actual)
        startupNativeRefresh=probe
        guard playbackReady else{noteStartupNativeRefresh("waiting_playing");return}
        guard player.isSeekable else{noteStartupNativeRefresh("waiting_seekable");return}
        guard player.hasVideoOut,player.currentVideoTrackIndex>=0 else{noteStartupNativeRefresh("waiting_native");return}
        guard localVideoDemand,videoSurfaceVisible,now>=videoRestoreGraceUntil,
              let drawable=nativeDrawable,(player.drawable as? NSView) === drawable else{
            noteStartupNativeRefresh("waiting_surface");return
        }
        guard let position=probe.target(now:now,actual:actual,length:length) else{
            noteStartupNativeRefresh("waiting_clock");return
        }
        // Native vout existence does not prove that its pixels are visible.
        // A single same-position seek uses the path that restored the field
        // symptom without restarting the player or publishing a fake clock.
        startupNativeRefresh=nil
        disarmStartupNativeLoss()
        player.position=position
        debugEvent("Startup native video: one same-position seek refresh")
        NSLog("OMP startup native video same-position refresh at %.3f s",actual)
        noteStartupNativeRefresh("requested")
    }
    var videoOutputReady: Bool { useFrameOutput ? frameOutput.frameCount >= 2 : player.hasVideoOut }
    // Only read the existing output state; never change decoder or drawable readiness.
    var startupTransportWaitingForVideo:Bool {
        externalOpenRevision == 1 && current?.kind == .video && !videoOutputReady
    }
    // Only the first explicit video document; never alter the native
    // drawable, playback clock, recovery or the existing forced deadlines.
    var startupColdVideoAwaitingClock:Bool{
        externalOpenRevision == 1 && current?.kind == .video && (!videoOutputReady || !elapsed.isFinite || elapsed<=0)
    }
    var startupCriticalVariantEligible:Bool{
        !legacyEagerSystemControls && !legacyEagerLibraryRefresh
    }
    // Cold local video owns the startup budget. Native output + advancing clock
    // are readiness proxies, not proof of visible pixels. Never alter VLC's
    // drawable, seek, pause/resume or recovery to satisfy this barrier.
    var startupVideoPriorityActive:Bool{
        guard !OMPLaunchFlags.ci,OMPLaunchFlags.layoutReport==nil else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        if current==nil,startupLibraryExternalPending{return now-startupVideoPriorityCreatedAt<6}
        guard startupVideoPriorityGeneration==playbackGeneration,current?.kind == .video,
              now<startupVideoPriorityDeadline,!videoStartupFailed else{return false}
        if videoOutputReady,!pendingVideo,pendingResume==nil,seekTarget==nil{
            if userPausedPlayback{return false}
            if playing,lastPlayingPosition>=0.5,now>=startupVideoPriorityDeadline-4.5{return false}
        }
        return true
    }
    // A shared release epoch spreads the deferred main-thread work over
    // separate turns instead of waking every startup task on the same frame.
    // The native renderer and the existing six-second fallback stay unchanged.
    func startupDeferredWorkReady(settleDelay:TimeInterval)->Bool{
        if startupVideoPriorityActive{
            startupVideoPriorityReleasedAt=nil
            return false
        }
        guard !OMPLaunchFlags.ci,OMPLaunchFlags.layoutReport==nil,
              startupVideoPriorityGeneration==playbackGeneration,current?.kind == .video else{return true}
        let now=ProcessInfo.processInfo.systemUptime
        if startupVideoPriorityReleasedAt==nil{startupVideoPriorityReleasedAt=now}
        return now-(startupVideoPriorityReleasedAt ?? now)>=settleDelay
    }
    @MainActor func waitForStartupVideoPriority(settleDelay:TimeInterval=0) async -> Bool{
        while !startupDeferredWorkReady(settleDelay:settleDelay){
            do{try await Task.sleep(nanoseconds:50_000_000)}catch{return false}
        }
        return !Task.isCancelled
    }
    var debugRecoveryCount:Int{videoRecoveryAttempts}
    func startSystemVolumeLinkIfAllowed(){
        guard !OMPLaunchFlags.ci,!OMPBenchmark.active,systemVolumeLink==nil else{return}
        let link=OMPSystemVolumeLink();systemVolumeLink=link
        link.start{[weak self] actual in self?.systemVolumeChanged(actual)}
    }
    func reportedPlaybackLength(at actual:Double)->Double{
        let stableMusic=current?.kind == .music && current?.url.isFileURL == true &&
            playing && !casting && !startupPausePending && pendingResume==nil &&
            seekTarget==nil && pausedLocalSeek==nil && pendingTrack==nil &&
            actual>0 && lastPlayingLength>0 && actual<lastPlayingLength-5
        let now=ProcessInfo.processInfo.systemUptime
        if stableMusic,let sample=musicDurationSample,
           sample.generation==playbackGeneration,now-sample.uptime<1,
           sample.length>0{return sample.length}
        // HLS window length can fluctuate by milliseconds. A bounded native
        // sample avoids repeatedly invalidating the entire SwiftUI player
        // while leaving the playback clock and recovery polling untouched.
        let stableStream = !legacyStreamDurationPolling && !OMPLaunchFlags.ci &&
            current?.kind == .streams && playing && !casting && !videoHostAway &&
            tvPresentationWindow==nil && !userPausedPlayback && !pendingVideo &&
            !startupPausePending && pendingResume==nil && seekTarget==nil &&
            pausedLocalSeek==nil && pendingTrack==nil && streamSwitchTarget==nil &&
            castResume==nil && videoRestoreRetry==nil && videoOutputRetryPosition==nil &&
            streamOpeningDeadline==nil && !streamStartupTimedOut && fadePhase==0 &&
            player.state == .playing
        if stableStream,let sample=streamDurationSample,
           sample.generation==playbackGeneration,sample.visible==localPresentationVisible,
           now-sample.uptime<0.75,sample.length>0{return sample.length}
        let value=max(OMPPlaybackEndObserver.duration(player),max(0,Double(player.media?.length.intValue ?? 0)/1000))
        if stableMusic,value.isFinite,value>0{
            musicDurationSample=(playbackGeneration,now,value)
        }else{musicDurationSample=nil}
        if stableStream,value.isFinite,value>0{
            streamDurationSample=(playbackGeneration,now,value,localPresentationVisible)
        }else{streamDurationSample=nil}
        return value
    }
    func restoreRegularPollingAfterAction(){
        // Only the deep idle interval needs an immediate reschedule.
        if let timer,timer.timeInterval==2{configurePlaybackTimer()}
    }
    func configurePlaybackTimer(){
        // Never slow the video/stream recovery path, external display, seek,
        // or startup transitions. Background steady-state music needs no UI cadence.
        let quiet = !localPresentationVisible && !casting && !videoHostAway && tvPresentationWindow==nil &&
            (current==nil || current?.kind == .music || backgroundVideoAudioOnly) && !pendingVideo &&
            !startupPausePending && pendingResume==nil && seekTarget==nil &&
            pausedLocalSeek==nil && pendingTrack==nil && streamSwitchTarget==nil &&
            !OMPLaunchFlags.ci
        let idleVisible = localPresentationVisible && (current==nil || current?.kind == .music) && !playing && !player.isPlaying && !casting && !pendingVideo && !startupPausePending && pendingResume==nil && seekTarget==nil && pausedLocalSeek==nil && pendingTrack==nil && streamSwitchTarget==nil && !OMPLaunchFlags.ci
        // Confirm that the local picture is already suspended and VLC has
        // actually paused. Keep startup, playback, recovery and external
        // outputs on their original polling intervals.
        let deepPaused = quiet && !legacyHiddenPausePolling && !debugEnabled &&
            (current?.kind == .video || current?.kind == .streams) &&
            userPausedPlayback && !playing && backgroundVideoAudioOnly &&
            videoRestoreRetry==nil && videoOutputRetryPosition==nil &&
            castResume==nil && streamOpeningDeadline==nil && fadePhase==0 &&
            player.state == .paused && !player.isPlaying
        let interval:TimeInterval = deepPaused ? 2:(quiet ? (player.isPlaying ? 0.75:1.0):(idleVisible ? 0.35:0.15))
        if let timer, timer.isValid,abs(timer.timeInterval-interval)<0.001{return}
        timer?.invalidate()
        let playbackTimer=Timer(timeInterval:interval,repeats:true){[weak self] _ in self?.refresh()}
        playbackTimer.tolerance=(quiet || idleVisible) ? interval*0.10:0
        timer=playbackTimer;RunLoop.main.add(playbackTimer,forMode:.common)
    }
    func refresh() {
        defer{configurePlaybackTimer();startInitialLibraryRefreshIfReady()}
        guard streamSwitchTarget==nil else{return}
        // An existing transport tick also checks an overdue hidden deadline,
        // including after a forward wall-clock change, without publishing UI ticks.
        if !localPresentationVisible,!legacySleepTimerCadence,
           let deadline=sleepDeadline,deadline.timeIntervalSinceNow<=0{
            tickSleepTimer()
        }
        var nowPlayingSample:(time:Double,running:Bool)?
        defer { syncSystemControls(sample:nowPlayingSample);updateDisplayPower();sampleVideoDebug() }
        scheduleMusicTagWrite()
        // Resume deferred bulk enrichment only while the local UI is visible.
        if localPresentationVisible,current?.kind != .video,current?.kind != .streams,onlineMetadata,libraryMetadataTask==nil,Date()>=nextLibraryMetadataCheck{
            nextLibraryMetadataCheck=Date().addingTimeInterval(60)
            scheduleLibraryMetadata()
        }
        guard current != nil else{return}
        refreshBackgroundVideo()
        if current?.kind == .photos{
            refreshPhotoMusic()
            if castPhotoMode{updateCastConnection(running:castPhotoPlayer.isPlaying,failed:castPhotoPlayer.state == .error,photo:true)}
            return
        }
        let actual=max(0,Double(player.time.intValue) / 1000)
        var shown=actual
        if let target=pausedLocalSeek{
            shown=target
            if player.isPlaying && !userPausedPlayback && !startupPausePending && canSeek{
                pausedLocalSeek=nil;seekTarget=target;seekDeadline=Date().addingTimeInterval(2)
                if abs(actual-target)>(current?.kind == .music ? 0.15:0.6){player.position=Float(target/duration)}
            }
        }else if let target=seekTarget{
            if fadePhase != 1 && (abs(actual-target)<(current?.kind == .music ? 0.15:0.6) || Date()>=seekDeadline){seekTarget=nil}else{shown=target}
        }
        if abs(elapsed-shown)>0.015{
            // A suspended local video still has an audio clock but no local,
            // PiP, Cast or TV picture to update. Do not invalidate its mounted
            // native video host for ordinary background clock ticks.
            let quietVideoClock=current?.kind == .video && !localVideoDemand &&
                backgroundVideoAudioOnly && !pendingVideo && !startupPausePending && pendingResume==nil
            // Both windowed and fullscreen transports already subscribe to
            // playbackClock directly. Steady local video/IPTV clock ticks do
            // not need to rebuild the whole player layout or native drawable.
            // Preserve external/PiP/Cast and every transition/recovery path.
            let steadyVideoClock = !legacyVideoClockInvalidation &&
                (current?.kind == .video || current?.kind == .streams) &&
                !casting && !videoHostAway && tvPresentationWindow==nil &&
                !pendingVideo && !startupPausePending && pendingResume==nil &&
                pendingTrack==nil && castResume==nil && videoOutputRetryPosition==nil &&
                !userPausedPlayback && fadePhase==0 && !endHandled
            if (current?.kind == .music || quietVideoClock || steadyVideoClock) && playing && seekTarget==nil && pausedLocalSeek==nil{
                playbackClock.elapsed=shown
            }else{elapsed=shown}
        }
        let reportedLength=reportedPlaybackLength(at:actual)
        let length=reportedLength>0 ? reportedLength:lastPlayingLength
        if duration != length{duration=length}
        let running=player.isPlaying
        nowPlayingSample=(actual,running)
        sampleFieldTrace(actual:actual,running:running)
        let visiblePlaying=running && !startupPausePending
        if playing != visiblePlaying{playing=visiblePlaying}
        if let resume=pendingResume,running,duration>0,player.isSeekable {
            pendingResume=nil
            if resume.isFinite,resume>0,resume<duration-0.5 {commitSeek(resume);elapsed=resume}
        }
        if startupPausePending{
            if startupPauseIssued && player.state == .paused{
                startupPausePending=false;startupPauseIssued=false;applyVolume();saveSession()
            }else if !startupPauseIssued && running && pendingResume==nil && seekTarget==nil &&
                (current?.kind == .music || videoOutputReady){
                startupPauseIssued=true;userPausedPlayback=true;player.pause()
            }else if player.state == .error || player.state == .ended || (!pendingVideo && player.state == .stopped){
                startupPausePending=false;startupPauseIssued=false;userPausedPlayback=true;applyVolume()
            }
        }
        // Keep crash recovery checkpoints, but avoid frequent preference
        // writes for background music. Explicit pause/close/quit still save.
        let saveInterval:TimeInterval = !localPresentationVisible && (current?.kind == .music || backgroundVideoAudioOnly) ? 10:2
        if Date().timeIntervalSince(lastSaved)>=saveInterval,running,!startupPausePending,pendingResume==nil {
            lastSaved=Date()
            // Reuse the clock read at the start of this tick for steady
            // local music only. Explicit saves and other media query VLC.
            let sample:Double? = current?.kind == .music && !casting && seekTarget==nil && pausedLocalSeek==nil ? actual:nil
            saveProgress(periodic:true,sampledTime:sample)
        }
        if pendingVideo { startVideoIfReady() }
        if startupZeroClockNeedsRecovery(actual:actual,length:length,running:running),let item=current{
            debugEvent("Local video startup vout ready but native clock remains zero; bounded recovery")
            NSLog("OMP local video startup zero-clock watchdog requested recovery")
            recoverLocalVideo(item);return
        }
        if startupNativeLossNeedsRecovery(actual:actual,length:length,running:running),let item=current{
            debugEvent("Local video startup native output absent while clock advances; bounded recovery")
            NSLog("OMP local video startup native-output-loss watchdog requested recovery")
            recoverLocalVideo(item);return
        }
        refreshStartupNativeDrawable(actual:actual,length:reportedLength,running:running)
        if let position=castResume,running,player.isSeekable,length>0{
            castResume=nil
            if position<length-0.5{commitSeek(position)}
        }
        if casting && !castPhotoMode{
            updateCastConnection(running:running,failed:player.state == .error,photo:false)
            if !casting{return} // local player was reloaded; do not reuse remote clock state
            refreshCastVolume()
        }
        let videoKind=current?.kind == .video || current?.kind == .streams
        let videoRecoveryAllowed=videoKind && localVideoDemand && suspendedVideo==nil && ProcessInfo.processInfo.systemUptime>=videoRestoreGraceUntil
        if videoRecoveryAllowed,!casting,!pendingVideo,useFrameOutput,running,!userPausedPlayback,videoSurfaceVisible,
           frameOutput.frameCount==0,let started=videoStartedAt,Date().timeIntervalSince(started)>1.25,
           let item=current,item.kind == .video,item.url.isFileURL,player.hasVideoOut{
            debugEvent("VLC vout exists but no CPU frames; restarting session")
            recoverLocalVideo(item);return
        }
        // Audio-only media has no local video output to query on every clock tick.
        if !videoKind || casting || !localVideoDemand || suspendedVideo != nil{videoOutputDeadline=nil}
        else if !pendingVideo && videoOutputReady && running {
            videoOutputDeadline = nil
            if let position = videoOutputRetryPosition, playing, player.isSeekable, duration > 0 {
                videoOutputRetryPosition = nil
                seek(position)
            }
        } else if let deadline=videoOutputDeadline,Date()>=deadline,!userPausedPlayback,
                  let item=current,item.kind == .video,item.url.isFileURL {
            if videoRecoveryAllowed && (videoSurfaceVisible || pendingVideo){
                recoverLocalVideo(item)
                return
            }
            // A minimized or temporarily detached surface is not a decoder failure.
            videoOutputDeadline=Date().addingTimeInterval(5)
        }
        if localVideoDemand,suspendedVideo==nil,playing,current?.kind == .video,selectedSubtitle.isEmpty,let local=localSubtitles.first,!autoSubtitleAttempted{autoSubtitleAttempted=true;attachSubtitle(local)}
        let state = player.state
        if let item=current,item.kind == .streams,!casting,!userPausedPlayback,!pendingVideo{
            if player.isPlaying && (videoOutputReady || backgroundVideoAudioOnly){
                streamOpeningDeadline=nil;streamStartupTimedOut=false
                recordBestStreamVariantIfHealthy(item)
            }else if let deadline=streamOpeningDeadline,Date()>=deadline{
                streamOpeningDeadline=nil
                if streamStartupRetries<1,videoSurfaceVisible{
                    debugEvent("IPTV startup timeout; retry with fresh session")
                    let retries=streamRuntimeRetries
                    loadNow(item,restartFromBeginning:true,streamSoftwareRecovery:true)
                    streamStartupRetries=1;streamRuntimeRetries=retries
                    return
                }
                streamStartupTimedOut=true;playing=false
                debugEvent("IPTV startup timeout; manual retry available")
            }
        }
        // Recover established local IPTV only. A stream clock is evidence of
        // a stall only after it has actually advanced in this session.
        if let item=current,item.kind == .streams,!casting,!userPausedPlayback,
           !pendingVideo,!startupPausePending,!streamStartupTimedOut,streamOpeningDeadline==nil,
           videoRecoveryAllowed,videoSurfaceVisible,!backgroundVideoAudioOnly,
           !videoHostAway,tvPresentationWindow==nil,seekTarget==nil,pendingResume==nil{
            let now=ProcessInfo.processInfo.systemUptime
            if actual.isFinite,actual>0{
                if let last=streamClockPosition,abs(actual-last)>0.05{
                    if actual>last{streamClockHasAdvanced=true}
                    streamClockProgressAt=now
                }else if streamClockProgressAt==nil{streamClockProgressAt=now}
                streamClockPosition=actual
            }else{
                streamClockPosition=nil;streamClockProgressAt=nil;streamClockHasAdvanced=false
            }
            let clockStalled=streamClockHasAdvanced && (streamClockProgressAt.map{now-$0>=8} ?? false)
            let healthy=(state == .playing || state.rawValue == 7) && running && videoOutputReady && !clockStalled
            if healthy{
                streamFaultSince=nil
                if streamHealthySince==nil{streamHealthySince=now}
                if let since=streamHealthySince,now-since>=15{streamRuntimeRetries=0}
            }else{
                streamHealthySince=nil
                if streamFaultSince==nil{streamFaultSince=now}
                if let since=streamFaultSince,now-since>=6{
                    streamFaultSince=nil
                    if streamRuntimeRetries<1{
                        debugEvent("IPTV runtime stall; reconnect with fresh session")
                        loadNow(item,restartFromBeginning:true,streamSoftwareRecovery:true)
                        streamRuntimeRetries=1;streamStartupRetries=1
                        return
                    }
                    // Let VLC recover naturally if it can; do not restart
                    // repeatedly. A terminal state is still manually retryable.
                    streamFaultSince=now
                }
            }
        }else{
            streamFaultSince=nil;streamHealthySince=nil
            streamClockPosition=nil;streamClockProgressAt=nil;streamClockHasAdvanced=false
        }
        if current?.kind == .video,localVideoDemand,suspendedVideo==nil,(state == .playing || state == .paused){applySubtitleTiming()}
        if OMPLaunchFlags.smokeReport != nil, !smokeRecorded {
            smokeTicks += 1
            if smokeTicks % 4 == 1 { NSLog("VLC smoke state=%@ time=%f duration=%f playing=%@ video=%@ drawable=%@ track=%d tracks=%@ size=%@", String(describing:state),elapsed,duration,String(playing),String(player.hasVideoOut),String(describing:player.drawable),player.currentVideoTrackIndex,String(describing:player.videoTrackIndexes),NSStringFromSize(player.videoSize)) }
        }
        switch state {
        case .playing: if status != "Playing · libVLC"{status="Playing · libVLC"}
        case .paused: if status != "Paused"{status="Paused"}
        case .opening, .buffering: if status != "Buffering…"{status="Buffering…"}
        case .error:
            if let item=current,Self.confirmedMissing(item){loadNow(item);return}
            if status != "libVLC could not play this media"{status="libVLC could not play this media"}
        case .ended: if status != "Finished"{status="Finished"}
        case .stopped: if status != "Stopped"{status="Stopped"}
        default: break
        }
        if let item=current,item.kind == .video,!casting,!videoStartupFailed{
            let ready = videoOutputReady || (player.hasVideoOut && actual > 0.05) || state == .paused || state == .ended || state == .error
            if ready{
                if videoLoadingVisible{videoLoadingVisible=false}
                if videoLoadingPercent != 100{videoLoadingPercent=100}
            }else{
                let waited=max(0,ProcessInfo.processInfo.systemUptime-videoLoadingStartedAt)
                if item.url.ompIsAndroidStream || waited >= 0.25{
                    if !videoLoadingVisible{videoLoadingVisible=true}
                    let streamPct=OMPAndroidStreamProgress.shared.startupBufferPercent(for:item.url)
                    let stageFloor = state == .buffering ? 45 : (state == .opening ? 12 : 5)
                    let timeEstimate=min(95,stageFloor+Int(waited*14))
                    let nextPct=max(videoLoadingPercent,min(99,streamPct ?? timeEstimate))
                    if videoLoadingPercent != nextPct{videoLoadingPercent=nextPct}
                }
            }
        }else if videoLoadingVisible{
            videoLoadingVisible=false
        }
        if current?.kind == .streams,!casting{
            if streamStartupTimedOut{
                playing=false;status="libVLC could not play this media"
            }else if !UserDefaults.standard.bool(forKey:"media.transport.legacyStreamClockReads"),
                      running,playing,!userPausedPlayback,!startupPausePending,!pendingVideo,
                      pendingResume==nil,seekTarget==nil,pausedLocalSeek==nil,pendingTrack==nil,
                      castResume==nil,videoRestoreRetry==nil,videoOutputRetryPosition==nil,
                      fadePhase==0,streamOpeningDeadline==nil,actual.isFinite,actual>=0{
                // Stable IPTV already sampled VLC's clock and running state.
                // Do not query the same native values again for Now Playing.
                nowPlayingSample=(actual,running)
            }
            return
        }
        // VLC may reset its clock or move directly from playing to stopped.
        // Keep the last real playback position and consume EOF only once.
        if running {
            observedPlayback=true
            if actual>0{lastPlayingPosition=actual}
            if length>0{lastPlayingLength=length}
        }
        // Rewind a seekable local video just before EOF; terminal-state handling
        // below remains the fallback if VLC has already ended or stopped.
        if repeatMode == .one,current?.kind == .video,current?.url.isFileURL == true,
           running,player.isSeekable,!pendingVideo,pendingResume==nil,seekTarget==nil,
           Date()>=repeatRewindDeadline,LibraryTools.repeatVideoNearEnd(actual,length){
            repeatRewindDeadline=Date().addingTimeInterval(0.8)
            cancelTrackTransition();cancelSeekFade()
            player.position=0;elapsed=0;lastPlayingPosition=0
            return
        }
        let finiteLocal=(current?.url.isFileURL == true) && (current?.kind == .video || current?.kind == .music) && lastPlayingLength>0
        let localMusic=current?.kind == .music && current?.url.isFileURL == true && !casting
        let localVideo=current?.kind == .video && current?.url.isFileURL == true && !casting
        let prematureLocalEnd=(localMusic || localVideo) && lastPlayingLength>0 && !LibraryTools.nearEnd(max(lastPlayingPosition,audioClockPosition,actual),lastPlayingLength)
        let ended=LibraryTools.playbackEnded(observed:observedPlayback,pending:pendingVideo,handled:endHandled,ended:state == .ended && !prematureLocalEnd,stopped:state == .stopped && !prematureLocalEnd,localFinite:finiteLocal && !localMusic,lastTime:lastPlayingPosition,lastLength:lastPlayingLength)
        let stalled=audioClockStalled(actual)
        let localMediaEOF=(current?.kind == .music || current?.kind == .video) && current?.url.isFileURL == true && !casting && !pendingVideo && !startupPausePending && LibraryTools.audioEndFallback(observed:observedPlayback,handled:endHandled,userPaused:userPausedPlayback,seeking:seekTarget != nil || pendingResume != nil || Date()<audioSeekUntil,buffering:state == .buffering || state == .opening || state == .error,running:running,position:audioClockPosition,length:length,stalledFor:stalled)
        // VLC's coarse final clock sample can lag EOF by about one tick on short clips.
        // Never widen the running-clock or music fallback, nor advance during user pause/seek.
        let shortVideoEOF=localVideo && !pendingVideo && !startupPausePending &&
            LibraryTools.shortVideoEndFallback(observed:observedPlayback,handled:endHandled,userPaused:userPausedPlayback,
                seeking:seekTarget != nil || pausedLocalSeek != nil || pendingResume != nil || Date()<audioSeekUntil,
                terminalOrPaused:state == .ended || state == .stopped || state == .paused,
                running:running,position:audioClockPosition,length:length,stalledFor:stalled)
        previousState = state
        if !smokeRecorded, OMPLaunchFlags.ci,
           let output = OMPLaunchFlags.smokeReport,
           playing, actual > 0.2, videoOutputReady {
            if smokeSeekBefore == nil {
                if canSeek,!selectedSubtitle.isEmpty,lyrics.isEmpty {
                    smokeSeekBefore=actual;smokeSeekFrames=UInt(frameOutput.frameCount)
                    seek(12)
                }
                return
            }
            guard let before=smokeSeekBefore,let frames=smokeSeekFrames,
                  before<8,actual>=11.5,actual<16,UInt(frameOutput.frameCount)>frames,completedSeekFades>0,seekGain==1 else{return}
            smokeRecorded = true
            let report: [String:Any] = ["engine":"VLCKit","playing":true,"videoOutput":true,"elapsed":elapsed,"duration":duration,"renderer":useFrameOutput ? "cpu-frame-output":"native","presentedFrames":frameOutput.frameCount,"videoSeekBefore":before,"videoSeekTarget":12,"videoSeekActual":actual,"localSubtitleLoaded":true,"videoLyricsEmpty":lyrics.isEmpty,"framesBeforeSeek":frames,"seekFadeCompleted":true,"seekFadeOutMs":240,"seekFadeInMs":360]
            if let data = try? JSONSerialization.data(withJSONObject:report,options:.prettyPrinted) {
                try? data.write(to:URL(fileURLWithPath:output),options:.atomic)
            }
        }
        if !userPausedPlayback && !startupPausePending && seekTarget==nil && pendingResume==nil && Date()>=audioSeekUntil && (ended || localMediaEOF || shortVideoEOF){
            debugEvent("EOF detected source="+(ended ? "terminal-state":shortVideoEOF ? "short-video-stalled-clock":"stalled-local-clock")+" time="+String(audioClockPosition)+" length="+String(length))
            handlePlaybackEnd()
        }else if localMusic,running,playing,state == .playing || state == .buffering,
                  !startupPausePending,!userPausedPlayback,!endHandled,!pendingVideo,
                  seekTarget==nil,pausedLocalSeek==nil,pendingResume==nil,pendingTrack==nil,
                  castResume==nil,fadePhase==0,actual>0,length>0,actual<length-5,
                  actual.isFinite,Date()>=audioSeekUntil{
            // Only a completed, steady local music tick may share its
            // native clock sample. EOF/seek/recovery paths query afresh.
            nowPlayingSample=(actual,running)
        }
    }
    func handlePlaybackEnd(){
        guard !endHandled,let item=current,item.kind != .photos else{return}
        // A user-requested destination wins over an EOF arriving during its fade.
        if let target=pendingTrack{cancelTrackTransition();loadNow(target);return}
        endHandled=true
        endObserver.invalidate();endEventGeneration=UUID()
        NSLog("OMP EOF: %@ repeat=%d queue=%d",item.name,repeatMode.rawValue,navigationList(item).count)
        debugEvent("EOF handled repeat="+String(repeatMode.rawValue)+" queue="+String(navigationList(item).count))
        cancelTrackTransition();cancelSeekFade()
        if resumePositions.removeValue(forKey:item.id) != nil{persistResumePositions()}
        pendingResume=nil
        if slideshowRunning && item.kind == .video{stepSlideshow(1);return}
        if repeatMode == .one{restartFromBeginning(item);return}
        next(automatic:true)
    }
}
