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

struct PlayerView: View {
    // Cold launch need not build inactive native sheet/alert modifier graphs.
    // Keep mounted hosts stable once requested or after the bounded idle wait.
    @OMPState var startupModalHostsReady=false
    // Reserve the final layout slots while the initial window is being
    // created. Defer only the library's expensive SwiftUI graphs, not the
    // native media canvas, controls, observers, or document delivery.
    @OMPState var startupLibraryRegionsReady=false
    // A/B candidate: keep the initial window geometry and native video host,
    // but construct the expensive windowed transport only after first appearance.
    // The header stays interactive and fullscreen/PiP controls are unchanged.
    @OMPState var startupTransportReady=false
    // Benchmark-only: reserve the same header slot while isolating native
    // search/button graph mounting from first-window and decoder startup.
    @OMPState var startupHeaderReady=false
    static let startupVariantTiming=OMPStartupVariant.timing
    // Replicated field A/B: eager transport was observed ~1.4s sooner
    // without a sampled video marker gap. Keep library work deferred and
    // preserve explicit NO/YES launch overrides and legacy benchmark variants.
    static let legacyEagerStartupTransport:Bool = {
        let defaults=UserDefaults.standard
        let key="media.startup.legacyEagerTransport"
        if defaults.object(forKey:key) != nil{return defaults.bool(forKey:key)}
        return !ProcessInfo.processInfo.arguments.contains("--omp-benchmark-dir")
    }()
    static let startupNavigationEarly:Bool = {
        let explicitLibraryOverride=UserDefaults.standard.object(forKey:"media.startup.legacyEagerLibraryRegions") != nil
        let args=ProcessInfo.processInfo.arguments
        return !explicitLibraryOverride && !args.contains("--omp-benchmark-dir")
    }()
    static let legacyEagerStartupLibrary=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerLibraryRegions")
    static let legacyEagerStartupModalHosts=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerModalHosts")
    @OMPState var localVisualsVisible=true
    @OMPState var windowVisibilityGate=OMPWindowVisibilityGate()
    // Keep the visible window's hosting tree mounted during transient
    // occlusion (fullscreen Spaces, Dock, utility windows). Only suspend
    // expensive playback work after stable occlusion, never blank the canvas.
    @OMPState var fileFacts=OMPFileFacts()
    @ObservedObject var state: PlayerState
    @AppStorage("media.uiLanguage") var uiLanguage = "en"
    @OMPNavigationPreference("media.view.sidebar.v1") var sidebar = true
    @OMPState var libraryRoute=OMPLibraryRoute.restore()
    @Environment(\.accessibilityReduceMotion) var systemReduceMotion
    // PlayerState owns this preference and persists every settings change.
    // The root already observes PlayerState; do not subscribe to the same
    // preference again through AppStorage or read defaults during layout.
    @AppStorage("media.playerShortcuts.v1") var shortcutData=Data()
    @OMPState var spectrumRefreshRate=60
    @OMPState var showSpectrumPicker=false
    @AppStorage("media.videoSizing") var videoSizing="fit"
    @AppStorage("media.avoidNotch") var avoidNotch=true
    @OMPState var notchTop:CGFloat=0
    @OMPState var notchViewport=OMPNotchViewportReference()
    @AppStorage("media.cc.font") var ccFont="Helvetica Neue"
    @AppStorage("media.cc.size") var ccSize=48
    @AppStorage("media.cc.foreground") var ccForeground="FFFFFF"
    @AppStorage("media.cc.background") var ccBackground="000000"
    @AppStorage("media.cc.opacity") var ccOpacity=0
    @AppStorage("media.cc.bold") var ccBold=false
    @OMPState var showVideoSizing=false
    @OMPState var showSleepTimer = false
    @OMPState var sleepMinutes = 30
    @OMPState var selectedSleepAction: OMPSleepAction = .stop
    @OMPState var showTransportCC=false
    @OMPState var showTransportOptions=false
    @OMPState var videoFullscreen=false
    @OMPState var ownsVideoFullscreen=false
    // Music and video use independent lifetimes. An idle fade keeps an
    // already mounted transport alive until the fullscreen session ends.
    enum FullscreenTransportPhase{case dormant,visible,hidden}
    @OMPState var videoTransportPhase:FullscreenTransportPhase = .dormant
    static let eagerVideoTransport=ProcessInfo.processInfo.environment["OMP_FULLSCREEN_VIDEO_TRANSPORT"] == "eager" ||
        UserDefaults.standard.bool(forKey:"media.fullscreen.eagerVideoTransport")
    @OMPState var fullscreenHover=false
    @OMPState var fullscreenIdle=OMPFullscreenIdle()
    @StateObject var tvOutput=OMPTVOutput()
    @OMPState var externalDisplayIDs:[CGDirectDisplayID]=[]
    @OMPState var mirroredExternalDisplay=false
    @OMPState var showCastPicker=false
    @StateObject var airPlayDiscovery=OMPAirPlayDiscovery()
    @OMPState var showDisplayOutputs=false
    @OMPState var showAirPlayDetails=false
    @OMPState var showAudioOutputs=false
    @OMPState var audioOutputs:[OMPSystemRoutePicker.Output]=[]
    @OMPState var selectedAudioOutput:AudioDeviceID=0
    @AppStorage("media.airplay.guide.audio.v1") var airPlayAudioGuideSeen=false
    @AppStorage("media.airplay.guide.display.v1") var airPlayDisplayGuideSeen=false
    @OMPState var showAirPlayGuide=false
    @OMPState var guideAudio=true
    @OMPState var guideOpenSettings=false
    @OMPState var airPlayOpenFailed=false
    @AppStorage("media.autoPiP") var autoPiP=false
    @OMPState var pipController=OMPPiPController()
    @OMPState var pipActive=false
    @OMPState var pipAutomatic=false
    @OMPState var pipClosedAt=Date.distantPast
    @OMPState var pipSwipeHidden=false
    @OMPState var videoFullscreenWindow:NSWindow?
    @OMPState var videoFullscreenSnapshot:OMPPhotoWindowSnapshot?
    @OMPState var videoFullscreenRequest=UUID()
    @OMPState var videoFullscreenFallback=false
    final class SwipeSession{
        var tracker=OMPHorizontalSwipe()
        var active=false
        var blockedByPan=false
        var photoEdgePaging=false
        var direction=0
        var target:MediaEntry?
        var origin:String?
        var settling=false
        var token=UUID()
        var suppressMomentum=false
        var committedLiveVideo=false
        var pendingMusic:MediaEntry?
        var pendingDirection=0
        var pendingOrigin:String?
    }
    @OMPState var swipeSession=SwipeSession()
    // .68/.69: fewer layout builds, but music swipe handlers exceed 8.33 ms.
    // Keep the scalar path as default until the isolated motion A/B is verified.
    // Explicit OMP_SWIPE_MOTION=isolated opts in; the legacy preference still vetoes it.
    static let legacySwipeMotion=ProcessInfo.processInfo.environment["OMP_SWIPE_MOTION"] != "isolated" ||
        UserDefaults.standard.bool(forKey:"media.gesture.legacySwipeMotion")
    @OMPState var swipeMotion=OMPSwipeMotion()
    @OMPState var legacySwipeFraction:CGFloat=0
    var swipeFraction:CGFloat{
        get{Self.legacySwipeMotion ? legacySwipeFraction:swipeMotion.fraction}
        nonmutating set{
            if Self.legacySwipeMotion{legacySwipeFraction=newValue}
            else{swipeMotion.update(newValue)}
        }
    }
    struct MediaSwipeSnapshot{
        let item:MediaEntry
        let title:String
        let artist:String
        let image:NSImage?
    }
    @OMPState var swipeOutgoingMedia:MediaSwipeSnapshot?
    @OMPState var videoDragSnapshot:MediaSwipeSnapshot?
    struct PhotoSwipeSnapshot{
        let photo:NSImage
        let companion:NSImage?
        let viewport:OMPViewportTransform
        let inset:CGFloat
        let radius:CGFloat
        let background:Color
    }
    @OMPState var swipeOutgoingPhoto:PhotoSwipeSnapshot?
    @OMPState var swipePreview:MediaEntry?
    @OMPState var swipePreviewDirection=0
    final class ZoomAnchorSession{
        var raw:OMPViewportTransform?
        var anchor=CGPoint.zero
        var lastEvent=0.0
        func reset(){raw=nil;anchor = .zero;lastEvent=0}
    }
    @OMPState var zoomAnchorSession=ZoomAnchorSession()
    final class RotationSession{
        var snap=OMPQuarterTurnSnap()
        var lastEvent=0.0
        var ignoreScrollUntil=0.0
        func reset(){snap.reset();lastEvent=0;ignoreScrollUntil=0}
    }
    @OMPState var rotationSession=RotationSession()
    @AppStorage("media.trackpadGestures") var trackpadGestures=true
    @AppStorage("media.horizontalMediaSwipe") var horizontalMediaSwipe=true
    struct OMPGestureInput{
        var type:NSEvent.EventType
        var phase:NSEvent.Phase=[]
        var momentumPhase:NSEvent.Phase=[]
        var hasPreciseScrollingDeltas=true
        var isDirectionInvertedFromDevice=false
        var scrollingDeltaX:CGFloat=0
        var scrollingDeltaY:CGFloat=0
        var magnification:CGFloat=0
        var rotation:Double=0
        init(type:NSEvent.EventType,phase:NSEvent.Phase=[],dx:CGFloat=0,dy:CGFloat=0,magnification:CGFloat=0,rotation:Double=0){
            self.type=type;self.phase=phase;scrollingDeltaX=dx;scrollingDeltaY=dy;self.magnification=magnification;self.rotation=rotation
        }
        init(_ event:NSEvent){
            type=event.type;phase=event.phase;momentumPhase=event.momentumPhase
            if type == .scrollWheel{
                hasPreciseScrollingDeltas=event.hasPreciseScrollingDeltas
                isDirectionInvertedFromDevice=event.isDirectionInvertedFromDevice
                scrollingDeltaX=event.scrollingDeltaX;scrollingDeltaY=event.scrollingDeltaY
            }
            if type == .magnify{magnification=event.magnification}
            if type == .rotate{rotation=Double(event.rotation)}
        }
    }
    @OMPState var selectedMedia = Set<String>()
    @OMPState var selectionAnchor: String?
    @OMPNavigationPreference("media.view.gridView.v1") var gridView = true
    @OMPNavigationPreference("media.view.fileDensity.v1") var fileDensity = 1.0
    @OMPState var benchmarkDensityOverride:Double? = nil
    @OMPNavigationPreference("media.librarySort.v1") var mediaSort = "Name"
    @OMPNavigationPreference("media.librarySortDescending.v1") var mediaSortDescending=false
    @OMPState var keyboardItemID: String?
    @OMPState var restoringSession=false
    @AppStorage("media.theme") var theme = "Graphite Purple"
    @AppStorage("media.albumArtworkBackground") var albumArtworkBackground=true
    @OMPState var artworkTint:OMPArtworkTint?=nil
    @OMPState var artworkTintCover:NSImage?=nil
    @OMPState var query = ""
    @OMPState var showURL = false
    @OMPState var showStreamSources=false
    @OMPState var sourceURL=""
    @OMPState var savedListID:UUID?
    @OMPState var sourceID=""
    @OMPState var channelGroup=""
    @OMPState var iptvFolder=""
    @OMPState var iptvBrowsePath=""
    @OMPState var showIPTVFolders=false
    @OMPState var channelFavorites=false
    @AppStorage("media.iptvFolderSort.v1") var iptvFolderSort="source"
    @AppStorage("media.iptvChannelSort.v1") var iptvChannelSort="source"
    @AppStorage("media.iptvGrid.v1") var iptvGrid=false
    @AppStorage("media.iptvFolderOrder.v1") var iptvFolderOrder=Data()
    @AppStorage("media.iptvExpanded.v1") var iptvExpanded=Data()
    @AppStorage("media.collectionSort.v1") var collectionSort="source"
    @OMPState var listEditor=""
    @OMPState var showListEditor=false
    @OMPState var listName=""
    @OMPState var newCollectionItem:MediaEntry?
    @OMPState var confirmListDelete=false
    @OMPState var showSavedFilePicker=false
    @OMPState var savedFilePickerID:UUID?
    @OMPState var savedFilePickerRows:[OMPPhotoMusicChoice]=[]
    @OMPState var settingsPresentation=OMPSettingsPresentation()
    @OMPState var showSlideshow=false
    @AppStorage("media.slideshow.interval") var slideshowSeconds=5.0
    @AppStorage("media.slideshow.random") var slideshowRandom=false
    @AppStorage("media.slideshow.loop") var slideshowRepeat=true
    @AppStorage("media.slideshow.fullscreen") var slideshowFullscreen=false
    @AppStorage("media.slideshow.fade") var slideshowFade=true
    @AppStorage("media.slideshow.effect.v2") var slideshowEffect=""
    @AppStorage("media.slideshow.effectDuration") var slideshowEffectDuration=0.5
    @AppStorage("media.slideshow.autostart") var slideshowAutoStart=false
    @AppStorage("media.slideshow.startupSource") var slideshowStartupSource="last"
    @AppStorage("media.slideshow.includeVideos") var slideshowIncludeVideos=true
    @AppStorage("media.slideshow.videoAudioMode") var slideshowVideoAudioMode="duck"
    @AppStorage("media.slideshow.pairPortraits") var slideshowPairPortraits=true
    @AppStorage("media.slideshow.cornerRadius") var slideshowCornerRadius=14.0
    @AppStorage("media.slideshow.background.hue") var slideshowBackgroundHue=0.0
    @AppStorage("media.slideshow.background.saturation") var slideshowBackgroundSaturation=0.0
    @AppStorage("media.slideshow.background.brightness") var slideshowBackgroundBrightness=0.0
    @OMPState var ownsSlideshowFullscreen=false
    @OMPState var photoFullscreen=false
    @OMPState var photoControlsVisible=false
    @OMPState var photoFilmstripVisible=false
    @OMPState var photoFilmstripLastID:String?
    @OMPState var photoFilmstripHide:Task<Void,Never>?
    @OMPState var photoControlsHover=false
    @OMPState var photoControlsIdle=OMPFullscreenIdle()
    @OMPState var showPhotoMusicPicker=false
    @OMPState var photoMusicPickerRows:[OMPPhotoMusicChoice]=[]
    @OMPState var photoMusicPickerSelection:[String]=[]
    @OMPState var ownsPhotoWindowFullscreen=false
    @OMPState var photoFullscreenWindow:NSWindow?
    @OMPState var playerHostWindow:NSWindow?
    @OMPState var photoWindowSnapshot:OMPPhotoWindowSnapshot?
    @OMPState var photoFullscreenRequest=UUID()
    @OMPState var slideshowHostWindow:NSWindow?
    @OMPState var startSlideshowAfterDismiss=false
    @OMPState var musicFullscreen=false
    @OMPState var musicFullscreenWindow:NSWindow?
    @OMPState var musicFullscreenSnapshot:OMPPhotoWindowSnapshot?
    @OMPState var musicFullscreenRequest=UUID()
    @OMPState var musicFullscreenFallback=false
    // Enter fullscreen without constructing the invisible transport. After
    // its first reveal, retain the live controls across idle fades so sliders,
    // popovers and their subscriptions keep the same identity.
    @OMPState var musicTransportPhase:FullscreenTransportPhase = .dormant
    static let eagerMusicTransport=ProcessInfo.processInfo.environment["OMP_FULLSCREEN_MUSIC_TRANSPORT"] == "eager" ||
        UserDefaults.standard.bool(forKey:"media.fullscreen.eagerMusicTransport")
    @OMPState var musicControlsHover=false
    @OMPState var musicArtworkHover=false
    @OMPState var musicLyricsHover=false
    @OMPState var musicControlsIdle=OMPFullscreenIdle()
    @OMPState var nativeWindowFullscreen=false
    @OMPState var fullscreenToggleTime=Date.distantPast
    @AppStorage("media.transport.windowButtonScale.v1") var windowTransportButtonScale=1.0
    @AppStorage("media.transport.fullscreenButtonScale.v1") var fullscreenTransportButtonScale=1.0
    @AppStorage("media.transport.windowHeightScale.v1") var windowTransportHeightScale=1.0
    @AppStorage("media.transport.fullscreenHeightScale.v1") var fullscreenTransportHeightScale=1.0
    @OMPState var showFolders=false
    @StateObject var deviceStorage = OMPDeviceStorageManager()
    @OMPState var deviceCategory: OMPStorageCategory = .all
    @OMPState var deviceMediaFilter = "all"
    @OMPState var showLANConnectSheet = false
    @OMPState var lanAddressInput = ""
    @OMPState var defaultPrompt = false
    @OMPState var defaultResult = ""
    @OMPState var showDefaultResult = false
    @AppStorage("media.defaultPromptShown") var defaultPromptShown = false
    @OMPState var defaultBusy = false
    @OMPState var defaultVideo = true
    @OMPState var defaultAudio = true
    @OMPState var defaultImages = true
    @OMPState var defaultPlaylists = true
    @OMPState var showSubtitles = false
    @AppStorage("media.lyricFontSize") var lyricFontSize=16.0
    @AppStorage("media.lyricLineSpacing") var lyricLineSpacing=9.0
    @AppStorage("media.fullscreenLyricFontSize") var fullscreenLyricFontSize=0.0
    @AppStorage("media.fullscreenLyricLineSpacing") var fullscreenLyricLineSpacing = -1.0
    // Windowed and fullscreen/TV dimensions are independent preferences.
    // Never copy one mode's values into the other, even during first use.
    @OMPState var editFullscreenLyricSize=false
    @AppStorage("media.lyricBold") var lyricBold=false
    @AppStorage("media.lyricCentered") var lyricCentered=false
    @AppStorage("media.lyricFontFamily") var lyricFontFamily="system"
    @OMPState var showLyricTypography=false
    @AppStorage("media.view.expandedLyrics.v1") var expandedLyrics = false
    @OMPState var showEditMetadata = false
    @OMPState var songEditorState=OMPSongEditorState()
    @OMPState var editingMedia:MediaEntry?
    @OMPState var showEditMedia=false
    @OMPState var showAdvancedPhotoMetadata=false
    @OMPState var mediaDisplayTitle=""
    @OMPState var showingTrackList=false
    @OMPState var trackListFlipInFlight=false
    @OMPState var trackListFlipGeneration=UUID()
    @OMPState var copiedSubtitlePrompt=false
    @OMPState var url = ""
    struct LibraryReturnContext{
        let section:String
        let mediaFilter:String
        let folderFilter:String
        let query:String
        let grid:Bool
        let sort:String
        let descending:Bool
        let savedListID:UUID?
        let sourceID:String
        let channelGroup:String
        let iptvFolder:String
        let channelFavorites:Bool
    }
    @OMPState var libraryReturnContext:LibraryReturnContext?
    @OMPState var restoredReturnQuery:String?
    final class ArrowPlaybackSession{
        struct Press{
            var mediaID:String
            let direction:Int
            let started:Double
            var repeated=false
            var photo=false
        }
        var presses:[UInt16:Press]=[:]
        var timers:[UInt16:Timer]=[:]
        func release(_ code:UInt16)->Press?{
            timers.removeValue(forKey:code)?.invalidate()
            return presses.removeValue(forKey:code)
        }
        func cancel(){
            timers.values.forEach{$0.invalidate()};timers.removeAll();presses.removeAll()
        }
        func mediaChanged(to id:String?,keyboardPhoto:Bool=false){
            if let id,keyboardPhoto{
                for code in Array(presses.keys){if var press=presses[code],press.photo{press.mediaID=id;presses[code]=press}}
                return
            }
            // A photo hold changes the current ID itself. Keep that hold alive,
            // but cancel when another control opens an unrelated item.
            if let id,presses.values.contains(where:{$0.photo && $0.mediaID==id}){return}
            cancel()
        }
        deinit{timers.values.forEach{$0.invalidate()}}
    }
    @OMPState var arrowPlayback=ArrowPlaybackSession()
    struct SidebarStyle{
        let section:String
        let accent:Color
        let reduceMotion:Bool
        let effects:Bool
        let strings:I18n.ViewTranslations
    }
    struct LibraryCellStyle{
        let density:CGFloat
        let accent:Color
        let panel:Color
        let online:Bool
        let effects:Bool
        let favoriteTitle:String
        let streamTitle:String
        let selectedIDs:Set<String>
        let favoriteIDs:Set<String>
        let keyboardID:String?
        let normalFill:LinearGradient
        let selectedFill:LinearGradient
        let selectedRowFill:Color
        var dense:Bool{density<0.60}
    var ultraDense:Bool{density<0.33}
    }
    @AppStorage("media.library.groupByDate") var libraryGroupByDate=true
    struct LibraryGridGeometry{
        let width:CGFloat
        let thumbHeight:CGFloat
        let tileHeight:CGFloat
        let padding:CGFloat
        let thumbWidth:CGFloat
        let square:Bool
        init(width:CGFloat,dense:Bool,square:Bool=false){
            self.width=width
            self.square=square
            if square{
                thumbHeight=width;tileHeight=width;padding=0;thumbWidth=width
            }else{
                let h=max(32,min(300,width*0.75))
                let p:CGFloat=dense ? 3:6
                thumbHeight=h;tileHeight=h+(dense ? 23:54);padding=p;thumbWidth=max(1,width-2*p)
            }
        }
    }
    struct ManagedRowStyle{
        let accent:Color
        let iconSize:CGFloat
        let effects:Bool
        let normalFill:LinearGradient
        let selectedFill:LinearGradient
        let canMove:Bool
        let currentID:String?
        let keyboardID:String?
    }
    @OMPState var iptvAdvanced=false
    @Environment(\.layoutDirection) var libraryLayoutDirection
    @AppStorage("media.alwaysOnTop") var alwaysOnTop=false
    @AppStorage("media.hideWindowAtLogin") var hideWindowAtLogin=false
    // ServiceManagement status may cross a system-service boundary. Keep
    // that read off main, and its result outside PlayerView's observed state.
    @OMPState var loginItemStatusQuery=OMPLoginItemStatus()
    @OMPState var settingsPageSelection=OMPSettingsPageSelection()
    @OMPState var settingsShortcutRecording=false
    @OMPState var updater=OMPVersionUpdater()
    @OMPState var advancedProviders=false
    @OMPState var debugText=""
    @OMPState var debugCopied=false
    @OMPState var openManagedSources:Set<String>=[]
    @OMPState var openManagedGroups:[String:Set<String>]=[:]
    @OMPState var subtitleQuery=""
    @OMPState var showRecommendationsPanel=false
    @OMPState var recommendationKind:MediaKind?=nil
    @OMPState var recommendationRows:[MediaEntry]=[]
    @OMPState var recommendationExcluded:Set<String>=[]
    static let legacyEagerPlayerRegions=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerPlayerRegions")
    static let windowLifecycleNotifications=Publishers.MergeMany([
        NSApplication.didHideNotification,
        NSApplication.didUnhideNotification,
        NSWindow.didChangeOcclusionStateNotification,
        NSWindow.didMiniaturizeNotification,
        NSWindow.didDeminiaturizeNotification,
        OMPMainWindowReopen.recover,
        NSWindow.willEnterFullScreenNotification,
        NSWindow.willExitFullScreenNotification,
        NSWindow.didEnterFullScreenNotification,
        NSWindow.didChangeScreenNotification,
        NSWindow.didResizeNotification,
        NSWindow.didMoveNotification,
        NSApplication.didChangeScreenParametersNotification,
        NSApplication.didBecomeActiveNotification,
        NSApplication.didResignActiveNotification,
        NSWindow.didResignKeyNotification,
        NSWindow.willCloseNotification,
        NSWindow.didBecomeKeyNotification
    ].map{NotificationCenter.default.publisher(for:$0)})
    var body: some View {
        let _=state.recordStartupElapsed("startup_player_first_body_elapsed_ms")
        AnyView(playerPrimaryPresentation
        .onReceive(state.coverState.images){image in
            // No image decode, rendering or synchronous palette computation
            // in the playback engine's synchronous artwork notification.
            if artworkTintCover !== image{artworkTintCover=image}
        }
        .task(id:artworkTintCover.map{ObjectIdentifier($0)}){
            let cover=artworkTintCover
            guard let cover else{artworkTint=nil;return}
            // Reuse the small prepared backdrop; never sample the full cover
            // on the UI thread. A cancelled old song cannot repaint the new one.
            let texture=await OMPCoverBackdropTexture.prepare(cover,light:false)
            guard !Task.isCancelled,artworkTintCover === cover else{return}
            let source=texture?.cgImage(forProposedRect:nil,context:nil,hints:nil)
            let next=await Task.detached(priority:.utility){OMPArtworkTint.sample(source)}.value
            guard !Task.isCancelled,artworkTintCover === cover else{return}
            if artworkTint != next{artworkTint=next}
        }
        .disclosureGroupStyle(OMPFullRowDisclosureStyle())
        .accentColor(accent)
        .tint(accent)
        // Start a process-owned IPC session, not a task that SwiftUI may
        // cancel when the presentation subtree is replaced or hidden.
        .onAppear{
            if !startupLibraryRegionsActive{
                // Give the initial AppKit window/document event a chance to
                // complete before mounting the secondary navigation graphs.
                let delay=Self.startupVariantTiming["libraryDelayMs"] ?? 250
                Task { @MainActor in
                    do{try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)}catch{return}
                    guard await state.waitForStartupVideoPriority(settleDelay:0.25) else{return}
                    activateStartupLibraryRegions()
                }
            }else{
                activateStartupLibraryRegions()
            }
            Task { @MainActor in
                OMPBenchmark.start{await runLocalBenchmark()}
            }
        }
        .task{
            // Idempotent fallback if this scene's appearance is delayed.
            OMPBenchmark.start{await runLocalBenchmark()}
        }
        .task{await activateStartupTransport()}
        .task{await activateStartupHeader()}
        .task{
            guard installed,!OMPLaunchFlags.ci,OMPLaunchFlags.layoutReport==nil else{return}
            while !Task.isCancelled {
                do{try await Task.sleep(nanoseconds:60_000_000_000)}catch{return}
                updater.automaticCheck(canInstall:{
                    installed && !NSApp.isActive && !state.playing && !state.slideshowRunning &&
                    !state.scanning && !state.importingStream && state.sleepDeadline==nil
                },beforeQuit:{state.saveProgress()})
            }
        }
        .task{
            if #available(macOS 14.0,*),spectrumEnabled,(spectrumStyle==24 || (OMPSpectrumView.barMetalCandidateEnabled && (0...2).contains(spectrumStyle))){
                OMPSpectrumMetalPrewarm.warmAsync(bars:OMPSpectrumView.barMetalCandidateEnabled && (0...2).contains(spectrumStyle))
            }
            guard !startupLibraryRegionsReady else{return}
            do{try await Task.sleep(nanoseconds:1_000_000_000)}catch{return}
            guard await state.waitForStartupVideoPriority(settleDelay:0.25) else{return}
            activateStartupLibraryRegions()
        }
        .onChange(of:startupLibraryRegionsActive){active in
            if active{activateStartupLibraryRegions()}
        }
        .task{
            guard !startupModalHostsReady,!Self.legacyEagerStartupModalHosts,!OMPLaunchFlags.ci else{return}
            // No dialog request waits for this timer; demand mounts immediately.
            // Keep the inactive graph off the initial window and decoder path.
            let delay=Self.startupVariantTiming["modalDelayMs"] ?? 1200
            do{try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)}catch{return}
            guard await state.waitForStartupVideoPriority(settleDelay:0.75) else{return}
            var tx=Transaction(animation:nil);tx.disablesAnimations=true
            withTransaction(tx){startupModalHostsReady=true}
        }
        .background(alignment:.topLeading){
            if startupModalHostsActive{secondaryPresentationAnchor}
        }
        .modifier(OMPSettingsSheetHost(presentation:settingsPresentation,refreshKey:settingsHostKey,onOpen:{refreshLoginItem()}){presented in
            // Bound the generic sheet graph at the presentation boundary.
            // This leaves the native sheet and all live bindings intact.
            AnyView(metadataSheet
                .ompDismissibleSheet(presented,shortcutRecording:settingsShortcutRecording)
                .environment(\.locale,Locale(identifier:uiLanguage)).environment(\.colorScheme,themeScheme))
        }))
    }
}
