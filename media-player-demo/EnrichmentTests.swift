import Foundation
@main struct EnrichmentTests {
 static func main() {
    let lines=EnrichmentTools.lrc("[offset:500]\n[00:01.50][00:03.00]Test\n[00:02.00]Second")
    precondition(lines.count==3 && lines[0].seconds==2 && lines[2].seconds==3.5)
    precondition(OMPLyricExport.lrc(lines,offset:0.5)=="[00:01.50]Test\n[00:02.00]Second\n[00:03.00]Test")
    precondition(OMPLyricExport.plain(lines,"")=="Test\nSecond\nTest")
    precondition(OMPLyricExport.plain([],"Plain words")=="Plain words")
    precondition(EnrichmentTools.activeLine(lines,1)==nil)
    precondition(EnrichmentTools.activeLine(lines,2.5)==1)
    precondition(EnrichmentTools.activeLine(lines,8)==2)
    let title=EnrichmentTools.titleYear(URL(fileURLWithPath:"/tmp/Example.Movie.2022.1080p.mkv"))
    precondition(title.0=="Example Movie" && title.1=="2022")
    precondition(EnrichmentTools.songKey("Chưa Bao Giờ")=="chua bao gio")
    precondition(EnrichmentTools.artistKey("Trung Quan Idol")=="trung quan")
    precondition(EnrichmentTools.songTitle("01 - Chưa Bao Giờ (Official Audio).mp3")=="Chưa Bao Giờ")
    precondition(EnrichmentTools.similarity("chua bao gio","chua bao go")>=0.85)
    let row:[String:Any]=["trackName":"Chưa Bao Giờ","artistName":"Trung Quân","duration":245,"plainLyrics":"test"]
    let titles=EnrichmentTools.songTitles("Chua Bao Gio","Chua Bao Gio_Official Audio","Trung Quan Idol")
    precondition(EnrichmentTools.lyricScore(titles:titles,artist:"Trung Quan Idol",duration:245,row:row) != nil)
    precondition(EnrichmentTools.lyricScore(titles:titles,artist:"Other Artist",duration:245,row:row) == nil)
    precondition(EnrichmentTools.lyricScore(titles:titles,artist:"Trung Quan Idol",duration:390,row:row) == nil)
    precondition(EnrichmentTools.repairMetadata("Chưa Bao Giờ")=="Chưa Bao Giờ")
    let corrupt=String(data:Data("Đừng Buông Tay Anh".utf8),encoding:.windowsCP1252)
    if let corrupt {precondition(EnrichmentTools.repairMetadata(corrupt)=="Đừng Buông Tay Anh")}
    let song:[String:Any]=["trackName":"Anh Sai Rồi","artistName":"Sơn Tùng M-TP","duration":260,"plainLyrics":"synthetic test","syncedLyrics":"[00:01.00]synthetic test"]
    let names=EnrichmentTools.songTitles("Anh Sai Roi","Anh Sai Roi","son tung")
    precondition(EnrichmentTools.artistKey("son tung")==EnrichmentTools.artistKey("Sơn Tùng (M-TP)"))
    precondition(EnrichmentTools.artistKey("Sơn Tùng MT-P")==EnrichmentTools.artistKey("son tung"))
    precondition(EnrichmentTools.artistQueries("son tung").contains("Sơn Tùng M-TP"))
    precondition(EnrichmentTools.lyricScore(titles:names,artist:"son tung",duration:260,row:song) != nil)
    precondition(EnrichmentTools.lyricScore(titles:names,artist:"son tung",duration:390,row:song) == nil)
    let fallback=EnrichmentTools.plainFallback(titles:names,artist:"son tung",row:song)
    precondition(fallback?["plainLyrics"] as? String=="synthetic test" && fallback?["syncedLyrics"]==nil)
    precondition(EnrichmentTools.plainFallback(titles:names,artist:"Other Artist",row:song)==nil)
    precondition(EnrichmentTools.plainFallback(titles:["Other Song"],artist:"son tung",row:song)==nil)
    let coverTitles:Set<String>=[EnrichmentTools.songKey("Chia Cách Bình Yên")]
    precondition(EnrichmentTools.artworkMatches(titles:coverTitles,artist:"Quoc Thien",title:"Chia Cách Bình Yên",performer:"Quốc Thiên"))
    precondition(!EnrichmentTools.artworkMatches(titles:coverTitles,artist:"Quốc Thiên",title:"Chia Cách Bình Yên (Live)",performer:"Quốc Thiên"))
    precondition(!EnrichmentTools.artworkMatches(titles:coverTitles,artist:"Quốc Thiên",title:"Chia Cách Bình Yên",performer:"Other Artist"))
    print("Enrichment: regression checks passed")
 }
}
