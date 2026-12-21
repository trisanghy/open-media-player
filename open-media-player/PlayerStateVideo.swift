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
    func fieldTraceEvent(_ name:String,_ detail:String=""){
        guard Self.fieldTraceEnabled,fieldTraceEventCount<80 else{return}
        fieldTraceEventCount+=1
        let now=ProcessInfo.processInfo.systemUptime
        NSLog("%@","OMP_FIELD_TRACE event=\(name) uptime=\(String(format:"%.3f",now)) gen=\(playbackGeneration.uuidString.prefix(8)) cpu=\(useFrameOutput ? 1:0) vout=\(player.hasVideoOut ? 1:0) \(detail)")
    }
    // A queued main-thread turn is a scheduling diagnostic, not presentation.
    func fieldTraceChromeActivation(_ name:String){
        guard Self.fieldTraceEnabled else{return}
        fieldTraceEvent(name)
        let queued=ProcessInfo.processInfo.systemUptime
        let generation=playbackGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self,self.playbackGeneration == generation else{return}
            let delay=(ProcessInfo.processInfo.systemUptime-queued)*1000
            self.fieldTraceEvent(name+"_next_turn","queue_ms=\(String(format:"%.3f",delay))")
        }
    }
    func sampleFieldTrace(actual:Double,running:Bool){
        guard Self.fieldTraceEnabled,current?.kind == .video,current?.url.isFileURL == true,fieldTraceCount<120 else{return}
        let now=ProcessInfo.processInfo.systemUptime
        let vout=player.hasVideoOut
        if vout != fieldLastVout{fieldLastVout=vout;fieldTraceEvent("vout_edge","to=\(vout ? 1:0) clock=\(String(format:"%.3f",actual))")}
        guard now-fieldTraceLast>=0.5 else{return}
        fieldTraceLast=now;fieldTraceCount+=1
        let sub=nativeDrawable?.subviews.first
        let geometry=" nat_sub=\(nativeDrawable?.subviews.count ?? -1) nat_w=\(Int(sub?.bounds.width ?? -1)) nat_h=\(Int(sub?.bounds.height ?? -1)) nat_win=\(sub?.window != nil ? 1:0) win_vis=\(nativeDrawable?.window?.occlusionState.contains(.visible) == true ? 1:0)"
        let defaults=UserDefaults.standard
        let transportKey="media.startup.legacyEagerTransport"
        let eager=defaults.object(forKey:transportKey) != nil ? defaults.bool(forKey:transportKey) : !ProcessInfo.processInfo.arguments.contains("--omp-benchmark-dir")
        let library=defaults.bool(forKey:"media.startup.legacyEagerLibraryRegions")
        let layers=sub?.layer?.sublayers?.count ?? nativeDrawable?.layer?.sublayers?.count ?? -1
        let hidden=(sub?.isHiddenOrHasHiddenAncestor ?? nativeDrawable?.isHiddenOrHasHiddenAncestor) == true ? 1:0
        let layer=sub?.layer
        // An OpenGL layer may present successfully without a contents object.
        let layerState=" nat_layer_hidden=\(layer.map{$0.isHidden ? 1:0} ?? -1) nat_layer_opacity=\(layer?.opacity ?? -1) nat_layer_super=\(layer?.superlayer != nil ? 1:0) nat_layer_contents=\(layer?.contents != nil ? 1:0) nat_scale=\(nativeDrawable?.window?.backingScaleFactor ?? 0)"
        let times=String(format:"uptime=%.3f clock=%.3f",now,actual)+geometry+layerState+" nat_layers=\(layers) nat_hid=\(hidden) eager_transport=\(eager ? 1:0) eager_library=\(library ? 1:0)"
        NSLog("%@","OMP_FIELD_TRACE sample "+times+" running=\(running ? 1:0) native=\(player.hasVideoOut ? 1:0) cpu=\(useFrameOutput ? 1:0) frames=\(frameOutput.frameCount) track=\(player.currentVideoTrackIndex) visible=\(videoSurfaceVisible ? 1:0) demand=\(localVideoDemand ? 1:0) pending=\(pendingVideo ? 1:0) suspended=\(suspendedVideo != nil ? 1:0) seek=\(seekTarget != nil || pausedLocalSeek != nil ? 1:0) recovery=\(videoRecoveryAttempts) decoderpolicy=\(fieldStartupDecoderPolicy) "+frameOutput.callbackStats().replacingOccurrences(of:",",with:" "))
    }
    func debugEvent(_ message:@autoclosure ()->String){
        guard debugEnabled else{return}
        let line=String(format:"%.3f",ProcessInfo.processInfo.systemUptime)+" "+message()
        debugEvents.append(line)
        if debugEvents.count>600{debugEvents.removeFirst(debugEvents.count-600)}
    }
    func debugView(_ view:NSView?)->String{
        guard let view else{return "none"}
        let window=view.window
        let visible=window?.isVisible ?? false
        let frame=NSStringFromRect(view.frame),bounds=NSStringFromRect(view.bounds)
        let inWindow=NSStringFromRect(view.convert(view.bounds,to:nil))
        let layer=view.layer
        return "frame="+frame+" bounds="+bounds+" windowRect="+inWindow+" hidden="+String(view.isHiddenOrHasHiddenAncestor)+" alpha="+String(Double(view.alphaValue))+" window="+String(window?.windowNumber ?? -1)+" visible="+String(visible)+" layerOpacity="+String(layer?.opacity ?? 0)+" sublayers="+String(layer?.sublayers?.count ?? 0)
    }
    func debugVideoState()->String{
        let host=videoHost
        let kind=current?.kind.rawValue ?? "none"
        let ext=current?.url.isFileURL == true ? (current?.url.pathExtension ?? ""):"remote"
        let renderer=useFrameOutput ? "cpu-frame":"native"
        let t=String(format:"%.2f/%.2f",elapsed,duration)
        return "kind=\(kind) ext=\(ext) state=\(player.state) playing=\(player.isPlaying) clock=\(t) seekable=\(player.isSeekable) vout=\(player.hasVideoOut) size=\(NSStringFromSize(player.videoSize)) track=\(player.currentVideoTrackIndex) renderer=\(renderer) frames=\(frameOutput.frameCount) callbacks=\(frameOutput.callbackStats()) image=\(frameOutput.snapshotImage() != nil) pending=\(pendingVideo) attempts=\(videoRecoveryAttempts) pip=\(videoHostInPiP) hostInMain=\(host?.superview != nil && host?.superview === mainVideoContainer) surface=\(videoSurfaceVisible)"
    }
    func debugReport()->String{
        let info=Bundle.main.infoDictionary ?? [:]
        let header="Open Media Player Debug\nVersion: \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))\nOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\nUptime: \(ProcessInfo.processInfo.systemUptime)"
        let screens=NSScreen.screens.map{ "screen=\(NSStringFromRect($0.frame)) scale=\($0.backingScaleFactor)" }.joined(separator:"\n")
        return [header,screens,debugVideoState(),"container: "+debugView(mainVideoContainer),"host: "+debugView(videoHost),"native: "+debugView(nativeDrawable),"frames: "+debugView(frameOutput),"Recent events:",debugEvents.joined(separator:"\n")].joined(separator:"\n")
    }
    func sampleVideoDebug(){
        guard debugEnabled,Date().timeIntervalSince(debugSampleTime)>=1 else{return}
        debugSampleTime=Date()
        guard current?.kind == .video || current?.kind == .streams else{return}
        debugEvent(debugVideoState())
        let signature=[debugView(mainVideoContainer),debugView(videoHost),debugView(frameOutput),debugView(nativeDrawable)].joined(separator:" | ")
        if signature != debugLastSignature{debugLastSignature=signature;debugEvent(signature)}
    }
    var videoSurfaceVisible:Bool{
        let view:NSView?=useFrameOutput ? frameOutput:nativeDrawable
        guard let view,let window=view.window else{return false}
        return window.isVisible && !window.isMiniaturized && !view.isHiddenOrHasHiddenAncestor && view.bounds.width>1 && view.bounds.height>1
    }
    func queueVideoStart(){
        debugEvent("queue video start")
        pendingVideo=true;videoPendingSince=Date()
        videoOutputDeadline=Date().addingTimeInterval(8)
        startVideoIfReady()
    }
    func recoverLocalVideo(_ item:MediaEntry){
        guard !casting,!userPausedPlayback else{return}
        disarmStartupNativeLoss()
        guard videoRecoveryAttempts<2 else{
            pendingVideo=false;videoPendingSince=nil;videoOutputDeadline=nil
            videoStartupFailed=true;playing=false
            endObserver.invalidate();player.stop()
            NSLog("OMP video startup failed after bounded recovery: %@",String(describing:player.state))
            return
        }
        videoRecoveryAttempts+=1
        debugEvent("video recovery attempt "+String(videoRecoveryAttempts))
        let requested=max(elapsed,pendingResume ?? 0,videoOutputRetryPosition ?? 0)
        let position=duration>0 && requested>=duration-0.5 ? 0:requested
        NSLog("OMP video recovery attempt %d; pending=%@ state=%@ surface=%@",videoRecoveryAttempts,String(pendingVideo),String(describing:player.state),String(videoSurfaceVisible))
        cancelSeekFade();resetEndDetection();observedPlayback=false;lastPlayingPosition=0;lastPlayingLength=0
        let wasCPU=useFrameOutput
        // Select the decoder before creating the replacement player. A media
        // option alone cannot exclude VLC's separate VideoToolbox module.
        // Switch renderer on the first recovery; retry the fallback once.
        softwareDecode = videoRecoveryAttempts==1 ? !wasCPU : wasCPU
        resetPlaybackEngine(replace:true,forceSoftwareDecoder:softwareDecode)
        useFrameOutput=softwareDecode && frameOutput.attach(player)
        if !useFrameOutput{softwareDecode=false;player.drawable=nativeDrawable}
        player.media=makeMedia(item);videoOutputRetryPosition=position
        queueVideoStart()
    }
    // Preserve the existing VLC session and its selected tracks. Disabling the
    // video elementary stream releases its decoding/output work without a seek.
    var backgroundVideoAudioOnly:Bool{
        suspendedVideo?.generation==playbackGeneration && player.currentVideoTrackIndex<0
    }
    var localVideoDemand:Bool{
        localPresentationVisible || casting || videoHostAway || tvPresentationWindow != nil
    }
    func clearBackgroundVideoState(){
        suspendedVideo=nil;videoRestoreRetry=nil;videoRestoreGraceUntil=0
        videoRestoreRetryAt=0;videoRestoreDeadline=0;videoSuspendRetryAt=0;hiddenSince=nil
    }
    func refreshBackgroundVideo(){
        guard current?.kind == .video || current?.kind == .streams else{
            clearBackgroundVideoState();return
        }
        guard !OMPLaunchFlags.ci,
              streamSwitchTarget==nil else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if localVideoDemand{
            hiddenSince=nil;videoSuspendRetryAt=0
            if let saved=suspendedVideo{
                suspendedVideo=nil
                guard saved.generation==playbackGeneration else{return}
                // Native and software callback renderers stay attached.
                // Re-enable the original ES, not a fresh media session.
                player.currentVideoTrackIndex=saved.track
                if saved.subtitle>=0{player.currentVideoSubTitleIndex=saved.subtitle}
                videoRestoreGraceUntil=now+6
                videoRestoreRetryAt=now+1.2
                videoRestoreDeadline=now+8
                videoRestoreRetry=saved
                // Give the restored video track time to reach a keyframe.
                // Local-video recovery remains available after the grace period.
                videoOutputDeadline=current?.kind == .video && player.isPlaying ? Date().addingTimeInterval(8):nil
                streamOpeningDeadline=nil
                videoHost?.invalidateSizing()
                debugEvent("Background audio-only: restoring original video track")
            }else if let saved=videoRestoreRetry{
                if saved.generation != playbackGeneration{videoRestoreRetry=nil}
                else if !player.isPlaying{
                    // HLS may rebuild its elementary streams on resume. Start
                    // the restoration deadline only while playback is active.
                    videoRestoreDeadline=now+8
                    videoRestoreRetryAt=now
                }else if player.currentVideoTrackIndex>=0 && videoOutputReady{
                    videoRestoreRetry=nil
                }else if now>=videoRestoreDeadline{
                    videoRestoreRetry=nil
                    // Only a failed bounded restoration needs a fresh live
                    // session. A successful track restore never reconnects.
                    if let item=current,item.kind == .streams,!userPausedPlayback{
                        debugEvent("IPTV background video restore timeout; reconnect once")
                        queueStreamSwitch(item)
                    }
                }else if now>=videoRestoreRetryAt{
                    videoRestoreRetryAt=now+1.2
                    if player.currentVideoTrackIndex<0{
                        let available=(player.videoTrackIndexes as? [NSNumber] ?? []).map{$0.int32Value}.filter{$0>=0}
                        let track=available.contains(saved.track) ? saved.track:(available.first ?? saved.track)
                        player.currentVideoTrackIndex=track
                    }
                    if saved.subtitle>=0 && player.currentVideoSubTitleIndex<0{player.currentVideoSubTitleIndex=saved.subtitle}
                }
            }
            return
        }
        videoRestoreRetry=nil
        if hiddenSince==nil{hiddenSince=now}
        // Debounce Spaces, window moves, and Auto-PiP handoff.
        guard now-(hiddenSince ?? now)>=0.85,
              !pendingVideo,!startupPausePending,pendingResume==nil,
              seekTarget==nil,!casting,!videoHostAway,
              // VLCKit may report .buffering for an already running HLS or
              // local session. Trust active playback plus a selected audio ES,
              // not the transient state enum, after startup/seek guards above.
              player.isPlaying || player.state == .paused,
              player.currentAudioTrackIndex>=0 else{return}
        let track=player.currentVideoTrackIndex
        guard track>=0 else{return}
        // Live programs can reselect their video stream. Suppress it again,
        // but never churn the decoder on every polling tick.
        guard now>=videoSuspendRetryAt else{return}
        videoSuspendRetryAt=now+2
        if let saved=suspendedVideo,saved.generation==playbackGeneration{
            suspendedVideo=(playbackGeneration,track,saved.subtitle)
        }else{
            suspendedVideo=(playbackGeneration,track,player.currentVideoSubTitleIndex)
        }
        if player.currentVideoSubTitleIndex>=0{player.currentVideoSubTitleIndex = -1}
        player.currentVideoTrackIndex = -1
        videoOutputDeadline=nil;streamOpeningDeadline=nil;videoRestoreGraceUntil=0
        debugEvent("Background audio-only: disabled video track")
    }
    var videoHostAway:Bool{videoHostInPiP || videoHostOnTV}
    func finishPendingPiPTransfer(){
        let restore=pendingPiPTrackRestore
        pendingPiPTrackRestore=nil
        restore?()
    }
    func beginPiPReturn(){
        guard current?.kind == .video,current?.url.isFileURL == true,!casting,!useFrameOutput else{return}
        // Restore the selected track before invalidating the old transfer.
        finishPendingPiPTransfer()
        // Invalidate queued native vout resets from the PiP entry before
        // SwiftUI publishes the main presentation and reparents the host.
        videoSurfaceGeneration=UUID()
        pipReturnPlayback=playbackGeneration;pipReturnReady=false
        debugPiPReturnStage="waiting-main"
    }
    func completePiPReturn(){
        if pipReturnPlayback==playbackGeneration{pipReturnReady=true}
    }
    func needsVideoSurfaceReconnect(_ host:OMPVideoHost)->Bool{
        guard streamSwitchTarget==nil,!casting,videoHost === host,
              current?.kind == .video || current?.kind == .streams else{return false}
        guard let window=host.window,let parent=host.superview,host.bounds.width>1,host.bounds.height>1 else{return false}
        if pipReturnPlayback==playbackGeneration{
            return pipReturnReady && !videoHostAway && !(window is NSPanel)
        }
        if connectedVideoWindow !== window || connectedVideoParent !== parent || nativeDrawable !== host.native{return true}
        if pipTransferTeardown==videoSurfaceGeneration{return false}
        if pendingVideo || (localVideoDemand && suspendedVideo != nil){return true}
        return !useFrameOutput && (player.drawable as? NSView) !== host.native
    }
    func reconnectVideoSurface(_ host:OMPVideoHost,afterWindowMove:Bool=false,returningFromPiP:Bool=false){
        guard streamSwitchTarget==nil,!casting,videoHost === host,current?.kind == .video || current?.kind == .streams else{return}
        guard let window=host.window,let parent=host.superview,host.bounds.width>1,host.bounds.height>1 else{return}
        if pipReturnPlayback != nil,pipReturnPlayback != playbackGeneration{
            pipReturnPlayback=nil;pipReturnReady=false
        }
        let queuedReturn=pipReturnPlayback==playbackGeneration
        if queuedReturn && (!pipReturnReady || videoHostAway || window is NSPanel){return}
        let isPiPReturn=returningFromPiP || queuedReturn
        if queuedReturn{pipReturnPlayback=nil;pipReturnReady=false}
        let previousWindow=connectedVideoWindow
        let previousParent=connectedVideoParent
        let samePlayer=connectedVideoPlayer === player
        // Only an already-bound player moving across windows/containers needs a
        // post-move vout reset. Initial attachment (previousWindow == nil) and
        // a freshly created player in the same window must not toggle the video ES.
        let moved:Bool
        if Self.legacyInitialSurfaceMove{
            moved=afterWindowMove || isPiPReturn || previousWindow !== window || previousParent !== parent
        }else{
            let reparentedActivePlayer=samePlayer && ((previousWindow != nil && previousWindow !== window) || (previousParent != nil && previousParent !== parent))
            moved=afterWindowMove || isPiPReturn || reparentedActivePlayer
        }
        fieldTraceEvent("surface_reconnect","moved=\(moved ? 1:0) prev_win=\(previousWindow != nil ? 1:0) prev_parent=\(previousParent != nil ? 1:0) same_player=\(samePlayer ? 1:0) after_move=\(afterWindowMove ? 1:0) pip_ret=\(isPiPReturn ? 1:0)")
        if !moved,pipTransferTeardown==videoSurfaceGeneration{return}
        if moved{finishPendingPiPTransfer()}
        if moved{debugEvent("video surface moved window="+String(window.windowNumber)+" pip="+String(videoHostInPiP))}
        connectedVideoWindow=window;connectedVideoParent=parent;connectedVideoPlayer=player
        nativeDrawable=host.native
        // PiP/TV can outlive the main SwiftUI representable. Synchronize
        // the renderer selection directly, especially after next/previous.
        if host.sizingPlayer !== player{host.sizingPlayer=player}
        if host.nativeOutput != !useFrameOutput{host.nativeOutput = !useFrameOutput}
        host.syncVideoSurface(forceRedraw:moved)
        if localVideoDemand,suspendedVideo != nil{refreshBackgroundVideo()}
        if useFrameOutput{
            if moved{host.invalidateSizing()}
            startVideoIfReady();return
        }
        if moved,(isPiPReturn || videoHostInPiP),current?.kind == .video,current?.url.isFileURL == true{
            // Both directions can retain a vout bound to the former window.
            // Serialize native track teardown and restoration across transfers.
            let enteringPiP=videoHostInPiP
            let generation=UUID();videoSurfaceGeneration=generation
            let playback=playbackGeneration,engine=player
            let savedTrack=engine.currentVideoTrackIndex
            let savedSubtitle=engine.currentVideoSubTitleIndex
            // With no selected audio ES, disabling the sole video ES can
            // stop the whole VLC input. Keep the decoder and selected track
            // alive during a window transfer; never force a user resume.
            let videoOnly=engine.currentAudioTrackIndex<0
            let wasPlaying=engine.isPlaying && !userPausedPlayback
            debugPiPReturnStage=enteringPiP ? "enter-rebind":"rebind"
            // The very same NSView has moved to another NSWindow. Explicitly
            // detach/attach once now rather than scheduling an unconditional
            // ES reset after the new destination may already show live video.
            engine.drawable=nil
            engine.drawable=host.native
            host.invalidateSizing()
            if engine.isPlaying{videoOutputDeadline=Date().addingTimeInterval(5)}
            startVideoIfReady()
            let rebindHadOutput=engine.hasVideoOut
            DispatchQueue.main.asyncAfter(deadline:.now()+0.24){[weak self,weak host] in
                guard let self,let host,self.videoSurfaceGeneration==generation,
                      self.playbackGeneration==playback,self.player === engine,
                      self.videoHost === host,host.window === self.connectedVideoWindow,
                      host.superview === self.connectedVideoParent,
                      self.videoHostInPiP==enteringPiP,!self.videoHostOnTV,
                      !self.casting,!self.useFrameOutput else{return}
                // An output flag is only a recovery hint, not pixel proof.
                // If the rebound drawable reports output, avoid deliberately
                // blacking out a working surface. The visual benchmark must
                // still verify both destinations; the existing watchdog
                // remains armed for a later missing-output condition.
                if engine.hasVideoOut,(engine.drawable as? NSView) === host.native{
                    self.debugPiPReturnStage="vout-restored"
                    self.debugEvent("PiP transfer: rebind output observed; prior="+String(rebindHadOutput)+"; no ES reset")
                    if wasPlaying,!self.userPausedPlayback,self.suspendedVideo==nil,self.localVideoDemand{
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.55){[weak self,weak host] in
                            guard let self,let host,self.videoSurfaceGeneration==generation,
                                  self.playbackGeneration==playback,self.player === engine,
                                  self.videoHost === host,host.window === self.connectedVideoWindow,
                                  host.superview === self.connectedVideoParent,self.videoHostInPiP==enteringPiP,
                                  !self.videoHostOnTV,!self.casting,!self.useFrameOutput,!self.userPausedPlayback,
                                  self.suspendedVideo==nil,self.localVideoDemand,self.videoSurfaceVisible else{return}
                            if !engine.hasVideoOut{
                                self.debugPiPReturnStage="vout-missing"
                                self.videoOutputDeadline=Date().addingTimeInterval(2)
                            }
                        }
                    }
                    return
                }
                if videoOnly,savedTrack>=0 {
                    // Rebind the same drawable without disabling the only
                    // active elementary stream. This also covers an explicitly
                    // disabled audio track. Preserve pause, seek and media intent.
                    self.debugPiPReturnStage="video-only-rebind"
                    engine.drawable=nil
                    engine.drawable=host.native
                    host.invalidateSizing()
                    host.native.needsDisplay=true
                    if wasPlaying,!self.userPausedPlayback,self.suspendedVideo==nil,self.localVideoDemand {
                        self.videoOutputDeadline=Date().addingTimeInterval(5)
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.75){[weak self,weak host] in
                            guard let self,let host,self.playbackGeneration==playback,
                                  self.videoSurfaceGeneration==generation,self.player === engine,
                                  self.videoHost === host,host.window === self.connectedVideoWindow,
                                  host.superview === self.connectedVideoParent,
                                  self.videoHostInPiP==enteringPiP,!self.videoHostOnTV,
                                  !self.casting,!self.useFrameOutput,!self.userPausedPlayback,
                                  self.suspendedVideo==nil,self.localVideoDemand,self.videoSurfaceVisible,
                                  self.seekTarget==nil,self.pendingResume==nil else{return}
                            if engine.hasVideoOut && engine.isPlaying {
                                self.debugPiPReturnStage="video-only-output"
                            }else{
                                // Re-arm the existing bounded recovery: a stale
                                // positive vout sample may have cleared its deadline.
                                self.debugPiPReturnStage="video-only-pending"
                                self.videoOutputDeadline=Date().addingTimeInterval(2)
                            }
                        }
                    }
                    return
                }
                // Missing output after the explicit rebind: retain the
                // bounded native ES recovery and release interval. Keep audio
                // and current media live; never reset a healthy ES by default.
                guard savedTrack>=0,engine.isPlaying,!self.userPausedPlayback,
                      self.suspendedVideo==nil,self.localVideoDemand else{
                    self.debugPiPReturnStage="deferred"
                    return
                }
                self.debugPiPReturnStage=enteringPiP ? "enter-teardown":"teardown"
                self.debugEvent("PiP transfer: staged native track restoration")
                self.pipTransferTeardown=generation
                // Save audio/session/track selection. Give libVLC a separate
                // run-loop interval to release its old native video output.
                engine.currentVideoTrackIndex = -1
                engine.drawable=nil
                self.pendingPiPTrackRestore={[weak self] in
                    guard let self else{return}
                    if self.pipTransferTeardown==generation{self.pipTransferTeardown=nil}
                    guard self.playbackGeneration==playback,
                          self.player === engine,!self.casting,!self.useFrameOutput,
                          self.suspendedVideo==nil else{return}
                    // Restore to the current target before another move, or
                    // after the asynchronous VLC release interval.
                    // During the release interval the drawable is already nil.
                    // Avoid a duplicate detach unless another path attached it.
                    // Sizing queries can touch libVLC's vout: restore the ES
                    // before synchronous sizing instead of querying a torn-down ES.
                    let activeHost=self.videoHost.flatMap{$0.window != nil ? $0:nil}
                    if let activeHost{
                        self.nativeDrawable=activeHost.native
                        if engine.drawable != nil{engine.drawable=nil}
                        engine.drawable=activeHost.native
                    }
                    if engine.currentVideoTrackIndex<0{engine.currentVideoTrackIndex=savedTrack}
                    if savedSubtitle>=0,engine.currentVideoSubTitleIndex<0{
                        engine.currentVideoSubTitleIndex=savedSubtitle
                    }
                    activeHost?.invalidateSizing()
                    self.debugPiPReturnStage=enteringPiP ? "enter-track-restored":"track-restored"
                    self.videoOutputDeadline=Date().addingTimeInterval(5)
                    self.startVideoIfReady()
                    // VP9/AV1 entry can remain without a picture after native ES
                    // restoration. Try the existing guarded random-access recovery
                    // at 450ms only when output is missing and recovery is eligible.
                    // Otherwise keep the original 750ms entry check. Never shorten
                    // the separate 200ms native track release interval.
                    let checkOutput:(Bool)->Bool = {[weak self] early in
                        guard let self,self.playbackGeneration==playback,
                              self.videoSurfaceGeneration==generation,self.player === engine,
                              self.videoHostInPiP==enteringPiP,!self.videoHostOnTV,!self.casting,!self.useFrameOutput else{return true}
                        if engine.hasVideoOut{
                            if early{return false}
                            self.debugPiPReturnStage="vout-restored"
                            self.debugEvent("PiP return: vout restored")
                            return true
                        }
                        if !early{self.debugPiPReturnStage="vout-missing"}
                        // Long-GOP AV1 can have an active audio clock after an
                        // ES restart without receiving a new random-access
                        // picture. Request one bounded native seek at the
                        // actual current clock, not at the old PiP position.
                        // Never override a user seek, pause, media switch or
                        // another surface transfer. Leave the existing bounded
                        // startup recovery in place if this attempt fails.
                        guard engine.isPlaying,engine.isSeekable,
                              !self.userPausedPlayback,self.suspendedVideo==nil,
                              self.localVideoDemand,self.videoSurfaceVisible,
                              self.seekTarget==nil,self.pendingResume==nil,
                              self.duration>0,engine.currentVideoTrackIndex>=0 else{return !early}
                        let position=Double(engine.time.intValue)/1000
                        guard position.isFinite,position>=0,position<self.duration-0.5 else{return !early}
                        self.debugPiPReturnStage="native-reseek"
                        self.debugEvent("PiP return: request random-access picture at current clock")
                        engine.position=Float(position/self.duration)
                        DispatchQueue.main.asyncAfter(deadline:.now()+1.0){[weak self] in
                            guard let self,self.playbackGeneration==playback,
                                  self.videoSurfaceGeneration==generation,self.player === engine,
                                  self.videoHostInPiP==enteringPiP,!self.videoHostOnTV,!self.casting,!self.useFrameOutput else{return}
                            self.debugPiPReturnStage=engine.hasVideoOut ? "reseek-vout-restored":"reseek-vout-missing"
                            self.debugEvent("PiP return: "+self.debugPiPReturnStage)
                        }
                        return true
                    }
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
                        if enteringPiP{
                            if !checkOutput(true){
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.30){_ = checkOutput(false)}
                            }
                        }else{_ = checkOutput(false)}
                    }
                }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.20){[weak self] in
                    guard let self,self.videoSurfaceGeneration==generation,self.pipTransferTeardown==generation else{return}
                    self.finishPendingPiPTransfer()
                }
            }
            return
        }
        if moved{
            // libVLC's macOS output can retain the former NSWindow when
            // reparented across windows. Only detach/reattach an active
            // same-window surface if its drawable mismatched or vout is missing.
            let windowChanged=afterWindowMove || (previousWindow != nil && previousWindow !== window)
            let surfaceMatched=(player.drawable as? NSView) === host.native
            if windowChanged || !surfaceMatched || !player.hasVideoOut{
                if player.drawable != nil{player.drawable=nil}
                player.drawable=host.native
            }
            host.invalidateSizing()
            let generation=UUID();videoSurfaceGeneration=generation
            let playback=playbackGeneration
            let engine=player
            DispatchQueue.main.asyncAfter(deadline:.now()+0.20){[weak self,weak host] in
                guard let self,let host,self.videoSurfaceGeneration==generation,
                      self.playbackGeneration==playback,self.player === engine,self.videoHost === host,
                      host.window === self.connectedVideoWindow,host.superview === self.connectedVideoParent,!self.useFrameOutput else{return}
                if (engine.drawable as? NSView) !== host.native{engine.drawable=host.native}
                // Recreate only a broken or cross-window native video output.
                // Keep live same-window output, audio decoder, position and subtitles intact.
                let track=engine.currentVideoTrackIndex
                if (!engine.hasVideoOut || windowChanged),track>=0,engine.currentAudioTrackIndex>=0,engine.isPlaying,self.suspendedVideo==nil,self.localVideoDemand,
                   ProcessInfo.processInfo.systemUptime>=self.videoRestoreGraceUntil{
                    self.fieldTraceEvent("surface_es_reset","track=\(track)")
                    engine.currentVideoTrackIndex = -1
                    engine.currentVideoTrackIndex = track
                }
                host.invalidateSizing()
                host.native.needsDisplay=true
                if engine.isPlaying{self.videoOutputDeadline=Date().addingTimeInterval(5)}
                self.startVideoIfReady()
            }
        }else if (player.drawable as? NSView) !== host.native{player.drawable=host.native}
        startVideoIfReady()
    }
    func disarmStartupZeroClock(_ reason:String="idle"){
        startupZeroClockArmed=false;startupZeroClockSince=nil;startupZeroClockSamples=0
        debugStartupZeroClockStatus=reason
        debugStartupZeroClockBlockerMask=0
    }
    func startupZeroClockNeedsRecovery(actual:Double,length:Double,running:Bool)->Bool{
        guard startupZeroClockArmed else{return false}
        guard let item=current,item.kind == .video,item.url.isFileURL,
              !casting,!videoHostAway,tvPresentationWindow==nil,!userPausedPlayback,!startupPausePending,
              pendingResume==nil,seekTarget==nil,pausedLocalSeek==nil,pendingTrack==nil,
              castResume==nil,videoOutputRetryPosition==nil,fadePhase==0,
              !endHandled,Date()>=audioSeekUntil else{
            disarmStartupZeroClock("excluded");return false
        }
        guard actual.isFinite,actual==0 else{
            disarmStartupZeroClock("clock_nonzero_or_invalid");return false
        }
        guard let started=videoStartedAt,Date().timeIntervalSince(started)<8 else{
            disarmStartupZeroClock("expired");return false
        }
        guard !pendingVideo,running,player.state == .playing,videoOutputReady,
              videoSurfaceVisible,localVideoDemand,suspendedVideo==nil,
              ProcessInfo.processInfo.systemUptime>=videoRestoreGraceUntil,length.isFinite,length>3 else{
            startupZeroClockSince=nil;startupZeroClockSamples=0
            // Evaluate the same eligibility predicates only on the failed path.
            var blockers=0
            if pendingVideo{blockers |= 1}
            if !running{blockers |= 2}
            if player.state != .playing{blockers |= 4}
            if !videoOutputReady{blockers |= 8}
            if !videoSurfaceVisible{blockers |= 16}
            if !localVideoDemand{blockers |= 32}
            if suspendedVideo != nil{blockers |= 64}
            if ProcessInfo.processInfo.systemUptime<videoRestoreGraceUntil{blockers |= 128}
            if !length.isFinite || length<=3{blockers |= 256}
            debugStartupZeroClockBlockerMask=blockers
            debugStartupZeroClockStatus="waiting_eligible_output";return false
        }
        let now=ProcessInfo.processInfo.systemUptime
        if startupZeroClockSince==nil{startupZeroClockSince=now}
        startupZeroClockSamples+=1
        debugStartupZeroClockStatus="observing_zero"
        debugStartupZeroClockBlockerMask=0
        // Two field failures ended with no clock progress before the prior
        // 2.5s watchdog could fire. Keep continuous eligible output and at
        // least four native samples, but recover sooner than that window.
        guard let since=startupZeroClockSince,now-since>=1.5,startupZeroClockSamples>=4 else{return false}
        disarmStartupZeroClock("recovery_requested")
        return true
    }
    // Native vout may never appear, or vanish while the playback clock
    // advances. The ordinary startup deadline may be too late or already cleared.
    // Observe only the first native local session; never treat PiP, Cast,
    // hidden video, track/seek transitions or a recovery session as failure.
}
