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

final class OMPBorderlessPiPPanel:NSPanel{
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{false}
}
// PiP uses content dimensions throughout (borderless panel). Preserve
// the exact decoded aspect, including portrait and ultrawide media.
enum OMPPiPGeometry{
    static func aspect(_ size:CGSize)->CGFloat?{
        guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0 else{return nil}
        let value=size.width/size.height
        return value.isFinite && value>0 ? value:nil
    }
    static func widthLimits(_ aspect:CGFloat,screen:NSRect)->(min:CGFloat,max:CGFloat){
        let maximum=max(1,min(max(1,screen.width-24),max(1,screen.height-24)*aspect))
        return (min(maximum,max(180,100*aspect)),maximum)
    }
    static func zoomFrame(_ old:NSRect,scale:CGFloat,aspect:CGFloat,anchor:CGPoint,screen:NSRect)->NSRect{
        guard scale.isFinite,scale>0,aspect.isFinite,aspect>0 else{return old}
        let limits=widthLimits(aspect,screen:screen)
        let width=min(limits.max,max(limits.min,old.width*scale)),height=width/aspect
        let origin=NSPoint(x:old.minX+(old.width-width)*anchor.x,y:old.minY+(old.height-height)*anchor.y)
        return frame(width:width,aspect:aspect,origin:origin,screen:screen)
    }
    static func frame(width requested:CGFloat,aspect:CGFloat,origin:NSPoint,screen:NSRect)->NSRect{
        let limits=widthLimits(aspect,screen:screen)
        let width=min(limits.max,max(limits.min,requested))
        let height=width/aspect
        return NSRect(x:min(max(origin.x,screen.minX),max(screen.minX,screen.maxX-width)),
                      y:min(max(origin.y,screen.minY),max(screen.minY,screen.maxY-height)),
                      width:width,height:height)
    }
}
final class OMPPiPRoot:NSView{
    weak var controls:NSView?
    weak var video:OMPVideoHost?
    private var resizeStart:(frame:NSRect,mouse:NSPoint,x:Int,y:Int)?
    private var moveStart:(origin:NSPoint,mouse:NSPoint)?
    private var pinchAnchor:CGPoint?
    private var swipeActive=false
    private var swipeAxis=0
    private var swipeDelta=CGPoint.zero
    private var suppressSwipeMomentum=false
    var onVerticalSwipe:((Bool)->Void)?
    var isResizingVideo:Bool{resizeStart != nil || moveStart != nil || pinchAnchor != nil}
    private static let edgeHit:CGFloat=16
    private static let cornerHit:CGFloat=30
    var onManualResize:((NSSize)->Void)?
    var resizeAspect:CGFloat=16.0/9.0
    private var resizeTracking:NSTrackingArea?
    private static func diagonalCursor(rising:Bool)->NSCursor{
        let image=NSImage(size:NSSize(width:24,height:24),flipped:false){_ in
            let p=NSBezierPath()
            p.move(to:NSPoint(x:4,y:rising ? 4:20))
            p.line(to:NSPoint(x:20,y:rising ? 20:4))
            for (x,y,sx,sy) in [(CGFloat(4),CGFloat(rising ? 4:20),CGFloat(1),CGFloat(rising ? 1:-1)),
                                (CGFloat(20),CGFloat(rising ? 20:4),CGFloat(-1),CGFloat(rising ? -1:1))]{
                p.move(to:NSPoint(x:x+sx*7,y:y));p.line(to:NSPoint(x:x,y:y));p.line(to:NSPoint(x:x,y:y+sy*7))
            }
            p.lineCapStyle = .round;p.lineJoinStyle = .round
            NSColor.white.setStroke();p.lineWidth=4;p.stroke()
            NSColor.black.setStroke();p.lineWidth=2;p.stroke()
            return true
        }
        return NSCursor(image:image,hotSpot:NSPoint(x:12,y:12))
    }
    private static let risingCursor=diagonalCursor(rising:true)
    private static let fallingCursor=diagonalCursor(rising:false)
    private func edges(_ point:NSPoint)->(Int,Int){
        guard bounds.contains(point) else{return (0,0)}
        let corner=min(Self.cornerHit,bounds.width/3,bounds.height/3)
        let margin=min(Self.edgeHit,corner)
        func axis(_ value:CGFloat,_ low:CGFloat,_ high:CGFloat,_ depth:CGFloat)->Int{
            value-low<depth ? -1:high-value<depth ? 1:0
        }
        let x=axis(point.x,bounds.minX,bounds.maxX,corner)
        let y=axis(point.y,bounds.minY,bounds.maxY,corner)
        if x != 0 && y != 0{return (x,y)}
        return (axis(point.x,bounds.minX,bounds.maxX,margin),axis(point.y,bounds.minY,bounds.maxY,margin))
    }
    private func resizeCursor(_ edge:(Int,Int))->NSCursor?{
        if edge.0 != 0 && edge.1 != 0{return edge.0==edge.1 ? Self.risingCursor:Self.fallingCursor}
        if edge.0 != 0{return .resizeLeftRight}
        if edge.1 != 0{return .resizeUpDown}
        return nil
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override var mouseDownCanMoveWindow:Bool{false}
    override func updateTrackingAreas(){
        if let resizeTracking{removeTrackingArea(resizeTracking)}
        super.updateTrackingAreas()
        let area=NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.cursorUpdate,.mouseMoved,.mouseEnteredAndExited],owner:self,userInfo:nil)
        addTrackingArea(area);resizeTracking=area
    }
    override func cursorUpdate(with event:NSEvent){
        let edge=edges(convert(event.locationInWindow,from:nil))
        if let cursor=resizeCursor(edge){cursor.set()}else{super.cursorUpdate(with:event)}
    }
    override func mouseMoved(with event:NSEvent){
        if let cursor=resizeCursor(edges(convert(event.locationInWindow,from:nil))){cursor.set()}
        else if let controls,!controls.isHidden,controls.frame.contains(convert(event.locationInWindow,from:nil)){super.mouseMoved(with:event)}
        else{NSCursor.arrow.set()}
    }
    func resizeZonesSmoke()->Bool{
        guard bounds.width>=90,bounds.height>=90 else{return false}
        let b=bounds
        for (x,y,dx,dy) in [(b.minX+22,b.minY+22,-1,-1),(b.maxX-22,b.minY+22,1,-1),(b.minX+22,b.maxY-22,-1,1),(b.maxX-22,b.maxY-22,1,1),
                            (b.minX+12,b.midY,-1,0),(b.maxX-12,b.midY,1,0),(b.midX,b.minY+12,0,-1),(b.midX,b.maxY-12,0,1),(b.midX,b.midY,0,0)]{
            let edge=edges(NSPoint(x:x,y:y))
            if edge.0 != dx || edge.1 != dy{return false}
        }
        return true
    }
    private func controlsFrame()->NSRect{
        // Keep the interactive bar outside the edge/corner resize hit zones.
        let inset=min(Self.edgeHit,bounds.width/3,bounds.height/3)
        let corner=min(Self.cornerHit,bounds.width/3,bounds.height/3)
        let height=min(38,max(0,bounds.height-2*inset))
        let y=min(corner,max(inset,bounds.height-inset-height))
        return NSRect(x:bounds.minX+inset,y:bounds.minY+y,width:max(0,bounds.width-2*inset),height:height)
    }
    func syncGeometry(){
        guard let video,video.superview === self else{return}
        if video.frame != bounds{video.frame=bounds}
        if let controls,controls.superview === self{
            let bar=controlsFrame()
            if controls.frame != bar{controls.frame=bar}
        }
        video.syncVideoSurface()
        video.applySizingIfNeeded()
    }
    override func layout(){super.layout();syncGeometry()}
    override func setFrameSize(_ newSize:NSSize){
        super.setFrameSize(newSize);syncGeometry();window?.invalidateCursorRects(for:self)
    }
    override func hitTest(_ point:NSPoint)->NSView?{
        guard let hit=super.hitTest(point) else{return nil}
        let edge=edges(convert(point,from:superview))
        // The resize border takes priority over the overlay controls.
        if edge.0 != 0 || edge.1 != 0{return self}
        if let controls,!controls.isHidden,(hit === controls || hit.isDescendant(of:controls)){return hit}
        return self
    }
    override func resetCursorRects(){
        super.resetCursorRects()
        let b=bounds,w=b.width,h=b.height
        let c=min(Self.cornerHit,w/3,h/3),m=min(Self.edgeHit,c)
        guard c>0 else{return}
        addCursorRect(NSRect(x:b.minX,y:b.minY+c,width:m,height:h-2*c),cursor:.resizeLeftRight)
        addCursorRect(NSRect(x:b.maxX-m,y:b.minY+c,width:m,height:h-2*c),cursor:.resizeLeftRight)
        addCursorRect(NSRect(x:b.minX+c,y:b.minY,width:w-2*c,height:m),cursor:.resizeUpDown)
        addCursorRect(NSRect(x:b.minX+c,y:b.maxY-m,width:w-2*c,height:m),cursor:.resizeUpDown)
        addCursorRect(NSRect(x:b.minX,y:b.minY,width:c,height:c),cursor:Self.risingCursor)
        addCursorRect(NSRect(x:b.maxX-c,y:b.maxY-c,width:c,height:c),cursor:Self.risingCursor)
        addCursorRect(NSRect(x:b.maxX-c,y:b.minY,width:c,height:c),cursor:Self.fallingCursor)
        addCursorRect(NSRect(x:b.minX,y:b.maxY-c,width:c,height:c),cursor:Self.fallingCursor)
    }
    override func mouseDown(with event:NSEvent){
        guard let window else{return}
        let edge=edges(convert(event.locationInWindow,from:nil))
        if edge.0 != 0 || edge.1 != 0{
            resizeStart=(window.frame,NSEvent.mouseLocation,edge.0,edge.1)
            resizeCursor(edge)?.set()
            return
        }
        if event.clickCount==2{
            NotificationCenter.default.post(name:Notification.Name("OMPReturnFromPiP"),object:window)
        }else{
            // Nonactivating borderless panels cannot reliably use performDrag.
            // Track in screen coordinates independently of AppKit window dragging.
            moveStart=(window.frame.origin,NSEvent.mouseLocation)
            NSCursor.closedHand.set()
        }
    }
    override func mouseDragged(with event:NSEvent){
        if let start=moveStart,let window{
            let mouse=NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x:start.origin.x+mouse.x-start.mouse.x,y:start.origin.y+mouse.y-start.mouse.y))
            return
        }
        guard let start=resizeStart,let window,let screen=window.screen ?? NSScreen.main else{return}
        let aspect=resizeAspect
        guard aspect.isFinite,aspect>0 else{return}
        let delta=CGPoint(x:NSEvent.mouseLocation.x-start.mouse.x,y:NSEvent.mouseLocation.y-start.mouse.y)
        let dw=CGFloat(start.x)*delta.x,dh=CGFloat(start.y)*delta.y*aspect
        let change=start.x==0 ? dh:start.y==0 ? dw:abs(dw)>=abs(dh) ? dw:dh
        let available=screen.visibleFrame
        let limits=OMPPiPGeometry.widthLimits(aspect,screen:available)
        let width=min(limits.max,max(limits.min,start.frame.width+change)),height=width/aspect
        let x=start.x<0 ? start.frame.maxX-width:start.x>0 ? start.frame.minX:start.frame.midX-width/2
        let y=start.y<0 ? start.frame.maxY-height:start.y>0 ? start.frame.minY:start.frame.midY-height/2
        let frame=OMPPiPGeometry.frame(width:width,aspect:aspect,origin:NSPoint(x:x,y:y),screen:available)
        if window.frame != frame{window.setFrame(frame,display:true)}
        resizeCursor((start.x,start.y))?.set()
    }
    override func mouseUp(with event:NSEvent){
        let resized=resizeStart != nil
        resizeStart=nil;moveStart=nil;syncGeometry()
        if resized,let window{onManualResize?(window.frame.size)}
        window?.invalidateCursorRects(for:self)
        cursorUpdate(with:event)
    }
    // Pinch resizes the actual window; the native/CPU drawable still fits
    // the entire video. Anchor the resize at the initial trackpad pointer.
    func handlePinch(_ event:NSEvent)->Bool{
        applyPinch(phase:event.phase,magnification:event.magnification,mouse:NSEvent.mouseLocation)
    }
    func applyPinch(phase:NSEvent.Phase,magnification:CGFloat,mouse:NSPoint)->Bool{
        guard let window,resizeStart==nil,moveStart==nil else{return false}
        swipeActive=false;swipeAxis=0;swipeDelta = .zero
        let ended=phase.contains(.ended) || phase.contains(.cancelled)
        if ended{
            guard pinchAnchor != nil else{return false}
            pinchAnchor=nil;syncGeometry();onManualResize?(window.frame.size)
            return true
        }
        let old=window.frame
        if phase.contains(.began){pinchAnchor=nil}
        if pinchAnchor==nil{
            guard old.contains(mouse),old.width>0,old.height>0 else{return false}
            pinchAnchor=CGPoint(x:(mouse.x-old.minX)/old.width,y:(mouse.y-old.minY)/old.height)
        }
        guard let anchor=pinchAnchor,let screen=window.screen ?? NSScreen.main else{pinchAnchor=nil;return false}
        let scale=1+magnification
        if scale.isFinite,scale>0,scale != 1{
            let target=OMPPiPGeometry.zoomFrame(old,scale:scale,aspect:resizeAspect,anchor:anchor,screen:screen.visibleFrame)
            if target != old{window.setFrame(target,display:true);syncGeometry()}
        }
        // Some discrete gesture events have no phase.
        if phase.isEmpty{pinchAnchor=nil;onManualResize?(window.frame.size)}
        return true
    }
    override func magnify(with event:NSEvent){
        if !handlePinch(event){super.magnify(with:event)}
    }
    func swipeRegion(_ point:NSPoint)->Bool{
        let edge=edges(point)
        guard bounds.contains(point),edge.0==0,edge.1==0 else{return false}
        if let controls,!controls.isHidden,controls.frame.contains(point){return false}
        return true
    }
    func handleVerticalScroll(_ event:NSEvent)->Bool{
        guard let window else{return false}
        let sign:CGFloat=event.isDirectionInvertedFromDevice ? -1:1
        return applyVerticalScroll(phase:event.phase,momentum:event.momentumPhase,precise:event.hasPreciseScrollingDeltas,dx:event.scrollingDeltaX*sign,dy:event.scrollingDeltaY*sign,point:convert(window.convertPoint(fromScreen:NSEvent.mouseLocation),from:nil))
    }
    func applyVerticalScroll(phase:NSEvent.Phase,momentum:NSEvent.Phase,precise:Bool,dx:CGFloat,dy:CGFloat,point:NSPoint)->Bool{
        guard precise,window != nil else{return false}
        if !momentum.isEmpty{return suppressSwipeMomentum}
        if phase.contains(.mayBegin){
            swipeActive=false;swipeAxis=0;swipeDelta = .zero;suppressSwipeMomentum=false
            return false
        }
        if phase.contains(.began){
            swipeActive=false;swipeAxis=0;swipeDelta = .zero;suppressSwipeMomentum=false
            guard resizeStart==nil,moveStart==nil,pinchAnchor==nil,swipeRegion(point) else{return false}
            swipeActive=true
        }
        guard swipeActive else{return false}
        if phase.contains(.ended) || phase.contains(.cancelled){
            let consumed=swipeAxis==1
            swipeActive=false;suppressSwipeMomentum=consumed
            if consumed,!phase.contains(.cancelled),
               let up=OMPDirectFullscreenSwipe.direction(dx:swipeDelta.x,dy:swipeDelta.y){
                onVerticalSwipe?(up)
            }
            swipeAxis=0;swipeDelta = .zero
            return consumed
        }
        guard phase.contains(.began) || phase.contains(.changed),swipeAxis != -1 else{return false}
        swipeDelta.x+=dx;swipeDelta.y+=dy
        if swipeAxis==0{
            if abs(swipeDelta.y)>=12,abs(swipeDelta.y)>abs(swipeDelta.x)*1.5{swipeAxis=1}
            else if abs(swipeDelta.x)>=12,abs(swipeDelta.x)>=abs(swipeDelta.y){swipeAxis = -1}
        }
        return swipeAxis==1
    }
}
struct OMPPiPControls:View{
    @ObservedObject var state:PlayerState
    let dismiss:()->Void
    let restore:()->Void
    private func control(_ symbol:String,width:CGFloat,action:@escaping()->Void)->some View{
        Button(action:action){
            Image(systemName:symbol)
                .frame(width:width,height:30)
                .contentShape(Rectangle())
        }
    }
    var body:some View{
        GeometryReader{geometry in
            let width=geometry.size.width
            let spacing:CGFloat=width<164 ? 2:4
            let padding:CGFloat=width<164 ? 3:4
            // Five transport buttons are mandatory, even at minimum width.
            // Give seek a usable track or hide it entirely; volume is last.
            let buttonWidth=min(width<116 ? 20:26,max(0,(width-2*padding-4*spacing)/5))
            let showSeek=state.canSeek && width>=224
            let showVolume=width>=278
            HStack(spacing:spacing){
                control("xmark",width:buttonWidth,action:dismiss)
                    .help(I18n.text("Close")).accessibilityLabel(I18n.text("Close"))
                control("backward.end.fill",width:buttonWidth,action:{state.previous()})
                control(state.playing ? "pause.fill":"play.fill",width:buttonWidth,action:{state.toggle()})
                control("forward.end.fill",width:buttonWidth,action:{state.next()})
                if showSeek{
                    Slider(value:Binding(get:{min(state.elapsed,max(1,state.duration))},set:{state.seek($0)}),in:0...max(1,state.duration))
                        .controlSize(width<224 ? .mini:.small)
                        .frame(minWidth:0,maxWidth:.infinity)
                        .layoutPriority(1)
                }else if width>=164{Spacer(minLength:0)}
                if showVolume{
                    OMPVolumeReader(model:state.volumeState,setVolume:{state.volume=$0}){value,_ in
                        control(value==0 ? "speaker.slash":"speaker.wave.2",width:buttonWidth,action:{state.toggleMute()})
                    }
                }
                control("pip.exit",width:buttonWidth,action:restore)
                    .help(I18n.text("Return to player")).accessibilityLabel(I18n.text("Return to player"))
            }
            .buttonStyle(.borderless)
            .font(.system(size:min(width<224 ? 13:16,max(1,buttonWidth*0.7)),weight:.medium))
            .foregroundStyle(.white)
            .padding(.horizontal,padding)
            .frame(width:width,height:geometry.size.height)
        }
        .background(Color.black.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius:7))
    }
}
final class OMPPiPController:NSObject,NSWindowDelegate{
    private var panel:NSPanel?
    private weak var parent:NSView?
    private weak var host:OMPVideoHost?
    private weak var state:PlayerState?
    private weak var mainWindow:NSWindow?
    private var closing=false
    private var onClose:(()->Void)?
    private var hoverTimer:Timer?
    private var gestureMonitor:Any?
    private var aspectTimer:Timer?
    private var returnObserver:NSObjectProtocol?
    private weak var controls:NSView?
    private var aspect:CGFloat=16.0/9.0
    // Keep the user's intended size across interrupted or screen-clamped transitions.
    private var preferredLongEdge:CGFloat=0
    private var lastAspectSample:TimeInterval=0
    private var previousSizing="fit"
    private let sizeKey="media.pipPreferredLongEdge"
    private var metadataTask:Task<Void,Never>?
    private var neighborTask:Task<Void,Never>?
    private var neighborMediaID:String?
    private var ratioCache:[String:CGFloat]=[:]
    private var ratioOrder:[String]=[]
    private var geometryMediaID:String?
    private var metadataAspect:CGFloat?
    private var localMetadataPending=false
    private var fallbackAspectSample:CGFloat?
    private var geometryGeneration=UUID()
    private var applyingAspect=false
    var active:Bool{panel != nil}
    // Benchmark-only fixed numeric phase durations; no media identity or paths.
    private(set) var benchmarkClosePhasesMs:[String:Double]=[:]
    var benchmarkTrackTransitions=false
    private(set) var benchmarkResizeCount=0
    private(set) var benchmarkAnimationMode=""
    private(set) var benchmarkAnimationSamples:[[String:Double]]=[]
    func benchmarkWindowGeometry()->[String:Any]{
        guard benchmarkTrackTransitions,let panel else{return [:]}
        let f=panel.frame
        var result:[String:Any]=["width":Double(f.width),"height":Double(f.height),"aspect":Double(aspect),"animating":aspectTimer != nil,"preferred_long_edge":Double(preferredLongEdge),"metadata_pending":localMetadataPending,"display_aspect_verified":metadataAspect != nil,"resize_count":benchmarkResizeCount]
        if let screen=panel.screen ?? NSScreen.main{
            let bounds=screen.visibleFrame
            result["screen_min_x"]=Double(bounds.minX);result["screen_min_y"]=Double(bounds.minY)
            result["screen_max_x"]=Double(bounds.maxX);result["screen_max_y"]=Double(bounds.maxY)
        }
        return result
    }
    func benchmarkResetTransition(){
        benchmarkResizeCount=0;benchmarkAnimationMode="";benchmarkAnimationSamples.removeAll(keepingCapacity:true)
    }
    func benchmarkGeometrySample(_ frame:NSRect,_ elapsed:Double){
        guard benchmarkTrackTransitions,benchmarkAnimationSamples.count<120 else{return}
        benchmarkAnimationSamples.append(["t_ms":elapsed*1000,"width":Double(frame.width),"height":Double(frame.height),"x":Double(frame.origin.x),"y":Double(frame.origin.y)])
    }
    private static func readDisplayAspect(_ url:URL) async -> CGFloat?{
        let asset=AVURLAsset(url:url)
        guard let tracks=try? await asset.loadTracks(withMediaType:.video),
              let track=tracks.first,
              let size=try? await track.load(.naturalSize),
              let transform=try? await track.load(.preferredTransform),
              !Task.isCancelled else{return nil}
        return OMPPiPGeometry.aspect(CGRect(origin:.zero,size:size).applying(transform).standardized.size)
    }
    private func cacheRatio(_ ratio:CGFloat,id:String){
        ratioOrder.removeAll{$0==id};ratioOrder.append(id);ratioCache[id]=ratio
        while ratioOrder.count>16{ratioCache.removeValue(forKey:ratioOrder.removeFirst())}
    }
    private func warmNeighbors(_ state:PlayerState){
        guard neighborMediaID != state.current?.id else{return}
        neighborMediaID=state.current?.id
        neighborTask?.cancel()
        let candidates=state.pipGeometryCandidates().filter{ratioCache[$0.id]==nil}
        // One metadata reader at a time; no extra playback session, decoding
        // or network access. Canceled work cannot publish into a closed PiP.
        neighborTask=Task{ @MainActor [weak self] in
            for item in candidates{
                guard !Task.isCancelled,let self,self.panel != nil else{return}
                if self.ratioCache[item.id] != nil{continue}
                if let ratio=await Self.readDisplayAspect(item.url),!Task.isCancelled,self.panel != nil{
                    self.cacheRatio(ratio,id:item.id)
                    if self.geometryMediaID==item.id,self.state?.current?.id==item.id{
                        self.metadataAspect=ratio;self.localMetadataPending=false;self.fallbackAspectSample=nil;self.lastAspectSample=0
                    }
                }
            }
        }
    }
    private func prepareIncoming(_ item:MediaEntry){
        guard !closing,panel != nil else{return}
        aspectTimer?.invalidate();aspectTimer=nil
        metadataTask?.cancel();metadataTask=nil
        geometryGeneration=UUID()
        geometryMediaID=nil;metadataAspect=nil;lastAspectSample=0;fallbackAspectSample=nil
        localMetadataPending=item.kind == .video && item.url.isFileURL
        if benchmarkTrackTransitions{benchmarkResetTransition()}
        guard localMetadataPending,let ratio=ratioCache[item.id] else{return}
        geometryMediaID=item.id;metadataAspect=ratio;localMetadataPending=false
        // Queue the prepared geometry for the next main-run-loop turn.
        // The synchronous load must first replace the old playback engine.
        // Never resize/reconfigure the outgoing video's native drawable.
        let generation=geometryGeneration
        DispatchQueue.main.async{[weak self] in
            guard let self,self.geometryGeneration==generation,self.panel != nil,
                  self.state?.current?.id==item.id else{return}
            self.refreshAspect(preparedRatio:ratio)
        }
        state?.debugEvent("PiP geometry prewarm hit")
    }
    private func updateMediaGeometry(_ state:PlayerState){
        let item=state.current
        guard item?.id != geometryMediaID else{return}
        geometryMediaID=item?.id;metadataAspect=nil;localMetadataPending=false;fallbackAspectSample=nil
        metadataTask?.cancel();metadataTask=nil
        geometryGeneration=UUID()
        guard let item,item.kind == .video,item.url.isFileURL else{return}
        if let ratio=ratioCache[item.id]{metadataAspect=ratio;lastAspectSample=0;return}
        localMetadataPending=true
        let generation=geometryGeneration,url=item.url
        // Local video rotation and pixel/display dimensions can differ from
        // libVLC's coded width/height. Resolve asynchronously once per source.
        metadataTask=Task{ @MainActor [weak self] in
            let ratio=await Self.readDisplayAspect(url)
            guard !Task.isCancelled,let self,self.geometryGeneration==generation,self.panel != nil,
                  self.state?.current?.id==item.id else{return}
            // Keep the old panel frame until display metadata resolves.
            // A failed AVFoundation read allows a measured decoder fallback;
            // do not overwrite a successful neighbor prewarm with nil.
            self.localMetadataPending=false;self.fallbackAspectSample=nil
            if let ratio{self.cacheRatio(ratio,id:item.id);self.metadataAspect=ratio}
            self.lastAspectSample=0
        }
    }
    private func activeAspect(_ state:PlayerState,_ host:OMPVideoHost)->CGFloat?{
        // Display-oriented track metadata belongs to the selected source and
        // accounts for rotation. Do not let coded CPU raster dimensions
        // reverse a prepared portrait/landscape transition.
        if let metadataAspect{return metadataAspect}
        // Coded raster dimensions can be landscape for a rotated portrait.
        // Never resize on this provisional geometry during a local switch.
        if localMetadataPending{return nil}
        if host.sizingPlayer === state.player,state.useFrameOutput,state.frameOutput.frameCount>0,
           let frame=state.frameOutput.snapshotImage(),let ratio=OMPPiPGeometry.aspect(frame.size){return ratio}
        guard host.sizingPlayer === state.player else{return nil}
        return OMPPiPGeometry.aspect(host.currentGestureVideoSize()) ?? OMPPiPGeometry.aspect(state.player.videoSize)
    }
    private func configureLimits(_ window:NSPanel,screen:NSRect){
        let limits=OMPPiPGeometry.widthLimits(aspect,screen:screen)
        // Custom hit regions own resize; do not ask AppKit's resizable
        // window chrome to impose its horizontal minimum width on portrait media.
        window.contentMinSize=NSSize(width:1,height:1)
        window.contentMaxSize=NSSize(width:max(screen.width,limits.max),height:max(screen.height,limits.max/aspect))
        (window.contentView as? OMPPiPRoot)?.resizeAspect=aspect
    }
    private func refreshAspect(preparedRatio:CGFloat?=nil){
        guard Thread.isMainThread else{
            DispatchQueue.main.async{[weak self] in self?.refreshAspect(preparedRatio:preparedRatio)}
            return
        }
        guard !closing,!applyingAspect,aspectTimer==nil,let panel,panel.isVisible,let state,let root=panel.contentView as? OMPPiPRoot,
              !root.isResizingVideo,!panel.inLiveResize,
              let screen=panel.screen ?? NSScreen.main else{return}
        if preparedRatio==nil{updateMediaGeometry(state);warmNeighbors(state)}
        let now=ProcessInfo.processInfo.systemUptime
        guard preparedRatio != nil || now-lastAspectSample>=0.15 else{return};lastAspectSample=now
        guard let host,preparedRatio != nil || metadataAspect != nil ||
              (host.sizingPlayer === state.player && (state.player.hasVideoOut || (state.useFrameOutput && state.frameOutput.frameCount>0))),
              let next=preparedRatio ?? activeAspect(state,host) else{return}
        // Unsupported local formats: require two agreeing ready-output samples.
        if preparedRatio==nil,metadataAspect==nil,state.current?.kind == .video,state.current?.url.isFileURL == true{
            let previous=fallbackAspectSample;fallbackAspectSample=next
            guard let previous,abs(next-previous)<=max(0.001,previous*0.002) else{return}
        }
        let old=panel.frame,available=screen.visibleFrame
        let aspectChanged=abs(next-aspect)>max(0.001,aspect*0.002)
        // Ignore pixel rounding but reconcile interrupted real animations.
        let mismatch=abs(old.width-old.height*next)>max(1,next)
        guard aspectChanged || mismatch else{return}
        applyingAspect=true
        defer{applyingAspect=false}
        aspect=next
        configureLimits(panel,screen:available)
        let limits=OMPPiPGeometry.widthLimits(aspect,screen:available)
        let longEdge=preferredLongEdge>0 ? preferredLongEdge:max(old.width,old.height)
        let width=min(limits.max,max(limits.min,longEdge*min(1,aspect)))
        let target=OMPPiPGeometry.frame(width:width,aspect:aspect,
            origin:NSPoint(x:old.maxX-width,y:old.minY),screen:available)
        // The stored aspect is the previous target, not necessarily the current
        // frame after a rapid switch interrupted its animation. A real mismatch
        // must animate from the current frame even when the target ratio repeats.
        let reduceMotion=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if benchmarkTrackTransitions{
            benchmarkResizeCount+=1;benchmarkAnimationSamples.removeAll(keepingCapacity:true)
            benchmarkAnimationMode=reduceMotion ? "immediate":"animated"
            benchmarkGeometrySample(old,0)
        }
        if reduceMotion{
            let measureStart=ProcessInfo.processInfo.systemUptime
            panel.setFrame(target,display:true);root.syncGeometry()
            benchmarkGeometrySample(panel.frame,ProcessInfo.processInfo.systemUptime-measureStart)
        }else{
            // Animate the panel only, preserving the original video aspect.
            // Do not change decoder crop/aspect to fill intermediate geometry.
            // A brief fit margin is preferable to a stretched or cropped frame.
            let start=ProcessInfo.processInfo.systemUptime
            let generation=geometryGeneration
            let timer=Timer(timeInterval:1.0/60.0,repeats:true){[weak self,weak panel,weak root,weak host] timer in
                guard let self,let panel,let root,host != nil,self.panel === panel,!self.closing,
                      self.geometryGeneration==generation,!root.isResizingVideo,!panel.inLiveResize else{
                    timer.invalidate();self?.aspectTimer=nil;return
                }
                let t=CGFloat(min(1,(ProcessInfo.processInfo.systemUptime-start)/0.20))
                let eased=t*t*(3-2*t)
                let frame=NSRect(x:old.minX+(target.minX-old.minX)*eased,
                                 y:old.minY+(target.minY-old.minY)*eased,
                                 width:old.width+(target.width-old.width)*eased,
                                 height:old.height+(target.height-old.height)*eased)
                panel.setFrame(t>=1 ? target:frame,display:true)
                root.syncGeometry()
                self.benchmarkGeometrySample(panel.frame,ProcessInfo.processInfo.systemUptime-start)
                if t>=1{timer.invalidate();self.aspectTimer=nil}
            }
            aspectTimer=timer;RunLoop.main.add(timer,forMode:.common)
        }
        state.debugEvent("PiP geometry aspect="+String(Double(aspect))+" target="+NSStringFromRect(target))
    }
    func windowDidResize(_ notification:Notification){
        guard let window=notification.object as? NSPanel,window === panel else{return}
        (window.contentView as? OMPPiPRoot)?.syncGeometry()
    }
    // Benchmark normalized gesture input through the same production handlers.
    // No system input injection and no claims of physical trackpad coverage.
    func benchmarkPinchCycle()->[String:Any]{
        guard OMPBenchmark.active,let panel,let root=panel.contentView as? OMPPiPRoot,
              let host,let screen=panel.screen ?? NSScreen.main,aspectTimer==nil,!root.isResizingVideo else{return ["ready":false]}
        let initial=panel.frame,limits=OMPPiPGeometry.widthLimits(aspect,screen:screen.visibleFrame)
        guard abs(initial.width/initial.height-aspect)<0.015 else{return ["ready":false]}
        let saved=UserDefaults.standard.object(forKey:sizeKey),savedLongEdge=preferredLongEdge
        defer{
            preferredLongEdge=savedLongEdge
            if let saved{UserDefaults.standard.set(saved,forKey:sizeKey)}else{UserDefaults.standard.removeObject(forKey:sizeKey)}
        }
        let shrinkFirst=initial.width*0.8>=limits.min || initial.width>=limits.max*0.95
        let firstScale:CGFloat=shrinkFirst ? 0.8:1.25
        func gesture(_ scale:CGFloat)->Bool{
            let frame=panel.frame,point=NSPoint(x:frame.midX,y:frame.midY)
            let began=root.applyPinch(phase:.began,magnification:0,mouse:point)
            let changed=root.applyPinch(phase:.changed,magnification:scale-1,mouse:point)
            let ended=root.applyPinch(phase:.ended,magnification:0,mouse:point)
            root.layoutSubtreeIfNeeded();root.syncGeometry()
            return began && changed && ended && abs(panel.frame.width/panel.frame.height-aspect)<0.015 &&
                abs(panel.frame.width/min(limits.max,max(limits.min,frame.width*scale))-1)<0.02 &&
                host.frame==root.bounds && host.native.frame==host.bounds && host.frames.frame==host.bounds
        }
        let start=ProcessInfo.processInfo.systemUptime
        let firstOK=gesture(firstScale),middle=panel.frame.width
        let secondOK=gesture(initial.width/max(1,middle)),final=panel.frame.width
        let inOK=shrinkFirst ? secondOK && final>middle+1:firstOK && middle>initial.width+1
        let outOK=shrinkFirst ? firstOK && middle<initial.width-1:secondOK && final<middle-1
        let restored=abs(final-initial.width)<=2
        let drift=max(abs(panel.frame.minX-initial.minX),abs(panel.frame.minY-initial.minY))
        return ["ready":true,"expand":inOK,"contract":outOK,"restored":restored,"origin_drift_pt":Double(drift),
                "initial_width":Double(initial.width),"middle_width":Double(middle),"final_width":Double(final),
                "duration_ms":(ProcessInfo.processInfo.systemUptime-start)*1000]
    }
    func benchmarkVerticalSwipe(up:Bool)->Bool{
        guard OMPBenchmark.active,let panel,let root=panel.contentView as? OMPPiPRoot,!root.isResizingVideo else{return false}
        let b=root.bounds
        let points=[NSPoint(x:b.midX,y:b.midY),NSPoint(x:b.midX,y:b.minY+b.height*0.75),NSPoint(x:b.midX,y:b.minY+b.height*0.25)]
        guard let point=points.first(where:{root.swipeRegion($0)}) else{return false}
        _=root.applyVerticalScroll(phase:.began,momentum:[],precise:true,dx:0,dy:0,point:point)
        let changed=root.applyVerticalScroll(phase:.changed,momentum:[],precise:true,dx:0,dy:up ? 96:-96,point:point)
        let ended=root.applyVerticalScroll(phase:.ended,momentum:[],precise:true,dx:0,dy:0,point:point)
        return changed && ended
    }
    // Exercise real panel and drawable bounds in the existing surface smoke
    // test; this is not a simulated rendered-FPS or physical drag test.
    func smokeResizeGeometry()->Bool{
        guard let panel,let root=panel.contentView as? OMPPiPRoot,let host,
              let screen=panel.screen ?? NSScreen.main else{return false}
        let initial=panel.frame
        var ok=root.resizeZonesSmoke()
        // Validate portrait, landscape, square and rotated coded dimensions.
        let rotated=CGRect(x:0,y:0,width:1920,height:1080).applying(CGAffineTransform(rotationAngle:.pi/2)).standardized.size
        for size in [CGSize(width:1080,height:1920),CGSize(width:1920,height:1080),CGSize(width:1080,height:1080),rotated]{
            guard let ratio=OMPPiPGeometry.aspect(size) else{return false}
            let test=OMPPiPGeometry.frame(width:280,aspect:ratio,origin:initial.origin,screen:screen.visibleFrame)
            ok = ok && abs(test.width/test.height-ratio)<0.001
        }
        for factor:CGFloat in [0.8,1.2,1]{
            let frame=OMPPiPGeometry.zoomFrame(initial,scale:factor,aspect:aspect,anchor:CGPoint(x:0.5,y:0.5),screen:screen.visibleFrame)
            panel.setFrame(frame,display:true);root.layoutSubtreeIfNeeded();root.syncGeometry()
            ok = ok && abs(panel.frame.width/panel.frame.height-aspect)<0.015 &&
                host.frame==root.bounds && host.native.frame==host.bounds && host.frames.frame==host.bounds
            if let controls=root.controls{
                let bar=controls.frame
                ok = ok && root.bounds.contains(bar) && bar.minX>=root.bounds.minX &&
                    bar.maxX<=root.bounds.maxX && bar.width>0 && bar.height>0
            }else{ok=false}
        }
        return ok
    }
    func open(state:PlayerState,window:NSWindow?,onSwipe:@escaping(Bool)->Void,onClose:@escaping()->Void)->Bool{
        guard panel==nil,!closing,!state.videoHostAway,let host=state.videoHost,let parent=host.superview,
              let main=host.window,!(main is NSPanel),window==nil || window === main,
              let screen=main.screen ?? NSScreen.main else{return false}
        self.parent=parent;self.host=host;self.onClose=onClose
        self.state=state;self.mainWindow=main;closing=false
        state.debugEvent("PiP open")
        state.finishPendingPiPTransfer()
        state.videoHostInPiP=true
        previousSizing=host.sizingMode;host.sizingMode="fit"
        host.setViewportTransform(OMPViewportTransform())
        aspect=activeAspect(state,host) ?? 16.0/9.0
        lastAspectSample=0
        let available=screen.visibleFrame
        let limits=OMPPiPGeometry.widthLimits(aspect,screen:available)
        let preferred=CGFloat(UserDefaults.standard.double(forKey:sizeKey))
        let defaultWidth=min(420,available.width*0.42,available.height*0.55*aspect)
        let requested=preferred.isFinite && preferred>0 ? preferred*min(1,aspect):defaultWidth
        let width=min(limits.max,max(limits.min,requested))
        preferredLongEdge=preferred.isFinite && preferred>0 ? preferred:width/min(1,aspect)
        let frame=OMPPiPGeometry.frame(width:width,aspect:aspect,
            origin:OMPPopupWindowPosition.restored("pip",size:NSSize(width:width,height:width/aspect),fallback:NSPoint(x:available.maxX-width-20,y:available.minY+20),screen:screen),screen:available)
        let floating=OMPBorderlessPiPPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false,screen:screen)
        floating.title=I18n.text("Picture in picture")
        floating.isOpaque=false;floating.hasShadow=true;floating.isMovableByWindowBackground=false
        configureLimits(floating,screen:available)
        floating.isReleasedWhenClosed=false;floating.hidesOnDeactivate=false;floating.isFloatingPanel=true
        floating.isExcludedFromWindowsMenu=true;floating.becomesKeyOnlyIfNeeded=true
        floating.level = .floating;floating.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        floating.backgroundColor = .clear
        floating.delegate=self
        let root=OMPPiPRoot(frame:NSRect(origin:.zero,size:frame.size))
        root.wantsLayer=true;root.layer?.backgroundColor=NSColor.black.cgColor
        root.layer?.cornerRadius=12;root.layer?.masksToBounds=true
        root.onManualResize={[weak self] size in
            guard let self else{return}
            self.preferredLongEdge=max(size.width,size.height)
            UserDefaults.standard.set(Double(self.preferredLongEdge),forKey:self.sizeKey)
        }
        floating.acceptsMouseMovedEvents=true
        floating.contentView=root
        root.resizeAspect=aspect
        root.onVerticalSwipe={[weak self,weak floating] up in
            DispatchQueue.main.async{[weak self,weak floating] in
                guard let self,let floating,self.panel === floating,!self.closing else{return}
                onSwipe(up)
            }
        }
        host.removeFromSuperview();host.translatesAutoresizingMaskIntoConstraints=true
        host.frame=root.bounds;host.autoresizingMask=[.width,.height]
        root.addSubview(host);root.video=host
        let controls=NSHostingView(rootView:OMPPiPControls(state:state,dismiss:{[weak self] in self?.close(returnToMain:false)},restore:{[weak self] in self?.close(returnToMain:true)}))
        if #available(macOS 13.0,*){controls.sizingOptions=[]}
        controls.translatesAutoresizingMaskIntoConstraints=true
        // The root computes the exact safe bar frame after insertion.
        controls.frame = .zero
        controls.autoresizingMask=[.width,.maxYMargin];root.addSubview(controls)
        root.controls=controls;self.controls=controls;controls.isHidden=true
        root.syncGeometry()
        panel=floating
        state.pipPrepareIncoming={[weak self] item in self?.prepareIncoming(item)}
        warmNeighbors(state)
        // Route trackpad magnification even when the nonactivating PiP panel
        // is not key. Do not consume gestures targeting another window.
        gestureMonitor=NSEvent.addLocalMonitorForEvents(matching:[.magnify,.scrollWheel]){[weak root,weak floating] event in
            guard let root,let floating,floating.isVisible,NSApp.modalWindow==nil,
                  event.window === floating || (event.window==nil && floating.frame.contains(NSEvent.mouseLocation)) else{return event}
            if event.type == .magnify{return root.handlePinch(event) ? nil:event}
            return root.handleVerticalScroll(event) ? nil:event
        }
        updateMediaGeometry(state)
        returnObserver=NotificationCenter.default.addObserver(forName:Notification.Name("OMPReturnFromPiP"),object:floating,queue:.main){[weak self] _ in self?.close(returnToMain:true)}
        let hover=Timer(timeInterval:0.15,repeats:true){[weak self] _ in
            guard let self,let panel=self.panel,let controls=self.controls else{return}
            let inside=panel.frame.contains(NSEvent.mouseLocation)
            if controls.isHidden==inside{controls.isHidden = !inside}
            self.refreshAspect()
        }
        hoverTimer=hover;RunLoop.main.add(hover,forMode:.common)
        // Resolve the new panel's actual bounds before handing the drawable
        // to VLC. The old host frame can otherwise survive the first move.
        root.layoutSubtreeIfNeeded()
        floating.orderFrontRegardless()
        host.needsLayout=true
        state.reconnectVideoSurface(host,afterWindowMove:true)
        DispatchQueue.main.async{[weak self,weak host,weak floating,weak state] in
            guard let self,let host,let floating,let state,self.panel === floating,
                  host.window === floating else{return}
            if state.needsVideoSurfaceReconnect(host){state.reconnectVideoSurface(host)}
        }
        return true
    }
    func close(returnToMain:Bool=false){
        if OMPBenchmark.active{benchmarkClosePhasesMs.removeAll(keepingCapacity:true)}
        guard let panel,!closing else{return}
        finishClose(panel,returnToMain:returnToMain,alreadyClosing:false)
    }
    func windowWillClose(_ notification:Notification){
        guard let window=notification.object as? NSPanel,window === panel else{return}
        finishClose(window,returnToMain:false,alreadyClosing:true)
    }
    private func finishClose(_ window:NSPanel,returnToMain:Bool,alreadyClosing:Bool){
        guard !closing,window === panel else{return}
        OMPPopupWindowPosition.save(window,id:"pip")
        closing=true
        let measure=OMPBenchmark.active
        var phase=ProcessInfo.processInfo.systemUptime
        func mark(_ key:String){
            guard measure else{return}
            let now=ProcessInfo.processInfo.systemUptime
            benchmarkClosePhasesMs[key]=(now-phase)*1000;phase=now
        }
        hoverTimer?.invalidate();hoverTimer=nil
        if let gestureMonitor{NSEvent.removeMonitor(gestureMonitor);self.gestureMonitor=nil}
        aspectTimer?.invalidate();aspectTimer=nil
        neighborTask?.cancel();neighborTask=nil;neighborMediaID=nil
        state?.pipPrepareIncoming=nil
        ratioCache.removeAll();ratioOrder.removeAll()
        metadataTask?.cancel();metadataTask=nil;metadataAspect=nil;geometryMediaID=nil;geometryGeneration=UUID()
        localMetadataPending=false;fallbackAspectSample=nil
        if let observer=returnObserver{NotificationCenter.default.removeObserver(observer);returnObserver=nil}
        mark("cancel_tasks")
        let owner=state,video=host
        let originalMain=mainWindow
        let originalParent=parent
        let callback=onClose
        // Clear ownership before any focus/window notification can re-enter.
        window.delegate=nil;panel=nil;controls=nil;host=nil;parent=nil;state=nil;mainWindow=nil;onClose=nil
        owner?.debugEvent("PiP close returnToMain="+String(returnToMain))
        mark("clear_ownership")
        owner?.beginPiPReturn()
        mark("begin_return")
        owner?.videoHostInPiP=false
        if let video{
            video.sizingMode=UserDefaults.standard.string(forKey:"media.videoSizing") ?? previousSizing
            video.invalidateSizing()
        }
        mark("restore_sizing")
        callback?()
        mark("close_callback")
        if let video,owner?.videoHostOnTV != true{
            if let container=owner?.mainVideoContainer{container.restoreHost()}
            else if let originalParent{
                video.removeFromSuperview();video.translatesAutoresizingMaskIntoConstraints=true
                video.frame=originalParent.bounds;video.autoresizingMask=[.width,.height];originalParent.addSubview(video)
            }
        }
        // Hide first and release the floating hosting view. Never activate the
        // application with an orphaned PiP panel still acting as its key window.
        mark("restore_host")
        window.orderOut(nil)
        mark("order_out")
        window.contentView=nil
        mark("release_content")
        if !alreadyClosing{window.close()}
        mark("close_window")
        DispatchQueue.main.async{[weak self,weak owner,weak video,weak originalMain] in
            guard let self else{return}
            defer{self.closing=false}
            guard let owner,!owner.videoHostAway else{return}
            if returnToMain,let main=originalMain,NSApp.windows.contains(where:{$0 === main}),!(main is NSPanel){
                if main.isMiniaturized{main.deminiaturize(nil)}
                main.makeKeyAndOrderFront(nil)
                if !NSApp.isActive{NSApp.activate(ignoringOtherApps:true)}
                main.contentView?.layoutSubtreeIfNeeded()
            }
            // Only now permit a native reconnect. SwiftUI callbacks before
            // this point must not schedule a competing track reset.
            owner.completePiPReturn()
            // Make the destination visible and resolve its final geometry
            // before reattaching VLC's native drawable.
            if let video,owner.videoHost === video{
                owner.mainVideoContainer?.restoreHost()
                owner.mainVideoContainer?.layoutSubtreeIfNeeded()
                owner.reconnectVideoSurface(video,afterWindowMove:true,returningFromPiP:true)
            }
        }
    }
}

// The library search field must never acquire focus through initial window focus,
// Tab traversal, or navigation shortcuts. A deliberate mouse click unlocks editing.
