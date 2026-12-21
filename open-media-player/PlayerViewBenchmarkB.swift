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

extension PlayerView{
    @MainActor func runLocalBenchmark() async{
        guard OMPBenchmark.active,let directory=OMPBenchmark.directory else{return}
        defer{state.startSystemVolumeLinkIfAllowed()}
        OMPSpectrumBenchmarkCounters.start()
        let musicPrefs=OMPMusicPresentationPreferences.shared
        var spectrumRestoreTask:Task<Void,Never>?
        func restoreSpectrum(){
            spectrumRestoreTask?.cancel();spectrumRestoreTask=nil
            if musicPrefs.benchmarkSpectrumSuppressed{musicPrefs.benchmarkSpectrumSuppressed=false}
            if musicPrefs.benchmarkSpectrumRenderSuppressed{musicPrefs.benchmarkSpectrumRenderSuppressed=false}
        }
        defer{restoreSpectrum();OMPSpectrumBenchmarkCounters.stop()}
        let request=directory.appendingPathComponent("request")
        let response=directory.appendingPathComponent("response.json")
        // Benchmark-only: use directory notifications for atomic request
        // replacement. Keep the old poll as a control and on setup failure.
        let legacyIPC=ProcessInfo.processInfo.environment["OMP_BENCHMARK_IPC_LEGACY"] == "1"
        let wake=legacyIPC ? nil:OMPBenchmarkWake(directory:directory)
        var wakeIterator=wake?.events.makeAsyncIterator()
        defer{wake?.stop()}
        var selected:MediaEntry?
        var selectedKind=""
        var nextCandidate:[String:Int]=[:]
        var benchmarkScoredMusic:MediaEntry?
        var benchmarkVideo:MediaEntry?
        var benchmarkCandidateCount=0
        let pipSwitchFiles=["pip-switch-landscape.mp4","pip-switch-portrait.mp4"].map{directory.appendingPathComponent($0)}
        var pipSwitchFixtures=pipSwitchFiles.map{$0.resolvingSymlinksInPath().standardizedFileURL}
        var pipLibraryCandidates:[MediaEntry]=[]
        var pipLibraryOriginalRepeat:OMPRepeatMode?
        var pipLibraryOriginalResume:Bool?
        var pipSwitchPrepared=false
        var pipSwitchOriginalShuffle:Bool?
        defer{
            pipController.benchmarkTrackTransitions=false
            if let original=pipSwitchOriginalShuffle{state.shuffle=original}
            if let original=pipLibraryOriginalRepeat{state.repeatMode=original}
            if let original=pipLibraryOriginalResume{state.resumeUnfinishedVideos=original}
        }
        while !Task.isCancelled && OMPBenchmark.active{
            if let data=try? Data(contentsOf:request),data.count<=128,
               let raw=String(data:data,encoding:.utf8){
                try? FileManager.default.removeItem(at:request)
                let command=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                let benchmarkCommandStarted=ProcessInfo.processInfo.systemUptime
                var result="ok"
                var uiReport:[String:Any]=[:]
                var pipExitDidClose=false
                var pipExitCloseMs:Double?
                var pipExitWaitMs:Double?
                switch command{
                case "music","video","video_native","iptv":
                    state.benchmarkPreferNativeVideo=command=="video_native"
                    let kind:MediaKind=command=="music" ? .music:(command=="iptv" ? .streams:.video)
                    var rows=kind == .streams ? state.enabledStreamSources.flatMap{$0.entries} : state.library+state.items+state.history+state.savedHistory
                    if kind != .streams{
                        for playlist in state.savedPlaylists{rows.append(contentsOf:playlist.entries)}
                        if let current=state.current{rows.append(current)}
                    }
                    let candidates=OMPPlaylistTools.unique(rows).filter{item in
                        item.kind==kind && state.isVisibleInLibrary(item) &&
                        (kind == .streams || (item.url.isFileURL && FileManager.default.fileExists(atPath:item.url.path)))
                    }
                    let choices=command=="video_native" ? (benchmarkVideo.map{[$0]} ?? []) : candidates
                    benchmarkCandidateCount=choices.count
                    if !choices.isEmpty{
                        let index=nextCandidate[command,default:0] % choices.count
                        nextCandidate[command]=index+1
                        let item=choices[index]
                        if command=="video"{benchmarkVideo=item}
                        if command=="music"{benchmarkScoredMusic=item}
                        selected=item;selectedKind=command
                        NSApp.unhide(nil);playerHostWindow?.deminiaturize(nil)
                        NSApp.activate(ignoringOtherApps:true)
                        state.select(item,context:[item]);revealExternalMedia()
                    }else{selected=nil;selectedKind="";result="no_media"}
                case "video_pip_library_candidates":
                    if pipSwitchPrepared || pipActive{result="pip_switch_not_ready"}else{
                        var seen=Set<URL>()
                        pipLibraryCandidates=[]
                        for item in state.library{
                            guard item.kind == .video, item.url.isFileURL, state.isVisibleInLibrary(item),
                                  let values=try? item.url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.isUbiquitousItemKey]),
                                  values.isRegularFile == true, values.isSymbolicLink != true, values.isUbiquitousItem != true else{continue}
                            if seen.insert(item.url.resolvingSymlinksInPath().standardizedFileURL).inserted{
                                pipLibraryCandidates.append(item)
                                if pipLibraryCandidates.count>=1000{break}
                            }
                        }
                        do{
                            let bytes=try JSONSerialization.data(withJSONObject:pipLibraryCandidates.map{$0.url.path})
                            try bytes.write(to:directory.appendingPathComponent("pip-library-candidates.json"),options:.atomic)
                            uiReport["benchmarkLibraryCandidateCount"]=pipLibraryCandidates.count
                        }catch{result="library_candidates_unavailable"}
                    }
                case "video_pip_library_load":
                    let selection=directory.appendingPathComponent("pip-library-selection.json")
                    if !pipSwitchPrepared && !pipActive,
                       let bytes=try? Data(contentsOf:selection),bytes.count<=8192,
                       let indices=try? JSONDecoder().decode([Int].self,from:bytes),
                       !indices.isEmpty,indices.count<=101,Set(indices).count==indices.count,
                       indices.allSatisfy({pipLibraryCandidates.indices.contains($0)}){
                        let pair=indices.map{pipLibraryCandidates[$0]}
                        if pair.allSatisfy({state.isVisibleInLibrary($0) && FileManager.default.fileExists(atPath:$0.url.path)}){
                            pipSwitchFixtures=pair.map{$0.url.resolvingSymlinksInPath().standardizedFileURL}
                            pipSwitchOriginalShuffle=state.shuffle;state.shuffle=false
                            pipLibraryOriginalRepeat=state.repeatMode;state.repeatMode = .off
                            pipLibraryOriginalResume=state.resumeUnfinishedVideos;state.resumeUnfinishedVideos=false
                            pipSwitchPrepared=true;pipController.benchmarkTrackTransitions=true
                            pipController.benchmarkResetTransition()
                            state.benchmarkPreferNativeVideo=false
                            state.select(pair[0],context:pair);revealExternalMedia()
                        }else{result="library_selection_unavailable"}
                    }else{result="library_selection_invalid"}
                case "video_pip_fixture_load":
                    if pipSwitchPrepared || pipActive || !pipSwitchFiles.allSatisfy({url in
                        let attrs=try? FileManager.default.attributesOfItem(atPath:url.path)
                        return (attrs?[.type] as? FileAttributeType) == .typeRegular &&
                            url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL == directory.resolvingSymlinksInPath().standardizedFileURL
                    }){
                        result="pip_fixture_unavailable"
                    }else{
                        let pair=pipSwitchFixtures.map{MediaEntry(url:$0)}
                        pipSwitchOriginalShuffle=state.shuffle;state.shuffle=false
                        pipSwitchPrepared=true;pipController.benchmarkTrackTransitions=true
                        pipController.benchmarkResetTransition()
                        state.benchmarkPreferNativeVideo=false
                        state.select(pair[0],context:pair);revealExternalMedia()
                    }
                case "video_pip_next","video_pip_previous":
                    if !pipSwitchPrepared || !pipActive || !state.videoHostInPiP ||
                        !pipSwitchFixtures.contains(where:{$0==state.current?.url.resolvingSymlinksInPath().standardizedFileURL}){
                        result="pip_switch_not_ready"
                    }else{
                        pipController.benchmarkResetTransition()
                        if command=="video_pip_next"{state.next()}else{state.previous()}
                    }
                case "video_pip_pinch_cycle":
                    if pipSwitchPrepared && pipActive{
                        uiReport["benchmarkPiPPinch"]=pipController.benchmarkPinchCycle()
                    }else{result="pip_switch_not_ready"}
                case "video_pip_swipe_up","video_pip_swipe_down":
                    if pipSwitchPrepared && pipActive{
                        let up=command=="video_pip_swipe_up"
                        if !pipController.benchmarkVerticalSwipe(up:up){result="pip_swipe_not_recognized"}
                        else{
                            let deadline=ProcessInfo.processInfo.systemUptime+2
                            while pipActive && ProcessInfo.processInfo.systemUptime<deadline && !Task.isCancelled{
                                try? await Task.sleep(nanoseconds:50_000_000)
                            }
                            if pipActive || state.videoHostInPiP || pipSwipeHidden != !up{result="pip_swipe_effect_unverified"}
                        }
                    }else{result="pip_switch_not_ready"}
                case "video_pip_fixture_finish":
                    if pipSwitchPrepared{
                        pipController.benchmarkTrackTransitions=false
                        if pipActive{pipController.close(returnToMain:true)}
                        state.stop()
                        if let original=pipSwitchOriginalShuffle{state.shuffle=original}
                        if let original=pipLibraryOriginalRepeat{state.repeatMode=original}
                        if let original=pipLibraryOriginalResume{state.resumeUnfinishedVideos=original}
                        pipLibraryOriginalRepeat=nil;pipLibraryOriginalResume=nil
                        pipSwitchOriginalShuffle=nil;pipSwitchPrepared=false
                    }
                case "video_pip_enter":
                    if state.current?.kind != .video || !state.player.isPlaying {
                        result="video_not_playing"
                    }else{
                        enterPiP()
                        if !pipActive || !state.videoHostInPiP{result="pip_enter_not_verified"}
                    }
                case "video_pip_exit":
                    let closeStart=ProcessInfo.processInfo.systemUptime
                    if pipActive{pipExitDidClose=true;pipController.close(returnToMain:true)}
                    let waitStart=ProcessInfo.processInfo.systemUptime
                    pipExitCloseMs=(waitStart-closeStart)*1000
                    let deadline=waitStart+2
                    while (pipActive || state.videoHostInPiP) && ProcessInfo.processInfo.systemUptime<deadline && !Task.isCancelled{
                        try? await Task.sleep(nanoseconds:50_000_000)
                    }
                    pipExitWaitMs=(ProcessInfo.processInfo.systemUptime-waitStart)*1000
                    if pipActive || state.videoHostInPiP{result="pip_exit_not_verified"}
                case "show":
                    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow"{result="loginwindow_foreground";break}
                    guard let window=playerHostWindow,OMPMainWindowReopen.shared.window === window,
                          OMPMainWindowReopen.shared.reopen() else{result="main_window_unavailable";break}
                    func ready()->Bool{
                        playerHostWindow === window && NSApp.isActive && !NSApp.isHidden && window.isVisible &&
                        !window.isMiniaturized && window.occlusionState.contains(.visible)
                    }
                    let deadline=ProcessInfo.processInfo.systemUptime+2
                    while !ready() && ProcessInfo.processInfo.systemUptime<deadline && !Task.isCancelled{
                        try? await Task.sleep(nanoseconds:50_000_000)
                    }
                    if !ready(){result="window_not_ready"}
                case "hide":NSApp.hide(nil)
                case "minimize":playerHostWindow?.miniaturize(nil)
                case "pause":
                    if state.current?.kind == .streams,!state.casting{
                        // Explicit intent, not a transient isPlaying gate.
                        // The benchmark still verifies actual paused state.
                        state.requestActiveStreamPause()
                    }else if state.player.isPlaying{state.toggle()}
                case "play":if state.current != nil && !state.player.isPlaying{state.toggle()}
                // Only the local benchmark can rewind a verified selected music fixture.
                // The runner checks the native clock after settling, not the optimistic UI seek.
                case "benchmark_spectrum_reopen_music":
                    if let item=benchmarkScoredMusic,item.kind == .music,item.url.isFileURL,
                       state.isVisibleInLibrary(item),FileManager.default.fileExists(atPath:item.url.path),!state.casting{
                        selected=item;selectedKind="music"
                        state.select(item,context:[item]);revealExternalMedia()
                    }else{result="spectrum_ab_scored_source_unavailable"}
                case let rewind where rewind.hasPrefix("benchmark_spectrum_rewind_at_"):
                    if let target=Double(rewind.dropFirst("benchmark_spectrum_rewind_at_".count)),target.isFinite,target>=0,
                       let selected,selected.id==benchmarkScoredMusic?.id,state.current?.id==selected.id,
                       selected.kind == .music,selected.url.isFileURL,state.player.isPlaying,state.canSeek,!state.casting,
                       !musicFullscreen,state.duration>=target+20{
                        state.seek(target)
                    }else{result="spectrum_ab_seek_unverified"}
                case "benchmark_spectrum_rewind":
                    if let selected,state.current?.id==selected.id,selected.kind == .music,
                       selected.url.isFileURL,state.player.isPlaying,state.canSeek,!state.casting,
                       !musicFullscreen,state.duration>=22 {
                        state.seek(2)
                    }else{result="spectrum_ab_seek_unverified"}
                case "benchmark_spectrum_on1","benchmark_spectrum_on2":restoreSpectrum()
                case "benchmark_spectrum_off","benchmark_spectrum_analysis_only":
                    if state.current?.kind == .music && state.player.isPlaying && !musicFullscreen && musicPrefs.spectrumEnabled{
                        restoreSpectrum()
                        musicPrefs.benchmarkSpectrumSuppressed=command=="benchmark_spectrum_off"
                        musicPrefs.benchmarkSpectrumRenderSuppressed=command=="benchmark_spectrum_analysis_only"
                        // Fail safe if the runner loses IPC or is interrupted.
                        spectrumRestoreTask=Task { @MainActor in
                            do{try await Task.sleep(nanoseconds:30_000_000_000)}catch{return}
                            guard !Task.isCancelled else{return}
                            musicPrefs.benchmarkSpectrumSuppressed=false
                            musicPrefs.benchmarkSpectrumRenderSuppressed=false
                        }
                    }else{result="spectrum_ab_state_unverified"}
                case "status":break
                case "ui_benchmark":uiReport=await benchmarkUI()
                case "ui_full_benchmark":uiReport=await benchmarkFullUI()
                case "stop":restoreSpectrum();state.stop()
                case "finish_music":
                    restoreSpectrum()
                    state.benchmarkPreferNativeVideo=false
                    let previous=state.current?.id
                    let songs=OMPPlaylistTools.unique(state.library+state.items+state.history+state.savedHistory)
                        .filter{$0.kind == .music && $0.url.isFileURL && state.isVisibleInLibrary($0) && FileManager.default.fileExists(atPath:$0.url.path)}
                    let other=songs.filter{$0.id != previous}
                    if let song=(other.isEmpty ? songs:other).randomElement(){
                        selected=song;selectedKind="music";benchmarkCandidateCount=songs.count
                        state.shuffle=true;state.repeatMode = .all
                        state.select(song,context:songs);revealExternalMedia()
                        let end=ProcessInfo.processInfo.systemUptime+5
                        while !state.player.isPlaying && ProcessInfo.processInfo.systemUptime<end && !Task.isCancelled{
                            try? await Task.sleep(nanoseconds:100_000_000)
                        }
                        if !state.player.isPlaying{result="music_not_playing"}
                    }else{result="no_local_music"}
                case "finish","finish_hidden":
                    restoreSpectrum()
                    state.benchmarkPreferNativeVideo=false
                    if command=="finish_hidden"{
                        NSApp.hide(nil)
                        // Hide may complete on the next AppKit run-loop turns.
                        // Acknowledge only the actual application state before
                        // closing this terminal IPC session; never send another request.
                        let deadline=ProcessInfo.processInfo.systemUptime+2
                        while !NSApp.isHidden && ProcessInfo.processInfo.systemUptime<deadline && !Task.isCancelled{
                            try? await Task.sleep(nanoseconds:50_000_000)
                        }
                        if !NSApp.isHidden{result="hide_not_verified"}
                    }
                    else{
                        NSApp.unhide(nil);playerHostWindow?.deminiaturize(nil)
                        playerHostWindow?.makeKeyAndOrderFront(nil)
                    }
                default:result="invalid_command"
                }
                let snapshotStart=ProcessInfo.processInfo.systemUptime
                let video=state.current?.kind == .video || state.current?.kind == .streams
                let w=playerHostWindow
                let size=video ? state.player.videoSize:.zero
                var payload:[String:Any]=[
                    "command":command,"result":result,"selected":selectedKind,
                    "libraryEngine":OMPFixedLibraryHost.enabled ? "appkit_fixed_host":"swiftui_inline",
                    "libraryGridEngine":OMPLibraryGridEngine.nativeFixed && libraryLayoutDirection == .leftToRight ? (OMPLibraryGridEngine.recycledEnabled ? "appkit_recycled_rows":OMPLibraryGridEngine.viewportEnabled ? "fixed_viewport_rows":"lazy_fixed_columns"):"lazy_rows",
                    "thumbnailLayoutEngine":OMPMediaThumbnail.flatLayers ? "fixed_flat_layers":"legacy_overlays",
                    "musicFullscreenEngine":OMPPhotoWindowSnapshot.musicGeometryIsolation ? "geometry_isolation_candidate":(OMPPhotoWindowSnapshot.isolatedMusicStyle ? "isolated_style_candidate":"legacy_style"),
                    "playerShellEngine":OMPPlayerShellEngine.fixed && libraryLayoutDirection == .leftToRight ? "fixed_proposal":"stack",
                    "startupVariantTiming":Self.startupVariantTiming,
                    "startupVariantEligible": !Self.legacyEagerStartupTransport && !Self.legacyEagerStartupLibrary && !Self.legacyEagerStartupModalHosts && state.startupCriticalVariantEligible && !OMPLaunchFlags.ci && OMPLaunchFlags.layoutReport == nil,
                    "startupVariantReady":["transport":startupTransportActive,"library":startupLibraryRegionsActive,"modal":startupModalHostsActive,"header":startupHeaderActive],
                    "searchEngine":LibraryTools.searchEngine,"rustSearchBuild":LibraryTools.searchBuildReport,
                    "libraryCount":state.library.count,"itemCount":state.items.count,
                    "historyCount":state.history.count,"savedHistoryCount":state.savedHistory.count,
                    "streamSourceCount":state.streamSources.count,"scanning":state.scanning,
                    "candidateCount":benchmarkCandidateCount,
                    "matched":selected != nil && selected?.id==state.current?.id,
                    "kind":state.current?.kind.rawValue ?? "none",
                    "playing":state.player.isPlaying,"elapsed":state.elapsed.isFinite ? state.elapsed:0,
                    "duration":state.duration.isFinite ? state.duration:0,
                    "state":String(describing:state.player.state),
                    "hidden":NSApp.isHidden,"minimized":w?.isMiniaturized ?? false,
                    "visible":w?.occlusionState.contains(.visible) ?? false,
                    "videoOutput":video && state.player.currentVideoTrackIndex>=0 && (state.useFrameOutput ? state.frameOutput.frameCount>=2:state.player.hasVideoOut),
                    "nativeVideoOutput":state.player.hasVideoOut,
                    "renderedFrameCount":state.frameOutput.frameCount,
                    "spectrumBarMetalCandidateEnabled":OMPSpectrumView.barMetalCandidateEnabled,
                    "spectrumMetalCallbacks":OMPSpectrumBenchmarkCounters.directCallbacks,
                    "spectrumMetalDirectSubmitted":OMPSpectrumBenchmarkCounters.directSubmitted,
                    "spectrumMetalLegacySubmitted":OMPSpectrumBenchmarkCounters.legacySubmitted,
                    "spectrumBarMetalSettledSkips":OMPSpectrumBenchmarkCounters.barMetalSettledSkips,
                    "spectrumNativeBarCallbacks":OMPSpectrumBenchmarkCounters.nativeBarCallbacks,
                    "spectrumNativeBarDraws":OMPSpectrumBenchmarkCounters.nativeBarDraws,
                    "spectrumNativeBarPathBuilds":OMPSpectrumBenchmarkCounters.nativeBarPathBuilds,
                    "spectrumNativeBarPathCacheHits":OMPSpectrumBenchmarkCounters.nativeBarPathCacheHits,
                    "spectrumNativeBarPathBuildMs":OMPSpectrumBenchmarkCounters.nativeBarPathBuildMs,
                    "spectrumNativeBarFillMs":OMPSpectrumBenchmarkCounters.nativeBarFillMs,
                    "spectrumNativeBarDrawMs":OMPSpectrumBenchmarkCounters.nativeBarDrawMs,
                    "spectrumAnalysisCount":OMPSpectrumBenchmarkCounters.analysisCount,
                    "spectrumAnalysisAwaitMs":OMPSpectrumBenchmarkCounters.analysisAwaitMs,
                    "spectrumRetargetMs":OMPSpectrumBenchmarkCounters.retargetMs,
                    "castDiscoveryPollCount":state.castDiscoveryPollCount,
                    "castDiscoveryScanning":state.castScanning,
                    "spectrumRequestedHz":spectrumRefreshRate,
                    "spectrumEnabled":spectrumEnabled,"spectrumStyle":spectrumStyle,
                    "benchmarkSpectrumSuppressed":musicPrefs.benchmarkSpectrumSuppressed,
                    "benchmarkSpectrumRenderSuppressed":musicPrefs.benchmarkSpectrumRenderSuppressed,
                    "musicNativeElapsed":state.current?.kind == .music ? max(0,Double(state.player.time.intValue)/1000):0,
                    "musicSeekPending":state.seekTarget != nil,
                    "spectrumSampleUptime":ProcessInfo.processInfo.systemUptime,
                    "cpuFrameOutput":state.useFrameOutput,"width":Int(size.width),"height":Int(size.height),
                    "audioOnlyBackground":state.backgroundVideoAudioOnly,
                    "videoTrack":state.player.currentVideoTrackIndex,"audioTrack":state.player.currentAudioTrackIndex,
                    "recoveryCount":state.debugRecoveryCount,
                    "startupZeroClockStatus":state.debugStartupZeroClockStatus,
                    "startupZeroClockBlockerMask":state.debugStartupZeroClockBlockerMask,
                    "pipReturnStage":state.debugPiPReturnStage,
                    "extension":state.current?.url.isFileURL == true ? state.current?.url.pathExtension ?? "":"",
                    "pip":state.videoHostInPiP,"cast":state.casting,"tv":state.videoHostOnTV
                ]
                if pipSwitchPrepared{
                    payload["benchmarkPiPSwipeHidden"]=pipSwipeHidden
                    payload["benchmarkPiPPlaylistIndex"]=pipSwitchFixtures.firstIndex(where:{$0==state.current?.url.resolvingSymlinksInPath().standardizedFileURL}) ?? -1
                    payload["benchmarkPiPWindowGeometry"]=pipController.benchmarkWindowGeometry()
                    payload["benchmarkPiPAnimationMode"]=pipController.benchmarkAnimationMode
                    payload["benchmarkPiPAnimationSamples"]=pipController.benchmarkAnimationSamples
                }
                if command=="show" || command=="ui_benchmark" || command=="ui_full_benchmark"{
                    payload["windowReadiness"]=[
                        "hostAttached":w != nil,"appActive":NSApp.isActive,
                        "orderedVisible":w?.isVisible ?? false,"windowKey":w?.isKeyWindow ?? false,
                        "canBecomeKey":w?.canBecomeKey ?? false,
                        "frontmostBundleID":NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                    ] as [String:Any]
                }
                payload.merge(uiReport){_,new in new}
                // Only the private synthetic benchmark requests fixture identity.
                // Never return the filename or path; only the match boolean.
                if let expected=OMPBenchmark.expectedSyntheticVideo{
                    payload["benchmarkSyntheticSourceMatches"]=state.externalOpenRevision != 0 && state.current?.url.resolvingSymlinksInPath().standardizedFileURL == expected
                }
                payload["benchmarkStartupPhasesMs"]=state.benchmarkStartupPhases
                payload["benchmarkIPCPolicy"]=wake == nil ? "poll-50ms-v2":"directory-event-fallback-1s-v1"
                if command=="video_pip_exit",let closeMs=pipExitCloseMs,let waitMs=pipExitWaitMs{
                    var phases=pipExitDidClose ? pipController.benchmarkClosePhasesMs:[:]
                    phases["close_total"]=closeMs;phases["verify_wait"]=waitMs
                    phases["status_snapshot"]=(ProcessInfo.processInfo.systemUptime-snapshotStart)*1000
                    payload["benchmarkPiPExitPhasesMs"]=phases
                }
                payload["benchmarkCommandHandlerMs"]=(ProcessInfo.processInfo.systemUptime-benchmarkCommandStarted)*1000
                if let bytes=try? JSONSerialization.data(withJSONObject:payload,options:[.sortedKeys]){
                    try? bytes.write(to:response,options:.atomic)
                }
                if command=="finish" || command=="finish_hidden"{
                    try? Data().write(to:directory.appendingPathComponent("finished"),options:.atomic)
                    return
                }
            }
            // Buffered directory events cover a request arriving between the
            // read and this await. The 1s safety timer handles lost notifications
            // or directory removal. No artificial 20Hz polling while idle.
            if wake != nil{_ = await wakeIterator?.next()}
            else{try? await Task.sleep(nanoseconds:50_000_000)}
        }
    }
    // Keep inactive native sheet modifiers off the complete player graph.
    // The sibling owns exactly the same bindings and native sheet content;
    // AppKit still attaches sheets to the real player window.
}
