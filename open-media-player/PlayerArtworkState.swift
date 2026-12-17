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

struct OMPSharedMediaViewport:Equatable{
    var transform=OMPViewportTransform()
    var referenceSize=CGSize.zero
    func mapped(to target:CGSize,mediaSize:CGSize,mode:String="fit")->OMPViewportTransform{
        var value=transform
        let tw=Double(target.width),th=Double(target.height)
        let rw=Double(referenceSize.width),rh=Double(referenceSize.height)
        guard tw>0,th>0 else{return value}
        let mw=Double(mediaSize.width),mh=Double(mediaSize.height)
        let fit=OMPViewportTransform.fittedSize(width:mw,height:mh,viewportWidth:tw,viewportHeight:th,mode:mode)
        if rw>0,rh>0{
            let source=OMPViewportTransform.fittedSize(width:mw,height:mh,viewportWidth:rw,viewportHeight:rh,mode:mode)
            let sourceRotation=value.rotationFit(width:source.0,height:source.1,viewportWidth:rw,viewportHeight:rh)
            let targetRotation=value.rotationFit(width:fit.0,height:fit.1,viewportWidth:tw,viewportHeight:th)
            let sourceWidth=source.0*sourceRotation
            let targetWidth=fit.0*targetRotation
            let ratio=sourceWidth>0 ? targetWidth/sourceWidth:min(tw/rw,th/rh)
            if ratio.isFinite,ratio>0{value.x *= ratio;value.y *= ratio}
        }
        value.constrain(width:fit.0,height:fit.1,viewportWidth:tw,viewportHeight:th)
        return value
    }
}
// Viewport updates belong to the media surface, not the library, sidebar,
// lyrics or transport. Both the local and TV surfaces observe this same model.
final class OMPMediaViewportState:ObservableObject{
    @Published var value=OMPSharedMediaViewport()
}
struct OMPMediaViewportReader<Content:View>:View{
    @ObservedObject var model:OMPMediaViewportState
    @ViewBuilder var content:(OMPSharedMediaViewport)->Content
    var body:some View{content(model.value)}
}
// Artwork is independent of the playback engine, library and navigation.
// Observe only actual artwork/backdrop consumers, including external TV.
final class OMPCoverState{
    private(set) var image:NSImage?
    // Deliver the actual image directly to the three artwork consumers.
    // CurrentValueSubject also supplies the latest value on reattachment.
    // Publication remains synchronous; there is no delayed artwork work
    // or benchmark-only path.
    private let subject=CurrentValueSubject<NSImage?,Never>(nil)
    var images:AnyPublisher<NSImage?,Never>{subject.eraseToAnyPublisher()}
    func setImage(_ next:NSImage?){
        guard image !== next else{return}
        var phase=OMPVideoSwipePhases.clock()
        image=next
        OMPVideoSwipePhases.mark("coverStore",&phase)
        subject.send(next)
        OMPVideoSwipePhases.mark("coverNotify",&phase)
    }
}
// Observe artwork with explicit presentation inputs rather than a closure
// capturing the entire player or TV view. Parent-driven layout can skip
// unchanged readers; model notifications still update the reader itself.
struct OMPCoverBackdropReader:View,Equatable{
    let model:OMPCoverState
    let songID:String?
    let reduceMotion:Bool
    var light=false
    var visible=true
    @OMPState private var image:NSImage?
    init(model:OMPCoverState,songID:String?,reduceMotion:Bool,light:Bool=false,visible:Bool=true){
        self.model=model;self.songID=songID;self.reduceMotion=reduceMotion;self.light=light;self.visible=visible
        _image=OMPState(initialValue:model.image)
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.model === rhs.model && lhs.songID==rhs.songID &&
        lhs.reduceMotion==rhs.reduceMotion && lhs.light==rhs.light && lhs.visible==rhs.visible
    }
    var body:some View{
        OMPCoverBackdrop(cover:image,songID:songID,reduceMotion:reduceMotion,light:light,visible:visible).equatable()
            .onReceive(model.images){next in if image !== next{image=next}}
    }
}

 // Share the same cover source across every tab and mounted utility window.
 // The native view owns only the already blurred texture, not the player graph.
struct OMPSharedNativeBackdrop:View,Equatable{
    let model:OMPCoverState
    let theme:String
    let music:Bool
    let utility:Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    @OMPState private var cover:NSImage?
    @OMPState private var prepared:NSImage?
    @OMPState private var preparedKey:Key?
    private struct Key:Hashable{
        let image:ObjectIdentifier?
        let light:Bool
        let utility:Bool
    }
    init(model:OMPCoverState,theme:String,music:Bool,utility:Bool=false){
        self.model=model;self.theme=theme;self.music=music;self.utility=utility
        _cover=OMPState(initialValue:model.image)
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.model === rhs.model && lhs.theme==rhs.theme && lhs.music==rhs.music && lhs.utility==rhs.utility
    }
    private var activeCover:NSImage?{music && !reduceTransparency ? cover:nil}
    private var light:Bool{theme=="Light Minimal"}
    private var key:Key{Key(image:activeCover.map{ObjectIdentifier($0)},light:light,utility:utility)}
    // Retain the last raster while the next cover is being prepared.
    private var displayedTexture:NSImage?{
        guard music,!reduceTransparency else{return nil}
        if preparedKey==key{return prepared}
        return OMPCoverBackdropTexture.cached(activeCover,light:light,utility:utility) ?? prepared
    }
    var body:some View{
        let currentKey=key
        let image=activeCover
        OMPNativeSharedBackdrop(theme:theme,texture:displayedTexture,animate:effectsEnabled && !reduceMotion && !reduceTransparency,utility:utility)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onReceive(model.images){next in if cover !== next{cover=next}}
            .task(id:currentKey){
                guard let image else{
                    if music && !reduceTransparency && prepared != nil{
                        try? await Task.sleep(nanoseconds:850_000_000)
                        guard !Task.isCancelled else{return}
                    }
                    prepared=nil;preparedKey=currentKey;return
                }
                let next=await OMPCoverBackdropTexture.prepare(image,light:light,utility:utility)
                guard !Task.isCancelled else{return}
                prepared=next;preparedKey=currentKey
            }
    }
}
struct OMPAlbumCoverReader:View,Equatable{
    let model:OMPCoverState
    let size:CGFloat
    let accent:Color
    let panel:Color
    let spectrum:OMPSpectrumView?
    let songID:String?
    let artworkPending:Bool
    var skipTrackCrossfade=false
    var djCat:NSImage?=nil
    @OMPState private var image:NSImage?
    init(model:OMPCoverState,size:CGFloat,accent:Color,panel:Color,spectrum:OMPSpectrumView?,songID:String?,
         artworkPending:Bool,skipTrackCrossfade:Bool=false,djCat:NSImage?=nil){
        self.model=model;self.size=size;self.accent=accent;self.panel=panel;self.spectrum=spectrum;self.songID=songID
        self.artworkPending=artworkPending;self.skipTrackCrossfade=skipTrackCrossfade;self.djCat=djCat
        _image=OMPState(initialValue:model.image)
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.model === rhs.model && lhs.size==rhs.size && lhs.accent==rhs.accent &&
        lhs.panel==rhs.panel && lhs.spectrum==rhs.spectrum && lhs.songID==rhs.songID &&
        lhs.artworkPending==rhs.artworkPending && lhs.skipTrackCrossfade==rhs.skipTrackCrossfade &&
        lhs.djCat === rhs.djCat
    }
    var body:some View{
        // Read the model synchronously for a swipe handoff; the subscribed
        // image still drives redraws when the incoming artwork arrives.
        let observedImage=image
        OMPAlbumArtwork(size:size,cover:skipTrackCrossfade ? model.image:observedImage,accent:accent,panel:panel,record:true,
            spectrum:spectrum,songID:songID,artworkPending:artworkPending,
            skipTrackCrossfade:skipTrackCrossfade,djCat:djCat).equatable()
            .onReceive(model.images){next in if image !== next{image=next}}
    }
}
// System volume follows the current macOS output, using the same HAL
// virtual-main/master/stereo routes and readback policy as UE BOOM Control.
// All device I/O is serialized off the UI thread. Only the displayed volume
// is published, so keyboard/Control Center changes do not rebuild the player.
// Metadata status is displayed only by the subtitle sheet. Keep it out
// of the broad player invalidation path during media switching.
final class OMPMetadataStatus:ObservableObject{
    @Published var value=""
}
struct OMPMetadataStatusLabel:View{
    @ObservedObject var model:OMPMetadataStatus
    let language:String
    var body:some View{
        Text(I18n.message(model.value)).font(.caption).foregroundStyle(.secondary)
    }
}
// A separate short-lived observer: a zero clock is not required, but
// positive clock progress during continuous native output loss is.
struct OMPStartupNativeRefresh {
    let generation:UUID
    let deadline:Double
    private var previousBufferingClock:Double?
    init(generation:UUID,deadline:Double){self.generation=generation;self.deadline=deadline}
    mutating func allowsPlayback(playing:Bool,buffering:Bool,running:Bool,pending:Bool,actual:Double)->Bool{
        guard running,!pending,actual.isFinite,actual>=0 else{previousBufferingClock=nil;return false}
        if playing{previousBufferingClock=nil;return true}
        guard buffering else{previousBufferingClock=nil;return false}
        let previous=previousBufferingClock
        previousBufferingClock=actual
        return previous.map{actual-$0>=0.1} ?? false
    }
    func target(now:Double,actual:Double,length:Double)->Float?{
        guard now.isFinite,now<deadline,actual.isFinite,length.isFinite,
              length>=8,actual>=1.5,actual<length-2 else{return nil}
        return Float(actual/length)
    }
}
struct OMPStartupNativeLoss {
    private var sawOutput=false
    private var lossSince:Double?
    private var lossClock:Double=0
    private var samples=0
    private var lastClock:Double?
    // Temporary ineligibility breaks continuity, not the evidence that
    // this same playback session has already produced native output.
    mutating func interrupt(output:Bool=false){
        sawOutput = sawOutput || output
        lossSince=nil;samples=0;lastClock=nil
    }
    mutating func observe(now:Double,clock:Double,output:Bool)->Bool{
        guard now.isFinite,clock.isFinite,clock>=0 else{interrupt();return false}
        if output{interrupt(output:true);return false}
        if !sawOutput && clock<0.5{interrupt();return false}
        let previousClock=lastClock
        lastClock=clock
        if lossSince==nil || now<(lossSince ?? now) || clock<(previousClock ?? lossClock){
            lossSince=now;lossClock=clock;samples=1;return false
        }
        samples+=1
        let span=now-(lossSince ?? now)
        let advance=clock-lossClock
        return samples>=4 && (sawOutput ? (span>=0.9 && advance>=0.1) : (span>=1.5 && advance>=0.5))
    }
}
