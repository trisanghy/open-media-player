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
    var settingsNavigation:some View{
        OMPScrollView(showsIndicators:false){
            OMPSettingsSidebar(selection:settingsPageSelection,accent:accent,language:uiLanguage)
        }.frame(width:206).background(Color.primary.opacity(0.035))
    }
    var settingsContent:some View{
        OMPScrollView{
            OMPSettingsPageHost(selection:settingsPageSelection){page in settingsPageView(page)}
        }
    }
    var metadataSheet:some View{
        Group{
            if #available(macOS 13.0,*),OMPSettingsLayoutEngine.fixed,libraryLayoutDirection == .leftToRight{
                OMPSettingsFixedLayout{
                    settingsHeader
                    Rectangle().fill(Color(nsColor:.separatorColor)).frame(height:1)
                    settingsNavigation
                    Rectangle().fill(Color(nsColor:.separatorColor)).frame(width:1)
                    settingsContent
                }
            }else{
                VStack(spacing:0){
                    settingsHeader
                    Divider()
                    HStack(spacing:0){
                        settingsNavigation
                        Divider()
                        settingsContent
                    }
                }
            }
        }.frame(width:760,height:500)
            .background{
                // Share the player's cached cover texture, tint and palette.
                // A mounted settings window follows the same backdrop mode.
                if photoFullscreen || videoFullscreen{
                    Color.black.ignoresSafeArea()
                }else{
                    OMPSharedNativeBackdrop(model:state.coverState,theme:theme,music:musicBackdropActive,utility:true)
                        .equatable().ignoresSafeArea()
                }
            }
            .foregroundStyle(Color.primary)
            .buttonStyle(OMPSidebarActionStyle(accent:accent))
            .accentColor(accent)
            .tint(accent)
            .environment(\.colorScheme,themeScheme)
    }

    func pickSubtitleFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["srt","ass","vtt","ssa","sub"].compactMap { UTType(filenameExtension:$0) }
        if panel.runModal() == .OK, let url = panel.url { state.attachSubtitle(url) }
    }
    var subtitleToolbar: some View {
        HStack {
            Picker(I18n.text("Language"),selection:$state.subtitleLanguage) {
                ForEach(["vi","en","zh-cn","ja","ko","th","fr","de","es","ru","id","ms"],id:\.self) { code in
                    Text(Locale(identifier:uiLanguage).localizedString(forIdentifier:code) ?? code).tag(code)
                }
            }
            Button(I18n.text("Find versions")){if !state.onlineMetadata{state.onlineMetadata=true};state.searchSubtitles(query:subtitleQuery)}
            Button(I18n.text("Import subtitles"),action:pickSubtitleFile)
            Button(I18n.text("Off"),action:state.disableSubtitles)
        }
    }
    func subtitleRow(_ choice: SubtitleChoice) -> some View {
        let details = [choice.language,choice.release,I18n.text("{0} downloads",String(choice.downloads)),choice.hearingImpaired ? "SDH":""].filter { !$0.isEmpty }.joined(separator:" · ")
        return HStack {
            VStack(alignment:.leading) {
                Text(choice.name).lineLimit(2)
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button(I18n.text("Use")) { state.downloadSubtitle(choice) }
        }
    }
    var subtitleSheet: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(I18n.text("Subtitles")).font(.title2.bold())
            TextField(I18n.text("Search subtitles by title"),text:$subtitleQuery).textFieldStyle(OMPSoftTextFieldStyle()).onSubmit{if !state.onlineMetadata{state.onlineMetadata=true};state.searchSubtitles(query:subtitleQuery)}
            subtitleToolbar
            Button(action:copySubtitleAIPrompt){Label(I18n.text(copiedSubtitlePrompt ? "Prompt copied":"Copy AI subtitle prompt"),systemImage:copiedSubtitlePrompt ? "checkmark":"sparkles")}
            if copiedSubtitlePrompt{Text((uiLanguage == "vi" ? "Dán prompt vào AI để tìm trên Internet; chỉ tải tệp gốc nếu tìm không thành công. Sau đó nhập kết quả." : "Paste the prompt into your AI to search online; attach the original only if searching fails, then import the result.")).font(.caption).foregroundStyle(.secondary)}
            OMPMetadataStatusLabel(model:state.metadataStatusModel,language:uiLanguage)
            DisclosureGroup(I18n.text("Subtitle appearance")){ccAppearanceOptions}
            Menu(I18n.text("Subtitle tracks")){
                Button(I18n.text("Off"),action:state.disableSubtitles)
                ForEach(Array(zip(state.player.videoSubTitlesIndexes as? [NSNumber] ?? [],state.player.videoSubTitlesNames as? [String] ?? [])).filter{$0.0.intValue>=0},id:\.0){track in
                    Button(track.1){state.player.currentVideoSubTitleIndex=track.0.int32Value;state.selectedSubtitle=track.1}
                }
            }
            if !state.localSubtitles.isEmpty { Text(I18n.text("Local versions")).font(.headline) }
            ForEach(state.localSubtitles,id:\.self) { url in
                Button(url.lastPathComponent) { state.attachSubtitle(url) }
            }
            List(state.subtitleChoices) { choice in subtitleRow(choice) }.frame(minHeight:220).ompThinNativeScrollIndicator()
            HStack {
                Text(state.selectedSubtitle).font(.caption).lineLimit(1)
                Spacer()
                Button(I18n.text("Done")) { showSubtitles = false }
            }
        }.padding(22).frame(minWidth:620,minHeight:400)
        .onAppear{subtitleQuery="";copiedSubtitlePrompt=false;if state.onlineMetadata && state.subtitleChoices.isEmpty && state.localSubtitles.isEmpty{state.searchSubtitles()}}
    }

    func refreshRecommendations(rotate:Bool=false){
        if rotate{recommendationExcluded.formUnion(recommendationRows.map(\.id))}else{recommendationExcluded=[]}
        recommendationRows=state.recommendedMedia(kind:recommendationKind,excluding:recommendationExcluded)
        if recommendationRows.isEmpty && !recommendationExcluded.isEmpty{
            recommendationExcluded=[];recommendationRows=state.recommendedMedia(kind:recommendationKind)
        }
    }
    var recommendationsPanel:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label(I18n.text("What to watch today?"),systemImage:"sparkles").font(.headline)
                Spacer()
                Button{refreshRecommendations(rotate:true)}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.plain).help(I18n.text("More recommendations"))
            }
            Label(I18n.text("Local Bayesian model. History and preferences stay on this device; no data is shared."),systemImage:"lock.shield")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:4){
                ForEach(["all","video","music","photos","streams"],id:\.self){key in
                    let kind=MediaKind(rawValue:key)
                    Button{recommendationKind=kind;refreshRecommendations()}label:{
                        Text(I18n.text(kind?.label ?? "All media")).font(.caption).lineLimit(1).padding(5)
                            .background(recommendationKind==kind ? accent.opacity(0.20):Color.clear,in:RoundedRectangle(cornerRadius:6))
                    }.buttonStyle(.plain)
                }
            }
            if recommendationRows.isEmpty{
                Text(I18n.text("No recommendations yet. Add media to your library.")).font(.caption).foregroundStyle(.secondary).padding(.vertical,16)
            }else{
                OMPScrollView{
                    VStack(spacing:4){
                        ForEach(recommendationRows){item in
                            Button{
                                showRecommendationsPanel=false
                                rememberLibraryReturn()
                                state.select(item,context:recommendationRows.filter{$0.kind==item.kind})
                                query="";clearMediaSelection();expandedPlayer=true;section="queue";mediaFilter="all";folderFilter=""
                            }label:{
                                HStack(spacing:10){
                                    Image(systemName:item.kind.icon).foregroundStyle(accent).frame(width:34,height:34).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:7))
                                    VStack(alignment:.leading,spacing:3){
                                        Text(state.mediaDisplay(item)).lineLimit(1)
                                        Text(I18n.text(state.favorites.contains(item.id) ? "Favorites":item.kind.label)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength:4)
                                    Image(systemName:"play.circle").foregroundStyle(accent)
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                        }
                    }
                }.frame(maxHeight:380)
            }
        }.padding(14).frame(width:390)
    }
    func recommendationButton(compact:Bool)->some View{
        Button{
            recommendationKind=nil;refreshRecommendations();showRecommendationsPanel.toggle()
        }label:{
            HStack(spacing:5){
                Image(systemName:"sparkles")
                Text(I18n.text("What to watch today?")).lineLimit(1).font(compact ? .caption:.body)
            }.padding(.horizontal,8).frame(height:32).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(I18n.text("What to watch today?"))
            .accessibilityLabel(I18n.text("What to watch today?"))
            .popover(isPresented:$showRecommendationsPanel,arrowEdge:.bottom){recommendationsPanel.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)}
    }
    func header(compact:Bool)->some View {
        let startup=state.startupBuildBegin("startup_graph_header_build_ms")
        defer{state.startupBuildEnd("startup_graph_header_build_ms",startup)}
        let _=state.recordStartupElapsed("startup_header_elapsed_ms")
        return HStack(spacing:8) {
            HStack(spacing:6){Image(systemName:"magnifyingglass").foregroundStyle(.secondary);OMPMouseSearchField(text:$query,placeholder:I18n.text("Search library"),submit:{playSelected()}).frame(height:20)}
                .padding(8).background(accent.opacity(0.10),in:RoundedRectangle(cornerRadius:10)).frame(minWidth:110,maxWidth:420)
            if state.showRecommendations{recommendationButton(compact:compact)}
            Spacer(minLength:0)
            if compact {
                icon("gearshape","Settings"){showMetadata=true}
                icon("plus","Open media",action:openNativeFiles)
            }else{
                Button{openNativeFiles()}label:{Label(I18n.text("Open media"),systemImage:"plus")}.controlSize(.large)
                icon("gearshape","Settings"){showMetadata=true}
            }
            icon("sidebar.left","Toggle library"){sidebar.toggle()}
        }.padding(.horizontal,12).ompLayoutProbe("headerContent").frame(maxWidth:.infinity,maxHeight:.infinity)
        // The native titlebar and header share the full-window backdrop. Do not add a separate tint strip here.
    }
    @MainActor func restoreStartupContent() async {
            guard !OMPLaunchFlags.ci else{return}
            // SwiftUI's startup task may run before the Finder open-document
            // callback. Only automatic restoration waits; explicit opens do not.
            if OMPLaunchFlags.layoutReport==nil,!state.startupRestoreReserved,state.current==nil{
                do{try await Task.sleep(nanoseconds:500_000_000)}catch{return}
            }
            guard !Task.isCancelled else{return}
            if state.externalOpenRevision != 0{revealExternalMedia();return}
            guard !state.startupRestoreReserved,state.current==nil else{return}
            if state.restorePinnedStartupVideo(){expandedPlayer=true;section="queue";return}
            if slideshowAutoStart,state.restoreStartupSlideshow(source:slideshowStartupSource,interval:slideshowSeconds,random:slideshowRandom,loop:slideshowRepeat,pairPortraits:slideshowPairPortraits,effect:preferredSlideshowEffect,includeVideos:slideshowIncludeVideos,videoAudioMode:slideshowVideoAudioMode){
                expandedPlayer=true;section="queue"
                if slideshowFullscreen{
                    // Wait for the main window, not an optional settings sheet.
                    for _ in 0..<20{
                        guard !Task.isCancelled,state.slideshowRunning else{return}
                        let candidate:NSWindow? = playerHostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
                        if let window=candidate,window.isVisible,window.ompModalParent == nil,window.ompBlockingModalChild == nil{
                            ownsSlideshowFullscreen=true;enterPhotoFullscreen(window);break
                        }
                        try? await Task.sleep(nanoseconds:100_000_000)
                    }
                }
                return
            }
            let savedSection=section,savedFilter=mediaFilter,savedFolder=folderFilter,savedExpanded=expandedPlayer
            restoringSession=true
            state.restoreSession()
            section=sections.contains(savedSection) ? savedSection:"home"
            if state.current != nil{
                section="queue";mediaFilter="all";folderFilter="";expandedPlayer=true
                fileFacts.invalidateViews()
            }else if section=="queue"{
                // An idle restored player uses the same full library as Home,
                // never a stale last-played IPTV queue or folder.
                mediaFilter="all";folderFilter="";expandedPlayer=false
                fileFacts.invalidateViews()
            }else{
                mediaFilter=savedFilter;folderFilter=savedFolder;expandedPlayer=savedExpanded && state.current != nil
            }
            await Task.yield()
            restoringSession=false
            if installed,!defaultPromptShown,!state.slideshowRunning{
                guard await state.waitForStartupVideoPriority(settleDelay:1.7),!defaultPromptShown,!state.slideshowRunning else{return}
                defaultPromptShown=true;defaultPrompt=true
            }
    }
    func configureBlendedTitleBar(_ window:NSWindow){
        guard !contentFullscreen,!window.styleMask.contains(.fullScreen),window.styleMask.contains(.titled),window.ompModalParent==nil else{return}
        if !window.styleMask.contains(.fullSizeContentView){window.styleMask.insert(.fullSizeContentView)}
        if !window.titlebarAppearsTransparent{window.titlebarAppearsTransparent=true}
        if window.titlebarSeparatorStyle != .none{window.titlebarSeparatorStyle = .none}
        let background=NSColor(dark)
        if window.backgroundColor != background{window.backgroundColor=background}
    }
    // Resolve the chosen region only when SwiftUI lays it out. In particular,
    // Home must not require the generic types of the IPTV/playlist managers.
    // Stable region boundaries preserve the scroll and native video hierarchy.
    func makePlayerSidebarRegion()->AnyView{
        let begin=ProcessInfo.processInfo.systemUptime
        defer{
            let ms=(ProcessInfo.processInfo.systemUptime-begin)*1000
            state.recordStartupDuration("startup_sidebar_region_build_ms",ms)
            OMPLibraryRegionPhases.record("sidebar",ms)
        }
        return AnyView(librarySidebar)
    }
    func makePlayerLibraryRegion(_ selectedSection:String)->AnyView{
        let begin=ProcessInfo.processInfo.systemUptime
        defer{
            let ms=(ProcessInfo.processInfo.systemUptime-begin)*1000
            state.recordStartupDuration("startup_library_region_build_ms",ms)
            OMPLibraryRegionPhases.record("library:"+selectedSection,ms)
        }
        if selectedSection=="playlists"{return AnyView(collectionManager)}
        if selectedSection=="streams"{return AnyView(listManager)}
        if selectedSection=="devices"{return AnyView(devicesPanel)}
        if OMPFixedLibraryHost.enabled{
            return AnyView(OMPFixedLibraryHost(content:AnyView(homePanel)).frame(maxWidth:.infinity,maxHeight:.infinity))
        }
        return AnyView(homePanel)
    }
    // Record actual geometry branch selection, not just requested flags.
    // Legacy shell/RTL or narrow proposals are not comparable V4 trials.
    func recordStartupShellModes(fixed:Bool,width:CGFloat,column:Bool,row:Bool){
        guard OMPBenchmark.directory != nil else{return}
        guard fixed,width>=240 else{state.recordStartupElapsed("startup_shell_fallback_elapsed_ms");return}
        state.recordStartupElapsed(column ? "startup_shell_column_fixed_elapsed_ms":"startup_shell_column_stack_elapsed_ms")
        state.recordStartupElapsed(row ? "startup_shell_row_fixed_elapsed_ms":"startup_shell_row_stack_elapsed_ms")
    }
    var playerLayout: AnyView {
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("presentation:playerLayoutBuild",phase)}
        let startup=state.startupBuildBegin("startup_graph_layout_build_ms")
        defer{state.startupBuildEnd("startup_graph_layout_build_ms",startup)}
        let _=state.recordStartupElapsed("startup_player_first_layout_elapsed_ms")
        // Capture geometry inputs once per body evaluation. GeometryReader may
        // be evaluated repeatedly during AppKit's layout/animation transaction;
        // don't re-read AppStorage or recalculate hidden transport metrics there.
        let fullscreen=contentFullscreen
        let localVisible=localVisualsVisible
        let video=isVideo
        let libraryVisible=browsing
        let selectedSection=section
        let useFixedShell=OMPPlayerShellEngine.fixed && libraryLayoutDirection == .leftToRight
        let columnStack=OMPStartupVariant.enabled("shellColumnStack")
        let rowStack=OMPStartupVariant.enabled("shellRowStack")
        let showSidebar=sidebar && !fullscreen && localVisible
        let showDisplay=state.current != nil && (video || (localVisible && !libraryVisible))
        let showLibrary=libraryVisible && localVisible
        let musicMode=musicFullscreen
        let motionReduced=reduceMotion
        let notch=notchActive
        let topInset=notch ? notchTop:0
        let showTransport=localVisible && !fullscreen
        let transportActive=startupTransportActive
        let headerActive=startupHeaderActive
        let baseHeight=fullscreen ? CGFloat(0):OMPMusicLayoutMetrics.transportBaseHeight(windowTransportHeightScale)
        let buttonPreference=fullscreen ? 1.0:windowTransportButtonScale
        let tvShortcut=fullscreen ? false:hasTVShortcut
        // Separate the library and sidebar from the outer geometry graph.
        // Only mounted regions resolve their view values in normal operation.
        let eagerRegions=Self.legacyEagerPlayerRegions || OMPLaunchFlags.ci
        let libraryRegionsActive=startupLibraryRegionsActive
        let sidebarNavigationActive=libraryRegionsActive || Self.startupNavigationEarly
        let sidebarContent=OMPPlayerDeferredRegion(eager:eagerRegions && showSidebar,build:{
            makePlayerSidebarRegion()
        })
        let libraryContent=OMPPlayerDeferredRegion(eager:eagerRegions && showLibrary,build:{
            makePlayerLibraryRegion(selectedSection)
        })
        let canvas = AnyView(Group{
          if localVisible || video{
           GeometryReader { viewport in
            let _=state.recordStartupElapsed("startup_geometry_first_eval_elapsed_ms")
            let width=viewport.size.width
            // Only fullscreen video/IPTV opts into notch avoidance.
            let safeTop=notch ? min(topInset,viewport.size.height):0
            let height=max(0,viewport.size.height-safeTop)
            let headerHeight:CGFloat=fullscreen ? 0:48
            let rawScale=fullscreen ? CGFloat(1):OMPMusicLayoutMetrics.transportScale(
                CGSize(width:width,height:height),fullscreen:false,buttonPreference:buttonPreference,baseHeight:baseHeight)
            let controlScale=tvShortcut ? min(rawScale,max(0.1,width/826)):rawScale
            let transportHeight:CGFloat=fullscreen ? 0:baseHeight*controlScale
            let contentHeight=max(0,height-headerHeight-transportHeight)
            let shell=OMPStartupVariant.shellModes(fixed:useFixedShell,width:width,columnStack:columnStack,rowStack:rowStack)
            let columnLayout=shell.column ? AnyLayout(OMPPlayerColumnLayout(width:width,height:height,headerHeight:headerHeight,centerHeight:contentHeight,transportHeight:transportHeight)):AnyLayout(VStackLayout(spacing:0))
            let rowLayout=shell.row ? AnyLayout(OMPPlayerRowLayout(width:width,height:contentHeight)):AnyLayout(HStackLayout(spacing:0))
            let _=recordStartupShellModes(fixed:useFixedShell,width:width,column:shell.column,row:shell.row)
            let _=state.recordStartupElapsed("startup_geometry_proposals_ready_elapsed_ms")
            columnLayout {
                Group{
                    if showTransport && headerActive{header(compact:width<1000)}
                    else{Color.clear.accessibilityHidden(true)}
                }.frame(width:width,height:headerHeight).ompLayoutProbe("header").clipped()
                rowLayout{
                    if showSidebar{
                        Group{
                            if sidebarNavigationActive{sidebarContent}
                            else{Color.clear.frame(width:218).frame(maxHeight:.infinity).accessibilityHidden(true)}
                        }.layoutPriority(1)
                        Divider()
                    }
                    // The parent already supplies the exact content height.
                    // A flexible center accepts the remaining HStack width,
                    // eliminating a second GeometryReader and its layout pass.
                    // Keep one structural identity for the native video host
                    // across windowed/fullscreen and library transitions.
                    ZStack{
                        if showDisplay{
                            // VLC remains mounted below the fading library.
                            // Never animate its native drawable or window geometry.
                            displayPanel
                                .transition(video ? .identity:.opacity)
                                .transaction{tx in if video{tx.animation=nil;tx.disablesAnimations=true}}
                                .allowsHitTesting(!libraryVisible).accessibilityHidden(libraryVisible)
                                .zIndex(0)
                        }
                        if showLibrary{
                            ZStack{
                                // Hide the retained VLC drawable while browsing video.
                                // Music uses the common root backdrop without an opaque cover.
                                if video{dark}
                                if libraryRegionsActive{libraryContent}
                            }
                                .transition(.opacity)
                                .zIndex(1)
                        }
                    }.frame(minWidth:0,maxWidth:.infinity,minHeight:0,maxHeight:.infinity)
                        .clipped()
                        // Keep opacity transition and cadence, but limit its animation window to 70%.
                        .animation(motionReduced ? nil:.easeInOut(duration:0.154),value:libraryVisible)
                }.frame(width:width,height:contentHeight).clipped()
                if !musicMode{
                    Group{
                        if showTransport && transportActive{adaptivePlaybackControls(width:width,scale:controlScale,baseHeight:baseHeight)}
                        else{Color.clear.accessibilityHidden(true)}
                    }.frame(width:width,height:transportHeight).ompLayoutProbe("transport").clipped()
                }
                
            }.frame(width:width,height:height,alignment:.top).padding(.top,safeTop).ompLayoutProbe("viewport").coordinateSpace(name:"ompViewport").clipped()
           }
          }else{
            Color.clear.accessibilityHidden(true)
          }
        })
        let decorated = AnyView(canvas
        .background{
            if notch{OMPNotchViewportProbe(report:readNotchViewport).allowsHitTesting(false)}
        }
        .onChange(of:notch){_ in refreshNotchInset()}
        .ignoresSafeArea(.container,edges:fullscreen ? .all:[])
        // The content respects the native title-bar safe area; only its backdrop
        // extends underneath the title and traffic-light buttons.
        .background{
            if photoFullscreen || videoFullscreen{
                Color.black.ignoresSafeArea()
            }else{
                OMPSharedNativeBackdrop(model:state.coverState,theme:theme,music:musicBackdropActive)
                    .equatable().ignoresSafeArea(.container,edges:.top)
            }
        }
        .transaction{tx in
            if motionReduced{tx.animation=nil;tx.disablesAnimations=true}
        }
        .ompLayoutReport()
        )
        return AnyView(decorated
        .ompMovablePanel(isPresented:$showSavedFilePicker,id:"saved-files",title:I18n.text("Choose files…"),width:660,height:500,onDismiss:closeSavedFilePicker){
            OMPPhotoMusicPicker(rows:savedFilePickerRows,initialSelection:[],accent:accent,cancel:closeSavedFilePicker,importFiles:{
                let id=savedFilePickerID;closeSavedFilePicker()
                if let id{DispatchQueue.main.async{importSavedFilesFromFinder(id)}}
            },play:addSavedLibraryFiles,collectionMode:true)
                .ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showSavedFilePicker)
        }
        .ompMovablePanel(isPresented:$showPhotoMusicPicker,id:"photo-music",title:I18n.text("Choose background music…"),width:660,height:500,onDismiss:closePhotoMusicPicker){
            OMPPhotoMusicPicker(rows:photoMusicPickerRows,initialSelection:photoMusicPickerSelection,accent:accent,cancel:closePhotoMusicPicker,importFiles:{
                closePhotoMusicPicker()
                DispatchQueue.main.async{state.choosePhotoMusic()}
            },play:{rows in
                state.setPhotoMusicQueue(rows);closePhotoMusicPicker()
            }).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showPhotoMusicPicker)
        }
        .background{
            if OMPLaunchFlags.layoutReport != nil{
                OMPLayoutTestWindow().allowsHitTesting(false)
            }
        }
        .background(OMPPhotoWindowReader{window in
            if playerHostWindow !== window{
                playerHostWindow=window;OMPMainWindowReopen.shared.attach(window);nativeWindowFullscreen=window.styleMask.contains(.fullScreen)
                if !OMPLaunchFlags.ci,!OMPBenchmark.active,!nativeWindowFullscreen{
                    window.setFrameOrigin(OMPPopupWindowPosition.restored("main",size:window.frame.size,fallback:window.frame.origin,screen:window.screen))
                }
                refreshExternalDisplays()
                configureBlendedTitleBar(window)
                applyAlwaysOnTop(window);updateSpectrumRefreshRate()
            }
            refreshLocalVisualVisibility(window)
        }.allowsHitTesting(false)))
    }
    // Window notifications all arrive through the same AppKit event stream.
    // Reuse the publisher and a single SwiftUI subscription rather than
    // rebuilding sixteen nested onReceive modifiers and PlayerView captures.
    // Do not debounce, defer or discard any original notification.
}
