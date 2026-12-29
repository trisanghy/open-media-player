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


// A child panel is a real visible modal surface, not a synthetic sheet flag.
// Keep the original sheet path available for comparison and rollback.
final class OMPSettingsPanelWindow:NSPanel{
    // Logical owner for routing and diagnostics; also used for foreground ordering.
    weak var independentOwner:NSWindow?
    override var canBecomeKey:Bool{true}
}
// Explicit foreground requests are one-shot. No reparenting, timer or level
// polling: preserve the independent, user-confirmed smooth hosting path.
extension NSWindow{
    func ompRaiseUtility(_ id:String){
        guard NSApp.modalWindow==nil else{return}
        let target=NSApp.windows.first{window in
            if id=="settings",let panel=window as? OMPSettingsPanelWindow{return panel.independentOwner === self && panel.isVisible}
            if let panel=window as? OMPMovableDialogWindow{return panel.independentOwner === self && panel.dialogID==id && panel.isVisible}
            return false
        }
        if let target{target.ompPresentInForeground(owner:self)}
    }
    func ompPresentInForeground(owner:NSWindow){
        if level != owner.level{level=owner.level}
        if !NSApp.isActive,owner.isVisible{NSApp.activate(ignoringOtherApps:true)}
        makeKeyAndOrderFront(nil)
    }
}
// Legacy modal child-panel engine may still need level synchronization.
extension NSWindow{
    func ompSyncUtilityLevels(){
        for child in childWindows ?? [] where child is OMPSettingsPanelWindow || child is OMPMovableDialogWindow{
            if child.level != level{child.level=level}
            child.ompSyncUtilityLevels()
        }
    }
}
// Dialog positions are local to each window and restored in screen coordinates.
enum OMPPopupWindowPosition{
    private static func key(_ id:String)->String{"media.window.position.v1."+id}
    static func restored(_ id:String,size:NSSize,fallback:NSPoint,screen:NSScreen?)->NSPoint{
        let values=UserDefaults.standard.array(forKey:key(id)) as? [Double]
        let saved=values.flatMap{v -> NSPoint? in
            guard v.count==2,v[0].isFinite,v[1].isFinite else{return nil}
            return NSPoint(x:v[0],y:v[1])
        }
        let point=OMPLaunchFlags.ci || OMPBenchmark.active ? fallback:(saved ?? fallback)
        let proposed=NSRect(origin:point,size:size)
        let target=NSScreen.screens.max{a,b in
            let x=a.visibleFrame.intersection(proposed),y=b.visibleFrame.intersection(proposed)
            return (x.isNull ? 0:x.width*x.height)<(y.isNull ? 0:y.width*y.height)
        }
        let work=(target.flatMap{$0.visibleFrame.intersects(proposed) ? $0:nil} ?? screen ?? NSScreen.main)?.visibleFrame
        guard let work else{return point}
        return NSPoint(x:min(max(point.x,work.minX),max(work.minX,work.maxX-size.width)),
                       y:min(max(point.y,work.minY),max(work.minY,work.maxY-size.height)))
    }
    private static var mainPositionWork:DispatchWorkItem?
    static func saveMainWhenSettled(_ window:NSWindow){
        guard !OMPLaunchFlags.ci,!OMPBenchmark.active else{return}
        mainPositionWork?.cancel()
        let task=DispatchWorkItem{[weak window] in
            guard let window,window.isVisible,window.isMovable,!window.styleMask.contains(.fullScreen) else{return}
            save(window,id:"main")
        }
        mainPositionWork=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:task)
    }
    static func save(_ window:NSWindow,id:String){
        guard !OMPLaunchFlags.ci,!OMPBenchmark.active,window.frame.origin.x.isFinite,window.frame.origin.y.isFinite else{return}
        UserDefaults.standard.set([Double(window.frame.origin.x),Double(window.frame.origin.y)],forKey:key(id))
    }
}
struct OMPSettingsTitleDrag:NSViewRepresentable{
    final class Surface:NSView{
        override var mouseDownCanMoveWindow:Bool{false}
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        override func mouseDown(with event:NSEvent){
            guard let window,window is OMPSettingsPanelWindow || window is OMPMovableDialogWindow else{return}
            window.performDrag(with:event)
            if window is OMPSettingsPanelWindow{OMPPopupWindowPosition.save(window,id:"settings")}
            else if let dialog=window as? OMPMovableDialogWindow{OMPPopupWindowPosition.save(window,id:dialog.dialogID)}
        }
    }
    func makeNSView(context:Context)->Surface{Surface(frame:.zero)}
    func updateNSView(_ view:Surface,context:Context){}
}
// Independent AppKit utility windows use the same opaque chrome and
// stable hosting surface as settings. Logical ownership preserves routing.
private final class OMPMovableDialogWindow:NSPanel{
    weak var independentOwner:NSWindow?
    var dialogID=""
    override var canBecomeKey:Bool{true}
}
private struct OMPMovableDialogAnchor:NSViewRepresentable{
    @Binding var presented:Bool
    let id:String
    let title:String
    let size:NSSize
    let refreshKey:[AnyHashable]?
    let onDismiss:()->Void
    let content:()->AnyView
    final class Coordinator:NSObject,NSWindowDelegate{
        weak var anchor:OMPSettingsNativeAnchorView?
        weak var owner:NSWindow?
        var panel:OMPMovableDialogWindow?
        var root:OMPIndependentSettingsContent?
        var binding:Binding<Bool>?
        var content:(()->AnyView)?
        var onDismiss:()->Void={}
        var id="",title=""
        var refreshKey:[AnyHashable]?
        var mountedKey:[AnyHashable]?
        var size=NSSize.zero
        var queued=false,active=true
        var monitor:Any?
        var moveObserver:AnyCancellable?
        var closeObserver:AnyCancellable?
        var retryObserver:AnyCancellable?
        private var lastMoveAt:TimeInterval = -.infinity
        private var lastRefreshAt:TimeInterval = -.infinity
        private func applyTheme(_ panel:NSWindow){
            let theme=UserDefaults.standard.string(forKey:"media.theme") ?? "Graphite Purple"
            panel.appearance=NSAppearance(named:theme=="Light Minimal" ? .aqua:.darkAqua)
            let background=NSColor(OMPMusicPalette(theme:theme).dark)
            if panel.backgroundColor != background{panel.backgroundColor=background}
        }
        func schedule(after delay:TimeInterval=0){
            guard active,!queued else{return}
            queued=true
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
                guard let self else{return}
                self.queued=false;self.reconcile()
            }
        }
        func reconcile(){
            guard active,let binding else{return}
            guard binding.wrappedValue else{dismiss(notify:true);return}
            guard let owner=anchor?.window,let content else{return}
            if let panel,let root{
                if panel.title != title{panel.title=title}
                if refreshKey==nil || mountedKey != refreshKey{
                    // Avoid replacing the hosting tree while AppKit is dragging.
                    // Do not advance mountedKey until the newest content is installed.
                    let now=ProcessInfo.processInfo.systemUptime
                    let dragRemaining=0.12-(now-lastMoveAt)
                    // Unkeyed legacy dialogs capture value state from PlayerView.
                    // Coalesce their refreshes without starving real control updates.
                    let refreshRemaining=refreshKey==nil ? 0.25-(now-lastRefreshAt):0
                    let remaining=max(dragRemaining,refreshRemaining)
                    if remaining>0{schedule(after:remaining);return}
                    mountedKey=refreshKey
                    lastRefreshAt=now
                    applyTheme(panel)
                    root.refresh(content())
                }
                return
            }
            if owner.attachedSheet != nil || NSApp.modalWindow != nil{
                if retryObserver==nil{
                    retryObserver=NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification,object:owner)
                        .merge(with:NotificationCenter.default.publisher(for:NSWindow.didEndSheetNotification,object:owner))
                        .merge(with:NotificationCenter.default.publisher(for:Notification.Name("OMPUtilityPanelDidClose"),object:owner))
                        .sink{[weak self] _ in self?.schedule()}
                }
                return
            }
            retryObserver=nil
            let root=OMPIndependentSettingsContent(content())
            let host=OMPIndependentSettingsHosting(rootView:OMPIndependentSettingsRoot(model:root))
            if #available(macOS 13.0,*){host.sizingOptions=[]}
            let work=(owner.screen ?? NSScreen.main)?.visibleFrame.size ?? size
            let bounds=NSSize(width:min(size.width,max(1,work.width-24)),height:min(size.height,max(1,work.height-56)))
            let panel=OMPMovableDialogWindow(contentRect:NSRect(origin:.zero,size:bounds),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
            panel.independentOwner=owner;panel.dialogID=id;panel.delegate=self
            panel.title=title;panel.titleVisibility = .hidden;panel.isReleasedWhenClosed=false
            panel.isOpaque=true;applyTheme(panel)
            panel.isMovable=true;panel.isMovableByWindowBackground=id != "song-editor"
            panel.hidesOnDeactivate=false;panel.isFloatingPanel=false
            panel.becomesKeyOnlyIfNeeded=false;panel.isRestorable=false
            panel.titlebarAppearsTransparent=true;panel.titlebarSeparatorStyle = .none
            panel.animationBehavior = .none
            panel.collectionBehavior.insert(.fullScreenAuxiliary)
            panel.standardWindowButton(.closeButton)?.isHidden=true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden=true
            panel.standardWindowButton(.zoomButton)?.isHidden=true
            panel.contentView=host
            panel.setContentSize(bounds)
            let fallback=NSPoint(x:owner.frame.midX-panel.frame.width/2,y:owner.frame.midY-panel.frame.height/2)
            panel.setFrameOrigin(OMPPopupWindowPosition.restored(id,size:panel.frame.size,fallback:fallback,screen:owner.screen))
            self.owner=owner;self.panel=panel;self.root=root
            lastMoveAt = -.infinity
            lastRefreshAt=ProcessInfo.processInfo.systemUptime
            moveObserver=NotificationCenter.default.publisher(for:NSWindow.didMoveNotification,object:panel).sink{[weak self] _ in
                self?.lastMoveAt=ProcessInfo.processInfo.systemUptime
            }
            closeObserver=NotificationCenter.default.publisher(for:NSWindow.willCloseNotification,object:owner).sink{[weak self] _ in
                guard let self else{return}
                self.binding?.wrappedValue=false
                self.dismiss(notify:true)
            }
            // This utility is not a modal sheet. Do not intercept the
            // player's mouse-up, drag, key-up or scroll sequences. Swallowing
            // only the end of a sequence leaves controls in a stuck state.
            // AppKit routes real modal sheets and the panel's own events.
            mountedKey=refreshKey
            // Independent native panel, like the known-smooth Settings host.
            // Match the initial level for floating owners without child attachment
            // or continuous level synchronization while the panel is visible.
            panel.ompPresentInForeground(owner:owner)
        }
        func windowShouldClose(_ sender:NSWindow)->Bool{
            guard sender === panel else{return true}
            binding?.wrappedValue=false
            schedule()
            return false
        }
        func dismiss(notify:Bool){
            retryObserver=nil
            guard let panel else{return}
            OMPPopupWindowPosition.save(panel,id:id)
            if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
            moveObserver=nil;closeObserver=nil
            let parent=owner
            self.panel=nil;owner=nil;mountedKey=nil;root=nil
            panel.delegate=nil;panel.independentOwner=nil
            panel.orderOut(nil)
            panel.contentView=nil
            panel.close()
            if parent?.isVisible==true && NSApp.isActive{parent?.makeKey()}
            if notify{onDismiss()}
            if let parent{NotificationCenter.default.post(name:Notification.Name("OMPUtilityPanelDidClose"),object:parent)}
        }
        func stop(){
            active=false;dismiss(notify:false)
            anchor?.moved=nil;anchor=nil;binding=nil;content=nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPSettingsNativeAnchorView{
        let view=OMPSettingsNativeAnchorView(frame:.zero)
        let c=context.coordinator;c.anchor=view
        view.moved={[weak c] in c?.schedule()}
        updateNSView(view,context:context)
        return view
    }
    func updateNSView(_ view:OMPSettingsNativeAnchorView,context:Context){
        let c=context.coordinator;c.binding=$presented;c.id=id;c.title=title;c.size=size;c.onDismiss=onDismiss
        let locale=context.environment.locale
        c.content={AnyView(content()
            .ignoresSafeArea(.container,edges:.top)
            .environment(\.locale,locale).environment(\.ompOpaqueDialog,true))}
        c.refreshKey=refreshKey
        if presented{if c.panel==nil || refreshKey==nil || c.mountedKey != refreshKey{c.schedule()}}
        else if c.panel != nil{c.schedule()}
    }
    static func dismantleNSView(_ view:OMPSettingsNativeAnchorView,coordinator:Coordinator){coordinator.stop()}
}
extension View{
    func ompMovablePanel<Dialog:View>(isPresented:Binding<Bool>,id:String,title:String,width:CGFloat,height:CGFloat,refreshKey:[AnyHashable]?=nil,onDismiss:@escaping ()->Void={},@ViewBuilder content:@escaping ()->Dialog)->some View{
        background(alignment:.topLeading){
            OMPMovableDialogAnchor(presented:isPresented,id:id,title:title,size:NSSize(width:width,height:height),refreshKey:refreshKey,onDismiss:onDismiss,content:{AnyView(content())})
                .frame(width:0,height:0).accessibilityHidden(true)
        }
    }
}
extension NSWindow{
    var ompSettingsPanel:NSWindow?{
        childWindows?.first{ $0 is OMPSettingsPanelWindow && $0.isVisible } ??
        NSApp.windows.first{window in
            guard let panel=window as? OMPSettingsPanelWindow else{return false}
            return panel.independentOwner === self && panel.isVisible
        }
    }
    // Actual modal input barrier only. Independent utility windows retain
    // logical ownership for positioning/diagnostics, never for input gating.
    var ompBlockingModalChild:NSWindow?{
        attachedSheet ?? childWindows?.first{window in
            window.isVisible && (window is OMPSettingsPanelWindow || window is OMPMovableDialogWindow)
        }
    }
    var ompModalChild:NSWindow?{
        attachedSheet ?? ompSettingsPanel ?? NSApp.windows.first{window in
            guard let panel=window as? OMPMovableDialogWindow else{return false}
            return panel.independentOwner === self && panel.isVisible
        }
    }
    var ompModalParent:NSWindow?{
        sheetParent ?? (self as? OMPSettingsPanelWindow)?.independentOwner ??
            (self as? OMPMovableDialogWindow)?.independentOwner ??
            ((self is OMPSettingsPanelWindow || self is OMPMovableDialogWindow) ? parent:nil)
    }
}
// Shared dismissal for native OMP sheets (including theme/a11y and nested dialogs).
// Only intercept clicks on its own dimmed parent, never on another app,
// the sheet's controls, a separate picker or a nested modal window.
private struct OMPSheetDismissMonitor:NSViewRepresentable{
    @Binding var isPresented:Bool
    var shortcutRecording:Bool=false
    var dismissalBlocked:Bool=false
    final class Coordinator{
        weak var anchor:NSView?
        var monitor:Any?
        var isPresented:()->Bool={false}
        var shortcutRecording=false
        var dismissalBlocked=false
        var dismiss:()->Void={}
        var closing=false
        func stop(){
            if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
        }
        deinit{stop()}
        func handle(_ event:NSEvent)->NSEvent?{
            guard isPresented(),!dismissalBlocked,NSApp.isActive,
                  let sheet=anchor?.window,let parent=sheet.ompModalParent,
                  sheet.isVisible,sheet.ompBlockingModalChild==nil,
                  NSApp.modalWindow==nil || NSApp.modalWindow === sheet else{return event}
            let independent=(sheet as? OMPSettingsPanelWindow)?.independentOwner != nil ||
                (sheet as? OMPMovableDialogWindow)?.independentOwner != nil
            // An independent panel may only dismiss itself via Escape while
            // it owns the keyboard. Never consume clicks on the main player.
            if independent{
                guard event.type == .keyDown,NSApp.keyWindow === sheet,
                      event.window === sheet || event.window==nil else{return event}
            }else if parent.ompBlockingModalChild !== sheet{return event}
            if event.type == .keyDown{
                guard !shortcutRecording,event.keyCode==53,
                      event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
                      NSApp.keyWindow === sheet || NSApp.keyWindow === parent,
                      event.window === sheet || event.window === parent || event.window==nil else{return event}
            }else{
                // Independent settings behaves like OCP: a click on the
                // player is not a modal dismissal and is not consumed.
                if (sheet as? OMPSettingsPanelWindow)?.independentOwner != nil{return event}
                guard event.window === parent else{return event}
                let point=parent.convertPoint(toScreen:event.locationInWindow)
                guard parent.frame.contains(point),!sheet.frame.contains(point) else{return event}
            }
            // Consume the triggering event before closing so the underlying
            // player never activates a button or exits fullscreen on this click/key.
            if !closing{
                closing=true
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.isPresented(),!self.dismissalBlocked else{return}
                    self.dismiss()
                }
            }
            return nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->NSView{
        let view=NSView(frame:.zero),coordinator=context.coordinator
        coordinator.anchor=view
        updateNSView(view,context:context)
        coordinator.monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown]){[weak coordinator] event in
            guard let coordinator else{return event}
            return coordinator.handle(event)
        }
        return view
    }
    func updateNSView(_ view:NSView,context:Context){
        let presented=$isPresented
        let coordinator=context.coordinator
        coordinator.isPresented={presented.wrappedValue}
        coordinator.dismiss={presented.wrappedValue=false}
        coordinator.shortcutRecording=shortcutRecording
        coordinator.dismissalBlocked=dismissalBlocked
        if !isPresented || dismissalBlocked{coordinator.closing=false}
    }
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator){
        coordinator.stop()
        coordinator.anchor=nil
    }
}
extension View{
    func ompDismissibleSheet(_ presented:Binding<Bool>,shortcutRecording:Bool=false,blocked:Bool=false)->some View{
        buttonStyle(OMPSidebarActionStyle()).background(OMPSheetDismissMonitor(isPresented:presented,shortcutRecording:shortcutRecording,dismissalBlocked:blocked).frame(width:0,height:0))
    }
}

private struct OMPSettingsToggleLabel:View,Equatable{
    let title:String
    let detail:String
    var body:some View{
        VStack(alignment:.leading,spacing:4){
            Text(title).font(.system(size:13,weight:.medium))
            if !detail.isEmpty{
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
struct OMPSettingsToggleRow:View{
    let title:String
    let detail:String
    let value:Binding<Bool>
    var body:some View{
        HStack(alignment:.center,spacing:14){
            OMPSettingsToggleLabel(title:title,detail:detail).equatable()
            Spacer(minLength:8)
            Toggle("",isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(.vertical,8)
    }
}
struct OMPSettingsControlRow:View{
    let title:String
    let control:AnyView
    var body:some View{
        HStack(alignment:.center,spacing:12){
            Text(title).font(.system(size:13,weight:.medium)).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:8)
            control
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
    }
}
private struct OMPSidebarNavLabel:View,Equatable{
    let text:String
    let symbol:String
    let selected:Bool
    let hovered:Bool
    let accent:Color
    let reduceMotion:Bool
    var body:some View{
        Label(text,systemImage:symbol)
            .lineLimit(1)
            .padding(.horizontal,8).frame(maxWidth:.infinity,minHeight:36,alignment:.leading)
            .background(selected ? accent.opacity(0.19):(hovered ? accent.opacity(0.09):Color.clear),in:RoundedRectangle(cornerRadius:8))
            .animation(reduceMotion ? nil:.easeOut(duration:0.16),value:selected)
            .animation(reduceMotion ? nil:.easeOut(duration:0.12),value:hovered)
            .contentShape(Rectangle())
    }
}
// Hover only changes one sidebar row, never the library/player hierarchy.
// Keep actions in the parent closure so they still use the live context.
struct OMPSidebarNavButton:View{
    let text:String
    let symbol:String
    let selected:Bool
    let accent:Color
    let reduceMotion:Bool
    let effectsEnabled:Bool
    let action:()->Void
    @OMPState private var hovered=false
    var body:some View{
        Button(action:action){
            OMPSidebarNavLabel(text:text,symbol:symbol,selected:selected,
                hovered:hovered,accent:accent,reduceMotion:reduceMotion).equatable()
        }
        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
        .onHover{inside in if hovered != inside{hovered=inside}}
    }
}
// Present the native settings sheet from its own observed state. The
// large PlayerView need not invalidate its library/player for a modal toggle.
// Diagnostic-only timings inside the same scored window. No prewarming,
 // extra waits or shifted work outside the action's sampling interval.
enum OMPSettingsNativePhases{
    private static var active=false
    private static var values:[String:Double]=[:]
    static func begin(){values.removeAll(keepingCapacity:true);active=true}
    static func clock()->Double{active ? ProcessInfo.processInfo.systemUptime:0}
    static func mark(_ key:String,_ start:Double){
        guard active,start>0 else{return}
        values[key,default:0]+=(ProcessInfo.processInfo.systemUptime-start)*1000
    }
    static func finish()->[String:Double]{active=false;return values}
}
final class OMPSettingsPresentation:ObservableObject{
    @Published var presented=OMPLaunchFlags.ci && ProcessInfo.processInfo.environment["OMP_CAPTURE_SETTINGS"] == "1"
}
// Keep the existing SwiftUI attachment path as a local diagnostic fallback.
private struct OMPLegacySettingsSheetAnchor:View{
    @ObservedObject var presentation:OMPSettingsPresentation
    let onOpen:()->Void
    let sheet:(Binding<Bool>)->AnyView
    var body:some View{
        Color.clear.frame(width:0,height:0)
            .accessibilityHidden(true)
            .sheet(isPresented:$presentation.presented){sheet($presentation.presented)}
            .onChange(of:presentation.presented){shown in if shown{onOpen()}}
    }
}
// Native modal ownership is independent of the PlayerView layout. Reuse the
// hosting controller and sheet window, but unmount controls after dismissal
// so shortcut recording, page tasks and other onDisappear cleanup still run.
private final class OMPSettingsNativeAnchorView:NSView{
    var moved:(()->Void)?
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();moved?()}
}
private struct OMPNativeSettingsSheetAnchor:NSViewRepresentable{
    @ObservedObject var presentation:OMPSettingsPresentation
    let refreshKey:[AnyHashable]
    let onOpen:()->Void
    let sheet:(Binding<Bool>)->AnyView
    final class Coordinator{
        // Native child-panel candidate; env override keeps exact sheet path.
        private let usePanel=ProcessInfo.processInfo.environment["OMP_SETTINGS_ENGINE"] != "sheet" &&
            !UserDefaults.standard.bool(forKey:"media.settings.useNativeSheet")
        // Test attaching the lightweight empty host first. AppKit can force
        // layout while ordering/attaching a window; avoid a live settings
        // graph in that transaction. Retain the original order for A/B.
        private let mountAfterAttach=false
        weak var anchor:OMPSettingsNativeAnchorView?
        weak var parent:NSWindow?
        var presentation:OMPSettingsPresentation?
        var onOpen:(()->Void)?
        var content:((Binding<Bool>)->AnyView)?
        var controller:NSHostingController<AnyView>?
        var window:NSWindow?
        var queued=false
        var ending=false
        var active=true
        var sheetObserver:AnyCancellable?
        var panelMonitor:Any?
        var dimView:NSView?
        var ownerCloseObserver:AnyCancellable?
        var panelMoveObserver:AnyCancellable?
        var panelAnimationGeneration=0
        var refreshKey:[AnyHashable]=[]
        var mountedKey:[AnyHashable]?
        private var lastMoveAt:TimeInterval = -.infinity
        func schedule(after delay:TimeInterval=0){
            guard active,!queued else{return}
            queued=true
            DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
                guard let self else{return}
                self.queued=false;self.reconcile()
            }
        }
        func reconcile(){
            guard active,let model=presentation else{return}
            if ending{return}
            if !model.presented{
                if usePanel,let window,let parent,window.parent === parent{
                    closePanel(window,owner:parent,animated:true)
                    return
                }
                if usePanel,window==nil,anchor?.window != nil{
                    let host=NSHostingController(rootView:AnyView(EmptyView()))
                    if #available(macOS 13.0,*){host.sizingOptions=[]}
                    if #available(macOS 14.0,*){host.safeAreaRegions=[]}
                    let panel=makePanel()
                    panel.contentViewController=host
                    preparePanelGeometry(panel)
                    controller=host;window=panel
                }
                if let window,let parent,parent.attachedSheet === window{
                    ending=true
                    let phase=OMPSettingsNativePhases.clock()
                    parent.endSheet(window)
                    OMPSettingsNativePhases.mark("endSheet",phase)
                }
                return
            }
            guard let owner=anchor?.window,let content else{return}
            if let window,let parent,(parent.attachedSheet === window || (usePanel && window.parent === parent && window.isVisible)){
                guard mountedKey != refreshKey else{return}
                // Retain the current host during native dragging. Real preference
                // changes are reconciled when movement settles.
                let remaining=0.12-(ProcessInfo.processInfo.systemUptime-lastMoveAt)
                if remaining>0{schedule(after:remaining);return}
                mountedKey=refreshKey
                let phase=OMPSettingsNativePhases.clock()
                controller?.rootView=content(binding(model))
                OMPSettingsNativePhases.mark("refreshAttachedRoot",phase)
                return
            }
            // Another native sheet is still closing. Wait for its actual end
            // rather than replacing it or attaching a second modal.
            if owner.attachedSheet != nil{
                if sheetObserver==nil{
                    sheetObserver=NotificationCenter.default.publisher(for:NSWindow.didEndSheetNotification,object:owner)
                        .sink{[weak self] _ in self?.schedule()}
                }
                return
            }
            sheetObserver=nil
            // Repair geometry while the retained host is empty, before
            // installing a live settings tree. Never resize the active graph
            // using a titlebar-derived rect in a full-size content window.
            if usePanel,let window{preparePanelGeometry(window)}
            let rootPhase=OMPSettingsNativePhases.clock()
            let root=content(binding(model))
            mountedKey=refreshKey
            OMPSettingsNativePhases.mark("makeRoot",rootPhase)
            let attachEmpty=usePanel && mountAfterAttach
            let host:NSHostingController<AnyView>
            let modal:NSWindow
            if let controller,let window{
                host=controller;modal=window
                let phase=OMPSettingsNativePhases.clock()
                if !attachEmpty{
                    host.rootView=root
                    OMPSettingsNativePhases.mark("reuseHostingRoot",phase)
                }
            }else{
                let phase=OMPSettingsNativePhases.clock()
                host=NSHostingController(rootView:attachEmpty ? AnyView(EmptyView()):root)
                if #available(macOS 13.0,*){host.sizingOptions=[]}
                // The full-size child panel already owns its chrome. Remove
                // the hosting safe-area adjustment, not the header padding.
                if #available(macOS 14.0,*),usePanel{host.safeAreaRegions=[]}
                modal=usePanel ? makePanel():NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:500),
                               styleMask:[.titled],backing:.buffered,defer:false)
                modal.titleVisibility = .hidden
                modal.titlebarAppearsTransparent=true
                modal.isReleasedWhenClosed=false
                modal.contentViewController=host
                if usePanel{preparePanelGeometry(modal)}
                controller=host;window=modal
                OMPSettingsNativePhases.mark("createHostingWindow",phase)
            }
            // A retained window already has the fixed content geometry.
            // Avoid asking AppKit to negotiate it again on every reopen.
            let targetSize=NSSize(width:760,height:500)
            if !usePanel && modal.contentRect(forFrameRect:modal.frame).size != targetSize{
                let phase=OMPSettingsNativePhases.clock()
                modal.setContentSize(targetSize)
                OMPSettingsNativePhases.mark("contentSize",phase)
            }
            parent=owner
            if usePanel{
                openPanel(modal,owner:owner,model:model,mountRoot:attachEmpty ? root:nil)
                let openPhase=OMPSettingsNativePhases.clock()
                onOpen?()
                OMPSettingsNativePhases.mark("panelOnOpen",openPhase)
                return
            }
            let attachPhase=OMPSettingsNativePhases.clock()
            owner.beginSheet(modal){[weak self,weak modal] _ in
                guard let self else{return}
                modal?.orderOut(nil)
                let requestedClose=self.ending
                self.ending=false;self.parent=nil
                // Preserve a new open request arriving during dismissal.
                if !requestedClose,self.presentation?.presented==true{self.presentation?.presented=false}
                let phase=OMPSettingsNativePhases.clock()
                self.controller?.rootView=AnyView(EmptyView())
                OMPSettingsNativePhases.mark("unmountRoot",phase)
                self.schedule()
            }
            OMPSettingsNativePhases.mark("beginSheet",attachPhase)
            onOpen?()
        }
        private func preparePanelGeometry(_ panel:NSWindow){
            // fullSizeContentView extends through the title bar, so compare
            // actual host bounds, not the decorated-window content rect.
            let target=NSSize(width:760,height:500)
            let actual=panel.contentView?.bounds.size ?? panel.frame.size
            guard abs(actual.width-target.width)>0.5 || abs(actual.height-target.height)>0.5 else{return}
            let phase=OMPSettingsNativePhases.clock()
            var frame=panel.frame
            frame.size.width=max(1,frame.width+target.width-actual.width)
            frame.size.height=max(1,frame.height+target.height-actual.height)
            panel.setFrame(frame,display:false,animate:false)
            OMPSettingsNativePhases.mark("preparePanelGeometry",phase)
        }
        private func makePanel()->NSPanel{
            let panel=OMPSettingsPanelWindow(contentRect:NSRect(x:0,y:0,width:760,height:500),
                styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
            panel.titleVisibility = .hidden
            panel.isMovable=true
            panel.isMovableByWindowBackground=false
            panel.titlebarAppearsTransparent=true
            panel.titlebarSeparatorStyle = .none
            panel.isReleasedWhenClosed=false
            panel.isFloatingPanel=false
            panel.hidesOnDeactivate=false
            panel.becomesKeyOnlyIfNeeded=false
            panel.isOpaque=false
            panel.backgroundColor = .clear
            panel.animationBehavior = .none // explicit async fade below
            return panel
        }
        private func openPanel(_ panel:NSWindow,owner:NSWindow,model:OMPSettingsPresentation,mountRoot:AnyView?){
            let phase=OMPSettingsNativePhases.clock()
            var stage=OMPSettingsNativePhases.clock()
            panelAnimationGeneration += 1
            let frame=owner.frame
            let target=NSPoint(x:frame.midX-panel.frame.width/2,y:frame.midY-panel.frame.height/2)
            panel.setFrameOrigin(OMPPopupWindowPosition.restored("settings",size:panel.frame.size,fallback:target,screen:owner.screen))
            lastMoveAt = -.infinity
            panelMoveObserver=NotificationCenter.default.publisher(for:NSWindow.didMoveNotification,object:panel).sink{[weak self] _ in
                self?.lastMoveAt=ProcessInfo.processInfo.systemUptime
            }
            panel.alphaValue=1
            OMPSettingsNativePhases.mark("panelPosition",stage)
            stage=OMPSettingsNativePhases.clock()
            OMPSettingsNativePhases.mark("panelDim",stage)
            stage=OMPSettingsNativePhases.clock()
            // Block interaction with the owner while its settings are visible.
            // Nested native dialogs and other app windows keep normal behavior.
            panelMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown,.leftMouseUp,.rightMouseUp,.otherMouseUp,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged,.scrollWheel,.magnify,.rotate,.swipe,.keyDown,.keyUp]){[weak self,weak owner,weak panel] event in
                guard let self,let owner,let panel,panel.isVisible,event.window === owner else{return event}
                if panel.attachedSheet != nil || NSApp.modalWindow != nil{return nil}
                if [.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type),!self.ending{
                    // Let the existing settings dismissal monitor decide
                    // whether a shortcut/nested dialog blocks dismissal.
                    return event
                }
                if event.type == .keyDown && event.keyCode==53{return event}
                return nil
            }
            ownerCloseObserver=NotificationCenter.default.publisher(for:NSWindow.willCloseNotification,object:owner)
                .sink{[weak self,weak model] _ in
                    model?.presented=false
                    self?.schedule()
                }
            OMPSettingsNativePhases.mark("panelGuards",stage)
            stage=OMPSettingsNativePhases.clock()
            owner.addChildWindow(panel,ordered:.above)
            OMPSettingsNativePhases.mark("panelAttachWindow",stage)
            if let mountRoot{
                stage=OMPSettingsNativePhases.clock()
                // The panel remains transparent, and its real settings
                // content is installed before making it key or fading in.
                // Do not defer work beyond the benchmark action window.
                controller?.rootView=mountRoot
                OMPSettingsNativePhases.mark("panelMountAfterAttach",stage)
            }
            stage=OMPSettingsNativePhases.clock()
            panel.makeKeyAndOrderFront(nil)
            OMPSettingsNativePhases.mark("panelKeyOrder",stage)
            let commitPhase=OMPSettingsNativePhases.clock()
            OMPSettingsNativePhases.mark("panelTransactionCommit",commitPhase)
            // Retain the historical aggregate; these two phases are nested.
            OMPSettingsNativePhases.mark("panelMakeKey",stage)
            stage=OMPSettingsNativePhases.clock()
            OMPSettingsNativePhases.mark("panelFadeRequest",stage)
            // Preserve the historical aggregate for the entire transaction.
            OMPSettingsNativePhases.mark("attachChildPanel",phase)
        }
        private func removePanelGuards(){
            if let panelMonitor{NSEvent.removeMonitor(panelMonitor);self.panelMonitor=nil}
            ownerCloseObserver=nil;panelMoveObserver=nil
            dimView?.removeFromSuperview();dimView=nil
        }
        private func closePanel(_ panel:NSWindow,owner:NSWindow,animated:Bool){
            guard !ending else{return}
            OMPPopupWindowPosition.save(panel,id:"settings")
            ending=true
            panelAnimationGeneration += 1
            let generation=panelAnimationGeneration,phase=OMPSettingsNativePhases.clock()
            let finish:()->Void={[weak self,weak panel,weak owner] in
                guard let self,let panel,let owner,self.panelAnimationGeneration==generation else{return}
                owner.removeChildWindow(panel)
                panel.orderOut(nil)
                self.removePanelGuards()
                self.parent=nil;self.ending=false
                let unmount=OMPSettingsNativePhases.clock()
                self.controller?.rootView=AnyView(EmptyView())
                OMPSettingsNativePhases.mark("unmountRoot",unmount)
                if owner.isVisible && NSApp.isActive{owner.makeKey()}
                self.schedule()
            }
            finish()
            OMPSettingsNativePhases.mark("detachChildPanelRequest",phase)
        }
        private func binding(_ model:OMPSettingsPresentation)->Binding<Bool>{
            Binding(get:{model.presented},set:{if model.presented != $0{model.presented=$0}})
        }
        func stop(){
            active=false;sheetObserver=nil
            panelAnimationGeneration += 1
            removePanelGuards()
            if let parent,let window,usePanel,window.parent === parent{
                OMPPopupWindowPosition.save(window,id:"settings")
                parent.removeChildWindow(window)
            }
            if let parent,let window,parent.attachedSheet === window{ending=true;parent.endSheet(window)}
            window?.orderOut(nil)
            controller?.rootView=AnyView(EmptyView())
            anchor?.moved=nil;anchor=nil;parent=nil;content=nil;onOpen=nil;presentation=nil
            window=nil;controller=nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPSettingsNativeAnchorView{
        let view=OMPSettingsNativeAnchorView(frame:.zero),coordinator=context.coordinator
        coordinator.anchor=view
        view.moved={[weak coordinator] in coordinator?.schedule()}
        updateNSView(view,context:context)
        return view
    }
    func updateNSView(_ view:OMPSettingsNativeAnchorView,context:Context){
        let coordinator=context.coordinator
        coordinator.presentation=presentation;coordinator.onOpen=onOpen;coordinator.content=sheet;coordinator.refreshKey=refreshKey
        // No hidden page reconstruction, even during frequent playback updates.
        if presentation.presented{
            if coordinator.parent==nil || coordinator.mountedKey != refreshKey{coordinator.schedule()}
        }else if coordinator.parent != nil || coordinator.window==nil{coordinator.schedule()}
    }
    static func dismantleNSView(_ view:OMPSettingsNativeAnchorView,coordinator:Coordinator){coordinator.stop()}
}
// OCP-style independent utility presentation. AppKit owns ordering, window
// dragging and chrome; no child attachment, live dimmer, modal event guard,
// geometry reconciliation or hosting-controller root replacement.
private final class OMPIndependentSettingsContent:ObservableObject{
    @Published private(set) var value:AnyView
    init(_ value:AnyView){self.value=value}
    func refresh(_ next:AnyView){value=next}
}
private struct OMPIndependentSettingsRoot:View{
    @ObservedObject var model:OMPIndependentSettingsContent
    var body:some View{model.value.disclosureGroupStyle(OMPFullRowDisclosureStyle())}
}
private final class OMPIndependentSettingsHosting:NSHostingView<OMPIndependentSettingsRoot>{
    override func layout(){
        let phase=OMPSettingsNativePhases.clock()
        defer{OMPSettingsNativePhases.mark("independentHostingLayout",phase)}
        super.layout()
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
}
private struct OMPIndependentSettingsAnchor:NSViewRepresentable{
    @ObservedObject var presentation:OMPSettingsPresentation
    let refreshKey:[AnyHashable]
    let onOpen:()->Void
    let sheet:(Binding<Bool>)->AnyView
    final class Coordinator:NSObject,NSWindowDelegate{
        weak var anchor:OMPSettingsNativeAnchorView?
        var presentation:OMPSettingsPresentation?
        var content:((Binding<Bool>)->AnyView)?
        var onOpen:(()->Void)?
        var key:[AnyHashable]=[]
        var mountedKey:[AnyHashable]?
        var panel:OMPSettingsPanelWindow?
        // Retain only the empty, closed native shell. A new hosting view
        // and settings model are still created on every presentation.
        private var parkedPanel:OMPSettingsPanelWindow?
        private static let reusePanelShell=ProcessInfo.processInfo.environment["OMP_SETTINGS_REUSE_PANEL"] != "0"
        private static let mountAfterSizingEnabled=ProcessInfo.processInfo.environment["OMP_SETTINGS_MOUNT_AFTER_SIZING"] != "0"
        var root:OMPIndependentSettingsContent?
        var ownerClose:AnyCancellable?
        var queued=false,active=true
        func schedule(){
            guard active,!queued,let model=presentation else{return}
            // Anchor window moves can arrive while Settings is closed or unchanged.
            // In those cases reconcile would do nothing; do not enqueue a main turn.
            if model.presented{
                guard panel==nil || root==nil || mountedKey != key else{return}
            }else{guard panel != nil else{return}}
            queued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.queued=false
                self.reconcile()
            }
        }
        private func binding(_ model:OMPSettingsPresentation)->Binding<Bool>{
            Binding(get:{model.presented},set:{if model.presented != $0{model.presented=$0}})
        }
        private func applyTheme(_ panel:NSWindow){
            let theme=key.first?.base as? String ?? UserDefaults.standard.string(forKey:"media.theme") ?? "Graphite Purple"
            panel.appearance=NSAppearance(named:theme=="Light Minimal" ? .aqua:.darkAqua)
            let background=NSColor(OMPMusicPalette(theme:theme).dark)
            if panel.backgroundColor != background{panel.backgroundColor=background}
        }
        func reconcile(){
            guard active,let model=presentation else{return}
            guard model.presented else{close();return}
            guard let owner=anchor?.window,let content else{return}
            if let panel,let root{
                guard mountedKey != key else{return}
                let phase=OMPSettingsNativePhases.clock()
                mountedKey=key
                applyTheme(panel)
                root.refresh(content(binding(model)))
                OMPSettingsNativePhases.mark("refreshSettingsContent",phase)
                return
            }
            let phase=OMPSettingsNativePhases.clock()
            var step=phase
            let size=NSSize(width:760,height:500)
            let panel:OMPSettingsPanelWindow
            let mountAfterSizing=Self.mountAfterSizingEnabled
            if let parked=parkedPanel{
                parkedPanel=nil
                panel=parked
                OMPSettingsNativePhases.mark("reuseIndependentPanelShell",step)
            }else{
                panel=OMPSettingsPanelWindow(contentRect:NSRect(origin:.zero,size:size),
                    styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
                panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent=true
                panel.titlebarSeparatorStyle = .none
                panel.isReleasedWhenClosed=false
                panel.hidesOnDeactivate=false
                panel.isFloatingPanel=false
                panel.becomesKeyOnlyIfNeeded=false
                panel.isMovableByWindowBackground=true
                panel.isRestorable=false
                panel.animationBehavior = .none
                panel.collectionBehavior.insert(.fullScreenAuxiliary)
                panel.standardWindowButton(.closeButton)?.isHidden=true
                panel.standardWindowButton(.miniaturizeButton)?.isHidden=true
                panel.standardWindowButton(.zoomButton)?.isHidden=true
                // Opaque independent native window; the SwiftUI content draws the cached artwork.
                panel.isOpaque=true
            }
            panel.independentOwner=owner
            panel.delegate=self
            panel.title=I18n.text("Settings")
            applyTheme(panel)
            OMPSettingsNativePhases.mark("independentPanelChrome",step)
            step=OMPSettingsNativePhases.clock()
            // Both fresh and parked panels can synchronously lay out the live
            // settings graph during attachment. Attach the empty host first,
            // then mount real content after sizing, before foreground order.
            let settings=content(binding(model))
            let root=OMPIndependentSettingsContent(mountAfterSizing ? AnyView(EmptyView()):settings)
            OMPSettingsNativePhases.mark("independentContentBuild",step)
            step=OMPSettingsNativePhases.clock()
            let host=OMPIndependentSettingsHosting(rootView:OMPIndependentSettingsRoot(model:root))
            if #available(macOS 13.0,*){host.sizingOptions=[]}
            panel.contentView=host
            OMPSettingsNativePhases.mark("independentHostAttach",step)
            step=OMPSettingsNativePhases.clock()
            // Full-size content includes the titlebar area. Compare actual host
            // bounds rather than the decorated content rect, which can request
            // a redundant resize after a parked panel is attached again.
            let actual=host.bounds.size
            if actual.width.isFinite,actual.height.isFinite,actual.width>0,actual.height>0{
                if abs(actual.width-size.width)>0.5 || abs(actual.height-size.height)>0.5{
                    var frame=panel.frame
                    frame.size.width=max(1,frame.width+size.width-actual.width)
                    frame.size.height=max(1,frame.height+size.height-actual.height)
                    panel.setFrame(frame,display:false,animate:false)
                }
            }else if panel.contentRect(forFrameRect:panel.frame).size != size{
                panel.setContentSize(size)
            }
            OMPSettingsNativePhases.mark("independentContentSizing",step)
            if mountAfterSizing{
                step=OMPSettingsNativePhases.clock()
                root.refresh(settings)
                OMPSettingsNativePhases.mark("independentMountAfterSizing",step)
            }
            step=OMPSettingsNativePhases.clock()
            let origin=NSPoint(x:owner.frame.midX-panel.frame.width/2,y:owner.frame.midY-panel.frame.height/2)
            panel.setFrameOrigin(OMPPopupWindowPosition.restored("settings",size:panel.frame.size,fallback:origin,screen:owner.screen))
            self.root=root;self.panel=panel;mountedKey=key
            ownerClose=NotificationCenter.default.publisher(for:NSWindow.willCloseNotification,object:owner)
                .sink{[weak self,weak model] _ in model?.presented=false;self?.schedule()}
            OMPSettingsNativePhases.mark("independentPlacementAndOwnership",step)
            OMPSettingsNativePhases.mark("createIndependentHostingWindow",phase)
            let ordering=OMPSettingsNativePhases.clock()
            panel.ompPresentInForeground(owner:owner)
            OMPSettingsNativePhases.mark("independentPanelOrder",ordering)
            onOpen?()
        }
        func windowShouldClose(_ sender:NSWindow)->Bool{
            presentation?.presented=false
            schedule()
            return false
        }
        func close(){
            guard let panel else{return}
            OMPPopupWindowPosition.save(panel,id:"settings")
            ownerClose=nil
            self.panel=nil;root=nil;mountedKey=nil
            let owner=panel.independentOwner
            panel.delegate=nil;panel.independentOwner=nil
            panel.orderOut(nil)
            panel.contentView=nil
            panel.close()
            // Preserve the existing close notification, root teardown and
            // focus behavior; only the empty NSPanel is eligible for reuse.
            if active && Self.reusePanelShell{parkedPanel=panel}
            if let owner{NotificationCenter.default.post(name:Notification.Name("OMPUtilityPanelDidClose"),object:owner)}
        }
        func stop(){
            active=false;close();parkedPanel=nil
            anchor?.moved=nil;anchor=nil
            presentation=nil;content=nil;onOpen=nil
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPSettingsNativeAnchorView{
        let view=OMPSettingsNativeAnchorView(frame:.zero),c=context.coordinator
        c.anchor=view
        view.moved={[weak c] in c?.schedule()}
        updateNSView(view,context:context)
        return view
    }
    func updateNSView(_ view:OMPSettingsNativeAnchorView,context:Context){
        let c=context.coordinator
        c.presentation=presentation;c.content=sheet;c.onOpen=onOpen;c.key=refreshKey
        if presentation.presented{
            if c.panel==nil || c.mountedKey != refreshKey{c.schedule()}
        }else if c.panel != nil{c.schedule()}
    }
    static func dismantleNSView(_ view:OMPSettingsNativeAnchorView,coordinator:Coordinator){coordinator.stop()}
}

struct OMPSettingsSheetAnchor:View{
    let presentation:OMPSettingsPresentation
    let refreshKey:[AnyHashable]
    let onOpen:()->Void
    let sheet:(Binding<Bool>)->AnyView
    private static let legacy=UserDefaults.standard.bool(forKey:"media.settings.legacySwiftUISheet")
    private static let legacyNative=["sheet","child_panel"].contains(ProcessInfo.processInfo.environment["OMP_SETTINGS_ENGINE"] ?? "") ||
        UserDefaults.standard.bool(forKey:"media.settings.useNativeSheet")
    var body:some View{
        Group{
            if Self.legacy{
                OMPLegacySettingsSheetAnchor(presentation:presentation,onOpen:onOpen,sheet:sheet)
            }else if Self.legacyNative{
                OMPNativeSettingsSheetAnchor(presentation:presentation,refreshKey:refreshKey,onOpen:onOpen,sheet:sheet)
            }else{
                OMPIndependentSettingsAnchor(presentation:presentation,refreshKey:refreshKey,onOpen:onOpen,sheet:sheet)
            }
        }.frame(width:0,height:0).accessibilityHidden(true)
    }
}
struct OMPSettingsSheetHost:ViewModifier{
    let presentation:OMPSettingsPresentation
    let refreshKey:[AnyHashable]
    let onOpen:()->Void
    let sheet:(Binding<Bool>)->AnyView
    func body(content:Content)->some View{
        content.background(alignment:.topLeading){
            OMPSettingsSheetAnchor(presentation:presentation,refreshKey:refreshKey,onOpen:onOpen,sheet:sheet)
        }
    }
}
// Page selection is consumed by the sheet only. Switching pages should not
// invalidate the library, player canvas or unrelated window observers.
final class OMPSettingsPageSelection:ObservableObject{
    @Published var page="general"
}
// Settings navigation has no dependency on PlayerView or playback state.
// Only the previously selected and newly selected rows need a new body.
private struct OMPSettingsNavRow:View,Equatable{
    let key:String
    let title:String
    let glyph:String
    let selected:Bool
    let accent:Color
    let selection:OMPSettingsPageSelection
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.key==rhs.key && lhs.title==rhs.title && lhs.glyph==rhs.glyph &&
        lhs.selected==rhs.selected && lhs.accent==rhs.accent && lhs.selection === rhs.selection
    }
    var body:some View{
        Button{if selection.page != key{selection.page=key}}label:{
            HStack(spacing:10){
                Image(systemName:glyph).frame(width:20)
                Text(title).lineLimit(1)
                Spacer(minLength:0)
            }.padding(.horizontal,10).frame(height:38)
                .background(selected ? accent.opacity(0.19):Color.clear,in:RoundedRectangle(cornerRadius:8))
                .foregroundStyle(selected ? accent:Color.primary).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct OMPSettingsSidebar:View{
    @ObservedObject var selection:OMPSettingsPageSelection
    let accent:Color
    let language:String
    private static let pages:[(String,String,String)]=[
        ("general","General","slider.horizontal.3"),
        ("appearance","Appearance","paintpalette"),
        ("playback","Playback","play.circle"),
        ("shortcuts","Keyboard shortcuts","keyboard"),
        ("gestures","Gesture guide","hand.draw"),
        ("slideshow","Slideshow","photo.on.rectangle.angled"),
        ("metadata","Artwork & lyrics","music.note"),
        ("subtitles","Subtitles","captions.bubble"),
        ("updates","Updates","arrow.triangle.2.circlepath"),
        ("credits","Credits & Discover apps","info.circle")
    ]
    var body:some View{
        let strings=I18n.viewTranslations(language)
        VStack(alignment:.leading,spacing:5){
            ForEach(Self.pages.indices,id:\.self){index in
                let page=Self.pages[index]
                OMPSettingsNavRow(key:page.0,title:strings.text(page.1),glyph:page.2,
                                  selected:selection.page==page.0 || (page.0=="credits" && selection.page=="debug"),accent:accent,selection:selection).equatable()
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .environment(\.locale,Locale(identifier:language))
    }
}
enum OMPSettingsLayoutEngine{
    static let fixed=ProcessInfo.processInfo.environment["OMP_SETTINGS_LAYOUT"] != "stack" &&
        !UserDefaults.standard.bool(forKey:"media.settings.useLegacyLayout")
}
@available(macOS 13.0,*)
struct OMPSettingsFixedLayout:Layout{
    private static let reuseHeaderMeasurement=ProcessInfo.processInfo.environment["OMP_SETTINGS_HEADER_MEASURE_CACHE"] != "0"
    struct Cache{
        var width:CGFloat?
        var headerHeight:CGFloat=0
    }
    func makeCache(subviews:Subviews)->Cache{Cache()}
    func updateCache(_ cache:inout Cache,subviews:Subviews){cache=Cache()}
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache)->CGSize{
        CGSize(width:760,height:500)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache){
        // Five explicit slots, no ideal-size probes of either scroll tree.
        guard subviews.count==5 else{return}
        let w=max(0,bounds.width),h=max(0,bounds.height)
        // The header's natural height depends on width, not the body height.
        // SwiftUI invalidates this cache when the subviews change.
        if !Self.reuseHeaderMeasurement || cache.width != w{
            let measured=subviews[0].sizeThatFits(ProposedViewSize(width:w,height:nil)).height
            cache.width=w;cache.headerHeight=measured.isFinite ? max(0,measured):60
        }
        let header=min(h,cache.headerHeight)
        let line=min(1,max(0,h-header))
        let body=max(0,h-header-line)
        let sidebar=min(206,w),verticalLine=min(1,max(0,w-sidebar))
        subviews[0].place(at:CGPoint(x:bounds.minX,y:bounds.minY),anchor:.topLeading,proposal:ProposedViewSize(width:w,height:header))
        subviews[1].place(at:CGPoint(x:bounds.minX,y:bounds.minY+header),anchor:.topLeading,proposal:ProposedViewSize(width:w,height:line))
        subviews[2].place(at:CGPoint(x:bounds.minX,y:bounds.minY+header+line),anchor:.topLeading,proposal:ProposedViewSize(width:sidebar,height:body))
        subviews[3].place(at:CGPoint(x:bounds.minX+sidebar,y:bounds.minY+header+line),anchor:.topLeading,proposal:ProposedViewSize(width:verticalLine,height:body))
        subviews[4].place(at:CGPoint(x:bounds.minX+sidebar+verticalLine,y:bounds.minY+header+line),anchor:.topLeading,proposal:ProposedViewSize(width:max(0,w-sidebar-verticalLine),height:body))
    }
}
struct OMPSettingsPageHost:View{
    @ObservedObject var selection:OMPSettingsPageSelection
    let settings:(String)->AnyView
    var body:some View{
        let page=selection.page
        VStack(alignment:.leading,spacing:14){settings(page).id(page);Spacer(minLength:0)}
            .padding(26).frame(maxWidth:.infinity,alignment:.leading)
    }
}
// Login service results belong to the General settings controls, not to
// the main player. Publish one coherent snapshot, only to that mounted row.
final class OMPLoginItemStatus:ObservableObject{
    struct Snapshot:Equatable{
        var enabled=false
        var approval=false
        var error=""
    }
    static let queue=DispatchQueue(label:"org.openprojects.mediaplayer.login-status",qos:.userInitiated)
    var generation=0
    @Published private(set) var snapshot=Snapshot()
    func update(enabled:Bool,approval:Bool){
        var next=snapshot
        next.enabled=enabled;next.approval=approval
        if next != snapshot{snapshot=next}
    }
    func setError(_ error:String){
        guard snapshot.error != error else{return}
        var next=snapshot;next.error=error;snapshot=next
    }
}
struct OMPLoginItemStatusHost<Content:View>:View{
    @ObservedObject var status:OMPLoginItemStatus
    @ViewBuilder var content:(OMPLoginItemStatus.Snapshot)->Content
    var body:some View{content(status.snapshot)}
}

// A self-contained, read-only help page. Vector artwork is drawn only for
// mounted cards, with no player observation, asset loads or animation timers.
struct OMPGestureGuide:View{
    let accent:Color
    @Binding var trackpadEnabled:Bool
    @Binding var horizontalEnabled:Bool
    @OMPState private var category="all"
    private enum Illustration:String{
        case up,down,touchUp,touchDown,horizontal,pinchOut,pinchIn,pan,edge,rotate,doubleTap,mouseWheel,mousePan,mouseDoubleClick,mousePlay,reset,keys,densityOut,densityIn,densityMenu,scroll,context,drag,reorder
    }
    private struct Item:Identifiable{
        let id:String
        let kind:Illustration
        let scopes:[String]
    }
    private static let items:[Item]=[
       .init(id:"up",kind:.up,scopes:["music","video","photos","iptv"]),
       .init(id:"down",kind:.down,scopes:["music","video","photos","iptv"]),
       .init(id:"touchUp",kind:.touchUp,scopes:["music","video","photos","iptv"]),
       .init(id:"touchDown",kind:.touchDown,scopes:["music","video","photos","iptv"]),
       .init(id:"horizontal",kind:.horizontal,scopes:["music","video","photos","iptv"]),
       .init(id:"pinchOut",kind:.pinchOut,scopes:["video","photos","iptv"]),
       .init(id:"pinchIn",kind:.pinchIn,scopes:["video","photos","iptv"]),
       .init(id:"pan",kind:.pan,scopes:["video","photos","iptv"]),
       .init(id:"edge",kind:.edge,scopes:["video","photos","iptv"]),
       .init(id:"rotate",kind:.rotate,scopes:["video","photos","iptv"]),
       .init(id:"doubleTap",kind:.doubleTap,scopes:["photos"]),
       .init(id:"mouseWheel",kind:.mouseWheel,scopes:["video","photos","iptv"]),
       .init(id:"mousePan",kind:.mousePan,scopes:["video","photos","iptv"]),
       .init(id:"mouseDoubleClick",kind:.mouseDoubleClick,scopes:["photos"]),
       .init(id:"mousePlay",kind:.mousePlay,scopes:["video","iptv"]),
       .init(id:"reset",kind:.reset,scopes:["video","photos","iptv"]),
       .init(id:"keys",kind:.keys,scopes:["music","video","photos","iptv"]),
       .init(id:"densityOut",kind:.densityOut,scopes:["files"]),
       .init(id:"densityIn",kind:.densityIn,scopes:["files"]),
       .init(id:"densityMenu",kind:.densityMenu,scopes:["files"]),
       .init(id:"scroll",kind:.scroll,scopes:["files"]),
       .init(id:"context",kind:.context,scopes:["files"]),
       .init(id:"drag",kind:.drag,scopes:["files"]),
       .init(id:"reorder",kind:.reorder,scopes:["iptv","files"]),
    ]
    private static let categories=[("all","All gestures"),("music","Music"),("video","Videos"),("photos","Photos"),("iptv","IPTV / Streams"),("files","Gesture guide file management")]
    private func scopeName(_ key:String)->String{
        I18n.text(Self.categories.first(where:{$0.0==key})?.1 ?? key)
    }
    private var filtered:[Item]{Self.items.filter{category=="all" || $0.scopes.contains(category)}}
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text(I18n.text("Gesture guide")).font(.title2.bold())
            Text(I18n.text("Gesture guide introduction")).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            VStack(alignment:.leading,spacing:10){
                HStack(alignment:.center,spacing:12){
                    Text(I18n.text("Trackpad gestures")).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:8)
                    Toggle(I18n.text("Trackpad gestures"),isOn:$trackpadEnabled).labelsHidden().fixedSize()
                }.frame(maxWidth:.infinity,alignment:.leading)
                HStack(alignment:.center,spacing:12){
                    Text(I18n.text("Two-finger swipe to change media")).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:8)
                    Toggle(I18n.text("Two-finger swipe to change media"),isOn:$horizontalEnabled).labelsHidden().fixedSize()
                }.frame(maxWidth:.infinity,alignment:.leading).disabled(!trackpadEnabled)
                Text(I18n.text("Gesture guide density independence")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.toggleStyle(.switch).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
            Picker(I18n.text("Gesture guide category"),selection:$category){
                ForEach(Self.categories.map{$0.0},id:\.self){key in Text(scopeName(key)).tag(key)}
            }.pickerStyle(.menu)
            LazyVStack(alignment:.leading,spacing:10){
                ForEach(filtered){item in
                    HStack(alignment:.top,spacing:12){
                        diagram(item.kind).frame(width:136,height:100).accessibilityHidden(true)
                        VStack(alignment:.leading,spacing:5){
                            Text(I18n.text("Gesture "+item.id)).font(.system(size:13,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                            Text(item.scopes.map(scopeName).joined(separator:" · ")).font(.caption2).foregroundStyle(accent).fixedSize(horizontal:false,vertical:true)
                            Text(I18n.text("Gesture "+item.id+" detail")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.padding(10).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
                    .accessibilityElement(children:.combine)
                }
            }
            Text(I18n.text("Gesture guide restrictions")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Text(I18n.text("Gesture guide touch availability")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func diagram(_ kind:Illustration)->some View{
        Canvas{context,size in
            // Fixed logical coordinates scale to the tile without bitmap assets.
            var g=context
            g.scaleBy(x:size.width/136,y:size.height/100)
            let ink=Color.primary.opacity(0.53),soft=Color.primary.opacity(0.10)
            func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ radius:CGFloat=5,fill:Color=Color.primary.opacity(0.06),stroke:Color=Color.primary.opacity(0.22)){
                let p=Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:radius)
                g.fill(p,with:.color(fill));g.stroke(p,with:.color(stroke),lineWidth:1)
            }
            func line(_ a:CGPoint,_ b:CGPoint,_ color:Color=Color.primary.opacity(0.53),width:CGFloat=1.5){
                var p=Path();p.move(to:a);p.addLine(to:b)
                g.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
            }
            func arrow(_ x1:CGFloat,_ y1:CGFloat,_ x2:CGFloat,_ y2:CGFloat){
                let a=CGPoint(x:x1,y:y1),b=CGPoint(x:x2,y:y2)
                let angle=atan2(y2-y1,x2-x1)
                line(a,b,accent,width:2.2)
                line(b,CGPoint(x:x2-6*cos(angle-0.55),y:y2-6*sin(angle-0.55)),accent,width:2.2)
                line(b,CGPoint(x:x2-6*cos(angle+0.55),y:y2-6*sin(angle+0.55)),accent,width:2.2)
            }
            func finger(_ x:CGFloat,_ y:CGFloat){
                box(x-5,y-10,10,23,5,fill:accent.opacity(0.26),stroke:accent.opacity(0.85))
            }
            func fingers(_ x:CGFloat,_ y:CGFloat){finger(x-8,y);finger(x+8,y)}
            func tiles(_ x:CGFloat,_ y:CGFloat,columns:Int,rows:Int){
                let w:CGFloat=46,h:CGFloat=40,gap:CGFloat=3
                let cellW=(w-gap*CGFloat(columns-1))/CGFloat(columns),cellH=(h-gap*CGFloat(rows-1))/CGFloat(rows)
                for row in 0..<rows{for col in 0..<columns{box(x+CGFloat(col)*(cellW+gap),y+CGFloat(row)*(cellH+gap),cellW,cellH,2,fill:accent.opacity(0.19),stroke:accent.opacity(0.5))}}
            }
            box(3,4,130,92,11,fill:soft,stroke:Color.primary.opacity(0.12))
            switch kind{
            case .densityOut,.densityIn,.densityMenu:
                box(8,20,54,51,6);box(74,20,54,51,6)
                if kind == .densityIn{tiles(12,25,columns:2,rows:2);tiles(78,25,columns:4,rows:3)}
                else{tiles(12,25,columns:4,rows:3);tiles(78,25,columns:2,rows:2)}
                arrow(62,46,73,46)
                if kind == .densityMenu{g.draw(Text("•••").font(.system(size:11,weight:.bold)).foregroundColor(accent),at:CGPoint(x:68,y:83))}
                else if kind == .densityOut{arrow(63,81,44,81);arrow(73,81,92,81)}
                else{arrow(44,81,63,81);arrow(92,81,73,81)}
            case .mouseWheel,.mousePan,.mouseDoubleClick,.mousePlay:
                box(48,18,40,62,18,fill:soft,stroke:ink)
                line(CGPoint(x:48,y:43),CGPoint(x:88,y:43),ink)
                line(CGPoint(x:68,y:18),CGPoint(x:68,y:43),ink)
                box(64,25,8,12,4,fill:accent.opacity(0.55),stroke:accent)
                if kind == .mouseWheel{arrow(103,50,103,24);arrow(103,54,103,80)}
                else{
                    box(51,22,14,18,5,fill:accent.opacity(0.36),stroke:accent)
                    if kind == .mousePan{arrow(43,52,22,52);arrow(93,52,114,52);arrow(68,14,68,6);arrow(68,83,68,93)}
                    else{g.draw(Text(kind == .mouseDoubleClick ? "×2":"▶/Ⅱ").font(.system(size:13,weight:.semibold)).foregroundColor(accent),at:CGPoint(x:108,y:49))}
                }
            case .keys,.reset:
                box(12,32,49,36,7,fill:soft,stroke:ink)
                box(75,32,49,36,7,fill:soft,stroke:ink)
                g.draw(Text(kind == .keys ? "F":"0").font(.system(size:19,weight:.semibold)).foregroundColor(.primary),at:CGPoint(x:36,y:50))
                g.draw(Text(kind == .keys ? "Esc":"↺").font(.system(size:15,weight:.semibold)).foregroundColor(.primary),at:CGPoint(x:99,y:50))
            case .drag,.reorder:
                box(12,26,39,48,5);box(84,26,39,48,5)
                if kind == .reorder{for y in [40.0,48.0,56.0]{line(CGPoint(x:22,y:y),CGPoint(x:41,y:y),ink)}}
                else{g.draw(Text(Image(systemName:"doc.fill")).font(.system(size:20)).foregroundColor(accent),at:CGPoint(x:31,y:50))}
                arrow(53,50,82,50)
                if kind == .reorder{for y in [40.0,48.0,56.0]{line(CGPoint(x:94,y:y),CGPoint(x:113,y:y),ink)}}
                else{g.draw(Text(Image(systemName:"plus")).font(.system(size:18)).foregroundColor(accent),at:CGPoint(x:104,y:50))}
            default:
                box(20,13,96,74,10,fill:Color.primary.opacity(0.035),stroke:ink)
                if kind == .touchUp || kind == .touchDown{line(CGPoint(x:54,y:82),CGPoint(x:82,y:82),ink,width:2)}
                switch kind{
                case .up,.touchUp:
                    if kind == .touchUp{finger(68,68)}else{fingers(68,68)}
                    arrow(68,52,68,24)
                case .down,.touchDown:
                    if kind == .touchDown{finger(68,30)}else{fingers(68,30)}
                    arrow(68,46,68,76)
                case .horizontal:
                    fingers(68,49);arrow(49,49,30,49);arrow(87,49,106,49)
                case .pinchOut:
                    fingers(68,50);arrow(55,35,35,25);arrow(81,65,101,75)
                case .pinchIn:
                    finger(39,31);finger(97,69);arrow(46,37,62,46);arrow(90,63,74,54)
                case .pan:
                    fingers(68,50);arrow(68,34,68,20);arrow(68,66,68,80);arrow(48,50,29,50);arrow(88,50,107,50)
                case .edge:
                    line(CGPoint(x:97,y:21),CGPoint(x:97,y:79),ink,width:2);fingers(62,50);arrow(80,50,110,50)
                case .rotate:
                    finger(46,37);finger(90,63)
                    var p=Path();p.addArc(center:CGPoint(x:68,y:50),radius:29,startAngle:.degrees(220),endAngle:.degrees(335),clockwise:false)
                    g.stroke(p,with:.color(accent),style:StrokeStyle(lineWidth:2,lineCap:.round));arrow(88,30,95,38)
                    var q=Path();q.addArc(center:CGPoint(x:68,y:50),radius:29,startAngle:.degrees(40),endAngle:.degrees(155),clockwise:false)
                    g.stroke(q,with:.color(accent),style:StrokeStyle(lineWidth:2,lineCap:.round));arrow(48,70,41,62)
                case .doubleTap:
                    fingers(68,53)
                    for x in [60.0,76.0]{let p=Path(ellipseIn:CGRect(x:x-11,y:32,width:22,height:22));g.stroke(p,with:.color(accent.opacity(0.65)),lineWidth:1.3)}
                    g.draw(Text("×2").font(.system(size:12,weight:.bold)).foregroundColor(accent),at:CGPoint(x:97,y:28))
                case .scroll:
                    for y in [27.0,39.0,51.0,63.0,75.0]{line(CGPoint(x:32,y:y),CGPoint(x:50,y:y),ink)}
                    fingers(73,50);arrow(97,47,97,23);arrow(97,54,97,77)
                case .context:
                    finger(93,68);box(35,24,48,39,5,fill:soft,stroke:ink)
                    for y in [34.0,43.0,52.0]{line(CGPoint(x:43,y:y),CGPoint(x:74,y:y),ink)}
                    arrow(85,60,78,57)
                default:break
                }
            }
        }
    }
}
