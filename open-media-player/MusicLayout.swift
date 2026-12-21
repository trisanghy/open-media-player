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


struct OMPMusicLayoutMetrics {
    let size:CGSize
    let fullscreen:Bool
    let showCard:Bool
    let expandedLyrics:Bool
    let spectrumEnabled:Bool
    let spectrumStyle:Int
    let controlsVisible:Bool
    let controlScale:CGFloat
    let transportBase:CGFloat
    var benchmarkRenderSuppressed:Bool=false
    var radial:Bool{spectrumEnabled && OMPSpectrumView.isRadial(spectrumStyle)}
    var wide:Bool{fullscreen && spectrumEnabled && !radial}
    var smallSpectrum:Bool{!fullscreen && spectrumEnabled}
    var dramatic:Bool{(20...26).contains(spectrumStyle) && spectrumStyle != 26}
    var visualHeight:CGFloat{size.height*(dramatic ? 0.29:0.16)}
    var musicInset:CGFloat{fullscreen ? (transportBase+16)*controlScale+8:0}
    var spectrumBottom:CGFloat{wide && controlsVisible ? musicInset:0}
    var lyricBottomClearance:CGFloat{fullscreen ? max(musicInset,(wide ? size.height*0.18:0)+spectrumBottom):0}
    var usableHeight:CGFloat{max(1,size.height-musicInset)}
    var compact:Bool{usableHeight<310}
    var leadingInset:CGFloat{compact ? 8:18}
    var trailingInset:CGFloat{showCard ? 6:leadingInset}
    func lyricWidth(for viewport:CGSize)->CGFloat{
        let available=max(1,viewport.width-leadingInset-trailingInset-16)
        return min(max(1,available-100),max(220,viewport.width*(expandedLyrics ? 0.60:0.46)))
    }
    var lyricWidth:CGFloat{lyricWidth(for:size)}
    func artworkColumnWidth(for viewport:CGSize)->CGFloat{
        max(1,viewport.width-leadingInset-trailingInset-(showCard ? lyricWidth(for:viewport)+16:0))
    }
    var artworkColumnWidth:CGFloat{artworkColumnWidth(for:size)}
    var actionScale:CGFloat{max(0.3,min(controlScale,min(artworkColumnWidth/200,usableHeight/160)))}
    var textAndActions:CGFloat{(compact ? 86:130)+40*actionScale+(compact ? 18:36)}
    var artSize:CGFloat{max(24,min(fullscreen ? 620:320,min(max(24,usableHeight-textAndActions-(compact ? 16:36)),min(usableHeight*(compact ? 0.37:0.56),max(1,(artworkColumnWidth-8)/1.24)))))}
    static func transportBaseHeight(_ preference:Double)->CGFloat{
        max(98,106*CGFloat(min(2.0,max(0.9,preference.isFinite ? preference:1))))
    }
    static func transportScale(_ size:CGSize,fullscreen:Bool,buttonPreference:Double,baseHeight:CGFloat)->CGFloat{
        let preferred=min(size.width/1280,size.height/800)
        let automatic=max(0.78,min(fullscreen ? 1.65:1.30,preferred))
        let requested=automatic*CGFloat(min(2.0,max(0.7,buttonPreference.isFinite ? buttonPreference:1)))
        let widthLimit=max(0.1,size.width/790)
        let heightBudget=max(1,min(size.height*0.42,size.height-(fullscreen ? 200:250)))
        let heightLimit=heightBudget/(baseHeight+(fullscreen ? 16:0))
        return max(0.1,min(requested,min(widthLimit,heightLimit)))
    }
}
struct OMPMusicPresentationLayout<Artwork:View,Lyrics:View>:View{
    // The presentation roots already observe PlayerState. Pass explicit playback
    // inputs rather than subscribing the layout to unrelated publications.
    let state:PlayerState
    let songID:String?
    let playing:Bool
    let metrics:OMPMusicLayoutMetrics
    let reduceMotion:Bool
    let refreshRate:Int
    @ViewBuilder var artwork:()->Artwork
    @ViewBuilder var lyrics:()->Lyrics
    var body:some View{
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("presentation:musicLayoutBuild",phase)}
        let m=metrics
        return ZStack(alignment:.bottom){
            if m.wide{
                OMPSpectrumView(state:state,style:m.spectrumStyle,reduceMotion:reduceMotion,refreshRate:refreshRate,snapshot:(songID,playing),benchmarkRenderSuppressed:m.benchmarkRenderSuppressed).equatable()
                    .frame(width:m.size.width,height:m.visualHeight*1.32)
                    .padding(.bottom,m.spectrumBottom)
                    .animation(reduceMotion ? nil:.easeInOut(duration:0.23),value:m.controlsVisible)
                    .allowsHitTesting(false).zIndex(0)
            }
            HStack(spacing:16){
                artwork().frame(maxWidth:.infinity,maxHeight:.infinity).clipped().padding(.bottom,m.musicInset)
                if !m.showCard && m.smallSpectrum{
                    OMPSpectrumView(state:state,style:m.spectrumStyle,reduceMotion:reduceMotion,refreshRate:refreshRate,snapshot:(songID,playing),benchmarkRenderSuppressed:m.benchmarkRenderSuppressed).equatable()
                        .frame(width:max(100,m.size.width*0.32),height:m.compact ? 38:64)
                         .transition(reduceMotion ? .identity:.opacity)
                }
                if m.showCard{
                    VStack(spacing:8){
                        lyrics().frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                        if m.smallSpectrum{
                            OMPSpectrumView(state:state,style:m.spectrumStyle,reduceMotion:reduceMotion,refreshRate:refreshRate,snapshot:(songID,playing),benchmarkRenderSuppressed:m.benchmarkRenderSuppressed).equatable()
                                .frame(height:m.compact ? 34:64).padding(.horizontal,12).padding(.bottom,4)
                        }
                    }.frame(width:m.lyricWidth).frame(maxHeight:.infinity).clipped()
                        .padding(.bottom,m.lyricBottomClearance)
                        .animation(reduceMotion ? nil:.easeInOut(duration:0.23),value:m.controlsVisible)
                         .transition(reduceMotion ? .identity:.opacity)
                }
            }.padding(.leading,m.leadingInset).padding(.trailing,m.trailingInset)
                .padding(.vertical,m.leadingInset).frame(maxWidth:.infinity,maxHeight:.infinity).zIndex(1)
                .animation(reduceMotion ? nil:.easeInOut(duration:0.28),value:m.showCard)
                .animation(reduceMotion ? nil:.easeInOut(duration:0.28),value:m.expandedLyrics)
        }.frame(width:m.size.width,height:m.size.height)
    }
}
// Keep the sleeve, metadata and action row at identical coordinates for
// every track, including the adjacent swipe page. The title fits its slot
// instead of changing the stack's intrinsic height or horizontal alignment.
struct OMPMusicFixedArtworkStack<Artwork:View,Title:View,Artist:View,Actions:View>:View{
    let coverSize:CGFloat
    let compact:Bool
    let actionScale:CGFloat
    @ViewBuilder var artwork:()->Artwork
    @ViewBuilder var title:()->Title
    @ViewBuilder var artist:()->Artist
    @ViewBuilder var actions:()->Actions
    var body:some View{
        GeometryReader{geo in
            // The record extends to the right of the sleeve. Center that full
            // artwork in the viewport, then center metadata on the sleeve itself.
            // Every title gets the same two-line slot, including swipe previews.
            let extensionWidth=coverSize*0.24
            let sleeveCenter=max(0.5,geo.size.width/2-extensionWidth/2)
            let width=max(1,2*min(sleeveCenter,geo.size.width-sleeveCenter)-8)
            VStack(spacing:compact ? 6:12){
                artwork()
                    .frame(width:coverSize*1.24,height:coverSize,alignment:.leading)
                    .offset(x:extensionWidth/2)
                title()
                    .font(.system(size:compact ? 17:27,weight:.semibold))
                    .lineLimit(2).minimumScaleFactor(0.1).allowsTightening(true)
                    .multilineTextAlignment(.center)
                    .frame(width:width,height:compact ? 40:64)
                artist()
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.3)
                    .frame(width:width,height:18)
                actions()
                    .frame(width:width,height:40*actionScale)
            }.frame(width:width).position(x:sleeveCenter,y:geo.size.height/2)
        }
    }
}
struct OMPMusicArtworkColumn<Artwork:View,Actions:View>:View{
    let songID:String?
    let title:String
    let artist:String
    let compact:Bool
    let coverSize:CGFloat
    let actionScale:CGFloat
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    @ViewBuilder var artwork:()->Artwork
    @ViewBuilder var actions:()->Actions
    @OMPState private var metadataOpacity:Double=1
    var body:some View{
        let reduceMotion=systemReduceMotion || !effectsEnabled
        OMPMusicFixedArtworkStack(coverSize:coverSize,compact:compact,actionScale:actionScale){
            artwork()
        } title:{
            Text(title).opacity(metadataOpacity).animation(nil,value:title)
        } artist:{
            Text(artist.isEmpty ? " ":artist).opacity(metadataOpacity).animation(nil,value:artist)
        } actions:{
            actions()
        }
            .task(id:(songID ?? "")+"|"+String(reduceMotion)){
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){metadataOpacity=reduceMotion ? 1:0.76}
                guard !reduceMotion else{return}
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled else{return}
                withAnimation(.easeOut(duration:0.16)){metadataOpacity=1}
            }
    }
}
