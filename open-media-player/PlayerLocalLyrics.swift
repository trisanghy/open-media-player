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

enum OMPLightLyrics {
    private struct Frame {
        let t: Double
        let db: Double
        let flux: Double
        let chroma: [Double]
    }
    private static func fft(_ r: inout [Double], _ im: inout [Double]) {
        let n = r.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { r.swapAt(i,j); im.swapAt(i,j) }
        }
        var size = 2
        while size <= n {
            let wr = cos(-2 * Double.pi / Double(size)), wi = sin(-2 * Double.pi / Double(size))
            for start in stride(from: 0, to: n, by: size) {
                var ar = 1.0, ai = 0.0
                for k in 0..<(size/2) {
                    let a = start+k, b = a+size/2
                    let x = r[b]*ar-im[b]*ai, y = r[b]*ai+im[b]*ar
                    r[b] = r[a]-x; im[b] = im[a]-y; r[a] += x; im[a] += y
                    let next = ar*wr-ai*wi; ai = ar*wi+ai*wr; ar = next
                }
            }
            size *= 2
        }
    }
    static func package(url: URL, title: String, artist: String, lyrics: String, vietnamese: Bool) throws -> String {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let channels = Int(file.processingFormat.channelCount)
        let duration = Double(file.length)/rate
        guard rate.isFinite, rate >= 8000, rate <= 384000, channels > 0,
              duration.isFinite, duration > 0, duration <= 900 else {
            throw NSError(domain:"OMPLightLyrics",code:1,userInfo:[NSLocalizedDescriptionKey: vietnamese ? "Chế độ thử nghiệm hỗ trợ bài nhạc tối đa 15 phút." : "Experimental export supports local tracks up to 15 minutes."])
        }
        let n = 2048, decimation = max(1, Int(rate/22050))
        let step = Double(n*decimation)/rate
        guard let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(n*decimation)) else {
            throw NSError(domain:"OMPLightLyrics",code:2,userInfo:[NSLocalizedDescriptionKey:"Unable to allocate PCM buffer"])
        }
        let window = (0..<n).map { 0.5-0.5*cos(2*Double.pi*Double($0)/Double(n-1)) }
        var frames:[Frame] = []
        var previous = [Double](repeating:0,count:n/2)
        var r = [Double](repeating:0,count:n), im = r
        while file.framePosition < file.length {
            let start = Double(file.framePosition)/rate
            try file.read(into:buffer)
            guard let pcm = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            let count = Int(buffer.frameLength)
            var square = 0.0
            for i in 0..<n {
                var sum = 0.0, used = 0
                for j in 0..<decimation where i*decimation+j < count {
                    for c in 0..<channels { sum += Double(pcm[c][i*decimation+j]) }
                    used += channels
                }
                let x = used > 0 ? sum/Double(used) : 0
                square += x*x; r[i] = x*window[i]; im[i] = 0
            }
            fft(&r,&im)
            var chroma = [Double](repeating:0,count:12), flux = 0.0
            for k in 1..<(n/2) {
                let hz = Double(k)*rate/Double(decimation*n)
                let mag = hypot(r[k],im[k])/Double(n)
                let value = log1p(mag*300)
                if !frames.isEmpty { flux += max(0,value-previous[k]) }
                previous[k] = value
                if hz >= 65 && hz <= 3500 {
                    let p = Int((69+12*log2(hz/440)).rounded()) % 12
                    chroma[p] += mag
                }
            }
            let norm = max(1e-12,sqrt(chroma.reduce(0){$0+$1*$1}))
            frames.append(Frame(t:start,db:20*log10(max(1e-8,sqrt(square/Double(n)))),flux:flux/Double(n/2),chroma:chroma.map{$0/norm}))
        }
        guard !frames.isEmpty else { throw NSError(domain:"OMPLightLyrics",code:3,userInfo:[NSLocalizedDescriptionKey:"No decodable PCM frames"]) }
        let flux = frames.map{$0.flux}, avg = flux.reduce(0,+)/Double(flux.count)
        let centered = flux.map{$0-avg}
        let norm = centered.reduce(0){$0+$1*$1}
        var tempos:[(Double,Double)] = []
        if norm > 1e-12 {
            for lag in 1...max(1,Int(1.0/step)) where Double(lag)*step >= 0.3 && lag < centered.count {
                var dot = 0.0
                for i in lag..<centered.count { dot += centered[i]*centered[i-lag] }
                tempos.append((60/(Double(lag)*step),dot/norm))
            }
        }
        let peak = frames.map{$0.db}.max() ?? 0
        let sorted = flux.sorted(), threshold = sorted[Int(Double(sorted.count-1)*0.70)]
        var onsets:[String] = [], last = -1.0
        if frames.count > 2 {
            for i in 1..<(frames.count-1) where flux[i] > threshold && flux[i] > flux[i-1] && flux[i] >= flux[i+1] && frames[i].t-last >= 0.25 {
                onsets.append(fmt(frames[i].t)); last = frames[i].t
            }
        }
        let seconds = Int(ceil(duration))
        var grid = Array(repeating:[Double](repeating:0,count:12),count:seconds)
        var energy = [Double](repeating:0,count:seconds), changes = energy
        var counts = [Int](repeating:0,count:seconds)
        for f in frames {
            let i = min(seconds-1,Int(f.t))
            counts[i] += 1; energy[i] += f.db-peak; changes[i] = max(changes[i],f.flux)
            for k in 0..<12 { grid[i][k] += f.chroma[k] }
        }
        var rows:[String] = []
        for i in 0..<seconds {
            let d = max(1,counts[i])
            let length = max(1e-12,sqrt(grid[i].reduce(0){$0+$1*$1}))
            grid[i] = grid[i].map{$0/length}
            let pitch = grid[i].enumerated().max(by:{$0.element<$1.element})?.offset ?? 0
            rows.append("\(i),\(fmt(energy[i]/Double(d))),\(fmt(changes[i]*1000)),\(pitch)")
        }
        // Subtract global chroma mean; detect 12-second diagonal similarity windows.
        let means = (0..<12).map { k in grid.reduce(0){$0+$1[k]}/Double(seconds) }
        for i in grid.indices {
            for k in 0..<12 { grid[i][k] -= means[k] }
            let length = max(1e-12,sqrt(grid[i].reduce(0){$0+$1*$1}))
            grid[i] = grid[i].map{$0/length}
        }
        var candidates:[(Int,Int,Double)] = []
        if seconds >= 24 {
            for lag in 12...(seconds-12) {
                var rolling = 0.0, best = -2.0, index = 0, ring = [Double](repeating:0,count:12)
                for i in 0..<(seconds-lag) {
                    var dot = 0.0
                    for k in 0..<12 { dot += grid[i][k]*grid[i+lag][k] }
                    rolling += dot-ring[i%12]; ring[i%12] = dot
                    if i >= 11 && rolling/12 > best { best = rolling/12; index = i-11 }
                }
                if best > 0.2 { candidates.append((lag,index,best)) }
            }
        }
        var repeats:[String] = [], offsets:[Int] = []
        for c in candidates.sorted(by:{$0.2>$1.2}) where !offsets.contains(where:{abs($0-c.0)<3}) {
            offsets.append(c.0); repeats.append("\(c.1),\(c.1+c.0),\(c.0),\(fmt(c.2))")
            if repeats.count == 5 { break }
        }
        let tempoText = tempos.sorted(by:{$0.1>$1.1}).prefix(3).map{"\(fmt($0.0)):\(fmt($0.1))"}.joined(separator:",")
        let instruction = vietnamese ? "Tạo LRC UTF-8 trong một lượt từ lời người dùng và dữ liệu tín hiệu bên dưới. Ưu tiên LRC đúng bản thu nếu tìm được trên mạng. Giữ nguyên lời và đoạn lặp, không tự bịa. FFT không nhận dạng giọng hát; spectral onset không phải mốc bắt đầu câu. Nếu chỉ đủ căn cứ theo đoạn, ghi rõ mức C; không tuyên bố đã nghe MP3. Nếu thiếu lời, tìm nguồn hợp pháp và gửi URL trực tiếp để người dùng sao chép khi không thể xuất lời. Trả về khối LRC để sao chép và tệp nếu có thể. BẮT BUỘC CREDIT: cuối khối Copy và cuối tệp tải xuống phải có đúng một dòng credit hiển thị không chứa URL. Với LRC, gắn timestamp [mm:ss.xx] hợp lệ cho dòng Shared via Open Media Player by trisanghy ở khoảng 5 giây cuối bản thu, sau khi câu hát cuối kết thúc và trước khi nhạc kết thúc. Ví dụ nếu bài dài 04:49 và câu cuối đã hát xong: [04:44.00] Shared via Open Media Player by trisanghy. Không sao chép mốc ví dụ cho bài khác. Nếu phần nhạc kết quá ngắn, chọn mốc muộn nhất phù hợp, không che câu hát cuối; ghi rõ nếu mốc chỉ là ước lượng. Không dùng thẻ [by:] thay cho dòng hiển thị. Với TXT, thêm nguyên văn Shared via Open Media Player by trisanghy ở dòng cuối cùng. Giữ nguyên lời và timeline; không lặp credit, không đặt credit ngoài khối Copy. Credit không phải câu hát. Với LRC, sau credit thêm đúng một dòng chỉ có timestamp, không có chữ, tại thời lượng thực tế trừ 1 giây (ví dụ [04:48.00] cho bài 04:49). Không che câu hát cuối; nếu không đủ chỗ cho credit, ưu tiên lời hát." : "Create a UTF-8 LRC in one response using the supplied lyrics and signal measurements. Prefer verified exact-recording online LRC when available. Preserve lyrics and repeated lines. FFT does not recognize vocals; spectral onsets are not lyric timestamps. Label section-only estimates as approximate; never claim to have heard the MP3. If lyrics are missing, find legitimate sources and supply direct URLs if lyrics cannot be provided. Return a copyable LRC and a file if supported. REQUIRED CREDIT: append exactly one visible credit line without a URL inside the copyable block and downloadable file. For LRC, give Shared via Open Media Player by trisanghy a valid [mm:ss.xx] timestamp approximately five seconds before the recording ends, after the final sung phrase and before playback ends. For example, for a 04:49 track with vocals already finished: [04:44.00] Shared via Open Media Player by trisanghy. Do not reuse the example timestamp for other tracks. If the outro is shorter, use the latest suitable time without obscuring the final lyric; label timing uncertainty. Do not substitute a [by:] metadata tag for the visible line. For TXT, append Shared via Open Media Player by trisanghy verbatim as the final line. Preserve all lyrics and timestamps; do not duplicate the credit or place it outside the copyable block. Credit is not sung lyrics. For LRC, append one timestamp-only blank line at the actual duration minus one second (e.g. [04:48.00] for a 04:49 recording). Do not obscure the final sung line; if there is insufficient room for credit, prioritize the lyrics."
        return "# Open Media Player — AI Free (experimental)\n"+instruction+"\n\nTitle: "+title+"\nArtist: "+artist+"\nDuration (s): "+fmt(duration)+"\n\n## User-provided lyrics\n"+lyrics+"\n\n## Tempo candidates (BPM:correlation)\n"+tempoText+"\n## Harmonic repeat candidates (start_s,repeat_s,offset_s,similarity; 12s window)\n"+repeats.joined(separator:"\n")+"\n## Spectral onset candidates (s)\n"+onsets.joined(separator:",")+"\n## Per-second signal (s,relative_dB,flux_x1000,pitch_class_0_C)\n"+rows.joined(separator:"\n")+"\n"
    }
    private static func fmt(_ value:Double)->String {
        String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),value)
    }
}

