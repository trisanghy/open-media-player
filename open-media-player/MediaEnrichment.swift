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
        guard duration.isFinite,duration>1,let last=rows.last(where:{!$0.text.isEmpty}) else{return clean+"\n"}
        let end=floor((duration-1)*100)/100
        let nominal=floor((duration-5)*100)/100
        // An exported trailing blank clears our own credit, not the sung phrase.
        // Reuse the existing valid credit anchor when re-exporting the same track.
        let prior=EnrichmentTools.lrc(text)
        let priorCredit=prior.last(where:{isCredit($0.text)})?.seconds
        let generatedTail=priorCredit != nil && prior.last.map{ $0.text.isEmpty && abs($0.seconds-end)<0.005 } == true
        let finalRest=rows.first(where:{$0.text.isEmpty && $0.seconds>last.seconds && !(generatedTail && abs($0.seconds-end)<0.005)})?.seconds
        let priorAnchor=generatedTail ? priorCredit:nil
        let creditAt=max(nominal,finalRest ?? nominal,priorAnchor ?? nominal)
        guard end>creditAt,creditAt>last.seconds else{return clean+"\n"}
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
    static func lyricKeywords(_ query:String)->[String]{
        var seen=Set<String>()
        return query.components(separatedBy:CharacterSet(charactersIn:";|\n")).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty && seen.insert($0.lowercased()).inserted}
    }
    static func lyricSearchQueries(title:String,artist:String,searchQuery:String?=nil)->[[(String,String)]] {
        let title=songTitle(title), artist=repairMetadata(artist).trimmingCharacters(in:.whitespacesAndNewlines)
        let terms=lyricKeywords(searchQuery ?? title)
        var result:[[(String,String)]]=[], seen=Set<String>()
        func add(_ pairs:[(String,String)]){
            guard !pairs.isEmpty,pairs.allSatisfy({!$0.1.isEmpty}) else{return}
            let key=pairs.map{$0.0+"="+$0.1.lowercased()}.joined(separator:"&")
            if seen.insert(key).inserted{result.append(pairs)}
        }
        // Preserve the exact website-style combined query and structured
        // metadata lookups before broad title searches can fill the list.
        for term in terms.prefix(8){add([("q",term)])}
        for alias in artistQueries(artist).prefix(3){
            add([("q",title+" "+alias)])
            add([("track_name",title),("artist_name",alias)])
            add([("track_name",songKey(title)),("artist_name",songKey(alias))])
            add([("q",songKey(title)+" "+songKey(alias))])
        }
        for term in terms.prefix(8){add([("q",songKey(term))])}
        add([("track_name",title)]);add([("q",title)]);add([("q",songKey(title))])
        for term in terms.prefix(8){
            let k=songKey(term)
            let target=k==songKey(title+" "+artist) || k==songKey(artist+" "+title) ? title:term
            add([("track_name",target)])
            if !artist.isEmpty{add([("track_name",target),("artist_name",artist)])}
            let words=songKey(target).split(separator:" ").map(String.init)
            if words.count>=4{
                for fragment in [Array(words.prefix(3)),Array(words.suffix(4)),Array(words.prefix(3))+Array(words.suffix(2))]{
                    add([("q",fragment.joined(separator:" "))])
                }
            }
        }
        return Array(result.prefix(32))
    }
    static func mergedManualLyrics(_ rows:[OMPManualLyric],title:String,artist:String,duration:Double,searchQuery:String?=nil)->[OMPManualLyric]{
        let titleKey=songKey(title),a=artistKey(artist)
        let terms=lyricKeywords(searchQuery ?? title).map(songKey)
        var found:[String:OMPManualLyric]=[:]
        for row in rows{
            if let old=found[row.id],old.hasTiming && !row.hasTiming{continue}
            found[row.id]=row
        }
        func rank(_ row:OMPManualLyric)->Double{
            let t=songKey(row.title),ar=artistKey(row.artist)
            let exactTitle=t==titleKey && !titleKey.isEmpty,exactArtist=artistSimilarity(ar,a)>=0.99
            let diff=duration>0 && row.duration>0 ? abs(duration-row.duration):999
            let target=max(similarity(titleKey,t),terms.map{max(similarity($0,t),similarity($0,songKey(row.title+" "+row.artist)))}.max() ?? 0)
            return target*100 + artistSimilarity(a,ar)*60 + (exactTitle ? 45:0) + (exactArtist ? 65:0) +
                (diff<=4 ? 35:max(0,15-diff)) + (row.hasTiming ? 12:0)
        }
        return found.values.sorted{let l=rank($0),r=rank($1);return l==r ? $0.id<$1.id:l>r}
    }
    // Bounded concurrent requests; no early exit on a title-only hit.
    static func manualLyrics(title:String,artist:String,duration:Double,searchQuery:String?=nil) async throws -> [OMPManualLyric] {
        var urls=lyricSearchQueries(title:title,artist:artist,searchQuery:searchQuery).compactMap{url("https://lrclib.net/api/search",$0)}
        if duration.isFinite,duration>=1,duration<=3600,!artist.isEmpty{
            let length=String(Int(duration.rounded()))
            for name in [songTitle(title),songKey(title)]{
                if let u=url("https://lrclib.net/api/get-cached",[("track_name",name),("artist_name",artist),("album_name",""),("duration",length)]),!urls.contains(u){urls.insert(u,at:0)}
            }
        }
        var rows:[OMPManualLyric]=[],succeeded=false
        for start in stride(from:0,to:urls.count,by:4){
            try Task.checkCancellation()
            let batch=Array(urls[start..<min(start+4,urls.count)])
            await withTaskGroup(of:[OMPManualLyric]?.self){group in
                for u in batch{
                    group.addTask{
                        do{
                            let data=try await request(u,headers:["Cache-Control":"no-cache"],timeout:8)
                            let value=try JSONSerialization.jsonObject(with:data)
                            if let list=value as? [[String:Any]]{return list.compactMap{OMPManualLyric(row:$0)}}
                            if let row=value as? [String:Any],let item=OMPManualLyric(row:row){return [item]}
                        }catch{}
                        return nil
                    }
                }
                for await result in group{if let result{succeeded=true;rows.append(contentsOf:result)}}
            }
        }
        try Task.checkCancellation()
        guard succeeded else{throw URLError(.cannotLoadFromNetwork)}
        return mergedManualLyrics(rows,title:title,artist:artist,duration:duration,searchQuery:searchQuery)
    }
    static func lrc(_ text:String)->[TimedLyric]{lrcCandidate(text,useRust:LibraryTools.rustLRCEnabled)}
    private static let lrcTagPattern = try! NSRegularExpression(pattern:#"\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]"#)
    static func lrcCandidate(_ text:String,useRust:Bool)->[TimedLyric] {
        let pattern = lrcTagPattern
        var result:[TimedLyric]=[]
        var offset=0.0
        if let match=text.range(of:#"\[offset:[+-]?\d+\]"#,options:.regularExpression) {
            offset=(Double(text[match].dropFirst(8).dropLast()) ?? 0)/1000
        }
        #if OMP_RUST_SEARCH
        var tags=Array(repeating:UInt32(0),count:64*3)
        #endif
        for line in text.components(separatedBy:.newlines) {
            #if OMP_RUST_SEARCH
            if useRust{
                var s=line
                let count=s.withUTF8{b in tags.withUnsafeMutableBufferPointer{o in omp_rust_lrc_tags(b.baseAddress,b.count,o.baseAddress,64)}}
                if count==0{continue}
                if count>0{
                    let bytes=Array(line.utf8)
                    let last=Int(tags[(Int(count)-1)*3+2])
                    let value=String(decoding:bytes[(last+1)...],as:UTF8.self).trimmingCharacters(in:.whitespaces)
                    for i in 0..<Int(count){
                        let a=Int(tags[i*3]),c=Int(tags[i*3+1]),e=Int(tags[i*3+2])
                        if let minutes=Double(String(decoding:bytes[a..<c],as:UTF8.self)),
                           let seconds=Double(String(decoding:bytes[(c+1)..<e],as:UTF8.self)),seconds<60{
                            result.append(TimedLyric(seconds:max(0,minutes*60+seconds+offset),text:value))
                        }
                    }
                    continue
                }
            }
            #endif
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
    // Pure normalization only, shared by concurrent lookups. No result,
    // network response or user override is retained in these bounded caches.
    private static let songKeyCache:NSCache<NSString,NSString>={
        let cache=NSCache<NSString,NSString>();cache.countLimit=2048;cache.totalCostLimit=512*1024;return cache
    }()
    private static let artistKeyCache:NSCache<NSString,NSString>={
        let cache=NSCache<NSString,NSString>();cache.countLimit=1024;cache.totalCostLimit=256*1024;return cache
    }()
    // Immutable compiled regexes are safe to share across concurrent lookups.
    // Preserve the original patterns, UTF-16 range and replacement semantics.
    private struct NormalizationPattern{
        let pattern:String
        let compiled:NSRegularExpression?
        init(_ pattern:String){self.pattern=pattern;compiled=try? NSRegularExpression(pattern:pattern)}
        func replace(_ value:String,with replacement:String)->String{
            if let compiled{
                return compiled.stringByReplacingMatches(in:value,range:NSRange(value.startIndex..<value.endIndex,in:value),withTemplate:replacement)
            }
            return value.replacingOccurrences(of:pattern,with:replacement,options:.regularExpression)
        }
    }
    private enum NormalizationPatterns{
        static let nonAlphanumeric=NormalizationPattern(#"[^\p{L}\p{N}]+"#)
        static let audioExtension=NormalizationPattern(#"(?i)\.(mp3|flac|wav|m4a|aac|ogg|opus|wma|alac|ape)$"#)
        static let trackNumber=NormalizationPattern(#"^\s*\d{1,3}\s*[-._ ]+\s*"#)
        static let bracketedQualifier=NormalizationPattern(#"(?i)[\(\[][^)\]]*(official|lyrics?|audio|video|mv|hq|hd|kbps|320k|128k)[^)\]]*[\)\]]"#)
        static let trailingQualifier=NormalizationPattern(#"(?i)\s*(?:[-|]\s*)?\b(official\s*(music\s*video|audio|video|mv)?|lyrics?|lyric\s*video|320\s*kbps|128\s*kbps|high\s*quality|full\s*hd)\b\s*$"#)
        static let whitespace=NormalizationPattern(#"\s+"#)
        static let idolSuffix=NormalizationPattern(#"\s+idol$"#)
    }
    static func songKey(_ value:String)->String {
        let key=value as NSString
        if let cached=songKeyCache.object(forKey:key){return cached as String}
        let folded=repairMetadata(value).folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"vi"))
            .lowercased().replacingOccurrences(of:"đ",with:"d")
        let normalized=NormalizationPatterns.nonAlphanumeric.replace(folded,with:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        songKeyCache.setObject(normalized as NSString,forKey:key,cost:(value.utf8.count+normalized.utf8.count)*2+128)
        return normalized
    }
    // Cache only pure filename normalization. User overrides and online
    // metadata remain authoritative in PlayerState and are never cached here.
    private static let songTitleCache:NSCache<NSString,NSString>={
        let cache=NSCache<NSString,NSString>();cache.countLimit=8192;cache.totalCostLimit=4*1024*1024;return cache
    }()
    static func songTitle(_ value:String)->String {
        let key=value as NSString
        if let cached=songTitleCache.object(forKey:key){return cached as String}
        let title=normalizedSongTitle(value)
        songTitleCache.setObject(title as NSString,forKey:key,cost:(value.utf8.count+title.utf8.count)*2+128)
        return title
    }
    private static func normalizedSongTitle(_ value:String)->String {
        var s=NormalizationPatterns.audioExtension.replace(repairMetadata(value),with:"")
        s=s.replacingOccurrences(of:"_",with:" ").replacingOccurrences(of:".",with:" ")
        s=NormalizationPatterns.trackNumber.replace(s,with:"")
        s=NormalizationPatterns.bracketedQualifier.replace(s,with:" ")
        s=NormalizationPatterns.trailingQualifier.replace(s,with:"")
        return NormalizationPatterns.whitespace.replace(s,with:" ").trimmingCharacters(in:CharacterSet(charactersIn:" -_ |"))
    }
    static func artistKey(_ value:String)->String {
        let key=value as NSString
        if let cached=artistKeyCache.object(forKey:key){return cached as String}
        let k=NormalizationPatterns.idolSuffix.replace(songKey(value),with:"")
        // Explicit known aliases only; do not strip suffixes from unrelated artists.
        let normalized=["son tung","son tung m tp","son tung mtp","son tung mt p","mtp son tung","m tp son tung"].contains(k) ? "son tung":k
        artistKeyCache.setObject(normalized as NSString,forKey:key,cost:(value.utf8.count+normalized.utf8.count)*2+128)
        return normalized
    }
    // Cover identity is title + performer. Duration may differ due to silence,
    // a local edit or encoding; unlike synced lyrics, artwork has no time axis.
    static func artistSimilarity(_ left:String,_ right:String)->Double{
        artistSimilarity(left,right,minimum:0)
    }
    // Only threshold-based callers use this overload. Preserve exact
    // accepted scores, including the original order-independent comparison.
    private static func artistSimilarity(_ left:String,_ right:String,minimum:Double)->Double{
        artistSimilarityKeys(artistKey(left),artistKey(right),minimum:minimum)
    }
    // Compare already-normalized keys without re-running metadata cleanup.
    private static func artistSimilarityKeys(_ a:String,_ b:String,minimum:Double)->Double{
        guard !a.isEmpty,!b.isEmpty else{return 0}
        if a==b{return 1}
        let aa=a.split(separator:" ").sorted(),bb=b.split(separator:" ").sorted()
        return aa==bb ? 1:max(similarity(a,b,minimum:minimum),similarity(aa.joined(separator:" "),bb.joined(separator:" "),minimum:minimum))
    }
    static func titleSimilarity(_ titles:[String],_ title:String)->Double{
        titleSimilarity(titles,title,minimum:0)
    }
    private static func titleSimilarity(_ titles:[String],_ title:String,minimum:Double)->Double{
        let name=songKey(songTitle(title))
        var best=0.0
        for title in titles{
            best=max(best,similarity(songKey(songTitle(title)),name,minimum:minimum))
            if best==1{return best}
        }
        return best
    }
    // The query side of automatic lyric matching is invariant across every
    // candidate and every search variant. Preserve the two distinct title
    // normalization paths (scoring and plain-text identity).
    private struct PreparedLyricQuery{
        let scoreTitles:[String]
        let identityTitles:[String]
        let artist:String
        let duration:Double
        init(titles:[String],artist:String,duration:Double){
            scoreTitles=titles.map{EnrichmentTools.songKey($0)}
            identityTitles=titles.map{EnrichmentTools.songKey(EnrichmentTools.songTitle($0))}
            self.artist=EnrichmentTools.artistKey(artist)
            self.duration=duration
        }
    }
    static func durationCompatible(_ local:Double,_ remote:Double,title:Double,artist:Double)->Bool{
        guard local.isFinite,remote.isFinite,local>0,remote>0 else{return false}
        let diff=abs(local-remote)
        return diff<=15 || (title>=0.90 && artist>=0.75 && diff<=25)
    }
    // Artwork has no time axis: tolerate spelling and word-order differences.
    // Keep this threshold separate from timed lyric and canonical metadata matching.
    static func artworkScore(titles:Set<String>,artist:String,title:String,performer:String)->Double?{
        let name=songKey(songTitle(title)),a=artistKey(artist),p=artistKey(performer)
        guard !name.isEmpty,!titles.isEmpty else{return nil}
        func ordered(_ value:String)->String{value.split(separator:" ").sorted().joined(separator:" ")}
        func match(_ x:String,_ y:String)->Double{
            max(similarity(x,y,minimum:0.8),similarity(ordered(x),ordered(y),minimum:0.8))
        }
        let keys=titles.map{songKey(songTitle($0))}.filter{!$0.isEmpty}
        let ts=keys.map{match($0,name)}.max() ?? 0
        if a.isEmpty{
            // A filename may contain both song and artist without separate tags.
            let combined=p.isEmpty ? 0:(keys.map{match($0,name+" "+p)}.max() ?? 0)
            let score=max(ts,combined)
            return score>=0.8 ? score*100:nil
        }
        let ars=artistSimilarity(artist,performer,minimum:0.8)
        guard ars>=0.8 else{return nil}
        let combined=keys.map{match($0,name+" "+p)}.max() ?? 0
        let titleScore=max(ts,combined)
        guard titleScore>=0.8 else{return nil}
        return titleScore*70+ars*30
    }
    static func artworkMatches(titles:Set<String>,artist:String,title:String,performer:String)->Bool {
        artworkScore(titles:titles,artist:artist,title:title,performer:performer) != nil
    }
    static func artworkSearchTerms(title:String,artist:String,filename:String)->[String]{
        let clean=songTitle(title.isEmpty ? filename:title)
        let variants=artistQueries(artist).prefix(2).map{clean+" "+$0}
        var seen=Set<String>()
        return (variants+[clean,songTitle(filename)]).filter{
            let key=songKey($0)
            return !key.isEmpty && seen.insert(key).inserted
        }
    }
    static func artistQueries(_ value:String)->[String] {
        let raw=repairMetadata(value).trimmingCharacters(in:.whitespacesAndNewlines)
        var values=[raw]
        if artistKey(raw)=="son tung"{values += ["Sơn Tùng M-TP","Son Tung M-TP","Sơn Tùng","Son Tung MTP"]}
        let words=raw.split(separator:" ")
        if words.count>=2 && words.count<=4{values.append(words.reversed().joined(separator:" "))}
        values.append(songKey(raw))
        var seen=Set<String>()
        return values.filter{!$0.isEmpty && seen.insert($0).inserted}
    }
    static func preferredArtist(_ value:String)->String {
        artistKey(value)=="son tung" ? "Sơn Tùng M-TP" : repairMetadata(value)
    }
    private static func plainFallbackIdentityMatches(titles:[String],artist:String,row:[String:Any])->Bool {
        let title=row["trackName"] as? String ?? "", performer=row["artistName"] as? String ?? ""
        return row["instrumental"] as? Bool != true &&
            artistSimilarity(artist,performer,minimum:0.75)>=0.75 &&
            titleSimilarity(titles,title,minimum:0.93)>=0.93
    }
    static func plainFallback(titles:[String],artist:String,row:[String:Any])->[String:Any]? {
        guard plainFallbackIdentityMatches(titles:titles,artist:artist,row:row) else{return nil}
        return plainFallbackText(row)
    }
    private static func plainFallbackText(_ row:[String:Any])->[String:Any]? {
        let title=row["trackName"] as? String ?? "", performer=row["artistName"] as? String ?? ""
        var plain=row["plainLyrics"] as? String ?? ""
        if plain.isEmpty {plain=lrc(row["syncedLyrics"] as? String ?? "").map(\.text).joined(separator:"\n")}
        guard !plain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return nil}
        // A different recording may share the text but not the timings.
        return ["trackName":title,"artistName":performer,"plainLyrics":plain,"source":"LRCLIB text only"]
    }
    // A positive minimum is only for callers that reject scores below it.
    // Scores at or above the minimum are still exact.
    static func similarity(_ a:String,_ b:String,minimum:Double=0)->Double{
        similarityCandidate(a,b,minimum:minimum,useRust:LibraryTools.rustSimilarityEnabled)
    }
    static func similarityCandidate(_ a:String,_ b:String,minimum:Double=0,useRust:Bool)->Double{
        #if OMP_RUST_SEARCH
        if useRust{
            var x=a,y=b
            let result=x.withUTF8{p in y.withUTF8{q in omp_rust_similarity(p.baseAddress,p.count,q.baseAddress,q.count,minimum)}}
            if result>=0{return result}
        }
        #endif
        if a==b{return a.isEmpty ? 0:1}
        let x=Array(a.prefix(160)),y=Array(b.prefix(160))
        guard !x.isEmpty,!y.isEmpty else{return 0}
        let denominator=Double(max(x.count,y.count))
        // Common ends contribute zero edit distance. Strip them only after
        // the original 160-grapheme limit, and keep the original denominator.
        var start=0,xEnd=x.count,yEnd=y.count
        while start<min(xEnd,yEnd),x[start]==y[start]{start+=1}
        while xEnd>start,yEnd>start,x[xEnd-1]==y[yEnd-1]{xEnd-=1;yEnd-=1}
        let width=yEnd-start,height=xEnd-start
        if width==0 || height==0{return 1-Double(max(width,height))/denominator}
        if minimum>0,1-Double(abs(width-height))/denominator<minimum{return 0}
        // A candidate that passes the threshold cannot leave this diagonal
        // band. Keep the original score for every accepted candidate.
        if minimum>0,minimum<=1{
            var limit=Int((1-minimum)*denominator)
            // Match the original floating-point acceptance boundary exactly.
            while limit>0,1-Double(limit)/denominator<minimum{limit-=1}
            while limit<Int(denominator),1-Double(limit+1)/denominator>=minimum{limit+=1}
            let outside=limit+1
            var prev=(0...width).map{min($0,outside)}
            var next=Array(repeating:outside,count:width+1)
            for i in 0..<height{
                let row=i+1,lower=max(1,row-limit),upper=min(width,row+limit)
                guard lower<=upper else{return 0}
                next[0]=min(row,outside)
                if lower>1{next[lower-1]=outside}
                var rowMinimum=next[0]
                let c=x[start+i]
                for j in lower...upper{
                    next[j]=min(outside,min(min(next[j-1]+1,prev[j]+1),prev[j-1]+(c==y[start+j-1] ? 0:1)))
                    rowMinimum=min(rowMinimum,next[j])
                }
                if upper<width{next[upper+1]=outside}
                if rowMinimum>limit{return 0}
                swap(&prev,&next)
            }
            return prev[width]<=limit ? 1-Double(prev[width])/denominator:0
        }
        var prev=Array(0...width)
        var next=Array(repeating:0,count:width+1)
        for i in 0..<height{
            next[0]=i+1
            let c=x[start+i]
            for j in 0..<width{
                next[j+1]=min(min(next[j]+1,prev[j+1]+1),prev[j]+(c==y[start+j] ? 0:1))
            }
            // Every path to the final cell crosses this row. Its minimum
            // is a lower bound on the final edit distance.
            if minimum>0,let rowMinimum=next.min(),1-Double(rowMinimum)/denominator<minimum{return 0}
            swap(&prev,&next)
        }
        return 1-Double(prev[width])/denominator
    }
    static func songTitles(_ title:String,_ filename:String,_ artist:String)->[String] {
        var out:[String]=[]
        func add(_ v:String){let c=songTitle(v);if !c.isEmpty,!out.contains(c){out.append(c)}}
        let a=artistKey(artist)
        for v in [title,filename] {
            add(v)
            for p in v.components(separatedBy:" - ") {if artistKey(p) != a{add(p)}}
            let c=songTitle(v),k=songKey(c)
            if !a.isEmpty,k.hasSuffix(" "+a){add(String(k.dropLast(a.count+1)))}
            if !a.isEmpty,k.hasPrefix(a+" "){add(String(k.dropFirst(a.count+1)))}
        }
        return Array(out.prefix(6))
    }
    static func canonicalSong(title:String,filename:String,artist:String,duration:Double,row:[String:Any])->[String]? {
        let name=(row["trackName"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let performer=(row["artistName"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,!performer.isEmpty else{return nil}
        let nameKey=songKey(name)
        guard songTitles(title,filename,artist).contains(where:{songKey($0)==nameKey}) else{return nil}
        let actual=(row["duration"] as? NSNumber)?.doubleValue ?? 0
        let known=duration.isFinite && duration>0 && actual>0
        guard artist.isEmpty ? (known && abs(duration-actual)<=4) : artistSimilarity(artist,performer,minimum:0.92)>=0.92 else{return nil}
        guard !known || abs(duration-actual)<=25 else{return nil}
        return [name,performer]
    }
    static func lyricScore(titles:[String],artist:String,duration:Double,row:[String:Any])->Double? {
        lyricScore(query:PreparedLyricQuery(titles:titles,artist:artist,duration:duration),row:row)
    }
    private static func lyricScore(query:PreparedLyricQuery,row:[String:Any])->Double? {
        let synced = !(row["syncedLyrics"] as? String ?? "").isEmpty
        let plain = !(row["plainLyrics"] as? String ?? "").isEmpty
        guard row["instrumental"] as? Bool != true, synced || plain else{return nil}
        let a=query.artist,duration=query.duration
        let actual=(row["duration"] as? NSNumber)?.doubleValue ?? 0
        let known=duration.isFinite && duration>0 && actual>0
        let diff=known ? abs(actual-duration):0
        // No timed candidate can pass beyond these existing limits.
        // Reject before normalizing the candidate or computing edit distance.
        if a.isEmpty{guard known,diff<=4 else{return nil}}
        else if known{guard diff<=25 else{return nil}}
        let name=songKey(songTitle(row["trackName"] as? String ?? ""))
        var ts=0.0
        let minimum=a.isEmpty ? 0.99:0.82
        let containedName=name.count>=7 ? " "+name+" ":nil
        for k in query.scoreTitles{
            let raw=similarity(k,name,minimum:minimum)
            let score:Double
            if let containedName,(" "+k+" ").contains(containedName){score=max(raw,0.91)}
            else{score=raw}
            ts=max(ts,score)
            if ts==1{break}
        }
        // Every accepted branch requires at least this title score. Avoid
        // edit distance and token sorting for impossible candidates.
        guard ts>=minimum else{return nil}
        let performer=artistKey(row["artistName"] as? String ?? "")
        let ars=artistSimilarity(a,performer,minimum:a.isEmpty ? 0:0.55)
        if a.isEmpty{guard ts>=0.99,known,diff<=4 else{return nil}}
        else{
            guard (ts>=0.82 && ars>=0.65) || (ts>=0.93 && ars>=0.55) else{return nil}
            if known{guard durationCompatible(duration,actual,title:ts,artist:ars) else{return nil}}
            else{guard ts>=0.93,ars>=0.75 else{return nil}}
        }
        let timing=known ? max(0,15-diff*0.5):0
        return ts*60+ars*30+timing+(synced ? 5:0)
    }
    private struct LyricCandidateScoreKey:Hashable{
        // Exact UTF-8 bytes, not canonical String equality: metadata repair
        // and normalization must see the same input as the original scorer.
        let title:Data
        let artist:Data
        let durationBits:UInt64
        let instrumental:Bool
        let synced:Bool
        let plain:Bool
        init(_ row:[String:Any]){
            title=Data((row["trackName"] as? String ?? "").utf8)
            artist=Data((row["artistName"] as? String ?? "").utf8)
            durationBits=((row["duration"] as? NSNumber)?.doubleValue ?? 0).bitPattern
            instrumental=row["instrumental"] as? Bool == true
            synced = !(row["syncedLyrics"] as? String ?? "").isEmpty
            plain = !(row["plainLyrics"] as? String ?? "").isEmpty
        }
    }
    static func findLyrics(title:String,filename:String,artist:String,album:String,duration:Double) async -> [String:Any]? {
        let titles=songTitles(title,filename,artist)
        guard !titles.isEmpty else{return nil}
        let query=PreparedLyricQuery(titles:titles,artist:artist,duration:duration)
        // Search variants frequently return the same recording. Cache only
        // pure scores for this lookup, including rejected candidates; never
        // cache or substitute the lyric text or server response.
        var scores:[LyricCandidateScoreKey:Double]=[:]
        // The same rejected identity can appear in many search variants.
        // Cache only the identity predicate, never the lyrics or text validity.
        var plainIdentities:[LyricCandidateScoreKey:Bool]=[:]
        func rowScore(_ row:[String:Any],key:LyricCandidateScoreKey)->Double?{
            if let score=scores[key]{return score<0 ? nil:score}
            let score=lyricScore(query:query,row:row)
            if scores.count<512{scores[key]=score ?? -1}
            return score
        }
        let aliases=artistQueries(artist)
        for alias in aliases.prefix(2) {
            var params=[("track_name",titles[0]),("artist_name",alias)]
            if !album.isEmpty{params.append(("album_name",album))}
            if duration.isFinite,duration>=1,duration<=3600{params.append(("duration",String(Int(duration.rounded()))))}
            if let u=url("https://lrclib.net/api/get",params),let row=try? await json(u),
               rowScore(row,key:LyricCandidateScoreKey(row)) != nil,
               !(row["syncedLyrics"] as? String ?? "").isEmpty{return row}
        }
        var queries:[[ (String,String) ]]=[]
        var plainCandidate:[String:Any]?
        var queryKeys=Set<[String]>()
        func add(_ q:[(String,String)]){
            if queryKeys.insert(q.map{$0.0+"="+$0.1}).inserted{queries.append(q)}
        }
        // Search the combined title/artist first. Some indexed artist fields
        // use an official stage name even when the local tag is abbreviated.
        for alias in aliases.prefix(4) {
            add([("q",titles[0]+" "+alias)])
            add([("track_name",titles[0]),("artist_name",alias)])
        }
        // MusicBrainz can recover canonical accented metadata from fuzzy tokens.
        let words=query.scoreTitles[0].split(separator:" ").map(String.init)
        if !artist.isEmpty,!words.isEmpty,!Task.isCancelled {
            let rec=words.map{$0+"~1"}.joined(separator:" AND ")
            let ar=query.artist.split(separator:" ").joined(separator:" ")
            let q="recording:("+rec+") AND artist:("+ar+")"
            if let u=url("https://musicbrainz.org/ws/2/recording",[("query",q),("fmt","json"),("limit","5")]),
               let data=try? await json(u),let rows=data["recordings"] as? [[String:Any]] {
                for r in rows.prefix(3) {
                    guard let t=r["title"] as? String,similarity(songKey(t),songKey(titles[0]))>=0.82 else{continue}
                    let credits=r["artist-credit"] as? [[String:Any]] ?? []
                    let a=credits.compactMap{$0["name"] as? String}.joined(separator:" ")
                    if artistSimilarityKeys(artistKey(a),query.artist,minimum:0.65)>=0.65{add([("track_name",t),("artist_name",a)])}
                }
            }
        }
        for t in titles.prefix(3) {
            if !artist.isEmpty{add([("track_name",t),("artist_name",artist)]);add([("track_name",songKey(t)),("artist_name",query.artist)])}
            add([("q",t)])
        }
        if !artist.isEmpty{add([("q",query.artist)])}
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
                if Task.isCancelled{return nil}
                let key=LyricCandidateScoreKey(row)
                if plainCandidate==nil {
                    let matches:Bool
                    if let cached=plainIdentities[key]{matches=cached}
                    else{
                        // Keep the original artist normalization and threshold.
                        // The identity title keys were prepared once per lookup.
                        let performer=row["artistName"] as? String ?? ""
                        if row["instrumental"] as? Bool != true,
                           artistSimilarityKeys(query.artist,artistKey(performer),minimum:0.75)>=0.75{
                            let name=songKey(songTitle(row["trackName"] as? String ?? ""))
                            matches=query.identityTitles.contains{similarity($0,name,minimum:0.93)>=0.93}
                        }else{matches=false}
                        if plainIdentities.count<512{plainIdentities[key]=matches}
                    }
                    if matches{plainCandidate=plainFallbackText(row)}
                }
                guard let score=rowScore(row,key:key) else{continue}
                if best == nil || score>best!.1{best=(row,score)}
            }
            if let b=best,b.1>=98,!(b.0["syncedLyrics"] as? String ?? "").isEmpty,
               songKey(b.0["trackName"] as? String ?? "")==query.scoreTitles[0],
               artistSimilarityKeys(artistKey(b.0["artistName"] as? String ?? ""),query.artist,minimum:0.92)>=0.92{return b.0}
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
        // Keep streaming and the strict byte cap, but append whole blocks
        // instead of entering Foundation Data for every individual byte.
        try Task.checkCancellation()
        var data=Data()
        let expected=response.expectedContentLength
        if expected>0,expected<=Int64(limit){
            data.reserveCapacity(Int(min(expected,65536)))
        }
        let chunkSize=4096
        var chunk=[UInt8]();chunk.reserveCapacity(chunkSize)
        var remaining=limit
        for try await byte in bytes {
            guard remaining>0 else{throw CocoaError(.fileReadTooLarge)}
            remaining-=1
            chunk.append(byte)
            if chunk.count==chunkSize{
                try Task.checkCancellation()
                data.append(contentsOf:chunk)
                chunk.removeAll(keepingCapacity:true)
            }
        }
        try Task.checkCancellation()
        if !chunk.isEmpty{data.append(contentsOf:chunk)}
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


// Conservative, lossless ID3 writer: never reinterpret unsupported tags or
// overwrite an existing frame. Stage in the same directory before replacement.
enum OMPMusicFileTags {
    struct Staged {
        let original:URL
        let temporary:URL
        let size:Int
        let modified:Date
        let inode:NSNumber
        func discard(){try? FileManager.default.removeItem(at:temporary)}
        func commit() throws {
            let fm=FileManager.default
            let attrs=try fm.attributesOfItem(atPath:original.path)
            guard attrs[.size] as? NSNumber == NSNumber(value:size),
                  attrs[.modificationDate] as? Date == modified,
                  attrs[.systemFileNumber] as? NSNumber == inode,
                  (attrs[.referenceCount] as? NSNumber)?.intValue==1 else{throw CocoaError(.fileWriteUnknown)}
            _ = try fm.replaceItemAt(original,withItemAt:temporary)
        }
    }
    private static func syncsafe(_ n:Int)->Data{Data([UInt8((n>>21)&127),UInt8((n>>14)&127),UInt8((n>>7)&127),UInt8(n&127)])}
    private static func be(_ n:Int)->Data{Data([UInt8((n>>24)&255),UInt8((n>>16)&255),UInt8((n>>8)&255),UInt8(n&255)])}
    private static func number(_ b:Data,sync:Bool)->Int?{
        guard b.count==4,!sync || b.allSatisfy({$0<128}) else{return nil}
        return b.reduce(0){($0<<(sync ? 7:8))+Int($1)}
    }
    private static func unicode(_ s:String)->Data{ s.data(using:.utf16) ?? Data() }
    static func updated(_ input:Data,title:String,artist:String,album:String,artwork:Data?,plain:String,timed:String)->Data?{
        guard input.count>=4 else{return nil}
        var version=3,offset=0,existing=Data(),ids=Set<String>()
        if input.prefix(3)==Data("ID3".utf8){
            guard input.count>=10,[3,4].contains(Int(input[3])),input[4]==0,input[5]==0,
                  let length=number(Data(input[6..<10]),sync:true),length<=16*1024*1024,10+length<input.count else{return nil}
            version=Int(input[3]);offset=10+length
            var cursor=10
            while cursor<offset {
                if input[cursor]==0{guard input[cursor..<offset].allSatisfy({$0==0}) else{return nil};break}
                guard cursor+10<=offset,let id=String(data:input[cursor..<cursor+4],encoding:.ascii),
                      id.utf8.allSatisfy({(65...90).contains($0)||(48...57).contains($0)}),
                      let size=number(Data(input[cursor+4..<cursor+8]),sync:version==4),
                      size>0,cursor+10+size<=offset else{return nil}
                // Tag/file preservation flags, compression and encryption are
                // deliberately unsupported by this conservative writer.
                guard input[cursor+8]==0,input[cursor+9]==0 else{return nil}
                ids.insert(id);existing.append(input[cursor..<cursor+10+size]);cursor+=10+size
            }
        }
        guard offset+2<input.count,input[offset]==0xff,input[offset+1]&0xe0==0xe0 else{return nil}
        var frames=existing
        func append(_ id:String,_ data:Data){
            guard !ids.contains(id),!data.isEmpty,data.count<8*1024*1024 else{return}
            frames.append(Data(id.utf8));frames.append(version==4 ? syncsafe(data.count):be(data.count));frames.append(contentsOf:[0,0]);frames.append(data)
        }
        for (id,value) in [("TIT2",title),("TPE1",artist),("TALB",album)] where !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
            append(id,Data([1])+unicode(value))
        }
        if let artwork,artwork.count<4*1024*1024,artwork.prefix(3)==Data([255,216,255]){
            append("APIC",Data([0])+Data("image/jpeg".utf8)+Data([0,3,0])+artwork)
        }
        let cleanPlain=OMPLyricExport.withoutCredit(plain)
        if !cleanPlain.isEmpty{
            append("USLT",Data([1])+Data("und".utf8)+unicode("")+Data([0,0])+unicode(cleanPlain))
        }
        let rows=EnrichmentTools.lrc(OMPLyricExport.withoutCredit(timed))
        if !rows.isEmpty,!ids.contains("SYLT"){
            var data=Data([1])+Data("und".utf8)+Data([2,1])+unicode("")+Data([0,0])
            for row in rows where row.seconds.isFinite && row.seconds>=0 && row.seconds<86400 && !row.text.isEmpty{
                data.append(unicode(row.text));data.append(contentsOf:[0,0]);data.append(be(Int((row.seconds*1000).rounded())))
            }
            append("SYLT",data)
        }
        guard frames.count>existing.count,frames.count<16*1024*1024 else{return nil}
        var out=Data("ID3".utf8);out.append(contentsOf:[UInt8(version),0,0]);out.append(syncsafe(frames.count));out.append(frames);out.append(input[offset...])
        return out
    }
    static func readLyrics(_ url:URL)->(plain:String,timed:[TimedLyric]){
        guard url.pathExtension.lowercased()=="mp3",let file=try? FileHandle(forReadingFrom:url) else{return ("",[])}
        defer{try? file.close()}
        guard let header=try? file.read(upToCount:10),header.count==10,header.prefix(3)==Data("ID3".utf8),
              [3,4].contains(Int(header[3])),header[5]==0,
              let length=number(Data(header[6..<10]),sync:true),length>0,length<=16*1024*1024,
              let body=try? file.read(upToCount:length),body.count==length else{return ("",[])}
        var plain="",timed=[TimedLyric](),cursor=0
        func string(_ bytes:Data,_ index:inout Int,_ format:UInt8,terminated:Bool)->String?{
            guard index<=bytes.count,format<=3 else{return nil}
            let wide=format==1 || format==2
            var end=index
            if terminated{
                while end+(wide ? 1:0)<bytes.count{
                    if bytes[end]==0 && (!wide || bytes[end+1]==0){break}
                    end+=wide ? 2:1
                }
                guard end+(wide ? 1:0)<bytes.count else{return nil}
            }else{end=bytes.count}
            let data=Data(bytes[index..<end])
            index=end+(terminated ? (wide ? 2:1):0)
            if data.isEmpty{return ""}
            let encoding:String.Encoding=format==0 ? .isoLatin1:format==1 ? .utf16:format==2 ? .utf16BigEndian:.utf8
            return String(data:data,encoding:encoding)
        }
        while cursor+10<=body.count,body[cursor] != 0 {
            guard let id=String(data:body[cursor..<cursor+4],encoding:.ascii),
                  let size=number(Data(body[cursor+4..<cursor+8]),sync:header[3]==4),size>0,cursor+10+size<=body.count else{break}
            let flags=body[cursor+8] | body[cursor+9]
            let bytes=Data(body[cursor+10..<cursor+10+size]);cursor+=10+size
            guard flags==0,bytes.count>4 else{continue}
            if id=="USLT",plain.isEmpty{
                var index=4;let format=bytes[0]
                if string(bytes,&index,format,terminated:true) != nil,let text=string(bytes,&index,format,terminated:false){plain=text}
            }else if id=="SYLT",timed.isEmpty,bytes.count>6,bytes[4]==2{
                var index=6;let format=bytes[0]
                guard string(bytes,&index,format,terminated:true) != nil else{continue}
                while index<bytes.count,timed.count<10000{
                    guard let text=string(bytes,&index,format,terminated:true),index+4<=bytes.count,
                          let ms=number(Data(bytes[index..<index+4]),sync:false) else{break}
                    index+=4;timed.append(TimedLyric(seconds:Double(ms)/1000,text:text))
                }
            }
        }
        if timed.isEmpty{timed=EnrichmentTools.lrc(plain)}
        return (plain,timed)
    }
    static func stage(_ url:URL,title:String,artist:String,album:String,artwork:URL?,plain:String,timed:String)throws->Staged?{
        guard url.isFileURL,url.pathExtension.lowercased()=="mp3" else{return nil}
        let fm=FileManager.default,attrs=try fm.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.referenceCount] as? NSNumber)?.intValue==1,
              let size=(attrs[.size] as? NSNumber)?.intValue,size>0,size<=96*1024*1024,
              let modified=attrs[.modificationDate] as? Date,let inode=attrs[.systemFileNumber] as? NSNumber,
              fm.isWritableFile(atPath:url.path) else{return nil}
        let input=try Data(contentsOf:url)
        guard input.count==size,let output=updated(input,title:title,artist:artist,album:album,artwork:artwork.flatMap{try? Data(contentsOf:$0)},plain:plain,timed:timed) else{return nil}
        let temp=url.deletingLastPathComponent().appendingPathComponent(".omp-tags-"+UUID().uuidString+".mp3")
        do{try fm.copyItem(at:url,to:temp);try output.write(to:temp);return Staged(original:url,temporary:temp,size:size,modified:modified,inode:inode)}
        catch{try? fm.removeItem(at:temp);throw error}
    }
}
