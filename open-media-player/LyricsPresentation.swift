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

private typealias OMPState<Value> = SwiftUI.State<Value>

// Equatable boundary prevents playback-clock updates from re-laying out lyrics.

struct OMPLyricTypography:Hashable {
    var size:Double=16
    var spacing:Double=9
    var bold=false
    var centered=false
    var family="system"
    var font:Font{
        let design:Font.Design
        switch family{case "serif":design = .serif;case "rounded":design = .rounded;case "mono":design = .monospaced;default:design = .default}
        return .system(size:CGFloat(size),weight:bold ? .bold:.medium,design:design)
    }
    var edgeLineHeight:CGFloat{max(1,CGFloat(size)*1.2+CGFloat(spacing))}
    var alignment:Alignment{centered ? .center:.leading}
    var textAlignment:TextAlignment{centered ? .center:.leading}
}
// A transparent viewport mask hides clipped glyphs without covering the artwork.
private struct OMPLyricViewportFade: ViewModifier {
    let lineHeight:CGFloat
    // Timed lyrics already have a viewport measurement. Reuse it instead
    // of introducing another geometry dependency into their scroll mask.
    var viewportHeight:CGFloat?=nil
    private static let legacyGeometry=UserDefaults.standard.bool(forKey:"media.lyrics.legacyViewportFadeGeometry")
    private func gradient(height:CGFloat)->LinearGradient{
        let edge=min(0.22,lineHeight/max(1,height))
        return LinearGradient(stops:[
            .init(color:.clear,location:0),
            .init(color:.white.opacity(0.45),location:edge*0.45),
            .init(color:.white,location:edge),
            .init(color:.white,location:1-edge),
            .init(color:.white.opacity(0.45),location:1-edge*0.45),
            .init(color:.clear,location:1)
        ],startPoint:.top,endPoint:.bottom)
    }
    func body(content:Content)->some View {
        content.mask {
            if let viewportHeight,viewportHeight>0,!Self.legacyGeometry{
                gradient(height:viewportHeight)
            }else{
                GeometryReader { geo in gradient(height:geo.size.height) }
            }
        }
    }
}
// Blur only the lyric rows approaching the viewport edges, not the whole panel.
private struct OMPLyricEdgeBlur: ViewModifier {
    let enabled:Bool
    let selected:Bool
    // Keep the modifier topology stable across ordinary active-row changes.
    // The old conditional modifier is available for visual/performance A/B.
    private static let legacySelectionBranch=UserDefaults.standard.bool(forKey:"media.lyrics.legacySelectionBlurBranch")
    let viewportHeight:CGFloat
    let lineHeight:CGFloat
    @ViewBuilder func body(content:Content)->some View {
        if #available(macOS 14.0, *),enabled && (!Self.legacySelectionBranch || !selected) {
            content.visualEffect { effect, proxy in
                if selected{return effect.blur(radius:0)}
                let frame=proxy.frame(in:.named("ompTimedLyricsViewport"))
                // Eager lyric rows outside the clipped scroll viewport do not
                // need an offscreen blur pass. Keep a generous halo (over five
                // maximum blur radii) so approaching glyphs retain the same effect.
                let halo:CGFloat=16
                let nearViewport=frame.maxY >= -halo && frame.minY <= viewportHeight+halo
                let distance=min(frame.midY,viewportHeight-frame.midY)
                let fadeDepth=min(lineHeight,max(1,viewportHeight*0.22))
                let amount=nearViewport ? max(0,min(1,1-distance/fadeDepth)):0
                return effect.blur(radius:amount*3)
            }
        }else{content}
    }
}
// The playback clock can tick several times within the same lyric line.
// Subscribe to distinct active indices rather than rebuilding the lyric
// subtree on each clock publication. Seek and offset changes still use
// the same lookup and trigger the same scrolling animation.
private struct OMPActiveLyricReader<Content:View>:View{
    let clock:OMPPlaybackClock
    let lines:[TimedLyric]
    let offset:Double
    let content:(Int?)->Content
    @OMPState private var active:Int?
    init(clock:OMPPlaybackClock,lines:[TimedLyric],offset:Double,@ViewBuilder content:@escaping(Int?)->Content){
        self.clock=clock;self.lines=lines;self.offset=offset;self.content=content
        _active=OMPState(initialValue:EnrichmentTools.activeLine(lines,clock.elapsed+offset))
    }
    private func update(_ index:Int?){
        if active != index{active=index}
    }
    var body:some View{
        content(active)
            .onReceive(clock.$elapsed.map{EnrichmentTools.activeLine(lines,$0+offset)}.removeDuplicates()){index in
                update(index)
            }
            .onChange(of:offset){_ in update(EnrichmentTools.activeLine(lines,clock.elapsed+offset))}
            .onChange(of:lines){_ in update(EnrichmentTools.activeLine(lines,clock.elapsed+offset))}
    }
}
// Keep the eager, stable lyric geometry but isolate each row's view graph.
// Only the old/new active rows need a new label on an ordinary lyric tick.
private struct OMPTimedLyricRow:View,Equatable{
    let songID:String
    let index:Int
    let text:String
    let typography:OMPLyricTypography
    let selected:Bool
    let canSeek:Bool
    let reduceMotion:Bool
    let blurEnabled:Bool
    let viewportHeight:CGFloat
    let helpText:String
    let seek:(Int)->Void
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.songID==rhs.songID && lhs.index==rhs.index && lhs.text==rhs.text &&
        lhs.typography==rhs.typography && lhs.selected==rhs.selected &&
        lhs.canSeek==rhs.canSeek && lhs.reduceMotion==rhs.reduceMotion &&
        lhs.blurEnabled==rhs.blurEnabled && lhs.viewportHeight==rhs.viewportHeight &&
        lhs.helpText==rhs.helpText
    }
    private var label:some View{
        let verticalPadding:CGFloat=5+CGFloat(typography.spacing)*2/3
        let opacity:Double=selected ? 1:0.48
        return Text(text)
            .font(typography.font)
            .multilineTextAlignment(typography.textAlignment)
            .lineSpacing(CGFloat(typography.spacing))
            .fixedSize(horizontal:false,vertical:true)
            .padding(.horizontal,10)
            .padding(.vertical,verticalPadding)
            .frame(maxWidth:.infinity,alignment:typography.alignment)
            .foregroundStyle(Color.primary)
            .opacity(opacity)
            .animation(reduceMotion ? nil:.easeInOut(duration:0.22),value:selected)
            .contentShape(Rectangle())
    }
    var body:some View{
        Button{seek(index)}label:{label}
            .buttonStyle(OMPPressFadeStyle()).disabled(!canSeek)
            .help(helpText)
            .modifier(OMPLyricEdgeBlur(enabled:blurEnabled,selected:selected,viewportHeight:viewportHeight,lineHeight:typography.edgeLineHeight))
    }
}
// A document owns one selection channel per row. Do not publish through
// objectWillChange: changing the active line only notifies the two affected
// rows, while the eager document geometry stays mounted for scrollTo.
private final class OMPTimedLyricSelection:ObservableObject{
    private var active:Int?
    private var channels:[Int:CurrentValueSubject<Bool,Never>]=[:]
    init(_ active:Int?){self.active=active}
    func channel(_ index:Int)->CurrentValueSubject<Bool,Never>{
        if let existing=channels[index]{return existing}
        let subject=CurrentValueSubject<Bool,Never>(active==index)
        channels[index]=subject
        return subject
    }
    func update(_ index:Int?){
        guard active != index else{return}
        let previous=active
        active=index
        if let previous{channels[previous]?.send(false)}
        if let index{channels[index]?.send(true)}
    }
}
private struct OMPSubscribedLyricRow:View{
    let songID:String
    let index:Int
    let text:String
    let typography:OMPLyricTypography
    let canSeek:Bool
    let reduceMotion:Bool
    let blurAllowed:Bool
    let viewportHeight:CGFloat
    let helpText:String
    let seek:(Int)->Void
    let channel:CurrentValueSubject<Bool,Never>
    @OMPState private var selected:Bool
    init(songID:String,index:Int,text:String,typography:OMPLyricTypography,canSeek:Bool,
         reduceMotion:Bool,blurAllowed:Bool,viewportHeight:CGFloat,helpText:String,
         seek:@escaping(Int)->Void,channel:CurrentValueSubject<Bool,Never>){
        self.songID=songID;self.index=index;self.text=text;self.typography=typography
        self.canSeek=canSeek;self.reduceMotion=reduceMotion;self.blurAllowed=blurAllowed
        self.viewportHeight=viewportHeight;self.helpText=helpText;self.seek=seek;self.channel=channel
        _selected=OMPState(initialValue:channel.value)
    }
    var body:some View{
        OMPTimedLyricRow(songID:songID,index:index,text:text,typography:typography,
            selected:selected,canSeek:canSeek,reduceMotion:reduceMotion,
            blurEnabled:blurAllowed,viewportHeight:viewportHeight,helpText:helpText,seek:seek)
            .equatable()
            .onReceive(channel.removeDuplicates()){value in if selected != value{selected=value}}
    }
}
// Eager lyric rows have stable intrinsic height: selection only changes
// opacity/blur. Cache their measurements for the same document, typography
// and width, while keeping every row mounted for exact scrollTo anchors.
@available(macOS 13.0,*)
private struct OMPCachedTimedLyricLayout:Layout{
    let typography:OMPLyricTypography
    let lines:[TimedLyric]
    struct Measurement{
        let width:CGFloat?
        let sizes:[CGSize]
        let total:CGSize
    }
    struct Cache{
        var typography:OMPLyricTypography?
        var lines:[TimedLyric]=[]
        var measurements:[Measurement]=[]
    }
    private static let legacySingleProposal=UserDefaults.standard.bool(forKey:"media.lyrics.legacySingleProposalCache")
    static var layoutProperties:LayoutProperties{
        var properties=LayoutProperties()
        properties.stackOrientation = .vertical
        return properties
    }
    func makeCache(subviews:Subviews)->Cache{Cache()}
    func updateCache(_ cache:inout Cache,subviews:Subviews){
        // Environment/subview invalidation must still discard all measurements.
        cache.measurements.removeAll(keepingCapacity:true)
    }
    private func measure(_ width:CGFloat?,subviews:Subviews,cache:inout Cache)->Measurement{
        let finiteWidth=width.flatMap{$0.isFinite ? max(0,$0):nil}
        if cache.typography != typography || cache.lines != lines ||
            (cache.measurements.first.map{$0.sizes.count != subviews.count} ?? false){
            cache.measurements.removeAll(keepingCapacity:true)
            cache.typography=typography;cache.lines=lines
        }
        if let index=cache.measurements.firstIndex(where:{$0.width==finiteWidth}){
            // SwiftUI can alternate between a proposed width and the actual
            // placement width. Keep the last two exact proposals, not an
            // approximation of a row height or a rounded width.
            if index==0{return cache.measurements[0]}
            let hit=cache.measurements.remove(at:index)
            cache.measurements.insert(hit,at:0)
            return hit
        }
        let proposal=ProposedViewSize(width:finiteWidth,height:nil)
        let sizes=subviews.map{$0.sizeThatFits(proposal)}
        let height=sizes.reduce(CGFloat.zero){$0+$1.height}+CGFloat(max(0,subviews.count-1))*3
        let result=Measurement(width:finiteWidth,sizes:sizes,
            total:CGSize(width:sizes.map(\.width).max() ?? 0,height:height))
        cache.measurements.insert(result,at:0)
        let limit=Self.legacySingleProposal ? 1:2
        if cache.measurements.count>limit{cache.measurements.removeLast()}
        return result
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache)->CGSize{
        measure(proposal.width,subviews:subviews,cache:&cache).total
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache){
        let measured=measure(bounds.width,subviews:subviews,cache:&cache)
        var y=bounds.minY
        for (index,row) in subviews.enumerated(){
            let size=measured.sizes[index]
            row.place(at:CGPoint(x:bounds.minX,y:y),anchor:.topLeading,
                proposal:ProposedViewSize(width:bounds.width,height:size.height))
            y+=size.height+3
        }
    }
}
private struct OMPTimedLyricDocument:View,Equatable{
    let selection:OMPTimedLyricSelection
    let songID:String
    let lines:[TimedLyric]
    let typography:OMPLyricTypography
    let canSeek:Bool
    let reduceMotion:Bool
    let blurAllowed:Bool
    let viewportHeight:CGFloat
    let helpText:String
    let seek:(Int)->Void
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.selection === rhs.selection && lhs.songID==rhs.songID && lhs.lines==rhs.lines &&
        lhs.typography==rhs.typography && lhs.canSeek==rhs.canSeek && lhs.reduceMotion==rhs.reduceMotion &&
        lhs.blurAllowed==rhs.blurAllowed && lhs.viewportHeight==rhs.viewportHeight && lhs.helpText==rhs.helpText
    }
    private static let legacyLayout=UserDefaults.standard.bool(forKey:"media.lyrics.legacyMeasuredLayout")
    private var rows:some View{
        ForEach(lines.indices,id:\.self){i in
            OMPSubscribedLyricRow(songID:songID,index:i,text:lines[i].text,typography:typography,
                canSeek:canSeek,reduceMotion:reduceMotion,blurAllowed:blurAllowed,
                viewportHeight:viewportHeight,helpText:helpText,seek:seek,channel:selection.channel(i)).id(i)
        }
    }
    @ViewBuilder var body:some View{
        if #available(macOS 13.0,*),!Self.legacyLayout{
            OMPCachedTimedLyricLayout(typography:typography,lines:lines){rows}
        }else{
            VStack(alignment:.leading,spacing:3){rows}
        }
    }
}
private struct OMPTimedLyricsView: View, Equatable {
    let typography:OMPLyricTypography
    let songID:String
    let lines:[TimedLyric]
    let active:Int?
    let canSeek:Bool
    let hideScroller:Bool
    let accent:Color
    let language:String
    let seek:(Int)->Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    private var reduceMotion:Bool{systemReduceMotion || !effectsEnabled}
    @OMPState private var typographySettling=false
    @StateObject private var selection:OMPTimedLyricSelection
    private static let legacyRowUpdates=UserDefaults.standard.bool(forKey:"media.lyrics.legacyRowUpdates")
    init(typography:OMPLyricTypography,songID:String,lines:[TimedLyric],active:Int?,
         canSeek:Bool,hideScroller:Bool,accent:Color,language:String,seek:@escaping(Int)->Void){
        self.typography=typography;self.songID=songID;self.lines=lines;self.active=active
        self.canSeek=canSeek;self.hideScroller=hideScroller;self.accent=accent;self.language=language;self.seek=seek
        _selection=StateObject(wrappedValue:OMPTimedLyricSelection(active))
    }
    static func ==(lhs:Self,rhs:Self)->Bool {
        lhs.songID==rhs.songID && lhs.lines==rhs.lines && lhs.active==rhs.active && lhs.canSeek==rhs.canSeek && lhs.hideScroller==rhs.hideScroller && lhs.accent==rhs.accent && lhs.typography==rhs.typography && lhs.language==rhs.language
    }
    private func lyricRow(_ index:Int,viewportHeight:CGFloat,helpText:String)->some View{
        let selected=active==index
        let blurEnabled=canSeek && !reduceMotion && !typographySettling
        return OMPTimedLyricRow(songID:songID,index:index,text:lines[index].text,
            typography:typography,selected:selected,canSeek:canSeek,reduceMotion:reduceMotion,
            blurEnabled:blurEnabled,viewportHeight:viewportHeight,helpText:helpText,seek:seek)
            .equatable().id(index)
    }
    var body:some View {
        GeometryReader{geo in
            ScrollViewReader{proxy in
                OMPScrollView(.vertical,showsIndicators:!hideScroller){
                    // Lyrics are a short document; stable eager layout avoids
                    // estimated lazy row heights jumping while scrollTo animates.
                    let helpText=I18n.text("Seek to lyric")
                    Group{
                        if Self.legacyRowUpdates{
                            VStack(alignment:.leading,spacing:3){
                                ForEach(lines.indices,id:\.self){i in
                                    lyricRow(i,viewportHeight:geo.size.height,helpText:helpText)
                                }
                            }
                        }else{
                            OMPTimedLyricDocument(selection:selection,songID:songID,lines:lines,
                                typography:typography,canSeek:canSeek,reduceMotion:reduceMotion,
                                blurAllowed:canSeek && !reduceMotion && !typographySettling,
                                viewportHeight:geo.size.height,helpText:helpText,seek:seek).equatable()
                        }
                    }.padding(.top,min(48,max(0,geo.size.height/2-24))).padding(.bottom,max(0,geo.size.height/2-24))
                }
                .frame(width:geo.size.width,height:geo.size.height)
                .coordinateSpace(name:"ompTimedLyricsViewport")
                .modifier(OMPLyricViewportFade(lineHeight:typography.edgeLineHeight,viewportHeight:geo.size.height))
                .onAppear{
                    if !Self.legacyRowUpdates{selection.update(active)}
                    if let active{proxy.scrollTo(active,anchor:.center)}else if !lines.isEmpty{proxy.scrollTo(0,anchor:.top)}
                }
                .onChange(of:songID){_ in
                    var tx=Transaction(animation:nil);tx.disablesAnimations=true
                    withTransaction(tx){if let active{proxy.scrollTo(active,anchor:.center)}else if !lines.isEmpty{proxy.scrollTo(0,anchor:.top)}}
                }
                .onChange(of:lines){_ in
                    var tx=Transaction(animation:nil);tx.disablesAnimations=true
                    withTransaction(tx){if let active{proxy.scrollTo(active,anchor:.center)}else if !lines.isEmpty{proxy.scrollTo(0,anchor:.top)}}
                }
                // Coalesce slider updates; never scroll synchronously while the
                // text rows are being remeasured at a different font size.
                .onChange(of:typography){_ in typographySettling=true}
                .task(id:typography){
                    try? await Task.sleep(nanoseconds:180_000_000)
                    // onAppear already centers the first active row. Only a real
                    // typography change needs the delayed second layout/scroll.
                    guard !Task.isCancelled,typographySettling else{return}
                    typographySettling=false
                    var tx=Transaction(animation:nil);tx.disablesAnimations=true
                    withTransaction(tx){if let active,lines.indices.contains(active){proxy.scrollTo(active,anchor:.center)}}
                }
                .onChange(of:active){i in
                    if !Self.legacyRowUpdates{selection.update(i)}
                    guard let i,lines.indices.contains(i),!typographySettling else{return}
                    withAnimation(reduceMotion ? nil:.timingCurve(0.25,0.1,0.25,1,duration:0.62)){proxy.scrollTo(i,anchor:.center)}
                }
            }
        }
    }
}

// Isolate the resolved lyric document from unrelated PlayerState updates.
// Only explicit document inputs or its own playback-clock subscription
// should rebuild the timed lyric reader; keep empty-state actions live.
private struct OMPResolvedLyricsContent:View,Equatable{
    let clock:OMPPlaybackClock
    let songID:String?
    let lines:[TimedLyric]
    let plainLyrics:String
    let offset:Double
    let typography:OMPLyricTypography
    let canSeek:Bool
    let fullscreen:Bool
    let accent:Color
    let language:String
    let seek:(Int)->Void
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.clock === rhs.clock && lhs.songID==rhs.songID &&
        lhs.lines==rhs.lines && lhs.plainLyrics==rhs.plainLyrics &&
        lhs.offset==rhs.offset && lhs.typography==rhs.typography &&
        lhs.canSeek==rhs.canSeek && lhs.fullscreen==rhs.fullscreen &&
        lhs.accent==rhs.accent && lhs.language==rhs.language
    }
    var body:some View{
        if !lines.isEmpty{
            OMPActiveLyricReader(clock:clock,lines:lines,offset:offset){active in
                OMPTimedLyricsView(typography:typography,songID:songID ?? "",lines:lines,active:active,canSeek:canSeek,hideScroller:fullscreen,accent:accent,language:language,seek:canSeek ? seek:{_ in}).equatable()
            }.id(songID)
        }else{
            OMPScrollView(.vertical,showsIndicators:!fullscreen){
                Text(plainLyrics).font(typography.font).lineSpacing(CGFloat(typography.spacing))
                    .multilineTextAlignment(typography.textAlignment).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:typography.alignment).foregroundStyle(.secondary)
                    .padding(.horizontal,8).padding(.vertical,12)
            }.modifier(OMPLyricViewportFade(lineHeight:typography.edgeLineHeight))
        }
    }
}
struct OMPMusicLyricsContent<EmptyContent:View>:View{
    let clock:OMPPlaybackClock
    let songID:String?
    let lines:[TimedLyric]
    let plainLyrics:String
    let lyricOffset:Double
    let loadingSongInfo:Bool
    let seek:(Int)->Void
    let typography:OMPLyricTypography
    let timeOffset:Double
    let canSeek:Bool
    let fullscreen:Bool
    let accent:Color
    @ViewBuilder var empty:()->EmptyContent
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    private var reduceMotion:Bool{systemReduceMotion || !effectsEnabled}
    private var presentationKey:String{
        (songID ?? "") + "|" + (!lines.isEmpty ? "timed":!plainLyrics.isEmpty ? "plain":"unavailable")
    }
    @OMPState private var lyricOpacity:Double=1
    var body:some View{
        lyricContent
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .animation(nil,value:presentationKey)
            .opacity(lyricOpacity)
            .task(id:presentationKey+"|"+String(reduceMotion)){
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){lyricOpacity=reduceMotion ? 1:0.68}
                guard !reduceMotion else{return}
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled else{return}
                withAnimation(.easeOut(duration:0.20)){lyricOpacity=1}
            }
    }
    private var lyricContent:some View{
        VStack(alignment:.leading,spacing:10){
            if !lines.isEmpty || !plainLyrics.isEmpty{
                OMPResolvedLyricsContent(clock:clock,songID:songID,lines:lines,plainLyrics:plainLyrics,
                    offset:lyricOffset+timeOffset,typography:typography,canSeek:canSeek,fullscreen:fullscreen,
                    accent:accent,language:I18n.language,seek:seek).equatable()
            }else if loadingSongInfo{
                Spacer(minLength:0);ProgressView().controlSize(.small).frame(maxWidth:.infinity);Spacer(minLength:0)
            }else{empty()}
        }.padding(.leading,16).padding(.vertical,16)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
    }
}
