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

// Derive peak intervals after sampling; never modify the scored wake loop.
private func ompBenchmarkMainGapPeak(_ gaps:[Double],maxGap:Double)->[String:Any]?{
    guard let peakIndex=gaps.firstIndex(of:maxGap) else{return nil}
    let peakStart=gaps.prefix(peakIndex).reduce(0.0,+)
    return ["sampleIndex0":peakIndex,"startOffsetMs":peakStart,"endOffsetMs":peakStart+maxGap]
}

extension PlayerView{
    var playerPrimaryPresentation: AnyView {
        let startup=state.startupBuildBegin("startup_graph_primary_presentation_build_ms")
        defer{state.startupBuildEnd("startup_graph_primary_presentation_build_ms",startup)}
        return AnyView(playerContentLifecycle
            .background(alignment:.topLeading){
                if startupModalHostsActive{
                    playerPrimaryPresentationAnchor.onAppear{
                        startupModalHostsReady=true
                        state.recordStartupElapsed("startup_modal_hosts_appear_elapsed_ms")
                    }
                }
            }
            .ompMovablePanel(isPresented:$showEditMetadata,id:"song-editor",title:I18n.text("Edit song information"),width:860,height:620,refreshKey:songEditorHostKey,onDismiss:closeSongEditor){
                OMPSongEditorRoot(model:songEditorState){songEditorDialog}.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showEditMetadata)
            })
    }
    // Opt-in UI responsiveness baseline. Wake gaps are NOT rendered-frame FPS.
    @MainActor func benchmarkUI() async -> [String:Any]{
        guard let window=playerHostWindow,window.isVisible,!window.isMiniaturized,
              window.occlusionState.contains(.visible),NSApp.isActive,
              !showMetadata,!showFolders,!showStreamSources,!showURL,!showSubtitles else{
            return ["uiValid":false,"uiReason":"window_or_sheet_not_ready"]
        }
        let original=section,filter=mediaFilter,folder=folderFilter,expanded=expandedPlayer
        defer{
            showMetadata=false
            changeSection(original)
            mediaFilter=filter;folderFilter=folder;expandedPlayer=expanded
        }
        let steps=["home","music","video","photos","streams","favorites","recent",
                   "home","music","video","photos","streams","favorites","recent",
                   "settings_open","settings_close"]
        var samples:[Double]=[],handlers:[Double]=[],rows:[[String:Any]]=[]
        func p95(_ values:[Double])->Double{
            let sorted=values.sorted()
            guard !sorted.isEmpty else{return 0}
            return sorted[min(sorted.count-1,Int(ceil(Double(sorted.count)*0.95))-1)]
        }
        for step in steps{
            guard !Task.isCancelled,NSApp.isActive,window.occlusionState.contains(.visible) else{
                return ["uiValid":false,"uiReason":"focus_lost_or_cancelled","uiSteps":rows]
            }
            let settingsAction=step=="settings_open" || step=="settings_close"
            if settingsAction{OMPSettingsNativePhases.begin()}
            else{OMPLibraryRegionPhases.begin()}
            let started=ProcessInfo.processInfo.systemUptime
            if step=="settings_open"{showMetadata=true}
            else if step=="settings_close"{showMetadata=false}
            else{changeSection(step)}
            let handler=(ProcessInfo.processInfo.systemUptime-started)*1000
            handlers.append(handler)
            var gaps:[Double]=[]
            var last=started
            while ProcessInfo.processInfo.systemUptime<started+0.48 && !Task.isCancelled{
                try? await Task.sleep(nanoseconds:8_333_333)
                let now=ProcessInfo.processInfo.systemUptime
                gaps.append((now-last)*1000);last=now
            }
            samples.append(contentsOf:gaps)
            let needsHost=OMPFixedLibraryHost.enabled && ["home","music","video","photos","favorites","recent"].contains(step)
            let hostVisible=window.contentView.map{OMPFixedLibraryHost.visible(in:$0)} ?? false
            let matched=step=="settings_open" ? (showMetadata && window.ompModalChild != nil) : (step=="settings_close" ? (!showMetadata && window.ompModalChild == nil) : section==step && (!needsHost || hostVisible))
            var row:[String:Any]=["action":step,"handlerMs":handler,"mainGapP95Ms":p95(gaps),
                         "mainGapMaxMs":gaps.max() ?? 0,"samples":gaps.count,"stateMatched":matched]
            // Keep the original scoring window, but distinguish a requested
            // sheet state from an actually attached native sheet.
            if step=="settings_open" || step=="settings_close"{
                row["nativeSheetAttached"]=window.attachedSheet != nil
                row["nativeSettingsVisible"]=window.ompModalChild != nil
                row["settingsEngine"]=(window.ompSettingsPanel as? OMPSettingsPanelWindow)?.independentOwner != nil ? "independent_panel":(window.ompSettingsPanel != nil ? "child_panel":(window.attachedSheet != nil ? "sheet":"closed"))
                row["settingsNativePhasesMs"]=OMPSettingsNativePhases.finish()
            }
            if !settingsAction{row["libraryRegionPhases"]=OMPLibraryRegionPhases.finish()}
            row["libraryHostVisible"]=hostVisible
            row["firstMainGapMs"]=gaps.first ?? 0
            row["mainGapPeak"]=ompBenchmarkMainGapPeak(gaps,maxGap:gaps.max() ?? 0)
            rows.append(row)
        }
        let valid = !Task.isCancelled && NSApp.isActive && window.occlusionState.contains(.visible) &&
            samples.count>=200 && rows.allSatisfy{($0["stateMatched"] as? Bool)==true}
        return ["uiValid":valid,"uiSamples":samples.count,"uiActionCount":rows.count,
                "uiHandlerP95Ms":p95(handlers),"uiHandlerMaxMs":handlers.max() ?? 0,
                "uiMainGapP95Ms":p95(samples),"uiMainGapMaxMs":samples.max() ?? 0,
                "uiGapOver33MsPct":Double(samples.filter{$0>33.333}.count)*100/Double(max(1,samples.count)),
                "uiSteps":rows,"uiMetric":"main_actor_wake_interval_not_rendered_fps"]
    }
    // Full suite is separate from the historical 16-step navigation score.
    // All mutations are local, opt-in and non-destructive to media files.
    @MainActor func benchmarkFullUI() async -> [String:Any]{
        guard let window=playerHostWindow,window.isVisible,!window.isMiniaturized,
              window.occlusionState.contains(.visible),NSApp.isActive,!viewportModalOpen,!tvOutput.windowOpen,!state.casting else{
            return ["fullValid":false,"fullReason":"window_not_ready","fullSteps":[]]
        }
        let oldSection=section,oldFilter=mediaFilter,oldFolder=folderFilter,oldQuery=query
        let oldGrid=gridView,oldSidebar=sidebar,oldExpanded=expandedPlayer,oldVolume=state.volume
        let oldBenchmarkDensity=benchmarkDensityOverride
        let oldShuffle=state.shuffle,oldRepeat=state.repeatMode
        let oldCurrent=state.current,oldContext=state.nowPlayingEntries
        let oldElapsed=state.elapsed,oldPlaying=state.player.isPlaying
        let oldSettings=settingsPage
        defer{
            cancelMediaSwipe();resetMediaViewport()
            if anyFullscreen{_ = exitFullscreenWithEscape()}
            showMetadata=false;settingsPage=oldSettings
            if let oldCurrent{
                state.select(oldCurrent,context:oldContext)
                if state.canSeek && oldElapsed.isFinite{state.seek(oldElapsed)}
                if !oldPlaying && state.player.isPlaying{state.toggle()}
            }else{state.stop()}
            state.volume=oldVolume;state.shuffle=oldShuffle;state.repeatMode=oldRepeat
            changeSection(oldSection);mediaFilter=oldFilter;folderFilter=oldFolder
            query=oldQuery;gridView=oldGrid;sidebar=oldSidebar;expandedPlayer=oldExpanded
            benchmarkDensityOverride=oldBenchmarkDensity
        }
        var rows:[[String:Any]]=[]
        var photoWidthFitChecks:[[String:Any]]=[]
        var videoWidthFitChecks:[[String:Any]]=[]
        var videoPausedGeometrySetup:[[String:Any]]=[]
        var iptvSetup:[[String:Any]]=[]
        var interrupted=false
        var externalInput=false
        var cachedSetupFailures:[String]=[]
        var fixtureFailures:[String]=[]
        var firstFocusFailure:[String:Any]=[:]
        var inFlightAction=""
        // Historical PASS is a completed optimization milestone, not fresh
        // regression evidence. The local ledger survives app/runner updates.
        let ledgerURL=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Open Media Player/BenchmarkSelfOptimize/ui-pass-v2.json")
        let benchmarkDir=OMPBenchmark.directory
        let sourceSHA=benchmarkDir.flatMap{try? String(contentsOf:$0.appendingPathComponent("ui-source-sha"),encoding:.utf8)}?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let retestAll=benchmarkDir.map{FileManager.default.fileExists(atPath:$0.appendingPathComponent("ui-retest-all").path)} ?? false
        // Seeds are actual PASS rows from completed, valid full UI reports.
        var ledger:[String:String]=[:]
        // Reset the active milestone set to the 39 fresh PASS rows from
        // the complete .78 audit; the v1 ledger remains untouched as history.
        // Do not resurrect a seed after a subsequent fresh failure.
        if let data=try? Data(contentsOf:ledgerURL),let saved=try? JSONDecoder().decode([String:String].self,from:data){
            for (name,sha) in saved where sha.count==40 && sha.allSatisfy({$0.isHexDigit}){ledger[name]=sha}
        }else{
            for name in ["music_list_scroll_top","music_pause_initial","music_play","music_pause","music_seek","music_trackpad_lyrics_block_enter","music_trackpad_lyrics_block_exit","music_touch_reject_short_up","music_touch_reject_diagonal_up","music_touch_lyrics_block_enter","music_touch_reject_short_down","music_touch_reject_diagonal_down","music_touch_lyrics_block_exit","photos_pinch_zoom","photos_pan","photos_swipe_next","photos_swipe_previous","photos_next_button","photos_touch_reject_short_up","photos_touch_reject_diagonal_up","photos_touch_reject_short_down","photos_touch_reject_diagonal_down","video_pause_initial","video_play","video_pause","video_seek","video_seek_hold","video_seek_resume_native","video_volume_keyboard","video_pan","video_rotate","video_previous_button","video_touch_reject_diagonal_up","video_touch_reject_short_down","video_touch_reject_diagonal_down","iptv_touch_reject_short_up","iptv_touch_reject_diagonal_up","iptv_touch_reject_short_down","iptv_touch_reject_diagonal_down"]{ledger[name]="2cc803d119ae326f807ad7af12d42475ffa8797e"}
        }
        // The new hosting boundary changes native scroll identity. Re-measure
        // all twelve edge traversals for this candidate even if historically
        // passed; retain other historical rows and unchanged scoring.
        let recheckLibrary=(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)=="0.10.2.126"
        // Changing the default library path invalidates cached traversal
        // evidence. Also rerun previously cached music fullscreen rejects
        // and lyrics-block cases when testing the new native transaction.
        let recheckGrid=["0.10.2.127","0.10.2.132","0.10.2.133","0.10.2.135"].contains(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")
        let recheckSettings=["0.10.2.129","0.10.2.131"].contains(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")
        let recheckPhotoWidth=(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)=="0.10.2.136"
        let recheckVideoGeometry=(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)=="0.10.2.139"
        let recheckThumbnailLayout=(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)=="0.10.2.140"
        let cached=retestAll ? [:]:ledger.filter{
            // Keep historical evidence but remeasure affected library scroll actions.
            if recheckThumbnailLayout && ($0.key.contains("_list_scroll_") || $0.key.contains("_grid_scroll_")){return false}
            // Video gesture geometry is now measured on a verified paused
            // frame. Remeasure the affected historical gesture cases.
            if recheckVideoGeometry && $0.key.hasPrefix("video_") &&
                ($0.key.contains("_trackpad_fullscreen_") || $0.key.contains("_touch_")){return false}
            if recheckPhotoWidth && $0.key.hasPrefix("photos_"){return false}
            if recheckSettings && $0.key.hasPrefix("settings_"){return false}
            if recheckGrid && ($0.key.contains("scroll") || $0.key.hasPrefix("tab_") || $0.key=="grid_mode" || $0.key=="list_mode" || $0.key=="search" || $0.key=="search_clear"){return false}
            if recheckLibrary && ($0.key.contains("scroll") || $0.key.hasPrefix("tab_") || $0.key.hasPrefix("sidebar_") || $0.key.hasSuffix("_open") || $0.key.contains("fullscreen") || $0.key=="list_mode" || $0.key=="grid_mode" || $0.key=="search" || $0.key=="search_clear"){return false}
            if recheckLibrary && $0.key.hasPrefix("music_") &&
                ($0.key.contains("fullscreen") || $0.key.contains("lyrics_block") || $0.key.contains("touch_reject")){return false}
            return true
        }
        func cachedRow(_ name:String)->Bool{
            guard let sha=cached[name] else{return false}
            rows.append(["action":name,"status":"PASS_CACHED","sourceSHA":sha,"measuredThisRound":false])
            return true
        }
        // Test gestures call production handlers directly, without posting events.
        // Real clicks/keys/gestures entering this app invalidate the run.
        let inputMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown,.scrollWheel,.magnify,.rotate,.swipe]){event in
            externalInput=true;return event
        }
        defer{if let inputMonitor{NSEvent.removeMonitor(inputMonitor)}}
        func focused()->Bool{
            let cancelled=Task.isCancelled,active=NSApp.isActive,visible=window.isVisible
            let minimized=window.isMiniaturized,unoccluded=window.occlusionState.contains(.visible)
            let ok = !externalInput && !cancelled && active && visible && !minimized && unoccluded
            if !ok && firstFocusFailure.isEmpty{
                let foreground=NSWorkspace.shared.frontmostApplication
                firstFocusFailure=["externalInput":externalInput,"taskCancelled":cancelled,"appActive":active,
                                   "windowVisible":visible,"windowMinimized":minimized,"windowUnoccluded":unoccluded,
                                   "lastAction":rows.last?["action"] as? String ?? "",
                                   "inFlightAction":inFlightAction,
                                   "frontmostIsOMP":foreground?.processIdentifier==ProcessInfo.processInfo.processIdentifier,
                                   "frontmostBundleID":foreground?.bundleIdentifier ?? "",
                                   "windowKey":window.isKeyWindow,"windowCanBecomeKey":window.canBecomeKey,
                                   "windowMain":window.isMainWindow,"windowCanBecomeMain":window.canBecomeMain,
                                   "hasMainWindow":NSApp.mainWindow != nil,
                                   "windowTitled":window.styleMask.contains(.titled)]
            }
            return ok
        }
        func p95(_ values:[Double])->Double{
            let sorted=values.sorted()
            return sorted.isEmpty ? 0:sorted[min(sorted.count-1,Int(ceil(Double(sorted.count)*0.95))-1)]
        }
        func skip(_ name:String,_ reason:String){
            rows.append(["action":name,"status":"SKIP","reason":reason])
        }
        func measure(_ name:String,kind:String="production_action",seconds:Double=0.65,
                     action:()->Void,tick:((Int)->Void)?=nil,observe:(()->Void)?=nil,check:()->Bool) async{
            let previousAction=inFlightAction;inFlightAction=name
            defer{inFlightAction=previousAction}
            guard focused() else{interrupted=true;skip(name,"focus_lost");return}
            if !name.hasPrefix("tv_") && cachedRow(name){
                // Independent completed actions need not execute at all. For
                // dependent actions, perform setup only, without timing or
                // collecting samples. This preserves later test preconditions.
                let independent=["music_volume","music_mute","music_volume_keyboard","video_volume","video_mute","video_volume_keyboard","video_pan","photos_pan","music_seek"]
                let bothScroll=cached["library_scroll"] != nil && cached["library_scroll_reverse"] != nil
                let bothPhotoSwipe=cached["photos_swipe_next"] != nil && cached["photos_swipe_previous"] != nil
                let allVideoSeek=cached["video_seek"] != nil && cached["video_seek_hold"] != nil && cached["video_seek_resume_native"] != nil
                if independent.contains(name) ||
                    (bothScroll && ["library_scroll","library_scroll_reverse"].contains(name)) ||
                    (bothPhotoSwipe && ["photos_swipe_next","photos_swipe_previous"].contains(name)) ||
                    (allVideoSeek && ["video_seek","video_seek_hold","video_seek_resume_native"].contains(name)) ||
                    (name.hasPrefix("settings_") && name != "settings_open" && name != "settings_close"){
                    return
                }
                action()
                if let tick{
                    for i in 1...12{
                        guard focused() else{interrupted=true;return}
                        try? await Task.sleep(nanoseconds:16_666_666)
                        tick(i)
                    }
                }
                if name=="video_seek_hold"{try? await Task.sleep(nanoseconds:2_200_000_000)}
                else{try? await Task.sleep(nanoseconds:150_000_000)}
                if !(await wait(check,limit:3)){
                    if focused(){
                        cachedSetupFailures.append(name)
                        if let index=rows.indices.last,rows[index]["action"] as? String==name{
                            rows[index]["cachedSetupMatched"]=false
                            rows[index]["cachedSetupReason"]="dependent_state_not_restored"
                        }
                    }else{interrupted=true}
                }
                return
            }
            let fullscreenAction=name.hasSuffix("_fullscreen_enter") || name.hasSuffix("_fullscreen_exit")
            if fullscreenAction{OMPPhotoWindowSnapshot.resetBenchmarkPhases();OMPFullscreenDeferredPhases.begin()}
            let originalHost=fullscreenAction ? window.contentView:nil
            let originalController=fullscreenAction ? window.contentViewController:nil
            let videoSwipe=name=="video_swipe_next" || name=="video_swipe_previous"
            let musicLoad=["music_open","music_swipe_next","music_swipe_previous","music_next_button","music_previous_button"].contains(name)
            if videoSwipe || musicLoad{OMPVideoSwipePhases.begin()}
            let settingsAction=name.hasPrefix("settings_")
            if settingsAction{OMPSettingsNativePhases.begin()}
            // Include post-handler music presentation work in the existing action-scoped collector.
            let libraryAction=musicLoad || name=="music_spectrum_toggle" || (fullscreenAction && name.hasPrefix("music_")) || name.hasPrefix("tab_") || ["sidebar_toggle","sidebar_restore","list_mode","grid_mode","search","search_clear"].contains(name)
            if libraryAction{OMPLibraryRegionPhases.begin()}
            let start=ProcessInfo.processInfo.systemUptime
            action()
            let handler=(ProcessInfo.processInfo.systemUptime-start)*1000
            let nativePhases=fullscreenAction ? OMPPhotoWindowSnapshot.benchmarkPhases:[:]
            var gaps:[Double]=[],tickHandlers:[Double]=[]
            var last=start,tickIndex=0
            while ProcessInfo.processInfo.systemUptime-start<seconds && focused(){
                try? await Task.sleep(nanoseconds:8_333_333)
                let now=ProcessInfo.processInfo.systemUptime
                gaps.append((now-last)*1000);last=now
                observe?()
                if gaps.count.isMultiple(of:2),let tick{
                    tickIndex+=1
                    let tickStart=ProcessInfo.processInfo.systemUptime
                    tick(tickIndex)
                    tickHandlers.append((ProcessInfo.processInfo.systemUptime-tickStart)*1000)
                }
            }
            let valid=focused()
            if !valid{interrupted=true}
            let deferredVideoPhases=fullscreenAction ? OMPFullscreenDeferredPhases.finish():[:]
            let isolatedHostUsed=nativePhases["isolateHost"] != nil
            // Verify actual host identity on every fullscreen path, not only isolated style.
            let hostPreserved = !fullscreenAction || (window.contentView === originalHost && window.contentViewController === originalController)
            let matched=valid && check() && hostPreserved
            let maxGap=gaps.max() ?? 0
            let over=Double(gaps.filter{$0>33.333}.count)*100/Double(max(1,gaps.count))
            let pass=matched && !gaps.isEmpty && handler<=8.33 && p95(gaps)<=16.67 && maxGap<=50 && over<=1
            var row:[String:Any]=["action":name,"input":kind,"status":!valid ? "INVALID":(!matched ? "FAIL_STATE":(pass ? "PASS":"PENDING")),
                         "stateMatched":matched,"handlerMs":handler,"mainGapP95Ms":p95(gaps),
                         "mainGapMaxMs":maxGap,"gapOver33Pct":over,"samples":gaps.count]
            row["firstMainGapMs"]=gaps.first ?? 0
            row["mainGapPeak"]=ompBenchmarkMainGapPeak(gaps,maxGap:maxGap)
            if fullscreenAction,!nativePhases.isEmpty{row["fullscreenNativePhasesMs"]=nativePhases}
            if fullscreenAction,!deferredVideoPhases.isEmpty{row["fullscreenDeferredVideoPhasesMs"]=deferredVideoPhases}
            if fullscreenAction{
                row["fullscreenIsolatedHostUsed"]=isolatedHostUsed
                row["fullscreenHostPreserved"]=hostPreserved
                row["fullscreenWindowTitled"]=window.styleMask.contains(.titled)
                if !OMPPhotoWindowSnapshot.benchmarkRestoreFocus.isEmpty{
                    row["fullscreenRestoreFocus"]=OMPPhotoWindowSnapshot.benchmarkRestoreFocus
                }
                row["fullscreenWindowMain"]=window.isMainWindow
            }
            if videoSwipe || musicLoad{row[videoSwipe ? "videoSwipePhasesMs":"musicLoadPhasesMs"]=OMPVideoSwipePhases.finish()}
            if settingsAction{row["settingsNativePhasesMs"]=OMPSettingsNativePhases.finish()}
            if libraryAction{row["libraryRegionPhases"]=OMPLibraryRegionPhases.finish()}
            if !tickHandlers.isEmpty{
                row["gestureTickP95Ms"]=p95(tickHandlers)
                row["gestureTickMaxMs"]=tickHandlers.max() ?? 0
            }
            if name.hasPrefix("video_"){
                // Only aggregate playback state, no filenames or URLs.
                row["videoElapsed"]=state.elapsed.isFinite ? state.elapsed:0
                row["videoNativeElapsed"]=max(0,Double(state.player.time.intValue)/1000)
                row["videoDuration"]=state.duration.isFinite ? state.duration:0
                row["videoPlaying"]=state.player.isPlaying
                row["videoEngineState"]=String(describing:state.player.state)
                row["videoRecoveryCount"]=state.debugRecoveryCount
            }
            rows.append(row)
        }
        func wait(_ predicate:()->Bool,limit:Double=4) async -> Bool{
            let end=ProcessInfo.processInfo.systemUptime+limit
            while focused() && ProcessInfo.processInfo.systemUptime<end{
                if predicate(){return true}
                try? await Task.sleep(nanoseconds:100_000_000)
            }
            return focused() && predicate()
        }
        func findScroll(_ view:NSView)->[NSScrollView]{
            let own=(view as? NSScrollView).map{[$0]} ?? []
            return own+view.subviews.flatMap{findScroll($0)}
        }
        func listScroll()->NSScrollView?{
            guard let root=window.contentView else{return nil}
            return findScroll(root).filter{v in
                v.window===window && !v.isHiddenOrHasHiddenAncestor && v.bounds.width>250 &&
                (v.documentView?.frame.height ?? 0)>v.contentView.bounds.height+10
            }.max{($0.bounds.width*$0.bounds.height)<($1.bounds.width*$1.bounds.height)}
        }
        func wheel(_ view:NSScrollView,_ amount:Int32){
            if let cg=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:amount,wheel2:0,wheel3:0),
               let event=NSEvent(cgEvent:cg){view.scrollWheel(with:event)}
        }
        func libraryScroll(in view:NSView,key:String)->NSScrollView?{
            if let probe=view as? OMPLibraryScrollMemory.Probe,let scroll=probe.benchmarkScroll(for:key){return scroll}
            for child in view.subviews{if let found=libraryScroll(in:child,key:key){return found}}
            return nil
        }
        func edges(_ scroll:NSScrollView)->(top:CGFloat,bottom:CGFloat,y:CGFloat){
            let clip=scroll.contentView
            var low=clip.bounds,high=clip.bounds
            low.origin.y = -1_000_000_000;high.origin.y = 1_000_000_000
            let lo=clip.constrainBoundsRect(low).origin.y,hi=clip.constrainBoundsRect(high).origin.y
            return scroll.documentView?.isFlipped == false ? (hi,lo,clip.bounds.origin.y):(lo,hi,clip.bounds.origin.y)
        }
        // Repeated native pixel scroll events, never jump to the destination.
        // Recompute the edges as lazy SwiftUI rows realize their actual heights.
        func fullScroll(_ scroll:NSScrollView,label:String,down:Bool,itemCount:Int) async{
            let previousAction=inFlightAction;inFlightAction=label
            defer{inFlightAction=previousAction}
            guard focused() else{interrupted=true;skip(label,"focus_or_input_interrupted");return}
            if cachedRow(label){return}
            let gridProbe=label.contains("_grid_scroll_") ? OMPGridScrollProbe.begin(scroll):nil
            defer{gridProbe?.finish()}
            let initial=edges(scroll)
            OMPLibraryRegionPhases.begin()
            let start=ProcessInfo.processInfo.systemUptime
            var last=start,stableSince:Double?=nil
            var gaps:[Double]=[],handlers:[Double]=[]
            var travel:CGFloat=0,previousY=initial.y,previousEdge:CGFloat?=nil
            var reached=false,tick=0
            let limit=45.0
            while focused() && scroll.window===window && ProcessInfo.processInfo.systemUptime-start<limit{
                let edge=edges(scroll)
                let target=down ? edge.bottom:edge.top
                if abs(edge.y-target)<=2{
                    if let previousEdge,abs(previousEdge-target)<=2{
                        if stableSince==nil{stableSince=ProcessInfo.processInfo.systemUptime}
                        if ProcessInfo.processInfo.systemUptime-(stableSince ?? start)>=0.30{reached=true;break}
                    }else{stableSince=nil}
                }else{
                    stableSince=nil
                    if tick.isMultiple(of:2){
                        let before=ProcessInfo.processInfo.systemUptime
                        // Cap the per-event movement; keep scrolling at a human-like cadence.
                        wheel(scroll,down ? -160:160)
                        handlers.append((ProcessInfo.processInfo.systemUptime-before)*1000)
                    }
                }
                previousEdge=target
                travel+=abs(edge.y-previousY);previousY=edge.y
                try? await Task.sleep(nanoseconds:8_333_333)
                let now=ProcessInfo.processInfo.systemUptime
                gaps.append((now-last)*1000);last=now;tick+=1
            }
            let final=edges(scroll),valid=focused() && scroll.window===window
            let libraryPhases=OMPLibraryRegionPhases.finish()
            if !valid{interrupted=true}
            travel+=abs(final.y-previousY)
            let matched=valid && reached && abs(final.y-(down ? final.bottom:final.top))<=2 && travel>2 && !handlers.isEmpty
            let maxGap=gaps.max() ?? 0,over=Double(gaps.filter{$0>33.333}.count)*100/Double(max(1,gaps.count))
            let handler=p95(handlers)
            let pass=matched && !gaps.isEmpty && handler<=8.33 && p95(gaps)<=16.67 && maxGap<=50 && over<=1
            var scrollRow:[String:Any]=["action":label,"input":"native_scroll_event","status":!valid ? "INVALID":(!matched ? "FAIL_STATE":(pass ? "PASS":"PENDING")),
                         "stateMatched":matched,"handlerMs":handler,"mainGapP95Ms":p95(gaps),"mainGapMaxMs":maxGap,
                         "gapOver33Pct":over,"samples":gaps.count,"scrollEvents":handlers.count,"scrollItemCount":itemCount,
                         "scrollDistancePx":Double(travel),"scrollStartY":Double(initial.y),"scrollEndY":Double(final.y),
                         "scrollTopY":Double(final.top),"scrollBottomY":Double(final.bottom),
                         "scrollReachedEdge":reached,"scrollDurationMs":(ProcessInfo.processInfo.systemUptime-start)*1000,
                         "scrollViewportWidth":Double(scroll.contentView.bounds.width),"scrollViewportHeight":Double(scroll.contentView.bounds.height),
                         "scrollDensity":safeFileDensity,"scrollDensityOverride":benchmarkDensityOverride != nil]
            scrollRow["firstMainGapMs"]=gaps.first ?? 0
            scrollRow["mainGapPeak"]=ompBenchmarkMainGapPeak(gaps,maxGap:maxGap)
            scrollRow["libraryRegionPhases"]=libraryPhases
            if let stableSince{scrollRow["scrollEdgeStableSinceOffsetMs"]=(stableSince-start)*1000}
            if let gridProbe{scrollRow["gridRefreshDiagnostics"]=gridProbe.report()}
            rows.append(scrollRow)
        }
        func fullLibraryTraversal(_ tab:String,grid:Bool) async{
            guard focused() else{interrupted=true;return}
            let prefix=tab+(grid ? "_grid":"_list")
            if cached[prefix+"_scroll_bottom"] != nil && cached[prefix+"_scroll_top"] != nil{
                _=cachedRow(prefix+"_scroll_bottom");_=cachedRow(prefix+"_scroll_top");return
            }
            changeSection(tab);gridView=grid
            let key=libraryScrollKey
            let count=visible.count
            // Allow view mounting and saved-scroll restoration before the timed traversal.
            try? await Task.sleep(nanoseconds:650_000_000)
            let previousDensity=benchmarkDensityOverride
            defer{benchmarkDensityOverride=previousDensity}
            guard let root=window.contentView,let initialScroll=libraryScroll(in:root,key:key) else{
                skip(prefix+"_scroll_bottom","library_scroller_not_ready");skip(prefix+"_scroll_top","library_scroller_not_ready");return
            }
            var scroll=initialScroll
            var bounds=edges(scroll)
            // When actual items fit, use a supported lower display density
            // (larger cards) only for setup, never duplicate media or score a
            // no-op. Record the exact viewport/density for comparability.
            if grid,abs(bounds.bottom-bounds.top)<=2,count>0,safeFileDensity<1.9{
                benchmarkDensityOverride=1.9
                try? await Task.sleep(nanoseconds:650_000_000)
                guard focused(),let root=window.contentView,let mounted=libraryScroll(in:root,key:key) else{
                    skip(prefix+"_scroll_bottom","library_scroller_not_ready_after_density");skip(prefix+"_scroll_top","library_scroller_not_ready_after_density");return
                }
                scroll=mounted;bounds=edges(scroll)
            }
            guard abs(bounds.bottom-bounds.top)>2 else{
                skip(prefix+"_scroll_bottom","content_fits_viewport");skip(prefix+"_scroll_top","content_fits_viewport");return
            }
            // Setup only: begin from the top so both measured directions cover
            // the entire document. The measured sweeps use native events exclusively.
            let clip=scroll.contentView
            clip.scroll(to:NSPoint(x:clip.bounds.origin.x,y:bounds.top));scroll.reflectScrolledClipView(clip)
            try? await Task.sleep(nanoseconds:350_000_000)
            await fullScroll(scroll,label:prefix+"_scroll_bottom",down:true,itemCount:count)
            if cached[prefix+"_scroll_bottom"] != nil && cached[prefix+"_scroll_top"] == nil{
                // Setup for the pending reverse sweep, not a timed traversal.
                for _ in 0..<10{
                    let target=edges(scroll).bottom
                    clip.scroll(to:NSPoint(x:clip.bounds.origin.x,y:target));scroll.reflectScrolledClipView(clip)
                    try? await Task.sleep(nanoseconds:100_000_000)
                    let actual=edges(scroll)
                    if abs(actual.y-actual.bottom)<=2{break}
                }
            }
            await fullScroll(scroll,label:prefix+"_scroll_top",down:false,itemCount:count)
        }
        func candidates(_ kind:MediaKind)->[MediaEntry]{
            OMPPlaylistTools.unique(state.library+state.items+state.history+state.savedHistory)
                .filter{$0.kind==kind && $0.url.isFileURL && state.isVisibleInLibrary($0) && FileManager.default.fileExists(atPath:$0.url.path)}
        }
        // Keep the original 82 actions intact; append 20 scored gesture
        // actions. Find the actual mounted production probe, not a mock view.
        func fullscreenProbe(_ view:NSView)->OMPViewportGestureProbe.ProbeView?{
            if let probe=view as? OMPViewportGestureProbe.ProbeView,
               probe.gestureCoordinator?.fullscreenSwipe != nil,
               !probe.isHiddenOrHasHiddenAncestor,probe.bounds.width>1,probe.bounds.height>1{return probe}
            for child in view.subviews{if let found=fullscreenProbe(child){return found}}
            return nil
        }
        func gestureLabels(_ name:String)->[String]{
            ["trackpad","touch"].flatMap{device in ["enter","exit"].map{name+"_"+device+"_fullscreen_"+$0}} +
            ["short","diagonal"].flatMap{variant in ["up","down"].map{name+"_touch_reject_"+variant+"_"+$0}}
        }
        func sameFrame(_ a:NSRect,_ b:NSRect)->Bool{
            abs(a.minX-b.minX)<2 && abs(a.minY-b.minY)<2 && abs(a.width-b.width)<2 && abs(a.height-b.height)<2
        }
        func fullscreenGestureSuite(_ kind:MediaKind,name:String) async{
            let labels=gestureLabels(name)
            let exclusions=kind == .music ? ["trackpad","touch"].flatMap{device in ["enter","exit"].map{"music_"+device+"_lyrics_block_"+$0}}:[]
            guard trackpadGestures else{for label in labels+exclusions{skip(label,"gesture_disabled")};return}
            let previousLyrics=showLyrics
            if kind == .music{showLyrics=true}
            defer{if kind == .music{showLyrics=previousLyrics}}
            resetMediaViewport()
            if anyFullscreen{_ = exitFullscreenWithEscape()}
            try? await Task.sleep(nanoseconds:550_000_000)
            let originalFrame=window.frame
            let originalID=state.current?.id
            let pausedVideoGeometry=kind == .video
            func sameGestureMedia()->Bool{
                state.current?.id==originalID &&
                    (!pausedVideoGeometry || (state.player.state == .paused && !state.player.isPlaying))
            }
            // A failed entry/exit must remain a failure, but must not poison
            // the independent gesture pair that follows it. Wait for the actual
            // restored frame, not just the Boolean which flips before animation.
            func restoreGestureStart() async -> Bool{
                if anyFullscreen{_ = exitFullscreenWithEscape()}
                guard await wait({!anyFullscreen && sameFrame(window.frame,originalFrame)},limit:3) else{return false}
                let remaining=0.46-Date().timeIntervalSince(fullscreenToggleTime)
                if remaining>0{try? await Task.sleep(nanoseconds:UInt64(remaining*1_000_000_000))}
                return focused() && !anyFullscreen && sameFrame(window.frame,originalFrame)
            }
            func perform(_ label:String,device:String,enter:Bool,blocked:Bool) async{
                guard let root=window.contentView,let probe=fullscreenProbe(root),let coordinator=probe.gestureCoordinator else{
                    skip(label,"mounted_gesture_probe_missing");return
                }
                let p=CGPoint(x:probe.bounds.minX+probe.bounds.width*(blocked ? 0.88:0.24),y:probe.bounds.midY)
                let before=anyFullscreen
                guard before != enter else{skip(label,"fullscreen_precondition");return}
                let region=coordinator.regionAllows(p)
                // A blocked lyric test must actually start in an excluded
                // region; a positive test must start in the eligible canvas.
                var consumed=false
                await measure(label,kind:device=="trackpad" ? "normalized_trackpad_fullscreen":"normalized_direct_touch_fullscreen",seconds:1.5,action:{
                    if device=="trackpad"{
                        // Cover both natural and traditional scroll settings.
                        let natural=enter
                        // Physical up: natural scroll delta negative; physical
                        // down: traditional scroll delta negative.
                        let delta:CGFloat=(enter ? 1:-1)*(natural ? -1:1)*36
                        _=coordinator.verticalScroll(phase:.began,inverted:natural,dy:delta,p:p)
                        _=coordinator.verticalScroll(phase:.changed,inverted:natural,dy:delta,p:p)
                        consumed=coordinator.verticalScroll(phase:.ended,inverted:natural,p:p)
                        // Momentum must not trigger another fullscreen action.
                        _=coordinator.verticalScroll(phase:[],momentum:.changed,inverted:natural,dy:delta,p:p)
                    }else{
                        consumed=coordinator.normalizedDirectSwipe(dx:0,dy:enter ? 90:-90,p:p)
                    }
                },check:{
                    guard sameGestureMedia() else{return false}
                    if blocked{return !region && !consumed && anyFullscreen==before}
                    guard region,consumed,anyFullscreen==enter else{return false}
                    if enter{return window.screen.map{sameFrame(window.frame,$0.frame)} ?? false}
                    return sameFrame(window.frame,originalFrame)
                })
                if let index=rows.indices.last,rows[index]["action"] as? String==label,rows[index]["status"] as? String != "PASS_CACHED"{
                    rows[index]["gestureRegionAllowed"]=region
                    rows[index]["gestureConsumed"]=consumed
                    rows[index]["gestureFullscreenBefore"]=before
                    rows[index]["gestureFullscreenAfter"]=anyFullscreen
                    rows[index]["gestureOriginalFrameRestored"]=sameFrame(window.frame,originalFrame)
                    if pausedVideoGeometry{rows[index]["gestureMediaPolicy"]="paused-local-video-v1"}
                }
            }
            // Rejected one-finger swipes must leave the current media,
            // fullscreen state and actual window frame unchanged.
            func rejectTouch(_ variant:String,up:Bool) async{
                let label=name+"_touch_reject_"+variant+"_"+(up ? "up":"down")
                guard let root=window.contentView,let probe=fullscreenProbe(root),let coordinator=probe.gestureCoordinator else{
                    skip(label,"mounted_gesture_probe_missing");return
                }
                let p=CGPoint(x:probe.bounds.minX+probe.bounds.width*0.24,y:probe.bounds.midY)
                let before=anyFullscreen,frameBefore=window.frame
                guard before != up else{skip(label,"fullscreen_precondition");return}
                guard coordinator.regionAllows(p) else{skip(label,"gesture_region_unavailable");return}
                var consumed=false
                let dx:CGFloat=variant=="short" ? 0:90
                let dy:CGFloat=(variant=="short" ? 36:48)*(up ? 1:-1)
                await measure(label,kind:"normalized_direct_touch_rejection",seconds:0.8,action:{
                    consumed=coordinator.normalizedDirectSwipe(dx:dx,dy:dy,p:p)
                },check:{
                    !consumed && anyFullscreen==before && sameGestureMedia() && sameFrame(window.frame,frameBefore)
                })
                if let index=rows.indices.last,rows[index]["action"] as? String==label,rows[index]["status"] as? String != "PASS_CACHED"{
                    rows[index]["gestureConsumed"]=consumed
                    rows[index]["gestureFullscreenBefore"]=before
                    rows[index]["gestureFullscreenAfter"]=anyFullscreen
                    rows[index]["gestureFrameUnchanged"]=sameFrame(window.frame,frameBefore)
                    if pausedVideoGeometry{rows[index]["gestureMediaPolicy"]="paused-local-video-v1"}
                }
            }
            for device in ["trackpad","touch"]{
                guard await restoreGestureStart() else{
                    for enter in [true,false]{
                        let suffix=enter ? "enter":"exit"
                        if device=="touch"{
                            for variant in ["short","diagonal"]{skip(name+"_touch_reject_"+variant+"_"+(enter ? "up":"down"),"fullscreen_restore_not_settled")}
                        }
                        if kind == .music{skip("music_"+device+"_lyrics_block_"+suffix,"fullscreen_restore_not_settled")}
                        skip(name+"_"+device+"_fullscreen_"+suffix,"fullscreen_restore_not_settled")
                    }
                    continue
                }
                for enter in [true,false]{
                    let suffix=enter ? "enter":"exit"
                    if device=="touch"{
                        await rejectTouch("short",up:enter)
                        await rejectTouch("diagonal",up:enter)
                    }
                    if kind == .music{await perform("music_"+device+"_lyrics_block_"+suffix,device:device,enter:enter,blocked:true)}
                    await perform(name+"_"+device+"_fullscreen_"+suffix,device:device,enter:enter,blocked:false)
                }
                _ = await restoreGestureStart()
            }
            // New functionality is separately reported; preserve the 118
            // scored actions and their measurement windows exactly.
            if (kind == .photos && !state.slideshowRunning) || kind == .video{
                func recordWidthFit(_ result:[String:Any]){
                    if kind == .photos{photoWidthFitChecks.append(result)}
                    else{videoWidthFitChecks.append(result)}
                }
                for device in ["trackpad","touch"]{
                    guard await restoreGestureStart() else{
                        recordWidthFit(["device":device,"status":"SKIP","reason":"restore_not_ready"]);continue
                    }
                    resetMediaViewport()
                    toggleFullscreen()
                    guard await wait({(kind == .photos ? photoFullscreen:videoFullscreen) && window.screen.map{sameFrame(window.frame,$0.frame)}==true},limit:3) else{
                        recordWidthFit(["device":device,"status":"FAIL_STATE","reason":"fullscreen_not_ready"]);continue
                    }
                    try? await Task.sleep(nanoseconds:550_000_000)
                    guard focused(),let root=window.contentView,let probe=fullscreenProbe(root),let c=probe.gestureCoordinator else{
                        recordWidthFit(["device":device,"status":"SKIP","reason":"probe_not_ready"]);continue
                    }
                    let size=probe.bounds.size,p=CGPoint(x:probe.bounds.midX,y:probe.bounds.midY)
                    let fitted:(Double,Double)
                    if kind == .photos{fitted=photoFittedSize(size)}
                    else{
                        guard let videoFit=videoWidthFitSize(size) else{
                            recordWidthFit(["device":device,"status":"SKIP","reason":"video_geometry_unavailable"])
                            _=await restoreGestureStart();continue
                        }
                        fitted=videoFit
                    }
                    var expected=mediaViewport
                    expected.zoomToFitWidth(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
                    var consumed=false
                    if device=="trackpad"{
                        _=c.verticalScroll(phase:.began,inverted:true,dy:-36,p:p)
                        _=c.verticalScroll(phase:.changed,inverted:true,dy:-36,p:p)
                        consumed=c.verticalScroll(phase:.ended,inverted:true,p:p)
                    }else{consumed=c.normalizedDirectSwipe(dx:0,dy:90,p:p)}
                    try? await Task.sleep(nanoseconds:300_000_000)
                    let zoom=mediaViewport.zoom
                    let matched=consumed && (kind == .photos ? photoFullscreen:videoFullscreen) && sameGestureMedia() && abs(zoom-expected.zoom)<0.0001
                    let panRegionReleased=zoom<=1 || !c.regionAllows(p)
                    recordWidthFit(["device":device,"status":matched && panRegionReleased ? "PASS":"FAIL_STATE","zoom":zoom,"expectedZoom":expected.zoom,"panRegionReleased":panRegionReleased,"alreadyFitsWidth":expected.zoom<=1])
                    resetMediaViewport()
                    _=await restoreGestureStart()
                }
            }
        }
        state.shuffle=false;state.repeatMode = .off
        if state.player.isPlaying{state.toggle()}
        query=""
        // Fresh TV rows are separate from the historical 118-action UI ledger.
        // Run before local fullscreen gestures: losing focus there must not starve TV coverage.
        var tvRows:[[String:Any]]=[]
        var tvStatus="SKIP_NO_DISPLAY"
        var tvGeometry:[String:Any]=[:]
        refreshExternalDisplays()
        let hostDisplay=window.screen.flatMap{OMPTVOutput.displayID($0)}
        let mirrors=OMPTVOutput.mirrorPeers()
        let external=NSScreen.screens.filter{screen in
            guard let id=OMPTVOutput.displayID(screen),let hostDisplay else{return false}
            return id != hostDisplay && !mirrors.contains(id)
        }
        func processUsage()->(cpu:Double,peakRSS:Int64){
            var usage=rusage()
            guard Darwin.getrusage(RUSAGE_SELF,&usage)==0 else{return (-1,-1)}
            let u=usage.ru_utime,s=usage.ru_stime
            return (Double(u.tv_sec)+Double(u.tv_usec)/1_000_000+Double(s.tv_sec)+Double(s.tv_usec)/1_000_000,Int64(usage.ru_maxrss))
        }
        func tvMeasure(_ label:String,seconds:Double,action:()->Void,observe:(()->Void)?=nil,check:()->Bool) async{
            let before=processUsage(),started=ProcessInfo.processInfo.systemUptime,first=rows.count
            await measure("tv_"+label,kind:"external_native_display",seconds:seconds,action:action,observe:observe,check:check)
            let after=processUsage(),elapsed=max(0.001,ProcessInfo.processInfo.systemUptime-started)
            if rows.count>first{
                var result=rows.removeLast()
                if before.cpu>=0 && after.cpu>=before.cpu{result["appCPUPercent"]=100*(after.cpu-before.cpu)/elapsed}
                if after.peakRSS>=0{result["appPeakRSSBytes"]=after.peakRSS;result["appPeakRSSGrowthBytes"]=max(0,after.peakRSS-before.peakRSS)}
                result["sampleWallSeconds"]=elapsed
                tvRows.append(result)
            }
        }
        func tvSkip(_ name:String,_ reason:String){tvRows.append(["action":"tv_"+name,"status":"SKIP","reason":reason])}
        if external.count==1,let screen=external.first,let displayID=OMPTVOutput.displayID(screen){
            tvStatus="PENDING"
            tvGeometry=["pixelWidth":CGDisplayPixelsWide(displayID),"pixelHeight":CGDisplayPixelsHigh(displayID),
                        "logicalWidth":Double(screen.frame.width),"logicalHeight":Double(screen.frame.height),
                        "refreshHz":CGDisplayCopyDisplayMode(displayID)?.refreshRate ?? 0]
            let tvPriorCurrent=state.current,tvPriorContext=state.nowPlayingEntries
            let tvPriorElapsed=state.elapsed,tvPriorPlaying=state.player.isPlaying
            defer{
                if tvOutput.windowOpen{tvOutput.closeDisplay()}
                if let tvPriorCurrent{
                    state.select(tvPriorCurrent,context:tvPriorContext)
                    if state.canSeek && tvPriorElapsed.isFinite{state.seek(tvPriorElapsed)}
                    if !tvPriorPlaying && state.player.isPlaying{state.toggle()}
                }else{state.stop()}
                changeSection(oldSection);mediaFilter=oldFilter;folderFilter=oldFolder
                query="";gridView=oldGrid;sidebar=oldSidebar;expandedPlayer=oldExpanded
            }
            func ready(_ entry:MediaEntry)->Bool{
                guard state.current?.id==entry.id else{return false}
                if entry.kind == .photos{return state.photo != nil}
                if entry.kind == .music{return state.duration>0 && state.player.isPlaying}
                return state.player.isPlaying && (state.player.hasVideoOut || state.frameOutput.frameCount>=2)
            }
            func fullTV()->Bool{
                guard tvOutput.windowOpen,let w=state.tvPresentationWindow,w.isVisible,
                      let screen=w.screen,OMPTVOutput.displayID(screen)==displayID else{return false}
                let f=w.frame,g=screen.frame
                return abs(f.minX-g.minX)<2 && abs(f.minY-g.minY)<2 && abs(f.width-g.width)<2 && abs(f.height-g.height)<2
            }
            for kind in [MediaKind.music,.photos,.video,.streams]{
                let name=kind.rawValue
                guard focused() else{tvSkip(name,"focus_lost");break}
                let entries=kind == .streams ? state.enabledStreamSources.flatMap{$0.entries}.filter{state.isVisibleInLibrary($0)} : candidates(kind)
                guard let first=entries.first else{tvSkip(name,"no_fixture");continue}
                state.select(first,context:entries);revealExternalMedia()
                if kind != .photos && !state.player.isPlaying && state.player.state == .paused{state.toggle()}
                guard await wait({ready(first)},limit:kind == .streams ? 15:8) else{tvSkip(name,"media_not_ready");continue}
                let baselineClock=Double(state.player.time.intValue)
                await tvMeasure(name+"_local_baseline",seconds:3,action:{},check:{
                    ready(first) && (kind == .photos || Double(state.player.time.intValue)>baselineClock+250)
                })
                refreshExternalDisplays()
                guard hasTVShortcut,connectedTVScreens.count==1,!mirroredExternalDisplay,
                      connectedTVScreens.first.flatMap({OMPTVOutput.displayID($0)})==displayID else{
                    tvSkip(name,"single_display_shortcut_unavailable");continue
                }
                await tvMeasure(name+"_fullscreen_enter",seconds:2,action:{activateTVShortcut()},check:{
                    fullTV() && state.current?.id==first.id && ((kind != .video && kind != .streams) || state.videoHostOnTV)
                })
                if fullTV(){
                    let tvClock=Double(state.player.time.intValue)
                    await tvMeasure(name+"_steady",seconds:5,action:{},check:{
                        fullTV() && ready(first) && (kind == .photos || Double(state.player.time.intValue)>tvClock+250) &&
                        ((kind != .video && kind != .streams) || state.videoHostOnTV)
                    })
                    if kind != .streams,let second=entries.dropFirst().first{
                        // Match the new item AND prove its clock advances on TV.
                        // A playing flag or a retained video surface alone is not fresh playback evidence.
                        var firstSwitchClock:Double?
                        var lastSwitchClock:Double?
                        await tvMeasure(name+"_switch",seconds:3,action:{state.select(second,context:entries)},observe:{
                            guard kind != .photos,fullTV(),ready(second) else{return}
                            let clock=Double(state.player.time.intValue)
                            guard clock>=0 else{return}
                            if firstSwitchClock==nil || clock < (lastSwitchClock ?? clock){firstSwitchClock=clock}
                            lastSwitchClock=clock
                        },check:{
                            let advanced=(lastSwitchClock ?? 0)-(firstSwitchClock ?? 0)
                            return fullTV() && ready(second) && (kind == .photos || advanced>250) &&
                                ((kind != .video) || state.videoHostOnTV)
                        })
                        if kind != .photos,let i=tvRows.indices.last,tvRows[i]["action"] as? String=="tv_"+name+"_switch"{
                            tvRows[i]["switchClockDeltaMs"]=(lastSwitchClock ?? 0)-(firstSwitchClock ?? 0)
                        }
                    }else if kind != .streams{tvSkip(name+"_switch","no_second_fixture")}
                }else{tvSkip(name+"_steady","external_window_not_ready")}
                if tvOutput.windowOpen{
                    await tvMeasure(name+"_fullscreen_exit",seconds:2,action:{activateTVShortcut()},check:{
                        !tvOutput.windowOpen && !state.videoHostOnTV && state.tvPresentationWindow==nil && window.isVisible
                    })
                }else{tvSkip(name+"_fullscreen_exit","external_window_not_open")}
                if tvOutput.windowOpen{tvOutput.closeDisplay()}
            }
            if !focused(){tvStatus="INVALID";interrupted=true}
            else if !tvRows.isEmpty && tvRows.allSatisfy({($0["status"] as? String)=="PASS"}){tvStatus="PASS"}
        }else if external.count>1{tvStatus="SKIP_MULTIPLE_DISPLAYS"}
        for tab in ["home","music","video","photos","streams","playlists","favorites","recent"]{
            await measure("tab_"+tab,action:{changeSection(tab)},check:{section==tab})
        }
        await measure("sidebar_toggle",action:{sidebar = !oldSidebar},check:{sidebar != oldSidebar})
        await measure("sidebar_restore",action:{sidebar=oldSidebar},check:{sidebar==oldSidebar})
        changeSection("home")
        await measure("list_mode",action:{gridView=false},check:{!gridView})
        if let scroll=listScroll(){
            let before=scroll.contentView.bounds.origin.y
            let maxY=max(0,(scroll.documentView?.frame.height ?? 0)-scroll.contentView.bounds.height)
            let delta:Int32=before>maxY/2 ? 180:-180
            await measure("library_scroll",kind:"native_scroll_event",action:{wheel(scroll,delta/6)},tick:{i in if i<=5{wheel(scroll,delta/6)}},check:{abs(scroll.contentView.bounds.origin.y-before)>1})
            let after=scroll.contentView.bounds.origin.y
            await measure("library_scroll_reverse",kind:"native_scroll_event",action:{wheel(scroll,-delta/6)},tick:{i in if i<=5{wheel(scroll,-delta/6)}},check:{abs(scroll.contentView.bounds.origin.y-after)>1})
        }else{skip("library_scroll","no_scrollable_list");skip("library_scroll_reverse","no_scrollable_list")}
        await measure("grid_mode",action:{gridView=true},check:{gridView})
        for tab in ["music","video","photos"]{
            await fullLibraryTraversal(tab,grid:false)
            await fullLibraryTraversal(tab,grid:true)
        }
        changeSection("home");gridView=true
        if let item=visible.first{
            let search=String(item.name.prefix(12))
            await measure("search",action:{query=search},check:{query==search && !visible.isEmpty})
            await measure("search_clear",action:{query=""},check:{query.isEmpty})
        }else{skip("search","no_media")}
        await measure("settings_open",seconds:0.8,action:{showMetadata=true},check:{showMetadata && window.ompModalChild != nil})
        for page in ["appearance","playback","shortcuts","slideshow","metadata","subtitles","general"]{
            await measure("settings_"+page,action:{settingsPage=page},check:{settingsPage==page && showMetadata})
        }
        await measure("settings_close",seconds:0.8,action:{showMetadata=false},check:{!showMetadata && window.ompModalChild==nil})
        for kind in [MediaKind.music,.photos,.video]{
            guard focused() else{interrupted=true;break}
            let items=candidates(kind)
            let name=kind.rawValue
            guard let first=items.first else{skip(name+"_open","no_local_media");continue}
            await measure(name+"_open",seconds:1.2,action:{state.select(first,context:items);revealExternalMedia()},check:{state.current?.id==first.id && !browsing})
            let ready=await wait({
                if kind == .photos{return state.photo != nil}
                if kind == .video{return state.player.videoSize.width>0 && (state.player.hasVideoOut || state.frameOutput.frameCount>=2)}
                return state.duration>0
            })
            guard ready else{skip(name+"_interactions","media_not_ready");continue}
            if kind != .photos{
                if !state.player.isPlaying{await measure(name+"_play",seconds:1,action:{state.toggle()},check:{state.player.isPlaying})}
                else{await measure(name+"_pause_initial",seconds:1,action:{state.toggle()},check:{!state.player.isPlaying})
                    await measure(name+"_play",seconds:1,action:{state.toggle()},check:{state.player.isPlaying})}
                await measure(name+"_pause",seconds:1,action:{if state.player.isPlaying{state.toggle()}},check:{!state.player.isPlaying})
                if state.canSeek && state.duration>5{
                    let target=state.duration*0.4
                    await measure(name+"_seek",seconds:1.2,action:{state.seek(target)},check:{abs(state.elapsed-target)<3})
                    if kind == .video{
                        // Verify beyond the original 2s optimistic seek window,
                        // then verify the decoder clock rather than only UI state.
                        await measure("video_seek_hold",seconds:2.2,action:{},check:{!state.player.isPlaying && abs(state.elapsed-target)<3})
                        await measure("video_seek_resume_native",seconds:3.0,action:{if !state.player.isPlaying{state.toggle()}},check:{
                            let actual=Double(state.player.time.intValue)/1000
                            return state.player.isPlaying && actual>=target-3 && actual<=target+5
                        })
                        if state.player.isPlaying{state.toggle()}
                    }
                }else{
                    skip(name+"_seek","not_seekable")
                    if kind == .video{skip("video_seek_hold","not_seekable");skip("video_seek_resume_native","not_seekable")}
                }
                let volume=state.volume>0.5 ? 0.35:0.65
                await measure(name+"_volume",action:{state.volume=volume},check:{abs(state.volume-volume)<0.01})
                await measure(name+"_mute",action:{state.volume=0},check:{state.volume==0})
                state.volume=oldVolume
                let keyVolume=state.volume
                let keyCode:UInt16=keyVolume>0.5 ? 125:126
                var consumed=false
                if let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:keyCode){
                    await measure(name+"_volume_keyboard",kind:"native_key_event_router",action:{consumed=routeKey(event)},check:{consumed && abs(state.volume-keyVolume)>0.01})
                }else{skip(name+"_volume_keyboard","event_creation_failed")}
                state.volume=oldVolume
            }
            if kind == .music{
                let lyrics=showLyrics,spectrum=spectrumEnabled
                await measure("music_lyrics_toggle",action:{showLyrics = !lyrics},check:{showLyrics != lyrics});showLyrics=lyrics
                await measure("music_spectrum_toggle",action:{spectrumEnabled = !spectrum},check:{spectrumEnabled != spectrum});spectrumEnabled=spectrum
            }
            let size=CGSize(width:max(320,(window.contentView?.bounds.width ?? 900)-(sidebar ? 218:0)),height:max(240,(window.contentView?.bounds.height ?? 600)-140))
            if kind != .music{
                let photo=kind == .photos
                var handled=false
                await measure(name+"_pinch_zoom",kind:"normalized_gesture",action:{
                    handled=handleViewportGesture(OMPGestureInput(type:.magnify,phase:.began,magnification:0.08),size:size,anchor:CGPoint(x:20,y:12),photo:photo)
                },tick:{i in
                    if i<=8{_ = handleViewportGesture(OMPGestureInput(type:.magnify,phase:.changed,magnification:0.08),size:size,anchor:CGPoint(x:20,y:12),photo:photo)}
                    else if i==9{_ = handleViewportGesture(OMPGestureInput(type:.magnify,phase:.ended),size:size,anchor:.zero,photo:photo)}
                },check:{handled && mediaViewport.zoom>1.1})
                let before=mediaViewport
                await measure(name+"_pan",kind:"normalized_gesture",action:{
                    handled=handleViewportGesture(OMPGestureInput(type:.scrollWheel,phase:.began,dy:40),size:size,anchor:.zero,photo:photo)
                    _=handleViewportGesture(OMPGestureInput(type:.scrollWheel,phase:.ended),size:size,anchor:.zero,photo:photo)
                },check:{handled && mediaViewport != before})
                resetMediaViewport()
                await measure(name+"_rotate",kind:"normalized_gesture",action:{
                    handled=handleViewportGesture(OMPGestureInput(type:.rotate,phase:.began,rotation:-10),size:size,anchor:.zero,photo:photo)
                },tick:{i in
                    if i<=8{_ = handleViewportGesture(OMPGestureInput(type:.rotate,phase:.changed,rotation:-10),size:size,anchor:.zero,photo:photo)}
                    else if i==9{_ = handleViewportGesture(OMPGestureInput(type:.rotate,phase:.ended),size:size,anchor:.zero,photo:photo)}
                },check:{handled && abs(mediaViewport.degrees)>45})
                resetMediaViewport()
            }
            if items.count>1 && horizontalMediaSwipe && trackpadGestures{
                for direction in [1,-1]{
                    let label=name+(direction>0 ? "_swipe_next":"_swipe_previous")
                    // Both photo swipes are independent completed milestones.
                    // Resolve the pair before querying neighbors: skipping the
                    // forward setup leaves the current item at the first index.
                    if kind == .photos,cached["photos_swipe_next"] != nil,cached["photos_swipe_previous"] != nil{
                        _=cachedRow(label);continue
                    }
                    guard let target=state.swipeNeighbor(direction) else{skip(label,"no_neighbor");continue}
                    let origin=state.current?.id
                    await measure(label,kind:"normalized_gesture",seconds:1.4,action:{
                        _=handleHorizontalMediaSwipe(OMPGestureInput(type:.scrollWheel,phase:.began,dx:CGFloat(direction)*size.width*0.07),width:size.width)
                    },tick:{i in
                        if i<=11{_ = handleHorizontalMediaSwipe(OMPGestureInput(type:.scrollWheel,phase:.changed,dx:CGFloat(direction)*size.width*0.07),width:size.width)}
                        else if i==12{_ = handleHorizontalMediaSwipe(OMPGestureInput(type:.scrollWheel,phase:.ended),width:size.width)}
                    },check:{state.current?.id==target.id && state.current?.id != origin})
                    if kind == .video,!rows.isEmpty,rows.last?["status"] as? String != "PASS_CACHED"{
                        rows[rows.count-1]["expectedIndex"]=items.firstIndex(where:{$0.id==target.id}) ?? -1
                        rows[rows.count-1]["actualIndex"]=items.firstIndex(where:{$0.id==state.current?.id}) ?? -1
                        rows[rows.count-1]["originIndex"]=items.firstIndex(where:{$0.id==origin}) ?? -1
                    }
                }
                if let target=state.swipeNeighbor(1){
                    await measure(name+"_next_button",seconds:1.4,action:{state.next()},check:{state.current?.id==target.id})
                    if let previous=state.swipeNeighbor(-1){
                        let origin=state.current?.id
                        await measure(name+"_previous_button",seconds:1.4,action:{state.previous()},check:{state.current?.id==previous.id})
                        if kind == .video,!rows.isEmpty,rows.last?["status"] as? String != "PASS_CACHED"{
                            rows[rows.count-1]["expectedIndex"]=items.firstIndex(where:{$0.id==previous.id}) ?? -1
                            rows[rows.count-1]["actualIndex"]=items.firstIndex(where:{$0.id==state.current?.id}) ?? -1
                            rows[rows.count-1]["originIndex"]=items.firstIndex(where:{$0.id==origin}) ?? -1
                        }
                    }
                }
            }else{skip(name+"_swipes","no_neighbor_or_gesture_disabled")}
            if !anyFullscreen{
                await measure(name+"_fullscreen_enter",seconds:1.5,action:{toggleFullscreen()},check:{anyFullscreen})
                if anyFullscreen{await measure(name+"_fullscreen_exit",seconds:1.5,action:{_ = exitFullscreenWithEscape()},check:{!anyFullscreen})}
            }
            if anyFullscreen{_ = exitFullscreenWithEscape();_ = await wait({!anyFullscreen},limit:3)}
            if kind == .video{
                // The button fullscreen tests above retain normal playback.
                // The following geometry-only suite needs the same media ID
                // and decoded frame throughout; setup is outside scoring.
                // A single transient reopen failure must not discard all
                // eight independent gesture measurements. Retry only this
                // unscored fixture, never the measured actions or focus loss.
                var stable=false
                func pausedFixtureReady()->Bool{
                    state.current?.id==first.id && state.duration>0 &&
                    state.player.state == .paused && !state.player.isPlaying &&
                    (state.player.hasVideoOut || state.frameOutput.frameCount>=2)
                }
                for attempt in 1...2{
                    guard focused() else{break}
                    let automaticPause=attempt==1
                    state.prepareBenchmarkPausedVideo(first,pauseOnOpen:automaticPause)
                    revealExternalMedia()
                    var explicitPauseRequested=false
                    if automaticPause{
                        stable=await wait({pausedFixtureReady()},limit:8)
                    }else{
                        // The first attempt can leave the native engine playing
                        // despite pauseOnOpen. Use the ordinary playback/pause
                        // path on retry, only once the same video has output.
                        let ready=await wait({state.current?.id==first.id && state.duration>0 &&
                            (state.player.hasVideoOut || state.frameOutput.frameCount>=2) &&
                            (state.player.isPlaying || state.player.state == .paused)},limit:4)
                        if ready && focused(){
                            if state.player.isPlaying && state.player.state != .paused{
                                explicitPauseRequested=true;state.toggle()
                            }
                            stable=await wait({pausedFixtureReady()},limit:4)
                        }else{stable=false}
                    }
                    stable=stable && focused()
                    videoPausedGeometrySetup.append(["attempt":attempt,"ready":stable,
                        "pausePolicy":automaticPause ? "pause_on_open":"explicit_pause_after_output",
                        "explicitPauseRequested":explicitPauseRequested,
                        "mediaMatched":state.current?.id==first.id,"duration":state.duration,
                        "engineState":String(describing:state.player.state),"playing":state.player.isPlaying,
                        "hasVideoOut":state.player.hasVideoOut,"frameCount":state.frameOutput.frameCount])
                    if stable{break}
                }
                if !stable{
                    fixtureFailures.append("video_paused_geometry_not_ready")
                    for label in gestureLabels(name){skip(label,"video_paused_geometry_not_ready")}
                    if !focused(){interrupted=true}
                    continue
                }
            }
            await fullscreenGestureSuite(kind,name:name)
        }
        // IPTV is deliberately a separate UI test, not a CPU/media audit.
        // Use the same already-enabled, consented source for a bounded retry.
        // Setup time stays outside scored gestures; never export source URLs.
        if focused(),let stream=state.enabledStreamSources.flatMap({$0.entries}).first(where:{state.isVisibleInLibrary($0)}){
            var ready=false
            for attempt in 1...2{
                guard focused() else{interrupted=true;break}
                state.select(stream,context:[stream]);revealExternalMedia()
                let started=ProcessInfo.processInfo.systemUptime
                ready=await wait({state.current?.id==stream.id && !browsing && (state.player.hasVideoOut || state.frameOutput.frameCount>=2)},limit:15)
                let stillFocused=focused()
                ready=ready && stillFocused
                iptvSetup.append(["attempt":attempt,"ready":ready,"focusValid":stillFocused,
                                  "mediaMatched":state.current?.id==stream.id,"browsing":browsing,
                                  "playing":state.player.isPlaying,"hasVideoOut":state.player.hasVideoOut,
                                  "frameCount":state.frameOutput.frameCount,"engineState":String(describing:state.player.state),
                                  "waitMs":(ProcessInfo.processInfo.systemUptime-started)*1000])
                if !stillFocused{interrupted=true;break}
                if ready{break}
                if attempt==1{
                    state.stop()
                    let resetReady=await wait({state.current==nil && !state.player.isPlaying && !state.player.hasVideoOut},limit:3)
                    iptvSetup[iptvSetup.count-1]["resetReady"]=resetReady
                    if !focused(){interrupted=true;break}
                    if !resetReady{break}
                }
            }
            if ready{
                await fullscreenGestureSuite(.streams,name:"iptv")
            }else{for label in gestureLabels("iptv"){skip(label,interrupted ? "focus_or_input_interrupted":"stream_not_ready")}}
            state.stop()
        }else{
            if !focused(){interrupted=true}
            for label in gestureLabels("iptv"){skip(label,"no_enabled_stream_or_focus_lost")}
        }
        let valid = !interrupted && !externalInput && cachedSetupFailures.isEmpty && fixtureFailures.isEmpty && !rows.isEmpty
        if valid && sourceSHA.count==40 && sourceSHA.allSatisfy({$0.isHexDigit}){
            for row in rows{
                guard let name=row["action"] as? String,let status=row["status"] as? String else{continue}
                if status=="PASS"{ledger[name]=sourceSHA}
                else if status=="PENDING" || status=="FAIL_STATE"{ledger.removeValue(forKey:name)}
            }
            do{
                try FileManager.default.createDirectory(at:ledgerURL.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:nil)
                try JSONEncoder().encode(ledger).write(to:ledgerURL,options:.atomic)
            }catch{NSLog("OMP UI PASS ledger write failed: %@",error.localizedDescription)}
        }
        let passed=rows.filter{($0["status"] as? String)=="PASS"}.count
        let carried=rows.filter{($0["status"] as? String)=="PASS_CACHED"}.count
        let skipped=rows.filter{($0["status"] as? String)=="SKIP"}.count
        let failed=rows.count-passed-carried-skipped
        let reason=externalInput ? "user_input_detected" : (interrupted ? "focus_lost_or_cancelled" :
            (!cachedSetupFailures.isEmpty ? "cached_setup_state_failed" : (!fixtureFailures.isEmpty ? "fixture_not_ready" : "")))
        return ["fullValid":valid,"fullReason":reason,"fullFocusFailure":firstFocusFailure,
                "fullCachedSetupFailures":cachedSetupFailures,"fullFixtureFailures":fixtureFailures,
                "videoFullscreenGesturePolicy":"paused-local-video-v1",
                "fullVideoPausedGeometrySetup":videoPausedGeometrySetup,
                "fullIPTVSetup":iptvSetup,
                "tvBenchmarkStatus":tvStatus,"tvBenchmarkGeometry":tvGeometry,"tvBenchmarkSteps":tvRows,
                "tvBenchmarkInput":"shared_single_display_shortcut_action_not_physical_click",
                "tvBenchmarkOrder":"before_local_full_ui_v1","tvSwitchPlaybackPolicy":"fresh_clock_progress_v1",
                "tvBenchmarkMetric":"main_actor_wake_interval_and_process_cpu_peak_rss_not_display_fps",
                "fullPass":valid && failed==0 && skipped==0 && carried==0 && passed==118 && rows.count==118,
                "fullPassed":passed,"fullCachedPassed":carried,"fullCumulativePassed":passed+carried,"fullLedgerCount":ledger.count,"fullSkipped":skipped,"fullPendingOrFailed":failed,"fullCount":rows.count,
                "fullSteps":rows,"photoWidthFitChecks":photoWidthFitChecks,"videoWidthFitChecks":videoWidthFitChecks,"fullMetric":"main_actor_wake_interval_not_rendered_fps",
                "fullInputCoverage":"production_actions_native_scroll_normalized_gestures_not_physical_trackpad_or_touchscreen"]
    }
}
