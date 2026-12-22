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
