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


// Cache a true area-average separately from the dominant record tint.
enum OMPCoverAverageTint{
    private static let cache:NSCache<NSImage,NSColor>={let c=NSCache<NSImage,NSColor>();c.countLimit=64;return c}()
    static func color(_ image:NSImage?)->NSColor?{
        guard let image else{return nil}
        if let hit=cache.object(forKey:image){return hit}
        guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),let space=CGColorSpace(name:CGColorSpace.sRGB),
              let bitmap=CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),let data=bitmap.data else{return nil}
        bitmap.interpolationQuality = .high
        bitmap.draw(cg,in:CGRect(x:0,y:0,width:16,height:16))
        let bytes=data.assumingMemoryBound(to:UInt8.self)
        var r=0.0,g=0.0,b=0.0,a=0.0
        for i in stride(from:0,to:1024,by:4){r+=Double(bytes[i]);g+=Double(bytes[i+1]);b+=Double(bytes[i+2]);a+=Double(bytes[i+3])}
        guard a>0 else{return nil}
        let color=NSColor(srgbRed:CGFloat(min(1,r/a)),green:CGFloat(min(1,g/a)),blue:CGFloat(min(1,b/a)),alpha:1)
        cache.setObject(color,forKey:image);return color
    }
}
private enum OMPRecordTint {
    private static let cache: NSCache<NSImage, NSColor> = {
        let value=NSCache<NSImage, NSColor>();value.countLimit=96;return value
    }()
    static func color(_ image:NSImage?) -> NSColor? {
        guard let image else{return nil}
        if let cached=cache.object(forKey:image){return cached}
        let side=24
        guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let ctx=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let raw=ctx.data else{return nil}
        ctx.interpolationQuality = .medium
        ctx.draw(cg,in:CGRect(x:0,y:0,width:side,height:side))
        let pixels=raw.assumingMemoryBound(to:UInt8.self)
        var bins:[Int:(weight:Double,r:Double,g:Double,b:Double,count:Double)]=[:]
        for i in stride(from:0,to:side*side*4,by:4){
            guard pixels[i+3]>220 else{continue}
            let r=Double(pixels[i])/255,g=Double(pixels[i+1])/255,b=Double(pixels[i+2])/255
            let hi=max(r,max(g,b)),lo=min(r,min(g,b))
            let weight=0.15+2.5*(hi-lo)*(hi>0.12 ? 1:0.3)
            let key=(Int(r*7.99)*64)+(Int(g*7.99)*8)+Int(b*7.99)
            let old=bins[key] ?? (weight:0,r:0,g:0,b:0,count:0)
            bins[key]=(old.weight+weight,old.r+r,old.g+g,old.b+b,old.count+1)
        }
        guard let best=bins.values.max(by:{$0.weight<$1.weight}),best.count>0 else{return nil}
        let value=NSColor(srgbRed:CGFloat(best.r/best.count),green:CGFloat(best.g/best.count),blue:CGFloat(best.b/best.count),alpha:1)
        cache.setObject(value,forKey:image);return value
    }
    static func gradient(_ image:NSImage?) -> [Color] {
        guard let c=color(image) else{return [Color(white:0.19),Color(white:0.055),Color(white:0.15)]}
        func shade(_ factor:CGFloat,_ base:CGFloat)->Color{
            Color(red:Double(c.redComponent*factor+base),green:Double(c.greenComponent*factor+base),blue:Double(c.blueComponent*factor+base))
        }
        return [shade(0.70,0.06),shade(0.28,0.025),shade(0.51,0.04)]
    }
}
// Align the music metadata with the square sleeve, not the wider sleeve + record.
private extension HorizontalAlignment{
    private enum OMPAlbumSleeveCenter:AlignmentID{
        static func defaultValue(in dimensions:ViewDimensions)->CGFloat{
            dimensions[HorizontalAlignment.center]
        }
    }
    static let ompAlbumSleeveCenter=HorizontalAlignment(OMPAlbumSleeveCenter.self)
}
// The record's grooves, tint and center never depend on playback time.
// Keep the optional animated spectrum outside this equatable subtree.
private struct OMPRecordSurface:View,Equatable{
    let size:CGFloat
    let cover:NSImage?
    let panel:Color
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.size==rhs.size && lhs.cover === rhs.cover && lhs.panel==rhs.panel
    }
    var body:some View{
        ZStack{
            Circle().fill(LinearGradient(colors:OMPRecordTint.gradient(cover),startPoint:.topLeading,endPoint:.bottomTrailing))
            ForEach(0..<9){i in Circle().strokeBorder(Color.white.opacity(0.045),lineWidth:1).padding(CGFloat(i+2)*size*0.035)}
            Circle().fill(panel).frame(width:size*0.24,height:size*0.24)
            Circle().fill(Color(white:0.12)).frame(width:size*0.025,height:size*0.025)
        }.frame(width:size*0.91,height:size*0.91)
    }
}
// DJ easter egg: only the interactive music artwork owns the gesture and image.
// No timer or image decoding runs until a five-second press succeeds.
// Text is laid out on the existing record's lower arc, not a new disc.
// No clock subscription or animation loop; this view exists only in DJ mode.
// Embedded offline artwork. Decode once at startup; no file lookup,
// network request or per-frame drawing when the secret is revealed.
private enum OMPDJAssets{
    static let address="trisanghy.github.io"
    static let homepageURL=URL(string:"https://trisanghy.github.io/")!
    private static let catPNG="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"
    static let cat:NSImage?={
        guard let bytes=Data(base64Encoded:catPNG),
              let source=CGImageSourceCreateWithData(bytes as CFData,nil),
              let cg=CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else{return nil}
        return NSImage(cgImage:cg,size:NSSize(width:CGFloat(cg.width),height:CGFloat(cg.height)))
    }()
    static let homepage:NSImage={
        let width:CGFloat=760,height:CGFloat=250
        let image=NSImage(size:NSSize(width:width,height:height))
        image.lockFocus()
        defer{image.unlockFocus()}
        guard let ctx=NSGraphicsContext.current?.cgContext else{return image}
        ctx.clear(CGRect(x:0,y:0,width:width,height:height))
        let letters=Array(address)
        let font=NSFont.monospacedSystemFont(ofSize:49,weight:.semibold)
        for (index,letter) in letters.enumerated(){
            let fraction=CGFloat(index)/CGFloat(max(1,letters.count-1))
            let angle=(fraction-0.5)*1.64
            let color=NSColor(calibratedHue:0.91-fraction*0.40,saturation:0.82,brightness:1,alpha:1)
            let text=NSAttributedString(string:String(letter),attributes:[.font:font,.foregroundColor:color])
            let bounds=text.size()
            ctx.saveGState()
            ctx.translateBy(x:width/2+360*sin(angle),y:height-32-360*(cos(angle)-cos(0.82)))
            ctx.rotate(by:angle)
            ctx.setShadow(offset:.zero,blur:9,color:color.withAlphaComponent(0.55).cgColor)
            text.draw(at:NSPoint(x:-bounds.width/2,y:-bounds.height/2))
            ctx.restoreGState()
        }
        return image
    }()
    static func preload(){_ = cat;_ = homepage}
}
private struct OMPDJHomepageLink:View{
    let size:CGFloat
    var body:some View{
        Link(destination:OMPDJAssets.homepageURL){
            Image(nsImage:OMPDJAssets.homepage).resizable()
                .frame(width:size*0.76,height:size*0.25)
                .contentShape(Rectangle()).accessibilityHidden(true)
        }.buttonStyle(.plain)
            .accessibilityLabel(OMPDJAssets.address)
            .help(OMPDJAssets.address)
    }
}
struct OMPInteractiveMusicArtwork<Content:View>:View{
    let songID:String?
    let size:CGFloat
    let reduceMotion:Bool
    let playback:()->Void
    @ViewBuilder var content:(NSImage?)->Content
    @OMPState private var cat:NSImage?
    @OMPState private var revealedSongID:String?
    @GestureState private var gestureDown=false
    @OMPState private var pressToken:UUID?
    @OMPState private var pressSongID:String?
    @OMPState private var pressStarted:TimeInterval?
    @OMPState private var pressCancelled=false
    @OMPState private var longPressConsumed=false
    private var visibleCat:NSImage?{revealedSongID==songID ? cat:nil}
    private var pressed:Bool{gestureDown && !pressCancelled && !longPressConsumed && visibleCat==nil && !reduceMotion}
    private func reveal(){
        guard let songID,visibleCat==nil else{return}
        // Decode the optional artwork and draw its link only on demand,
        // before starting the reveal animation. Static assets stay cached.
        OMPDJAssets.preload()
        guard let image=OMPDJAssets.cat else{return}
        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.65)){cat=image;revealedSongID=songID}
    }
    private func clearPress(){
        pressToken=nil;pressSongID=nil;pressStarted=nil;pressCancelled=false;longPressConsumed=false
    }
    private func reset(){clearPress();cat=nil;revealedSongID=nil}
    var body:some View{
        content(visibleCat)
            .scaleEffect(pressed ? 0.975:1)
            .brightness(pressed ? -0.075:0)
            .animation(reduceMotion ? nil:.easeOut(duration:pressed ? 0.08:0.16),value:pressed)
            .overlay{
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0)
                        .updating($gestureDown){_,state,_ in state=true}
                        .onChanged{value in
                            if pressStarted==nil{
                                pressStarted=ProcessInfo.processInfo.systemUptime
                                pressSongID=songID;pressToken=UUID()
                            }
                            if hypot(value.translation.width,value.translation.height)>12{
                                if !pressCancelled{pressCancelled=true;pressToken=nil}
                            }
                        }
                        .onEnded{value in
                            guard let start=pressStarted else{return}
                            let valid=pressSongID==songID && !pressCancelled && hypot(value.translation.width,value.translation.height)<=12
                            let consumed=longPressConsumed
                            clearPress()
                            guard valid,!consumed else{return}
                            if ProcessInfo.processInfo.systemUptime-start>=5{reveal()}
                            else{playback()}
                        })
                    .id(songID)
                    .accessibilityHidden(true)
            }
            .task(id:pressToken){
                guard let token=pressToken else{return}
                try? await Task.sleep(nanoseconds:5_000_000_000)
                guard !Task.isCancelled,pressToken==token,gestureDown,!pressCancelled,pressSongID==songID else{return}
                longPressConsumed=true
                reveal()
            }
            .onChange(of:gestureDown){down in
                // Gesture cancellation may not call onEnded. Defer cleanup
                // until after the normal mouse-up handler has had its turn.
                if !down,let start=pressStarted{
                    DispatchQueue.main.async{
                        if !gestureDown,pressStarted==start{clearPress()}
                    }
                }
            }
            .accessibilityElement(children:.ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(I18n.text("Play / Pause"))
            .accessibilityAction{playback()}
            .overlay(alignment:.topLeading){
                if visibleCat != nil{
                    OMPDJHomepageLink(size:size)
                        .offset(x:size*0.275,y:size*0.64)
                        .transition(.opacity)
                }
            }
            .onChange(of:songID){_ in reset()}
            .onDisappear{reset()}
    }
}
struct OMPAlbumArtwork:View,Equatable{
    let size:CGFloat
    let cover:NSImage?
    let accent:Color
    let panel:Color
    var record=false
    var spectrum:OMPSpectrumView?=nil
    var songID:String?=nil
    var artworkPending=false
    var skipTrackCrossfade=false
    var preview=false
    var djCat:NSImage?=nil
    @OMPState private var baseSongID:String?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    @OMPState private var baseArt:NSImage?
    @OMPState private var nextArt:NSImage?
    @OMPState private var nextOpacity:Double=0
    @OMPState private var transitioning=false
    @OMPState private var initialized=false
    // Parent playback updates must not rebuild an unchanged artwork subtree.
    // Keep local crossfade state and environment-driven changes independent.
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.size==rhs.size && lhs.cover === rhs.cover &&
        lhs.accent==rhs.accent && lhs.panel==rhs.panel &&
        lhs.record==rhs.record && lhs.spectrum==rhs.spectrum &&
        lhs.songID==rhs.songID && lhs.artworkPending==rhs.artworkPending &&
        lhs.skipTrackCrossfade==rhs.skipTrackCrossfade && lhs.preview==rhs.preview && lhs.djCat === rhs.djCat
    }
    private var reduceMotion:Bool{systemReduceMotion || !effectsEnabled}
    private var artworkKey:String{
        (songID ?? "")+"|"+String(cover.map{ObjectIdentifier($0).hashValue} ?? 0)+"|"+String(reduceMotion)+"|"+String(artworkPending)+"|"+String(skipTrackCrossfade)+"|"+String(preview)
    }
    private func artworkLayer(_ image:NSImage?)->some View{
        ZStack{
            // A complete opaque layer, even for transparent artwork.
            panel
            if let image{
                Image(nsImage:image).resizable().scaledToFill().frame(width:size,height:size).clipped()
            }else{
                LinearGradient(colors:[accent.opacity(0.85),panel,accent.opacity(0.42)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Circle().fill(accent.opacity(0.23)).frame(width:size*0.85).blur(radius:size*0.09).offset(x:size*0.32,y:size*0.29)
                if !preview && !artworkPending{Image(systemName:"music.note").font(.system(size:size*0.35,weight:.medium)).foregroundStyle(Color.primary.opacity(0.9))}
            }
        }.frame(width:size,height:size).clipped()
    }
    // Swipe motion already supplies a transition. Render the incoming
    // artwork directly, including nil while a cold cover is loading, so
    // the previous song cannot appear under the new song title.
    private var directArtwork:Bool{preview || skipTrackCrossfade || reduceMotion}
    private var sleeve:some View{
        ZStack{
            artworkLayer(directArtwork || !initialized ? cover:baseArt)
            if !directArtwork && transitioning{
                artworkLayer(nextArt).opacity(nextOpacity)
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size*0.09))
            .overlay(RoundedRectangle(cornerRadius:size*0.09).strokeBorder(Color.primary.opacity(0.08),lineWidth:1))
            .task(id:artworkKey){
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                if !initialized || directArtwork{
                    withTransaction(tx){baseArt=cover;nextArt=nil;nextOpacity=0;transitioning=false;initialized=true;baseSongID=songID}
                    return
                }
                // Ordinary non-swipe transitions may retain artwork while
                // lookup is pending. Swipe and preview paths returned above.
                if cover==nil && artworkPending{return}
                if cover==nil{
                    try? await Task.sleep(nanoseconds:850_000_000)
                    guard !Task.isCancelled else{return}
                }
                if transitioning{
                    withTransaction(tx){baseArt=nextArt;nextArt=nil;nextOpacity=0;transitioning=false}
                }
                baseSongID=songID
                if baseArt === cover{return}
                withTransaction(tx){nextArt=cover;nextOpacity=0;transitioning=true}
                // Give SwiftUI one display interval to mount the new opaque layer.
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled else{return}
                withAnimation(.easeInOut(duration:0.22)){nextOpacity=1}
                try? await Task.sleep(nanoseconds:240_000_000)
                guard !Task.isCancelled else{return}
                withTransaction(tx){baseArt=cover;nextArt=nil;nextOpacity=0;transitioning=false}
            }
    }
    var body:some View{
        if record{
            ZStack(alignment:.leading){
                OMPRecordSurface(size:size,cover:cover,panel:panel).equatable()
                    .overlay{if let spectrum{spectrum.equatable().frame(width:size*1.13,height:size*1.13)}}
                    .offset(x:size*0.20)
                sleeve.shadow(color:.black.opacity(0.23),radius:10,x:0,y:5)
                    .opacity(djCat == nil ? 1:0)
                if let djCat{
                    // The original record remains at its existing offset/size.
                    // The cat's extended paws overlap its upper half.
                    Image(nsImage:djCat).resizable().scaledToFit()
                        .frame(width:size*0.60,height:size*0.62)
                        .offset(x:size*0.355,y:-size*0.19)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }.frame(width:size*(spectrum == nil ? 1.12:1.24),height:size,alignment:.leading).accessibilityHidden(true)
        }else{sleeve}
    }
}

// Prepare a tiny, cover-keyed blurred texture once instead of applying a
// large SwiftUI blur to the whole window on every presentation or resize.
enum OMPCoverBackdropTexture{
    private static func makeCache()->NSCache<NSImage,NSImage>{
        let cache=NSCache<NSImage,NSImage>()
        cache.countLimit=6;cache.totalCostLimit=1024*1024
        return cache
    }
    private static let darkCache=makeCache()
    private static let lightCache=makeCache()
    private static let utilityDarkCache=makeCache()
    private static let utilityLightCache=makeCache()
    private static func cache(light:Bool,utility:Bool)->NSCache<NSImage,NSImage>{
        utility ? (light ? utilityLightCache:utilityDarkCache):(light ? lightCache:darkCache)
    }
    static func purgeCaches(){darkCache.removeAllObjects();lightCache.removeAllObjects();utilityDarkCache.removeAllObjects();utilityLightCache.removeAllObjects()}
    private static let context=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])
    static func cached(_ cover:NSImage?,light:Bool,utility:Bool=false)->NSImage?{
        guard let cover else{return nil}
        return cache(light:light,utility:utility).object(forKey:cover)
    }
    private static func render(_ source:CGImage,light:Bool,utility:Bool)->CGImage?{
        let scale=128.0/Double(max(source.width,source.height))
        let width=max(1,Int((Double(source.width)*scale).rounded()))
        let height=max(1,Int((Double(source.height)*scale).rounded()))
        guard let space=CGColorSpace(name:CGColorSpace.sRGB),
              let bitmap=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
                  bytesPerRow:width*4,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
        let bounds=CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height))
        bitmap.setFillColor(gray:light ? 0.94:0.075,alpha:1)
        bitmap.fill(bounds)
        bitmap.interpolationQuality = .medium
        bitmap.draw(source,in:bounds)
        guard let small=bitmap.makeImage() else{return nil}
        let input=CIImage(cgImage:small)
        let filtered=input.clampedToExtent().applyingFilter("CIGaussianBlur",
            parameters:[kCIInputRadiusKey:Double(max(width,height))*(utility ? (light ? 0.30:0.35):(light ? 0.18:0.21))]).cropped(to:input.extent)
        return context.createCGImage(filtered,from:input.extent)
    }
    private struct PreparationKey:Hashable{
        let cover:ObjectIdentifier
        let light:Bool
        let utility:Bool
    }
    // All visible consumers await the same bounded raster job. Opening a
    // utility window during a song change must not enqueue another CI blur.
    @MainActor private static var inFlight:[PreparationKey:Task<NSImage?,Never>]=[:]
    @MainActor static func prepare(_ cover:NSImage,light:Bool,utility:Bool=false) async ->NSImage?{
        if let hit=cached(cover,light:light,utility:utility){return hit}
        let key=PreparationKey(cover:ObjectIdentifier(cover),light:light,utility:utility)
        if let pending=inFlight[key]{return await pending.value}
        let job=Task { @MainActor () -> NSImage? in
            guard let source=cover.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return nil}
            let rendered=await Task.detached(priority:.utility){render(source,light:light,utility:utility)}.value
            guard let rendered else{return nil}
            let image=NSImage(cgImage:rendered,size:NSSize(width:CGFloat(rendered.width),height:CGFloat(rendered.height)))
            cache(light:light,utility:utility).setObject(image,forKey:cover,cost:rendered.width*rendered.height*4)
            return image
        }
        inFlight[key]=job
        let result=await job.value
        inFlight[key]=nil
        return result
    }
}
struct OMPCoverBackdrop:View,Equatable{
    let cover:NSImage?
    let songID:String?
    let reduceMotion:Bool
    var light=false
    var visible=true
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.cover === rhs.cover && lhs.songID==rhs.songID &&
            lhs.reduceMotion==rhs.reduceMotion && lhs.light==rhs.light && lhs.visible==rhs.visible
    }
    private struct TextureKey:Hashable{
        let songID:String?
        let coverID:ObjectIdentifier?
        let light:Bool
    }
    private struct PreparationKey:Hashable{
        let texture:TextureKey
        let visible:Bool
        let reduceMotion:Bool
    }
    @OMPState private var prepared:NSImage?
    @OMPState private var preparedKey:TextureKey?
    @OMPState private var textureOpacity:Double=1
    private var textureKey:TextureKey{
        TextureKey(songID:songID,coverID:cover.map{ObjectIdentifier($0)},light:light)
    }
    private var preparationKey:PreparationKey{
        PreparationKey(texture:textureKey,visible:visible,reduceMotion:reduceMotion)
    }
    private func layer(_ image:NSImage,size:CGSize)->some View{
        // Preserve the complete color field of the cover across any aspect
        // ratio. The expensive blur is already baked into a tiny texture.
        Image(nsImage:image).resizable().interpolation(.high)
            .frame(width:size.width,height:size.height)
    }
    var body:some View{
        Group{
            if visible{
                GeometryReader{geo in
                    ZStack{
                        Color(white:light ? 0.94:0.075)
                        if let cover{
                            // Never show a retained texture belonging to a
                            // different song, image revision or theme.
                            let current=preparedKey==textureKey ? prepared:nil
                            if let current{
                                if textureOpacity<1{
                                    LinearGradient(colors:OMPRecordTint.gradient(cover),startPoint:.topLeading,endPoint:.bottomTrailing)
                                }
                                layer(current,size:geo.size).opacity(textureOpacity)
                            }else if let cached=OMPCoverBackdropTexture.cached(cover,light:light){
                                layer(cached,size:geo.size)
                            }else{
                                LinearGradient(colors:OMPRecordTint.gradient(cover),startPoint:.topLeading,endPoint:.bottomTrailing)
                            }
                        }
                        if light{
                            Color.white.opacity(0.50)
                            LinearGradient(colors:[.white.opacity(0.02),.white.opacity(0.10)],startPoint:.top,endPoint:.bottom)
                        }else{
                            Color.black.opacity(0.34)
                            LinearGradient(colors:[.black.opacity(0.06),.black.opacity(0.20)],startPoint:.top,endPoint:.bottom)
                        }
                    }.frame(width:geo.size.width,height:geo.size.height).clipped()
                }
            }else{Color.clear}
        }.allowsHitTesting(false).accessibilityHidden(true)
        .task(id:preparationKey){
            let key=textureKey
            var tx=Transaction(animation:nil);tx.disablesAnimations=true
            guard visible else{return}
            guard let cover else{
                withTransaction(tx){prepared=nil;preparedKey=nil;textureOpacity=1}
                return
            }
            if preparedKey==key,prepared != nil{
                withTransaction(tx){textureOpacity=1}
                return
            }
            if let cached=OMPCoverBackdropTexture.cached(cover,light:light){
                withTransaction(tx){prepared=cached;preparedKey=key;textureOpacity=1}
                return
            }
            guard let image=await OMPCoverBackdropTexture.prepare(cover,light:light),!Task.isCancelled else{return}
            withTransaction(tx){prepared=image;preparedKey=key;textureOpacity=reduceMotion ? 1:0}
            guard !reduceMotion else{return}
            try? await Task.sleep(nanoseconds:16_000_000)
            guard !Task.isCancelled else{return}
            withAnimation(.easeInOut(duration:0.36)){textureOpacity=1}
        }
    }
}
