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

final class PlayerState: ObservableObject {

    let benchmarkStartupPropertiesBegin=ProcessInfo.processInfo.systemUptime
    var benchmarkStartupPhases:[String:Double]=[:]
    var benchmarkExternalOpenStart:TimeInterval?
    // Monotonic milestones relative to PlayerState construction, not process launch.
    // Only opt-in benchmark IPC reads these non-published values.
    let viewportState=OMPMediaViewportState()
    let displayAssertion = OMPDisplayAssertion()
    // A timer must run even when the display is allowed to sleep. Never prevent explicit sleep.
    let sleepTimerAssertion = OMPDisplayAssertion(type:kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,name:"Open Media Player sleep timer" as CFString)
    @Published var displayAssertionActive = false
    @Published var systemDisplayAssertion: Bool?
    @Published var keepDisplayAwake = UserDefaults.standard.object(forKey:"media.keepDisplayAwake") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepDisplayAwake,forKey:"media.keepDisplayAwake");updateDisplayPower() }
    }
    @Published var keepDisplayAwakeForMusic = UserDefaults.standard.bool(forKey:"media.keepDisplayAwakeForMusic") {
        didSet { UserDefaults.standard.set(keepDisplayAwakeForMusic,forKey:"media.keepDisplayAwakeForMusic");updateDisplayPower() }
    }
    @Published var sleepDeadline: Date?
    let sleepCountdown=OMPSleepCountdown()
    @Published var sleepAction: OMPSleepAction = .stop
    @Published var sleepResult = ""
    var sleepTimer: Timer?
    let legacySleepTimerCadence=UserDefaults.standard.bool(forKey:"media.sleep.legacyCountdownCadence")
    var assertionProbeRunning = false
    var lastAssertionAttempt = Date.distantPast
    let activityPersistence=DispatchQueue(label:"org.openprojects.mediaplayer.activity",qos:.utility)
    var memoryPressureSource:DispatchSourceMemoryPressure?
    var player: VLCMediaPlayer = PlayerState.makePlaybackPlayer()
    var hasOpenedLocalVideo=false
    // Diagnostic policy selection, not confirmation of the active VLC codec.
    var fieldStartupDecoderPolicy=0
    // The macOS AUHAL volume setter writes VLC's global configuration under
    // its rwlock when volume-save is enabled. A sampled Full UI timeout
    // trapped beginPlayback in config_PutInt while an old VLC player was
    // being destroyed. OMP already persists the actual user volume separately.
    // Configure both shared and private VLCKit instances before their first
    // construction, not by mutating libVLC config during playback.
    static let configureVLCVolumePersistence:Void={
        let defaults=UserDefaults.standard
        let existing=defaults.stringArray(forKey:"VLCParams")
        let options=playbackVLCOptions(existing)
        if existing != options{defaults.set(options,forKey:"VLCParams")}
    }()
    struct CastDevice:Identifiable,Equatable{
        let id:String
        let name:String
        let flags:Int
    }
    let castDiscovery=OMPCastDiscovery()
    // Local playback does not require a second VLC session. Allocate the
    // photo Cast player only when photo Cast is actually selected.
    var castPhotoPlayerStorage:VLCMediaPlayer?
    @Published var castDevices:[CastDevice]=[]
    @Published var castScanning=false
    @Published var castName=""
    @Published var castDeviceID=""
    @Published var castConnecting=false
    var castConnectionDeadline:Date?
    var castStartPosition:Double=0
    @Published var castStatus=""
    @Published var castPhotoMode=false
    var castScanTimer:Timer?
    var castScanStarted=Date()
    var castDiscoveryPollCount:UInt64=0
    var castDiscoveryStarted=false
    let legacyCastDiscoveryLifetime=UserDefaults.standard.bool(forKey:"media.cast.legacyDiscoveryLifetime")
    var castPhotoURL:URL?
    var castResume:Double?
    var libraryRevision:UInt64=0
    // History and local habit changes do not alter library membership,
    // visibility or the playback navigation order.
    var historyRevision:UInt64=0
    var recommendationRevision:UInt64=0
    var indexedFacts:[String:OMPCachedFile]=[:]
    var warmupTask:Task<Void,Never>?
    @Published var items: [MediaEntry] = [] {didSet{libraryRevision &+= 1}}
    @Published var streamSources:[OMPStreamSource]={
        guard let data=UserDefaults.standard.data(forKey:"media.streamSources.v1"),let sources=try? JSONDecoder().decode([OMPStreamSource].self,from:data) else{return []}
        return sources
    }(){didSet{rebuildSourceVisibility()}}
    @Published var disabledSourceIDs=Set(UserDefaults.standard.stringArray(forKey:"media.disabledSourceIDs.v1") ?? [])
    var sourceVisibility=OMPSourceVisibility(sources:[],disabled:[])
    @Published var disabledStreamGroups=PlayerState.readStreamMask("media.disabledStreamGroups.v1")
    @Published var disabledStreamChannels=PlayerState.readStreamMask("media.disabledStreamChannels.v1")
    var enabledStreamSourceCache:[OMPStreamSource]?
    @Published var savedPlaylists:[OMPSavedPlaylist]={
        guard let data=UserDefaults.standard.data(forKey:"media.savedPlaylists.v1"),let rows=try? JSONDecoder().decode([OMPSavedPlaylist].self,from:data) else{return []}
        return rows
    }(){didSet{
        libraryRevision &+= 1
        if let data=try? JSONEncoder().encode(savedPlaylists){UserDefaults.standard.set(data,forKey:"media.savedPlaylists.v1")}
    }}
    @Published var importingStream=false
    @Published var streamImportRevision=0
    @Published var streamImportMessage=""
    struct Habit:Codable {
        var count:Double=0
        var last:Double=0
        var hours:[Int:Double]=[:]
    }
    var habits:[String:Habit] = {
        guard let data=UserDefaults.standard.data(forKey:"media.localHabits.v1"),let rows=try? JSONDecoder().decode([String:Habit].self,from:data) else{return [:]}
        return rows
    }()
    @Published var showRecommendations=UserDefaults.standard.object(forKey:"media.recommendations.visible") as? Bool ?? true{
        didSet{UserDefaults.standard.set(showRecommendations,forKey:"media.recommendations.visible")}
    }
    @Published var history: [MediaEntry] = [] {didSet{historyRevision &+= 1;recommendationRevision &+= 1}}
    @Published var library: [MediaEntry] = [] {didSet{libraryRevision &+= 1}}
    @Published var favorites: Set<String> = Set(UserDefaults.standard.stringArray(forKey:"media.favorites") ?? []) {didSet{libraryRevision &+= 1}}
    @Published var scanning = false
    // Recovery bookkeeping has no SwiftUI consumer. A periodic video
    // checkpoint must not invalidate every observer of the player.
    var resumePositions: [String:Double] = UserDefaults.standard.dictionary(forKey:"media.resumePositions") as? [String:Double] ?? [:]
    let resumePersistence=DispatchQueue(label:"org.openprojects.mediaplayer.resumePositions",qos:.utility)
    @Published var savedHistory: [MediaEntry] = {
        guard let data=UserDefaults.standard.data(forKey:"media.history"),let list=try? JSONDecoder().decode([MediaEntry].self,from:data) else{return []}
        return list
    }(){didSet{recommendationRevision &+= 1}}
    @Published var effectsEnabled = UserDefaults.standard.object(forKey:"media.effectsEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(effectsEnabled,forKey:"media.effectsEnabled")
            if !effectsEnabled && oldValue{finishEffectsImmediately()}
        }
    }
    @Published var autoRefresh = UserDefaults.standard.object(forKey:"media.autoRefresh") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRefresh,forKey:"media.autoRefresh") }
    }
    var lastSaved = Date.distantPast
    var scanTimer: Timer?
    var pendingResume: Double?
    // Silent decoder preparation for restoring a paused frame/track.
    var startupPausePending=false
    var startupPauseIssued=false
    @Published var autoplayRestoredFile=UserDefaults.standard.bool(forKey:"media.autoplayRestoredFile.v1"){didSet{UserDefaults.standard.set(autoplayRestoredFile,forKey:"media.autoplayRestoredFile.v1")}}
    var autoSubtitleAttempted=false
    @Published var reopenLastFile=UserDefaults.standard.object(forKey:"media.reopenLastFile") as? Bool ?? true{didSet{UserDefaults.standard.set(reopenLastFile,forKey:"media.reopenLastFile")}}
    @Published var restoreLastPosition=UserDefaults.standard.object(forKey:"media.restoreLastPosition") as? Bool ?? true {didSet{UserDefaults.standard.set(restoreLastPosition,forKey:"media.restoreLastPosition")}}
    @Published var resumeUnfinishedVideos=UserDefaults.standard.bool(forKey:"media.resumeUnfinishedVideos.v1"){didSet{UserDefaults.standard.set(resumeUnfinishedVideos,forKey:"media.resumeUnfinishedVideos.v1")}}
    @Published var startupVideo:MediaEntry?={
        guard let data=UserDefaults.standard.data(forKey:"media.startupVideo.v1"),
              let entry=try? JSONDecoder().decode(MediaEntry.self,from:data),LibraryTools.canPinStartupVideo(entry) else{return nil}
        return entry
    }()
    var startupRestored=false
    var startupPausedRestoreGeneration:UUID?
    @Published var externalOpenRevision=0
    @Published var externalFolderEntries:[MediaEntry]=[]{didSet{libraryRevision &+= 1}}
    var externalFolderScan:Task<Void,Never>?
    let legacyEagerExternalFolderScan=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerExternalFolderScan")
    var sessionEntryData:Data?
    @Published var hiddenFolders=Set(UserDefaults.standard.stringArray(forKey:"media.hiddenFolders") ?? []) {
        didSet{
            hiddenFolderPrefixes=hiddenFolders.map{$0.hasSuffix("/") ? $0:$0+"/"}
            libraryRevision &+= 1
        }
    }
    var hiddenFolderPrefixes:[String]=(UserDefaults.standard.stringArray(forKey:"media.hiddenFolders") ?? []).map{$0.hasSuffix("/") ? $0:$0+"/"}
    @Published var folderPaths: [String] = UserDefaults.standard.stringArray(forKey:"media.scanFolders") ?? []
    @Published var repeatMode=OMPRepeatMode(rawValue:UserDefaults.standard.integer(forKey:"media.repeatMode")) ?? .off {
        didSet{UserDefaults.standard.set(repeatMode.rawValue,forKey:"media.repeatMode")}
    }
    var endHandled=false
    let endObserver=OMPPlaybackEndObserver()
    var endEventGeneration=UUID()
    var userPausedPlayback=false
    var audioClockPosition=0.0
    var audioClockChanged=Date()
    var audioSeekUntil=Date.distantPast
    var repeatRewindDeadline=Date.distantPast
    var observedPlayback=false
    var lastPlayingPosition=0.0
    var lastPlayingLength=0.0
    @Published var shuffle = UserDefaults.standard.bool(forKey:"media.shuffle"){didSet{UserDefaults.standard.set(shuffle,forKey:"media.shuffle")}}
    @Published var photo: NSImage?
    // Photo browsing must not serialize history or resume state on every frame.
    var photoHistoryTimer:Timer?
    var lastRecordedPhotoID:String?
    let photoDecodeCache:NSCache<NSString,NSImage> = {
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        let cache=NSCache<NSString,NSImage>();cache.totalCostLimit=(low ? 160:320)*1024*1024;cache.countLimit=low ? 10:18;return cache
    }()
    private let photoNeighborEpochLock=NSLock()
    private var photoNeighborEpochValue:UInt64=0
    func bumpPhotoNeighborEpoch()->UInt64{
        photoNeighborEpochLock.lock();defer{photoNeighborEpochLock.unlock()}
        photoNeighborEpochValue &+= 1
        return photoNeighborEpochValue
    }
    func currentPhotoNeighborEpoch()->UInt64{
        photoNeighborEpochLock.lock();defer{photoNeighborEpochLock.unlock()}
        return photoNeighborEpochValue
    }
    let photoDecodeQueue=DispatchQueue(label:"omp.photo.neighbors",qos:.utility)
    let photoNativeCache:NSCache<NSString,NSImage> = {
        let low=ProcessInfo.processInfo.physicalMemory<=8*1024*1024*1024
        let cache=NSCache<NSString,NSImage>();cache.totalCostLimit=(low ? 64:144)*1024*1024;cache.countLimit=low ? 2:4;return cache
    }()
    var photoKeyHeld=false
    var photoRequestedAt=0.0
    var photoDecodePending=Set<String>()
    var photoKeyboardTarget:MediaEntry?
    var photoKeyboardPresentedID:String?
    var photoKeyboardPending:MediaEntry?
    var photoKeyboardBusy=false
    var photoKeyboardEpoch=UUID()
    let photoForegroundQueue=DispatchQueue(label:"omp.photo.visible",qos:.userInitiated)
    let photoFullQueue=DispatchQueue(label:"omp.photo.full",qos:.userInitiated)
    var photoFullTimer:Timer?
    var photoFullBusy=false
    var photoFullInFlightID:String?
    var photoFullInFlightEpoch:UUID?
    var photoFullPending:MediaEntry?
    @Published var photoMusic:MediaEntry?
    @Published var photoMusicPlaying=false
    @Published var photoMusicElapsed=0.0
    @Published var photoMusicDuration=0.0
    var photoMusicQueue:[MediaEntry]=[]
    var photoMusicObserved=false
    var photoMusicEndHandled=false
    var photoMusicStart=Date.distantPast
    @Published var slideshowRunning=false
    @Published var slideshowIndex=0
    @Published var slideshowCount=0
    @Published var slideshowCompanion:NSImage?
    @Published var slideshowCurrentEffect="fade"
    @Published var slideshowStepSerial:UInt64=0
    var slideshowEffectPreference="fade"
    var slideshowPairPortraits=false
    var slideshowIncludeVideos=true
    var slideshowVideoAudioMode="duck"
    var slideshowStepping=false
    var slideshowEpoch=UUID()
    var slideshowPrefetchPending=Set<String>()
    var slideshowVideoMusicPlayer:VLCMediaPlayer?
    var slideshowSavedMusic:(entry:MediaEntry,position:Double,wasPlaying:Bool)?
    var slideshowPortraitCache:[String:Bool]=[:]
    var slideshowFrameStarts:[Int]=[]
    var slideshowFrameSpan=1
    var slideshowPairedStartIndex:Int?=nil
    var slideshowTimer:Timer?
    @Published var videoLoadingPercent:Int=0
    @Published var videoLoadingVisible:Bool=false
    var videoLoadingStartedAt:TimeInterval=0
    // Serialize rapid slideshow navigation so repeated Next/Previous input
    // cannot overlap photo publication and SwiftUI TV layout work.
    var slideshowTransitionBusy=false
    var slideshowPendingSteps=0
    var slideshowRows:[MediaEntry]=[]
    var slideshowInterval=5.0
    var slideshowLoop=true
    let coverState=OMPCoverState()
    @Published var lyrics: [TimedLyric] = []
    @Published var plainLyrics = ""
    @Published var loadingSongInfo=false
    @Published var lyricOffset: Double = 0
    @Published var subtitleOffset: Double = 0
    var lyricOffsets = UserDefaults.standard.dictionary(forKey:"media.lyricOffsets.v1") as? [String:Double] ?? [:]
    var subtitleOffsets = UserDefaults.standard.dictionary(forKey:"media.subtitleOffsets.v1") as? [String:Double] ?? [:]
    @Published var seekTarget:Double?
    var seekDeadline=Date.distantPast
    var pausedLocalSeek:Double?
    var seekFadeTimer:Timer?
    var seekGain=1.0
    var fadeRequested:Double?
    var fadePhase=0
    var fadeStart=ProcessInfo.processInfo.systemUptime
    var fadeStartGain=1.0
    var completedSeekFades=0
    let seekFadeOut=0.24
    let seekFadeIn=0.36
    var trackTimer:Timer?
    var trackGain=1.0
    var pendingTrack:MediaEntry?
    var trackPhase=0
    var trackStarted=0.0
    var trackFromGain=1.0
    weak var lastAppliedAudio:AnyObject?
    var lastAppliedAudioVolume:Int32?
    // Session-only LAN receiver routing; never persist or alter macOS hardware volume.
    var lanTVAudioActive=false
    // Distinguish an actual music seek from transient receiver clock corrections.
    var lanLyricSeekRevision=UUID()
    @Published var autoFindSubtitles = UserDefaults.standard.object(forKey:"media.autoFindSubtitles") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoFindSubtitles,forKey:"media.autoFindSubtitles") }
    }
    @Published var subtitleChoices: [SubtitleChoice] = []
    @Published var localSubtitles: [URL] = []
    @Published var subtitleLanguage = UserDefaults.standard.string(forKey:"media.subtitleLanguage") ?? "vi" { didSet { UserDefaults.standard.set(subtitleLanguage,forKey:"media.subtitleLanguage") } }
    @Published var onlineMetadata = UserDefaults.standard.bool(forKey:"media.onlineMetadata") { didSet { UserDefaults.standard.set(onlineMetadata,forKey:"media.onlineMetadata") } }
    @Published var tmdbKey = ""
    @Published var subtitleKey = ""
    @Published var subdlKey = ""
    @Published var subtitleToken = ""
    let metadataStatusModel=OMPMetadataStatus()
    @Published var artist = ""
    @Published var trackTitle = ""
    @Published var quickControls = UserDefaults.standard.bool(forKey:"media.quickControls") {
        didSet { UserDefaults.standard.set(quickControls,forKey:"media.quickControls");syncSystemControls(forceStartup:true) }
    }
    @Published var combinedQuickControls = UserDefaults.standard.bool(forKey:"media.combinedQuickControls") {
        didSet { UserDefaults.standard.set(combinedQuickControls,forKey:"media.combinedQuickControls");syncSystemControls(forceStartup:true) }
    }
    var artRevisions:[String:Int]=[:]
    // Keep the original broad notification for explicit edits and file
    // invalidation. Automatic artwork for unrelated songs is targeted.
    var libraryMetadataTask:Task<Void,Never>?
    @Published var embedMusicMetadata=UserDefaults.standard.bool(forKey:"media.embedMusicMetadata.v1"){didSet{
        UserDefaults.standard.set(embedMusicMetadata,forKey:"media.embedMusicMetadata.v1")
        if embedMusicMetadata{metadataAttempts.removeAll();scheduleLibraryMetadata()}
    }}
    var musicTagTask:Task<Void,Never>?
    var nextMusicTagCheck=Date.distantPast
    var musicTagAttempts=[String:String]()
    var localPresentationVisible=true
    var nextLibraryMetadataCheck=Date.distantPast
    let legacyResumeMetadataSweep=UserDefaults.standard.bool(forKey:"media.metadata.legacyResumeSweep")
    let legacyPausedResumeSweep=UserDefaults.standard.bool(forKey:"media.metadata.legacyPausedResumeSweep")
    var metadataAttempts:[String:Date]=[:]
    // Automatic canonical metadata is a recoverable cache. Preserve immediate
    // in-memory publication and FIFO disk snapshots without serializing the
    // entire dictionary on the playback/presentation actor.
    let resolvedSongPersistence=DispatchQueue(label:"org.openprojects.mediaplayer.resolvedSongs",qos:.utility)
    @Published var resolvedSongs = UserDefaults.standard.dictionary(forKey:"media.resolvedSongs") as? [String:[String]] ?? [:] {didSet{libraryRevision &+= 1}}
    @Published var metadataOverrides = UserDefaults.standard.dictionary(forKey:"media.metadataOverrides") as? [String:[String]] ?? [:] {didSet{libraryRevision &+= 1}}
    var playbackRevision:UInt64=0
    @Published var playbackList:[MediaEntry]=[]{didSet{playbackRevision &+= 1}}
    var explicitPlaybackList=false{didSet{if oldValue != explicitPlaybackList{playbackRevision &+= 1}}}
    var mixedPlaylist=false{didSet{if oldValue != mixedPlaylist{playbackRevision &+= 1}}}
    var playedBack:[MediaEntry]=[]
    var playedForward:[MediaEntry]=[]
    let systemControls=PlayerSystemControls()
    var systemControlsStarted=false
    var systemControlsStartupPending=false
    let legacyEagerSystemControls=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerSystemControls")
    @Published var selectedSubtitle = ""
    var subtitleSourceURL:URL?
    struct WarmMusicInfo{
        var title:String
        var artist:String
        var album:String
        var cover:NSImage?
        var timed:[TimedLyric]
        var plain:String
    }
    var warmMusicInfo:[String:WarmMusicInfo]=[:]
    var warmMusicOrder:[String]=[]
    var musicNeighborTask:Task<Void,Never>?
    // Priority artwork/lyric work owns a short-lived reservation per item.
    // Tokens prevent cancellation of an older task from clearing a newer one.
    var priorityMusicWork:[String:Set<UUID>]=[:]
    let legacyParallelMusicEnrichment=UserDefaults.standard.bool(forKey:"media.metadata.legacyParallelMusicEnrichment")
    @Published var musicArtworkPending=false
    var musicSwipePresentationID:String?
    var preparedMusicMedia:[String:VLCMedia]=[:]
    var preparedMusicURLs:[String:URL]=[:]
    var enrichmentTask: Task<Void,Never>?
    var subtitleTask: Task<Void,Never>?
    var tempSubtitles: [URL] = []
    var scanGeneration = UUID()
    var startupLibraryRefreshPending=false
    var startupLibraryExternalPending=false
    let startupVideoPriorityCreatedAt=ProcessInfo.processInfo.systemUptime
    var startupVideoPriorityGeneration:UUID?
    var startupVideoPriorityDeadline:Double=0
    var startupVideoPriorityReleasedAt:Double?
    let legacyEagerLibraryRefresh=UserDefaults.standard.bool(forKey:"media.startup.legacyEagerLibraryRefresh")
    var remoteTask: Task<Void,Never>?
    @Published var current: MediaEntry?{
        didSet{
            sessionEntryData=nil
            if oldValue?.id != current?.id{setMediaViewport(OMPViewportTransform())}
        }
    }
    @Published var playing = false
    let playbackClock=OMPPlaybackClock()
    @Published var duration: Double = 0
    let volumeState=OMPVolumeState()
    static let volumePersistence=DispatchQueue(label:"org.openprojects.mediaplayer.volume",qos:.utility)
    var volumePersistWork:DispatchWorkItem?
    var systemVolumeLink:OMPSystemVolumeLink?
    var systemVolumeActive=false
    // Cast gain is scoped to the active renderer, not the Mac output device.
    var latestSystemVolume:Double?
    var castVolume=0.8
    var localLastAudibleBeforeCast=0.8
    var castVolumeReadAfter:TimeInterval=0
    var localVolume=UserDefaults.standard.object(forKey:"media.volume") as? Double ?? 0.8
    var lastAudibleVolume=0.8
    @Published var speed: Float = 1 { didSet { if playing { player.rate = speed } } }
    // Diagnostic/status text has no SwiftUI or Combine consumers. VLC may
    // alternate playing/buffering while the audio clock advances normally;
    // do not invalidate the entire player graph for those internal strings.
    // Actual playback, loading and recovery flags remain published.
    var status = "Ready to play"
    var timer: Timer?
    var previousState: VLCMediaPlayerState?
    var smokeRecorded = false
    var smokeSeekFrames:UInt?
    var smokeSeekBefore:Double?
    var smokeTicks = 0
    var playbackGeneration = UUID()
    // Keep the latest requested IPTV channel separate from the active decoder.
    var streamSwitchTarget:MediaEntry?
    var streamSwitchTimer:Timer?
    var outgoingStreamPlayer:VLCMediaPlayer?
    var outgoingStreamDeadline:TimeInterval=0
    var outgoingStreamClearTimer:Timer?
    var lastStreamOpenAt = -Double.infinity
    var streamOpeningDeadline:Date?
    var streamStartupTimedOut=false
    var streamStartupRetries=0
    var streamFaultSince:TimeInterval?
    var streamHealthySince:TimeInterval?
    var streamRuntimeRetries=0
    struct OMPBestStreamVariant: Codable {
        let url: String
        let height: Int
        let updatedAt: Double
    }
    lazy var bestStreamVariants: [String: OMPBestStreamVariant] = {
        guard let data = UserDefaults.standard.data(forKey: "media.streamBestVariant.v1"),
              let decoded = try? JSONDecoder().decode([String: OMPBestStreamVariant].self, from: data) else { return [:] }
        return decoded
    }()
    func streamChannelKey(_ item: MediaEntry) -> String {
        item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    func recordBestStreamVariantIfHealthy(_ item: MediaEntry) {
        guard item.kind == .streams, !casting, player.isPlaying else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if streamHealthySince == nil { streamHealthySince = now; return }
        guard let since = streamHealthySince, now - since >= 3.0 else { return }
        let h = Int(player.videoSize.height)
        guard h >= 480 else { return }
        let key = streamChannelKey(item)
        guard !key.isEmpty else { return }
        if let existing = bestStreamVariants[key], existing.height > h { return }
        if let existing = bestStreamVariants[key], existing.height == h, existing.url == item.url.absoluteString { return }
        bestStreamVariants[key] = OMPBestStreamVariant(url: item.url.absoluteString, height: h, updatedAt: Date().timeIntervalSince1970)
        let snapshot = bestStreamVariants
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: "media.streamBestVariant.v1")
            }
        }
        debugEvent("saved best IPTV variant \(h)p for \(key)")
    }
    var streamClockPosition:Double?
    var streamClockProgressAt:TimeInterval?
    var streamClockHasAdvanced=false
    var pendingVideo = false
    var videoPendingSince:Date?
    // Bounded, local diagnostics. Never record file paths, URLs, tokens or media content.
    @Published var debugEnabled=UserDefaults.standard.bool(forKey:"media.debugEnabled"){
        didSet{UserDefaults.standard.set(debugEnabled,forKey:"media.debugEnabled");if !debugEnabled{debugEvents.removeAll();debugLastSignature=""};debugSampleTime = .distantPast}
    }
    // Explicit field diagnosis, independent of benchmark IPC and screenshot capture.
    // No media identity, no pixel reads and no playback policy change.
    static let fieldTraceEnabled=ProcessInfo.processInfo.arguments.contains("--omp-field-trace")
    var fieldTraceLast:TimeInterval = -.infinity
    var fieldTraceCount=0
    var fieldTraceEventCount=0
    var fieldLastVout=false
    var nativeSettledGeneration:UUID?
    var nativeSettleQueuedGeneration:UUID?
    var debugEvents:[String]=[]
    var debugSampleTime=Date.distantPast
    var debugLastSignature=""
    var videoRecoveryAttempts=0
    @Published var videoStartupFailed=false
    var hiddenSince:TimeInterval?
    var suspendedVideo:(generation:UUID,track:Int32,subtitle:Int32)?
    var videoRestoreGraceUntil:TimeInterval=0
    var videoRestoreRetryAt:TimeInterval=0
    var videoRestoreDeadline:TimeInterval=0
    var videoSuspendRetryAt:TimeInterval=0
    var videoRestoreRetry:(generation:UUID,track:Int32,subtitle:Int32)?
    var benchmarkPreferNativeVideo=false
    var softwareDecode = false
    @Published var useFrameOutput = false
    let frameOutput = OMPFrameView(frame:.zero)
    weak var nativeDrawable: VLCVideoView?
    var videoHost:OMPVideoHost?
    weak var mainVideoContainer:OMPVideoContainer?
    var videoHostInPiP=false
    // Notify the PiP geometry owner of the actual selected item before the
    // existing playback engine is reset, including auto-next and shuffle.
    var pipPrepareIncoming:((MediaEntry)->Void)?
    @Published var videoHostOnTV=false
    weak var tvVideoContainer:OMPVideoContainer?
    weak var tvPresentationWindow:NSWindow?
    var videoSurfaceGeneration=UUID()
    var debugPiPReturnStage="idle"
    var pipReturnPlayback:UUID?
    var pipReturnReady=false
    // Preserve the selected ES while VLC releases its previous native vout.
    // Complete a pending restoration before another window transfer begins.
    var pendingPiPTrackRestore:(()->Void)?
    var pipTransferTeardown:UUID?
    static let legacyInitialSurfaceMove=UserDefaults.standard.bool(forKey:"media.video.legacyInitialSurfaceMove")
    weak var connectedVideoWindow:NSWindow?
    weak var connectedVideoParent:NSView?
    weak var connectedVideoPlayer:VLCMediaPlayer?
    // The main representable has already synchronized its surface and
    // sizing before this check. Reconnect only for attachment/start/recovery
    // work; unrelated library and sheet publications do not need a second
    // main-queue hop or another native synchronization pass.
    var videoOutputDeadline: Date?
    var videoStartedAt:Date?
    // Native vout readiness alone is not evidence that playback has started.
    // Observe only the initial zero-clock interval of an unmodified local
    // playback session; never manufacture clock progress for the UI or IPC.
    var startupZeroClockArmed=false
    var startupZeroClockSince:TimeInterval?
    var startupZeroClockSamples=0
    var debugStartupZeroClockStatus="idle"
    // Fixed diagnostic bits, no private media identity or playback policy changes.
    var debugStartupZeroClockBlockerMask=0
    var startupNativeLoss=OMPStartupNativeLoss()
    var startupNativeLossArmed=false
    var startupNativeLossBegin:Double=0
    var startupNativeRefresh:OMPStartupNativeRefresh?
    var startupNativeRefreshTraceStatus=""
    var videoOutputRetryPosition: Double?
    var outputFailureReported = false
    init() {
        let measure=OMPBenchmark.directory != nil
        var phase=ProcessInfo.processInfo.systemUptime
        if measure{benchmarkStartupPhases["startup_properties_ms"]=(phase-benchmarkStartupPropertiesBegin)*1000}
        func mark(_ key:String){
            guard measure else{return}
            let now=ProcessInfo.processInfo.systemUptime
            benchmarkStartupPhases[key]=(now-phase)*1000;phase=now
        }
        if !OMPLaunchFlags.ci {
            // First launch scans only standard user media folders. An explicit
            // empty saved list means the user disabled scanning; never re-enable it.
            if UserDefaults.standard.object(forKey:"media.scanFolders") == nil {
                folderPaths = Self.defaultMediaFolders()
                UserDefaults.standard.set(folderPaths,forKey:"media.scanFolders")
            }
            startupLibraryRefreshPending=true
            if legacyEagerLibraryRefresh{startInitialLibraryRefreshIfReady(force:true)}
            else{
                // Snapshot decoding, library traversal and thumbnail warming
                // compete with initial playback. Bound the wait even when
                // restoration or native video output never becomes ready.
                Task { @MainActor [weak self] in
                    do{try await Task.sleep(nanoseconds:1_500_000_000)}catch{return}
                    guard let self,await self.waitForStartupVideoPriority(settleDelay:1.2) else{return}
                    self.startInitialLibraryRefreshIfReady(force:true)
                }
            }
        }
        mark("startup_folder_setup_ms")
        history=savedHistory
        pruneUnavailableRecentHistory()
        mark("startup_history_ms")
        rebuildSourceVisibility()
        mark("startup_visibility_ms")
        seedStartupStreamQueue()
        mark("startup_stream_queue_ms")
        scanTimer = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in
            guard let self,self.localPresentationVisible,self.autoRefresh,!self.scanning,!OMPLaunchFlags.ci else{return}
            self.rescan()
        }
        configurePlaybackTimer()
        mark("startup_timers_ms")
        recordStartupElapsed("startup_player_init_elapsed_ms")
        if !OMPLaunchFlags.ci {
            if legacyEagerSystemControls{syncSystemControls(forceStartup:true)}
            else{
                // MediaRemote, CoreAudio and status items can synchronously
                // cross process boundaries. Let the first document/window
                // establish playback before doing this non-renderer work.
                systemControlsStartupPending=true
                Task { @MainActor [weak self] in
                    do{try await Task.sleep(nanoseconds:1_000_000_000)}catch{return}
                    guard let self,await self.waitForStartupVideoPriority(settleDelay:0.5),!self.systemControlsStarted else{return}
                    self.syncSystemControls(forceStartup:true)
                }
            }
        }
        installMemoryPressureWatchdog()
        startSystemVolumeLinkIfAllowed()
    }
    // Never change the host volume during a scored audit. If the runner
    // leaves this process open after finishing, normal controls resume.
    deinit { memoryPressureSource?.cancel();streamSwitchTimer?.invalidate();photoFullTimer?.invalidate();photoHistoryTimer?.invalidate();sleepTimer?.invalidate();castScanTimer?.invalidate();castPhotoPlayerStorage?.stop();slideshowVideoMusicPlayer?.stop();castDiscovery.stop();if let url=castPhotoURL{try? FileManager.default.removeItem(at:url)};endObserver.invalidate();slideshowTimer?.invalidate();warmupTask?.cancel();libraryMetadataTask?.cancel();trackTimer?.invalidate();seekFadeTimer?.invalidate();timer?.invalidate();scanTimer?.invalidate(); musicNeighborTask?.cancel(); enrichmentTask?.cancel(); subtitleTask?.cancel(); outgoingStreamClearTimer?.invalidate();outgoingStreamPlayer?.stop(); player.stop(); frameOutput.detach(player); tempSubtitles.forEach{try? FileManager.default.removeItem(at:$0)} }
    // Local music duration is normally constant after opening. Keep a short
    // bounded cache of the two native duration queries, not the playback clock.
    var musicDurationSample:(generation:UUID,uptime:TimeInterval,length:Double)?
    var streamDurationSample:(generation:UUID,uptime:TimeInterval,length:Double,visible:Bool)?
    let legacyStreamDurationPolling=UserDefaults.standard.bool(forKey:"media.transport.legacyStreamDurationPolling")
    let legacyVideoClockInvalidation=UserDefaults.standard.bool(forKey:"media.transport.legacyVideoClockInvalidation")
    let legacyHiddenPausePolling=UserDefaults.standard.bool(forKey:"media.transport.legacyHiddenPausePolling")
    struct NavigationCacheKey:Equatable{
        let revision:UInt64
        let playbackRevision:UInt64
        let kind:MediaKind?
        let explicit:Bool
    }
    var navigationCache:(key:NavigationCacheKey,rows:[MediaEntry],ids:Set<String>)?
    var musicListCache:(revision:UInt64,playbackRevision:UInt64,current:MediaEntry?,rows:[MediaEntry])?
    var fileSharePicker:NSSharingServicePicker?
    var fallbackSongTitles:[String:String]=[:]
    var selectedLyrics:[String:OMPSelectedLyric]={
        guard let data=UserDefaults.standard.data(forKey:"media.selectedLyrics"),let rows=try? JSONDecoder().decode([String:OMPSelectedLyric].self,from:data) else{return [:]}
        return rows
    }()
    var automaticLyrics:[String:OMPSelectedLyric]={
        guard let data=UserDefaults.standard.data(forKey:"media.automaticLyrics.v2"),let rows=try? JSONDecoder().decode([String:OMPSelectedLyric].self,from:data) else{return [:]}
        return rows
    }()
    // Automatic lyrics are a recoverable cache. Keep UI reads immediately
    // consistent; serialize snapshots in FIFO order off the presentation
    // thread. Explicitly selected lyrics retain their synchronous saves.
    let automaticLyricPersistence=DispatchQueue(label:"org.openprojects.mediaplayer.automaticLyrics",qos:.utility)
    var pendingHistoryEntries:[MediaEntry]=[]
    var pendingHistoryQueued=false
}
