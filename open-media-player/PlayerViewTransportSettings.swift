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
    var displayPanel: some View {
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("presentation:displayPanelBuild",phase)}
                    return ZStack {
                        if !musicBackdropActive{dark}
                        if let photo=state.photo {
                            if state.slideshowRunning{slideshowBackground}
                            else if photoFullscreen{Color.black}
                            swipePage{
                            GeometryReader{viewportGeometry in
                            OMPMediaViewportReader(model:state.viewportState){shared in
                            ZStack{
                                if state.slideshowRunning{
                                    OMPNativeSlideshowStage(
                                        stepSerial:state.slideshowStepSerial,
                                        slideID:state.current?.id ?? "",
                                        primary:photo,
                                        companion:state.slideshowCompanion,
                                        effect:state.slideshowCurrentEffect,
                                        transitionDuration:LibraryTools.slideshowTransitionDuration(slideshowEffectDuration,interval:slideshowSeconds),
                                        slideInterval:slideshowSeconds,
                                        cornerRadius:CGFloat(slideshowCornerRadius),
                                        inset:12,
                                        animate:!systemReduceMotion && !swipeSession.active && !swipeHasOutgoing
                                    )
                                }else{
                                    Image(nsImage:photo).resizable().scaledToFit()
                                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
                                        .padding(photoFullscreen ? 0:12)
                                }
                            }.frame(width:viewportGeometry.size.width,height:viewportGeometry.size.height)
                            .scaleEffect(photoViewportScale(viewportGeometry.size,viewport:shared.transform))
                            .rotationEffect(.degrees(shared.transform.degrees))
                            .offset(x:CGFloat(shared.transform.x),y:CGFloat(shared.transform.y))
                            }
                            }.clipped()
                            }
                            .background(OMPViewportGestureProbe(enabled:trackpadGestures,handle:{event,size,anchor in
                                handleViewportGesture(event,size:size,anchor:anchor,photo:true)
                            },fullscreenFallback:photoFullscreen,fullscreenRegion:{_,_ in canSwipePlayerFullscreen},fullscreenSwipe:swipePlayerFullscreen).allowsHitTesting(false))
                            .contentShape(Rectangle())
                            .background(OMPPhotoContextMenuProbe(provider:makeViewedPhotoMenu).allowsHitTesting(false))
                            .background(mouseMediaProbe(photo:true))
                            if photoFullscreen{photoControlOverlay}
                            photoFilmstripOverlay
                        }
                        else if state.current?.kind == .music {
                            GeometryReader{musicViewport in
                                playingPanel()
                                    .overlay(alignment:.bottom){if musicFullscreen{musicControlOverlay(size:musicViewport.size)}}
                            }
                        }
                        else if state.current?.kind == .photos { Text(I18n.text("Unable to open this photo")).foregroundStyle(.secondary) }
                        else if isVideo {videoPanel}
                        else if state.current != nil {NativeVideo(state:state,sizingMode:videoSizing,menuProvider:makeViewedVideoMenu)}
                        else if section == "home" { homePanel }
                        else {
                            VStack(spacing:16) {
                                ZStack { RoundedRectangle(cornerRadius:24).fill(accent.opacity(0.15)); Image(systemName:"play.fill").font(.system(size:31)).foregroundStyle(accent) }.frame(width:80,height:80)
                                Text(I18n.text("Ready to play.")).font(.system(size:30,weight:.semibold))
                                Text(I18n.text("Your media, without the clutter.")).foregroundStyle(.secondary)
                                HStack(spacing:10) {
                                    Button(I18n.text("Open media")){state.openFiles()}.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent)
                                    Button(I18n.text("Open URL")){showURL=true;playerHostWindow?.ompRaiseUtility("network-stream")}.buttonStyle(OMPSidebarActionStyle())
                                }.controlSize(.large)
                            }
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped().onDrop(of:[UTType.fileURL],isTargeted:nil) { providers in
                        for provider in providers { _ = provider.loadObject(ofClass: URL.self) { value,_ in if let value { DispatchQueue.main.async { state.add([value]) } } } }
                        return !providers.isEmpty
                    }
    }

    func playbackControls(height:CGFloat,scale:CGFloat=1)->some View {
        let s=max(0.1,scale.isFinite ? scale:1)
        let scaledHeight=height*s
        let innerHeight=max(82*s,scaledHeight-16*s)
        let topRowHeight=48*s
        let bottomRowHeight=32*s
        // Reserve explicit vertical layout padding rather than .offset(y:) so
        // real button frames and hit targets match visual pixels and never
        // overlap the timeline/volume rows across resize, fullscreen or scaling.
        let remaining=max(0,innerHeight-(topRowHeight+bottomRowHeight))
        let rowGap=remaining/3
        let topShift=min(10*s,max(0,remaining>2*s ? min(rowGap*0.82,remaining-2*s-rowGap):0))
        let betweenGap=max(2*s,rowGap-topShift)
        let titleGap=(4+min(4,max(0,height-106)*0.05))*s
        // The top action row varies by media type and TV availability; the
        // volume control must keep the same logical width and trailing edge.
        let volumeControlWidth=OMPWindowedVolumeControl.preferredWidth(scale:s)
        return HStack(spacing:12*s){
            HStack(spacing:9*s){
                clickableTransportArtwork(48*s)
                VStack(alignment:.leading,spacing:titleGap){
                    Text(trackName).font(.system(size:12*s,weight:.semibold)).lineLimit(state.current?.kind == .streams ? 2:1).help(trackName)
                    if state.current?.kind != .streams,!state.artist.isEmpty{
                        Text(state.artist).font(.system(size:10*s)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let item=state.current{transportIcon(state.favorites.contains(item.id) ? "heart.fill":"heart","Favorites"){state.toggleFavorite(item)}}
            }.frame(minWidth:120*s,idealWidth:180*s,maxWidth:210*s,alignment:.leading)
            let photoOnly=state.current?.kind == .photos && state.photoMusic == nil
            let mediaTransportButtons=HStack(spacing:5*s){
                transportModeIcon("shuffle",state.shuffle ? "Shuffle on":"Shuffle off",active:state.shuffle){state.shuffle.toggle()}
                transportIcon("backward.end.fill","Previous",action:state.previous)
                Button(action:{if state.current?.kind == .photos{slideshowAction()}else{state.toggle()}}){Image(systemName:state.slideshowRunning ? "stop.fill":state.playing ? "pause.fill":"play.fill").font(.system(size:20*s,weight:.semibold)).foregroundStyle(.white).frame(width:48*s,height:48*s).background(LinearGradient(colors:[accent,accent.opacity(0.55)],startPoint:.top,endPoint:.bottom),in:Circle()).contentShape(Circle())}.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(I18n.text("Play / Pause"))
                transportIcon("forward.end.fill","Next",action:state.next)
                transportModeIcon(state.repeatMode.symbol,state.repeatMode.label,active:state.repeatMode != .off,action:state.cycleRepeat)
            }
            if photoOnly{
                ZStack{
                    mediaTransportButtons.frame(height:topRowHeight)
                    VStack(spacing:0){
                        Spacer(minLength:0)
                        HStack(spacing:5*s){
                            Spacer(minLength:0)
                            if !photoPositionLabel.isEmpty{Text(photoPositionLabel).monospacedDigit()}
                            Spacer(minLength:0)
                        }.font(.system(size:10*s)).foregroundStyle(.secondary).frame(height:14*s).ompLayoutProbe("timeline")
                    }.allowsHitTesting(false)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                VStack(spacing:betweenGap){
                    mediaTransportButtons.frame(height:topRowHeight).padding(.top,topShift)
                    Group{
                        if state.current?.kind == .photos{
                            HStack(spacing:5*s){
                                if let song=state.photoMusic{
                                    photoMusicMiniTransport(scale:s)
                                    Text(state.songDisplay(song)).lineLimit(1)
                                    Slider(value:Binding(get:{min(state.photoMusicElapsed,max(1,state.photoMusicDuration))},set:{state.seekPhotoMusic($0)}),in:0...max(1,state.photoMusicDuration)).tint(accent).disabled(state.photoMusicDuration<=0)
                                }else{Spacer(minLength:0)}
                                Text(photoPositionLabel).monospacedDigit()
                            }.frame(height:20*s)
                        }else{
                            OMPWindowedTransportTimeline(state:state,duration:state.duration,canSeek:state.canSeek,accent:accent,music:state.current?.kind == .music).equatable()
                        }
                    }.font(.system(size:10*s)).foregroundStyle(.secondary).frame(height:bottomRowHeight).ompLayoutProbe("timeline")
                }.frame(maxWidth:.infinity)
            }
            VStack(spacing:betweenGap){
                HStack(spacing:2*s){
                    if state.current?.kind == .photos{
                        transportIcon(state.slideshowRunning ? "stop.fill":"play.rectangle",state.slideshowRunning ? "Stop slideshow":"Slideshow",action:slideshowAction)
                        photoMusicMenu
                    }
                    if isVideo{
                        if state.current?.kind == .video{subtitleCCMenu()}
                        videoSizingMenu()
                        transportIcon(pipActive ? "pip.exit":"pip.enter","Picture in picture",action:togglePiP).foregroundStyle(pipActive ? accent:Color.primary)
                    }
                    if state.current != nil{castButton();tvShortcutButton}
                    sleepTimerButton()
                    transportIcon("ellipsis.circle","Options"){showTransportOptions.toggle()}
                        .popover(isPresented:$showTransportOptions,arrowEdge:.bottom){
                            VStack(alignment:.leading,spacing:5){
                                transportPopoverRow("Stop"){showTransportOptions=false;state.stop()}
                                Toggle(I18n.text("Always on top"),isOn:$alwaysOnTop)
                                if isVideo{
                                    transportPopoverRow(pipActive ? "Return to player":"Picture in picture"){showTransportOptions=false;togglePiP()}
                                    Toggle(I18n.text("Auto picture in picture"),isOn:$autoPiP)
                                }
                                if let item=state.current,LibraryTools.canPinStartupVideo(item){
                                    Toggle(I18n.text("Play this video at startup"),isOn:Binding(get:{state.startupVideo?.id==item.id},set:{enabled in state.setStartupVideo(enabled ? item:nil)}))
                                }
                                if state.current?.kind == .photos{
                                    Toggle(I18n.text("Pair portrait photos"),isOn:$slideshowPairPortraits)
                                }
                                if isVideo || state.current?.kind == .photos || state.current?.kind == .music{
                                    Toggle(I18n.text("Trackpad gestures"),isOn:$trackpadGestures)
                                    Toggle(I18n.text("Two-finger swipe to change media"),isOn:$horizontalMediaSwipe)
                                }
                                if isVideo || state.current?.kind == .photos{
                                    transportPopoverRow("Rotate left"){rotationSession.reset();var next=mediaViewport;next.rotate(-90);next.x=0;next.y=0;mediaViewport=next;showTransportOptions=false}
                                    transportPopoverRow("Rotate right"){rotationSession.reset();var next=mediaViewport;next.rotate(90);next.x=0;next.y=0;mediaViewport=next;showTransportOptions=false}
                                    transportPopoverRow("Reset view"){resetMediaViewport();showTransportOptions=false}
                                }
                                Divider()
                                if state.current?.kind == .music{
                                    OMPMusicPresentationReader{_,binding in Toggle(I18n.text("Lyrics"),isOn:binding.showLyrics)}
                                    Toggle(I18n.text("Expand lyrics"),isOn:$expandedLyrics)
                                    HStack{
                                        Text(I18n.text("Lyrics timing"))
                                        Spacer()
                                        Button("− 0.5s"){state.adjustLyricTiming(-0.5)}
                                        Button("+ 0.5s"){state.adjustLyricTiming(0.5)}
                                    }
                                    HStack{Text(String(format:"%+.1f s",state.lyricOffset)).monospacedDigit().foregroundStyle(.secondary);Spacer();Button(I18n.text("Reset")){state.adjustLyricTiming(0,reset:true)}}
                                    Divider()
                                }
                                if state.current?.kind == .video{transportPopoverRow("Subtitles"){showTransportOptions=false;showSubtitles=true;playerHostWindow?.ompRaiseUtility("subtitles")}}
                                Picker(I18n.text("Speed"),selection:$state.speed){ForEach([Float(0.5),0.75,1,1.25,1.5,2],id:\.self){Text(String(format:"%g×",$0)).tag($0)}}
                                transportPopoverRow("Audio output settings"){showTransportOptions=false;if let url=URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension"){NSWorkspace.shared.open(url)}}
                            }.padding(12).frame(width:260).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)
                        }
                    if state.current != nil && !musicFullscreen{transportIcon(expandedPlayer ? "rectangle.split.1x2":"rectangle",expandedPlayer ? "Show media list":"Expand player"){if expandedPlayer{returnToLibrary()}else{rememberLibraryReturn();expandedPlayer=true}}}
                    let transportFullscreenActive=(!browsing && state.current != nil) ? contentFullscreen:anyFullscreen
                    transportIcon(transportFullscreenActive ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right",transportFullscreenActive ? "Exit fullscreen":"Fullscreen",action:toggleFullscreen)
                }.frame(height:topRowHeight).padding(.top,topShift)
                OMPWindowedVolumeControl(state:state,accent:accent,effectsEnabled:effectsEnabled,muteTitle:I18n.text("Mute"))
                    .equatable().environment(\.ompTransportButtonScale,min(s,bottomRowHeight/34))
                    .frame(width:volumeControlWidth,height:bottomRowHeight)
                    .frame(maxWidth:.infinity,alignment:.trailing)
            }.frame(width:((state.current?.kind == .photos ? 267:(isVideo ? 288:174))+(hasTVShortcut ? 36:0))*s)
        }.padding(.horizontal,12*s).frame(height:innerHeight).ompLayoutProbe("transportContent")
            .background{
                // A separate hit target BEHIND the actual buttons, menus and
                // sliders. Never attach a simultaneous tap to the whole bar:
                // seeking, volume and playback controls must keep their actions.
                if (browsing || musicFullscreen) && state.current != nil{
                    Button(action:reopenNowPlayingFromTransport){
                        RoundedRectangle(cornerRadius:14*s).fill(panel.opacity(musicBackdropActive ? 0.40:0.87))
                            .contentShape(RoundedRectangle(cornerRadius:14*s))
                    }.buttonStyle(.plain).accessibilityLabel(I18n.text("Now playing"))
                }else{
                    RoundedRectangle(cornerRadius:14*s).fill(panel.opacity(musicBackdropActive ? 0.40:0.87))
                }
            }
            .overlay(RoundedRectangle(cornerRadius:14*s).strokeBorder(Color.primary.opacity(0.075),lineWidth:1).allowsHitTesting(false)).padding(8*s)
    }

    func refreshLoginItem(){
        let query=loginItemStatusQuery
        query.generation &+= 1
        let generation=query.generation
        guard #available(macOS 13.0,*),installed else{
            query.update(enabled:false,approval:false)
            return
        }
        OMPLoginItemStatus.queue.async{
            let status=SMAppService.mainApp.status
            let enabled=status == .enabled
            let approval=status == .requiresApproval
            DispatchQueue.main.async{
                guard query.generation==generation else{return}
                query.update(enabled:enabled,approval:approval)
            }
        }
    }
    func setLoginItem(_ enabled:Bool){
        guard #available(macOS 13.0,*),installed else{return}
        loginItemStatusQuery.setError("")
        do{
            let service=SMAppService.mainApp
            if enabled{
                if service.status == .requiresApproval{SMAppService.openSystemSettingsLoginItems()}
                else if service.status != .enabled{try service.register()}
            }else if service.status == .enabled || service.status == .requiresApproval{
                try service.unregister()
            }
        }catch{loginItemStatusQuery.setError(error.localizedDescription)}
        refreshLoginItem()
    }
    func applyAlwaysOnTop(_ window:NSWindow?=nil){
        guard let target=window ?? playerHostWindow,!pipActive,!contentFullscreen,!target.styleMask.contains(.fullScreen) else{return}
        let level:NSWindow.Level=alwaysOnTop ? .floating:.normal
        if target.level != level{target.level=level}
        target.ompSyncUtilityLevels()
    }
    var loginAndWindowOptions:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        return VStack(alignment:.leading,spacing:0){
            OMPLoginItemStatusHost(status:loginItemStatusQuery){snapshot in
                VStack(alignment:.leading,spacing:0){
            settingsToggle("Open at login","Launch Open Media Player after signing in to macOS.",value:Binding(get:{loginItemStatusQuery.snapshot.enabled},set:setLoginItem),strings:strings)
                .disabled(!installed)
            if !installed{
                Text(strings.text("Install the app in Applications to enable launch at login. Temporary builds are removed on exit.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if snapshot.approval{
                settingsAction{Button(strings.text("Approve in Login Items")){
                    if #available(macOS 13.0,*){SMAppService.openSystemSettingsLoginItems()}
                }}.padding(.bottom,8)
            }
            if !snapshot.error.isEmpty{Text(snapshot.error).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            Divider()
            settingsToggle("Hide window at login","Start in the background when opened automatically at login.",value:$hideWindowAtLogin,strings:strings)
                .disabled(!installed || !snapshot.enabled)
                }
            }
            Divider()
            settingsToggle("Always on top","Keep the player above other normal windows.",value:$alwaysOnTop,strings:strings)
        }
    }
    var settingsPage:String{
        get{settingsPageSelection.page}
        nonmutating set{
            if settingsPageSelection.page != newValue{settingsPageSelection.page=newValue}
        }
    }
    var updateSettings:some View{
        OMPUpdateSettings(updater:updater,accent:accent,installed:installed,beforeUpdate:{state.saveProgress()})
    }
    func settingsToggle(_ title:String,_ detail:String="",value:Binding<Bool>,strings:I18n.ViewTranslations?=nil)->some View{
        let resolved=strings ?? I18n.viewTranslations(uiLanguage)
        return OMPSettingsToggleRow(title:resolved.text(title),detail:detail.isEmpty ? "":resolved.text(detail),value:value)
    }
    func settingsControl<Control:View>(_ title:String,strings:I18n.ViewTranslations?=nil,@ViewBuilder control:()->Control)->some View{
        // The row shell has one concrete type across all picker/slider variants.
        // Keep controls and bindings live; avoid deep generic row types in page layout.
        let resolved=strings ?? I18n.viewTranslations(uiLanguage)
        return OMPSettingsControlRow(title:resolved.text(title),
            control:AnyView(control().frame(maxWidth:205,alignment:.trailing)))
    }
    func transportSizeSetting(_ label:String,value:Binding<Double>,range:ClosedRange<Double> = 0.7...2.0)->some View{
        let bounded=Binding<Double>(get:{let v=value.wrappedValue;return min(range.upperBound,max(range.lowerBound,v.isFinite ? v:1))},set:{value.wrappedValue=min(range.upperBound,max(range.lowerBound,$0))})
        return VStack(alignment:.leading,spacing:7){
            HStack{
                Text(I18n.text(label)).font(.system(size:13,weight:.medium))
                Spacer()
                Text(String(Int((bounded.wrappedValue*100).rounded()))+"%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value:bounded,in:range,step:0.05).tint(accent).accessibilityLabel(I18n.text(label))
        }
    }
    var transportSizeSettings:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text(I18n.text("Playback control size")).font(.headline)
                Spacer()
                Button(I18n.text("Reset defaults")){windowTransportButtonScale=1;fullscreenTransportButtonScale=1;windowTransportHeightScale=1;fullscreenTransportHeightScale=1}
                    .buttonStyle(OMPSidebarActionStyle(accent:accent))
            }
            transportSizeSetting("Windowed player buttons",value:$windowTransportButtonScale)
            transportSizeSetting("Windowed control bar height",value:$windowTransportHeightScale,range:0.9...2.0)
            Divider()
            transportSizeSetting("Fullscreen player buttons",value:$fullscreenTransportButtonScale)
            transportSizeSetting("Fullscreen control bar height",value:$fullscreenTransportHeightScale,range:0.9...2.0)
            Text(I18n.text("Adjust the two modes independently. Small windows may limit enlargement to keep every control visible."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
    }
    func settingsAction<Control:View>(@ViewBuilder control:()->Control)->some View{
        HStack{Spacer(minLength:0);AnyView(control())}.frame(maxWidth:.infinity,alignment:.trailing).buttonStyle(OMPSidebarActionStyle(accent:accent))
    }
    func refreshDebugText(){
        guard state.debugEnabled else{debugText="";debugCopied=false;return}
        debugText=state.debugReport()+"\nUI: section="+section+" browsing="+String(browsing)+" fullscreen="+String(videoFullscreen)+" swipe="+String(Double(swipeFraction))+" outgoing="+String(swipeHasOutgoing)+" sizing="+videoSizing+" viewport="+String(describing:mediaViewport)
        debugCopied=false
    }
    // Each settings page has its own opaque type. Avoid materializing a single
    // giant nested ConditionalContent metadata tree at sheet creation.
    // The selected page alone is built; the native sheet, scroll and controls
    // retain their original presentation and bindings.
    func settingsPageView(_ page:String)->AnyView{
        switch page{
        case "credits","debug":return AnyView(VStack(alignment:.leading,spacing:14){
            TrisanghyEcosystemCredits(vietnamese:I18n.text("Settings") == "Cài đặt")
            // Keep the legacy debug route for existing diagnostics, but expose
            // it to users only as a section inside Credits.
            if page=="debug"{settingsDebugPage}
            else{DisclosureGroup(I18n.text("Debug")){settingsDebugPage}}
        })
        case "gestures":return AnyView(settingsGesturesPage)
        case "shortcuts":return AnyView(settingsShortcutsPage)
        case "updates":return AnyView(settingsUpdatesPage)
        case "appearance":return AnyView(settingsAppearancePage)
        case "playback":return AnyView(settingsPlaybackPage)
        case "slideshow":return AnyView(settingsSlideshowPage)
        case "subtitles":return AnyView(settingsSubtitlesPage)
        case "metadata":return AnyView(settingsMetadataPage)
        default:return AnyView(settingsGeneralPage)
        }
    }
    @ViewBuilder var settingsDebugPage:some View{
        Text(I18n.text("Debug")).font(.title2.bold())
        settingsToggle("Enable debug logging",value:$state.debugEnabled)
        HStack{
            Button(I18n.text("Refresh log")){refreshDebugText()}
            Button(I18n.text("Copy debug log")){
                refreshDebugText()
                NSPasteboard.general.clearContents()
                debugCopied=NSPasteboard.general.setString(debugText,forType:.string)
            }.buttonStyle(OMPSidebarActionStyle(prominent:true))
            if debugCopied{Text(I18n.text("Copied")).foregroundStyle(.secondary)}
        }.disabled(!state.debugEnabled)
        OMPScrollView([.vertical,.horizontal]){
            Text(debugText).font(.system(size:11,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
        }.frame(height:250).padding(8).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:8))
            .onAppear{refreshDebugText()}
            .onChange(of:state.debugEnabled){_ in refreshDebugText()}
    }
    @ViewBuilder var settingsGesturesPage:some View{
        OMPGestureGuide(accent:accent,trackpadEnabled:$trackpadGestures,horizontalEnabled:$horizontalMediaSwipe)
    }
    @ViewBuilder var settingsShortcutsPage:some View{
        OMPShortcutSettings(data:$shortcutData,vi:uiLanguage=="vi",onRecordingChanged:{settingsShortcutRecording=$0})
    }
    @ViewBuilder var settingsUpdatesPage:some View{
        Text(I18n.text("Updates")).font(.title2.bold())
        updateSettings
    }
    @ViewBuilder var settingsAppearancePage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        Text(strings.text("Appearance")).font(.title2.bold())
        VStack(alignment:.leading,spacing:8){
            settingsControl("Theme",strings:strings){
                Picker(strings.text("Theme"),selection:$theme){ForEach(["Graphite Purple","Midnight Blue","Pure Black","Light Minimal","Forest Green"],id:\.self){Text(strings.text($0)).tag($0)}}.labelsHidden().pickerStyle(.menu)
            }
            Divider()
            settingsToggle("Album artwork background","Use the blurred album cover as the background while playing music.",value:$albumArtworkBackground,strings:strings)
            Divider()
            settingsToggle("Enable all effects","Disable animations and audio fades for immediate controls.",value:$state.effectsEnabled,strings:strings)
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
        transportSizeSettings
    }
    @ViewBuilder var settingsPlaybackPage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        Text(strings.text("Playback")).font(.title2.bold())
        VStack(alignment:.leading,spacing:0){
            settingsToggle("Show last media on startup",value:$state.reopenLastFile,strings:strings)
            Divider()
            settingsToggle("Resume last playback position",value:$state.restoreLastPosition,strings:strings).disabled(!state.reopenLastFile)
            Divider()
            settingsToggle("Play automatically on reopening",value:$state.autoplayRestoredFile,strings:strings).disabled(!state.reopenLastFile)
            Divider()
            settingsToggle("Resume unfinished videos","When opening a video again, continue from its saved position instead of the beginning.",value:$state.resumeUnfinishedVideos,strings:strings)
            Divider()
            settingsToggle("Show quick playback controls",value:$state.quickControls,strings:strings)
            Divider()
            settingsToggle("Combine quick controls into one button","Click once to play or pause, twice for next, or three times for previous.",value:$state.combinedQuickControls,strings:strings).disabled(!state.quickControls)
            Divider()
            settingsToggle("Auto picture in picture","Open a floating video when switching apps.",value:$autoPiP,strings:strings)
            if let pinned=state.startupVideo{
                Divider()
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text(strings.text("Play this video at startup"))
                        Text(pinned.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button(strings.text("Remove startup video")){state.setStartupVideo(nil)}
                }.padding(.vertical,8)
            }
        }.padding(18).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:14))
    }
    @ViewBuilder var settingsSlideshowPage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        Text(strings.text("Slideshow")).font(.title2.bold())
        VStack(alignment:.leading,spacing:10){
            slideshowStartupOptions
            Divider()
            settingsToggle("Start in fullscreen",value:$slideshowFullscreen,strings:strings)
            settingsToggle("Loop slideshow",value:$slideshowRepeat,strings:strings)
            settingsToggle("Shuffle photos",value:$slideshowRandom,strings:strings)
            settingsToggle("Pair portrait photos",value:$slideshowPairPortraits,strings:strings)
            Picker(strings.text("Time per photo"),selection:$slideshowSeconds){
                ForEach([2.0,3,5,8,10,15,30,60],id:\.self){s in Text(strings.text("{0} seconds",String(Int(s)))).tag(s)}
            }
            Divider()
            slideshowMixedOptions
            Divider()
            slideshowEffectOptions
            Divider()
            slideshowAppearanceOptions
        }.toggleStyle(.switch).padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var settingsSubtitlesPage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        let locale=Locale(identifier:uiLanguage)
        Text(strings.text("Subtitles")).font(.title2.bold())
        VStack(alignment:.leading,spacing:8){
            settingsToggle("Automatically find subtitles","Search by video filename when online lookup is enabled.",value:$state.autoFindSubtitles,strings:strings)
            Divider()
            settingsControl("Language",strings:strings){
                Picker(strings.text("Language"),selection:$state.subtitleLanguage){
                    ForEach(["vi","en","zh-cn","ja","ko","th","fr","de","es","ru","id","ms"],id:\.self){code in Text(locale.localizedString(forIdentifier:code) ?? code).tag(code)}
                }.labelsHidden().pickerStyle(.menu)
            }
            Text(strings.text("Public subtitle search needs no API key. Guest limits and available languages depend on the provider.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
        DisclosureGroup(strings.text("Advanced providers"),isExpanded:$advancedProviders){
            VStack(alignment:.leading,spacing:8){
                settingsControl("OpenSubtitles API key",strings:strings){SecureField("",text:$state.subtitleKey).accessibilityLabel(strings.text("OpenSubtitles API key"))}
                settingsControl("OpenSubtitles access token (if required)",strings:strings){SecureField("",text:$state.subtitleToken).accessibilityLabel(strings.text("OpenSubtitles access token (if required)"))}
                settingsControl("SubDL API key",strings:strings){SecureField("",text:$state.subdlKey).accessibilityLabel(strings.text("SubDL API key"))}
                Text(strings.text("Optional. Keys remain in memory for this session.")).font(.caption).foregroundStyle(.secondary)
            }.textFieldStyle(OMPSoftTextFieldStyle()).padding(.top,8)
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var settingsMetadataPage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        Text(strings.text("Artwork & lyrics")).font(.title2.bold())
        VStack(alignment:.leading,spacing:8){
            settingsToggle("Automatically look up media online",value:$state.onlineMetadata,strings:strings)
            settingsToggle("Save music tags into files","When idle, add missing artwork, song information and lyrics to supported local music files without re-encoding audio.",value:$state.embedMusicMetadata,strings:strings)
            Text(strings.text("Only the media title, artist, release year or duration is sent to the selected provider. Local scanning never uploads media. Online lookup is opt-in.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            settingsAction{Button(strings.text("Refresh current media")){if let item=state.current,item.url.isFileURL{state.enrich(item,manual:true)}}}
            DisclosureGroup(strings.text("Advanced providers")){
                settingsControl("TMDB API read access token",strings:strings){SecureField("",text:$state.tmdbKey).accessibilityLabel(strings.text("TMDB API read access token"))}.textFieldStyle(OMPSoftTextFieldStyle())
                Text(strings.text("Optional. Keys remain in memory for this session.")).font(.caption).foregroundStyle(.secondary)
                Text(strings.text("This product uses the TMDB API but is not endorsed or certified by TMDB.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var settingsGeneralPage:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        Text(strings.text("General")).font(.title2.bold())
        // This short, bounded page fits nearly entirely in the sheet. Avoid
        // lazy placement/estimated heights during native sheet attachment.
        VStack(alignment:.leading,spacing:8){
            settingsControl("Interface language",strings:strings){
                Picker(strings.text("Interface language"),selection:$uiLanguage){ForEach(I18n.catalog.enabled,id:\.self){code in Text(I18n.catalog.languages[code] ?? code).tag(code)}}.labelsHidden().pickerStyle(.menu)
            }
            Divider()
            loginAndWindowOptions
            Divider()
            settingsToggle("Auto-refresh library every minute",value:$state.autoRefresh,strings:strings)
            settingsToggle("Avoid display notch",value:$avoidNotch,strings:strings)
            settingsToggle("Show recommendations button","Local Bayesian model. History and preferences stay on this device; no data is shared.",value:$state.showRecommendations,strings:strings)
            Divider()
            settingsAction{Button(strings.text("Make default media player…")){showMetadata=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.4){defaultPrompt=true}}}
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
    }
    func sourceChildren(_ source:OMPStreamSource)->some View{
        VStack(alignment:.leading,spacing:5){
            ForEach(OMPChannelFolders.group(source.entries,alphabetical:true)){group in
                let expanded=openManagedGroups[source.id]?.contains(group.id) ?? false
                HStack{
                    Button{
                        var keys=openManagedGroups[source.id] ?? []
                        if expanded{keys.remove(group.id)}else{keys.insert(group.id)}
                        openManagedGroups[source.id]=keys
                    }label:{HStack{Image(systemName:expanded ? "folder.fill":"folder");Text(groupName(group.id)).lineLimit(1);Text(String(group.entries.count)).font(.caption).foregroundStyle(.secondary);Spacer(minLength:0)}.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())}.buttonStyle(.plain).accessibilityValue(expanded ? Text("Expanded"):Text("Collapsed"))
                    Toggle(groupName(group.id),isOn:Binding(get:{state.groupEnabled(source.id,group.id)},set:{state.setStreamChild(source.id,group.id,$0,group:true);channelGroup="";clearMediaSelection()})).labelsHidden().toggleStyle(.switch).disabled(!state.sourceEnabled(source.id))
                }.padding(5)
                if expanded{
                    LazyVStack(alignment:.leading,spacing:3){
                        ForEach(group.entries){item in
                            HStack{Image(systemName:"tv").foregroundStyle(.secondary);Text(item.name).lineLimit(1);Spacer()
                                Toggle(item.name,isOn:Binding(get:{state.channelEnabled(source.id,item.id)},set:{state.setStreamChild(source.id,item.id,$0,group:false);clearMediaSelection()})).labelsHidden().toggleStyle(.switch)
                            }.padding(5).disabled(!state.sourceEnabled(source.id) || !state.groupEnabled(source.id,group.id))
                        }
                    }.padding(.leading,18)
                }
            }
        }.padding(.leading,18)
    }
    func sourceManagerSheet(close:@escaping ()->Void)->some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text(I18n.text("Manage folders & M3U sources")).font(.title2.bold())
                Spacer()
                Button(I18n.text("Done"),action:close).buttonStyle(OMPSidebarActionStyle(prominent:true))
            }
            OMPScrollView{
                VStack(alignment:.leading,spacing:8){
                    Text(I18n.text("Folders")).font(.headline)
                    ForEach(state.folderPaths,id:\.self){path in
                        OMPFolderRow(state:state,path:path,depth:0,onChange:{if !state.folderVisible(folderFilter)||state.folderHiddenByParent(folderFilter){folderFilter=""};clearMediaSelection()},onRemove:{state.removeFolder(path);if folderFilter==path{folderFilter=""};clearMediaSelection()},accent:accent)
                    }
                    HStack{
                        Button(I18n.text("Add folder"),action:state.chooseFolders)
                        Button(I18n.text("Rescan saved folders"),action:state.rescan).disabled(state.scanning)
                        Spacer()
                    }
                    Divider().padding(.vertical,4)
                    Text(I18n.text("M3U sources")).font(.headline)
                    ForEach(state.streamSources){source in
                        HStack(spacing:8){
                            Button{
                                if openManagedSources.contains(source.id){openManagedSources.remove(source.id)}else{openManagedSources.insert(source.id)}
                            }label:{
                                HStack(spacing:8){
                                    Image(systemName:openManagedSources.contains(source.id) ? "list.bullet.rectangle.fill":"list.bullet.rectangle").foregroundStyle(accent).frame(width:22)
                                    VStack(alignment:.leading,spacing:3){
                                        Text(source.name).font(.system(size:13,weight:.medium)).lineLimit(1)
                                        Text(I18n.text("{0} items",String(source.entries.count))).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength:5)
                                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityValue(openManagedSources.contains(source.id) ? Text("Expanded"):Text("Collapsed"))
                            Toggle(I18n.text("Enable source"),isOn:Binding(get:{state.sourceEnabled(source.id)},set:{enabled in
                                state.setSourceEnabled(source.id,enabled)
                                if !enabled && sourceID==source.id{sourceID="";channelGroup=""}
                                clearMediaSelection()
                            })).labelsHidden().toggleStyle(.switch).help(I18n.text("Enable source"))
                            icon("arrow.clockwise","Refresh source"){state.refreshStreamSource(source)}.disabled(state.importingStream)
                            icon("minus.circle","Remove source"){state.removeStreamSource(source);if sourceID==source.id{sourceID="";channelGroup=""}}.disabled(state.importingStream)
                        }.padding(7).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
                        if openManagedSources.contains(source.id){sourceChildren(source)}
                    }
                    HStack{
                        TextField("https://…",text:$sourceURL).textFieldStyle(OMPSoftTextFieldStyle())
                        Button(I18n.text("Add URL")){state.addURL(sourceURL,playFirst:false)}.disabled(sourceURL.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || state.importingStream)
                        Button(I18n.text("Import M3U file")){state.chooseStreamFiles()}.disabled(state.importingStream)
                    }
                    if state.importingStream{ProgressView().controlSize(.small)}
                    Text(I18n.text("Disabled sources keep their channels and settings.")).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(20).frame(width:620,height:470)
    }
    // Refresh only for settings inputs, never playback-clock or hover changes.
    var settingsHostKey:[AnyHashable]{
        var key:[AnyHashable]=[AnyHashable(theme),AnyHashable(uiLanguage),AnyHashable(settingsShortcutRecording),
            AnyHashable(installed),AnyHashable(alwaysOnTop),AnyHashable(hideWindowAtLogin),AnyHashable(avoidNotch),
            AnyHashable(state.autoRefresh),AnyHashable(state.showRecommendations),AnyHashable(state.effectsEnabled),
            AnyHashable(state.reopenLastFile),AnyHashable(state.restoreLastPosition),AnyHashable(state.autoplayRestoredFile),
            AnyHashable(state.resumeUnfinishedVideos),AnyHashable(state.quickControls),AnyHashable(state.combinedQuickControls),
            AnyHashable(autoPiP),AnyHashable(state.startupVideo?.id ?? ""),
            AnyHashable(trackpadGestures),AnyHashable(horizontalMediaSwipe),AnyHashable(shortcutData),
            AnyHashable(windowTransportButtonScale),AnyHashable(fullscreenTransportButtonScale),
            AnyHashable(windowTransportHeightScale),AnyHashable(fullscreenTransportHeightScale)]
        key += [AnyHashable(albumArtworkBackground),AnyHashable(musicBackdropActive),AnyHashable(photoFullscreen),AnyHashable(videoFullscreen)]
        key += [AnyHashable(slideshowAutoStart),AnyHashable(slideshowStartupSource),AnyHashable(slideshowFullscreen),
            AnyHashable(slideshowRepeat),AnyHashable(slideshowRandom),AnyHashable(slideshowPairPortraits),
            AnyHashable(slideshowSeconds),AnyHashable(preferredSlideshowEffect),AnyHashable(slideshowEffectDuration),
            AnyHashable(slideshowCornerRadius),AnyHashable(slideshowBackgroundHue),
            AnyHashable(slideshowBackgroundSaturation),AnyHashable(slideshowBackgroundBrightness)]
        key += [AnyHashable(state.autoFindSubtitles),AnyHashable(state.subtitleLanguage),AnyHashable(advancedProviders),
            AnyHashable(state.onlineMetadata),AnyHashable(state.embedMusicMetadata),AnyHashable(state.debugEnabled),
            AnyHashable(debugCopied),AnyHashable(debugText)]
        return key
    }
    var settingsHeader:some View{
        let strings=I18n.viewTranslations(uiLanguage)
        return HStack{
            HStack{
                Image(systemName:"gearshape").font(.title2).foregroundStyle(accent)
                Text(strings.text("Settings")).font(.title2.bold())
                Spacer(minLength:8)
            }.frame(maxHeight:.infinity)
            Button(strings.text("Done")){showMetadata=false}.buttonStyle(OMPSidebarActionStyle(prominent:true)).keyboardShortcut(.cancelAction)
        }.padding(.horizontal,18)
            .frame(height:56,alignment:.center)
    }
}
