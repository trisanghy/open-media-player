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
    var librarySidebar: some View {
        let _=state.recordStartupElapsed("startup_sidebar_elapsed_ms")
        // Snapshot preferences and palette once, outside the scroll content
        // builder. AppStorage reads were visible in the .116 layout sample.
        let palette=OMPMusicPalette(theme:theme)
        let effects=effectsEnabled
        let style=SidebarStyle(section:section,accent:palette.accent,
                               reduceMotion:systemReduceMotion || !effects || !localVisualsVisible,effects:effects,
                               strings:I18n.viewTranslations(uiLanguage))
        let background=palette.panel.opacity(musicBackdropActive ? (palette.theme == "Light Minimal" ? 0.12:0.20):0.70)
        return VStack(alignment:.leading,spacing:6) {
            OMPScrollView(showsIndicators:false) {
                    VStack(alignment:.leading,spacing:6) {
                        Text(style.strings.text("LIBRARY")).font(.system(size:10,weight:.semibold)).tracking(1.6).foregroundStyle(.secondary).padding(.top,14)
                        nav("home","Home","house",style:style)
                        nav("queue","Now playing","play.rectangle",style:style)
                        nav("recent","Recently played","clock",style:style)
                        nav("favorites","Favorites","heart",style:style)
                        ForEach(MediaKind.allCases,id:\.rawValue){kind in nav(kind.rawValue,kind.label,kind.icon,style:style)}
                        Text(style.strings.text("DEVICES")).font(.system(size:10,weight:.semibold)).tracking(1.6).foregroundStyle(.secondary).padding(.top,14)
                        ForEach(OMPStorageCategory.allCases){cat in
                            let label = cat == .all ? "Devices & Drives" : cat.label
                            OMPSidebarNavButton(
                                text:style.strings.text(label),
                                symbol:cat.icon,
                                selected:style.section=="devices" && deviceCategory == cat,
                                accent:style.accent,
                                reduceMotion:style.reduceMotion,
                                effectsEnabled:style.effects,
                                action:{
                                    if !startupLibraryRegionsActive{activateStartupLibraryRegions()}
                                    deviceCategory=cat
                                    deviceStorage.returnToOverview()
                                    changeSection("devices")
                                }
                            )
                        }
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxHeight:.infinity)
            Group{
                if startupLibraryRegionsActive{
                    Text(style.strings.text("{0} items · {1} scanned",String(sidebarVisibleCount),String(state.library.count)))
                }else{
                    // Reserve the footer without evaluating visible or reporting a false zero.
                    Text(" ").accessibilityHidden(true)
                }
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1).padding(12)
        }.frame(width:218).frame(maxHeight:.infinity)
            // Let the blurred cover show through the navigation while music plays.
            .background(background).clipped()
    }

    func mediaListRow(_ item: MediaEntry) -> some View {
        // Pointer movement must not invalidate the shared PlayerView.
        OMPLibraryHover{hovered in
        HStack(spacing:0) {
                                        Button { keyboardItemID=item.id;state.select(item,context:visible) } label: {
                                            HStack { Image(systemName:item.kind.icon); VStack(alignment:.leading){Text(state.mediaDisplay(item)).lineLimit(1);if let group=item.group{Text(group).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}}; Spacer(minLength:0) }
                                                .font(.system(size:12)).padding(.horizontal,7)
                                                .frame(maxWidth:.infinity,minHeight:36,alignment:.leading).contentShape(Rectangle())
                                        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).help(item.name)
                                        Button{state.toggleFavorite(item)}label:{Image(systemName:state.favorites.contains(item.id) ? "heart.fill":"heart").foregroundStyle(accent).frame(width:36,height:36).contentShape(Rectangle())}.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                                    }
                                    .background(keyboardItemID==item.id ? accent.opacity(0.28):(state.current?.id==item.id ? accent.opacity(0.18):(hovered ? accent.opacity(0.08):Color.clear)),in:RoundedRectangle(cornerRadius:7))
                                    .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(keyboardItemID==item.id ? accent.opacity(0.8):Color.clear,lineWidth:1).allowsHitTesting(false))
                                    .id(item.id).contextMenu{songMenu(item)}
        }
    }
    var mediaListPanel: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(I18n.text(sectionTitle)).font(.title3.bold())
                Spacer()
                Text(I18n.text("{0} items · {1} scanned",String(visible.count),String(state.library.count))).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,8)
            ScrollViewReader { proxy in
                            OMPScrollView { LazyVStack(alignment:.leading,spacing:5) {
                                ForEach(visible) { item in mediaListRow(item) }
                                if visible.isEmpty { Text(I18n.text("No media found")).font(.caption).foregroundStyle(.secondary).padding(8) }
                            }}
                            .onChange(of:keyboardItemID){id in if let id{var tx=Transaction(animation:nil);tx.disablesAnimations=true;withTransaction(tx){proxy.scrollTo(id,anchor:.center)}}}
                .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
                        }
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var trackName:String {
        if let item=state.current,item.kind == .streams{return state.mediaDisplay(item)}
        return state.trackTitle.isEmpty ? state.current?.name ?? I18n.text("Ready to play.") : state.trackTitle
    }
    func openSongEditor(){if let item=state.current{openSongEditor(item)}}
    func searchManualCover(){
        let query=coverQuery.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else{return}
        coverTask?.cancel();coverResults=[];coverMessage="";coverBusy=true
        coverTask=Task{ @MainActor in
            do{
                let rows=try await OMPManualCover.search(query)
                guard !Task.isCancelled else{return}
                coverResults=rows;coverMessage=rows.isEmpty ? I18n.text("No artwork found"):""
            }catch{guard !Task.isCancelled else{return};coverMessage=error.localizedDescription}
            coverBusy=false
        }
    }
    func applyManualCover(_ row:OMPManualCover){
        guard let item=editingSong else{return}
        coverTask?.cancel();coverBusy=true;coverMessage=""
        coverTask=Task{ @MainActor in
            do{
                let data=try await EnrichmentTools.request(row.fullURL,limit:12*1024*1024)
                guard !Task.isCancelled,editingSong?.id==item.id else{return}
                guard let image=NSImage(data:data) else{throw CocoaError(.fileReadCorruptFile)}
                try state.setManualArtwork(image,item);editorCover=image
                coverMessage=I18n.text("Artwork saved")
            }catch{guard !Task.isCancelled else{return};coverMessage=error.localizedDescription}
            coverBusy=false
        }
    }
    @MainActor func chooseManualCover(){
        guard let item=editingSong else{return}
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        guard panel.runModal() == .OK, let url=panel.url, let image=NSImage(contentsOf:url) else{return}
        coverTask?.cancel();coverBusy=false
        do{try state.setManualArtwork(image,item);editorCover=image;coverMessage=I18n.text("Artwork saved")}
        catch{coverMessage=error.localizedDescription}
    }
    var manualCoverPanel:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:12){
                if let editorCover{Image(nsImage:editorCover).resizable().scaledToFill().frame(width:112,height:112).clipped().clipShape(RoundedRectangle(cornerRadius:8))}
                else{Image(systemName:"music.note").font(.title).frame(width:112,height:112).background(Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:8))}
                VStack(alignment:.leading,spacing:8){
                    TextField(I18n.text("Artwork keywords"),text:songEditorState.binding(\.coverQuery)).textFieldStyle(.plain).padding(.horizontal,10).frame(minHeight:38).background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8)).onSubmit{searchManualCover()}
                    HStack{
                        Button(action:searchManualCover){Label(I18n.text("Search artwork"),systemImage:"magnifyingglass").padding(.vertical,8).padding(.horizontal,4)}.buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(coverBusy)
                        Button(action:chooseManualCover){Label(I18n.text("Choose local image"),systemImage:"folder").padding(.vertical,8).padding(.horizontal,4)}.buttonStyle(OMPSidebarActionStyle())
                        if coverBusy{ProgressView().controlSize(.small)}
                    }
                }
            }
            if !coverMessage.isEmpty{Text(coverMessage).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
            OMPScrollView{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:132),spacing:12)],spacing:12){
                    ForEach(coverResults){row in
                        Button{applyManualCover(row)}label:{
                            VStack(spacing:4){
                                AsyncImage(url:row.thumbURL){image in image.resizable().scaledToFill()}placeholder:{Color.secondary.opacity(0.14)}
                                    .frame(width:124,height:124).clipped().clipShape(RoundedRectangle(cornerRadius:9))
                                Text(row.title.isEmpty ? " ":row.title).font(.caption).lineLimit(1).frame(height:16)
                                Text(row.artist.isEmpty ? " ":row.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(height:14)
                            }.frame(maxWidth:.infinity).padding(5).contentShape(Rectangle())
                        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled)).disabled(coverBusy)
                    }
                }
            }
            
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    func openManualLyricEditor(){
        guard let item=state.current,item.kind == .music else{return}
        openSongEditor(item);editorTab="import"
    }
    func lyricAIPrompt(_ item:MediaEntry)->String{
        let title=editingSong?.id==item.id && showEditMetadata ? manualTitle:state.songDisplay(item)
        let artist=editingSong?.id==item.id && showEditMetadata ? manualArtist:state.songArtist(item)
        let duration=state.current?.id==item.id ? time(state.duration):"—"
        let filename=item.url.isFileURL ? item.url.lastPathComponent:title
        let prompt:String
        if uiLanguage=="vi"{
            prompt="""
            # OPEN MEDIA PLAYER — TẠO LRC CHI TIẾT TỪNG CÂU
            
            ## THÔNG TIN BẢN THU
            - Tệp: \(filename)
            - Bài hát: \(title)
            - Ca sĩ: \(artist)
            - Thời lượng metadata: \(duration) (đo lại từ âm thanh nếu có).
            - Giữ nguyên ngôn ngữ, lời và thứ tự bản thu.
            
            ## 1. TÌM NHANH, ƯU TIÊN KẾT QUẢ
            Sử dụng công cụ Google Search/Web Search, Browser và API công khai khả dụng ngay trong lượt này. Tìm LRC trên LRCLIB (https://lrclib.net/api/search, https://lrclib.net/api/get), các trang nhạc, lời bài hát và nguồn hợp pháp. Thử tên có dấu/không dấu, ca sĩ, mã tệp và thời lượng. Đối chiếu bản gốc, cover, live, remix, acoustic; kiểm tra mốc đầu/giữa/cuối. Nếu LRC đúng bản thu và đủ chi tiết, xuất ngay. Không kéo dài tìm kiếm khi đã có MP3 và lời đủ dùng.
            Nếu đã có TXT/LRC đính kèm, sử dụng ngay, không yêu cầu tải lại. TXT có thể chỉ chứa một lượt verse/chorus; phải đối chiếu các lượt lặp thực tế, không mặc định lời thiếu là bài kết thúc.
            
            ## 2. PHÂN TÍCH PHỔ NHANH TRƯỚC ASR
            Đọc/giải mã tệp âm thanh thật bằng công cụ có sẵn. Đo thời lượng chính xác đến mili giây. Dùng waveform, STFT/FFT, phổ log/mel, RMS, spectral flux và onset để phát hiện nhịp, phách, khoảng nghỉ và mốc chuyển đoạn. Dùng tự tương quan/beat tracking để ước lượng BPM và lưới nhịp; kiểm tra nửa/gấp đôi tempo, vị trí phách đầu và thay đổi tốc độ.
            - Lập sơ đồ intro, verse, pre-chorus, chorus, rap, bridge, instrumental, outro dựa trên âm thanh, không chia đều toàn bài.
            - Dùng self-similarity, chroma và tương quan chéo đặc trưng phổ theo cửa sổ để tìm các đoạn lặp; đo độ trễ thực tế giữa các lượt. Nếu điệp khúc nâng tông, thử so sánh chroma dịch vòng theo bán âm hoặc đặc trưng ít phụ thuộc cao độ; kiểm tra độ trễ riêng, không áp cứng thời gian lượt đầu.
            - Phóng to phổ ở từng vùng hát (ví dụ cửa sổ 5–15 giây, hop 10–25 ms khi cần) để xác định onset, điểm nghỉ/lấy hơi, độ dài câu và phách vào lời. Đối chiếu độ dài âm tiết và nhịp hát; dùng lưới nhịp làm gợi ý, không ép tất cả câu lên cùng khoảng cách hay phách.
            - Căn từng câu lượt đầu; dùng offset đo được để đề xuất mốc cho các lượt lặp, rồi kiểm tra và chỉnh từng lượt độc lập. Nếu tempo đổi, căn lại cục bộ hoặc dùng DTW. Kiểm tra riêng điệp khúc cuối, câu kéo dài, câu vào sớm và đoạn nâng tông.
            - Không suy ra từ ngữ từ phổ. Nếu lời đã có, dùng cấu trúc câu, nhịp và các mốc phổ làm bằng chứng ước lượng, ghi rõ mức tin cậy. Không dùng số BPM, độ lệch, số lượt lặp hay thời điểm từ bài khác làm mặc định.
            
            ## 3. BẮT BUỘC ƯU TIÊN TIMESTAMP RIÊNG TỪNG CÂU
            Mỗi câu hát là một dòng [mm:ss.xx] lời, bao gồm mọi lần lặp đã đối chiếu. Không gộp hai câu bằng dấu /, không gộp cả verse/chorus khi có thể căn từng câu dựa trên bằng chứng. Căn vào lúc câu bắt đầu, không phải lúc kết thúc. Ưu tiên sai số thấp nhưng không coi hai chữ số thập phân là độ chính xác đã kiểm chứng.
            Chỉ nếu chưa đủ bằng chứng để tách từng câu mới xử lý đoạn khó bằng nghe trực tiếp, ASR hoặc forced alignment. Kiểm tra model/cache thực tế; nếu môi trường cho phép, dùng model nhẹ đáng tin cậy; chỉ tách vocal nếu nhạc nền cản trở. Không bắt người dùng cài đặt, không gửi tệp ra dịch vụ khác khi chưa được phép. Nếu đủ bằng chứng từ phổ, xuất ngay, không chạy ASR/tách vocal thừa. Nếu vẫn không xác định được từng câu, giữ nhóm câu có mốc đáng tin cậy và ghi rõ đoạn chưa chắc; không bịa mốc.
            Bảo toàn lời người dùng gửi, dấu tiếng Việt và đoạn lặp. Không tự dịch/sáng tác. Chỉ bổ sung lời thực sự xác minh được và được phép xuất.
            
            ## 4. KIỂM TRA VÀ XUẤT NGAY
            Kiểm tra timestamp tăng dần, không âm/vượt thời lượng, không thiếu câu/lượt lặp, không trôi mốc đầu–giữa–cuối. Chèn dòng timestamp trống tại khoảng nhạc không lời khi có căn cứ để xóa lời cũ. Chọn mốc credit sau câu cuối và trước hết nhạc, ưu tiên khoảng 5 giây cuối; nếu chưa biết chính xác thì ghi rõ ước lượng. Không che lời cuối.
            Xuất một khối code Copy duy nhất và tệp UTF-8 .lrc có nội dung giống hệt, tên \(title) - \(artist).lrc. Có thể thêm [ti:] và [ar:]. Mỗi câu một timestamp. BẮT BUỘC CREDIT: đúng một dòng hiển thị nguyên văn Shared via Open Media Player by trisanghy, không URL, không dùng thẻ [by:] thay thế, không lặp hoặc đặt ngoài khối Copy. Với LRC, đặt credit khoảng 5 giây trước khi hết bản thu, sau khi câu cuối đã hát xong; ngay sau credit thêm đúng một dòng chỉ có timestamp tại thời lượng thực tế trừ 1 giây. Ví dụ bài dài 04:49, lời đã kết thúc: [04:44.00]Shared via Open Media Player by trisanghy, sau đó xuống dòng [04:48.00] (không có chữ). Không dùng mốc ví dụ cho bài khác. Nếu không đủ chỗ, ưu tiên lời hát và không bịa mốc. Với TXT, dòng cuối là Shared via Open Media Player by trisanghy, không timestamp. Không tạo link file giả.
            Báo cáo ngắn sau kết quả: thời lượng đo được, BPM, mốc đoạn hát, offset lặp, nâng tông nếu có bằng chứng, số dòng lời, phương pháp thực tế và phần chưa xác minh. Mức A = từng câu đã xác minh; B = từng câu ước lượng có bằng chứng âm thanh; C = theo đoạn; D = LRC gần khớp chưa xác minh; E = TXT. Không bịa tỷ lệ chính xác. Chỉ tạo biểu đồ khi hữu ích. Ưu tiên trả kết quả sớm, không báo cáo dài dòng.
            
            ## 5. NẾU THIẾU LỜI ĐƯỢC PHÉP XỬ LÝ
            Nếu đã tìm nguồn nhưng không thể xuất toàn bộ lời, đặt mục MỞ TRANG LỜI BÀI HÁT ĐỂ SAO CHÉP ngay đầu câu trả lời. Gửi 1–3 link trực tiếp đã mở kiểm tra (tên website, phiên bản, link Markdown và URL https:// nguyên văn trên dòng riêng); nếu chưa mở được ghi rõ chưa xác minh. Không đoán URL. Nếu không có trang cụ thể, cung cấp Google search URL mã hóa tên bài + ca sĩ + lời bài hát, ghi rõ chỉ là link tìm kiếm. Sau đó mới đề nghị dán lời; không yêu cầu lại MP3 đã có.
            Thực hiện ngay bằng công cụ khả dụng. Không giả lập tìm kiếm, nghe, phân tích hoặc tạo file. Trả kết quả tốt nhất được phép trong lượt này.
            """
        }else{
            prompt="""
            # OPEN MEDIA PLAYER — DETAILED LINE-BY-LINE LRC
            
            ## TRACK
            - File: \(filename)
            - Title: \(title)
            - Artist: \(artist)
            - Metadata duration: \(duration) (measure actual audio if available).
            - Preserve the recording's original language, lyrics and order.
            
            ## 1. SEARCH QUICKLY, PRIORITIZE RESULTS
            Use available Google Search/Web Search, browser and public APIs now. Look for LRC via LRCLIB (https://lrclib.net/api/search, https://lrclib.net/api/get), music and legitimate lyrics sources. Try accented/unaccented titles, artist, file ID and duration. Distinguish original, cover, live, remix and acoustic versions; verify beginning, middle and end anchors. If a detailed LRC matches the recording, deliver it immediately. Do not prolong searching when the supplied audio and lyrics are sufficient.
            Use attached TXT/LRC immediately; never ask for already supplied files. A TXT may contain only one verse/chorus cycle: verify actual repetitions rather than assuming that the last supplied line is the end of the recording.
            
            ## 2. FAST SPECTRAL ANALYSIS BEFORE ASR
            Actually decode the supplied audio with available tools. Measure runtime in milliseconds. Use waveform, STFT/FFT, log/mel spectrum, RMS, spectral flux and onset detection to identify beats, rests and section boundaries. Estimate BPM and beat grid using autocorrelation/beat tracking; check half/double tempo, downbeat phase and tempo changes.
            - Map intro, verse, pre-chorus, chorus, rap, bridge, instrumental and outro from audio evidence; never divide the entire duration evenly.
            - Use self-similarity, chroma and windowed spectral-feature cross-correlation to locate repeated sections and measure their actual time offsets. For key-changed choruses, compare circularly shifted chroma across semitones or pitch-insensitive features; measure their own offsets instead of imposing the first pass's timing.
            - Inspect the detailed spectrum around each vocal region (e.g. 5–15-second windows, 10–25 ms hops when useful) for onsets, rests/breaths, phrase lengths and pickup beats. Cross-check syllable counts and singing rhythm. Use the beat grid as a guide, not a requirement that every line has equal duration or begins on a beat.
            - Align individual lines in the first pass, use measured repeat offsets to propose anchors for later passes, then inspect and refine each independently. For tempo changes use local alignment or DTW. Check the final chorus, held notes, early pickups and key changes separately.
            - A spectrum cannot identify words. Use supplied lyric structure, rhythm and spectral anchors as evidence for estimates, explicitly label uncertainty. Never reuse another song's BPM, offsets, repeat count or timestamps as defaults.
            
            ## 3. REQUIRED: PRIORITIZE ONE TIMESTAMP PER LYRIC LINE
            Output each sung line on its own [mm:ss.xx] line, including every verified repetition. Do not join two lines with / or group entire verses/choruses when evidence supports individual alignment. Anchor the start of the phrase, not its end. Two decimal places are formatting, not proof of verified accuracy.
            Only when spectral evidence is insufficient, use direct audio understanding, ASR or forced alignment for difficult regions. Check actual installed models/cache; use a lightweight trusted model when the environment permits; separate vocals only if accompaniment obstructs recognition. Do not require user installations or send audio to another service without consent. If spectral evidence is sufficient, deliver without unnecessary ASR/separation. If individual lines remain unsupported, keep only evidence-based group anchors and label uncertain sections; never fabricate timings.
            Preserve supplied words, diacritics and repetitions. Do not translate or invent lyrics; only add genuinely verified and permitted content.
            
            ## 4. VALIDATE AND DELIVER NOW
            Check increasing nonnegative timestamps within measured duration, missing lines/repeats and drift across beginning/middle/end. Insert empty timestamp lines at evidenced instrumental breaks to clear stale lyrics. Choose a credit timestamp after the final sung line and before the track ends, preferably within the last five seconds; label an estimated anchor if uncertain. Never obscure the final lyric.
            Deliver one copyable plain code block and an identical UTF-8 .lrc file named \(title) - \(artist).lrc. Optional [ti:] and [ar:] metadata. One timestamp per lyric line. REQUIRED CREDIT: exactly one visible line reading Shared via Open Media Player by trisanghy, without a URL; never substitute a [by:] tag, duplicate the credit, or put it outside the copyable block. For LRC, place credit about five seconds before the actual recording ends, after the final sung phrase; immediately after it add exactly one timestamp-only blank line at actual duration minus one second. Example for a 04:49 recording with vocals finished: [04:44.00]Shared via Open Media Player by trisanghy, then on a separate line [04:48.00] with no text. Never reuse example timestamps for other tracks. If there is insufficient room, prioritize the lyrics and never invent timing. For TXT, the last line must read Shared via Open Media Player by trisanghy without a timestamp. Never invent download links.
            Keep the report brief and after the result: measured runtime, BPM, section anchors, repeat offsets, evidenced key changes, lyric line count, actual methods and uncertainty. Quality A = verified line-level; B = evidence-based estimated line-level; C = section-level; D = near-match unverified LRC; E = TXT. No invented accuracy percentages. Charts only when useful. Prioritize usable results over lengthy reporting.
            
            ## 5. IF PERMITTED LYRICS ARE MISSING
            If sources were found but complete lyrics cannot be output, put OPEN LYRICS TO COPY at the beginning of the response. Provide 1–3 actual direct pages checked when possible (website, version, clickable Markdown link and literal https:// URL on its own line); mark unopened pages unverified. Never guess URLs. If no page is found, give an encoded Google search URL for title + artist + lyrics and identify it as a search link only. Then request pasted lyrics; never request audio already attached.
            Execute now with available tools. Never simulate search, listening, analysis or file creation. Return the best permitted result in this turn.
            """
        }
        return prompt
    }
    func copyLyricAIPrompt(_ item:MediaEntry){
        // The empty-lyrics shortcut uses the same file package as the manual importer.
        copyLyricsPackage(item)
    }
    func exportLightLyricsPackage(_ item:MediaEntry){
        guard !lightLyricsBusy,item.kind == .music,item.url.isFileURL,
              FileManager.default.isReadableFile(atPath:item.url.path) else{return}
        let title=manualTitle.isEmpty ? state.songDisplay(item):manualTitle
        let artist=manualArtist.isEmpty ? state.songArtist(item):manualArtist
        var plain=""
        if !importedLyricText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
           let imported=importedLyricResult(importedLyricText){
            plain=OMPLyricExport.plain(EnrichmentTools.lrc(imported.synced),imported.plain)
        }else if state.current?.id == item.id{
            plain=OMPLyricExport.plain(state.lyrics,state.plainLyrics)
        }
        if plain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            for sidecar in EnrichmentTools.sidecars(item.url,extensions:["lrc","txt","srt"]){
                guard let size=try? sidecar.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=240*1024,
                      let raw=try? String(contentsOf:sidecar,encoding:.utf8),
                      let imported=importedLyricResult(raw) else{continue}
                plain=OMPLyricExport.plain(EnrichmentTools.lrc(imported.synced),imported.plain)
                if !plain.isEmpty{break}
            }
        }
        let url=item.url, words=plain, vi=uiLanguage == "vi"
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.plainText]
        panel.nameFieldStringValue=url.deletingPathExtension().lastPathComponent+".AI-Free.txt"
        guard panel.runModal() == .OK,let output=panel.url else{return}
        lightLyricsBusy=true
        importedLyricMessage=vi ? "Đang phân tích âm thanh…":"Analyzing audio…"
        Task { @MainActor in
            defer{lightLyricsBusy=false}
            do{
                try await Task.detached(priority:.utility){
                    let content=try OMPLightLyrics.package(url:url,title:title,artist:artist,lyrics:words,vietnamese:vi)
                    try content.write(to:output,atomically:true,encoding:.utf8)
                }.value
                importedLyricMessage=vi ? "Đã xuất TXT AI Free. Chỉ cần tải tệp này lên AI.":"AI Free TXT saved. Upload this single file to your AI."
            }catch{importedLyricMessage=error.localizedDescription}
        }
    }
    func copyLyricsPackage(_ item:MediaEntry){
        copiedLyricPrompt=false
        importedLyricMessage=""
        guard item.kind == .music,item.url.isFileURL,FileManager.default.isReadableFile(atPath:item.url.path) else{
            importedLyricMessage=I18n.text("Local music file is unavailable.");return
        }
        let fm=FileManager.default
        let prompt=lyricAIPrompt(item)
        do{
            let root=fm.temporaryDirectory.appendingPathComponent("OpenMediaPlayer-LyricsClipboard",isDirectory:true)
            try fm.createDirectory(at:root,withIntermediateDirectories:true)
            let expiry=Date().addingTimeInterval(-7*24*3600)
            for old in (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.creationDateKey])) ?? []{
                if let created=try? old.resourceValues(forKeys:[.creationDateKey]).creationDate,created<expiry{try? fm.removeItem(at:old)}
            }
            let folder=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let promptFile=folder.appendingPathComponent("AI-prompt.txt")
            try prompt.write(to:promptFile,atomically:true,encoding:.utf8)
            var files=[promptFile,item.url]
            let sidecars=EnrichmentTools.sidecars(item.url,extensions:["txt","srt","lrc"]).filter{
                fm.isReadableFile(atPath:$0.path) && (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true
            }
            files.append(contentsOf:sidecars)
            let stem=item.url.deletingPathExtension().lastPathComponent
            var plain="",synced=""
            if editingSong?.id==item.id && !importedLyricText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
               let imported=importedLyricResult(importedLyricText){
                plain=OMPLyricExport.plain(EnrichmentTools.lrc(imported.synced),imported.plain)
                synced=imported.synced
            }else if state.current?.id==item.id{
                plain=OMPLyricExport.plain(state.lyrics,state.plainLyrics)
                synced=OMPLyricExport.lrc(state.lyrics,offset:state.lyricOffset)
            }
            if !plain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                let url=folder.appendingPathComponent(stem+".current-lyrics.txt")
                try plain.write(to:url,atomically:true,encoding:.utf8);files.append(url)
            }
            if !synced.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                let url=folder.appendingPathComponent(stem+".current-lyrics.lrc")
                try synced.write(to:url,atomically:true,encoding:.utf8);files.append(url)
            }
            let lyricCount=files.count-2
            // Publish both text and file representations in one pasteboard transaction.
            let items:[NSPasteboardItem]=files.enumerated().map{index,url in
                let row=NSPasteboardItem()
                row.setString(url.absoluteString,forType:.fileURL)
                if index==0{row.setString(prompt,forType:.string)}
                return row
            }
            let clipboard=NSPasteboard.general
            clipboard.clearContents()
            let copied=clipboard.writeObjects(items)
            copiedLyricPrompt=copied
            importedLyricMessage=I18n.text(copied ? (lyricCount>0 ? "Prompt, music and lyrics copied.":"Prompt and music copied; no lyrics available."):"Could not copy lyrics package.")
        }catch{importedLyricMessage=error.localizedDescription}
    }
    func copySubtitleAIPrompt(){
        guard let item=state.current,item.kind == .video || item.kind == .streams else{return}
        let title=item.url.isFileURL ? item.url.lastPathComponent:state.songDisplay(item)
        let duration=time(state.duration)
        let language=Locale(identifier:uiLanguage).localizedString(forIdentifier:state.subtitleLanguage) ?? state.subtitleLanguage
        let prompt:String
        if uiLanguage=="vi"{
            prompt="""
            Hãy chủ động tìm kiếm trên Internet để tìm phụ đề SRT đồng bộ cho Open Media Player.
            Tệp: \(title)
            Thời lượng: \(duration)
            Ngôn ngữ phụ đề: \(language)
            1. Tìm phụ đề từ nhiều nguồn hợp pháp, thử tên tệp, tên phim/video, năm, tập, phiên bản và ngôn ngữ; kiểm tra API công khai nếu có.
            2. Đối chiếu thời lượng, phiên bản phát hành, tập và ngôn ngữ. Có thể đưa phụ đề bản khác làm phương án dự phòng, ghi rõ khác biệt và cảnh báo chưa xác minh độ đồng bộ.
            3. Nếu chưa có SRT phù hợp, tìm nguồn video hợp pháp, báo URL và thời lượng. Chỉ phân tích khi thực sự truy cập được và được phép.
            4. Chỉ khi không có kết quả trực tuyến hữu ích mới yêu cầu tải tệp gốc lên và kiểm tra khả năng phân tích. Với nội dung được phép, chép lời thoại thực tế và dịch nếu cần.
            5. Kiểm tra số thứ tự, HH:MM:SS,mmm --> HH:MM:SS,mmm, nội dung và dòng trống; mốc tăng dần, không chồng lấn hoặc vượt thời lượng. Không bịa lời hay thời gian hoặc tuyên bố đã kiểm tra khi chưa phân tích.
            6. Luôn xếp kết quả từ tốt nhất đến tương đối: SRT đúng bản và ngôn ngữ, SRT gần khớp có cảnh báo, phụ đề VTT/ASS hoặc TXT lời thoại nếu có. Ưu tiên hiển thị SRT hoặc TXT thuần trong khối mã sao chép được trong chat khi được phép; có thể kèm tệp UTF-8. Nếu không thể hiển thị, cung cấp URL trực tiếp đã kiểm tra tới nguồn để người dùng mở và sao chép hoặc tải. Ghi rõ phiên bản, thời lượng, ngôn ngữ và mức độ khớp; không gửi link hỏng.
            Cập nhật tiến trình thực tế bằng tiếng Việt theo từng bước: tên nguồn, URL, kết quả, trạng thái kiểm tra, lý do thất bại; tự chuyển nguồn. Không giả lập tiến trình. Vẫn trả về phương án gần đúng hoặc TXT nếu có; chỉ yêu cầu tệp gốc khi không có kết quả hữu ích. Bắt đầu tìm kiếm ngay.
            """
        }else{
            prompt="""
            Proactively search the Internet for synchronized SRT subtitles for Open Media Player.
            File: \(title)
            Duration: \(duration)
            Subtitle language: \(language)
            1. Search several legitimate subtitle sources and public APIs when available, using filename, title, year, episode, release and language variants.
            2. Verify runtime, release, episode and language. List alternate releases as fallback candidates only, with clear differences and synchronization warnings.
            3. If no matching SRT exists, find legitimate video sources, report URLs and runtime, and analyze only if actually accessible and permitted.
            4. Only if no useful online result exists, request the original file and verify analysis capability. For permitted content, transcribe actual speech and translate if required.
            5. Validate numbered cues, HH:MM:SS,mmm --> HH:MM:SS,mmm, text and blank lines; chronological nonoverlapping timing within runtime. Never invent dialogue or timings or claim unperformed checks.
            6. Rank useful results best to approximate: exact-release SRT in the requested language, near-match SRT with warnings, VTT/ASS subtitles or TXT transcript if available. When permitted, show plain SRT or TXT directly in a copyable chat code block; optionally attach a UTF-8 file. Otherwise supply verified direct source URLs for manual copying or downloading. Label release, runtime, language and match quality; do not send broken links.
            Report real progress in English at every step with source, URL, results, verification status and failure reasons. Continue to other sources; never simulate searches or analysis. Still return near-match or TXT alternatives when available; request the original file only if no useful result exists. Begin searching now.
            """
        }
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(prompt,forType:.string)
        copiedSubtitlePrompt=true
    }
    func copyMusicFile(_ item:MediaEntry){
        guard item.kind == .music,item.url.isFileURL,FileManager.default.isReadableFile(atPath:item.url.path) else{
            importedLyricMessage=I18n.text("Local music file is unavailable.")
            return
        }
        let clipboard=NSPasteboard.general
        clipboard.clearContents()
        let copied=clipboard.writeObjects([item.url as NSURL])
        copiedLyricPrompt=false
        importedLyricMessage=I18n.text(copied ? "Music file copied. Paste into a chat that supports file attachments.":"Could not copy music file.")
    }
    func pickManualLyricFile(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=["lrc","srt","txt"].compactMap{UTType(filenameExtension:$0)} + [.plainText]
        panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{
            let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard size<=240*1024 else{importedLyricMessage=I18n.text("Lyrics file is too large");return}
            let data=try Data(contentsOf:url)
            guard let value=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16) else{throw CocoaError(.fileReadInapplicableStringEncoding)}
            importedLyricText=value;importedLyricMessage=""
        }catch{importedLyricMessage=error.localizedDescription}
    }
    func importedLyricResult(_ input:String)->OMPManualLyric?{
        // Preserve visible attribution and timestamp-only cues in local playback.
        // Community publishing offers explicit contributor credit retention; export deduplicates credit.
        let value=OMPLyricExport.localImportText(input)
        guard !value.isEmpty,value.utf8.count<240*1024 else{return nil}
        var synced="",plain=""
        if !EnrichmentTools.lrc(value).isEmpty{synced=value}
        else if value.contains("-->"){
            let pattern=#"(?m)^\s*(\d{1,3}):(\d{2}):(\d{2})[,.](\d{3})\s*-->"#
            guard let regex=try? NSRegularExpression(pattern:pattern) else{return nil}
            var lines:[String]=[]
            for block in value.components(separatedBy:"\n\n"){
                let ns=block as NSString
                guard let match=regex.firstMatch(in:block,range:NSRange(location:0,length:ns.length)) else{continue}
                guard let h=Int(ns.substring(with:match.range(at:1))),let m=Int(ns.substring(with:match.range(at:2))),let sec=Int(ns.substring(with:match.range(at:3))),let ms=Int(ns.substring(with:match.range(at:4))),m<60,sec<60 else{continue}
                let suffix=ns.substring(from:match.range.location+match.range.length)
                let content=suffix.components(separatedBy:"\n").dropFirst().joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
                if !content.isEmpty{lines.append(String(format:"[%02d:%02d.%02d] ",h*60+m,sec,ms/10)+content)}
            }
            synced=lines.joined(separator:"\n")
            guard !synced.isEmpty else{return nil}
        }else{plain=value}
        let duration=editingSong?.id==state.current?.id ? state.duration:0
        return OMPManualLyric(row:["trackName":manualTitle.isEmpty ? "Imported lyrics":manualTitle,"artistName":manualArtist,"albumName":"","duration":NSNumber(value:duration),"syncedLyrics":synced,"plainLyrics":plain])
    }
    func saveImportedLyrics(){
        guard let item=editingSong,let result=importedLyricResult(importedLyricText) else{importedLyricMessage=I18n.text("Invalid lyrics format");return}
        if !manualTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            state.editMetadata(item,title:manualTitle,artist:manualArtist)
        }
        state.selectManualLyrics(item,result:result,timed:result.hasTiming,resetTiming:true)
        showLyrics=true
        closeSongEditor()
    }
    var manualLyricImportPanel:some View{
        VStack(alignment:.leading,spacing:10){
            Label(I18n.text("Import lyrics"),systemImage:"doc.text").font(.headline)
            Text(I18n.text("Import an LRC, SRT or TXT file, or paste lyrics below.")).font(.caption).foregroundStyle(.secondary)
            HStack{
                Button(action:pickManualLyricFile){Label(I18n.text("Choose lyrics file"),systemImage:"folder").padding(.vertical,4)}.buttonStyle(OMPSidebarActionStyle())
                Button{
                    if let item=editingSong{copyLyricsPackage(item)}
                }label:{Label(I18n.text("Copy prompt + music + lyrics"),systemImage:"doc.on.doc.fill").padding(.vertical,4)}
                    .buttonStyle(OMPSidebarActionStyle(prominent:true)).disabled(editingSong?.url.isFileURL != true)
                Button{if let item=editingSong{exportLightLyricsPackage(item)}}label:{
                    HStack(spacing:6){
                        Image(systemName:"waveform.path")
                        VStack(alignment:.leading,spacing:2){
                            Text(I18n.text("Export AI Free TXT"))
                            Text(uiLanguage == "vi" ? "(Dùng cho AI bản free hoặc hết hạn mức)":"(For free AI or when limits are reached)")
                                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }.padding(.vertical,3)
                }.buttonStyle(OMPSidebarActionStyle()).disabled(lightLyricsBusy || editingSong?.url.isFileURL != true)
                if lightLyricsBusy{ProgressView().controlSize(.small)}
                Spacer()
            }
            TextEditor(text:songEditorState.binding(\.importedLyricText)).font(.system(.body,design:.monospaced)).frame(minHeight:60,maxHeight:.infinity).ompThinNativeScrollIndicator()
                .scrollContentBackground(.hidden)
                .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.secondary.opacity(0.25)))
            if !importedLyricMessage.isEmpty{Text(importedLyricMessage).font(.caption).foregroundStyle(.secondary)}
            if copiedLyricPrompt{Text((uiLanguage == "vi" ? "Dán vào AI hỗ trợ tệp đính kèm. Nếu chỉ nhận văn bản, hãy đính kèm các tệp nhạc và lời thủ công." : "Paste into an AI that supports file attachments. If it accepts only text, attach the audio and lyrics files manually.")).font(.caption).foregroundStyle(.secondary)}
        }
    }
    func searchManualLyrics(){
        let query=lyricQuery.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty,!lyricSearching else{return}
        manualLyricTask?.cancel()
        lyricSearchMessage="";lyricSearching=true
        let title=manualTitle,artist=manualArtist,duration=editingSong?.id==state.current?.id ? state.duration:0
        manualLyricTask=Task { @MainActor in
            do{
                let results=try await EnrichmentTools.manualLyrics(title:title,artist:artist,duration:duration,searchQuery:query)
                guard !Task.isCancelled else{return}
                lyricResults=EnrichmentTools.mergedManualLyrics(lyricResults+results,title:title,artist:artist,duration:duration,searchQuery:query)
                lyricSearchMessage=lyricResults.isEmpty ? "No lyric versions found":""
            }catch{guard !Task.isCancelled else{return};lyricSearchMessage="Lyric search failed"}
            lyricSearching=false
        }
    }
    var songEditorHostKey:[AnyHashable]{
        guard showEditMetadata else{return []}
        return [AnyHashable(theme),AnyHashable(uiLanguage),AnyHashable(effectsEnabled),AnyHashable(activeArtworkTint),AnyHashable(musicBackdropActive),
            AnyHashable(state.current?.id ?? ""),AnyHashable(state.lyrics.isEmpty),AnyHashable(state.plainLyrics.isEmpty),
            AnyHashable(editFullscreenLyricSize),AnyHashable(lyricFontSize),AnyHashable(lyricLineSpacing),
            AnyHashable(fullscreenLyricFontSize),AnyHashable(fullscreenLyricLineSpacing),
            AnyHashable(lyricBold),AnyHashable(lyricCentered),AnyHashable(lyricFontFamily),AnyHashable(editorTab)]
    }
    var songEditorDialog:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:12){
                Image(systemName:"music.note").font(.title2.weight(.semibold)).foregroundStyle(accent)
                    .frame(width:32,height:32).background(accent.opacity(0.14),in:RoundedRectangle(cornerRadius:10))
                Text(I18n.text("Edit song information")).font(.headline).overlay{OMPSettingsTitleDrag()}
                Spacer(minLength:8).overlay{OMPSettingsTitleDrag()}
                Button(action:closeSongEditor){Image(systemName:"xmark").font(.system(size:14,weight:.semibold)).frame(width:32,height:32).contentShape(Rectangle())}
                    .buttonStyle(.plain).background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                    .accessibilityLabel(I18n.text("Cancel"))
            }
            songEditorField("Song title",symbol:"music.note",value:songEditorState.binding(\.manualTitle))
            songEditorField("Artist",symbol:"person",value:songEditorState.binding(\.manualArtist))
            songEditorTabs
            Group{
                if editorTab=="cover"{
                    manualCoverPanel
                }else if editorTab=="import"{
                    manualLyricImportPanel
                }else if editorTab=="lyrics"{
                    songEditorLyricsSearch
                }else{
                    OMPScrollView{
                        songEditorTabContent.frame(maxWidth:.infinity,alignment:.topLeading)
                    }
                    
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .padding(10)
            .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:12))
            .clipped()
            Divider()
            songEditorFooter
        }
        .padding(16)
        .controlSize(.regular)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .transaction{tx in tx.animation=nil;tx.disablesAnimations=true}
        .onExitCommand{closeSongEditor()}
        .onChange(of:editorTab){tab in
            if tab=="cover",editorCover==nil,let item=editingSong{
                editorCover=OMPSongArt.load(item.id)
            }
        }
    }
    func songEditorField(_ title:String,symbol:String,value:Binding<String>)->some View{
        HStack(spacing:10){
            Label(I18n.text(title),systemImage:symbol).font(.system(size:13,weight:.semibold))
                .lineLimit(1).frame(width:132,alignment:.leading)
            TextField(I18n.text(title),text:value).textFieldStyle(.plain)
                .padding(.horizontal,10).frame(minHeight:32)
                .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
                .overlay{RoundedRectangle(cornerRadius:8).strokeBorder(Color.primary.opacity(0.13),lineWidth:1).allowsHitTesting(false)}
        }
    }
    var songEditorTabs:some View{
        let tabs=[("lyrics","Lyrics","music.note.list"),("import","Import lyrics","pencil"),("cover","Artwork","photo"),("type","Lyrics typography","textformat")]
        return HStack(spacing:7){
            ForEach(tabs.indices,id:\.self){i in
                let tab=tabs[i],selected=editorTab==tab.0
                Button{editorTab=tab.0}label:{
                    Label(I18n.text(tab.1),systemImage:tab.2)
                        .font(.system(size:13,weight:selected ? .semibold:.medium)).lineLimit(1).minimumScaleFactor(0.72)
                        .padding(.horizontal,5)
                        .frame(maxWidth:.infinity,minHeight:36)
                        .background(selected ? accent.opacity(0.35):Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                        .overlay{RoundedRectangle(cornerRadius:9).strokeBorder(selected ? accent.opacity(0.85):Color.primary.opacity(0.09),lineWidth:1).allowsHitTesting(false)}
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
            }
        }.id(editorTab)
    }
}
