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
    var lyricTypographyPanel:some View{lyricTypographyControls(standalone:true)}
    func lyricTypographyControls(standalone:Bool)->some View{
        let preview=OMPLyricTypography(size:editingLyricFontSize,spacing:editingLyricSpacing,bold:lyricBold,centered:lyricCentered,family:lyricFontFamily)
        return VStack(alignment:.leading,spacing:13){
            Text(I18n.text("Lyrics typography")).font(.headline)
            Picker(uiLanguage=="vi" ? "Màn hình áp dụng":"Apply to",selection:$editFullscreenLyricSize){
                Text(I18n.text("Window")).tag(false)
                Text(I18n.text("Fullscreen / TV")).tag(true)
            }.pickerStyle(.segmented)
            Picker(I18n.text("Font style"),selection:$lyricFontFamily){
                Text(I18n.text("System font")).tag("system")
                Text(I18n.text("Serif font")).tag("serif")
                Text(I18n.text("Rounded font")).tag("rounded")
                Text(I18n.text("Monospaced font")).tag("mono")
            }
            HStack{Text(I18n.text("Font size"));Slider(value:Binding(get:{editingLyricFontSize},set:{setEditingLyricFontSize($0)}),in:12...100,step:1);Text(String(Int(editingLyricFontSize))).monospacedDigit().frame(width:38,height:26).background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:6))}
            HStack{Text(I18n.text("Line spacing"));Slider(value:Binding(get:{editingLyricSpacing},set:{setEditingLyricSpacing($0)}),in:0...50,step:1);Text(String(Int(editingLyricSpacing))).monospacedDigit().frame(width:30)}
            HStack(spacing:24){
                Toggle(I18n.text("Bold lyrics"),isOn:$lyricBold)
                Toggle(I18n.text("Center lyrics"),isOn:$lyricCentered)
            }
            Label(I18n.text("Lyrics preview"),systemImage:"eye").font(.headline)
            OMPScrollView(.vertical){
                Text(I18n.text("Lyrics preview")+"\n"+I18n.text("Lyrics preview"))
                    .font(preview.font).lineSpacing(CGFloat(preview.spacing))
                    .multilineTextAlignment(preview.textAlignment)
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:preview.alignment)
                    .padding(10)
            }.frame(height:150) // Stable sheet geometry during continuous slider edits.
                .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            HStack{Button(I18n.text("Reset typography")){setEditingLyricFontSize(16);setEditingLyricSpacing(9)};Spacer();if standalone{Button(I18n.text("Done")){showLyricTypography=false}.buttonStyle(OMPSidebarActionStyle(prominent:true))}}
        }.padding(standalone ? 20:0).frame(width:standalone ? 340:nil)
            .onAppear{editFullscreenLyricSize=musicFullscreen}
    }
    var editingSong:MediaEntry?{get{songEditorState.editingSong} nonmutating set{songEditorState.editingSong=newValue}}
    var manualTitle:String{get{songEditorState.manualTitle} nonmutating set{songEditorState.manualTitle=newValue}}
    var manualArtist:String{get{songEditorState.manualArtist} nonmutating set{songEditorState.manualArtist=newValue}}
    var lyricResults:[OMPManualLyric]{get{songEditorState.lyricResults} nonmutating set{songEditorState.lyricResults=newValue}}
    var lyricSearching:Bool{get{songEditorState.lyricSearching} nonmutating set{songEditorState.lyricSearching=newValue}}
    var lyricSearchMessage:String{get{songEditorState.lyricSearchMessage} nonmutating set{songEditorState.lyricSearchMessage=newValue}}
    var lyricSelectedID:String?{get{songEditorState.lyricSelectedID} nonmutating set{songEditorState.lyricSelectedID=newValue}}
    var lyricUseTiming:Bool{get{songEditorState.lyricUseTiming} nonmutating set{songEditorState.lyricUseTiming=newValue}}
    var manualLyricTask:Task<Void,Never>?{get{songEditorState.manualLyricTask} nonmutating set{songEditorState.manualLyricTask=newValue}}
    var importedLyricText:String{get{songEditorState.importedLyricText} nonmutating set{songEditorState.importedLyricText=newValue}}
    var importedLyricMessage:String{get{songEditorState.importedLyricMessage} nonmutating set{songEditorState.importedLyricMessage=newValue}}
    var sharingLyrics:Bool{get{songEditorState.sharingLyrics} nonmutating set{songEditorState.sharingLyrics=newValue}}
    var copiedLyricPrompt:Bool{get{songEditorState.copiedLyricPrompt} nonmutating set{songEditorState.copiedLyricPrompt=newValue}}
    var lightLyricsBusy:Bool{get{songEditorState.lightLyricsBusy} nonmutating set{songEditorState.lightLyricsBusy=newValue}}
    var lyricQuery:String{get{songEditorState.lyricQuery} nonmutating set{songEditorState.lyricQuery=newValue}}
    var coverQuery:String{get{songEditorState.coverQuery} nonmutating set{songEditorState.coverQuery=newValue}}
    var coverResults:[OMPManualCover]{get{songEditorState.coverResults} nonmutating set{songEditorState.coverResults=newValue}}
    var coverTask:Task<Void,Never>?{get{songEditorState.coverTask} nonmutating set{songEditorState.coverTask=newValue}}
    var coverBusy:Bool{get{songEditorState.coverBusy} nonmutating set{songEditorState.coverBusy=newValue}}
    var coverMessage:String{get{songEditorState.coverMessage} nonmutating set{songEditorState.coverMessage=newValue}}
    var editorTab:String{get{songEditorState.editorTab} nonmutating set{songEditorState.editorTab=newValue}}
    var editorCover:NSImage?{get{songEditorState.editorCover} nonmutating set{songEditorState.editorCover=newValue}}
    var activeArtworkTint:OMPArtworkTint?{albumArtworkBackground && state.current?.kind == .music ? artworkTint:nil}
    var activePalette:OMPMusicPalette{OMPMusicPalette(theme:theme,artwork:activeArtworkTint)}
    var accent:Color{activePalette.accent}
    var panel:Color{activePalette.panel}
    var dark:Color{activePalette.dark}
    var themeScheme:ColorScheme{theme == "Light Minimal" ? .light:.dark}
    // The root owns the shared background; library routes must not cover it.
    func libraryCardFill(selected:Bool=false)->LinearGradient{
        LinearGradient(colors:[Color.primary.opacity(selected ? 0.12:0.065),Color.primary.opacity(selected ? 0.075:0.035)],startPoint:.top,endPoint:.bottomTrailing)
    }
    // Share the exact deduplicated, visibility-filtered base with the sidebar.
    func visibleBaseLibrary(revision:UInt64,filter:String)->[MediaEntry]{
        fileFacts.baseLibrary(revision:revision,filter:filter,
            build:{state.library+state.items+state.enabledStreamSources.flatMap{$0.entries}},
            allows:{state.isVisibleInLibrary($0)})
    }
    func unconstrainedSpecialLibrary(_ selectedSection:String)->[MediaEntry]{
        fileFacts.specialLibrary(section:selectedSection,revision:state.libraryRevision,
            history:selectedSection=="recent" ? state.historyRevision:0,filter:mediaFilter,
            build:{
                if selectedSection=="recent"{return state.history.filter{!$0.url.ompIsAndroidStream || OMPAndroidActiveSources.isAvailable($0.url)}}
                return (state.library+state.items).filter{state.favorites.contains($0.id)}
            },allows:{state.isVisibleInLibrary($0)})
    }
    var visible: [MediaEntry] {
        let recommended=mediaSort=="Recommended for you"
        // Only queue membership, live song metadata and personalized ranking
        // depend on the current item. Keep other library tabs reusable.
        let music=state.current?.kind == .music && (recommended || mediaFilter=="all" || mediaFilter=="music")
        let key=OMPVisibleLibraryKey(revision:state.libraryRevision,
            historyRevision:section=="recent" ? state.historyRevision:0,
            recommendationRevision:recommended ? state.recommendationRevision:0,
            section:section,currentID:(section=="queue" || recommended || music) ? state.current?.id:nil,
            title:music ? state.trackTitle:"",artist:music ? state.artist:"",
            mediaFilter:mediaFilter,folderFilter:folderFilter,query:query,sort:mediaSort,descending:mediaSortDescending)
        if key==fileFacts.visibleKey{return fileFacts.visible}
        if let cached=fileFacts.cachedView(key){fileFacts.visibleKey=key;fileFacts.visible=cached;return cached}
        let started=ProcessInfo.processInfo.systemUptime
        let entries:[MediaEntry]
        let basePrepared:Bool
        switch section {
        case "queue" where state.current != nil:entries=state.nowPlayingEntries;basePrepared=false
        case "recent" where query.isEmpty && folderFilter.isEmpty,
             "favorites" where query.isEmpty && folderFilter.isEmpty:
            entries=unconstrainedSpecialLibrary(section);basePrepared=true
        case "recent":entries=state.history.filter{!$0.url.ompIsAndroidStream || OMPAndroidActiveSources.isAvailable($0.url)};basePrepared=false
        case "favorites":entries=(state.library+state.items).filter{state.favorites.contains($0.id)};basePrepared=false
        case "playlists","streams":return managementRows
        case "devices":
            if case .mtp = deviceStorage.browseTarget{return deviceStorage.currentAndroidMediaEntries()}
            return deviceStorage.fsMedia
        default:
            // An unfiltered Name-sorted Home snapshot is also a correctly
            // ordered source for its individual media kinds: filtering a
            // total order preserves the same localized comparison and ID
            // tie-break. Reuse it only with an exact revision, live music
            // metadata and sort direction match. Search, folder filtering,
            // history, favorites and other sort modes retain their own path.
            if mediaSort=="Name",query.isEmpty,folderFilter.isEmpty,
               section != "home" || mediaFilter != "all"{
                let homeMusic=state.current?.kind == .music
                let homeKey=OMPVisibleLibraryKey(revision:key.revision,historyRevision:0,recommendationRevision:0,
                    section:"home",currentID:homeMusic ? state.current?.id:nil,
                    title:homeMusic ? state.trackTitle:"",artist:homeMusic ? state.artist:"",
                    mediaFilter:"all",folderFilter:"",query:"",sort:"Name",descending:mediaSortDescending)
                if let home=fileFacts.cachedView(homeKey){
                    let rows=mediaFilter=="all" ? home:home.filter{$0.kind.rawValue==mediaFilter}
                    fileFacts.visibleKey=key;fileFacts.visible=rows;fileFacts.rememberView(key,rows)
                    return rows
                }
            }
            let baseStarted=ProcessInfo.processInfo.systemUptime
            entries=visibleBaseLibrary(revision:key.revision,filter:key.mediaFilter)
            OMPLibraryRegionPhases.record("roster:base",(ProcessInfo.processInfo.systemUptime-baseStarted)*1000)
            basePrepared=true
        }
        let filter=mediaFilter,search=query
        let preparedSearch=LibraryTools.prepareSearch(search)
        let folderPrefix=folderFilter.isEmpty ? nil:(folderFilter.hasSuffix("/") ? folderFilter:folderFilter+"/")
        var seen=Set<String>(), ranks=[String:Int](), names=[String:String]()
        // The base snapshot already applies deduplication, kind and visibility.
        // With no folder or search constraint the predicate accepts every
        // row, so keep the existing array rather than allocate a full copy.
        var filtered=basePrepared && folderPrefix==nil && search.isEmpty ? entries : entries.filter{item in
            if !basePrepared{
                guard seen.insert(item.id).inserted && (filter=="all" || item.kind.rawValue==filter) && state.isVisibleInLibrary(item) else{return false}
            }
            if let folderPrefix{
                guard item.url.isFileURL,item.url.standardizedFileURL.path.hasPrefix(folderPrefix) else{return false}
            }
            if search.isEmpty || LibraryTools.rustBatchEnabled{return true}
            let name=state.mediaDisplay(item)
            let dir=fileFacts.directoryPath(for:item,revision:key.revision)
            let searchText=item.name+" "+name+" "+(item.kind == .music ? state.songArtist(item):"")+" "+(item.group ?? "")+" "+dir
            let rank=LibraryTools.rustIndexEnabled ? fileFacts.normalizedSearchIndex.rank(searchText,preparedSearch,useRust:LibraryTools.rustSearchEnabled):LibraryTools.matchRank(searchText,preparedSearch)
            guard let rank else{return false}
            ranks[item.id]=rank;names[item.id]=name;return true
        }
        if !search.isEmpty && LibraryTools.rustBatchEnabled{
            var matches=[MediaEntry]();matches.reserveCapacity(filtered.count)
            for start in stride(from:0,to:filtered.count,by:256){
                let chunk=filtered[start..<min(start+256,filtered.count)]
                let labels=chunk.map{state.mediaDisplay($0)}
                let texts=zip(chunk,labels).map{item,name in
                    let dir=fileFacts.directoryPath(for:item,revision:key.revision)
                    return item.name+" "+name+" "+(item.kind == .music ? state.songArtist(item):"")+" "+(item.group ?? "")+" "+dir
                }
                let scores=LibraryTools.batchRanks(texts,preparedSearch)
                for (i,item) in chunk.enumerated(){
                    if let rank=scores[i]{ranks[item.id]=rank;names[item.id]=labels[i];matches.append(item)}
                }
            }
            filtered=matches
        }
        // Nested diagnostic phases: included in sidebar/library construction,
        // not additional time. roster:base is itself part of roster:filter.
        // Only record actual uncached visible-roster builds.
        let sortStarted=ProcessInfo.processInfo.systemUptime
        OMPLibraryRegionPhases.record("roster:filter",(sortStarted-started)*1000)
        // Sort preferences are invariant for this snapshot. Read once, not
        // from the SwiftUI navigation property wrapper for each comparison.
        let sort=key.sort,descending=key.descending
        let recommendation=sort=="Recommended for you" ? state.recommendationScores(filtered):[:]
        // Search already resolved each matched title; reuse it for sorting.
        if search.isEmpty && sort != "Name"{names=Dictionary(uniqueKeysWithValues:filtered.map{($0.id,state.mediaDisplay($0))})}
        let dates=sort=="Date modified" ? Dictionary(uniqueKeysWithValues:filtered.map{($0.id,mediaFileDate($0))}):[:]
        let sizes=sort=="Size" ? Dictionary(uniqueKeysWithValues:filtered.map{($0.id,mediaFileSize($0))}):[:]
        let sorted:[MediaEntry]
        if sort=="Name"{
            // The sidebar count can initiate a complete visible-roster rebuild.
            // Resolve rank/title once per row rather than hashing IDs on every
            // sort comparison. Keep live title resolution and the exact order.
            sorted=filtered.map{item in
                // Without a query there are no ranks, and the decorated row
                // can resolve the title directly instead of building a second map.
                (entry:item,rank:search.isEmpty ? 0:(ranks[item.id] ?? 0),name:search.isEmpty ? state.mediaDisplay(item):(names[item.id] ?? item.name))
            }.sorted{a,b in
                if a.rank != b.rank{return a.rank<b.rank}
                let order=a.name.localizedStandardCompare(b.name)
                if order == .orderedSame{return a.entry.id<b.entry.id}
                return descending ? order == .orderedDescending:order == .orderedAscending
            }.map{$0.entry}
        }else{
            sorted=filtered.sorted{a,b in
                let ar=ranks[a.id] ?? 0,br=ranks[b.id] ?? 0
                if ar != br{return ar<br}
                if sort=="Recommended for you"{
                    let lhs=recommendation[a.id] ?? 0,rhs=recommendation[b.id] ?? 0
                    if lhs != rhs{return lhs>rhs}
                }else if sort=="Date modified"{
                    let lhs=dates[a.id] ?? .distantPast,rhs=dates[b.id] ?? .distantPast
                    if lhs != rhs{return descending ? lhs>rhs:lhs<rhs}
                }else if sort=="Size"{
                    let lhs=sizes[a.id] ?? 0,rhs=sizes[b.id] ?? 0
                    if lhs != rhs{return descending ? lhs>rhs:lhs<rhs}
                }
                let order=(names[a.id] ?? a.name).localizedStandardCompare(names[b.id] ?? b.name)
                if order == .orderedSame{return a.id<b.id}
                return descending && sort=="Name" ? order == .orderedDescending:order == .orderedAscending
            }
        }
        OMPLibraryRegionPhases.record("roster:sort",(ProcessInfo.processInfo.systemUptime-sortStarted)*1000)
        fileFacts.visibleKey=key;fileFacts.visible=sorted;fileFacts.rememberView(key,sorted)
        state.debugEvent("library filter section="+section+" rows="+String(sorted.count)+" ms="+String(Int((ProcessInfo.processInfo.systemUptime-started)*1000)))
        return sorted
    }
    func mediaFileSize(_ item:MediaEntry)->Int64 {
        guard item.url.isFileURL else{return 0}
        if let indexed=state.indexedFacts[item.id]{return indexed.size}
        if let cached=fileFacts.sizes[item.id]{return cached}
        let size=Int64((try? item.url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        if fileFacts.sizes.count>=16384{fileFacts.sizes.removeAll(keepingCapacity:true)}
        fileFacts.sizes[item.id]=size;return size
    }
    func mediaFileDate(_ item:MediaEntry)->Date {
        guard item.url.isFileURL else{return .distantPast}
        if let indexed=state.indexedFacts[item.id]{return indexed.modified}
        if let cached=fileFacts.dates[item.id]{return cached}
        let date=(try? item.url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if fileFacts.dates.count>=16384{fileFacts.dates.removeAll(keepingCapacity:true)}
        fileFacts.dates[item.id]=date;return date
    }
    func rememberLibraryReturn(){
        guard browsing else{return}
        libraryReturnContext=LibraryReturnContext(section:section,mediaFilter:mediaFilter,folderFilter:folderFilter,query:query,grid:gridView,sort:mediaSort,descending:mediaSortDescending,savedListID:savedListID,sourceID:sourceID,channelGroup:channelGroup,iptvFolder:iptvFolder,channelFavorites:channelFavorites)
    }
    func returnToLibrary(){
        cancelMediaSwipe()
        showingTrackList=false
        if state.slideshowRunning{state.stopSlideshow()}
        clearMediaSelection()
        // Restore navigation atomically without a global animation. Only the
        // player/library boundary owns the same reversible fade as file open.
        // Disabling animations in this transaction used to suppress the fade
        // on a downward swipe (and Escape/Show media list).
        if let previous=libraryReturnContext{
            setLibraryRoute(OMPLibraryRoute(section:previous.section,mediaFilter:previous.mediaFilter,
                folderFilter:previous.folderFilter,expandedPlayer:false))
            gridView=previous.grid;mediaSort=previous.sort;mediaSortDescending=previous.descending
            savedListID=previous.savedListID;sourceID=previous.sourceID;channelGroup=previous.channelGroup
            iptvFolder=previous.iptvFolder;channelFavorites=previous.channelFavorites
            if query != previous.query{restoredReturnQuery=previous.query;query=previous.query}
        }else if let item=state.current{
            changeSection(item.kind.rawValue)
        }else{changeSection("home")}
        expandedPlayer=false
    }
    struct TimelineDayGroup:Identifiable{
        let day:Date
        let title:String
        let entries:[MediaEntry]
        var id:TimeInterval{day.timeIntervalSince1970}
    }
    private enum TimelineFormatters{
        static let viShort:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"vi_VN");f.dateFormat="d 'thg' M, yyyy";return f}()
        static let enShort:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="MMM d, yyyy";return f}()
        static let viFull:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"vi_VN");f.dateFormat="EEEE, d 'thg' M, yyyy";return f}()
        static let enFull:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="EEEE, MMM d, yyyy";return f}()
    }
    func timelineDayLabel(_ day:Date)->String{
        let vi = uiLanguage == "vi"
        if day <= Date(timeIntervalSince1970:-2_208_988_800){return vi ? "Khác":"Other"}
        let cal=Calendar.current
        let shortDF = vi ? TimelineFormatters.viShort : TimelineFormatters.enShort
        if cal.isDateInToday(day){
            return (vi ? "Hôm nay, ":"Today, ")+shortDF.string(from:day)
        }
        if cal.isDateInYesterday(day){
            return (vi ? "Hôm qua, ":"Yesterday, ")+shortDF.string(from:day)
        }
        let fullDF = vi ? TimelineFormatters.viFull : TimelineFormatters.enFull
        let raw=fullDF.string(from:day)
        return raw.prefix(1).uppercased()+raw.dropFirst()
    }
    func timelineDayGroups(_ rows:[MediaEntry])->[TimelineDayGroup]{
        let cal=Calendar.current
        var buckets:[Date:[MediaEntry]]=[:]
        for item in rows{
            let rawDate=mediaFileDate(item)
            let day=rawDate == .distantPast ? Date.distantPast : cal.startOfDay(for:rawDate)
            buckets[day,default:[]].append(item)
        }
        let ascending = (mediaSort == "Date modified" && !mediaSortDescending)
        let sortedDays=buckets.keys.sorted{a,b in
            if a == .distantPast{return false}
            if b == .distantPast{return true}
            return ascending ? (a < b):(a > b)
        }
        return sortedDays.map{day in
            TimelineDayGroup(day:day,title:timelineDayLabel(day),entries:buckets[day] ?? [])
        }
    }
    func timelineDisplayedOrder(_ rows:[MediaEntry])->[MediaEntry]{
        guard gridView && libraryGroupByDate && section != "streams",!rows.isEmpty,rows.contains(where:{$0.url.isFileURL}) else{return rows}
        let key=(section=="playlists" || section=="streams") ? nil:fileFacts.visibleKey
        return fileFacts.cachedTimelineOrder(rows,key:key){entries in
            timelineDayGroups(entries).map{(day:$0.day,title:$0.title,entries:$0.entries)}
        }
    }
    func toggleDayGroupSelection(_ group:TimelineDayGroup){
        let ids=Set(group.entries.map(\.id))
        if ids.isSubset(of:selectedMedia){
            selectedMedia.subtract(ids)
        }else{
            selectedMedia.formUnion(ids)
            if let last=group.entries.last{selectionAnchor=last.id}
        }
    }
    func dragURLsForItem(_ item:MediaEntry)->[URL]{
        if selectedMedia.contains(item.id){
            let ordered=timelineDisplayedOrder(visible)
            return ordered.filter{selectedMedia.contains($0.id) && $0.url.isFileURL}.map(\.url)
        }
        return item.url.isFileURL ? [item.url]:[]
    }
    func clearMediaSelection(){
        if !selectedMedia.isEmpty{selectedMedia=[]}
        if selectionAnchor != nil{selectionAnchor=nil}
        if keyboardItemID != nil{keyboardItemID=nil}
    }
    func selectMedia(_ item:MediaEntry){
        keyboardItemID=item.id
        let flags=NSEvent.modifierFlags
        let ordered=timelineDisplayedOrder(visible)
        if flags.contains(.shift),let anchor=selectionAnchor,let a=ordered.firstIndex(where:{$0.id==anchor}),let b=ordered.firstIndex(where:{$0.id==item.id}){
            selectedMedia.formUnion(ordered[min(a,b)...max(a,b)].map(\.id))
        }else{
            if selectedMedia.contains(item.id){selectedMedia.remove(item.id)}else{selectedMedia.insert(item.id)}
            selectionAnchor=item.id
        }
    }
    func handleLibraryItemClick(_ item:MediaEntry){
        let flags=NSEvent.modifierFlags
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.shift){
            selectMedia(item)
            return
        }
        openMediaSelection(item)
    }
    func revealExternalMedia(){
        guard state.current != nil else{return}
        rememberLibraryReturn()
        cancelMediaSwipe();resetMediaViewport()
        if defaultPrompt{defaultPrompt=false}
        if !query.isEmpty{query=""}
        // Publish a coherent route once; do not invalidate the player graph
        // independently for each navigation field during media open.
        setLibraryRoute(OMPLibraryRoute(section:"queue",mediaFilter:"all",
            folderFilter:"",expandedPlayer:true))
        if savedListID != nil{savedListID=nil}
        if !sourceID.isEmpty{sourceID=""}
        if !channelGroup.isEmpty{channelGroup=""}
        clearMediaSelection()
        // Preserve reveal from external file opens, but avoid a redundant
        // native window activation/layout for an already frontmost key window.
        if let window=playerHostWindow ?? NSApp.mainWindow,
           !NSApp.isActive || !window.isKeyWindow || !window.isVisible || window.isMiniaturized{
            window.makeKeyAndOrderFront(nil)
        }
    }
    func openNativeFiles(){
        rememberLibraryReturn()
        let before=state.current?.id
        state.openFiles()
        if state.current?.id != before && state.current != nil{
            setLibraryRoute(OMPLibraryRoute(section:"queue",mediaFilter:"all",
                folderFilter:"",expandedPlayer:true))
            clearMediaSelection()
        }
    }
    func openMediaSelection(_ single:MediaEntry? = nil){
        let openedAt=ProcessInfo.processInfo.systemUptime
        let list=timelineDisplayedOrder(visible)
        let chosen=single.map{[$0]} ?? list.filter{selectedMedia.contains($0.id)}
        guard let first=chosen.first else{return}
        rememberLibraryReturn()
        let searching = !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        var context=chosen.count>1 ? chosen:list
        if searching && chosen.count==1{
            // Resolve each title once, not on every comparison during a
            // search-result open. Preserve the original ordering and entries.
            let allRows=state.library+state.items+state.enabledStreamSources.flatMap{$0.entries}
            let named=allRows.filter{state.isVisibleInLibrary($0)}.map{($0,state.mediaDisplay($0))}
            let sorted=named.sorted{$0.1.localizedStandardCompare($1.1) == .orderedAscending}.map{$0.0}
            context=OMPPlaylistTools.searchPlayback(sorted,starting:first)
        }
        // select() already enqueues the first item. Preserve multi-selection
        // order, but skip the duplicate queue scan for the common single open.
        if chosen.count>1{state.enqueue(chosen)}
        state.select(first,context:context)
        if !query.isEmpty{query=""}
        clearMediaSelection()
        // Publish a coherent route once; do not invalidate the player graph
        // independently for each navigation field during media open.
        setLibraryRoute(OMPLibraryRoute(section:"queue",mediaFilter:"all",
            folderFilter:"",expandedPlayer:true))
        if first.kind == .photos{state.debugEvent("photo-open-selection ext="+first.url.pathExtension.lowercased()+" main-ms="+String(Int((ProcessInfo.processInfo.systemUptime-openedAt)*1000)))}
    }
    var sections:[String] { ["home","queue","recent","favorites"]+MediaKind.allCases.map(\.rawValue)+["devices"] }
    func changeSection(_ value:String) {
        state.debugEvent("section "+value)
        if value=="recent"{state.pruneUnavailableRecentHistory()}
        if value==section,mediaFilter==(["video","music","photos"].contains(value) ? value:"all"),folderFilter.isEmpty,expandedPlayer==(value=="queue" && state.current != nil){return}
        if value=="queue" && state.current != nil{rememberLibraryReturn()}
        if value != section{
            if savedListID != nil{savedListID=nil}
            if !sourceID.isEmpty{sourceID=""}
            if !channelGroup.isEmpty{channelGroup=""}
            if channelFavorites{channelFavorites=false}
            if !iptvFolder.isEmpty{iptvFolder=""}
            if showIPTVFolders{showIPTVFolders=false}
        }
        let nextExpanded=value=="queue" && state.current != nil
        let nextFilter=["video","music","photos"].contains(value) ? value:"all"
        setLibraryRoute(OMPLibraryRoute(section:value,mediaFilter:nextFilter,
            folderFilter:"",expandedPlayer:nextExpanded))
        clearMediaSelection()
    }
    func moveSection(_ direction:Int) {
        let list=sections
        guard !list.isEmpty else{return}
        let index=list.firstIndex(of:section) ?? 0
        changeSection(list[max(0,min(list.count-1,index+direction))])
    }
    func moveItem(_ direction:Int) {
        let list=timelineDisplayedOrder(visible)
        guard !list.isEmpty else{return}
        let index=list.firstIndex(where:{$0.id==keyboardItemID}) ?? list.firstIndex(where:{$0.id==state.current?.id})
        let target=index.map{max(0,min(list.count-1,$0+direction))} ?? (direction>0 ? 0:list.count-1)
        if expandedPlayer && section != "home"{expandedPlayer=false}
        keyboardItemID=list[target].id
    }
    func playSelected() {
        let list=timelineDisplayedOrder(visible)
        if let item=list.first(where:{$0.id==keyboardItemID}) ?? list.first {
            keyboardItemID=item.id
            if isListManager{managePlay(item)}else if browsing{openMediaSelection(item)}else{state.select(item,context:list)}
        }else if state.current != nil { state.toggle() }
    }
    func exitContentFullscreenWithEscape()->Bool {
        if musicFullscreen{leaveMusicFullscreen();return true}
        if photoFullscreen{
            if state.slideshowRunning{state.stopSlideshow()}
            leavePhotoFullscreen()
            return true
        }
        if videoFullscreen{leaveVideoFullscreen();return true}
        return false
    }
    func exitFullscreenWithEscape()->Bool {
        if exitContentFullscreenWithEscape(){return true}
        let window=musicFullscreenWindow ?? videoFullscreenWindow ?? photoFullscreenWindow ?? playerHostWindow
        if let window,window.styleMask.contains(.fullScreen){window.toggleFullScreen(nil);return true}
        return false
    }
    func seekFromArrow(_ direction:Int){
        guard state.canSeek else{return}
        state.seekFromKeyboard(state.elapsed+Double(direction)*5)
    }
    func handlePlaybackArrow(_ event:NSEvent,direction:Int)->Bool{
        guard let item=state.current,!browsing else{return false}
        let code=event.keyCode,session=arrowPlayback
        if item.kind == .photos{
            guard !viewportModalOpen,!showRecommendationsPanel else{return true}
            state.notePhotoInteraction()
            // Native repeats are a recovery path if a focus change ended our timer.
            if event.isARepeat,session.presses[code] != nil{return true}
            session.cancel()
            if swipeSession.active || swipeSession.settling || swipeHasOutgoing{cancelMediaSwipe()}
            session.presses[code] = .init(mediaID:item.id,direction:direction,started:ProcessInfo.processInfo.systemUptime,repeated:true,photo:true)
            stepHeldPhoto(code,session:session)
            guard session.presses[code] != nil else{return true}
            // Fast photo browsing is independent of the system key-repeat delay.
            let timer=Timer(timeInterval:0.085,repeats:true){[weak session] timer in
                guard let session,let press=session.presses[code],press.photo else{timer.invalidate();return}
                guard NSApp.isActive,NSApp.modalWindow==nil,playerHostWindow?.ompBlockingModalChild==nil,playerHostWindow?.isKeyWindow==true,
                      !browsing,!viewportModalOpen,!showRecommendationsPanel,state.current?.kind == .photos else{_ = session.release(code);state.setPhotoKeyHeld(false);return}
                state.setPhotoKeyHeld(true);stepHeldPhoto(code,session:session)
            }
            timer.fireDate=Date().addingTimeInterval(0.22)
            session.timers[code]=timer;RunLoop.main.add(timer,forMode:.common)
            return true
        }
        if event.isARepeat{return true}
        _=session.release(code)
        session.presses[code] = .init(mediaID:item.id,direction:direction,started:ProcessInfo.processInfo.systemUptime)
        // Use our own hold timer, independent of macOS keyboard repeat settings.
        let timer=Timer(timeInterval:0.20,repeats:true){[weak session] timer in
            guard let session,var press=session.presses[code] else{timer.invalidate();return}
            guard NSApp.isActive,NSApp.modalWindow==nil,playerHostWindow?.ompBlockingModalChild==nil,playerHostWindow?.isKeyWindow==true,
                  !browsing,!viewportModalOpen,state.current?.id==press.mediaID else{
                _=session.release(code);return
            }
            press.repeated=true;session.presses[code]=press
            seekFromArrow(press.direction)
        }
        timer.fireDate=Date().addingTimeInterval(0.35)
        session.timers[code]=timer
        RunLoop.main.add(timer,forMode:.common)
        return true
    }
    func stepHeldPhoto(_ code:UInt16,session:ArrowPlaybackSession){
        guard var press=session.presses[code],press.photo else{return}
        state.notePhotoInteraction()
        var tx=Transaction(animation:nil);tx.disablesAnimations=true
        withTransaction(tx){state.stepPhotoFromKeyboard(press.direction)}
        guard let item=state.current,item.kind == .photos else{_ = session.release(code);return}
        press.mediaID=item.id;session.presses[code]=press
    }
    // Escape works even when the search field owns keyboard focus.
    // Fullscreen exit and return to the library are separate key presses.
    func navigateEscape()->Bool{
        guard !viewportModalOpen,!showIPTVFolders else{return false}
        if browsing,!selectedMedia.isEmpty{
            clearMediaSelection()
            return true
        }
        if exitContentFullscreenWithEscape(){
            arrowPlayback.cancel()
            return true
        }
        if !browsing,state.current != nil{
            arrowPlayback.cancel()
            returnToLibrary()
            return true
        }
        let window=musicFullscreenWindow ?? videoFullscreenWindow ?? photoFullscreenWindow ?? playerHostWindow
        if let window,window.styleMask.contains(.fullScreen){
            arrowPlayback.cancel()
            window.toggleFullScreen(nil)
            return true
        }
        return false
    }
    func routeKey(_ event:NSEvent)->Bool {
        if event.type == .keyUp{
            guard let press=arrowPlayback.release(event.keyCode) else{return false}
            if press.photo{state.setPhotoKeyHeld(false);state.notePhotoInteraction();return true}
            guard !browsing,!viewportModalOpen,let item=state.current else{return true}
            if !press.repeated{
                if ProcessInfo.processInfo.systemUptime-press.started>=0.35{
                    if item.id==press.mediaID{seekFromArrow(press.direction)}
                }else if item.id==press.mediaID || item.kind == .music{
                    if press.direction<0{state.previous()}else{state.next()}
                }
            }
            return true
        }
        if showSpectrumPicker{if event.keyCode==53{showSpectrumPicker=false;return true};return false}
        if showCastPicker{
            if event.keyCode==53{showCastPicker=false;return true}
            return false
        }
        if showIPTVFolders{
            if event.keyCode==53{showIPTVFolders=false;return true}
            return false
        }
        if showSleepTimer || showVideoSizing || showTransportCC || showTransportOptions{
            if event.keyCode==53{showSleepTimer=false;showVideoSizing=false;showTransportCC=false;showTransportOptions=false;return true}
            return false
        }
        // Real sheets/modal windows are excluded by the keyboard bridge.
        // Exit fullscreen before custom shortcuts or navigation can consume Esc.
        if event.keyCode==53 && event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{
            if event.isARepeat{return true}
            if navigateEscape(){return true}
        }
        guard !viewportModalOpen else{return false}
        let bindings=OMPKeyBinding.decode(shortcutData)
        // Physical arrows are always player controls when viewing media.
        // Custom shortcuts remain available for all other key combinations.
        if !browsing,state.current != nil,event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{
            if videoFullscreen{wakeFullscreen()};if musicFullscreen{wakeMusicControls()}
            switch event.keyCode{
            case 123:return handlePlaybackArrow(event,direction:-1)
            case 124:return handlePlaybackArrow(event,direction:1)
            case 125:state.volume=max(0,state.volume-0.05);return true
            case 126:state.volume=min(1,state.volume+0.05);return true
            default:break
            }
        }
        if let action=OMPKeyAction.allCases.first(where:{bindings[$0.rawValue]?.matches(event)==true}){
            if event.isARepeat && !action.repeats{return true}
            if videoFullscreen{wakeFullscreen()};if musicFullscreen{wakeMusicControls()}
            switch action{
            case .toggle:if state.current?.kind == .photos{slideshowAction()}else{state.toggle()}
            case .stop:state.stop()
            case .back:if state.current?.kind == .photos && !browsing{state.previous()}else if state.canSeek{state.seek(state.elapsed-5)}else if browsing{moveSection(-1)}
            case .forward:if state.current?.kind == .photos && !browsing{state.next()}else if state.canSeek{state.seek(state.elapsed+5)}else if browsing{moveSection(1)}
            case .previous:state.previous()
            case .next:state.next()
            case .fullscreen:toggleFullscreen()
            case .volumeUp:if browsing && event.keyCode==126 && event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{moveItem(-1)}else{state.volume=min(1,state.volume+0.05)}
            case .volumeDown:if browsing && event.keyCode==125 && event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{moveItem(1)}else{state.volume=max(0,state.volume-0.05)}
            case .mute:state.toggleMute()
            case .lyrics:if state.current?.kind == .music{showLyrics.toggle()}
            case .spectrum:if state.current?.kind == .music{spectrumEnabled.toggle()}
            }
            return true
        }
        let modifiers=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if browsing,!viewportModalOpen,!showIPTVFolders,!showRecommendationsPanel,
           modifiers == .command,event.keyCode == 0{
            let ordered=timelineDisplayedOrder(visible)
            if !ordered.isEmpty{
                selectedMedia=Set(ordered.map(\.id))
                selectionAnchor=ordered.last?.id
                return true
            }
        }
        guard !modifiers.contains(.command),!modifiers.contains(.control),!modifiers.contains(.shift) else{return false}
        if videoFullscreen{wakeFullscreen()}
        if musicFullscreen{wakeMusicControls()}
        if modifiers.contains(.option) {
            if videoFullscreen || musicFullscreen{return false}
            switch event.keyCode {
            case 123,126: moveSection(-1);return true
            case 124,125: moveSection(1);return true
            default:return false
            }
        }
        switch event.keyCode {
        case 53:return navigateEscape()
        case 29,82: if !browsing && (isVideo || state.current?.kind == .photos){resetMediaViewport();return true};return false
        case 36,76: if !event.isARepeat{if photoFullscreen{slideshowAction()}else if videoFullscreen || musicFullscreen{state.toggle()}else{playSelected()}};return true
        case 125: if browsing{moveItem(1);return true};return false
        case 126: if browsing{moveItem(-1);return true};return false
        case 123: if browsing{moveSection(-1);return true};return false
        case 124: if browsing{moveSection(1);return true};return false
        default:return false
        }
    }
    func nav(_ value:String,_ label:String,_ symbol:String,style:SidebarStyle)->some View {
        OMPSidebarNavButton(text:style.strings.text(label),symbol:symbol,selected:style.section==value,
            accent:style.accent,reduceMotion:style.reduceMotion,effectsEnabled:style.effects,
            action:{
                // User navigation is explicit demand; do not wait for the idle gate.
                if !startupLibraryRegionsActive{activateStartupLibraryRegions()}
                changeSection(value)
            })
    }
    func time(_ value: Double) -> String {
        let seconds = Int(max(0,min(value.isFinite ? value : 0, 999999)))
        return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
    func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        let title=I18n.text(label)
        return Button(action: action) { OMPWindowIconLabel(symbol:name).equatable() }
            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(title).accessibilityLabel(title)
    }
    var sidebarVisibleCount:Int{
        // Sorting cannot change membership on these unconstrained base tabs.
        // Do not resolve every title or sort the roster just to show a count.
        // Other sections, search and folder constraints retain the exact path.
        guard query.isEmpty,folderFilter.isEmpty else{return visible.count}
        switch section{
        case "home","music","video","photos":
            return visibleBaseLibrary(revision:state.libraryRevision,filter:mediaFilter).count
        case "recent","favorites":
            return unconstrainedSpecialLibrary(section).count
        case "devices":
            return deviceStorage.volumes.count + deviceStorage.mtpDevices.count
        default:return visible.count
        }
    }
}
