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

final class OMPMouseSearchTextField:NSTextField{
    var mouseEditingAllowed=false
    override var acceptsFirstResponder:Bool{mouseEditingAllowed && super.acceptsFirstResponder}
    override func mouseDown(with event:NSEvent){
        mouseEditingAllowed=true
        if currentEditor()==nil{window?.makeFirstResponder(self)}
        super.mouseDown(with:event)
    }
    func endMouseEditing(){
        if currentEditor() != nil{window?.makeFirstResponder(nil)}
        mouseEditingAllowed=false
    }
}
struct OMPMouseSearchField:NSViewRepresentable{
    @Binding var text:String
    let placeholder:String
    let submit:()->Void
    final class Coordinator:NSObject,NSTextFieldDelegate{
        var parent:OMPMouseSearchField
        weak var field:OMPMouseSearchTextField?
        var mouseMonitor:Any?
        var resignObserver:NSObjectProtocol?
        init(_ parent:OMPMouseSearchField){self.parent=parent}
        func controlTextDidChange(_ notification:Notification){
            guard let field else{return}
            parent.text=field.stringValue
        }
        func controlTextDidEndEditing(_ notification:Notification){field?.mouseEditingAllowed=false}
        func control(_ control:NSControl,textView:NSTextView,doCommandBy commandSelector:Selector)->Bool{
            if commandSelector==#selector(NSResponder.cancelOperation(_:)){field?.endMouseEditing();return true}
            if commandSelector==#selector(NSResponder.insertNewline(_:)){
                guard !textView.hasMarkedText() else{return false}
                field?.endMouseEditing();parent.submit();return true
            }
            return false
        }
        func cleanup(){
            if let monitor=mouseMonitor{NSEvent.removeMonitor(monitor);mouseMonitor=nil}
            if let observer=resignObserver{NotificationCenter.default.removeObserver(observer);resignObserver=nil}
        }
        deinit{cleanup()}
    }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->OMPMouseSearchTextField{
        let field=OMPMouseSearchTextField()
        field.isBordered=false;field.isBezeled=false;field.drawsBackground=false
        // The enclosing search pill provides the chrome; suppress AppKit's native blue focus ring.
        field.focusRingType = .none
        field.isEditable=true;field.isSelectable=true
        field.font=NSFont.systemFont(ofSize:NSFont.systemFontSize)
        field.placeholderString=placeholder;field.stringValue=text
        field.setAccessibilityLabel(placeholder)
        let coordinator=context.coordinator
        field.delegate=coordinator;coordinator.field=field
        coordinator.mouseMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]){[weak field] event in
            guard let field,field.currentEditor() != nil else{return event}
            if event.window !== field.window || !field.bounds.contains(field.convert(event.locationInWindow,from:nil)){field.endMouseEditing()}
            return event
        }
        coordinator.resignObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:nil,queue:.main){[weak field] note in
            if let field,let window=note.object as? NSWindow,window === field.window{field.endMouseEditing()}
        }
        return field
    }
    func updateNSView(_ field:OMPMouseSearchTextField,context:Context){
        context.coordinator.parent=self
        if field.stringValue != text{field.stringValue=text}
        if field.placeholderString != placeholder{
            field.placeholderString=placeholder
            field.setAccessibilityLabel(placeholder)
        }
    }
    static func dismantleNSView(_ field:OMPMouseSearchTextField,coordinator:Coordinator){coordinator.cleanup();field.endMouseEditing()}
}

// Window-scoped keyboard routing, without intercepting typing or modal dialogs.
struct PlayerKeyboardBridge: NSViewRepresentable {
    var handler: (NSEvent) -> Bool
    var fullscreen:Bool=false
    var playbackVisible:Bool=false
    var photoActivity:(()->Void)?=nil
    final class Coordinator {
        weak var view: NSView?
        var handler: ((NSEvent)->Bool)?
        var fullscreen=false
        var playbackVisible=false
        var monitor: Any?
        var scrollMonitor:Any?
        var activityMonitor:Any?
        var photoActivity:(()->Void)?
        var heldArrows=Set<UInt16>()
        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let scrollMonitor{NSEvent.removeMonitor(scrollMonitor)}
            if let activityMonitor{NSEvent.removeMonitor(activityMonitor)}
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame:.zero)
        let c = context.coordinator
        c.view = view
        c.handler = handler
        c.fullscreen = fullscreen
        c.playbackVisible = playbackVisible
        c.photoActivity=photoActivity
        c.activityMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp,.leftMouseDown,.leftMouseUp,.rightMouseDown,.rightMouseUp,.leftMouseDragged,.rightMouseDragged,.scrollWheel,.magnify,.rotate,.smartMagnify]){[weak c] event in
            if let c,let window=c.view?.window,event.window === window || (event.window==nil && NSApp.keyWindow === window){c.photoActivity?()}
            return event
        }
        c.scrollMonitor=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel){[weak c] event in
            if let window=c?.view?.window,event.window === window{OMPScrollActivity.mark()}
            return event
        }
        c.monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { [weak c] event in
            guard let c, let window = c.view?.window, NSApp.isActive,
                  window.ompBlockingModalChild == nil, NSApp.modalWindow == nil else { return event }
            // Borderless presentation may deliver Escape with no event window
            // or temporarily leave the main player without key-window status.
            if event.type == .keyDown,window.firstResponder is NSTextView || window.firstResponder is NSTextField{return event}
            let plain=event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty
            let arrow=[UInt16(123),124,125,126].contains(event.keyCode)
            let playerNavigation=(c.fullscreen || c.playbackVisible) && plain && (arrow || event.keyCode==53)
            if playerNavigation || (event.type == .keyUp && c.heldArrows.contains(event.keyCode)){
                guard event.window === window || (event.window == nil && (NSApp.keyWindow === window || (NSApp.keyWindow == nil && NSApp.mainWindow === window))) else{return event}
                if event.type == .keyUp{
                    guard c.heldArrows.remove(event.keyCode) != nil else{return event}
                }
                let consumed=c.handler?(event)==true
                if event.type == .keyDown && consumed && arrow{c.heldArrows.insert(event.keyCode)}
                return consumed ? nil : event
            }
            guard event.window === window,window.isKeyWindow else{return event}
            if event.type == .keyUp{
                guard c.heldArrows.remove(event.keyCode) != nil else{return event}
                return c.handler?(event) == true ? nil : event
            }
            if window.firstResponder is NSTextView || window.firstResponder is NSTextField { return event }
            let consumed=c.handler?(event)==true
            if consumed && [UInt16(123),124].contains(event.keyCode){c.heldArrows.insert(event.keyCode)}
            return consumed ? nil : event
        }
        return view
    }
    func updateNSView(_ view:NSView, context:Context) { context.coordinator.handler = handler;context.coordinator.fullscreen=fullscreen;context.coordinator.playbackVisible=playbackVisible;context.coordinator.photoActivity=photoActivity }
    static func dismantleNSView(_ view:NSView, coordinator:Coordinator) {
        if let monitor=coordinator.monitor { NSEvent.removeMonitor(monitor); coordinator.monitor=nil }
        if let monitor=coordinator.scrollMonitor{NSEvent.removeMonitor(monitor);coordinator.scrollMonitor=nil}
        if let monitor=coordinator.activityMonitor{NSEvent.removeMonitor(monitor);coordinator.activityMonitor=nil}
    }
}
// Equatable boundary prevents playback-clock updates from re-laying out lyrics.

