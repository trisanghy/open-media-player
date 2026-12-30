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

func nativeFitSizingGeometry(mode:String,native:Bool,pip:Bool,legacy:Bool,width:Int,height:Int)->(Int,Int){
    let stableFit=native && mode=="fit" && (pip || !legacy)
    return stableFit ? (0,0):(width,height)
}
final class OMPVideoHost: NSView {
    private static let legacyNativeFitGeometry=UserDefaults.standard.bool(forKey:"media.video.legacyNativeFitGeometry")
    var native = VLCVideoView(frame:.zero)
    private var outgoingNative: VLCVideoView?
    private(set) var outgoingNativeReadyTicks: Int = 0
    func beginStreamHandoff() -> VLCVideoView {
        clearOutgoingStreamView()
        let old = native
        outgoingNative = old
        outgoingNativeReadyTicks = 0
        let next = VLCVideoView(frame: bounds)
        next.autoresizingMask = [.width, .height]
        next.isHidden = !nativeOutput
        native = next
        addSubview(next, positioned: .below, relativeTo: old)
        return old
    }
    func bumpOutgoingStreamReadyTicks() -> Int {
        outgoingNativeReadyTicks += 1
        return outgoingNativeReadyTicks
    }
    func clearOutgoingStreamView() {
        outgoingNativeReadyTicks = 0
        if let old = outgoingNative {
            outgoingNative = nil
            old.removeFromSuperview()
        }
    }
    var sizingMode="fit"
    var nativeOutput=true
    weak var sizingPlayer:VLCMediaPlayer?{
        didSet{if oldValue !== sizingPlayer{resetViewportGeometry();lastSizing=nil;viewportKey=nil}}
    }
    private var sampledMedia:ObjectIdentifier?
    private var sampledVout:Bool?
    private var geometrySampleTime:TimeInterval=0
    private(set) var gestureVideoSize:CGSize?
    private func resetViewportGeometry(){
        gestureVideoSize=nil;sampledMedia=nil;sampledVout=nil;geometrySampleTime=0
    }
    // Multiple representable updates and native layout passes can occur in
    // one gesture frame. Avoid repeated synchronous libVLC geometry queries.
    // Never reuse dimensions across a different media, player or vout state.
    // Refresh adaptive video dimensions during existing updates, not via a timer.
    func currentGestureVideoSize()->CGSize{viewportVideoSize()}
    private func viewportVideoSize()->CGSize{
        guard let player=sizingPlayer else{resetViewportGeometry();return .zero}
        let media=player.media.map{ObjectIdentifier($0)}
        let vout=player.hasVideoOut
        let now=ProcessInfo.processInfo.systemUptime
        if media==sampledMedia,vout==sampledVout,let size=gestureVideoSize,
           now-geometrySampleTime<0.10{return size}
        let size=player.videoSize
        sampledMedia=media;sampledVout=vout;geometrySampleTime=now
        gestureVideoSize=size.width>0 && size.height>0 ? size:nil
        return size
    }
    private struct SizingKey:Equatable{
        let mode:String
        let width:Int
        let height:Int
        let native:Bool
        let hasVideoOut:Bool
        let media:ObjectIdentifier?
    }
    private var lastSizing:SizingKey?
    private var viewportTransform=OMPViewportTransform()
    private var sharedViewport:OMPSharedMediaViewport?
    private struct ViewportKey:Equatable{
        let transform:OMPViewportTransform
        let shared:OMPSharedMediaViewport?
        let bounds:CGSize
        let video:CGSize
        let mode:String
        let layerBounds:CGRect
        let anchor:CGPoint
        let flipped:Bool
    }
    private var viewportKey:ViewportKey?
    func setViewportTransform(_ value:OMPViewportTransform){
        if viewportTransform != value || sharedViewport != nil{viewportTransform=value;sharedViewport=nil;viewportKey=nil}
        applyViewportTransform()
    }
    func setSharedViewport(_ value:OMPSharedMediaViewport){
        if sharedViewport != value{sharedViewport=value;viewportKey=nil}
        applyViewportTransform()
    }
    private func applyViewportTransform(){
        guard let layer,bounds.width>0,bounds.height>0 else{return}
        // The default transform is independent of decoded video dimensions.
        // Avoid synchronous VLC media/vout/size queries on ordinary layout,
        // including library navigation and sheet presentation over video.
        // Keep the key invalid so the first nonidentity update samples geometry.
        if (sharedViewport?.transform ?? viewportTransform).isDefault{
            viewportKey=nil
            if !CATransform3DIsIdentity(layer.sublayerTransform){
                CATransaction.begin();CATransaction.setDisableActions(true)
                layer.sublayerTransform=CATransform3DIdentity
                CATransaction.commit()
            }
            return
        }
        let size=viewportVideoSize()
        let key=ViewportKey(transform:viewportTransform,shared:sharedViewport,bounds:bounds.size,video:size,mode:sizingMode,layerBounds:layer.bounds,anchor:layer.anchorPoint,flipped:isFlipped)
        guard key != viewportKey else{return};viewportKey=key
        var value=sharedViewport?.mapped(to:bounds.size,mediaSize:size,mode:sizingMode) ?? viewportTransform
        let w=Double(bounds.width),h=Double(bounds.height)
        let fitted=OMPViewportTransform.fittedSize(width:Double(size.width),height:Double(size.height),viewportWidth:w,viewportHeight:h,mode:sizingMode)
        value.constrain(width:fitted.0,height:fitted.1,viewportWidth:w,viewportHeight:h)
        let fit=value.degrees==0 ? 1:value.rotationFit(width:fitted.0,height:fitted.1,viewportWidth:w,viewportHeight:h)
        let scale=CGFloat(value.zoom*fit)
        let angle=CGFloat(value.radians)*(isFlipped ? 1:-1)
        // Never transform the AppKit-managed host itself: restoreHost/layout
        // continuously size its frame. Transform only the decoder's sublayers.
        // Core Animation applies sublayerTransform around the parent's anchor;
        // compensate explicitly because AppKit may use a noncentral anchor.
        let linear=CGAffineTransform(rotationAngle:angle).scaledBy(x:scale,y:scale)
        let pivot=CGPoint(x:layer.bounds.width*(0.5-layer.anchorPoint.x),y:layer.bounds.height*(0.5-layer.anchorPoint.y))
        let moved=pivot.applying(linear)
        let transform=CGAffineTransform(a:linear.a,b:linear.b,c:linear.c,d:linear.d,
            tx:CGFloat(value.x)+pivot.x-moved.x,
            ty:CGFloat(value.y)*(isFlipped ? 1:-1)+pivot.y-moved.y)
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer.sublayerTransform=CATransform3DMakeAffineTransform(transform)
        CATransaction.commit()
    }
    func invalidateSizing(preserveNativeFit:Bool=false){
        // A geometry-only fullscreen change need not resend identical native
        // fit aspect/crop/scale values to libVLC. The existing sizing key still
        // detects media, vout, mode and player changes; all other callers force.
        if !preserveNativeFit || !nativeOutput || sizingMode != "fit" || Self.legacyNativeFitGeometry || lastSizing?.hasVideoOut != true{lastSizing=nil}
        viewportKey=nil;resetViewportGeometry();needsLayout=true;applySizingIfNeeded()
    }
    func syncVideoSurface(forceRedraw:Bool=false){
        guard bounds.width>1,bounds.height>1 else{return}
        let children:[NSView]=[native,frames]
        // Playback supplies its own frames. Repeated SwiftUI/AppKit updates
        // with identical geometry should not schedule extra native draws.
        let changed=children.contains{$0.superview !== self || $0.frame != bounds}
            || native.isHidden != !nativeOutput || frames.isHidden != nativeOutput
        guard changed || forceRedraw else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        for view in children{
            let moved=view.superview !== self
            let resized=view.frame != bounds
            if moved{view.removeFromSuperview();addSubview(view)}
            if view.frame != bounds{view.frame=bounds}
            if moved || resized || forceRedraw{view.needsDisplay=true}
        }
        if let outgoing = outgoingNative {
            if outgoing.superview !== self { addSubview(outgoing, positioned: .above, relativeTo: nil) }
            if outgoing.frame != bounds { outgoing.frame = bounds }
        }
        if native.isHidden != !nativeOutput{native.isHidden = !nativeOutput;native.needsDisplay=true}
        if frames.isHidden != nativeOutput{frames.isHidden=nativeOutput;frames.needsDisplay=true}
        CATransaction.commit()
    }
    override func layout(){super.layout();syncVideoSurface();applySizingIfNeeded();applyViewportTransform()}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();lastSizing=nil;viewportKey=nil;resetViewportGeometry();needsLayout=true;syncVideoSurface(forceRedraw:true)}
    private var fieldSizingTraceCount=0
    func applySizingIfNeeded(){
        guard let player=sizingPlayer,bounds.width>0,bounds.height>0 else{return}
        // Do not invoke VLCMedia.description or allocate a formatted key
        // during repeated AppKit/SwiftUI layout. A new media/player and every
        // explicit invalidation still force sizing, as do geometry/vout changes.
        // Native fit always sends the same aspect/crop/scale values, not
        // viewport dimensions. Avoid repeating those libVLC writes as main
        // window chrome mounts/resizes, just as for PiP. Keep explicit
        // invalidations and player/media/vout/mode changes authoritative.
        // A legacy override enables controlled A/B without another build.
        let (sizingWidth,sizingHeight)=nativeFitSizingGeometry(mode:sizingMode,native:nativeOutput,
            pip:superview is OMPPiPRoot,legacy:Self.legacyNativeFitGeometry,width:Int(bounds.width),height:Int(bounds.height))
        let key=SizingKey(mode:sizingMode,width:sizingWidth,height:sizingHeight,
            native:nativeOutput,hasVideoOut:player.hasVideoOut,media:player.media.map{ObjectIdentifier($0)})
        guard key != lastSizing else{return};lastSizing=key
        if nativeOutput && player.hasVideoOut && ProcessInfo.processInfo.arguments.contains("--omp-field-trace") && fieldSizingTraceCount<40{
            fieldSizingTraceCount+=1
            NSLog("%@","OMP_FIELD_TRACE event=apply_sizing_native uptime=\(String(format:"%.3f",ProcessInfo.processInfo.systemUptime)) fit=\(sizingMode == "fit" ? 1:0) w=\(Int(bounds.width)) h=\(Int(bounds.height))")
        }
        frames.applySizing(sizingMode,player:player,width:Double(bounds.width),height:Double(bounds.height),native:nativeOutput)
    }
    let frames: OMPFrameView
    init(frames:OMPFrameView) {
        self.frames=frames
        super.init(frame:.zero)
        wantsLayer=true
        for view in [native as NSView,frames as NSView] {
            view.frame=bounds
            view.autoresizingMask=[.width,.height]
            addSubview(view)
        }
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) is not supported") }
}
final class OMPVideoContainer:NSView{
    let host:OMPVideoHost
    init(host:OMPVideoHost,attach:Bool){
        self.host=host
        super.init(frame:.zero)
        wantsLayer=true;layer?.backgroundColor=NSColor.black.cgColor;layer?.masksToBounds=true
        if attach{restoreHost()}
    }
    func restoreHost(){
        let moved=host.superview !== self
        if moved{
            host.removeFromSuperview();host.translatesAutoresizingMaskIntoConstraints=true
            host.autoresizingMask=[.width,.height];addSubview(host)
        }
        let resized=host.frame != bounds
        if resized{host.frame=bounds}
        host.syncVideoSurface(forceRedraw:moved)
        if moved || resized{needsLayout=true}
    }
    override func layout(){
        super.layout()
        if host.superview === self{
            if host.frame != bounds{host.frame=bounds}
            host.syncVideoSurface()
        }
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
}
final class OMPVideoMenuItem:NSMenuItem{
    private let invoke:()->Void
    init(_ title:String,enabled:Bool=true,invoke:@escaping()->Void){
        self.invoke=invoke
        super.init(title:title,action:nil,keyEquivalent:"")
        target=self;action=#selector(runAction);isEnabled=enabled
    }
    @objc private func runAction(){invoke()}
    required init(coder:NSCoder){fatalError("init(coder:) is not supported")}
}
// Keep the photo context menu outside the SwiftUI update graph. A menu
// instance and its submenu are retained for one complete AppKit tracking session.
struct OMPPhotoContextMenuProbe:NSViewRepresentable{
    let provider:()->NSMenu?
    final class Coordinator{
        weak var anchor:NSView?
        var provider:(()->NSMenu?)?
        var monitor:Any?
        var tracking=false
        func stop(){if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}}
        deinit{stop()}
        func handle(_ event:NSEvent)->NSEvent?{
            guard !tracking,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
                  let anchor,let window=anchor.window,event.window === window,
                  NSApp.isActive,window.ompModalChild==nil,NSApp.modalWindow==nil,
                  !anchor.isHiddenOrHasHiddenAncestor,
                  anchor.bounds.contains(anchor.convert(event.locationInWindow,from:nil)),
                  let menu=provider?() else{return event}
            tracking=true
            defer{tracking=false}
            NSMenu.popUpContextMenu(menu,with:event,for:anchor)
            return nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSView{
        let view=NSView(frame:.zero),c=context.coordinator
        c.anchor=view;c.provider=provider
        c.monitor=NSEvent.addLocalMonitorForEvents(matching:[.rightMouseDown,.leftMouseDown]){[weak c] event in
            guard let c else{return event}
            return c.handle(event)
        }
        return view
    }
    func updateNSView(_ view:NSView,context:Context){context.coordinator.provider=provider}
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator){coordinator.stop();coordinator.anchor=nil}
}
struct NativeVideo: NSViewRepresentable {
    @ObservedObject var state: PlayerState
    var sizingMode="fit"
    var viewport=OMPViewportTransform()
    var menuProvider:(()->NSMenu?)?=nil
    final class Coordinator{
        weak var container:OMPVideoContainer?
        var provider:(()->NSMenu?)?
        var reconnectQueued=false
        var monitor:Any?
        deinit{if let monitor{NSEvent.removeMonitor(monitor)}}
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPVideoContainer {
        let host=state.videoHost ?? OMPVideoHost(frames:state.frameOutput)
        state.videoHost=host
        let container=OMPVideoContainer(host:host,attach:!state.videoHostAway)
        state.mainVideoContainer=container
        state.nativeDrawable=host.native
        let coordinator=context.coordinator
        coordinator.container=container;coordinator.provider=menuProvider
        coordinator.monitor=NSEvent.addLocalMonitorForEvents(matching:[.rightMouseDown,.leftMouseDown]){[weak coordinator] event in
            guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
                  let coordinator,let container=coordinator.container,let window=container.window,
                  event.window === window,window.ompModalChild==nil,NSApp.modalWindow==nil,
                  !container.isHiddenOrHasHiddenAncestor,container.host.superview === container else{return event}
            let point=container.convert(event.locationInWindow,from:nil)
            guard container.bounds.contains(point),let menu=coordinator.provider?() else{return event}
            NSMenu.popUpContextMenu(menu,with:event,for:container)
            return nil
        }
        updateNSView(container,context:context)
        return container
    }
    func updateNSView(_ container:OMPVideoContainer,context:Context) {
        context.coordinator.provider=menuProvider
        guard state.mainVideoContainer === container,!state.videoHostOnTV else{return}
        let host=container.host
        // Set the target output before restoreHost, which already synchronizes
        // the surface. Avoid two sync passes for an attached main drawable.
        // Avoid redundant property writes and native attachment work on unrelated
        // library/settings invalidations. Keep sizing and reconnect checks below.
        // PiP has its own aspect-matched viewport. A hidden main view
        // must not overwrite it with the main player crop/zoom settings.
        let targetSizing=state.videoHostInPiP ? "fit":sizingMode
        if host.sizingMode != targetSizing{host.sizingMode=targetSizing}
        if host.sizingPlayer !== state.player{host.sizingPlayer=state.player}
        if host.nativeOutput != !state.useFrameOutput{host.nativeOutput = !state.useFrameOutput}
        if !state.videoHostAway{
            if host.superview !== container || host.frame != container.bounds{container.restoreHost()}
            else{host.syncVideoSurface()}
        }else{host.syncVideoSurface()}
        host.applySizingIfNeeded()
        if !state.videoHostAway{host.setViewportTransform(viewport)}
        let coordinator=context.coordinator
        // Collapse repeated updates into one pending reconnect. The callback
        // reads the latest player/host state instead of a stale render value.
        guard !coordinator.reconnectQueued else{return}
        // An unattached container still gets its initial deferred check:
        // SwiftUI may attach it to the window after makeNSView/updateNSView.
        guard host.window==nil || state.needsVideoSurfaceReconnect(host) else{return}
        coordinator.reconnectQueued=true
        DispatchQueue.main.async{[weak host,weak container,weak coordinator] in
            guard let coordinator else{return}
            coordinator.reconnectQueued=false
            guard let host,let container,state.videoHost === host,state.mainVideoContainer === container,!state.videoHostOnTV else{return}
            // The synchronous representable update already restored the host.
            // Reattach only if its ownership or frame changed in the interim.
            // reconnectVideoSurface itself synchronizes the native surface.
            if !state.videoHostAway,host.superview !== container || host.frame != container.bounds{
                container.restoreHost()
            }
            if state.needsVideoSurfaceReconnect(host){state.reconnectVideoSurface(host)}
        }
    }
    static func dismantleNSView(_ container:OMPVideoContainer,coordinator:Coordinator){
        if let monitor=coordinator.monitor{NSEvent.removeMonitor(monitor);coordinator.monitor=nil}
        coordinator.provider=nil
    }
}
