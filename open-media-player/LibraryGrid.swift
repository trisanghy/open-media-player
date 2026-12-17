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
        var heights:[CGFloat]=[]
    }
    func makeCache(subviews:Subviews)->Cache{Cache()}
    func updateCache(_ cache:inout Cache,subviews:Subviews){cache=Cache()}
    private func measureText(_ subviews:Subviews,width w:CGFloat,cache:inout Cache)->[CGFloat]{
        // One proposal per cell. SwiftUI invalidates on subview/layout
        // changes; width is checked independently for window/density changes.
        if Self.reuseMeasurements,cache.width==w,cache.heights.count==max(0,subviews.count-1){return cache.heights}
        let heights=subviews.dropFirst().map{$0.sizeThatFits(ProposedViewSize(width:w,height:nil)).height}
        cache.width=w;cache.heights=heights
        return heights
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache)->CGSize{
        let w=max(1,width)
        let heights=measureText(subviews,width:w,cache:&cache)
        return CGSize(width:w,height:thumbHeight+heights.reduce(0,+)+CGFloat(heights.count)*gap)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache){
        guard let image=subviews.first else{return}
        let w=max(1,width)
        let heights=measureText(subviews,width:w,cache:&cache)
        image.place(at:CGPoint(x:bounds.minX,y:bounds.minY),anchor:.topLeading,
            proposal:ProposedViewSize(width:w,height:thumbHeight))
        var y=bounds.minY+thumbHeight
        for (child,h) in zip(subviews.dropFirst(),heights){
            y += gap
            child.place(at:CGPoint(x:bounds.minX,y:y),anchor:.topLeading,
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
    private var thumbnail:some View{
        OMPMediaThumbnail(item:item,accent:accent,online:online,revision:revision,width:thumbWidth,height:thumbHeight,cornerRadius:grid ? (dense ? 4:9):6).equatable()
    }
    var body:some View{
        if grid{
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
    let open:()->Void
    let toggleFavorite:()->Void
    let menu:()->AnyView
    @OMPState private var hovered=false
    var body:some View{
        let dense=label.dense
        let radius:CGFloat=dense ? 5:12
        ZStack(alignment:.topTrailing){
            OMPLibraryOpenButton(label:label,width:width,height:height,padding:padding,effectsEnabled:effectsEnabled,open:open)
            if hovered || favorite{
                Button(action:toggleFavorite){
                    Image(systemName:favorite ? "heart.fill":"heart")
                        .font(.system(size:dense ? 11:20)).foregroundStyle(favorite ? accent:Color.white)
                        .frame(width:dense ? 20:34,height:dense ? 20:34)
                        .background(.black.opacity(0.42),in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).padding(dense ? 4:10).help(favoriteTitle)
            }
        }.frame(width:width,height:height)
            .background(fill,in:RoundedRectangle(cornerRadius:radius))
            .overlay(RoundedRectangle(cornerRadius:radius).strokeBorder(selected || keyboardSelected ? accent:accent.opacity(0.15),lineWidth:selected ? 2:1).allowsHitTesting(false))
            .clipped().help(label.item.name)
            .contextMenu{menu()}
            .onHover{inside in
                if inside{if !hovered,!OMPScrollActivity.busy{hovered=true}}
                else if hovered{hovered=false}
            }
    }
}
struct OMPLibraryListCell:View{
    let label:OMPLibraryCellLabel
    let favorite:Bool
    let fill:Color
    let effectsEnabled:Bool
    let favoriteTitle:String
    let open:()->Void
    let toggleFavorite:()->Void
    let menu:()->AnyView
    @OMPState private var hovered=false
    var body:some View{
        HStack(spacing:6){
            OMPLibraryOpenButton(label:label,width:nil,height:nil,padding:0,effectsEnabled:effectsEnabled,open:open)
            if hovered || favorite{
                Button(action:toggleFavorite){OMPWindowIconLabel(symbol:favorite ? "heart.fill":"heart").equatable()}
                    .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(favoriteTitle).accessibilityLabel(favoriteTitle)
            }else{
                Color.clear.frame(width:40,height:40).allowsHitTesting(false).accessibilityHidden(true)
            }
        }.padding(5).frame(maxWidth:.infinity).background(fill,in:RoundedRectangle(cornerRadius:8)).clipped()
            .contextMenu{menu()}
            .onHover{inside in
                if inside{if !hovered,!OMPScrollActivity.busy{hovered=true}}
                else if hovered{hovered=false}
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
        let active=proposed.lowerBound<count ? proposed.lowerBound..<min(count,proposed.upperBound):initial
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
    let tile:(MediaEntry)->Tile
    var total:CGFloat{rows.isEmpty ? 0:CGFloat(rows.count)*(tileHeight+gap)-gap}
    final class Surface:NSView{
        override var isFlipped:Bool{true}
        private var rowCount=0
        private var pitch:CGFloat=1
        private var rowWidth:CGFloat=1
        private var rowHeight:CGFloat=1
        private var contextKey=""
        private var keyboardRow:Int?
        private var pendingKeyboardRow:Int?
        private var makeRow:((Int)->AnyView)?
        private weak var clip:NSClipView?
        private var active:[Int:NSHostingView<AnyView>]=[:]
        private var pool:[NSHostingView<AnyView>]=[]
        private var trimObserver:NSObjectProtocol?
        private var queued=false
        private var dirty=true
        private var lastRange:Range<Int>?
        private var lastSurfaceSize=CGSize.zero
        override var intrinsicContentSize:NSSize{NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric)}
        func configure(_ value:OMPRecycledGrid,_ context:Context){
            let nextPitch=max(1,value.tileHeight+value.gap)
            if contextKey != value.contextKey{
                contextKey=value.contextKey;keyboardRow=value.keyboardRow;pendingKeyboardRow=nil;lastRange=nil
            }else if keyboardRow != value.keyboardRow{
                keyboardRow=value.keyboardRow;pendingKeyboardRow=value.keyboardRow
            }
            if rowCount != value.rows.count || pitch != nextPitch || rowWidth != value.rowWidth{lastRange=nil}
            rowCount=value.rows.count;pitch=nextPitch;rowWidth=value.rowWidth;rowHeight=value.tileHeight
            let locale=context.environment.locale,scheme=context.environment.colorScheme
            let direction=context.environment.layoutDirection,enabled=context.environment.isEnabled
            let font=context.environment.font,control=context.environment.controlSize
            makeRow={index in
                let row=value.rows[index]
                return AnyView(OMPFixedLibraryGridRowLayout(tileWidth:value.tileWidth,tileHeight:value.tileHeight,rowWidth:value.rowWidth,spacing:value.gap){
                    ForEach(row.entries){item in value.tile(item)}
                }.frame(width:value.rowWidth,height:value.tileHeight,alignment:.topLeading)
                    .id(row.id).environment(\.locale,locale).environment(\.colorScheme,scheme)
                    .environment(\.layoutDirection,direction).environment(\.isEnabled,enabled)
                    .environment(\.font,font).environment(\.controlSize,control)
                    .transaction{tx in tx.animation=nil;tx.disablesAnimations=true})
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
            if ompLegacyRecycledLayoutSchedule || dirty || lastRange == nil || lastSurfaceSize != size{
                lastSurfaceSize=size
                schedule()
            }
        }
        private func installTrimObserverIfNeeded(){
            guard trimObserver==nil else{return}
            trimObserver=NotificationCenter.default.addObserver(forName:Notification.Name("OMPTrimRecycledViews"),object:nil,queue:.main){[weak self] _ in
                self?.pool.removeAll()
            }
        }
        private func detach(){
            NotificationCenter.default.removeObserver(self);clip=nil;lastRange=nil;pool.removeAll()
        }
        func stop(){
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver);self.trimObserver=nil}
            detach();makeRow=nil;active.values.forEach{$0.removeFromSuperview()};active.removeAll();pool.removeAll()
        }
        deinit{
            if let trimObserver{NotificationCenter.default.removeObserver(trimObserver)}
            NotificationCenter.default.removeObserver(self)
        }
        @objc private func clipChanged(_ notification:Notification){schedule()}
        private func schedule(){
            guard window != nil,!queued else{return};queued=true
            DispatchQueue.main.async{[weak self] in
                guard let self else{return};self.queued=false;self.refresh()
            }
        }
        private func refresh(){
            guard window != nil,let scroll=enclosingScrollView,let makeRow,bounds.width>0,bounds.height>0 else{return}
            if rowCount<=0{
                if !active.isEmpty{
                    for host in active.values{
                        host.removeFromSuperview()
                        if pool.count<ompRecycledGridPoolLimit{pool.append(host)}
                    }
                    active.removeAll();lastRange=nil;dirty=false
                }
                return
            }
            let native=scroll.contentView
            if clip !== native{
                detach();clip=native;native.postsBoundsChangedNotifications=true
                NotificationCenter.default.addObserver(self,selector:#selector(clipChanged(_:)),name:NSView.boundsDidChangeNotification,object:native)
            }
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
            let range=max(0,first-2)..<min(rowCount,end+2)
            guard dirty || range != lastRange else{return}
            let updateExisting=dirty;dirty=false;lastRange=range
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer{CATransaction.commit()}
            // For pure scrolling, exchange outgoing and incoming rows on
            // the same document surface without a window detach/attach cycle.
            // Keep the original detached pool path for configuration updates
            // and rows containing the current first responder.
            var attachedReuse:[NSHostingView<AnyView>]=[]
            let responder=window?.firstResponder as? NSView
            for index in Array(active.keys) where !range.contains(index){
                if let host=active.removeValue(forKey:index){
                    if !updateExisting,host.superview === self,
                       responder !== host,responder?.isDescendant(of:host) != true{
                        attachedReuse.append(host)
                    }else{
                        host.removeFromSuperview()
                        if pool.count<ompRecycledGridPoolLimit{pool.append(host)}
                    }
                }
            }
            for index in range{
                let target=NSRect(x:0,y:CGFloat(index)*pitch,width:rowWidth,height:rowHeight)
                if let host=active[index]{
                    if updateExisting{host.rootView=makeRow(index)}
                    if host.frame != target{host.frame=target}
                }else{
                    let host:NSHostingView<AnyView>
                    if let reused=attachedReuse.popLast(){host=reused;host.rootView=makeRow(index)}
                    else if let reused=pool.popLast(){host=reused;host.rootView=makeRow(index)}
                    else{host=NSHostingView(rootView:makeRow(index));host.sizingOptions=[]}
                    host.frame=target
                    if host.superview !== self{addSubview(host)}
                    active[index]=host
                }
            }
            // Shrinking the visible range still retires surplus rows and
            // respects the original memory ceiling.
            for host in attachedReuse{
                host.removeFromSuperview()
                if pool.count<ompRecycledGridPoolLimit{pool.append(host)}
            }
        }
    }
    func makeNSView(context:Context)->Surface{let view=Surface(frame:.zero);view.configure(self,context);return view}
    func updateNSView(_ view:Surface,context:Context){view.configure(self,context)}
    static func dismantleNSView(_ view:Surface,coordinator:()){view.stop()}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:Surface,context:Context)->CGSize?{CGSize(width:rowWidth,height:total)}
}
enum OMPLibraryGridEngine{
    static var recycledEnabled:Bool{
        viewportEnabled && ProcessInfo.processInfo.environment["OMP_GRID_ENGINE"] != "viewport" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyRecycledGrid")
    }
    static var viewportEnabled:Bool{
        nativeFixed && ProcessInfo.processInfo.environment["OMP_GRID_ENGINE"] != "columns" &&
        !UserDefaults.standard.bool(forKey:"media.library.useLegacyViewportGrid") &&
        !NSWorkspace.shared.isVoiceOverEnabled && !NSWorkspace.shared.isSwitchControlEnabled
    }
    static let nativeFixed=ProcessInfo.processInfo.environment["OMP_GRID_ENGINE"] != "rows"
        && !UserDefaults.standard.bool(forKey:"media.library.useLegacyGridRows")
}

// Stable presentation-only labels: keep live Button actions in PlayerView.
struct OMPWindowIconLabel:View,Equatable{
    let symbol:String
    var body:some View{
        Image(systemName:symbol).font(.system(size:17,weight:.medium))
            .frame(width:40,height:40).contentShape(Rectangle())
    }
}
struct OMPLibraryFilterLabel:View,Equatable{
    let title:String
    let symbol:String
    let selected:Bool
    let accent:Color
    var body:some View{
        Label(title,systemImage:symbol).font(.system(size:12,weight:.medium))
            .padding(.horizontal,9).frame(height:34)
            .background(selected ? accent.opacity(0.65):accent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
    }
}
