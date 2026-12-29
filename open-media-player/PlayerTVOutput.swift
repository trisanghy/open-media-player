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

struct OMPTVNativeVideo:NSViewRepresentable{
    @ObservedObject var state:PlayerState
    let sizingMode:String
    let viewport:OMPSharedMediaViewport
    final class Coordinator{
        weak var state:PlayerState?
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPVideoContainer{
        let host=state.videoHost ?? OMPVideoHost(frames:state.frameOutput)
        state.videoHost=host;state.nativeDrawable=host.native
        let container=OMPVideoContainer(host:host,attach:false)
        context.coordinator.state=state
        return container
    }
    func updateNSView(_ container:OMPVideoContainer,context:Context){
        DispatchQueue.main.async{[weak container,weak state] in
            guard let state,let container,let window=container.window,window === state.tvPresentationWindow,!state.videoHostInPiP,!state.casting,
                  state.current?.kind == .video || state.current?.kind == .streams else{return}
            let changed=state.tvVideoContainer !== container || container.host.superview !== container
            if state.tvVideoContainer !== container{state.tvVideoContainer=container}
            if !state.videoHostOnTV{state.videoHostOnTV=true}
            if changed{container.restoreHost()}
            let host=container.host
            host.sizingMode=sizingMode;host.sizingPlayer=state.player;host.nativeOutput = !state.useFrameOutput
            host.native.isHidden=state.useFrameOutput;host.frames.isHidden = !state.useFrameOutput
            host.setSharedViewport(state.sharedMediaViewport);host.applySizingIfNeeded()
            state.reconnectVideoSurface(host,afterWindowMove:changed)
        }
    }
    static func dismantleNSView(_ container:OMPVideoContainer,coordinator:Coordinator){
        guard let state=coordinator.state else{return}
        DispatchQueue.main.async{[weak state] in
            guard let state,state.tvVideoContainer === container else{return}
            state.tvVideoContainer=nil;state.videoHostOnTV=false
            if let main=state.mainVideoContainer{
                main.restoreHost();main.host.setViewportTransform(state.sharedMediaViewport.transform);state.reconnectVideoSurface(main.host,afterWindowMove:true)
            }else{container.host.removeFromSuperview()}
        }
    }
}

// The cover tint updates only on artwork changes, not playback-clock ticks.
private struct OMPTVTimeline:View{
    let model:OMPCoverState
    let clock:OMPPlaybackClock
    let duration:Double
    // Use the existing SDK-compatible SwiftUI.State alias, not the shadowed State name.
    @OMPState private var tint=Color(white:0.65)
    var body:some View{
        OMPPlaybackClockReader(clock:clock){elapsed in
            GeometryReader{bar in
                let fraction=duration.isFinite && duration>0 && elapsed.isFinite ? min(1,max(0,elapsed/duration)):0
                ZStack(alignment:.leading){
                    Capsule().fill(tint.opacity(0.16))
                    Capsule().fill(tint.opacity(0.48)).frame(width:bar.size.width*CGFloat(fraction))
                }
            }
        }.frame(height:3).padding(.horizontal,18).padding(.bottom,12)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onReceive(model.images){image in
                let color=OMPCoverAverageTint.color(image) ?? NSColor(white:0.65,alpha:1)
                tint=Color(nsColor:color.blended(withFraction:0.25,of:.white) ?? color)
            }
    }
}
/* Passive TV presentation. Same fullscreen content as Mac, with only a timeline. */
struct OMPTVPresentation:View{
    @ObservedObject var state:PlayerState
    @ObservedObject var output:OMPTVOutput
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    @AppStorage("media.theme") private var theme="Graphite Purple"
    @AppStorage("media.spectrum.enabled") private var spectrumEnabled=true
    @AppStorage("media.spectrum.style") private var spectrumStyle=1
    @AppStorage("media.view.showLyrics.v1") private var showLyrics=true
    @AppStorage("media.view.expandedLyrics.v1") private var expandedLyrics=false
    @AppStorage("media.fullscreenLyricFontSize") private var fullscreenLyricFontSize=0.0
    @AppStorage("media.fullscreenLyricLineSpacing") private var fullscreenLyricLineSpacing = -1.0
    @AppStorage("media.lyricBold") private var lyricBold=false
    @AppStorage("media.lyricCentered") private var lyricCentered=false
    @AppStorage("media.lyricFontFamily") private var lyricFontFamily="system"
    @AppStorage("media.transport.fullscreenButtonScale.v1") private var buttonScale=1.0
    @AppStorage("media.transport.fullscreenHeightScale.v1") private var heightScale=1.0
    @AppStorage("media.videoSizing") private var videoSizing="fit"
    private var reduceMotion:Bool{systemReduceMotion || !effectsEnabled}
    private var typography:OMPLyricTypography{
        OMPLyricTypography(size:min(100,max(12,fullscreenLyricFontSize>=12 ? fullscreenLyricFontSize:16)),spacing:min(50,max(0,fullscreenLyricLineSpacing>=0 ? fullscreenLyricLineSpacing:9)),bold:lyricBold,centered:lyricCentered,family:lyricFontFamily)
    }
    var body:some View{
        GeometryReader{geo in
            let palette=OMPMusicPalette(theme:theme)
            let base=OMPMusicLayoutMetrics.transportBaseHeight(heightScale)
            let scale=OMPMusicLayoutMetrics.transportScale(geo.size,fullscreen:true,buttonPreference:buttonScale,baseHeight:base)
            let m=OMPMusicLayoutMetrics(size:geo.size,fullscreen:true,showCard:showLyrics,expandedLyrics:expandedLyrics,spectrumEnabled:spectrumEnabled,spectrumStyle:spectrumStyle,controlsVisible:false,controlScale:scale,transportBase:base)
            ZStack{
                Color.black
                if state.current?.kind == .music{
                    OMPCoverBackdropReader(model:state.coverState,songID:state.current?.id,reduceMotion:reduceMotion).equatable()
                    OMPMusicPresentationLayout(state:state,songID:state.current?.id,playing:state.playing,metrics:m,reduceMotion:reduceMotion,refreshRate:60){
                        OMPMusicArtworkColumn(songID:state.current?.id,title:state.trackTitle.isEmpty ? (state.current?.name ?? I18n.text("Ready to play.")):state.trackTitle,artist:state.artist.isEmpty ? " ":state.artist,compact:m.compact,coverSize:m.artSize,actionScale:m.actionScale){
                            OMPAlbumCoverReader(model:state.coverState,size:m.artSize,accent:palette.accent,panel:palette.panel,
                                spectrum:m.radial ? OMPSpectrumView(state:state,style:spectrumStyle,reduceMotion:reduceMotion,recordRim:true,refreshRate:60):nil,
                                songID:state.current?.id,artworkPending:state.musicArtworkPending).equatable()
                        } actions:{
                            Color.clear.frame(height:40*m.actionScale).accessibilityHidden(true)
                        }
                    } lyrics:{
                        OMPMusicLyricsContent(clock:state.playbackClock,songID:state.current?.id,lines:state.lyrics,plainLyrics:state.plainLyrics,lyricOffset:state.lyricOffset,loadingSongInfo:state.loadingSongInfo,seek:state.seekLyric,typography:typography,timeOffset:output.offset,canSeek:false,fullscreen:true,accent:palette.accent){
                            Spacer(minLength:0)
                            VStack(spacing:12){
                                Image(systemName:"music.note.list").font(.system(size:31)).foregroundStyle(palette.accent.opacity(0.75))
                                Text(I18n.text("No lyrics available")).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity)
                            Spacer(minLength:0)
                        }
                    }
                    .overlay(alignment:.bottom){
                        OMPTVTimeline(model:state.coverState,clock:state.playbackClock,duration:state.duration)
                    }
                }else if state.current?.kind == .photos{
                    if let photo=state.photo{
                        let paired=state.slideshowRunning && state.slideshowCompanion != nil
                        let dimensions=paired ? geo.size:photo.size
                        OMPMediaViewportReader(model:state.viewportState){shared in
                        let viewport=shared.mapped(to:geo.size,mediaSize:dimensions)
                        let fit=OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:Double(geo.size.width),viewportHeight:Double(geo.size.height))
                        let scale=CGFloat(viewport.zoom*viewport.rotationFit(width:fit.0,height:fit.1,viewportWidth:Double(geo.size.width),viewportHeight:Double(geo.size.height)))
                        ZStack{
                            if paired,let companion=state.slideshowCompanion{
                                let fit=OMPSlideshowPairLayout.sizes(OMPSlideshowPairLayout.pixelSize(photo),OMPSlideshowPairLayout.pixelSize(companion),in:geo.size,gap:8)
                                HStack(spacing:8){
                                    Image(nsImage:photo).resizable().scaledToFit().frame(width:fit.0.width,height:fit.0.height)
                                    Image(nsImage:companion).resizable().scaledToFit().frame(width:fit.1.width,height:fit.1.height)
                                }.frame(width:geo.size.width,height:geo.size.height,alignment:.center)
                            }else{Image(nsImage:photo).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)}
                        }.frame(width:geo.size.width,height:geo.size.height)
                            .scaleEffect(scale).rotationEffect(.degrees(viewport.degrees))
                            .offset(x:CGFloat(viewport.x),y:CGFloat(viewport.y))
                            .frame(width:geo.size.width,height:geo.size.height).clipped()
                            .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
                        }
                    }
                }else if state.current?.kind == .video || state.current?.kind == .streams{
                    if !state.casting{
                        OMPMediaViewportReader(model:state.viewportState){shared in
                            OMPTVNativeVideo(state:state,sizingMode:videoSizing,viewport:shared).frame(maxWidth:.infinity,maxHeight:.infinity)
                        }
                    }
                }else{Text("Open Media Player").font(.system(size:36,weight:.semibold))}
            }.preferredColorScheme(.dark)
        }
    }
}

// Public CoreAudio APIs select the actual system output used by libVLC.
// The Control Center accessibility bridge only opens the user's requested
// system chooser; it never picks a device or changes other settings.
// Same Bonjour service discovery as Open IPTV Pro v4.21.1.
// A discovered receiver name is not proof of an established AirPlay session.
final class OMPAirPlayDiscovery:NSObject,ObservableObject,NetServiceBrowserDelegate{
    @Published private(set) var names:[String]=[]
    @Published private(set) var scanning=false
    private var browser:NetServiceBrowser?
    private var services:[String:String]=[:]
    private var timeout:DispatchWorkItem?
    func scan(){
        stop();services.removeAll();names=[];scanning=true
        let next=NetServiceBrowser()
        browser=next;next.delegate=self
        next.searchForServices(ofType:"_airplay._tcp.",inDomain:"local.")
        let work=DispatchWorkItem{[weak self] in self?.stop()}
        timeout=work;DispatchQueue.main.asyncAfter(deadline:.now()+4,execute:work)
    }
    func stop(){
        timeout?.cancel();timeout=nil
        let old=browser;browser=nil;old?.delegate=nil;old?.stop();scanning=false
    }
    private func key(_ service:NetService)->String{service.name+"\u{1f}"+service.domain+"\u{1f}"+service.type}
    private func publish(){
        var seen=Set<String>()
        names=services.values.sorted{$0.localizedStandardCompare($1) == .orderedAscending}.filter{seen.insert($0.lowercased()).inserted}
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didFind service:NetService,moreComing:Bool){
        guard self.browser === browser else{return}
        let name=service.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.count<=180 else{return}
        services[key(service)]=name;publish()
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didRemove service:NetService,moreComing:Bool){
        guard self.browser === browser else{return}
        services.removeValue(forKey:key(service));publish()
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didNotSearch errorDict:[String:NSNumber]){
        if self.browser === browser{stop()}
    }
}

enum OMPSystemRoutePicker{
    struct Output:Identifiable{
        let id:AudioDeviceID
        let name:String
        let transport:UInt32
    }
    static func current()->AudioDeviceID{
        var device:AudioDeviceID=0,size=UInt32(MemoryLayout<AudioDeviceID>.size)
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        _=AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&device)
        return device
    }
    static func outputs()->[Output]{
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var size:UInt32=0
        let system=AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system,&address,0,nil,&size)==noErr,size>0 else{return []}
        var devices=[AudioDeviceID](repeating:0,count:Int(size)/MemoryLayout<AudioDeviceID>.size)
        let result=devices.withUnsafeMutableBytes{bytes in AudioObjectGetPropertyData(system,&address,0,nil,&size,bytes.baseAddress!)}
        guard result==noErr else{return []}
        return devices.compactMap{device in
            var stream=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,mScope:kAudioObjectPropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
            var bytes:UInt32=0
            guard AudioObjectGetPropertyDataSize(device,&stream,0,nil,&bytes)==noErr,bytes>0 else{return nil}
            var property=AudioObjectPropertyAddress(mSelector:kAudioObjectPropertyName,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            var nameReference:Unmanaged<CFString>?
            var nameSize=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(device,&property,0,nil,&nameSize,&nameReference)==noErr,let reference=nameReference else{return nil}
            let name=reference.takeRetainedValue()
            property.mSelector=kAudioDevicePropertyTransportType
            var transport:UInt32=0;var transportSize=UInt32(MemoryLayout<UInt32>.size)
            _=AudioObjectGetPropertyData(device,&property,0,nil,&transportSize,&transport)
            return Output(id:device,name:name as String,transport:transport)
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }
    static func select(_ id:AudioDeviceID)->OSStatus{
        var device=id
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,UInt32(MemoryLayout<AudioDeviceID>.size),&device)
    }
}

// Offline visual guide; this is a schematic rather than a version-specific screenshot.
struct OMPAirPlayGuideView:View{
    let audio:Bool
    let vi:Bool
    let cancel:()->Void
    let proceed:()->Void
    private func t(_ vietnamese:String,_ english:String)->String{vi ? vietnamese:english}
    private func mockRow(_ icon:String,_ text:String,highlight:Bool=false)->some View{
        HStack(spacing:8){
            Image(systemName:icon).frame(width:20)
            Text(text).lineLimit(1)
            Spacer(minLength:4)
            if highlight{Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.accentColor)}
        }.font(.system(size:12,weight:highlight ? .semibold:.regular))
            .padding(8).background(highlight ? Color.accentColor.opacity(0.15):Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:6))
    }
    private var illustration:some View{
        VStack(spacing:0){
            HStack(spacing:5){
                Circle().fill(Color.red).frame(width:8,height:8)
                Circle().fill(Color.yellow).frame(width:8,height:8)
                Circle().fill(Color.green).frame(width:8,height:8)
                Spacer()
                Text(t("Cài đặt hệ thống","System Settings")).font(.system(size:11,weight:.medium))
                Spacer()
            }.padding(10).background(Color.primary.opacity(0.05))
            Divider()
            HStack(alignment:.top,spacing:12){
                VStack(alignment:.leading,spacing:5){
                    mockRow("wifi","Wi-Fi")
                    mockRow("bluetooth","Bluetooth")
                    mockRow(audio ? "speaker.wave.2":"display",audio ? t("Âm thanh","Sound"):t("Màn hình","Displays"),highlight:true)
                }.frame(width:140)
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width:1,height:130)
                VStack(alignment:.leading,spacing:8){
                    Text(audio ? t("Đầu ra","Output"):t("Màn hình","Displays")).font(.system(size:15,weight:.semibold))
                    if audio{
                        mockRow("laptopcomputer",t("Loa MacBook","MacBook speakers"))
                        mockRow("airplay.audio",t("Tên TV AirPlay","AirPlay TV"),highlight:true)
                    }else{
                        HStack(spacing:15){
                            Image(systemName:"laptopcomputer").font(.system(size:30))
                            Image(systemName:"tv").font(.system(size:36)).foregroundStyle(Color.accentColor)
                            Spacer()
                            Image(systemName:"plus.circle.fill").font(.system(size:20)).foregroundStyle(Color.accentColor)
                        }.padding(.vertical,3)
                        mockRow("tv",t("Thêm màn hình / TV","Add display / TV"),highlight:true)
                        Text(t("Sử dụng làm: Màn hình mở rộng","Use as: Extended display")).font(.system(size:11)).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(12)
        }.background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.primary.opacity(0.12)))
            .accessibilityLabel(t("Hình minh họa chọn thiết bị trong Cài đặt hệ thống","Illustration of choosing a device in System Settings"))
    }
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack(spacing:12){
                Image(systemName:audio ? "airplay.audio":"airplay.video").font(.system(size:27,weight:.medium))
                    .foregroundStyle(Color.accentColor).frame(width:50,height:50)
                    .background(Color.accentColor.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:4){
                    Text(audio ? t("Kết nối âm thanh AirPlay","Connect AirPlay audio"):t("Kết nối màn hình AirPlay","Connect an AirPlay display")).font(.system(size:20,weight:.semibold))
                    Text(t("Mac và TV cần ở cùng mạng Wi-Fi.","Mac and TV should be on the same Wi-Fi.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            illustration
            Text(t("Hình minh họa · Vị trí có thể khác theo macOS.","Illustration · Layout may vary by macOS version.")).font(.caption2).foregroundStyle(.secondary)
            Text(audio ? t("1. Trong Âm thanh → Đầu ra, chọn tên TV hoặc loa AirPlay.","1. In Sound → Output, choose your TV or AirPlay speaker."):t("1. Trong Màn hình, bấm + (Thêm màn hình) và chọn TV.","1. In Displays, click + (Add Display) and select your TV.")).fixedSize(horizontal:false,vertical:true)
            Text(audio ? t("2. Nhập mã trên TV nếu được yêu cầu. Âm thanh sẽ phát trên thiết bị đã chọn.","2. Enter the TV code if prompted. Audio plays on the selected device."):t("2. Chọn Màn hình mở rộng hoặc Phản chiếu. Khi kết nối trong lúc phát media, ứng dụng sẽ tự mở giao diện toàn màn hình phù hợp.","2. Choose Extended Display or Mirroring. When connecting during media playback, the app opens the corresponding fullscreen mode.")).fixedSize(horizontal:false,vertical:true)
            HStack{
                Text(t("Chỉ hiện ở lần đầu.","Shown on first use.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(t("Để sau","Not now"),action:cancel).keyboardShortcut(.cancelAction)
                Button(t("Mở cài đặt","Open Settings"),action:proceed).buttonStyle(OMPSidebarActionStyle(prominent:true)).keyboardShortcut(.defaultAction)
            }.padding(.top,4)
        }.padding(24).frame(width:520)
    }
}

final class OMPTVOutput:NSObject,ObservableObject,NSWindowDelegate{
    @Published private(set) var windowOpen=false
    @Published private(set) var address=""
    @Published private(set) var code=""
    @Published private(set) var status=""
    @Published var offset:Double=0
    private var window:NSWindow?
    private weak var state:PlayerState?
    private var listener:NWListener?
    // Network.framework cancels listeners asynchronously. Keep the retiring
    // instance alive until its cancelled event; never bind concurrently.
    private var retiringLANListener:NWListener?
    private var lanStartGeneration=UUID()
    private var pendingLANStart:(()->Void)?
    private var lanRetryWork:DispatchWorkItem?
    private var lastOwnedLANAddress:String?
    private var connections:[UUID:NWConnection]=[:]
    private var audioRequests=Set<UUID>()
    private var audioTrackID=""
    private var audioKey=""
    private var lanAudioOwner:String?
    private var lanAudioDeadline:TimeInterval=0
    private var lanAudioTimer:Timer?
    private var token=""
    private var lastControlTime = 0.0
    private static let receiverPort:UInt16=51788
    private static let pinKey="media.tvReceiver.pin.v1"
    private static let tokenKey="media.tvReceiver.token.v1"
    private static let enabledKey="media.tvReceiver.enabled.v1"
    private var failures=0
    private var failureWindow=Date()
    private var coverIdentity:ObjectIdentifier?
    private var coverData=""
    private var screenObserver:NSObjectProtocol?
    private var connectObserver:NSObjectProtocol?
    private var connectTimeout:DispatchWorkItem?
    @Published private(set) var waitingForDisplay=false
    static func displayID(_ screen:NSScreen)->CGDirectDisplayID?{
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    static func mirrorPeers()->Set<CGDirectDisplayID>{
        var count:UInt32=0
        guard CGGetOnlineDisplayList(0,nil,&count) == .success,count>0 else{return []}
        var ids=[CGDirectDisplayID](repeating:0,count:Int(count))
        guard CGGetOnlineDisplayList(count,&ids,&count) == .success else{return []}
        return Set(ids.prefix(Int(count)).filter{CGDisplayIsInMirrorSet($0) != 0})
    }
    func cancelDisplayWait(){
        if let connectObserver{NotificationCenter.default.removeObserver(connectObserver)}
        connectObserver=nil;connectTimeout?.cancel();connectTimeout=nil;waitingForDisplay=false
    }
    func awaitDisplay(state:PlayerState,host:NSWindow?,mirror:@escaping()->Void){
        cancelDisplayWait()
        let before=Set(NSScreen.screens.compactMap{Self.displayID($0)})
        let mirrors=Self.mirrorPeers()
        waitingForDisplay=true
        connectObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self,weak state,weak host] _ in
            guard let self,let state,self.waitingForDisplay else{return}
            let hostID=(host?.screen ?? NSScreen.main).flatMap{Self.displayID($0)}
            let peers=Self.mirrorPeers()
            if !peers.isEmpty,peers != mirrors,let hostID,peers.contains(hostID){
                self.cancelDisplayWait()
                if state.current != nil{mirror()}
                return
            }
            let added=NSScreen.screens.filter{screen in
                guard let id=Self.displayID(screen) else{return false}
                return !before.contains(id) && id != hostID && !peers.contains(id)
            }
            if added.count==1,let screen=added.first,state.current != nil{
                self.cancelDisplayWait();self.openDisplay(state:state,screen:screen)
            }
        }
        let timeout=DispatchWorkItem{[weak self] in self?.cancelDisplayWait()}
        connectTimeout=timeout;DispatchQueue.main.asyncAfter(deadline:.now()+90,execute:timeout)
    }
    private weak var displayState:PlayerState?
    private var previousDisplayAudio:AudioDeviceID?
    private var selectedDisplayAudio:AudioDeviceID?
    // Screen routing and sound routing are independent in macOS. Only auto-select
    // a unique, exact-name TV output; never guess among nearby receivers.
    private func connectDisplayAudio(_ screen:NSScreen,state:PlayerState){
        let current=OMPSystemRoutePicker.current()
        let name=screen.localizedName.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches=OMPSystemRoutePicker.outputs().filter{output in
            [kAudioDeviceTransportTypeAirPlay,kAudioDeviceTransportTypeHDMI,kAudioDeviceTransportTypeDisplayPort].contains(output.transport) && output.name.trimmingCharacters(in:.whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
        }
        if matches.count==1,let target=matches.first,target.id != current,OMPSystemRoutePicker.select(target.id)==noErr{
            previousDisplayAudio=current;selectedDisplayAudio=target.id
        }
        state.systemVolumeLink?.refreshRoute()
    }
    private func restoreDisplayAudio(){
        if let previous=previousDisplayAudio,let selected=selectedDisplayAudio,OMPSystemRoutePicker.current()==selected,
           OMPSystemRoutePicker.outputs().contains(where:{$0.id==previous}){_ = OMPSystemRoutePicker.select(previous)}
        previousDisplayAudio=nil;selectedDisplayAudio=nil
        displayState?.systemVolumeLink?.refreshRoute()
    }
    private var spectrumTask:Task<Void,Never>?
    private var spectrumGeneration=UUID()
    private var lastSpectrumRequest = -Double.infinity
    private var spectrumTrackID:String?
    private var levels=[Double](repeating:0,count:64)
    func openDisplay(state:PlayerState,screen:NSScreen,routeAudio:Bool=true){
        closeDisplay()
        displayState=state
        if routeAudio{connectDisplayAudio(screen,state:state)}
        let w=NSWindow(contentRect:screen.frame,styleMask:[.borderless],backing:.buffered,defer:false,screen:screen)
        w.isReleasedWhenClosed=false;w.delegate=self;w.backgroundColor = .black
        // The external display has its own macOS menu bar. Cover it without
        // hiding the menu or Dock on the Mac's primary display.
        w.level=NSWindow.Level(rawValue:max(NSWindow.Level.mainMenu.rawValue,NSWindow.Level.statusBar.rawValue)+1)
        w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        w.hasShadow=false;w.isMovable=false;w.hidesOnDeactivate=false;w.ignoresMouseEvents=true
        state.tvPresentationWindow=w
        w.contentView=NSHostingView(rootView:OMPTVPresentation(state:state,output:self).ignoresSafeArea())
        w.setFrame(screen.frame,display:true);w.orderFrontRegardless()
        window=w;windowOpen=true
        screenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self,weak w] _ in
            guard let self,let w else{return}
            let key=NSDeviceDescriptionKey("NSScreenNumber")
            guard let id=screen.deviceDescription[key] as? NSNumber,
                  let current=NSScreen.screens.first(where:{($0.deviceDescription[key] as? NSNumber)==id}) else{self.closeDisplay();return}
            w.setFrame(current.frame,display:true)
        }
    }
    func closeDisplay(){
        cancelDisplayWait()
        if let screenObserver{NotificationCenter.default.removeObserver(screenObserver)}
        screenObserver=nil
        let old=window;window=nil;windowOpen=false
        displayState?.tvPresentationWindow=nil
        if let state=displayState,state.videoHostOnTV{
            state.tvVideoContainer=nil;state.videoHostOnTV=false
            if let main=state.mainVideoContainer{main.restoreHost();main.host.setViewportTransform(state.sharedMediaViewport.transform);state.reconnectVideoSurface(main.host,afterWindowMove:true)}
            else{state.videoHost?.removeFromSuperview()}
        }
        restoreDisplayAudio()
        displayState=nil
        old?.delegate=nil;old?.contentView=nil;old?.close()
    }
    func windowWillClose(_ notification:Notification){closeDisplay()}
    private static func localAddress()->String?{
        var list:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list)==0,let first=list else{return nil}
        defer{freeifaddrs(list)}
        var best:String?
        for ptr in sequence(first: first,next:{$0.pointee.ifa_next}){
            let item=ptr.pointee
            guard let addr=item.ifa_addr,addr.pointee.sa_family==UInt8(AF_INET),
                  item.ifa_flags & UInt32(IFF_UP) != 0,item.ifa_flags & UInt32(IFF_LOOPBACK)==0 else{continue}
            var host=[CChar](repeating:0,count:Int(NI_MAXHOST))
            guard getnameinfo(addr,socklen_t(addr.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST)==0 else{continue}
            let ip=String(cString:host),parts=ip.split(separator:".").compactMap{Int($0)}
            guard parts.count==4,(parts[0]==10 || (parts[0]==172 && (16...31).contains(parts[1])) || (parts[0]==192 && parts[1]==168)) else{continue}
            let name=String(cString:item.ifa_name)
            if name=="en0"{return ip}
            if name.hasPrefix("en"){best=ip}
        }
        return best
    }
    var startupLANRestoreNeeded:Bool{
        !OMPLaunchFlags.ci && UserDefaults.standard.bool(forKey:Self.enabledKey) && listener==nil && retiringLANListener==nil && pendingLANStart==nil && lanRetryWork==nil
    }
    func restoreLAN(state:PlayerState){
        guard startupLANRestoreNeeded else{return}
        startLAN(state:state)
    }
    func disconnectLAN(){
        UserDefaults.standard.set(false,forKey:Self.enabledKey)
        UserDefaults.standard.removeObject(forKey:Self.tokenKey)
        stopLAN()
    }
    func renewLANCode(state:PlayerState){
        UserDefaults.standard.removeObject(forKey:Self.pinKey)
        UserDefaults.standard.removeObject(forKey:Self.tokenKey)
        startLAN(state:state)
    }
    func startLAN(state:PlayerState){
        stopLAN()
        status="Starting TV Receiver / Đang mở kết nối"
        scheduleLANStart(state:state,generation:lanStartGeneration,attempt:0,delay:0)
    }
    // All calls and Network.framework callbacks run on the main queue. A
    // generation invalidates delayed work after a new start or explicit stop.
    private func scheduleLANStart(state:PlayerState,generation:UUID,attempt:Int,delay:TimeInterval){
        guard lanStartGeneration==generation else{return}
        lanRetryWork?.cancel()
        let work=DispatchWorkItem{[weak self,weak state] in
            guard let self,let state,self.lanStartGeneration==generation else{return}
            self.lanRetryWork=nil
            self.openLANWhenStopped(state:state,generation:generation,attempt:attempt)
        }
        lanRetryWork=work
        if delay>0{DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)}
        else{work.perform()}
    }
    private func openLANWhenStopped(state:PlayerState,generation:UUID,attempt:Int){
        guard lanStartGeneration==generation,listener==nil else{return}
        if retiringLANListener != nil{
            pendingLANStart={[weak self,weak state] in
                guard let self,let state,self.lanStartGeneration==generation else{return}
                self.openLANWhenStopped(state:state,generation:generation,attempt:attempt)
            }
            return
        }
        pendingLANStart=nil
        guard let ip=Self.localAddress(),let host=IPv4Address(ip),let port=NWEndpoint.Port(rawValue:Self.receiverPort) else{status="No private LAN IPv4 address found / Không tìm thấy IP mạng nội bộ";return}
        self.state=state
        let defaults=UserDefaults.standard
        let savedCode=defaults.string(forKey:Self.pinKey) ?? ""
        code=savedCode.count==6 && savedCode.utf8.allSatisfy{(48...57).contains($0)} ? savedCode:String(format:"%06d",Int.random(in:0...999999))
        defaults.set(code,forKey:Self.pinKey)
        let savedToken=defaults.string(forKey:Self.tokenKey) ?? ""
        token=savedToken.count==72 ? savedToken:UUID().uuidString+UUID().uuidString
        defaults.set(token,forKey:Self.tokenKey)
        failures=0;failureWindow=Date();lastControlTime=0
        do{
            let parameters=NWParameters.tcp
            // Reuse only an endpoint this instance previously bound successfully;
            // a cold start must not opt into sharing another process's listener.
            parameters.allowLocalEndpointReuse = lastOwnedLANAddress==ip
            parameters.requiredLocalEndpoint = .hostPort(host:.ipv4(host),port:port)
            let server=try NWListener(using:parameters)
            listener=server;status="Starting TV Receiver / Đang mở kết nối"
            server.stateUpdateHandler={[weak self,weak server,weak state] event in
                guard let self,let server else{return}
                if case .cancelled=event,self.retiringLANListener===server{
                    self.retiringLANListener=nil
                    let next=self.pendingLANStart;self.pendingLANStart=nil;next?()
                    return
                }
                guard self.listener===server,self.lanStartGeneration==generation else{return}
                guard let state else{self.stopLAN();return}
                switch event{
                case .ready:
                    if let port=server.port{self.lastOwnedLANAddress=ip;self.address="http://\(ip):\(port.rawValue)";self.status="Open this address on TV / Mở địa chỉ này trên TV";UserDefaults.standard.set(true,forKey:Self.enabledKey)}
                case .failed(let error):
                    self.handleLANStartFailure(error,state:state,generation:generation,attempt:attempt)
                case .waiting(let error):
                    // Some Network.framework versions report bind conflicts as waiting.
                    if case .posix(.EADDRINUSE)=error{self.handleLANStartFailure(error,state:state,generation:generation,attempt:attempt)}
                default:break
                }
            }
            server.newConnectionHandler={[weak self,weak server] connection in
                guard let self,let server,self.listener===server,self.connections.count<12 else{connection.cancel();return}
                let id=UUID();self.connections[id]=connection
                connection.start(queue:.main)
                self.receive(connection,id:id,buffer:Data())
                DispatchQueue.main.asyncAfter(deadline:.now()+8){[weak self] in if let self,!self.audioRequests.contains(id){self.finish(id)}}
            }
            server.start(queue:.main)
        }catch{handleLANStartFailure(error,state:state,generation:generation,attempt:attempt)}
    }
    private func handleLANStartFailure(_ error:Error,state:PlayerState,generation:UUID,attempt:Int){
        guard lanStartGeneration==generation else{return}
        retireLANListener();clearLANSession()
        // A real external port conflict remains an error. Only retry transient
        // EADDRINUSE, with a bounded backoff and no alternate/random port.
        let delays:[TimeInterval]=[0.25,0.5,1,2,3]
        if let networkError=error as? NWError,case .posix(.EADDRINUSE)=networkError,attempt<delays.count{
            status="Đang chờ giải phóng cổng \(Self.receiverPort) / Waiting for port (\(attempt+1)/\(delays.count))"
            scheduleLANStart(state:state,generation:generation,attempt:attempt+1,delay:delays[attempt])
        }else{status="TV Receiver port \(Self.receiverPort): "+error.localizedDescription}
    }
    // A paired receiver polling /state renews a short lease. An enabled
    // LAN listener alone must not decode PCM or wake the CPU 20 times/second.
    private func requestReceiverSpectrum(_ state:PlayerState){
        guard state.playing,let item=state.current,item.kind == .music,item.url.isFileURL else{
            spectrumGeneration=UUID();spectrumTask?.cancel();spectrumTask=nil
            spectrumTrackID=nil;levels=Array(repeating:0,count:64)
            return
        }
        lastSpectrumRequest=ProcessInfo.processInfo.systemUptime
        if spectrumTrackID != item.id{
            spectrumTrackID=item.id;levels=Array(repeating:0,count:64)
            spectrumGeneration=UUID();spectrumTask?.cancel();spectrumTask=nil
        }
        guard spectrumTask==nil else{return}
        let generation=UUID();spectrumGeneration=generation
        spectrumTask=Task{@MainActor [weak self,weak state] in
            let reader=OMPSpectrumReader()
            defer{
                if let self,self.spectrumGeneration==generation{
                    self.spectrumTask=nil;self.spectrumTrackID=nil
                    self.levels=Array(repeating:0,count:64)
                }
            }
            while !Task.isCancelled{
                guard let self,let state,self.spectrumGeneration==generation,
                      ProcessInfo.processInfo.systemUptime-self.lastSpectrumRequest<2,
                      state.playing,let item=state.current,item.kind == .music,
                      item.id==self.spectrumTrackID else{return}
                let values=await reader.bands(url:item.url,time:max(0,state.elapsed))
                guard !Task.isCancelled,self.spectrumGeneration==generation,state.current?.id==item.id else{return}
                self.levels=values.map{$0.isFinite ? min(1,max(0,$0)):0}
                try? await Task.sleep(nanoseconds:50_000_000)
            }
        }
    }
    // Only an authenticated, ready browser can claim local VLC silence.
    // A short lease restores local audio even if the TV disappears without a goodbye.
    private func releaseLANAudio(){
        lanAudioTimer?.invalidate();lanAudioTimer=nil;lanAudioOwner=nil;lanAudioDeadline=0
        if let state,state.lanTVAudioActive{state.lanTVAudioActive=false;state.applyVolume()}
    }
    private func updateLANAudio(receiver:String,claim:String,sourceKey:String?,start:Bool,state:PlayerState)->Bool{
        guard let sourceKey,!state.casting else{releaseLANAudio();return false}
        let now=ProcessInfo.processInfo.systemUptime
        if lanAudioOwner != nil,now>=lanAudioDeadline{releaseLANAudio()}
        guard !receiver.isEmpty,receiver.utf8.count<=64 else{return false}
        if claim=="off",lanAudioOwner==receiver{releaseLANAudio();return false}
        guard claim==sourceKey,lanAudioOwner==nil || lanAudioOwner==receiver else{return false}
        let newlyClaimed=lanAudioOwner==nil
        lanAudioOwner=receiver;lanAudioDeadline=now+3
        if !state.lanTVAudioActive{state.lanTVAudioActive=true;state.applyVolume()}
        if lanAudioTimer==nil{
            let timer=Timer(timeInterval:0.5,repeats:true){[weak self] _ in
                guard let self else{return}
                if ProcessInfo.processInfo.systemUptime>=self.lanAudioDeadline{self.releaseLANAudio()}
            }
            lanAudioTimer=timer;RunLoop.main.add(timer,forMode:.common)
        }
        if newlyClaimed,start,!state.playing,!state.player.isPlaying,
           state.userPausedPlayback || state.player.state == .paused || state.player.state == .stopped || state.player.state == .ended{state.toggle()}
        return true
    }
    private func retireLANListener(){
        guard let server=listener else{return}
        listener=nil;retiringLANListener=server
        server.cancel()
    }
    func stopLAN(){
        lanStartGeneration=UUID()
        lanRetryWork?.cancel();lanRetryWork=nil;pendingLANStart=nil
        retireLANListener();clearLANSession()
    }
    private func clearLANSession(){
        releaseLANAudio()
        spectrumGeneration=UUID();spectrumTask?.cancel();spectrumTask=nil
        spectrumTrackID=nil;lastSpectrumRequest = -Double.infinity
        for connection in connections.values{connection.cancel()}
        connections.removeAll();audioRequests.removeAll();audioTrackID="";audioKey="";address="";code="";token="";status="";state=nil
        coverIdentity=nil;coverData="";levels=Array(repeating:0,count:64)
    }
    private func finish(_ id:UUID){audioRequests.remove(id);connections.removeValue(forKey:id)?.cancel()}
    private func receive(_ connection:NWConnection,id:UUID,buffer:Data){
        connection.receive(minimumIncompleteLength:1,maximumLength:4096){[weak self] data,_,complete,error in
            guard let self,self.connections[id] != nil else{return}
            var bytes=buffer;if let data{bytes.append(data)}
            guard bytes.count<=8192,error==nil else{self.finish(id);return}
            if let request=String(data:bytes,encoding:.utf8),request.contains("\r\n\r\n"){
                self.handle(request,connection:connection,id:id)
            }else if complete{self.finish(id)}else{self.receive(connection,id:id,buffer:bytes)}
        }
    }
    private func send(_ body:Data,type:String,status:String="200 OK",connection:NWConnection,id:UUID){
        var response=Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content:response,completion:.contentProcessed{[weak self] _ in self?.finish(id)})
    }

    // Only the current, explicitly paired local song is eligible. No directory,
    // arbitrary path, remote URL, or library-list endpoint is exposed.
    private func audioSource(_ state:PlayerState)->(URL,String,String)?{
        guard !state.casting,let item=state.current,item.kind == .music,item.url.isFileURL else{
            audioTrackID="";audioKey="";return nil
        }
        let types=["mp3":"audio/mpeg","m4a":"audio/mp4","aac":"audio/aac","wav":"audio/wav","ogg":"audio/ogg","oga":"audio/ogg","opus":"audio/ogg","flac":"audio/flac"]
        guard let type=types[item.url.pathExtension.lowercased()] else{audioTrackID="";audioKey="";return nil}
        if audioTrackID != item.id{
            audioTrackID=item.id;audioKey=UUID().uuidString
            for id in Array(audioRequests){finish(id)}
        }
        return (item.url,type,audioKey)
    }
    private func serveAudio(_ url:URL,mime:String,key:String,method:String,requestLines:[String],connection:NWConnection,id:UUID){
        guard let f=try? FileHandle(forReadingFrom:url) else{send(Data(),type:"text/plain",status:"404 Not Found",connection:connection,id:id);return}
        guard let total=try? f.seekToEnd(),total>0 else{try? f.close();send(Data(),type:"text/plain",status:"404 Not Found",connection:connection,id:id);return}
        var start:UInt64=0,end=total-1,partial=false
        let range=requestLines.first{$0.lowercased().hasPrefix("range:")}.map{String($0.dropFirst(6)).trimmingCharacters(in:.whitespaces)}
        if let range{
            let raw=String(range.dropFirst(6)).split(separator:"-",omittingEmptySubsequences:false)
            var valid=range.hasPrefix("bytes=") && raw.count==2 && !range.contains(",")
            if valid{
                if raw[0].isEmpty,let suffix=UInt64(raw[1]),suffix>0{start=total-min(suffix,total)}
                else if let first=UInt64(raw[0]),first<total{
                    start=first
                    if !raw[1].isEmpty{if let last=UInt64(raw[1]),last>=first{end=min(last,total-1)}else{valid=false}}
                }else{valid=false}
            }
            guard valid,start<=end else{
                try? f.close()
                let h="HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content:Data(h.utf8),completion:.contentProcessed{[weak self] _ in self?.finish(id)});return
            }
            partial=true
        }
        do{try f.seek(toOffset:start)}catch{try? f.close();finish(id);return}
        audioRequests.insert(id)
        let length=end-start+1
        let h="HTTP/1.1 \(partial ? "206 Partial Content":"200 OK")\r\nContent-Type: \(mime)\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n"+(partial ? "Content-Range: bytes \(start)-\(end)/\(total)\r\n":"")+"Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
        connection.send(content:Data(h.utf8),completion:.contentProcessed{[weak self] error in
            guard let self,error==nil,method != "HEAD" else{try? f.close();self?.finish(id);return}
            self.sendAudioChunk(f,remaining:length,key:key,connection:connection,id:id)
        })
    }
    private func sendAudioChunk(_ file:FileHandle,remaining:UInt64,key:String,connection:NWConnection,id:UUID){
        guard connections[id] != nil,audioKey==key,remaining>0,let state,
              state.current?.id==audioTrackID,state.current?.kind == .music else{try? file.close();finish(id);return}
        do{
            guard let chunk=try file.read(upToCount:Int(min(remaining,65536))),!chunk.isEmpty else{try? file.close();finish(id);return}
            connection.send(content:chunk,completion:.contentProcessed{[weak self] error in
                guard let self,error==nil else{try? file.close();self?.finish(id);return}
                self.sendAudioChunk(file,remaining:remaining-UInt64(chunk.count),key:key,connection:connection,id:id)
            })
        }catch{try? file.close();finish(id)}
    }

    private func handle(_ request:String,connection:NWConnection,id:UUID){
        let lines=request.components(separatedBy:"\r\n")
        let first=lines.first?.split(separator:" ") ?? []
        guard first.count==3 else{finish(id);return}
        let method=String(first[0]),path=String(first[1])
        let supplied=lines.first{ $0.lowercased().hasPrefix("x-omp-token:") }?.dropFirst(12).trimmingCharacters(in:.whitespaces) ?? ""
        func reply(_ body:String,_ status:String="200 OK",_ type:String="text/plain; charset=utf-8"){
            send(Data(body.utf8),type:type,status:status,connection:connection,id:id)
        }
        if method=="GET",path=="/"{reply(Self.page,"200 OK","text/html; charset=utf-8");return}
        if method=="POST",path.hasPrefix("/pair/"){
            if Date().timeIntervalSince(failureWindow)>60{failures=0;failureWindow=Date()}
            guard failures<8 else{reply("Retry after one minute","429 Too Many Requests");return}
            guard !code.isEmpty,String(path.dropFirst(6))==code else{failures+=1;reply("Invalid code","403 Forbidden");return}
            failures=0;reply(token);return
        }
        if (method=="GET" || method=="HEAD"),path.hasPrefix("/audio/"){
            guard !token.isEmpty,path.hasPrefix("/audio/"+token+"/"),let state,let source=audioSource(state),
                  path=="/audio/"+token+"/"+source.2 else{reply("Pair first or select a supported song","403 Forbidden");return}
            guard audioRequests.count<4 else{reply("Too many audio connections","429 Too Many Requests");return}
            serveAudio(source.0,mime:source.1,key:source.2,method:method,requestLines:lines,connection:connection,id:id);return
        }
        guard !token.isEmpty,supplied==token else{reply("Pair first","401 Unauthorized");return}
        guard let state else{reply("Stopped","503 Service Unavailable");return}
        if method=="POST",path.hasPrefix("/control/"){
            let parts=path.split(separator:"/",omittingEmptySubsequences:true)
            guard parts.count==2 || parts.count==3 else{reply("Invalid command","400 Bad Request");return}
            // This controller is for music only. Never act on other media or
            // accept arbitrary paths, shell commands or unauthenticated requests.
            guard state.current?.kind == .music else{reply("No music","409 Conflict");return}
            let now=ProcessInfo.processInfo.systemUptime
            guard now-lastControlTime>=0.07 else{reply("Slow down","429 Too Many Requests");return}
            let command=String(parts[1])
            let value=parts.count==3 ? Double(parts[2]):nil
            if ["play","pause","next","previous","shuffle","repeat"].contains(command),parts.count != 2{reply("Invalid command","400 Bad Request");return}
            switch command{
            case "play":if !state.playing{state.toggle()}
            case "pause":if state.playing{state.toggle()}
            case "next":state.next()
            case "previous":state.previous()
            case "shuffle":state.shuffle.toggle()
            case "repeat":state.cycleRepeat()
            case "seek":
                guard let value,value.isFinite,state.duration.isFinite,state.duration>0,state.canSeek else{reply("Cannot seek","409 Conflict");return}
                state.seek(min(state.duration,max(0,value)))
            case "volume":
                guard let value,value.isFinite else{reply("Invalid volume","400 Bad Request");return}
                state.volume=min(1,max(0,value))
            default:reply("Unknown command","404 Not Found");return
            }
            lastControlTime=now;reply("OK");return
        }
        guard method=="GET" else{reply("Method not allowed","405 Method Not Allowed");return}
        if path=="/cover"{
            guard state.current?.kind == .music,let image=state.cover else{reply("No cover","404 Not Found");return}
            let identity=ObjectIdentifier(image)
            if coverIdentity != identity{
                coverIdentity=identity
                let thumb=NSImage(size:NSSize(width:320,height:320))
                thumb.lockFocus()
                let scale=min(320/max(1,image.size.width),320/max(1,image.size.height))
                let w=image.size.width*scale,h=image.size.height*scale
                image.draw(in:NSRect(x:(320-w)/2,y:(320-h)/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1)
                thumb.unlockFocus()
                coverData=(thumb.tiffRepresentation.flatMap{NSBitmapImageRep(data:$0)}?.representation(using:.jpeg,properties:[.compressionFactor:0.75]))?.base64EncodedString() ?? ""
            }
            reply(coverData);return
        }
        guard path=="/state" else{reply("Not found","404 Not Found");return}
        requestReceiverSpectrum(state)
        let music=state.current?.kind == .music
        let rows=music ? Array(state.lyrics.prefix(2000)):[]
        let source=audioSource(state)
        func header(_ name:String)->String{
            lines.first{$0.lowercased().hasPrefix(name+":")}?.dropFirst(name.count+1).trimmingCharacters(in:.whitespaces) ?? ""
        }
        let tvAudio=updateLANAudio(receiver:header("x-omp-tv-receiver"),claim:header("x-omp-tv-audio"),
            sourceKey:source?.2,start:header("x-omp-tv-start")=="1",state:state)
        let safe:(Double)->Double={$0.isFinite ? $0:0}
        let obj:[String:Any]=[
            "track":music ? state.current.map{String($0.id.hashValue)} ?? "":"","music":music,"title":music ? (state.trackTitle.isEmpty ? state.current.map{state.songDisplay($0)} ?? "":state.trackTitle):"",
            "artist":music ? state.artist:"","elapsed":safe(music ? (state.seekTarget ?? state.pausedLocalSeek ?? state.elapsed):state.elapsed),"duration":safe(state.duration),
            "timeline":music ? state.playbackGeneration.uuidString+":"+state.lanLyricSeekRevision.uuidString:"",
            "seeking":music && (state.seekTarget != nil || state.pausedLocalSeek != nil),
            "playing":music && state.playing,"speed":safe(Double(state.speed)),"offset":safe(state.lyricOffset+offset),
            "lyrics":rows.map{["t":safe($0.seconds),"text":$0.text] as [String:Any]},
            "plain":music ? String(state.plainLyrics.prefix(30000)):"",
            "cover":music ? state.cover.map{String(ObjectIdentifier($0).hashValue)} ?? "":"",
            "bands":music ? levels:[],"audio":source?.2 ?? "","tvAudio":tvAudio,
            "volume":safe(state.volume),"shuffle":state.shuffle,"repeat":state.repeatMode.rawValue,"canSeek":music && state.canSeek
        ]
        guard let data=try? JSONSerialization.data(withJSONObject:obj) else{reply("State unavailable","503 Service Unavailable");return}
        send(data,type:"application/json; charset=utf-8",connection:connection,id:id)
    }
    private static let page = #"""
<!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Open Media Player TV</title>
<style>
*{box-sizing:border-box}html,body{margin:0;width:100%;height:100%;overflow:hidden}body{background:#15171e;color:#f6f5f8;font-family:Arial,sans-serif;-webkit-font-smoothing:antialiased}
#bg{position:fixed;top:-8%;left:-8%;right:-8%;bottom:-8%;background-position:center;background-size:cover;filter:blur(64px);-webkit-filter:blur(64px);opacity:.22;pointer-events:none}
#shade{position:fixed;top:0;left:0;right:0;bottom:0;background:radial-gradient(ellipse at 18% 12%,rgba(106,113,154,.22),transparent 58%),linear-gradient(135deg,rgba(12,15,22,.12),rgba(12,14,20,.55));pointer-events:none}
#pair{position:relative;height:100%;display:flex;align-items:center;justify-content:center;padding:4vw}
.pair-card{width:42vw;max-width:720px;min-width:320px;text-align:center;padding:5vh 4vw;background:#20232c;border:1px solid #3b3e49;border-radius:24px;box-shadow:0 18px 70px rgba(0,0,0,.28)}
.logo{display:inline-flex;width:52px;height:52px;border-radius:15px;background:#c4cbe1;color:#252b3d;align-items:center;justify-content:center;margin-bottom:16px}
.logo svg{width:30px;height:30px}.eyebrow{font-size:13px;letter-spacing:3px;color:#aab1c5;text-transform:uppercase}
.pair-card h1{font-size:2.6vw;font-weight:500;letter-spacing:-.04em;margin:14px 0 9px}.pair-card p{font-size:1.15vw;line-height:1.6;color:#aeb2bf;margin:0 0 3vh}
#pin{display:block;width:100%;height:8.5vh;min-height:46px;background:#151821;color:#fff;border:1px solid #444856;border-radius:12px;font:500 3vw monospace;letter-spacing:.22em;text-align:center;padding-left:.22em;outline:none;transition:border-color .2s,box-shadow .2s}
#pin:focus,button:focus{border-color:#c4cdeb;box-shadow:0 0 0 3px rgba(184,196,237,.28);outline:none}
button{font:inherit;cursor:pointer;transition:background .2s,box-shadow .2s;border:1px solid #555b6c}
#join{display:block;width:100%;min-height:42px;height:6.7vh;margin-top:14px;border-radius:11px;background:#c4cbe3;color:#1c2231;font-size:1.25vw;font-weight:600;border-color:transparent}
#join:disabled{opacity:.55}#join:hover{background:#dce1f0}#err{min-height:1.5em;margin:12px 0 3px;color:#e2b8ad;font-size:1vw}#hint{color:#9298a7;font-size:.95vw;margin-top:8px}
#main{display:none;position:relative;height:100vh}
#art{position:absolute;left:6vw;top:3vh;bottom:14vh;width:32vw;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center}
#artwork{position:relative;width:43vh;height:43vh;max-width:32vw;max-height:43vh;flex-shrink:0;background:#272b35;border-radius:14px;overflow:hidden;box-shadow:0 14px 50px rgba(0,0,0,.25)}
#cover{display:block;width:100%;height:100%;object-fit:contain;opacity:0;transition:opacity .4s ease}#cover.ready{opacity:1}
#note{position:absolute;top:0;bottom:0;left:0;right:0;display:flex;align-items:center;justify-content:center;color:#8b91a0;font-size:6vw;pointer-events:none}
#title{font-weight:600;font-size:2.35vw;line-height:1.2;max-width:100%;margin:2vh 0 6px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}#artist{color:#b3b4c0;font-size:1.35vw;line-height:1.35}
#right{position:absolute;left:44vw;right:6vw;top:5vh;bottom:14vh;display:flex;flex-direction:column}
#lyricsWrap{position:relative;flex:1;min-height:0;overflow:hidden;overflow-anchor:none;scroll-behavior:auto;overscroll-behavior:none;scrollbar-width:none}#lyricsWrap::-webkit-scrollbar{display:none}
#lyrics{position:relative;width:100%;padding:0 1vw;overflow-anchor:none}
.line{font-size:2.28vw;font-weight:500;line-height:1.35;padding:1.25vh 0;color:rgba(255,255,255,.30);overflow-wrap:break-word}
.line.near{color:rgba(255,255,255,.58)}.line.active{color:#fff}.line.plain{color:rgba(255,255,255,.80)}
#wave{display:block;width:100%;height:10vh;flex-shrink:0;margin-top:1vh}
#bar{height:3px;background:rgba(255,255,255,.15);border-radius:2px;overflow:hidden;margin-top:1vh;flex-shrink:0}
#progress{height:100%;width:100%;background:#d8dbe7;transform:scaleX(0);transform-origin:left center;will-change:transform}
#footer{display:flex;align-items:center;justify-content:space-between;min-height:6vh;padding-top:1vh;font-size:1vw;color:#aeb3c0;flex-shrink:0}
#listen{font-size:1vw;padding:8px 14px;background:#242832;color:#d2d6e2;border-radius:8px}#listen.on{background:#c4cbe3;color:#202536}#msg{margin:0;min-height:1em}
#transport{position:absolute;bottom:2.5vh;left:6vw;right:6vw;height:10vh;min-height:52px;padding:.6vh 0;display:flex;flex-direction:column;justify-content:center}#transport button:focus{outline:none;background:#bfc8df;color:#202430;box-shadow:0 0 0 3px rgba(196,203,225,.24)}#transport input:focus{box-shadow:0 0 0 4px rgba(196,203,225,.4)}#version{position:absolute;bottom:0;right:0;font-size:10px;color:#9298a7}#transport .ctrl{width:4.6vw;height:5vh}#transport .ctrl.primary{width:6vh;height:6vh}#transport .ctrl svg{width:1.9vw;height:1.9vw}#transport .ctrl.primary svg{width:2vw;height:2vw}#transport #listen{font-size:1.05vw;min-height:30px}
#timeline{display:flex;align-items:center;justify-content:center;font:1vw monospace;color:#c7c9d2;height:3vh;min-height:19px}
#elapsed,#remaining{width:5em;text-align:center;flex-shrink:0}
input[type=range]{-webkit-appearance:none;appearance:none;min-width:0;height:4px;border-radius:4px;background:#656875;outline:none;cursor:pointer;margin:0 1vw}
input[type=range]::-webkit-slider-thumb{-webkit-appearance:none;width:13px;height:13px;background:#e3e4ee;border-radius:50%}
input[type=range]:focus{box-shadow:0 0 0 4px rgba(196,203,225,.28)}#seek{flex:1}
#actions{display:flex;align-items:center;justify-content:space-between;flex:1;min-height:28px}
#leftActions,#middleActions,#rightActions{display:flex;align-items:center;min-width:0}#leftActions,#rightActions{width:30%}#rightActions{justify-content:flex-end}#middleActions{justify-content:center;flex:1}
.ctrl{display:inline-flex;align-items:center;justify-content:center;flex-shrink:0;background:transparent;color:#e5e6ed;border:1px solid transparent;border-radius:9px;width:3.4vw;height:4.7vh;min-width:25px;min-height:24px;margin:0 .15vw;padding:0}
.ctrl svg{width:1.45vw;height:1.45vw;min-width:14px;min-height:14px;fill:none;stroke:currentColor;stroke-width:1.7;stroke-linecap:round;stroke-linejoin:round;pointer-events:none}
.ctrl.on{color:#bfc8f5;background:rgba(172,183,234,.15)}.ctrl:hover{background:rgba(255,255,255,.10)}.ctrl:disabled{opacity:.35}.ctrl.primary{background:#d7dbea;color:#202430;border-radius:50%;width:5.4vh;height:5.4vh}.ctrl.primary svg{fill:currentColor;stroke:none;width:2vw;height:2vw}
#volume{width:8vw;flex-shrink:1}#listen{white-space:nowrap;max-width:100%;overflow:hidden;text-overflow:ellipsis;min-height:24px;padding:5px 10px;font-size:.9vw}#msg{font-size:.95vw;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:12vw}
#repeatOne{display:none;font-size:10px;font-weight:bold;position:absolute;right:5px;bottom:2px}#repeat{position:relative}#repeat.one #repeatOne{display:block}
@media(max-height:420px){#transport{height:16vh;bottom:2vh}#art{bottom:21vh}#right{bottom:21vh}.pair-card{padding:2vh 3vw}.logo{width:34px;height:34px;margin-bottom:5px}}
@media(prefers-reduced-motion:reduce){#cover{transition:none}}
</style></head><body><div id="bg"></div><div id="shade"></div>
<section id="pair"><div class="pair-card"><div class="logo"><svg viewBox="0 0 32 32" aria-hidden="true"><rect x="2" y="5" width="28" height="19" rx="3" fill="none" stroke="currentColor" stroke-width="2"/><path d="M13 11l8 4-8 4z" fill="currentColor"/><path d="M11 28h10" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg></div><div class="eyebrow">TV Receiver</div><h1>Open Media Player</h1><p>Nhập mã 6 số hiển thị trên máy tính.</p><input id="pin" type="tel" maxlength="6" inputmode="numeric" autocomplete="off" placeholder="000000" aria-label="Mã kết nối 6 số"><button id="join">Kết nối</button><div id="err" role="status"></div><div id="hint">Mạng nội bộ · Không cần tài khoản</div></div></section>
<section id="main"><div id="art"><div id="artwork"><div id="note">♪</div><img id="cover" alt=""></div><h1 id="title"></h1><div id="artist"></div></div><div id="right"><div id="lyricsWrap"><div id="lyrics"></div></div><canvas id="wave" width="900" height="140"></canvas><audio id="audio" preload="auto"></audio></div><div id="transport"><div id="timeline"><span id="elapsed">0:00</span><input id="seek" type="range" min="0" max="1" step="0.1" value="0" aria-label="Tua nhạc"><span id="remaining">-0:00</span></div><div id="actions"><div id="leftActions"><span id="msg" role="status"></span></div><div id="middleActions"><button type="button" id="prev" class="ctrl " aria-label="Bài trước" title="Bài trước"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 5v14m14-14L7 12l12 7z" fill="currentColor"/></svg></button><button type="button" id="play" class="ctrl primary" aria-label="Phát / Tạm dừng" title="Phát / Tạm dừng"><svg viewBox="0 0 24 24" aria-hidden="true"><path id="playGlyph" d="M8 5l12 7-12 7z"/></svg></button><button type="button" id="next" class="ctrl " aria-label="Bài tiếp" title="Bài tiếp"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 5v14M5 5l12 7-12 7z" fill="currentColor"/></svg></button></div><div id="rightActions"><button id="mute" class="ctrl" aria-label="Tắt tiếng trình phát" title="Tắt tiếng trình phát">♪</button><input id="volume" type="range" min="0" max="1" step="0.05" value="0.8" aria-label="Âm lượng trình phát" title="Âm lượng trình phát (không phải âm lượng hệ thống TV)"><button id="listen">Âm thanh TV</button></div></div><span id="version">TV · R9</span></div></section>
<script>
(function(){'use strict';
var $=function(x){return document.getElementById(x)},token='',snapshot=null,anchor=0,busy=false,pairing=false,listen=true,audioKey='',audio=$('audio'),coverKey='',pendingCover='',lyricKey='',nodes=[],active=-2,rows=[],clock=0,frameAt=0,targets=[],levels=[],visible=false,epoch=0,audioAttempt=false,audioBlocked=false;
var receiver=Date.now().toString(36)+Math.random().toString(36).slice(2),routeGranted=false,autoStart=false;
var canvas=$('wave'),ctx=canvas.getContext('2d'),gradient=ctx.createLinearGradient(0,0,canvas.width,0),commandBusy=false,seekEditing=false,volumeEditing=false,holdSeekUntil=0,holdVolumeUntil=0,oldVolume=.8,lastProgressAt=0,pendingVolume=null;
gradient.addColorStop(0,'#8d99d8');gradient.addColorStop(.48,'#9bd7dd');gradient.addColorStop(1,'#a4cba9');
for(var i=0;i<64;i++){targets.push(0);levels.push(0)}
function req(path,method,done){var x=new XMLHttpRequest();x.open(method||'GET',path,true);x.timeout=path==='/state'?1500:4000;if(token)x.setRequestHeader('X-OMP-Token',token);if(path==='/state'){x.setRequestHeader('X-OMP-TV-Receiver',receiver);x.setRequestHeader('X-OMP-TV-Audio',!listen||audioBlocked?'off':audioKey&&audio.readyState>=1?audioKey:'wait');if(autoStart)x.setRequestHeader('X-OMP-TV-Start','1');}x.onload=function(){done(x.status,x.responseText)};x.onerror=x.ontimeout=function(){done(0,'Network error')};x.send()}
function pair(){ensureFullscreen();if(pairing)return;var p=$('pin').value.replace(/\s/g,'');if(!/^\d{6}$/.test(p)){$('err').textContent='Nhập đủ 6 chữ số.';return}
pairing=true;$('join').disabled=true;$('join').textContent='Đang kết nối…';$('err').textContent='';
req('/pair/'+p,'POST',function(status,value){pairing=false;$('join').disabled=false;$('join').textContent='Kết nối';if(status!==200){$('err').textContent=status===403?'Mã không đúng hoặc đã hết hiệu lực.':status===429?'Thử lại sau một phút.':'Không kết nối được. Thử lại.';return}token=value;listen=true;autoStart=true;routeGranted=false;listenLabel('Âm thanh TV · Đang kết nối');try{localStorage.setItem("omp-tv-token-v2",token)}catch(e){}epoch++;visible=true;$('pair').style.display='none';$('main').style.display='block';poll()})}
$('join').onclick=pair;$('pin').onkeydown=function(e){if(e.key==='Enter'||e.keyCode===13){e.preventDefault();pair()}};$('pin').oninput=function(){this.value=this.value.replace(/\D/g,'').slice(0,6)};
function setBands(b){for(var j=0;j<64;j++)targets[j]=b&&isFinite(b[j])?Math.max(0,Math.min(1,b[j])):0}
// Keep text stationary on TV WebViews. Animated scroll/opacity can leave stale glyphs.
var lyricViewportHeight=-1,lyricViewportWidth=-1,lastLyricTime=null,lastLyricTimeline=null;
var audioSyncTimeline=null,audioAligned=false,audioSeekAt=-Infinity,audioDriftSamples=0;
function measureLyrics(){
 var wrap=$('lyricsWrap'),box=$('lyrics'),h=wrap.clientHeight,w=wrap.clientWidth;
 lyricViewportHeight=h;lyricViewportWidth=w;
 box.style.paddingTop=rows.length?Math.ceil(h*.42)+'px':Math.round(h*.10)+'px';
 box.style.paddingBottom=rows.length?Math.ceil(h*.58)+'px':'0px';
}
function buildLyrics(s){
 var list=s.lyrics||[],key=JSON.stringify([s.track||s.title,list.length?'':s.plain,list]);if(key===lyricKey)return;
 lyricKey=key;rows=list;active=-2;nodes=[];
 var box=$('lyrics');box.textContent='';
 var frag=document.createDocumentFragment(),source=rows.length?rows.map(function(x){return x.text}):(s.plain?s.plain.split('\n').filter(function(x){return x.trim()}):['Chưa có lời đồng bộ']);
 source.forEach(function(text){var node=document.createElement('div');node.className=rows.length?'line':'line plain';node.textContent=text;frag.appendChild(node);nodes.push(node)});
 box.appendChild(frag);measureLyrics();if(!rows.length)$('lyricsWrap').scrollTop=0
}
function setLine(index,instant){
 if(index===active&&!instant)return;
 var wrap=$('lyricsWrap'),old=active;
 if(old>=-1&&rows.length){for(var k=Math.max(0,old-1);k<=Math.min(nodes.length-1,old+1);k++)nodes[k].className='line'}
 active=index;if(!nodes.length||!rows.length)return;
 for(var j=Math.max(0,index-1);j<=Math.min(nodes.length-1,index+1);j++)nodes[j].className='line '+(j===index?'active':'near');
 var node=nodes[Math.max(0,Math.min(nodes.length-1,index))],h=wrap.clientHeight;
 var top=node.offsetTop-wrap.scrollTop,bottom=top+node.offsetHeight;
 // Only reposition once when the active row leaves the reading band or after a seek/resize.
 // No per-frame scroll animation, no transforms, no changing text geometry.
 if(instant||old===-2||Math.abs(index-old)>4||top<h*.12||bottom>h*.78){
  var target=Math.round(node.offsetTop+node.offsetHeight*.5-h*.42);
  target=Math.max(0,Math.min(target,Math.max(0,wrap.scrollHeight-h)));
  if(wrap.scrollTop!==target)wrap.scrollTop=target;
 }
}
function refreshLyricViewport(){
 var wrap=$('lyricsWrap');
 if(wrap.clientHeight!==lyricViewportHeight||wrap.clientWidth!==lyricViewportWidth){measureLyrics();if(active>=-1)setLine(active,true)}
}
window.addEventListener('resize',function(){if(visible)refreshLyricViewport()});
function timelineKey(s){return s.timeline||s.track||s.title||''}
function lyricTime(t,s){
 // Only a server-confirmed seek or playback generation starts a new timeline.
 // A buffering transition, late poll, or clock-source change is not a seek.
 var key=timelineKey(s);
 if(key!==lastLyricTimeline){lastLyricTimeline=key;lastLyricTime=null}
 t=isFinite(t)?Math.max(0,t):(lastLyricTime===null?0:lastLyricTime);
 if(lastLyricTime!==null&&t<lastLyricTime)return lastLyricTime;
 lastLyricTime=t;return t;
}
function receiverTime(s){
 var t=clock;
 // Never hand off to a decoder that is still seeking or has not aligned with
 // this exact playback/seek generation. During buffering keep its real clock.
 if(routeGranted&&listen&&!audioBlocked&&audioKey===s.audio&&audioAligned&&audioSyncTimeline===timelineKey(s)&&audio.readyState>=1&&!audio.seeking&&isFinite(audio.currentTime)&&audio.currentTime<=clock+1.2)t=audio.currentTime;
 return lyricTime(t,s);
}
function resetAudioClock(){audioSyncTimeline=null;audioAligned=false;audioSeekAt=-Infinity;audioDriftSamples=0}
function alignAudio(s,t){
 var key=timelineKey(s),now=performance.now();
 if(key!==audioSyncTimeline){audioSyncTimeline=key;audioAligned=false;audioSeekAt=-Infinity;audioDriftSamples=0}
 if(audio.readyState<1||audio.seeking||!isFinite(audio.currentTime)||!isFinite(t))return;
 var drift=Math.abs(audio.currentTime-t);
 if(drift<=.35){audioAligned=true;audioDriftSamples=0;return}
 if(!audioAligned){
  // At most one initial alignment attempt per cooldown, even while metadata
  // or range requests arrive slowly; never interrupt an in-flight media seek.
  if(now-audioSeekAt>=1500){audioSeekAt=now;try{audio.currentTime=Math.max(0,t)}catch(e){}}
  return;
 }
 if(!s.playing||s.seeking||audio.readyState<2||drift<=.8){audioDriftSamples=0;return}
 // Correct sustained drift, not the transient samples common at track startup.
 if(++audioDriftSamples>=4&&now-audioSeekAt>=2000){audioAligned=false;audioDriftSamples=0;audioSeekAt=now;try{audio.currentTime=Math.max(0,t)}catch(e){}}
}
function activeLine(t){var low=0,high=rows.length;while(low<high){var mid=(low+high)>>1;if(rows[mid].t<=t)low=mid+1;else high=mid}return low-1}
function listenLabel(text){$('listen').textContent=text;$('listen').className=listen?'on':''}
function clampVolume(v){return Math.max(0,Math.min(1,Number(v)||0))}
function renderVolume(v){v=clampVolume(v);if(v>0)oldVolume=v;if(!volumeEditing)$('volume').value=v;$('mute').textContent=v===0?'×':'♪';$('mute').setAttribute('aria-label',v===0?'Bật tiếng trình phát':'Tắt tiếng trình phát');try{if(Math.abs(audio.volume-v)>.005)audio.volume=v;if(audio.muted!==(v===0||!routeGranted))audio.muted=v===0||!routeGranted}catch(e){}}
function setPlayerVolume(v){v=clampVolume(v);holdVolumeUntil=performance.now()+1200;pendingVolume=v;renderVolume(v);flushVolume()}
function flushVolume(){if(pendingVolume===null||commandBusy||!snapshot||!snapshot.music)return;var v=pendingVolume;pendingVolume=null;command('volume',v)}
function tryTVPlay(){if(audioAttempt||audioBlocked||!audio.paused)return;audioAttempt=true;var session=epoch,key=audioKey;try{var p=audio.play();if(p&&p.then)p.then(function(){if(session===epoch&&key===audioKey)audioAttempt=false},function(){if(session!==epoch||key!==audioKey)return;audioAttempt=false;audioBlocked=true;routeGranted=false;audio.muted=true;listenLabel('Bấm để bật lại âm thanh');poll()});else audioAttempt=false}catch(e){audioAttempt=false;audioBlocked=true;routeGranted=false;audio.muted=true;listenLabel('Bấm để bật lại âm thanh');poll()}}
function syncAudio(s,t){if(!listen)return;if(!s.audio){audio.pause();routeGranted=false;audio.muted=true;if(audioKey){audio.removeAttribute('src');audio.load();audioKey=''}listenLabel('Định dạng TV không hỗ trợ');return}
if(audioKey!==s.audio){audioKey=s.audio;resetAudioClock();routeGranted=false;audio.muted=true;audio.src='/audio/'+token+'/'+audioKey;audio.load();audioAttempt=false;audioBlocked=false;listenLabel('Âm thanh TV · Đang kết nối')}
if(audio.readyState>=1){alignAudio(s,t);try{audio.playbackRate=s.speed||1}catch(e){}}
if(!routeGranted){audio.muted=true;return}
if(!audioBlocked)listenLabel('Âm thanh TV · Bật');
if(s.playing)tryTVPlay();else if(!audio.paused)audio.pause()}
$('listen').onclick=function(){if(audioBlocked&&listen){audioBlocked=false;audioAttempt=false;audio.muted=true;if(snapshot&&snapshot.playing)tryTVPlay();poll();return}listen=!listen;audioAttempt=false;audioBlocked=false;resetAudioClock();if(listen){listenLabel('Âm thanh TV · Đang kết nối');if(snapshot)syncAudio(snapshot,clock)}else{routeGranted=false;audio.muted=true;audio.pause();listenLabel('Âm thanh TV')}poll()};
audio.onerror=function(){audioAttempt=false;audioBlocked=true;routeGranted=false;audio.muted=true;listenLabel('TV không giải mã được file');poll()};
audio.onloadedmetadata=function(){if(listen&&snapshot){alignAudio(snapshot,clock);poll()}};
function clearCover(){coverKey='';pendingCover='';$('cover').className='';$('cover').removeAttribute('src');$('bg').style.backgroundImage='none';$('note').style.display='flex'}
function updateCover(key){if(!key){if(coverKey||pendingCover)clearCover();return}if(key===coverKey||key===pendingCover)return;pendingCover=key;var session=epoch;req('/cover','GET',function(c,b){if(session!==epoch||pendingCover!==key)return;if(c!==200||!b){pendingCover='';return}var src='data:image/jpeg;base64,'+b,im=new Image();im.onload=function(){if(session!==epoch||pendingCover!==key)return;pendingCover='';if(!snapshot||snapshot.cover!==key)return;coverKey=key;$('cover').src=src;$('cover').className='ready';$('note').style.display='none';$('bg').style.backgroundImage='url('+src+')'};im.onerror=function(){if(session===epoch&&pendingCover===key)pendingCover=''};im.src=src})}
function resetPair(){try{localStorage.removeItem('omp-tv-token-v2');sessionStorage.removeItem('omp-tv-token')}catch(e){}epoch++;visible=false;commandBusy=false;pendingVolume=null;volumeEditing=false;holdVolumeUntil=0;token='';snapshot=null;lyricKey='';active=-2;lastLyricTime=null;lastLyricTimeline=null;resetAudioClock();setBands(null);clearCover();audio.pause();audio.removeAttribute('src');audio.load();audioKey='';listen=false;routeGranted=false;autoStart=false;audioAttempt=false;audioBlocked=false;listenLabel('Âm thanh TV');$('pair').style.display='flex';$('main').style.display='none';$('err').textContent='Kết nối hết hạn. Nhập mã mới.';$('pin').value='';$('pin').focus()}
function formatTime(t){t=Math.max(0,Math.floor(t||0));return Math.floor(t/60)+':'+('0'+t%60).slice(-2)}
function command(name,value){if(commandBusy||!snapshot||!snapshot.music)return;commandBusy=true;var session=epoch;req('/control/'+name+(typeof value==='number'?'/'+value.toFixed(3):''),'POST',function(status){if(session!==epoch)return;commandBusy=false;if(status===401){resetPair();return}if(status!==200){$('msg').textContent='Không thực hiện được';holdSeekUntil=0;holdVolumeUntil=0}setTimeout(flushVolume,85);poll()})}
function togglePlay(){if(snapshot)command(snapshot.playing?'pause':'play')}
$('play').onclick=togglePlay;$('prev').onclick=function(){command('previous')};$('next').onclick=function(){command('next')};
$('seek').oninput=function(){seekEditing=true;$('elapsed').textContent=formatTime(+this.value);$('remaining').textContent='-'+formatTime((snapshot?snapshot.duration:0)-this.value)};
$('seek').onchange=function(){seekEditing=false;holdSeekUntil=performance.now()+950;command('seek',+this.value)};
$('seek').onblur=function(){seekEditing=false};
$('volume').oninput=function(){volumeEditing=true;renderVolume(+this.value)};
$('volume').onchange=function(){volumeEditing=false;setPlayerVolume(+this.value)};
$('volume').onblur=function(){if(volumeEditing){volumeEditing=false;setPlayerVolume(+this.value)}};
$('mute').onclick=function(){setPlayerVolume(+$('volume').value>0?0:oldVolume)};
function seekBy(delta){if(snapshot&&snapshot.canSeek){var next=Math.min(snapshot.duration,Math.max(0,clock+delta));$('seek').value=next;holdSeekUntil=performance.now()+950;command('seek',next)}}
var autoFullscreen=true,fullscreenPending=false;
function isFullscreen(){return !!(document.fullscreenElement||document.webkitFullscreenElement||document.webkitIsFullScreen)}
function ensureFullscreen(){if(!autoFullscreen||isFullscreen()||fullscreenPending)return;var el=document.documentElement,go=el.requestFullscreen||el.webkitRequestFullscreen||el.webkitRequestFullScreen;if(!go)return;
try{var pr=go.call(el);if(pr&&pr.then){fullscreenPending=true;pr.then(function(){fullscreenPending=false},function(){fullscreenPending=false})}}catch(e){}}
function fullscreen(){var d=document;if(isFullscreen()){autoFullscreen=false;var exit=d.exitFullscreen||d.webkitExitFullscreen||d.webkitCancelFullScreen;if(exit)exit.call(d)}else{autoFullscreen=true;ensureFullscreen()}}
document.addEventListener('click',function(){ensureFullscreen()},true);
document.addEventListener('keydown',function(e){if(e.keyCode===13||e.keyCode===32)ensureFullscreen()},true);
function focusPlay(){if(visible&&!$('play').disabled&&document.activeElement===document.body)$('play').focus()}
function keyAction(e){if(!visible)return;var k=e.keyCode,focused=document.activeElement,tag=(focused.tagName||'').toLowerCase();
if(k===179||k===415||k===19||k===10252||k===413){e.preventDefault();if(!e.repeat){if(k===415)command('play');else if(k===19||k===413)command('pause');else togglePlay()}return}
if(k===176||k===177){e.preventDefault();if(!e.repeat)command(k===176?'next':'previous');return}
if(k===412||k===417){e.preventDefault();seekBy(k===412?-10:10);return}
if(k===70){e.preventDefault();fullscreen();return}
if(k===13||k===32){e.preventDefault();if(e.repeat)return;if(tag==='button'&&focused.id!=='join')focused.click();else if(focused.id==='seek'){seekEditing=false;holdSeekUntil=performance.now()+950;command('seek',+focused.value);$('play').focus()}else if(focused.id==='volume'){volumeEditing=false;setPlayerVolume(+focused.value)}else togglePlay();return}
if(k===37||k===39||k===38||k===40){e.preventDefault();if(focused.id==='volume'&&(k===37||k===39)){setPlayerVolume(+focused.value+(k===37?-.05:.05));return}if(k===38){$('seek').focus();return}if(k===40){$('play').focus();return}if(focused.id==='seek'){seekBy(k===37?-5:5);return}var list=[$('prev'),$('play'),$('next'),$('mute'),$('volume'),$('listen')].filter(function(x){return !x.disabled}),i=list.indexOf(focused);if(list.length)list[i<0?Math.min(1,list.length-1):(i+(k===37?-1:1)+list.length)%list.length].focus()}}
document.addEventListener('keydown',keyAction);
function updateControls(s){var ids=['play','prev','next'];for(var i=0;i<ids.length;i++)$(ids[i]).disabled=!s.music;$('seek').disabled=!s.canSeek;$('volume').disabled=!s.music;$('mute').disabled=!s.music;
if(!volumeEditing&&pendingVolume===null&&performance.now()>holdVolumeUntil)renderVolume(s.volume);
var glyph=s.playing?'M7 5h4v14H7zM14 5h4v14h-4z':'M8 5l12 7-12 7z';if($('playGlyph').getAttribute('d')!==glyph)$('playGlyph').setAttribute('d',glyph);
$('play').setAttribute('aria-label',s.playing?'Tạm dừng':'Phát');if(!seekEditing)$('seek').max=Math.max(1,s.duration||0);focusPlay()}
function poll(){if(busy||!token)return;busy=true;var sent=performance.now(),session=epoch;req('/state','GET',function(status,value){busy=false;if(session!==epoch)return;if(status===401){resetPair();return}if(status!==200){snapshot=null;setBands(null);routeGranted=false;audio.muted=true;audio.pause();$('msg').textContent='Mất kết nối · đang thử lại';return}
try{var s=JSON.parse(value),now=performance.now(),previous=snapshot,changed=!previous||previous.track!==s.track,rewound=!previous||timelineKey(previous)!==timelineKey(s);var elapsed=Math.max(0,s.elapsed+(s.playing&&!s.seeking?Math.min(.12,(now-sent)/2000)*s.speed:0)),predicted=previous?clock:elapsed;
routeGranted=!!s.tvAudio&&listen&&!audioBlocked&&audioKey===s.audio;if(routeGranted)autoStart=false;if(!routeGranted)audio.muted=true;snapshot=s;anchor=now;if(rewound||s.seeking||!s.playing||!previous.playing||Math.abs(predicted-elapsed)>.65){clock=elapsed}else{clock=predicted+(elapsed-predicted)*.22}
if(changed){clearCover();setBands(null);holdSeekUntil=0;seekEditing=false;for(var k=0;k<levels.length;k++)levels[k]=0}buildLyrics(s);refreshLyricViewport();setBands(s.playing?s.bands:null);updateControls(s);syncAudio(s,elapsed);flushVolume();
var title=s.music?s.title:'Open Media Player';if($('title').textContent!==title)$('title').textContent=title;if($('artist').textContent!==s.artist)$('artist').textContent=s.artist;var msg=s.music?(s.playing?'':'Tạm dừng'):'Đang chờ nhạc';if($('msg').textContent!==msg)$('msg').textContent=msg;updateCover(s.cover)
}catch(e){snapshot=null;setBands(null);routeGranted=false;audio.muted=true;audio.pause()}})}
function draw(dt){var max=0;for(var i=0;i<64;i++){var tau=targets[i]>levels[i] ? .085 : .18;levels[i]+=(targets[i]-levels[i])*(1-Math.exp(-dt/tau));if(levels[i]<.0005)levels[i]=0;max=Math.max(max,levels[i])}
ctx.clearRect(0,0,canvas.width,canvas.height);if(max<.002)return;var w=canvas.width,h=canvas.height,dx=w/63,points=[];
for(var k=0;k<64;k++){var edge=Math.sin(Math.PI*k/63);points.push([k*dx,h-6-levels[k]*(h-14)*(.45+.55*edge)])}
ctx.beginPath();ctx.moveTo(points[0][0],points[0][1]);for(var j=1;j<points.length-1;j++){ctx.quadraticCurveTo(points[j][0],points[j][1],(points[j][0]+points[j+1][0])*.5,(points[j][1]+points[j+1][1])*.5)}ctx.lineTo(points[63][0],points[63][1]);ctx.strokeStyle=gradient;ctx.lineWidth=2.2;ctx.lineCap='round';ctx.stroke();ctx.lineTo(w,h);ctx.lineTo(0,h);ctx.closePath();ctx.globalAlpha=.14;ctx.fillStyle=gradient;ctx.fill();ctx.globalAlpha=1}
function frame(now){requestAnimationFrame(frame);var dt=frameAt?Math.min(.08,Math.max(0,(now-frameAt)/1000)):0;frameAt=now;if(!visible)return;if(snapshot){var s=snapshot;if(s.playing&&!s.seeking&&now-anchor<1200)clock+=dt*(s.speed||1);var t=receiverTime(s);if(rows.length)setLine(activeLine(t+s.offset),false);if(!seekEditing&&now>holdSeekUntil&&now-lastProgressAt>80){lastProgressAt=now;$('seek').value=Math.min(s.duration||0,Math.max(0,t));$('elapsed').textContent=formatTime(t);$('remaining').textContent='-'+formatTime((s.duration||0)-t)}}draw(dt)}
try{var saved=localStorage.getItem('omp-tv-token-v2');if(saved){token=saved;listen=true;routeGranted=false;listenLabel('Âm thanh TV · Đang kết nối');epoch++;visible=true;$('pair').style.display='none';$('main').style.display='block';poll()}}catch(e){}
ensureFullscreen();
setInterval(poll,140);requestAnimationFrame(frame);
})();
</script></body></html>
"""#
}

// Decode local PCM independently of VLC; no microphone permission, no synthetic
// animation. Unsupported formats and remote streams remain at rest.

// Experimental, local-only AI lyrics export. The FFT observes all sound, not words.
