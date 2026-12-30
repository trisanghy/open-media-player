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
    func playingPanel()->some View {
        GeometryReader{geo in
            OMPMusicPresentationReader{prefs,_ in
            let m=OMPMusicLayoutMetrics(size:geo.size,fullscreen:musicFullscreen,showCard:prefs.showLyrics,expandedLyrics:expandedLyrics,spectrumEnabled:prefs.spectrumEnabled && !prefs.benchmarkSpectrumSuppressed,spectrumStyle:prefs.spectrumStyle,controlsVisible:musicControlsVisible,controlScale:transportScale(geo.size,fullscreen:musicFullscreen),transportBase:transportBaseHeight(musicFullscreen),benchmarkRenderSuppressed:prefs.benchmarkSpectrumRenderSuppressed)
            OMPMusicPresentationLayout(state:state,songID:state.current?.id,playing:state.playing,metrics:m,reduceMotion:reduceMotion,refreshRate:spectrumRefreshRate){
                ZStack{
                    swipePage(musicSize:m.artSize,musicCompact:m.compact,musicActionScale:m.actionScale){
                        OMPMusicArtworkColumn(songID:state.current?.id,title:state.trackTitle.isEmpty ? (state.current?.name ?? I18n.text("Ready to play.")):state.trackTitle,artist:state.artist.isEmpty ? " ":state.artist,compact:m.compact,coverSize:m.artSize,actionScale:m.actionScale){
                            OMPInteractiveMusicArtwork(songID:state.current?.id,size:m.artSize,reduceMotion:reduceMotion,playback:toggleMusicCoverPlayback){cat in
                                musicArtwork(m.artSize,djCat:cat)
                            }
                                .contextMenu{if let item=state.current{songMenu(item)}}
                        } actions:{
                            trackActions.scaleEffect(m.actionScale).frame(height:40*m.actionScale)
                                .opacity(!musicFullscreen || musicControlsVisible ? 1:0)
                                .allowsHitTesting(!musicFullscreen || musicControlsVisible)
                                .accessibilityHidden(musicFullscreen && !musicControlsVisible)
                                .animation(reduceMotion ? nil:.easeInOut(duration:0.23),value:musicControlsVisible)
                                .onHover{inside in musicArtworkHover=inside;if inside{wakeMusicControls()}}
                        }
                    }.modifier(OMPMusicFlip(angle:showingTrackList ? 180:0,enabled:!reduceMotion,front:true))
                        .allowsHitTesting(!showingTrackList)
                    Group{
                        if showingTrackList || trackListFlipInFlight{trackListPanel}
                        else{Color.clear.accessibilityHidden(true)}
                    }.modifier(OMPMusicFlip(angle:showingTrackList ? 180:0,enabled:!reduceMotion,front:false))
                        .allowsHitTesting(showingTrackList)
                }.animation(reduceMotion ? nil:.timingCurve(0.32,0.05,0.25,1,duration:0.36),value:showingTrackList)
            } lyrics:{
                lyricsCard.opacity(reduceMotion ? 1:max(0,1-Double(abs(swipeFraction))*1.7))
                    .allowsHitTesting(abs(swipeFraction)<0.05)
            }
            .background(OMPViewportGestureProbe(enabled:trackpadGestures && !showingTrackList && !browsing,handle:{event,size,_ in
                let artworkWidth=m.artworkColumnWidth(for:size)
                return handleMusicSwipe(event,width:artworkWidth)
            },fullscreenFallback:musicFullscreen,fullscreenRegion:{size,anchor in
                guard canSwipePlayerFullscreen else{return false}
                // Use the current probe dimensions for the lyric split, not
                // the previous window's layout during a fullscreen resize.
                let lyricWidth=m.lyricWidth(for:size)
                if prefs.showLyrics && anchor.x+size.width/2 >= size.width-m.trailingInset-lyricWidth-16{return false}
                // The overlay is anchored to the bottom of this same viewport.
                // Exclude its actual band only while visible, instead of using
                // a global mouse-hover flag for gestures at unrelated points.
                if musicFullscreen && musicControlsVisible{
                    let scale=transportScale(size,fullscreen:true)
                    let width=max(1,min(size.width-36*scale,1120*scale))+36*scale
                    let height=(transportBaseHeight(true)+16)*scale
                    if abs(anchor.x)<=width/2 && anchor.y+size.height/2>=size.height-height{return false}
                }
                return true
            },fullscreenSwipe:swipePlayerFullscreen).allowsHitTesting(false))
            }
        }

    }

    func filterButton(_ key:String,_ label:String,_ glyph:String)->some View{
        Button{mediaFilter=key;clearMediaSelection()}label:{
            OMPLibraryFilterLabel(title:I18n.text(label),symbol:glyph,selected:mediaFilter==key,accent:accent).equatable()
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
    }
    func selectMediaSort(_ key:String,_ descending:Bool){
        mediaSort=key;mediaSortDescending=descending
        clearMediaSelection()
    }
    func mediaSortOption(_ key:String,_ descending:Bool)->some View{
        Button{selectMediaSort(key,descending)}label:{
            HStack{
                Text(I18n.text(key)+" · "+(key=="Name" ? (descending ? "Z–A":"A–Z"):(descending ? "↓":"↑")))
                if mediaSort==key && mediaSortDescending==descending{Image(systemName:"checkmark")}
            }
        }
    }
    var librarySortMenu:some View{
        Menu{
            Button{selectMediaSort("Recommended for you",false)}label:{HStack{Text(I18n.text("Recommended for you"));if mediaSort=="Recommended for you"{Image(systemName:"checkmark")}}}
            Button(I18n.text("Reset recommendation history")){state.resetLocalHabits();clearMediaSelection()}
            Divider()
            mediaSortOption("Name",false)
            mediaSortOption("Name",true)
            Divider()
            mediaSortOption("Date modified",true)
            mediaSortOption("Date modified",false)
            Divider()
            mediaSortOption("Size",true)
            mediaSortOption("Size",false)
            Divider()
            Button{libraryGroupByDate.toggle();clearMediaSelection()}label:{
                HStack{
                    Text(uiLanguage == "vi" ? "Hiển thị theo ngày":"Group by date")
                    if libraryGroupByDate{Image(systemName:"checkmark")}
                }
            }
        }label:{
            Image(systemName:"arrow.up.arrow.down").font(.system(size:16,weight:.medium))
                .frame(width:34,height:34).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(I18n.text("Sort by")).accessibilityLabel(I18n.text("Sort by"))
    }
    var libraryRefreshButton:some View{
        let scanning=state.scanning
        let title=I18n.viewTranslations(uiLanguage).text(scanning ? "Scanning library…":"Rescan")
        return Button{state.rescan()}label:{
            ZStack{
                if scanning{ProgressView().controlSize(.small)}
                else{Image(systemName:"arrow.clockwise").font(.system(size:16,weight:.medium))}
            }.frame(width:34,height:34).contentShape(Rectangle())
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).disabled(scanning)
            .help(title).accessibilityLabel(title)
    }
    var mediaToolbar:some View{
        VStack(alignment:.leading,spacing:7){
            HStack(spacing:6){
                OMPScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:6){
                        if section=="streams"{
                            Button{showStreamSources=true;playerHostWindow?.ompRaiseUtility("stream-sources")}label:{
                                OMPLibraryFilterLabel(title:I18n.text("Manage IPTV sources"),symbol:"list.bullet.rectangle",selected:showStreamSources,accent:accent).equatable()
                            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                        }else{
                            filterButton("all","All media","square.stack")
                            filterButton("video","Videos","film")
                            filterButton("music","Music","music.note")
                            filterButton("photos","Photos","photo")
                            Divider().frame(height:22)
                            Menu{
                                Button(I18n.text("All folders")){folderFilter="";clearMediaSelection()}
                                ForEach(state.folderPaths.filter{state.folderVisible($0)},id:\.self){path in
                                    Button(URL(fileURLWithPath:path).lastPathComponent){folderFilter=path;clearMediaSelection()}
                                }
                            }label:{
                                Label(I18n.text("Folders"),systemImage:"folder").font(.system(size:12,weight:.medium)).lineLimit(1)
                                    .foregroundStyle(Color.primary)
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Color.primary).fixedSize()
                                .padding(.horizontal,9).frame(height:34)
                                .background(!folderFilter.isEmpty ? accent.opacity(0.65):accent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                                .contentShape(RoundedRectangle(cornerRadius:9))
                            Button{showFolders=true;playerHostWindow?.ompRaiseUtility("folders")}label:{
                                OMPLibraryFilterLabel(title:I18n.text("Manage folders"),symbol:"folder.badge.gearshape",selected:showFolders,accent:accent).equatable()
                            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                        }
                    }
                }.frame(maxWidth:.infinity)
                Divider().frame(height:22)
                libraryRefreshButton
                librarySortMenu
                densityMenu
                Divider().frame(height:22)
                icon("square.grid.2x2","Grid view"){gridView=true}.foregroundStyle(gridView ? accent:Color.secondary)
                icon("list.bullet","List view"){gridView=false}.foregroundStyle(!gridView ? accent:Color.secondary)
            }
            if !folderFilter.isEmpty{
                HStack{Image(systemName:"folder");Text(folderFilter).lineLimit(1);Spacer();Button{folderFilter="";clearMediaSelection()}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}.font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    // Immutable shared presentation inputs: compute once per library layout,
    // not once for every cell SwiftUI materializes during scrolling or resizing.
    func mediaTile(_ item:MediaEntry,geometry:LibraryGridGeometry,style:LibraryCellStyle)->some View {
        let selected=style.selectedIDs.contains(item.id)
        let favorite=style.favoriteIDs.contains(item.id)
        let isSquareMedia=geometry.square && (item.kind == .photos || item.kind == .video)
        let eagerDetail=(style.dense || isSquareMedia) ? "":libraryCellDetail(item,streamTitle:style.streamTitle)
        let label=OMPLibraryCellLabel(item:item,title:state.mediaDisplay(item),detail:eagerDetail,accent:style.accent,online:style.online,revision:state.artworkRevision(item.id),thumbWidth:geometry.thumbWidth,thumbHeight:geometry.thumbHeight,grid:true,dense:style.dense,fixedGridLayout:OMPLibraryCellLayoutEngine.fixed && libraryLayoutDirection == .leftToRight,squareTile:geometry.square)
        return OMPLibraryGridTile(label:label,width:geometry.width,height:geometry.tileHeight,padding:geometry.padding,
            selected:selected,keyboardSelected:style.keyboardID==item.id,favorite:favorite,accent:style.accent,
            fill:selected ? style.selectedFill:style.normalFill,effectsEnabled:style.effects,favoriteTitle:style.favoriteTitle,
            anySelected:!style.selectedIDs.isEmpty,
            hoverDetail:(!style.dense && isSquareMedia) ? {libraryCellDetail(item,streamTitle:style.streamTitle)}:nil,
            onToggleSelect:{selectMedia(item)},
            dragURLs:{dragURLsForItem(item)},
            open:{handleLibraryItemClick(item)},toggleFavorite:{state.toggleFavorite(item)},menu:{AnyView(songMenu(item))})
    }
    func libraryCellDetail(_ item:MediaEntry,streamTitle:String)->String{
        item.kind == .streams ? (item.group ?? streamTitle):item.url.pathExtension.uppercased()+" • "+fileFacts.sizeLabel(mediaFileSize(item))
    }
    func browserRow(_ item:MediaEntry,style:LibraryCellStyle)->some View {
        let favorite=style.favoriteIDs.contains(item.id)
        let label=OMPLibraryCellLabel(item:item,title:state.mediaDisplay(item),detail:libraryCellDetail(item,streamTitle:style.streamTitle),accent:style.accent,online:style.online,revision:state.artworkRevision(item.id),thumbWidth:84*style.density,thumbHeight:48*style.density,grid:false,dense:false,fixedGridLayout:false)
        return OMPLibraryListCell(label:label,favorite:favorite,
            fill:style.selectedIDs.contains(item.id) || style.keyboardID==item.id ? style.selectedRowFill:style.panel,
            effectsEnabled:style.effects,favoriteTitle:style.favoriteTitle,
            dragURLs:{dragURLsForItem(item)},
            open:{handleLibraryItemClick(item)},toggleFavorite:{state.toggleFavorite(item)},menu:{AnyView(songMenu(item))})
    }
    // Resolve invariant IPTV/collection styling and source lookup once per
    // lazy roster, rather than for every materialized channel row.
    var managedRowStyle:ManagedRowStyle{
        let color=accent
        return ManagedRowStyle(accent:color,iconSize:max(28, min(44, 34 * CGFloat(safeFileDensity))),effects:effectsEnabled,
            normalFill:libraryCardFill(),selectedFill:libraryCardFill(selected:true),
            canMove:selectedSaved != nil || selectedSource != nil,currentID:state.current?.id,keyboardID:keyboardItemID)
    }
    func managedRow(_ item:MediaEntry,style:ManagedRowStyle)->some View{
        let playing=style.currentID==item.id
        let selected=playing || style.keyboardID==item.id
        return HStack(spacing:7){
            Button{managePlay(item)}label:{
                HStack(spacing:10){
                    if item.kind == .streams { OMPChannelLogoView(title: item.name, logoURL: item.logo, size: style.iconSize, accent: style.accent) } else { Image(systemName:item.kind.icon).foregroundStyle(style.accent).frame(width:style.iconSize,height:style.iconSize).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8)) }
                    VStack(alignment:.leading,spacing:3){
                        Text(state.mediaDisplay(item)).font(.system(size:13,weight:.medium)).lineLimit(1)
                        Text(item.group ?? (item.url.isFileURL ? item.url.deletingLastPathComponent().lastPathComponent:item.url.host ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                    Spacer(minLength:0)
                    if playing{Image(systemName:"speaker.wave.2.fill").foregroundStyle(style.accent)}
                }.contentShape(Rectangle())
            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:style.effects))
            icon(state.favorites.contains(item.id) ? "heart.fill":"heart","Favorites"){state.toggleFavorite(item)}
            if style.canMove{
                icon("chevron.up","Move up"){if let id=savedListID{state.moveSavedEntry(id,item,-1)}else{state.moveSourceEntry(sourceID,item,-1)}}
                icon("chevron.down","Move down"){if let id=savedListID{state.moveSavedEntry(id,item,1)}else{state.moveSourceEntry(sourceID,item,1)}}
            }
        }.padding(.horizontal,8).padding(.vertical,2)
        .background(selected ? style.selectedFill:style.normalFill,in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(style.accent.opacity(selected ? 0.60:0.15),lineWidth:1).allowsHitTesting(false))
        .contextMenu{
            songMenu(item,play:{managePlay(item)})
            if let id=savedListID{Button(I18n.text("Remove from saved playlist")){state.removeSavedEntry(id,item)}}
            else if selectedSource != nil{Button(I18n.text("Remove channel from source")){state.removeSourceEntry(sourceID,item)}}
        }.id(item.id)
    }
    var collectionRows:[OMPSavedPlaylist]{
        let prepared=LibraryTools.prepareSearch(query)
        let rows=state.savedPlaylists.filter{query.isEmpty || LibraryTools.matches($0.name,prepared) || $0.entries.contains{LibraryTools.matches(state.mediaDisplay($0),prepared)}}
        return collectionSort=="name" ? rows.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}:rows
    }
    var collectionManager:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                if selectedSaved != nil{Button{savedListID=nil;clearMediaSelection()}label:{Label(I18n.text("All collections"),systemImage:"chevron.left")}}
                Text(selectedSaved?.name ?? I18n.text("Playlists")).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button{beginListEditor("new")}label:{Label(I18n.text("New collection"),systemImage:"folder.badge.plus")}
            }
            if selectedSaved != nil{
                HStack{
                    Button(action:chooseSavedFiles){Label(I18n.text("Add files"),systemImage:"plus")}
                    icon("pencil","Rename playlist"){beginListEditor("rename")}
                    icon("trash","Remove collection"){confirmListDelete=true}
                    Spacer()
                    Text(I18n.text("{0} items",String(managementRows.count))).font(.caption).foregroundStyle(.secondary)
                    Button{if let first=managementRows.first{managePlay(first)}}label:{Label(I18n.text("Play"),systemImage:"play.fill")}.disabled(managementRows.isEmpty)
                }
                Divider()
                if managementRows.isEmpty{
                    VStack(spacing:10){Image(systemName:"folder").font(.largeTitle);Text(I18n.text("Add music, photos and videos to this collection.")).foregroundStyle(.secondary);Button(action:chooseSavedFiles){Text(I18n.text("Add files"))}}
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    ScrollViewReader{proxy in
                        OMPScrollView{
                            let style=managedRowStyle
                            LazyVStack(spacing:4){ForEach(managementRows){item in managedRow(item,style:style)}}
                        }
                        .background(libraryDensityGesture)
                        .onChange(of:keyboardItemID){id in if let id{proxy.scrollTo(id,anchor:.center)}}
                    }
                }
            }else{
                HStack{
                    OMPSidebarChoiceMenu(title:I18n.text("Sort by"),selection:$collectionSort,options:[("source",I18n.text("Created order")),("name",I18n.text("Name"))],accent:accent).frame(width:140)
                    Spacer()
                    Text(I18n.text("{0} collections",String(collectionRows.count))).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if collectionRows.isEmpty{
                    VStack(spacing:12){Image(systemName:"folder.badge.plus").font(.largeTitle).foregroundStyle(accent);Text(I18n.text("Create a collection for music, photos and videos.")).foregroundStyle(.secondary);Button(I18n.text("New collection")){beginListEditor("new")}}
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    OMPScrollView{
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:max(168,180*CGFloat(safeFileDensity))),spacing:12)],spacing:12){
                            ForEach(collectionRows){list in
                                Button{savedListID=list.id;sourceID="";clearMediaSelection()}label:{
                                    VStack(alignment:.leading,spacing:8){
                                        Image(systemName:"folder.fill").font(.system(size:30)).foregroundStyle(accent)
                                        Text(list.name).font(.headline).lineLimit(1)
                                        Text(I18n.text("{0} items",String(list.entries.filter{[.music,.video,.photos].contains($0.kind)}.count))).font(.caption).foregroundStyle(.secondary)
                                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(libraryCardFill(),in:RoundedRectangle(cornerRadius:10))
                                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(accent.opacity(0.15),lineWidth:1).allowsHitTesting(false)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .contextMenu{
                                    Button(I18n.text("Rename playlist")){savedListID=list.id;beginListEditor("rename")}
                                    Button(I18n.text("Remove collection"),role:.destructive){savedListID=list.id;confirmListDelete=true}
                                }
                            }
                        }.padding(2)
                    }.background(libraryDensityGesture)
                }
            }
        }.padding(14).frame(maxWidth:.infinity,maxHeight:.infinity)
        .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
    }
    var iptvFolderToolbar:some View{
        HStack(spacing:8){
            OMPSidebarChoiceMenu(title:I18n.text("Folder order"),selection:$iptvFolderSort,options:[("source",I18n.text("Source order")),("name",I18n.text("Name")),("custom",I18n.text("Custom order"))],accent:accent).frame(width:130).help(I18n.text("Folder order"))
            OMPSidebarChoiceMenu(title:I18n.text("Channel order"),selection:$iptvChannelSort,options:[("source",I18n.text("Source order")),("name","A–Z"),("name-desc","Z–A")],accent:accent).frame(width:115).help(I18n.text("Channel order"))
            icon("square.grid.2x2","Grid view"){iptvGrid=true}.foregroundStyle(iptvGrid ? accent:Color.secondary)
            icon("list.bullet","List view"){iptvGrid=false}.foregroundStyle(!iptvGrid ? accent:Color.secondary)
            Spacer(minLength:0)
            icon("chevron.down.circle","Expand all folders"){setExpandedGroups(Set(managementBaseGroups.map(\.id)))}
            icon("chevron.up.circle","Collapse all folders"){setExpandedGroups([])}
        }
    }
    func iptvGroupHeader(_ folder:OMPChannelFolder,expanded:Bool)->some View{
        HStack(spacing:8){
            Button{toggleGroup(folder.id)}label:{
                HStack(spacing:8){
                    Image(systemName:expanded ? "folder.fill":"folder").foregroundStyle(accent)
                    Text(groupName(folder.id)).font(.headline).lineLimit(1)
                    Text(String(folder.entries.count)).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            icon("chevron.up","Move up"){moveGroup(folder.id,-1)}
            icon("chevron.down","Move down"){moveGroup(folder.id,1)}
            Image(systemName:"line.3.horizontal").foregroundStyle(.secondary)
                .onDrag{NSItemProvider(object:("omp-iptv-folder:"+folder.id) as NSString)}
        }.padding(8).background(libraryCardFill(),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(accent.opacity(0.15),lineWidth:1).allowsHitTesting(false))
        .onDrop(of:[UTType.text],isTargeted:nil){providers in
            guard let provider=providers.first,provider.canLoadObject(ofClass:NSString.self) else{return false}
            let scope=folderScope
            _=provider.loadObject(ofClass:NSString.self){object,_ in
                guard let value=object as? String,value.hasPrefix("omp-iptv-folder:") else{return}
                let from=String(value.dropFirst("omp-iptv-folder:".count))
                DispatchQueue.main.async{if folderScope==scope{reorderGroup(from,folder.id)}}
            }
            return true
        }
    }
    var iptvFolderBrowser:some View{
        let openGroups=expandedGroups
        let forceOpen = !query.isEmpty || !channelGroup.isEmpty || channelFavorites
        let presentation=channelPresentation
        let grid=iptvGrid
        let list=grid ? []:fileFacts.rowsForChannels(key:presentation.key,folders:presentation.folders,open:openGroups,forceOpen:forceOpen)
        let style = managedRowStyle
        let gridMinimum = max(style.canMove ? 210 : 140, 215 * CGFloat(safeFileDensity))
        return ScrollViewReader{proxy in
            OMPScrollView{
                LazyVStack(alignment:.leading,spacing:6){
                    if grid{
                        ForEach(presentation.folders){folder in
                            let open=openGroups.contains(folder.id) || forceOpen
                            iptvGroupHeader(folder,expanded:open)
                            if open{
                                LazyVGrid(columns:[GridItem(.adaptive(minimum:gridMinimum),spacing:6)],spacing:6){ForEach(folder.entries){item in managedRow(item,style:style)}}
                                    .padding(.leading,12)
                            }
                        }
                    }else{
                        ForEach(list){row in
                            switch row{
                            case .header(let folder,let expanded):iptvGroupHeader(folder,expanded:expanded)
                            case .channel(let item):managedRow(item,style:style).padding(.leading,12)
                            }
                        }
                    }
                }.padding(.horizontal,6).padding(.vertical,6)
            }.onChange(of:keyboardItemID){id in
                if let id,let row=managementRows.first(where:{$0.id==id}){
                    let key=OMPChannelFolders.key(row)
                    if !expandedGroups.contains(key){var groups=expandedGroups;groups.insert(key);setExpandedGroups(groups)}
                    DispatchQueue.main.async{proxy.scrollTo(id,anchor:.center)}
                }
            }.transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
        }
    }
    var listManager:some View{
        // Count and empty-state checks share a single snapshot. User actions
        // still resolve the current rows on demand, not the previous render.
        let rows=managementRows
        let strings=I18n.viewTranslations(uiLanguage)
        return VStack(alignment:.leading,spacing:10){
            HStack{
                Text(strings.text(isIPTVManager ? "IPTV / Streams":"Playlists")).font(.title2.bold())
                Spacer()
                if state.importingStream{ProgressView().controlSize(.small)}
                if !isIPTVManager{Button{beginListEditor("new")}label:{Label(strings.text("New playlist"),systemImage:"plus")}}
                Button{showStreamSources=true;playerHostWindow?.ompRaiseUtility("stream-sources")}label:{Label(strings.text("Manage IPTV sources"),systemImage:"list.bullet.rectangle")}
                if isIPTVManager{
                    Menu{
                        Button(strings.text("Import M3U file")){state.chooseStreamFiles()}
                        Button(strings.text("Import playlist URL")){beginListEditor("url")}
                        Button(strings.text("Add URL")){beginListEditor("channel")}
                    }label:{Label(strings.text("Import playlist"),systemImage:"plus").ompSidebarMenuLabel(accent:accent)}.menuStyle(.borderlessButton).menuIndicator(.hidden).disabled(state.importingStream)
                }
            }
            OMPScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:8){
                    Menu{
                        Button(strings.text(isIPTVManager ? "All channels":"All saved playlists")){savedListID=nil;sourceID="";channelGroup="";iptvFolder=""}
                        if !isIPTVManager{
                            ForEach(state.savedPlaylists){list in Button(list.name){savedListID=list.id;sourceID="";channelGroup=""}}
                        }
                        if isIPTVManager{
                            ForEach(state.enabledStreamSources.filter{source in iptvFolder.isEmpty || OMPChannelFolders.containsFile(source.url,in:iptvFolder)}){source in
                                Button(source.name){savedListID=nil;sourceID=source.id;channelGroup=""}
                            }
                        }
                    }label:{Label(selectedSaved?.name ?? selectedSource?.name ?? strings.text(isIPTVManager ? "All channels":"All saved playlists"),systemImage:"list.bullet").lineLimit(1).ompSidebarMenuLabel(accent:accent)}.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:190)
                    if isIPTVManager{
                        Button{
                            iptvBrowsePath=iptvFolder;showIPTVFolders.toggle()
                        }label:{Label(iptvFolder.isEmpty ? strings.text("Folders"):URL(fileURLWithPath:iptvFolder).lastPathComponent,systemImage:"folder").lineLimit(1)}
                        .popover(isPresented:$showIPTVFolders,arrowEdge:.bottom){iptvFolderPicker.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)}
                    }
                    if !isIPTVManager || iptvAdvanced{
                    Button{beginListEditor("rename")}label:{Image(systemName:"pencil")}.help(strings.text("Rename playlist")).disabled(selectedSaved==nil && selectedSource==nil)
                    Button{if let source=selectedSource{state.refreshStreamSource(source)}}label:{Image(systemName:"arrow.clockwise")}.help(strings.text("Refresh source")).disabled(selectedSource==nil || state.importingStream)
                    Button{
                        if let source=selectedSource{state.removeStreamSource(source);sourceID=""}else{confirmListDelete=true}
                    }label:{Image(systemName:"trash")}.disabled((selectedSource==nil && selectedSaved==nil) || state.importingStream)
                    Divider().frame(height:22)
                    if !isIPTVManager{Button(action:chooseSavedFiles){Label(strings.text("Add files"),systemImage:"plus")}.disabled(selectedSaved==nil)}
                    Button{state.exportPlaylist(managementRows.map{item in var row=item;row.title=state.mediaDisplay(item);return row})}label:{Label(strings.text("Export M3U"),systemImage:"square.and.arrow.up")}.disabled(rows.isEmpty)
                    // IPTV sources remain separate from personal media collections.
                    }
                    if isIPTVManager{Button{iptvAdvanced.toggle()}label:{Image(systemName:iptvAdvanced ? "ellipsis.circle.fill":"ellipsis.circle")}.help(strings.text("Options"))}
                }
            }
            if isIPTVManager && !iptvFolder.isEmpty{
                HStack{
                    Image(systemName:"folder")
                    Text(iptvFolder).lineLimit(1)
                    Spacer()
                    Button{iptvFolder="";sourceID="";channelGroup=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)
                }.font(.caption).foregroundStyle(.secondary)
            }
            HStack{
                let groups=managementBaseGroups.map(\.id)
                OMPSidebarChoiceMenu(title:strings.text("Channel group"),selection:$channelGroup,options:[("",strings.text("All groups"))]+groups.map{($0,groupName($0))},accent:accent).frame(width:160)
                Button{channelFavorites.toggle()}label:{Label(strings.text("Favorites"),systemImage:channelFavorites ? "heart.fill":"heart")}.foregroundStyle(channelFavorites ? accent:Color.primary)
                Spacer()
                Text(strings.text("{0} items",String(rows.count))).font(.caption).foregroundStyle(.secondary)
                Button{if let first=managementRows.first{managePlay(first)}}label:{Label(strings.text("Play"),systemImage:"play.fill")}.disabled(rows.isEmpty)
            }
            if !isIPTVManager || iptvAdvanced{iptvFolderToolbar}
            if isIPTVManager && !state.streamImportMessage.isEmpty{Text(state.streamImportMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)}
            Divider()
            if rows.isEmpty{
                VStack(spacing:12){
                    Image(systemName:isIPTVManager ? "tv":"list.bullet.rectangle").font(.system(size:32)).foregroundStyle(.secondary)
                    Text(strings.text("No media found")).foregroundStyle(.secondary)
                    if isIPTVManager && (!sourceID.isEmpty || !iptvFolder.isEmpty || !channelGroup.isEmpty || channelFavorites || !query.isEmpty){
                        Button(strings.text("Clear filters")){sourceID="";iptvFolder="";channelGroup="";channelFavorites=false;query=""}
                    }
                    Button(strings.text("Import M3U file")){state.chooseStreamFiles()}.disabled(state.importingStream)
                    if !isIPTVManager{Button(strings.text("New playlist")){beginListEditor("new")}}
                    if isIPTVManager{Button(strings.text("Add URL")){beginListEditor("channel")}}
                    let found=fileFacts.libraryPlaylists(revision:state.libraryRevision){state.library.filter{$0.kind == .playlists && state.isVisibleInLibrary($0)}}
                    if !found.isEmpty{
                        Menu(strings.text("Import library playlist")){ForEach(found){item in Button(state.mediaDisplay(item)){state.add([item.url],playFirst:false);sourceID=item.url.absoluteString;savedListID=nil}}}
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                iptvFolderBrowser.background(libraryDensityGesture)
            }
        }.padding(14).frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:state.streamImportRevision){_ in if isIPTVManager{sourceID="";iptvFolder="";channelGroup="";channelFavorites=false;query=""}}
    }
    var listEditorSheet:some View{
        VStack(alignment:.leading,spacing:12){
            Text(I18n.text(listEditor=="url" ? "Import playlist URL":listEditor=="channel" ? "Add URL":listEditor=="rename" ? "Rename playlist":"New collection")).font(.headline)
            TextField(listEditor=="url" || listEditor=="channel" ? "https://…":I18n.text("Name"),text:$listName).textFieldStyle(OMPSoftTextFieldStyle())
            HStack{Button(I18n.text("Cancel")){showListEditor=false};Spacer();Button(I18n.text("Save")){
                let value=listName.trimmingCharacters(in:.whitespacesAndNewlines)
                switch listEditor{
                case "url","channel":state.addURL(value,playFirst:false,forcePlaylist:listEditor=="url")
                case "rename":if let id=savedListID{state.renameSavedPlaylist(id,value)}else if !sourceID.isEmpty{state.renameSource(sourceID,value)}
                case "save":let rows=managementRows;let id=state.createSavedPlaylist(value,entries:rows);changeSection("playlists");savedListID=id;sourceID=""
                case "new-item":if let item=newCollectionItem{state.createSavedPlaylist(value,entries:[item])};newCollectionItem=nil
                default:savedListID=state.createSavedPlaylist(value);sourceID=""
                }
                showListEditor=false
            }.buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(listName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
        }.padding(22).frame(width:440)
    }
    func timelineHeaderBar(_ group:OMPFileFacts.TimelineHeader,accent cardAccent:Color,selectedIDs:Set<String>)->some View{
        let allSelected = !group.entries.isEmpty && group.entries.allSatisfy{selectedIDs.contains($0.id)}
        return HStack(spacing:8){
            Button{toggleDayGroupSelection(TimelineDayGroup(day:group.day,title:group.title,entries:group.entries))}label:{
                ZStack{
                    Circle()
                        .fill(allSelected ? cardAccent : Color.clear)
                        .frame(width:18,height:18)
                    Circle()
                        .strokeBorder(allSelected ? cardAccent : Color.secondary.opacity(0.65),lineWidth:1.5)
                        .frame(width:18,height:18)
                    if allSelected{
                        Image(systemName:"checkmark")
                            .font(.system(size:9,weight:.bold))
                            .foregroundStyle(.white)
                    }
                }.frame(width:22,height:22).contentShape(Circle())
            }.buttonStyle(.plain)
            Text(group.title)
                .font(.system(size:13,weight:.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength:0)
            Text(uiLanguage == "vi" ? "• \(group.entries.count) mục" : "• \(group.entries.count) items")
                .font(.system(size:12))
                .foregroundStyle(.secondary)
        }
    }
    var homePanel:some View {
        let _=state.recordStartupElapsed("startup_library_panel_elapsed_ms")
        let rows=visible
        // Management rows bypass the visible-library cache. Capture the
        // key here, not later when GeometryReader executes its closure.
        let capturedGridKey=(section=="playlists" || section=="streams") ? nil:fileFacts.visibleKey
        let grid=gridView
        let nativeFixedGrid=OMPLibraryGridEngine.nativeFixed && libraryLayoutDirection == .leftToRight
        let virtualGrid=grid && nativeFixedGrid && OMPLibraryGridEngine.viewportEnabled && rows.count>=64
        let scrollKey=libraryScrollKey
        // One language and theme snapshot per roster update. In particular,
        // constructing the two card fills must not reread AppStorage for
        // panel/accent or create different color values for identical inputs.
        let strings=I18n.viewTranslations(uiLanguage)
        let emptyTitle=strings.text("No media found")
        let palette=OMPMusicPalette(theme:theme)
        let cardAccent=palette.accent,cardPanel=Color.primary.opacity(0.065)
        let style=LibraryCellStyle(density:CGFloat(safeFileDensity),accent:cardAccent,panel:cardPanel,
            online:state.onlineMetadata,effects:effectsEnabled,favoriteTitle:strings.text("Favorites"),
            streamTitle:strings.text("IPTV / Streams"),selectedIDs:selectedMedia,
            favoriteIDs:state.favorites,keyboardID:keyboardItemID,
            normalFill:LinearGradient(colors:[cardPanel,Color.primary.opacity(0.035)],startPoint:.top,endPoint:.bottomTrailing),
            selectedFill:LinearGradient(colors:[Color.primary.opacity(0.12),Color.primary.opacity(0.075)],startPoint:.top,endPoint:.bottomTrailing),
            selectedRowFill:cardAccent.opacity(0.2))
        return VStack(spacing:10){
            mediaToolbar
            if selectedMedia.count >= 2{
                HStack(spacing:10){
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(cardAccent)
                    Text(uiLanguage == "vi" ? "\(selectedMedia.count) mục đã chọn" : "\(selectedMedia.count) items selected")
                        .font(.system(size:12,weight:.medium))
                    Spacer(minLength:0)
                    Button(uiLanguage == "vi" ? "Bỏ chọn" : "Clear"){clearMediaSelection()}
                        .buttonStyle(.plain)
                        .font(.system(size:12,weight:.medium))
                        .padding(.horizontal,10).padding(.vertical,4)
                        .background(cardAccent.opacity(0.16),in:RoundedRectangle(cornerRadius:7))
                }
                .padding(.horizontal,12).padding(.vertical,6)
                .background(cardPanel,in:RoundedRectangle(cornerRadius:9))
            }
            GeometryReader{geo in
            let available=grid ? max(1,geo.size.width-32):1
            let gap:CGFloat=style.ultraDense ? 2:(style.dense ? 4:10)
            let columns=grid ? max(1,Int((available+gap)/(158*style.density))):1
            let width=max(1,floor((available-CGFloat(columns-1)*gap)/CGFloat(columns)))
            let cellGeometry=LibraryGridGeometry(width:width,dense:style.dense,square:true)
            let timelineEligible = grid && libraryGroupByDate && section != "streams" && !rows.isEmpty && rows.contains(where:{$0.url.isFileURL})
            let timelineLayout:(OMPFileFacts.TimelineLayout)?=timelineEligible ? fileFacts.layoutForTimeline(rows,key:capturedGridKey,columns:columns,tileHeight:cellGeometry.tileHeight,gap:gap,language:uiLanguage){entries in
                timelineDayGroups(entries).map{(day:$0.day,title:$0.title,entries:$0.entries)}
            }:nil
            let useTimeline = !(timelineLayout?.rows.isEmpty ?? true)
            let recycledTimeline = useTimeline && nativeFixedGrid && OMPLibraryGridEngine.recycledEnabled
            let gridRows=(grid && !useTimeline && (!nativeFixedGrid || virtualGrid)) ? fileFacts.rowsForGrid(rows,key:capturedGridKey,columns:columns):[]
            let rowWidth=CGFloat(columns)*width+CGFloat(columns-1)*gap
            ScrollViewReader{proxy in
                OMPScrollView{
                    let _=state.recordStartupElapsed("startup_library_roster_elapsed_ms")
                    // List items retain their original identity. Grid rows have
                    // their own stable scroll target; each cell retains MediaEntry.id.
                    if let tLayout=timelineLayout,recycledTimeline{
                        OMPRecycledTimelineGrid(layout:tLayout,contextKey:scrollKey+"|tl",
                            keyboardRow:keyboardItemID.flatMap{tLayout.entryRowIndex[$0]},
                            tileWidth:width,tileHeight:cellGeometry.tileHeight,rowWidth:rowWidth,gap:gap,
                            dragURLsForItem:{dragURLsForItem($0)},
                            onEmptyClick:{if !selectedMedia.isEmpty{clearMediaSelection()}},fastCALayerMode:style.dense,selectedIDs:style.selectedIDs,accentCGColor:NSColor(cardAccent).cgColor,onOpenItem:{handleLibraryItemClick($0)},onToggleSelectItem:{selectMedia($0)},
                            headerView:{hdr in timelineHeaderBar(hdr,accent:cardAccent,selectedIDs:style.selectedIDs)},
                            tileView:{item in mediaTile(item,geometry:cellGeometry,style:style)})
                            .frame(width:rowWidth,height:tLayout.totalHeight)
                            .frame(maxWidth:.infinity).padding(.horizontal,12).padding(.vertical,8)
                    }else if let tLayout=timelineLayout,useTimeline{
                        LazyVStack(alignment:.leading,spacing:gap){
                            ForEach(tLayout.rows){tRow in
                                switch tRow{
                                case .header(let group):
                                    timelineHeaderBar(group,accent:cardAccent,selectedIDs:style.selectedIDs)
                                        .padding(.top,6).padding(.bottom,2)
                                        .frame(width:rowWidth,alignment:.leading)
                                case .tiles(let row):
                                    if #available(macOS 13.0,*),libraryLayoutDirection == .leftToRight{
                                        OMPFixedLibraryGridRowLayout(tileWidth:width,tileHeight:cellGeometry.tileHeight,rowWidth:rowWidth,spacing:gap){
                                            ForEach(row.entries){item in mediaTile(item,geometry:cellGeometry,style:style)}
                                        }
                                    }else{
                                        HStack(spacing:gap){
                                            ForEach(row.entries){item in mediaTile(item,geometry:cellGeometry,style:style)}
                                        }.frame(width:rowWidth,height:cellGeometry.tileHeight,alignment:.leading)
                                    }
                                }
                            }
                        }.frame(maxWidth:.infinity).padding(.horizontal,12).padding(.vertical,8)
                    }else if virtualGrid && OMPLibraryGridEngine.recycledEnabled{
                        OMPRecycledGrid(rows:gridRows,contextKey:scrollKey,
                            keyboardRow:keyboardItemID.flatMap{id in rows.firstIndex(where:{$0.id==id}).map{$0/columns}},
                            tileWidth:width,tileHeight:cellGeometry.tileHeight,rowWidth:rowWidth,gap:gap,viewportHeight:geo.size.height,
                            dragURLsForItem:{dragURLsForItem($0)},
                            onEmptyClick:{if !selectedMedia.isEmpty{clearMediaSelection()}}){item in
                            mediaTile(item,geometry:cellGeometry,style:style)
                        }.frame(width:rowWidth,height:max(0,CGFloat(gridRows.count)*(cellGeometry.tileHeight+gap)-gap))
                            .frame(maxWidth:.infinity).padding(.horizontal,12).padding(.vertical,8)
                    }else if virtualGrid{
                        OMPViewportGrid(rows:gridRows,contextKey:scrollKey,
                            keyboardRow:keyboardItemID.flatMap{id in rows.firstIndex(where:{$0.id==id}).map{$0/columns}},
                            tileWidth:width,tileHeight:cellGeometry.tileHeight,rowWidth:rowWidth,gap:gap,viewportHeight:geo.size.height){item in
                            mediaTile(item,geometry:cellGeometry,style:style)
                        }.padding(.horizontal,12).padding(.vertical,8)
                    }else if grid && nativeFixedGrid{
                        // A single lazy collection retains per-item identity,
                        // fixed tile dimensions, spacing and native scrolling.
                        LazyVGrid(columns:Array(repeating:GridItem(.fixed(width),spacing:gap,alignment:.topLeading),count:columns),
                                  alignment:.leading,spacing:gap){
                            ForEach(rows){item in mediaTile(item,geometry:cellGeometry,style:style)}
                        }.frame(maxWidth:.infinity).padding(.horizontal,12).padding(.vertical,8)
                    }else if grid{
                        LazyVStack(spacing:gap){
                            ForEach(gridRows){row in
                                if #available(macOS 13.0,*),libraryLayoutDirection == .leftToRight{
                                    OMPFixedLibraryGridRowLayout(tileWidth:width,tileHeight:cellGeometry.tileHeight,rowWidth:rowWidth,spacing:gap){
                                        ForEach(row.entries){item in mediaTile(item,geometry:cellGeometry,style:style)}
                                    }
                                }else{
                                    HStack(spacing:gap){
                                        ForEach(row.entries){item in mediaTile(item,geometry:cellGeometry,style:style)}
                                    }.frame(width:rowWidth,height:cellGeometry.tileHeight,alignment:.leading)
                                }
                            }
                        }.frame(maxWidth:.infinity).padding(.horizontal,12).padding(.vertical,8)
                    }else{LazyVStack(spacing:style.dense ? 2:5){ForEach(rows){item in browserRow(item,style:style)}}.padding(.horizontal,12).padding(.vertical,8)}
                    if rows.isEmpty{Text(emptyTitle).foregroundStyle(.secondary).padding(30)}
                    Color.clear.frame(height:0)
                        .background(OMPLibraryScrollMemory(key:scrollKey,ready:!rows.isEmpty).frame(width:0,height:0).allowsHitTesting(false))
                }
                .onChange(of:keyboardItemID){id in
                    guard let id,!recycledTimeline,(!virtualGrid || useTimeline) else{return}
                    let target:String
                    if let tLayout=timelineLayout,useTimeline{
                        if let rIdx=tLayout.entryRowIndex[id],rIdx<tLayout.rows.count{target=tLayout.rows[rIdx].id}
                        else{target=id}
                    }else if grid && !nativeFixedGrid,let index=rows.firstIndex(where:{$0.id==id}){
                        target=OMPLibraryGridRow.identity(rows[(index/columns)*columns])
                    }else{target=id}
                    var tx=Transaction(animation:nil);tx.disablesAnimations=true
                    withTransaction(tx){proxy.scrollTo(target,anchor:.center)}
                }
                .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
            // The scroll memory probe handles context changes and restoration.
            // Keep the native scroll view mounted across library tab/filter
            // changes so SwiftUI can reuse rows with the same stable IDs.
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
                .background(libraryDensityGesture)
            }.frame(maxHeight:.infinity)
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

private extension View{
    func ompSidebarMenuLabel(accent:Color)->some View{
        HStack(spacing:6){
            self
            Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal,8).frame(minHeight:30)
        .foregroundStyle(Color.primary)
        .background(accent.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
        .contentShape(RoundedRectangle(cornerRadius:8))
    }
}
private struct OMPSidebarChoiceMenu:View{
    let title:String
    @Binding var selection:String
    let options:[(String,String)]
    let accent:Color
    private var selectedTitle:String{options.first(where:{$0.0==selection})?.1 ?? title}
    var body:some View{
        Menu{
            ForEach(options.indices,id:\.self){index in
                Button{selection=options[index].0}label:{
                    if selection==options[index].0{Label(options[index].1,systemImage:"checkmark")}
                    else{Text(options[index].1)}
                }
            }
        }label:{
            Text(selectedTitle).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                .ompSidebarMenuLabel(accent:accent)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .accessibilityLabel(title).accessibilityValue(selectedTitle)
    }
}
