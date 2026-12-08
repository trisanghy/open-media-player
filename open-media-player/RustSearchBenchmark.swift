import Foundation
@main struct OMPRustSearchBenchmark {
    static func main() throws {
        let titles=["Những bức tranh màu","Điện ảnh Việt Nam","Đường về nhà","Tokyo Live 2026","夜の音楽","Café acoustic","🎵 family mix","","a\r\nb","A B C D","C++ Rust Swift"]
        let queries=["nbtm","nbmt","nhung buc","nhugn buc","nhung bc","duon ve nha","dien anh viet","N B T M","zzzz","","2026","Tokyo","café","夜","🎵","a\nb","abcd","c++","abc","buc tranh"].map(LibraryTools.prepareSearch)
        let texts=titles+(0..<256).map{"\($0) \(titles[$0%titles.count]) - \(titles[($0*7+3)%titles.count]) / Music/Album \($0%17)"}
        let list=(0..<256).map{"#EXTINF:-1 group-title=\"Group \($0%17)\",Channel \($0)\nhttps://example.invalid/live/\($0)\n"}.joined()
        let manifests=["#EXTM3U\n"+list,"#EXTM3U\n"+list+"\n#EXT-X-ENDLIST","#EXTM3U\r\n \t#ext-x-version:3","","  #EXT-X-STREAM-INF","#EXTM3U\n#EXTINF:-1,Việt Nam\n#EXT-X-MEDIA:","\u{feff}#EXT-X-X","#EXTM3U\u{2028}#EXT-X-X","\u{000b}#EXT-X-X","\u{000c}#EXT-X-X","\u{00a0}#EXT-X-X","not a playlist"]
        let rows=["#EXTINF:-1 group-title=\"A,B\",Channel","#EXTINF:-1,","","#EXTINF:-1 \"a,b\"","#EXTINF:-1,Việt Nam","#EXTINF:-1 \"a,b\",東京","#EXTINF:-1 \"a,b\",🎵","abc,def","\u{feff},","#EXTINF:-1 \"unterminated,"]+(0..<256).map{"#EXTINF:-1 group-title=\"Group,\($0)\",Title \($0)"}
        let extensions="mp4 mkv mov avi webm m4v ts mpeg mpg wmv flv vob m2ts 3gp ogv iso mp3 flac wav aac m4a ogg opus aiff aif wma alac ape mka mid wv tta tak aifc caf w64 dsf dff thd oga jpg jpeg png heic heif gif tiff tif bmp webp m3u m3u8 zip txt".split(separator:" ").map(String.init)+["","東京","ảnh","MP4","😃"]
        func assess(_ pairs:Int,parity:Bool,work:(Bool)->Int)->[String:Any]{
            guard parity else{return ["decision":"SWIFT_PARITY_FAIL","pairs":pairs]}
            func measure(_ rust:Bool)->(Double,Int){
                let start=ProcessInfo.processInfo.systemUptime
                let sum=work(rust)
                return ((ProcessInfo.processInfo.systemUptime-start)*1000,sum)
            }
            _=measure(false);_=measure(true)
            var swift:[Double]=[],rust:[Double]=[]
            var wins=0
            for i in 0..<7{
                let a:(Double,Int),b:(Double,Int)
                if i%2==0{a=measure(false);b=measure(true)}else{b=measure(true);a=measure(false)}
                guard a.1==b.1 else{return ["decision":"SWIFT_PARITY_FAIL","pairs":pairs]}
                swift.append(a.0);rust.append(b.0)
                if b.0<a.0{wins+=1}
            }
            let sm=swift.sorted()[3],rm=rust.sorted()[3],sx=swift.max() ?? 0,rx=rust.max() ?? 0
            let ratio=rm/max(sm,0.000001)
            let enable=sm>=1 && ratio<=0.90 && rx<=sx*1.05 && wins>=5
            return ["decision":enable ? "ENABLE":"SWIFT_NO_MATERIAL_GAIN","pairs":pairs,"rounds":7,"swiftMedianMs":sm,"rustMedianMs":rm,"swiftMaxMs":sx,"rustMaxMs":rx,"ratio":ratio,"wins":wins,"swiftSamplesMs":swift,"rustSamplesMs":rust]
        }
        let search=assess(texts.count*queries.count,parity:texts.allSatisfy{t in queries.allSatisfy{q in LibraryTools.matchRankCandidate(t,q,useRust:false)==LibraryTools.matchRankCandidate(t,q,useRust:true)}}){rust in
            var sum=0
            for t in texts{for q in queries{sum &+= LibraryTools.matchRankCandidate(t,q,useRust:rust) ?? -3}}
            return sum
        }
        let hls=assess(manifests.count,parity:manifests.allSatisfy{LibraryTools.isHLSCandidate($0,useRust:false)==LibraryTools.isHLSCandidate($0,useRust:true)}){rust in
            var sum=0
            for _ in 0..<16{for t in manifests{sum &+= LibraryTools.isHLSCandidate(t,useRust:rust) ? 1:0}}
            return sum
        }
        let extinf=assess(rows.count,parity:rows.allSatisfy{LibraryTools.extinfComma($0,useRust:false)==LibraryTools.extinfComma($0,useRust:true)}){rust in
            var sum=0
            for _ in 0..<64{for t in rows{sum &+= LibraryTools.extinfComma(t,useRust:rust).map{t.utf8.distance(from:t.utf8.startIndex,to:$0)} ?? -1}}
            return sum
        }
        let kinds=MediaKind.allCases
        let ext=assess(extensions.count,parity:extensions.allSatisfy{MediaKind.classifyExtension($0,useRust:false)==MediaKind.classifyExtension($0,useRust:true)}){rust in
            var sum=0
            for _ in 0..<512{for t in extensions{sum &+= MediaKind.classifyExtension(t,useRust:rust).flatMap{kinds.firstIndex(of:$0)} ?? -1}}
            return sum
        }
        // Compare batch against the fastest eligible existing scalar engine,
        // and independently check every rank against original Swift.
        let scalarRust=search["decision"] as? String == "ENABLE"
        let batchTexts=(0..<4096).map{index in texts[index%texts.count]+" / "+String(index)}
        let batchQueries=Array(queries.prefix(8))
        let batch=assess(batchTexts.count*batchQueries.count,parity:batchQueries.allSatisfy{q in
            LibraryTools.batchRankCandidate(batchTexts,q,useRust:true,scalarRust:false)==LibraryTools.batchRankCandidate(batchTexts,q,useRust:false,scalarRust:false)
        }){rust in
            var sum=0
            for q in batchQueries{for rank in LibraryTools.batchRankCandidate(batchTexts,q,useRust:rust,scalarRust:scalarRust){sum &+= rank ?? -3}}
            return sum
        }
        let similarityPairs=(0..<256).map{i in (texts[i%texts.count],texts[(i*7+3)%texts.count])}+[("abc","axc"),("abc","ab"),("",""),("A\r\nB","AB"),("東京","東京"),(String(repeating:"a",count:161),String(repeating:"a",count:160)+"b")]
        let thresholds=[0.0,0.5,0.8,0.95,1.0]
        let similarity=assess(similarityPairs.count*thresholds.count,parity:similarityPairs.allSatisfy{a,b in thresholds.allSatisfy{m in EnrichmentTools.similarityCandidate(a,b,minimum:m,useRust:false)==EnrichmentTools.similarityCandidate(a,b,minimum:m,useRust:true)}}){rust in
            var sum=0
            for (a,b) in similarityPairs{for m in thresholds{sum &+= Int(EnrichmentTools.similarityCandidate(a,b,minimum:m,useRust:rust)*1_000_000)}}
            return sum
        }
        let lyricDocs=["[offset:-500]\n[00:01.23][00:04] Hello\n[00:05] Việt Nam", "[0:02.3]a\n[999:59.999]b\n[01:99] invalid\n[1:02.1234] bad\n[1:2] bad\n[12:34]","[1:00][2:00]東京\n[١:٠٢] unicode","[1:03]a\r\n[1:02]b",String(repeating:"[00:01]",count:65)+"many", (0..<512).map{"[\($0/60):"+String(format:"%02d",$0%60)+".123] Synthetic lyric "+String($0)}.joined(separator:"\n")]
        let lrc=assess(lyricDocs.count,parity:lyricDocs.allSatisfy{EnrichmentTools.lrcCandidate($0,useRust:false)==EnrichmentTools.lrcCandidate($0,useRust:true)}){rust in
            var sum=0
            for _ in 0..<8{for doc in lyricDocs{for line in EnrichmentTools.lrcCandidate(doc,useRust:rust){sum &+= Int(line.seconds*1000)+line.text.utf8.count}}}
            return sum
        }
        let report:[String:Any]=["status":"AB_COMPLETE","fixture":"omp-native-hybrid-v3","rounds":7,"policy":"median ratio <= 0.90, max <= 1.05, wins >= 5/7, Swift median >= 1ms","modules":["search":search,"hls":hls,"extinf":extinf,"extension":ext,"batch":batch,"similarity":similarity,"lrc":lrc]]
        let data=try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys])
        try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.atomic)
        print(String(decoding:data,as:UTF8.self))
    }
}
