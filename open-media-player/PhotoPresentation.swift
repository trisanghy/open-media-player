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


struct OMPFolderRow:View{
    @ObservedObject var state:PlayerState
    let path:String
    let depth:Int
    let onChange:()->Void
    let onRemove:(()->Void)?
    var accent:Color = .accentColor
    @OMPState private var expanded=false
    @OMPState private var children:[String]=[]
    var body:some View{
        VStack(alignment:.leading,spacing:5){
            HStack(spacing:8){
                Button{if !expanded{children=state.childFolders(path)};expanded.toggle()}label:{
                    HStack(spacing:8){
                        Image(systemName:expanded ? "folder.fill":"folder").foregroundStyle(accent)
                        VStack(alignment:.leading,spacing:3){Text(URL(fileURLWithPath:path).lastPathComponent).font(.system(size:13,weight:.medium)).lineLimit(1);if depth==0{Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(1)}}
                        Spacer(minLength:5)
                    }.frame(maxWidth:.infinity,minHeight:28,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(expanded ? Text("Expanded"):Text("Collapsed"))
                Toggle(I18n.text("Show folder"),isOn:Binding(get:{state.folderVisible(path) && !state.folderHiddenByParent(path)},set:{state.setFolderVisible(path,$0);onChange()})).toggleStyle(.switch).labelsHidden().disabled(state.folderHiddenByParent(path)).help(I18n.text("Show folder"))
                if let onRemove{Button(action:onRemove){Image(systemName:"minus.circle")}.buttonStyle(.plain).help(I18n.text("Remove folder"))}
            }.padding(7).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
            if expanded{ForEach(children,id:\.self){child in OMPFolderRow(state:state,path:child,depth:depth+1,onChange:onChange,onRemove:nil,accent:accent).padding(.leading,14)}}
        }
    }
}
struct OMPPhotoMusicChoice:Identifiable{
    let entry:MediaEntry
    let title:String
    let artist:String
    let favorite:Bool
    var id:String{entry.id}
    var searchText:String{title+" "+artist+" "+entry.name}
}
struct OMPPhotoMusicPicker:View{
    let rows:[OMPPhotoMusicChoice]
    let initialSelection:[String]
    let accent:Color
    let cancel:()->Void
    let importFiles:()->Void
    let play:([MediaEntry])->Void
    var collectionMode=false
    @OMPState private var kindFilter="all"
    @OMPState private var query=""
    @OMPState private var selected:[String]=[]
    @OMPState private var favoritesOnly=false
    @FocusState private var searchFocused:Bool
    private var visible:[OMPPhotoMusicChoice]{
        let prepared=LibraryTools.prepareSearch(query)
        return rows.filter{(!favoritesOnly || $0.favorite) && (kindFilter=="all" || $0.entry.kind.rawValue==kindFilter) && LibraryTools.matches($0.searchText,prepared)}
    }
    private func toggle(_ id:String){
        if let index=selected.firstIndex(of:id){selected.remove(at:index)}else{selected.append(id)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label(I18n.text(collectionMode ? "Add files from library":"Choose background music…"),systemImage:collectionMode ? "folder.badge.plus":"music.note.list").font(.title2.bold())
                Spacer()
                Button(action:cancel){Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain)
            }
            HStack(spacing:8){
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(I18n.text(collectionMode ? "Search library files":"Search songs or artists"),text:$query).textFieldStyle(.plain).focused($searchFocused)
                if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
            }.padding(9).background(Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:8))
            if collectionMode{
                Picker("",selection:$kindFilter){
                    Text(I18n.text("All media")).tag("all")
                    ForEach([MediaKind.music,.video,.photos],id:\.rawValue){kind in Text(I18n.text(kind.label)).tag(kind.rawValue)}
                }.pickerStyle(.segmented).labelsHidden()
            }
            HStack{
                Toggle(I18n.text("Favorites"),isOn:$favoritesOnly).toggleStyle(.checkbox)
                Spacer()
                Button(I18n.text(collectionMode ? "Select all visible files":"Select all visible songs")){
                    var ids=Set(selected)
                    for row in visible where ids.insert(row.id).inserted{selected.append(row.id)}
                }.disabled(visible.isEmpty)
                Button(I18n.text("Clear selection")){selected=[]}.disabled(selected.isEmpty)
            }.font(.caption)
            Divider()
            if visible.isEmpty{
                VStack(spacing:8){
                    Image(systemName:"music.note.list").font(.largeTitle).foregroundStyle(.secondary)
                    Text(I18n.text(collectionMode ? "No media found":"No songs found")).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                OMPScrollView{
                    LazyVStack(spacing:3){
                        ForEach(visible){row in
                            let checked=selected.contains(row.id)
                            Button{toggle(row.id)}label:{
                                HStack(spacing:10){
                                    Image(systemName:checked ? "checkmark.circle.fill":"circle").foregroundStyle(checked ? accent:Color.secondary).font(.system(size:17))
                                    OMPArtworkRevisionReader(id:row.id){
                                        ZStack{
                                            RoundedRectangle(cornerRadius:6).fill(Color.secondary.opacity(0.15))
                                            if let art=OMPMediaThumbnail.cached(row.id){Image(nsImage:art).resizable().scaledToFill()}
                                            else{Image(systemName:row.entry.kind.icon).foregroundStyle(.secondary)}
                                        }
                                    }.frame(width:38,height:38).clipShape(RoundedRectangle(cornerRadius:6))
                                    VStack(alignment:.leading,spacing:3){
                                        Text(row.title).font(.system(size:13,weight:.medium)).lineLimit(1)
                                        if !row.artist.isEmpty{Text(row.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                    }
                                    Spacer()
                                    if row.favorite{Image(systemName:"heart.fill").font(.caption).foregroundStyle(accent)}
                                }.padding(6).frame(maxWidth:.infinity,alignment:.leading)
                                    .background(checked ? accent.opacity(0.15):Color.clear,in:RoundedRectangle(cornerRadius:7))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight:.infinity)
            }
            Divider()
            HStack{
                Button(action:importFiles){Label(I18n.text("Choose files…"),systemImage:"folder")}
                Spacer()
                Text(I18n.text(collectionMode ? "{0} files selected":"{0} songs selected",String(selected.count))).font(.caption).foregroundStyle(.secondary)
                Button(I18n.text("Cancel"),action:cancel)
                Button{
                    if collectionMode{play(OMPPlaylistTools.collectionFiles(rows.map(\.entry),selectedIDs:selected))}
                    else{play(LibraryTools.selectedBackgroundMusic(rows.map(\.entry),ids:selected))}
                }label:{
                    Label(I18n.text(collectionMode ? "Add selected files":"Play background music"),systemImage:collectionMode ? "plus":"play.fill")
                }.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent).disabled(selected.isEmpty)
            }
        }.padding(18)
        .frame(maxWidth:660,maxHeight:500)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(Color.secondary.opacity(0.25),lineWidth:1))
        .shadow(color:.black.opacity(0.35),radius:22,y:10)
        .onAppear{selected=initialSelection.filter{key in rows.contains{$0.id==key}};searchFocused=true}
        .onExitCommand(perform:cancel)
    }
}
struct OMPSlideshowColorWheel:View{
    @Binding var hue:Double
    @Binding var saturation:Double
    @Binding var brightness:Double
    @OMPState private var showing=false
    private var selected:Color{Color(hue:hue,saturation:saturation,brightness:brightness)}
    private func preset(_ h:Double,_ s:Double,_ b:Double){hue=h;saturation=s;brightness=b}
    private var wheel:some View{
        GeometryReader{geo in
            let radius=min(geo.size.width,geo.size.height)/2
            let angle=hue*2*Double.pi
            let distance=Double(radius)*saturation
            ZStack{
                Circle().fill(AngularGradient(colors:[.red,.yellow,.green,.cyan,.blue,.purple,.red],center:.center))
                Circle().fill(RadialGradient(colors:[.white,.white.opacity(0)],center:.center,startRadius:0,endRadius:radius))
                Circle().fill(Color.black.opacity(1-brightness))
                Circle().fill(selected).overlay(Circle().strokeBorder(.white,lineWidth:2))
                    .shadow(color:.black.opacity(0.65),radius:2).frame(width:15,height:15)
                    .offset(x:CGFloat(cos(angle)*distance),y:CGFloat(sin(angle)*distance))
            }.contentShape(Circle())
                .gesture(DragGesture(minimumDistance:0).onChanged{value in
                    let position=LibraryTools.slideshowWheelSelection(x:Double(value.location.x-geo.size.width/2),y:Double(value.location.y-geo.size.height/2),radius:Double(radius))
                    hue=position.hue;saturation=position.saturation
                    if brightness<0.05{brightness=0.8}
                })
        }.frame(width:148,height:148)
        .accessibilityLabel(I18n.text("Color wheel"))
    }
    var body:some View{
        Button{showing.toggle()}label:{
            HStack(spacing:7){
                Circle().fill(selected).overlay(Circle().strokeBorder(Color.secondary.opacity(0.55),lineWidth:1)).frame(width:19,height:19)
                Image(systemName:"chevron.down").font(.caption)
            }.padding(.horizontal,4)
        }.buttonStyle(OMPSidebarActionStyle()).accessibilityLabel(I18n.text("Slideshow background"))
        .popover(isPresented:$showing,arrowEdge:.bottom){
            VStack(alignment:.center,spacing:12){
                Text(I18n.text("Slideshow background")).font(.headline)
                wheel
                HStack{
                    Image(systemName:"sun.min")
                    Slider(value:$brightness,in:0...1).accessibilityLabel(I18n.text("Brightness"))
                    Image(systemName:"sun.max")
                }.foregroundStyle(.secondary)
                HStack(spacing:8){
                    ForEach([0.0,0.16,0.5,1.0],id:\.self){v in
                        Button{preset(0,0,v)}label:{
                            Circle().fill(Color(white:v)).overlay(Circle().strokeBorder(Color.secondary.opacity(0.55),lineWidth:1)).frame(width:24,height:24)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    Button(I18n.text("Done")){showing=false}
                }
            }.padding(16).frame(width:220).background{OMPPopupThemeFallback()}
        }
    }
}
/// Computes true pixel-aspect sizes so single photos and mixed-size portrait pairs
/// always centre symmetrically within the stage regardless of DPI metadata or resolution.
enum OMPSlideshowPairLayout{
    static func pixelSize(_ image:NSImage)->CGSize{
        if let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),cg.width>0,cg.height>0{
            return CGSize(width:CGFloat(cg.width),height:CGFloat(cg.height))
        }
        let s=image.size
        return CGSize(width:max(1,s.width),height:max(1,s.height))
    }
    static func singleSize(_ a:CGSize,in box:CGSize)->CGSize{
        guard box.width>1,box.height>1 else{return CGSize(width:1,height:1)}
        let ra=a.width>0 && a.height>0 ? a.width/a.height:1
        let wByH=box.height*ra
        if wByH<=box.width{
            return CGSize(width:max(1,wByH),height:max(1,box.height))
        }
        return CGSize(width:max(1,box.width),height:max(1,box.width/max(0.01,ra)))
    }
    static func sizes(_ a:CGSize,_ b:CGSize,in box:CGSize,gap:CGFloat)->(CGSize,CGSize){
        guard box.width>1,box.height>1 else{return (CGSize(width:1,height:1),CGSize(width:1,height:1))}
        let ra=a.width>0 && a.height>0 ? a.width/a.height:1
        let rb=b.width>0 && b.height>0 ? b.width/b.height:1
        let availW=max(2,box.width-gap)
        let h=max(1,min(box.height,availW/max(0.01,ra+rb)))
        return (CGSize(width:max(1,ra*h),height:h),CGSize(width:max(1,rb*h),height:h))
    }
}

/// Pure Core Animation GPU slideshow stage. Runs all transitions and Ken Burns motion
/// directly in WindowServer at 60/120Hz without SwiftUI view-id churn or per-frame CIFilter stalls.
struct OMPNativeSlideshowStage:NSViewRepresentable{
    let stepSerial:UInt64
    let slideID:String
    let primary:NSImage
    let companion:NSImage?
    let effect:String
    let transitionDuration:Double
    let slideInterval:Double
    let cornerRadius:CGFloat
    let inset:CGFloat
    let animate:Bool

    struct Spec{
        let stepSerial:UInt64
        let slideID:String
        let primary:NSImage
        let companion:NSImage?
        let effect:String
        let transitionDuration:Double
        let slideInterval:Double
        let cornerRadius:CGFloat
        let inset:CGFloat
        let animate:Bool
    }

    final class CardNodes{
        let card=CALayer()
        let imageLayer=CALayer()
        var blurLayer:CALayer?
        var reflectionCard:CALayer?
        var reflectionImage:CALayer?
        var reflectionMask:CAGradientLayer?
        let cgImage:CGImage?
        let pixelSize:CGSize
        let seed:Int
        init(image:NSImage,seed:Int){
            self.cgImage=image.cgImage(forProposedRect:nil,context:nil,hints:nil)
            self.pixelSize=OMPSlideshowPairLayout.pixelSize(image)
            self.seed=seed
            card.masksToBounds=true
            card.cornerCurve = .continuous
            imageLayer.contents=cgImage
            imageLayer.contentsGravity = .resize
            imageLayer.magnificationFilter = .linear
            imageLayer.minificationFilter = .linear
            card.addSublayer(imageLayer)
        }
    }

    final class SlideNode{
        let container=CALayer()
        let stepSerial:UInt64
        let slideID:String
        let primaryRef:NSImage
        let companionRef:NSImage?
        let effect:String
        var cornerRadius:CGFloat
        var inset:CGFloat
        var slideInterval:Double
        var transitionDuration:Double
        let primaryCard:CardNodes
        let companionCard:CardNodes?
        var kenBurnsStarted=false

        init(spec:Spec){
            self.stepSerial=spec.stepSerial
            self.slideID=spec.slideID
            self.primaryRef=spec.primary
            self.companionRef=spec.companion
            self.effect=spec.effect
            self.cornerRadius=spec.cornerRadius
            self.inset=spec.inset
            self.slideInterval=spec.slideInterval
            self.transitionDuration=spec.transitionDuration
            let baseSeed=spec.slideID.utf8.reduce(0){($0 &* 31) &+ Int($1)}
            self.primaryCard=CardNodes(image:spec.primary,seed:baseSeed)
            if let comp=spec.companion{
                self.companionCard=CardNodes(image:comp,seed:baseSeed &+ 7919)
            }else{
                self.companionCard=nil
            }
            container.addSublayer(primaryCard.card)
            if let compCard=companionCard{container.addSublayer(compCard.card)}
        }
    }

    final class Surface:NSView{
        private static let blurCIContext=CIContext(options:[.useSoftwareRenderer:false,.cacheIntermediates:false])
        private let stageRoot=CALayer()
        private var activeSlide:SlideNode?
        private var outgoingSlides:[SlideNode]=[]
        private var pendingSpec:Spec?
        private var lastSize:CGSize = .zero
        private static let pairGap:CGFloat=8

        override init(frame:NSRect){
            super.init(frame:frame)
            wantsLayer=true
            layer?.masksToBounds=true
            stageRoot.masksToBounds=true
            layer?.addSublayer(stageRoot)
        }
        required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
        override func hitTest(_ point:NSPoint)->NSView?{nil}

        private var backingScale:CGFloat{
            window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        }

        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            syncContentsScale()
        }
        override func viewDidChangeBackingProperties(){
            super.viewDidChangeBackingProperties()
            syncContentsScale()
        }
        private func syncContentsScale(){
            let s=backingScale
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer?.contentsScale=s
            stageRoot.contentsScale=s
            if let activeSlide{applyScale(s,to:activeSlide)}
            for out in outgoingSlides{applyScale(s,to:out)}
            CATransaction.commit()
        }
        private func applyScale(_ s:CGFloat,to node:SlideNode){
            node.container.contentsScale=s
            for c in [node.primaryCard,node.companionCard].compactMap({$0}){
                c.card.contentsScale=s
                c.imageLayer.contentsScale=s
                c.blurLayer?.contentsScale=s
                c.reflectionCard?.contentsScale=s
                c.reflectionImage?.contentsScale=s
                c.reflectionMask?.contentsScale=s
            }
        }

        override func layout(){
            super.layout()
            let b=bounds
            guard b.width>2,b.height>2 else{return}
            let sizeChanged=b.size != lastSize
            lastSize=b.size
            CATransaction.begin();CATransaction.setDisableActions(true)
            stageRoot.bounds=CGRect(origin:.zero,size:b.size)
            stageRoot.position=CGPoint(x:b.midX,y:b.midY)
            if let activeSlide,sizeChanged{
                layoutSlide(activeSlide,in:b,restartKenBurns:false)
                for out in outgoingSlides{layoutSlide(out,in:b,restartKenBurns:false)}
            }
            CATransaction.commit()
            if let spec=pendingSpec{
                pendingSpec=nil
                apply(spec)
            }
        }

        func apply(_ spec:Spec){
            let b=bounds
            guard b.width>2,b.height>2 else{
                pendingSpec=spec
                return
            }
            pendingSpec=nil
            if let current=activeSlide{
                let sameStep=current.stepSerial==spec.stepSerial && current.slideID==spec.slideID && current.primaryRef === spec.primary
                if sameStep{
                    let companionChanged=current.companionRef !== spec.companion
                    let appearanceChanged=current.cornerRadius != spec.cornerRadius || current.inset != spec.inset
                    if !companionChanged{
                        if appearanceChanged{
                            current.cornerRadius=spec.cornerRadius
                            current.inset=spec.inset
                            CATransaction.begin();CATransaction.setDisableActions(true)
                            layoutSlide(current,in:b,restartKenBurns:false)
                            CATransaction.commit()
                        }
                        return
                    }
                    // Live portrait-pairing toggle on the same slide: smooth crossfade to re-centred layout.
                    var pairSpec=spec
                    pairSpec=Spec(stepSerial:spec.stepSerial,slideID:spec.slideID,primary:spec.primary,companion:spec.companion,
                                  effect:"fade",transitionDuration:min(0.28,spec.transitionDuration),slideInterval:spec.slideInterval,
                                  cornerRadius:spec.cornerRadius,inset:spec.inset,animate:spec.animate)
                    transitionTo(pairSpec,in:b)
                    return
                }
                transitionTo(spec,in:b)
            }else{
                let node=SlideNode(spec:spec)
                CATransaction.begin();CATransaction.setDisableActions(true)
                applyScale(backingScale,to:node)
                stageRoot.addSublayer(node.container)
                layoutSlide(node,in:b,restartKenBurns:true)
                CATransaction.commit()
                activeSlide=node
            }
        }

        private func layoutSlide(_ node:SlideNode,in stageBounds:CGRect,restartKenBurns:Bool){
            node.container.bounds=CGRect(origin:.zero,size:stageBounds.size)
            node.container.position=CGPoint(x:stageBounds.midX,y:stageBounds.midY)
            let stageRect=stageBounds.insetBy(dx:node.inset,dy:node.inset)
            guard stageRect.width>4,stageRect.height>4 else{return}

            let wantReflection=(node.effect=="reflections")
            let reflGap:CGFloat=wantReflection ? 3:0
            let maxReflH:CGFloat=wantReflection ? min(52,max(18,stageRect.height*0.12)):0
            let photoBox=CGSize(width:max(2,stageRect.width),height:max(2,stageRect.height-maxReflH-reflGap))

            let centerShiftY:CGFloat
            if let comp=node.companionCard{
                let (sizeA,sizeB)=OMPSlideshowPairLayout.sizes(node.primaryCard.pixelSize,comp.pixelSize,in:photoBox,gap:Self.pairGap)
                let reflH=wantReflection ? min(maxReflH,sizeA.height*0.18):0
                centerShiftY=wantReflection ? (reflH+reflGap)*0.5:0
                let totalW=sizeA.width+Self.pairGap+sizeB.width
                let startX=stageRect.midX-totalW*0.5
                let cy=stageRect.midY+centerShiftY
                layoutCard(node.primaryCard,in:node.container,size:sizeA,center:CGPoint(x:startX+sizeA.width*0.5,y:cy),
                           radius:node.cornerRadius,reflectionHeight:reflH,reflectionGap:reflGap,
                           kenBurns:node.effect=="ken-burns",duration:node.slideInterval+node.transitionDuration,restartKB:restartKenBurns || !node.kenBurnsStarted)
                layoutCard(comp,in:node.container,size:sizeB,center:CGPoint(x:startX+sizeA.width+Self.pairGap+sizeB.width*0.5,y:cy),
                           radius:node.cornerRadius,reflectionHeight:reflH,reflectionGap:reflGap,
                           kenBurns:node.effect=="ken-burns",duration:node.slideInterval+node.transitionDuration,restartKB:restartKenBurns || !node.kenBurnsStarted)
            }else{
                let sizeA=OMPSlideshowPairLayout.singleSize(node.primaryCard.pixelSize,in:photoBox)
                let reflH=wantReflection ? min(maxReflH,sizeA.height*0.16):0
                centerShiftY=wantReflection ? (reflH+reflGap)*0.5:0
                let cy=stageRect.midY+centerShiftY
                layoutCard(node.primaryCard,in:node.container,size:sizeA,center:CGPoint(x:stageRect.midX,y:cy),
                           radius:node.cornerRadius,reflectionHeight:reflH,reflectionGap:reflGap,
                           kenBurns:node.effect=="ken-burns",duration:node.slideInterval+node.transitionDuration,restartKB:restartKenBurns || !node.kenBurnsStarted)
            }
            if node.effect=="ken-burns"{node.kenBurnsStarted=true}
        }

        private func layoutCard(_ c:CardNodes,in parent:CALayer,size:CGSize,center:CGPoint,radius:CGFloat,
                                reflectionHeight:CGFloat,reflectionGap:CGFloat,kenBurns:Bool,duration:Double,restartKB:Bool){
            c.card.bounds=CGRect(origin:.zero,size:size)
            c.card.position=center
            c.card.cornerRadius=radius
            c.imageLayer.bounds=CGRect(origin:.zero,size:size)
            c.imageLayer.position=CGPoint(x:size.width*0.5,y:size.height*0.5)
            if let blur=c.blurLayer{
                blur.bounds=CGRect(origin:.zero,size:size)
                blur.position=CGPoint(x:size.width*0.5,y:size.height*0.5)
            }
            if reflectionHeight>1{
                let rCard:CALayer
                let rImg:CALayer
                let rMask:CAGradientLayer
                if let ec=c.reflectionCard,let ei=c.reflectionImage,let em=c.reflectionMask{
                    rCard=ec;rImg=ei;rMask=em
                }else{
                    rCard=CALayer();rCard.masksToBounds=true;rCard.cornerCurve = .continuous
                    rImg=CALayer();rImg.contents=c.cgImage;rImg.contentsGravity = .resize
                    rImg.magnificationFilter = .linear;rImg.minificationFilter = .linear
                    rMask=CAGradientLayer()
                    rMask.startPoint=CGPoint(x:0.5,y:1.0)
                    rMask.endPoint=CGPoint(x:0.5,y:0.0)
                    rMask.colors=[NSColor.white.withAlphaComponent(0.28).cgColor,NSColor.clear.cgColor]
                    rCard.addSublayer(rImg)
                    rCard.mask=rMask
                    let s=backingScale
                    rCard.contentsScale=s;rImg.contentsScale=s;rMask.contentsScale=s
                    parent.addSublayer(rCard)
                    c.reflectionCard=rCard;c.reflectionImage=rImg;c.reflectionMask=rMask
                }
                rCard.bounds=CGRect(origin:.zero,size:CGSize(width:size.width,height:reflectionHeight))
                rCard.position=CGPoint(x:center.x,y:center.y-size.height*0.5-reflectionGap-reflectionHeight*0.5)
                rCard.cornerRadius=radius
                rImg.transform=CATransform3DIdentity
                rImg.bounds=CGRect(origin:.zero,size:size)
                rImg.position=CGPoint(x:size.width*0.5,y:reflectionHeight-size.height*0.5)
                rImg.transform=CATransform3DMakeScale(1,-1,1)
                rMask.frame=rCard.bounds
            }else if let rCard=c.reflectionCard{
                rCard.removeFromSuperlayer()
                c.reflectionCard=nil;c.reflectionImage=nil;c.reflectionMask=nil
            }

            if kenBurns{
                let pts=LibraryTools.kenBurnsEndpoints(seed:c.seed)
                let tStart=Self.kenBurnsTransform(scale:pts.startScale,xFrac:pts.startX,yFrac:pts.startY,size:size)
                let tEnd=Self.kenBurnsTransform(scale:pts.endScale,xFrac:pts.endX,yFrac:pts.endY,size:size)
                if restartKB{
                    c.imageLayer.removeAnimation(forKey:"ompKenBurns")
                    c.imageLayer.transform=tEnd
                    let anim=CABasicAnimation(keyPath:"transform")
                    anim.fromValue=NSValue(caTransform3D:tStart)
                    anim.toValue=NSValue(caTransform3D:tEnd)
                    anim.duration=max(1.8,duration+0.8)
                    anim.timingFunction=CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1.0)
                    c.imageLayer.add(anim,forKey:"ompKenBurns")
                }
            }else if c.imageLayer.animation(forKey:"ompKenBurns") != nil{
                c.imageLayer.removeAnimation(forKey:"ompKenBurns")
                c.imageLayer.transform=CATransform3DIdentity
            }
        }

        private static func kenBurnsTransform(scale:Double,xFrac:Double,yFrac:Double,size:CGSize)->CATransform3D{
            let minCover=1.0+2.0*max(abs(xFrac),abs(yFrac))+0.015
            let s=CGFloat(max(scale,minCover))
            let dx=CGFloat(xFrac)*size.width
            let dy=CGFloat(yFrac)*size.height
            return CATransform3DConcat(CATransform3DMakeScale(s,s,1),CATransform3DMakeTranslation(dx,dy,0))
        }

        private func ensureBlurOverlays(for node:SlideNode){
            for c in [node.primaryCard,node.companionCard].compactMap({$0}){
                guard c.blurLayer==nil,let cg=c.cgImage,let blurred=Self.makeSoftBlurCGImage(from:cg) else{continue}
                let bl=CALayer()
                bl.contents=blurred
                bl.contentsGravity = .resize
                bl.magnificationFilter = .linear
                bl.minificationFilter = .linear
                bl.contentsScale=backingScale
                bl.bounds=c.card.bounds
                bl.position=CGPoint(x:c.card.bounds.midX,y:c.card.bounds.midY)
                bl.transform=c.imageLayer.presentation()?.transform ?? c.imageLayer.transform
                bl.opacity=0
                c.card.addSublayer(bl)
                c.blurLayer=bl
            }
        }

        private static func makeSoftBlurCGImage(from cg:CGImage)->CGImage?{
            let maxSide=180
            let srcW=max(1,cg.width),srcH=max(1,cg.height)
            let scale=min(1.0,Double(maxSide)/Double(max(srcW,srcH)))
            let dstW=max(4,Int((Double(srcW)*scale).rounded()))
            let dstH=max(4,Int((Double(srcH)*scale).rounded()))
            let space=CGColorSpaceCreateDeviceRGB()
            let info=CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx=CGContext(data:nil,width:dstW,height:dstH,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:info) else{return nil}
            ctx.interpolationQuality = .medium
            ctx.draw(cg,in:CGRect(x:0,y:0,width:dstW,height:dstH))
            guard let small=ctx.makeImage() else{return nil}
            let ci=CIImage(cgImage:small).clampedToExtent().applyingGaussianBlur(sigma:6.5).cropped(to:CGRect(x:0,y:0,width:dstW,height:dstH))
            return blurCIContext.createCGImage(ci,from:ci.extent) ?? small
        }

        private func transitionTo(_ spec:Spec,in stageBounds:CGRect){
            let incoming=SlideNode(spec:spec)
            let previous=activeSlide
            activeSlide=incoming

            let effect=spec.effect
            let d=max(0.12,spec.transitionDuration)
            let shouldAnimate=spec.animate && effect != "none" && previous != nil

            if !shouldAnimate{
                CATransaction.begin();CATransaction.setDisableActions(true)
                previous?.container.removeFromSuperlayer()
                for out in outgoingSlides{out.container.removeFromSuperlayer()}
                outgoingSlides.removeAll()
                applyScale(backingScale,to:incoming)
                stageRoot.addSublayer(incoming.container)
                layoutSlide(incoming,in:stageBounds,restartKenBurns:true)
                CATransaction.commit()
                return
            }

            guard let outgoing=previous else{return}
            // Prune any older already-fading layers so rapid manual stepping stays crisp.
            for stale in outgoingSlides{stale.container.removeFromSuperlayer()}
            outgoingSlides=[outgoing]

            let curOutOpacity=outgoing.container.presentation()?.opacity ?? outgoing.container.opacity
            let curOutTransform=outgoing.container.presentation()?.transform ?? outgoing.container.transform

            CATransaction.begin();CATransaction.setDisableActions(true)
            outgoing.container.removeAnimation(forKey:"ompSlideIn")
            outgoing.container.removeAnimation(forKey:"ompSlideOut")
            if effect=="blur"{
                ensureBlurOverlays(for:outgoing)
                ensureBlurOverlays(for:incoming)
            }
            applyScale(backingScale,to:incoming)
            stageRoot.addSublayer(incoming.container)
            layoutSlide(incoming,in:stageBounds,restartKenBurns:true)
            CATransaction.commit()

            let w=stageBounds.width
            let h=stageBounds.height
            let easeInOut=CAMediaTimingFunction(name:.easeInEaseOut)
            let glideCurve=CAMediaTimingFunction(controlPoints:0.22,1.0,0.36,1.0)
            let pushCurve=CAMediaTimingFunction(controlPoints:0.32,0.72,0.0,1.0)

            switch effect{
            case "flip-horizontal","flip-vertical":
                let vertical=(effect=="flip-vertical")
                var persp=CATransform3DIdentity
                persp.m34 = -1.0/1200.0
                let ax:CGFloat=vertical ? 1:0
                let ay:CGFloat=vertical ? 0:1
                let outEnd=CATransform3DRotate(persp,vertical ? -(.pi/2):(.pi/2),ax,ay,0)
                let inStart=CATransform3DRotate(persp,vertical ? (.pi/2):-(.pi/2),ax,ay,0)

                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEnd
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()

                let rotOut=CABasicAnimation(keyPath:"transform")
                rotOut.fromValue=NSValue(caTransform3D:curOutTransform)
                rotOut.toValue=NSValue(caTransform3D:outEnd)
                rotOut.beginTime=0
                rotOut.duration=d*0.5
                rotOut.timingFunction=CAMediaTimingFunction(name:.easeIn)
                rotOut.fillMode = .forwards

                let opOut=CAKeyframeAnimation(keyPath:"opacity")
                opOut.values=[NSNumber(value:Double(curOutOpacity)),NSNumber(value:Double(curOutOpacity*0.88)),NSNumber(value:0.0),NSNumber(value:0.0)]
                opOut.keyTimes=[NSNumber(value:0.0),NSNumber(value:0.48),NSNumber(value:0.5),NSNumber(value:1.0)]
                opOut.duration=d

                let grpOut=CAAnimationGroup()
                grpOut.animations=[rotOut,opOut]
                grpOut.duration=d
                outgoing.container.add(grpOut,forKey:"ompSlideOut")

                let rotIn=CABasicAnimation(keyPath:"transform")
                rotIn.fromValue=NSValue(caTransform3D:inStart)
                rotIn.toValue=NSValue(caTransform3D:CATransform3DIdentity)
                rotIn.beginTime=d*0.5
                rotIn.duration=d*0.5
                rotIn.timingFunction=CAMediaTimingFunction(name:.easeOut)
                rotIn.fillMode = .backwards

                let opIn=CAKeyframeAnimation(keyPath:"opacity")
                opIn.values=[NSNumber(value:0.0),NSNumber(value:0.0),NSNumber(value:0.88),NSNumber(value:1.0)]
                opIn.keyTimes=[NSNumber(value:0.0),NSNumber(value:0.5),NSNumber(value:0.52),NSNumber(value:1.0)]
                opIn.duration=d

                let grpIn=CAAnimationGroup()
                grpIn.animations=[rotIn,opIn]
                grpIn.duration=d
                incoming.container.add(grpIn,forKey:"ompSlideIn")

            case "blur":
                let outEndT=CATransform3DMakeScale(1.045,1.045,1)
                let inStartT=CATransform3DMakeScale(1.045,1.045,1)
                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEndT
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                for c in [outgoing.primaryCard,outgoing.companionCard].compactMap({$0}){c.blurLayer?.opacity=1}
                for c in [incoming.primaryCard,incoming.companionCard].compactMap({$0}){c.blurLayer?.opacity=0}
                CATransaction.commit()

                for c in [outgoing.primaryCard,outgoing.companionCard].compactMap({$0}){
                    if let bl=c.blurLayer{
                        let bAnim=CABasicAnimation(keyPath:"opacity")
                        bAnim.fromValue=NSNumber(value:0.0)
                        bAnim.toValue=NSNumber(value:1.0)
                        bAnim.duration=d*0.55
                        bAnim.timingFunction=easeInOut
                        bl.add(bAnim,forKey:"ompBlurOut")
                    }
                }
                for c in [incoming.primaryCard,incoming.companionCard].compactMap({$0}){
                    if let bl=c.blurLayer{
                        let bAnim=CABasicAnimation(keyPath:"opacity")
                        bAnim.fromValue=NSNumber(value:1.0)
                        bAnim.toValue=NSNumber(value:0.0)
                        bAnim.duration=d
                        bAnim.timingFunction=glideCurve
                        bl.add(bAnim,forKey:"ompBlurIn")
                    }
                }
                Self.animateLayer(outgoing.container,key:"ompSlideOut",duration:d,curve:easeInOut,
                                  fromOpacity:curOutOpacity,toOpacity:0,fromTransform:curOutTransform,toTransform:outEndT)
                Self.animateLayer(incoming.container,key:"ompSlideIn",duration:d,curve:glideCurve,
                                  fromOpacity:0,toOpacity:1,fromTransform:inStartT,toTransform:CATransform3DIdentity)

            case "slide-left","slide-right","slide-up","slide-down":
                // Standard non-flipped Core Animation coordinates: +x right, +y up.
                let inDX:CGFloat = effect=="slide-left" ? w : (effect=="slide-right" ? -w : 0)
                let outDX:CGFloat = -inDX
                let inDY:CGFloat = effect=="slide-up" ? -h : (effect=="slide-down" ? h : 0)
                let outDY:CGFloat = -inDY
                let inStartT=CATransform3DMakeTranslation(inDX,inDY,0)
                let outEndT=CATransform3DMakeTranslation(outDX,outDY,0)

                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEndT
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()

                Self.animateLayer(outgoing.container,key:"ompSlideOut",duration:d,curve:pushCurve,
                                  fromOpacity:curOutOpacity,toOpacity:0.15,fromTransform:curOutTransform,toTransform:outEndT)
                Self.animateLayer(incoming.container,key:"ompSlideIn",duration:d,curve:pushCurve,
                                  fromOpacity:0.35,toOpacity:1,fromTransform:inStartT,toTransform:CATransform3DIdentity)

            case "zoom-in":
                let inStartT=CATransform3DMakeScale(0.86,0.86,1)
                let outEndT=CATransform3DMakeScale(1.12,1.12,1)
                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEndT
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()
                Self.animateLayer(outgoing.container,key:"ompSlideOut",duration:d,curve:glideCurve,
                                  fromOpacity:curOutOpacity,toOpacity:0,fromTransform:curOutTransform,toTransform:outEndT)
                Self.animateLayer(incoming.container,key:"ompSlideIn",duration:d,curve:glideCurve,
                                  fromOpacity:0,toOpacity:1,fromTransform:inStartT,toTransform:CATransform3DIdentity)

            case "zoom-out":
                let inStartT=CATransform3DMakeScale(1.14,1.14,1)
                let outEndT=CATransform3DMakeScale(0.88,0.88,1)
                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEndT
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()
                Self.animateLayer(outgoing.container,key:"ompSlideOut",duration:d,curve:glideCurve,
                                  fromOpacity:curOutOpacity,toOpacity:0,fromTransform:curOutTransform,toTransform:outEndT)
                Self.animateLayer(incoming.container,key:"ompSlideIn",duration:d,curve:glideCurve,
                                  fromOpacity:0,toOpacity:1,fromTransform:inStartT,toTransform:CATransform3DIdentity)

            case "reflections":
                let inStartT=CATransform3DConcat(CATransform3DMakeScale(0.955,0.955,1),CATransform3DMakeTranslation(0,-20,0))
                let outEndT=CATransform3DMakeScale(0.975,0.975,1)
                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                outgoing.container.transform=outEndT
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()
                Self.animateLayer(outgoing.container,key:"ompSlideOut",duration:d,curve:glideCurve,
                                  fromOpacity:curOutOpacity,toOpacity:0,fromTransform:curOutTransform,toTransform:outEndT)
                Self.animateLayer(incoming.container,key:"ompSlideIn",duration:d,curve:glideCurve,
                                  fromOpacity:0,toOpacity:1,fromTransform:inStartT,toTransform:CATransform3DIdentity)

            default: // "fade", "ken-burns", etc.
                CATransaction.begin();CATransaction.setDisableActions(true)
                outgoing.container.opacity=0
                incoming.container.opacity=1
                incoming.container.transform=CATransform3DIdentity
                CATransaction.commit()
                Self.animateOpacity(outgoing.container,key:"ompSlideOut",duration:d,curve:easeInOut,from:curOutOpacity,to:0)
                Self.animateOpacity(incoming.container,key:"ompSlideIn",duration:d,curve:easeInOut,from:0,to:1)
            }

            DispatchQueue.main.asyncAfter(deadline:.now()+d+0.05){[weak self,weak outgoing] in
                guard let self,let outgoing else{return}
                outgoing.container.removeFromSuperlayer()
                self.outgoingSlides.removeAll{$0 === outgoing}
            }
        }

        private static func animateOpacity(_ layer:CALayer,key:String,duration:Double,curve:CAMediaTimingFunction,from:Float,to:Float){
            let op=CABasicAnimation(keyPath:"opacity")
            op.fromValue=NSNumber(value:Double(from))
            op.toValue=NSNumber(value:Double(to))
            op.duration=duration
            op.timingFunction=curve
            layer.add(op,forKey:key)
        }

        private static func animateLayer(_ layer:CALayer,key:String,duration:Double,curve:CAMediaTimingFunction,
                                         fromOpacity:Float,toOpacity:Float,fromTransform:CATransform3D,toTransform:CATransform3D){
            let op=CABasicAnimation(keyPath:"opacity")
            op.fromValue=NSNumber(value:Double(fromOpacity))
            op.toValue=NSNumber(value:Double(toOpacity))
            let tr=CABasicAnimation(keyPath:"transform")
            tr.fromValue=NSValue(caTransform3D:fromTransform)
            tr.toValue=NSValue(caTransform3D:toTransform)
            let grp=CAAnimationGroup()
            grp.animations=[op,tr]
            grp.duration=duration
            grp.timingFunction=curve
            layer.add(grp,forKey:key)
        }
    }

    private var spec:Spec{
        Spec(stepSerial:stepSerial,slideID:slideID,primary:primary,companion:companion,effect:effect,
             transitionDuration:transitionDuration,slideInterval:slideInterval,cornerRadius:cornerRadius,inset:inset,animate:animate)
    }
    func makeNSView(context:Context)->Surface{
        let v=Surface(frame:.zero)
        v.apply(spec)
        return v
    }
    func updateNSView(_ view:Surface,context:Context){
        view.apply(spec)
    }
}
struct OMPPhotoTransitionModifier:AnimatableModifier{
    var angle:Double
    let vertical:Bool
    var blur:Double
    var animatableData:AnimatablePair<Double,Double>{
        get{AnimatablePair(angle,blur)}
        set{angle=newValue.first;blur=newValue.second}
    }
    func body(content:Content)->some View{
        content.rotation3DEffect(.degrees(angle),axis:(x:vertical ? 1:0,y:vertical ? 0:1,z:0),perspective:0.7).blur(radius:blur)
    }
}
struct OMPMusicFlip:AnimatableModifier{
    var angle:Double
    var enabled:Bool
    var front:Bool
    var animatableData:Double{get{angle}set{angle=newValue}}
    func body(content:Content)->some View{
        let visible=front ? angle<90:angle>=90
        return content.rotation3DEffect(.degrees(enabled ? (front ? angle:angle-180):0),axis:(x:0,y:1,z:0),perspective:0.55)
            .opacity(visible ? 1:0).accessibilityHidden(!visible)
    }
}
struct OMPKenBurnsModifier:ViewModifier{
    let active:Bool
    let slideID:String
    let seed:Int
    let duration:Double
    @State private var progressed=false
    @ViewBuilder func body(content:Content)->some View{
        if active{
            let pts=LibraryTools.kenBurnsEndpoints(seed:seed)
            let scale=progressed ? pts.endScale:pts.startScale
            let xFrac=progressed ? pts.endX:pts.startX
            let yFrac=progressed ? pts.endY:pts.startY
            content
                .scaleEffect(CGFloat(scale),anchor:.center)
                .offset(x:CGFloat(xFrac)*280,y:CGFloat(yFrac)*180)
                .clipped()
                .onAppear{trigger()}
                .onChange(of:slideID){_ in trigger()}
                .onChange(of:active){_ in trigger()}
        }else{
            content
        }
    }
    private func trigger(){
        progressed=false
        guard active else{return}
        DispatchQueue.main.async{
            withAnimation(.linear(duration:max(1.0,duration))){progressed=true}
        }
    }
}
