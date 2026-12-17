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
    var photoControlOverlay:some View{
        ZStack(alignment:.bottom){
            Color.clear.allowsHitTesting(false)
            if photoControlsVisible{photoFullscreenToolbar}
        }.animation(reduceMotion ? nil:.easeOut(duration:0.18),value:photoControlsVisible)
        .task(id:photoFullscreen){
            guard photoFullscreen else{return}
            photoControlsIdle.mouse=NSEvent.mouseLocation
            photoControlsIdle.last = -.infinity
            photoControlsVisible=false;photoControlsHover=false
            if photoFullscreenWindow?.isKeyWindow == true{NSCursor.setHiddenUntilMouseMoves(true)}
            while !Task.isCancelled{
                let point=NSEvent.mouseLocation
                if point != photoControlsIdle.mouse{photoControlsIdle.mouse=point;wakePhotoControls()}
                if photoControlsHover || showSlideshow || showPhotoMusicPicker || showCastPicker || showSleepTimer{wakePhotoControls()}
                else if photoControlsVisible && !LibraryTools.photoControlsVisible(now:ProcessInfo.processInfo.systemUptime,lastActivity:photoControlsIdle.last,hovering:false,dialogOpen:false){
                    photoControlsVisible=false;photoControlsHover=false
                    if photoFullscreenWindow?.isKeyWindow == true{NSCursor.setHiddenUntilMouseMoves(true)}
                }
                try? await Task.sleep(nanoseconds:100_000_000)
            }
        }
    }
    var musicControlsVisible:Bool{musicTransportPhase == .visible}
    var contentFullscreen:Bool{videoFullscreen || photoFullscreen || musicFullscreen}
    var anyFullscreen:Bool{contentFullscreen || nativeWindowFullscreen}
    // One entry point for the transport button and the F key. Library pages
    // retain their layout; the dedicated player modes retain their overlays.
    // Transfer the original window snapshot rather than restoring and re-entering
    // fullscreen. This keeps the same physical screen and original exit frame.
    func preserveFullscreenForCurrentMedia(){
        if !contentFullscreen{
            guard nativeWindowFullscreen,state.current != nil else{return}
            if isVideo{toggleVideoFullscreen()}
            else if state.current?.kind == .photos{enterPhotoFullscreen()}
            else if state.current?.kind == .music{toggleMusicFullscreen()}
            return
        }
        let kind=state.current?.kind
        if (musicFullscreen && kind == .music) || (photoFullscreen && kind == .photos) || (videoFullscreen && isVideo){return}
        guard kind != nil else{
            if musicFullscreen{leaveMusicFullscreen()}
            else if photoFullscreen{leavePhotoFullscreen()}
            else if videoFullscreen{leaveVideoFullscreen()}
            return
        }
        guard let window=musicFullscreenWindow ?? photoFullscreenWindow ?? videoFullscreenWindow ?? playerHostWindow else{return}
        let snapshot=musicFullscreenSnapshot ?? photoWindowSnapshot ?? videoFullscreenSnapshot
        let native=window.styleMask.contains(.fullScreen)
        if musicFullscreen{resetMusicFullscreenState()}
        if photoFullscreen{
            photoFullscreen=false;ownsSlideshowFullscreen=false;photoFullscreenRequest=UUID()
            photoControlsVisible=false;photoControlsHover=false
            ownsPhotoWindowFullscreen=false;photoFullscreenWindow=nil;photoWindowSnapshot=nil
        }
        if videoFullscreen{
            videoFullscreen=false;resetVideoTransport();videoFullscreenRequest=UUID()
            ownsVideoFullscreen=false;videoFullscreenFallback=false;videoFullscreenWindow=nil;videoFullscreenSnapshot=nil
            showVideoSizing=false;showTransportCC=false
        }
        expandedPlayer=true
        let carried=native ? nil:(snapshot ?? OMPPhotoWindowSnapshot(window))
        if kind == .music{
            seedFullscreenLyricTypography();musicFullscreen=true;musicFullscreenWindow=window
            musicFullscreenSnapshot=carried;musicFullscreenFallback = !native;musicTransportPhase = .dormant
            showingTrackList=false;musicControlsIdle.mouse=NSEvent.mouseLocation
            musicControlsIdle.last=ProcessInfo.processInfo.systemUptime
        }else if kind == .photos{
            photoFullscreen=true;photoFullscreenWindow=window;photoWindowSnapshot=carried
            ownsPhotoWindowFullscreen=true;photoControlsVisible=false;photoControlsHover=false
        }else if isVideo{
            videoFullscreen=true;videoFullscreenWindow=window;videoFullscreenSnapshot=carried
            ownsVideoFullscreen=true;videoFullscreenFallback = !native;resetVideoTransport()
            fullscreenIdle.mouse=NSEvent.mouseLocation;fullscreenIdle.last=ProcessInfo.processInfo.systemUptime
        }
        carried?.fillScreen(borderless:true,hideSystemChrome:true)
        refreshNotchInset()
        NSCursor.setHiddenUntilMouseMoves(true)
        DispatchQueue.main.async{
            if isVideo,let host=state.videoHost{host.invalidateSizing();state.reconnectVideoSurface(host)}
        }
    }
    var canSwipePlayerFullscreen:Bool{
        guard trackpadGestures,!browsing,!viewportModalOpen,!pipActive,state.current != nil,!swipeSession.settling else{return false}
        // A remote video placeholder still belongs to the Mac's navigation.
        // It has no local zoomed surface, so the TV viewport must not veto navigation.
        if isVideo && (state.videoHostOnTV || state.casting){return true}
        guard !state.casting,!state.videoHostOnTV else{return false}
        // The music probe checks the actual gesture point against the lyric
        // and transport regions. A mouse hovering elsewhere must not veto touch.
        if state.current?.kind == .music{return !showingTrackList}
        return mediaViewport.zoom<=1 && !fullscreenHover && !photoControlsHover && ProcessInfo.processInfo.systemUptime>=rotationSession.ignoreScrollUntil
    }
    func swipePlayerFullscreen(_ enter:Bool,_ size:CGSize){
        guard canSwipePlayerFullscreen else{return}
        if isVideo && (state.videoHostOnTV || state.casting){
            // Only navigate the Mac. Never close the remote display or stop playback.
            if !enter{_ = navigateEscape()}
            return
        }
        // A second upward gesture in a fullscreen photo or local video
        // uses the same bounded transform as pinch/pan. Do not claim vertical
        // gestures once zoomed: the existing region policy gives them to pan.
        let photoWidthFit=photoFullscreen && !state.slideshowRunning && state.photo != nil
        let videoWidthFit=videoFullscreen && state.current?.kind == .video
        if enter && (photoWidthFit || videoWidthFit){
            let fitted:(Double,Double)
            if photoWidthFit{fitted=photoFittedSize(size)}
            else{
                guard let videoFit=videoWidthFitSize(size) else{return}
                fitted=videoFit
            }
            var next=mediaViewport
            next.zoomToFitWidth(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
            guard next != mediaViewport else{return}
            rotationSession.reset();zoomAnchorSession.reset()
            if reduceMotion{state.setMediaViewport(next,reference:size)}
            else{withAnimation(.easeInOut(duration:0.22)){state.setMediaViewport(next,reference:size)}}
            return
        }
        switch OMPVerticalPlayerNavigation.action(up:enter,fullscreen:anyFullscreen){
        case .enterFullscreen,.exitFullscreen:
            toggleFullscreen()
        case .returnToLibrary:
            // Do not collapse the player during the preceding fullscreen
            // animation. A fresh downward gesture returns to the remembered
            // library context; existing playback is not stopped.
            guard Date().timeIntervalSince(fullscreenToggleTime)>0.45 else{return}
            _=navigateEscape()
        case .none:break
        }
    }
    func toggleFullscreen(){
        guard Date().timeIntervalSince(fullscreenToggleTime)>0.45 else{return}
        let candidate=playerHostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
        guard let window=candidate?.ompModalParent ?? candidate,window.ompBlockingModalChild==nil else{return}
        fullscreenToggleTime=Date()
        if musicFullscreen{leaveMusicFullscreen();return}
        if videoFullscreen{let inherited=window.styleMask.contains(.fullScreen) && !ownsVideoFullscreen;leaveVideoFullscreen();if inherited{window.toggleFullScreen(nil)};return}
        if photoFullscreen{let inherited=window.styleMask.contains(.fullScreen) && !ownsPhotoWindowFullscreen;leavePhotoFullscreen();if inherited{window.toggleFullScreen(nil)};return}
        if window.styleMask.contains(.fullScreen){window.toggleFullScreen(nil);return}
        if !browsing{
            if isVideo{toggleVideoFullscreen();return}
            if state.current?.kind == .photos{togglePhotoFullscreen();return}
            if state.current?.kind == .music{toggleMusicFullscreen();return}
        }
        window.collectionBehavior.remove(.fullScreenAuxiliary)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.level = .normal
        window.toggleFullScreen(nil)
    }
    func wakeMusicControls(){
        guard musicFullscreen else{return}
        musicControlsIdle.last=ProcessInfo.processInfo.systemUptime
        if !musicControlsVisible{
            NSCursor.setHiddenUntilMouseMoves(false)
            musicTransportPhase = .visible
        }
    }
    func hideMusicCursorIfNeeded(){
        guard musicFullscreen,!musicControlsVisible,NSApp.isActive,
              let window=musicFullscreenWindow,window.isKeyWindow,window.ompBlockingModalChild==nil,
              window.frame.contains(NSEvent.mouseLocation),NSApp.modalWindow==nil else{return}
        NSCursor.setHiddenUntilMouseMoves(true)
    }
    func toggleMusicFullscreen(){
        guard state.current?.kind == .music else{return}
        if musicFullscreen{leaveMusicFullscreen();return}
        let candidate=playerHostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
        guard let window=candidate?.ompModalParent ?? candidate,window.ompBlockingModalChild==nil else{return}
        let snapshot=window.styleMask.contains(.fullScreen) ? nil:OMPPhotoWindowSnapshot(window)
        var finishGeometryIsolation=snapshot?.beginMusicGeometryIsolation(entering:true)
        defer{finishGeometryIsolation?()}
        snapshot?.prepareBorderlessStyle(isolateContent:finishGeometryIsolation==nil)
        if showSleepTimer{showSleepTimer=false}
        if showCastPicker{showCastPicker=false}
        if showTransportOptions{showTransportOptions=false}
        if !expandedPlayer{expandedPlayer=true}
        if showingTrackList{showingTrackList=false}
        seedFullscreenLyricTypography();musicFullscreen=true;musicFullscreenWindow=window
        if musicTransportPhase != .dormant{musicTransportPhase = .dormant}
        if musicControlsHover{musicControlsHover=false}
        if musicArtworkHover{musicArtworkHover=false}
        if musicLyricsHover{musicLyricsHover=false}
        musicControlsIdle.mouse=NSEvent.mouseLocation
        musicControlsIdle.last=ProcessInfo.processInfo.systemUptime
        musicFullscreenFallback = !window.styleMask.contains(.fullScreen)
        guard musicFullscreenFallback else{refreshNotchInset();return}
        let request=UUID();musicFullscreenRequest=request
        guard let snapshot else{return}
        musicFullscreenSnapshot=snapshot
        snapshot.fillScreen(borderless:true,hideSystemChrome:true,animated:!reduceMotion)
        if let finish=finishGeometryIsolation{finish();finishGeometryIsolation=nil}
        refreshNotchInset()
        DispatchQueue.main.asyncAfter(deadline:.now()+(reduceMotion ? 0.25:0.35)){
            guard musicFullscreen,musicFullscreenRequest==request,musicFullscreenWindow === window else{return}
            if let screen=window.screen,window.frame != screen.frame{snapshot.fillScreen(borderless:true,hideSystemChrome:true)}
            refreshNotchInset()
            musicControlsIdle.mouse=NSEvent.mouseLocation
            hideMusicCursorIfNeeded()
        }
    }
    func resetMusicFullscreenState(){
        NSCursor.setHiddenUntilMouseMoves(false)
        musicFullscreen=false;musicTransportPhase = .dormant;musicControlsHover=false;musicArtworkHover=false;musicLyricsHover=false
        musicFullscreenRequest=UUID()
        showSleepTimer=false;showCastPicker=false;showTransportOptions=false
        musicFullscreenWindow=nil;musicFullscreenSnapshot=nil;musicFullscreenFallback=false
        notchTop=0
    }
    func leaveMusicFullscreen(){
        let window=musicFullscreenWindow,snapshot=musicFullscreenSnapshot,fallback=musicFullscreenFallback
        // Invalidate delayed enter work before restoring the native window.
        // Keep the fullscreen layout until the synchronous style mutation ends.
        musicFullscreenRequest=UUID()
        if fallback{snapshot?.restore(animated:!reduceMotion,isolateContent:true)}
        else if let window,window.styleMask.contains(.fullScreen){window.toggleFullScreen(nil)}
        resetMusicFullscreenState()
        applyAlwaysOnTop()
    }
    func transportHeightPreference(_ fullscreen:Bool)->CGFloat{
        let v=fullscreen ? fullscreenTransportHeightScale:windowTransportHeightScale
        return CGFloat(min(2.0,max(0.9,v.isFinite ? v:1)))
    }
    func transportBaseHeight(_ fullscreen:Bool)->CGFloat{OMPMusicLayoutMetrics.transportBaseHeight(fullscreen ? fullscreenTransportHeightScale:windowTransportHeightScale)}
    func transportPreference(_ fullscreen:Bool)->CGFloat{
        let value=fullscreen ? fullscreenTransportButtonScale:windowTransportButtonScale
        return CGFloat(min(2.0,max(0.7,value.isFinite ? value:1)))
    }
    // SwiftUI dimensions are logical points (already adjusted for display DPI).
    // Preserve the existing automatic layout at 100%; cap enlargement only
    // when the available area cannot accommodate the controls.
    func transportScale(_ size:CGSize,fullscreen:Bool)->CGFloat{
        let scale=OMPMusicLayoutMetrics.transportScale(size,fullscreen:fullscreen,buttonPreference:fullscreen ? fullscreenTransportButtonScale:windowTransportButtonScale,baseHeight:transportBaseHeight(fullscreen))
        return hasTVShortcut ? min(scale,max(0.1,size.width/826)):scale
    }
    // Video and photo fullscreen toolbars have independent native layout,
    // so scale their symbols and click targets rather than the entire overlay.
    func fullscreenToolbarScale(photo:Bool)->CGFloat{
        let window=photo ? photoFullscreenWindow:videoFullscreenWindow
        let width=window?.contentView?.bounds.width ?? playerHostWindow?.contentView?.bounds.width ?? 1280
        return min(transportPreference(true),max(1,width/860))
    }
    func adaptivePlaybackControls(width:CGFloat,scale:CGFloat,fullscreen:Bool=false,baseHeight:CGFloat?=nil)->some View{
        state.recordStartupElapsed("startup_transport_elapsed_ms")
        let height=baseHeight ?? transportBaseHeight(fullscreen)
        let s=max(0.1,scale.isFinite ? scale:1)
        return playbackControls(height:height,scale:s)
            .environment(\.ompTransportButtonScale,s)
            .frame(width:width,height:height*s)
    }
    func musicControlOverlay(size:CGSize)->some View{
        let scale=transportScale(size,fullscreen:true)
        let width=max(1,min(size.width-36*scale,1120*scale))
        let height=transportBaseHeight(true)
        // The sized container owns the mouse task and the original fade,
        // even before the first wake. Keep any active popover's anchor.
        let mount=musicTransportPhase != .dormant || Self.eagerMusicTransport ||
            showSleepTimer || showCastPicker || showTransportOptions
        return ZStack{
            if mount{
                adaptivePlaybackControls(width:width,scale:scale,fullscreen:true,baseHeight:height)
                    .transition(.identity)
            }
        }.frame(width:width,height:height*scale)
            .padding(.horizontal,18*scale).padding(.bottom,16*scale)
            .opacity(musicControlsVisible ? 1:0)
            .offset(y:musicControlsVisible ? 0:14)
            .allowsHitTesting(musicControlsVisible)
            .accessibilityHidden(!musicControlsVisible)
            .animation(reduceMotion ? nil:.easeInOut(duration:0.23),value:musicControlsVisible)
            .onHover{inside in
                let hovering=inside && musicControlsVisible
                if musicControlsHover != hovering{musicControlsHover=hovering}
                if hovering{wakeMusicControls()}
            }
            .task(id:musicFullscreen){
                guard musicFullscreen else{return}
                musicControlsIdle.mouse=NSEvent.mouseLocation
                hideMusicCursorIfNeeded()
                while !Task.isCancelled{
                    guard musicFullscreen else{return}
                    let point=NSEvent.mouseLocation
                    if point != musicControlsIdle.mouse{
                        musicControlsIdle.mouse=point
                        if musicFullscreenWindow?.frame.contains(point) == true && NSApp.isActive{wakeMusicControls()}
                    }
                    if musicControlsHover || musicArtworkHover || musicLyricsHover || showSleepTimer || showCastPicker || showTransportOptions || showLyricTypography || showEditMetadata || showingTrackList || showSpectrumPicker{wakeMusicControls()}
                    else if musicControlsVisible && ProcessInfo.processInfo.systemUptime-musicControlsIdle.last>=2.5{
                        musicTransportPhase = .hidden
                        if musicControlsHover{musicControlsHover=false}
                        hideMusicCursorIfNeeded()
                    }
                    try? await Task.sleep(nanoseconds:100_000_000)
                }
            }
    }
    func slideshowAction(){
        if state.slideshowRunning{state.stopSlideshow()}else{
            slideshowHostWindow=playerHostWindow ?? NSApp.keyWindow?.ompModalParent ?? NSApp.mainWindow ?? NSApp.keyWindow
            startSlideshowAfterDismiss=false;showSlideshow=true;playerHostWindow?.ompRaiseUtility("slideshow")
        }
    }
    func startSlideshow(){startSlideshowAfterDismiss=true;showSlideshow=false}
    func slideshowSheetDismissed(){
        let host=slideshowHostWindow
        slideshowHostWindow=nil
        guard startSlideshowAfterDismiss else{return}
        startSlideshowAfterDismiss=false
        state.startSlideshow(interval:slideshowSeconds,random:slideshowRandom,loop:slideshowRepeat,pairPortraits:slideshowPairPortraits,effect:preferredSlideshowEffect)
        guard state.slideshowRunning else{return}
        if slideshowFullscreen && !photoFullscreen{ownsSlideshowFullscreen=true;enterPhotoFullscreen(host)}
    }
    func enterPhotoFullscreen(_ preferredWindow:NSWindow?=nil){
        guard state.current?.kind == .photos,!photoFullscreen else{return}
        let candidate=playerHostWindow ?? preferredWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
        guard let window=candidate?.ompModalParent ?? candidate else{return}
        let snapshot=window.styleMask.contains(.fullScreen) ? nil:OMPPhotoWindowSnapshot(window)
        snapshot?.prepareBorderlessStyle()
        if !expandedPlayer{expandedPlayer=true}
        photoFullscreen=true
        if photoControlsVisible{photoControlsVisible=false}
        if photoControlsHover{photoControlsHover=false}
        photoFullscreenWindow=window
        ownsPhotoWindowFullscreen = !window.styleMask.contains(.fullScreen)
        guard ownsPhotoWindowFullscreen else{return}
        let request=UUID();photoFullscreenRequest=request
        guard let snapshot else{return}
        photoWindowSnapshot=snapshot
        // Use the same in-place fullscreen mechanism as music and video so
        // changing media cannot race an asynchronous native Space transition.
        snapshot.fillScreen(borderless:true,hideSystemChrome:true,animated:!reduceMotion)
        refreshNotchInset()
        DispatchQueue.main.asyncAfter(deadline:.now()+(reduceMotion ? 0.25:0.35)){
            guard photoFullscreen,photoFullscreenRequest==request,photoFullscreenWindow === window else{return}
            if let screen=window.screen,window.frame != screen.frame{snapshot.fillScreen(borderless:true,hideSystemChrome:true)}
            refreshNotchInset()
        }
    }
    func leavePhotoFullscreen(){
        // Keep the fullscreen subtree mounted through the AppKit style restore.
        photoFullscreenRequest=UUID()
        NSCursor.setHiddenUntilMouseMoves(false)
        if ownsPhotoWindowFullscreen,let window=photoFullscreenWindow{
            if window.styleMask.contains(.fullScreen){
                window.toggleFullScreen(nil)
            }else{photoWindowSnapshot?.restore(animated:!reduceMotion)}
        }
        if mediaViewport.zoom>1{resetMediaViewport()}
        photoFullscreen=false;ownsSlideshowFullscreen=false
        photoControlsVisible=false;photoControlsHover=false
        ownsPhotoWindowFullscreen=false;photoFullscreenWindow=nil;photoWindowSnapshot=nil
        applyAlwaysOnTop()
    }
    func togglePhotoFullscreen(){if photoFullscreen{leavePhotoFullscreen()}else{enterPhotoFullscreen()}}
    var slideshowSheet:some View{
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:10){
                Image(systemName:"photo.on.rectangle.angled")
                    .font(.system(size:19,weight:.medium)).foregroundStyle(accent)
                    .frame(width:38,height:38)
                    .background(accent.opacity(0.13),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:4){
                    Text(I18n.text("Slideshow")).font(.system(size:18,weight:.semibold))
                    Text(I18n.text("{0} photos in the current collection",String(state.availableSlideshowPhotos)))
                        .font(.system(size:12)).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            OMPScrollView{
                VStack(alignment:.leading,spacing:5){
                    settingsControl("Time per photo"){
                        Picker(I18n.text("Time per photo"),selection:$slideshowSeconds){
                            ForEach([2.0,3,5,8,10,15,30,60],id:\.self){s in Text(I18n.text("{0} seconds",String(Int(s)))).tag(s)}
                        }.labelsHidden().pickerStyle(.menu)
                    }
                    Divider().opacity(0.55)
                    settingsToggle("Shuffle photos",value:$slideshowRandom)
                    settingsToggle("Loop slideshow",value:$slideshowRepeat)
                    settingsToggle("Start in fullscreen",value:$slideshowFullscreen)
                    Divider().opacity(0.55)
                    slideshowEffectOptions
                    Divider().opacity(0.55)
                    slideshowAppearanceOptions
                    Divider().opacity(0.55)
                    settingsToggle("Pair portrait photos","Show two consecutive portrait photos side by side without cropping.",value:$slideshowPairPortraits)
                    Divider().opacity(0.55)
                    slideshowStartupOptions
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                    .background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
                    
            }.frame(maxHeight:440)
            HStack(spacing:10){
                Button(I18n.text("Cancel")){showSlideshow=false}
                    .buttonStyle(.plain)
                    .padding(.horizontal,14).frame(height:34)
                    .background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:8))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button{startSlideshow()}label:{
                    Label(I18n.text("Start slideshow"),systemImage:"play.fill")
                        .font(.system(size:13,weight:.semibold))
                        .padding(.horizontal,16).frame(height:34)
                        .foregroundStyle(theme == "Light Minimal" ? Color.white:Color.black)
                        .background(accent,in:RoundedRectangle(cornerRadius:8))
                        .opacity(state.availableSlideshowPhotos<2 ? 0.4:1)
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    .disabled(state.availableSlideshowPhotos<2)
            }
        }.padding(20).frame(width:520)
            .tint(accent)
            .environment(\.colorScheme,themeScheme)
    }
    var installed: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory()+"/Applications/")
    }
    func setDefaultMediaHandler() {
        guard installed else { defaultResult = I18n.text("Install Open Media Player in Applications first.");showDefaultResult = true;return }
        guard !defaultBusy else{return}
        var groups:[UTType] = []
        if defaultVideo {groups.append(.movie)}
        if defaultAudio {groups.append(.audio)}
        if defaultImages {groups.append(.image)}
        if defaultPlaylists {groups.append(.m3uPlaylist)}
        guard !groups.isEmpty else{return}
        defaultBusy = true
        Task { @MainActor in
            defer {defaultBusy = false}
            var failures = 0
            for type in groups {
                do {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        NSWorkspace.shared.setDefaultApplication(at:Bundle.main.bundleURL,toOpen:type,completion:{ error in
                            if let error { continuation.resume(throwing:error) } else { continuation.resume(returning:()) }
                        })
                    }
                } catch { failures += 1 }
            }
            defaultResult = I18n.text("Group requests completed: {0}/{1}. Existing file-specific defaults may remain.",String(groups.count-failures),String(groups.count))
            showDefaultResult = true
        }
    }
    var defaultGroupSheet: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(I18n.text("Make Open Media Player your default?")).font(.title2.bold())
            Text(I18n.text("Choose default media groups")).foregroundStyle(.secondary)
            Toggle(I18n.text("Videos"),isOn:$defaultVideo)
            Toggle(I18n.text("Music"),isOn:$defaultAudio)
            Toggle(I18n.text("Photos"),isOn:$defaultImages)
            Toggle("M3U / M3U8",isOn:$defaultPlaylists)
            Text(I18n.text("macOS may ask once per group. Existing file-specific defaults may remain. ISO disk images are excluded.")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(I18n.text("Not now")){defaultPrompt=false}
                Spacer()
                Button(I18n.text("Set as default")) {
                    defaultPrompt=false
                    setDefaultMediaHandler()
                }.buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(defaultBusy || !(defaultVideo || defaultAudio || defaultImages || defaultPlaylists))
            }
        }.padding(24).frame(width:460)
    }
    var showLyrics:Bool{
        get{OMPMusicPresentationPreferences.shared.showLyrics}
        nonmutating set{OMPMusicPresentationPreferences.shared.showLyrics=newValue}
    }
    func seedFullscreenLyricTypography(){
        if fullscreenLyricFontSize<12{fullscreenLyricFontSize=16}
        if fullscreenLyricLineSpacing<0{fullscreenLyricLineSpacing=9}
    }
    func lyricSize(fullscreen:Bool)->Double{
        min(100,max(12,fullscreen ? (fullscreenLyricFontSize>=12 ? fullscreenLyricFontSize:16):lyricFontSize))
    }
    func lyricSpacing(fullscreen:Bool)->Double{
        min(50,max(0,fullscreen ? (fullscreenLyricLineSpacing>=0 ? fullscreenLyricLineSpacing:9):lyricLineSpacing))
    }
    var activeLyricFontSize:Double{lyricSize(fullscreen:musicFullscreen)}
    var activeLyricLineSpacing:Double{lyricSpacing(fullscreen:musicFullscreen)}
    var editingLyricFontSize:Double{lyricSize(fullscreen:editFullscreenLyricSize)}
    var editingLyricSpacing:Double{lyricSpacing(fullscreen:editFullscreenLyricSize)}
    func setEditingLyricFontSize(_ value:Double){
        if editFullscreenLyricSize{fullscreenLyricFontSize=min(100,max(12,value))}
        else{lyricFontSize=min(100,max(12,value))}
    }
    func setEditingLyricSpacing(_ value:Double){
        if editFullscreenLyricSize{fullscreenLyricLineSpacing=min(50,max(0,value))}
        else{lyricLineSpacing=min(50,max(0,value))}
    }
    var lyricTypography:OMPLyricTypography{
        OMPLyricTypography(size:activeLyricFontSize,spacing:activeLyricLineSpacing,bold:lyricBold,centered:lyricCentered,family:lyricFontFamily)
    }
}
