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
    func resetEndDetection(){
        endObserver.invalidate();endEventGeneration=UUID()
        userPausedPlayback=false;audioClockPosition=0;audioClockChanged=Date();audioSeekUntil = .distantPast
    }
    func armEndDetection(){
        resetEndDetection()
        let generation=endEventGeneration
        let registered=endObserver.observe(player,completion:{[weak self] in
            guard let self,self.endEventGeneration==generation else{return}
            self.consumeNativeEnd()
        })
        if !registered{NSLog("OMP: native EOF observer unavailable; using state and clock fallback")}
    }
    func consumeNativeEnd(){
        guard streamSwitchTarget==nil,!userPausedPlayback,!pendingVideo,!startupPausePending else{return}
        // Live stream EOF often means a network interruption, not a request
        // to advance the playlist. Let Play reconnect to the selected channel.
        if current?.kind == .streams,!casting{return}
        if current?.kind == .photos{
            guard photoMusic != nil,!photoMusicEndHandled else{return}
            NSLog("OMP: background music native EOF")
            photoMusicEndHandled=true;nextPhotoMusic(automatic:true)
        }else if current != nil,!endHandled{
            // A stale native event or a stopped renderer is not a finished
            // local media item. Video switches also replace the native vout.
            if let item=current,[MediaKind.music,.video].contains(item.kind),item.url.isFileURL,!casting{
                let length=max(duration,lastPlayingLength,OMPPlaybackEndObserver.duration(player))
                let position=max(lastPlayingPosition,audioClockPosition,Double(player.time.intValue)/1000)
                guard observedPlayback,seekTarget==nil,pendingResume==nil,Date()>=audioSeekUntil,player.state == .ended || player.state == .stopped else{return}
                if length>0,!LibraryTools.nearEnd(position,length){debugEvent("Ignored premature native local EOF");return}
            }
            NSLog("OMP: native EOF")
            handlePlaybackEnd()
        }
    }
    func audioClockStalled(_ actual:Double)->Double{
        // Preserve the final position if VLC resets its clock at EOF.
        if actual>0 && abs(actual-audioClockPosition)>0.035{
            audioClockPosition=actual;audioClockChanged=Date()
        }
        return max(0,Date().timeIntervalSince(audioClockChanged))
    }
    func cycleRepeat(){repeatMode=repeatMode.next}
    static func isHEICPhoto(_ url:URL)->Bool{
        ["heic","heif","heics","heifs","hif"].contains(url.pathExtension.lowercased())
    }
    static func decodedPhoto(_ url:URL,maxPixel:Int?)->NSImage?{
        let heic=isHEICPhoto(url)
        let source:CGImageSource?
        let fallbackData:Data?
        if url.ompIsAndroidStream{
            guard let data=try? Data(contentsOf:url),!data.isEmpty else{return nil}
            fallbackData=data
            source=CGImageSourceCreateWithData(data as CFData,nil)
        }else{
            fallbackData=nil
            source=CGImageSourceCreateWithURL(url as CFURL,nil)
        }
        guard let source else{
            if heic{return nil}
            return fallbackData.flatMap{NSImage(data:$0)} ?? NSImage(contentsOf:url)
        }
        let index=heic ? CGImageSourceGetPrimaryImageIndex(source):0
        let props=CGImageSourceCopyPropertiesAtIndex(source,index,nil) as? [String:Any]
        let width=props?[kCGImagePropertyPixelWidth as String] as? Int ?? 0
        let height=props?[kCGImagePropertyPixelHeight as String] as? Int ?? 0
        let orientation=props?[kCGImagePropertyOrientation as String] as? Int ?? 1
        let largest=max(width,height)
        let limit=maxPixel ?? largest
        guard limit>0 else{
            if heic{return nil}
            return fallbackData.flatMap{NSImage(data:$0)} ?? NSImage(contentsOf:url)
        }
        if maxPixel==nil,orientation==1{
            let native:[CFString:Any]=[kCGImageSourceShouldCache:true,kCGImageSourceShouldCacheImmediately:true]
            if let cg=CGImageSourceCreateImageAtIndex(source,index,native as CFDictionary){return NSImage(cgImage:cg,size:.zero)}
        }
        var options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:limit,kCGImageSourceShouldCache:true,kCGImageSourceShouldCacheImmediately:true]
        // Hardware/DCT subsampling accelerates both HEIC and high-MP JPEG/PNG decodes 3-4x.
        if maxPixel != nil,largest>0{
            if largest/8>=limit{options[kCGImageSourceSubsampleFactor]=8}
            else if largest/4>=limit{options[kCGImageSourceSubsampleFactor]=4}
            else if largest/2>=limit{options[kCGImageSourceSubsampleFactor]=2}
        }
        if let cg=CGImageSourceCreateThumbnailAtIndex(source,index,options as CFDictionary){return NSImage(cgImage:cg,size:.zero)}
        if heic{return nil}
        return fallbackData.flatMap{NSImage(data:$0)} ?? NSImage(contentsOf:url)
    }
    func openHEICPhotoProgressively(_ item:MediaEntry)->Bool{
        // Progressive zero-jank open for ALL local photos (JPEG, PNG, WebP, HEIC, TIFF):
        // never call synchronous NSImage(contentsOf:) on the main thread.
        guard item.url.isFileURL,!item.url.ompIsAndroidStream,!slideshowRunning,!castPhotoMode else{return false}
        photoKeyboardEpoch=UUID()
        photoKeyboardTarget=item;photoKeyboardPending=nil
        photoFullTimer?.invalidate();photoFullTimer=nil;photoFullPending=nil
        photoRequestedAt=ProcessInfo.processInfo.systemUptime
        let key=item.id as NSString
        if let native=photoNativeCache.object(forKey:key){
            displayKeyboardPhoto(item,image:native,native:true)
            warmPhotoNeighbors(item)
        }else if let decoded=photoDecodeCache.object(forKey:key){
            displayKeyboardPhoto(item,image:decoded,native:false)
            warmPhotoNeighbors(item)
        }else{
            if let thumb=OMPMediaThumbnail.cached(item.id){
                photoKeyboardPresentedID=item.id
                photo=thumb
                if current?.id != item.id{current=item}
                if status != "Photo"{status="Photo"}
            }else{
                photo=nil
            }
            photoKeyboardPending=item
            runKeyboardPhotoDecode()
            warmPhotoNeighbors(item)
        }
        return true
    }
    func cancelKeyboardPhotos(){
        photoKeyHeld=false;photoKeyboardEpoch=UUID();photoKeyboardTarget=nil;photoKeyboardPresentedID=nil;photoKeyboardPending=nil
        photoFullTimer?.invalidate();photoFullTimer=nil;photoFullPending=nil
    }
    func displayKeyboardPhoto(_ item:MediaEntry,image:NSImage,native:Bool=false){
        guard current?.kind == .photos,photoKeyboardTarget?.id==item.id else{return}
        photoKeyboardPresentedID=item.id
        photo=image
        if current?.id != item.id{current=item}
        if status != "Photo"{status="Photo"}
        notePhotoInteraction()
        debugEvent("photo-present ext="+item.url.pathExtension.lowercased()+" stage="+(native ? "native-cache":"preview")+" request-ms="+String(Int(max(0,ProcessInfo.processInfo.systemUptime-photoRequestedAt)*1000)))
        if !native{scheduleFullKeyboardPhoto(item)}
    }
    func setPhotoKeyHeld(_ held:Bool){
        photoKeyHeld=held
        if !held,let item=photoKeyboardTarget,item.kind == .photos{
            if let native=photoNativeCache.object(forKey:item.id as NSString){
                if current?.id != item.id || photo !== native{displayKeyboardPhoto(item,image:native,native:true)}
            }else{scheduleFullKeyboardPhoto(item)}
        }
    }
    func runKeyboardPhotoDecode(){
        guard !photoKeyboardBusy,let item=photoKeyboardPending else{return}
        photoKeyboardPending=nil;photoKeyboardBusy=true
        let epoch=photoKeyboardEpoch
        photoForegroundQueue.async{[weak self] in
            let start=ProcessInfo.processInfo.systemUptime
            let image=Self.decodedPhoto(item.url,maxPixel:2048)
            let ms=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.photoKeyboardBusy=false
                self.debugEvent("photo-decode ext="+item.url.pathExtension.lowercased()+" stage=preview ms="+String(ms))
                if let image{
                    self.photoDecodeCache.setObject(image,forKey:item.id as NSString,cost:self.photoPreviewCost(image))
                    if self.photoKeyboardEpoch==epoch,self.photoKeyboardTarget?.id==item.id,self.photoNativeCache.object(forKey:item.id as NSString)==nil{
                        self.displayKeyboardPhoto(item,image:image)
                        self.warmPhotoNeighbors(item)
                    }
                }else if self.photoKeyboardEpoch==epoch,self.photoKeyboardTarget?.id==item.id{
                    self.photoKeyboardTarget=nil;self.status="Cannot open image";self.notePhotoInteraction()
                }
                self.runKeyboardPhotoDecode()
            }
        }
    }
    func scheduleFullKeyboardPhoto(_ item:MediaEntry){
        photoFullTimer?.invalidate();photoFullTimer=nil
        guard !photoKeyHeld else{return}
        guard photoNativeCache.object(forKey:item.id as NSString)==nil else{return}
        if photoFullInFlightID==item.id,photoFullInFlightEpoch==photoKeyboardEpoch{return}
        // Settle 0.55s before decoding unscaled 48MP so clicking Next/arrows stays silky-smooth.
        let epoch=photoKeyboardEpoch
        let timer=Timer(timeInterval:0.55,repeats:false){[weak self] _ in
            guard let self,self.photoKeyboardEpoch==epoch,self.photoKeyboardTarget?.id==item.id,!self.photoKeyHeld else{return}
            self.photoFullTimer=nil
            self.photoFullPending=item
            self.runFullKeyboardPhoto()
        }
        photoFullTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func runFullKeyboardPhoto(){
        guard !photoFullBusy,let item=photoFullPending else{return}
        photoFullPending=nil;photoFullBusy=true;photoFullInFlightID=item.id
        let epoch=photoKeyboardEpoch;photoFullInFlightEpoch=epoch
        photoFullQueue.async{[weak self] in
            let start=ProcessInfo.processInfo.systemUptime
            let full=Self.decodedPhoto(item.url,maxPixel:nil)
            let ms=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return};self.photoFullBusy=false;self.photoFullInFlightID=nil;self.photoFullInFlightEpoch=nil
                self.debugEvent("photo-decode ext="+item.url.pathExtension.lowercased()+" stage=native ms="+String(ms))
                if let full{
                    if self.photoKeyboardEpoch==epoch{
                        let cost=self.photoPreviewCost(full)
                        if cost<=96*1024*1024{self.photoNativeCache.setObject(full,forKey:item.id as NSString,cost:cost)}
                    }
                    if self.photoKeyboardEpoch==epoch,self.photoKeyboardTarget?.id==item.id,self.current?.kind == .photos{
                        self.photoKeyboardPresentedID=item.id;self.photo=full
                        if self.current?.id != item.id{self.current=item}
                        if self.status != "Photo"{self.status="Photo"}
                        self.notePhotoInteraction()
                        self.debugEvent("photo-present ext="+item.url.pathExtension.lowercased()+" stage=native request-ms="+String(Int(max(0,ProcessInfo.processInfo.systemUptime-self.photoRequestedAt)*1000)))
                        self.warmPhotoNeighbors(item)
                    }
                }else if self.photoKeyboardEpoch==epoch,self.photoKeyboardTarget?.id==item.id,self.photo==nil{
                    self.status="Cannot open image"
                }
                if !self.photoKeyHeld{self.runFullKeyboardPhoto()}
            }
        }
    }
    func notePhotoInteraction(){
        guard current?.kind == .photos else{return}
        photoHistoryTimer?.invalidate();photoHistoryTimer=nil
        guard let item=current,photo != nil,item.id != lastRecordedPhotoID,photoKeyboardTarget==nil || photoKeyboardTarget?.id==item.id else{return}
        let timer=Timer(timeInterval:3,repeats:false){[weak self] _ in
            guard let self,self.current?.id==item.id,self.photo != nil,self.photoKeyboardTarget==nil || self.photoKeyboardTarget?.id==item.id else{return}
            self.photoHistoryTimer=nil
            self.lastRecordedPhotoID=item.id
            self.recordRecentItem(item)
            guard !OMPLaunchFlags.ci,item.url.isFileURL else{return}
            self.noteHabit(item)
            if let data=try? JSONEncoder().encode(item){OMPPlaybackSessionStore.save(data,position:0)}
        }
        photoHistoryTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func cancelPhotoHistory(){
        photoHistoryTimer?.invalidate();photoHistoryTimer=nil;lastRecordedPhotoID=nil
    }
    func cachedPhotoImage(_ item:MediaEntry)->NSImage?{
        let key=item.id as NSString
        return photoNativeCache.object(forKey:key) ?? photoDecodeCache.object(forKey:key)
    }
    func photoImage(_ item:MediaEntry)->NSImage?{
        if let cached=cachedPhotoImage(item){return cached}
        if item.url.ompIsAndroidStream{
            requestPhotoDecode(item,maxPixel:2400)
            return OMPAndroidThumbnailCache.shared.cachedImage(forObjectURL:item.url)
        }
        // Slideshow transitions must never decode a cold image on the main
        // thread. Return the thumbnail immediately and let the visible-photo
        // request below publish the decoded preview when it is ready.
        if slideshowRunning{
            requestPhotoDecode(item)
            return OMPMediaThumbnail.cached(item.id)
        }
        return NSImage(contentsOf:item.url)
    }
    func photoPreviewCost(_ image:NSImage)->Int{
        image.representations.map{max(1,$0.pixelsWide)*max(1,$0.pixelsHigh)*4}.max() ?? 4*1024*1024
    }
    private func requestPhotoDecode(_ item:MediaEntry,maxPixel:Int=2048,neighborEpoch:UInt64?=nil){
        guard item.kind == .photos,item.url.isFileURL || item.url.ompIsAndroidStream else{return}
        let key=item.id
        let maxPending=slideshowRunning ? 8:6
        guard cachedPhotoImage(item)==nil,photoDecodePending.count<maxPending,photoDecodePending.insert(key).inserted else{return}
        let url=item.url
        photoDecodeQueue.async{[weak self] in
            if let expected=neighborEpoch,self?.currentPhotoNeighborEpoch() != expected{
                DispatchQueue.main.async{[weak self] in self?.photoDecodePending.remove(key)}
                return
            }
            let decoded=Self.decodedPhoto(url,maxPixel:maxPixel)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.photoDecodePending.remove(key)
                guard let image=decoded else{
                    if self.current?.id==key && url.ompIsAndroidStream && self.photo==nil{
                        self.status="Cannot open image"
                    }
                    return
                }
                self.photoDecodeCache.setObject(image,forKey:key as NSString,cost:self.photoPreviewCost(image))
                self.slideshowPortraitCache[key]=image.size.height>image.size.width
                if self.current?.id==key && (url.ompIsAndroidStream || (self.slideshowRunning && self.photo==nil)){
                    self.photo=image
                    self.status="Photo"
                    self.notePhotoInteraction()
                    if self.slideshowRunning{self.prepareSlideshowFrame()}
                }else if self.slideshowRunning && self.slideshowPairPortraits && self.slideshowCompanion==nil && self.photo != nil{
                    self.prepareSlideshowFrame()
                }
            }
        }
    }
    func warmPhotoNeighbors(_ item:MediaEntry,direction:Int=1){
        guard item.kind == .photos else{return}
        let epoch=bumpPhotoNeighborEpoch()
        let rows=(slideshowRunning && !slideshowRows.isEmpty) ? slideshowRows : navigationList(item).filter{$0.kind == .photos}
        guard let index=rows.firstIndex(where:{$0.id==item.id}) else{return}
        let offsets=slideshowRunning ? [direction,direction*2,direction*3,direction*4,-direction] : [direction,direction*2,-direction,direction*3]
        for offset in offsets{
            var i=index+offset
            if !rows.indices.contains(i){guard (slideshowRunning ? slideshowLoop : repeatMode == .all),!rows.isEmpty else{continue};i=(i%rows.count+rows.count)%rows.count}
            let target=rows[i]
            guard target.id != item.id else{continue}
            requestPhotoDecode(target,neighborEpoch:epoch)
        }
    }
    func preserveMusicForPhotos(){
        guard photoMusic==nil,let current,current.kind == .music else{return}
        cancelTrackTransition();cancelSeekFade()
        photoMusic=current;photoMusicQueue=LibraryTools.backgroundMusicQueue(navigationList(current),current:current)
        photoMusicPlaying=player.isPlaying;photoMusicElapsed=elapsed;photoMusicDuration=duration
        photoMusicObserved=observedPlayback || player.isPlaying;photoMusicEndHandled=endHandled;photoMusicStart=Date()
    }
    func clearPhotoMusic(){
        // Ordinary music/video switches have no photo background audio to
        // clear. Avoid four redundant ObservableObject notifications.
        if photoMusic != nil{photoMusic=nil}
        if !photoMusicQueue.isEmpty{photoMusicQueue=[]}
        if photoMusicPlaying{photoMusicPlaying=false}
        if photoMusicElapsed != 0{photoMusicElapsed=0}
        if photoMusicDuration != 0{photoMusicDuration=0}
        photoMusicObserved=false;photoMusicEndHandled=false
    }
    func stopPhotoMusic(){
        guard photoMusic != nil else{return}
        resetEndDetection();clearPhotoMusic();player.stop();player.media=nil
    }
    var selectedPhotoMusicIDs:[String]{photoMusicQueue.map(\.id)}
    func setPhotoMusicQueue(_ entries:[MediaEntry]){
        guard current?.kind == .photos else{return}
        let rows=OMPPlaylistTools.unique(entries.filter{$0.kind == .music && $0.url.isFileURL && FileManager.default.fileExists(atPath:$0.url.path)})
        guard let first=rows.first else{return}
        photoMusicQueue=rows;playPhotoMusic(first)
    }
    func choosePhotoMusic(){
        guard current?.kind == .photos else{return}
        let picker=NSOpenPanel();picker.allowsMultipleSelection=true;picker.canChooseDirectories=false
        picker.allowedContentTypes=[.audio]
        guard picker.runModal() == .OK else { return }
        let rows=OMPPlaylistTools.unique(picker.urls.map{MediaEntry(url:$0)}.filter{$0.kind == .music})
        setPhotoMusicQueue(rows)
    }
    func playPhotoMusic(_ item:MediaEntry){
        guard current?.kind == .photos,item.kind == .music else{return}
        resetEndDetection();player.stop();photoMusic=item;photoMusicObserved=false;photoMusicEndHandled=false;photoMusicStart=Date()
        photoMusicElapsed=0;photoMusicDuration=0
        player.media=makeMedia(item);armEndDetection();player.play();player.rate=speed;applyVolume()
        photoMusicPlaying=true
    }
    func togglePhotoMusic(){
        guard let item=photoMusic else{choosePhotoMusic();return}
        if photoMusicEndHandled{playPhotoMusic(item)}
        else if player.isPlaying{userPausedPlayback=true;player.pause();photoMusicPlaying=false}
        else{userPausedPlayback=false;audioClockChanged=Date();player.play();player.rate=speed;photoMusicPlaying=true}
    }
    func seekPhotoMusic(_ value:Double){
        guard photoMusic != nil,photoMusicDuration>0,player.isSeekable,value.isFinite else{return}
        audioSeekUntil=Date().addingTimeInterval(1.5);audioClockPosition=value;audioClockChanged=Date()
        player.position=Float(max(0,min(1,value/photoMusicDuration)))
    }
    func nextPhotoMusic(automatic:Bool=false){
        guard let item=photoMusic else{return}
        if automatic && repeatMode == .stopAfterCurrent{
            photoMusicEndHandled=true;userPausedPlayback=true
            endObserver.invalidate();endEventGeneration=UUID()
            if player.isPlaying || player.state == .paused{player.stop()}
            photoMusicPlaying=false;photoMusicElapsed=max(photoMusicElapsed,photoMusicDuration)
            return
        }
        if automatic && repeatMode == .one{playPhotoMusic(item);return}
        let candidates=LibraryTools.shuffleCandidates(photoMusicQueue,current:item)
        if shuffle,let target=candidates.randomElement(){playPhotoMusic(target);return}
        if let target=LibraryTools.nextEntry(photoMusicQueue,current:item,repeatMode:repeatMode,automatic:automatic){playPhotoMusic(target)}
        else if repeatMode == .all{playPhotoMusic(item)}
        else if automatic{photoMusicEndHandled=true;photoMusicPlaying=false}
    }
    func previousPhotoMusic(){
        guard let item=photoMusic,let index=photoMusicQueue.firstIndex(where:{$0.id==item.id}) else{return}
        if index>0{playPhotoMusic(photoMusicQueue[index-1])}
        else if repeatMode == .all,let last=photoMusicQueue.last{playPhotoMusic(last)}
        else{playPhotoMusic(item)}
    }
    func refreshPhotoMusic(){
        guard photoMusic != nil else{return}
        let actual=max(0,Double(player.time.intValue)/1000)
        let length=max(OMPPlaybackEndObserver.duration(player),max(0,Double(player.media?.length.intValue ?? 0)/1000))
        if abs(photoMusicElapsed-actual)>0.015{photoMusicElapsed=actual}
        if length>0,photoMusicDuration != length{photoMusicDuration=length}
        let running=player.isPlaying
        if photoMusicPlaying != running{photoMusicPlaying=running}
        if running{photoMusicObserved=true}
        let state=player.state
        let stalled=audioClockStalled(actual)
        let terminal=state == .ended || (state == .stopped && photoMusicObserved)
        let fallback=LibraryTools.audioEndFallback(observed:photoMusicObserved,handled:photoMusicEndHandled,userPaused:userPausedPlayback,seeking:Date()<audioSeekUntil,buffering:state == .buffering || state == .opening || state == .error,running:running,position:audioClockPosition,length:photoMusicDuration,stalledFor:stalled)
        if !photoMusicEndHandled,!userPausedPlayback,Date().timeIntervalSince(photoMusicStart)>0.3,(!running && terminal) || fallback{
            photoMusicEndHandled=true;nextPhotoMusic(automatic:true)
        }
    }
    func availableSlideshowItems(includeVideos:Bool)->Int{
        guard let current,(current.kind == .photos || (includeVideos && current.kind == .video)) else{return 0}
        return LibraryTools.slideshowItems(navigationList(current),current:current,includeVideos:includeVideos).count
    }
    var availableSlideshowPhotos:Int{
        availableSlideshowItems(includeVideos:slideshowIncludeVideos)
    }
    func startSlideshow(interval:Double,random:Bool,loop:Bool,pairPortraits:Bool,effect:String,includeVideos:Bool=true,videoAudioMode:String="duck"){
        guard let current,(current.kind == .photos || (includeVideos && current.kind == .video)) else{return}
        stopSlideshow()
        let audioMode=LibraryTools.slideshowVideoAudioMode(videoAudioMode)
        var rows=LibraryTools.slideshowItems(navigationList(current),current:current,includeVideos:includeVideos)
        rows=rows.filter{$0.url.ompIsAndroidStream || ($0.url.isFileURL && FileManager.default.fileExists(atPath:$0.url.path))}
        guard rows.count>1 else{return}
        if !current.url.ompIsAndroidStream,let data=try? JSONEncoder().encode(rows){UserDefaults.standard.set(data,forKey:"media.slideshow.lastPhotos.v1")}
        slideshowEffectPreference=effect
        slideshowCurrentEffect=LibraryTools.slideshowEffect(effect)
        slideshowIncludeVideos=includeVideos
        slideshowVideoAudioMode=audioMode
        if random{rows=[current]+rows.filter{$0.id != current.id}.shuffled()}
        slideshowRows=rows
        slideshowIndex=rows.firstIndex(where:{$0.id==current.id}) ?? 0
        slideshowCount=rows.count;slideshowInterval=max(1,min(60,interval));slideshowLoop=loop
        slideshowPairPortraits=pairPortraits;slideshowFrameStarts=[]
        slideshowTransitionBusy=false;slideshowPendingSteps=0
        slideshowEpoch=UUID()
        slideshowStepSerial &+= 1
        slideshowRunning=true
        if current.kind == .video{
            applySlideshowAudioForVideo()
            applyVolume()
            warmSlideshowNeighbors()
        }else{
            warmPhotoNeighbors(current)
            prewarmSlideshowPortraitFlags()
            prepareSlideshowFrame();warmSlideshowNeighbors();armSlideshow()
        }
    }
    private func prewarmSlideshowPortraitFlags(){
        let snapshot=slideshowRows
        let epoch=slideshowEpoch
        let known=Set(slideshowPortraitCache.keys)
        // Run on a detached background task so EXIF probes never block photoDecodeQueue.
        Task.detached(priority:.background){[weak self] in
            var discovered:[String:Bool]=[:]
            discovered.reserveCapacity(min(snapshot.count,512))
            for entry in snapshot where entry.kind == .photos && entry.url.isFileURL && !entry.url.ompIsAndroidStream && !known.contains(entry.id){
                if let source=CGImageSourceCreateWithURL(entry.url as CFURL,nil),
                   let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
                   let w=props[kCGImagePropertyPixelWidth as String] as? NSNumber,
                   let h=props[kCGImagePropertyPixelHeight as String] as? NSNumber{
                    let ori=(props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
                    discovered[entry.id]=LibraryTools.portraitPhoto(width:w.doubleValue,height:h.doubleValue,orientation:ori)
                }
            }
            guard !discovered.isEmpty else{return}
            let batch=discovered
            await MainActor.run{
                guard let self,self.slideshowRunning,self.slideshowEpoch==epoch else{return}
                for (k,v) in batch where self.slideshowPortraitCache[k]==nil{
                    self.slideshowPortraitCache[k]=v
                }
            }
        }
    }
    func boundedNextPortraitIndex(after index:Int)->Int?{
        let count=slideshowRows.count
        var uncachedProbes=0
        return LibraryTools.nextPortraitIndex(after:index,count:count){idx in
            let row=slideshowRows[idx]
            guard row.kind == .photos else{return false}
            if let cached=slideshowPortraitCache[row.id]{return cached}
            guard uncachedProbes<16 else{return false}
            uncachedProbes+=1
            return isPortrait(row)
        }
    }
    func isPortrait(_ entry:MediaEntry)->Bool{
        guard entry.kind == .photos else{return false}
        if let cached=slideshowPortraitCache[entry.id]{return cached}
        var portrait=false
        if entry.url.ompIsAndroidStream{
            if let img=cachedPhotoImage(entry) ?? OMPAndroidThumbnailCache.shared.cachedImage(forObjectURL:entry.url){
                portrait=img.size.height>img.size.width
                slideshowPortraitCache[entry.id]=portrait
            }else{
                requestPhotoDecode(entry)
            }
            return portrait
        }
        if let source=CGImageSourceCreateWithURL(entry.url as CFURL,nil),
           let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
           let w=props[kCGImagePropertyPixelWidth as String] as? NSNumber,
           let h=props[kCGImagePropertyPixelHeight as String] as? NSNumber{
            let orientation=(props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
            portrait=LibraryTools.portraitPhoto(width:w.doubleValue,height:h.doubleValue,orientation:orientation)
        }else if let image=NSImage(contentsOf:entry.url){
            portrait=image.size.height>image.size.width
        }
        slideshowPortraitCache[entry.id]=portrait
        return portrait
    }
    func setSlideshowPairing(_ enabled:Bool){
        slideshowPairPortraits=enabled
        slideshowPairedStartIndex=nil
        if slideshowRunning{prepareSlideshowFrame()}
    }
    private func stopSlideshowVideoMusic(){
        if let bg=slideshowVideoMusicPlayer{bg.stop();bg.media=nil}
        slideshowVideoMusicPlayer=nil
    }
    private func applySlideshowAudioForVideo(){
        guard let bgEntry=photoMusic else{return}
        let pos=max(0,photoMusicElapsed)
        let wasPlaying=photoMusicPlaying || player.isPlaying
        slideshowSavedMusic=(entry:bgEntry,position:pos,wasPlaying:wasPlaying)
        photoMusicPlaying=false
        guard wasPlaying else{return}
        if slideshowVideoAudioMode == "pause-music"{return}
        let bg=slideshowVideoMusicPlayer ?? VLCMediaPlayer()
        slideshowVideoMusicPlayer=bg
        bg.stop()
        bg.media=VLCMedia(url:bgEntry.url)
        let baseGain=systemVolumeActive ? 1.0 : max(0,min(1,volume))
        let musicFactor=slideshowVideoAudioMode == "duck" ? 0.22 : 1.0
        bg.audio?.volume=Int32(max(0,min(100,(baseGain*musicFactor*100).rounded())))
        bg.play()
        if pos>0.2,photoMusicDuration>0{bg.position=Float(max(0,min(1,pos/photoMusicDuration)))}
    }
    private func restorePhotoMusicAfterVideo(){
        var resumePos=slideshowSavedMusic?.position ?? photoMusicElapsed;let resumeDuration=photoMusicDuration
        if let bg=slideshowVideoMusicPlayer{
            let bgTime=Double(bg.time.intValue)/1000.0
            if bgTime.isFinite && bgTime>0{resumePos=bgTime}
            bg.stop();bg.media=nil
            slideshowVideoMusicPlayer=nil
        }
        guard let saved=slideshowSavedMusic else{return}
        slideshowSavedMusic=nil
        photoMusic=saved.entry
        photoMusicElapsed=resumePos
        if saved.wasPlaying{
            playPhotoMusic(saved.entry)
            if resumePos>0.2,resumeDuration>0{player.position=Float(max(0,min(1,resumePos/resumeDuration)))}
        }
    }
    func prepareSlideshowFrame(){
        defer{if castPhotoMode{sendCastPhoto()}}
        guard current?.kind == .photos,slideshowPairPortraits,slideshowRows.indices.contains(slideshowIndex),let photo else{
            if slideshowCompanion != nil{slideshowCompanion=nil}
            if slideshowFrameSpan != 1{slideshowFrameSpan=1}
            slideshowPairedStartIndex=nil
            return
        }
        // Already paired cleanly for this exact slide index — do not clear & re-set (prevents flicker).
        if slideshowPairedStartIndex == slideshowIndex && slideshowCompanion != nil && slideshowFrameSpan == 2{
            return
        }
        let a=slideshowRows[slideshowIndex]
        guard a.kind == .photos,(isPortrait(a) || photo.size.height>photo.size.width) else{
            if slideshowCompanion != nil{slideshowCompanion=nil}
            if slideshowFrameSpan != 1{slideshowFrameSpan=1}
            slideshowPairedStartIndex=nil
            return
        }
        let next=slideshowIndex+1
        guard let match=boundedNextPortraitIndex(after:slideshowIndex) else{
            if slideshowCompanion != nil{slideshowCompanion=nil}
            if slideshowFrameSpan != 1{slideshowFrameSpan=1}
            slideshowPairedStartIndex=nil
            return
        }
        let companionEntry=slideshowRows[match]
        guard let companion=cachedPhotoImage(companionEntry) else{
            if slideshowCompanion != nil{slideshowCompanion=nil}
            if slideshowFrameSpan != 1{slideshowFrameSpan=1}
            slideshowPairedStartIndex=nil
            let expectedIndex=slideshowIndex,expectedEpoch=slideshowEpoch
            let url=companionEntry.url,key=companionEntry.id
            if url.isFileURL,!url.ompIsAndroidStream,!slideshowPrefetchPending.contains(key){
                slideshowPrefetchPending.insert(key)
                photoDecodeQueue.async{[weak self] in
                    let img=Self.decodedPhoto(url,maxPixel:2048)
                    DispatchQueue.main.async{[weak self] in
                        guard let self else{return}
                        self.slideshowPrefetchPending.remove(key)
                        if let img{self.photoDecodeCache.setObject(img,forKey:key as NSString,cost:self.photoPreviewCost(img))}
                        if self.slideshowRunning,self.slideshowPairPortraits,self.slideshowEpoch==expectedEpoch,self.slideshowIndex==expectedIndex{
                            self.prepareSlideshowFrame()
                        }
                    }
                }
            }else{
                requestPhotoDecode(companionEntry)
            }
            warmPhotoNeighbors(a)
            return
        }
        if match != next{
            let entry=slideshowRows.remove(at:match)
            slideshowRows.insert(entry,at:next)
        }
        slideshowPairedStartIndex=slideshowIndex
        if slideshowCompanion !== companion{slideshowCompanion=companion}
        if slideshowFrameSpan != 2{slideshowFrameSpan=2}
    }
    private func warmSlideshowNeighbors(){
        guard slideshowRunning,!slideshowRows.isEmpty else{return}
        let count=slideshowRows.count
        var indices:[Int]=[]
        for off in [1,2,3,4,-1]{
            var idx=slideshowIndex+off
            if !slideshowRows.indices.contains(idx){
                guard slideshowLoop else{continue}
                idx=(idx%count+count)%count
            }
            if !indices.contains(idx){indices.append(idx)}
        }
        if slideshowPairPortraits{
            let probeStart=min(count-1,slideshowIndex+slideshowFrameSpan)
            if slideshowRows.indices.contains(probeStart),
               let pMatch=boundedNextPortraitIndex(after:probeStart),
               !indices.contains(pMatch){
                indices.append(pMatch)
            }
        }
        for idx in indices{
            let item=slideshowRows[idx]
            guard item.kind == .photos,item.url.isFileURL,!item.url.ompIsAndroidStream,
                  photoDecodeCache.object(forKey:item.id as NSString)==nil,
                  photoNativeCache.object(forKey:item.id as NSString)==nil,
                  slideshowPrefetchPending.count<6,
                  slideshowPrefetchPending.insert(item.id).inserted else{continue}
            let url=item.url,key=item.id
            photoDecodeQueue.async{[weak self] in
                let img=Self.decodedPhoto(url,maxPixel:2048)
                DispatchQueue.main.async{[weak self] in
                    guard let self else{return}
                    self.slideshowPrefetchPending.remove(key)
                    if let img{self.photoDecodeCache.setObject(img,forKey:key as NSString,cost:self.photoPreviewCost(img))}
                }
            }
        }
    }
    private func presentSlideshowPhoto(index:Int,target:MediaEntry,image:NSImage,companion:(match:Int,image:NSImage)?,effect:String,returningFromVideo:Bool){
        if returningFromVideo{
            player.stop();player.media=nil;playing=false
        }
        enrichmentTask?.cancel();subtitleTask?.cancel()
        playing=false;elapsed=0;duration=0;pendingResume=nil
        slideshowIndex=index
        if let companion{
            let next=index+1
            if companion.match != next,slideshowRows.indices.contains(companion.match),next<=slideshowRows.count{
                let entry=slideshowRows.remove(at:companion.match)
                slideshowRows.insert(entry,at:min(next,slideshowRows.count))
            }
            slideshowPairedStartIndex=index
            slideshowCompanion=companion.image
            slideshowFrameSpan=2
        }else{
            slideshowPairedStartIndex=nil
            slideshowCompanion=nil
            slideshowFrameSpan=1
        }
        slideshowCurrentEffect=effect
        photo=image
        current=target
        slideshowStepSerial &+= 1
        status="Photo"
        notePhotoInteraction()
        if returningFromVideo{restorePhotoMusicAfterVideo()}
        if castPhotoMode{sendCastPhoto()}
        warmSlideshowNeighbors()
        armSlideshow()
    }
    private func releaseSlideshowStep(delay:Double){
        DispatchQueue.main.asyncAfter(deadline:.now()+delay){[weak self] in
            guard let self,self.slideshowRunning else{return}
            self.slideshowTransitionBusy=false
            guard self.slideshowPendingSteps != 0 else{return}
            let nextDir=self.slideshowPendingSteps > 0 ? 1:-1
            self.slideshowPendingSteps -= nextDir
            self.stepSlideshow(nextDir)
        }
    }
    func armSlideshow(){
        slideshowTimer?.invalidate();slideshowTimer=nil
        guard slideshowRunning,current?.kind == .photos else{return}
        let timer=Timer(timeInterval:slideshowInterval,repeats:false){[weak self] _ in self?.stepSlideshow(1)}
        slideshowTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func stopSlideshow(){
        slideshowTimer?.invalidate();slideshowTimer=nil
        slideshowEpoch=UUID()
        slideshowPrefetchPending.removeAll()
        stopSlideshowVideoMusic()
        slideshowSavedMusic=nil
        let wasRunning=slideshowRunning
        // Media selection can call this more than once even when no
        // slideshow is active. Avoid publishing unchanged presentation values.
        if slideshowRunning{slideshowRunning=false}
        if !slideshowRows.isEmpty{slideshowRows=[]}
        if slideshowCount != 0{slideshowCount=0}
        if slideshowIndex != 0{slideshowIndex=0}
        if slideshowCompanion != nil{slideshowCompanion=nil}
        if slideshowFrameSpan != 1{slideshowFrameSpan=1}
        slideshowPairedStartIndex=nil
        if !slideshowFrameStarts.isEmpty{slideshowFrameStarts=[]}
        if !slideshowPortraitCache.isEmpty{slideshowPortraitCache=[:]}
        slideshowTransitionBusy=false
        slideshowPendingSteps=0
        if wasRunning{applyVolume()}
    }
    func stepSlideshow(_ delta:Int,skipped:Int=0){
        guard slideshowRunning,!slideshowRows.isEmpty,
              let activeKind=current?.kind,(activeKind == .photos || (slideshowIncludeVideos && activeKind == .video)) else{stopSlideshow();return}
        let direction=delta < 0 ? -1:1
        if slideshowTransitionBusy{
            slideshowPendingSteps=max(-8,min(8,slideshowPendingSteps+direction))
            return
        }
        slideshowTransitionBusy=true
        let count=slideshowRows.count
        var i:Int
        if direction<0{
            if let previous=slideshowFrameStarts.popLast(){i=previous}
            else if slideshowIndex>0{i=slideshowIndex-1}
            else if slideshowLoop{i=count-1}
            else{slideshowTransitionBusy=false;slideshowPendingSteps=0;armSlideshow();return}
        }else{
            i=slideshowIndex+slideshowFrameSpan
            if i>=count{guard slideshowLoop else{stopSlideshow();return};i=0}
            slideshowFrameStarts.append(slideshowIndex)
            if slideshowFrameStarts.count>count{slideshowFrameStarts.removeFirst()}
        }
        let nextEffect=LibraryTools.slideshowEffect(slideshowEffectPreference,previous:slideshowCurrentEffect)
        let target=slideshowRows[i]
        slideshowTimer?.invalidate();slideshowTimer=nil
        if target.kind == .video{
            slideshowIndex=i;slideshowPairedStartIndex=nil;slideshowCompanion=nil;slideshowFrameSpan=1
            slideshowCurrentEffect=nextEffect
            slideshowStepSerial &+= 1
            if current?.kind == .photos{applySlideshowAudioForVideo()}
            slideshowStepping=true
            loadNow(target,restartFromBeginning:true)
            slideshowStepping=false
            applyVolume()
            warmSlideshowNeighbors()
            releaseSlideshowStep(delay:0.08)
        }else if target.url.ompIsAndroidStream{
            slideshowIndex=i;slideshowPairedStartIndex=nil;slideshowCompanion=nil;slideshowFrameSpan=1
            slideshowCurrentEffect=nextEffect
            let returningFromVideo=current?.kind == .video
            if returningFromVideo{player.stop();player.media=nil;playing=false}
            warmPhotoNeighbors(target)
            slideshowStepping=true
            load(target)
            slideshowStepping=false
            slideshowStepSerial &+= 1
            if returningFromVideo{restorePhotoMusicAfterVideo()}
            prepareSlideshowFrame();armSlideshow()
            releaseSlideshowStep(delay:0.08)
        }else{
            let returningFromVideo=current?.kind == .video
            var companionSpec:(match:Int,entry:MediaEntry)?=nil
            if slideshowPairPortraits,isPortrait(target),
               let match=boundedNextPortraitIndex(after:i),
               slideshowRows[match].url.isFileURL,!slideshowRows[match].url.ompIsAndroidStream{
                companionSpec=(match,slideshowRows[match])
            }
            let cachedPrimary=cachedPhotoImage(target)
            let cachedCompanion=companionSpec.flatMap{cachedPhotoImage($0.entry)}
            if let primary=cachedPrimary,(companionSpec==nil || cachedCompanion != nil){
                let pair=companionSpec.flatMap{spec in cachedCompanion.map{(spec.match,$0)}}
                presentSlideshowPhoto(index:i,target:target,image:primary,companion:pair,effect:nextEffect,returningFromVideo:returningFromVideo)
                releaseSlideshowStep(delay:0.06)
                return
            }
            let epoch=UUID()
            slideshowEpoch=epoch
            let url=target.url,key=target.id
            let compMatch=companionSpec?.match
            let compURL=companionSpec?.entry.url
            let compKey=companionSpec?.entry.id
            photoForegroundQueue.async{[weak self] in
                let decodedPrimary=cachedPrimary ?? Self.decodedPhoto(url,maxPixel:2048) ?? NSImage(contentsOf:url)
                let decodedCompanion:NSImage?
                if let cachedCompanion{
                    decodedCompanion=cachedCompanion
                }else if let compURL{
                    decodedCompanion=Self.decodedPhoto(compURL,maxPixel:2048) ?? NSImage(contentsOf:compURL)
                }else{
                    decodedCompanion=nil
                }
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.slideshowRunning,self.slideshowEpoch==epoch else{return}
                    if let image=decodedPrimary ?? OMPMediaThumbnail.cached(key){
                        if cachedPrimary==nil{
                            self.photoDecodeCache.setObject(image,forKey:key as NSString,cost:self.photoPreviewCost(image))
                        }
                        if cachedCompanion==nil,let compKey,let compImg=decodedCompanion{
                            self.photoDecodeCache.setObject(compImg,forKey:compKey as NSString,cost:self.photoPreviewCost(compImg))
                        }
                        let portraitPrimary=self.isPortrait(target) || OMPSlideshowPairLayout.pixelSize(image).height>OMPSlideshowPairLayout.pixelSize(image).width
                        let pair:(Int,NSImage)?=(self.slideshowPairPortraits && portraitPrimary) ? compMatch.flatMap{m in decodedCompanion.map{(m,$0)}}:nil
                        self.presentSlideshowPhoto(index:i,target:target,image:image,companion:pair,effect:nextEffect,returningFromVideo:returningFromVideo)
                        self.releaseSlideshowStep(delay:0.06)
                    }else if skipped+1<count{
                        self.slideshowIndex=i;self.slideshowPairedStartIndex=nil;self.slideshowCompanion=nil;self.slideshowFrameSpan=1
                        self.slideshowTransitionBusy=false
                        self.stepSlideshow(direction,skipped:skipped+1)
                    }else{
                        self.slideshowIndex=i;self.slideshowPairedStartIndex=nil;self.slideshowCompanion=nil;self.slideshowFrameSpan=1
                        self.photo=nil;self.current=target;self.status="Cannot open image"
                        self.slideshowTransitionBusy=false;self.slideshowPendingSteps=0
                        self.armSlideshow()
                    }
                }
            }
        }
    }
    var cover:NSImage?{
        get{coverState.image}
        set{coverState.setImage(newValue)}
    }
}
