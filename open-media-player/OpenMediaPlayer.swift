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
import Carbon
import QuartzCore
import Metal
import MetalKit
import IOKit.pwr_mgt
import Network

final class OMPFileOpenDelegate:NSObject,NSApplicationDelegate{
    private weak var player:PlayerState?
    private var pending:[URL]=[]
    private var firstPendingUptime:TimeInterval?
    private var flushScheduled=false
    // Capture the actual launch event, not the registered Login Items status:
    // a normal Dock/Finder launch must remain visible even with both toggles on.
    private var launchedAtLogin=false
    private var launchFinished=false
    private var mainWindowAppeared=false
    private var explicitOpenRequested=false
    private var loginHideScheduled=false
    private var hiddenForLogin=false
    private func captureLoginLaunch(){
        guard let event=NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass,event.eventID == kAEOpenApplication else{return}
        if event.paramDescriptor(forKeyword:keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem ||
            event.paramDescriptor(forKeyword:keyAELaunchedAsLogInItem) != nil ||
            event.attributeDescriptor(forKeyword:keyAELaunchedAsLogInItem) != nil{
            launchedAtLogin=true
        }
    }
    func applicationWillFinishLaunching(_ notification:Notification){
        captureLoginLaunch()
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        captureLoginLaunch()
        launchFinished=true
        scheduleLoginHide()
    }
    func mainWindowDidAppear(){
        mainWindowAppeared=true
        scheduleLoginHide()
    }
    private func scheduleLoginHide(){
        guard launchFinished,mainWindowAppeared,launchedAtLogin,!explicitOpenRequested,!loginHideScheduled,
              !OMPLaunchFlags.ci,!OMPBenchmark.active,
              UserDefaults.standard.bool(forKey:"media.hideWindowAtLogin") else{return}
        loginHideScheduled=true
        DispatchQueue.main.async{[weak self] in
            guard let self,!self.explicitOpenRequested else{return}
            self.hiddenForLogin=true
            NSApp.hide(nil)
        }
    }
    private func cancelLoginHideForExplicitOpen(){
        explicitOpenRequested=true
        guard hiddenForLogin else{return}
        hiddenForLogin=false
        if !OMPMainWindowReopen.shared.reopen(){
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps:true)
        }
    }
    private let legacyWindowAppearAttachment=UserDefaults.standard.bool(forKey:"media.startup.legacyWindowAppearAttachment")
    func attachBeforeWindow(_ state:PlayerState){
        guard !legacyWindowAppearAttachment else{return}
        attach(state)
    }
    func attach(_ state:PlayerState){
        player=state
        state.recordStartupElapsed("startup_delegate_attach_elapsed_ms")
        scheduleFlush()
    }
    private func recordIncoming(_ urls:[URL]){
        cancelLoginHideForExplicitOpen()
        // Main-thread reservation changes only private state, not published UI.
        // Explicit Finder opens must win over automatic session restoration.
        if pending.isEmpty{firstPendingUptime=ProcessInfo.processInfo.systemUptime}
        pending.append(contentsOf:urls)
        player?.reserveExternalOpen()
        scheduleFlush()
    }
    private func receive(_ urls:[URL]){
        // Reserve immediately on the AppKit callback's main thread rather
        // than letting the startup restoration task overtake a queued event.
        // Actual playback and published changes remain deferred by scheduleFlush.
        if Thread.isMainThread{
            recordIncoming(urls)
        }else{
            DispatchQueue.main.async{[weak self] in self?.recordIncoming(urls)}
        }
    }
    private func scheduleFlush(){
        guard player != nil,!pending.isEmpty,!flushScheduled else{return}
        player?.reserveExternalOpen()
        flushScheduled=true
        DispatchQueue.main.async{[weak self] in
            guard let self else{return}
            self.flushScheduled=false
            guard let player=self.player,!self.pending.isEmpty else{return}
            let urls=self.pending;self.pending=[]
            if let received=self.firstPendingUptime{
                player.recordStartupDuration("startup_document_event_to_flush_ms",(ProcessInfo.processInfo.systemUptime-received)*1000)
            }
            self.firstPendingUptime=nil
            player.recordStartupElapsed("startup_delegate_flush_elapsed_ms")
            player.openExternalFiles(urls)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        explicitOpenRequested=true
        hiddenForLogin=false
        // If the player exists, raise that exact window. Otherwise let SwiftUI
        // recreate its normal window scene through the default reopen handling.
        return !OMPMainWindowReopen.shared.reopen()
    }
    func application(_ application:NSApplication,open urls:[URL]){receive(urls)}
    func application(_ sender:NSApplication,openFiles filenames:[String]){
        receive(filenames.map{URL(fileURLWithPath:$0)})
        sender.reply(toOpenOrPrint:.success)
    }
    func application(_ sender:NSApplication,openFile filename:String)->Bool{
        receive([URL(fileURLWithPath:filename)]);return true
    }
}
// Keep one process-lifetime player without subscribing the App/Scene to
// every PlayerState publication. PlayerView and the other real consumers
// continue to observe PlayerState directly. The owner is never mutated.
final class OMPAppPlayerOwner:ObservableObject{
    let objectWillChange=ObservableObjectPublisher()
    let player=PlayerState()
}
@main struct OpenMediaPlayerApp: App {
    @NSApplicationDelegateAdaptor(OMPFileOpenDelegate.self) private var fileOpenDelegate
    @StateObject private var playerOwner=OMPAppPlayerOwner()
    // Menu strings still update when the user changes language, independently
    // of playback state and library mutations.
    @AppStorage("media.uiLanguage") private var menuLanguage="en"
    var body: some Scene {
        let player=playerOwner.player
        let _=menuLanguage
        let _=player.recordStartupElapsed("startup_scene_body_elapsed_ms")
        // Reserve pending Finder documents before building the first full view.
        // The delegate only mutates private state here; published playback is
        // still flushed asynchronously on the main queue. Native drawable
        // visibility remains the unchanged prerequisite for video playback.
        let _=fileOpenDelegate.attachBeforeWindow(player)
        Window("Open Media Player",id:"omp-main") {
            let _=player.recordStartupElapsed("startup_window_content_elapsed_ms")
            PlayerView(state:player).onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in player.prepareForTermination()}.onAppear{
                player.recordStartupElapsed("startup_window_appear_elapsed_ms")
                fileOpenDelegate.attach(player)
                fileOpenDelegate.mainWindowDidAppear()
            }.task {
            // DJ artwork is used only by the music long-press reveal.
            // Do not decode or draw it on the video cold-document path.
            if OMPLaunchFlags.ci,let folder=ProcessInfo.processInfo.environment["OMP_LIBRARY_FIXTURE"]{
                player.library=LibraryTools.scan([URL(fileURLWithPath:folder,isDirectory:true)])
            }
            if OMPLaunchFlags.ci,
               let path = OMPLaunchFlags.smokeFile, player.current == nil {
                player.add([URL(fileURLWithPath:path)])
            }
            if OMPLaunchFlags.ci,
               let path=ProcessInfo.processInfo.environment["OMP_EXTERNAL_OPEN_FIXTURE"]{
                await MainActor.run{player.openExternalFiles([URL(fileURLWithPath:path)])}
            }
        } }
            .defaultSize(width:1060,height:680)
            .windowResizability(.contentMinSize)
            .commands { CommandGroup(after:.newItem) { Button(I18n.text("Open Media…")){player.openFiles()}.keyboardShortcut("o"); Button(I18n.text("Play / Pause")){player.toggle()} } }
    }
}


