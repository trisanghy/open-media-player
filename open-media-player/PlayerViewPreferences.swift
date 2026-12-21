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
    var startupHeaderActive:Bool{
        startupHeaderReady || Self.startupVariantTiming["headerDelayMs",default:0]==0 ||
        OMPLaunchFlags.ci || OMPLaunchFlags.layoutReport != nil
    }
    @MainActor func activateStartupHeader() async{
        guard !startupHeaderActive else{return}
        let delay=Self.startupVariantTiming["headerDelayMs",default:0]
        state.recordStartupElapsed("startup_header_delay_begin_elapsed_ms")
        do{try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)}catch{return}
        guard !Task.isCancelled,!startupHeaderReady else{return}
        state.recordStartupElapsed("startup_header_activate_elapsed_ms")
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){startupHeaderReady=true}
    }
    var startupTransportActive:Bool{
        startupTransportReady || Self.legacyEagerStartupTransport || OMPLaunchFlags.ci ||
        OMPLaunchFlags.layoutReport != nil
    }
    @MainActor func activateStartupTransport() async{
        guard !startupTransportActive else{return}
        let begin=ProcessInfo.processInfo.systemUptime
        // Let AppKit deliver its cold document and mount the native drawable.
        // Bound the total defer to 400ms after the first view task starts.
        let delay=Self.startupVariantTiming["transportStartMs"] ?? 120
        let limit=Self.startupVariantTiming["transportLimitMs"] ?? 375
        do{try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)}catch{return}
        while !Task.isCancelled && (state.startupTransportWaitingForVideo ||
              (OMPStartupVariant.enabled("transportClockGate") && state.startupColdVideoAwaitingClock)) &&
              ProcessInfo.processInfo.systemUptime-begin < Double(limit)/1000{
            if OMPStartupVariant.enabled("transportClockGate") && !state.startupTransportWaitingForVideo && state.startupColdVideoAwaitingClock{
                state.recordStartupElapsed("startup_transport_clock_barrier_elapsed_ms")
            }
            do{try await Task.sleep(nanoseconds:25_000_000)}catch{return}
        }
        guard await state.waitForStartupVideoPriority(),!startupTransportReady else{return}
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){startupTransportReady=true}
        state.recordStartupElapsed("startup_transport_activate_elapsed_ms")
        state.fieldTraceChromeActivation("chrome_transport")
    }
    // Ordinary launches show the lightweight navigation immediately, without
    // mounting the library graph or computing its filtered item count.
    // Preserve explicit full-library A/B overrides and legacy IPC benchmarks.
    var startupLibraryRegionsActive:Bool {
        startupLibraryRegionsReady || Self.legacyEagerStartupLibrary || OMPLaunchFlags.ci ||
        startupModalRequested || !query.isEmpty
    }
    func activateStartupLibraryRegions(){
        guard !startupLibraryRegionsReady else{return}
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){startupLibraryRegionsReady=true}
        state.recordStartupElapsed("startup_library_regions_activate_elapsed_ms")
        state.fieldTraceChromeActivation("chrome_library")
    }
    static func shouldMountStartupModalHosts(ready:Bool,requested:Bool,legacy:Bool,ci:Bool)->Bool {
        ready || requested || legacy || ci
    }
    var startupModalRequested:Bool {
        showAirPlayGuide || airPlayOpenFailed || defaultPrompt || showDefaultResult ||
        showLyricTypography || showSlideshow || showListEditor || confirmListDelete ||
        showEditMedia || showAdvancedPhotoMetadata || showFolders || showSubtitles ||
        showStreamSources || showURL || showLANConnectSheet
    }
    var startupModalHostsActive:Bool {
        Self.shouldMountStartupModalHosts(ready:startupModalHostsReady,requested:startupModalRequested,legacy:Self.legacyEagerStartupModalHosts,ci:OMPLaunchFlags.ci)
    }
    func refreshLocalVisualVisibility(_ candidate:NSWindow?=nil){
        let window=candidate ?? playerHostWindow
        guard !windowVisibilityGate.transitioning else{return}
        let visible=window.map{!NSApp.isHidden && $0.isVisible && !$0.isMiniaturized} ?? false
        if localVisualsVisible != visible{
            var tx=Transaction(animation:nil);tx.disablesAnimations=true
            withTransaction(tx){localVisualsVisible=visible}
        }
        windowVisibilityGate.pending?.cancel();windowVisibilityGate.pending=nil
        guard visible,let window else{state.setLocalPresentationVisible(false);return}
        if window.occlusionState.contains(.visible){state.setLocalPresentationVisible(true);return}
        let task=DispatchWorkItem{[weak window,weak state] in
            guard let window,let state,!windowVisibilityGate.transitioning else{return}
            state.setLocalPresentationVisible(!NSApp.isHidden && window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible))
        }
        windowVisibilityGate.pending=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5,execute:task)
    }
    func setLibraryRoute(_ next:OMPLibraryRoute){
        let old=libraryRoute
        guard old != next else{return}
        libraryRoute=next
        next.persistChanges(from:old)
    }
    var section:String{
        get{libraryRoute.section}
        nonmutating set{var next=libraryRoute;next.section=newValue;setLibraryRoute(next)}
    }
    var effectsEnabled:Bool{state.effectsEnabled}
    var reduceMotion:Bool{systemReduceMotion || !effectsEnabled || !localVisualsVisible}
    var spectrumEnabled:Bool{
        get{OMPMusicPresentationPreferences.shared.spectrumEnabled}
        nonmutating set{OMPMusicPresentationPreferences.shared.spectrumEnabled=newValue}
    }
    var spectrumStyle:Int{
        get{OMPMusicPresentationPreferences.shared.spectrumStyle}
        nonmutating set{OMPMusicPresentationPreferences.shared.spectrumStyle=newValue}
    }
    var wideSpectrum:Bool{spectrumEnabled && OMPSpectrumView.isWide(spectrumStyle)}
    var radialSpectrum:Bool{spectrumEnabled && OMPSpectrumView.isRadial(spectrumStyle)}
    var musicBackdropActive:Bool{albumArtworkBackground && localVisualsVisible && state.current?.kind == .music}
    var expandedPlayer:Bool{
        get{libraryRoute.expandedPlayer}
        nonmutating set{var next=libraryRoute;next.expandedPlayer=newValue;setLibraryRoute(next)}
    }
    var notchActive:Bool{videoFullscreen && isVideo && localVisualsVisible && avoidNotch}
    func refreshNotchInset(){
        // Refresh rate also applies to music; don't tie it to notch avoidance.
        updateSpectrumRefreshRate()
        guard notchActive else{
            notchViewport.anchor=nil
            if notchTop != 0{notchTop=0}
            return
        }
        notchViewport.anchor?.publish()
    }
    // Moving/resizing on the same display cannot change its refresh rate.
    // Screen-change notifications still refresh that rate immediately.
    // Only a live notch viewport needs geometry work on move/resize.
    func refreshNotchGeometry(){
        guard notchActive else{return}
        notchViewport.anchor?.publish()
    }
    func readNotchViewport(_ anchor:OMPNotchViewportAnchor){
        guard notchActive else{return}
        notchViewport.anchor=anchor
        let value=anchor.overlap()
        if abs(notchTop-value)>0.25{notchTop=value}
    }
    func updateSpectrumRefreshRate(){
        let screen=musicFullscreenWindow?.screen ?? playerHostWindow?.screen ?? NSScreen.main
        let rate=screen?.maximumFramesPerSecond ?? 60
        let next=max(1,min(120,rate>0 ? rate:60))
        if spectrumRefreshRate != next{spectrumRefreshRate=next}
    }
    func transportSymbol(_ name:String)->some View{
        OMPTransportSymbol(name:name).equatable()
    }
    func transportIcon(_ name:String,_ label:String,action:@escaping()->Void)->some View{
        let title=I18n.text(label)
        return Button(action:action){transportSymbol(name)}.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(title).accessibilityLabel(title)
    }
    func transportModeIcon(_ name:String,_ label:String,active:Bool,action:@escaping()->Void)->some View{
        let title=I18n.text(label)
        return Button(action:action){
            OMPTransportModeSymbol(name:name,active:active).equatable()
                .foregroundStyle(active ? accent:Color.primary.opacity(0.28))
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
            .help(title).accessibilityLabel(title)
            .accessibilityAddTraits(active ? .isSelected:[])
    }
    func videoSizingMenu(fullscreen:Bool=false)->some View{
        transportIcon("aspectratio","Video sizing"){wakeFullscreen();showVideoSizing.toggle()}
            .popover(isPresented:Binding(get:{showVideoSizing && videoFullscreen==fullscreen},set:{if !$0 && videoFullscreen==fullscreen{showVideoSizing=false}}),arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:3){
                    ForEach(["fit","fill","stretch","original"],id:\.self){mode in
                        let labels=["fit":"Fit video","fill":"Fill video","stretch":"Stretch video","original":"Original size (100%)"]
                        Button{
                            videoSizing=mode;showVideoSizing=false;wakeFullscreen()
                        }label:{
                            HStack(spacing:8){
                                Image(systemName:videoSizing==mode ? "checkmark":"circle").opacity(videoSizing==mode ? 1:0).frame(width:18)
                                Text(I18n.text(labels[mode] ?? mode))
                                Spacer(minLength:8)
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Divider()
                    Toggle(I18n.text("Avoid display notch"),isOn:$avoidNotch).padding(7)
                    Divider()
                    Toggle(I18n.text("Trackpad gestures"),isOn:$trackpadGestures).padding(7)
                    Toggle(I18n.text("Two-finger swipe to change media"),isOn:$horizontalMediaSwipe).padding(7)
                    transportPopoverRow("Rotate left"){rotationSession.reset();var next=mediaViewport;next.rotate(-90);next.x=0;next.y=0;mediaViewport=next;showVideoSizing=false}
                    transportPopoverRow("Rotate right"){rotationSession.reset();var next=mediaViewport;next.rotate(90);next.x=0;next.y=0;mediaViewport=next;showVideoSizing=false}
                    transportPopoverRow("Reset view"){resetMediaViewport();showVideoSizing=false}
                    Text(I18n.text("Pinch to zoom, twist to rotate, swipe left or right to change media. When zoomed, scroll to pan.")).font(.caption).foregroundStyle(.secondary).padding(7)
                }.padding(8).frame(width:220).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)
                .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
            }
    }
    func sleepLabel(_ en:String,_ vi:String)->String{uiLanguage == "vi" ? vi:I18n.text(en)}
    func sleepActionLabel(_ action:OMPSleepAction)->String {
        switch action {
        case .stop:return sleepLabel("Stop playback","Dừng phát")
        case .display:return sleepLabel("Turn off display","Tắt màn hình")
        case .shutdown:return sleepLabel("Shut down Mac","Tắt máy Mac")
        }
    }
    func sleepTimerButton(location:Int=0)->some View {
        let active = state.sleepDeadline != nil
        return OMPSleepTimerControl(clock:state.sleepCountdown,active:active,accent:accent,
            label:sleepLabel("Sleep timer","Hẹn giờ tắt")){
            if location == 1 {wakeFullscreen()} else if location == 2 {wakePhotoControls()} else {wakeMusicControls()}
            if !active {selectedSleepAction = .stop}
            showSleepTimer.toggle()
            if showSleepTimer {state.refreshSystemDisplayAssertion()}
        }
            .popover(isPresented:Binding(get:{showSleepTimer && (location == 1 ? videoFullscreen:location == 2 ? photoFullscreen:(!contentFullscreen || musicFullscreen))},set:{if !$0{showSleepTimer=false}}),arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:12){
                    HStack{Label(sleepLabel("Sleep timer","Hẹn giờ tắt"),systemImage:"timer").font(.headline);Spacer()}
                    if state.sleepDeadline != nil {
                        OMPSleepCountdownReader(clock:state.sleepCountdown){[accent=accent] remaining in
                            OMPSleepTimerTimeLabel(seconds:remaining,accent:accent).equatable()
                        }
                        Text(sleepActionLabel(state.sleepAction)).font(.caption)
                        Button(sleepLabel("Cancel timer","Hủy hẹn giờ")){state.cancelSleepTimer()}
                    }else{
                        HStack(spacing:5){ForEach([15,30,60,90],id:\.self){minutes in
                            Button("\(minutes)m"){sleepMinutes=minutes}.buttonStyle(OMPSidebarActionStyle(prominent:sleepMinutes == minutes,accent:accent))
                        }}
                        Stepper(value:$sleepMinutes,in:1...720){Text("\(sleepMinutes) "+sleepLabel("minutes","phút"))}
                        Picker(sleepLabel("When time ends","Khi hết giờ"),selection:$selectedSleepAction){
                            ForEach(OMPSleepAction.allCases,id:\.self){action in Text(sleepActionLabel(action)).tag(action)}
                        }.pickerStyle(.radioGroup)
                        if selectedSleepAction == .shutdown {
                            Text(sleepLabel("macOS may ask for permission or require saving open documents.","macOS có thể yêu cầu cấp quyền hoặc lưu tài liệu đang mở.")).font(.caption).foregroundStyle(.secondary)
                        }
                        Button(selectedSleepAction == .shutdown ? sleepLabel("Schedule shutdown","Hẹn giờ tắt máy"):sleepLabel("Start timer","Bắt đầu hẹn giờ")){
                            state.startSleepTimer(minutes:sleepMinutes,action:selectedSleepAction)
                        }.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent)
                    }
                    Divider()
                    Toggle(sleepLabel("Keep display awake while playing","Giữ màn hình sáng khi phát"),isOn:$state.keepDisplayAwake)
                    Toggle(sleepLabel("Also while playing music","Kể cả khi nghe nhạc"),isOn:$state.keepDisplayAwakeForMusic).disabled(!state.keepDisplayAwake)
                    HStack(spacing:6){
                        Circle().fill(state.displayAssertionActive || state.systemDisplayAssertion == true ? Color.green:Color.secondary).frame(width:8,height:8)
                        Text(state.displayAssertionActive || state.systemDisplayAssertion == true ? sleepLabel("App is keeping display awake","Ứng dụng đang giữ màn hình sáng"):state.systemDisplayAssertion == nil ? sleepLabel("Checking display status","Đang kiểm tra màn hình"):sleepLabel("App is not keeping display awake","Ứng dụng không giữ màn hình sáng")).font(.caption)
                        Spacer()
                        Button{state.refreshSystemDisplayAssertion()}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless)
                    }
                    if !state.sleepResult.isEmpty {
                        Text(state.sleepResult == "Sleep timer finished" ? sleepLabel("Sleep timer finished","Đã hết giờ") : state.sleepResult == "Power request sent" ? sleepLabel("Power request sent","Đã gửi yêu cầu nguồn") : sleepLabel("Power request failed; playback stopped","Không thực hiện được yêu cầu nguồn; đã dừng phát")).font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(14).frame(width:310).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)
                .onAppear{state.refreshSystemDisplayAssertion()}
                .onChange(of:state.playing){_ in state.refreshSystemDisplayAssertion()}
                .onChange(of:state.slideshowRunning){_ in state.refreshSystemDisplayAssertion()}
                .onChange(of:state.keepDisplayAwake){_ in state.refreshSystemDisplayAssertion()}
            }
    }
    func transportPopoverRow(_ label:String,action:@escaping()->Void)->some View{
        Button(action:action){
            Text(I18n.text(label)).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5).padding(.horizontal,7).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func subtitleCCMenu(fullscreen:Bool=false)->some View{
        transportIcon("captions.bubble","Subtitles"){wakeFullscreen();showTransportCC.toggle()}
            .popover(isPresented:Binding(get:{showTransportCC && videoFullscreen==fullscreen},set:{if !$0 && videoFullscreen==fullscreen{showTransportCC=false}}),arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:3){
                    transportPopoverRow("Find subtitles"){showTransportCC=false;showSubtitles=true;playerHostWindow?.ompRaiseUtility("subtitles")}
                    transportPopoverRow("Import subtitles"){showTransportCC=false;DispatchQueue.main.async{pickSubtitleFile()}}
                    transportPopoverRow(copiedSubtitlePrompt ? "Prompt copied":"Copy AI subtitle prompt"){copySubtitleAIPrompt()}
                    transportPopoverRow("Subtitle appearance"){showTransportCC=false;showSubtitles=true;playerHostWindow?.ompRaiseUtility("subtitles")}
                    Divider()
                    if state.current?.kind == .video{
                        Text(I18n.text("Subtitle timing"))
                        HStack{
                            Button("− 0.5s"){state.adjustSubtitleTiming(-0.5)}
                            Spacer()
                            Button("+ 0.5s"){state.adjustSubtitleTiming(0.5)}
                        }
                        HStack{Text(String(format:"%+.1f s",state.subtitleOffset)).monospacedDigit().foregroundStyle(.secondary);Spacer();Button(I18n.text("Reset")){state.adjustSubtitleTiming(0,reset:true)}}
                    }
                    Divider()
                    transportPopoverRow("Off"){state.disableSubtitles();showTransportCC=false}
                }.padding(8).frame(width:220).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)
            }
    }
    func ccColor(_ hex:String)->Color{
        let v=UInt32(hex,radix:16) ?? 0
        return Color(red:Double((v>>16)&255)/255,green:Double((v>>8)&255)/255,blue:Double(v&255)/255)
    }
    func ccHex(_ color:Color)->String{
        guard let c=NSColor(color).usingColorSpace(.sRGB) else{return "FFFFFF"}
        return String(format:"%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
    }
    var ccAppearanceOptions:some View{
        VStack(alignment:.leading,spacing:8){
            Text(I18n.text("Subtitle appearance")).font(.headline)
            Picker(I18n.text("Font style"),selection:$ccFont){
                ForEach(["Helvetica Neue","Arial","Times New Roman","Menlo","Verdana"],id:\.self){Text($0).tag($0)}
            }
            HStack{
                Text(I18n.text("Font size"))
                Slider(value:Binding(get:{Double(ccSize)},set:{ccSize=Int($0)}),in:18...100,step:1)
                Text(String(ccSize))
                Toggle(I18n.text("Bold"),isOn:$ccBold)
            }
            HStack{
                ColorPicker(I18n.text("Text color"),selection:Binding(get:{ccColor(ccForeground)},set:{ccForeground=ccHex($0)}),supportsOpacity:false)
                ColorPicker(I18n.text("Background color"),selection:Binding(get:{ccColor(ccBackground)},set:{ccBackground=ccHex($0)}),supportsOpacity:false)
            }
            HStack{
                Text(I18n.text("Background opacity"))
                Slider(value:Binding(get:{Double(ccOpacity)},set:{ccOpacity=Int($0)}),in:0...255,step:1)
                Text(String(Int(Double(ccOpacity)*100/255))+"%")
            }
            Text(I18n.text("Subtitle preview")).font(.custom(ccFont,size:CGFloat(ccSize)*0.5)).fontWeight(ccBold ? .bold:.regular)
                .foregroundStyle(ccColor(ccForeground)).padding(6).background(ccColor(ccBackground).opacity(Double(ccOpacity)/255))
                .frame(maxWidth:.infinity).padding(10).background(Color.gray.opacity(0.25),in:RoundedRectangle(cornerRadius:8))
            HStack{
                Text(I18n.text("Custom style applies to external SRT subtitles.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(I18n.text("Apply")){state.applySubtitleStyle()}
            }
        }
    }
    var fullscreenControls:Bool{videoTransportPhase == .visible}
    func resetVideoTransport(){
        if videoTransportPhase != .dormant{videoTransportPhase = .dormant}
        if fullscreenHover{fullscreenHover=false}
    }
    func wakeFullscreen(){
        guard videoFullscreen else{return}
        fullscreenIdle.last=ProcessInfo.processInfo.systemUptime
        if !fullscreenControls{videoTransportPhase = .visible}
    }
    var connectedTVScreens:[NSScreen]{
        externalDisplayIDs.compactMap{id in NSScreen.screens.first{OMPTVOutput.displayID($0)==id}}
    }
    var hasTVShortcut:Bool{
        state.current != nil && (tvOutput.windowOpen || !externalDisplayIDs.isEmpty || mirroredExternalDisplay)
    }
    func refreshExternalDisplays(){
        let host=playerHostWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let hostID=host.flatMap{OMPTVOutput.displayID($0)}
        let peers=OMPTVOutput.mirrorPeers()
        let ids=NSScreen.screens.compactMap{OMPTVOutput.displayID($0)}.filter{$0 != hostID && !peers.contains($0)}
        let mirrored=hostID.map{peers.contains($0) && peers.count>1} ?? false
        if externalDisplayIDs != ids{externalDisplayIDs=ids}
        if mirroredExternalDisplay != mirrored{mirroredExternalDisplay=mirrored}
    }
    func playOnConnectedTV(_ screen:NSScreen){
        guard state.current != nil,let id=OMPTVOutput.displayID(screen),
              let connected=NSScreen.screens.first(where:{OMPTVOutput.displayID($0)==id}),
              id != (playerHostWindow?.screen ?? NSScreen.main).flatMap({OMPTVOutput.displayID($0)}) else{refreshExternalDisplays();return}
        if pipActive{pipController.close()}
        showCastPicker=false
        tvOutput.openDisplay(state:state,screen:connected)
    }
    func playOnMirroredDisplay(){
        guard state.current != nil else{return}
        if pipActive{pipController.close()}
        showCastPicker=false
        if !expandedPlayer{expandedPlayer=true}
        if !contentFullscreen{
            if isVideo{toggleVideoFullscreen()}
            else if state.current?.kind == .photos{enterPhotoFullscreen()}
            else if state.current?.kind == .music{toggleMusicFullscreen()}
        }
    }
    // Single-display shortcut shared by the visible control and benchmark.
    func activateTVShortcut(){
        if tvOutput.windowOpen{tvOutput.closeDisplay();return}
        refreshExternalDisplays()
        let screens=connectedTVScreens
        if screens.count==1 && !mirroredExternalDisplay,let screen=screens.first{playOnConnectedTV(screen)}
        else if screens.isEmpty && mirroredExternalDisplay{playOnMirroredDisplay()}
    }
    @ViewBuilder var tvShortcutButton:some View{
        if hasTVShortcut{
            let screens=connectedTVScreens
            let label=I18n.text("Play on TV")
            if tvOutput.windowOpen{
                transportIcon("tv.fill",I18n.text("Close TV display")){
                    activateTVShortcut()
                }.foregroundStyle(accent)
            }else if screens.count>1 || (screens.count==1 && mirroredExternalDisplay){
                Menu{
                    ForEach(screens,id:\.self){screen in
                        Button{playOnConnectedTV(screen)}label:{Label(screen.localizedName,systemImage:"tv")}
                    }
                    if mirroredExternalDisplay{
                        Button{playOnMirroredDisplay()}label:{Label(uiLanguage=="vi" ? "Toàn màn hình phản chiếu":"Fullscreen on mirrored display",systemImage:"rectangle.on.rectangle")}
                    }
                }label:{transportSymbol("tv")}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(label).accessibilityLabel(label)
            }else{
                transportIcon("tv",screens.first.map{(uiLanguage=="vi" ? "Phát trên ":"Play on ")+$0.localizedName} ?? (uiLanguage=="vi" ? "Toàn màn hình phản chiếu":"Fullscreen on mirrored display")){
                    activateTVShortcut()
                }.foregroundStyle(Color.primary)
            }
        }
    }
    func refreshAudioOutputs(){
        audioOutputs=OMPSystemRoutePicker.outputs();selectedAudioOutput=OMPSystemRoutePicker.current()
    }
    func openSystemRouteChooser(audio:Bool,showGuide:Bool=false){
        showCastPicker=false
        guideAudio=audio;guideOpenSettings=false
        if showGuide || !(audio ? airPlayAudioGuideSeen:airPlayDisplayGuideSeen){
            DispatchQueue.main.async{showAirPlayGuide=true;playerHostWindow?.ompRaiseUtility("airplay")}
        }else{
            DispatchQueue.main.async{openAirPlaySettings(audio:audio)}
        }
    }
    func openAirPlaySettings(audio:Bool){
        showCastPicker=false
        if !audio,state.current != nil{
            if pipActive{pipController.close()}
            tvOutput.awaitDisplay(state:state,host:playerHostWindow,mirror:{
                showCastPicker=false
                // Displays Settings is normally still frontmost after pairing.
                // Activate the player so its fullscreen presentation takes effect.
                NSApp.activate(ignoringOtherApps:true)
                if !contentFullscreen{
                    if isVideo{toggleVideoFullscreen()}
                    else if state.current?.kind == .photos{enterPhotoFullscreen()}
                    else if state.current?.kind == .music{toggleMusicFullscreen()}
                }else if musicFullscreenFallback{musicFullscreenSnapshot?.fillScreen(borderless:true,hideSystemChrome:true)}
            })
        }
        let pane=audio ? "com.apple.Sound-Settings.extension":"com.apple.Displays-Settings.extension"
        if let url=URL(string:"x-apple.systempreferences:"+pane),NSWorkspace.shared.open(url){return}
        if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.systempreferences"),NSWorkspace.shared.open(url){return}
        if !audio{tvOutput.cancelDisplayWait()}
        airPlayOpenFailed=true
    }
    var airPlayGuidePanel:some View{
        OMPAirPlayGuideView(audio:guideAudio,vi:uiLanguage=="vi",
            cancel:{guideOpenSettings=false;showAirPlayGuide=false},
            proceed:{guideOpenSettings=true;showAirPlayGuide=false})
    }
    func airPlayGuideDismissed(){
        guard guideOpenSettings else{return}
        guideOpenSettings=false
        let audio=guideAudio
        if audio{airPlayAudioGuideSeen=true}else{airPlayDisplayGuideSeen=true}
        DispatchQueue.main.async{openAirPlaySettings(audio:audio)}
    }
    func airPlaySettingsButton(audio:Bool)->some View{
        Button{openSystemRouteChooser(audio:audio)}label:{
            HStack(spacing:8){
                Image(systemName:"gearshape")
                Text(I18n.text("Choose on macOS"))
                Spacer()
                Image(systemName:"arrow.up.right").font(.system(size:10,weight:.semibold))
            }.font(.system(size:12,weight:.semibold)).padding(.horizontal,10).frame(maxWidth:.infinity).frame(height:34)
                .contentShape(Rectangle())
        }.buttonStyle(OMPSidebarActionStyle(prominent:true))
    }
    func castRouteRow(_ title:String,icon:String,selected:Bool=false,enabled:Bool=true,action:@escaping()->Void)->some View{
        Button(action:action){
            HStack(spacing:10){
                Image(systemName:icon).font(.system(size:16,weight:.medium))
                    .foregroundStyle(selected ? accent:Color.secondary)
                    .frame(width:28)
                Text(title).font(.system(size:13,weight:.medium)).lineLimit(2)
                Spacer(minLength:4)
                if selected{
                    if state.castConnecting{ProgressView().controlSize(.small)}
                    else{Image(systemName:"checkmark.circle.fill").foregroundStyle(accent)}
                }else{Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold)).foregroundStyle(.secondary)}
            }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
                .background(selected ? accent.opacity(0.15):OMPControlSurface.card,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle()).opacity(enabled ? 1:0.45)
        }.buttonStyle(.plain).disabled(!enabled)
    }
    func castButton(fullscreen:Bool=false,photos:Bool=false)->some View{
        transportIcon("airplay.video","Cast / AirPlay"){
            wakeFullscreen();wakePhotoControls();wakeMusicControls();showCastPicker.toggle()
            if showCastPicker{state.scanCastDevices();refreshAudioOutputs();airPlayDiscovery.scan()}
        }.foregroundStyle(state.casting ? accent:Color.primary)
        .popover(isPresented:Binding(get:{showCastPicker && videoFullscreen==fullscreen && photoFullscreen==photos},set:{if !$0 && videoFullscreen==fullscreen && photoFullscreen==photos{showCastPicker=false}}),arrowEdge:.bottom){
            VStack(alignment:.leading,spacing:12){
                HStack(spacing:10){
                    Image(systemName:"airplay.video").font(.system(size:20,weight:.medium))
                        .foregroundStyle(accent).frame(width:36,height:36)
                        .background(accent.opacity(0.14),in:RoundedRectangle(cornerRadius:9))
                    VStack(alignment:.leading,spacing:3){
                        Text(I18n.text("Cast / AirPlay")).font(.system(size:15,weight:.semibold))
                        if let item=state.current{Text(state.mediaDisplay(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                    }
                    Spacer(minLength:0)
                }
                if state.casting{
                    HStack(spacing:8){
                        Image(systemName:"tv").foregroundStyle(accent)
                        VStack(alignment:.leading,spacing:3){
                            Text(state.castName).font(.system(size:13,weight:.semibold)).lineLimit(1)
                            Text(I18n.text(state.castStatus)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength:0)
                        if state.castConnecting{ProgressView().controlSize(.small)}
                        Button{state.disconnectCast()}label:{Image(systemName:"xmark.circle.fill").font(.system(size:18)).foregroundStyle(accent)}
                            .buttonStyle(.plain).help(I18n.text("Disconnect Cast")).accessibilityLabel(I18n.text("Disconnect Cast"))
                    }.padding(10).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                }
                HStack{
                    Text("Google Cast").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if state.castScanning{ProgressView().controlSize(.small)}
                    Button{state.scanCastDevices()}label:{Image(systemName:"arrow.clockwise").foregroundStyle(accent)}
                        .buttonStyle(.plain).disabled(state.castScanning).help(I18n.text("Scan again")).accessibilityLabel(I18n.text("Scan again"))
                }
                if state.castDevices.isEmpty{
                    Text(I18n.text(state.castScanning ? "Searching for Cast devices":"No Cast devices found"))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(10)
                        .background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:8))
                }else{
                    OMPScrollView{
                        VStack(spacing:5){
                            ForEach(state.castDevices){device in
                                castRouteRow(device.name,icon:device.flags & 2 != 0 ? "tv":"speaker.wave.2",selected:state.castDeviceID==device.id,enabled:state.canCast(to:device)){
                                    if pipActive{pipController.close()}
                                    state.connectCast(device)
                                }
                                if !state.canCast(to:device){
                                    Text(I18n.text("Unsupported media type on device")).font(.caption2).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                                }
                            }
                        }
                    }.frame(maxHeight:150)
                }
                if !state.casting,!state.castStatus.isEmpty,!state.castDevices.isEmpty{Text(I18n.text(state.castStatus)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
                if state.current?.kind == .photos{
                    Text(I18n.text("Photo Cast is experimental; background music stays on Mac.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Divider().opacity(0.55)
                HStack{
                    Text("AirPlay").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if airPlayDiscovery.scanning{ProgressView().controlSize(.small)}
                    Button{airPlayDiscovery.scan();refreshAudioOutputs()}label:{Image(systemName:"arrow.clockwise").foregroundStyle(accent)}
                        .buttonStyle(.plain).disabled(airPlayDiscovery.scanning).help(I18n.text("Find AirPlay devices"))
                }
                VStack(spacing:5){
                    castRouteRow(I18n.text("Audio output"),icon:"airplay.audio"){
                        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.24)){showAudioOutputs.toggle();showDisplayOutputs=false};refreshAudioOutputs()
                    }
                    if showAudioOutputs{
                        VStack(spacing:5){
                        let extra=airPlayDiscovery.names.filter{name in !audioOutputs.contains{device in device.name.caseInsensitiveCompare(name) == .orderedSame}}
                        let count=audioOutputs.count+extra.count
                        if count>0{
                            OMPScrollView{
                                VStack(spacing:4){
                                    ForEach(audioOutputs){device in
                                        castRouteRow(device.name,icon:device.transport==kAudioDeviceTransportTypeAirPlay ? "airplay.audio":"speaker.wave.2",selected:selectedAudioOutput==device.id){
                                            if OMPSystemRoutePicker.select(device.id)==noErr{
                                                selectedAudioOutput=OMPSystemRoutePicker.current()
                                                state.systemVolumeLink?.refreshRoute()
                                                showCastPicker=false
                                            }else{openSystemRouteChooser(audio:true)}
                                        }.frame(height:40)
                                    }
                                    ForEach(extra,id:\.self){name in
                                        castRouteRow(name,icon:"airplay.audio"){openSystemRouteChooser(audio:true)}.frame(height:40)
                                    }
                                }
                            }.frame(height:CGFloat(min(count,3)*44-4))
                        }
                        airPlaySettingsButton(audio:true)
                        }.clipped().transition(reduceMotion ? .identity:.opacity.combined(with:.offset(y:-5)))
                    }
                    castRouteRow(I18n.text("AirPlay display"),icon:"airplay.video"){
                        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.24)){showDisplayOutputs.toggle();showAudioOutputs=false}
                        if showDisplayOutputs && airPlayDiscovery.names.isEmpty && !airPlayDiscovery.scanning{airPlayDiscovery.scan()}
                    }
                    if showDisplayOutputs{
                        VStack(spacing:5){
                        let screens=NSScreen.screens.filter{$0 != (playerHostWindow?.screen ?? NSScreen.main)}
                        if !airPlayDiscovery.names.isEmpty{
                            OMPScrollView{
                                VStack(spacing:4){
                                    ForEach(airPlayDiscovery.names,id:\.self){name in
                                        let connected=screens.first{screen in screen.localizedName.caseInsensitiveCompare(name) == .orderedSame}
                                        castRouteRow(name,icon:"tv",selected:connected != nil){
                                            if let connected,state.current != nil{if pipActive{pipController.close()};tvOutput.openDisplay(state:state,screen:connected);showCastPicker=false}
                                            else{openSystemRouteChooser(audio:false)}
                                        }.frame(height:40)
                                    }
                                }
                            }.frame(height:CGFloat(min(airPlayDiscovery.names.count,3)*44-4))
                        }else{
                            Text(uiLanguage=="vi" ? (airPlayDiscovery.scanning ? "Đang tìm AirPlay…":"Chưa tìm thấy thiết bị AirPlay"):(airPlayDiscovery.scanning ? "Searching for AirPlay…":"No AirPlay devices found")).font(.caption).foregroundStyle(.secondary)
                        }
                        airPlaySettingsButton(audio:false)
                        if tvOutput.waitingForDisplay{
                            HStack{Text(uiLanguage=="vi" ? "Chờ kết nối TV…":"Waiting for TV…").font(.caption);Spacer();Button(uiLanguage=="vi" ? "Hủy":"Cancel"){tvOutput.cancelDisplayWait()}.font(.caption)}
                        }
                        }.clipped().transition(reduceMotion ? .identity:.opacity.combined(with:.offset(y:-5)))
                    }
                    if state.current?.kind == .music{
                        DisclosureGroup(I18n.text("AirPlay options"),isExpanded:$showAirPlayDetails.animation(reduceMotion ? nil:.easeInOut(duration:0.24))){
                            VStack(spacing:4){
                                castRouteRow(uiLanguage=="vi" ? "Làm mới ảnh bìa":"Refresh artwork",icon:"arrow.clockwise"){state.refreshAirPlayArtwork()}
                                castRouteRow((uiLanguage=="vi" ? "Kiểu ảnh: ":"Artwork: ")+(state.airPlayArtworkMode=="Original NSImage" ? (uiLanguage=="vi" ? "Gốc":"Original"):"Bitmap"),icon:"photo"){state.switchAirPlayArtworkMode()}
                                castRouteRow(uiLanguage=="vi" ? "Sao chép chẩn đoán":"Copy diagnostics",icon:"doc.on.doc"){state.copyAirPlayDiagnostics()}
                                Button(uiLanguage=="vi" ? "Hướng dẫn kết nối âm thanh":"Audio connection guide"){openSystemRouteChooser(audio:true,showGuide:true)}.font(.caption)
                                Button(uiLanguage=="vi" ? "Hướng dẫn kết nối màn hình":"Display connection guide"){openSystemRouteChooser(audio:false,showGuide:true)}.font(.caption)
                            }.padding(.top,5).transition(reduceMotion ? .identity:.opacity)
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
                if state.current != nil || tvOutput.windowOpen || !tvOutput.code.isEmpty || !tvOutput.address.isEmpty{
                    Divider()
                    Text(I18n.text("Player on TV")).font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                    if tvOutput.windowOpen{
                        castRouteRow(I18n.text("Close TV display"),icon:"tv.slash"){tvOutput.closeDisplay()}
                    }else{
                        let screens=NSScreen.screens.filter{$0 != (playerHostWindow?.screen ?? NSScreen.main)}
                        ForEach(screens,id:\.self){screen in
                            castRouteRow((uiLanguage=="vi" ? "Phát trên ":"Play on ")+screen.localizedName,icon:"tv"){if pipActive{pipController.close()};tvOutput.openDisplay(state:state,screen:screen);showCastPicker=false}
                        }
                    }
                    if tvOutput.address.isEmpty && tvOutput.code.isEmpty{
                        castRouteRow(I18n.text("TV Receiver over LAN"),icon:"wifi"){tvOutput.startLAN(state:state)}
                    }else{
                        VStack(alignment:.leading,spacing:5){
                            Text(tvOutput.address.isEmpty ? tvOutput.status:tvOutput.address).font(.caption.monospaced()).textSelection(.enabled)
                            if !tvOutput.code.isEmpty{Text(tvOutput.code).font(.system(size:24,weight:.semibold,design:.monospaced)).textSelection(.enabled)}
                            Text(uiLanguage=="vi" ? "Lưu địa chỉ trên TV. Mã giữ nguyên khi mở lại; đổi mã để thu hồi kết nối cũ. Chỉ dùng mạng Wi-Fi tin cậy.":"Bookmark this address on TV. The code is retained; change it to revoke old connections. Use a trusted Wi-Fi network only.").font(.caption).foregroundStyle(.secondary)
                            HStack{
                                Button(uiLanguage=="vi" ? "Ngắt kết nối":"Disconnect"){tvOutput.disconnectLAN()}
                                Spacer()
                                Button(uiLanguage=="vi" ? "Đổi mã":"New code"){tvOutput.renewLANCode(state:state)}
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if tvOutput.address.isEmpty && tvOutput.code.isEmpty && !tvOutput.status.isEmpty{Text(tvOutput.status).font(.caption).foregroundStyle(.secondary)}
                    if tvOutput.windowOpen || !tvOutput.address.isEmpty{
                        HStack{
                            Text(I18n.text("TV lyric offset")).font(.caption)
                            Button("−"){tvOutput.offset=max(-10,tvOutput.offset-0.25)}
                            Text(String(format:"%+.2fs",tvOutput.offset)).monospacedDigit().font(.caption)
                            Button("+"){tvOutput.offset=min(10,tvOutput.offset+0.25)}
                            Button("0"){tvOutput.offset=0}
                        }
                    }
                }

            }.padding(14).frame(width:320).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)
                .environment(\.colorScheme,themeScheme)
        }
    }
    var fullscreenToolbarContent:some View{
        let buttonScale=fullscreenToolbarScale(photo:false)
        return VStack(spacing:7+max(0,transportHeightPreference(true)-1)*18){
            OMPTransportTimeline(clock:state.playbackClock,duration:state.duration,canSeek:state.canSeek,accent:accent,spacing:8,seek:{wakeFullscreen();state.seek($0)})
                .font(.caption).foregroundStyle(.white)
            HStack(spacing:6){
                transportIcon("backward.end.fill","Previous",action:state.previous)
                transportIcon(state.playing ? "pause.fill":"play.fill","Play / Pause",action:state.toggle)
                transportIcon("stop.fill","Stop",action:state.stop)
                transportIcon("forward.end.fill","Next",action:state.next)
                transportModeIcon(state.repeatMode.symbol,state.repeatMode.label,active:state.repeatMode != .off,action:state.cycleRepeat)
                Text(trackName).font(.caption.weight(.medium)).lineLimit(1)
                Spacer(minLength:8)
                OMPWindowedVolumeControl(state:state,accent:accent,effectsEnabled:effectsEnabled,muteTitle:I18n.text("Mute"))
                    .equatable().frame(width:OMPWindowedVolumeControl.preferredWidth(scale:buttonScale))
                castButton(fullscreen:true)
                tvShortcutButton
                sleepTimerButton(location:1)
                videoSizingMenu(fullscreen:true)
                if state.current?.kind == .video{subtitleCCMenu(fullscreen:true)}
                transportIcon("arrow.down.right.and.arrow.up.left","Exit video fullscreen",action:leaveVideoFullscreen)
            }.foregroundStyle(.white)
        }.environment(\.ompTransportButtonScale,buttonScale).padding(.horizontal,12).padding(.vertical,12+max(0,transportHeightPreference(true)-1)*18)
        .background(Color.black.opacity(0.78),in:RoundedRectangle(cornerRadius:14))
        .padding(.horizontal,24).padding(.bottom,20)
    }
    var fullscreenToolbar:some View{
        // The mouse task lives on videoPanel, outside this gate. Avoid
        // building the hidden timeline and sliders during the window resize,
        // but always provide anchors for active fullscreen popovers.
        let mount=videoTransportPhase != .dormant || Self.eagerVideoTransport ||
            showVideoSizing || showTransportCC || showCastPicker || showSleepTimer
        return ZStack(alignment:.bottom){
            if mount{fullscreenToolbarContent.transition(.identity)}
        }
        .opacity(fullscreenControls ? 1:0)
        .allowsHitTesting(fullscreenControls)
        .accessibilityHidden(!fullscreenControls)
        .offset(y:fullscreenControls ? 0:8)
        .animation(reduceMotion ? nil:.easeOut(duration:0.18),value:fullscreenControls)
        .onHover{inside in fullscreenHover=inside;if inside{wakeFullscreen()}}
    }
    func enterPiP(automatic:Bool=false){
        guard isVideo,!state.casting,!pipActive,!pipController.active,!state.videoHostAway,!contentFullscreen,state.videoHost?.window != nil else{return}
        if automatic && pipSwipeHidden{return}
        if !automatic{pipSwipeHidden=false}
        cancelMediaSwipe()
        state.videoHost?.setViewportTransform(OMPViewportTransform())
        let started=pipController.open(state:state,window:playerHostWindow,onSwipe:{up in
            guard pipActive else{return}
            if up{
                pipSwipeHidden=false
                pipController.close(returnToMain:true)
                changeSection("queue")
            }else{
                pipSwipeHidden=true
                pipController.close(returnToMain:false)
            }
        },onClose:{
            pipClosedAt=Date();pipActive=false;pipAutomatic=false
            if isVideo{expandedPlayer=true}
            applyAlwaysOnTop()
        })
        if started{
            pipActive=true;pipAutomatic=automatic
            playerHostWindow?.level = .normal
        }
    }
    func togglePiP(){if pipActive{pipController.close(returnToMain:true)}else{enterPiP()}}
}
