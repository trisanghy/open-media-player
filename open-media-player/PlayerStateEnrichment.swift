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

extension PlayerState{
    func attachSubtitle(_ url:URL) {
        guard current?.kind == .video else{return}
        disarmStartupNativeLoss()
        var target=url
        if url.pathExtension.lowercased()=="srt",let data=try? Data(contentsOf:url),
           let text=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16){
            let d=UserDefaults.standard
            if let ass=LibraryTools.styledSRT(text,font:d.string(forKey:"media.cc.font") ?? "Helvetica Neue",size:d.object(forKey:"media.cc.size") as? Int ?? 48,foreground:d.string(forKey:"media.cc.foreground") ?? "FFFFFF",background:d.string(forKey:"media.cc.background") ?? "000000",opacity:d.object(forKey:"media.cc.opacity") as? Int ?? 0,bold:d.bool(forKey:"media.cc.bold")){
                let file=FileManager.default.temporaryDirectory.appendingPathComponent("omp-style-"+UUID().uuidString+".ass")
                if (try? Data(ass.utf8).write(to:file,options:.atomic)) != nil{target=file;tempSubtitles.append(file)}
            }
        }
        let code=player.addPlaybackSlave(target,type:.subtitle,enforce:true)
        if code==0{subtitleSourceURL=url;selectedSubtitle=url.lastPathComponent;metadataStatus="Subtitle loaded";applySubtitleTiming()}
        else{metadataStatus="VLC could not attach subtitle (\(code))"}
    }
    func downloadSubtitle(_ choice:SubtitleChoice) {
        guard let item=current,onlineMetadata,(choice.guestDocumentID != nil || choice.directURL != nil || !subtitleKey.isEmpty) else{return}
        subtitleTask?.cancel();metadataStatus="Downloading selected subtitle…"
        let key=subtitleKey,token=subtitleToken
        subtitleTask=Task { @MainActor [weak self] in
            guard let self else{return}
            do {
                let data:Data
                if let doc=choice.guestDocumentID {
                    guard doc.range(of:#"^[A-Za-z0-9_-]{1,100}$"#,options:.regularExpression) != nil,
                          let endpoint=URL(string:"https://subtitles.website/strapi/api/search/download/"+doc) else{throw URLError(.badURL)}
                    let response=try await EnrichmentTools.json(endpoint,timeout:12)
                    guard let path=response["download_url"] as? String,path.hasPrefix("/uploads/"),!path.contains(".."),
                          let url=URL(string:"https://subtitles.website/strapi"+path),url.host=="subtitles.website",url.scheme=="https" else{throw URLError(.badURL)}
                    data=try await EnrichmentTools.request(url,timeout:15)
                }else if let direct=choice.directURL {
                    guard direct.scheme=="https",direct.host=="dl.subdl.com" else{throw URLError(.badURL)}
                    data=try await EnrichmentTools.request(direct)
                }else{
                var headers=["Api-Key":key,"Content-Type":"application/json","Accept":"application/json"]
                if !token.isEmpty{headers["Authorization"]="Bearer "+token}
                let body=try JSONSerialization.data(withJSONObject:["file_id":choice.id,"sub_format":"srt"])
                let row=try await EnrichmentTools.json(URL(string:"https://api.opensubtitles.com/api/v1/download")!,headers:headers,body:body)
                guard let link=row["link"] as? String,let url=URL(string:link),let host=url.host?.lowercased(),host=="opensubtitles.com" || host.hasSuffix(".opensubtitles.com") else{throw URLError(.badURL)}
                data=try await EnrichmentTools.request(url)
                }
                guard let text=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16),
                      text.range(of:#"\d{1,2}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{1,2}:\d{2}:\d{2}"#,options:.regularExpression) != nil else{throw URLError(.cannotDecodeContentData)}
                guard self.current?.id==item.id,!Task.isCancelled else{return}
                let out=FileManager.default.temporaryDirectory.appendingPathComponent("omp-"+UUID().uuidString+".srt")
                try Data(text.utf8).write(to:out,options:.atomic)
                self.tempSubtitles.append(out);self.attachSubtitle(out)
                self.selectedSubtitle=choice.name
            }catch{if !Task.isCancelled,self.current?.id==item.id{self.metadataStatus="Subtitle download: "+error.localizedDescription}}
        }
    }
    // An explicit Pause must not become Play or disappear when HLS briefly
    // reports buffering. Only accept an established local stream; leave
    // startup, terminal errors and channel replacement on their existing path.
    @discardableResult
    func requestActiveStreamPause()->Bool{
        guard current?.kind == .streams,!casting,streamSwitchTarget==nil,
              !pendingVideo,!startupPausePending,!streamStartupTimedOut else{return false}
        let state=player.state
        if state == .paused{userPausedPlayback=true;return true}
        guard state == .playing ||
              (state == .buffering && (player.isPlaying || videoOutputReady || backgroundVideoAudioOnly)) else{return false}
        userPausedPlayback=true
        player.pause()
        return true
    }
    func toggle() {
        defer{restoreRegularPollingAfterAction()}
        // A repeated Play press during channel selection must not restart the
        // outgoing player. The queued destination will start automatically.
        guard streamSwitchTarget==nil else{return}
        debugEvent("play/pause "+debugVideoState())
        guard current != nil else { openFiles(); return }
        guard current?.kind != .photos else { if slideshowRunning{stopSlideshow()};return }
        cancelTrackTransition()
        if let item=current,item.kind == .streams,!casting{
            if pendingVideo{userPausedPlayback=false;startVideoIfReady();return}
            let state=player.state
            if streamStartupTimedOut || state == .error || state == .ended || state == .stopped{
                queueStreamSwitch(item);return
            }
            // A running stream can briefly report buffering without
            // isPlaying. A paused stream must still take the resume path.
            if state != .paused,requestActiveStreamPause(){return}
            if state == .opening || state == .buffering{return}
            if state == .paused,userPausedPlayback{
                userPausedPlayback=false;player.play();return
            }
            // Unknown or stale VLC state: reconnect instead of replaying it.
            queueStreamSwitch(item);return
        }
        if startupPausePending{
            let wasPausing=startupPauseIssued
            startupPausePending=false;startupPauseIssued=false;userPausedPlayback=false;applyVolume()
            if wasPausing{player.play();player.rate=speed}
            else if pendingVideo{startVideoIfReady()}
            return
        }
        if endHandled,let current{restartFromBeginning(current);return}
        if let item=current,item.kind == .video,item.url.isFileURL,!casting,!player.isPlaying {
            userPausedPlayback=false
            if videoStartupFailed || player.state == .error || (!pendingVideo && duration==0 && player.state != .opening && player.state != .buffering){
                let position=max(elapsed,pendingResume ?? 0,videoOutputRetryPosition ?? 0)
                loadNow(item)
                if position>0{pendingResume=position}
                return
            }
            if pendingVideo{
                if let host=videoHost,let container=mainVideoContainer,!videoHostAway{
                    container.restoreHost();reconnectVideoSurface(host)
                }
                if pendingVideo,let since=videoPendingSince,Date().timeIntervalSince(since)>2{recoverLocalVideo(item)}
                else{startVideoIfReady()}
                return
            }
        }
        if player.isPlaying { userPausedPlayback=true;player.pause();saveSession() }
        else if pendingVideo { userPausedPlayback=false;startVideoIfReady() }
        else { userPausedPlayback=false;audioClockChanged=Date();if current?.kind == .video{videoOutputDeadline=Date().addingTimeInterval(8)};player.play();player.rate = speed }
    }
    var canSeek:Bool {duration>0 && player.isSeekable}
    func seek(_ seconds: Double) {
        guard canSeek,seconds.isFinite else{return}
        let target=max(0,min(duration,seconds))
        audioSeekUntil=Date().addingTimeInterval(2);audioClockPosition=target;audioClockChanged=Date()
        seekTarget=target;seekDeadline=Date().addingTimeInterval(2);elapsed=target
        if !effectsEnabled || current?.kind == .music || !player.isPlaying || volume<=0{cancelTrackTransition();cancelSeekFade();commitSeek(target);return}
        fadeRequested=target
        if fadePhase != 1 {fadePhase=1;fadeStart=ProcessInfo.processInfo.systemUptime;fadeStartGain=seekGain}
        if seekFadeTimer==nil{
            let timer=Timer(timeInterval:0.02,repeats:true){[weak self] _ in self?.tickSeekFade()}
            seekFadeTimer=timer;RunLoop.main.add(timer,forMode:.common)
        }
    }
    // Held navigation keys seek directly; do not restart the audio fade for
    // every repeat, which would otherwise delay the actual video position.
    func seekFromKeyboard(_ seconds:Double){
        guard canSeek,seconds.isFinite else{return}
        let target=max(0,min(duration,seconds))
        cancelTrackTransition();cancelSeekFade()
        audioSeekUntil=Date().addingTimeInterval(2);audioClockPosition=target;audioClockChanged=Date()
        seekTarget=target;seekDeadline=Date().addingTimeInterval(2);elapsed=target
        commitSeek(target)
    }
    func seekLyric(_ index:Int){
        guard lyrics.indices.contains(index) else{return}
        seek(lyrics[index].seconds-lyricOffset)
    }
    func photoFilmstrip()->[MediaEntry]{
        guard let current,current.kind == .photos else{return []}
        let rows=navigationList(current).filter{$0.kind == .photos}
        guard let i=rows.firstIndex(where:{$0.id==current.id}) else{return [current]}
        return Array(rows[max(0,i-5)...min(rows.count-1,i+5)])
    }
    func navigationList(_ item:MediaEntry)->[MediaEntry] {
        let kindKey:MediaKind?=(explicitPlaybackList && mixedPlaylist) ? nil:item.kind
        let key=NavigationCacheKey(revision:libraryRevision,playbackRevision:playbackRevision,kind:kindKey,explicit:explicitPlaybackList)
        if let cache=navigationCache,cache.key==key{
            if explicitPlaybackList || cache.ids.contains(item.id){return cache.rows}
            return [item]+cache.rows
        }
        let rows:[MediaEntry]
        var idSet=Set<String>()
        if explicitPlaybackList{
            rows=playbackList.filter{(mixedPlaylist || $0.kind==item.kind) && isVisibleInLibrary($0)}
            idSet.reserveCapacity(rows.count)
            for r in rows{idSet.insert(r.id)}
        }else{
            rows=(library+items).filter{$0.kind==item.kind && isVisibleInLibrary($0) && idSet.insert($0.id).inserted}
        }
        navigationCache=(key:key,rows:rows,ids:idSet)
        if !explicitPlaybackList,!idSet.contains(item.id){return [item]+rows}
        return rows
    }
    // Resolve the actual neighbor once per direction, including shuffle history.
    func swipeNeighbor(_ direction:Int)->MediaEntry?{
        guard let current else{return nil}
        if slideshowRunning,!slideshowRows.isEmpty{
            let n=slideshowRows.count
            var i=direction<0 ? (slideshowFrameStarts.last ?? slideshowIndex-1):slideshowIndex+slideshowFrameSpan
            if i<0 || i>=n{guard slideshowLoop else{return nil};i=i<0 ? n-1:0}
            return slideshowRows[i].id==current.id ? nil:slideshowRows[i]
        }
        let list=navigationList(current)
        if shuffle{
            if direction<0,let prior=playedBack.last{return prior.id==current.id ? nil:prior}
            if direction>0{
                let forward=playedForward.last
                let item=(mixedPlaylist || forward?.kind==current.kind ? forward:nil) ?? LibraryTools.shuffleCandidates(list,current:current,mixed:mixedPlaylist).randomElement()
                return item?.id==current.id ? nil:item
            }
        }
        guard let index=list.firstIndex(where:{$0.id==current.id}) else{return nil}
        let i=index+direction
        if list.indices.contains(i){return list[i]}
        if repeatMode == .all,list.count>1{return direction<0 ? list.last:list.first}
        return nil
    }
    // Prewarm a bounded deterministic set without consuming shuffle history
    // or choosing a random next item prematurely.
    func pipGeometryCandidates()->[MediaEntry]{
        guard let current else{return []}
        var candidates=[current]
        if shuffle{
            if let prior=playedBack.last{candidates.append(prior)}
            if let forward=playedForward.last{candidates.append(forward)}
        }
        let list=navigationList(current)
        if let index=list.firstIndex(where:{$0.id==current.id}){
            for step in [1,-1,2,-2]{
                let target=index+step
                if list.indices.contains(target){candidates.append(list[target])}
                else if repeatMode == .all,list.count>1{candidates.append(list[(target % list.count + list.count) % list.count])}
            }
        }
        var seen=Set<String>()
        return Array(candidates.filter{$0.kind == .video && $0.url.isFileURL && seen.insert($0.id).inserted}.prefix(7))
    }
    func musicSwipeWarmupCandidates()->[MediaEntry]{
        guard let current,current.kind == .music else{return []}
        var candidates:[MediaEntry]=[]
        if shuffle{
            if let prior=playedBack.last{candidates.append(prior)}
            if let next=playedForward.last{candidates.append(next)}
        }
        let list=navigationList(current)
        if let index=list.firstIndex(where:{$0.id==current.id}){
            for step in [1,-1,2,-2]{
                let target=index+step
                if list.indices.contains(target){candidates.append(list[target])}
                else if repeatMode == .all,list.count>1{candidates.append(list[(target % list.count + list.count) % list.count])}
            }
        }
        var seen=Set<String>()
        return candidates.filter{$0.id != current.id && $0.kind == .music && $0.url.isFileURL && seen.insert($0.id).inserted}
    }
    func scheduleMusicNeighborWarmup(){
        musicNeighborTask?.cancel()
        musicNeighborTask=Task { @MainActor [weak self] in
            // Give the newly started track a clean commit frame before
            // allocating neighbor containers or decoding neighbor art.
            try? await Task.sleep(nanoseconds:120_000_000)
            guard !Task.isCancelled,let self else{return}
            let candidates=self.musicSwipeWarmupCandidates()
            let priorityIDs=candidates.map(\.id)
            let workToken=UUID()
            self.reservePriorityMusicWork(priorityIDs,token:workToken)
            defer{self.releasePriorityMusicWork(priorityIDs,token:workToken)}
            let ids=Set(priorityIDs)
            self.preparedMusicMedia=self.preparedMusicMedia.filter{ids.contains($0.key)}
            self.preparedMusicURLs=self.preparedMusicURLs.filter{ids.contains($0.key)}
            for item in candidates{
                if self.preparedMusicURLs[item.id] != item.url{
                    self.preparedMusicMedia[item.id]=VLCMedia(url:item.url)
                    self.preparedMusicURLs[item.id]=item.url
                }
            }
            // Prepare nearest artwork, titles and lyrics immediately. Do not
            // make visual readiness wait behind a batch of file header reads.
            for item in candidates{
                guard !Task.isCancelled else{return}
                let url=item.url
                let header=Task.detached(priority:.utility){
                    guard let handle=try? FileHandle(forReadingFrom:url) else{return}
                    defer{try? handle.close()}
                    _=try? handle.read(upToCount:256*1024)
                }
                await self.prepareMusicNeighbor(item)
                _=await header.value
            }
            // Finish both local neighbors before waiting on any network lookup.
            for item in candidates{
                guard !Task.isCancelled else{return}
                await self.enrichMusicNeighbor(item)
            }
        }
    }
    @MainActor func prepareMusicNeighbor(_ item:MediaEntry) async{
        let id=item.id
        guard warmMusicInfo[id]==nil,current?.id != id,!Task.isCancelled else{return}
        let url=item.url
        let revision=artworkRevision(id)
        let needsLyrics=selectedLyrics[id]==nil
        let preparation=Task.detached(priority:.utility){()->(title:String?,artist:String,album:String,cg:CGImage?,rawArt:Data?,hadExact:Bool,fallbackCG:CGImage?,localLyrics:String?) in
            let asset=AVURLAsset(url:url)
            let tags=(try? await asset.load(.commonMetadata)) ?? []
            var title:String?=nil,artist="",album=""
            // Resolve exact saved artwork once and pre-decode pixels off MainActor.
            var cg=OMPSongArt.loadDecoded(id)
            let hadExact=cg != nil
            var rawArt:Data?=nil
            for tag in tags{
                guard !Task.isCancelled else{return (title,artist,album,nil,nil,hadExact,nil,nil)}
                switch tag.commonKey{
                case .commonKeyTitle: if let v=try? await tag.load(.stringValue),!v.isEmpty{title=v}
                case .commonKeyArtist: artist=(try? await tag.load(.stringValue)) ?? ""
                case .commonKeyAlbumName: album=(try? await tag.load(.stringValue)) ?? ""
                case .commonKeyArtwork:
                    if cg==nil,rawArt==nil,let data=try? await tag.load(.dataValue){
                        if let decoded=OMPSongArt.decodeImageData(data){cg=decoded}
                        else{rawArt=data}
                    }
                default:break
                }
            }
            if cg==nil,rawArt==nil,let side=EnrichmentTools.sidecars(url,extensions:["jpg","jpeg","png"]).first,
               let bytes=try? Data(contentsOf:side){
                if let decoded=OMPSongArt.decodeImageData(bytes){cg=decoded}
                else{rawArt=bytes}
            }
            let fallbackCG=(cg==nil && rawArt==nil) ? OMPSongArt.loadFallbackDecoded(id):nil
            let text:String?
            if needsLyrics,let local=EnrichmentTools.sidecars(url,extensions:["lrc"]).first{
                text=try? String(contentsOf:local,encoding:.utf8)
            }else{text=nil}
            return (title,artist,album,cg,rawArt,hadExact,fallbackCG,text)
        }
        let prepared=await withTaskCancellationHandler{await preparation.value} onCancel:{preparation.cancel()}
        guard !Task.isCancelled,current?.id != id,artworkRevision(id)==revision else{return}
        var title=EnrichmentTools.repairMetadata(prepared.title ?? EnrichmentTools.cleanTitle(item.url))
        var artist=EnrichmentTools.repairMetadata(prepared.artist)
        let album=EnrichmentTools.repairMetadata(prepared.album)
        if let saved=savedSong(id),saved.count==2{title=saved[0];artist=saved[1]}
        artist=EnrichmentTools.preferredArtist(artist)
        var art:NSImage?=prepared.cg.map{NSImage(cgImage:$0,size:.zero)} ?? prepared.rawArt.flatMap{NSImage(data:$0)}
        if let art,!prepared.hadExact,!OMPSongArt.hasLoadableArtwork(id),!OMPSongArt.hasManual(id){rememberArtwork(art,item)}
        art=art ?? prepared.fallbackCG.map{NSImage(cgImage:$0,size:.zero)} ?? OMPMediaThumbnail.cached(id)
        let localLyrics=prepared.localLyrics
        var timed:[TimedLyric]=[],plain=""
        // A manual lyric selection made during the worker read still wins.
        if let selected=selectedLyrics[id]{
            timed=selected.timed ? EnrichmentTools.lrc(selected.result.synced):[]
            plain=selected.result.displayText
        }else if let localLyrics{
            timed=EnrichmentTools.lrc(localLyrics)
        }else if let cached=automaticLyrics[id]{
            timed=cached.timed ? EnrichmentTools.lrc(cached.result.synced):[]
            plain=cached.result.displayText
        }
        if timed.isEmpty,plain.isEmpty,item.url.pathExtension.lowercased()=="mp3"{
            let embedded=await Task.detached(priority:.utility){OMPMusicFileTags.readLyrics(item.url)}.value
            timed=embedded.timed;plain=embedded.plain
        }
        guard !Task.isCancelled,current?.id != id else{return}
        if let art{OMPMediaThumbnail.rememberSongArtwork(art,id:id)}
        cacheWarmMusic(WarmMusicInfo(title:title,artist:artist,album:album,cover:art,timed:timed,plain:plain),id:id)
    }
    @MainActor func enrichMusicNeighbor(_ item:MediaEntry) async{
        // Network lookups respect the existing online-metadata setting and do not delay playback.
        let id=item.id
        guard onlineMetadata,!Task.isCancelled,current?.id != id,let cached=warmMusicInfo[id] else{return}
        let title=cached.title,artist=cached.artist,album=cached.album
        guard cached.cover==nil || (cached.timed.isEmpty && cached.plain.isEmpty) else{return}
        let asset=AVURLAsset(url:item.url)
        let duration=(try? await asset.load(.duration))?.seconds ?? 0
        guard !Task.isCancelled,current?.id != id else{return}
        if cached.timed.isEmpty,cached.plain.isEmpty,let row=await EnrichmentTools.findLyrics(title:title,filename:item.name,artist:artist,album:album,duration:duration),
           !Task.isCancelled,onlineMetadata,current?.id != id,selectedLyrics[id]==nil,let result=OMPManualLyric(row:row){
            let ts=EnrichmentTools.titleSimilarity(EnrichmentTools.songTitles(title,item.name,artist),result.title)
            let ars=EnrichmentTools.artistSimilarity(artist,result.artist)
            let useTiming=result.hasTiming && EnrichmentTools.durationCompatible(duration,result.duration,title:ts,artist:ars)
            if useTiming || !result.displayText.isEmpty{
                storeAutomaticLyrics(result,item:item,timed:useTiming)
                if var info=warmMusicInfo[id]{info.timed=useTiming ? EnrichmentTools.lrc(result.synced):[];info.plain=result.displayText;cacheWarmMusic(info,id:id)}
            }
            if metadataOverrides[id]==nil,let pair=EnrichmentTools.canonicalSong(title:title,filename:item.name,artist:artist,duration:duration,row:row),pair.count>=2{
                rememberSong(item,pair)
                if var info=warmMusicInfo[id]{info.title=pair[0];info.artist=pair[1];cacheWarmMusic(info,id:id)}
            }
        }
        guard !Task.isCancelled,onlineMetadata,current?.id != id else{return}
        if warmMusicInfo[id]?.cover==nil,let image=await OMPCoverLookup.find(title:title,artist:artist,filename:item.name,duration:duration),
           !Task.isCancelled,onlineMetadata,current?.id != id,OMPSongArt.load(id)==nil{
            rememberArtwork(image,item)
            if var info=warmMusicInfo[id]{info.cover=image;cacheWarmMusic(info,id:id)}
        }
    }
    func pauseSlideshowForSwipe(){if slideshowRunning{slideshowTimer?.invalidate();slideshowTimer=nil}}
    func resumeSlideshowAfterSwipe(){if slideshowRunning{armSlideshow()}}
    func commitMediaSwipe(_ item:MediaEntry,direction:Int){
        guard let current,item.id != current.id,isVisibleInLibrary(item) else{resumeSlideshowAfterSwipe();return}
        if slideshowRunning{stepSlideshow(direction);return}
        if shuffle{
            if direction>0{
                if playedForward.last?.id==item.id{_ = playedForward.popLast()}
                else{playedForward.removeAll()}
                playedBack.append(current)
            }else if playedBack.last?.id==item.id{
                _ = playedBack.popLast();playedForward.append(current)
            }
        }
        let liveVideoSwitch = (current.kind == .video || current.kind == .streams) && (item.kind == .video || item.kind == .streams)
        var phaseStart=OMPVideoSwipePhases.clock()
        if liveVideoSwitch && current.kind != .streams && item.kind != .streams{
            // Silence the outgoing decoder before replacing its media.
            userPausedPlayback=true
            if player.isPlaying{player.pause()}
        }
        OMPVideoSwipePhases.mark("pauseOutgoing",&phaseStart)
        enqueue([item])
        OMPVideoSwipePhases.mark("enqueue",&phaseStart)
        if item.kind == .music{cancelTrackTransition();loadNow(item,visualSwipe:true)}
        else{load(item)}
        OMPVideoSwipePhases.mark("loadMedia",&phaseStart)
        if liveVideoSwitch,current.id != item.id,self.current?.id==item.id{
            // The drawable is already mounted for a video-to-video swipe.
            // Start decoding now rather than waiting for a transition timer.
            startVideoIfReady()
        }
        OMPVideoSwipePhases.mark("startDecoder",&phaseStart)
    }
    // Photo arrows stay within the displayed photo collection, even in mixed playlists.
    // Slideshow navigation keeps its existing order, pair and loop behavior.
    func stepPhotoFromKeyboard(_ direction:Int){
        guard let current,current.kind == .photos else{return}
        if slideshowRunning{stepSlideshow(direction);return}
        let cursor=photoKeyboardTarget ?? current
        let rows=navigationList(current).filter{$0.kind == .photos}
        guard rows.count>1,let index=rows.firstIndex(where:{$0.id==cursor.id}) else{return}
        var next=index+(direction<0 ? -1:1)
        if !rows.indices.contains(next){guard repeatMode == .all else{return};next=direction<0 ? rows.count-1:0}
        let target=rows[next]
        guard target.id != cursor.id else{return}
        if castPhotoMode || !target.url.isFileURL{load(target);return}
        photoHistoryTimer?.invalidate();photoHistoryTimer=nil
        photoFullTimer?.invalidate();photoFullTimer=nil;photoFullPending=nil
        photoKeyboardEpoch=UUID();photoKeyboardTarget=target;photoKeyboardPending=nil
        photoRequestedAt=ProcessInfo.processInfo.systemUptime
        if let native=photoNativeCache.object(forKey:target.id as NSString){
            displayKeyboardPhoto(target,image:native,native:true)
        }else if let image=photoDecodeCache.object(forKey:target.id as NSString){
            displayKeyboardPhoto(target,image:image)
        }else{
            if let thumb=OMPMediaThumbnail.cached(target.id){
                photoKeyboardPresentedID=target.id
                photo=thumb
                if self.current?.id != target.id{self.current=target}
                if status != "Photo"{status="Photo"}
            }
            photoKeyboardPending=target;runKeyboardPhotoDecode()
        }
        warmPhotoNeighbors(target,direction:direction<0 ? -1:1)
    }
    func next(){if slideshowRunning{stepSlideshow(1)}else{next(automatic:false)}}
    func next(automatic:Bool) {
        guard let current=(automatic ? self.current:streamSwitchTarget ?? pendingTrack ?? self.current) else{if let first=explicitPlaybackList ? playbackList.first(where:isVisibleInLibrary):(playbackList.first(where:isVisibleInLibrary) ?? items.first(where:isVisibleInLibrary)){transitionTrack(first)};return}
        let list=navigationList(current)
        if automatic && repeatMode == .stopAfterCurrent{
            // Retain the current item and its metadata; Play restarts it via endHandled.
            // Stop a near-EOF fallback too, before shuffle or queue advancement.
            endHandled=true;endObserver.invalidate();endEventGeneration=UUID()
            userPausedPlayback=true
            if player.isPlaying || player.state == .paused{player.stop()}
            playing=false;elapsed=max(elapsed,duration)
            updateDisplayPower(forceRelease:true)
            return
        }
        if automatic && repeatMode == .one{restartFromBeginning(current);return}
        if shuffle {
            let candidates=LibraryTools.shuffleCandidates(list,current:current,mixed:mixedPlaylist)
            let forward=playedForward.popLast()
            if let target=(mixedPlaylist || forward?.kind==current.kind ? forward:nil) ?? candidates.randomElement(){playedBack.append(current);enqueue([target]);if automatic{load(target)}else{transitionTrack(target)}}
            else if repeatMode == .all{restartFromBeginning(current)}
            return
        }
        if let target=LibraryTools.nextEntry(list,current:current,repeatMode:repeatMode,automatic:automatic,mixed:mixedPlaylist){
            // Avoid mutating @Published items (which bumps libraryRevision and wipes caches) when stepping photos.
            if !(target.kind == .photos && explicitPlaybackList){enqueue([target])}
            if automatic{if target.id==current.id{restartFromBeginning(target)}else{load(target)}}else{transitionTrack(target)}
        }
    }
    func previous() {
        if slideshowRunning{stepSlideshow(-1);return}
        guard let current=streamSwitchTarget ?? pendingTrack ?? self.current else{return}
        let list=navigationList(current)
        if shuffle,let prior=playedBack.popLast(){playedForward.append(current);transitionTrack(prior);return}
        if let i=list.firstIndex(where:{$0.id==current.id}),i>0{
            let target=list[i-1]
            if !(target.kind == .photos && explicitPlaybackList){enqueue([target])}
            transitionTrack(target)
        }else if repeatMode == .all,let last=list.last{
            if !(last.kind == .photos && explicitPlaybackList){enqueue([last])}
            transitionTrack(last)
        }
    }
    func stop() { defer{restoreRegularPollingAfterAction()};clearBackgroundVideoState();cancelStreamSwitch();streamOpeningDeadline=nil;streamStartupTimedOut=false;streamStartupRetries=0;cancelKeyboardPhotos();cancelPhotoHistory();disconnectCast(resumeLocal:false);resetEndDetection();stopSlideshow();clearPhotoMusic();cancelTrackTransition();cancelSeekFade();saveProgress();seekTarget=nil;pausedLocalSeek=nil;pendingResume=nil;startupPausePending=false;startupPauseIssued=false;playbackGeneration = UUID(); pendingVideo = false; videoOutputDeadline=nil;videoOutputRetryPosition=nil; musicNeighborTask?.cancel();enrichmentTask?.cancel();subtitleTask?.cancel();cover=nil;lyrics=[];plainLyrics="";subtitleChoices=[];localSubtitles=[];photo=nil; player.stop(); frameOutput.detach(player); useFrameOutput=false; player.drawable=nativeDrawable; player.media = nil; current = nil; playing = false; elapsed = 0; duration = 0; status = "Ready to play";updateDisplayPower(forceRelease:true);photoNativeCache.removeAllObjects();photoDecodeCache.removeAllObjects();NotificationCenter.default.post(name:Notification.Name("OMPTrimRecycledViews"),object:nil) }
}
