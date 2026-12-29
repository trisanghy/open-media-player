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

extension PlayerView{
    var videoPanel:some View{
        ZStack(alignment:.bottom){
            VStack(spacing:0){
                videoSwipeSurface
                    .background(OMPViewportGestureProbe(enabled:trackpadGestures && !pipActive,handle:{event,size,anchor in
                        guard !state.videoHostOnTV,!state.casting else{return false}
                        return handleViewportGesture(event,size:size,anchor:anchor,photo:false)
                    },fullscreenFallback:videoFullscreen,fullscreenRegion:{_,_ in canSwipePlayerFullscreen},fullscreenSwipe:swipePlayerFullscreen).allowsHitTesting(false))
                    .background(mouseMediaProbe(photo:false))
                    .overlay{
                        if state.casting{
                            VStack(spacing:10){
                                Image(systemName:"airplay.video").font(.system(size:42,weight:.light)).foregroundStyle(accent)
                                Text(state.castName).font(.title3.weight(.medium))
                                if state.castConnecting{ProgressView().controlSize(.small)}
                                Text(I18n.text(state.castStatus)).font(.caption).foregroundStyle(.secondary)
                                Button(I18n.text("Disconnect Cast")){state.disconnectCast()}.buttonStyle(OMPSidebarActionStyle()).tint(accent)
                            }.foregroundStyle(.white).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black)
                        }else if state.videoStartupFailed{
                            Button(I18n.text("Play")){state.toggle()}.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent)
                        }else if state.videoHostOnTV{
                            VStack(spacing:12){
                                Image(systemName:"tv").font(.largeTitle)
                                Text(I18n.text("Playing on TV"))
                                Button(I18n.text("Return to Mac")){tvOutput.closeDisplay()}.buttonStyle(OMPSidebarActionStyle(prominent:true))
                            }.foregroundStyle(.white)
                        }else if pipActive{
                            VStack(spacing:12){
                                Image(systemName:"pip").font(.largeTitle)
                                Text(I18n.text("Playing in picture in picture"))
                                Button(I18n.text("Return to player")){pipController.close(returnToMain:true)}.buttonStyle(OMPSidebarActionStyle(prominent:true))
                            }.foregroundStyle(.white)
                        }else if state.videoLoadingVisible && state.current?.kind == .video && !state.videoOutputReady{
                            HStack(spacing:10){
                                ProgressView().controlSize(.small).tint(.white)
                                Text(I18n.text("Loading video… {0}%",String(state.videoLoadingPercent)))
                                    .font(.system(size:13,weight:.medium)).monospacedDigit()
                            }
                            .padding(.horizontal,16).padding(.vertical,10)
                            .background(.black.opacity(0.68),in:Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.16),lineWidth:1))
                            .foregroundStyle(.white)
                        }
                    }
            }
            if videoFullscreen && localVisualsVisible{fullscreenToolbar}
        }.background(.black).environment(\.colorScheme,.dark).clipped()
        .task(id:videoFullscreen && localVisualsVisible){
            guard videoFullscreen && localVisualsVisible else{return}
            refreshNotchInset()
            fullscreenIdle.mouse=NSEvent.mouseLocation
            while !Task.isCancelled{
                let point=NSEvent.mouseLocation
                if point != fullscreenIdle.mouse{fullscreenIdle.mouse=point;wakeFullscreen()}
                if fullscreenHover || showSubtitles || showVideoSizing || showTransportCC || showCastPicker || showSleepTimer{wakeFullscreen()}
                else if fullscreenControls && ProcessInfo.processInfo.systemUptime-fullscreenIdle.last>=2.5{
                    videoTransportPhase = .hidden
                    if videoFullscreenWindow?.isKeyWindow == true{NSCursor.setHiddenUntilMouseMoves(true)}
                }
                try? await Task.sleep(nanoseconds:100_000_000)
            }
        }
    }
    var browsing: Bool { !contentFullscreen && (!expandedPlayer || state.current == nil) }
    var sectionTitle: String {
        switch section {case "home":return "Home";case "queue":return "Now playing";case "recent":return "Recently played";case "favorites":return "Favorites";case "devices":return "Devices & Drives";default:return MediaKind(rawValue:section)?.label ?? "Library"}
    }
    var mediaFilter:String{
        get{libraryRoute.mediaFilter}
        nonmutating set{var next=libraryRoute;next.mediaFilter=newValue;setLibraryRoute(next)}
    }
    var folderFilter:String{
        get{libraryRoute.folderFilter}
        nonmutating set{var next=libraryRoute;next.folderFilter=newValue;setLibraryRoute(next)}
    }
    var safeFileDensity:Double{
        let value=benchmarkDensityOverride ?? fileDensity
        return min(1.9,max(0.26,value.isFinite ? value:1))
    }
    func handleLibraryDensity(_ event:NSEvent)->Bool{
        guard event.type == .magnify else{return false}
        let delta=Double(event.magnification)
        guard delta.isFinite else{return true}
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){fileDensity=min(1.9,max(0.26,safeFileDensity*max(0.5,1+delta)))}
        return true
    }
    var densityMenu:some View{
        Menu{
            ForEach([0.26,0.40,0.65,1.0,1.45,1.9],id:\.self){scale in
                let label=scale==0.26 ? "Ultra high density":scale==0.40 ? "Very high density":scale==0.65 ? "High density":scale==1.0 ? "Default density":scale==1.45 ? "Low density":"Very low density"
                Button{var tx=Transaction(animation:nil);tx.disablesAnimations=true;withTransaction(tx){fileDensity=scale}}label:{
                    if abs(safeFileDensity-scale)<0.01{Label(I18n.text(label),systemImage:"checkmark")}
                    else{Text(I18n.text(label))}
                }
            }
        }label:{Image(systemName:"square.grid.3x3").frame(width:28,height:34)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(I18n.text("Display density")).accessibilityLabel(I18n.text("Display density"))
    }
    var libraryDensityGesture:some View{
        OMPViewportGestureProbe(enabled:true,handle:{event,_,_ in handleLibraryDensity(event)}).allowsHitTesting(false)
    }
    var libraryScrollKey:String{
        String(describing:[section,mediaFilter,folderFilter,gridView ? "grid":"list",libraryGroupByDate ? "days":"flat",mediaSort,mediaSortDescending ? "desc":"asc",query])
    }
    var iptvLocalFiles:[MediaEntry]{
        let scanned=state.library.filter{$0.kind == .playlists && state.isVisibleInLibrary($0)}
        let imported=state.streamSources.filter{$0.url.isFileURL}.map{MediaEntry(url:$0.url)}
        return OMPPlaylistTools.unique(scanned+imported).filter{state.isVisibleInLibrary($0)}
    }
    var iptvRoots:[String]{
        OMPChannelFolders.localSourceRoots(state.folderPaths,files:iptvLocalFiles.map(\.url))
            .filter{state.folderVisible($0) && !state.folderHiddenByParent($0)}
    }
    var iptvFolderPicker:some View{
        let files=iptvLocalFiles
        let children=iptvBrowsePath.isEmpty ? iptvRoots:state.childFolders(iptvBrowsePath).filter{state.folderVisible($0) && !state.folderHiddenByParent($0)}
        let directFiles=iptvBrowsePath.isEmpty ? []:files.filter{$0.url.deletingLastPathComponent().standardizedFileURL.path==iptvBrowsePath}
            .sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
        return VStack(alignment:.leading,spacing:10){
            HStack{
                Label(I18n.text("Folders"),systemImage:"folder").font(.headline)
                Spacer()
                Button(I18n.text("All folders")){iptvFolder="";sourceID="";channelGroup="";showIPTVFolders=false}
            }
            if !iptvBrowsePath.isEmpty{
                HStack{
                    Button{
                        if iptvRoots.contains(iptvBrowsePath){iptvBrowsePath=""}
                        else{iptvBrowsePath=URL(fileURLWithPath:iptvBrowsePath).deletingLastPathComponent().path}
                    }label:{Image(systemName:"chevron.left")}
                    Text(iptvBrowsePath).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                    Spacer()
                }
                Button{
                    iptvFolder=iptvBrowsePath;sourceID="";channelGroup="";clearMediaSelection();showIPTVFolders=false
                }label:{Label(I18n.text("Select this folder"),systemImage:"checkmark.circle")}
                    .buttonStyle(OMPSidebarActionStyle(prominent:true))
            }
            Divider()
            OMPScrollView{
                LazyVStack(alignment:.leading,spacing:4){
                    ForEach(children,id:\.self){path in
                        Button{iptvBrowsePath=path}label:{
                            HStack{
                                Image(systemName:"folder.fill").foregroundStyle(accent)
                                Text(URL(fileURLWithPath:path).lastPathComponent).lineLimit(1)
                                Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    ForEach(directFiles){item in
                        Button{
                            if !state.streamSources.contains(where:{$0.id==item.id}){state.add([item.url],playFirst:false)}
                            guard state.enabledStreamSources.contains(where:{$0.id==item.id}) else{return}
                            iptvFolder=iptvBrowsePath;sourceID=item.id;channelGroup="";clearMediaSelection();showIPTVFolders=false
                        }label:{
                            HStack{
                                Image(systemName:"list.bullet.rectangle").foregroundStyle(accent)
                                Text(item.name).lineLimit(1);Spacer()
                                if state.enabledStreamSources.contains(where:{$0.id==item.id}){Image(systemName:"checkmark.circle")}
                                else{Image(systemName:"square.and.arrow.down")}
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(state.importingStream || !state.sourceEnabled(item.id))
                    }
                    if children.isEmpty && directFiles.isEmpty{Text(I18n.text("No media found")).foregroundStyle(.secondary).padding(12)}
                }
            }.frame(height:250)
            if !iptvBrowsePath.isEmpty{
                let missing=files.filter{item in OMPChannelFolders.containsFile(item.url,in:iptvBrowsePath) && !state.streamSources.contains(where:{source in source.id==item.id})}
                if !missing.isEmpty{
                    Button(I18n.text("Import M3U files in this folder")){state.add(missing.map(\.url),playFirst:false)}
                        .disabled(state.importingStream)
                }
            }
        }.padding(14).frame(width:380)
    }
    var folderScope:String{sourceID.isEmpty ? (iptvFolder.isEmpty ? "all":"folder:"+iptvFolder):sourceID}
    func folderPreferences(_ data:Data)->[String:[String]]{
        (try? JSONDecoder().decode([String:[String]].self,from:data)) ?? [:]
    }
    var expandedGroups:Set<String>{
        if let stored=folderPreferences(iptvExpanded)[folderScope]{return Set(stored)}
        return Set(managementBaseGroups.map(\.id))
    }
    func setExpandedGroups(_ ids:Set<String>){
        var values=folderPreferences(iptvExpanded);values[folderScope]=Array(ids)
        if let data=try? JSONEncoder().encode(values){iptvExpanded=data}
    }
    func toggleGroup(_ id:String){
        var ids=expandedGroups
        if ids.contains(id){ids.remove(id)}else{ids.insert(id)}
        setExpandedGroups(ids)
    }
    func groupName(_ id:String)->String{id==OMPChannelFolders.ungrouped ? I18n.text("Ungrouped channels"):id}
    func sortedGroups(_ rows:[MediaEntry])->[OMPChannelFolder]{
        let order=iptvFolderSort=="custom" ? folderPreferences(iptvFolderOrder)[folderScope] ?? []:[]
        return OMPChannelFolders.group(rows,order:order,alphabetical:iptvFolderSort=="name")
    }
    func reorderGroup(_ from:String,_ to:String){
        let keys=managementBaseGroups.map(\.id)
        guard keys.contains(from),keys.contains(to),from != to else{return}
        var values=folderPreferences(iptvFolderOrder)
        values[folderScope]=OMPChannelFolders.moved(keys,from:from,to:to)
        if let data=try? JSONEncoder().encode(values){iptvFolderOrder=data;iptvFolderSort="custom"}
    }
    func moveGroup(_ id:String,_ delta:Int){
        let keys=managementBaseGroups.map(\.id)
        guard let i=keys.firstIndex(of:id),keys.indices.contains(i+delta) else{return}
        reorderGroup(id,keys[i+delta])
    }
    var isIPTVManager:Bool{section=="streams"}
    var isListManager:Bool{section=="playlists" || isIPTVManager}
    var selectedSaved:OMPSavedPlaylist?{state.savedPlaylists.first{$0.id==savedListID}}
    var selectedSource:OMPStreamSource?{state.enabledStreamSources.first{$0.id==sourceID}}
    var channelBaseKey:OMPChannelBaseKey{
        OMPChannelBaseKey(revision:state.libraryRevision,sourceID:sourceID,folder:iptvFolder)
    }
    var managementBaseGroups:[OMPChannelFolder]{
        guard isIPTVManager else{return sortedGroups(managementBase)}
        let key=OMPChannelBaseGroupsKey(base:channelBaseKey,sort:iptvFolderSort,order:iptvFolderOrder)
        return fileFacts.baseChannelGroups(key:key){
            sortedGroups(managementBase)
        }
    }
    var managementBase:[MediaEntry]{
        if isIPTVManager{
            let key=channelBaseKey
            return fileFacts.baseChannels(key:key){
                let sources=state.enabledStreamSources.filter{source in
                    if !key.sourceID.isEmpty{return source.id==key.sourceID}
                    if key.folder.isEmpty{return true}
                    return OMPChannelFolders.containsFile(source.url,in:key.folder)
                }.filter{source in
                    guard source.url.isFileURL else{return true}
                    let path=source.url.deletingLastPathComponent().path
                    return state.folderVisible(path) && !state.folderHiddenByParent(path)
                }
                let rows=OMPPlaylistTools.unique(sources.flatMap(\.entries))
                return rows.filter{$0.kind == .streams && state.isVisibleInLibrary($0)}
            }
        }
        guard let selectedSaved else{return []}
        return selectedSaved.entries.filter{($0.kind == .music || $0.kind == .video || $0.kind == .photos) && state.isVisibleInLibrary($0)}
    }
    var filteredManagementRows:[MediaEntry]{
        let prepared=LibraryTools.prepareSearch(query)
        return managementBase.filter{item in
            (!isIPTVManager || channelGroup.isEmpty || OMPChannelFolders.key(item)==channelGroup) &&
            (!isIPTVManager || !channelFavorites || state.favorites.contains(item.id)) &&
            (query.isEmpty || LibraryTools.matches(state.mediaDisplay(item)+" "+(item.group ?? "")+" "+item.url.absoluteString,prepared))
        }
    }
    var channelPresentation:(key:OMPChannelPresentationKey,folders:[OMPChannelFolder],rows:[MediaEntry]){
        let key=OMPChannelPresentationKey(revision:state.libraryRevision,sourceID:sourceID,folder:iptvFolder,
            group:channelGroup,favorites:channelFavorites,query:query,folderSort:iptvFolderSort,
            channelSort:iptvChannelSort,folderOrder:iptvFolderOrder)
        if let cached=fileFacts.channelPresentation,cached.key==key{return cached}
        let channelSort=key.channelSort
        // The unfiltered IPTV presentation has exactly the base groups.
        // Share their revision/sort/order cache with the group picker and
        // expanded-folder defaults instead of filtering and grouping twice.
        let unfiltered=key.group.isEmpty && !key.favorites && key.query.isEmpty
        let grouped=unfiltered ? managementBaseGroups:sortedGroups(filteredManagementRows)
        let folders=grouped.map{folder in
            guard channelSort != "source" else{return folder}
            // Resolve display names once rather than in every sort comparison.
            let names=Dictionary(uniqueKeysWithValues:folder.entries.map{($0.id,state.mediaDisplay($0))})
            let rows=folder.entries.sorted{
                let order=(names[$0.id] ?? $0.name).localizedStandardCompare(names[$1.id] ?? $1.name)
                return channelSort=="name-desc" ? order == .orderedDescending:order == .orderedAscending
            }
            return OMPChannelFolder(id:folder.id,entries:rows)
        }
        let snapshot=(key:key,folders:folders,rows:folders.flatMap(\.entries))
        fileFacts.channelPresentation=snapshot
        return snapshot
    }
    var channelFolders:[OMPChannelFolder]{channelPresentation.folders}
    var managementRows:[MediaEntry]{
        isIPTVManager ? channelPresentation.rows:filteredManagementRows
    }
    func managePlay(_ item:MediaEntry){
        rememberLibraryReturn()
        state.select(item,context:managementRows,mixed:!isIPTVManager)
        expandedPlayer=true;section="queue";mediaFilter="all";folderFilter="";clearMediaSelection()
    }
    func beginListEditor(_ mode:String){
        listEditor=mode;listName=mode=="rename" ? selectedSaved?.name ?? selectedSource?.name ?? "":""
        showListEditor=true;playerHostWindow?.ompRaiseUtility("playlist-editor")
    }
    func chooseSavedFiles(){
        guard let list=selectedSaved else{return}
        let existing=Set(list.entries.map(\.id))
        let candidates=OMPPlaylistTools.unique(state.library+state.items).filter{item in
            [MediaKind.music,.video,.photos].contains(item.kind) && item.url.isFileURL && !existing.contains(item.id) && state.isVisibleInLibrary(item)
        }
        savedFilePickerID=list.id
        savedFilePickerRows=candidates.map{item in
            OMPPhotoMusicChoice(entry:item,title:item.kind == .music ? state.songDisplay(item):state.mediaDisplay(item),artist:item.kind == .music ? state.songArtist(item):item.url.deletingLastPathComponent().lastPathComponent,favorite:state.favorites.contains(item.id))
        }.sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}
        showSavedFilePicker=true;playerHostWindow?.ompRaiseUtility("saved-files")
    }
    func closeSavedFilePicker(){showSavedFilePicker=false;savedFilePickerID=nil;savedFilePickerRows=[]}
    func addSavedLibraryFiles(_ entries:[MediaEntry]){
        if let id=savedFilePickerID{state.appendSavedPlaylist(id,entries)}
        closeSavedFilePicker()
    }
    func importSavedFilesFromFinder(_ id:UUID){
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        if panel.runModal() == .OK{
            let rows=panel.urls.filter{url in MediaKind.classify(url).map{[MediaKind.music,.video,.photos].contains($0)} ?? false}.map{LibraryTools.localEntry($0)}
            state.appendSavedPlaylist(id,rows)
        }
    }
    var showMetadata:Bool{
        get{settingsPresentation.presented}
        nonmutating set{
            if settingsPresentation.presented != newValue{settingsPresentation.presented=newValue}
            else if newValue{playerHostWindow?.ompRaiseUtility("settings")}
        }
    }
    var preferredSlideshowEffect:String{slideshowEffect.isEmpty ? (slideshowFade ? "fade":"none"):slideshowEffect}
    var slideshowEffectBinding:Binding<String>{Binding(get:{preferredSlideshowEffect},set:{slideshowEffect=$0;if state.slideshowRunning{state.slideshowEffectPreference=$0}})}
    var slideshowEffectLabels:[String:String]{[
        "none":"No transition","fade":"Crossfade","ken-burns":"Ken Burns","reflections":"Reflections",
        "slide-left":"Slide left","slide-right":"Slide right",
        "slide-up":"Slide up","slide-down":"Slide down","zoom-in":"Zoom in","zoom-out":"Zoom out",
        "flip-horizontal":"Horizontal flip","flip-vertical":"Vertical flip","blur":"Blur transition","random":"Random transitions"
    ]}
    var photoTransition:AnyTransition{
        guard state.slideshowRunning,!reduceMotion,!swipeSession.settling,swipeOutgoingPhoto==nil else{return .identity}
        switch state.slideshowCurrentEffect{
        case "none":return .identity
        case "ken-burns":return .opacity
        case "reflections":return .asymmetric(insertion:.scale(scale:0.94).combined(with:.move(edge:.bottom)).combined(with:.opacity),removal:.scale(scale:0.96).combined(with:.opacity))
        case "slide-left":return .asymmetric(insertion:.move(edge:.trailing).combined(with:.opacity),removal:.move(edge:.leading).combined(with:.opacity))
        case "slide-right":return .asymmetric(insertion:.move(edge:.leading).combined(with:.opacity),removal:.move(edge:.trailing).combined(with:.opacity))
        case "slide-up":return .asymmetric(insertion:.move(edge:.bottom).combined(with:.opacity),removal:.move(edge:.top).combined(with:.opacity))
        case "slide-down":return .asymmetric(insertion:.move(edge:.top).combined(with:.opacity),removal:.move(edge:.bottom).combined(with:.opacity))
        case "zoom-in":return .scale(scale:0.84).combined(with:.opacity)
        case "zoom-out":return .scale(scale:1.16).combined(with:.opacity)
        case "flip-horizontal":return .modifier(active:OMPPhotoTransitionModifier(angle:75,vertical:false,blur:0),identity:OMPPhotoTransitionModifier(angle:0,vertical:false,blur:0)).combined(with:.opacity)
        case "flip-vertical":return .modifier(active:OMPPhotoTransitionModifier(angle:75,vertical:true,blur:0),identity:OMPPhotoTransitionModifier(angle:0,vertical:true,blur:0)).combined(with:.opacity)
        case "blur":return .modifier(active:OMPPhotoTransitionModifier(angle:0,vertical:false,blur:16),identity:OMPPhotoTransitionModifier(angle:0,vertical:false,blur:0)).combined(with:.opacity)
        default:return .opacity
        }
    }
    var photoAnimation:Animation?{
        guard state.slideshowRunning,!reduceMotion,!swipeSession.settling,swipeOutgoingPhoto==nil,state.slideshowCurrentEffect != "none" else{return nil}
        let d=LibraryTools.slideshowTransitionDuration(slideshowEffectDuration,interval:slideshowSeconds)
        switch state.slideshowCurrentEffect{
        case "fade","ken-burns":return .easeInOut(duration:d)
        default:return .timingCurve(0.22,0.61,0.36,1.0,duration:d)
        }
    }
    var slideshowMixedOptions:some View{
        let vi = uiLanguage == "vi"
        return VStack(alignment:.leading,spacing:9){
            Toggle(isOn:$slideshowIncludeVideos){
                VStack(alignment:.leading,spacing:2){
                    Text(vi ? "Chiếu cả video trong cùng thư mục" : "Include videos in slideshow")
                    Text(vi ? "Tự phát hết video rồi chuyển sang ảnh tiếp theo." : "Play videos in sequence alongside photos and advance when each clip ends.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }.toggleStyle(.switch)
            if slideshowIncludeVideos{
                HStack(spacing:12){
                    Text(vi ? "Âm thanh video & nhạc nền" : "Video audio & background music")
                    Spacer(minLength:8)
                    Picker("",selection:$slideshowVideoAudioMode){
                        Text(vi ? "Giảm nhỏ nhạc nền (Auto-duck)" : "Duck background music").tag("duck")
                        Text(vi ? "Tạm dừng nhạc nền" : "Pause background music").tag("pause-music")
                        Text(vi ? "Tắt tiếng video, giữ nhạc nền" : "Mute video, keep music").tag("mute-video")
                    }.labelsHidden().pickerStyle(.menu)
                }
            }
        }
    }
    var slideshowStartupOptions:some View{
        VStack(alignment:.leading,spacing:9){
            settingsToggle("Start slideshow when the app opens",value:$slideshowAutoStart)
            if slideshowAutoStart{
                settingsControl("Startup collection"){Picker(I18n.text("Startup collection"),selection:$slideshowStartupSource){
                    Text(I18n.text("Last slideshow")).tag("last")
                    if slideshowStartupSource != "last",!state.savedPlaylists.contains(where:{$0.id.uuidString==slideshowStartupSource}){
                        Text(I18n.text("Unavailable collection")).tag(slideshowStartupSource)
                    }
                    ForEach(state.savedPlaylists){list in
                        if list.entries.contains(where:{$0.kind == .photos}) || list.id.uuidString==slideshowStartupSource{
                            Text(list.name).tag(list.id.uuidString)
                        }
                    }
                }.labelsHidden().pickerStyle(.menu)}
                Text(I18n.text("Uses saved slideshow options. If photos are unavailable, normal startup continues.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    var slideshowEffectOptions:some View{
        VStack(alignment:.leading,spacing:8){
            settingsControl("Photo transition"){Picker(I18n.text("Photo transition"),selection:slideshowEffectBinding){
                ForEach(LibraryTools.slideshowEffects,id:\.self){key in Text(I18n.text(slideshowEffectLabels[key] ?? key)).tag(key)}
            }.labelsHidden().pickerStyle(.menu)}
            settingsControl("Transition duration"){Picker(I18n.text("Transition duration"),selection:$slideshowEffectDuration){
                ForEach([0.2,0.35,0.5,0.75,1.0,1.5],id:\.self){s in Text(String(format:"%.2g s",s)).tag(s)}
            }.labelsHidden().pickerStyle(.menu).disabled(preferredSlideshowEffect=="none")}
        }
    }
    var slideshowBackground:Color{Color(hue:slideshowBackgroundHue,saturation:slideshowBackgroundSaturation,brightness:slideshowBackgroundBrightness)}
    var slideshowAppearanceOptions:some View{
        VStack(alignment:.leading,spacing:9){
            HStack{
                Text(I18n.text("Slideshow background"))
                Spacer()
                OMPSlideshowColorWheel(hue:$slideshowBackgroundHue,saturation:$slideshowBackgroundSaturation,brightness:$slideshowBackgroundBrightness)
            }
            HStack{
                Text(I18n.text("Photo corner radius"))
                Spacer(minLength:8)
                Slider(value:$slideshowCornerRadius,in:0...32,step:1).frame(maxWidth:165)
                Text(String(Int(slideshowCornerRadius))).monospacedDigit().foregroundStyle(.secondary).frame(width:28,alignment:.trailing)
            }
        }
    }
    @ViewBuilder func slideshowImage(_ image:NSImage)->some View{
        let radius:CGFloat = state.slideshowRunning ? CGFloat(slideshowCornerRadius):0
        let kenBurnsActive = state.slideshowRunning && state.slideshowCurrentEffect == "ken-burns" && !reduceMotion
        let slideID = state.current?.id ?? ""
        let seed = slideID.utf8.reduce(0){($0 &* 31) &+ Int($1)}
        let base = Image(nsImage:image).resizable().scaledToFit()
            .modifier(OMPKenBurnsModifier(active:kenBurnsActive,slideID:slideID,seed:seed,duration:slideshowSeconds))
            .clipShape(RoundedRectangle(cornerRadius:radius,style:.continuous))
        if state.slideshowRunning && state.slideshowCurrentEffect == "reflections"{
            VStack(spacing:2){
                base
                Image(nsImage:image).resizable().scaledToFill()
                    .frame(maxHeight:52)
                    .scaleEffect(x:1,y:-1,anchor:.center)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius:radius,style:.continuous))
                    .opacity(0.24)
                    .mask(LinearGradient(colors:[.white,.clear],startPoint:.top,endPoint:.bottom))
                    .allowsHitTesting(false)
            }
        }else{
            base
        }
    }
    func updatePhotoFilmstrip(){
        let previous=photoFilmstripLastID
        let next=state.current?.kind == .photos ? state.current?.id:nil
        photoFilmstripLastID=next
        photoFilmstripHide?.cancel()
        guard previous != nil,next != nil,previous != next,!state.slideshowRunning,state.photoFilmstrip().count>1 else{
            photoFilmstripVisible=false
            return
        }
        if !photoFilmstripVisible{
            withAnimation(reduceMotion ? nil:.easeOut(duration:0.12)){photoFilmstripVisible=true}
        }
        photoFilmstripHide=Task{
            try? await Task.sleep(nanoseconds:650_000_000)
            guard !Task.isCancelled else{return}
            withAnimation(reduceMotion ? nil:.easeIn(duration:0.18)){photoFilmstripVisible=false}
        }
    }
    var photoFilmstripOverlay:some View{
        VStack{
            Spacer(minLength:0)
            if photoFilmstripVisible && !state.slideshowRunning{
                HStack(spacing:4){
                    ForEach(state.photoFilmstrip()){item in
                        let selected=item.id==state.current?.id
                        OMPMediaThumbnail(item:item,accent:accent,online:false,revision:state.artworkRevision(item.id),width:selected ? 46:36,height:selected ? 34:27)
                            .equatable()
                            .clipShape(RoundedRectangle(cornerRadius:4))
                            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(selected ? 0.95:0.15),lineWidth:selected ? 1.5:0.5))
                            .opacity(selected ? 1:0.78)
                    }
                }
                .padding(5).background(.black.opacity(0.58),in:RoundedRectangle(cornerRadius:7))
                .padding(.bottom,photoFullscreen && photoControlsVisible ? 86:12)
                .transition(.opacity)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
    }
    func wakePhotoControls(){
        guard photoFullscreen else{return}
        photoControlsIdle.last=ProcessInfo.processInfo.systemUptime
        if !photoControlsVisible{photoControlsVisible=true}
    }
    var photoPositionLabel:String{
        guard state.slideshowRunning else{return ""}
        let first=min(state.slideshowCount,max(1,state.slideshowIndex+1));return state.slideshowCompanion != nil ? "\(first)–\(min(state.slideshowCount,first+1)) / \(state.slideshowCount)":"\(first) / \(state.slideshowCount)"
    }
    func openPhotoMusicPicker(){
        wakePhotoControls()
        photoMusicPickerRows=OMPPlaylistTools.unique((state.library+state.items).filter{$0.kind == .music && state.isVisibleInLibrary($0)})
            .map{OMPPhotoMusicChoice(entry:$0,title:state.songDisplay($0),artist:state.songArtist($0),favorite:state.favorites.contains($0.id))}
            .sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}
        photoMusicPickerSelection=state.selectedPhotoMusicIDs
        showPhotoMusicPicker=true;playerHostWindow?.ompRaiseUtility("photo-music")
    }
    func closePhotoMusicPicker(){showPhotoMusicPicker=false;wakePhotoControls()}
    @ViewBuilder var photoMusicMenu:some View{
        if state.photoMusic==nil{
            Button(action:openPhotoMusicPicker){transportSymbol("music.note.list").foregroundStyle(Color.secondary)}
                .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(I18n.text("Choose background music…"))
        }else{
        Menu{
            Button(I18n.text("Choose background music…"),action:openPhotoMusicPicker)
            if let song=state.photoMusic{
                Text(state.songDisplay(song))
                Divider()
                Button(I18n.text(state.photoMusicPlaying ? "Pause music":"Play music"),action:state.togglePhotoMusic)
                Button(I18n.text("Previous song"),action:state.previousPhotoMusic)
                Button(I18n.text("Next song")){state.nextPhotoMusic()}
                Button(I18n.text("Stop music"),action:state.stopPhotoMusic)
            }
        }label:{transportSymbol(state.photoMusicPlaying ? "music.note" : "music.note.list").foregroundStyle(state.photoMusicPlaying ? accent:Color.secondary)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(I18n.text("Background music"))
        }
    }
    // These controls act exclusively on the background music queue, never
    // on the displayed photo or the slideshow's navigation.
    func photoMusicMiniTransport(scale:CGFloat)->some View{
        let item=state.photoMusic
        let queue=state.photoMusicQueue
        let index=queue.firstIndex(where:{$0.id==item?.id})
        let hasOther=item.map{song in queue.contains{ $0.id != song.id && $0.kind == .music }} ?? false
        let canPrevious=hasOther && ((index ?? 0)>0 || state.repeatMode == .all)
        let canNext=hasOther && (state.shuffle || state.repeatMode == .all || (index.map{$0+1<queue.count} ?? true))
        return HStack(spacing:2*scale){
            photoMusicMiniButton("backward.end.fill","Previous song",scale:scale,enabled:canPrevious){state.previousPhotoMusic()}
            photoMusicMiniButton(state.photoMusicPlaying ? "pause.fill":"play.fill",
                state.photoMusicPlaying ? "Pause music":"Play music",scale:scale,enabled:item != nil){state.togglePhotoMusic()}
            photoMusicMiniButton("forward.end.fill","Next song",scale:scale,enabled:canNext){state.nextPhotoMusic()}
        }.fixedSize(horizontal:true,vertical:false)
    }
    func photoMusicMiniButton(_ symbol:String,_ label:String,scale:CGFloat,enabled:Bool,action:@escaping()->Void)->some View{
        let title=I18n.text(label)
        return Button{wakePhotoControls();action()}label:{
            Image(systemName:symbol)
                .font(.system(size:12*scale,weight:.semibold))
                .foregroundStyle(Color.primary.opacity(enabled ? 1:0.28))
                .frame(width:24*scale,height:22*scale)
                .contentShape(Rectangle())
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
            .disabled(!enabled).help(title).accessibilityLabel(title)
    }
    var photoFullscreenToolbar:some View{
        let buttonScale=fullscreenToolbarScale(photo:true)
        return HStack(spacing:6){
            transportIcon("backward.end.fill","Previous"){wakePhotoControls();state.previous()}
            transportIcon(state.slideshowRunning ? "stop.fill":"play.fill",state.slideshowRunning ? "Stop slideshow":"Slideshow"){wakePhotoControls();slideshowAction()}
            transportIcon("forward.end.fill","Next"){wakePhotoControls();state.next()}
            if state.slideshowRunning{
                Text(photoPositionLabel).font(.caption.monospacedDigit()).lineLimit(1)
                transportIcon("rectangle.split.2x1","Pair portrait photos"){wakePhotoControls();slideshowPairPortraits.toggle()}.foregroundStyle(slideshowPairPortraits ? accent:Color.secondary)
            }
            Spacer(minLength:8)
            if let song=state.photoMusic{
                Text(state.songDisplay(song)).font(.caption).lineLimit(1)
                photoMusicMiniTransport(scale:buttonScale)
            }
            OMPMediaViewportReader(model:state.viewportState){shared in
                if !shared.transform.isDefault{transportIcon("arrow.counterclockwise","Reset view",action:resetMediaViewport)}
            }
            photoMusicMenu
            castButton(photos:true)
            tvShortcutButton
            sleepTimerButton(location:2)
            OMPWindowedVolumeControl(state:state,accent:accent,effectsEnabled:effectsEnabled,muteTitle:I18n.text("Mute"))
                .equatable().frame(width:OMPWindowedVolumeControl.preferredWidth(scale:buttonScale))
            transportIcon("arrow.down.right.and.arrow.up.left","Exit fullscreen",action:leavePhotoFullscreen)
        }.foregroundStyle(.white)
        .environment(\.colorScheme,.dark)
        .environment(\.ompTransportButtonScale,buttonScale)
        .padding(.horizontal,12).padding(.vertical,12*transportHeightPreference(true))
        .background(Color.black.opacity(0.78),in:RoundedRectangle(cornerRadius:14))
        .padding(.horizontal,24).padding(.bottom,20)
        .onHover{inside in photoControlsHover=inside;if inside{wakePhotoControls()}}
        .transition(.opacity.combined(with:.offset(y:8)))
    }
}
