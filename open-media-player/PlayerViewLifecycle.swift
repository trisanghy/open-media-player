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
    func handleWindowLifecycleNotification(_ note:Notification){
        switch note.name{
        case NSApplication.didHideNotification:
            refreshLocalVisualVisibility()
        case NSApplication.didUnhideNotification:
            refreshLocalVisualVisibility()
        case NSWindow.didChangeOcclusionStateNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{refreshLocalVisualVisibility(window)}
        case NSWindow.didMiniaturizeNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{refreshLocalVisualVisibility(window)}
        case NSWindow.didDeminiaturizeNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{refreshLocalVisualVisibility(window)}
        case OMPMainWindowReopen.recover:
            guard let window=note.object as? NSWindow,window === playerHostWindow else{return}
            if musicFullscreen{leaveMusicFullscreen()}
            if videoFullscreen{leaveVideoFullscreen()}
            if photoFullscreen{leavePhotoFullscreen()}
            if window.isMiniaturized{window.deminiaturize(nil)}
            window.makeKeyAndOrderFront(nil)
            state.debugEvent("Recovered player window from Dock reopen")
        case NSWindow.willEnterFullScreenNotification,NSWindow.willExitFullScreenNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                windowVisibilityGate.transitioning=true
                windowVisibilityGate.pending?.cancel();windowVisibilityGate.pending=nil
            }
        case NSWindow.didEnterFullScreenNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                windowVisibilityGate.transitioning=false
                nativeWindowFullscreen=true
                refreshLocalVisualVisibility(window)
            }
            refreshNotchInset()
        case NSWindow.didChangeScreenNotification:
            // Sheet/PiP/TV window changes do not change the main player's
            // screen. Display topology notifications remain global below.
            if let window=note.object as? NSWindow,window === playerHostWindow{
                refreshNotchInset();refreshExternalDisplays()
            }
        case NSWindow.didResizeNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{refreshNotchGeometry()}
        case NSWindow.didMoveNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                if !contentFullscreen,window.isMovable,!window.styleMask.contains(.fullScreen),!windowVisibilityGate.transitioning{OMPPopupWindowPosition.saveMainWhenSettled(window)}
                refreshNotchGeometry()
            }
        case NSApplication.didChangeScreenParametersNotification:
            refreshNotchInset();refreshExternalDisplays()
        case NSApplication.didBecomeActiveNotification:
            refreshLoginItem();refreshExternalDisplays()
            DispatchQueue.main.async{
                if pipActive,let main=playerHostWindow,main.isVisible,!main.isMiniaturized,
                   main.isKeyWindow || NSApp.keyWindow === main{pipController.close()}
            }
        case NSApplication.didResignActiveNotification:
            arrowPlayback.cancel()
            if musicFullscreen{NSCursor.setHiddenUntilMouseMoves(false);musicControlsHover=false;musicArtworkHover=false;musicLyricsHover=false}
            maybeAutoPiP()
        case NSWindow.didResignKeyNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                arrowPlayback.cancel()
                if musicFullscreen{NSCursor.setHiddenUntilMouseMoves(false)}
                musicControlsHover=false;musicArtworkHover=false;musicLyricsHover=false
                maybeAutoPiP()
            }
        case NSWindow.willCloseNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                OMPMainWindowReopen.shared.detach(window)
                windowVisibilityGate.pending?.cancel();windowVisibilityGate.pending=nil
                windowVisibilityGate.transitioning=false
                // A newly recreated main window must see the last navigation
                // values, even if the previous window closed immediately.
                OMPNavigationPersistence.flush()
                if !contentFullscreen,window.isMovable,!window.styleMask.contains(.fullScreen){OMPPopupWindowPosition.save(window,id:"main")}
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){localVisualsVisible=false}
                state.setLocalPresentationVisible(false)
                state.saveProgress()
                tvOutput.closeDisplay();tvOutput.stopLAN()
                pipController.close()
                if videoFullscreenFallback{leaveVideoFullscreen()}
                if musicFullscreen{leaveMusicFullscreen()}
                if photoFullscreen{leavePhotoFullscreen()}
            }
        case NSWindow.didBecomeKeyNotification:
            if let window=note.object as? NSWindow,window === playerHostWindow{
                pipSwipeHidden=false
                refreshLocalVisualVisibility(window)
                if pipActive{pipController.close()}
                if musicFullscreen{wakeMusicControls()}
                configureBlendedTitleBar(window)
                applyAlwaysOnTop(window)
            }
        default:break
        }
    }
    // Benchmark only: compare peripheral initialization outside the first
    // window's synchronous appearance. Both actions still run; notifications
    // and direct user requests continue to use their original handlers.
    func startupPeripheral(_ key:String,delayKey:String,action:@escaping()->Void){
        let run={
            state.recordStartupElapsed("startup_"+key+"_begin_elapsed_ms")
            let begin=ProcessInfo.processInfo.systemUptime
            action()
            state.recordStartupDuration("startup_"+key+"_ms",(ProcessInfo.processInfo.systemUptime-begin)*1000)
        }
        let delay=OMPStartupVariant.timing[delayKey] ?? 0
        if OMPLaunchFlags.ci || OMPLaunchFlags.layoutReport != nil{
            if delay>0{DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)/1000,execute:run)}else{run()}
        }else{
            Task { @MainActor in
                // Allow the queued Finder document to reserve playback first.
                do{try await Task.sleep(nanoseconds:UInt64(max(120,delay))*1_000_000)}catch{return}
                guard await state.waitForStartupVideoPriority(settleDelay:key == "lan_restore" ? 1.05:0.65) else{return}
                run()
            }
        }
    }
    // Keep the always-mounted window notification subscription separate from
    // the visual layout. Retain the same notification order and handlers.
    var playerWindowObservers: some View {
        let startup=state.startupBuildBegin("startup_graph_window_observers_build_ms")
        defer{state.startupBuildEnd("startup_graph_window_observers_build_ms",startup)}
        return Color.clear.frame(width:0,height:0)
            .accessibilityHidden(true).allowsHitTesting(false)
            .onAppear{
                startupPeripheral("display_discovery",delayKey:"displayDelayMs"){refreshExternalDisplays()}
                if tvOutput.startupLANRestoreNeeded{
                    state.recordStartupElapsed("startup_lan_restore_needed_elapsed_ms")
                }
                startupPeripheral("lan_restore",delayKey:"lanDelayMs"){tvOutput.restoreLAN(state:state)}
            }
            .onReceive(Self.windowLifecycleNotifications,perform:handleWindowLifecycleNotification)
            .onChange(of:alwaysOnTop){_ in applyAlwaysOnTop()}
            .onChange(of:theme){_ in if let window=playerHostWindow{configureBlendedTitleBar(window)}}
            .onChange(of:activeArtworkTint){_ in if let window=playerHostWindow{configureBlendedTitleBar(window)}}
    }
    var playerWindowLifecycle: AnyView {
        let startup=state.startupBuildBegin("startup_graph_window_lifecycle_build_ms")
        defer{state.startupBuildEnd("startup_graph_window_lifecycle_build_ms",startup)}
        return AnyView(playerLayout
        .background(alignment:.topLeading){playerWindowObservers}
        .frame(minWidth:820,minHeight:540)
        .background{dark.ignoresSafeArea()}.preferredColorScheme(themeScheme)
        // Suppress SwiftUI's own toolbar material while preserving native title and window buttons.
        .toolbarBackground(.hidden,for:.windowToolbar)
        .background(PlayerKeyboardBridge(handler:routeKey,fullscreen:anyFullscreen,playbackVisible:!browsing && state.current != nil,photoActivity:{if state.current?.kind == .photos{state.notePhotoInteraction()}}).allowsHitTesting(false))
        .onExitCommand{
            if playerHostWindow?.ompBlockingModalChild == nil && NSApp.modalWindow == nil{
                _ = navigateEscape()
            }
        })
    }
    // Keep nonvisual content observers in a persistent, zero-size sibling.
    // The actual player canvas no longer flows through every content
    // onChange modifier. All inputs/actions are still read from PlayerView.
    var playerContentObservers: AnyView {
        let startup=state.startupBuildBegin("startup_graph_content_observers_build_ms")
        defer{state.startupBuildEnd("startup_graph_content_observers_build_ms",startup)}
        let searchEvents = AnyView(Color.clear.frame(width:0,height:0)
        .accessibilityHidden(true).allowsHitTesting(false)
        .onChange(of:query){value in
            if let restored=restoredReturnQuery{
                restoredReturnQuery=nil
                if restored==value{return}
            }
            clearMediaSelection()
            guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
            // Search the whole library without interrupting the media already playing.
            if section != "home" && section != "streams" || expandedPlayer || (section != "streams" && (mediaFilter != "all" || !folderFilter.isEmpty)){
                changeSection("home")
            }
        }
        .onChange(of:browsing){isBrowsing in
            arrowPlayback.cancel()
            if !isBrowsing,let window=playerHostWindow,window.firstResponder is NSTextView || window.firstResponder is NSTextField{
                window.makeFirstResponder(nil)
            }
            if isVideo{cancelMediaSwipe()}
            guard !isBrowsing,isVideo,!state.videoHostAway else{return}
            DispatchQueue.main.async{
                guard let host=state.videoHost,let container=state.mainVideoContainer,!state.videoHostAway else{return}
                // Browsing covers the same mounted host, not a window move.
                // Redraw on reveal; let reconnect detect real window/parent
                // changes and retain its existing VLC recovery path.
                // A reveal needs one forced redraw, not a redundant restore
                // when the native drawable is still attached at the right size.
                if host.superview !== container || host.frame != container.bounds{container.restoreHost()}
                host.syncVideoSurface(forceRedraw:true)
                state.reconnectVideoSurface(host)
            }
        }
        )
        let mediaEvents = AnyView(searchEvents
        .onChange(of:state.scanning){scanning in if !scanning{fileFacts.sizes.removeAll();fileFacts.dates.removeAll();fileFacts.invalidateViews()}}
        .onChange(of:state.onlineMetadata){enabled in if enabled{if let item=state.current,item.kind == .music,item.url.isFileURL{state.enrich(item)};state.scheduleLibraryMetadata()}}
        .onChange(of:showCastPicker){shown in
            if !shown{state.suspendUnusedCastDiscovery()}
        }
        .onChange(of:state.casting){active in
            if !active && !showCastPicker{state.suspendUnusedCastDiscovery()}
        }
        .onChange(of:horizontalMediaSwipe){enabled in if !enabled{completePendingMusicSwipe();cancelMediaSwipe()}}
        .onChange(of:trackpadGestures){enabled in if !enabled{completePendingMusicSwipe();cancelMediaSwipe()}}
         .onChange(of:state.current?.id){id in updatePhotoFilmstrip();arrowPlayback.mediaChanged(to:id,keyboardPhoto:id != nil && state.photoKeyboardPresentedID==id);if (swipeSession.active && !swipeSession.settling) || (swipeSession.pendingMusic != nil && state.current?.id != swipeSession.pendingOrigin){cancelMediaSwipe()};resetMediaViewport();if !isVideo && pipActive{pipController.close()};preserveFullscreenForCurrentMedia();if id != nil && !browsing{expandedPlayer=true}}
        )
        return AnyView(mediaEvents
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didExitFullScreenNotification)){notification in
            if videoFullscreen,let window=notification.object as? NSWindow,window === videoFullscreenWindow{
                videoFullscreen=false;resetVideoTransport();ownsVideoFullscreen=false;videoFullscreenFallback=false;videoFullscreenWindow=nil;videoFullscreenSnapshot=nil;videoFullscreenRequest=UUID();showVideoSizing=false
            }
            if photoFullscreen,let window=notification.object as? NSWindow,window === photoFullscreenWindow{if mediaViewport.zoom>1{resetMediaViewport()};photoFullscreen=false;photoControlsVisible=false;photoControlsHover=false;NSCursor.setHiddenUntilMouseMoves(false);ownsPhotoWindowFullscreen=false;ownsSlideshowFullscreen=false;photoFullscreenWindow=nil;photoWindowSnapshot=nil;photoFullscreenRequest=UUID()}
            if musicFullscreen,let window=notification.object as? NSWindow,window === musicFullscreenWindow{resetMusicFullscreenState()}
            if let window=notification.object as? NSWindow,window === playerHostWindow{
                windowVisibilityGate.transitioning=false
                nativeWindowFullscreen=false;configureBlendedTitleBar(window);applyAlwaysOnTop(window)
                refreshLocalVisualVisibility(window)
            }
        }
        .onChange(of:state.current == nil){empty in
            fileFacts.invalidateViews()
            if empty && section=="queue" && !restoringSession{
                expandedPlayer=false;mediaFilter="all";folderFilter="";clearMediaSelection()
            }else if !empty && !restoringSession{
                rememberLibraryReturn();expandedPlayer=true;section="queue";mediaFilter="all";folderFilter=""
            }
        }
        .onChange(of:state.externalOpenRevision){_ in revealExternalMedia();preserveFullscreenForCurrentMedia()}
        .onReceive(NotificationCenter.default.publisher(for:.ompDeviceSourcesChanged)){_ in state.pruneUnavailableRecentHistory()}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didUnmountVolumeNotification)){_ in state.pruneUnavailableRecentHistory()})
    }
    var playerContentLifecycle: AnyView {
        let startup=state.startupBuildBegin("startup_graph_content_lifecycle_build_ms")
        defer{state.startupBuildEnd("startup_graph_content_lifecycle_build_ms",startup)}
        return AnyView(playerWindowLifecycle
        .background(alignment:.topLeading){playerContentObservers}
        .onChange(of:state.slideshowRunning){running in
            if !running && ownsSlideshowFullscreen{leavePhotoFullscreen()}
        }
        .onChange(of:slideshowPairPortraits){enabled in state.setSlideshowPairing(enabled)}
        .task { await restoreStartupContent() }
        .task { await smokeVideoSurfaceRoundTrip() }
        .task { await visualThemeAudit() })
    }
    // CI-only real-window visual matrix. Local synthetic media only; never active
    // in a normal launch. A request is acknowledged after the actual window/sheet exists.
    @MainActor func visualThemeAudit() async {
        let env=ProcessInfo.processInfo.environment
        guard env["CI"]=="true",let path=env["OMP_VISUAL_AUDIT_DIR"] else{return}
        let dir=URL(fileURLWithPath:path,isDirectory:true)
        let request=dir.appendingPathComponent("request.json")
        let reply=dir.appendingPathComponent("reply.json")
        let allowedThemes=["Graphite Purple","Midnight Blue","Pure Black","Light Minimal","Forest Green"]
        let pages=["general","appearance","playback","shortcuts","gestures","slideshow","metadata","subtitles","updates","debug"]
        var previous=""
        state.onlineMetadata=false
        for _ in 0..<50{
            if !state.library.isEmpty{break}
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        while !Task.isCancelled{
            guard let bytes=try? Data(contentsOf:request),
                  let command=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:String],
                  let id=command["id"],id != previous,
                  let chosen=command["theme"],allowedThemes.contains(chosen),
                  let screen=command["screen"] else{
                try? await Task.sleep(nanoseconds:120_000_000);continue
            }
            previous=id
            if screen=="finish"{return}
            // Close previous presentation before opening another; no actions that
            // launch external services or alter real files are invoked.
            showMetadata=false;showFolders=false;showStreamSources=false
            showSubtitles=false;showSlideshow=false;showURL=false
            showLyricTypography=false;showEditMetadata=false;showAirPlayGuide=false
            try? await Task.sleep(nanoseconds:350_000_000)
            theme=chosen
            var sheet=false
            let needsMusic=screen=="music-player" || screen=="song-editor" ||
                screen=="lyric-type" || screen.hasPrefix("settings-")
            let kind:MediaKind?=needsMusic ? .music:(screen=="photo-player" ? .photos:(screen=="video-player" || screen=="subtitle-sheet" ? .video:nil))
            if let kind{
                if state.current?.kind != kind{
                    if let item=state.library.first(where:{$0.kind==kind}){
                        state.select(item,context:state.library.filter{$0.kind==kind})
                    }
                }
                changeSection("queue")
                try? await Task.sleep(nanoseconds:500_000_000)
            }
            if screen.hasPrefix("settings-"){
                let page=String(screen.dropFirst("settings-".count))
                if pages.contains(page){settingsPage=page;showMetadata=true;sheet=true}
            }else{
                switch screen{
                case "source-sheet":showFolders=true;playerHostWindow?.ompRaiseUtility("folders");sheet=true
                case "url-sheet":showURL=true;playerHostWindow?.ompRaiseUtility("network-stream");sheet=true
                case "slideshow-sheet":showSlideshow=true;playerHostWindow?.ompRaiseUtility("slideshow");sheet=true
                case "subtitle-sheet":showSubtitles=true;playerHostWindow?.ompRaiseUtility("subtitles");sheet=true
                case "lyric-type":showLyricTypography=true;playerHostWindow?.ompRaiseUtility("lyric-typography");sheet=true
                case "airplay-guide":guideAudio=true;guideOpenSettings=false;showAirPlayGuide=true;playerHostWindow?.ompRaiseUtility("airplay");sheet=true
                case "song-editor":openSongEditor()
                case "list-home":gridView=false;changeSection("home")
                case "music-player","photo-player","video-player":break
                default:
                    if sections.contains(screen){gridView=true;changeSection(screen)}
                }
            }
            var target:NSWindow?
            for _ in 0..<50{
                if let main=playerHostWindow ?? NSApp.mainWindow,main.isVisible{
                    if sheet{
                        if let attached=main.ompModalChild,attached.isVisible{target=attached;break}
                    }else if main.ompModalChild==nil{target=main;break}
                }
                try? await Task.sleep(nanoseconds:100_000_000)
            }
            try? await Task.sleep(nanoseconds:500_000_000)
            let result:[String:Any]=["id":id,"theme":chosen,"screen":screen,
                "window":target?.windowNumber ?? 0,"sheet":sheet,
                "currentKind":state.current?.kind.rawValue ?? "",
                "appearance":target?.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])?.rawValue ?? "unknown"]
            if let data=try? JSONSerialization.data(withJSONObject:result){
                try? data.write(to:reply,options:.atomic)
            }
        }
    }
    @MainActor func smokeVideoSurfaceRoundTrip() async {
        guard OMPLaunchFlags.ci,
              let report=OMPLaunchFlags.smokeReport else{return}
        let trigger=report+".surface-request",result=report+".surface-result"
        for _ in 0..<160{
            if Task.isCancelled{return}
            if FileManager.default.fileExists(atPath:trigger){break}
            try? await Task.sleep(nanoseconds:250_000_000)
        }
        guard FileManager.default.fileExists(atPath:trigger),isVideo,state.playing,!browsing else{return}
        let before=state.frameOutput.frameCount
        // Exercise the actual visual swipe reset without seeking or stopping VLC.
        if let item=state.current{
            videoDragSnapshot=captureOutgoingMedia(item);swipePreviewDirection=1;swipeFraction = -0.6
            try? await Task.sleep(nanoseconds:250_000_000)
            cancelMediaSwipe()
        }
        changeSection("home")
        try? await Task.sleep(nanoseconds:450_000_000)
        changeSection("queue")
        try? await Task.sleep(nanoseconds:450_000_000)
        enterPiP()
        let entered=pipActive && state.videoHostInPiP
        try? await Task.sleep(nanoseconds:450_000_000)
        let pipResizeGeometry=entered && pipController.smokeResizeGeometry()
        pipController.close(returnToMain:true)
        try? await Task.sleep(nanoseconds:650_000_000)
        let returned = !pipActive && !state.videoHostAway && state.videoHost?.superview === state.mainVideoContainer && state.playing && state.frameOutput.frameCount>before
        // Repeat the exact PiP X / return-to-main path and also simulate
        // selecting the existing main window while PiP is open.
        let originalMain=playerHostWindow
        let baselineWindows=NSApp.windows.filter{!($0 is NSPanel) && $0.title==originalMain?.title && $0.isVisible}.count
        var repeatedPiPReturns=returned && baselineWindows==1
        for cycle in 0..<4{
            guard !Task.isCancelled else{return}
            let frameBefore=state.frameOutput.frameCount
            enterPiP()
            let opened=pipActive && pipController.active && state.videoHostInPiP
            try? await Task.sleep(nanoseconds:350_000_000)
            if cycle==3,let main=originalMain{
                main.makeKeyAndOrderFront(nil)
                NotificationCenter.default.post(name:NSWindow.didBecomeKeyNotification,object:main)
            }else{
                pipController.close(returnToMain:true)
                pipController.close(returnToMain:true)
            }
            try? await Task.sleep(nanoseconds:650_000_000)
            let windows=NSApp.windows.filter{!($0 is NSPanel) && $0.title==originalMain?.title && $0.isVisible}.count
            let valid=opened && !pipActive && !pipController.active && !state.videoHostAway &&
                playerHostWindow === originalMain && state.videoHost?.window === originalMain &&
                state.videoHost?.superview === state.mainVideoContainer && state.playing &&
                state.frameOutput.frameCount>frameBefore && windows==baselineWindows
            repeatedPiPReturns = repeatedPiPReturns && valid
            if !valid{break}
        }
        var switchesOK=true
        if let path=OMPLaunchFlags.smokeFile{
            let original=URL(fileURLWithPath:path)
            let alternate=original.deletingLastPathComponent().appendingPathComponent("fixture-next.mkv")
            for url in [alternate,original,alternate,original]{
                if Task.isCancelled{return}
                state.load(MediaEntry(url:url))
                var ready=false
                for _ in 0..<20{
                    try? await Task.sleep(nanoseconds:100_000_000)
                    if state.playing && state.useFrameOutput && state.frameOutput.frameCount>=3{
                        ready=state.debugRecoveryCount==0;break
                    }
                }
                switchesOK = switchesOK && ready
                if !ready{break}
            }
        }else{switchesOK=false}
        let data=["enteredPiP":entered,"returnedToMain":returned,"repeatedVideoSwitches":switchesOK,"repeatedPiPReturns":repeatedPiPReturns,"pipResizeGeometry":pipResizeGeometry]
        if let bytes=try? JSONSerialization.data(withJSONObject:data){try? bytes.write(to:URL(fileURLWithPath:result),options:.atomic)}
    }
    // Keep the native presentation chain on a stable zero-size sibling,
    // instead of wrapping the entire layout/content graph in sheet and alert
    // modifiers. Use the same attachment pattern as OMPSettingsSheetAnchor.
    var playerPrimaryPresentationAnchor: AnyView {
        let startup=state.startupBuildBegin("startup_graph_primary_modal_anchor_build_ms")
        defer{state.startupBuildEnd("startup_graph_primary_modal_anchor_build_ms",startup)}
        let language=uiLanguage
        let strings=I18n.viewTranslations(language)
        return AnyView(Color.clear.frame(width:0,height:0).accessibilityHidden(true)
        .ompMovablePanel(isPresented:$showAirPlayGuide,id:"airplay",title:I18n.text("Cast / AirPlay"),width:520,height:470,onDismiss:airPlayGuideDismissed){airPlayGuidePanel.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showAirPlayGuide)}
        .alert(language=="vi" ? "Không mở được Cài đặt hệ thống":"Could not open System Settings",isPresented:$airPlayOpenFailed){Button(strings.text("OK"),role:.cancel){}} message:{Text(language=="vi" ? "Mở Cài đặt hệ thống từ menu Apple rồi chọn Âm thanh hoặc Màn hình.":"Open System Settings from the Apple menu, then choose Sound or Displays.")}
        .ompMovablePanel(isPresented:$defaultPrompt,id:"default-player",title:I18n.text("Default media player"),width:460,height:340) { defaultGroupSheet.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($defaultPrompt) }
        .alert(strings.text("Default media player"),isPresented:$showDefaultResult) {
            Button(strings.text("OK"),role:.cancel) {}
        } message: { Text(I18n.message(defaultResult)) }
        .ompMovablePanel(isPresented:$showLyricTypography,id:"lyric-typography",title:I18n.text("Lyrics typography"),width:340,height:420){lyricTypographyPanel.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showLyricTypography)}
        .ompMovablePanel(isPresented:$showSlideshow,id:"slideshow",title:I18n.text("Slideshow"),width:520,height:570,onDismiss:slideshowSheetDismissed){slideshowSheet.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showSlideshow)}
        .ompMovablePanel(isPresented:$showListEditor,id:"playlist-editor",title:I18n.text("Edit media information"),width:440,height:300,onDismiss:{newCollectionItem=nil}){listEditorSheet.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showListEditor)}
        .alert(strings.text("Delete saved playlist"),isPresented:$confirmListDelete){
            Button(strings.text("Cancel"),role:.cancel){}
            Button(strings.text("Delete saved playlist"),role:.destructive){if let id=savedListID{state.deleteSavedPlaylist(id);savedListID=nil}}
        }message:{Text(strings.text("Original files will not be deleted."))}
        .ompMovablePanel(isPresented:$showEditMedia,id:"media-editor",title:I18n.text("Edit media information"),width:440,height:230){
            VStack(alignment:.leading,spacing:12){
                Text(strings.text("Edit media information")).font(.headline)
                TextField(strings.text("Name"),text:$mediaDisplayTitle).textFieldStyle(OMPSoftTextFieldStyle())
                if let item=editingMedia{Text(item.url.isFileURL ? item.url.path:item.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)}
                Text(strings.text("Display name only; original file is unchanged.")).font(.caption).foregroundStyle(.secondary)
                HStack{
                    Button(strings.text("Cancel")){showEditMedia=false}
                    if let item=editingMedia,item.kind == .photos,item.url.isFileURL{
                        Button(strings.text("Advanced…")){showAdvancedPhotoMetadata=true;playerHostWindow?.ompRaiseUtility("photo-metadata")}
                    }
                    Spacer()
                    Button(strings.text("Save")){
                        if let item=editingMedia{state.editMediaInformation(item,title:mediaDisplayTitle)}
                        showEditMedia=false
                    }.buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(mediaDisplayTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.padding(22).frame(width:440)
            .ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showEditMedia)
            .ompMovablePanel(isPresented:$showAdvancedPhotoMetadata,id:"photo-metadata",title:I18n.text("Advanced photo metadata"),width:720,height:680){
                if let item=editingMedia,item.kind == .photos{OMPAdvancedPhotoMetadata(isPresented:$showAdvancedPhotoMetadata,item:item,onSaved:{state.refreshEditedPhoto(item)}).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)}
            }
        })
    }
}
