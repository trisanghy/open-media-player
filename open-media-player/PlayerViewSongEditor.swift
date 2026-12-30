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
    @ViewBuilder var songEditorTabContent:some View{
        if editorTab=="type"{lyricTypographyControls(standalone:false)}
        else{songEditorLyricsSearch}
    }
    var songEditorLyricsSearch:some View{
        VStack(alignment:.leading,spacing:10){
            Label(I18n.text("Find lyrics"),systemImage:"magnifyingglass").font(.headline)
            HStack(spacing:10){
                TextField(I18n.text("Search all artists and versions"),text:songEditorState.binding(\.lyricQuery))
                    .textFieldStyle(.plain).padding(10)
                    .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                    .onSubmit{searchManualLyrics()}
                Button(action:searchManualLyrics){Label(I18n.text("Find lyrics"),systemImage:"magnifyingglass").padding(.vertical,8).padding(.horizontal,4)}
                    .buttonStyle(OMPSidebarActionStyle(prominent:true))
                    .disabled(lyricQuery.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || lyricSearching)
                if lyricSearching{ProgressView().controlSize(.small)}
            }
            HStack{
                Text(uiLanguage=="vi" ? "Nhiều từ khóa: cách nhau bằng ;":"Multiple keywords: separate with ;").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !lyricResults.isEmpty{
                    Text("\(lyricResults.count)").font(.caption).monospacedDigit()
                    Button{lyricResults=[];lyricSelectedID=nil;lyricUseTiming=false}label:{Label(I18n.text("Clear results"),systemImage:"trash").padding(.vertical,5)}.buttonStyle(OMPSidebarActionStyle()).disabled(lyricSearching)
                }
            }
            Toggle(I18n.text("Use synced timestamps"),isOn:songEditorState.binding(\.lyricUseTiming))
                .disabled(lyricResults.first(where:{$0.id==lyricSelectedID})?.hasTiming != true)
            Text(I18n.text("Other recordings may need lyric timing adjustments.")).font(.caption).foregroundStyle(.secondary)
            if !lyricSearchMessage.isEmpty{Text(I18n.text(lyricSearchMessage)).font(.caption)}
            if !lyricResults.isEmpty{
                OMPScrollView{
                    LazyVStack(alignment:.leading,spacing:5){
                        ForEach(lyricResults){row in songEditorLyricRow(row)}
                    }
                }
 
            }
        }
    }
    func songEditorLyricRow(_ row:OMPManualLyric)->some View{
        Button{
            lyricSelectedID=row.id
            let length=editingSong?.id==state.current?.id ? state.duration:0
            lyricUseTiming=row.hasTiming && EnrichmentTools.artistSimilarity(row.artist,manualArtist)>=0.65 && EnrichmentTools.durationCompatible(length,row.duration,title:EnrichmentTools.titleSimilarity([manualTitle],row.title),artist:EnrichmentTools.artistSimilarity(row.artist,manualArtist))
        }label:{
            HStack{
                VStack(alignment:.leading,spacing:4){
                    Text(row.title).font(.headline)
                    Text(row.artist+(row.album.isEmpty ? "":" · "+row.album)).font(.caption)
                    Text(time(row.duration)+" · "+I18n.text(row.hasTiming ? "Synced lyrics":"Plain lyrics")).font(.caption2)
                        .foregroundStyle(row.hasTiming ? Color(red:0.0,green:0.76,blue:0.33):Color.primary)
                }
                Spacer()
                if lyricSelectedID==row.id{Image(systemName:"checkmark.circle.fill").foregroundStyle(accent)}
            }
            .padding(12)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(lyricSelectedID==row.id ? accent.opacity(0.15):Color.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
    }

    func chooseCommunityLyricsFile(){
        let picker=NSOpenPanel()
        picker.allowedContentTypes=["lrc","txt","srt"].compactMap{UTType(filenameExtension:$0)}+[.plainText]
        picker.allowsMultipleSelection=false;picker.canChooseDirectories=false
        guard picker.runModal() == .OK,let url=picker.url else{return}
        do{
            let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard size<=240*1024 else{throw OMPLyricsCommunity.issue(I18n.text("Lyrics file is too large"))}
            let data=try Data(contentsOf:url)
            guard let value=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16) else{throw CocoaError(.fileReadInapplicableStringEncoding)}
            shareCommunityLyrics(imported:true,source:value)
        }catch{NSAlert(error:error).runModal()}
    }
    func shareCommunityLyrics(imported:Bool,source:String?=nil){
        guard !sharingLyrics,let item=editingSong,item.id==state.current?.id else{return}
        let vi=uiLanguage=="vi"
        func invalid(_ message:String){
            let alert=NSAlert();alert.messageText=vi ? "Chưa thể chia sẻ lời":"Cannot share lyrics yet"
            alert.informativeText=message;alert.runModal()
        }
        guard state.duration.isFinite,(1...3600).contains(state.duration) else{
            invalid(vi ? "Chưa xác định được thời lượng bài hát hợp lệ (1–3600 giây). Hãy mở bài hát và thử lại.":"Track duration must be known and between 1 and 3600 seconds. Open the track and retry.");return
        }
        let title=manualTitle.trimmingCharacters(in:.whitespacesAndNewlines)
        let artist=manualArtist.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else{invalid(vi ? "Hãy nhập tên bài hát.":"Enter the song title.");return}
        guard !artist.isEmpty else{invalid(vi ? "Hãy nhập tên ca sĩ.":"Enter the artist name.");return}
        let parsed=imported ? importedLyricResult(source ?? importedLyricText):nil
        if imported && parsed==nil{invalid(vi ? "Tệp lời không hợp lệ. Hãy chọn LRC, SRT hoặc TXT có nội dung.":"Invalid lyrics file. Choose a nonempty LRC, SRT or TXT file.");return}
        let sourceRows=imported ? EnrichmentTools.lrc(parsed?.synced ?? ""):state.lyrics
        let unsignedRows=sourceRows.filter{!OMPLyricExport.isCredit($0.text)}
        let sungRows=unsignedRows.filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        let fallback=imported ? parsed?.plain ?? "":state.plainLyrics
        let plain=OMPLyricsCommunity.cleanPlain(OMPLyricExport.plain(sungRows,fallback))
        guard !plain.isEmpty else{
            invalid(vi ? "Bài hát chưa có lời thực tế để chia sẻ. Hãy tìm lời, lưu kết quả hoặc nhập tệp lời trước.":"No actual lyrics to share. Find and save lyrics or import a lyrics file first.");return
        }
        let duration=state.duration
        func validTime(_ row:TimedLyric,_ offset:Double)->Bool{
            row.seconds.isFinite && offset.isFinite && row.seconds-offset>=0 && row.seconds-offset<=duration+0.5
        }
        var offset=imported ? 0:state.lyricOffset
        var plainOnly=sungRows.isEmpty
        if !plainOnly,!sungRows.allSatisfy({validTime($0,offset)}){
            let bad=sungRows.filter{!validTime($0,offset)}
            let originalValid=sungRows.allSatisfy{validTime($0,0)}
            let alert=NSAlert()
            alert.messageText=vi ? "Thời gian lời nằm ngoài bài hát":"Lyric timestamps outside track"
            let firstBad=bad.first.map{String(format:"%.2f s",$0.seconds-offset)} ?? "?"
            alert.informativeText=(vi ? "Có \(bad.count) dòng vượt giới hạn sau khi áp dụng độ lệch lời (mốc đầu tiên: \(firstBad), thời lượng: \(time(duration))). Bạn có thể chia sẻ TXT hoặc kiểm tra lại đồng bộ.":"\(bad.count) lines are out of range after applying the lyric offset (first: \(firstBad), duration: \(time(duration))). Share plain lyrics or review timing.")
            if originalValid{alert.addButton(withTitle:vi ? "Dùng timestamp gốc":"Use original timestamps")}
            alert.addButton(withTitle:vi ? "Chỉ chia sẻ TXT":"Share plain lyrics")
            alert.addButton(withTitle:I18n.text("Cancel"))
            let response=alert.runModal()
            if originalValid && response == .alertFirstButtonReturn{offset=0}
            else if response == (originalValid ? .alertSecondButtonReturn:.alertFirstButtonReturn){plainOnly=true}
            else{return}
        }
        // Ignore only out-of-range empty cues. Never discard a sung line silently.
        let rows:[TimedLyric]=plainOnly ? []:unsignedRows.filter{validTime($0,offset)}
let lastSung=rows.filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.map{$0.seconds}.max()
     let rowsWithoutTrailingBlank:[TimedLyric]=lastSung.map{last in rows.filter{!($0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.seconds>last)}} ?? rows
        let synced=OMPLyricExport.lrc(rowsWithoutTrailingBlank,offset:offset)
        let creditedRows:[TimedLyric]={guard !plainOnly,let lastSung=lastSung else{return rowsWithoutTrailingBlank};if let credit=sourceRows.first(where:{OMPLyricExport.isCredit($0.text) && $0.seconds.isFinite && $0.seconds>lastSung && $0.seconds-offset>=0 && $0.seconds-offset<=duration+0.5}){return (rows+[TimedLyric(seconds:credit.seconds,text:OMPLyricExport.credit)]).sorted{$0.seconds<$1.seconds}};let lastSungPlayback=lastSung-offset;if duration>lastSungPlayback+1{let nominal=floor((duration-5)*100)/100;let creditAt=max(nominal,lastSungPlayback+0.5);if creditAt<duration{let end=floor((duration-1)*100)/100;var additions=[TimedLyric(seconds:creditAt+offset,text:OMPLyricExport.credit)];if end>creditAt{additions.append(TimedLyric(seconds:end+offset,text:""))};return (rows.filter{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || $0.seconds<creditAt+offset}+additions).sorted{$0.seconds<$1.seconds}}};return rowsWithoutTrailingBlank}()
        let signedSynced=OMPLyricExport.lrc(creditedRows,offset:offset);let hasContributorCredit=signedSynced != synced
        
        guard plain.utf8.count+max(synced.utf8.count,signedSynced.utf8.count)<=480*1024 else{
            invalid(vi ? "Dữ liệu lời vượt quá 480 KB. Hãy kiểm tra và rút gọn tệp.":"Lyrics exceed 480 KB. Check and reduce the file size.");return
        }
        let confirm=NSAlert()
        confirm.messageText=vi ? "Chia sẻ lời lên LRCLIB?":"Share lyrics to LRCLIB?"
        confirm.informativeText=title+" — "+artist+" · "+time(duration)+" · "+(synced.isEmpty ? "TXT":"LRC")+"\n\n"+(vi ? "Lời sẽ được công khai. Chỉ chia sẻ khi có quyền và đã kiểm tra đồng bộ. Chỉ giữ chữ ký cho phần lời bạn thực sự đồng bộ.":"Lyrics will be public. Share only with permission and after checking timing. Keep credit only for your own timing work.")
        // NSAlert sizes its accessory from the initial frame, not a stack's
        // eventual intrinsic size. A bounded explicit container prevents overlap.
        let accessoryWidth:CGFloat=260
        let fields=NSView(frame:NSRect(x:0,y:0,width:accessoryWidth,height:hasContributorCredit ? 82:50))
        let albumLabel=NSTextField(labelWithString:vi ? "Album (không bắt buộc)":"Album (optional)")
        albumLabel.frame=NSRect(x:0,y:fields.bounds.height-20,width:accessoryWidth,height:18)
        albumLabel.font=NSFont.systemFont(ofSize:NSFont.smallSystemFontSize)
        albumLabel.textColor = .secondaryLabelColor
        fields.addSubview(albumLabel)
        let album=NSTextField(frame:NSRect(x:0,y:hasContributorCredit ? 32:0,width:accessoryWidth,height:24))
        album.stringValue=title
        album.placeholderString=vi ? "Tự tìm nếu để trống":"Auto-detect if empty"
        fields.addSubview(album)
        let creditOption=NSButton(checkboxWithTitle:vi ? "Giữ chữ ký đóng góp":"Keep contributor credit",target:nil,action:nil)
        creditOption.state=hasContributorCredit ? .on:.off
        creditOption.isEnabled=hasContributorCredit
        if hasContributorCredit{
            creditOption.frame=NSRect(x:0,y:0,width:accessoryWidth,height:22)
            fields.addSubview(creditOption)
        }
        confirm.accessoryView=fields
        confirm.addButton(withTitle:vi ? "Xác nhận chia sẻ":"Confirm sharing")
        confirm.addButton(withTitle:I18n.text("Cancel"))
        guard confirm.runModal() == .alertFirstButtonReturn else{return}
        let payload=OMPLyricsCommunity.Payload(trackName:title,artistName:artist,albumName:album.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),duration:duration,plainLyrics:plain,syncedLyrics:creditOption.state == .on ? signedSynced:synced)
        sharingLyrics=true
        Task { @MainActor in
            defer{sharingLyrics=false}
            let alert=NSAlert()
            do{
                let receipt=try await OMPLyricsCommunity.publish(payload){records in
                    let picker=NSAlert()
                    picker.messageText=vi ? "Chọn bản thu trên LRCLIB":"Choose the LRCLIB recording"
                    picker.informativeText=vi ? "Có nhiều album hoặc bản thu cùng tên và thời lượng gần nhau. Chọn đúng bản của bạn; không cần nhập ID hoặc tên album.":"Multiple albums or recordings have similar metadata. Choose your recording; no ID or album typing is required."
                    let choices=NSPopUpButton(frame:NSRect(x:0,y:0,width:280,height:28),pullsDown:false)
                    choices.addItem(withTitle:vi ? "Chọn album / bản thu…":"Select an album / recording…")
                    for row in records{
                        let album=row.albumName?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                        let label=album.isEmpty ? (vi ? "Không có tên album":"No album name"):album
                        let seconds=Int((row.duration ?? 0).rounded())
                        let duration=String(format:"%02d:%02d",seconds/60,seconds%60)
                        let hasTiming = !OMPLyricsCommunity.songLines(row.syncedLyrics ?? "").isEmpty
                        let kind=hasTiming ? "LRC":(OMPLyricsCommunity.cleanPlain(row.plainLyrics ?? "").isEmpty ? (vi ? "Chưa có lời":"No lyrics"):"TXT")
                        choices.addItem(withTitle:"\(label) · \(duration) · \(kind)")
                    }
                    picker.accessoryView=choices
                    picker.addButton(withTitle:vi ? "Tiếp tục":"Continue")
                    picker.addButton(withTitle:vi ? "Hủy":"Cancel")
                    while picker.runModal() == .alertFirstButtonReturn{
                        let index=choices.indexOfSelectedItem-1
                        if records.indices.contains(index){return records[index]}
                    }
                    return nil
                }
                if !receipt.verifiedID {
                    alert.messageText=vi ? "LRCLIB đã tiếp nhận — chưa xác minh":"LRCLIB accepted — not verified"
                    alert.informativeText=vi ? "Máy chủ đã lưu lời (HTTP 201). Chưa xác minh được bản ghi công khai. LRCLIB có thể cần thời gian cập nhật chỉ mục hoặc cache. Bạn có thể chọn chia sẻ lại sau để chỉ kiểm tra trạng thái, ứng dụng sẽ không gửi lại cùng dữ liệu đã được tiếp nhận.":"The server saved the lyrics (HTTP 201). The public record is not verified yet. Choose Share again later to check status; the app will not upload the same accepted data again."
                    alert.addButton(withTitle:vi ? "Tìm trên LRCLIB":"Search LRCLIB")
                    alert.addButton(withTitle:vi ? "Đóng":"Close")
                    if alert.runModal() == .alertFirstButtonReturn{NSWorkspace.shared.open(receipt.url)}
                    return
                }
                alert.messageText=receipt.published ? (vi ? "Đã chia sẻ lên LRCLIB":"Shared to LRCLIB"):(vi ? "LRCLIB đã có lời cho bản thu này":"Lyrics already exist for this recording")
                alert.informativeText=(receipt.verifiedID ? (vi ? "Liên kết bản ghi LRCLIB:":"LRCLIB record link:"):(vi ? "Đã đăng; ID chưa xác minh. Dùng liên kết tra cứu:":"Published; ID not yet verified. Use lookup link:"))
                let accessory=NSView(frame:NSRect(x:0,y:0,width:280,height:52))
                let link=NSTextField(frame:NSRect(x:0,y:28,width:280,height:24))
                link.stringValue=receipt.url.absoluteString;link.isEditable=false;link.isSelectable=true
                link.font=NSFont.monospacedSystemFont(ofSize:11,weight:.regular)
                link.lineBreakMode = .byTruncatingMiddle
                let homepage=NSTextField(labelWithString:OMPLyricExport.credit)
                homepage.frame=NSRect(x:0,y:0,width:280,height:18)
                homepage.font=NSFont.systemFont(ofSize:11)
                homepage.isSelectable=true
                homepage.lineBreakMode = .byTruncatingMiddle
                accessory.addSubview(link)
                accessory.addSubview(homepage)
                alert.accessoryView=accessory
                let shareText=title+" — "+artist+"\n"+receipt.url.absoluteString+"\n\n"+OMPLyricExport.credit
                alert.addButton(withTitle:vi ? "Mở liên kết":"Open link")
                alert.addButton(withTitle:vi ? "Sao chép bài chia sẻ":"Copy share message")
                alert.addButton(withTitle:vi ? "Sao chép liên kết":"Copy link")
                alert.addButton(withTitle:vi ? "Đóng":"Close")
                let response=alert.runModal()
                if response == .alertFirstButtonReturn{NSWorkspace.shared.open(receipt.url)}
                else if response == .alertSecondButtonReturn{NSPasteboard.general.clearContents();NSPasteboard.general.setString(shareText,forType:.string)}
                else if response == .alertThirdButtonReturn{NSPasteboard.general.clearContents();NSPasteboard.general.setString(receipt.url.absoluteString,forType:.string)}
                return
            }catch is CancellationError{return}
            catch{
                alert.messageText=vi ? "Chia sẻ thất bại":"Sharing failed"
                let detail=error.localizedDescription
                if vi,detail=="LRCLIB cannot safely distinguish these recordings in the same album. No lyrics were uploaded."{
                    alert.informativeText="LRCLIB không phân biệt được các bản thu gần như trùng nhau trong cùng album. Chưa gửi lời để tránh cập nhật nhầm."
                }else if vi,detail=="LRCLIB is busy. Retry later."{
                    alert.informativeText="LRCLIB đang bận. Vui lòng thử lại sau."
                }else{alert.informativeText=detail}
            }
            alert.runModal()
        }
    }
    var songEditorFooter:some View{
        HStack(spacing:8){
            Button(action:closeSongEditor){Label(I18n.text("Cancel"),systemImage:"xmark").padding(.vertical,3)}.buttonStyle(OMPSidebarActionStyle())
            if editingSong?.id==state.current?.id{
                lyricExportMenu.fixedSize(horizontal:true,vertical:false)
                Menu{
                    Button(I18n.text("Share current lyrics")){shareCommunityLyrics(imported:false)}
                        .disabled(state.lyrics.isEmpty && state.plainLyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    if editorTab=="import"{
                        Button(I18n.text("Share imported lyrics")){shareCommunityLyrics(imported:true)}
                            .disabled(importedLyricText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    Button(uiLanguage=="vi" ? "Chọn tệp LRC / TXT / SRT":"Choose LRC / TXT / SRT file",action:chooseCommunityLyricsFile)
                }label:{Label(I18n.text("Share lyrics"),systemImage:"icloud.and.arrow.up")}
                    .fixedSize(horizontal:true,vertical:false).help("LRCLIB").disabled(sharingLyrics)
                if sharingLyrics{ProgressView().controlSize(.small)}
            }
            Spacer(minLength:4)
            if editorTab=="import"{
                Button(action:saveImportedLyrics){Label(I18n.text("Save and use lyrics"),systemImage:"checkmark").padding(.vertical,3)}
                    .buttonStyle(OMPSidebarActionStyle(prominent:true))
                    .disabled(importedLyricText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }else{
                let selected=editorTab=="lyrics" ? lyricResults.first(where:{$0.id==lyricSelectedID}):nil
                Button{
                    guard let item=editingSong else{return}
                    state.editMetadata(item,title:manualTitle,artist:manualArtist)
                    if let selected{
                        state.selectManualLyrics(item,result:selected,timed:lyricUseTiming,resetTiming:true)
                        showLyrics=true
                    }
                    closeSongEditor()
                }label:{Label(selected == nil ? I18n.text("Save"):I18n.text("Save and use lyrics"),systemImage:"checkmark").padding(.vertical,3)}.buttonStyle(OMPSidebarActionStyle(prominent:true))
                    .disabled(manualTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
    }
    func closeSongEditor(){
        showEditMetadata=false
        manualLyricTask?.cancel()
        coverTask?.cancel()
        lyricSearching=false
        coverBusy=false
    }
    func openSongEditor(_ item:MediaEntry){
        guard item.kind == .music else{return}
        manualLyricTask?.cancel();lyricResults=[];lyricSelectedID=nil;lyricUseTiming=false;lyricSearching=false;lyricSearchMessage="";editingSong=item;manualTitle=state.songDisplay(item);manualArtist=state.songArtist(item);coverTask?.cancel();coverBusy=false;coverResults=[];coverMessage="";coverQuery=manualTitle+" "+manualArtist;lyricQuery=coverQuery.trimmingCharacters(in:.whitespacesAndNewlines);editorCover=state.current?.id==item.id ? state.cover:nil;editorTab="lyrics";importedLyricText="";importedLyricMessage="";copiedLyricPrompt=false;showEditMetadata=true;playerHostWindow?.ompRaiseUtility("song-editor")
    }
    @ViewBuilder func songMenu(_ item:MediaEntry,play:(()->Void)?=nil)->some View{
        Button(I18n.text("Play")){if let play{play()}else{openMediaSelection(item)}}
        Button(I18n.text("Favorites")){state.toggleFavorite(item)}
        Divider()
        if [.music,.video,.photos].contains(item.kind){
            savedCollectionMenu(item,label:"Add to collection")
        }
        if item.kind == .music{
            Button(I18n.text("Edit song information")){openSongEditor(item)}
        }else{
            Button(I18n.text("Edit media information")){
                editingMedia=item;mediaDisplayTitle=state.mediaDisplay(item);showEditMedia=true;playerHostWindow?.ompRaiseUtility("media-editor")
            }
        }
        if item.url.isFileURL{Button(I18n.text("Copy file")){state.copyMediaFile(item)};Button(I18n.text("Share file…")){state.shareMediaFile(item)}}
        else{Button(I18n.text("Copy stream URL")){NSPasteboard.general.clearContents();NSPasteboard.general.setString(item.url.absoluteString,forType:.string)}}
        Button(I18n.text("Open file location")){state.revealSong(item)}.disabled(!item.url.isFileURL)
        Divider()
        Button(I18n.text("Delete file from device"),role:.destructive){state.trashSong(item)}.disabled(!item.url.isFileURL)
    }
    func savedCollectionMenu(_ item:MediaEntry,label:String)->some View{
        Menu(I18n.text(label)){
            ForEach(state.savedPlaylists){list in
                Button(list.name){state.appendSavedPlaylist(list.id,[item])}
                    .disabled(list.entries.contains(where:{$0.id==item.id}))
            }
            if !state.savedPlaylists.isEmpty{Divider()}
            Button(I18n.text("New collection")){
                newCollectionItem=item;listEditor="new-item";listName="";showListEditor=true;playerHostWindow?.ompRaiseUtility("playlist-editor")
            }
        }
    }
    func makeViewedPhotoMenu()->NSMenu?{
        guard let item=state.current,item.kind == .photos,!browsing,!viewportModalOpen,!showIPTVFolders,!photoControlsHover else{return nil}
        let menu=NSMenu();menu.autoenablesItems=false
        // Capture the clicked media, not the live player selection. Defer
        // mutations/presentation until AppKit has finished menu tracking.
        func row(_ title:String,enabled:Bool=true,_ action:@escaping()->Void)->NSMenuItem{
            OMPVideoMenuItem(title,enabled:enabled){DispatchQueue.main.async{action()}}
        }
        func add(_ key:String,enabled:Bool=true,_ action:@escaping()->Void){
            menu.addItem(row(I18n.text(key),enabled:enabled,action))
        }
        add("Copy image",enabled:item.url.isFileURL){state.copyPhotoToClipboard(item)}
        if item.url.isFileURL{add("Copy file"){state.copyMediaFile(item)}}
        add(state.favorites.contains(item.id) ? "Remove from favorites":"Favorites"){state.toggleFavorite(item)}
        let entry=NSMenuItem(title:I18n.text("Add to saved playlist"),action:nil,keyEquivalent:"")
        let submenu=NSMenu(title:entry.title);submenu.autoenablesItems=false
        let lists=state.savedPlaylists
        for list in lists{
            let id=list.id
            submenu.addItem(row(list.name,enabled:!list.entries.contains(where:{$0.id==item.id})){state.appendSavedPlaylist(id,[item])})
        }
        if !lists.isEmpty{submenu.addItem(.separator())}
        submenu.addItem(row(I18n.text("New collection")){newCollectionItem=item;listEditor="new-item";listName="";showListEditor=true;playerHostWindow?.ompRaiseUtility("playlist-editor")})
        entry.submenu=submenu;entry.isEnabled=true;menu.addItem(entry)
        menu.addItem(.separator())
        add("Edit media information"){editingMedia=item;mediaDisplayTitle=state.mediaDisplay(item);showEditMedia=true;playerHostWindow?.ompRaiseUtility("media-editor")}
        add("View capture location",enabled:item.url.isFileURL){state.openPhotoCaptureLocation(item)}
        if item.url.isFileURL{add("Share file…"){state.shareMediaFile(item)}}
        add("Open file location",enabled:item.url.isFileURL){state.revealSong(item)}
        menu.addItem(.separator())
        add("Delete file from device",enabled:item.url.isFileURL){state.trashSong(item)}
        return menu
    }
    func makeViewedVideoMenu()->NSMenu?{
        guard let item=state.current,item.kind == .video || item.kind == .streams,!browsing,!pipActive,!viewportModalOpen else{return nil}
        if videoFullscreen{wakeFullscreen()}
        let menu=NSMenu();menu.autoenablesItems=false
        func add(_ label:String,enabled:Bool=true,_ action:@escaping()->Void){
            menu.addItem(OMPVideoMenuItem(I18n.text(label),enabled:enabled,invoke:action))
        }
        func separator(){menu.addItem(.separator())}
        add(state.playing ? "Pause":"Play"){state.toggle()}
        add(state.favorites.contains(item.id) ? "Remove from favorites":"Favorites"){state.toggleFavorite(item)}
        if item.kind == .video{
            let entry=NSMenuItem(title:I18n.text("Add to saved playlist"),action:nil,keyEquivalent:"")
            let submenu=NSMenu();submenu.autoenablesItems=false
            for list in state.savedPlaylists{
                submenu.addItem(OMPVideoMenuItem(list.name,enabled:!list.entries.contains(where:{$0.id==item.id})){state.appendSavedPlaylist(list.id,[item])})
            }
            if !state.savedPlaylists.isEmpty{submenu.addItem(.separator())}
            submenu.addItem(OMPVideoMenuItem(I18n.text("New collection")){newCollectionItem=item;listEditor="new-item";listName="";showListEditor=true;playerHostWindow?.ompRaiseUtility("playlist-editor")})
            entry.submenu=submenu;menu.addItem(entry)
        }
        separator()
        if item.url.isFileURL{
            add("Share file…"){state.shareMediaFile(item)}
            add("Copy file"){state.copyMediaFile(item)}
        }else{add("Copy stream URL"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(item.url.absoluteString,forType:.string)}}
        if item.kind == .video{
            add("Edit media information"){editingMedia=item;mediaDisplayTitle=state.mediaDisplay(item);showEditMedia=true;playerHostWindow?.ompRaiseUtility("media-editor")}
            add("Open file location",enabled:item.url.isFileURL){state.revealSong(item)}
            separator()
            add("Subtitles"){showSubtitles=true;playerHostWindow?.ompRaiseUtility("subtitles")}
            add("Import subtitles"){pickSubtitleFile()}
        }
        let sizing=NSMenuItem(title:I18n.text("Video sizing"),action:nil,keyEquivalent:"")
        let sizingItems=NSMenu();sizingItems.autoenablesItems=false
        for (mode,label) in [("fit","Fit video"),("fill","Fill video"),("stretch","Stretch video"),("original","Original size (100%)")]{
            let row=OMPVideoMenuItem(I18n.text(label)){videoSizing=mode}
            row.state=videoSizing==mode ? .on:.off;sizingItems.addItem(row)
        }
        sizing.submenu=sizingItems;menu.addItem(sizing)
        add(videoFullscreen ? "Exit fullscreen":"Fullscreen"){toggleVideoFullscreen()}
        add("Picture in picture",enabled:!state.casting && !contentFullscreen){togglePiP()}
        if item.url.isFileURL{separator();add("Delete file from device"){state.trashSong(item)}}
        return menu
    }
    func toggleTrackList(){
        let generation=UUID();trackListFlipGeneration=generation
        if reduceMotion{trackListFlipInFlight=false;showingTrackList.toggle();return}
        // Mount the hidden face only for the brief flip animation, not
        // throughout every playback-clock update.
        trackListFlipInFlight=true
        DispatchQueue.main.async{
            guard trackListFlipGeneration==generation else{return}
            showingTrackList.toggle()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.42){
                guard trackListFlipGeneration==generation else{return}
                var tx=Transaction(animation:nil);tx.disablesAnimations=true
                withTransaction(tx){trackListFlipInFlight=false}
            }
        }
    }
    var trackListPanel:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{Text(I18n.text("Playlist")).font(.headline);Text(String(state.musicPlaybackList.count)).font(.caption).foregroundStyle(.secondary);Spacer();icon("music.note","Back to artwork",action:toggleTrackList)}
            ScrollViewReader{proxy in
                OMPScrollView{
                    LazyVStack(spacing:5){ForEach(state.musicPlaybackList){item in
                        OMPLibraryHover{hovered in
                        HStack(spacing:5){
                            Button{state.playFromList(item)}label:{
                                HStack(spacing:9){
                                    OMPMediaThumbnail(item:item,accent:accent,online:state.onlineMetadata,revision:state.artworkRevision(item.id),width:58,height:42,cornerRadius:6).equatable()
                                    VStack(alignment:.leading,spacing:3){Text(state.songDisplay(item)).lineLimit(1).font(.system(size:13,weight:.medium));if !state.songArtist(item).isEmpty{Text(state.songArtist(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}}
                                    Spacer(minLength:0)
                                    if state.current?.id==item.id{Image(systemName:"speaker.wave.2.fill").foregroundStyle(accent).font(.caption)}
                                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                            icon(state.favorites.contains(item.id) ? "heart.fill":"heart","Favorites"){state.toggleFavorite(item)}.opacity(hovered || state.favorites.contains(item.id) ? 1:0)
                        }.padding(5).background(state.current?.id==item.id ? accent.opacity(themeScheme == .light ? 0.16:0.24):Color.clear,in:RoundedRectangle(cornerRadius:9))
                        .contextMenu{songMenu(item)}.id(item.id)
                        }
                    }}
                }.onAppear{if let id=state.current?.id{proxy.scrollTo(id,anchor:.center)}}
                .onChange(of:state.current?.id){id in
                    guard !OMPScrollActivity.busy,let id else{return}
                    var tx=Transaction(animation:nil);tx.disablesAnimations=true
                    withTransaction(tx){proxy.scrollTo(id,anchor:.center)}
                }
                .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
            }.frame(maxHeight:.infinity)
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.black.opacity(0.12),in:RoundedRectangle(cornerRadius:16))
    }
    func artwork(_ size:CGFloat)->some View {
        OMPTransportCoverReader(model:state.coverState,size:size,accent:accent,panel:panel,
            light:themeScheme == .light,reduceMotion:reduceMotion).equatable()
    }
    func toggleMusicCoverPlayback(){
        guard state.current?.kind == .music,!viewportModalOpen,!swipeSession.active,!swipeSession.settling else{return}
        state.toggle()
        if musicFullscreen{wakeMusicControls()}
    }
    @ViewBuilder func clickableTransportArtwork(_ size:CGFloat)->some View{
        if state.current?.kind == .music{
            Button(action:toggleMusicCoverPlayback){
                artwork(size).frame(width:size,height:size).contentShape(Rectangle())
            }.buttonStyle(OMPCoverPressStyle(effectsEnabled:effectsEnabled))
                .accessibilityLabel(I18n.text("Play / Pause"))
        }else{artwork(size)}
    }
    func reopenNowPlayingFromTransport(){
        guard (browsing || musicFullscreen),state.current != nil,!viewportModalOpen else{return}
        // The fullscreen transport has the same empty-background shortcut.
        // Close any track list first; return to the normal Now Playing view
        // without selecting another track or changing the playback clock.
        if musicFullscreen{
            showingTrackList=false
            leaveMusicFullscreen()
        }
        changeSection("queue")
    }
    func musicArtwork(_ size:CGFloat,djCat:NSImage?=nil)->some View {
        OMPAlbumCoverReader(model:state.coverState,size:size,accent:accent,panel:panel,
            spectrum:musicFullscreen && radialSpectrum && !showingTrackList ? OMPSpectrumView(state:state,style:spectrumStyle,reduceMotion:reduceMotion,recordRim:true,refreshRate:spectrumRefreshRate):nil,
            songID:state.current?.id,artworkPending:state.musicArtworkPending,
            skipTrackCrossfade:state.musicSwipePresentationID==state.current?.id,djCat:djCat).equatable()
    }
    var canExportLyrics:Bool{state.current?.kind == .music && (!state.lyrics.isEmpty || !state.plainLyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
    func exportLyrics(timed:Bool){
        guard canExportLyrics,let item=state.current,!timed || !state.lyrics.isEmpty else{return}
        let text=timed ? OMPLyricExport.lrc(state.lyrics,offset:state.lyricOffset):OMPLyricExport.plain(state.lyrics,state.plainLyrics)
        let ext=timed ? "lrc":"txt"
        let panel=NSSavePanel()
        let name=item.url.isFileURL ? item.url.deletingPathExtension().lastPathComponent:state.songDisplay(item)
        panel.nameFieldStringValue=name+"."+ext
        panel.allowedContentTypes=[UTType(filenameExtension:ext) ?? .plainText]
        panel.canCreateDirectories=true
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{try OMPLyricExport.credited(text,timed:timed,duration:state.duration).write(to:url,atomically:true,encoding:.utf8)}
        catch{let alert=NSAlert(error:error);alert.runModal()}
    }
    var lyricExportMenu:some View{
        Menu{
            Button("LRC"){exportLyrics(timed:true)}.disabled(state.lyrics.isEmpty)
            Button("TXT"){exportLyrics(timed:false)}
        }label:{Label(I18n.text("Export lyrics"),systemImage:"square.and.arrow.up")}
        .disabled(!canExportLyrics)
    }
    var lyricsCard:some View {
        OMPMusicLyricsContent(clock:state.playbackClock,songID:state.current?.id,lines:state.lyrics,plainLyrics:state.plainLyrics,lyricOffset:state.lyricOffset,loadingSongInfo:state.loadingSongInfo,seek:state.seekLyric,typography:lyricTypography,timeOffset:0,canSeek:state.canSeek,fullscreen:musicFullscreen,accent:accent){
                Spacer(minLength:0)
                VStack(spacing:12){
                    Image(systemName:"music.note.list").font(.system(size:31)).foregroundStyle(accent.opacity(0.75))
                    Text(I18n.text("No lyrics available")).foregroundStyle(.secondary)
                    Button(action:openSongEditor){Label(I18n.text("Find lyrics"),systemImage:"magnifyingglass").padding(.horizontal,12).padding(.vertical,6)}.buttonStyle(OMPSidebarActionStyle(prominent:true)).tint(accent)
                    Button(action:openManualLyricEditor){Label(I18n.text("Import lyrics"),systemImage:"doc.badge.plus")}.buttonStyle(OMPSidebarActionStyle())
                    Button{if let item=state.current{copyLyricAIPrompt(item)}}label:{Label(I18n.text(copiedLyricPrompt ? "Prompt copied":"Copy prompt + music + lyrics"),systemImage:copiedLyricPrompt ? "checkmark":"sparkles")}.buttonStyle(OMPSidebarActionStyle())
                    if state.onlineMetadata{Button(I18n.text("Refresh current media")){if let item=state.current{state.enrich(item,manual:true)}}.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))}
                }.frame(maxWidth:.infinity)
                Spacer(minLength:0)
        }
        .contextMenu{
            if let item=state.current,item.url.isFileURL{Button(I18n.text("Copy file")){state.copyMediaFile(item)}}
            Button(I18n.text("Export lyrics")+" (LRC)"){exportLyrics(timed:true)}.disabled(!canExportLyrics || state.lyrics.isEmpty)
            Button(I18n.text("Export lyrics")+" (TXT)"){exportLyrics(timed:false)}.disabled(!canExportLyrics)
        }

    }
    var trackActions:some View {
        HStack(spacing:7){
            icon(state.current.map{state.favorites.contains($0.id)} == true ? "heart.fill":"heart","Favorites"){if let item=state.current{state.toggleFavorite(item)}}
            icon("list.bullet","Show media list",action:toggleTrackList)
            icon("pencil","Edit song information",action:openSongEditor)
            icon(spectrumEnabled ? "waveform":"waveform.path",I18n.text("Toggle spectrum")){spectrumEnabled.toggle()}
                .opacity(spectrumEnabled ? 1:0.52)
            Button{showSpectrumPicker.toggle();wakeMusicControls()}label:{
                Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).frame(width:22,height:40).contentShape(Rectangle())
            }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(I18n.text("Spectrum style"))
                .popover(isPresented:$showSpectrumPicker,arrowEdge:.bottom){spectrumPicker.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow)}

        }
    }
    func selectSpectrumFromPicker(_ index:Int){
        guard showSpectrumPicker,OMPSpectrumView.names.indices.contains(index) else{return}
        // Close the presentation before switching radial/wide layouts. Otherwise
        // changing its anchor while the first mouse-up is being delivered can
        // invalidate the popover's selection transaction.
        showSpectrumPicker=false
        wakeMusicControls()
        DispatchQueue.main.async{
            spectrumStyle=index
            spectrumEnabled=true
            wakeMusicControls()
        }
    }
    var spectrumPicker:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text(I18n.text("Spectrum style")).font(.headline)
                Spacer()
                Text("\(spectrumRefreshRate) Hz").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            OMPScrollView{
                OMPMusicPresentationReader{prefs,_ in
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:9),GridItem(.flexible(),spacing:9)],spacing:9){
                        ForEach([1,0]+Array(2..<OMPSpectrumView.names.count),id:\.self){i in
                            let name="\(i+1). "+I18n.text(OMPSpectrumView.names[i])
                            VStack(spacing:6){
                                OMPSpectrumPreview(style:i).frame(height:64).padding(.horizontal,8)
                                Text(name).font(.caption).lineLimit(1)
                            }.padding(8).frame(maxWidth:.infinity)
                                .background(prefs.spectrumStyle==i ? accent.opacity(0.22):Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
                                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(prefs.spectrumStyle==i ? accent:Color.clear,lineWidth:1.5))
                                .overlay(alignment:.topTrailing){if prefs.spectrumStyle==i{Image(systemName:"checkmark.circle.fill").font(.caption).foregroundStyle(accent).padding(6)}}
                                .accessibilityHidden(true)
                                .overlay{
                                    OMPSpectrumTileHitTarget(label:name,selected:prefs.spectrumStyle==i){selectSpectrumFromPicker(i)}
                                }
                        }
                    }
                }.padding(2)
            }
        }.padding(12).frame(width:420,height:510)
    }
}
