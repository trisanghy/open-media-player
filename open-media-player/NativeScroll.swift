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

// Observes native wheel/trackpad input without consuming or changing events.
enum OMPScrollActivity {
    static let libraryOffsetRestored=Notification.Name("OMPLibraryOffsetRestored")
    private static let lock=NSLock()
    private static var last=Double(-100)
    static func mark(){
        lock.lock();last=ProcessInfo.processInfo.systemUptime;lock.unlock()
    }
    static var busy:Bool {
        lock.lock();defer{lock.unlock()}
        return ProcessInfo.processInfo.systemUptime-last<0.18
    }
    static func idle() async -> Bool {
        while busy && !Task.isCancelled {
            try? await Task.sleep(nanoseconds:60_000_000)
        }
        return !Task.isCancelled
    }
}

// A two-point visual thumb at the outside edge, with the original
// native scroller hit area and accessibility. No background rail.
private final class OMPThinScroller:NSScroller{
    var horizontal=false
    override func drawKnobSlot(in slotRect:NSRect,highlight flag:Bool){}
    override func drawKnob(){
        let r=rect(for:.knob)
        guard r.width>0,r.height>0 else{return}
        let thickness=min(2,horizontal ? r.height:r.width)
        let thumb=horizontal
            ? NSRect(x:r.minX+1,y:isFlipped ? bounds.maxY-thickness-1:bounds.minY+1,width:max(1,r.width-2),height:thickness)
            : NSRect(x:bounds.maxX-thickness-1,y:r.minY+1,width:thickness,height:max(1,r.height-2))
        NSColor.labelColor.withAlphaComponent(0.42).setFill()
        NSBezierPath(roundedRect:thumb,xRadius:thickness/2,yRadius:thickness/2).fill()
    }
    static func install(in scroll:NSScrollView){
        guard scroll.hasVerticalScroller || scroll.hasHorizontalScroller else{return}
        if scroll.scrollerStyle != .overlay{scroll.scrollerStyle = .overlay}
        func replacement(_ old:NSScroller?,horizontal:Bool)->NSScroller?{
            guard let old,!(old is OMPThinScroller) else{return nil}
            let thin=OMPThinScroller(frame:old.frame)
            thin.horizontal=horizontal
            thin.scrollerStyle = .overlay
            thin.controlSize=old.controlSize
            thin.knobStyle=old.knobStyle
            thin.target=old.target;thin.action=old.action
            thin.isEnabled=old.isEnabled
            thin.doubleValue=old.doubleValue;thin.knobProportion=old.knobProportion
            return thin
        }
        if scroll.hasVerticalScroller,let thin=replacement(scroll.verticalScroller,horizontal:false){scroll.verticalScroller=thin}
        if scroll.hasHorizontalScroller,let thin=replacement(scroll.horizontalScroller,horizontal:true){scroll.horizontalScroller=thin}
    }
}
// Fixed native overlay. Its thumb follows the actual clip/document geometry,
// not SwiftUI's lazy row estimates or a replaced NSScroller's cached value.
// No timer, no per-scroll SwiftUI state write and no layout invalidation.
private final class OMPScrollThumbOverlay:NSView{
    override var isFlipped:Bool{true}
    private weak var ownerScroll:NSScrollView?
    private weak var observedClip:NSClipView?
    private weak var observedDocument:NSView?
    private var vertical=false,horizontal=false
    private var verticalThumb=NSRect.zero,horizontalThumb=NSRect.zero
    private var verticalTrack=NSRect.zero,horizontalTrack=NSRect.zero
    private var draggingVertical:Bool?
    private var dragStart:CGFloat=0,dragValue:CGFloat=0
    override var isOpaque:Bool{false}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    // The installed overlay observes clip/document geometry itself. A probe
    // layout with unchanged ownership and axes need not reconfigure it.
    static func isConfigured(_ scroll:NSScrollView,vertical:Bool,horizontal:Bool)->Bool{
        guard vertical || horizontal,let doc=scroll.documentView else{return false}
        return scroll.subviews.contains{view in
            guard let overlay=view as? OMPScrollThumbOverlay else{return false}
            return overlay.ownerScroll === scroll && overlay.observedClip === scroll.contentView &&
                overlay.observedDocument === doc && overlay.vertical == vertical && overlay.horizontal == horizontal
        }
    }
    static func configure(_ scroll:NSScrollView,vertical:Bool,horizontal:Bool){
        let existing=scroll.subviews.compactMap{$0 as? OMPScrollThumbOverlay}.first
        guard vertical || horizontal else{existing?.removeFromSuperview();return}
        let indicator:OMPScrollThumbOverlay
        if let existing{indicator=existing}
        else{
            indicator=OMPScrollThumbOverlay(frame:scroll.bounds)
            indicator.autoresizingMask=[.width,.height]
            indicator.setAccessibilityElement(false)
            scroll.addSubview(indicator,positioned:.above,relativeTo:nil)
        }
        indicator.vertical=vertical;indicator.horizontal=horizontal
        indicator.connect(scroll)
        indicator.refresh()
    }
    private func connect(_ scroll:NSScrollView){
        let clip=scroll.contentView,doc=scroll.documentView
        guard ownerScroll !== scroll || observedClip !== clip || observedDocument !== doc else{return}
        NotificationCenter.default.removeObserver(self)
        ownerScroll=scroll;observedClip=clip;observedDocument=doc
        clip.postsBoundsChangedNotifications=true;clip.postsFrameChangedNotifications=true
        scroll.postsFrameChangedNotifications=true
        let center=NotificationCenter.default
        center.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.frameDidChangeNotification,object:scroll)
        center.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.boundsDidChangeNotification,object:clip)
        center.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.frameDidChangeNotification,object:clip)
        if let doc{
            doc.postsFrameChangedNotifications=true
            doc.postsBoundsChangedNotifications=true
            center.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.frameDidChangeNotification,object:doc)
            center.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.boundsDidChangeNotification,object:doc)
        }
    }
    deinit{NotificationCenter.default.removeObserver(self)}
    override func viewDidMoveToSuperview(){
        super.viewDidMoveToSuperview()
        if superview==nil{NotificationCenter.default.removeObserver(self);ownerScroll=nil;observedClip=nil;observedDocument=nil}
    }
    override func setFrameSize(_ newSize:NSSize){super.setFrameSize(newSize);refresh()}
    @objc private func geometryChanged(_ note:Notification){refresh()}
    private func limits(_ clip:NSClipView,vertical:Bool)->(CGFloat,CGFloat){
        var low=clip.bounds,high=clip.bounds
        if vertical{low.origin.y = -1_000_000_000;high.origin.y = 1_000_000_000}
        else{low.origin.x = -1_000_000_000;high.origin.x = 1_000_000_000}
        let a=clip.constrainBoundsRect(low).origin,b=clip.constrainBoundsRect(high).origin
        return vertical ? (min(a.y,b.y),max(a.y,b.y)):(min(a.x,b.x),max(a.x,b.x))
    }
    private func position(_ clip:NSClipView,vertical:Bool,resolvedLimits:(CGFloat,CGFloat)?=nil)->CGFloat{
        let (lo,hi)=resolvedLimits ?? limits(clip,vertical:vertical)
        guard hi-lo>0.5 else{return 0}
        let pos=vertical ? clip.bounds.minY:clip.bounds.minX
        let normalized=max(0,min(1,(pos-lo)/(hi-lo)))
        return vertical && ownerScroll?.documentView?.isFlipped==false ? 1-normalized:normalized
    }
    private func thumb(_ clip:NSClipView,track:NSRect,vertical:Bool)->NSRect{
        let (lo,hi)=limits(clip,vertical:vertical)
        let travel=hi-lo
        let viewport=vertical ? clip.bounds.height:clip.bounds.width
        let length=vertical ? track.height:track.width
        guard travel>0.5,viewport>0,length>0 else{return .zero}
        let size=min(length,max(14,length*viewport/(viewport+travel)))
        // Thumb sizing already resolved both constrained bounds. Reuse that
        // pair rather than invoking AppKit constraint resolution twice more
        // on every clip/document geometry notification during scrolling.
        let offset=(length-size)*position(clip,vertical:vertical,resolvedLimits:(lo,hi))
        return vertical ? NSRect(x:track.minX,y:track.minY+offset,width:track.width,height:size):
            NSRect(x:track.minX+offset,y:track.minY,width:size,height:track.height)
    }
    private func refresh(){
        guard let scroll=ownerScroll,let clip=observedClip,let doc=scroll.documentView else{return}
        if observedDocument !== doc{connect(scroll)}
        // NSScrollView can retile during an animated SwiftUI width change.
        // Re-anchor the overlay to the current viewport, not its old frame.
        if frame != scroll.bounds{frame=scroll.bounds}
        let viewport=convert(clip.bounds,from:clip).intersection(bounds)
        let oldV=verticalThumb,oldH=horizontalThumb
        verticalTrack=NSRect(x:max(viewport.minX,viewport.maxX-3),y:viewport.minY+2,width:2,height:max(0,viewport.height-4))
        horizontalTrack=NSRect(x:viewport.minX+2,y:max(viewport.minY,viewport.maxY-3),width:max(0,viewport.width-4),height:2)
        verticalThumb=vertical ? thumb(clip,track:verticalTrack,vertical:true):.zero
        horizontalThumb=horizontal ? thumb(clip,track:horizontalTrack,vertical:false):.zero
        if oldV != verticalThumb{setNeedsDisplay(oldV.union(verticalThumb).insetBy(dx:-1,dy:-1))}
        if oldH != horizontalThumb{setNeedsDisplay(oldH.union(horizontalThumb).insetBy(dx:-1,dy:-1))}
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.labelColor.withAlphaComponent(0.42).setFill()
        for rect in [verticalThumb,horizontalThumb] where !rect.isEmpty{
            NSBezierPath(roundedRect:rect,xRadius:1,yRadius:1).fill()
        }
    }
    private func axis(at point:NSPoint)->Bool?{
        if !verticalThumb.isEmpty,verticalTrack.insetBy(dx:-5,dy:0).contains(point){return true}
        if !horizontalThumb.isEmpty,horizontalTrack.insetBy(dx:0,dy:-5).contains(point){return false}
        return nil
    }
    override func hitTest(_ point:NSPoint)->NSView?{
        guard !isHidden,axis(at:convert(point,from:superview)) != nil else{return nil}
        return self
    }
    private func scroll(to fraction:CGFloat,vertical:Bool){
        guard let scroll=ownerScroll,let clip=observedClip else{return}
        let (lo,hi)=limits(clip,vertical:vertical)
        var rect=clip.bounds
        var p=max(0,min(1,fraction))
        if vertical && scroll.documentView?.isFlipped==false{p=1-p}
        if vertical{rect.origin.y=lo+p*(hi-lo)}else{rect.origin.x=lo+p*(hi-lo)}
        clip.scroll(to:clip.constrainBoundsRect(rect).origin)
        scroll.reflectScrolledClipView(clip);refresh()
    }
    override func mouseDown(with event:NSEvent){
        let point=convert(event.locationInWindow,from:nil)
        guard let vertical=axis(at:point),let clip=observedClip else{return}
        let track=vertical ? verticalTrack:horizontalTrack
        let thumb=vertical ? verticalThumb:horizontalThumb
        let coordinate=vertical ? point.y:point.x
        let trackStart=vertical ? track.minY:track.minX
        let length=vertical ? track.height:track.width
        let size=vertical ? thumb.height:thumb.width
        let hit=vertical ? thumb.insetBy(dx:-5,dy:0):thumb.insetBy(dx:0,dy:-5)
        if !hit.contains(point){scroll(to:(coordinate-trackStart-size/2)/max(1,length-size),vertical:vertical)}
        draggingVertical=vertical;dragStart=coordinate;dragValue=position(clip,vertical:vertical)
    }
    override func mouseDragged(with event:NSEvent){
        guard let vertical=draggingVertical else{return}
        let point=convert(event.locationInWindow,from:nil)
        let track=vertical ? verticalTrack:horizontalTrack
        let thumb=vertical ? verticalThumb:horizontalThumb
        let distance=vertical ? track.height-thumb.height:track.width-thumb.width
        let coordinate=vertical ? point.y:point.x
        scroll(to:dragValue+(coordinate-dragStart)/max(1,distance),vertical:vertical)
    }
    override func mouseUp(with event:NSEvent){draggingVertical=nil}
    override func scrollWheel(with event:NSEvent){ownerScroll?.scrollWheel(with:event)}
}
private struct OMPThinScrollProbe:NSViewRepresentable{
    var nativeControl=false
    var managed=false
    var vertical=true
    var horizontal=false
    final class Probe:NSView{
        private static let legacyManagedReconfigure=UserDefaults.standard.bool(forKey:"media.scroll.legacyManagedReconfigure")
        var nativeControl=false
        var managed=false
        var vertical=true
        var horizontal=false
        private weak var configured:NSScrollView?
        private var pending=false
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();configureSoon()}
        override func viewDidMoveToSuperview(){super.viewDidMoveToSuperview();configureSoon()}
        override func layout(){
            super.layout()
            // Geometry notifications and overlay resizing maintain the thumb.
            // Explicit representable updates and reparenting still configure.
            if !Self.legacyManagedReconfigure,managed,!nativeControl,let window,let scroll=configured,scroll.window === window,
               enclosingScrollView === scroll,
               OMPScrollThumbOverlay.isConfigured(scroll,vertical:vertical,horizontal:horizontal){return}
            configureSoon()
        }
        private func nearbyNativeScroll()->NSScrollView?{
            guard window != nil,bounds.width>0,bounds.height>0 else{return nil}
            let target=convert(bounds,to:nil)
            func matching(_ view:NSView,depth:Int)->[NSScrollView]{
                guard depth<=6,view !== self,!view.isHiddenOrHasHiddenAncestor else{return []}
                if let scroll=view as? NSScrollView{
                    let rect=scroll.convert(scroll.bounds,to:nil),intersection=rect.intersection(target)
                    if !intersection.isNull,intersection.width>=target.width*0.9,intersection.height>=target.height*0.9,
                       rect.width<=target.width*1.12+2,rect.height<=target.height*1.12+2{return [scroll]}
                    return []
                }
                return view.subviews.flatMap{matching($0,depth:depth+1)}
            }
            var parent=superview
            for _ in 0..<5{
                guard let view=parent,!(view is NSScrollView) else{break}
                let candidates=matching(view,depth:0)
                if candidates.count==1{return candidates[0]}
                if candidates.count>1 || view === window?.contentView{break}
                parent=view.superview
            }
            return nil
        }
        func configureSoon(){
            guard window != nil,!pending else{return}
            if !Self.legacyManagedReconfigure,managed,!nativeControl,let window,let scroll=configured,scroll.window === window,
               enclosingScrollView === scroll,
               OMPScrollThumbOverlay.isConfigured(scroll,vertical:vertical,horizontal:horizontal){return}
            if !managed,let scroll=configured,scroll.window===window,
               (!scroll.hasVerticalScroller || scroll.verticalScroller is OMPThinScroller),
               (!scroll.hasHorizontalScroller || scroll.horizontalScroller is OMPThinScroller),
               scroll.scrollerStyle == .overlay{return}
            pending=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.pending=false
                guard self.window != nil,
                      let scroll=self.nativeControl ? self.nearbyNativeScroll():self.enclosingScrollView else{return}
                if let old=self.configured,old !== scroll,self.managed{
                    OMPScrollThumbOverlay.configure(old,vertical:false,horizontal:false)
                }
                self.configured=scroll
                if self.managed{OMPScrollThumbOverlay.configure(scroll,vertical:self.vertical,horizontal:self.horizontal)}
                else{OMPThinScroller.install(in:scroll)}
            }
        }
    }
    func makeNSView(context:Context)->Probe{
        let view=Probe(frame:.zero)
        view.nativeControl=nativeControl;view.managed=managed;view.vertical=vertical;view.horizontal=horizontal
        return view
    }
    func updateNSView(_ view:Probe,context:Context){
        view.nativeControl=nativeControl;view.managed=managed;view.vertical=vertical;view.horizontal=horizontal;view.configureSoon()
    }
}
// One policy for all in-app SwiftUI scroll views, including newly added
// settings pages. Respect explicit hidden-indicator modes (e.g. fullscreen).
private let ompScrollLegacyHiddenIndicatorProbe=UserDefaults.standard.bool(forKey:"media.scroll.legacyHiddenIndicatorProbe")
struct OMPScrollView<Content:View>:View{
    let axes:Axis.Set
    let showsIndicators:Bool
    let content:Content
    init(_ axes:Axis.Set = .vertical,showsIndicators:Bool=true,@ViewBuilder content:()->Content){
        self.axes=axes;self.showsIndicators=showsIndicators;self.content=content()
    }
    var body:some View{
        ScrollView(axes,showsIndicators:false){
            if showsIndicators || ompScrollLegacyHiddenIndicatorProbe{
                content.background{
                    OMPThinScrollProbe(managed:true,vertical:showsIndicators && axes.contains(.vertical),
                        horizontal:showsIndicators && axes.contains(.horizontal))
                        .frame(width:0,height:0).allowsHitTesting(false).accessibilityHidden(true)
                }
            }else{
                content
            }
        }
    }
}
// Fixed-size AppKit hosting boundary for the library. The parent controls
// the viewport; do not ask the media tree for ideal/min/max dimensions during
// each outer layout transaction. Keep the existing SwiftUI content, scroll
// identity, menus and action bindings. No duplicated media cache.
struct OMPFixedLibraryHost:NSViewRepresentable{
    // .123 regressed scroll/overall P95 in the measured run; retain as an
    // explicitly selected comparison candidate, not the default.
    static let enabled=ProcessInfo.processInfo.environment["OMP_LIBRARY_ENGINE"] == "appkit" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyHosting")
    let content:AnyView
    final class Container:NSView{
        let host:NSHostingView<AnyView>
        init(root:AnyView){
            host=NSHostingView(rootView:root)
            super.init(frame:.zero)
            if #available(macOS 13.0,*){host.sizingOptions=[]}
            host.autoresizingMask=[.width,.height]
            host.frame=bounds
            addSubview(host)
        }
        required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
        override var intrinsicContentSize:NSSize{
            NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric)
        }
        override func layout(){
            super.layout()
            // SwiftUI owns this representable's frame; only size our child.
            if host.frame != bounds{host.frame=bounds}
        }
    }
    private func root(_ context:Context)->AnyView{
        AnyView(content
            .environment(\.locale,context.environment.locale)
            .environment(\.layoutDirection,context.environment.layoutDirection)
            .environment(\.colorScheme,context.environment.colorScheme)
            .environment(\.isEnabled,context.environment.isEnabled)
            .environment(\.controlSize,context.environment.controlSize)
            .environment(\.font,context.environment.font)
            .frame(maxWidth:.infinity,maxHeight:.infinity))
    }
    func makeNSView(context:Context)->Container{Container(root:root(context))}
    func updateNSView(_ view:Container,context:Context){view.host.rootView=root(context)}
    @available(macOS 13.0,*)
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:Container,context:Context)->CGSize?{
        guard let w=proposal.width,let h=proposal.height,w.isFinite,h.isFinite else{return nil}
        return CGSize(width:max(0,w),height:max(0,h))
    }
    static func visible(in view:NSView)->Bool{
        if let host=view as? Container{
            return host.window != nil && !host.isHiddenOrHasHiddenAncestor && host.bounds.width>1 && host.bounds.height>1
        }
        return view.subviews.contains{visible(in:$0)}
    }
}
// Scroll offsets are frequently written viewport state, not UI preferences.
// Keep their normal writes away from the defaults observed by SwiftUI.
private final class OMPScrollOffsetStore{
    private static let storage="media.view.scrollOffsets.v2"
    private static let fallbackKey="media.view.scrollOffsetsStorageFallback.v1"
    private let defaults:UserDefaults
    private let file:URL
    private let legacy:Bool
    private var directoryReady=false
    init(defaults:UserDefaults = .standard,
         file:URL=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("OpenMediaPlayer/ScrollOffsets",isDirectory:true)
            .appendingPathComponent((Bundle.main.bundleIdentifier ?? "org.openprojects.mediaplayer")+"-v2.plist"),
         legacy:Bool=ProcessInfo.processInfo.environment["OMP_SCROLL_OFFSETS_STORE"] == "defaults"){
        self.defaults=defaults;self.file=file;self.legacy=legacy
    }
    // Read once before the serial persistence queue starts receiving writes.
    func read()->[String:Double]{
        if !defaults.bool(forKey:Self.fallbackKey),let data=try? Data(contentsOf:file),
           let record=try? PropertyListDecoder().decode([String:Double].self,from:data){
            return record.filter{$0.value.isFinite}
        }
        return (defaults.dictionary(forKey:Self.storage) ?? [:]).compactMapValues{value in
            guard let number=value as? NSNumber,number.doubleValue.isFinite else{return nil}
            return number.doubleValue
        }
    }
    // Called only on the existing serial utility queue. Keep the legacy
    // dictionary readable when file storage is unavailable or disabled.
    func write(_ snapshot:[String:Double]){
        if !legacy{
            do{
                if !directoryReady{
                    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                    directoryReady=true
                }
                let data=try PropertyListEncoder().encode(snapshot)
                do{try data.write(to:file,options:.atomic)}
                catch{
                    try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                    try data.write(to:file,options:.atomic)
                }
                if defaults.bool(forKey:Self.fallbackKey){defaults.removeObject(forKey:Self.fallbackKey)}
                return
            }catch{directoryReady=false}
        }
        defaults.set(snapshot,forKey:Self.storage)
        if !defaults.bool(forKey:Self.fallbackKey){defaults.set(true,forKey:Self.fallbackKey)}
    }
}

// Persist the native viewport for each library context.
struct OMPLibraryScrollMemory:NSViewRepresentable{
    let key:String
    let ready:Bool
    final class Probe:NSView{
        private static let store=OMPScrollOffsetStore()
        // All probes share the main-thread viewport snapshot. Decode once,
        // not on every tab transition; persist on the existing utility queue.
        private static var offsets=store.read()
        private static let persistence=DispatchQueue(label:"org.openprojects.mediaplayer.libraryScrollOffsets",qos:.utility)
        private weak var scroll:NSScrollView?
        private weak var observedClip:NSClipView?
        private var observers:[NSObjectProtocol]=[]
        private var key=""
        private var ready=false
        private var pending:Double?
        private var restored=false
        private var lastOffset:Double?
        private var generation=0
        private var connectQueued=false
        private var restorationArmed=false
        private var clampGeneration:Int?
        private weak var restoreDocument:NSView?
        private static let retryOnDocumentFrame=ProcessInfo.processInfo.environment["OMP_SCROLL_RESTORE_FRAME_RETRY"] != "0"
        private var saveWork:DispatchWorkItem?
        private var lastScrollChange:TimeInterval=0
        private var dirty=false
        func update(key:String,ready:Bool){
            if self.key != key{
                flushOffset()
                stopWatchingRestoreDocument()
                generation+=1;restorationArmed=false;clampGeneration=nil
                self.key=key
                pending=Self.offsets[key]
                restored=false;lastOffset=nil
            }
            self.ready=ready
            if !ready{stopWatchingRestoreDocument()}
            if key.isEmpty{detach();return}
            if !restored || scroll==nil{connectSoon()}
        }
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if window == nil{detach()}else{connectSoon()}
        }
        override func viewDidMoveToSuperview(){super.viewDidMoveToSuperview();connectSoon()}
        override func layout(){
            super.layout()
            // The clip observer handles offset changes after restoration.
            // Do not enqueue a new main-queue lookup on every scrolling layout.
            if !restored || scroll==nil{connectSoon()}
        }
        // Locate the exact library scroller instead of guessing from window size.
        func benchmarkScroll(for contextKey:String)->NSScrollView?{
            guard key==contextKey,ready,window != nil else{return nil}
            return enclosingScrollView
        }
        private func connectSoon(){
            guard !connectQueued else{return}
            connectQueued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.connectQueued=false;self.connect()
            }
        }
        private func stopWatchingRestoreDocument(){
            if let doc=restoreDocument{
                NotificationCenter.default.removeObserver(self,name:NSView.frameDidChangeNotification,object:doc)
            }
            restoreDocument=nil
        }
        private func watchRestoreDocument(_ doc:NSView?){
            guard Self.retryOnDocumentFrame,!restored,ready,let y=pending,y.isFinite,let doc else{
                stopWatchingRestoreDocument();return
            }
            guard restoreDocument !== doc else{return}
            stopWatchingRestoreDocument()
            restoreDocument=doc
            doc.postsFrameChangedNotifications=true
            NotificationCenter.default.addObserver(self,selector:#selector(restoreDocumentFrameChanged(_:)),name:NSView.frameDidChangeNotification,object:doc)
        }
        @objc private func restoreDocumentFrameChanged(_ note:Notification){
            guard restorationArmed,!restored,ready,let doc=restoreDocument,scroll?.documentView === doc else{return}
            // The document can grow without a viewport bounds notification.
            // Retry on the next main-queue turn, not inside AppKit layout.
            let started=OMPLibraryRegionPhases.clock()
            connectSoon()
            OMPLibraryRegionPhases.recordSince("scrollMemory:documentFrameChange",started)
        }
        private func detach(){
            stopWatchingRestoreDocument()
            flushOffset()
            generation+=1
            observers.forEach{NotificationCenter.default.removeObserver($0)}
            observers.removeAll();scroll=nil;observedClip=nil
            restorationArmed=false;clampGeneration=nil
        }
        private func connect(){
            guard window != nil,ready,!key.isEmpty,let view=enclosingScrollView else{return}
            let clip=view.contentView
            // The same scroll view is reused across library tabs. Keep its
            // observers rather than tearing down and reallocating them.
            if scroll !== view || observedClip !== clip{
                detach();scroll=view;observedClip=clip
                clip.postsBoundsChangedNotifications=true
                observers.append(NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:clip,queue:.main){[weak self] _ in self?.boundsChanged()})
                observers.append(NotificationCenter.default.addObserver(forName:NSScrollView.willStartLiveScrollNotification,object:view,queue:.main){[weak self] _ in
                    guard let self,self.restorationArmed,self.ready else{return}
                    self.pending=nil;self.restored=true
                    self.stopWatchingRestoreDocument()
                })
            }
            restorationArmed=true
            if !restored,clampGeneration != generation{
                let token=generation
                clampGeneration=token
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35){[weak self] in
                    guard let self,self.generation==token else{return}
                    self.restore(allowClamp:true)
                }
            }
            restore(allowClamp:false)
            // Keep the existing 350 ms clamp deadline for genuinely out-of-range
            // offsets. When a new document becomes large enough sooner, restore
            // the exact saved offset without waiting for that fallback.
            watchRestoreDocument(view.documentView)
        }
        private func restore(allowClamp:Bool){
            guard restorationArmed,!restored,ready,let view=scroll,let doc=view.documentView else{return}
            let clip=view.contentView
            guard clip.bounds.height>0,doc.frame.height>0 else{return}
            let started=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince(allowClamp ? "scrollMemory:restoreClamp":"scrollMemory:restoreImmediate",started)}
            // A reused native scroller can retain the preceding tab's offset.
            // A context without a stored offset must start at its own top.
            var requested=clip.bounds
            if let y=pending,y.isFinite{requested.origin.y=CGFloat(y)}
            else{requested.origin.y=doc.isFlipped ? -1_000_000_000:1_000_000_000}
            if pending==nil || pending?.isFinite==false{
                requested=clip.constrainBoundsRect(requested)
            }
            let constrained=clip.constrainBoundsRect(requested)
            guard allowClamp || abs(constrained.origin.y-requested.origin.y)<1 else{return}
            pending=nil;restored=true;lastOffset=Double(constrained.origin.y)
            stopWatchingRestoreDocument()
            if clip.bounds.origin != constrained.origin{
                let applyStarted=OMPLibraryRegionPhases.clock()
                clip.scroll(to:constrained.origin);view.reflectScrolledClipView(clip)
                // Distinguish the exact restored clip position from user scrolling.
                NotificationCenter.default.post(name:OMPScrollActivity.libraryOffsetRestored,object:clip)
                OMPLibraryRegionPhases.recordSince("scrollMemory:apply",applyStarted)
            }
        }
        private func boundsChanged(){
            guard restorationArmed,ready,window != nil,let view=scroll else{return}
            if !restored{restore(allowClamp:false);return}
            let offset=Double(view.contentView.bounds.origin.y)
            guard offset.isFinite,abs(offset-(lastOffset ?? offset))>=0.5 || lastOffset==nil else{return}
            lastOffset=offset
            guard let doc=view.documentView,doc.frame.height>view.contentView.bounds.height else{return}
            // Native scroll changes (including scrollbar, accessibility,
            // momentum and direct NSScrollView events) can bypass the local
            // event monitor. Give foreground layout the same idle protection.
            OMPScrollActivity.mark()
            dirty=true
            lastScrollChange=ProcessInfo.processInfo.systemUptime
            // At most one pending save callback instead of allocating and
            // cancelling a work item for every native bounds notification.
            scheduleOffsetSave(after:0.30)
        }
        private func scheduleOffsetSave(after delay:Double){
            guard saveWork==nil else{return}
            let work=DispatchWorkItem{[weak self] in
                guard let self else{return}
                self.saveWork=nil
                let remaining=0.30-(ProcessInfo.processInfo.systemUptime-self.lastScrollChange)
                if remaining>0{self.scheduleOffsetSave(after:remaining)}
                else{self.flushOffset()}
            }
            saveWork=work
            DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
        }
        private func flushOffset(){
            saveWork?.cancel();saveWork=nil
            guard dirty,!key.isEmpty,let offset=lastOffset else{return}
            let started=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("scrollMemory:flushOffset",started)}
            dirty=false
            // Preserve the existing 100-context eviction order and
            // persistence timing. Avoid rewriting an unchanged offset.
            if Self.offsets[key] == offset{return}
            if Self.offsets.count>=100,Self.offsets[key]==nil,let old=Self.offsets.keys.sorted().first{Self.offsets.removeValue(forKey:old)}
            Self.offsets[key]=offset
            // Keep the current context's offset immediately available on
            // main, but serialize atomic file snapshots in order off main.
            let snapshot=Self.offsets,store=Self.store
            Self.persistence.async{store.write(snapshot)}
        }
    }
    func makeNSView(context:Context)->Probe{let p=Probe(frame:.zero);p.update(key:key,ready:ready);return p}
    func updateNSView(_ view:Probe,context:Context){view.update(key:key,ready:ready)}
    static func dismantleNSView(_ view:Probe,coordinator:()){view.update(key:"",ready:false)}
}
extension View {
    func ompThinNativeScrollIndicator()->some View{
        overlay{OMPThinScrollProbe(nativeControl:true).allowsHitTesting(false).accessibilityHidden(true)}
    }
}
