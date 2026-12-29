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

// Explicitly name SwiftUI's existing property-wrapper type instead of invoking
// the newer @State macro (its plugin is missing in some standalone CLT SDKs).
typealias OMPState<Value> = SwiftUI.State<Value>

// Main-window navigation is local presentation state, not a cross-window
// preference. Keep its bindings synchronous but persist ordered changes
// without asking Foundation/SwiftUI's AppStorage observers to process each
// navigation field as part of the input handler.
enum OMPNavigationPersistence{
    static let queue=DispatchQueue(label:"org.openprojects.mediaplayer.navigation",qos:.utility)
    static func flush(){queue.sync{}}
}
@propertyWrapper struct OMPNavigationPreference<Value:Equatable & Sendable>:DynamicProperty{
    private let key:String
    @OMPState private var value:Value
    init(wrappedValue:Value,_ key:String){
        self.key=key
        _value=OMPState(initialValue:UserDefaults.standard.object(forKey:key) as? Value ?? wrappedValue)
    }
    var wrappedValue:Value{
        get{value}
        nonmutating set{
            guard value != newValue else{return}
            value=newValue
            let preferenceKey=key
            let snapshot=newValue
            OMPNavigationPersistence.queue.async{
                UserDefaults.standard.set(snapshot,forKey:preferenceKey)
            }
        }
    }
    var projectedValue:Binding<Value>{
        Binding(get:{wrappedValue},set:{wrappedValue=$0})
    }
}

// A route is one coherent presentation value. Keep the existing persistence
// keys and ordering, but do not invalidate the player graph independently
// for section, filter, folder and expanded-player changes in one navigation.
struct OMPLibraryRoute:Equatable,Sendable{
    var section:String
    var mediaFilter:String
    var folderFilter:String
    var expandedPlayer:Bool
    static func restore()->Self{
        let defaults=UserDefaults.standard
        return Self(section:defaults.object(forKey:"media.view.section.v1") as? String ?? "home",
                    mediaFilter:defaults.object(forKey:"media.view.mediaFilter.v1") as? String ?? "all",
                    folderFilter:defaults.object(forKey:"media.view.folderFilter.v1") as? String ?? "",
                    expandedPlayer:defaults.object(forKey:"media.view.expandedPlayer.v1") as? Bool ?? false)
    }
    func persistChanges(from previous:Self){
        let next=self
        OMPNavigationPersistence.queue.async{
            let defaults=UserDefaults.standard
            if previous.section != next.section{defaults.set(next.section,forKey:"media.view.section.v1")}
            if previous.expandedPlayer != next.expandedPlayer{defaults.set(next.expandedPlayer,forKey:"media.view.expandedPlayer.v1")}
            if previous.mediaFilter != next.mediaFilter{defaults.set(next.mediaFilter,forKey:"media.view.mediaFilter.v1")}
            if previous.folderFilter != next.folderFilter{defaults.set(next.folderFilter,forKey:"media.view.folderFilter.v1")}
        }
    }
}

// These opt-in diagnostics are launch configuration, not live preferences.
// Avoid rebuilding Foundation's environment dictionary in layout probes
// and the playback timer; leave PATH and child-process environments live.
enum OMPLaunchFlags{
    static let ci=ProcessInfo.processInfo.environment["CI"]=="true"
    static let layoutReport=ProcessInfo.processInfo.environment["OMP_LAYOUT_REPORT"]
    static let smokeReport=ProcessInfo.processInfo.environment["MEDIA_SMOKE_REPORT"]
    static let smokeFile=ProcessInfo.processInfo.environment["MEDIA_SMOKE_FILE"]
}

struct OMPLayoutBounds: PreferenceKey {
    static var defaultValue:[String:CGRect]=[:]
    static func reduce(value:inout [String:CGRect],nextValue:()->[String:CGRect]){value.merge(nextValue(),uniquingKeysWith:{_,new in new})}
}
extension View {
    @ViewBuilder func ompLayoutProbe(_ name:String)->some View {
        if OMPLaunchFlags.layoutReport != nil{background(GeometryReader{geo in Color.clear.preference(key:OMPLayoutBounds.self,value:[name:geo.frame(in:.named("ompViewport"))])})}else{self}
    }
}
// Do not install a preference observer in the ordinary playback graph.
extension View{
    @ViewBuilder func ompLayoutReport()->some View{
        if let path=OMPLaunchFlags.layoutReport{
            onPreferenceChange(OMPLayoutBounds.self){frames in
                guard let viewport=frames["viewport"],viewport.width>0,viewport.height>0 else{return}
                let required=["header","headerContent","transport","transportContent","timeline"]
                guard required.allSatisfy({frames[$0] != nil}) else{return}
                let encoded=frames.mapValues{r in [Double(r.minX),Double(r.minY),Double(r.width),Double(r.height)]}
                if let bytes=try? JSONSerialization.data(withJSONObject:encoded,options:.prettyPrinted){try? bytes.write(to:URL(fileURLWithPath:path),options:.atomic)}
            }
        }else{self}
    }
}
final class OMPPhotoWindowAnchor:NSView{
    var report:((NSWindow)->Void)?
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if let window{DispatchQueue.main.async{[weak self,weak window] in if let window{self?.report?(window)}}}
    }
}
// Measure the actual SwiftUI viewport before custom padding.
final class OMPNotchViewportAnchor:NSView{
    var report:((OMPNotchViewportAnchor)->Void)?
    private var reportPending=false
    // Geometry notifications and native layout drive measurements, rather
    // than unrelated SwiftUI state publications during playback.
    private var lastReportedOverlap:CGFloat?
    func publish(){
        guard !reportPending,window != nil else{return}
        let value=overlap()
        if let previous=lastReportedOverlap,previous==value{return}
        reportPending=true
        DispatchQueue.main.async{[weak self] in
            guard let self else{return}
            self.reportPending=false
            guard self.window != nil else{return}
            let value=self.overlap()
            guard self.lastReportedOverlap != value else{return}
            self.lastReportedOverlap=value
            self.report?(self)
        }
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        lastReportedOverlap=nil
        publish()
    }
    override func layout(){
        super.layout()
        publish()
    }
    override func viewDidMoveToSuperview(){
        super.viewDidMoveToSuperview()
        publish()
    }
    override func viewDidChangeBackingProperties(){
        super.viewDidChangeBackingProperties()
        publish()
    }
    override func setFrameSize(_ size:NSSize){
        let previous=frame.size
        super.setFrameSize(size)
        if frame.size != previous{publish()}
    }
    override func setFrameOrigin(_ point:NSPoint){
        let previous=frame.origin
        super.setFrameOrigin(point)
        if frame.origin != previous{publish()}
    }
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    func overlap()->CGFloat{
        guard let window,let screen=window.screen,bounds.height>0 else{return 0}
        let viewport=window.convertToScreen(convert(bounds,to:nil))
        return CGFloat(LibraryTools.notchInset(contentTop:Double(viewport.maxY),screenTop:Double(screen.frame.maxY),safeTop:Double(screen.safeAreaInsets.top)))
    }
}
final class OMPNotchViewportReference{
    weak var anchor:OMPNotchViewportAnchor?
}
struct OMPNotchViewportProbe:NSViewRepresentable{
    var report:(OMPNotchViewportAnchor)->Void
    func makeNSView(context:Context)->OMPNotchViewportAnchor{
        let view=OMPNotchViewportAnchor(frame:.zero);view.report=report;return view
    }
    func updateNSView(_ view:OMPNotchViewportAnchor,context:Context){
        // Frame/layout changes and the existing window move/resize/screen
        // observers publish geometry. Refresh the callback without measuring
        // screen coordinates for every unrelated player update.
        view.report=report
    }
}
struct OMPPhotoWindowReader:NSViewRepresentable{
    var report:(NSWindow)->Void
    func makeNSView(context:Context)->OMPPhotoWindowAnchor{
        let view=OMPPhotoWindowAnchor(frame:.zero);view.report=report;return view
    }
    func updateNSView(_ view:OMPPhotoWindowAnchor,context:Context){view.report=report}
}
// SwiftUI's window scene can lose the ordinary Dock reopen path when
// the presentation style changes. Keep an explicit weak reference to the
// real player window, never to the TV display or PiP panel.
final class OMPWindowVisibilityGate{
    var transitioning=false
    var pending:DispatchWorkItem?
}
final class OMPMainWindowReopen{
    static let shared=OMPMainWindowReopen()
    static let recover=Notification.Name("OMPMainWindowRecover")
    weak var window:NSWindow?
    private var generation=UUID()
    func attach(_ window:NSWindow){self.window=window}
    func detach(_ window:NSWindow){if self.window === window{self.window=nil;generation=UUID()}}
    func reopen()->Bool{
        guard let window,NSApp.windows.contains(where:{$0 === window}),!(window is NSPanel) else{return false}
        let request=UUID();generation=request
        if NSApp.isHidden{NSApp.unhide(nil)}
        NSApp.activate(ignoringOtherApps:true)
        if window.isMiniaturized{window.deminiaturize(nil)}
        window.orderFrontRegardless()
        if window.canBecomeKey{window.makeKeyAndOrderFront(nil)}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.30){[weak self,weak window] in
            guard let self,let window,self.generation==request,self.window === window,NSApp.isActive,
                  NSApp.modalWindow==nil,window.ompBlockingModalChild==nil else{return}
            if !window.isVisible || !window.canBecomeKey || (!window.isKeyWindow && NSApp.keyWindow==nil){
                NotificationCenter.default.post(name:Self.recover,object:window)
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }
}
// Opt-in media phase timings during measured video swipes and music loads. No filesystem
// checks, logging, or asynchronous dispatch on the normal gesture path.
enum OMPVideoSwipePhases{
    private static var enabled=false
    private static var values:[String:Double]=[:]
    static func begin(){values.removeAll(keepingCapacity:true);enabled=true}
    static func clock()->TimeInterval?{enabled ? ProcessInfo.processInfo.systemUptime:nil}
    static func mark(_ name:String,_ start:inout TimeInterval?){
        guard let previous=start else{return}
        let now=ProcessInfo.processInfo.systemUptime
        values[name,default:0]+=(now-previous)*1000
        start=now
    }
    static func finish()->[String:Double]{enabled=false;return values}
}
// Measure deferred video work only within its originating fullscreen audit row.
// A late callback still executes normally but cannot contaminate a later row.
enum OMPFullscreenDeferredPhases{
    private(set) static var token:UUID?
    private static var values:[String:Double]=[:]
    static func begin(){values.removeAll(keepingCapacity:true);token=UUID()}
    static func measure(_ request:UUID?,_ name:String,_ work:()->Void){
        guard let request,token==request else{work();return}
        let start=ProcessInfo.processInfo.systemUptime
        work()
        if token==request{values[name,default:0]+=(ProcessInfo.processInfo.systemUptime-start)*1000}
    }
    static func finish()->[String:Double]{token=nil;return values}
}
private func ompMusicGeometryIsolationEnabled(engine:String?,legacy:Bool)->Bool{
    !legacy && engine=="geometry"
}
private func ompMusicGeometryIsolationEligible(enabled:Bool,styleChanged:Bool,frameChanged:Bool,active:Bool,key:Bool,visible:Bool,blocked:Bool,liveResize:Bool,animated:Bool,ownsRoot:Bool)->Bool{
    enabled && styleChanged && frameChanged && active && key && visible && !blocked && !liveResize && !animated && ownsRoot
}
final class OMPPhotoWindowSnapshot{
    // Only populated by opt-in local benchmarking; no file I/O or logging
    // inside the native window transaction. Keep measured work synchronous.
    private(set) static var benchmarkPhases:[String:Double]=[:]
    private(set) static var benchmarkRestoreFocus:[[String:Any]]=[]
    static func resetBenchmarkPhases(){
        benchmarkPhases.removeAll(keepingCapacity:true)
        benchmarkRestoreFocus.removeAll(keepingCapacity:true)
    }
    private func recordRestoreFocus(_ phase:String,_ window:NSWindow){
        guard OMPBenchmark.active else{return}
        Self.benchmarkRestoreFocus.append([
            "phase":phase,"appActive":NSApp.isActive,"windowKey":window.isKeyWindow,
            "windowMain":window.isMainWindow,"canBecomeMain":window.canBecomeMain,
            "hasKeyWindow":NSApp.keyWindow != nil,"hasMainWindow":NSApp.mainWindow != nil,
            "titled":window.styleMask.contains(.titled)
        ])
    }
    private func markPhase(_ name:String,_ start:inout TimeInterval){
        guard OMPBenchmark.active else{return}
        let now=ProcessInfo.processInfo.systemUptime
        Self.benchmarkPhases[name,default:0]+=(now-start)*1000
        start=now
    }
    weak var window:NSWindow?
    let frame:NSRect
    let style:NSWindow.StyleMask
    let level:NSWindow.Level
    let behavior:NSWindow.CollectionBehavior
    let titleVisibility:NSWindow.TitleVisibility
    let titlebarTransparent:Bool
    let restoreTitlebarSeparator:(NSWindow)->Void
    let movable:Bool
    let shadow:Bool
    let backgroundColor:NSColor
    let buttonsHidden:[Bool]
    let presentation:NSApplication.PresentationOptions
    let wasMainWindow:Bool
    init(_ window:NSWindow){
        wasMainWindow=window.isMainWindow
        self.window=window;frame=window.frame;style=window.styleMask;level=window.level;behavior=window.collectionBehavior
        titleVisibility=window.titleVisibility;titlebarTransparent=window.titlebarAppearsTransparent;movable=window.isMovable
        // Infer the SDK's separator enum from the property rather than naming a nonexistent nested type.
        let separator=window.titlebarSeparatorStyle
        restoreTitlebarSeparator={target in
            if target.titlebarSeparatorStyle != separator{target.titlebarSeparatorStyle=separator}
        }
        shadow=window.hasShadow;backgroundColor=window.backgroundColor ?? .windowBackgroundColor
        buttonsHidden=[NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].map{window.standardWindowButton($0)?.isHidden ?? false}
        presentation=NSApp.presentationOptions
    }
    // Retain the same real window, content view and playback host.
    // Avoid 0.22s animator().setFrame() resize steps that trigger repeated
    // NSHostingView/Metal/VLC layouts on fullscreen enter and exit.
    private static let legacyAnimatedFrame=UserDefaults.standard.bool(forKey:"media.fullscreen.legacyAnimatedFrame")
    // Both callers already own a disabled-actions CA transaction.
    // Keep a rollback switch for native visual/performance A/B.
    private static let legacyNestedFrameTransaction=ProcessInfo.processInfo.environment["OMP_FULLSCREEN_FRAME_TRANSACTION"] == "legacy" ||
        UserDefaults.standard.bool(forKey:"media.fullscreen.legacyNestedFrameTransaction")
    private func finishWindowTransaction(){
        var start=ProcessInfo.processInfo.systemUptime
        CATransaction.commit()
        markPhase("outerTransactionCommit",&start)
        NSAnimationContext.endGrouping()
        markPhase("animationGroupEnd",&start)
    }
    private func transitionFrame(_ target:NSRect,in window:NSWindow,animated:Bool){
        guard window.frame != target else{return}
        if Self.legacyAnimatedFrame && animated && window.isVisible && !window.isMiniaturized{
            NSAnimationContext.runAnimationGroup{context in
                context.duration=0.22
                context.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
                window.animator().setFrame(target,display:true)
            }
        }else{
            // Do not flush a nested transaction during resize. The caller
            // still commits its outer transaction before returning.
            let legacy=Self.legacyNestedFrameTransaction
            if legacy{CATransaction.begin();CATransaction.setDisableActions(true)}
            var start=ProcessInfo.processInfo.systemUptime
            window.setFrame(target,display:false,animate:false)
            markPhase("frameSet",&start)
            if legacy{CATransaction.commit();markPhase("nestedFrameCommit",&start)}
            window.contentView?.needsDisplay=true
            markPhase("frameNeedsDisplay",&start)
        }
    }
    // .109 measurements showed that changing style after publishing the
    // fullscreen state forced a more expensive synchronous hosting layout.
    // Restore the .108 ordering while retaining guarded state writes.
    // .124 reduced style mutation but increased end-to-end handler time.
    // Preserve for explicit A/B only; use the original transaction by default.
    static let isolatedMusicStyle=ProcessInfo.processInfo.environment["OMP_FULLSCREEN_ENGINE"] == "isolated" &&
        !UserDefaults.standard.bool(forKey:"media.fullscreen.useLegacyStyle")
    // .61: fifteen valid rounds show both style and frame mutation dominating
    // music fullscreen. Unlike .124, keep the lightweight root through both
    // geometry changes, then reattach the same live host once at the final frame.
    // .68: reattachment and frame correction outweighed style/frame savings.
    // Music only. Geometry isolation is now explicit opt-in; legacy is default.
    static let musicGeometryIsolation=ompMusicGeometryIsolationEnabled(engine:ProcessInfo.processInfo.environment["OMP_FULLSCREEN_ENGINE"],
        legacy:UserDefaults.standard.bool(forKey:"media.fullscreen.useLegacyStyle"))
    func beginMusicGeometryIsolation(entering:Bool)->(()->Void)?{
        guard Self.musicGeometryIsolation,let window,let content=window.contentView,
              let screen=window.screen ?? NSScreen.main,content.bounds.width>1,content.bounds.height>1 else{return nil}
        let targetStyle:NSWindow.StyleMask=entering ? [.resizable]:style
        let targetFrame=entering ? screen.frame:frame
        let controller=window.contentViewController
        let responder=window.firstResponder as? NSView
        let blocked=window.attachedSheet != nil || !(window.childWindows?.isEmpty ?? true) ||
            NSApp.modalWindow != nil || window.ompBlockingModalChild != nil || window.isMiniaturized ||
            window.styleMask.contains(.fullScreen) || (responder as? NSTextView)?.isFieldEditor == true
        guard ompMusicGeometryIsolationEligible(enabled:Self.musicGeometryIsolation,styleChanged:window.styleMask != targetStyle,
            frameChanged:window.frame != targetFrame,active:NSApp.isActive,key:window.isKeyWindow,visible:window.isVisible,
            blocked:blocked,liveResize:content.inLiveResize,animated:Self.legacyAnimatedFrame,
            ownsRoot:controller==nil || controller?.view === content) else{return nil}
        func mutate(_ work:()->Void){
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration=0
            NSAnimationContext.current.allowsImplicitAnimation=false
            let previous=CATransaction.disableActions()
            CATransaction.setDisableActions(true)
            defer{CATransaction.setDisableActions(previous);NSAnimationContext.endGrouping()}
            work()
        }
        var start=ProcessInfo.processInfo.systemUptime
        let placeholder=NSView(frame:content.bounds)
        placeholder.wantsLayer=true
        placeholder.layer?.backgroundColor=NSColor.black.cgColor
        mutate{
            if controller != nil{window.contentViewController=nil}
            window.contentView=placeholder
        }
        markPhase("isolateHost",&start)
        return {
            let finalFrame=window.frame
            var start=ProcessInfo.processInfo.systemUptime
            mutate{
                if let controller{window.contentViewController=controller}
                else{window.contentView=content}
                self.markPhase("restoreHost",&start)
                if window.frame != finalFrame{
                    window.setFrame(finalFrame,display:false,animate:false)
                    self.markPhase("isolationFrameCorrection",&start)
                }
                if let responder,window.isKeyWindow,responder.window === window{window.makeFirstResponder(responder)}
                content.needsDisplay=true
                self.markPhase("isolationRestoreResponder",&start)
            }
        }
    }
    // AppKit can rebuild the view hierarchy when styleMask changes. For
    // music only, try performing that operation with a lightweight temporary
    // root. Retain the *same* live controller/view, window and responder.
    // Never move a video drawable to another window or recreate PlayerState.
    private func changeStyle(_ target:NSWindow.StyleMask,in window:NSWindow,isolate:Bool){
        guard window.styleMask != target else{return}
        var phaseStart=ProcessInfo.processInfo.systemUptime
        guard isolate,Self.isolatedMusicStyle,window.attachedSheet==nil,
              (window.childWindows?.isEmpty ?? true),NSApp.modalWindow==nil,
              let content=window.contentView,content.bounds.width>1,content.bounds.height>1 else{
            window.styleMask=target
            markPhase("style",&phaseStart)
            return
        }
        let controller=window.contentViewController
        // If AppKit's controller doesn't own the actual root, keep the
        // reference implementation rather than guessing its ownership.
        if let controller,controller.view !== content{
            window.styleMask=target
            markPhase("style",&phaseStart)
            return
        }
        let responder=window.firstResponder as? NSView
        let placeholder=NSView(frame:content.bounds)
        placeholder.wantsLayer=true
        placeholder.layer?.backgroundColor=NSColor.black.cgColor
        if controller != nil{window.contentViewController=nil}
        window.contentView=placeholder
        markPhase("isolateHost",&phaseStart)
        window.styleMask=target
        markPhase("style",&phaseStart)
        if let controller{window.contentViewController=controller}
        else{window.contentView=content}
        if let responder,responder.window === window{window.makeFirstResponder(responder)}
        markPhase("restoreHost",&phaseStart)
        // The outer transition sets its final screen/original frame. Do
        // not force layout, redraw or a second style change here.
    }
    // The measured style mutation runs before the fullscreen state changes.
    // Suppress implicit animations here too, as in fillScreen and restore,
    // without moving the native drawable or changing the transition ordering.
    func prepareBorderlessStyle(isolateContent:Bool=false){
        guard let window,window.styleMask != [.resizable] else{return}
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration=0
        NSAnimationContext.current.allowsImplicitAnimation=false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer{finishWindowTransaction()}
        changeStyle([.resizable],in:window,isolate:isolateContent)
    }
    func fillScreen(borderless:Bool=false,hideSystemChrome:Bool=false,animated:Bool=false){
        guard let window,let screen=window.screen ?? NSScreen.main else{return}
        let target=screen.frame
        let frameChanged=window.frame != target
        var phaseStart=ProcessInfo.processInfo.systemUptime
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration=0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer{finishWindowTransaction()}
        if borderless{
            // A hidden title is still a titled AppKit window and can retain a
            // top strip and rounded corners. Remove the titlebar itself, but
            // keep .resizable so this same window can remain key for F/Escape.
            // The original style and frame are restored by the snapshot.
            if window.styleMask != [.resizable]{
                window.styleMask=[.resizable]
            }
            markPhase("style", &phaseStart)
            if window.hasShadow{window.hasShadow=false}
            if window.backgroundColor != .black{window.backgroundColor = .black}
            if window.level != .normal{window.level = .normal}
            let options:NSApplication.PresentationOptions=hideSystemChrome ? [.hideDock,.hideMenuBar]:[.autoHideDock,.autoHideMenuBar]
            markPhase("windowAppearance", &phaseStart)
            if NSApp.isActive && NSApp.presentationOptions != options{NSApp.presentationOptions=options}
            markPhase("presentationOptions", &phaseStart)
        }else{
            window.styleMask.insert(.fullSizeContentView)
            NSApp.presentationOptions=[.autoHideDock,.autoHideMenuBar]
            window.level=NSWindow.Level(rawValue:NSWindow.Level.mainMenu.rawValue+1)
        }
        if window.styleMask.contains(.titled){
            window.titleVisibility = .hidden;window.titlebarAppearsTransparent=true
            window.titlebarSeparatorStyle = .none
        }
        if window.isMovable{window.isMovable=false}
        for type in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton]{
            if let button=window.standardWindowButton(type),!button.isHidden{button.isHidden=true}
        }
        window.ompSyncUtilityLevels()
        markPhase("windowChrome", &phaseStart)
        // Let AppKit coalesce layout and display on its normal update cycle.
        // The geometry and fullscreen state still change in this transaction.
        transitionFrame(target,in:window,animated:animated)
        markPhase("frame", &phaseStart)
        if NSApp.isActive && (!window.isKeyWindow || !window.isVisible){window.makeKeyAndOrderFront(nil)}
        if !frameChanged{window.contentView?.needsLayout=true}
        markPhase("layoutAndFocus", &phaseStart)
    }
    func restore(animated:Bool=false,isolateContent:Bool=false){
        guard let window else{
            if NSApp.isActive && NSApp.presentationOptions != presentation{NSApp.presentationOptions=presentation}
            return
        }
        let preserveKey=NSApp.isActive && (window.isKeyWindow || NSApp.keyWindow==nil)
        let preserveMain=NSApp.isActive && (window.isMainWindow || (wasMainWindow && NSApp.mainWindow==nil))
        recordRestoreFocus("beforeRestore",window)
        var phaseStart=ProcessInfo.processInfo.systemUptime
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration=0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frameChanged=window.frame != frame
        if window.level != level{window.level=level}
        window.ompSyncUtilityLevels()
        if window.collectionBehavior != behavior{window.collectionBehavior=behavior}
        markPhase("windowLevel", &phaseStart)
        var finishGeometryIsolation=isolateContent ? beginMusicGeometryIsolation(entering:false):nil
        defer{finishGeometryIsolation?()}
        phaseStart=ProcessInfo.processInfo.systemUptime
        changeStyle(style,in:window,isolate:isolateContent && finishGeometryIsolation==nil)
        recordRestoreFocus("afterStyle",window)
        phaseStart=ProcessInfo.processInfo.systemUptime
        if window.titleVisibility != titleVisibility{window.titleVisibility=titleVisibility}
        if window.titlebarAppearsTransparent != titlebarTransparent{window.titlebarAppearsTransparent=titlebarTransparent}
        restoreTitlebarSeparator(window)
        if window.isMovable != movable{window.isMovable=movable}
        if window.hasShadow != shadow{window.hasShadow=shadow}
        if window.backgroundColor != backgroundColor{window.backgroundColor=backgroundColor}
        for (index,type) in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].enumerated(){
            if let button=window.standardWindowButton(type),button.isHidden != buttonsHidden[index]{button.isHidden=buttonsHidden[index]}
        }
        markPhase("windowChrome", &phaseStart)
        transitionFrame(frame,in:window,animated:animated)
        markPhase("frame", &phaseStart)
        if let finish=finishGeometryIsolation{
            finish();finishGeometryIsolation=nil
            phaseStart=ProcessInfo.processInfo.systemUptime
        }
        if !frameChanged{window.contentView?.needsLayout=true}
        func restoreWindowOwnershipIfNeeded(){
            guard NSApp.isActive,window.isVisible,!window.isMiniaturized,
                  NSApp.modalWindow==nil,window.ompBlockingModalChild==nil,
                  NSApp.keyWindow==nil || NSApp.keyWindow === window else{return}
            // Restore the former main-window role without replacing another
            // main/key window or activating an inactive application.
            if preserveMain && window.canBecomeMain && NSApp.mainWindow==nil{
                window.makeMain()
            }
            if preserveKey && window.canBecomeKey && NSApp.keyWindow==nil{
                window.makeKeyAndOrderFront(nil)
            }
        }
        recordRestoreFocus("afterFrame",window)
        restoreWindowOwnershipIfNeeded()
        recordRestoreFocus("afterOwnership",window)
        markPhase("layoutAndFocus", &phaseStart)
        // Complete the window transaction before releasing system chrome.
        // Keep the restored window eligible for focus while presentation changes.
        finishWindowTransaction()
        recordRestoreFocus("afterTransaction",window)
        phaseStart=ProcessInfo.processInfo.systemUptime
        if NSApp.isActive && NSApp.presentationOptions != presentation{NSApp.presentationOptions=presentation}
        markPhase("presentationOptions", &phaseStart)
        recordRestoreFocus("afterPresentation",window)
        restoreWindowOwnershipIfNeeded()
        recordRestoreFocus("afterFinalOwnership",window)
        markPhase("restoreKeyAfterPresentation", &phaseStart)
    }
}
struct OMPLayoutTestWindow: NSViewRepresentable {
    final class ResizeView:NSView {
        private var resized=false
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            guard !resized,let window,OMPLaunchFlags.layoutReport != nil else{return}
            resized=true
            DispatchQueue.main.async{[weak window] in window?.setContentSize(NSSize(width:840,height:560));window?.center()}
        }
    }
    func makeNSView(context:Context)->ResizeView{ResizeView(frame:.zero)}
    func updateNSView(_ nsView:ResizeView,context:Context){}
}

enum OMPSleepAction: String, CaseIterable {
    case stop, display, shutdown
}
final class OMPDisplayAssertion {
    private let type: CFString
    private let name: CFString
    init(type: CFString = kIOPMAssertionTypeNoDisplaySleep as CFString, name: CFString = "Open Media Player visual playback" as CFString) {self.type=type;self.name=name}
    private var id: IOPMAssertionID = 0
    var active: Bool { id != 0 }
    func update(_ enabled: Bool) {
        if enabled && !active {
            var token: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), name, &token) == kIOReturnSuccess { id = token }
        } else if !enabled && active {
            if IOPMAssertionRelease(id) == kIOReturnSuccess { id = 0 }
        }
    }
    deinit { if active { IOPMAssertionRelease(id) } }
}
final class OMPConsentToggle:NSObject{
    weak var accept:NSButton?
    @objc func changed(_ sender:NSButton){accept?.isEnabled=sender.state == .on}
}
// One shared viewport for the Mac canvas and the independent TV window.
