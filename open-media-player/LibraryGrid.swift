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


// Compare existing values directly on the hot path. Avoid formatting and
// concatenating ten strings just to discover that the list is unchanged.
struct OMPVisibleLibraryKey:Hashable{
    let revision:UInt64
    let historyRevision:UInt64
    let recommendationRevision:UInt64
    let section:String
    let currentID:String?
    let title:String
    let artist:String
    let mediaFilter:String
    let folderFilter:String
    let query:String
    let sort:String
    let descending:Bool
}
// Keep immutable cell content separate from hover/selection/actions. The
// parent retains live button closures, while the expensive image and text
// subtree only updates when its actual presentation inputs change.
enum OMPLibraryCellLayoutEngine{
    static let fixed=ProcessInfo.processInfo.environment["OMP_CELL_LAYOUT"] != "stack" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyCellLayout")
}
// Grid thumbnail width/height are already known. Only text needs a
// natural-height measurement. Never probe the image subtree for ideal size.
@available(macOS 13.0,*)
private struct OMPFixedGridCellLabelLayout:Layout{
    let width:CGFloat
    let thumbHeight:CGFloat
    let gap:CGFloat
    private static let reuseMeasurements=ProcessInfo.processInfo.environment["OMP_CELL_MEASURE_CACHE"] != "0"
    struct Cache{
        var width:CGFloat = -1
        var count=0
        var total:CGFloat=0
        private(set) var first:CGFloat=0
        private(set) var second:CGFloat=0
        private var overflow:[CGFloat]=[]
        init(){}
        init(width:CGFloat,first:CGFloat,second:CGFloat?=nil){
            self.width=width;self.first=first
            count=1;total=0+first
            if let second{self.second=second;count=2;total += second}
        }
        mutating func append(_ height:CGFloat){
            switch count{
            case 0:first=height
            case 1:second=height
            default:overflow.append(height)
            }
            count += 1
            total += height
        }
        func height(at index:Int)->CGFloat{
            switch index{
            case 0:return first
            case 1:return second
            default:return overflow[index-2]
            }
        }
    }
    func makeCache(subviews:Subviews)->Cache{Cache()}
    func updateCache(_ cache:inout Cache,subviews:Subviews){cache=Cache()}
    private func measureText(_ subviews:Subviews,width w:CGFloat,cache:inout Cache){
        // Keep the common title/detail path inline, without copying the
        // measured cache or iterating a slice. Retain arbitrary extra labels
        // and SwiftUI's updateCache/width invalidation.
        let count=subviews.count
        if Self.reuseMeasurements,cache.width==w,cache.count==max(0,count-1){return}
        let proposal=ProposedViewSize(width:w,height:nil)
        switch count{
        case 2:
            cache=Cache(width:w,first:subviews[1].sizeThatFits(proposal).height)
        case 3:
            cache=Cache(width:w,first:subviews[1].sizeThatFits(proposal).height,
                second:subviews[2].sizeThatFits(proposal).height)
        default:
            var measured=Cache()
            measured.width=w
            for child in subviews.dropFirst(){measured.append(child.sizeThatFits(proposal).height)}
            cache=measured
        }
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache)->CGSize{
        let regionPhase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("grid:fixedLabelMeasure",regionPhase)}
        let w=max(1,width)
        measureText(subviews,width:w,cache:&cache)
        return CGSize(width:w,height:thumbHeight+cache.total+CGFloat(cache.count)*gap)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache){
        let regionPhase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("grid:fixedLabelPlace",regionPhase)}
        guard let image=subviews.first else{return}
        let w=max(1,width)
        measureText(subviews,width:w,cache:&cache)
        image.place(at:CGPoint(x:bounds.minX,y:bounds.minY),anchor:.topLeading,
            proposal:ProposedViewSize(width:w,height:thumbHeight))
        var y=bounds.minY+thumbHeight
        // The production grid has one title and at most one detail label.
        // Preserve the same measurement, proposal and addition order.
        if cache.count==1 || cache.count==2{
            y += gap
            subviews[1].place(at:CGPoint(x:bounds.minX,y:y),anchor:.topLeading,
                proposal:ProposedViewSize(width:w,height:cache.first))
            if cache.count==2{
                y += cache.first
                y += gap
                subviews[2].place(at:CGPoint(x:bounds.minX,y:y),anchor:.topLeading,
                    proposal:ProposedViewSize(width:w,height:cache.second))
            }
            return
        }
        // LayoutSubviews uses zero-based Int indices; avoid enumerating a slice.
        for index in 0..<cache.count{
            let h=cache.height(at:index)
            y += gap
            subviews[index+1].place(at:CGPoint(x:bounds.minX,y:y),anchor:.topLeading,
                proposal:ProposedViewSize(width:w,height:h))
            y += h
        }
    }
}
struct OMPLibraryCellLabel:View,Equatable{
    let item:MediaEntry
    let title:String
    let detail:String
    let accent:Color
    let online:Bool
    let revision:Int
    let thumbWidth:CGFloat
    let thumbHeight:CGFloat
    let grid:Bool
    let dense:Bool
    // Pass the resolved direction-dependent engine choice as a plain value.
    // Keep synthesized Equatable and let environment changes invalidate the
    // parent; the new value then participates in the cell comparison.
    let fixedGridLayout:Bool
    var squareTile:Bool=false
    var hovered:Bool=false
    private var isSquareMedia:Bool{grid && squareTile && (item.kind == .photos || item.kind == .video)}
    private var thumbnail:some View{
        OMPMediaThumbnail(
            item:item,accent:accent,online:online,revision:revision,
            width:thumbWidth,height:thumbHeight,
            cornerRadius:grid ? (thumbWidth<52 ? 0:(dense ? 5:10)):6,
            showPlayIcon:!(grid && squareTile && item.kind == .video),
            showDuration:item.kind == .video && !dense && !(grid && squareTile && hovered),
            durationBottomLeading:grid && squareTile
        ).equatable()
    }
    var body:some View{
        if isSquareMedia{
            thumbnail
        }else if grid && squareTile{
            ZStack(alignment:.bottomLeading){
                thumbnail
                LinearGradient(colors:[.clear,.black.opacity(0.78)],startPoint:.center,endPoint:.bottom)
                    .allowsHitTesting(false)
                VStack(alignment:.leading,spacing:2){
                    if thumbWidth>=52{Text(title).font(.system(size:dense ? 10:12,weight:.semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)}
                    if !dense && !detail.isEmpty{
                        Text(detail).font(.system(size:10)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.tail)
                    }
                }.padding(.horizontal,8).padding(.vertical,7).allowsHitTesting(false)
            }.frame(width:thumbWidth,height:thumbHeight).clipShape(RoundedRectangle(cornerRadius:thumbWidth<52 ? 0:(dense ? 5:10),style:.continuous))
        }else if grid{
            if #available(macOS 13.0,*),fixedGridLayout{
                OMPFixedGridCellLabelLayout(width:thumbWidth,thumbHeight:thumbHeight,gap:dense ? 2:6){
                    thumbnail
                    Text(title).font(.system(size:dense ? 9:12,weight:.medium)).lineLimit(1).truncationMode(.tail)
                    if !dense{Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                }
            }else{
                VStack(alignment:.leading,spacing:dense ? 2:6){
                    thumbnail
                    Text(title).font(.system(size:dense ? 9:12,weight:.medium)).lineLimit(1).truncationMode(.tail)
                    if !dense{Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                }
            }
        }else{
            HStack(spacing:10){
                thumbnail
                VStack(alignment:.leading){
                    Text(title).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
        }
    }
}
// Zero-NSView-per-cell native AppKit COPY drag-out coordinator.
// Eliminates all 200+ nested NSViewRepresentable hosts from grid/list cells while preserving
// instant O(1)/O(log N) drag hit-testing across Recycled Grid, Recycled Timeline, and List View.
final class OMPNativeLibraryDragCoordinator:NSObject,NSDraggingSource{
    static let shared=OMPNativeLibraryDragCoordinator()
    private struct SurfaceEntry{
        weak var view:NSView?
        let hit:(NSPoint)->(itemID:String,urls:[URL])?
        let onEmptyClick:(()->Void)?
    }
    private var surfaces:[ObjectIdentifier:SurfaceEntry]=[:]
    private var hoveredItemID:String?
    private var hoveredURLs:(()->[URL])?
    private weak var hoveredWindow:NSWindow?
    private var monitor:Any?
    private weak var dragAnchorView:NSView?
    private var candidateItemID:String?
    private var candidateURLs:(()->[URL])?
    private var downWindowPoint:NSPoint = .zero
    private var didStartDrag=false

    func registerSurface(_ view:NSView,onEmptyClick:(()->Void)?=nil,hit:@escaping (NSPoint)->(itemID:String,urls:[URL])?){
        surfaces[ObjectIdentifier(view)]=SurfaceEntry(view:view,hit:hit,onEmptyClick:onEmptyClick)
        ensureMonitor()
    }
    func unregisterSurface(_ view:NSView){
        surfaces.removeValue(forKey:ObjectIdentifier(view))
    }
    func noteHover(inside:Bool,itemID:String,urls:(()->[URL])?){
        ensureMonitor()
        if inside{
            hoveredItemID=itemID
            hoveredURLs=urls
            hoveredWindow=NSApp.keyWindow ?? NSApp.mainWindow
        }else if hoveredItemID==itemID{
            hoveredItemID=nil
            hoveredURLs=nil
            hoveredWindow=nil
        }
    }
    private func ensureMonitor(){
        guard monitor==nil else{return}
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]){[weak self] event in
            guard let self else{return event}
            return self.handleEvent(event)
        }
    }
    private func handleEvent(_ event:NSEvent)->NSEvent?{
        switch event.type{
        case .leftMouseDown:
            candidateItemID=nil;candidateURLs=nil;dragAnchorView=nil;didStartDrag=false
            guard let win=event.window else{return event}
            let loc=event.locationInWindow
            // Never hijack dragging the scrollbar thumb, sliders, or text selection.
            if let hitView=win.contentView?.hitTest(loc),
               hitView is NSScroller || hitView is NSSlider || hitView is NSTextView || hitView is NSTextField{
                return event
            }
            // 1. Registered recycled grid / timeline surfaces: exact geometric hit-test.
            var emptyClickHandler:(()->Void)?=nil
            for (key,entry) in surfaces{
                guard let view=entry.view else{surfaces.removeValue(forKey:key);continue}
                guard view.window === win,!view.isHiddenOrHasHiddenAncestor else{continue}
                if let clip=view.enclosingScrollView?.contentView{
                    let clipPt=clip.convert(loc,from:nil)
                    guard clip.bounds.contains(clipPt) else{continue}
                }
                let pt=view.convert(loc,from:nil)
                if view.bounds.contains(pt){
                    if let matched=entry.hit(pt){
                        dragAnchorView=view
                        candidateItemID=matched.itemID
                        let fixed=matched.urls
                        candidateURLs={fixed}
                        downWindowPoint=loc
                        return event
                    }
                    emptyClickHandler=entry.onEmptyClick
                }else if let clip=view.enclosingScrollView?.contentView,clip.bounds.contains(clip.convert(loc,from:nil)){
                    emptyClickHandler=entry.onEmptyClick
                }
            }
            if let emptyClickHandler,
               event.modifierFlags.intersection([.command,.control,.shift]).isEmpty{
                DispatchQueue.main.async{emptyClickHandler()}
                return event
            }
            // 2. Fallback to hovered cell (List View / small non-virtualized grid) in the same window.
            if hoveredWindow === win,!OMPScrollActivity.busy,
               let itemID=hoveredItemID,let urls=hoveredURLs,let content=win.contentView{
                dragAnchorView=content
                candidateItemID=itemID
                candidateURLs=urls
                downWindowPoint=loc
            }
        case .leftMouseDragged:
            guard let anchor=dragAnchorView,let itemID=candidateItemID,let provider=candidateURLs,
                  !didStartDrag,let win=anchor.window,event.window === win else{return event}
            let loc=event.locationInWindow
            if hypot(loc.x-downWindowPoint.x,loc.y-downWindowPoint.y)>=8{
                let urls=provider().filter{$0.isFileURL && FileManager.default.fileExists(atPath:$0.path)}
                candidateItemID=nil;candidateURLs=nil;dragAnchorView=nil
                guard !urls.isEmpty else{return event}
                didStartDrag=true
                let pt=anchor.convert(loc,from:nil)
                beginCopyDrag(from:anchor,itemID:itemID,urls:urls,at:pt,event:event)
                return nil
            }
        case .leftMouseUp:
            candidateItemID=nil;candidateURLs=nil;dragAnchorView=nil;didStartDrag=false
        default:break
        }
        return event
    }
    private func beginCopyDrag(from view:NSView,itemID:String,urls:[URL],at point:NSPoint,event:NSEvent){
        let preview=Self.makeDragPreview(itemID:itemID,count:urls.count)
        let size=NSSize(width:56,height:56)
        let frame=NSRect(x:point.x-size.width/2,y:point.y-size.height/2,width:size.width,height:size.height)
        let items:[NSDraggingItem]=urls.enumerated().map{idx,url in
            let di=NSDraggingItem(pasteboardWriter:url as NSURL)
            let offset=CGFloat(min(idx,3))*3
            di.setDraggingFrame(frame.offsetBy(dx:offset,dy:-offset),contents:idx==0 ? preview:nil)
            return di
        }
        let session=view.beginDraggingSession(with:items,event:event,source:self)
        session.animatesToStartingPositionsOnCancelOrFail=true
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation{
        .copy
    }
    private static func makeDragPreview(itemID:String,count:Int)->NSImage{
        let size=NSSize(width:56,height:56)
        let img=NSImage(size:size)
        img.lockFocus()
        let rect=NSRect(origin:.zero,size:size)
        NSBezierPath(roundedRect:rect,xRadius:10,yRadius:10).addClip()
        if let thumb=OMPMediaThumbnail.cached(itemID){
            thumb.draw(in:rect,from:.zero,operation:.sourceOver,fraction:0.95)
        }else{
            NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
            rect.fill()
        }
        if count>1{
            let badge=NSRect(x:size.width-24,y:size.height-22,width:20,height:18)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect:badge,xRadius:9,yRadius:9).fill()
            let attrs:[NSAttributedString.Key:Any]=[
                .font:NSFont.systemFont(ofSize:10,weight:.bold),
                .foregroundColor:NSColor.white
            ]
            let s=NSAttributedString(string:count>99 ? "99+":"\(count)",attributes:attrs)
            let sz=s.size()
            s.draw(at:NSPoint(x:badge.midX-sz.width/2,y:badge.midY-sz.height/2))
        }
        img.unlockFocus()
        return img
    }
}
// Keep hover-driven cell layout independent of PlayerView. Only action and
// context-menu closures capture its live bindings; visual values are explicit.
// Share a concrete primary button across the two roster layouts. Keep its
// live action outside the equatable label; do not cache event closures.
private struct OMPLibraryOpenButton:View{
    let label:OMPLibraryCellLabel
    let width:CGFloat?
    let height:CGFloat?
    let padding:CGFloat
    let effectsEnabled:Bool
    let open:()->Void
    var body:some View{
        Button(action:open){
            Group{
                if let width,let height{
                    label.equatable().padding(padding).frame(width:width,height:height,alignment:.topLeading)
                }else{
                    label.equatable().frame(maxWidth:.infinity,alignment:.leading)
                }
            }.contentShape(Rectangle()).clipped()
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
    }
}
struct OMPLibraryGridTile:View{
    let label:OMPLibraryCellLabel
    let width:CGFloat
    let height:CGFloat
    let padding:CGFloat
    let selected:Bool
    let keyboardSelected:Bool
    let favorite:Bool
    let accent:Color
    let fill:LinearGradient
    let effectsEnabled:Bool
    let favoriteTitle:String
    var anySelected:Bool=false
    var hoverDetail:(()->String)?=nil
    var onToggleSelect:(()->Void)?=nil
    var dragURLs:(()->[URL])?=nil
    let open:()->Void
    let toggleFavorite:()->Void
    let menu:()->AnyView
    @OMPState private var hovered=false
    private var isSquareMedia:Bool{label.squareTile && (label.item.kind == .photos || label.item.kind == .video)}
    private var hoverDetailText:String{
        let base=hoverDetail?() ?? label.detail
        if label.item.kind == .video,let dur=OMPMediaThumbnail.cachedDurationLabel(for:label.item.id){
            return base.isEmpty ? dur : (base+" · "+dur)
        }
        return base
    }
    var body:some View{
        let dense=label.dense
        let radius:CGFloat=label.thumbWidth<52 ? 0:(dense ? 5:10)
        var activeLabel=label
        activeLabel.hovered=hovered
        return ZStack{
            OMPLibraryOpenButton(label:activeLabel,width:width,height:height,padding:padding,effectsEnabled:effectsEnabled,open:open)
            // Mount hover text/gradient ONLY on the hovered tile so scrolling rows
            // never lay out hidden Text subviews or offscreen clip masks.
            if isSquareMedia && hovered && label.thumbWidth>=52{
                let sub=dense ? "":hoverDetailText
                ZStack(alignment:.bottomLeading){
                    LinearGradient(colors:[.clear,.black.opacity(0.82)],startPoint:.center,endPoint:.bottom)
                    if label.item.kind == .video{
                        Image(systemName:"play.fill")
                            .font(.system(size:dense ? 14:20,weight:.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width:dense ? 28:40,height:dense ? 28:40)
                            .background(.black.opacity(0.45),in:Circle())
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
                    }
                    VStack(alignment:.leading,spacing:2){
                        Text(label.title)
                            .font(.system(size:dense ? 10:12,weight:.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                        if !sub.isEmpty{
                            Text(sub)
                                .font(.system(size:10))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }.padding(.horizontal,8).padding(.vertical,7)
                }
                .clipShape(RoundedRectangle(cornerRadius:radius))
                .allowsHitTesting(false)
            }
            if let onToggleSelect,(selected || hovered || anySelected){
                Button(action:onToggleSelect){
                    ZStack{
                        Circle()
                            .fill(selected ? accent : Color.black.opacity(0.45))
                            .frame(width:dense ? 18:22,height:dense ? 18:22)
                        Circle()
                            .strokeBorder(selected ? Color.white : Color.white.opacity(0.82),lineWidth:1.5)
                            .frame(width:dense ? 18:22,height:dense ? 18:22)
                        if selected{
                            Image(systemName:"checkmark")
                                .font(.system(size:dense ? 9:11,weight:.bold))
                                .foregroundStyle(.white)
                        }
                    }.frame(width:dense ? 24:28,height:dense ? 24:28).contentShape(Circle())
                }.buttonStyle(.plain)
                    .padding(dense ? 4:6)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            if hovered || favorite{
                Button(action:toggleFavorite){
                    Image(systemName:favorite ? "heart.fill":"heart")
                        .font(.system(size:dense ? 11:16)).foregroundStyle(favorite ? accent:Color.white)
                        .frame(width:dense ? 20:30,height:dense ? 20:30)
                        .background(.black.opacity(0.45),in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                    .padding(dense ? 4:7)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing)
                    .help(favoriteTitle)
            }
        }.frame(width:width,height:height)
            .background(fill,in:RoundedRectangle(cornerRadius:radius))
            .overlay(RoundedRectangle(cornerRadius:radius).strokeBorder(selected || keyboardSelected ? accent:accent.opacity(0.15),lineWidth:selected ? 2.5:1).allowsHitTesting(false))
            .clipped()
            .help(label.item.name)
            .contextMenu{menu()}
            .onHover{inside in
                OMPNativeLibraryDragCoordinator.shared.noteHover(inside:inside,itemID:label.item.id,urls:dragURLs)
                if inside{if !hovered,!OMPScrollActivity.busy{hovered=true}}
                else if hovered{hovered=false}
            }
            .onDisappear{
                OMPNativeLibraryDragCoordinator.shared.noteHover(inside:false,itemID:label.item.id,urls:nil)
            }
    }
}
struct OMPLibraryListCell:View{
    let label:OMPLibraryCellLabel
    let favorite:Bool
    let fill:Color
    let effectsEnabled:Bool
    let favoriteTitle:String
    var dragURLs:(()->[URL])?=nil
    let open:()->Void
    let toggleFavorite:()->Void
    let menu:()->AnyView
    @OMPState private var hovered=false
    // .272 fresh list traversals regressed versus .271; retain the measured
    // stack baseline by default and keep the overlay as an explicit A/B candidate.
    private static let legacyStack=ProcessInfo.processInfo.environment["OMP_LIST_ROW_LAYOUT"] != "overlay" ||
        UserDefaults.standard.bool(forKey:"media.library.useLegacyListRowStack")
    private var favoriteButton:some View{
        Button(action:toggleFavorite){OMPWindowIconLabel(symbol:favorite ? "heart.fill":"heart").equatable()}
            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(favoriteTitle).accessibilityLabel(favoriteTitle)
    }
    @ViewBuilder private var rowContent:some View{
        let primary=OMPLibraryOpenButton(label:label,width:nil,height:nil,padding:0,effectsEnabled:effectsEnabled,open:open)
        let side=OMPWindowIconLabel.side
        let gap:CGFloat=6
        if Self.legacyStack{
            HStack(spacing:gap){
                primary
                if hovered || favorite{favoriteButton}
                else{Color.clear.frame(width:side,height:side).allowsHitTesting(false).accessibilityHidden(true)}
            }
        }else{
            // Reserve the fixed favorite slot outside the open button's hit
            // target. The overlay does not participate in row sizing and
            // a hidden favorite needs no placeholder.
            primary.padding(.trailing,side+gap).frame(minHeight:side)
                .overlay(alignment:.trailing){
                    if hovered || favorite{favoriteButton}
                }
        }
    }
    var body:some View{
        rowContent.padding(5).frame(maxWidth:.infinity).background(fill,in:RoundedRectangle(cornerRadius:8)).clipped()
            .contextMenu{menu()}
            .onHover{inside in
                OMPNativeLibraryDragCoordinator.shared.noteHover(inside:inside,itemID:label.item.id,urls:dragURLs)
                if inside{if !hovered,!OMPScrollActivity.busy{hovered=true}}
                else if hovered{hovered=false}
            }
            .onDisappear{
                OMPNativeLibraryDragCoordinator.shared.noteHover(inside:false,itemID:label.item.id,urls:nil)
            }
    }
}
// The unfiltered IPTV roster depends on source masks, hidden folders and
// the selected source/folder, all covered by these revisioned inputs.
struct OMPChannelBaseKey:Equatable{
    let revision:UInt64
    let sourceID:String
    let folder:String
}
struct OMPChannelBaseGroupsKey:Equatable{
    let base:OMPChannelBaseKey
    let sort:String
    let order:Data
}
struct OMPChannelPresentationKey:Equatable{
    let revision:UInt64
    let sourceID:String
    let folder:String
    let group:String
    let favorites:Bool
    let query:String
    let folderSort:String
    let channelSort:String
    let folderOrder:Data
}
// Flatten expanded IPTV list folders into stable single-row elements.
// A variable number of views emitted by an outer ForEach makes SwiftUI
// enumerate nested child lists to resolve lazy placement and scroll IDs.
enum OMPChannelListRow:Identifiable{
    case header(OMPChannelFolder,Bool)
    case channel(MediaEntry)
    var id:String{
        switch self{
        case .header(let folder,_):return "omp-iptv-header:"+folder.id
        case .channel(let item):return item.id
        }
    }
}
// A grid row has a fixed height and a stable identity independent of
// its individual buttons. Avoid asking LazyVGrid to negotiate every
// cell's placement for a layout whose columns are already fixed.
struct OMPLibraryGridRow:Identifiable{
    let id:String
    let entries:ArraySlice<MediaEntry>
    static func make(_ entries:[MediaEntry],columns:Int)->[Self]{
        guard !entries.isEmpty else{return []}
        let count=max(1,columns)
        return stride(from:0,to:entries.count,by:count).map{start in
            Self(id:identity(entries[start]),entries:entries[start..<min(entries.count,start+count)])
        }
    }
    static func identity(_ first:MediaEntry)->String{"omp-grid-row:"+first.id}
}
// Tiles already have exact dimensions; a partial last row keeps its
// full logical width and leading alignment. Avoid HStack's flexible-size
// negotiation on every lazy row during the native scroll/layout transaction.
@available(macOS 13.0,*)
struct OMPFixedLibraryGridRowLayout:Layout{
    let tileWidth:CGFloat
    let tileHeight:CGFloat
    let rowWidth:CGFloat
    let spacing:CGFloat
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Void)->CGSize{
        CGSize(width:rowWidth,height:tileHeight)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Void){
        let tileProposal=ProposedViewSize(width:tileWidth,height:tileHeight)
        // The caller uses this layout only for left-to-right direction.
        for (index,subview) in subviews.enumerated(){
            subview.place(at:CGPoint(x:bounds.minX+CGFloat(index)*(tileWidth+spacing),y:bounds.minY),
                          anchor:.topLeading,proposal:tileProposal)
        }
    }
}
// The player shell already knows the exact viewport, header and transport
// heights, and the fixed 218pt sidebar width. Supply those proposals
// directly instead of repeatedly probing the media tree for ideal sizes.
// Use AnyLayout at the call site to retain existing child identities.
// A/B candidate: use one lazy grid with known fixed column sizes rather
// than a lazy stack of custom row layouts. Keep the row implementation
// for explicit rollback and RTL, including its original scroll targets.
// Fixed document geometry, with a bounded window of actual SwiftUI tiles.
// Native scrolling remains owned by the original NSScrollView. Only crossing
// an overscan boundary changes the materialized rows, not every pixel of scroll.
// The old LazyVGrid remains an A/B fallback for accessibility and regressions.
private struct OMPGridViewportProbe:NSViewRepresentable{
    let contextKey:String
    let count:Int
    let pitch:CGFloat
    let keyboardRow:Int?
    let changed:(Range<Int>)->Void
    final class Probe:NSView{
        override var isFlipped:Bool{true}
        private weak var clip:NSClipView?
        private var contextKey=""
        private var count=0
        private var pitch:CGFloat=1
        private var previousKeyboardRow:Int?
        private var pendingKeyboardRow:Int?
        private var delivered:Range<Int>?
        private var queued=false
        private var changed:((Range<Int>)->Void)?
        override func hitTest(_ point:NSPoint)->NSView?{nil}
        func configure(_ value:OMPGridViewportProbe){
            if contextKey != value.contextKey{
                contextKey=value.contextKey;delivered=nil
                previousKeyboardRow=value.keyboardRow;pendingKeyboardRow=nil
            }else if previousKeyboardRow != value.keyboardRow{
                previousKeyboardRow=value.keyboardRow;pendingKeyboardRow=value.keyboardRow
            }
            if count != value.count || pitch != value.pitch{delivered=nil}
            count=value.count;pitch=value.pitch;changed=value.changed
            schedule()
        }
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if window==nil{detach()}else{schedule()}
        }
        override func viewDidMoveToSuperview(){super.viewDidMoveToSuperview();schedule()}
        override func layout(){super.layout();schedule()}
        func detach(){
            NotificationCenter.default.removeObserver(self)
            clip=nil;delivered=nil
        }
        deinit{NotificationCenter.default.removeObserver(self)}
        @objc private func boundsChanged(_ note:Notification){schedule()}
        private func schedule(){
            guard window != nil,!queued else{return}
            queued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.queued=false;self.refresh()
            }
        }
        private func refresh(){
            guard window != nil,let scroll=enclosingScrollView,pitch.isFinite,pitch>0,count>0,bounds.height>0 else{return}
            let native=scroll.contentView
            if clip !== native{
                detach();clip=native
                native.postsBoundsChangedNotifications=true
                NotificationCenter.default.addObserver(self,selector:#selector(boundsChanged(_:)),name:NSView.boundsDidChangeNotification,object:native)
            }
            // A keyboard jump may target a row that has no SwiftUI view yet.
            // Compute its center in native clip coordinates rather than
            // asking ScrollViewReader to find an unmaterialized child.
            if let row=pendingKeyboardRow,row>=0,row<count{
                pendingKeyboardRow=nil
                let center=convert(NSPoint(x:0,y:(CGFloat(row)+0.5)*pitch),to:native)
                var requested=native.bounds
                requested.origin.y=center.y-requested.height/2
                let clamped=native.constrainBoundsRect(requested)
                if clamped.origin != native.bounds.origin{
                    native.scroll(to:clamped.origin);scroll.reflectScrolledClipView(native)
                }
            }
            let visible=convert(native.bounds,from:native)
            guard visible.minY.isFinite,visible.maxY.isFinite,visible.height>0 else{return}
            let first=Int(max(0,min(CGFloat(count-1),floor(visible.minY/pitch))))
            let end=Int(max(CGFloat(first+1),min(CGFloat(count),ceil(visible.maxY/pitch))))
            // Hysteresis: refresh only when within one row of the window edge.
            if let old=delivered,old.lowerBound<=first,old.upperBound>=end,
               (old.lowerBound==0 || first-old.lowerBound>=1),
               (old.upperBound==count || old.upperBound-end>=1){return}
            let next=max(0,first-3)..<min(count,end+3)
            guard next != delivered else{return}
            delivered=next;changed?(next)
        }
    }
    func makeNSView(context:Context)->Probe{let p=Probe(frame:.zero);p.configure(self);return p}
    func updateNSView(_ view:Probe,context:Context){view.configure(self)}
    static func dismantleNSView(_ view:Probe,coordinator:()){view.detach()}
}
@available(macOS 13.0,*)
struct OMPViewportGrid<Tile:View>:View{
    let rows:[OMPLibraryGridRow]
    let contextKey:String
    let keyboardRow:Int?
    let tileWidth:CGFloat
    let tileHeight:CGFloat
    let rowWidth:CGFloat
    let gap:CGFloat
    let viewportHeight:CGFloat
    let tile:(MediaEntry)->Tile
    @OMPState private var window:Range<Int>?
    var body:some View{
        let pitch=tileHeight+gap
        let count=rows.count
        let initial=0..<min(count,max(1,Int(ceil(max(0,viewportHeight)/max(1,pitch)))+3))
        let proposed=window ?? initial
        let lower=max(0,proposed.lowerBound);let active=lower<count ? lower..<min(count,max(lower,proposed.upperBound)):initial
        let total=count>0 ? CGFloat(count)*pitch-gap:0
        VStack(spacing:0){
            Color.clear.frame(height:CGFloat(active.lowerBound)*pitch).accessibilityHidden(true).allowsHitTesting(false)
            ForEach(rows[active]){row in
                OMPFixedLibraryGridRowLayout(tileWidth:tileWidth,tileHeight:tileHeight,rowWidth:rowWidth,spacing:gap){
                    ForEach(row.entries){item in tile(item)}
                }.frame(width:rowWidth,height:tileHeight,alignment:.leading)
                    .padding(.bottom,gap)
            }
            Color.clear.frame(height:max(0,CGFloat(count-active.upperBound)*pitch)).accessibilityHidden(true).allowsHitTesting(false)
        }.frame(width:rowWidth,height:total,alignment:.topLeading)
            .clipped()
            .background(OMPGridViewportProbe(contextKey:contextKey,count:count,pitch:pitch,keyboardRow:keyboardRow){next in
                if window != next{window=next}
            }.allowsHitTesting(false).accessibilityHidden(true))
            .frame(maxWidth:.infinity)
            .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
    }
}
// .144 experiment: retain a fixed AppKit document surface and recycle row
// hosting views instead of publishing a SwiftUI range for every viewport step.
// The original native scroll view, scroll memory, tile actions and menus stay intact.
@available(macOS 13.0,*)
private let ompRecycledGridPoolLimit:Int=ProcessInfo.processInfo.physicalMemory<=8_589_934_592 ? 8:12
private let ompLegacyRecycledLayoutSchedule=UserDefaults.standard.bool(forKey:"media.library.legacyRecycledLayoutSchedule")
// A recycled host is a stable shell. ForEach still owns MediaEntry identity.
private let ompLegacyRecycledRootIdentity=ProcessInfo.processInfo.environment["OMP_GRID_ROW_IDENTITY"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.useLegacyRecycledRootIdentity")
private let ompLegacyGridParkedPool=ProcessInfo.processInfo.environment["OMP_GRID_PARKED_POOL"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyGridParkedPool")
private func ompGridCanPark(deferred:Bool,legacy:Bool,parked:Int,detached:Int,limit:Int)->Bool{
    deferred && !legacy && parked<2 && parked+detached<limit
}
private func ompRecycledRootIdentity(contextKey:String,rowID:String)->String{
    ompLegacyRecycledRootIdentity ? rowID:contextKey
}
// Benchmark-only attribution for the exact scroll view; no score inputs.
@MainActor
// Grid refresh v2 diagnostics attribute ~98.6% of synchronous refresh
// time to the explicit CA commit. Let the existing AppKit run-loop
// transaction batch pure-scroll changes; keep the explicit path for
// initial, idle stationary and focused configuration refreshes and rollback.
private let ompLegacyRecycledGridCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyRecycledGridCommit")
private let ompLegacyDirtyScrollCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "pure_scroll" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyDirtyScrollCommit")
private let ompLegacyStationaryDirtyScrollCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "moving_only" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyStationaryDirtyScrollCommit")
// Retain the v7 active-scroll-only dirty policy for A/B and rollback.
private let ompLegacyIdleStationaryDirtyCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "active_dirty" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyIdleStationaryDirtyCommit")
// .58 sidebar_toggle: 50.76 ms of a 51.68 ms refresh was the
// explicit no-previous-range commit after a geometry invalidation.
private let ompLegacyGeometryResetCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "geometry_explicit" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyGeometryResetCommit")
// .61 grid_mode: a cold explicit commit consumed 45.20 ms of a 46.45 ms refresh.
private let ompLegacyColdMountCommit=ProcessInfo.processInfo.environment["OMP_GRID_TRANSACTION"] == "cold_explicit" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyColdMountCommit")
private func ompGridCoalescesColdMount(dirty:Bool,hasPreviousRange:Bool,hasExistingHosts:Bool,hasFocus:Bool,scrollBusy:Bool,rollback:Bool)->Bool{
    dirty && !hasPreviousRange && !hasExistingHosts && !hasFocus && !scrollBusy && !rollback
}
// .62 grid_mode: six cold hosts spent 35.97 ms in row layout while
// the synchronous refresh took 1.31 ms. Avoid mounting offscreen spare
// rows on an empty, stationary, unfocused grid. Restore two spare rows
// on actual scrolling and retain the .62 one-spare policy for rollback.
private let ompLegacyColdGridOverscan=ProcessInfo.processInfo.environment["OMP_GRID_COLD_OVERSCAN"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyColdGridOverscan")
private let ompOneSpareColdGridOverscan=ProcessInfo.processInfo.environment["OMP_GRID_COLD_OVERSCAN"] == "one" ||
    UserDefaults.standard.bool(forKey:"media.library.oneSpareColdGridOverscan")
// .63 tab_music repeated warm rebind/layout work on a stationary context change.
// Keep visible rows only for a same-geometry, unfocused context reset; the
// separate rollback leaves the existing cold-mount policy unchanged.
private let ompLegacyWarmContextGridOverscan=ProcessInfo.processInfo.environment["OMP_GRID_CONTEXT_OVERSCAN"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyWarmContextGridOverscan")
// .65 first baseline Home: the cold refresh preceded scrollMemory:apply;
// eight hosts were created and 28 layouts took 47.01 ms. Keep the existing
// visible-only cold range through one exact clip restoration as for warm
// context changes. A separate rollback preserves the .65 warm policy.
private let ompLegacyColdGridRestore=ProcessInfo.processInfo.environment["OMP_GRID_COLD_RESTORE"] == "legacy" ||
    UserDefaults.standard.bool(forKey:"media.library.legacyColdGridRestore")
private struct OMPGridColdOverscan{
    private var origin:CGFloat?
    private var visibleOnly=false
    private var restoreEligible=false
    mutating func cancelRestoration(){restoreEligible=false}
    mutating func reset(){origin=nil;visibleOnly=false;cancelRestoration()}
    mutating func rows(cold:Bool,warmContextReset:Bool,scrollOrigin:CGFloat,scrollBusy:Bool,legacy:Bool,allowVisibleOnly:Bool,restoredOrigin:Bool,coldRestoreEnabled:Bool)->Int{
        if legacy || scrollBusy || !scrollOrigin.isFinite{reset();return 2}
        if cold || (warmContextReset && allowVisibleOnly){
            origin=scrollOrigin;visibleOnly=allowVisibleOnly
            restoreEligible = allowVisibleOnly && (cold ? coldRestoreEnabled:warmContextReset)
        }
        if !allowVisibleOnly{cancelRestoration()}
        if restoreEligible && restoredOrigin && allowVisibleOnly{
            origin=scrollOrigin;cancelRestoration()
        }
        if origin==scrollOrigin{
            if !allowVisibleOnly{visibleOnly=false}
            return visibleOnly ? 0:1
        }
        reset();return 2
    }
}
private func ompGridCoalescesGeometryReset(dirty:Bool,geometryReset:Bool,hasActiveRows:Bool,hasFocus:Bool,rollback:Bool)->Bool{
    dirty && geometryReset && hasActiveRows && !hasFocus && !rollback
}
private func ompGridUsesDeferredCommit(dirty:Bool,hasPreviousRange:Bool,legacy:Bool)->Bool{
    !dirty && hasPreviousRange && !legacy
}
private func ompGridCoalescesDirtyScroll(dirty:Bool,hasPreviousRange:Bool,rangeChanged:Bool,scrollBusy:Bool,hasFocus:Bool,legacy:Bool,stationaryRollback:Bool,idleStationaryRollback:Bool)->Bool{
    dirty && hasPreviousRange && !hasFocus && !legacy && (rangeChanged || (!stationaryRollback && (scrollBusy || !idleStationaryRollback)))
}
private func ompGridDirtyCommitReason(hasPreviousRange:Bool,rangeChanged:Bool,scrollBusy:Bool,hasFocus:Bool,legacy:Bool,stationaryRollback:Bool,idleStationaryRollback:Bool)->String{
    if legacy{return "explicit_rollback"}
    if !hasPreviousRange{return "explicit_no_previous_range"}
    if hasFocus{return "explicit_focused"}
    if rangeChanged{return "implicit_dirty_scroll"}
    if stationaryRollback{return "explicit_stationary_rollback"}
    if scrollBusy{return "implicit_dirty_stationary_scroll"}
    return idleStationaryRollback ? "explicit_stationary_range":"implicit_dirty_idle_stationary"
}
private func ompGridTransactionEnd(deferred:Bool,begin:()->Void,commit:@escaping ()->Void,read:()->Bool,set:@escaping (Bool)->Void)->()->Void{
    if deferred{
        let previous=read();set(true)
        return {set(previous)}
    }
    begin();set(true)
    return commit
}
final class OMPGridScrollProbe{
    private static var active:OMPGridScrollProbe?
    private let target:ObjectIdentifier
    private var refreshes=0,dirtyRefreshes=0,created=0,reused=0,rebound=0,frameWrites=0
    private var refreshMs=0.0,maxRefreshMs=0.0
    private var dirtyTransactionCounts:[String:Int]=[:]
    private var dirtyRefreshMaxMs:[String:Double]=[:]
    private var phaseMs:[String:Double]=[:],phaseMaxMs:[String:Double]=[:],phaseCounts:[String:Int]=[:]
    func measure<T>(_ phase:String,_ work:()->T)->T{
        let start=ProcessInfo.processInfo.systemUptime
        defer{
            let ms=(ProcessInfo.processInfo.systemUptime-start)*1000
            phaseMs[phase,default:0]+=ms;phaseMaxMs[phase]=max(phaseMaxMs[phase] ?? 0,ms)
            phaseCounts[phase,default:0]+=1
        }
        return work()
    }
    private init(_ scroll:AnyObject){target=ObjectIdentifier(scroll)}
    static func begin(_ scroll:AnyObject)->OMPGridScrollProbe{
        let probe=OMPGridScrollProbe(scroll);active=probe;return probe
    }
    static func current(_ scroll:AnyObject)->OMPGridScrollProbe?{
        guard let active,active.target==ObjectIdentifier(scroll) else{return nil}
        return active
    }
    func finish(){if Self.active === self{Self.active=nil}}
    func recordRefresh(ms:Double,dirty:Bool,dirtyReason:String?,created:Int,reused:Int,rebound:Int,frameWrites:Int){
        refreshes+=1;if dirty{dirtyRefreshes+=1}
        if let dirtyReason{
            dirtyTransactionCounts[dirtyReason,default:0]+=1
            dirtyRefreshMaxMs[dirtyReason]=max(dirtyRefreshMaxMs[dirtyReason] ?? 0,ms)
        }
        self.created+=created;self.reused+=reused;self.rebound+=rebound;self.frameWrites+=frameWrites
        refreshMs+=ms;maxRefreshMs=max(maxRefreshMs,ms)
    }
    @MainActor func report()->[String:Any]{
        ["policy":"recycled-grid-refresh-v8","dirtyTransactionCounts":dirtyTransactionCounts,"dirtyRefreshMaxMsByReason":dirtyRefreshMaxMs,"parkedPoolPolicy":ompLegacyGridParkedPool ? "detached_only":"hidden_attached_max2","transactionPolicy":ompLegacyRecycledGridCommit ? "explicit":(ompLegacyDirtyScrollCommit ? "implicit_pure_scroll":(ompLegacyStationaryDirtyScrollCommit ? "implicit_scroll_and_moving_dirty":(ompLegacyIdleStationaryDirtyCommit ? "implicit_scroll_and_active_dirty":"implicit_scroll_and_unfocused_dirty"))),"phaseTotalMs":phaseMs,"phaseMaxMs":phaseMaxMs,"phaseCounts":phaseCounts,"rootIdentityPolicy":ompLegacyRecycledRootIdentity ? "row":"context","refreshCount":refreshes,"dirtyRefreshCount":dirtyRefreshes,
         "createdHosts":created,"reusedHosts":reused,"rootRebinds":rebound,"frameWrites":frameWrites,
         "refreshTotalMs":refreshMs,"refreshMaxMs":maxRefreshMs]
    }
}
// Measure deferred AppKit hosting work separately from synchronous refresh.
@available(macOS 13.0,*)
private final class OMPMeasuredGridRowHost:NSHostingView<AnyView>{
    override func layout(){
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("grid:rowHostLayout",phase)}
        super.layout()
    }
}
@available(macOS 13.0,*)
struct OMPRecycledGrid<Tile:View>:NSViewRepresentable{
    let rows:[OMPLibraryGridRow]
    let contextKey:String
    let keyboardRow:Int?
    let tileWidth:CGFloat
    let tileHeight:CGFloat
    let rowWidth:CGFloat
    let gap:CGFloat
    let viewportHeight:CGFloat
    var dragURLsForItem:((MediaEntry)->[URL])?=nil
    var onEmptyClick:(()->Void)?=nil
    let tile:(MediaEntry)->Tile
    var total:CGFloat{rows.isEmpty ? 0:CGFloat(rows.count)*(tileHeight+gap)-gap}
    final class Surface:NSView{
        override var isFlipped:Bool{true}
        private var rowCount=0
        private var pitch:CGFloat=1
        private var rowWidth:CGFloat=1
        private var rowHeight:CGFloat=1
        private var tileWidth:CGFloat=1
        private var contextKey=""
        private var keyboardRow:Int?
        private var pendingKeyboardRow:Int?
        private var makeRow:((Int)->AnyView)?
        private weak var clip:NSClipView?
        private var active:[Int:NSHostingView<AnyView>]=[:]
        private var pool:[NSHostingView<AnyView>]=[]
        // Up to two hidden spare hosts share the existing pool budget.
        private var parked:[NSHostingView<AnyView>]=[]
        private var trimObserver:NSObjectProtocol?
        private var queued=false
        private var dirty=true
        private var lastRange:Range<Int>?
        private var geometryInvalidatedRange=false
        private var coldOverscan=OMPGridColdOverscan()
        private var warmContextResetPending=false
        private var restoredScrollOrigin:CGFloat?
        private var lastSurfaceSize=CGSize.zero
        override var intrinsicContentSize:NSSize{NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric)}
        func configure(_ value:OMPRecycledGrid,_ context:Context){
            let regionPhase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("grid:recycledConfigure",regionPhase)}
            let nextPitch=max(1,value.tileHeight+value.gap)
            if contextKey != value.contextKey{
                warmContextResetPending = !active.isEmpty && !ompLegacyWarmContextGridOverscan
                restoredScrollOrigin=nil
                contextKey=value.contextKey;keyboardRow=value.keyboardRow;pendingKeyboardRow=nil;lastRange=nil
                geometryInvalidatedRange=false;coldOverscan.reset()
            }else if keyboardRow != value.keyboardRow{
                keyboardRow=value.keyboardRow;pendingKeyboardRow=value.keyboardRow
            }
            let geometryChanged=pitch != nextPitch || rowWidth != value.rowWidth ||
                rowHeight != value.tileHeight || tileWidth != value.tileWidth
            if geometryChanged{
                warmContextResetPending=false;restoredScrollOrigin=nil;coldOverscan.cancelRestoration()
                // Column changes may change rowCount too; existing hosts
                // still need the complete dirty rebind, not a pure-scroll path.
                geometryInvalidatedRange=geometryInvalidatedRange || lastRange != nil
                lastRange=nil
            }else if rowCount != value.rows.count{
                restoredScrollOrigin=nil;coldOverscan.cancelRestoration()
                geometryInvalidatedRange=false;lastRange=nil
            }
            rowCount=value.rows.count;pitch=nextPitch;rowWidth=value.rowWidth;rowHeight=value.tileHeight;tileWidth=value.tileWidth
            let locale=context.environment.locale,scheme=context.environment.colorScheme
            let direction=context.environment.layoutDirection,enabled=context.environment.isEnabled
            let font=context.environment.font,control=context.environment.controlSize
            makeRow={index in
                let row=value.rows[index]
                return AnyView(OMPFixedLibraryGridRowLayout(tileWidth:value.tileWidth,tileHeight:value.tileHeight,rowWidth:value.rowWidth,spacing:value.gap){
                    ForEach(row.entries){item in value.tile(item)}
                }.frame(width:value.rowWidth,height:value.tileHeight,alignment:.topLeading)
                    .id(ompRecycledRootIdentity(contextKey:value.contextKey,rowID:row.id)).environment(\.locale,locale).environment(\.colorScheme,scheme)
                    .environment(\.layoutDirection,direction).environment(\.isEnabled,enabled)
                    .environment(\.font,font).environment(\.controlSize,control)
                    .transaction{tx in tx.animation=nil;tx.disablesAnimations=true})
            }
            let rowsCopy=value.rows,tW=value.tileWidth,tH=value.tileHeight,g=value.gap,p=nextPitch
            let dragProvider=value.dragURLsForItem
            let emptyClick=value.onEmptyClick
            if let dragProvider{
                OMPNativeLibraryDragCoordinator.shared.registerSurface(self,onEmptyClick:emptyClick){pt in
                    let rIdx=Int(floor(pt.y/max(1,p)))
                    guard rIdx>=0,rIdx<rowsCopy.count else{return nil}
                    let localY=pt.y-CGFloat(rIdx)*p
                    guard localY>=0,localY<=tH else{return nil}
                    let stepX=max(1,tW+g)
                    let cIdx=Int(floor(pt.x/stepX))
                    let entries=rowsCopy[rIdx].entries
                    guard cIdx>=0,cIdx<entries.count else{return nil}
                    let localX=pt.x-CGFloat(cIdx)*stepX
                    guard localX>=0,localX<=tW else{return nil}
                    let item=entries[cIdx]
                    return (item.id,dragProvider(item))
                }
            }else{
                OMPNativeLibraryDragCoordinator.shared.unregisterSurface(self)
            }
            installTrimObserverIfNeeded();dirty=true;schedule()
        }
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if window==nil{detach()}else{schedule()}
        }
        override func viewDidMoveToSuperview(){super.viewDidMoveToSuperview();schedule()}
        override func layout(){
            let phase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("grid:surfaceLayout",phase)}
            super.layout()
            let size=bounds.size
            if ompLegacyRecycledLayoutSchedule || dirty || lastRange == nil || lastSurfaceSize != size{
                lastSurfaceSize=size
                schedule()
            }
        }
        private func installTrimObserverIfNeeded(){
            guard trimObserver==nil else{return}
            trimObserver=NotificationCenter.default.addObserver(forName:Notification.Name("OMPTrimRecycledViews"),object:nil,queue:.main){[weak self] _ in
                self?.clearPool()
            }
        }
        private func clearParked(){
            for host in parked{host.removeFromSuperview()}
            parked.removeAll()
        }
        private func clearPool(){clearParked();pool.removeAll()}
        private func detach(){
            NotificationCenter.default.removeObserver(self);clip=nil;lastRange=nil;geometryInvalidatedRange=false;coldOverscan.reset();warmContextResetPending=false;restoredScrollOrigin=nil;clearPool()
        }
        func stop(){
            let regionPhase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("grid:recycledStop",regionPhase)}
            OMPNativeLibraryDragCoordinator.shared.unregisterSurface(self)
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver);self.trimObserver=nil}
            detach();makeRow=nil;active.values.forEach{$0.removeFromSuperview()};active.removeAll();pool.removeAll()
        }
        deinit{
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver)}
            NotificationCenter.default.removeObserver(self)
        }
        @objc private func clipChanged(_ notification:Notification){
            if let restoredScrollOrigin,clip?.bounds.minY != restoredScrollOrigin{self.restoredScrollOrigin=nil}
            schedule()
        }
        @objc private func clipRestored(_ notification:Notification){
            guard let clip,(notification.object as? NSClipView) === clip else{return}
            restoredScrollOrigin=clip.bounds.minY
            schedule()
        }
        private func schedule(){
            guard window != nil,!queued else{return};queued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return};self.queued=false;self.refresh()
            }
        }
        private func refresh(){
            guard window != nil,let scroll=enclosingScrollView,let makeRow,bounds.width>0,bounds.height>0 else{return}
            let regionPhase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("grid:recycledRefresh",regionPhase)}
            if rowCount<=0{
                geometryInvalidatedRange=false;coldOverscan.reset();warmContextResetPending=false;restoredScrollOrigin=nil
                clearParked()
                if !active.isEmpty{
                    for host in active.values{
                        host.removeFromSuperview()
                        if pool.count+parked.count<ompRecycledGridPoolLimit{pool.append(host)}
                    }
                    active.removeAll();lastRange=nil;dirty=false
                }
                return
            }
            let native=scroll.contentView
            if clip !== native{
                detach();clip=native;native.postsBoundsChangedNotifications=true
                NotificationCenter.default.addObserver(self,selector:#selector(clipChanged(_:)),name:NSView.boundsDidChangeNotification,object:native)
                NotificationCenter.default.addObserver(self,selector:#selector(clipRestored(_:)),name:OMPScrollActivity.libraryOffsetRestored,object:native)
            }
            let hadPendingKeyboardRow=pendingKeyboardRow != nil
            if let row=pendingKeyboardRow,row>=0,row<rowCount{
                pendingKeyboardRow=nil
                let center=convert(NSPoint(x:0,y:(CGFloat(row)+0.5)*pitch),to:native)
                var request=native.bounds;request.origin.y=center.y-request.height/2
                let clamped=native.constrainBoundsRect(request)
                if clamped.origin != native.bounds.origin{native.scroll(to:clamped.origin);scroll.reflectScrolledClipView(native)}
            }
            let visible=convert(native.bounds,from:native)
            guard visible.minY.isFinite,visible.maxY.isFinite,visible.height>0 else{return}
            let first=Int(max(0,min(CGFloat(rowCount-1),floor(visible.minY/pitch))))
            let end=Int(max(CGFloat(first+1),min(CGFloat(rowCount),ceil(visible.maxY/pitch))))
            let responder=window?.firstResponder as? NSView
            let allowVisibleOnly = !ompOneSpareColdGridOverscan && !hadPendingKeyboardRow &&
                keyboardRow==nil && responder !== self && responder?.isDescendant(of:self) != true &&
                (!active.isEmpty || (pool.isEmpty && parked.isEmpty))
            let warmContextReset=warmContextResetPending && !active.isEmpty
            warmContextResetPending=false
            // Re-anchor an eligible visible-only range to one explicit
            // restoration of this clip, never to ordinary wheel/keyboard/
            // geometry motion. Cold restoration has its own rollback.
            let restoredOrigin=restoredScrollOrigin == native.bounds.minY
            restoredScrollOrigin=nil
            let overscan=coldOverscan.rows(cold:active.isEmpty,warmContextReset:warmContextReset,scrollOrigin:native.bounds.minY,
                scrollBusy:OMPScrollActivity.busy,legacy:ompLegacyColdGridOverscan,allowVisibleOnly:allowVisibleOnly,restoredOrigin:restoredOrigin,coldRestoreEnabled:!ompLegacyColdGridRestore)
            let range=max(0,first-overscan)..<min(rowCount,end+overscan)
            guard dirty || range != lastRange else{return}
            let updateExisting=dirty
            let pureScroll=ompGridUsesDeferredCommit(dirty:updateExisting,hasPreviousRange:lastRange != nil,legacy:ompLegacyRecycledGridCommit)
            // V298 measured all four dirty commits in stationary row ranges.
            // During native scroll activity, the overscan range may stay
            // unchanged even while the clip moves. Batch this case too,
            // preserving dirty rebinds, focus and pool handling. In .317 the
            // remaining stationary commits cost 4.67/4.89 ms during grid
            // traversals. Coalesce unfocused stationary updates even after
            // the scroll activity window; preserve all rebinds and frames.
            // Geometry and context changes still invalidate lastRange.
            let hadPreviousRange=lastRange != nil,rangeChanged=lastRange != range
            let hasDirtyFocus=updateExisting && (responder === self || responder?.isDescendant(of:self) == true)
            let dirtyRollback=updateExisting && (ompLegacyRecycledGridCommit || ompLegacyDirtyScrollCommit)
            let stationaryRollback=updateExisting && ompLegacyStationaryDirtyScrollCommit
            let scrollBusy=updateExisting && hadPreviousRange && !rangeChanged && OMPScrollActivity.busy
            // Coalesce established unfocused geometry resets. Cold mounting
            // is eligible separately only without any existing/pooled hosts,
            // focus or scroll activity. Keep context replacement explicit.
            let deferredGeometry=ompGridCoalescesGeometryReset(dirty:updateExisting,
                geometryReset:geometryInvalidatedRange && !hadPreviousRange,hasActiveRows:!active.isEmpty,
                hasFocus:hasDirtyFocus,rollback:dirtyRollback || stationaryRollback ||
                    ompLegacyIdleStationaryDirtyCommit || ompLegacyGeometryResetCommit)
            let deferredCold=ompGridCoalescesColdMount(dirty:updateExisting,
                hasPreviousRange:hadPreviousRange || geometryInvalidatedRange,
                hasExistingHosts:!active.isEmpty || !pool.isEmpty || !parked.isEmpty,
                hasFocus:hasDirtyFocus,scrollBusy:OMPScrollActivity.busy || hadPendingKeyboardRow,
                rollback:dirtyRollback || stationaryRollback || ompLegacyIdleStationaryDirtyCommit ||
                    ompLegacyGeometryResetCommit || ompLegacyColdMountCommit)
            let deferredCommit=deferredCold || deferredGeometry || pureScroll || ompGridCoalescesDirtyScroll(dirty:updateExisting,
                hasPreviousRange:hadPreviousRange,rangeChanged:rangeChanged,scrollBusy:scrollBusy,
                hasFocus:hasDirtyFocus,legacy:dirtyRollback,stationaryRollback:stationaryRollback,
                idleStationaryRollback:ompLegacyIdleStationaryDirtyCommit)
            dirty=false;lastRange=range;geometryInvalidatedRange=false
            let probe=OMPGridScrollProbe.current(scroll)
            let probeStart=probe.map{_ in ProcessInfo.processInfo.systemUptime}
            let dirtyReason=probe != nil && updateExisting ? (deferredCold ? "implicit_dirty_cold_mount":(deferredGeometry ? "implicit_dirty_geometry_reset":ompGridDirtyCommitReason(
                hasPreviousRange:hadPreviousRange,rangeChanged:rangeChanged,scrollBusy:scrollBusy,
                hasFocus:hasDirtyFocus,legacy:dirtyRollback,stationaryRollback:stationaryRollback,
                idleStationaryRollback:ompLegacyIdleStationaryDirtyCommit))):nil
            // Disjoint synchronous costs only; deferred AppKit/SwiftUI layout
            // is still reflected in the existing gap metric.
            // The scroll probe only exists during grid traversals. Attribute
            // refresh work to ordinary scored UI actions as well, without
            // changing the scroll probe's keys or the transaction policy.
            func timed<T>(_ phase:String,regionKey:String?=nil,_ work:()->T)->T{
                let started=OMPLibraryRegionPhases.clock()
                defer{
                    if let started{OMPLibraryRegionPhases.recordSince("grid:refresh:"+(regionKey ?? phase),started)}
                }
                guard let probe else{return work()}
                return probe.measure(phase,work)
            }
            func bindRow(_ host:NSHostingView<AnyView>,_ index:Int){
                let root=timed("makeRow"){makeRow(index)}
                timed("rootAssign"){host.rootView=root}
            }
            var created=0,reusedCount=0,rebound=0,frameWrites=0
            defer{
                if let probe,let probeStart{
                    probe.recordRefresh(ms:(ProcessInfo.processInfo.systemUptime-probeStart)*1000,dirty:updateExisting,
                        dirtyReason:dirtyReason,created:created,reused:reusedCount,rebound:rebound,frameWrites:frameWrites)
                }
            }
            let finishTransaction=ompGridTransactionEnd(deferred:deferredCommit,
                begin:{CATransaction.begin()},commit:{CATransaction.commit()},
                read:{CATransaction.disableActions()},set:{CATransaction.setDisableActions($0)})
            defer{
                // An implicit scope is not a measured commit; end-to-end
                // wake gaps still include the run-loop's eventual CA flush.
                let phase=deferredCommit ? "implicitScopeRestore":"transactionCommit"
                let regionKey=deferredCold ? "coldMountScopeRestore":(deferredGeometry ? "geometryScopeRestore":(deferredCommit ? phase:(!hadPreviousRange ? "commitNoPreviousRange":(hasDirtyFocus ? "commitFocused":"commitOther"))))
                timed(phase,regionKey:regionKey){finishTransaction()}
            }
            // For pure scrolling, exchange outgoing and incoming rows on
            // the same document surface without a window detach/attach cycle.
            // Keep the original detached pool path for configuration updates
            // and rows containing the current first responder.
            if !pureScroll{timed("clearParked"){clearParked()}}
            var attachedReuse:[NSHostingView<AnyView>]=[]
            for index in Array(active.keys) where !range.contains(index){
                if let host=active.removeValue(forKey:index){
                    if !updateExisting,host.superview === self,
                       responder !== host,responder?.isDescendant(of:host) != true{
                        attachedReuse.append(host)
                    }else{
                        timed("detach"){host.removeFromSuperview()}
                        if pool.count+parked.count<ompRecycledGridPoolLimit{pool.append(host)}
                    }
                }
            }
            for index in range{
                let target=NSRect(x:0,y:CGFloat(index)*pitch,width:rowWidth,height:rowHeight)
                if let host=active[index]{
                    if updateExisting{bindRow(host,index);if probe != nil{rebound+=1}}
                    if host.frame != target{timed("frame"){host.frame=target};if probe != nil{frameWrites+=1}}
                }else{
                    let host:NSHostingView<AnyView>
                    var wasParked=false
                    if let reused=attachedReuse.popLast(){host=reused;bindRow(host,index);if probe != nil{reusedCount+=1;rebound+=1}}
                    else if let reused=parked.popLast(){host=reused;wasParked=true;bindRow(host,index);if probe != nil{reusedCount+=1;rebound+=1}}
                    else if let reused=pool.popLast(){host=reused;bindRow(host,index);if probe != nil{reusedCount+=1;rebound+=1}}
                    else{
                        let root=timed("makeRow"){makeRow(index)}
                        host=timed("hostCreate"){
                            // Keep the production host type unchanged outside the local benchmark.
                            let view:NSHostingView<AnyView>
                            if OMPBenchmark.directory != nil{view=OMPMeasuredGridRowHost(rootView:root)}
                            else{view=NSHostingView(rootView:root)}
                            view.sizingOptions=[]
                            return view
                        }
                        if probe != nil{created+=1}
                    }
                    timed("frame"){host.frame=target};if probe != nil{frameWrites+=1}
                    if host.superview !== self{timed("attach"){self.addSubview(host)}}
                    if wasParked{timed("unpark"){host.isHidden=false}}
                    active[index]=host
                }
            }
            // Shrinking the visible range still retires surplus rows and
            // respects the original memory ceiling.
            for host in attachedReuse{
                // A small hidden pool avoids repeated window attach on range
                // oscillation. Never park focused rows or configuration work.
                let currentResponder=window?.firstResponder as? NSView
                if ompGridCanPark(deferred:pureScroll,legacy:ompLegacyGridParkedPool,parked:parked.count,detached:pool.count,limit:ompRecycledGridPoolLimit),
                   host.superview === self,currentResponder !== host,currentResponder?.isDescendant(of:host) != true{
                    timed("park"){host.isHidden=true};parked.append(host)
                }else{
                    timed("detach"){host.removeFromSuperview()}
                    if pool.count+parked.count<ompRecycledGridPoolLimit{pool.append(host)}
                }
            }
        }
    }
    func makeNSView(context:Context)->Surface{let view=Surface(frame:.zero);view.configure(self,context);return view}
    func updateNSView(_ view:Surface,context:Context){view.configure(self,context)}
    static func dismantleNSView(_ view:Surface,coordinator:()){view.stop()}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:Surface,context:Context)->CGSize?{CGSize(width:rowWidth,height:total)}
}

/// AppKit recycled NSHostingView engine for Timeline ("Hiển thị theo ngày") mode.
/// Keeps header hosts and fixed-layout tile-row hosts in separate active/parked/detached pools
/// with sizingOptions=[] and deferred CATransaction batching, matching flat OMPRecycledGrid.
private final class OMPCALayerTileRowView:NSView{
    override var isFlipped:Bool{true}
    private var tileLayers:[CALayer]=[]
    private var rowEntries:[MediaEntry]=[]
    private var loadTasks:[String:Task<Void,Never>]=[:]
    override init(frame:NSRect){super.init(frame:frame);wantsLayer=true}
    required init?(coder:NSCoder){fatalError()}
    func resetForPool(){
        for (_,t) in loadTasks{t.cancel()};loadTasks.removeAll()
        rowEntries.removeAll()
        CATransaction.begin();CATransaction.setDisableActions(true)
        for l in tileLayers{l.isHidden=true;l.contents=nil}
        CATransaction.commit()
    }
    func configure(entries:[MediaEntry],tileWidth:CGFloat,tileHeight:CGFloat,gap:CGFloat,cornerRadius:CGFloat,selectedIDs:Set<String>,accentColor:CGColor){
        let prevIDs=rowEntries.map(\.id)
        rowEntries=entries
        let activeSet=Set(entries.map(\.id))
        for (id,task) in loadTasks where !activeSet.contains(id){task.cancel();loadTasks.removeValue(forKey:id)}
        guard let root=layer else{return}
        let prevDisabled=CATransaction.disableActions()
        CATransaction.setDisableActions(true)
        defer{CATransaction.setDisableActions(prevDisabled)}
        let bg=NSColor.labelColor.withAlphaComponent(0.08).cgColor
        while tileLayers.count<entries.count{
            let l=CALayer()
            l.contentsGravity = .resizeAspectFill
            l.masksToBounds=true
            l.backgroundColor=bg
            root.addSublayer(l)
            tileLayers.append(l)
        }
        for i in entries.count..<tileLayers.count{
            tileLayers[i].isHidden=true;tileLayers[i].contents=nil
        }
        let step=tileWidth+gap
        for (i,item) in entries.enumerated(){
            let l=tileLayers[i]
            let frame=CGRect(x:CGFloat(i)*step,y:0,width:tileWidth,height:tileHeight)
            if l.frame != frame{l.frame=frame}
            if l.cornerRadius != cornerRadius{l.cornerRadius=cornerRadius}
            let sel=selectedIDs.contains(item.id)
            l.borderWidth=sel ? 2:0
            l.borderColor=sel ? accentColor:nil
            if l.isHidden{l.isHidden=false}
            let sameItem=i<prevIDs.count && prevIDs[i]==item.id
            if let cg=OMPMediaThumbnail.cachedMicroCG(item.id){
                l.contents=cg
                loadTasks.removeValue(forKey:item.id)?.cancel()
            }else{
                if !sameItem{l.contents=nil}
                if loadTasks[item.id]==nil{
                    let id=item.id
                    let entry=item
                    let idx=i
                    loadTasks[id]=Task{ @MainActor [weak self] in
                        let cg=await OMPMediaThumbnail.prepareMicro(entry)
                        guard let self else{return}
                        self.loadTasks.removeValue(forKey:id)
                        guard !Task.isCancelled,idx<self.rowEntries.count,self.rowEntries[idx].id==id,idx<self.tileLayers.count else{return}
                        if let cg{
                            CATransaction.begin();CATransaction.setDisableActions(true)
                            self.tileLayers[idx].contents=cg
                            CATransaction.commit()
                        }
                    }
                }
            }
        }
    }
    deinit{for (_,t) in loadTasks{t.cancel()}}
}
@available(macOS 13.0,*)
struct OMPRecycledTimelineGrid<Tile:View,Header:View>:NSViewRepresentable{
    let layout:OMPFileFacts.TimelineLayout
    let contextKey:String
    let keyboardRow:Int?
    let tileWidth:CGFloat
    let tileHeight:CGFloat
    let rowWidth:CGFloat
    let gap:CGFloat
    var dragURLsForItem:((MediaEntry)->[URL])?=nil
    var onEmptyClick:(()->Void)?=nil
    var fastCALayerMode:Bool=false
    var selectedIDs:Set<String>=[]
    var accentCGColor:CGColor?=nil
    var onOpenItem:((MediaEntry)->Void)?=nil
    var onToggleSelectItem:((MediaEntry)->Void)?=nil
    let headerView:(OMPFileFacts.TimelineHeader)->Header
    let tileView:(MediaEntry)->Tile

    final class Surface:NSView{
        override var isFlipped:Bool{true}
        private var layoutData:OMPFileFacts.TimelineLayout?
        private var rowWidth:CGFloat=1
        private var tileWidth:CGFloat=1
        private var tileHeight:CGFloat=1
        private var gap:CGFloat=4
        private var contextKey=""
        private var keyboardRow:Int?
        private var pendingKeyboardRow:Int?
        private var makeHeader:((OMPFileFacts.TimelineHeader)->AnyView)?
        private var fastCALayerMode=false
        private var selectedIDs:Set<String>=[]
        private var accentCGColor:CGColor?
        private var onOpenItem:((MediaEntry)->Void)?
        private var onToggleSelectItem:((MediaEntry)->Void)?
        private var activeCATiles:[Int:OMPCALayerTileRowView]=[:]
        private var parkedCATiles:[OMPCALayerTileRowView]=[]
        private var caTilePool:[OMPCALayerTileRowView]=[]
        private var trackingArea:NSTrackingArea?
        private var makeTileRow:((OMPLibraryGridRow)->AnyView)?
        private weak var clip:NSClipView?
        private var activeTiles:[Int:NSHostingView<AnyView>]=[:]
        private var activeHeaders:[Int:NSHostingView<AnyView>]=[:]
        private var parkedTiles:[NSHostingView<AnyView>]=[]
        private var parkedHeaders:[NSHostingView<AnyView>]=[]
        private var tilePool:[NSHostingView<AnyView>]=[]
        private var headerPool:[NSHostingView<AnyView>]=[]
        private var trimObserver:NSObjectProtocol?
        private var queued=false
        private var dirty=true
        private var lastRange:Range<Int>?
        private var lastSurfaceSize=CGSize.zero
        override var intrinsicContentSize:NSSize{NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric)}

        func configure(_ value:OMPRecycledTimelineGrid,_ context:Context){
            if contextKey != value.contextKey{
                contextKey=value.contextKey;keyboardRow=value.keyboardRow;pendingKeyboardRow=nil;lastRange=nil
            }else if keyboardRow != value.keyboardRow{
                keyboardRow=value.keyboardRow;pendingKeyboardRow=value.keyboardRow
            }
            let prevCount=layoutData?.rows.count ?? -1
            let prevTotal=layoutData?.totalHeight ?? -1
            if prevCount != value.layout.rows.count || prevTotal != value.layout.totalHeight ||
               rowWidth != value.rowWidth || tileWidth != value.tileWidth || tileHeight != value.tileHeight{
                lastRange=nil
            }
            if fastCALayerMode != value.fastCALayerMode{
                for h in activeTiles.values{h.removeFromSuperview()};activeTiles.removeAll()
                for h in parkedTiles{h.removeFromSuperview()};parkedTiles.removeAll()
                for v in activeCATiles.values{v.resetForPool();v.removeFromSuperview()};activeCATiles.removeAll()
                for v in parkedCATiles{v.resetForPool();v.removeFromSuperview()};parkedCATiles.removeAll()
                lastRange=nil
            }
            fastCALayerMode=value.fastCALayerMode
            selectedIDs=value.selectedIDs
            accentCGColor=value.accentCGColor
            onOpenItem=value.onOpenItem
            onToggleSelectItem=value.onToggleSelectItem
            layoutData=value.layout
            rowWidth=value.rowWidth;tileWidth=value.tileWidth;tileHeight=value.tileHeight;gap=value.gap
            let locale=context.environment.locale,scheme=context.environment.colorScheme
            let direction=context.environment.layoutDirection,enabled=context.environment.isEnabled
            let font=context.environment.font,control=context.environment.controlSize
            let cKey=value.contextKey
            let rW=value.rowWidth,tW=value.tileWidth,tH=value.tileHeight,g=value.gap
            let hHeight=value.layout.headerHeight
            makeHeader={hdr in
                AnyView(value.headerView(hdr)
                    .frame(width:rW,height:hHeight,alignment:.leading)
                    .id(cKey+"-hdr")
                    .environment(\.locale,locale).environment(\.colorScheme,scheme)
                    .environment(\.layoutDirection,direction).environment(\.isEnabled,enabled)
                    .environment(\.font,font).environment(\.controlSize,control)
                    .transaction{tx in tx.animation=nil;tx.disablesAnimations=true})
            }
            makeTileRow={row in
                AnyView(OMPFixedLibraryGridRowLayout(tileWidth:tW,tileHeight:tH,rowWidth:rW,spacing:g){
                    ForEach(row.entries){item in value.tileView(item)}
                }.frame(width:rW,height:tH,alignment:.topLeading)
                    .id(cKey)
                    .environment(\.locale,locale).environment(\.colorScheme,scheme)
                    .environment(\.layoutDirection,direction).environment(\.isEnabled,enabled)
                    .environment(\.font,font).environment(\.controlSize,control)
                    .transaction{tx in tx.animation=nil;tx.disablesAnimations=true})
            }
            let snap=value.layout
            let emptyClick=value.onEmptyClick
            if let dragProvider=value.dragURLsForItem{
                OMPNativeLibraryDragCoordinator.shared.registerSurface(self,onEmptyClick:emptyClick){pt in
                    // A recycled surface can receive a mouse event while SwiftUI is
                    // replacing its timeline snapshot. Validate every parallel array
                    // before indexing; TimelineLayout rows/offsets/heights must agree.
                    guard !snap.rows.isEmpty,
                          snap.offsets.count==snap.rows.count,
                          snap.heights.count==snap.rows.count,
                          pt.x.isFinite,pt.y.isFinite,
                          pt.x>=0,pt.y>=0,pt.y<snap.totalHeight else{return nil}
                    let rIdx=snap.firstRow(at:pt.y)
                    guard snap.rows.indices.contains(rIdx),
                          snap.offsets.indices.contains(rIdx),
                          snap.heights.indices.contains(rIdx) else{return nil}
                    let top=snap.offsets[rIdx],h=snap.heights[rIdx]
                    guard h>0,pt.y>=top,pt.y<top+h else{return nil}
                    let timelineRow=snap.rows[rIdx]
                    // Header row owns its own day-select button — do not treat header clicks as empty clicks.
                    if case .header=timelineRow{return (itemID:"",urls:[])}
                    guard case .tiles(let row)=timelineRow else{return nil}
                    let stepX=max(1,tW+g)
                    let rawColumn=floor(pt.x/stepX)
                    guard rawColumn.isFinite,rawColumn>=0,rawColumn<CGFloat(row.entries.count) else{return nil}
                    let cIdx=Int(rawColumn)
                    guard row.entries.indices.contains(cIdx) else{return nil}
                    let localX=pt.x-CGFloat(cIdx)*stepX
                    guard localX>=0,localX<=tW else{return nil}
                    let item=row.entries[cIdx]
                    return (item.id,dragProvider(item))
                }
            }else{
                OMPNativeLibraryDragCoordinator.shared.unregisterSurface(self)
            }
            installTrimObserverIfNeeded();dirty=true;schedule()
        }
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            if window==nil{detach()}else{schedule()}
        }
        override func viewDidMoveToSuperview(){super.viewDidMoveToSuperview();schedule()}
        override func layout(){
            super.layout()
            let size=bounds.size
            if dirty || lastRange==nil || lastSurfaceSize != size{
                lastSurfaceSize=size;schedule()
            }
        }
        private func installTrimObserverIfNeeded(){
            guard trimObserver==nil else{return}
            trimObserver=NotificationCenter.default.addObserver(forName:Notification.Name("OMPTrimRecycledViews"),object:nil,queue:.main){[weak self] _ in
                self?.clearPools()
            }
        }
        private func clearParked(){
            for h in parkedTiles{h.removeFromSuperview()};parkedTiles.removeAll()
            for h in parkedHeaders{h.removeFromSuperview()};parkedHeaders.removeAll()
            for v in parkedCATiles{v.resetForPool();v.removeFromSuperview()};parkedCATiles.removeAll()
        }
        private func clearPools(){
            clearParked();tilePool.removeAll();headerPool.removeAll()
            for v in caTilePool{v.resetForPool()};caTilePool.removeAll()
        }
        private func detach(){
            NotificationCenter.default.removeObserver(self);clip=nil;lastRange=nil
            clearPools()
        }
        func stop(){
            OMPNativeLibraryDragCoordinator.shared.unregisterSurface(self)
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver);self.trimObserver=nil}
            detach();makeHeader=nil;makeTileRow=nil
            activeTiles.values.forEach{$0.removeFromSuperview()};activeTiles.removeAll()
            activeHeaders.values.forEach{$0.removeFromSuperview()};activeHeaders.removeAll()
            activeCATiles.values.forEach{$0.resetForPool();$0.removeFromSuperview()};activeCATiles.removeAll()
        }
        private func hitItem(at pt:NSPoint)->MediaEntry?{
            guard let snap=layoutData,
                  !snap.rows.isEmpty,
                  snap.offsets.count==snap.rows.count,
                  snap.heights.count==snap.rows.count,
                  pt.x.isFinite,pt.y.isFinite,
                  pt.x>=0,pt.y>=0,pt.y<snap.totalHeight else{return nil}
            let rIdx=snap.firstRow(at:pt.y)
            guard snap.rows.indices.contains(rIdx),
                  snap.offsets.indices.contains(rIdx),
                  snap.heights.indices.contains(rIdx) else{return nil}
            let top=snap.offsets[rIdx],h=snap.heights[rIdx]
            guard h>0,pt.y>=top,pt.y<top+h else{return nil}
            guard case .tiles(let row)=snap.rows[rIdx] else{return nil}
            let stepX=max(1,tileWidth+gap)
            let rawColumn=floor(pt.x/stepX)
            guard rawColumn.isFinite,rawColumn>=0,rawColumn<CGFloat(row.entries.count) else{return nil}
            let cIdx=Int(rawColumn)
            guard cIdx >= 0 && cIdx < row.entries.count else{return nil}
            let localX=pt.x-CGFloat(cIdx)*stepX
            guard localX>=0,localX<=tileWidth else{return nil}
            let idx = row.entries.index(row.entries.startIndex, offsetBy: cIdx); return row.entries[idx]
        }
        override func updateTrackingAreas(){
            super.updateTrackingAreas()
            if let trackingArea{removeTrackingArea(trackingArea);self.trackingArea=nil}
            if fastCALayerMode{
                let area=NSTrackingArea(rect:bounds,options:[.mouseMoved,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
                addTrackingArea(area)
                trackingArea=area
            }
        }
        override func mouseMoved(with event:NSEvent){
            guard fastCALayerMode else{super.mouseMoved(with:event);return}
            self.toolTip = hitItem(at:convert(event.locationInWindow,from:nil))?.name
        }
        override func mouseUp(with event:NSEvent){
            guard fastCALayerMode else{super.mouseUp(with:event);return}
            if let item=hitItem(at:convert(event.locationInWindow,from:nil)){
                let mods=event.modifierFlags
                if mods.contains(.command) || mods.contains(.shift){
                    onToggleSelectItem?(item)
                }else{
                    onOpenItem?(item)
                }
            }
        }
        deinit{
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver)}
            NotificationCenter.default.removeObserver(self)
        }
        @objc private func clipChanged(_ notification:Notification){schedule()}
        @objc private func clipRestored(_ notification:Notification){schedule()}
        private func schedule(){
            guard window != nil,!queued else{return};queued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return};self.queued=false;self.refresh()
            }
        }
        private func refresh(){
            guard window != nil,let scroll=enclosingScrollView,let snap=layoutData,
                  let makeHeader,let makeTileRow,bounds.width>0,bounds.height>0 else{return}
            let rowCount=snap.rows.count
            if rowCount<=0{
                clearParked()
                for h in activeTiles.values{h.removeFromSuperview();if tilePool.count<16{tilePool.append(h)}}
                for h in activeHeaders.values{h.removeFromSuperview();if headerPool.count<16{headerPool.append(h)}}
                for v in activeCATiles.values{v.resetForPool();v.removeFromSuperview();if caTilePool.count<40{caTilePool.append(v)}}
                activeCATiles.removeAll();activeTiles.removeAll();activeHeaders.removeAll();lastRange=nil;dirty=false
                return
            }
            let native=scroll.contentView
            if clip !== native{
                detach();clip=native;native.postsBoundsChangedNotifications=true
                NotificationCenter.default.addObserver(self,selector:#selector(clipChanged(_:)),name:NSView.boundsDidChangeNotification,object:native)
                NotificationCenter.default.addObserver(self,selector:#selector(clipRestored(_:)),name:OMPScrollActivity.libraryOffsetRestored,object:native)
            }
            if let row=pendingKeyboardRow,row>=0,row<rowCount{
                pendingKeyboardRow=nil
                let center=convert(NSPoint(x:0,y:snap.offsets[row]+snap.heights[row]*0.5),to:native)
                var request=native.bounds;request.origin.y=center.y-request.height/2
                let clamped=native.constrainBoundsRect(request)
                if clamped.origin != native.bounds.origin{native.scroll(to:clamped.origin);scroll.reflectScrolledClipView(native)}
            }
            let visible=convert(native.bounds,from:native)
            guard visible.minY.isFinite,visible.maxY.isFinite,visible.height>0 else{return}
            let first=snap.firstRow(at:visible.minY)
            let end=snap.endRow(at:visible.maxY,startingFrom:first)
            let overscan=OMPScrollActivity.busy ? 1:2
            let range=max(0,first-overscan)..<min(rowCount,end+overscan)
            guard dirty || range != lastRange else{return}
            let updateExisting=dirty
            let pureScroll = !updateExisting && lastRange != nil
            dirty=false;lastRange=range

            let prevDisabled=CATransaction.disableActions()
            CATransaction.setDisableActions(true)
            defer{CATransaction.setDisableActions(prevDisabled)}

            if !pureScroll{clearParked()}
            let responder=window?.firstResponder as? NSView
            var reuseTiles:[NSHostingView<AnyView>]=[]
            var reuseHeaders:[NSHostingView<AnyView>]=[]
            var reuseCATiles:[OMPCALayerTileRowView]=[]
            for idx in Array(activeCATiles.keys){
                let stillTile:Bool
                if fastCALayerMode,range.contains(idx),case .tiles=snap.rows[idx]{stillTile=true}else{stillTile=false}
                if !stillTile,let view=activeCATiles.removeValue(forKey:idx){
                    if !updateExisting,view.superview === self{
                        reuseCATiles.append(view)
                    }else{
                        view.resetForPool();view.removeFromSuperview()
                        if caTilePool.count<40{caTilePool.append(view)}
                    }
                }
            }

            for idx in Array(activeTiles.keys){
                let stillTile:Bool
                if range.contains(idx),case .tiles=snap.rows[idx]{stillTile=true}else{stillTile=false}
                if !stillTile,let host=activeTiles.removeValue(forKey:idx){
                    if !updateExisting,host.superview === self,responder !== host,responder?.isDescendant(of:host) != true{
                        reuseTiles.append(host)
                    }else{
                        host.removeFromSuperview()
                        if tilePool.count<16{tilePool.append(host)}
                    }
                }
            }
            for idx in Array(activeHeaders.keys){
                let stillHeader:Bool
                if range.contains(idx),case .header=snap.rows[idx]{stillHeader=true}else{stillHeader=false}
                if !stillHeader,let host=activeHeaders.removeValue(forKey:idx){
                    if !updateExisting,host.superview === self,responder !== host,responder?.isDescendant(of:host) != true{
                        reuseHeaders.append(host)
                    }else{
                        host.removeFromSuperview()
                        if headerPool.count<16{headerPool.append(host)}
                    }
                }
            }

            for idx in range{
                let target=NSRect(x:0,y:snap.offsets[idx],width:rowWidth,height:snap.heights[idx])
                switch snap.rows[idx]{
                case .header(let hdr):
                    if let host=activeHeaders[idx]{
                        if updateExisting{host.rootView=makeHeader(hdr)}
                        if host.frame != target{host.frame=target}
                    }else{
                        let host:NSHostingView<AnyView>
                        var wasParked=false
                        if let reused=reuseHeaders.popLast(){host=reused;host.rootView=makeHeader(hdr)}
                        else if let reused=parkedHeaders.popLast(){host=reused;wasParked=true;host.rootView=makeHeader(hdr)}
                        else if let reused=headerPool.popLast(){host=reused;host.rootView=makeHeader(hdr)}
                        else{let v=NSHostingView(rootView:makeHeader(hdr));v.sizingOptions=[];host=v}
                        host.frame=target
                        if host.superview !== self{addSubview(host)}
                        if wasParked{host.isHidden=false}
                        activeHeaders[idx]=host
                    }
                case .tiles(let row):
                    if fastCALayerMode{
                        let cr:CGFloat = tileWidth < 52 ? 0 : 5
                        let ac = accentCGColor ?? NSColor.controlAccentColor.cgColor
                        if let view=activeCATiles[idx]{
                            if view.frame != target{view.frame=target}
                            if updateExisting{view.configure(entries:Array(row.entries),tileWidth:tileWidth,tileHeight:tileHeight,gap:gap,cornerRadius:cr,selectedIDs:selectedIDs,accentColor:ac)}
                        }else{
                            let view:OMPCALayerTileRowView
                            var wasParked=false
                            if let reused=reuseCATiles.popLast(){view=reused}
                            else if let reused=parkedCATiles.popLast(){view=reused;wasParked=true}
                            else if let reused=caTilePool.popLast(){view=reused}
                            else{view=OMPCALayerTileRowView(frame:target)}
                            view.frame=target
                            view.configure(entries:Array(row.entries),tileWidth:tileWidth,tileHeight:tileHeight,gap:gap,cornerRadius:cr,selectedIDs:selectedIDs,accentColor:ac)
                            if view.superview !== self{addSubview(view)}
                            if wasParked{view.isHidden=false}
                            activeCATiles[idx]=view
                        }
                    }else if let host=activeTiles[idx]{
                        if updateExisting{host.rootView=makeTileRow(row)}
                        if host.frame != target{host.frame=target}
                    }else{
                        let host:NSHostingView<AnyView>
                        var wasParked=false
                        if let reused=reuseTiles.popLast(){host=reused;host.rootView=makeTileRow(row)}
                        else if let reused=parkedTiles.popLast(){host=reused;wasParked=true;host.rootView=makeTileRow(row)}
                        else if let reused=tilePool.popLast(){host=reused;host.rootView=makeTileRow(row)}
                        else{let v=NSHostingView(rootView:makeTileRow(row));v.sizingOptions=[];host=v}
                        host.frame=target
                        if host.superview !== self{addSubview(host)}
                        if wasParked{host.isHidden=false}
                        activeTiles[idx]=host
                    }
                }
            }
            for host in reuseTiles{
                if pureScroll,parkedTiles.count<10,host.superview === self,responder !== host,responder?.isDescendant(of:host) != true{
                    host.isHidden=true;parkedTiles.append(host)
                }else{
                    host.removeFromSuperview();if tilePool.count<28{tilePool.append(host)}
                }
            }
            for host in reuseHeaders{
                if pureScroll,parkedHeaders.count<4,host.superview === self,responder !== host,responder?.isDescendant(of:host) != true{
                    host.isHidden=true;parkedHeaders.append(host)
                }else{
                    host.removeFromSuperview();if headerPool.count<16{headerPool.append(host)}
                }
            }
            for view in reuseCATiles{
                if pureScroll,parkedCATiles.count<16,view.superview === self{
                    view.resetForPool();view.isHidden=true;parkedCATiles.append(view)
                }else{
                    view.resetForPool();view.removeFromSuperview();if caTilePool.count<40{caTilePool.append(view)}
                }
            }
        }
    }
    func makeNSView(context:Context)->Surface{let v=Surface(frame:.zero);v.configure(self,context);return v}
    func updateNSView(_ v:Surface,context:Context){v.configure(self,context)}
    static func dismantleNSView(_ v:Surface,coordinator:()){v.stop()}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:Surface,context:Context)->CGSize?{
        CGSize(width:rowWidth,height:layout.totalHeight)
    }
}
enum OMPLibraryGridEngine{
    // The launch-only override is invariant; avoid rebuilding the process
    // environment dictionary during repeated SwiftUI grid evaluations.
    private static let requestedEngine=ProcessInfo.processInfo.environment["OMP_GRID_ENGINE"]
    static var recycledEnabled:Bool{
        viewportEnabled && requestedEngine != "viewport" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyRecycledGrid")
    }
    static var viewportEnabled:Bool{
        nativeFixed && requestedEngine != "columns" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyViewportGrid") &&
        !NSWorkspace.shared.isVoiceOverEnabled && !NSWorkspace.shared.isSwitchControlEnabled
    }
    static let nativeFixed=requestedEngine != "rows"
        && !UserDefaults.standard.bool(forKey:"media.library.useLegacyGridRows")
}
final class OMPFileFacts {
    let normalizedSearchIndex=OMPNormalizedSearchIndex()
    private var channelBase:(key:OMPChannelBaseKey,rows:[MediaEntry])?
    private var channelBaseGroups:(key:OMPChannelBaseGroupsKey,groups:[OMPChannelFolder])?
    func baseChannels(key:OMPChannelBaseKey,build:()->[MediaEntry])->[MediaEntry]{
        if let cached=channelBase,cached.key==key{return cached.rows}
        let rows=build()
        channelBase=(key,rows);channelBaseGroups=nil
        return rows
    }
    func baseChannelGroups(key:OMPChannelBaseGroupsKey,build:()->[OMPChannelFolder])->[OMPChannelFolder]{
        if let cached=channelBaseGroups,cached.key==key{return cached.groups}
        let groups=build()
        channelBaseGroups=(key,groups)
        return groups
    }
    var channelPresentation:(key:OMPChannelPresentationKey,folders:[OMPChannelFolder],rows:[MediaEntry])?
    private var channelListKey:OMPChannelPresentationKey?
    private var channelListOpen:Set<String>=[]
    private var channelListForced=false
    private var channelList:[OMPChannelListRow]=[]
    func rowsForChannels(key:OMPChannelPresentationKey,folders:[OMPChannelFolder],open:Set<String>,forceOpen:Bool)->[OMPChannelListRow]{
        if channelListKey==key,channelListOpen==open,channelListForced==forceOpen{return channelList}
        var rows:[OMPChannelListRow]=[]
        for folder in folders{
            let expanded=open.contains(folder.id) || forceOpen
            rows.append(.header(folder,expanded))
            if expanded{for item in folder.entries{rows.append(.channel(item))}}
        }
        channelListKey=key;channelListOpen=open;channelListForced=forceOpen;channelList=rows
        return rows
    }
    var visibleKey:OMPVisibleLibraryKey?
    var visible:[MediaEntry]=[]
    private var views:[OMPVisibleLibraryKey:[MediaEntry]]=[:]
    private var viewOrder:[OMPVisibleLibraryKey]=[]
    private var cachedRevision:UInt64?
    // Reuse stable grid slices across tab changes as well as repeated layout.
    // Keep a small bounded LRU of immutable rosters, cleared on revision change.
    struct TimelineHeader:Equatable{
        let id:String
        let day:Date
        let title:String
        let entries:[MediaEntry]
    }
    enum TimelineRow:Identifiable{
        case header(TimelineHeader)
        case tiles(OMPLibraryGridRow)
        var id:String{
            switch self{
            case .header(let h):return h.id
            case .tiles(let r):return r.id
            }
        }
    }
    private struct GridKey:Hashable{
        let roster:OMPVisibleLibraryKey
        let columns:Int
    }
    struct TimelineLayout{
        let rows:[TimelineRow]
        let orderedEntries:[MediaEntry]
        let headerHeight:CGFloat
        let tileHeight:CGFloat
        let gap:CGFloat
        let offsets:[CGFloat]
        let heights:[CGFloat]
        let totalHeight:CGFloat
        let entryRowIndex:[String:Int]
        func firstRow(at minY:CGFloat)->Int{
            guard !rows.isEmpty else{return 0}
            var lo=0,hi=rows.count-1,ans=rows.count-1
            while lo<=hi{
                let mid=(lo+hi)>>1
                if offsets[mid]+heights[mid]>minY{ans=mid;hi=mid-1}
                else{lo=mid+1}
            }
            return max(0,ans)
        }
        func endRow(at maxY:CGFloat,startingFrom first:Int)->Int{
            guard !rows.isEmpty else{return 0}
            var lo=max(0,first),hi=rows.count-1,ans=first
            while lo<=hi{
                let mid=(lo+hi)>>1
                if offsets[mid]<maxY{ans=mid;lo=mid+1}
                else{hi=mid-1}
            }
            return min(rows.count,max(first+1,ans+1))
        }
    }
    private struct TimelineKey:Hashable{
        let roster:OMPVisibleLibraryKey
        let columns:Int
        let language:String
        let dayBucket:Int
        let tileHeightMilli:Int
        let gapMilli:Int
    }
    private struct TimelineOrderKey:Hashable{
        let roster:OMPVisibleLibraryKey
        let dayBucket:Int
    }
    private var gridViews:[GridKey:[OMPLibraryGridRow]]=[:]
    private var gridOrder:[GridKey]=[]
    private var timelineViews:[TimelineKey:TimelineLayout]=[:]
    private var timelineOrder:[TimelineKey]=[]
    private var timelineOrders:[TimelineOrderKey:[MediaEntry]]=[:]
    private func clearGridViews(){
        gridViews.removeAll();gridOrder.removeAll()
        timelineViews.removeAll();timelineOrder.removeAll()
        timelineOrders.removeAll()
    }
    func cachedTimelineOrder(_ entries:[MediaEntry],key:OMPVisibleLibraryKey?,buildGroups:([MediaEntry])->[(day:Date,title:String,entries:[MediaEntry])])->[MediaEntry]{
        let todayStamp=Int(Calendar.current.startOfDay(for:Date()).timeIntervalSince1970/86400)
        if let key{
            let oKey=TimelineOrderKey(roster:key,dayBucket:todayStamp)
            if let hit=timelineOrders[oKey]{return hit}
            let flat=buildGroups(entries).flatMap(\.entries)
            if timelineOrders.count>=8{timelineOrders.removeAll(keepingCapacity:true)}
            timelineOrders[oKey]=flat
            return flat
        }
        return buildGroups(entries).flatMap(\.entries)
    }
    func layoutForTimeline(_ entries:[MediaEntry],key:OMPVisibleLibraryKey?,columns:Int,tileHeight:CGFloat,gap:CGFloat,language:String,buildGroups:([MediaEntry])->[(day:Date,title:String,entries:[MediaEntry])])->TimelineLayout{
        let todayStamp=Int(Calendar.current.startOfDay(for:Date()).timeIntervalSince1970/86400)
        let headerH:CGFloat=32
        if let key{
            let index=TimelineKey(roster:key,columns:columns,language:language,dayBucket:todayStamp,
                                  tileHeightMilli:Int((tileHeight*1000).rounded()),gapMilli:Int((gap*1000).rounded()))
            if let cached=timelineViews[index]{
                if timelineOrder.last != index{timelineOrder.removeAll{$0==index};timelineOrder.append(index)}
                return cached
            }
            let built=Self.makeTimelineLayout(buildGroups(entries),columns:columns,headerHeight:headerH,tileHeight:tileHeight,gap:gap)
            timelineViews[index]=built;timelineOrder.append(index)
            while timelineOrder.count>6{timelineViews.removeValue(forKey:timelineOrder.removeFirst())}
            timelineOrders[TimelineOrderKey(roster:key,dayBucket:todayStamp)]=built.orderedEntries
            return built
        }
        return Self.makeTimelineLayout(buildGroups(entries),columns:columns,headerHeight:headerH,tileHeight:tileHeight,gap:gap)
    }
    private static func makeTimelineLayout(_ groups:[(day:Date,title:String,entries:[MediaEntry])],columns:Int,headerHeight:CGFloat,tileHeight:CGFloat,gap:CGFloat)->TimelineLayout{
        var rows:[TimelineRow]=[]
        var ordered:[MediaEntry]=[]
        var offsets:[CGFloat]=[]
        var heights:[CGFloat]=[]
        var rowMap:[String:Int]=[:]
        let approxRows=groups.count*3
        rows.reserveCapacity(approxRows);offsets.reserveCapacity(approxRows);heights.reserveCapacity(approxRows)
        var y:CGFloat=0
        for (gIdx,g) in groups.enumerated(){
            if gIdx>0{y += max(8,gap+4)}
            let hID="day-\(Int64(g.day.timeIntervalSince1970))"
            rows.append(.header(TimelineHeader(id:hID,day:g.day,title:g.title,entries:g.entries)))
            offsets.append(y);heights.append(headerHeight)
            y += headerHeight+max(4,gap)
            ordered.append(contentsOf:g.entries)
            let tileRows=OMPLibraryGridRow.make(g.entries,columns:columns)
            for (rIdx,r) in tileRows.enumerated(){
                let idx=rows.count
                rows.append(.tiles(r))
                offsets.append(y);heights.append(tileHeight)
                for item in r.entries{rowMap[item.id]=idx}
                y += tileHeight + (rIdx+1<tileRows.count ? gap:0)
            }
        }
        return TimelineLayout(rows:rows,orderedEntries:ordered,headerHeight:headerHeight,tileHeight:tileHeight,gap:gap,
                              offsets:offsets,heights:heights,totalHeight:max(0,y),entryRowIndex:rowMap)
    }
    func rowsForGrid(_ entries:[MediaEntry],key:OMPVisibleLibraryKey?,columns:Int)->[OMPLibraryGridRow]{
        guard let key else{return OMPLibraryGridRow.make(entries,columns:columns)}
        let index=GridKey(roster:key,columns:columns)
        if let cached=gridViews[index]{
            if gridOrder.last != index{gridOrder.removeAll{$0==index};gridOrder.append(index)}
            return cached
        }
        let rows=OMPLibraryGridRow.make(entries,columns:columns)
        gridViews[index]=rows;gridOrder.append(index)
        while gridOrder.count>6{gridViews.removeValue(forKey:gridOrder.removeFirst())}
        return rows
    }
    // Share the deduplicated, visibility-checked base library across tabs.
    // The revision already covers library/queue membership, hidden folders
    // and source masks. Preserve the first occurrence in the original order.
    private var baseRevision:UInt64?
    private var baseRows:[MediaEntry]=[]
    private var baseKinds:[String:[MediaEntry]]=[:]
    private var cachedLibraryPlaylists:(revision:UInt64,rows:[MediaEntry])?
    func libraryPlaylists(revision:UInt64,build:()->[MediaEntry])->[MediaEntry]{
        if let cached=cachedLibraryPlaylists,cached.revision==revision{return cached.rows}
        let rows=build()
        cachedLibraryPlaylists=(revision,rows)
        return rows
    }
    private var directoryCacheRevision:UInt64?
    private var directoryPaths:[String:String]=[:]
    func directoryPath(for item:MediaEntry,revision:UInt64)->String{
        if directoryCacheRevision != revision{
            directoryPaths.removeAll(keepingCapacity:true)
            directoryCacheRevision=revision
        }
        if let cached=directoryPaths[item.id]{return cached}
        let path=item.url.deletingLastPathComponent().path
        if directoryPaths.count>=8192{directoryPaths.removeAll(keepingCapacity:true)}
        directoryPaths[item.id]=path
        return path
    }
    func baseLibrary(revision:UInt64,filter:String,build:()->[MediaEntry],allows:(MediaEntry)->Bool)->[MediaEntry]{
        if baseRevision != revision{
            var seen=Set<String>(),rows=[MediaEntry](),kinds=[String:[MediaEntry]]()
            let source=build()
            let useRust=LibraryTools.rustDedupEnabled
            let candidates=useRust ? OMPPlaylistTools.unique(source):source
            // A cold Home roster rebuild grows both collections repeatedly.
            // Bound the reservation so duplicate/hidden-heavy huge libraries
            // do not retain capacity proportional to the unfiltered input.
            let capacity=min(candidates.count,4096)
            if !useRust{seen.reserveCapacity(capacity)}
            rows.reserveCapacity(capacity)
            for item in candidates{
                guard (useRust || seen.insert(item.id).inserted),allows(item) else{continue}
                rows.append(item)
                kinds[item.kind.rawValue,default:[]].append(item)
            }
            baseRows=rows;baseKinds=kinds;baseRevision=revision
        }
        return filter=="all" ? baseRows:(baseKinds[filter] ?? [])
    }
    // Recent/favorites have a distinct source and deduplication order.
    // Keep one filtered snapshot per section, independent of display sorting.
    private var specialRows:[String:(revision:UInt64,history:UInt64,filter:String,rows:[MediaEntry])]=[:]
    func specialLibrary(section:String,revision:UInt64,history:UInt64,filter:String,build:()->[MediaEntry],allows:(MediaEntry)->Bool)->[MediaEntry]{
        if let cached=specialRows[section],cached.revision==revision,cached.history==history,cached.filter==filter{return cached.rows}
        var seen=Set<String>()
        let rows=build().filter{item in
            seen.insert(item.id).inserted && (filter=="all" || item.kind.rawValue==filter) && allows(item)
        }
        specialRows[section]=(revision,history,filter,rows)
        return rows
    }
    func invalidateViews(){
        specialRows.removeAll()
        channelBase=nil;channelBaseGroups=nil
        channelPresentation=nil;channelListKey=nil;channelList=[];channelListOpen=[]
        visibleKey=nil;visible=[]
        clearGridViews()
        views.removeAll();viewOrder.removeAll();cachedRevision=nil
        baseRevision=nil;baseRows=[];baseKinds=[:];cachedLibraryPlaylists=nil
        directoryCacheRevision=nil;directoryPaths.removeAll(keepingCapacity:true)
    }
    func cachedView(_ key:OMPVisibleLibraryKey)->[MediaEntry]?{
        // Old revisions cannot match any future lookup. Retain the LRU
        // across navigation within the same revision, not across mutations.
        if cachedRevision != key.revision{
            views.removeAll();viewOrder.removeAll();cachedRevision=key.revision
            if visibleKey?.revision != key.revision{visibleKey=nil;visible=[]}
            clearGridViews()
        }
        guard let rows=views[key] else{return nil}
        if viewOrder.last != key{viewOrder.removeAll{$0==key};viewOrder.append(key)}
        return rows
    }
    func rememberView(_ key:OMPVisibleLibraryKey,_ rows:[MediaEntry]){
        views[key]=rows;viewOrder.removeAll{$0==key};viewOrder.append(key)
        while viewOrder.count>16{views.removeValue(forKey:viewOrder.removeFirst())}
    }
    var sizes:[String:Int64]=[:]
    var dates:[String:Date]=[:]
    private var sizeLabels:[Int64:String]=[:]
    func sizeLabel(_ size:Int64)->String{
        if let cached=sizeLabels[size]{return cached}
        let label=ByteCountFormatter.string(fromByteCount:size,countStyle:.file)
        if sizeLabels.count>=4096{sizeLabels.removeAll(keepingCapacity:true)}
        sizeLabels[size]=label
        return label
    }
}



// Stable presentation-only labels: keep live Button actions in PlayerView.
struct OMPWindowIconLabel:View,Equatable{
    static let side:CGFloat=40
    let symbol:String
    var body:some View{
        Image(systemName:symbol).font(.system(size:17,weight:.medium))
            .frame(width:Self.side,height:Self.side).contentShape(Rectangle())
    }
}
struct OMPLibraryFilterLabel:View,Equatable{
    let title:String
    let symbol:String
    let selected:Bool
    let accent:Color
    var body:some View{
        Label(title,systemImage:symbol).font(.system(size:12,weight:.medium)).lineLimit(1)
            .foregroundStyle(Color.primary)
            .padding(.horizontal,9).frame(height:34)
            .background(selected ? accent.opacity(0.65):accent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
            .fixedSize(horizontal:true,vertical:false)
            .contentShape(Rectangle())
    }
}
