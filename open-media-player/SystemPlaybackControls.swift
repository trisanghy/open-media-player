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

final class PlayerSystemControls: NSObject {
    weak var state:PlayerState?
    private var items:[NSStatusItem]=[]
    private var combinedClickCount=0
    private var combinedClickToken=UUID()
    private var combinedClickWork:DispatchWorkItem?
    private var lastTrackID:String?
    private var lastIcons:[String]=[]
    private var lastControlLanguage=""
    private var lastControlActive:Bool?
    private var titleVisible=false
    private var transitionID=UUID()
    private let normalWidth:CGFloat=28
    private var remoteTargets:[(MPRemoteCommand,Any)]=[]
    private struct NowPlayingKey:Equatable{
        let track:String
        let title:String
        let artist:String
        let revision:Int
        let length:Double
    }
    private var nowPlayingKey:NowPlayingKey?
    private let legacyStreamDurationPublishing=UserDefaults.standard.bool(forKey:"media.nowPlaying.legacyStreamDurationPublishing")
    private var lastNowPlayingTime=0.0
    private var lastNowPlayingRate = -1.0
    private var lastCommandActive:Bool?
    private var lastCommandSeekable:Bool?
    // Only the remote command capability probe is cached; the actual seek
    // action, local controls and explicit route refreshes still query VLC.
    private var steadySeekability:(track:String,length:Double,uptime:Double,value:Bool)?
    private let legacySeekabilityPolling=UserDefaults.standard.bool(forKey:"media.nowPlaying.legacySeekabilityPolling")
    private var lastArtworkLookupUptime = -Double.infinity
    private var publishedArtwork:MPMediaItemArtwork?
    private var publishedArtworkTrack=""
    private var publishedArtworkIdentity:ObjectIdentifier?
    private var publishedArtworkRevision = -1
    private var lastNowPlayingUptime=0.0
    private var lastRouteCheck = -10.0
    private var routeDirty=true
    private var defaultRouteListener:AudioObjectPropertyListenerBlock?
    private var transportRouteListener:AudioObjectPropertyListenerBlock?
    private var transportListenerDevice:AudioDeviceID=0
    private var outputDevice:AudioDeviceID=0
    private var outputTransport:UInt32=0
    private var routeGeneration=UUID()
    private var artworkRequests=OMPArtworkRequestStats()
    private var metadataPublishes=0
    private var lastArtworkSourceSize=""
    private var useOriginalAirPlayArtwork=UserDefaults.standard.object(forKey:"media.airplay.originalArtwork.v1") as? Bool ?? true
    private var resettingNowPlaying=false
    private var metadataResetGeneration=UUID()
    var airPlayArtworkMode:String{useOriginalAirPlayArtwork ? "Original NSImage":"Normalized bitmap"}
    private final class OMPArtworkRequestStats{
        private let lock=NSLock()
        private var count=0
        private var size=""
        func record(_ requested:CGSize){lock.lock();count+=1;size="\(Int(min(10000,max(0,requested.width.isFinite ? requested.width:0))))x\(Int(min(10000,max(0,requested.height.isFinite ? requested.height:0))))";lock.unlock()}
        func report()->String{lock.lock();defer{lock.unlock()};return "requests=\(count) lastRequested=\(size)"}
    }
    private static func outputRoute()->(AudioDeviceID,UInt32){
        var device:AudioDeviceID=0
        var size=UInt32(MemoryLayout<AudioDeviceID>.size)
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&device)==noErr,device != 0 else{return (0,0)}
        var transport:UInt32=0;size=UInt32(MemoryLayout<UInt32>.size)
        address.mSelector=kAudioDevicePropertyTransportType
        _=AudioObjectGetPropertyData(device,&address,0,nil,&size,&transport)
        return (device,transport)
    }
    private static func routeAddress(_ selector:AudioObjectPropertySelector)->AudioObjectPropertyAddress{
        AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }
    private func observeDefaultRoute(){
        guard defaultRouteListener==nil else{return}
        var address=Self.routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
        let listener:AudioObjectPropertyListenerBlock={[weak self] _,_ in self?.routeDirty=true}
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,DispatchQueue.main,listener)==noErr{
            defaultRouteListener=listener
        }
    }
    private func removeTransportRouteListener(){
        if let listener=transportRouteListener{
            var address=Self.routeAddress(kAudioDevicePropertyTransportType)
            _=AudioObjectRemovePropertyListenerBlock(transportListenerDevice,&address,DispatchQueue.main,listener)
        }
        transportRouteListener=nil;transportListenerDevice=0
    }
    private func observeTransportRoute(_ device:AudioDeviceID){
        if transportListenerDevice==device,transportRouteListener != nil{return}
        removeTransportRouteListener()
        guard device != 0 else{return}
        var address=Self.routeAddress(kAudioDevicePropertyTransportType)
        let listener:AudioObjectPropertyListenerBlock={[weak self] _,_ in self?.routeDirty=true}
        if AudioObjectAddPropertyListenerBlock(device,&address,DispatchQueue.main,listener)==noErr{
            transportRouteListener=listener;transportListenerDevice=device
        }
    }
    private func checkOutputRoute(_ state:PlayerState){
        let now=ProcessInfo.processInfo.systemUptime
        // The callbacks mark a dirty snapshot on the main queue. Keep the
        // original poll interval if either subscription is unsupported.
        let interval:Double = defaultRouteListener != nil && transportRouteListener != nil ? 5:0.8
        guard routeDirty || now-lastRouteCheck>=interval else{return}
        routeDirty=false;lastRouteCheck=now
        let route=Self.outputRoute()
        observeTransportRoute(route.0)
        guard route.0 != outputDevice || route.1 != outputTransport else{return}
        outputDevice=route.0;outputTransport=route.1
        state.debugEvent("Audio output changed device=\(route.0) transport=\(route.1)")
        scheduleRouteRefresh(state)
    }
    private func scheduleRouteRefresh(_ state:PlayerState){
        let generation=UUID();routeGeneration=generation
        updateNowPlaying(state,force:true)
        for delay in [0.8,2.5,5.0]{
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self,weak state] in
                guard let self,let state,self.routeGeneration==generation else{return}
                self.updateNowPlaying(state,force:true)
            }
        }
    }
    func airPlayReport(_ state:PlayerState)->String{
        let route=Self.outputRoute(),info=MPNowPlayingInfoCenter.default()
        let keys=info.nowPlayingInfo ?? [:]
        return [
            "Open Media Player – AirPlay metadata diagnostics",
            "Source: \(Bundle.main.object(forInfoDictionaryKey:"OMPSourceSHA") ?? "?")",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Default audio device=\(route.0) transport=\(route.1) AirPlay=\(route.1==kAudioDeviceTransportTypeAirPlay)",
            "Playback engine=libVLC playing=\(state.playing) state=\(state.player.state)",
            "Cover available=\(state.cover != nil) sourcePixels=\(lastArtworkSourceSize) normalizedArtwork=\(publishedArtwork != nil)",
            "Now Playing readback: title=\(keys[MPMediaItemPropertyTitle] != nil) artist=\(keys[MPMediaItemPropertyArtist] != nil) artwork=\(keys[MPMediaItemPropertyArtwork] != nil) playbackState=\(info.playbackState.rawValue)",
            "Artwork delivery mode=\(airPlayArtworkMode)",
            "Metadata publications=\(metadataPublishes) "+artworkRequests.report(),
            "No receiver acknowledgement is available through this API."
        ].joined(separator:"\n")
    }
    func bind(_ state:PlayerState){self.state=state;observeDefaultRoute();bindMediaCommands()}

    // macOS Touch Bar / Control Center / media keys use the same public
    // MediaPlayer command center. Never install a global keyboard event tap.
    private func bindMediaCommands(){
        guard remoteTargets.isEmpty else{return}
        let center=MPRemoteCommandCenter.shared()
        func register(_ command:MPRemoteCommand,_ action:@escaping(PlayerState,MPRemoteCommandEvent)->Void){
            let target=command.addTarget{[weak self] event in
                guard self?.state != nil else{return .noSuchContent}
                DispatchQueue.main.async{[weak self] in
                    guard let state=self?.state else{return}
                    action(state,event);state.syncSystemControls()
                }
                return .success
            }
            remoteTargets.append((command,target))
        }
        register(center.playCommand){state,_ in
            if state.current?.kind == .photos{if !state.photoMusicPlaying{state.togglePhotoMusic()}}
            else if !state.player.isPlaying{state.toggle()}
        }
        register(center.pauseCommand){state,_ in
            if state.current?.kind == .photos{if state.photoMusicPlaying{state.togglePhotoMusic()}}
            else if state.current?.kind == .streams,!state.casting{state.requestActiveStreamPause()}
            else if state.player.isPlaying{state.toggle()}
        }
        register(center.togglePlayPauseCommand){state,_ in
            if state.current?.kind == .photos{state.togglePhotoMusic()}else{state.toggle()}
        }
        register(center.nextTrackCommand){state,_ in
            if state.current?.kind == .photos{state.nextPhotoMusic()}else{state.next()}
        }
        register(center.previousTrackCommand){state,_ in
            if state.current?.kind == .photos{state.previousPhotoMusic()}else{state.previous()}
        }
        register(center.changePlaybackPositionCommand){state,event in
            guard let e=event as? MPChangePlaybackPositionCommandEvent,state.current?.kind != .photos else{return}
            state.seek(e.positionTime)
        }
        register(center.stopCommand){state,_ in state.stop()}
    }
    // AirPlay receivers may request a raster at a different size and on a
    // background thread. Never return a lazy NSImage or a mutable view image.
    private static func receiverArtwork(_ image:NSImage,stats:OMPArtworkRequestStats)->MPMediaItemArtwork?{
        var rect=CGRect(origin:.zero,size:image.size)
        let direct=image.cgImage(forProposedRect:&rect,context:nil,hints:nil)
        let fallback=image.tiffRepresentation.flatMap{NSBitmapImageRep(data:$0)?.cgImage}
        guard let source=direct ?? fallback,source.width>0,source.height>0 else{return nil}
        let size=512
        guard let context=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
        context.setFillColor(CGColor(gray:0.08,alpha:1));context.fill(CGRect(x:0,y:0,width:size,height:size))
        context.interpolationQuality = .high
        let scale=min(CGFloat(size)/CGFloat(source.width),CGFloat(size)/CGFloat(source.height))
        let w=CGFloat(source.width)*scale,h=CGFloat(source.height)*scale
        context.draw(source,in:CGRect(x:(CGFloat(size)-w)/2,y:(CGFloat(size)-h)/2,width:w,height:h))
        guard let raster=context.makeImage() else{return nil}
        // Encode an opaque, standard sRGB JPEG; do not rely on NSImage's
        // lazy representations or a logical size that differs from pixels.
        var normalized=raster
        if let jpeg=CFDataCreateMutable(nil,0),let destination=CGImageDestinationCreateWithData(jpeg,"public.jpeg" as CFString,1,nil){
            CGImageDestinationAddImage(destination,raster,[kCGImageDestinationLossyCompressionQuality:0.92] as CFDictionary)
            if CGImageDestinationFinalize(destination),let source=CGImageSourceCreateWithData(jpeg,nil),let decoded=CGImageSourceCreateImageAtIndex(source,0,nil){normalized=decoded}
        }
        let stableImage=normalized
        return MPMediaItemArtwork(boundsSize:CGSize(width:size,height:size)){requested in
            stats.record(requested)
            let width=requested.width.isFinite && requested.width>=16 ? Int(min(1024,max(16,requested.width.rounded()))):size
            let height=requested.height.isFinite && requested.height>=16 ? Int(min(1024,max(16,requested.height.rounded()))):size
            guard let resized=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return NSImage(cgImage:stableImage,size:NSSize(width:size,height:size))}
            resized.setFillColor(CGColor(gray:0.08,alpha:1));resized.fill(CGRect(x:0,y:0,width:width,height:height))
            let side=CGFloat(min(width,height))
            resized.interpolationQuality = .high
            resized.draw(stableImage,in:CGRect(x:(CGFloat(width)-side)/2,y:(CGFloat(height)-side)/2,width:side,height:side))
            guard let pixels=resized.makeImage() else{return NSImage(cgImage:stableImage,size:NSSize(width:size,height:size))}
            let bitmap=NSBitmapImageRep(cgImage:pixels)
            let result=NSImage(size:NSSize(width:width,height:height));result.addRepresentation(bitmap)
            return result
        }
    }
    func switchAirPlayArtworkMode(_ state:PlayerState){
        useOriginalAirPlayArtwork.toggle()
        UserDefaults.standard.set(useOriginalAirPlayArtwork,forKey:"media.airplay.originalArtwork.v1")
        refreshNowPlaying(state)
    }
    func refreshNowPlaying(_ state:PlayerState){
        nowPlayingKey=nil;publishedArtworkTrack="";publishedArtworkIdentity=nil;publishedArtworkRevision = -1
        publishedArtwork=nil;artworkRequests=OMPArtworkRequestStats()
        // Invalidate the old artwork identity on an explicit refresh without touching VLC or audio routing.
        routeGeneration=UUID();let generation=UUID();metadataResetGeneration=generation
        resettingNowPlaying=true
        MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){[weak self,weak state] in
            guard let self,self.metadataResetGeneration==generation else{return}
            self.resettingNowPlaying=false
            if let state{self.scheduleRouteRefresh(state)}
        }
    }
    private func updateNowPlaying(_ state:PlayerState,force:Bool=false,sample:(time:Double,running:Bool)?=nil){
        guard !resettingNowPlaying else{return}
        let photos=state.current?.kind == .photos
        let item=photos ? state.photoMusic:state.current
        let active=item != nil
        // These setters may cross into MediaRemote even for identical values.
        // Update capabilities only when changed, or after an explicit refresh.
        if force || lastCommandActive != active{
            let center=MPRemoteCommandCenter.shared()
            for command in [center.playCommand,center.pauseCommand,center.togglePlayPauseCommand,center.nextTrackCommand,center.previousTrackCommand,center.stopCommand]{
                command.isEnabled=active
            }
            lastCommandActive=active
        }
        let uptime=ProcessInfo.processInfo.systemUptime
        let seekable:Bool
        if !legacySeekabilityPolling,!force,!photos,let item,item.kind == .music,
           item.url.isFileURL,sample?.running==true{
            if let cached=steadySeekability,cached.track==item.id,cached.length==state.duration,
               uptime-cached.uptime<1{
                seekable=cached.value
            }else{
                seekable=state.canSeek
                steadySeekability=(item.id,state.duration,uptime,seekable)
            }
        }else{
            steadySeekability=nil
            seekable=active && !photos && state.canSeek
        }
        if force || lastCommandSeekable != seekable{
            MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled=seekable
            lastCommandSeekable=seekable
        }
        guard let item else{
            if nowPlayingKey != nil{
                let info=MPNowPlayingInfoCenter.default()
                info.nowPlayingInfo=nil;info.playbackState = .stopped
            }
            nowPlayingKey=nil;lastNowPlayingRate = -1;publishedArtwork=nil;publishedArtworkTrack="";publishedArtworkIdentity=nil;publishedArtworkRevision = -1
            return
        }
        let title=state.songDisplay(item)
        let artist=state.songArtist(item)
        // Only steady local music/IPTV can provide a validated clock sample.
        // Forced publications, transitions and all other paths retain live reads.
        let shared = !force && !photos && (item.kind == .music || item.kind == .streams) ? sample:nil
        let rate=(photos ? state.photoMusicPlaying:(shared?.running ?? state.player.isPlaying)) ? Double(state.speed):0
        let time=shared?.time ?? max(0,Double(state.player.time.intValue)/1000)
        let length=photos ? max(0,Double(state.player.media?.length.intValue ?? 0)/1000):state.duration
        let revision=state.artworkRevision(item.id)
        // Use the current cover first, then the matching cached cover if enrichment is still loading.
        let liveImage=photos ? nil:state.cover
        let identity=liveImage.map{ObjectIdentifier($0)}
        let trackChanged=publishedArtworkTrack != item.id
        let artworkKeyChanged=trackChanged || publishedArtworkIdentity != identity || publishedArtworkRevision != revision
        let artworkUptime=uptime
        // Avoid disk cache probes and image decoding on every playback tick.
        // Missing artwork may appear asynchronously; retry at a bounded rate.
        let shouldLookup=force || artworkKeyChanged || (publishedArtwork==nil && artworkUptime-lastArtworkLookupUptime>=5)
        let image=shouldLookup ? (liveImage ?? OMPSongArt.load(item.id) ?? OMPSongArt.loadFallback(item.id)):nil
        if shouldLookup{lastArtworkLookupUptime=artworkUptime}
        let artworkChanged=artworkKeyChanged || (publishedArtwork==nil && image != nil)
        if artworkChanged{
            if trackChanged{publishedArtwork=nil}
            if let image{
                var bounds=CGRect(origin:.zero,size:image.size)
                if let pixels=image.cgImage(forProposedRect:&bounds,context:nil,hints:nil){lastArtworkSourceSize="\(pixels.width)x\(pixels.height)"}
                if useOriginalAirPlayArtwork,image.size.width>0,image.size.height>0{
                    // Restore the pre-TV-receiver artwork callback. Keep the original pixel representation.
                    let stats=artworkRequests
                    publishedArtwork=MPMediaItemArtwork(boundsSize:image.size){requested in stats.record(requested);return image}
                }else if let artwork=Self.receiverArtwork(image,stats:artworkRequests){publishedArtwork=artwork}
            }else if trackChanged{lastArtworkSourceSize=""}
            publishedArtworkTrack=item.id;publishedArtworkIdentity=identity;publishedArtworkRevision=revision
        }
        let key=NowPlayingKey(track:item.id,title:title,artist:artist,revision:revision,length:length.isNaN ? -.infinity:length)
        var changed=key != nowPlayingKey
        // HLS reports a moving window length with small fractional jitter.
        // Avoid a full MediaRemote publication for that alone. Keep the exact
        // player duration, immediate metadata/seek/rate changes, and a bounded
        // refresh of the exact system snapshot if the window length differs.
        if changed,!force,!legacyStreamDurationPublishing,!photos,item.kind == .streams,
           let previous=nowPlayingKey,previous.track==key.track,previous.title==key.title,
           previous.artist==key.artist,previous.revision==key.revision,
           previous.length.isFinite,key.length.isFinite,previous.length>0,key.length>0,
           abs(previous.length-key.length)<0.25,uptime-lastNowPlayingUptime<5{
            changed=false
        }
        let expected=lastNowPlayingTime+max(0,uptime-lastNowPlayingUptime)*max(0,lastNowPlayingRate)
        // Now Playing extrapolates elapsed time itself. Re-publish for a
        // real seek, rate/metadata change or a new route, not every second.
        guard force || changed || artworkChanged || rate != lastNowPlayingRate || abs(time-expected)>2.0 else{return}
        // Preserve the original incremental Now Playing behavior in compatibility mode.
        // Force a complete snapshot for an explicit refresh, route change, or new artwork.
        // Resolve the MediaRemote singleton only when publishing a snapshot.
        // Ordinary playback ticks still perform the same change/seek checks.
        let info=MPNowPlayingInfoCenter.default()
        var data:[String:Any] = useOriginalAirPlayArtwork && !changed && !force && !artworkChanged ? (info.nowPlayingInfo ?? [:]):[:]
        data[MPMediaItemPropertyTitle]=title
        data[MPMediaItemPropertyArtist]=artist
        if length.isFinite,length>0{data[MPMediaItemPropertyPlaybackDuration]=length}
        data[MPNowPlayingInfoPropertyElapsedPlaybackTime]=time
        data[MPNowPlayingInfoPropertyPlaybackRate]=rate
        data[MPNowPlayingInfoPropertyDefaultPlaybackRate]=Double(state.speed)
        data[MPNowPlayingInfoPropertyMediaType]=MPNowPlayingInfoMediaType.audio.rawValue
        if let artwork=publishedArtwork{data[MPMediaItemPropertyArtwork]=artwork}
        info.nowPlayingInfo=data
        info.playbackState=rate>0 ? .playing:.paused
        metadataPublishes+=1
        if force || changed || artworkChanged{state.debugEvent("AirPlay metadata publish artwork=\(publishedArtwork != nil) route=\(outputTransport)")}
        nowPlayingKey=key;lastNowPlayingTime=time;lastNowPlayingRate=rate;lastNowPlayingUptime=uptime
    }

    private var animated:Bool{state?.effectsEnabled != false && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    private func pulse(_ sender:NSStatusBarButton){
        guard animated else{sender.alphaValue=1;return}
        sender.alphaValue=0.42
        NSAnimationContext.runAnimationGroup{context in context.duration=0.20;sender.animator().alphaValue=1}
    }
    // Each icon has its own native status item. Never nest NSButtons inside a
    // status-bar button: AppKit can route their mouse events to the host.
    @objc private func prev(_ sender:NSStatusBarButton){
        guard items.first?.button === sender else{return}
        if titleVisible{restoreControls(immediate:true)}
        pulse(sender)
        if state?.current?.kind == .photos{state?.previousPhotoMusic()}else{state?.previous()}
    }
    @objc private func toggle(_ sender:NSStatusBarButton){
        guard items.count==3,items[1].button === sender else{return}
        if titleVisible{restoreControls(immediate:true);return}
        pulse(sender)
        if state?.current?.kind == .photos{state?.togglePhotoMusic()}else{state?.toggle()}
    }
    @objc private func next(_ sender:NSStatusBarButton){
        guard items.last?.button === sender else{return}
        if titleVisible{restoreControls(immediate:true)}
        pulse(sender)
        if state?.current?.kind == .photos{state?.nextPhotoMusic()}else{state?.next()}
    }
    private func cancelCombinedClicks(){
        combinedClickWork?.cancel();combinedClickWork=nil
        combinedClickCount=0;combinedClickToken=UUID()
    }
    @objc private func combinedClick(_ sender:NSStatusBarButton){
        guard items.count==1,items.first?.button === sender,sender.isEnabled,
              let state,state.quickControls,state.combinedQuickControls else{return}
        combinedClickWork?.cancel()
        combinedClickCount+=1
        let token=UUID();combinedClickToken=token
        if combinedClickCount>=3{performCombinedClick(token);return}
        // Wait for the next click before executing a single/double action.
        // The macOS double-click interval honors the user's system setting.
        let work=DispatchWorkItem{[weak self] in self?.performCombinedClick(token)}
        combinedClickWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval,execute:work)
    }
    private func performCombinedClick(_ token:UUID){
        guard token==combinedClickToken else{return}
        let count=combinedClickCount
        cancelCombinedClicks()
        guard items.count==1,let button=items.first?.button,button.isEnabled,
              let state,state.quickControls,state.combinedQuickControls,state.current != nil else{return}
        pulse(button)
        let photoMode=state.current?.kind == .photos
        switch count{
        case 1: if photoMode{state.togglePhotoMusic()}else{state.toggle()}
        case 2: if photoMode{state.nextPhotoMusic()}else{state.next()}
        case 3: if photoMode{state.previousPhotoMusic()}else{state.previous()}
        default:break
        }
    }
    private func createItems(combined:Bool){
        // NSStatusBar inserts new items to the left; insert right-to-left.
        let actions:[Selector] = combined ? [#selector(combinedClick(_:))] : [#selector(next(_:)),#selector(toggle(_:)),#selector(prev(_:))]
        for action in actions{
            let item=NSStatusBar.system.statusItem(withLength:normalWidth)
            item.button?.target=self
            item.button?.action=action
            item.button?.sendAction(on:[.leftMouseUp])
            item.button?.imagePosition = .imageOnly
            items.insert(item,at:0)
        }
        lastIcons=[]
    }
    private func removeItems(){
        cancelCombinedClicks()
        transitionID=UUID();titleVisible=false;lastTrackID=nil;lastIcons=[];lastControlActive=nil
        items.forEach{NSStatusBar.system.removeStatusItem($0)};items=[]
    }
    private func fade(_ buttons:[NSStatusBarButton],to alpha:CGFloat,duration:Double,completion:@escaping()->Void={}){
        NSAnimationContext.runAnimationGroup({context in
            context.duration=animated ? duration:0
            for button in buttons{button.animator().alphaValue=alpha}
        },completionHandler:completion)
    }
    private func showTitle(_ title:String){
        guard items.count==3,!title.isEmpty,let center=items[1].button else{return}
        let token=UUID();transitionID=token;titleVisible=true
        let font=NSFont.systemFont(ofSize:12,weight:.medium)
        let measured=(title as NSString).size(withAttributes:[.font:font]).width
        let width=max(84,min(240,ceil(measured)+18))
        let sides=[items[0],items[2]]
        let oldButtons=items.compactMap(\.button)
        fade(oldButtons,to:0,duration:0.12){[weak self] in
            guard let self,self.transitionID==token,self.items.count==3 else{return}
            // Keep the native items and their ordering, only collapse the sides.
            for item in sides{item.button?.isEnabled=false;item.length=0}
            self.items[1].length=width
            center.image=nil;center.imagePosition = .noImage
            center.font=font;center.title=title;center.toolTip=title
            center.setAccessibilityLabel(title)
            self.fade([center],to:1,duration:0.16)
            DispatchQueue.main.asyncAfter(deadline:.now()+1.75){[weak self] in
                guard let self,self.transitionID==token else{return}
                self.restoreControls()
            }
        }
    }
    private func restoreControls(immediate:Bool=false){
        guard titleVisible,items.count==3,let center=items[1].button else{return}
        let token=UUID();transitionID=token
        let restore:()->Void = {[weak self] in
            guard let self,self.transitionID==token,self.items.count==3 else{return}
            self.titleVisible=false
            center.title="";center.imagePosition = .imageOnly
            for item in self.items{item.length=self.normalWidth}
            self.lastIcons=[]
            if let state=self.state{self.update(state)}
            let buttons=self.items.compactMap(\.button)
            if immediate{buttons.forEach{$0.alphaValue=1}}
            else{self.fade(buttons,to:1,duration:0.16)}
        }
        if immediate{restore()}
        else{fade([center],to:0,duration:0.14,completion:restore)}
    }
    func update(_ state:PlayerState,sample:(time:Double,running:Bool)?=nil){
        checkOutputRoute(state)
        updateNowPlaying(state,sample:sample)
        let photoMode=state.current?.kind == .photos
        let active=state.current != nil && (!photoMode || state.photoMusic != nil)
        let audioPlaying=photoMode ? state.photoMusicPlaying:state.playing
        guard state.quickControls else{if !items.isEmpty{removeItems()};return}
        let combined=state.combinedQuickControls
        if items.count != (combined ? 1:3){
            if !items.isEmpty{removeItems()}
            createItems(combined:combined)
        }
        if combined{
            guard let button=items.first?.button else{return}
            let language=I18n.language
            let icon=audioPlaying ? "pause.fill":"play.fill"
            if lastIcons != [icon] || lastControlLanguage != language || lastControlActive != active{
                let label=I18n.text("Click once to play or pause, twice for next, or three times for previous.")
                let image=NSImage(systemSymbolName:icon,accessibilityDescription:label);image?.isTemplate=true
                button.image=image;button.toolTip=label;button.setAccessibilityLabel(label)
                button.isEnabled=active
                lastIcons=[icon];lastControlLanguage=language;lastControlActive=active
            }
            if !active{cancelCombinedClicks()}
            return
        }
        guard items.count==3 else{return}
        if !titleVisible{
            let language=I18n.language
            let changedLanguage=lastControlLanguage != language
            let playbackIcon=audioPlaying ? "pause.fill":"play.fill"
            let changedIcons=lastIcons.count != 3 || lastIcons[1] != playbackIcon
            if changedIcons || changedLanguage || lastControlActive != active{
                let labels=["Previous","Play / Pause","Next"].map{I18n.text($0)}
                if changedIcons || changedLanguage{
                    let icons=["backward.end.fill",playbackIcon,"forward.end.fill"]
                    for (i,item) in items.enumerated(){
                        let image=NSImage(systemSymbolName:icons[i],accessibilityDescription:labels[i]);image?.isTemplate=true
                        item.button?.image=image
                    }
                    lastIcons=icons
                }
                for (i,item) in items.enumerated(){
                    let label=labels[i]
                    item.button?.toolTip=label;item.button?.setAccessibilityLabel(label)
                    item.button?.isEnabled=active
                }
                lastControlLanguage=language;lastControlActive=active
            }
        }
        let song=photoMode ? state.photoMusic:(state.current?.kind == .music ? state.current:nil)
        let id=song?.id
        if id != lastTrackID{
            let previous=lastTrackID;lastTrackID=id
            if let song,previous != nil{showTitle(state.songDisplay(song))}
            else if id==nil{restoreControls(immediate:true)}
        }
    }
    deinit{
        if let listener=defaultRouteListener{
            var address=Self.routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
            _=AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&address,DispatchQueue.main,listener)
        }
        removeTransportRouteListener()
        for (command,target) in remoteTargets{command.removeTarget(target)}
        combinedClickWork?.cancel()
        items.forEach{NSStatusBar.system.removeStatusItem($0)}
    }
}
