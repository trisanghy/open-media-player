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

// The monitor observes only events inside the media viewport, without
// installing a hit-testing overlay over the native VLC view or the controls.
// The live player and swipe pages use the same artwork geometry and fallback.
// Sample a tiny image once per cover, rather than during every playback redraw.
struct OMPSwipePreview:View{
    let item:MediaEntry
    let accent:Color
    let title:String
    let artist:String
    var photoBackground:Color = .black
    var photoInset:CGFloat = 0
    var photoRadius:CGFloat = 0
    var initialImage:NSImage? = nil
    var musicSize:CGFloat? = nil
    var musicCompact=false
    var musicActionScale:CGFloat=1
    var musicPanel:Color = .black
    var favorite=false
    @OMPState private var image:NSImage?
    var body:some View{
        GeometryReader{geo in
            ZStack{
                if item.kind == .photos{photoBackground}else if item.kind == .music{Color.clear}else{Color.black}
                if item.kind == .music{
                    let side=musicSize ?? min(geo.size.width*0.62,geo.size.height*0.57)
                    OMPMusicFixedArtworkStack(coverSize:side,compact:musicCompact,actionScale:musicActionScale){
                        OMPAlbumArtwork(size:side,cover:initialImage ?? image ?? OMPMediaThumbnail.cached(item.id),accent:accent,panel:musicPanel,record:true,songID:item.id,artworkPending:initialImage == nil && image == nil,preview:true).equatable()
                    } title:{
                        Text(title)
                    } artist:{
                        Text(artist.isEmpty ? " ":artist)
                    } actions:{
                        HStack(spacing:7){ForEach([favorite ? "heart.fill":"heart","list.bullet","pencil"],id:\.self){glyph in Image(systemName:glyph).font(.system(size:17,weight:.medium)).frame(width:40,height:40)}}
                            .scaleEffect(musicActionScale).frame(height:40*musicActionScale)
                    }
                }else if let image=initialImage ?? image{
                    Image(nsImage:image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius:item.kind == .photos ? photoRadius:0))
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .padding(item.kind == .photos ? photoInset:0)
                }else{
                    VStack(spacing:10){
                        Image(systemName:item.kind.icon).font(.system(size:42)).foregroundStyle(accent)
                        Text(title).font(.headline).lineLimit(2)
                    }.foregroundStyle(.white)
                }
            }
        }.task(id:item.id){
            guard initialImage==nil else{return}
            image=OMPMediaThumbnail.cached(item.id)
            if item.kind == .music,image==nil{
                let prepared=await OMPMediaThumbnail.prepare(item)
                if !Task.isCancelled{image=prepared.0}
            }
            if item.kind == .photos,item.url.isFileURL{
                let url=item.url
                let decoded=await Task.detached(priority:.userInitiated){()->CGImage? in
                    guard let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return nil}
                    let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600,kCGImageSourceShouldCacheImmediately:true]
                    return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
                }.value
                if !Task.isCancelled,let decoded{image=NSImage(cgImage:decoded,size:.zero)}
            }
        }
    }
}
// One-finger direct screen touch only; never interpret a mouse drag as touch.
final class OMPDirectFullscreenSwipe:NSGestureRecognizer{
    var canStart:((NSPoint)->Bool)?
    var onSwipe:((Bool)->Void)?
    private var origin:NSPoint?
    private var latest=NSPoint.zero
    override func location(in view:NSView?)->NSPoint{
        guard let host=self.view else{return .zero}
        return host.convert(latest,to:view)
    }
    override func mouseDown(with event:NSEvent){state = .failed}
    override func touchesBegan(with event:NSEvent){
        guard origin==nil,let host=view else{state = .failed;return}
        let touches=event.touches(matching:.began,in:nil).filter{$0.type == .direct}
        guard touches.count==1,let touch=touches.first else{state = .failed;return}
        let p=touch.location(in:host)
        guard canStart?(host.convert(p,to:nil))==true else{state = .failed;return}
        origin=p;latest=p
    }
    override func touchesMoved(with event:NSEvent){
        guard let host=view,let origin else{state = .failed;return}
        let touches=event.touches(matching:.touching,in:nil).filter{$0.type == .direct}
        guard touches.count==1,let touch=touches.first else{state = .failed;return}
        latest=touch.location(in:host)
        let dx=latest.x-origin.x,dy=latest.y-origin.y
        if abs(dx)>18 && abs(dx)>abs(dy)*1.25{state = .failed}
    }
    override func touchesEnded(with event:NSEvent){
        guard let host=view,let origin,
              let touch=event.touches(matching:.ended,in:nil).first(where:{$0.type == .direct}) else{state = .failed;return}
        latest=touch.location(in:host)
        // Window coordinates are consistently y-up, including flipped hosts.
        let start=host.convert(origin,to:nil),end=host.convert(latest,to:nil)
        let dx=end.x-start.x,dy=end.y-start.y
        guard let enter=Self.direction(dx:dx,dy:dy) else{state = .failed;return}
        state = .recognized
        onSwipe?(enter)
    }
    // Both inputs normalize to physical window coordinates: positive y is
    // an upward finger motion (enter fullscreen); negative y exits.
    // The normalized audit exercises this classifier, not fabricated touch hardware.
    static func direction(dx:CGFloat,dy:CGFloat)->Bool?{
        guard abs(dy)>=64,abs(dy)>abs(dx)*1.5 else{return nil}
        return dy>0
    }
    override func touchesCancelled(with event:NSEvent){state = .failed}
    override func reset(){super.reset();origin=nil;latest = .zero}
}
// AppKit has already routed the event to this exact window. Do not reject
// legitimate background scrolling due to transparent overlays or a second
// window-server hit test. Never capture another application's events.
func ompAcceptsHoveredGesture(_ event:NSEvent,window:NSWindow)->Bool{
    guard event.window === window,window.isVisible,!window.isMiniaturized,
          window.ompBlockingModalChild==nil,NSApp.modalWindow==nil else{return false}
    if NSApp.isActive && window.isKeyWindow{return true}
    return window.frame.contains(NSEvent.mouseLocation)
}
// Mouse input stays independent from the trackpad preference and recognizer.
// Own a complete left-button sequence so releasing a drag never toggles play.
struct OMPMediaMouseProbe:NSViewRepresentable{
    let mediaID:()->String?
    let eligible:()->Bool
    let wheel:(Double,CGSize,CGPoint)->Void
    let pan:(Double,Double,CGSize)->Void
    let click:(Int,CGSize,CGPoint)->Void
    final class Coordinator{
        weak var view:NSView?
        var policy:OMPMediaMouseProbe
        var monitor:Any?
        private var pressedID:String?
        private var start=CGPoint.zero
        private var previous=CGPoint.zero
        private var dragged=false
        init(_ policy:OMPMediaMouseProbe){self.policy=policy}
        func stop(){if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil};pressedID=nil}
        deinit{stop()}
        func handle(_ event:NSEvent)->NSEvent?{
            guard let view,let window=view.window else{pressedID=nil;return event}
            // A stale media press must never eat a drag or release delivered
            // by AppKit to Settings, a utility panel or another window.
            guard event.window === window else{
                if event.type == .leftMouseDown || event.type == .leftMouseUp || event.type == .leftMouseDragged{pressedID=nil;dragged=false}
                return event
            }
            let p=view.convert(event.locationInWindow,from:nil)
            let anchor=CGPoint(x:p.x-view.bounds.midX,y:view.isFlipped ? p.y-view.bounds.midY:view.bounds.midY-p.y)
            let active=NSApp.isActive && event.window === window && window.ompBlockingModalChild==nil && NSApp.modalWindow==nil &&
                !view.isHiddenOrHasHiddenAncestor && (window.isKeyWindow || (NSApp.keyWindow==nil && NSApp.mainWindow===window))
            if event.type == .leftMouseUp,let id=pressedID{
                pressedID=nil
                let moved=dragged || hypot(anchor.x-start.x,anchor.y-start.y)>=4
                if active,!moved,policy.mediaID()==id,policy.eligible(),view.bounds.contains(p){
                    policy.click(event.clickCount,view.bounds.size,anchor)
                }
                return nil
            }
            if event.type == .leftMouseDragged,let id=pressedID{
                guard active,policy.mediaID()==id else{dragged=true;return nil}
                if !dragged,hypot(anchor.x-start.x,anchor.y-start.y)>=4{dragged=true}
                if dragged{
                    policy.pan(Double(anchor.x-previous.x),Double(anchor.y-previous.y),view.bounds.size)
                    previous=anchor
                }
                return nil
            }
            if event.type == .leftMouseDown{pressedID=nil;dragged=false}
            let hoverWheel=event.type == .scrollWheel && !view.isHiddenOrHasHiddenAncestor && ompAcceptsHoveredGesture(event,window:window)
            guard (active || hoverWheel),view.bounds.contains(p),policy.eligible(),let id=policy.mediaID() else{return event}
            switch event.type{
            case .scrollWheel:
                // Precise trackpad scrolling, pinching and momentum keep their
                // existing gesture path. Only discrete wheel notches zoom here.
                guard !event.hasPreciseScrollingDeltas,event.momentumPhase.isEmpty,
                      abs(event.scrollingDeltaY)>0,abs(event.scrollingDeltaY)>=abs(event.scrollingDeltaX) else{return event}
                let delta=Double(event.scrollingDeltaY)*(event.isDirectionInvertedFromDevice ? -1:1)
                policy.wheel(delta,view.bounds.size,anchor)
                return nil
            case .leftMouseDown:
                guard event.modifierFlags.intersection([.control,.command,.option,.shift]).isEmpty else{return event}
                pressedID=id;start=anchor;previous=anchor;dragged=false
                return nil
            default:return event
            }
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSView{
        let view=NSView(frame:.zero),c=context.coordinator
        c.view=view
        c.monitor=NSEvent.addLocalMonitorForEvents(matching:[.scrollWheel,.leftMouseDown,.leftMouseDragged,.leftMouseUp]){[weak c] event in
            guard let c else{return event}
            return c.handle(event)
        }
        return view
    }
    func updateNSView(_ view:NSView,context:Context){context.coordinator.policy=self}
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator){coordinator.stop();coordinator.view=nil}
}
struct OMPViewportGestureProbe:NSViewRepresentable{
    let enabled:Bool
    let handle:(NSEvent,CGSize,CGPoint)->Bool
    var fullscreenFallback=false
    var fullscreenRegion:((CGSize,CGPoint)->Bool)?=nil
    var fullscreenSwipe:((Bool,CGSize)->Void)?=nil
    final class ProbeView:NSView{
        weak var gestureCoordinator:Coordinator?
        var windowChanged:(()->Void)?
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();windowChanged?()}
    }
    final class Coordinator{
        weak var view:NSView?
        var enabled=false
        var fullscreenFallback=false
        var handle:((NSEvent,CGSize,CGPoint)->Bool)?
        var monitor:Any?
        var trackingGesture=false
        var fullscreenRegion:((CGSize,CGPoint)->Bool)?
        var fullscreenSwipe:((Bool,CGSize)->Void)?
        var directSwipe:OMPDirectFullscreenSwipe?
        private var verticalAxis=0 // 0 undecided, 1 vertical, -1 horizontal/ineligible
        private var verticalX:CGFloat=0
        private var verticalY:CGFloat=0
        private var verticalActive=false
        private var suppressVerticalMomentum=false
        // Only set during delivery of an event proven to belong to this host.
        private var routedWheel=false
        func regionAllows(_ p:NSPoint)->Bool{
            guard enabled,let view,let window=view.window,
                  window.ompBlockingModalChild==nil,NSApp.modalWindow==nil,
                  !view.isHiddenOrHasHiddenAncestor,view.bounds.contains(p) else{return false}
            // Match the local event monitor's fullscreen fallback while the
            // borderless host is temporarily between key-window notifications.
            let activeHost=window.isKeyWindow || (fullscreenFallback && NSApp.isActive &&
                (NSApp.keyWindow === window || (NSApp.keyWindow == nil && NSApp.mainWindow === window)))
            // For a visible non-key host, AppKit still owns the event.
            let screenPoint=window.convertPoint(toScreen:view.convert(p,to:nil))
            let hovered=window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible) &&
                NSWindow.windowNumber(at:screenPoint,belowWindowWithWindowNumber:0)==window.windowNumber
            guard activeHost || hovered || routedWheel else{return false}
            let anchor=CGPoint(x:p.x-view.bounds.midX,y:view.isFlipped ? p.y-view.bounds.midY:view.bounds.midY-p.y)
            return fullscreenRegion?(view.bounds.size,anchor)==true
        }
        func attachDirect(){
            // Window reparenting can report the same content host repeatedly.
            // Preserve the mounted recognizer and an in-progress touch when the host is unchanged.
            guard #available(macOS 27.0,*),fullscreenSwipe != nil,let host=view?.window?.contentView else{
                if let directSwipe{directSwipe.view?.removeGestureRecognizer(directSwipe);self.directSwipe=nil}
                return
            }
            if let directSwipe,directSwipe.view === host{return}
            if let directSwipe{directSwipe.view?.removeGestureRecognizer(directSwipe);self.directSwipe=nil}
            let recognizer=OMPDirectFullscreenSwipe(target:nil,action:nil)
            recognizer.allowedTouchTypes = .direct
            recognizer.canStart={[weak self] location in
                guard let self,let view=self.view else{return false}
                return self.regionAllows(view.convert(location,from:nil))
            }
            recognizer.onSwipe={[weak self] enter in
                guard let self,let view=self.view else{return}
                self.fullscreenSwipe?(enter,view.bounds.size)
            }
            host.addGestureRecognizer(recognizer);directSwipe=recognizer
        }
        func verticalScroll(_ event:NSEvent,p:NSPoint,size:CGSize,anchor:CGPoint)->Bool{
            guard event.type == .scrollWheel else{return false}
            routedWheel=event.window === view?.window && view?.window != nil
            defer{routedWheel=false}
            return verticalScroll(phase:event.phase,momentum:event.momentumPhase,precise:event.hasPreciseScrollingDeltas,
                                  inverted:event.isDirectionInvertedFromDevice,dx:event.scrollingDeltaX,dy:event.scrollingDeltaY,p:p){
                _=self.handle?(event,size,anchor)
            }
        }
        // The real event adapter and normalized benchmark share the complete
        // direction lock, threshold, cancellation and momentum state machine.
        func verticalScroll(phase:NSEvent.Phase,momentum:NSEvent.Phase=[],precise:Bool=true,
                            inverted:Bool,dx:CGFloat=0,dy:CGFloat=0,p:NSPoint,
                            finishHorizontal:()->Void={ })->Bool{
            guard fullscreenSwipe != nil,precise else{return false}
            if !momentum.isEmpty{return suppressVerticalMomentum}
            if phase.contains(.mayBegin){
                verticalAxis=0;verticalX=0;verticalY=0;verticalActive=false;suppressVerticalMomentum=false
                return false
            }
            if phase.contains(.began) || (!verticalActive && phase.contains(.changed)){
                verticalAxis=regionAllows(p) ? 0:-1;verticalX=0;verticalY=0
                verticalActive=true;suppressVerticalMomentum=false
            }
            guard verticalActive else{return false}
            if phase.contains(.ended) || phase.contains(.cancelled){
                let consumed=verticalAxis==1
                verticalActive=false;suppressVerticalMomentum=consumed
                if consumed{
                    // Balance the existing horizontal recognizer's initial phase.
                    finishHorizontal()
                    if !phase.contains(.cancelled),regionAllows(p),
                       let enter=OMPDirectFullscreenSwipe.direction(dx:verticalX,dy:verticalY){
                        if let view{fullscreenSwipe?(enter,view.bounds.size)}
                    }
                }
                return consumed
            }
            guard phase.contains(.began) || phase.contains(.changed),verticalAxis != -1 else{return false}
            // A physical upward swipe yields negative scrollingDeltaY in
            // natural scrolling and positive in traditional scrolling.
            let sign:CGFloat=inverted ? -1:1
            verticalX+=dx*sign;verticalY+=dy*sign
            if verticalAxis==0{
                if abs(verticalY)>=12,abs(verticalY)>abs(verticalX)*1.5{verticalAxis=1}
                else if abs(verticalX)>=12,abs(verticalX)>=abs(verticalY){verticalAxis = -1}
            }
            return verticalAxis==1
        }
        // Test the direct-touch classifier and the mounted region policy. No
        // NSEvent/NSTouch is posted; hardware delivery remains a manual check.
        func normalizedDirectSwipe(dx:CGFloat,dy:CGFloat,p:NSPoint)->Bool{
            guard regionAllows(p),let enter=OMPDirectFullscreenSwipe.direction(dx:dx,dy:dy) else{return false}
            guard let view else{return false}
            fullscreenSwipe?(enter,view.bounds.size);return true
        }
        func detach(){
            if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
            if let directSwipe{directSwipe.view?.removeGestureRecognizer(directSwipe);self.directSwipe=nil}
        }
        deinit{detach()}
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSView{
        let view=ProbeView(frame:.zero),c=context.coordinator
        c.view=view;c.enabled=enabled;c.handle=handle;c.fullscreenFallback=fullscreenFallback
        c.fullscreenRegion=fullscreenRegion;c.fullscreenSwipe=fullscreenSwipe
        view.gestureCoordinator=c
        view.windowChanged={[weak c] in c?.attachDirect()}
        c.monitor=NSEvent.addLocalMonitorForEvents(matching:[.magnify,.rotate,.smartMagnify,.scrollWheel]){[weak c] event in
            guard let c,c.enabled,let view=c.view,let window=view.window,
                  window.ompBlockingModalChild==nil,NSApp.modalWindow==nil,
                  !view.isHiddenOrHasHiddenAncestor,view.bounds.width>0,view.bounds.height>0 else{return event}
            let normal=ompAcceptsHoveredGesture(event,window:window)
            let fallback=c.fullscreenFallback && NSApp.isActive && (event.window === window || (event.window == nil && (NSApp.keyWindow === window || (NSApp.keyWindow == nil && NSApp.mainWindow === window))))
            guard normal || fallback else{if event.phase.contains(.ended) || event.phase.contains(.cancelled){c.trackingGesture=false};return event}
            // Pinch events can carry the location from gesture recognition.
            // Use the actual mouse position for the untransformed canvas.
            let location=window.convertPoint(fromScreen:NSEvent.mouseLocation)
            let p=view.convert(location,from:nil)
            let ending=event.phase.contains(.ended) || event.phase.contains(.cancelled)
            let continuing=c.trackingGesture && !event.phase.contains(.began)
            guard view.bounds.contains(p) || continuing else{if ending{c.trackingGesture=false};return event}
            let anchor=CGPoint(x:p.x-view.bounds.midX,y:view.isFlipped ? p.y-view.bounds.midY:view.bounds.midY-p.y)
            // Use the same window-local hover eligibility for both axes.
            // No global event monitor or activation of another window.
            let handled=c.verticalScroll(event,p:p,size:view.bounds.size,anchor:anchor) || c.handle?(event,view.bounds.size,anchor)==true
            if ending{c.trackingGesture=false}
            else if handled && !event.phase.isEmpty{c.trackingGesture=true}
            return handled ? nil:event
        }
        return view
    }
    func updateNSView(_ view:NSView,context:Context){
        let c=context.coordinator;c.enabled=enabled;c.handle=handle;c.fullscreenFallback=fullscreenFallback
        let changed=(c.fullscreenSwipe==nil) != (fullscreenSwipe==nil)
        c.fullscreenRegion=fullscreenRegion;c.fullscreenSwipe=fullscreenSwipe
        if changed{c.attachDirect()}
    }
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator){coordinator.detach()}
}
