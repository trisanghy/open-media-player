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

final class OMPFullscreenIdle{var last=0.0;var mouse=NSPoint(x:-1,y:-1)}
// The transport thumbnail is stable between cover/theme/size changes.
// Preserve its original transition and avoid retaining a full PlayerView.
// Observe cover changes inside the smallest transport-specific view.
// No closure captures PlayerView or its navigation / playback dependencies.
struct OMPTransportCoverReader:View,Equatable{
    let model:OMPCoverState
    let size:CGFloat
    let accent:Color
    let panel:Color
    let light:Bool
    let reduceMotion:Bool
    @OMPState private var image:NSImage?
    init(model:OMPCoverState,size:CGFloat,accent:Color,panel:Color,light:Bool,reduceMotion:Bool){
        self.model=model;self.size=size;self.accent=accent;self.panel=panel;self.light=light;self.reduceMotion=reduceMotion
        _image=OMPState(initialValue:model.image)
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.model === rhs.model && lhs.size==rhs.size && lhs.accent==rhs.accent &&
        lhs.panel==rhs.panel && lhs.light==rhs.light && lhs.reduceMotion==rhs.reduceMotion
    }
    var body:some View{
        OMPTransportArtwork(size:size,cover:image,accent:accent,panel:panel,
            light:light,reduceMotion:reduceMotion).equatable()
            .onReceive(model.images){next in if image !== next{image=next}}
    }
}
struct OMPTransportArtwork:View,Equatable{
    let size:CGFloat
    let cover:NSImage?
    let accent:Color
    let panel:Color
    let light:Bool
    let reduceMotion:Bool
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.size==rhs.size && lhs.cover === rhs.cover && lhs.accent==rhs.accent &&
        lhs.panel==rhs.panel && lhs.light==rhs.light && lhs.reduceMotion==rhs.reduceMotion
    }
    var body:some View{
        ZStack{
            // Stable background: only artwork content transitions.
            RoundedRectangle(cornerRadius:size*0.09).fill(LinearGradient(colors:[accent.opacity(0.85),panel,accent.opacity(0.42)],startPoint:.topLeading,endPoint:.bottomTrailing))
            ZStack{
                Circle().fill(accent.opacity(0.23)).frame(width:size*0.85).blur(radius:size*0.09).offset(x:size*0.32,y:size*0.29)
                Image(systemName:"music.note").font(.system(size:size*0.35,weight:.medium)).foregroundStyle(light ? accent:Color.white.opacity(0.9))
            }.opacity(cover == nil ? 1:0)
            if let cover=cover{
                Image(nsImage:cover).resizable().scaledToFill().frame(width:size,height:size).clipped()
                    .id(ObjectIdentifier(cover)).transition(.opacity)
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size*0.09))
            .overlay(RoundedRectangle(cornerRadius:size*0.09).strokeBorder(Color.primary.opacity(0.08),lineWidth:1))
            .animation(reduceMotion ? nil:.easeInOut(duration:0.24),value:cover.map{ObjectIdentifier($0)})
    }
}
@MainActor
final class OMPMusicPresentationPreferences:ObservableObject{
    static let shared=OMPMusicPresentationPreferences()
    private static let persistence=DispatchQueue(label:"org.openprojects.mediaplayer.musicPresentation",qos:.utility)
    private let defaults=UserDefaults.standard
    private var persistWork:DispatchWorkItem?
    // Session-only diagnostic override; never stored in UserDefaults.
    @Published var benchmarkSpectrumSuppressed=false
    @Published var benchmarkSpectrumRenderSuppressed=false
    @Published var spectrumEnabled:Bool{
        didSet{
            guard spectrumEnabled != oldValue else{return}
            schedulePersist()
        }
    }
    @Published var spectrumStyle:Int{
        didSet{
            guard spectrumStyle != oldValue else{return}
            schedulePersist()
        }
    }
    @Published var showLyrics:Bool{
        didSet{
            guard showLyrics != oldValue else{return}
            schedulePersist()
        }
    }
    private init(){
        self.spectrumEnabled=defaults.object(forKey:"media.spectrum.enabled") != nil ? defaults.bool(forKey:"media.spectrum.enabled") : true
        self.spectrumStyle=defaults.object(forKey:"media.spectrum.style") != nil ? defaults.integer(forKey:"media.spectrum.style") : 1
        self.showLyrics=defaults.object(forKey:"media.view.showLyrics.v1") != nil ? defaults.bool(forKey:"media.view.showLyrics.v1") : true
    }
    private func schedulePersist(){
        persistWork?.cancel()
        let enabled=spectrumEnabled,style=spectrumStyle,lyrics=showLyrics
        let work=DispatchWorkItem{[weak self] in
            self?.persistWork=nil
            Self.persistence.async{
                let store=UserDefaults.standard
                store.set(enabled,forKey:"media.spectrum.enabled")
                store.set(style,forKey:"media.spectrum.style")
                store.set(lyrics,forKey:"media.view.showLyrics.v1")
            }
        }
        persistWork=work
        DispatchQueue.main.async(execute:work)
    }
}

struct OMPMusicPresentationReader<Content:View>:View{
    @ObservedObject private var prefs=OMPMusicPresentationPreferences.shared
    @ViewBuilder let content:(OMPMusicPresentationPreferences,ObservedObject<OMPMusicPresentationPreferences>.Wrapper)->Content
    var body:some View{content(prefs,$prefs)}
}

// Action-scoped synchronous view construction only; not AppKit layout or FPS.
enum OMPLibraryRegionPhases{
    private static var active=false
    private static var actionStart=0.0
    private static var totals:[String:Double]=[:]
    private static var counts:[String:Int]=[:]
    private static var maxima:[String:Double]=[:]
    private static var timedPeaks:[String:[String:Double]]=[:]
    static func begin(){
        totals.removeAll(keepingCapacity:true);counts.removeAll(keepingCapacity:true);maxima.removeAll(keepingCapacity:true)
        timedPeaks.removeAll(keepingCapacity:true);actionStart=ProcessInfo.processInfo.systemUptime;active=true
    }
    static func record(_ key:String,_ ms:Double){
        guard active else{return}
        totals[key,default:0]+=ms
        counts[key,default:0]+=1
        maxima[key]=max(maxima[key] ?? 0,ms)
    }
    // Bounded, action-relative diagnostics for synchronous scroll-memory work.
    // Keep the clock and allocations off the ordinary, unmeasured UI path.
    static func clock()->Double?{active ? ProcessInfo.processInfo.systemUptime:nil}
    static func recordSince(_ key:String,_ started:Double?){
        guard active,let started,started>=actionStart else{return}
        let end=ProcessInfo.processInfo.systemUptime
        let ms=(end-started)*1000
        if ms>(timedPeaks[key]?["durationMs"] ?? -1){
            timedPeaks[key]=["durationMs":ms,"startOffsetMs":(started-actionStart)*1000,"endOffsetMs":(end-actionStart)*1000]
        }
        record(key,ms)
    }
    static func finish()->[String:Any]{
        active=false
        return ["totalMs":totals,"count":counts,"maxMs":maxima,"timedPeakOffsetsMs":timedPeaks]
    }
}

struct OMPPlayerDeferredRegion:View{
    private let prepared:AnyView?
    private let build:()->AnyView
    init(eager:Bool,build:@escaping()->AnyView){
        self.build=build
        prepared=eager ? build():nil
    }
    var body:some View{prepared ?? build()}
}

// Shared process-local experiment registry. No preference writes or production
// behavior change; the original timing arms remain readable for diagnostics.
enum OMPStartupVariant {
    static let timing:[String:Int] = {
        let defaults=["transportStartMs":120,"transportLimitMs":375,"libraryDelayMs":250,"modalDelayMs":1200,"controlsClockGate":0,"scanClockGate":0,"transportClockGate":0,"displayDelayMs":0,"lanDelayMs":0,"headerDelayMs":0,"shellColumnStack":0,"shellRowStack":0]
        let allowed:[String:Set<Int>]=["transportStartMs":[40,120,220],"transportLimitMs":[375,650],"libraryDelayMs":[250,500],"modalDelayMs":[1200,1600],"controlsClockGate":[0,1],"scanClockGate":[0,1],"transportClockGate":[0,1],"displayDelayMs":[0,300],"lanDelayMs":[0,300],"headerDelayMs":[0,180,360],"shellColumnStack":[0,1],"shellRowStack":[0,1]]
        let args=ProcessInfo.processInfo.arguments
        guard args.contains("--omp-benchmark-dir") else{return defaults}
        var timing=defaults
        for (key,values) in allowed{
            let flag="--omp-variant-"+key
            if let i=args.firstIndex(of:flag),i+1<args.count,let n=Int(args[i+1]),values.contains(n){timing[key]=n}
        }
        return timing
    }()
    static func enabled(_ key:String)->Bool{timing[key]==1}
    static func shellModes(fixed:Bool,width:CGFloat,columnStack:Bool,rowStack:Bool)->(column:Bool,row:Bool){
        (fixed && !columnStack,fixed && width>=240 && !rowStack)
    }
}

