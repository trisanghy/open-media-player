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

// Per-player, main-thread motion model. Do not observe it on PlayerView:
// a drag tick changes only the offset, not the library or sidebar content.
final class OMPSwipeMotion:ObservableObject{
    @Published private(set) var fraction:CGFloat=0
    func update(_ value:CGFloat){
        guard fraction != value else{return}
        fraction=value
    }
}
private struct OMPSwipeMotionOffset:ViewModifier{
    @ObservedObject var motion:OMPSwipeMotion
    let width:CGFloat
    let base:CGFloat
    let legacyFraction:CGFloat?
    func body(content:Content)->some View{
        content.offset(x:Self.displacement(fraction:legacyFraction ?? motion.fraction,base:base,width:width))
    }
    static func displacement(fraction:CGFloat,base:CGFloat,width:CGFloat)->CGFloat{
        (base+fraction)*width
    }
}

extension PlayerView{
    func maybeAutoPiP(){
        guard !OMPBenchmark.active else{return}
        guard autoPiP,!pipSwipeHidden,isVideo,state.playing,!state.casting,!pipActive,!contentFullscreen,Date().timeIntervalSince(pipClosedAt)>1.5,
              let window=playerHostWindow,window.ompModalChild==nil,NSApp.modalWindow==nil,
              !showSleepTimer,!showCastPicker,!showTransportCC,!showTransportOptions,!showVideoSizing,!showMetadata,!showSubtitles,!showURL,!showFolders,!showStreamSources,!showSavedFilePicker,!showListEditor else{return}
        // A menu or sheet can temporarily resign key without switching apps.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){
            guard autoPiP,!pipSwipeHidden,isVideo,state.playing,!state.casting,!pipActive,!contentFullscreen,Date().timeIntervalSince(pipClosedAt)>1.5,
                  window.ompModalChild==nil,NSApp.modalWindow==nil,
                  !showSleepTimer,!showCastPicker,!showTransportCC,!showTransportOptions,!showVideoSizing,!showMetadata,!showSubtitles,!showURL,!showFolders,!showStreamSources,!showSavedFilePicker,!showListEditor,
                  !NSApp.isActive || window.isMiniaturized else{return}
            enterPiP(automatic:true)
        }
    }
    var isVideo:Bool{state.current?.kind == .video || state.current?.kind == .streams}
    func toggleVideoFullscreen(){
        guard isVideo else{return}
        if videoFullscreen{leaveVideoFullscreen();return}
        if pipActive{pipController.close()}
        let candidate=playerHostWindow ?? NSApp.mainWindow ?? NSApp.keyWindow
        guard let window=candidate?.ompModalParent ?? candidate,window.ompBlockingModalChild==nil,NSApp.modalWindow==nil else{return}
        let snapshot=window.styleMask.contains(.fullScreen) ? nil:OMPPhotoWindowSnapshot(window)
        snapshot?.prepareBorderlessStyle()
        if showVideoSizing{showVideoSizing=false}
        if showTransportCC{showTransportCC=false}
        if showTransportOptions{showTransportOptions=false}
        if !expandedPlayer{expandedPlayer=true}
        videoFullscreen=true
        resetVideoTransport()
        fullscreenIdle.last=ProcessInfo.processInfo.systemUptime
        fullscreenIdle.mouse=NSEvent.mouseLocation
        videoFullscreenWindow=window;videoFullscreenFallback=false
        ownsVideoFullscreen = !window.styleMask.contains(.fullScreen)
        guard ownsVideoFullscreen else{refreshNotchInset();return}
        let request=UUID();videoFullscreenRequest=request
        guard let snapshot else{return}
        videoFullscreenSnapshot=snapshot
        videoFullscreenFallback=true
        snapshot.fillScreen(borderless:true,hideSystemChrome:true,animated:!reduceMotion)
        refreshNotchInset()
        NSCursor.setHiddenUntilMouseMoves(true)
        let phaseToken=OMPFullscreenDeferredPhases.token
        DispatchQueue.main.asyncAfter(deadline:.now()+(reduceMotion ? 0.25:0.35)){
            guard videoFullscreen,videoFullscreenRequest==request,videoFullscreenWindow === window else{return}
            if let screen=window.screen,
               abs(window.frame.width-screen.frame.width)>1 || abs(window.frame.height-screen.frame.height)>1 ||
               abs(window.frame.minX-screen.frame.minX)>1 || abs(window.frame.minY-screen.frame.minY)>1{
                OMPFullscreenDeferredPhases.measure(phaseToken,"enterFrameCorrection"){
                    snapshot.fillScreen(borderless:true,hideSystemChrome:true)
                }
            }
            OMPFullscreenDeferredPhases.measure(phaseToken,"enterNotch"){refreshNotchInset()}
            if let host=state.videoHost{
                OMPFullscreenDeferredPhases.measure(phaseToken,"enterSizing"){
                    // In-place IPTV native fit already has a geometry-independent
                    // sizing key. Preserve it only for the still-connected player.
                    let stableIPTV=state.current?.kind == .streams && state.streamSwitchTarget==nil &&
                        !state.casting && !state.videoHostAway && host.window === window &&
                        host.sizingPlayer === state.player && state.connectedVideoPlayer === state.player &&
                        !state.needsVideoSurfaceReconnect(host)
                    host.invalidateSizing(preserveNativeFit:stableIPTV)
                }
                OMPFullscreenDeferredPhases.measure(phaseToken,"enterReconnect"){state.reconnectVideoSurface(host)}
            }
            NSLog("OMP fullscreen window=%@ content=%@ screen=%@ titled=%@",NSStringFromRect(window.frame),NSStringFromRect(window.contentView?.bounds ?? .zero),NSStringFromRect(window.screen?.frame ?? .zero),String(window.styleMask.contains(.titled)))
        }
    }
    func leaveVideoFullscreen(){
        // Restore native chrome while the compact fullscreen tree is still active.
        // AppKit style changes can synchronously lay out the hosting view; do not
        // mount the full library/header/transport graph before that operation.
        videoFullscreenRequest=UUID()
        NSCursor.setHiddenUntilMouseMoves(false)
        if ownsVideoFullscreen,let window=videoFullscreenWindow{
            if videoFullscreenFallback{videoFullscreenSnapshot?.restore(animated:!reduceMotion)}
            else if window.styleMask.contains(.fullScreen){window.toggleFullScreen(nil)}
        }
        showVideoSizing=false;showTransportCC=false;showTransportOptions=false;videoFullscreen=false;resetVideoTransport()
        ownsVideoFullscreen=false;videoFullscreenFallback=false;videoFullscreenWindow=nil;videoFullscreenSnapshot=nil
        notchTop=0
        applyAlwaysOnTop()
        let phaseToken=OMPFullscreenDeferredPhases.token
        DispatchQueue.main.async{
            if let host=state.videoHost{
                OMPFullscreenDeferredPhases.measure(phaseToken,"exitSizing"){host.invalidateSizing()}
                OMPFullscreenDeferredPhases.measure(phaseToken,"exitReconnect"){state.reconnectVideoSurface(host)}
            }
        }
    }
    var swipeHasOutgoing:Bool{swipeOutgoingPhoto != nil || swipeOutgoingMedia != nil}
    var mediaViewport:OMPViewportTransform{
        get{state.sharedMediaViewport.transform}
        nonmutating set{state.setMediaViewport(newValue)}
    }
    func clearSwipeVisuals(){
        if isVideo && (swipeFraction != 0 || swipeHasOutgoing){state.debugEvent("video swipe reset offset="+String(Double(swipeFraction)))}
        var tx=Transaction();tx.disablesAnimations=true
        swipeSession.token=UUID()
        swipeSession.pendingMusic=nil;swipeSession.pendingOrigin=nil
        withTransaction(tx){
            if swipeFraction != 0{swipeFraction=0}
            if swipePreview != nil{swipePreview=nil}
            if swipePreviewDirection != 0{swipePreviewDirection=0}
            if swipeOutgoingPhoto != nil{swipeOutgoingPhoto=nil}
            if swipeOutgoingMedia != nil{swipeOutgoingMedia=nil}
            if videoDragSnapshot != nil{videoDragSnapshot=nil}
        }
    }
    func cancelMediaSwipe(){
        let session=swipeSession
        session.token=UUID();session.active=false;session.settling=false;session.target=nil;session.committedLiveVideo=false;session.photoEdgePaging=false
        clearSwipeVisuals();state.resumeSlideshowAfterSwipe()
    }
    // Commit once the horizontal gesture crosses its threshold, even before
    // fingers lift. Keep only the old frozen frame above the new live surface.
    func finishLiveVideoSwipe(_ item:MediaEntry,direction:Int){
        let session=swipeSession
        guard !session.committedLiveVideo,let old=state.current,old.id==session.origin,old.id != item.id else{return}
        // Accessibility Reduce Motion does not display an outgoing page.
        // Avoid a native bitmap capture in that mode only.
        var phaseStart=OMPVideoSwipePhases.clock()
        let snapshot=reduceMotion ? nil:(videoDragSnapshot ?? captureOutgoingMedia(old))
        OMPVideoSwipePhases.mark("outgoingSnapshot",&phaseStart)
        let token=UUID();session.token=token
        session.active=false;session.settling=false;session.committedLiveVideo=true
        session.suppressMomentum=true;session.target=nil
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){
            swipePreview=nil
            swipePreviewDirection=direction
            swipeOutgoingMedia=snapshot
            videoDragSnapshot=nil
            OMPVideoSwipePhases.mark("transitionState",&phaseStart)
            state.commitMediaSwipe(item,direction:direction)
            OMPVideoSwipePhases.mark("mediaCommit",&phaseStart)
            mediaViewport=OMPViewportTransform()
        }
        OMPVideoSwipePhases.mark("viewportAndTransaction",&phaseStart)
        guard !reduceMotion else{clearSwipeVisuals();return}
        let destination=CGFloat(-direction)
        DispatchQueue.main.async{
            guard session.token==token else{return}
            withAnimation(.timingCurve(0.18,0.78,0.22,1,duration:0.18)){swipeFraction=destination}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18){
                guard session.token==token else{return}
                clearSwipeVisuals()
            }
        }
    }
    func finishMediaSwipe(commit:Bool){
        let session=swipeSession
        guard !session.settling else{return}
        let target=commit ? session.target:nil
        let direction=session.direction
        session.active=false;session.settling=true
        let valid=target != nil && state.current?.id==session.origin
        if valid,isVideo,let target,[MediaKind.video,.streams].contains(target.kind){
            finishLiveVideoSwipe(target,direction:direction)
            return
        }
        if !reduceMotion,valid,state.current?.kind == .music,let target,target.kind == .music{
            finishMusicSwipe(target,direction:direction)
            return
        }
        if !reduceMotion{
            finishSlidingSwipe(target:valid ? target:nil,direction:direction)
            return
        }
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){
            if let target,valid{state.commitMediaSwipe(target,direction:direction)}
            else{state.resumeSlideshowAfterSwipe()}
        }
        session.settling=false;session.target=nil
        clearSwipeVisuals()
    }
    // Keep the original live card and incoming preview in the same SwiftUI
    // hierarchy until the slide completes. Avoid rebuilding lyrics, VLC and
    // disk metadata in the middle of the animation.
    func finishMusicSwipe(_ item:MediaEntry,direction:Int){
        let session=swipeSession
        let token=UUID();session.token=token
        session.pendingMusic=item;session.pendingOrigin=state.current?.id;session.pendingDirection=direction
        session.active=false;session.settling=false;session.target=nil
        let destination=CGFloat(-direction)
        let remaining=abs(Double(destination-swipeFraction))
        let duration=min(0.20,max(0.11,0.11+remaining*0.09))
        withAnimation(.timingCurve(0.20,0.72,0.20,1,duration:duration)){swipeFraction=destination}
        DispatchQueue.main.asyncAfter(deadline:.now()+duration){
            guard session.token==token else{return}
            completePendingMusicSwipe()
        }
    }
    func completePendingMusicSwipe(){
        let session=swipeSession
        guard let item=session.pendingMusic else{return}
        let direction=session.pendingDirection
        let valid=state.current?.id==session.pendingOrigin
        session.pendingMusic=nil;session.pendingOrigin=nil
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){
            if valid{state.commitMediaSwipe(item,direction:direction)}
            clearSwipeVisuals()
        }
    }
    func captureOutgoingMedia(_ item:MediaEntry)->MediaSwipeSnapshot{
        var image:NSImage?
        if item.kind == .music{image=state.cover}
        else if item.kind == .video || item.kind == .streams{
            if state.useFrameOutput,let frame=state.frameOutput.snapshotImage(){
                image=frame
            }else if let host=state.videoHost,host.window != nil,host.bounds.width>0,host.bounds.height>0{
                let targetSize=host.bounds.size
                let scale=min(1.0,640.0/max(1.0,max(targetSize.width,targetSize.height)))
                let pw=max(1,Int((targetSize.width*scale).rounded()))
                let ph=max(1,Int((targetSize.height*scale).rounded()))
                if let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pw,pixelsHigh:ph,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0){
                    bitmap.size=targetSize
                    host.cacheDisplay(in:host.bounds,to:bitmap)
                    let captured=NSImage(size:targetSize);captured.addRepresentation(bitmap);image=captured
                }
            }
        }
        return MediaSwipeSnapshot(item:item,title:item.kind == .music ? trackName:state.mediaDisplay(item),artist:state.artist,image:image ?? OMPMediaThumbnail.cached(item.id))
    }
    // Shared Spaces-like motion for photo, music, local video and IPTV.
    // The old page is retained as a snapshot while the new media starts.
    func finishSlidingSwipe(target:MediaEntry?,direction:Int){
        let session=swipeSession
        let token=UUID();session.token=token
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        let old=state.current
        let snapshot:PhotoSwipeSnapshot?=state.photo.map{photo in
            PhotoSwipeSnapshot(photo:photo,companion:state.slideshowRunning ? state.slideshowCompanion:nil,viewport:mediaViewport,inset:state.slideshowRunning || !photoFullscreen ? 12:0,radius:state.slideshowRunning ? CGFloat(slideshowCornerRadius):0,background:state.slideshowRunning ? slideshowBackground:(photoFullscreen ? .black:dark))
        }
        let commit=target != nil && old != nil
        let outgoing:MediaSwipeSnapshot?=commit && snapshot==nil ? old.map{captureOutgoingMedia($0)}:nil
        withTransaction(tx){
            if let target,commit{
                swipeOutgoingPhoto=snapshot
                swipeOutgoingMedia=outgoing
                swipePreview=target
                swipePreviewDirection=direction
                state.commitMediaSwipe(target,direction:direction)
                mediaViewport=OMPViewportTransform()
            }else{state.resumeSlideshowAfterSwipe()}
        }
        session.settling=false;session.target=nil
        let destination:CGFloat=commit ? CGFloat(-direction):0
        let remaining=abs(Double(destination-swipeFraction))
        let duration=min(0.22,max(0.12,0.12+remaining*0.10))
        DispatchQueue.main.asyncAfter(deadline:.now()+0.016){
            guard session.token==token else{return}
            withAnimation(.timingCurve(0.18,0.78,0.22,1,duration:duration)){swipeFraction=destination}
            DispatchQueue.main.asyncAfter(deadline:.now()+duration){
                guard session.token==token else{return}
                clearSwipeVisuals()
            }
        }
    }
    func photoSwipeSnapshotPage(_ snapshot:PhotoSwipeSnapshot)->some View{
        GeometryReader{geo in
            let size=geo.size
            let w=max(1,Double(size.width-2*snapshot.inset)),h=max(1,Double(size.height-2*snapshot.inset))
            let dimensions=snapshot.photo.size
            let fitted=snapshot.companion != nil ? (w,h):OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:w,viewportHeight:h)
            let scale=CGFloat(snapshot.viewport.zoom*snapshot.viewport.rotationFit(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height)))
            ZStack{
                snapshot.background
                Group{
                    if let companion=snapshot.companion{
                        let box=CGSize(width:max(1,size.width-2*snapshot.inset),height:max(1,size.height-2*snapshot.inset))
                        let fit=OMPSlideshowPairLayout.sizes(OMPSlideshowPairLayout.pixelSize(snapshot.photo),OMPSlideshowPairLayout.pixelSize(companion),in:box,gap:8)
                        HStack(spacing:8){
                            Image(nsImage:snapshot.photo).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:snapshot.radius)).frame(width:fit.0.width,height:fit.0.height)
                            Image(nsImage:companion).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:snapshot.radius)).frame(width:fit.1.width,height:fit.1.height)
                        }.frame(width:box.width,height:box.height,alignment:.center)
                    }else{
                        Image(nsImage:snapshot.photo).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:snapshot.radius)).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }.padding(snapshot.inset).frame(width:size.width,height:size.height)
                    .scaleEffect(scale).rotationEffect(.degrees(snapshot.viewport.degrees))
                    .offset(x:CGFloat(snapshot.viewport.x),y:CGFloat(snapshot.viewport.y))
            }.frame(width:size.width,height:size.height).clipped()
        }
    }
    // Common normalized gesture input. Real NSEvents and opt-in benchmark
    // samples use the identical production gesture/state-transition code.
    func handleHorizontalMediaSwipe(_ event:NSEvent,width:CGFloat,pan:Bool=false,edgeDX:Double?=nil)->Bool{
        handleHorizontalMediaSwipe(OMPGestureInput(event),width:width,pan:pan,edgeDX:edgeDX)
    }
    func handleHorizontalMediaSwipe(_ event:OMPGestureInput,width:CGFloat,pan:Bool=false,edgeDX:Double?=nil)->Bool{
        guard event.type == .scrollWheel,event.hasPreciseScrollingDeltas else{return false}
        let session=swipeSession
        if !event.momentumPhase.isEmpty{return session.suppressMomentum}
        if session.committedLiveVideo{
            if event.phase.contains(.ended) || event.phase.contains(.cancelled){
                session.committedLiveVideo=false;session.active=false;return true
            }
            guard event.phase.contains(.began) else{return true}
            session.committedLiveVideo=false
        }
        if session.settling{return true}
        if (event.phase.contains(.began) && (edgeDX==nil || !session.active)) || (!session.active && (event.phase.contains(.mayBegin) || event.phase.contains(.changed))){
            if session.pendingMusic != nil{completePendingMusicSwipe()}
            session.tracker.reset();session.active=true;session.blockedByPan=pan && edgeDX==nil;session.photoEdgePaging=false
            session.direction=0;session.target=nil;session.origin=state.current?.id;session.suppressMomentum=false
            clearSwipeVisuals()
        }
        if event.phase.contains(.cancelled) || event.phase.contains(.ended){
            let consumed=session.tracker.consumesHorizontal
            if consumed{
                session.suppressMomentum=true
                let releaseWidth=state.current?.kind == .music || session.photoEdgePaging ? min(width,420):width
                // Reduce photo and music release distance another 20% from 0.60 (0.48 of original).
                // Preserve the existing viewport width and edge-paging rules.
                let shortSwipe=state.current?.kind == .music || state.current?.kind == .photos
                let direction=session.tracker.releaseDirection(width:Double(releaseWidth),distanceScale:shortSwipe ? 0.48:1)
                finishMediaSwipe(commit:!event.phase.contains(.cancelled) && direction != 0 && direction==session.direction && session.target != nil)
            }else{session.active=false}
            session.photoEdgePaging=false
            return consumed
        }
        if let _=edgeDX{session.blockedByPan=false;session.photoEdgePaging=true}
        else if pan{session.blockedByPan=true;return false}
        guard horizontalMediaSwipe,session.active,!session.blockedByPan,
              event.phase.contains(.changed) || event.phase.contains(.began) else{return false}
        let sign=event.isDirectionInvertedFromDevice ? 1.0:-1.0
        // Edge paging already receives physical content-space displacement.
        // Do not apply the wheel direction convention to a clamped pan residual.
        session.tracker.drag(dx:edgeDX ?? Double(event.scrollingDeltaX)*sign,dy:edgeDX == nil ? Double(event.scrollingDeltaY)*sign:0)
        guard session.tracker.consumesHorizontal else{return false}
        if !session.suppressMomentum{
            state.pauseSlideshowForSwipe();session.suppressMomentum=true
        }
        let direction=session.tracker.x<0 ? 1:-1
        if direction != session.direction{
            session.direction=direction;session.target=state.swipeNeighbor(direction)
            swipePreview=isVideo ? nil:session.target;swipePreviewDirection=direction
        }
        if isVideo,let target=session.target,[MediaKind.video,.streams].contains(target.kind){
            if edgeDX != nil,!reduceMotion{
                if videoDragSnapshot==nil,let item=state.current{videoDragSnapshot=captureOutgoingMedia(item)}
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){swipeFraction=CGFloat(session.tracker.progress(width:Double(width),hasNeighbor:true))}
            }
            // Edge paging commits on release so a user can reverse the drag.
            if edgeDX==nil && session.tracker.releaseDirection(width:Double(min(width,320)))==direction{
                if !reduceMotion{swipeFraction=CGFloat(session.tracker.progress(width:Double(width),hasNeighbor:true))}
                finishLiveVideoSwipe(target,direction:direction)
            }
            wakeFullscreen()
            return true
        }
        if !reduceMotion{
            var tx=Transaction();tx.disablesAnimations=true
            withTransaction(tx){swipeFraction=CGFloat(session.tracker.progress(width:Double(width),hasNeighbor:session.target != nil))}
        }
        wakeFullscreen();wakePhotoControls()
        return true
    }
    func handleMusicSwipe(_ event:NSEvent,width:CGFloat)->Bool{
        guard trackpadGestures,horizontalMediaSwipe,!browsing,!viewportModalOpen,!showingTrackList,!showSpectrumPicker,(!musicControlsHover || !NSApp.isActive || event.window?.isKeyWindow != true),state.current?.kind == .music else{return false}
        return handleHorizontalMediaSwipe(event,width:width)
    }
    private func swipeMotionOffset(_ width:CGFloat,base:CGFloat=0)->OMPSwipeMotionOffset{
        OMPSwipeMotionOffset(motion:swipeMotion,width:width,base:base,
            legacyFraction:Self.legacySwipeMotion ? swipeFraction:nil)
    }
    func swipePage<Content:View>(musicSize:CGFloat?=nil,musicCompact:Bool=false,musicActionScale:CGFloat=1,@ViewBuilder content:()->Content)->some View{
        // Build the view value now, rather than capturing a non-escaping
        // builder in GeometryReader's stored closure.
        let page=content()
        return GeometryReader{geo in
            ZStack{
                page.frame(width:geo.size.width,height:geo.size.height)
                    .modifier(swipeMotionOffset(geo.size.width,base:swipeHasOutgoing ? CGFloat(swipePreviewDirection):0))
                if swipeHasOutgoing,let item=swipePreview,[MediaKind.video,.streams].contains(item.kind),!state.player.hasVideoOut{
                    OMPSwipePreview(item:item,accent:accent,title:state.mediaDisplay(item),artist:state.songArtist(item))
                        .frame(width:geo.size.width,height:geo.size.height)
                        .modifier(swipeMotionOffset(geo.size.width,base:CGFloat(swipePreviewDirection)))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if let snapshot=swipeOutgoingPhoto,!reduceMotion{
                    photoSwipeSnapshotPage(snapshot)
                        .frame(width:geo.size.width,height:geo.size.height)
                        .modifier(swipeMotionOffset(geo.size.width))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }else if let snapshot=swipeOutgoingMedia,!reduceMotion{
                    OMPSwipePreview(item:snapshot.item,accent:accent,title:snapshot.title,artist:snapshot.artist,initialImage:snapshot.image,musicSize:musicSize,musicCompact:musicCompact,musicActionScale:musicActionScale,musicPanel:panel,favorite:state.favorites.contains(snapshot.item.id))
                        .id(snapshot.item.id)
                        .frame(width:geo.size.width,height:geo.size.height)
                        .modifier(swipeMotionOffset(geo.size.width))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }else if let item=swipePreview,!reduceMotion{
                    OMPArtworkRevisionReader(id:item.id){
                        OMPSwipePreview(item:item,accent:accent,title:state.mediaDisplay(item),artist:state.songArtist(item),photoBackground:state.slideshowRunning ? slideshowBackground:(photoFullscreen ? .black:dark),photoInset:state.slideshowRunning || !photoFullscreen ? 12:0,photoRadius:state.slideshowRunning ? CGFloat(slideshowCornerRadius):0,initialImage:state.musicPreviewArtwork(item),musicSize:musicSize,musicCompact:musicCompact,musicActionScale:musicActionScale,musicPanel:panel,favorite:state.favorites.contains(item.id))
                    }.id(item.id)
                        .frame(width:geo.size.width,height:geo.size.height)
                        .modifier(swipeMotionOffset(geo.size.width,base:CGFloat(swipePreviewDirection)))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
        }
    }
    var viewportModalOpen:Bool{
        // Independent panels do not block the player's visible canvas.
        // Native popovers retain their short-lived gesture exclusion.
        playerHostWindow?.ompBlockingModalChild != nil || NSApp.modalWindow != nil ||
            confirmListDelete || showDefaultResult || showSpectrumPicker || showSleepTimer || showCastPicker || showVideoSizing || showTransportCC || showTransportOptions
    }
    func resetMediaViewport(){rotationSession.reset();zoomAnchorSession.reset();mediaViewport=OMPViewportTransform()}
    // The pointer must refer to a real point of the transformed media, not
    // the surrounding letterbox. Convert into media-local axes, clamp there,
    // and convert back to the stable viewport coordinate space.
    func mediaZoomAnchor(_ pointer:CGPoint,viewport:OMPViewportTransform,fitted:(Double,Double),size:CGSize)->CGPoint{
        let angle=viewport.radians
        let cs=cos(angle),sn=sin(angle)
        let scale=viewport.zoom*viewport.rotationFit(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
        let dx=Double(pointer.x)-viewport.x,dy=Double(pointer.y)-viewport.y
        let localX=dx*cs+dy*sn,localY = -dx*sn+dy*cs
        let halfW=max(0,fitted.0*scale/2),halfH=max(0,fitted.1*scale/2)
        let px=min(halfW,max(-halfW,localX)),py=min(halfH,max(-halfH,localY))
        return CGPoint(x:viewport.x+px*cs-py*sn,y:viewport.y+px*sn+py*cs)
    }
    func photoFittedSize(_ size:CGSize)->(Double,Double){
        let inset:Double=state.slideshowRunning || !photoFullscreen ? 12:0
        let w=max(1,Double(size.width)-2*inset),h=max(1,Double(size.height)-2*inset)
        if state.slideshowRunning && state.slideshowCompanion != nil{return(w,h)}
        let dimensions=state.photo?.size ?? size
        return OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:w,viewportHeight:h)
    }
    // Use the same fitted geometry as the native video pinch/pan path.
    func videoWidthFitSize(_ size:CGSize)->(Double,Double)?{
        let dimensions=state.videoHost?.currentGestureVideoSize() ?? state.player.videoSize
        guard dimensions.width.isFinite,dimensions.height.isFinite,dimensions.width>0,dimensions.height>0,
              size.width.isFinite,size.height.isFinite,size.width>0,size.height>0 else{return nil}
        return OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:Double(size.width),viewportHeight:Double(size.height),mode:videoSizing)
    }
    func mouseMediaID(photo:Bool)->String?{
        guard !browsing,!viewportModalOpen,!pipActive,!state.casting,!state.videoHostOnTV,
              !showIPTVFolders,!showRecommendationsPanel,let item=state.current else{return nil}
        if photo{return item.kind == .photos && state.photo != nil ? item.id:nil}
        return isVideo && !state.videoStartupFailed ? item.id:nil
    }
    func mouseCanvasEligible(photo:Bool)->Bool{
        mouseMediaID(photo:photo) != nil && !(photo ? photoControlsHover:fullscreenHover)
    }
    func mouseMediaProbe(photo:Bool)->some View{
        OMPMediaMouseProbe(mediaID:{mouseMediaID(photo:photo)},eligible:{mouseCanvasEligible(photo:photo)},
            wheel:{delta,size,anchor in updateMouseViewport(photo:photo,size:size,anchor:anchor,wheel:delta)},
            pan:{dx,dy,size in
                guard mediaViewport.zoom>1 else{return}
                updateMouseViewport(photo:photo,size:size,anchor:.zero,pan:CGPoint(x:dx,y:dy))
            },
            click:{count,size,anchor in
                if photo{
                    if count==2{updateMouseViewport(photo:true,size:size,anchor:anchor,smartZoom:true)}
                }else if count==1{
                    // A click (not a drag) toggles playback once, even when zoomed.
                    state.toggle();if videoFullscreen{wakeFullscreen()}
                }
            }).allowsHitTesting(false).accessibilityHidden(true)
    }
    func updateMouseViewport(photo:Bool,size:CGSize,anchor:CGPoint,wheel:Double?=nil,pan:CGPoint?=nil,smartZoom:Bool=false){
        guard mouseMediaID(photo:photo) != nil,size.width>0,size.height>0 else{return}
        if swipeSession.active || swipeHasOutgoing || swipeSession.settling{cancelMediaSwipe()}
        zoomAnchorSession.reset()
        let dimensions=photo ? CGSize.zero:(state.videoHost?.currentGestureVideoSize() ?? state.player.videoSize)
        let fitted=photo ? photoFittedSize(size):OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:Double(size.width),viewportHeight:Double(size.height),mode:videoSizing)
        var next=mediaViewport
        if let pan{
            next.pan(Double(pan.x),Double(pan.y))
        }else{
            let point=mediaZoomAnchor(anchor,viewport:next,fitted:fitted,size:size)
            if let wheel{next.zoomByMouseWheel(wheel,anchorX:Double(point.x),anchorY:Double(point.y))}
            else if smartZoom && photo{next.zoomTo(next.zoom>1 ? 1:2,anchorX:Double(point.x),anchorY:Double(point.y))}
        }
        next.constrain(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
        if next != mediaViewport{
            var tx=Transaction(animation:nil);tx.disablesAnimations=true
            withTransaction(tx){state.setMediaViewport(next,reference:size)}
        }
    }
    func handleViewportGesture(_ event:NSEvent,size:CGSize,anchor:CGPoint,photo:Bool)->Bool{
        // AppKit may route native pinch only to a key window. Option +
        // trackpad scroll provides hover zoom without activating the window.
        if event.type == .scrollWheel,event.hasPreciseScrollingDeltas,event.modifierFlags.contains(.option),
           event.momentumPhase.isEmpty,mouseCanvasEligible(photo:photo),
           abs(event.scrollingDeltaY)>0,abs(event.scrollingDeltaY)>=abs(event.scrollingDeltaX){
            let delta=Double(event.scrollingDeltaY)*(event.isDirectionInvertedFromDevice ? -1:1)
            updateMouseViewport(photo:photo,size:size,anchor:anchor,wheel:delta/10)
            return true
        }
        return handleViewportGesture(OMPGestureInput(event),size:size,anchor:anchor,photo:photo)
    }
    func handleViewportGesture(_ event:OMPGestureInput,size:CGSize,anchor:CGPoint,photo:Bool)->Bool{
        guard trackpadGestures,!browsing,!viewportModalOpen,!pipActive,(!state.casting || photo) else{return false}
        guard !(videoFullscreen && fullscreenHover),!(photoFullscreen && photoControlsHover) else{return false}
        // Photo transforms never need to query the native VLC decoder.
        // Video geometry may use the last valid size sampled by its mounted host.
        let dimensions=photo ? CGSize.zero:(state.videoHost?.currentGestureVideoSize() ?? state.player.videoSize)
        let fitted=photo ? photoFittedSize(size):OMPViewportTransform.fittedSize(width:Double(dimensions.width),height:Double(dimensions.height),viewportWidth:Double(size.width),viewportHeight:Double(size.height),mode:videoSizing)
        var next=mediaViewport
        let zoomSession=zoomAnchorSession
        if event.type != .magnify{zoomSession.reset()}
        switch event.type{
        case .magnify:
            if swipeSession.active || swipeHasOutgoing || swipeSession.settling{cancelMediaSwipe()}
            if event.phase.contains(.cancelled){zoomSession.reset();return true}
            let now=ProcessInfo.processInfo.systemUptime
            if zoomSession.raw==nil || event.phase.contains(.began) || now-zoomSession.lastEvent>0.4{
                zoomSession.raw=next
                zoomSession.anchor=mediaZoomAnchor(anchor,viewport:next,fitted:fitted,size:size)
            }
            zoomSession.lastEvent=now
            // Keep the unbounded focal-point transform across successive
            // increments. Per-event edge clamping must not erase its anchor.
            var raw=zoomSession.raw ?? next
            raw.magnify(Double(event.magnification),anchorX:Double(zoomSession.anchor.x),anchorY:Double(zoomSession.anchor.y))
            zoomSession.raw=raw;next=raw
            if event.phase.contains(.ended){zoomSession.reset()}
        case .rotate:
            if swipeSession.active || swipeHasOutgoing || swipeSession.settling{cancelMediaSwipe()}
            if event.phase.contains(.cancelled){rotationSession.reset();return true}
            let now=ProcessInfo.processInfo.systemUptime
            if event.phase.contains(.began) || (event.phase.isEmpty && now-rotationSession.lastEvent>0.35){rotationSession.reset()}
            rotationSession.lastEvent=now
            let step=rotationSession.snap.step(current:next.degrees,delta:-Double(event.rotation))
            if step.delta != 0{
                // Twist around the stable canvas center, not a moving mouse
                // location. At fit zoom the media must stay exactly centered.
                next.rotateAround(step.delta,anchorX:0,anchorY:0,width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
                if next.zoom<=1{next.x=0;next.y=0}
            }
            if step.snapped{NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now)}
            if event.phase.contains(.ended){rotationSession.reset()}
            rotationSession.ignoreScrollUntil=now+0.22
        case .smartMagnify:
            guard photo else{return false}
            if swipeSession.active || swipeHasOutgoing || swipeSession.settling{cancelMediaSwipe()}
            if next.zoom>1{next.zoom=1;next.x=0;next.y=0}
            else{
                let point=mediaZoomAnchor(anchor,viewport:next,fitted:fitted,size:size)
                next.magnify(1,anchorX:Double(point.x),anchorY:Double(point.y))
            }
        case .scrollWheel:
            // Trackpad twist can emit incidental scroll events. They must not
            // pan the image or trigger next/previous during the rotation.
            if ProcessInfo.processInfo.systemUptime<rotationSession.ignoreScrollUntil{return true}
            if next.zoom<=1{return handleHorizontalMediaSwipe(event,width:size.width)}
            guard event.hasPreciseScrollingDeltas else{return false}
            if horizontalMediaSwipe{
                return handleZoomedMediaScroll(event,size:size,fitted:fitted,viewport:next)
            }
            if handleHorizontalMediaSwipe(event,width:size.width,pan:true){return true}
            next.pan(Double(event.scrollingDeltaX),Double(event.scrollingDeltaY))
        default:return false
        }
        next.constrain(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
        if next != mediaViewport{
            var transaction=Transaction();transaction.disablesAnimations=true
            withTransaction(transaction){state.setMediaViewport(next,reference:size)}
        }
        return true
    }
    // Photos-style handoff: the zoomed image owns the drag until it reaches
    // its horizontal limit. Only the unconsumed distance moves the page.
    func handleZoomedMediaScroll(_ event:OMPGestureInput,size:CGSize,fitted:(Double,Double),viewport:OMPViewportTransform)->Bool{
        let session=swipeSession
        if session.settling{return true}
        if session.committedLiveVideo{
            _=handleHorizontalMediaSwipe(event,width:size.width,pan:true)
            return true
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled){
            _=handleHorizontalMediaSwipe(event,width:size.width,pan:true)
            return true
        }
        if !event.momentumPhase.isEmpty{
            if session.suppressMomentum || session.photoEdgePaging{return true}
            // Momentum may pan within this image but must never start another page.
            var next=viewport
            next.pan(Double(event.scrollingDeltaX),Double(event.scrollingDeltaY))
            next.constrain(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
            if next != viewport{
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){state.setMediaViewport(next,reference:size)}
            }
            return true
        }
        let dx=Double(event.scrollingDeltaX),dy=Double(event.scrollingDeltaY)
        let starting=event.phase.contains(.began) || !session.active
        if starting{_ = handleHorizontalMediaSwipe(event,width:size.width,pan:true)}
        guard event.phase.contains(.changed) || event.phase.contains(.began) else{return true}
        if session.photoEdgePaging{
            // Reversing a drag first closes the adjacent page. Once back at
            // zero, any remaining movement belongs to the zoomed image again.
            let x=session.tracker.x
            if x != 0,dx*x<0,abs(dx)>=abs(x){
                let remainder=dx+x
                session.tracker.reset();session.photoEdgePaging=false;session.blockedByPan=true
                session.direction=0;session.target=nil;session.suppressMomentum=false
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){swipeFraction=0;swipePreview=nil;swipePreviewDirection=0;videoDragSnapshot=nil}
                var next=viewport
                next.pan(remainder,dy)
                next.constrain(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
                withTransaction(tx){state.setMediaViewport(next,reference:size)}
                state.resumeSlideshowAfterSwipe()
                return true
            }
            _=handleHorizontalMediaSwipe(event,width:size.width,edgeDX:dx)
            return true
        }
        var next=viewport
        next.pan(dx,dy)
        next.constrain(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height))
        if next != viewport{
            var tx=Transaction(animation:nil);tx.disablesAnimations=true
            withTransaction(tx){state.setMediaViewport(next,reference:size)}
        }
        let residual=dx-(next.x-viewport.x)
        // Ignore vertical drags and tiny rounding residuals.
        if abs(dx)>abs(dy)*1.25,abs(residual)>0.5,residual*dx>0{
            _=handleHorizontalMediaSwipe(event,width:size.width,edgeDX:residual)
        }
        return true
    }
    func photoViewportScale(_ size:CGSize,viewport:OMPViewportTransform)->CGFloat{
        let fitted=photoFittedSize(size)
        return CGFloat(viewport.zoom*viewport.rotationFit(width:fitted.0,height:fitted.1,viewportWidth:Double(size.width),viewportHeight:Double(size.height)))
    }
    var videoSwipeSurface:some View{
        // The player canvas supplies a bounded viewport. Keep the native
        // drawable in one flexible layout node even behind library content.
        // Only the transient swipe snapshot needs a geometry reader for its
        // fractional horizontal offset; do not run that reader on tab/sheet
        // layout, steady video playback or fullscreen chrome changes.
        ZStack{
            NativeVideo(state:state,sizingMode:videoSizing,viewport:state.sharedMediaViewport.transform,menuProvider:makeViewedVideoMenu)
                .frame(minWidth:0,maxWidth:.infinity,minHeight:0,maxHeight:.infinity)
                .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
            if !reduceMotion,let snapshot=swipeOutgoingMedia ?? videoDragSnapshot,swipePreviewDirection != 0{
                GeometryReader{geo in
                    ZStack{
                        Color.black
                        if let image=snapshot.image{Image(nsImage:image).resizable().scaledToFit()}
                    }
                    .frame(width:geo.size.width,height:geo.size.height)
                    .modifier(swipeMotionOffset(geo.size.width))
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }.frame(minWidth:0,maxWidth:.infinity,minHeight:0,maxHeight:.infinity).clipped()
    }
}
