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


struct OMPSourceVersion:Identifiable{
    let version:String
    let sha:String
    let date:String
    let summary:String
    var id:String{sha}
}
final class OMPVersionUpdater:ObservableObject{
    @Published private(set) var versions:[OMPSourceVersion]=[]
    @Published private(set) var checking=false
    @Published private(set) var updating=false
    @Published private(set) var error=""
    @Published var selection=""
    @Published var automaticUpdates=UserDefaults.standard.bool(forKey:"media.automaticCIUpdates") {
        didSet {UserDefaults.standard.set(automaticUpdates,forKey:"media.automaticCIUpdates")}
    }
    private var lastAutomaticCheck=Date.distantPast
    private var lastAutomaticInstallAttempt=Date.distantPast
    private var forwardSHA:String?
    static let automaticChannel="nightly"
    private func isAutomaticUpgrade(_ candidate:OMPSourceVersion)->Bool{
        guard candidate.sha != currentSHA else{return false}
        let order=candidate.version.compare(currentVersion,options:.numeric)
        return order == .orderedDescending || (order == .orderedSame && forwardSHA==candidate.sha)
    }
    func automaticCheck(canInstall:@escaping()->Bool,beforeQuit:@escaping()->Void){
        guard automaticUpdates,worker==nil else{return}
        let channel=Self.automaticChannel
        func installIfIdle(){
            guard self.automaticUpdates,self.worker==nil,canInstall(),
                  let candidate=self.results[channel],self.isAutomaticUpgrade(candidate),
                  Date().timeIntervalSince(self.lastAutomaticInstallAttempt)>=900 else{return}
            self.lastAutomaticInstallAttempt=Date()
            self.install(channel,beforeQuit:beforeQuit,canQuit:{[weak self] in self?.automaticUpdates==true && canInstall()})
        }
        if Date().timeIntervalSince(lastAutomaticCheck)>=900{
            lastAutomaticCheck=Date()
            start(arguments:["list",channel],listing:true,channel:channel,afterList:installIfIdle)
        }else{installIfIdle()}
    }
    @Published private(set) var results:[String:OMPSourceVersion]=[:]
    private var worker:Process?
    private var quitTimer:Timer?
    var currentSHA:String{Bundle.main.object(forInfoDictionaryKey:"OMPSourceSHA") as? String ?? ""}
    var currentVersion:String{Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"}
    var latest:OMPSourceVersion?{versions.first}
    var chosen:OMPSourceVersion?{versions.first{$0.sha==selection}}
    var logURL:URL{
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OpenMediaPlayer-Update.log")
    }
    private func start(arguments:[String],listing:Bool,channel:String,beforeQuit:(()->Void)?=nil,canQuit:(()->Bool)?=nil,afterList:(()->Void)?=nil){
        guard worker==nil else{return}
        error=""
        if listing{results.removeValue(forKey:channel);if channel==Self.automaticChannel{forwardSHA=nil}}
        let fm=FileManager.default
        guard let resource=Bundle.main.url(forResource:"omp-updater",withExtension:"sh") else{
            error="Updater is unavailable in this build";return
        }
        let temp=fm.temporaryDirectory.appendingPathComponent("omp-updater-"+UUID().uuidString,isDirectory:true)
        do{
            try fm.createDirectory(at:temp,withIntermediateDirectories:false)
            let script=temp.appendingPathComponent("update.sh")
            try fm.copyItem(at:resource,to:script)
            let ready=temp.appendingPathComponent("ready")
            let output=listing ? temp.appendingPathComponent("versions.txt"):logURL
            try fm.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
            _=fm.createFile(atPath:output.path,contents:nil)
            let handle=try FileHandle(forWritingTo:output)
            try handle.truncate(atOffset:0)
            let process=Process()
            process.executableURL=URL(fileURLWithPath:"/bin/bash")
            // The staged script lives outside the bundle being replaced.
            // Remove it when the helper exits, even if the app has quit.
            process.arguments=["-c","dir=\"$1\"; shift; if [ \"$1\" = list ]; then /bin/bash \"$dir/update.sh\" \"$@\"; exit $?; fi; trap 'rm -rf -- \"$dir\"' EXIT; /bin/bash \"$dir/update.sh\" \"$@\"","omp-updater",temp.path]+arguments
            process.standardInput=FileHandle.nullDevice
            process.standardOutput=handle;process.standardError=handle
            var env=ProcessInfo.processInfo.environment
            env["OMP_GUI_PID"]=String(ProcessInfo.processInfo.processIdentifier)
            env["OMP_UPDATE_READY"]=ready.path
            env["OMP_CURRENT_SHA"]=currentSHA
            env["OMP_CURRENT_VERSION"]=currentVersion
            env.removeValue(forKey:"OMP_ALLOW_IDENTITY_MIGRATION")
            process.environment=env
            process.terminationHandler={[weak self] p in
                try? handle.close()
                let result=(try? String(contentsOf:output,encoding:.utf8)) ?? ""
                let status=p.terminationStatus
                DispatchQueue.main.async{
                    guard let self else{try? fm.removeItem(at:temp);return}
                    self.quitTimer?.invalidate();self.quitTimer=nil
                    self.worker=nil;self.checking=false;self.updating=false
                    if status != 0{
                        self.error=String(result.split(separator:"\n").suffix(5).joined(separator:"\n"))
                        if self.error.isEmpty{self.error="Update failed"}
                    }else if listing{
                        var seen=Set<String>()
                        self.versions=result.split(separator:"\n").compactMap{line in
                            let fields=line.split(separator:"\t",maxSplits:4,omittingEmptySubsequences:false).map(String.init)
                            guard fields.count==5,fields[0]=="OMP_VERSION",fields[2].count==40,seen.insert(fields[2]).inserted else{return nil}
                            return OMPSourceVersion(version:fields[1],sha:fields[2],date:fields[3],summary:fields[4])
                        }
                        if channel==Self.automaticChannel{
                            self.forwardSHA=result.split(separator:"\n").compactMap{line -> String? in
                                let fields=line.split(separator:"\t")
                                guard fields.count==2,fields[0]=="OMP_FORWARD_SHA" else{return nil}
                                return String(fields[1])
                            }.first
                        }
                        self.selection=self.latest?.sha ?? ""
                        if let latest=self.latest{self.results[channel]=latest}
                        if self.versions.isEmpty{self.error="No versions found"}
                    }
                    try? fm.removeItem(at:temp)
                    if status==0 && listing {afterList?()}
                }
            }
            checking=listing;updating = !listing
            worker=process
            do{try process.run()}catch{worker=nil;checking=false;updating=false;try? handle.close();try? fm.removeItem(at:temp);throw error}
            if !listing{
                quitTimer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true){[weak self] timer in
                    guard let self,self.updating else{timer.invalidate();return}
                    guard fm.fileExists(atPath:ready.path) else{return}
                    timer.invalidate()
                    // A user may resume playback while the DMG downloads. Leave
                    // the app running; the verified helper times out without replacing it.
                    guard canQuit?() ?? true else{return}
                    beforeQuit?()
                    NSApp.terminate(nil)
                }
            }
        }catch{self.error=error.localizedDescription;try? fm.removeItem(at:temp)}
    }
    func check(_ channel:String){start(arguments:["list",channel],listing:true,channel:channel)}
    func install(_ channel:String,beforeQuit:@escaping ()->Void,canQuit:(()->Bool)?=nil){
        guard let version=results[channel],version.sha != currentSHA else{return}
        start(arguments:["install",channel,version.sha,Bundle.main.bundleURL.standardizedFileURL.path],listing:false,channel:channel,beforeQuit:beforeQuit,canQuit:canQuit)
    }
}
struct OMPUpdateSettings:View{
    @ObservedObject var updater:OMPVersionUpdater
    let accent:Color
    let installed:Bool
    let beforeUpdate:()->Void
    @OMPState private var confirm=false
    @OMPState private var channel=OMPVersionUpdater.automaticChannel
    private var busy:Bool{updater.checking || updater.updating}
    private func channelRow(_ key:String,_ title:String,_ detail:String)->some View{
        VStack(alignment:.leading,spacing:6){
            HStack{
                Text(title).font(.headline)
                Spacer()
                Button(I18n.text(key=="stable" ? "Check latest Stable":"Check latest Nightly")){
                    channel=key;updater.check(key)
                }.disabled(busy)
            }
            Text(I18n.text(detail)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let v=updater.results[key]{
                HStack{
                    Text(v.version+" · "+String(v.sha.prefix(8))+" · "+v.date).font(.caption.monospaced())
                    Spacer()
                    if v.sha==updater.currentSHA{Text(I18n.text("You are up to date")).font(.caption)}
                    else{Button(I18n.text("Install DMG")){channel=key;confirm=true}.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent).disabled(busy || !installed)}
                }
            }
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text(I18n.text("Current version")).foregroundStyle(.secondary).font(.caption)
            Text(updater.currentVersion).font(.title2.bold())
            Text(String(updater.currentSHA.prefix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
            Divider()
            Toggle(I18n.text("Automatic updates"),isOn:$updater.automaticUpdates).disabled(!installed)
            channelRow("stable","Stable","Latest official release. May be older than Nightly.")
            Divider()
            channelRow("nightly","Nightly","Latest published DMG that passed CI on this build's channel.")
            Divider()
            Text(I18n.text("Updates install verified DMGs only. No source build. Existing signing identity is checked before replacement.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !installed{Text(I18n.text("Install the app in Applications before updating.")).font(.caption).foregroundStyle(.secondary)}
            if busy{HStack{ProgressView().controlSize(.small);Text(I18n.text(updater.updating ? "Downloading and verifying DMG…":"Check for updates")).font(.caption)}}
            if !updater.error.isEmpty{Text(updater.error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)}
            Button(I18n.text("Open update log")){NSWorkspace.shared.open(updater.logURL)}.disabled(!FileManager.default.fileExists(atPath:updater.logURL.path))
        }.padding(14).background(OMPControlSurface.card,in:RoundedRectangle(cornerRadius:12))
        .onAppear{if !busy {updater.check(OMPVersionUpdater.automaticChannel)}}
        .alert(I18n.text("Install DMG"),isPresented:$confirm){
            Button(I18n.text("Cancel"),role:.cancel){}
            Button(I18n.text("Install DMG")){beforeUpdate();updater.install(channel,beforeQuit:beforeUpdate)}
        }message:{Text(I18n.text("The app closes after verification and restarts automatically. Stable may be older and may not contain this updater."))}
    }
}
