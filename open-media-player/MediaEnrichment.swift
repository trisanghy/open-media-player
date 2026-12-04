import Foundation

struct TimedLyric: Equatable {
    let seconds: Double
    let text: String
}
enum OMPLyricExport {
    static let credit="Shared via Open Media Player by trisanghy"
    static let lrcCredit="[by:Open Media Player by trisanghy]"
    static func isCredit(_ text:String)->Bool{
        let line=text.replacingOccurrences(of:#"^\s*(\[\d{1,3}:\d{2}(?:\.\d{1,3})?\])+\s*"#,with:"",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
        return [credit,lrcCredit,"Shared via Open Media Player — https://trisanghy.github.io/","[by:Open Media Player — https://trisanghy.github.io/]","credit: Open Media Player by trisanghy"].contains(line)
    }
    static func localImportText(_ text:String)->String{
        text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
    }
    static func withoutCredit(_ text:String)->String {
        var lines=text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n").filter{!isCredit($0)}
        while let last=lines.last,last.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{lines.removeLast()}
        return lines.joined(separator:"\n")
    }
    static func credited(_ text:String,timed:Bool,duration:Double=0)->String {
        let clean=withoutCredit(text)
        guard !clean.isEmpty else{return ""}
        guard timed else{return clean+"\n\n"+credit+"\n"}
        let rows=EnrichmentTools.lrc(clean)
        guard duration.isFinite,duration>1,let last=rows.last(where:{!$0.text.isEmpty}) else{return clean+"\n"+lrcCredit+"\n"}
        let end=floor((duration-1)*100)/100
        let creditAt=max(floor((duration-5)*100)/100,last.seconds+0.01)
        guard end>creditAt else{return clean+"\n"+lrcCredit+"\n"}
        let kept=rows.filter{!$0.text.isEmpty || $0.seconds<creditAt}
        return lrc(kept+[TimedLyric(seconds:creditAt,text:credit),TimedLyric(seconds:end,text:"")],offset:0)+"\n"
    }
    static func plain(_ lines:[TimedLyric],_ text:String)->String{
        text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? lines.map{$0.text}.joined(separator:"\n"):text
    }
    static func lrc(_ lines:[TimedLyric],offset:Double)->String{
        let shift=offset.isFinite ? offset:0
        return lines.filter{$0.seconds.isFinite}.map{line in
            let cs=Int((min(3599999,max(0,line.seconds-shift))*100).rounded())
            let stamp=String(format:"[%02d:%02d.%02d]",cs/6000,(cs/100)%60,cs%100)
            return stamp+line.text.components(separatedBy:.newlines).joined(separator:" ")
        }.joined(separator:"\n")
    }
}
struct OMPManualLyric: Codable, Identifiable {
    let id:String
    let title:String
    let artist:String
    let album:String
    let duration:Double
    let synced:String
    let plain:String
    init?(row:[String:Any]){
        guard row["instrumental"] as? Bool != true else{return nil}
        title=row["trackName"] as? String ?? ""
        artist=row["artistName"] as? String ?? ""
        album=row["albumName"] as? String ?? ""
        let length=(row["duration"] as? NSNumber)?.doubleValue ?? 0
        duration=length.isFinite && length>0 ? length:0
        synced=row["syncedLyrics"] as? String ?? ""
        plain=row["plainLyrics"] as? String ?? ""
        guard !title.isEmpty,(!synced.isEmpty || !plain.isEmpty),synced.utf8.count+plain.utf8.count<512*1024 else{return nil}
        id=(row["id"] as? NSNumber)?.stringValue ?? title+"|"+artist+"|"+album+"|"+String(duration)
    }
    var hasTiming:Bool{!EnrichmentTools.lrc(synced).isEmpty}
    var displayText:String{plain.isEmpty ? EnrichmentTools.lrc(synced).map{$0.text}.joined(separator:"\n"):plain}
}
struct OMPSelectedLyric:Codable {
    let result:OMPManualLyric
    let timed:Bool
}
enum EnrichmentTools {
    // LRCLIB's full-text search can miss long titles or combined metadata.
    // Use separate fields, folded spelling and distinctive short title fragments.
    static func lyricSearchQueries(title:String,artist:String,searchQuery:String?=nil)->[[(String,String)]] {
        let title=songTitle(title), artist=repairMetadata(artist).trimmingCharacters(in:.whitespacesAndNewlines)
        let query=(searchQuery ?? title).trimmingCharacters(in:.whitespacesAndNewlines)
        let combined=songKey(title+" "+artist)
        let isDefault=searchQuery==nil || songKey(query)==combined || songKey(query)==songKey(title)
        let target=isDefault ? title:query
        let folded=songKey(target), a=artistKey(artist)
        var result:[[(String,String)]]=[], seen=Set<String>()
        func add(_ pairs:[(String,String)]){
            guard !pairs.isEmpty,pairs.allSatisfy({!$0.1.isEmpty}) else{return}
            let key=pairs.map{$0.0+"="+$0.1.lowercased()}.joined(separator:"&")
            if seen.insert(key).inserted{result.append(pairs)}
        }
        add([("q",query)])
        add([("q",target)])
        add([("q",folded)])
        if isDefault && !artist.isEmpty{
            add([("track_name",target),("artist_name",artist)])
            add([("track_name",folded),("artist_name",a)])
        }
        add([("track_name",target)])
        let words=folded.split(separator:" ").map(String.init)
        if words.count>=4{
            // Include first and last words without forcing every middle token.
            let fragments=[Array(words.prefix(3))+Array(words.suffix(2)),Array(words.prefix(4)),Array(words.suffix(4)),Array(words.prefix(3))]
            for fragment in fragments{
                let short=fragment.joined(separator:" ")
                add([("q",short)])
                if isDefault && !a.isEmpty{add([("track_name",short),("artist_name",a)])}
            }
        }
        return result
    }
    // Artist and duration are ranking hints for manual search, never filters.
    static func manualLyrics(title:String,artist:String,duration:Double,searchQuery:String?=nil) async throws -> [OMPManualLyric] {
        let query=(searchQuery ?? title).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else{return []}
        let isDefault=searchQuery==nil || songKey(query)==songKey(title+" "+artist) || songKey(query)==songKey(title)
        let rankTitle=isDefault ? title:query
        let queries=lyricSearchQueries(title:title,artist:artist,searchQuery:searchQuery)
        var found:[String:OMPManualLyric]=[:]
        var succeeded=false
        for (index,params) in queries.enumerated(){
            try Task.checkCancellation()
            guard let u=url("https://lrclib.net/api/search",params) else{continue}
            do{
                let data=try await request(u,timeout:8)
                guard let rows=try JSONSerialization.jsonObject(with:data) as? [[String:Any]] else{continue}
                succeeded=true
                for row in rows{if let item=OMPManualLyric(row:row){found[item.id]=item}}
            }catch{try Task.checkCancellation()}
            // Avoid unnecessary broad requests once a title-only lookup has
            // already returned a matching title (including alternate artists).
            if index>=2 && found.values.contains(where:{songKey($0.title)==songKey(rankTitle)}){break}
        }
        guard succeeded else{throw URLError(.cannotLoadFromNetwork)}
        func rank(_ x:OMPManualLyric)->Double{
            max(similarity(songKey(rankTitle),songKey(x.title)),similarity(songKey(rankTitle),songKey(x.title+" "+x.artist)))*100 + similarity(artistKey(artist),artistKey(x.artist))*15 +
            (duration>0 && x.duration>0 ? max(0,10-abs(duration-x.duration)):0) + (x.hasTiming ? 2:0)
        }
        return Array(found.values.sorted{rank($0)>rank($1)}.prefix(60))
    }
    static func lrc(_ text:String)->[TimedLyric] {
        let pattern = try! NSRegularExpression(pattern:#"\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]"#)
        var result:[TimedLyric]=[]
        var offset=0.0
        if let match=text.range(of:#"\[offset:[+-]?\d+\]"#,options:.regularExpression) {
            offset=(Double(text[match].dropFirst(8).dropLast()) ?? 0)/1000
        }
        for line in text.components(separatedBy:.newlines) {
            let ns=line as NSString
            let matches=pattern.matches(in:line,range:NSRange(location:0,length:ns.length))
            guard let last=matches.last else{continue}
            let value=ns.substring(from:last.range.location+last.range.length).trimmingCharacters(in:.whitespaces)
            for m in matches {
                if let minutes=Double(ns.substring(with:m.range(at:1))),let seconds=Double(ns.substring(with:m.range(at:2))),seconds<60 {
                    result.append(TimedLyric(seconds:max(0,minutes*60+seconds+offset),text:value))
                }
            }
        }
        return result.sorted{$0.seconds<$1.seconds}
    }
    static func activeLine(_ lines:[TimedLyric],_ time:Double)->Int? {
        var low=0,high=lines.count
        while low<high{let mid=(low+high)/2;if lines[mid].seconds<=time{low=mid+1}else{high=mid}}
        return low>0 ? low-1:nil
    }
    static func cleanTitle(_ url:URL)->String {
        var s=url.deletingPathExtension().lastPathComponent.replacingOccurrences(of:".",with:" ").replacingOccurrences(of:"_",with:" ")
        s=s.replacingOccurrences(of:#"(?i)\b(480p|720p|1080p|2160p|4k|bluray|brrip|web[- ]?dl|webrip|x264|x265|hevc|h264|h265)\b.*$"#,with:"",options:.regularExpression)
        return s.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    // Lyrics lookup is separate from movie filename parsing.
    static func repairMetadata(_ value:String)->String {
        var result=value
        for _ in 0..<2 {
            guard ["Ã","Ä","Â","á»","áº","â€","Æ"].contains(where:{result.contains($0)}) else{break}
            let bytes=result.data(using:.windowsCP1252) ?? result.data(using:.isoLatin1)
            guard let bytes,let decoded=String(data:bytes,encoding:.utf8),decoded != result,!decoded.contains("�") else{break}
            result=decoded
        }
        return result
    }
    static func songKey(_ value:String)->String {
        let folded=repairMetadata(value).folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"vi"))
            .lowercased().replacingOccurrences(of:"đ",with:"d")
        return folded.replacingOccurrences(of:#"[^\p{L}\p{N}]+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func songTitle(_ value:String)->String {
        var s=repairMetadata(value).replacingOccurrences(of:#"(?i)\.(mp3|flac|wav|m4a|aac|ogg|opus|wma|alac|ape)$"#,with:"",options:.regularExpression)
        s=s.replacingOccurrences(of:"_",with:" ").replacingOccurrences(of:".",with:" ")
        s=s.replacingOccurrences(of:#"^\s*\d{1,3}\s*[-._ ]+\s*"#,with:"",options:.regularExpression)
        s=s.replacingOccurrences(of:#"(?i)[\(\[][^)\]]*(official|lyrics?|audio|video|mv|hq|hd|kbps|320k|128k)[^)\]]*[\)\]]"#,with:" ",options:.regularExpression)
        s=s.replacingOccurrences(of:#"(?i)\s*(?:[-|]\s*)?\b(official\s*(music\s*video|audio|video|mv)?|lyrics?|lyric\s*video|320\s*kbps|128\s*kbps|high\s*quality|full\s*hd)\b\s*$"#,with:"",options:.regularExpression)
        return s.replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression).trimmingCharacters(in:CharacterSet(charactersIn:" -_ |"))
    }
    static func artistKey(_ value:String)->String {
        let k=songKey(value).replacingOccurrences(of:#"\s+idol$"#,with:"",options:.regularExpression)
        // Explicit known aliases only; do not strip suffixes from unrelated artists.
        if ["son tung","son tung m tp","son tung mtp","son tung mt p","mtp son tung","m tp son tung"].contains(k){return "son tung"}
        return k
    }
    // Cover identity is title + performer. Duration may differ due to silence,
    // a local edit or encoding; unlike synced lyrics, artwork has no time axis.
    static func artworkMatches(titles:Set<String>,artist:String,title:String,performer:String)->Bool {
        let a=artistKey(artist)
        return !a.isEmpty && a==artistKey(performer) && titles.contains(songKey(title))
    }
    static func artistQueries(_ value:String)->[String] {
        let raw=repairMetadata(value).trimmingCharacters(in:.whitespacesAndNewlines)
        var values=[raw]
        if artistKey(raw)=="son tung"{values += ["Sơn Tùng M-TP","Son Tung M-TP","Sơn Tùng","Son Tung MTP"]}
        values.append(songKey(raw))
        var seen=Set<String>()
        return values.filter{!$0.isEmpty && seen.insert($0).inserted}
    }
    static func preferredArtist(_ value:String)->String {
        artistKey(value)=="son tung" ? "Sơn Tùng M-TP" : repairMetadata(value)
    }
    static func plainFallback(titles:[String],artist:String,row:[String:Any])->[String:Any]? {
        let title=row["trackName"] as? String ?? "", performer=row["artistName"] as? String ?? ""
        guard !artistKey(artist).isEmpty,artistKey(artist)==artistKey(performer),
              titles.contains(where:{songKey($0)==songKey(title)}),
              row["instrumental"] as? Bool != true else{return nil}
        var plain=row["plainLyrics"] as? String ?? ""
        if plain.isEmpty {plain=lrc(row["syncedLyrics"] as? String ?? "").map(\.text).joined(separator:"\n")}
        guard !plain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return nil}
        // A different recording may share the text but not the timings.
        return ["trackName":title,"artistName":performer,"plainLyrics":plain,"source":"LRCLIB text only"]
    }
    static func similarity(_ a:String,_ b:String)->Double {
        let x=Array(a.prefix(160)),y=Array(b.prefix(160))
        if x==y{return x.isEmpty ? 0:1}
        guard !x.isEmpty,!y.isEmpty else{return 0}
        var prev=Array(0...y.count)
        for (i,c) in x.enumerated() {
            var next=[i+1]
            for (j,d) in y.enumerated(){next.append(min(min(next[j]+1,prev[j+1]+1),prev[j]+(c==d ? 0:1)))}
            prev=next
        }
        return 1-Double(prev[y.count])/Double(max(x.count,y.count))
    }
    static func songTitles(_ title:String,_ filename:String,_ artist:String)->[String] {
        var out:[String]=[]
        func add(_ v:String){let c=songTitle(v);if !c.isEmpty,!out.contains(c){out.append(c)}}
        for v in [title,filename] {
            add(v)
            for p in v.components(separatedBy:" - ") {if artistKey(p) != artistKey(artist){add(p)}}
            let c=songTitle(v),k=songKey(c),a=artistKey(artist)
            if !a.isEmpty,k.hasSuffix(" "+a){add(String(k.dropLast(a.count+1)))}
            if !a.isEmpty,k.hasPrefix(a+" "){add(String(k.dropFirst(a.count+1)))}
        }
        return Array(out.prefix(6))
    }
    static func canonicalSong(title:String,filename:String,artist:String,duration:Double,row:[String:Any])->[String]? {
        let name=(row["trackName"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let performer=(row["artistName"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,!performer.isEmpty,songTitles(title,filename,artist).contains(where:{songKey($0)==songKey(name)}) else{return nil}
        let actual=(row["duration"] as? NSNumber)?.doubleValue ?? 0
        let known=duration.isFinite && duration>0 && actual>0
        guard artist.isEmpty ? (known && abs(duration-actual)<=4) : similarity(artistKey(artist),artistKey(performer))>=0.92 else{return nil}
        guard !known || abs(duration-actual)<=4 else{return nil}
        return [name,performer]
    }
    static func lyricScore(titles:[String],artist:String,duration:Double,row:[String:Any])->Double? {
        let name=songKey(songTitle(row["trackName"] as? String ?? ""))
        let performer=artistKey(row["artistName"] as? String ?? "")
        let a=artistKey(artist)
        let scores=titles.map{t -> Double in
            let k=songKey(t)
            let raw=similarity(k,name)
            if name.count>=7,(" "+k+" ").contains(" "+name+" "){return max(raw,0.91)}
            return raw
        }
        let ts=scores.max() ?? 0, ars=similarity(a,performer)
        let actual=(row["duration"] as? NSNumber)?.doubleValue ?? 0
        let known=duration.isFinite && duration>0 && actual>0
        let diff=known ? abs(actual-duration):0
        let synced = !(row["syncedLyrics"] as? String ?? "").isEmpty
        let plain = !(row["plainLyrics"] as? String ?? "").isEmpty
        guard row["instrumental"] as? Bool != true, synced || plain else{return nil}
        guard ts >= (a.isEmpty ? 0.99:0.82), a.isEmpty ? (known && diff<=4) : ars>=0.78 else{return nil}
        // Unknown or substantially different recording: don't auto-select synced timestamps.
        guard !known || diff<=max(12,duration*0.08) else{return nil}
        return ts*60+ars*30+(known ? max(0,10-diff):0)+(synced ? 0.5:0)
    }
    static func findLyrics(title:String,filename:String,artist:String,album:String,duration:Double) async -> [String:Any]? {
        let titles=songTitles(title,filename,artist)
        guard !titles.isEmpty else{return nil}
        let aliases=artistQueries(artist)
        for alias in aliases.prefix(2) {
            var params=[("track_name",titles[0]),("artist_name",alias)]
            if !album.isEmpty{params.append(("album_name",album))}
            if duration.isFinite,duration>=1,duration<=3600{params.append(("duration",String(Int(duration.rounded()))))}
            if let u=url("https://lrclib.net/api/get",params),let row=try? await json(u),
               lyricScore(titles:titles,artist:artist,duration:duration,row:row) != nil{return row}
        }
        var queries:[[ (String,String) ]]=[]
        var plainCandidate:[String:Any]?
        func add(_ q:[(String,String)]){if !queries.contains(where:{$0.map{$0.0+"="+$0.1}==q.map{$0.0+"="+$0.1}}){queries.append(q)}}
        // Search the combined title/artist first. Some indexed artist fields
        // use an official stage name even when the local tag is abbreviated.
        for alias in aliases.prefix(4) {
            add([("q",titles[0]+" "+alias)])
            add([("track_name",titles[0]),("artist_name",alias)])
        }
        // MusicBrainz can recover canonical accented metadata from fuzzy tokens.
        let words=songKey(titles[0]).split(separator:" ").map(String.init)
        if !artist.isEmpty,!words.isEmpty,!Task.isCancelled {
            let rec=words.map{$0+"~1"}.joined(separator:" AND ")
            let ar=artistKey(artist).split(separator:" ").joined(separator:" ")
            let q="recording:("+rec+") AND artist:("+ar+")"
            if let u=url("https://musicbrainz.org/ws/2/recording",[("query",q),("fmt","json"),("limit","5")]),
               let data=try? await json(u),let rows=data["recordings"] as? [[String:Any]] {
                for r in rows.prefix(3) {
                    guard let t=r["title"] as? String,similarity(songKey(t),songKey(titles[0]))>=0.82 else{continue}
                    let credits=r["artist-credit"] as? [[String:Any]] ?? []
                    let a=credits.compactMap{$0["name"] as? String}.joined(separator:" ")
                    if similarity(artistKey(a),artistKey(artist))>=0.78{add([("track_name",t),("artist_name",a)])}
                }
            }
        }
        for t in titles.prefix(3) {
            if !artist.isEmpty{add([("track_name",t),("artist_name",artist)]);add([("track_name",songKey(t)),("artist_name",artistKey(artist))])}
            add([("q",t)])
        }
        if !artist.isEmpty{add([("q",artistKey(artist))])}
        var best:([String:Any],Double)?
        // Reserve the same short-title fallback used by manual search.
        // Do not let the primary-query cap silently drop these candidates.
        let primary=Array(queries.prefix(10))
        var attempted=Set<String>()
        for params in primary+lyricSearchQueries(title:titles[0],artist:artist) {
            let key=params.map{$0.0+"="+$0.1.lowercased()}.joined(separator:"&")
            guard attempted.insert(key).inserted else{continue}
            if Task.isCancelled{return nil}
            guard let u=url("https://lrclib.net/api/search",params),let bytes=try? await request(u),
                  let rows=(try? JSONSerialization.jsonObject(with:bytes)) as? [[String:Any]] else{continue}
            for row in rows {
                if plainCandidate==nil {plainCandidate=plainFallback(titles:titles,artist:artist,row:row)}
                guard let score=lyricScore(titles:titles,artist:artist,duration:duration,row:row) else{continue}
                if best == nil || score>best!.1{best=(row,score)}
            }
            if let b=best,b.1>=98{return b.0}
        }
        if let result=best?.0{return result}
        if let result=plainCandidate{return result}
        // lyrics.ovh returns text only. Never synthesize LRC timing.
        guard !artist.isEmpty,!Task.isCancelled else{return nil}
        for (name,alias) in titles.prefix(2).flatMap({name in aliases.prefix(3).map{(name,$0)}}) {
            var parts=URLComponents();parts.scheme="https";parts.host="api.lyrics.ovh"
            let allowed=CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn:"/;?#%"))
            guard let ar=alias.addingPercentEncoding(withAllowedCharacters:allowed),let song=name.addingPercentEncoding(withAllowedCharacters:allowed) else{continue}
            parts.percentEncodedPath="/v1/"+ar+"/"+song
            if let u=parts.url,let row=try? await json(u),let lyrics=row["lyrics"] as? String,!lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!Task.isCancelled {
                return ["trackName":name,"artistName":preferredArtist(alias),"plainLyrics":lyrics,"source":"lyrics.ovh"]
            }
        }
        return nil
    }
    static func titleYear(_ url:URL)->(String,String?) {
        let s=cleanTitle(url)
        guard let r=s.range(of:#"\b(19|20)\d{2}\b"#,options:.regularExpression) else{return(s,nil)}
        let title=s[..<r.lowerBound].trimmingCharacters(in:CharacterSet(charactersIn:" ()[]-"))
        return title.isEmpty ? (s,nil):(title,String(s[r]))
    }
    static func sidecars(_ url:URL,extensions:Set<String>)->[URL] {
        guard url.isFileURL else{return[]}
        let stem=url.deletingPathExtension().lastPathComponent.lowercased()
        let candidates=(try? FileManager.default.contentsOfDirectory(at:url.deletingLastPathComponent(),includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles])) ?? []
        return candidates.filter {
            let name=$0.deletingPathExtension().lastPathComponent.lowercased()
            return extensions.contains($0.pathExtension.lowercased()) && (name==stem || name.hasPrefix(stem+".") || name.hasPrefix(stem+"-"))
        }.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    }
    static func url(_ base:String,_ pairs:[(String,String)])->URL? {
        var parts=URLComponents(string:base)
        parts?.queryItems=pairs.map{URLQueryItem(name:$0.0,value:$0.1)}
        return parts?.url
    }
    static func request(_ url:URL,headers:[String:String]=[:],body:Data?=nil,limit:Int=4*1024*1024,timeout:TimeInterval=20) async throws -> Data {
        guard url.scheme=="https" else{throw URLError(.unsupportedURL)}
        var req=URLRequest(url:url,timeoutInterval:timeout)
        req.setValue("OpenMediaPlayer/0.4 (https://github.com/trisanghy/open-media-player)",forHTTPHeaderField:"User-Agent")
        headers.forEach{req.setValue($0.value,forHTTPHeaderField:$0.key)}
        if let body{req.httpMethod="POST";req.httpBody=body}
        let (bytes,response)=try await URLSession.shared.bytes(for:req)
        guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),response.url?.scheme=="https" else{throw URLError(.badServerResponse)}
        var data=Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count<limit else{throw CocoaError(.fileReadTooLarge)}
            data.append(byte)
        }
        return data
    }
    static func json(_ url:URL,headers:[String:String]=[:],body:Data?=nil,timeout:TimeInterval=20) async throws -> [String:Any] {
        let data=try await request(url,headers:headers,body:body,timeout:timeout)
        guard let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw URLError(.cannotParseResponse)}
        return obj
    }
}
struct SubtitleChoice: Identifiable {
    let id: Int
    let name: String
    let language: String
    let release: String
    let downloads: Int
    let hearingImpaired: Bool
    var directURL: URL? = nil
    var guestDocumentID: String? = nil
}
