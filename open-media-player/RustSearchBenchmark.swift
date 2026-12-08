import Foundation
// Synthetic, non-user fixture. Runs before activation, never in scored UI.
@main struct OMPRustSearchBenchmark {
    static func main() throws {
        let titles=["Những bức tranh màu","Điện ảnh Việt Nam","Đường về nhà","01_Những-bức tranh màu.mp3","Tokyo Live 2026","Bình minh trên đồi","夜の音楽","Café acoustic","🎵 family mix","", "a\r\nb", "A B C D", "C++ Rust Swift"]
        let queries=["nbtm","nbmt","nhung buc","nhugn buc","nhung bc","duon ve nha","dien anh viet","N B T M","zzzz","","2026","Tokyo","café","夜","🎵","a\nb","abcd","c++","abc","buc tranh"]
        var texts=titles
        for i in 0..<256{
            let a=titles[i%titles.count], b=titles[(i*7+3)%titles.count]
            texts.append("\(i) \(a) - \(b) / Music/Album \(i%17)")
        }
        let prepared=queries.map(LibraryTools.prepareSearch)
        for t in texts{
            for q in prepared{
                let reference=LibraryTools.matchRankCandidate(t,q,useRust:false)
                let candidate=LibraryTools.matchRankCandidate(t,q,useRust:true)
                guard reference==candidate else{
                    print("RUST_SEARCH_PARITY_FAIL")
                    exit(2)
                }
            }
        }
        func measure(_ rust:Bool)->(Double,Int){
            let start=ProcessInfo.processInfo.systemUptime
            var checksum=0
            for t in texts{for q in prepared{checksum &+= LibraryTools.matchRankCandidate(t,q,useRust:rust) ?? -3}}
            return ((ProcessInfo.processInfo.systemUptime-start)*1000,checksum)
        }
        _=measure(false);_=measure(true)
        var swift:[Double]=[],rust:[Double]=[]
        for i in 0..<7{
            let a:(Double,Int),b:(Double,Int)
            if i%2==0{a=measure(false);b=measure(true)}else{b=measure(true);a=measure(false)}
            guard a.1==b.1 else{exit(2)}
            swift.append(a.0);rust.append(b.0)
        }
        let sm=swift.sorted()[3],rm=rust.sorted()[3]
        let report:[String:Any]=["status":"PARITY_PASS","fixture":"omp-search-synthetic-v1","pairs":texts.count*prepared.count,"rounds":7,"swiftMedianMs":sm,"rustMedianMs":rm,"swiftMaxMs":swift.max() ?? 0,"rustMaxMs":rust.max() ?? 0,"ratio":rm/max(sm,0.000001)]
        let data=try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys])
        try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]),options:.atomic)
        print(String(decoding:data,as:UTF8.self))
    }
}
