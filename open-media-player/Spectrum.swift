import SwiftUI
import Combine
import AppKit
import AVFoundation
import Accelerate
import QuartzCore
import Metal
import MetalKit

// Keep the spectrum implementation in its own compilation unit so the Swift
// incremental driver can rebuild it without recompiling the entire player UI.

// Immutable coefficient tables survive a spectrum view being unmounted.
// NSCache provides thread-safe, bounded, purgeable storage across readers.
private final class OMPSpectrumFrequencyBasis{
    let values:[Double]
    init(_ values:[Double]){self.values=values}
}
private final class OMPSpectrumFloatFrequencyBasis{
    let values:[Float]
    init(_ values:[Float]){self.values=values}
}
// Only previously converted samples of the current PCM block are reusable.
private func ompMonoMissingRange(_ requested:Range<Int>, cached:Range<Int>)->Range<Int>{
    if cached.lowerBound<=requested.lowerBound && cached.upperBound>=requested.upperBound{return requested.upperBound..<requested.upperBound}
    if cached.contains(requested.lowerBound){return cached.upperBound..<requested.upperBound}
    return requested
}
actor OMPSpectrumReader{
    private static let basisCache:NSCache<NSNumber,OMPSpectrumFrequencyBasis>={
        let cache=NSCache<NSNumber,OMPSpectrumFrequencyBasis>()
        cache.countLimit=4
        cache.totalCostLimit=4*1024*1024
        return cache
    }()
    private static let centeredBasisCache:NSCache<NSNumber,OMPSpectrumFrequencyBasis>={
        let cache=NSCache<NSNumber,OMPSpectrumFrequencyBasis>()
        cache.countLimit=4
        cache.totalCostLimit=2*1024*1024
        return cache
    }()
    private static let floatCenteredBasisCache:NSCache<NSNumber,OMPSpectrumFloatFrequencyBasis>={
        let cache=NSCache<NSNumber,OMPSpectrumFloatFrequencyBasis>()
        cache.countLimit=4
        cache.totalCostLimit=1024*1024
        return cache
    }()
    private var file:AVAudioFile?
    private var lastURL:URL?
    private var pcmBuffer:AVAudioPCMBuffer?
    // Lazily allocated only when a sequential refill overlaps the old block.
    private var overlapReadBuffer:AVAudioPCMBuffer?
    private let legacyOverlapRefill=UserDefaults.standard.bool(forKey:"media.spectrumLegacyOverlapRefill")
    private var cachedStart:AVAudioFramePosition = -1
    private var cachedFileLength:AVAudioFramePosition = 0
    // A/B: a larger contiguous PCM cache reduces decoder refills and
    // random seeks at overlapping analysis-window boundaries. Keep the
    // analysis window, sampling interval, downmix and display cadence intact.
    private static let readAheadFrames:AVAudioFrameCount =
        UserDefaults.standard.bool(forKey:"media.spectrumLegacyPCMReadAhead") ? 16384 : 32768
    // Keep the random-access decoder path available for A/B and codecs
    // that need it. Normal sequential reads need not seek on every refill.
    private let legacyPCMRefill=UserDefaults.standard.bool(forKey:"media.spectrumLegacyPCMRefill")
    private var coefficientRate:Double=0
    private var coefficientGroups:[SIMD4<Double>]=[]
    // Exact arbitrary-frequency DFT basis, cached once per sample rate.
    // The old recurrence remains available for A/B or compatibility testing.
    private let legacyGoertzel=UserDefaults.standard.bool(forKey:"media.spectrumLegacyGoertzel")
    private let legacyDoubleAnalysis=UserDefaults.standard.bool(forKey:"media.spectrum.legacyDoubleAnalysis")
    private var frequencyBasis:[Double]=[]
    private var floatFrequencyBasis:[Float]=[]
    // Restore 32 logarithmic analysis bands by default; retain 16 for
    // controlled A/B testing. The older explicit 32-band override wins.
    // This launch-time choice also fixes the dimensions of the basis caches.
    private static let analysisBandCount = UserDefaults.standard.bool(forKey:"media.spectrumLegacy32Bands") ? 32 : (UserDefaults.standard.bool(forKey:"media.spectrumReduced16Bands") ? 16 : 32)
    // Same row-major cosine/sine basis; batch the dot products into
    // one Accelerate operation. Keep the previous path for A/B testing.
    private let legacyDotProducts=UserDefaults.standard.bool(forKey:"media.spectrumLegacyDotProducts")
    private let legacyFullBasis=UserDefaults.standard.bool(forKey:"media.spectrumLegacyFullBasis")
    private var dftOutput=Array(repeating:0.0,count:2*OMPSpectrumReader.analysisBandCount)
    private var floatDftOutput=[Float](repeating:0,count:2*OMPSpectrumReader.analysisBandCount)
    // Scratch is actor-owned and never escapes in the returned display array.
    private var analysisBands=Array(repeating:0.0,count:OMPSpectrumReader.analysisBandCount)
    private struct DisplayBin{
        let left:Int
        let right:Int
        let fraction:Double
    }
    private static let displayBins:[DisplayBin]=(0..<64).map{index in
        let last=OMPSpectrumReader.analysisBandCount-1
        let position=Double(index)*Double(last)/63.0
        let left=Int(position)
        return DisplayBin(left:left,right:min(last,left+1),fraction:position-Double(left))
    }
    private var pairedSamples=Array(repeating:0.0,count:2048)
    private var samples=Array(repeating:0.0,count:2048)
    private var floatPairedSamples=[Float](repeating:0,count:2048)
    private var floatSamples=[Float](repeating:0,count:2048)
    private var channelScratch=Array(repeating:0.0,count:2048)
    // Reuse the downmix across overlapping Hann windows (Float32 NEON L1-resident default).
    private var cachedMono=Array(repeating:0.0,count:Int(OMPSpectrumReader.readAheadFrames))
    private var cachedMonoFloat=[Float](repeating:0,count:Int(OMPSpectrumReader.readAheadFrames))
    private var cachedMonoRange:Range<Int>=0..<0
    private static let zero=Array(repeating:0.0,count:64)
    private static let window:[Double]=(0..<2048).map{0.5-0.5*cos(2*Double.pi*Double($0)/2047)}
    private static let floatWindow:[Float]=window.map{Float($0)}
    // Preserve the tail of the current PCM block and append sequentially
    // decoded frames. Keep exact window positions and the full read-ahead
    // capacity. Unsupported formats or failed/short reads use the old seek.
    private func refillOverlappingPCM(_ file:AVAudioFile,buffer:AVAudioPCMBuffer,
                                      position:AVAudioFramePosition,needed:AVAudioFramePosition,
                                      priorEnd:AVAudioFramePosition)->Bool{
        guard !legacyPCMRefill,!legacyOverlapRefill,cachedStart>=0,
              position>cachedStart,position<priorEnd,position+needed>priorEnd,
              file.framePosition==priorEnd,buffer.stride==1,
              let output=buffer.floatChannelData else{return false}
        let tail=Int(priorEnd-position)
        let capacity=Int(buffer.frameCapacity)
        guard tail>0,tail<capacity else{return false}
        if overlapReadBuffer==nil{
            overlapReadBuffer=AVAudioPCMBuffer(pcmFormat:buffer.format,frameCapacity:buffer.frameCapacity)
        }
        guard let next=overlapReadBuffer,let input=next.floatChannelData,next.stride==1 else{return false}
        do{try file.read(into:next,frameCount:AVAudioFrameCount(capacity-tail))}
        catch{return false}
        let appended=Int(next.frameLength)
        guard appended>0,appended<=capacity-tail,tail+appended>=Int(needed) else{return false}
        let offset=Int(position-cachedStart)
        let bytes=tail*MemoryLayout<Float>.stride
        // memmove is overlap-safe even for a long retained tail.
        buffer.frameLength=AVAudioFrameCount(tail+appended)
        for channel in 0..<Int(buffer.format.channelCount){
            memmove(output[channel],output[channel].advanced(by:offset),bytes)
            output[channel].advanced(by:tail).update(from:input[channel],count:appended)
        }
        return true
    }
    func releaseDecodeBuffers(){
        file=nil;lastURL=nil;pcmBuffer=nil;overlapReadBuffer=nil;cachedStart = -1;cachedFileLength=0;cachedMonoRange=0..<0
    }
    func bands(url:URL,time:Double)->[Double]{
        let count=Self.analysisBandCount,n=2048
        let zero=Self.zero
        guard url.isFileURL,time.isFinite else{return zero}
        if lastURL != url{
            lastURL=url;file=try? AVAudioFile(forReading:url);pcmBuffer=nil;overlapReadBuffer=nil;cachedStart = -1;cachedFileLength=0;cachedMonoRange=0..<0
            if let file{
                cachedFileLength=file.length
                pcmBuffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:Self.readAheadFrames)
            }
        }
        guard let file else{return zero}
        let rate=file.processingFormat.sampleRate
        guard rate>0,cachedFileLength>0,let buffer=pcmBuffer else{return zero}
        let position=min(max(0,AVAudioFramePosition(time*rate)),cachedFileLength-1)
        let needed=min(AVAudioFramePosition(n),cachedFileLength-position)
        // Reuse contiguous decoded PCM for neighboring spectrum frames. Seeks outside
        // this bounded block refill it; analysis window and display cadence are unchanged.
        if cachedStart<0 || position<cachedStart || position+needed>cachedStart+AVAudioFramePosition(buffer.frameLength){
            let priorEnd=cachedStart+AVAudioFramePosition(buffer.frameLength)
            let capacity=AVAudioFramePosition(Self.readAheadFrames)
            // If the requested window lies in the next sequential block,
            // preserve decoder continuity (especially for compressed audio).
            // Backward seeks, overlapping tails and distant jumps still
            // use the original random-access refill.
            let sequential = !legacyPCMRefill && cachedStart>=0 &&
                position>=priorEnd && position+needed<=priorEnd+capacity &&
                file.framePosition==priorEnd
            let reusedTail=refillOverlappingPCM(file,buffer:buffer,position:position,needed:needed,priorEnd:priorEnd)
            cachedStart = -1;cachedMonoRange=0..<0
            if reusedTail{
                cachedStart=position
            }else{
            var start=sequential ? priorEnd:position
            do{
                if !sequential{file.framePosition=position}
                try file.read(into:buffer,frameCount:Self.readAheadFrames)
                // A short read must not truncate a window that would have
                // been fully available through the original seek path.
                if sequential && position+needed>start+AVAudioFramePosition(buffer.frameLength){
                    start=position;file.framePosition=position
                    try file.read(into:buffer,frameCount:Self.readAheadFrames)
                }
            }catch{
                guard sequential else{return zero}
                start=position;file.framePosition=position
                do{try file.read(into:buffer,frameCount:Self.readAheadFrames)}catch{return zero}
            }
            cachedStart=start
            }
        }
        guard let pcm=buffer.floatChannelData,buffer.frameLength>0 else{return zero}
        let offset=Int(position-cachedStart)
        let length=min(n,Int(buffer.frameLength)-offset),channels=max(1,Int(buffer.format.channelCount))
        guard length>0,offset>=0 else{return zero}
        // AVAudioFile's standard processing format is planar Float32.
        // At 100 ms analysis cadence many decoded samples are never analyzed.
        // Convert only the requested window (at most 2048 samples), reusing
        // the forward overlap of the previous window at faster cadences.
        // Keep Double conversion before addition and exact binary scaling.
        let useFloatPath = !legacyDoubleAnalysis && !legacyGoertzel && !legacyFullBasis && !legacyDotProducts
        if buffer.stride==1 && (channels==1 || channels==2){
            let requested=offset..<(offset+length)
            let missing=ompMonoMissingRange(requested,cached:cachedMonoRange)
            if useFloatPath{
                if !missing.isEmpty{
                    cachedMonoFloat.withUnsafeMutableBufferPointer{mono in
                        guard let base=mono.baseAddress else{return}
                        let start=missing.lowerBound
                        let count=vDSP_Length(missing.count)
                        let output=base.advanced(by:start)
                        if channels==1{
                            output.update(from:pcm[0].advanced(by:start),count:missing.count)
                        }else{
                            var half:Float=0.5
                            vDSP_vadd(pcm[0].advanced(by:start),1,pcm[1].advanced(by:start),1,output,1,count)
                            vDSP_vsmul(output,1,&half,output,1,count)
                        }
                    }
                }
                cachedMonoRange=requested
                cachedMonoFloat.withUnsafeBufferPointer{mono in
                    floatSamples.withUnsafeMutableBufferPointer{signal in
                        Self.floatWindow.withUnsafeBufferPointer{window in
                            if let input=mono.baseAddress,let output=signal.baseAddress,let weights=window.baseAddress{
                                vDSP_vmul(input.advanced(by:offset),1,weights,1,output,1,vDSP_Length(length))
                            }
                        }
                    }
                }
            }else{
                if !missing.isEmpty{
                    cachedMono.withUnsafeMutableBufferPointer{mono in
                        guard let base=mono.baseAddress else{return}
                        let start=missing.lowerBound
                        let count=vDSP_Length(missing.count)
                        let output=base.advanced(by:start)
                        vDSP_vspdp(pcm[0].advanced(by:start),1,output,1,count)
                        if channels==2{
                            channelScratch.withUnsafeMutableBufferPointer{scratch in
                                guard let right=scratch.baseAddress else{return}
                                var half=0.5
                                vDSP_vspdp(pcm[1].advanced(by:start),1,right,1,count)
                                vDSP_vaddD(output,1,right,1,output,1,count)
                                vDSP_vsmulD(output,1,&half,output,1,count)
                            }
                        }
                    }
                }
                cachedMonoRange=requested
                // The Hann weights still start at zero for every analysis window.
                cachedMono.withUnsafeBufferPointer{mono in
                    samples.withUnsafeMutableBufferPointer{signal in
                        Self.window.withUnsafeBufferPointer{window in
                            if let input=mono.baseAddress,let output=signal.baseAddress,let weights=window.baseAddress{
                                vDSP_vmulD(input.advanced(by:offset),1,weights,1,output,1,vDSP_Length(length))
                            }
                        }
                    }
                }
            }
        }else{
            // Preserve the scalar multichannel fallback, respecting the
            // frame stride for interleaved processing formats.
            let step=buffer.stride
            if useFloatPath{
                let inv=Float(1)/Float(channels)
                for j in 0..<length{
                    var x:Float=0
                    for c in 0..<channels{x+=pcm[c][(offset+j)*step]}
                    floatSamples[j]=x*inv*Self.floatWindow[j]
                }
            }else{
                for j in 0..<length{
                    var x=0.0
                    for c in 0..<channels{x+=Double(pcm[c][(offset+j)*step])}
                    samples[j]=x/Double(channels)*Self.window[j]
                }
            }
        }
        if length<n{
            if useFloatPath{for j in length..<n{floatSamples[j]=0}}
            else{for j in length..<n{samples[j]=0}}
        }
        // Same logarithmic Goertzel analysis, with immutable coefficients
        // reused at the same sample rate and no repeated PCM array allocation.
        if coefficientRate != rate || (useFloatPath && floatFrequencyBasis.isEmpty) || (!useFloatPath && !legacyGoertzel && frequencyBasis.isEmpty){
            let upper=min(16000.0,rate*0.45)
            let angles=(0..<count).map{i in
                let hz=45*pow(upper/45,Double(i)/Double(count-1))
                return 2*Double.pi*hz/rate
            }
            if legacyGoertzel{
                let coefficients=angles.map{2*cos($0)}
                coefficientGroups=stride(from:0,to:count,by:4).map{
                    SIMD4<Double>(coefficients[$0],coefficients[$0+1],coefficients[$0+2],coefficients[$0+3])
                }
            }else if useFloatPath{
                let key=NSNumber(value:rate)
                if let cached=Self.floatCenteredBasisCache.object(forKey:key){
                    floatFrequencyBasis=cached.values
                }else{
                    let width=n/2
                    var basis=[Float](repeating:0,count:2*count*width)
                    for (band,angle) in angles.enumerated(){
                        let realStart=band*width
                        let imagStart=(count+band)*width
                        for j in 0..<width{
                            let phase=angle*(Double(j)-Double(n-1)/2)
                            basis[realStart+j]=Float(cos(phase))
                            basis[imagStart+j]=Float(sin(phase))
                        }
                    }
                    Self.floatCenteredBasisCache.setObject(OMPSpectrumFloatFrequencyBasis(basis),forKey:key,cost:basis.count*MemoryLayout<Float>.stride)
                    floatFrequencyBasis=basis
                }
            }else{
                // Center the DFT phase at the middle of the window. Mirrored
                // samples share cosine and have opposite sine coefficients.
                // A global phase rotation leaves every magnitude unchanged.
                let centered = !legacyFullBasis && !legacyDotProducts
                let cache=centered ? Self.centeredBasisCache:Self.basisCache
                let key=NSNumber(value:rate)
                if let cached=cache.object(forKey:key){
                    frequencyBasis=cached.values
                }else{
                    let width=centered ? n/2:n
                    var basis=[Double](repeating:0,count:2*count*width)
                    for (band,angle) in angles.enumerated(){
                        let realStart=centered ? band*width:2*band*width
                        let imagStart=centered ? (count+band)*width:realStart+width
                        for j in 0..<width{
                            let phase=angle*(Double(j)-(centered ? Double(n-1)/2:0))
                            basis[realStart+j]=cos(phase)
                            basis[imagStart+j]=sin(phase)
                        }
                    }
                    cache.setObject(OMPSpectrumFrequencyBasis(basis),forKey:key,cost:basis.count*MemoryLayout<Double>.stride)
                    frequencyBasis=basis
                }
            }
            coefficientRate=rate
        }
        // Analyze 32 (or opt-in 16) logarithmically spaced bands, then reconstruct the 64
        // display positions by linear interpolation in log-frequency space.
        // Keep both frequency endpoints, the PCM window and analysis cadence.
        if legacyGoertzel{
            guard coefficientGroups.count*4==count else{return zero}
            for (group,coeff) in coefficientGroups.enumerated(){
                var q1=SIMD4<Double>(repeating:0),q2=q1
                for x in samples{
                    let input = SIMD4<Double>(repeating:x)
                    let product: SIMD4<Double> = coeff * q1
                    let sum: SIMD4<Double> = input + product
                    let q: SIMD4<Double> = sum - q2
                    q2=q1;q1=q
                }
                let firstSquare: SIMD4<Double> = q1 * q1
                let secondSquare: SIMD4<Double> = q2 * q2
                let squareSum: SIMD4<Double> = firstSquare + secondSquare
                let crossLeft: SIMD4<Double> = coeff * q1
                let cross: SIMD4<Double> = crossLeft * q2
                let power: SIMD4<Double> = squareSum - cross
                for lane in 0..<4{
                    let amplitude=sqrt(max(0,power[lane]))*4/Double(n)
                    analysisBands[group*4+lane]=min(1,max(0,(20*log10(max(0.000001,amplitude))+65)/65))
                }
            }
        }else if useFloatPath{
            let half=n/2
            guard floatFrequencyBasis.count==2*count*half,floatPairedSamples.count==n,floatDftOutput.count==2*count else{return zero}
            floatSamples.withUnsafeBufferPointer{signal in
                floatPairedSamples.withUnsafeMutableBufferPointer{pairs in
                    guard let input=signal.baseAddress,let output=pairs.baseAddress else{return}
                    for j in 0..<half{
                        let left=input[j],right=input[n-1-j]
                        output[j]=left+right
                        output[half+j]=left-right
                    }
                }
            }
            floatPairedSamples.withUnsafeBufferPointer{pairs in
                floatFrequencyBasis.withUnsafeBufferPointer{basis in
                    floatDftOutput.withUnsafeMutableBufferPointer{result in
                        if let input=pairs.baseAddress,let kernel=basis.baseAddress,let output=result.baseAddress{
                            vDSP_mmul(kernel,1,input,1,output,1,vDSP_Length(count),1,vDSP_Length(half))
                            vDSP_mmul(kernel.advanced(by:count*half),1,input.advanced(by:half),1,output.advanced(by:count),1,vDSP_Length(count),1,vDSP_Length(half))
                        }
                    }
                }
            }
            let scale=4.0/Double(n)
            for band in 0..<count{
                let real=Double(floatDftOutput[band]),imaginary=Double(floatDftOutput[count+band])
                let amplitude=sqrt(real*real+imaginary*imaginary)*scale
                analysisBands[band]=min(1,max(0,(20*log10(max(0.000001,amplitude))+65)/65))
            }
        }else if !legacyFullBasis && !legacyDotProducts{
            // Pair the already-windowed samples, including zero padding at EOF.
            // Real = sum(pair) * cosine; imaginary = difference(pair) * sine.
            let half=n/2
            guard frequencyBasis.count==2*count*half,pairedSamples.count==n,dftOutput.count==2*count else{return zero}
            samples.withUnsafeBufferPointer{signal in
                pairedSamples.withUnsafeMutableBufferPointer{pairs in
                    guard let input=signal.baseAddress,let output=pairs.baseAddress else{return}
                    for j in 0..<half{
                        let left=input[j],right=input[n-1-j]
                        output[j]=left+right
                        output[half+j]=left-right
                    }
                }
            }
            pairedSamples.withUnsafeBufferPointer{pairs in
                frequencyBasis.withUnsafeBufferPointer{basis in
                    dftOutput.withUnsafeMutableBufferPointer{result in
                        if let input=pairs.baseAddress,let kernel=basis.baseAddress,let output=result.baseAddress{
                            vDSP_mmulD(kernel,1,input,1,output,1,vDSP_Length(count),1,vDSP_Length(half))
                            vDSP_mmulD(kernel.advanced(by:count*half),1,input.advanced(by:half),1,output.advanced(by:count),1,vDSP_Length(count),1,vDSP_Length(half))
                        }
                    }
                }
            }
            for band in 0..<count{
                let real=dftOutput[band],imaginary=dftOutput[count+band]
                let amplitude=sqrt(real*real+imaginary*imaginary)*4/Double(n)
                analysisBands[band]=min(1,max(0,(20*log10(max(0.000001,amplitude))+65)/65))
            }
        }else if !legacyDotProducts{
            // Each row is the same Double cosine or sine vector as before.
            // A (2*count x 2048) times B (2048 x 1) produces 2*count scalar components.
            // No bin approximation, change of window or analysis cadence.
            guard frequencyBasis.count==2*count*n,dftOutput.count==2*count else{return zero}
            samples.withUnsafeBufferPointer{signal in
                frequencyBasis.withUnsafeBufferPointer{basis in
                    dftOutput.withUnsafeMutableBufferPointer{result in
                        if let input=signal.baseAddress,let kernel=basis.baseAddress,let output=result.baseAddress{
                            vDSP_mmulD(kernel,1,input,1,output,1,vDSP_Length(2*count),1,vDSP_Length(n))
                        }
                    }
                }
            }
            for band in 0..<count{
                let real=dftOutput[2*band],imaginary=dftOutput[2*band+1]
                let amplitude=sqrt(real*real+imaginary*imaginary)*4/Double(n)
                analysisBands[band]=min(1,max(0,(20*log10(max(0.000001,amplitude))+65)/65))
            }
        }else{
            // Legacy arbitrary-frequency DFT: independent dot products.
            guard frequencyBasis.count==2*count*n else{return zero}
            samples.withUnsafeBufferPointer{signal in
                frequencyBasis.withUnsafeBufferPointer{basis in
                    guard let input=signal.baseAddress,let kernel=basis.baseAddress else{return}
                    for band in 0..<count{
                        let start=2*band*n
                        var real=0.0,imaginary=0.0
                        vDSP_dotprD(input,1,kernel.advanced(by:start),1,&real,vDSP_Length(n))
                        vDSP_dotprD(input,1,kernel.advanced(by:start+n),1,&imaginary,vDSP_Length(n))
                        let amplitude=sqrt(real*real+imaginary*imaginary)*4/Double(n)
                        analysisBands[band]=min(1,max(0,(20*log10(max(0.000001,amplitude))+65)/65))
                    }
                }
            }
        }
        // Same 64 output positions and evaluation order. Only this immutable
        // result crosses the actor boundary; the analysis scratch stays local.
        return analysisBands.withUnsafeBufferPointer{bands in
            Self.displayBins.map{bin in
                bands[bin.left]+(bands[bin.right]-bands[bin.left])*bin.fraction
            }
        }
    }
}
struct OMPSpectrumView:View,Equatable{
    // The analysis task reads the live playback clock, but the visualizer's
    // view tree only needs a new configuration on track/playback/style changes.
    // Do not subscribe every spectrum instance to all PlayerState publications.
    let state:PlayerState
    let style:Int
    let reduceMotion:Bool
    let recordRim:Bool
    let refreshRate:Int
    let songID:String?
    let active:Bool
    // Benchmark-only: preserve the layout and FFT task while removing the renderer.
    let benchmarkRenderSuppressed:Bool
    @OMPState private var frames=OMPSpectrumFrames()
    // StateObject's autoclosure creates the store only for a mounted identity.
    // Ordinary parent body updates must not allocate a new PCM reader/buffers.
    @StateObject private var frameStore=OMPSpectrumFrameStore()
    @OMPState private var mistLegacyFallback=false
    @OMPState private var barLegacyFallback=false
    // Candidate is explicitly selected by the benchmark; ordinary playback
    // retains continuous-corner NSView rendering until visual parity is verified.
    static let barMetalCandidateEnabled = !UserDefaults.standard.bool(forKey:"media.spectrumLegacyBarMetal") && (ProcessInfo.processInfo.arguments.contains("--omp-spectrum-bar-metal-candidate") || UserDefaults.standard.bool(forKey:"media.spectrumExperimentalBarMetal"))
    init(state:PlayerState,style:Int,reduceMotion:Bool,recordRim:Bool=false,refreshRate:Int=60,snapshot:(String?,Bool)?=nil,benchmarkRenderSuppressed:Bool=false){
        self.state=state;self.style=style;self.reduceMotion=reduceMotion
        self.recordRim=recordRim;self.refreshRate=refreshRate;self.benchmarkRenderSuppressed=benchmarkRenderSuppressed
        if let snapshot{songID=snapshot.0;active=snapshot.1 && snapshot.0 != nil}
        else{songID=state.current?.kind == .music ? state.current?.id:nil;active=state.playing && songID != nil}
    }
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.state === rhs.state && lhs.style==rhs.style &&
        lhs.reduceMotion==rhs.reduceMotion && lhs.recordRim==rhs.recordRim &&
        lhs.refreshRate==rhs.refreshRate && lhs.songID==rhs.songID && lhs.active==rhs.active &&
        lhs.benchmarkRenderSuppressed==rhs.benchmarkRenderSuppressed
    }
    static let names=["Classic bars","Rounded bars","Mirror bars","Dot matrix","Segmented bars","Smooth wave","Twin waves","Frequency line","Filled wave","Radial spokes","Radial dots","Pulse ring","Orbit rings","Starburst","Skyline","Peak dots","Diagonal bars","Semicircle","Layered wave","Ribbon","Liquid glow","Crystal peaks","Ribbon mesh","Starlight dots","Soft mist","Mint flow","Studio glow bars"]
    static let vietnamese=["Cột cổ điển","Cột bo tròn","Cột đối xứng","Ma trận chấm","Cột phân đoạn","Sóng mềm","Sóng đôi","Đường tần số","Sóng tô nền","Tia tròn","Chấm tròn","Vòng nhịp","Vòng đồng tâm","Tia sao","Đường chân trời","Chấm đỉnh","Cột nghiêng","Bán nguyệt","Sóng nhiều lớp","Dải lụa","Sóng lỏng phát sáng","Đỉnh pha lê","Lưới dải lụa","Sóng sao","Sương nhiều lớp","Lụa xanh mint","Cột sáng studio"]
    static func isRadial(_ style:Int)->Bool{[9,10,11,12,13,17].contains(style)}
    static func isWide(_ style:Int)->Bool{style == 1 || (20...26).contains(style)}
    // Fade the entire wave (stroke, fill and glow), not just its amplitude.
    // Leave bar and circular presets unchanged; the mask is static across frames.
    @ViewBuilder static func edgeMask(_ style:Int)->some View{
        if (5...8).contains(style) || (18...25).contains(style){
            LinearGradient(stops:[
                .init(color:.clear,location:0),
                .init(color:.white.opacity(0.16),location:0.02),
                .init(color:.white.opacity(0.60),location:0.045),
                .init(color:.white,location:0.085),
                .init(color:.white,location:0.915),
                .init(color:.white.opacity(0.60),location:0.955),
                .init(color:.white.opacity(0.16),location:0.98),
                .init(color:.clear,location:1)
            ],startPoint:.leading,endPoint:.trailing)
        }else{Color.white}
    }
    static func draw(_ ctx:GraphicsContext,_ size:CGSize,levels:[Double],style:Int,recordRim:Bool=false,phase:Double=0){
            if (20...26).contains(style){OMPPremiumSpectrum.draw(ctx,size,levels:levels,style:style,phase:phase);return}
            let w=size.width,h=size.height,n=levels.count
            guard w>0,h>0,n>1 else{return}
            let dx=w/CGFloat(n),mid=h/2,cx=w/2,ink=Color.white.opacity(0.78)
            func line(_ points:[CGPoint],_ opacity:Double=1,_ width:CGFloat=1.6){
                guard let first=points.first else{return}
                var path=Path();path.move(to:first)
                for p in points.dropFirst(){path.addLine(to:p)}
                ctx.stroke(path,with:.color(ink.opacity(opacity)),style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
            }
            func rect(_ x:CGFloat,_ y:CGFloat,_ bw:CGFloat,_ bh:CGFloat,_ rounded:Bool=false,_ opacity:Double=1){
                let r=CGRect(x:x,y:y,width:max(0,bw),height:max(0,bh))
                let p=rounded ? Path(roundedRect:r,cornerRadius:min(bw/2,3)):Path(r)
                ctx.fill(p,with:.color(ink.opacity(opacity)))
            }
            func dot(_ x:CGFloat,_ y:CGFloat,_ radius:CGFloat,_ opacity:Double=1){
                ctx.fill(Path(ellipseIn:CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)),with:.color(ink.opacity(opacity)))
            }
            func wave(_ scale:CGFloat,_ inverted:Bool=false,_ center:CGFloat)->[CGPoint]{
                levels.enumerated().map { entry -> CGPoint in
                    let x:CGFloat=dx*(CGFloat(entry.offset)+0.5)
                    let amplitude:CGFloat=CGFloat(entry.element)*scale
                    let y:CGFloat=inverted ? center+amplitude:center-amplitude
                    return CGPoint(x:x,y:y)
                }
            }
            let radialRadius=max(1,min(h,w)*(recordRim ? 0.91/1.13/2:0.22))
            func radial(_ angle:Double,_ radius:CGFloat)->CGPoint{CGPoint(x:cx+CGFloat(cos(angle))*radius,y:mid+CGFloat(sin(angle))*radius)}
            switch style{
            case 5,6,7,8,18,19:
                let p=wave(h*0.76,false,h*0.90)
                if style==5{
                    var path=Path();path.move(to:p[0])
                    for i in 1..<p.count{let a=p[i-1],b=p[i],m=(a.x+b.x)/2;path.addCurve(to:b,control1:CGPoint(x:m,y:a.y),control2:CGPoint(x:m,y:b.y))}
                    ctx.stroke(path,with:.color(ink),style:StrokeStyle(lineWidth:2,lineCap:.round))
                }else if style==6{
                    line(wave(h*0.43,false,mid));line(wave(h*0.43,true,mid),0.65)
                }else if style==8 || style==19{
                    var area=Path();area.move(to:CGPoint(x:p[0].x,y:h))
                    for point in p{area.addLine(to:point)}
                    area.addLine(to:CGPoint(x:p[n-1].x,y:h));area.closeSubpath()
                    ctx.fill(area,with:.color(ink.opacity(0.14)));line(p)
                    if style==19{line(wave(h*0.45,false,h*0.92),0.6);line(wave(h*0.26,false,h*0.94),0.3)}
                }else if style==18{
                    for k in 1...4{line(wave(h*CGFloat(k)*0.17,false,h*0.90),Double(k)*0.22)}
                }else{line(p,1,1.1);for point in p{dot(point.x,point.y,1.6)}}
            case 9,10,11,12,13,17:
                let maxR=max(radialRadius,min(h,w)*0.485)
                let radialCount=96
                var ring:[CGPoint]=[]
                for i in 0..<radialCount{
                    let fraction=Double(i)/Double(radialCount)
                    let index=fraction*Double(n-1)
                    let left=Int(index),right=min(n-1,left+1)
                    let mix=index-Double(left)
                    let v=levels[left]+(levels[right]-levels[left])*mix
                    let angle:Double
                    if style==17{
                        let start=recordRim ? -Double.pi/2:Double.pi
                        angle=start+Double.pi*Double(i)/Double(radialCount-1)
                    }else{angle=2*Double.pi*fraction-Double.pi/2}
                    let base=(style==13 && !recordRim) ? 1:radialRadius
                    let a=radial(angle,base)
                    let b=radial(angle,radialRadius+(maxR-radialRadius)*CGFloat(v))
                    ring.append(b)
                    if style==10{dot(b.x,b.y,max(1,min(2.3,min(h,w)*0.006)))}
                    if style==9 || style==13 || style==17{line([a,b],1,style==13 ? 1:1.8)}
                }
                if style==11 || style==12,ring.count>2{
                    var smooth=Path()
                    let last=ring[ring.count-1],first=ring[0]
                    smooth.move(to:CGPoint(x:(last.x+first.x)/2,y:(last.y+first.y)/2))
                    for i in ring.indices{
                        let a=ring[i],b=ring[(i+1)%ring.count]
                        smooth.addQuadCurve(to:CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2),control:a)
                    }
                    smooth.closeSubpath()
                    ctx.stroke(smooth,with:.color(ink),style:StrokeStyle(lineWidth:1.8,lineCap:.round,lineJoin:.round))
                    if style==12{
                        for k in 1...2{
                            let r=recordRim ? radialRadius+CGFloat(k)*2:radialRadius*CGFloat(k)/3
                            ctx.stroke(Path(ellipseIn:CGRect(x:cx-r,y:mid-r,width:2*r,height:2*r)),with:.color(ink.opacity(0.30)),lineWidth:1)
                        }
                    }
                }
            case 0,1,2:
                ctx.fill(ompSpectrumBarPath(size,levels:levels,style:style),with:.color(ink))
            default:
                for (i,v) in levels.enumerated(){
                    let x=dx*CGFloat(i)+dx*0.2,bw=dx*0.6,bh=max(1,CGFloat(v)*h*0.88)
                    switch style{
                    case 3:for k in 0..<10{let alpha=min(1,max(0,v*10-Double(k)));dot(x+bw/2,h-4-CGFloat(k)*h/10,min(2,bw/2),alpha)}
                    case 4:for k in 0..<9{let alpha=min(1,max(0,v*9-Double(k)));rect(x,h-CGFloat(k+1)*h/9,bw,h/11,false,alpha)}
                    case 14:rect(x,h-bh,dx*0.86,bh,false,0.54);rect(x,h-bh,dx*0.86,1)
                    case 15:rect(x,h-bh,bw,bh,false,0.35);dot(x+bw/2,h-bh-2,2)
                    case 16:line([CGPoint(x:x,y:h),CGPoint(x:x+dx*0.6,y:h-bh)],1,max(1,bw*0.5))
                    default:rect(x,h-bh,bw,bh)
                    }
                }
            }
    }
    @ViewBuilder private var animatedCanvas:some View{
        if reduceMotion{
            Canvas{ctx,size in Self.draw(ctx,size,levels:frames.target,style:style,recordRim:recordRim)}
                .mask{Self.edgeMask(style)}
        }else if #available(macOS 14.0,*){
            if (0...2).contains(style),!UserDefaults.standard.bool(forKey:"media.spectrumLegacyBarCanvas"){
                if Self.barMetalCandidateEnabled,!barLegacyFallback,
                   let gpu=OMPMistMetalResources.shared,gpu.barPipeline != nil{
                    OMPBarDirectMetalView(store:frameStore,style:style,refreshRate:refreshRate,resources:gpu){
                        barLegacyFallback=true
                    }
                }else{
                    // Keep the display-link cadence, but avoid publishing a
                    // SwiftUI clock and rebuilding its display list every frame.
                    OMPSpectrumNativeBars(store:frameStore,style:style,refreshRate:refreshRate)
                }
            }else if style==24,let gpu=OMPMistMetalResources.shared{
                // Prefer the direct drawable path: MTKView's synchronous
                // acquisition showed repeated nextDrawable waits after resume.
                // Retain MTKView for fallback and controlled A/B comparisons.
                if mistLegacyFallback || UserDefaults.standard.bool(forKey:"media.mistLegacyDisplayLink"){
                    OMPMistMetalView(store:frameStore,refreshRate:refreshRate,resources:gpu)
                }else{
                    OMPMistDirectMetalView(store:frameStore,refreshRate:refreshRate,resources:gpu){
                        mistLegacyFallback=true
                    }
                }
            }else{
                OMPSpectrumDisplayCanvas(store:frameStore,style:style,recordRim:recordRim,refreshRate:refreshRate)
                    .mask{Self.edgeMask(style)}
            }
        }else{
            TimelineView(.animation(minimumInterval:1.0/Double(max(1,refreshRate)))){
                timeline in
                let time=timeline.date.timeIntervalSinceReferenceDate
                Canvas{ctx,size in
                    Self.draw(ctx,size,levels:frames.values(at:time),style:style,recordRim:recordRim,phase:time.truncatingRemainder(dividingBy:600))
                }
            }.mask{Self.edgeMask(style)}
        }
    }
    var body:some View{
        Group{
            if active{
                Group{
                    if benchmarkRenderSuppressed{Color.clear}else{animatedCanvas}
                }
                    .task(id:(songID ?? "")+"|"+String(reduceMotion)){
                        let initial=OMPSpectrumFrames()
                        frameStore.frames=initial
                        // Native display-link renderers consume the plain store, not
                        // SwiftUI state. Avoid invalidating the native host when
                        // starting or resuming analysis on that path.
                        if reduceMotion{frames=initial}
                        else if #available(macOS 14.0,*){}else{frames=initial}
                        let reader=frameStore.reader
                        // A/B experiment: 100 ms analysis, unchanged display refresh.
                        // Preserve both earlier sampling intervals as opt-in controls.
                        let defaults=UserDefaults.standard
                        let sampleInterval:Double=defaults.bool(forKey:"media.spectrumLegacy20msSampling") ? 0.020:(defaults.bool(forKey:"media.spectrumLegacy40msSampling") ? 0.040:0.100)
                        var lastElapsed = -1.0
                        var anchor=CFAbsoluteTimeGetCurrent()
                        while !Task.isCancelled && state.playing{
                            guard let url=state.current?.url,state.current?.kind == .music else{return}
                            let now=CFAbsoluteTimeGetCurrent()
                            let elapsed=state.elapsed
                            if elapsed != lastElapsed{
                                lastElapsed=elapsed;anchor=now
                            }
                            let position=max(0,lastElapsed+min(0.20,max(0,now-anchor))*Double(state.speed))
                            let analysisStart=OMPSpectrumBenchmarkCounters.analysisTimingStart()
                            let target=await reader.bands(url:url,time:position)
                            OMPSpectrumBenchmarkCounters.analysisCompleted(analysisStart)
                            guard !Task.isCancelled,state.playing else{return}
                            let stamp=CFAbsoluteTimeGetCurrent()
                            let retargetStart=OMPSpectrumBenchmarkCounters.nativeBarTimingStart()
                            frameStore.frames.retarget(target,at:stamp)
                            OMPSpectrumBenchmarkCounters.retargetCompleted(retargetStart)
                            // Native display link already invalidates the canvas at
                            // the screen cadence. Avoid a second analysis-rate state publisher.
                            if reduceMotion{frames=frameStore.frames}
                            else if #available(macOS 14.0,*){}else{frames=frameStore.frames}
                            let spent=max(0,CFAbsoluteTimeGetCurrent()-now)
                            let delay=max(0.004,sampleInterval-spent)
                            try? await Task.sleep(nanoseconds:UInt64(delay*1_000_000_000))
                        }
                        await reader.releaseDecodeBuffers()
                    }
            }else{
                // Paused/idle: no FFT task, TimelineView or display link.
                Canvas{ctx,size in Self.draw(ctx,size,levels:OMPSpectrumFrames.zero,style:style,recordRim:recordRim)}
                    .mask{Self.edgeMask(style)}
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("OMPTrimRecycledViews"))){_ in
                let reader=frameStore.reader
                Task{await reader.releaseDecodeBuffers()}
            }
    }
}

// Interpolate every display frame independently from asynchronous PCM reads.
// Canvas itself is not animatable; withAnimation around an array cannot
// interpolate its paths. Keep continuity even when a decode arrives late.
private struct OMPSpectrumFrames{
    static let zero=Array(repeating:0.0,count:64)
    var from=OMPSpectrumFrames.zero
    var target=OMPSpectrumFrames.zero
    var start=0.0
    func values(at time:Double)->[Double]{
        let t=min(1,max(0,(time-start)/0.065))
        let eased=t*t*(3-2*t)
        return zip(from,target).map{pair in pair.0+(pair.1-pair.0)*eased}
    }
    mutating func retarget(_ samples:[Double],at time:Double){
        // The normal 64-band path reuses uniquely owned array storage and
        // performs the same interpolation and attack/release in one pass.
        let count=min(from.count,target.count)
        guard count==samples.count,from.count==target.count else{
            let current=values(at:time)
            let next=zip(current,samples).map{pair -> Double in
                let weight:Double=pair.1>pair.0 ? 0.86:0.58
                return pair.0+(pair.1-pair.0)*weight
            }
            self=Self(from:current,target:next,start:time)
            return
        }
        let t=min(1,max(0,(time-start)/0.065))
        let eased=t*t*(3-2*t)
        for i in 0..<count{
            let current=from[i]+(target[i]-from[i])*eased
            let sample=samples[i]
            let weight:Double=sample>current ? 0.86:0.58
            from[i]=current
            target[i]=current+(sample-current)*weight
        }
        start=time
    }
}
// The analysis task and synchronous Canvas consume this main-thread snapshot.
private final class OMPSpectrumFrameStore:ObservableObject{
    // Intentionally not @Published: rendering samples the snapshot directly.
    private(set) var revision:UInt64=0
    let nativeBarRevisionChanges=PassthroughSubject<Void,Never>()
    var frames=OMPSpectrumFrames(){didSet{revision &+= 1;nativeBarRevisionChanges.send(())}}
    lazy var reader=OMPSpectrumReader()
}
// Main-run-loop counters enabled only during the existing local benchmark.
// Submission counts are not proof of actual on-screen presentation.
enum OMPSpectrumBenchmarkCounters{
    private static var enabled=false
    private static var generation:UInt64=0
    private(set) static var analysisCount:UInt64=0
    // Await latency includes actor scheduling; it is not CPU time.
    private(set) static var analysisAwaitMs:Double=0
    private(set) static var retargetMs:Double=0
    // Full native draw wall time includes clear and path/fill, not GPU completion.
    private(set) static var nativeBarDrawMs:Double=0
    private(set) static var directCallbacks:UInt64=0
    private(set) static var directSubmitted:UInt64=0
    private(set) static var legacySubmitted:UInt64=0
    private(set) static var barMetalSettledSkips:UInt64=0
    private(set) static var nativeBarCallbacks:UInt64=0
    private(set) static var nativeBarDraws:UInt64=0
    private(set) static var nativeBarPathBuilds:UInt64=0
    private(set) static var nativeBarPathCacheHits:UInt64=0
    private(set) static var nativeBarPathBuildMs:Double=0
    private(set) static var nativeBarFillMs:Double=0
    static func start(){
        generation &+= 1;analysisCount=0;analysisAwaitMs=0;retargetMs=0;nativeBarDrawMs=0
        directCallbacks=0;directSubmitted=0;legacySubmitted=0;barMetalSettledSkips=0
        nativeBarCallbacks=0;nativeBarDraws=0
        nativeBarPathBuilds=0;nativeBarPathCacheHits=0;nativeBarPathBuildMs=0;nativeBarFillMs=0;enabled=true
    }
    static func nativeBarCallback(){if enabled{nativeBarCallbacks &+= 1}}
    static func nativeBarDraw(_ start:Double?){
        guard enabled,let start else{return}
        nativeBarDraws &+= 1
        nativeBarDrawMs += max(0,ProcessInfo.processInfo.systemUptime-start)*1000
    }
    static func analysisTimingStart()->(generation:UInt64,time:Double)?{
        enabled ? (generation,ProcessInfo.processInfo.systemUptime):nil
    }
    static func analysisCompleted(_ start:(generation:UInt64,time:Double)?){
        guard enabled,let start,start.generation==generation else{return}
        analysisCount &+= 1
        analysisAwaitMs += max(0,ProcessInfo.processInfo.systemUptime-start.time)*1000
    }
    static func retargetCompleted(_ start:Double?){
        guard enabled,let start else{return}
        retargetMs += max(0,ProcessInfo.processInfo.systemUptime-start)*1000
    }
    static func nativeBarTimingStart()->Double?{enabled ? ProcessInfo.processInfo.systemUptime:nil}
    static func nativeBarPathBuilt(_ start:Double?){
        guard enabled,let start else{return}
        nativeBarPathBuilds &+= 1
        nativeBarPathBuildMs += max(0,ProcessInfo.processInfo.systemUptime-start)*1000
    }
    static func nativeBarPathHit(){if enabled{nativeBarPathCacheHits &+= 1}}
    static func nativeBarFilled(_ start:Double?){
        guard enabled,let start else{return}
        nativeBarFillMs += max(0,ProcessInfo.processInfo.systemUptime-start)*1000
    }
    static func stop(){enabled=false}
    static func callback(){if enabled{directCallbacks &+= 1}}
    static func barMetalSettledSkip(){if enabled{barMetalSettledSkips &+= 1}}
    static func submitted(direct:Bool){
        guard enabled else{return}
        if direct{directSubmitted &+= 1}else{legacySubmitted &+= 1}
    }
}
// Experimental Metal path for Soft Mist. The same sampled envelope and
// five Bezier curves feed one GPU pass instead of rebuilding SwiftUI paths
// on each display tick. Other presets and unsupported hardware use Canvas.
@available(macOS 14.0,*)
enum OMPSpectrumMetalPrewarm{
    static func warmAsync(bars:Bool=false){OMPMistMetalResources.warmAsync(bars:bars)}
}
@available(macOS 14.0,*)
private final class OMPMistMetalResources:@unchecked Sendable{
    private final class CacheState:@unchecked Sendable{
        let lock=NSLock()
        var cached:OMPMistMetalResources?
        var attempted=false
        var warmQueued=false
        var warmBarQueued=false
    }
    private static let cacheState=CacheState()
    private static let legacySyncShaderInit=UserDefaults.standard.bool(forKey:"media.spectrum.legacySyncShaderInit")
    static var shared:OMPMistMetalResources?{
        let state=cacheState
        state.lock.lock();defer{state.lock.unlock()}
        if state.attempted{return state.cached}
        state.attempted=true
        do{state.cached=try OMPMistMetalResources()}
        catch{NSLog("OMP spectrum Metal unavailable: %@",String(describing:error))}
        return state.cached
    }
    static func warmAsync(bars:Bool=false){
        guard !legacySyncShaderInit else{return}
        let state=cacheState
        state.lock.lock()
        let queueMist = !(state.attempted || state.warmQueued)
        let queueBars = bars && !state.warmBarQueued
        if queueMist{state.warmQueued=true}
        if queueBars{state.warmBarQueued=true}
        state.lock.unlock()
        guard queueMist || queueBars else{return}
        DispatchQueue.global(qos:.utility).async{
            guard let res=OMPMistMetalResources.shared else{return}
            if queueBars{_ = res.barPipeline}
        }
    }
    let device:MTLDevice
    let queue:MTLCommandQueue
    let stripPipeline:MTLRenderPipelineState?
    private let legacyLock=NSLock()
    private var legacyPrepared=false
    private var legacyPipelineStorage:MTLRenderPipelineState?
    private var legacyGeometryStorage:MTLComputePipelineState?
    private let barLock=NSLock()
    private var barPrepared=false
    private var barPipelineStorage:MTLRenderPipelineState?
    var barPipeline:MTLRenderPipelineState?{
        prepareBarIfNeeded()
        return barPipelineStorage
    }
    private func prepareBarIfNeeded(){
        barLock.lock();defer{barLock.unlock()}
        guard !barPrepared else{return}
        barPrepared=true
        guard let library=try? device.makeLibrary(source:Self.commonShader+Self.barShader,options:nil),
              let vertex=library.makeFunction(name:"ompBarVertex"),
              let fragment=library.makeFunction(name:"ompBarFragment") else{return}
        let descriptor=MTLRenderPipelineDescriptor()
        descriptor.vertexFunction=vertex;descriptor.fragmentFunction=fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        // Composite overlapping antialias padding with premultiplied coverage.
        if let attachment=descriptor.colorAttachments[0]{
            attachment.isBlendingEnabled=true
            attachment.sourceRGBBlendFactor = .one;attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one;attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        barPipelineStorage=try? device.makeRenderPipelineState(descriptor:descriptor)
    }
    var pipeline:MTLRenderPipelineState?{
        prepareLegacyIfNeeded()
        return legacyPipelineStorage
    }
    var geometryPipeline:MTLComputePipelineState?{
        prepareLegacyIfNeeded()
        return legacyGeometryStorage
    }
    private func prepareLegacyIfNeeded(){
        legacyLock.lock();defer{legacyLock.unlock()}
        guard !legacyPrepared else{return}
        legacyPrepared=true
        guard let library=try? device.makeLibrary(source:Self.shader,options:nil) else{return}
        let descriptor=MTLRenderPipelineDescriptor()
        descriptor.vertexFunction=library.makeFunction(name:"mistVertex")
        descriptor.fragmentFunction=library.makeFunction(name:"mistFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        legacyPipelineStorage=try? device.makeRenderPipelineState(descriptor:descriptor)
        if let kernel=library.makeFunction(name:"mistGeometry"){
            legacyGeometryStorage=try? device.makeComputePipelineState(function:kernel)
        }
    }
    private init() throws{
        guard let gpu=MTLCreateSystemDefaultDevice(),let commands=gpu.makeCommandQueue() else{
            throw NSError(domain:"OMPMistMetal",code:1)
        }
        device=gpu;queue=commands
        if Self.legacySyncShaderInit{
            let library=try gpu.makeLibrary(source:Self.shader,options:nil)
            let descriptor=MTLRenderPipelineDescriptor()
            descriptor.vertexFunction=library.makeFunction(name:"mistVertex")
            descriptor.fragmentFunction=library.makeFunction(name:"mistFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            legacyPipelineStorage=try gpu.makeRenderPipelineState(descriptor:descriptor)
            if let kernel=library.makeFunction(name:"mistGeometry"){
                legacyGeometryStorage=try? gpu.makeComputePipelineState(function:kernel)
            }
            legacyPrepared=true
            if let stripLibrary=try? gpu.makeLibrary(source:Self.shader+Self.stripShader,options:nil),
               let vertex=stripLibrary.makeFunction(name:"mistStripVertex"),
               let fragment=stripLibrary.makeFunction(name:"mistStripFragment"){
                let strip=MTLRenderPipelineDescriptor()
                strip.vertexFunction=vertex;strip.fragmentFunction=fragment
                strip.colorAttachments[0].pixelFormat = .bgra8Unorm
                stripPipeline=try? gpu.makeRenderPipelineState(descriptor:strip)
            }else{stripPipeline=nil}
            return
        }
        // Compile only the active instanced-strip Metal library on first use;
        // compile the legacy compute/fragment library lazily only if needed.
        if let stripLibrary=try? gpu.makeLibrary(source:Self.commonShader+Self.stripShader,options:nil),
           let vertex=stripLibrary.makeFunction(name:"mistStripVertex"),
           let fragment=stripLibrary.makeFunction(name:"mistStripFragment"){
            let strip=MTLRenderPipelineDescriptor()
            strip.vertexFunction=vertex;strip.fragmentFunction=fragment
            strip.colorAttachments[0].pixelFormat = .bgra8Unorm
            stripPipeline=try? gpu.makeRenderPipelineState(descriptor:strip)
        }else{
            stripPipeline=nil
            prepareLegacyIfNeeded()
            guard legacyPipelineStorage != nil else{throw NSError(domain:"OMPMistMetal",code:2)}
        }
    }
    private static let commonShader="""
    #include <metal_stdlib>
    using namespace metal;
    float4 mistOver(float4 dst,float3 rgb,float alpha){
        return float4(rgb*alpha,alpha)+dst*(1.0-alpha);
    }
    """

    private static let shader="""
    #include <metal_stdlib>
    using namespace metal;
    struct MistVertex { float4 position [[position]]; float2 uv; };
    vertex MistVertex mistVertex(uint i [[vertex_id]]) {
        float2 uv=float2(float((i << 1) & 2),float(i & 2));
        MistVertex v;
        v.position=float4(uv*float2(2.0,-2.0)+float2(-1.0,1.0),0.0,1.0);
        v.uv=uv;
        return v;
    }
    // Each thread computes one x-position shared by the five layers.
    // This replaces 405 CPU curve samples, without repeating the work per pixel.
    kernel void mistGeometry(constant float *levels [[buffer(0)]],
                             constant float4 &parameters [[buffer(1)]],
                             device float *heights [[buffer(2)]],
                             uint i [[thread_position_in_grid]]) {
        if(i>=81u)return;
        const float pi=3.14159265358979323846f;
        float x=float(i)/80.0f;
        float p=x*63.0f;
        uint left=min(uint(p),63u);
        uint right=min(left+1u,63u);
        float value=mix(levels[left],levels[right],p-float(left));
        float weighted=value*0.48f+parameters.x*0.22f+parameters.y*0.30f;
        float energy=min(1.0f,pow(max(0.0f,weighted),0.72f)*1.35f)*(0.48f+0.52f*sin(pi*x));
        for(uint layer=0u;layer<5u;layer++){
            float k=float(layer);
            float a=sin(pi*x*(3.2f+k*0.53f)+parameters.z*0.9f+k*1.37f);
            float b=sin(pi*x*7.0f-parameters.z*0.55f+k*0.7f);
            float motion=a*0.68f+b*0.32f;
            float y=0.89f-energy*(0.54f+0.38f*motion)-k*0.025f;
            heights[layer*81u+i]=clamp(y,0.025f,0.94f);
        }
    }
    float4 mistOver(float4 dst,float3 rgb,float alpha){
        return float4(rgb*alpha,alpha)+dst*(1.0-alpha);
    }
    fragment float4 mistFragment(MistVertex in [[stage_in]],
        constant float *heights [[buffer(0)]],
        constant float2 &size [[buffer(1)]]) {
        float2 uv=clamp(in.uv,0.0,1.0);
        float x=uv.x*80.0;
        uint left=min(uint(x),79u);
        float fraction=x-float(left);
        // Match Canvas's cubic x controls (0,.5,.5,1) and y controls (a,a,b,b).
        float t=fraction;
        for(uint k=0;k<4;k++){
            float bx=1.5*t-1.5*t*t+t*t*t;
            float slope=1.5-3.0*t+3.0*t*t;
            t=clamp(t-(bx-fraction)/slope,0.0,1.0);
        }
        float blend=t*t*(3.0-2.0*t);
        // Both cubic derivatives and the viewport scale are common to all
        // five curves. Compute their factor once per fragment.
        float slopeFactor=6.0*t*(1.0-t)*80.0/(1.5-3.0*t+3.0*t*t)*size.y/max(1.0,size.x);
        float fillOpacity=1.0-uv.y;
        const float4 colors[5]={
            float4(0.22,0.39,1.0,0.33),
            float4(0.19,0.81,1.0,0.46),
            float4(0.36,0.81,0.68,0.52),
            float4(0.19,0.81,1.0,0.34),
            float4(0.22,0.39,1.0,0.23)
        };
        float4 result=float4(0.0);
        for(int layer=4;layer>=0;layer--){
            uint offset=uint(layer)*81u+left;
            float a=heights[offset],b=heights[offset+1u];
            float y=mix(a,b,blend);
            float slope=(b-a)*slopeFactor;
            float distance=(uv.y-y)*size.y*rsqrt(1.0+slope*slope);
            float aa=max(0.001,0.5*fwidth(distance));
            float fill=smoothstep(-aa,aa,distance);
            float line=1.0-smoothstep(0.5-aa,0.5+aa,abs(distance));
            float4 c=colors[layer];
            // Consecutive source-over operations with identical RGB can
            // be composed into one alpha: line + fill * (1 - line).
            float fillAlpha=c.a*fillOpacity*fill;
            float lineAlpha=c.a*0.9*line;
            float alpha=lineAlpha+fillAlpha*(1.0-lineAlpha);
            result=mistOver(result,c.rgb,alpha);
        }
        // Same symmetric alpha stops as OMPSpectrumView.edgeMask(24).
        // Apply to premultiplied RGBA after all five layers are composited.
        // This removes a separate SwiftUI mask around both native Metal hosts.
        float edge=min(uv.x,1.0-uv.x);
        float fade=1.0;
        if(edge<0.02) fade=mix(0.0,0.16,edge/0.02);
        else if(edge<0.045) fade=mix(0.16,0.60,(edge-0.02)/0.025);
        else if(edge<0.085) fade=mix(0.60,1.0,(edge-0.045)/0.04);
        return result*fade;
    }
    """
    private static let stripShader="""

    // One quad per cubic interval. Vertex processing evaluates the identical
    // envelope at both endpoints; flat varyings carry them to the fragment.
    // This removes the separate compute encoder and geometry-buffer dependency.
    struct MistStripVertex {
        float4 position [[position]];
        float2 uv;
        uint segment [[flat]];
        float4 leftHeights [[flat]];
        float4 rightHeights [[flat]];
        float2 last [[flat]];
    };
    float mistStripEnergy(constant float *levels,float4 parameters,uint i){
        const float pi=3.14159265358979323846f;
        float x=float(i)/80.0f;
        float p=x*63.0f;
        uint left=min(uint(p),63u);
        uint right=min(left+1u,63u);
        float value=mix(levels[left],levels[right],p-float(left));
        float weighted=value*0.48f+parameters.x*0.22f+parameters.y*0.30f;
        return min(1.0f,pow(max(0.0f,weighted),0.72f)*1.35f)*(0.48f+0.52f*sin(pi*x));
    }
    float mistStripHeight(float energy,float4 parameters,uint i,uint layer){
        const float pi=3.14159265358979323846f;
        float x=float(i)/80.0f;
        float k=float(layer);
        float a=sin(pi*x*(3.2f+k*0.53f)+parameters.z*0.9f+k*1.37f);
        float b=sin(pi*x*7.0f-parameters.z*0.55f+k*0.7f);
        float motion=a*0.68f+b*0.32f;
        float y=0.89f-energy*(0.54f+0.38f*motion)-k*0.025f;
        return clamp(y,0.025f,0.94f);
    }
    // One four-vertex triangle strip per instance. Both triangles retain
    // the original winding, diagonal and flat per-segment curve varyings.
    vertex MistStripVertex mistStripVertex(uint corner [[vertex_id]],
        uint segment [[instance_id]],
        constant float *levels [[buffer(0)]],
        constant float4 &parameters [[buffer(1)]]){
        float2 uv=float2(float(segment+(corner & 1u))/80.0f,float(corner >> 1u));
        MistStripVertex v;
        v.position=float4(uv*float2(2.0,-2.0)+float2(-1.0,1.0),0.0,1.0);
        v.uv=uv;v.segment=segment;
        // All five curves use the same energy at either endpoint.
        float leftEnergy=mistStripEnergy(levels,parameters,segment);
        float rightEnergy=mistStripEnergy(levels,parameters,segment+1u);
        for(uint k=0u;k<4u;k++){
            v.leftHeights[k]=mistStripHeight(leftEnergy,parameters,segment,k);
            v.rightHeights[k]=mistStripHeight(rightEnergy,parameters,segment+1u,k);
        }
        v.last=float2(mistStripHeight(leftEnergy,parameters,segment,4u),mistStripHeight(rightEnergy,parameters,segment+1u,4u));
        return v;
    }

    fragment float4 mistStripFragment(MistStripVertex in [[stage_in]],
        constant float2 &size [[buffer(1)]]) {
        float2 uv=clamp(in.uv,0.0,1.0);
        float x=uv.x*80.0;
        float fraction=clamp(x-float(in.segment),0.0,1.0);
        // Match Canvas's cubic x controls (0,.5,.5,1) and y controls (a,a,b,b).
        float t=fraction;
        for(uint k=0;k<4;k++){
            float bx=1.5*t-1.5*t*t+t*t*t;
            float slope=1.5-3.0*t+3.0*t*t;
            t=clamp(t-(bx-fraction)/slope,0.0,1.0);
        }
        float blend=t*t*(3.0-2.0*t);
        // Both cubic derivatives and the viewport scale are common to all
        // five curves. Compute their factor once per fragment.
        float slopeFactor=6.0*t*(1.0-t)*80.0/(1.5-3.0*t+3.0*t*t)*size.y/max(1.0,size.x);
        float fillOpacity=1.0-uv.y;
        const float4 colors[5]={
            float4(0.22,0.39,1.0,0.33),
            float4(0.19,0.81,1.0,0.46),
            float4(0.36,0.81,0.68,0.52),
            float4(0.19,0.81,1.0,0.34),
            float4(0.22,0.39,1.0,0.23)
        };
        float4 result=float4(0.0);
        for(int layer=4;layer>=0;layer--){
            float a=layer==4 ? in.last.x:in.leftHeights[layer];
            float b=layer==4 ? in.last.y:in.rightHeights[layer];
            float y=mix(a,b,blend);
            float slope=(b-a)*slopeFactor;
            float distance=(uv.y-y)*size.y*rsqrt(1.0+slope*slope);
            float aa=max(0.001,0.5*fwidth(distance));
            float fill=smoothstep(-aa,aa,distance);
            float line=1.0-smoothstep(0.5-aa,0.5+aa,abs(distance));
            float4 c=colors[layer];
            // Consecutive source-over operations with identical RGB can
            // be composed into one alpha: line + fill * (1 - line).
            float fillAlpha=c.a*fillOpacity*fill;
            float lineAlpha=c.a*0.9*line;
            float alpha=lineAlpha+fillAlpha*(1.0-lineAlpha);
            result=mistOver(result,c.rgb,alpha);
        }
        // Same symmetric alpha stops as OMPSpectrumView.edgeMask(24).
        // Apply to premultiplied RGBA after all five layers are composited.
        // This removes a separate SwiftUI mask around both native Metal hosts.
        float edge=min(uv.x,1.0-uv.x);
        float fade=1.0;
        if(edge<0.02) fade=mix(0.0,0.16,edge/0.02);
        else if(edge<0.045) fade=mix(0.16,0.60,(edge-0.02)/0.025);
        else if(edge<0.085) fade=mix(0.60,1.0,(edge-0.045)/0.04);
        return result*fade;
    }
    """
    private static let barShader="""
    struct OMPBarVertex {
        float4 position [[position]];
        float2 localPx;
        float2 halfSize [[flat]];
        float radius [[flat]];
    };
    struct OMPBarParams {
        float2 size;
        float style;
        float count;
    };
    vertex OMPBarVertex ompBarVertex(uint corner [[vertex_id]],
                                     uint instance [[instance_id]],
                                     constant float *levels [[buffer(0)]],
                                     constant OMPBarParams &params [[buffer(1)]]) {
        OMPBarVertex out;
        float n=max(2.0f,params.count);
        float w=max(1.0f,params.size.x),h=max(1.0f,params.size.y);
        float dx=w/n,bw=dx*0.6f;
        float level=max(0.0f,levels[min(instance,63u)]);
        float bh=max(1.0f,level*h*0.88f);
        float x=dx*float(instance)+dx*0.2f;
        float y=params.style>1.5f ? (h*0.5f-bh*0.5f):(h-bh);
        float rad=params.style<0.5f ? 0.0f:min(bw*0.5f,3.0f);
        float pad=1.0f;
        float2 origin=float2(x,y);
        float2 extent=float2(bw,bh);
        float2 cornerUV=float2(float(corner & 1u),float((corner >> 1u) & 1u));
        float2 posPx=origin-pad+cornerUV*(extent+pad*2.0f);
        float2 ndc=float2((posPx.x/w)*2.0f-1.0f,1.0f-(posPx.y/h)*2.0f);
        out.position=float4(ndc,0.0f,1.0f);
        out.localPx=posPx-(origin+extent*0.5f);
        out.halfSize=extent*0.5f;
        out.radius=rad;
        return out;
    }
    fragment float4 ompBarFragment(OMPBarVertex in [[stage_in]]) {
        float2 halfBox=max(in.halfSize,float2(0.0001f));
        float rad=min(in.radius,min(halfBox.x,halfBox.y));
        float dist;
        if(rad>0.0f){
            float2 q=abs(in.localPx)-(halfBox-rad);
            dist=length(max(q,0.0f))+min(max(q.x,q.y),0.0f)-rad;
        }else{
            float2 q=abs(in.localPx)-halfBox;
            dist=length(max(q,0.0f))+min(max(q.x,q.y),0.0f);
        }
        float aa=max(0.5f,0.75f*fwidth(dist));
        float cov=1.0f-smoothstep(-aa,aa,dist);
        return float4(0.78f,0.78f,0.78f,0.78f)*cov;
    }
    """
}

@available(macOS 14.0,*)
private struct OMPMistMetalView:NSViewRepresentable{
    let store:OMPSpectrumFrameStore
    let refreshRate:Int
    let resources:OMPMistMetalResources
    final class Host:MTKView{
        var moved:(()->Void)?
        override var isOpaque:Bool{false}
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();moved?()}
    }
    final class Coordinator:NSObject,MTKViewDelegate{
        let resources:OMPMistMetalResources
        var store:OMPSpectrumFrameStore
        var requestedRate:Int
        weak var host:Host?
        var link:CADisplayLink?
        private var appliedRate=0
        private let inFlight=DispatchSemaphore(value:2)
        // The renderer is called only on the main run loop. For the direct
        // display path, reclaim slots from terminal GPU command-buffer status
        // instead of dispatching a completion closure and signaling semaphores
        // for every frame. Keep the old synchronization path for A/B testing.
        private let pollCompletedFrames = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyCompletionHandlers")
        private var pendingCommands:[MTLCommandBuffer?]=[nil,nil]
        private var nextCommandSlot=0
        private let legacyEagerSlotPolling=UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyEagerSlotPolling")
        private func availableCommandSlot()->Int?{
            if legacyEagerSlotPolling{
                var available:Int?
                for i in pendingCommands.indices{
                    if let pending=pendingCommands[i]{
                        let status=pending.status
                        guard status == .completed || status == .error else{continue}
                        pendingCommands[i]=nil
                    }
                    if available==nil{available=i}
                }
                return available
            }
            // Prefer the next uniform slot, and inspect the other only if
            // the preferred command is still in flight. Round-robin keeps
            // reclamation bounded without querying both GPU statuses on
            // every display tick. Never reuse a nonterminal command slot.
            for offset in 0..<pendingCommands.count{
                let i=(nextCommandSlot+offset)%pendingCommands.count
                if let pending=pendingCommands[i]{
                    let status=pending.status
                    guard status == .completed || status == .error else{continue}
                    pendingCommands[i]=nil
                }
                nextCommandSlot=(i+1)%pendingCommands.count
                return i
            }
            return nil
        }
        private let geometryBuffer:MTLBuffer?
        // Independent shared uniform slots. Each GPU completion releases only
        // its own slot; callback ordering cannot cause premature reuse.
        private final class UniformSlot{
            let buffer:MTLBuffer
            let available=DispatchSemaphore(value:1)
            // These values describe only this slot's last uploaded bytes.
            // A slot is never modified while its command is in flight.
            var levelsRevision:UInt64?
            var lastSize:SIMD2<Float>?
            init(_ buffer:MTLBuffer){self.buffer=buffer}
        }
        private let uniformSlots:[UniformSlot]
        private let useSharedUniforms = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyUniforms")
        // Main-run-loop renderer; reuse its upload storage across display ticks.
        private var uploadLevels=[Float](repeating:0,count:64)
        private var uploadRevision:UInt64=0
        private let reuseUniformBytes = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyUniformUploads")
        // At the end of the 65 ms interpolation the amplitude uniforms are
        // identical until the next analysis frame. Phase still advances on
        // every display tick, including while amplitudes are settled.
        private var settledStart:Double?
        private var settledStore:ObjectIdentifier?
        private var settledSum=0.0
        private var settledMean:Float=0,settledBass:Float=0
        private let useSettledCache = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyFramePreparation")
        private let useStripGeometry = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyGeometry")
        init(_ parent:OMPMistMetalView){
            resources=parent.resources;store=parent.store;requestedRate=parent.refreshRate
            geometryBuffer=parent.resources.device.makeBuffer(length:405*MemoryLayout<Float>.stride,options:.storageModePrivate)
            // 256-byte-aligned offsets support Metal constant-buffer bindings.
            uniformSlots=(0..<2).compactMap{_ in
                parent.resources.device.makeBuffer(length:768,options:.storageModeShared).map{UniformSlot($0)}
            }
        }
        @objc func tick(_ sender:CADisplayLink){
            guard let host,let window=host.window,!NSApp.isHidden,!window.isMiniaturized,
                  window.occlusionState.contains(.visible) else{return}
            host.draw()
        }
        func refresh(){
            guard let host,host.window != nil else{stop();return}
            if link==nil{link=host.displayLink(target:self,selector:#selector(tick(_:)));appliedRate=0}
            guard let link,appliedRate != requestedRate else{return}
            let maximum=Float(max(1,min(120,requestedRate)))
            link.preferredFrameRateRange=CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            if appliedRate==0{link.add(to:.main,forMode:.common)}
            appliedRate=requestedRate
        }
        func stop(){link?.invalidate();link=nil;appliedRate=0}
        func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
        func draw(in view:MTKView){
            _ = render(size:view.bounds.size,direct:false){
                guard let pass=view.currentRenderPassDescriptor,let drawable=view.currentDrawable else{return nil}
                return (pass,drawable)
            }
        }
        // Both display paths share precisely the same spectrum geometry and shader.
        func render(size:CGSize,direct:Bool,acquire:()->(MTLRenderPassDescriptor,CAMetalDrawable)?)->Bool{
            guard size.width>0,size.height>0 else{return false}
            let polling=direct && pollCompletedFrames
            let commandSlot:Int?
            if polling{
                guard let slot=availableCommandSlot() else{return false}
                commandSlot=slot
            }else{
                guard inFlight.wait(timeout:.now()) == .success else{return false}
                commandSlot=nil
            }
            var committed=false
            var uniformSlot:UniformSlot?
            defer{if !committed && !polling{uniformSlot?.available.signal();inFlight.signal()}}
            guard let (pass,drawable)=acquire(),let command=resources.queue.makeCommandBuffer() else{return false}
            let now=CFAbsoluteTimeGetCurrent()
            let frames=store.frames
            let phase=now.truncatingRemainder(dividingBy:600)*0.55
            // Same Double interpolation and Float conversion as values(at:).
            // Fuse interpolation, scaling and reductions without temporary arrays.
            var sum=0.0
            var mean:Float=0,bass:Float=0
            let valid=frames.from.count==64 && frames.target.count==64
            if valid{
                let t=min(1,max(0,(now-frames.start)/0.065))
                let identity=ObjectIdentifier(store)
                if useSettledCache,t==1,settledStart==frames.start,settledStore==identity{
                    sum=settledSum;mean=settledMean;bass=settledBass
                }else{
                    settledStart=nil
                    uploadRevision &+= 1
                    let eased=t*t*(3-2*t)
                    frames.from.withUnsafeBufferPointer{fromBuf in
                        frames.target.withUnsafeBufferPointer{targetBuf in
                            uploadLevels.withUnsafeMutableBufferPointer{outBuf in
                                guard let f=fromBuf.baseAddress,let g=targetBuf.baseAddress,let o=outBuf.baseAddress else{return}
                                for i in 0..<64{
                                    let value=f[i]+(g[i]-f[i])*eased
                                    sum+=value
                                    let level=Float(value*0.82)
                                    o[i]=level
                                    mean+=level
                                    if i<12{bass+=level}
                                }
                            }
                        }
                    }
                    if useSettledCache,t==1{
                        settledStart=frames.start;settledStore=identity
                        settledSum=sum;settledMean=mean;settledBass=bass
                    }
                }
            }else{settledStart=nil}
            let active=valid && sum/64.0>0.004
            // The new pipeline preserves full drawable resolution and display
            // cadence. Opt out independently for visual/performance comparison.
            let strip = active && useStripGeometry ? resources.stripPipeline:nil
            if strip != nil,useSharedUniforms{
                if let commandSlot{
                    // A slot is reusable only after its GPU command terminates.
                    // If allocation was incomplete, use the existing setBytes fallback.
                    if uniformSlots.indices.contains(commandSlot){uniformSlot=uniformSlots[commandSlot]}
                }else{
                    for candidate in uniformSlots{
                        if candidate.available.wait(timeout:.now()) == .success{
                            uniformSlot=candidate;break
                        }
                    }
                }
                if let slot=uniformSlot{
                    let destination=slot.buffer.contents()
                    // Reuse identical settled amplitudes and viewport bytes
                    // in each available slot. Phase is still written on every
                    // rendered frame, with the original interpolation math.
                    if !reuseUniformBytes || slot.levelsRevision != uploadRevision{
                        uploadLevels.withUnsafeBufferPointer{buffer in
                            if let base=buffer.baseAddress{
                                destination.copyMemory(from:UnsafeRawPointer(base),byteCount:64*MemoryLayout<Float>.stride)
                            }
                        }
                        slot.levelsRevision=uploadRevision
                    }
                    destination.advanced(by:256).storeBytes(of:SIMD4<Float>(mean/64,bass/12,Float(phase),0),as:SIMD4<Float>.self)
                    let dimensions=SIMD2<Float>(Float(size.width),Float(size.height))
                    if !reuseUniformBytes || slot.lastSize != dimensions{
                        destination.advanced(by:512).storeBytes(of:dimensions,as:SIMD2<Float>.self)
                        slot.lastSize=dimensions
                    }
                }
            }
            var gpuGeometry=false
            if active,strip==nil,let kernel=resources.geometryPipeline,let geometryBuffer,
               let compute=command.makeComputeCommandEncoder(){
                var parameters=SIMD4<Float>(mean/64,bass/12,Float(phase),0)
                compute.setComputePipelineState(kernel)
                uploadLevels.withUnsafeBufferPointer{buffer in
                    if let base=buffer.baseAddress{
                        compute.setBytes(base,length:buffer.count*MemoryLayout<Float>.stride,index:0)
                    }
                }
                compute.setBytes(&parameters,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
                compute.setBuffer(geometryBuffer,offset:0,index:2)
                let width=min(64,kernel.maxTotalThreadsPerThreadgroup)
                compute.dispatchThreadgroups(MTLSize(width:(81+width-1)/width,height:1,depth:1),
                    threadsPerThreadgroup:MTLSize(width:width,height:1,depth:1))
                compute.endEncoding()
                gpuGeometry=true
            }
            guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return false}
            if active{
                var size=SIMD2<Float>(Float(size.width),Float(size.height))
                if let strip{
                    encoder.setRenderPipelineState(strip)
                    if let slot=uniformSlot{
                        encoder.setVertexBuffer(slot.buffer,offset:0,index:0)
                        encoder.setVertexBuffer(slot.buffer,offset:256,index:1)
                    }else{
                        var parameters=SIMD4<Float>(mean/64,bass/12,Float(phase),0)
                        uploadLevels.withUnsafeBufferPointer{buffer in
                            if let base=buffer.baseAddress{
                                encoder.setVertexBytes(base,length:buffer.count*MemoryLayout<Float>.stride,index:0)
                            }
                        }
                        encoder.setVertexBytes(&parameters,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
                    }
                }else if let fallbackPipeline=resources.pipeline{
                    encoder.setRenderPipelineState(fallbackPipeline)
                }else{
                    encoder.endEncoding();return false
                }
                if strip != nil{
                    // Geometry is carried in the per-interval vertex varyings.
                }else if gpuGeometry,let geometryBuffer{
                    encoder.setFragmentBuffer(geometryBuffer,offset:0,index:0)
                }else{
                    // Retain the known CPU geometry path if compute is unavailable.
                    let levels=frames.values(at:now).map{$0*0.82}
                    let profile=OMPPremiumSpectrum.energyProfile(levels,80)
                    var heights=[Float]();heights.reserveCapacity(405)
                    for layer in 0..<5{
                        let points=OMPPremiumSpectrum.points(CGSize(width:1,height:1),levels,phase,layer,80,1,profile:profile)
                        heights.append(contentsOf:points.map{Float($0.y)})
                    }
                    heights.withUnsafeBufferPointer{buffer in
                        if let base=buffer.baseAddress{
                            encoder.setFragmentBytes(base,length:buffer.count*MemoryLayout<Float>.stride,index:0)
                        }
                    }
                }
                if let slot=uniformSlot{
                    encoder.setFragmentBuffer(slot.buffer,offset:512,index:1)
                }else{
                    encoder.setFragmentBytes(&size,length:MemoryLayout<SIMD2<Float>>.stride,index:1)
                }
                if strip != nil{
                    encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:80)
                }else{
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
                }
            }
            encoder.endEncoding()
            if !direct{command.present(drawable)}
            if let commandSlot{
                pendingCommands[commandSlot]=command
            }else{
                let semaphore=inFlight
                let completedSlot=uniformSlot?.available
                command.addCompletedHandler{_ in completedSlot?.signal();semaphore.signal()}
            }
            committed=true;command.commit()
            // CAMetalDisplayLink supplies the drawable before the callback.
            // Commit rendering before requesting its presentation.
            if direct{drawable.present()}
            OMPSpectrumBenchmarkCounters.submitted(direct:direct)
            return true
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->Host{
        let view=Host(frame:.zero,device:resources.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor=MTLClearColorMake(0,0,0,0)
        view.layer?.isOpaque=false
        view.layer?.backgroundColor=NSColor.clear.cgColor
        view.isPaused=true;view.enableSetNeedsDisplay=false
        let c=context.coordinator
        c.host=view;view.delegate=c
        view.moved={[weak c] in c?.refresh()}
        return view
    }
    func updateNSView(_ view:Host,context:Context){
        let c=context.coordinator
        c.store=store;c.requestedRate=refreshRate;c.refresh()
    }
    static func dismantleNSView(_ view:Host,coordinator:Coordinator){
        coordinator.stop();view.moved=nil;view.delegate=nil
    }
}

// Use the drawable provided by Core Animation, rather than synchronously
// acquiring one from MTKView on the UI thread. Keep the legacy path above
// available for startup failure or an explicit user-defaults opt-out.
@available(macOS 14.0,*)
private struct OMPMistDirectMetalView:NSViewRepresentable{
    let store:OMPSpectrumFrameStore
    let refreshRate:Int
    let resources:OMPMistMetalResources
    let fallback:()->Void
    final class Host:NSView{
        let metal=CAMetalLayer()
        var changed:(()->Void)?
        init(device:MTLDevice){
            super.init(frame:.zero)
            metal.device=device;metal.pixelFormat = .bgra8Unorm
            metal.isOpaque=false;metal.backgroundColor=NSColor.clear.cgColor
            metal.framebufferOnly=true
            layer=metal;wantsLayer=true
        }
        required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
        override var isOpaque:Bool{false}
        private var hadInvalidGeometry=false
        override func layout(){
            super.layout()
            // An unchanged layout cannot alter the drawable configuration.
            // Visibility/window lifecycle notifications still refresh the
            // coordinator, and updateNSView still applies preference changes.
            if syncSize(){changed?()}
        }
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();syncSize();changed?()}
        override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();syncSize();changed?()}
        @discardableResult func syncSize()->Bool{
            let phase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectSyncSize",phase)}
            // Preserve the notification for empty bounds and invalid pixels.
            // Recovery to the old drawable size must notify as well: the
            // coordinator may have cached zero bounds while it was hidden.
            guard bounds.width>0,bounds.height>0 else{hadInvalidGeometry=true;return true}
            let pixels=convertToBacking(bounds).size
            guard pixels.width>=1,pixels.height>=1 else{hadInvalidGeometry=true;return true}
            let recovered=hadInvalidGeometry
            hadInvalidGeometry=false
            let scale=window?.backingScaleFactor ?? 1
            // Do not open a Core Animation transaction or refresh the display
            // coordinator on repeated valid layout with unchanged geometry.
            guard metal.frame != bounds || metal.contentsScale != scale || metal.drawableSize != pixels else{return recovered}
            CATransaction.begin();CATransaction.setDisableActions(true)
            if metal.frame != bounds{metal.frame=bounds}
            if metal.contentsScale != scale{metal.contentsScale=scale}
            if metal.drawableSize != pixels{metal.drawableSize=pixels}
            CATransaction.commit()
            return true
        }
    }
    final class Coordinator:NSObject,CAMetalDisplayLinkDelegate{
        let renderer:OMPMistMetalView.Coordinator
        weak var host:Host?
        var link:CAMetalDisplayLink?
        var requestedRate:Int
        var fallback:()->Void
        private var appliedRate=0
        private var submitted=false
        private var generation=UUID()
        private let renderPass:MTLRenderPassDescriptor={
            let pass=MTLRenderPassDescriptor()
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
            return pass
        }()
        init(_ parent:OMPMistDirectMetalView){
            renderer=OMPMistMetalView.Coordinator(OMPMistMetalView(store:parent.store,refreshRate:parent.refreshRate,resources:parent.resources))
            requestedRate=parent.refreshRate;fallback=parent.fallback
        }
        // Window visibility and logical drawable size change at lifecycle/layout
        // events, not at the display cadence. Avoid AppKit queries every frame.
        private weak var observedWindow:NSWindow?
        private var presentationVisible=false
        private var presentationSize=CGSize.zero
        private let legacyVisibilityPolling=UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyVisibilityPolling")
        private var visible:Bool{
            guard let host,let window=host.window else{return false}
            return !NSApp.isHidden && !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
        private func updatePresentation(){
            presentationVisible=visible
            presentationSize=host?.bounds.size ?? .zero
        }
        @objc private func presentationChanged(_ notification:Notification){
            updatePresentation()
        }
        private func observeWindow(_ window:NSWindow){
            guard observedWindow !== window else{return}
            let center=NotificationCenter.default
            center.removeObserver(self)
            observedWindow=window
            for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification,NSWindow.didResizeNotification]{
                center.addObserver(self,selector:#selector(presentationChanged(_:)),name:name,object:window)
            }
            for name in [NSApplication.didHideNotification,NSApplication.didUnhideNotification]{
                center.addObserver(self,selector:#selector(presentationChanged(_:)),name:name,object:NSApp)
            }
        }
        func refresh(){
            let phase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectRefresh",phase)}
            guard let host,let window=host.window else{stop();return}
            observeWindow(window)
            updatePresentation()
            guard host.bounds.width>0,host.bounds.height>0 else{return}
            if link==nil{
                let next=CAMetalDisplayLink(metalLayer:host.metal)
                next.delegate=self
                // Resume samples still show drawable acquisition/presentation
                // waits after the one-frame latency experiment. Restore the
                // original two-frame preference without changing frame rate.
                // Keep one-frame latency available as an independent A/B.
                let defaults=UserDefaults.standard
                let preferOneFrame=defaults.bool(forKey:"media.spectrum.mistPreferOneFrameLatency") &&
                    !defaults.bool(forKey:"media.spectrum.mistLegacyFrameLatency")
                next.preferredFrameLatency=preferOneFrame ? 1 : 2
                link=next;appliedRate=0;submitted=false
            }
            guard let link,appliedRate != requestedRate else{return}
            let maximum=Float(max(1,min(120,requestedRate)))
            link.preferredFrameRateRange=CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            if appliedRate==0{
                link.add(to:.main,forMode:.common)
                generation=UUID();checkStartup(generation)
            }
            appliedRate=requestedRate
        }
        private func checkStartup(_ token:UUID){
            DispatchQueue.main.asyncAfter(deadline:.now()+2){[weak self] in
                guard let self,self.generation==token,self.link != nil,!self.submitted else{return}
                if self.visible{self.stop();self.fallback()}
                else{self.checkStartup(token)}
            }
        }
        func stop(){
            link?.invalidate();link=nil;appliedRate=0;generation=UUID()
            NotificationCenter.default.removeObserver(self)
            observedWindow=nil;presentationVisible=false;presentationSize = .zero
        }
        func metalDisplayLink(_ link:CAMetalDisplayLink,needsUpdate update:CAMetalDisplayLink.Update){
            guard self.link === link else{return}
            // This display link is registered on the main run loop. Measure only
            // during an active action; keep drawable acquisition/render unchanged.
            let phase=OMPLibraryRegionPhases.clock()
            defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectCallback",phase)}
            OMPSpectrumBenchmarkCounters.callback()
            if legacyVisibilityPolling{updatePresentation()}
            guard presentationVisible,host != nil,presentationSize.width>0,presentationSize.height>0 else{return}
            let drawable=update.drawable
            let pass=renderPass
            pass.colorAttachments[0].texture=drawable.texture
            // The encoder retains its attachment; don't pin the previous
            // drawable in the reusable descriptor after encoding.
            defer{pass.colorAttachments[0].texture=nil}
            if renderer.render(size:presentationSize,direct:true,acquire:{(pass,drawable)}){submitted=true}
        }
    }
    func makeCoordinator()->Coordinator{
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectCoordinator",phase)}
        return Coordinator(self)
    }
    func makeNSView(context:Context)->Host{
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectMakeView",phase)}
        let view=Host(device:resources.device)
        let c=context.coordinator
        c.host=view;view.changed={[weak c] in c?.refresh()}
        return view
    }
    func updateNSView(_ view:Host,context:Context){
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:mistDirectUpdateView",phase)}
        let c=context.coordinator
        c.renderer.store=store;c.requestedRate=refreshRate;c.fallback=fallback
        view.syncSize();c.refresh()
    }
    static func dismantleNSView(_ view:Host,coordinator:Coordinator){
        coordinator.stop();view.changed=nil
    }
}

// Native display link follows the NSView's current screen (including ProMotion).
// The system may lower the actual callback rate for power or thermal reasons.
@available(macOS 14.0,*)
private final class OMPSpectrumDisplayClock:ObservableObject{
    @Published var time=Date().timeIntervalSinceReferenceDate
}
private func ompSpectrumBarPath(_ size:CGSize,levels:[Double],style:Int)->Path{
    ompSpectrumBarPath(size,count:levels.count,style:style){levels[$0]}
}
private func ompSpectrumBarPath(_ size:CGSize,count n:Int,style:Int,levelAt:(Int)->Double)->Path{
    let w=size.width,h=size.height
    guard w>0,h>0,n>1 else{return Path()}
    let dx=w/CGFloat(n),mid=h/2,bw=dx*0.6,radius=min(bw/2,3)
    let cornerSize=CGSize(width:radius,height:radius)
    var bars=Path()
    for i in 0..<n{
        let x=dx*CGFloat(i)+dx*0.2,bh=max(1,CGFloat(levelAt(i))*h*0.88)
        let r=CGRect(x:x,y:style==2 ? mid-bh/2:h-bh,width:bw,height:bh)
        if style==0{bars.addRect(r)}
        else{bars.addRoundedRect(in:r,cornerSize:cornerSize,style:.continuous)}
    }
    return bars
}
// The native bar renderer consumes interpolated values directly instead of
// allocating a temporary band array on every draw. Keep the original
// continuous corner geometry while appending directly to the aggregate Path.
private func ompSpectrumInterpolatedBarPath(_ size:CGSize,from:[Double],target:[Double],start:Double,time:Double,style:Int)->Path{
    let t=min(1,max(0,(time-start)/0.065))
    let eased=t*t*(3-2*t)
    return ompSpectrumBarPath(size,count:min(from.count,target.count),style:style){i in
        from[i]+(target[i]-from[i])*eased
    }
}
private struct OMPSpectrumBarRedrawState{
    private var settledRevision:UInt64?
    mutating func invalidate(){settledRevision=nil}
    func needsRedraw(revision:UInt64,settled:Bool)->Bool{
        !settled || settledRevision != revision
    }
    mutating func didDraw(revision:UInt64,settled:Bool,fullBounds:Bool){
        if settled && fullBounds{settledRevision=revision}
        else if !settled || settledRevision != revision{invalidate()}
    }
}

@available(macOS 14.0,*)
private struct OMPSpectrumNativeBars:NSViewRepresentable{
    let store:OMPSpectrumFrameStore
    let style:Int
    let refreshRate:Int
    final class Host:NSView{
        var store:OMPSpectrumFrameStore?
        var style=0
        var moved:(()->Void)?
        var wakeDisplayLink:(()->Void)?
        private var redrawState=OMPSpectrumBarRedrawState()
        private struct SettledPathKey:Equatable{
            let revision:UInt64
            let size:CGSize
            let style:Int
        }
        private var settledPath:(key:SettledPathKey,path:CGPath)?
        private static let barInk=CGColor(gray:1,alpha:0.78)
        override var isFlipped:Bool{true}
        override func hitTest(_ point:NSPoint)->NSView?{nil}
        func invalidateBars(){settledPath=nil;redrawState.invalidate();needsDisplay=true;wakeDisplayLink?()}
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow();invalidateBars();moved?()
        }
        override func setFrameSize(_ newSize:NSSize){
            let changed=frame.size != newSize
            super.setFrameSize(newSize)
            if changed{invalidateBars()}
        }
        func requestDisplay(at time:Double)->Bool{
            guard let store else{return false}
            // Keep every display tick and every interpolated frame. Once the
            // exact target has been drawn, another raster of the same data
            // and geometry is unnecessary until a new analysis revision.
            let settled=(time-store.frames.start)/0.065>=1
            guard redrawState.needsRedraw(revision:store.revision,settled:settled) else{return false}
            needsDisplay=true;return true
        }
        override func draw(_ dirtyRect:NSRect){
            guard let ctx=NSGraphicsContext.current?.cgContext,let store else{return}
            let drawStart=OMPSpectrumBenchmarkCounters.nativeBarTimingStart()
            ctx.clear(dirtyRect)
            let time=CFAbsoluteTimeGetCurrent()
            let frame=store.frames
            let settled=(time-frame.start)/0.065>=1
            let key=SettledPathKey(revision:store.revision,size:bounds.size,style:style)
            let path:CGPath
            // AppKit may redraw a damaged region even after the display link
            // has stopped requesting this settled revision. Reuse its exact
            // geometry, never an interpolating frame or another size/style.
            if settled,let cached=settledPath,cached.key==key{
                path=cached.path
                OMPSpectrumBenchmarkCounters.nativeBarPathHit()
            }else{
                let start=OMPSpectrumBenchmarkCounters.nativeBarTimingStart()
                path=ompSpectrumInterpolatedBarPath(key.size,from:frame.from,target:frame.target,start:frame.start,time:time,style:style).cgPath
                OMPSpectrumBenchmarkCounters.nativeBarPathBuilt(start)
                settledPath=settled ? (key:key,path:path):nil
            }
            let fillStart=OMPSpectrumBenchmarkCounters.nativeBarTimingStart()
            ctx.addPath(path)
            ctx.setFillColor(Self.barInk)
            ctx.fillPath()
            OMPSpectrumBenchmarkCounters.nativeBarFilled(fillStart)
            redrawState.didDraw(revision:key.revision,settled:settled,fullBounds:dirtyRect.contains(bounds))
            OMPSpectrumBenchmarkCounters.nativeBarDraw(drawStart)
        }
    }
    final class Coordinator:NSObject{
        weak var host:Host?
        private weak var boundStore:OMPSpectrumFrameStore?
        private var revisionSubscription:AnyCancellable?
        private static let continuousLink=UserDefaults.standard.bool(forKey:"media.spectrum.legacyContinuousNativeBarLink")
        var requestedRate=60
        var appliedRate=0
        var link:CADisplayLink?
        func wake(){if link?.isPaused==true{link?.isPaused=false}}
        @objc func tick(_ sender:CADisplayLink){
            guard let host else{return}
            OMPSpectrumBenchmarkCounters.nativeBarCallback()
            // Only sleep after the exact target has already been fully drawn.
            // A new analysis revision or geometry invalidation wakes the link.
            if !host.requestDisplay(at:CFAbsoluteTimeGetCurrent()),!Self.continuousLink{sender.isPaused=true}
        }
        func refresh(){
            guard let host,host.window != nil,let store=host.store else{stop();return}
            if boundStore !== store{
                revisionSubscription?.cancel();boundStore=store
                revisionSubscription=store.nativeBarRevisionChanges.sink{[weak self] _ in self?.wake()}
                wake()
            }
            if link==nil{
                link=host.displayLink(target:self,selector:#selector(tick(_:)))
                appliedRate=0
            }
            guard let link else{return}
            if appliedRate != requestedRate{
                let maximum=Float(max(1,min(120,requestedRate)))
                link.preferredFrameRateRange=CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
                if appliedRate==0{link.add(to:.main,forMode:.common)}
                appliedRate=requestedRate
            }
        }
        func stop(){
            revisionSubscription?.cancel();revisionSubscription=nil;boundStore=nil
            link?.invalidate();link=nil;appliedRate=0
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->Host{
        let view=Host(frame:.zero)
        view.wantsLayer=true
        view.layerContentsRedrawPolicy = .onSetNeedsDisplay
        let c=context.coordinator
        c.host=view;c.requestedRate=refreshRate
        view.store=store;view.style=style
        view.moved={[weak c] in c?.refresh()}
        view.wakeDisplayLink={[weak c] in c?.wake()}
        return view
    }
    func updateNSView(_ view:Host,context:Context){
        // A parent update with identical configuration must not request
        // another rasterization on top of the existing display-link cadence.
        let changed=view.store !== store || view.style != style
        view.store=store;view.style=style
        if changed{view.invalidateBars()}
        let c=context.coordinator
        c.requestedRate=refreshRate;c.refresh()
    }
    static func dismantleNSView(_ view:Host,coordinator:Coordinator){
        view.moved=nil;view.wakeDisplayLink=nil;coordinator.stop();view.store=nil
    }
}

@available(macOS 14.0,*)
private struct OMPBarShaderParams{
    var size:SIMD2<Float>
    var style:Float
    var count:Float
}
private struct OMPBarSettledSubmissionGate{
    struct Key:Equatable{
        let store:ObjectIdentifier
        let revision:UInt64
        let style:Int
        let size:CGSize
    }
    private var last:Key?
    func shouldSkip(_ key:Key?,renderEveryTick:Bool)->Bool{
        guard !renderEveryTick,let key else{return false}
        return last==key
    }
    func shouldPause(_ key:Key?,renderEveryTick:Bool,continuousLink:Bool,commandsCompleted:Bool)->Bool{
        guard !continuousLink,commandsCompleted else{return false}
        return shouldSkip(key,renderEveryTick:renderEveryTick)
    }
    func shouldPauseAfterSubmitting(_ key:Key?,renderEveryTick:Bool,continuousLink:Bool,otherCommandsCompleted:Bool)->Bool{
        key != nil && !renderEveryTick && !continuousLink && otherCommandsCompleted
    }
    mutating func didSubmit(_ key:Key?){last=key}
    mutating func invalidate(){last=nil}
}
@available(macOS 14.0,*)
private struct OMPBarDirectMetalView:NSViewRepresentable{
    let store:OMPSpectrumFrameStore
    let style:Int
    let refreshRate:Int
    let resources:OMPMistMetalResources
    let fallback:()->Void
    final class Host:NSView{
        let metal=CAMetalLayer()
        var changed:(()->Void)?
        init(device:MTLDevice){
            super.init(frame:.zero)
            metal.device=device;metal.pixelFormat = .bgra8Unorm
            metal.isOpaque=false;metal.backgroundColor=NSColor.clear.cgColor
            metal.framebufferOnly=true
            layer=metal;wantsLayer=true
        }
        required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
        override var isOpaque:Bool{false}
        override func hitTest(_ point:NSPoint)->NSView?{nil}
        private var hadInvalidGeometry=false
        override func layout(){
            super.layout()
            if syncSize(){changed?()}
        }
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();syncSize();changed?()}
        override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();syncSize();changed?()}
        @discardableResult func syncSize()->Bool{
            guard bounds.width>0,bounds.height>0 else{hadInvalidGeometry=true;return true}
            let pixels=convertToBacking(bounds).size
            guard pixels.width>=1,pixels.height>=1 else{hadInvalidGeometry=true;return true}
            let recovered=hadInvalidGeometry
            hadInvalidGeometry=false
            let scale=window?.backingScaleFactor ?? 1
            guard metal.frame != bounds || metal.contentsScale != scale || metal.drawableSize != pixels else{return recovered}
            CATransaction.begin();CATransaction.setDisableActions(true)
            if metal.frame != bounds{metal.frame=bounds}
            if metal.contentsScale != scale{metal.contentsScale=scale}
            if metal.drawableSize != pixels{metal.drawableSize=pixels}
            CATransaction.commit()
            return true
        }
    }
    final class Coordinator:NSObject,CAMetalDisplayLinkDelegate{
        private final class UniformSlot{
            let buffer:MTLBuffer
            let available=DispatchSemaphore(value:1)
            var levelsRevision:UInt64?
            init(_ buffer:MTLBuffer){self.buffer=buffer}
        }
        let resources:OMPMistMetalResources
        // The bar pipeline is prepared once and never replaced. Capture it for
        // this coordinator rather than taking barLock on each display callback.
        private let preparedBarPipeline:MTLRenderPipelineState?
        var store:OMPSpectrumFrameStore
        var style:Int
        var requestedRate:Int
        var fallback:()->Void
        weak var host:Host?
        var link:CAMetalDisplayLink?
        private var appliedRate=0
        private var submitted=false
        private var generation=UUID()
        private let inFlight=DispatchSemaphore(value:2)
        private let pollCompletedFrames = !UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyCompletionHandlers")
        private var pendingCommands:[MTLCommandBuffer?]=[nil,nil]
        private var nextCommandSlot=0
        private let uniformSlots:[UniformSlot]
        private var uploadLevels=[Float](repeating:0,count:64)
        private var uploadRevision:UInt64=0
        private var settledRevision:UInt64?
        private var settledStore:ObjectIdentifier?
        private var submissionGate=OMPBarSettledSubmissionGate()
        private let renderEveryTick=UserDefaults.standard.bool(forKey:"media.spectrumBarMetalRenderEveryTick")
        private let continuousSettledLink=UserDefaults.standard.bool(forKey:"media.spectrumBarMetalContinuousLink")
        // Retain the previous next-callback pause policy for controlled A/B.
        private let legacySettledWake=UserDefaults.standard.bool(forKey:"media.spectrumBarMetalLegacySettledWake")
        private weak var boundStore:OMPSpectrumFrameStore?
        private var revisionSubscription:AnyCancellable?
        private func wakeSettledLink(){if link?.isPaused==true{link?.isPaused=false}}
        func invalidateSettledSubmission(){submissionGate.invalidate();wakeSettledLink()}
        private weak var observedWindow:NSWindow?
        private var presentationVisible=false
        private var presentationSize=CGSize.zero
        private let legacyVisibilityPolling=UserDefaults.standard.bool(forKey:"media.spectrum.mistLegacyVisibilityPolling")
        private let renderPass:MTLRenderPassDescriptor={
            let pass=MTLRenderPassDescriptor()
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
            return pass
        }()
        init(_ parent:OMPBarDirectMetalView){
            resources=parent.resources;store=parent.store;style=parent.style
            preparedBarPipeline=parent.resources.barPipeline
            requestedRate=parent.refreshRate;fallback=parent.fallback
            uniformSlots=(0..<2).compactMap{_ in
                parent.resources.device.makeBuffer(length:512,options:.storageModeShared).map{UniformSlot($0)}
            }
        }
        // Reclaim terminal successful commands once per callback. An error must
        // reach the fallback, never be reclaimed as a free uniform slot.
        private func reclaimCompletedCommands()->Bool{
            for i in pendingCommands.indices{
                guard let pending=pendingCommands[i] else{continue}
                switch pending.status{
                case .completed:pendingCommands[i]=nil
                case .error:return false
                default:break
                }
            }
            return true
        }
        private func availableCommandSlot()->Int?{
            for offset in 0..<pendingCommands.count{
                let i=(nextCommandSlot+offset)%pendingCommands.count
                guard pendingCommands[i]==nil else{continue}
                nextCommandSlot=(i+1)%pendingCommands.count
                return i
            }
            return nil
        }
        private var visible:Bool{
            guard let host,let window=host.window else{return false}
            return !NSApp.isHidden && !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
        private func updatePresentation(){
            let nextVisible=visible
            let nextSize=host?.bounds.size ?? .zero
            if presentationVisible != nextVisible || presentationSize != nextSize{
                invalidateSettledSubmission()
            }
            presentationVisible=nextVisible
            presentationSize=nextSize
        }
        @objc private func presentationChanged(_ notification:Notification){
            invalidateSettledSubmission()
            updatePresentation()
        }
        private func observeWindow(_ window:NSWindow){
            guard observedWindow !== window else{return}
            invalidateSettledSubmission()
            let center=NotificationCenter.default
            center.removeObserver(self)
            observedWindow=window
            for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification,NSWindow.didResizeNotification]{
                center.addObserver(self,selector:#selector(presentationChanged(_:)),name:name,object:window)
            }
            for name in [NSApplication.didHideNotification,NSApplication.didUnhideNotification]{
                center.addObserver(self,selector:#selector(presentationChanged(_:)),name:name,object:NSApp)
            }
        }
        func refresh(){
            guard let host,let window=host.window else{stop();return}
            observeWindow(window)
            updatePresentation()
            if boundStore !== store{
                revisionSubscription?.cancel();boundStore=store
                revisionSubscription=store.nativeBarRevisionChanges.sink{[weak self] _ in self?.wakeSettledLink()}
                invalidateSettledSubmission()
            }
            guard host.bounds.width>0,host.bounds.height>0 else{return}
            if link==nil{
                let next=CAMetalDisplayLink(metalLayer:host.metal)
                next.delegate=self
                let defaults=UserDefaults.standard
                let preferOneFrame=defaults.bool(forKey:"media.spectrum.mistPreferOneFrameLatency") &&
                    !defaults.bool(forKey:"media.spectrum.mistLegacyFrameLatency")
                next.preferredFrameLatency=preferOneFrame ? 1 : 2
                invalidateSettledSubmission()
                link=next;appliedRate=0;submitted=false
            }
            guard let link,appliedRate != requestedRate else{return}
            let maximum=Float(max(1,min(120,requestedRate)))
            link.preferredFrameRateRange=CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            if appliedRate==0{
                link.add(to:.main,forMode:.common)
                generation=UUID();checkStartup(generation)
            }
            appliedRate=requestedRate
        }
        private func checkStartup(_ token:UUID){
            DispatchQueue.main.asyncAfter(deadline:.now()+2){[weak self] in
                guard let self,self.generation==token,self.link != nil,!self.submitted else{return}
                if self.visible{self.stop();self.fallback()}
                else{self.checkStartup(token)}
            }
        }
        func stop(){
            revisionSubscription?.cancel();revisionSubscription=nil;boundStore=nil
            submissionGate.invalidate()
            link?.invalidate();link=nil;appliedRate=0;generation=UUID()
            NotificationCenter.default.removeObserver(self)
            observedWindow=nil;presentationVisible=false;presentationSize = .zero
        }
        func metalDisplayLink(_ link:CAMetalDisplayLink,needsUpdate update:CAMetalDisplayLink.Update){
            guard self.link === link else{return}
            OMPSpectrumBenchmarkCounters.callback()
            if legacyVisibilityPolling{updatePresentation()}
            guard presentationVisible,host != nil,presentationSize.width>0,presentationSize.height>0 else{return}
            guard reclaimCompletedCommands() else{stop();fallback();return}
            if render(size:presentationSize,update:update){submitted=true}
        }
        private func render(size:CGSize,update:CAMetalDisplayLink.Update)->Bool{
            let now=CFAbsoluteTimeGetCurrent()
            let frames=store.frames
            let rev=store.revision
            let valid=frames.from.count==64 && frames.target.count==64
            guard valid else{return false}
            let t=min(1,max(0,(now-frames.start)/0.065))
            let identity=ObjectIdentifier(store)
            // Keep the display-link cadence and every interpolated frame. Only
            // omit a duplicate, already-submitted, fully settled bar image.
            // The time-independent bar shader has no per-frame phase input.
            let key:OMPBarSettledSubmissionGate.Key?=t==1 ?
                .init(store:identity,revision:rev,style:style,size:size):nil
            let everyTick=renderEveryTick || !pollCompletedFrames
            if submissionGate.shouldSkip(key,renderEveryTick:everyTick){
                OMPSpectrumBenchmarkCounters.barMetalSettledSkip()
                // The same settled image has already been submitted. Keep the
                // link awake until every command completes successfully so an
                // asynchronous Metal error still reaches the fallback check.
                if submissionGate.shouldPause(key,renderEveryTick:everyTick,
                    continuousLink:continuousSettledLink || legacyVisibilityPolling,
                    commandsCompleted:pendingCommands.allSatisfy{$0 == nil}){
                    link?.isPaused=true
                }
                return false
            }
            guard let pipeline=preparedBarPipeline else{return false}
            let polling=pollCompletedFrames
            let commandSlot:Int?
            if polling{
                guard let slot=availableCommandSlot() else{return false}
                commandSlot=slot
            }else{
                guard inFlight.wait(timeout:.now()) == .success else{return false}
                commandSlot=nil
            }
            var committed=false
            var uniformSlot:UniformSlot?
            defer{if !committed && !polling{uniformSlot?.available.signal();inFlight.signal()}}
            let drawable=update.drawable
            guard let command=resources.queue.makeCommandBuffer() else{return false}
            if valid{
                if !(t==1 && settledRevision==rev && settledStore==identity){
                    settledRevision=nil
                    uploadRevision &+= 1
                    let eased=t*t*(3-2*t)
                    frames.from.withUnsafeBufferPointer{fromBuf in
                        frames.target.withUnsafeBufferPointer{targetBuf in
                            uploadLevels.withUnsafeMutableBufferPointer{outBuf in
                                guard let f=fromBuf.baseAddress,let g=targetBuf.baseAddress,let o=outBuf.baseAddress else{return}
                                for i in 0..<64{o[i]=Float(f[i]+(g[i]-f[i])*eased)}
                            }
                        }
                    }
                    if t==1{settledRevision=rev;settledStore=identity}
                }
            }else{
                settledRevision=nil
            }
            if valid{
                if let commandSlot,uniformSlots.indices.contains(commandSlot){uniformSlot=uniformSlots[commandSlot]}
                else if !polling{
                    for candidate in uniformSlots{
                        if candidate.available.wait(timeout:.now()) == .success{uniformSlot=candidate;break}
                    }
                }
            }
            let pass=renderPass
            pass.colorAttachments[0].texture=drawable.texture
            defer{pass.colorAttachments[0].texture=nil}
            guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return false}
            if valid{
                var params=OMPBarShaderParams(size:SIMD2<Float>(Float(size.width),Float(size.height)),style:Float(style),count:64)
                encoder.setRenderPipelineState(pipeline)
                if let slot=uniformSlot{
                    let destination=slot.buffer.contents()
                    if slot.levelsRevision != uploadRevision{
                        uploadLevels.withUnsafeBufferPointer{buffer in
                            if let base=buffer.baseAddress{
                                destination.copyMemory(from:UnsafeRawPointer(base),byteCount:64*MemoryLayout<Float>.stride)
                            }
                        }
                        slot.levelsRevision=uploadRevision
                    }
                    destination.advanced(by:256).storeBytes(of:params,as:OMPBarShaderParams.self)
                    encoder.setVertexBuffer(slot.buffer,offset:0,index:0)
                    encoder.setVertexBuffer(slot.buffer,offset:256,index:1)
                }else{
                    uploadLevels.withUnsafeBufferPointer{buffer in
                        if let base=buffer.baseAddress{
                            encoder.setVertexBytes(base,length:buffer.count*MemoryLayout<Float>.stride,index:0)
                        }
                    }
                    encoder.setVertexBytes(&params,length:MemoryLayout<OMPBarShaderParams>.stride,index:1)
                }
                encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:64)
            }
            encoder.endEncoding()
            // The settled target has no time-dependent shader input. When older
            // commands are drained, pause after presenting this final frame rather
            // than requesting another drawable just to discover the duplicate.
            // The final command's error must still reach fallback while paused.
            let pauseAfterSubmit=polling && submissionGate.shouldPauseAfterSubmitting(key,
                renderEveryTick:everyTick,
                continuousLink:continuousSettledLink || legacyVisibilityPolling || legacySettledWake,
                otherCommandsCompleted:pendingCommands.allSatisfy{$0 == nil})
            if let commandSlot{
                pendingCommands[commandSlot]=command
                if pauseAfterSubmit{
                    let token=generation
                    command.addCompletedHandler{[weak self] completed in
                        guard completed.status == .error else{return}
                        DispatchQueue.main.async{[weak self] in
                            guard let self,self.generation==token,self.link != nil else{return}
                            self.stop();self.fallback()
                        }
                    }
                }
            }else{
                let semaphore=inFlight
                let completedSlot=uniformSlot?.available
                command.addCompletedHandler{_ in completedSlot?.signal();semaphore.signal()}
            }
            committed=true;command.commit()
            drawable.present()
            submissionGate.didSubmit(key)
            if pauseAfterSubmit{link?.isPaused=true}
            // GPU submission is not a CoreGraphics draw or proof of displayed FPS.
            OMPSpectrumBenchmarkCounters.submitted(direct:true)
            return true
        }
    }
    func makeCoordinator()->Coordinator{
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:barMetalCoordinator",phase)}
        return Coordinator(self)
    }
    func makeNSView(context:Context)->Host{
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:barMetalMakeView",phase)}
        let view=Host(device:resources.device)
        let c=context.coordinator
        c.host=view;view.changed={[weak c] in c?.invalidateSettledSubmission();c?.refresh()}
        return view
    }
    func updateNSView(_ view:Host,context:Context){
        let phase=OMPLibraryRegionPhases.clock()
        defer{OMPLibraryRegionPhases.recordSince("spectrum:barMetalUpdateView",phase)}
        let c=context.coordinator
        let configurationChanged=c.store !== store || c.style != style || c.requestedRate != refreshRate
        c.store=store;c.style=style;c.requestedRate=refreshRate;c.fallback=fallback
        if configurationChanged{c.invalidateSettledSubmission()}
        if view.syncSize(){c.invalidateSettledSubmission()}
        c.refresh()
    }
    static func dismantleNSView(_ view:Host,coordinator:Coordinator){
        coordinator.stop();view.changed=nil
    }
}

@available(macOS 14.0,*)
private struct OMPSpectrumDisplayCanvas:View{
    let store:OMPSpectrumFrameStore
    let style:Int
    let recordRim:Bool
    let refreshRate:Int
    @StateObject private var clock=OMPSpectrumDisplayClock()
    var body:some View{
        Canvas{ctx,size in
            let time=clock.time
            OMPSpectrumView.draw(ctx,size,levels:store.frames.values(at:time),style:style,recordRim:recordRim,phase:time.truncatingRemainder(dividingBy:600))
        }.background(OMPSpectrumDisplayBridge(clock:clock,refreshRate:refreshRate).allowsHitTesting(false))
    }
}
@available(macOS 14.0,*)
private struct OMPSpectrumDisplayBridge:NSViewRepresentable{
    let clock:OMPSpectrumDisplayClock
    let refreshRate:Int
    final class Host:NSView{
        var moved:(()->Void)?
        override func viewDidMoveToWindow(){
            super.viewDidMoveToWindow()
            moved?()
        }
    }
    final class Coordinator:NSObject{
        weak var host:Host?
        weak var clock:OMPSpectrumDisplayClock?
        var requestedRate=60
        var appliedRate=0
        var link:CADisplayLink?
        @objc func tick(_ sender:CADisplayLink){
            clock?.time=CFAbsoluteTimeGetCurrent()
        }
        func refresh(){
            guard let host,host.window != nil else{stop();return}
            if link==nil{
                let newLink=host.displayLink(target:self,selector:#selector(tick(_:)))
                link=newLink
                appliedRate=0
            }
            guard let link else{return}
            if appliedRate != requestedRate{
                let maximum=Float(max(1,min(120,requestedRate)))
                let minimum=min(60,maximum)
                link.preferredFrameRateRange=CAFrameRateRange(minimum:minimum,maximum:maximum,preferred:maximum)
                if appliedRate==0{link.add(to:.main,forMode:.common)}
                appliedRate=requestedRate
            }
        }
        func stop(){link?.invalidate();link=nil;appliedRate=0}
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->Host{
        let view=Host(frame:.zero)
        let c=context.coordinator
        c.host=view;c.clock=clock;c.requestedRate=refreshRate
        view.moved={[weak c] in c?.refresh()}
        return view
    }
    func updateNSView(_ view:Host,context:Context){
        let c=context.coordinator
        c.clock=clock;c.requestedRate=refreshRate;c.refresh()
    }
    static func dismantleNSView(_ view:Host,coordinator:Coordinator){
        view.moved=nil;coordinator.stop()
    }
}

// A spectrum tile must accept the first click even when the transient
// AppKit popover has not yet become key. Keep the native control's identity
// stable while playback clock updates redraw its SwiftUI preview.
// NSViewRepresentable's internal protocol witnesses expose this NSView type.
final class OMPSpectrumFirstClickButton:NSButton{
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func hitTest(_ point:NSPoint)->NSView?{
        guard !isHiddenOrHasHiddenAncestor,alphaValue>0.01,let superview else{return nil}
        let local=convert(point,from:superview)
        let targetRect=window != nil ? bounds.intersection(visibleRect):bounds
        return isMousePoint(local,in:targetRect) ? self:nil
    }
}
struct OMPSpectrumTileHitTarget:NSViewRepresentable{
    let label:String
    let selected:Bool
    let select:()->Void
    final class Coordinator:NSObject{
        var select:()->Void
        init(select:@escaping ()->Void){self.select=select}
        @objc func clicked(_ sender:NSButton){select()}
    }
    func makeCoordinator()->Coordinator{Coordinator(select:select)}
    func makeNSView(context:Context)->OMPSpectrumFirstClickButton{
        let button=OMPSpectrumFirstClickButton(frame:.zero)
        button.title=""
        button.isBordered=false
        button.isTransparent=true
        button.setButtonType(.momentaryPushIn)
        button.target=context.coordinator
        button.action=#selector(Coordinator.clicked(_:))
        button.sendAction(on:.leftMouseUp)
        button.setAccessibilityLabel(label)
        button.setAccessibilityValue(selected ? 1:0)
        return button
    }
    func updateNSView(_ button:OMPSpectrumFirstClickButton,context:Context){
        context.coordinator.select=select
        button.setAccessibilityLabel(label)
        button.setAccessibilityValue(selected ? 1:0)
    }
}
struct OMPSpectrumPreview:View{
    let style:Int
    static let levels:[Double]=(0..<64).map{i in
        let x=Double(i)
        let envelope=0.28+0.72*pow(sin(Double.pi*x/63),1.5)
        return envelope*(0.42+0.58*abs(sin(x*0.73)))
    }
    var body:some View{
        Canvas{ctx,size in OMPSpectrumView.draw(ctx,size,levels:Self.levels,style:style)}
            .mask{OMPSpectrumView.edgeMask(style)}
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}


// Draw all seven presets with the same native Canvas for the preview and live
// renderer. Phase only changes the shape of a nonzero PCM-driven envelope.
private enum OMPPremiumSpectrum{
    static let cyan=Color(red:0.19,green:0.81,blue:1)
    static let blue=Color(red:0.22,green:0.39,blue:1)
    static let violet=Color(red:0.70,green:0.27,blue:1)
    static let pink=Color(red:1,green:0.22,blue:0.59)
    static let amber=Color(red:1,green:0.65,blue:0.19)
    static let mint=Color(red:0.36,green:0.81,blue:0.68)
    static let green=Color(red:0.64,green:0.94,blue:0.25)
    static func level(_ levels:[Double],_ x:Double)->Double{
        let p=max(0,min(1,x))*Double(levels.count-1)
        let i=Int(p),j=min(levels.count-1,i+1),f=p-Double(i)
        return levels[i]+(levels[j]-levels[i])*f
    }
    static func curve(_ points:[CGPoint])->Path{
        var p=Path()
        guard let first=points.first else{return p}
        p.move(to:first)
        for i in 1..<points.count{
            let a=points[i-1],b=points[i],m=(a.x+b.x)/2
            p.addCurve(to:b,control1:CGPoint(x:m,y:a.y),control2:CGPoint(x:m,y:b.y))
        }
        return p
    }
    static func polygon(_ points:[CGPoint],base:CGFloat)->Path{
        var p=curve(points)
        if let last=points.last,let first=points.first{
            p.addLine(to:CGPoint(x:last.x,y:base));p.addLine(to:CGPoint(x:first.x,y:base));p.closeSubpath()
        }
        return p
    }
    static func shade(_ colors:[Color],_ size:CGSize)->GraphicsContext.Shading{
        .linearGradient(Gradient(colors:colors),startPoint:.zero,endPoint:CGPoint(x:size.width,y:size.height*0.28))
    }
    static func glow(_ ctx:GraphicsContext,_ path:Path,_ paint:GraphicsContext.Shading,_ width:CGFloat){
        var soft=ctx
        soft.addFilter(.blur(radius:5.5))
        soft.stroke(path,with:paint,lineWidth:width*3.5)
        ctx.stroke(path,with:paint,style:StrokeStyle(lineWidth:width,lineCap:.round,lineJoin:.round))
    }
    // The energy envelope is independent of the animated layer and phase.
    // Share it across layered presets rather than repeating interpolation/pow.
    static func energyProfile(_ levels:[Double],_ count:Int)->[Double]{
        let mean=levels.reduce(0,+)/Double(levels.count)
        let bass=levels.prefix(12).reduce(0,+)/Double(min(12,levels.count))
        return (0...count).map{i in
            let x=Double(i)/Double(count)
            let value=level(levels,x)
            let edge=0.48+0.52*sin(Double.pi*x)
            let weighted=value*0.48+mean*0.22+bass*0.30
            let shaped=pow(max(0.0,weighted),0.72)*1.35
            return min(1.0,shaped)*edge
        }
    }
    static func points(_ size:CGSize,_ levels:[Double],_ phase:Double,_ layer:Int,_ count:Int=96,_ mode:Int=0,profile:[Double]?=nil)->[CGPoint]{
        let energyValues=profile ?? energyProfile(levels,count)
        let h=Double(size.height)
        let w=Double(size.width)
        let k=Double(layer)
        var result=[CGPoint]()
        result.reserveCapacity(count+1)
        for i in 0...count {
            let x:Double=Double(i)/Double(count)
            let angle:Double=Double.pi*x
            let frequency:Double=3.2+k*0.53
            let phaseA:Double=phase*0.9+k*1.37
            let phaseB:Double = -phase*0.55+k*0.7
            let waveA:Double=sin(angle*frequency+phaseA)
            let waveB:Double=sin(angle*7.0+phaseB)
            let energy:Double=energyValues[i]
            let motion:Double=waveA*0.68+waveB*0.32
            let y:Double
            if mode==1{
                let lift:Double=h*energy*(0.54+0.38*motion)
                y=h*0.89-lift-k*h*0.025
            }else{
                let lift:Double=h*energy*motion*(0.66-k*0.035)
                y=h*(0.50+k*0.025)-lift
            }
            let boundedY:Double=max(h*0.025,min(h*0.94,y))
            result.append(CGPoint(x:w*x,y:boundedY))
        }
        return result
    }
    static func draw(_ ctx:GraphicsContext,_ size:CGSize,levels:[Double],style:Int,phase:Double){
        guard size.width>0,size.height>0,levels.count>1 else{return}
        let energy=levels.reduce(0,+)/Double(levels.count)
        // Keep the visualizer quiet when PCM is silent, including pause.
        guard energy>0.004 else{return}
        let levels=levels.map{$0*0.82}
        switch style{
        case 20:liquid(ctx,size,levels,phase)
        case 21:crystal(ctx,size,levels)
        case 22:ribbon(ctx,size,levels,phase,mintMode:false)
        case 23:stars(ctx,size,levels,phase)
        case 24:mist(ctx,size,levels,phase)
        case 25:ribbon(ctx,size,levels,phase,mintMode:true)
        case 26:bars(ctx,size,levels)
        default:break
        }
    }
    static func liquid(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double],_ phase:Double){
        let palette=[violet,cyan,mint,green,amber,pink,violet]
        let base=size.height*0.88
        let profile=energyProfile(levels,112)
        for layer in (0..<4).reversed(){
            let pts=points(size,levels,phase,layer,112,1,profile:profile)
            let surface=polygon(pts,base:base)
            let alpha=0.11+Double(3-layer)*0.055
            var halo=ctx
            halo.addFilter(.blur(radius:8))
            halo.fill(surface,with:shade(palette.map{$0.opacity(alpha*0.50)},size))
            ctx.drawLayer{layerContext in
                var paint=layerContext
                paint.fill(surface,with:shade(palette.map{$0.opacity(alpha)},size))
                paint.blendMode = .destinationIn
                let mask=Path(CGRect(origin:.zero,size:size))
                let fade=Gradient(stops:[.init(color:.white,location:0),.init(color:.white,location:0.62),.init(color:.clear,location:0.97)])
                paint.fill(mask,with:.linearGradient(fade,startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
            }
            let edge=curve(pts)
            glow(ctx,edge,shade(palette,size),layer==0 ? 2.3:1.0)
            if layer==0{
                var mesh=Path()
                for j in 1...16{
                    let fraction=CGFloat(j)/17
                    let line=pts.map{pt in CGPoint(x:pt.x,y:pt.y+(base-pt.y)*fraction)}
                    mesh.addPath(curve(line))
                }
                ctx.stroke(mesh,with:shade(palette.map{$0.opacity(0.20)},size),lineWidth:0.55)
                var reflected=ctx
                reflected.translateBy(x:0,y:base*1.35)
                reflected.scaleBy(x:1,y:-0.35)
                reflected.addFilter(.blur(radius:5))
                reflected.fill(surface,with:shade(palette.map{$0.opacity(0.25)},size))
            }
        }
    }
    static func crystal(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double]){
        let count=48,base=size.height*0.82,dx=size.width/CGFloat(count)
        let colors=[cyan,blue,violet,pink,amber,pink,violet,cyan]
        var outline=Path()
        for i in 0...count{
            let x=Double(i)/Double(count)
            let value=min(1,pow(level(levels,x),0.72)*1.35)
            let y=base-CGFloat(value)*size.height*0.77
            let p=CGPoint(x:CGFloat(i)*dx,y:y)
            if i==0{outline.move(to:p)}else{outline.addLine(to:p)}
            if i<count{
                let next=min(1,pow(level(levels,Double(i+1)/Double(count)),0.72)*1.35)
                let q=CGPoint(x:CGFloat(i+1)*dx,y:base-CGFloat(next)*size.height*0.77)
                let c=colors[min(colors.count-1,i*colors.count/count)]
                let foot=CGPoint(x:p.x+dx*0.56,y:base)
                var face=Path();face.move(to:p);face.addLine(to:q);face.addLine(to:foot);face.closeSubpath()
                let paint=GraphicsContext.Shading.linearGradient(Gradient(colors:[c.opacity(0.95),c.opacity(0.14)]),startPoint:p,endPoint:foot)
                ctx.fill(face,with:paint)
                ctx.stroke(face,with:.color(c.opacity(0.85)),lineWidth:0.8)
                var side=Path();side.move(to:p);side.addLine(to:foot);side.addLine(to:CGPoint(x:p.x,y:base));side.closeSubpath()
                ctx.fill(side,with:.color(c.opacity(0.18)))
            }
        }
        glow(ctx,outline,shade(colors,size),2.0)
        var reflected=ctx
        reflected.translateBy(x:0,y:base*1.22);reflected.scaleBy(x:1,y:-0.22)
        reflected.addFilter(.blur(radius:5))
        reflected.stroke(outline,with:shade(colors.map{$0.opacity(0.45)},size),lineWidth:4)
    }
    static func ribbon(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double],_ phase:Double,mintMode:Bool){
        let palette=mintMode ? [Color.white,mint,Color.white,mint]:[blue,cyan,violet,pink,amber,cyan]
        let bass=levels.prefix(12).reduce(0,+)/Double(min(12,levels.count))
        let profile=energyProfile(levels,112)
        for layer in 0..<3{
            let main=points(size,levels,phase,layer,112,profile:profile)
            let spread=size.height*CGFloat(0.09+bass*0.16)
            var mesh=Path()
            var upper:[CGPoint]=[],lower:[CGPoint]=[]
            for (i,point) in main.enumerated(){
                let t=Double(i)/112
                let weight=CGFloat(sin(Double.pi*t))
                upper.append(CGPoint(x:point.x,y:point.y-spread*weight))
                lower.append(CGPoint(x:point.x,y:point.y+spread*weight))
            }
            var surface=curve(upper)
            for pt in lower.reversed(){surface.addLine(to:pt)}
            surface.closeSubpath()
            ctx.fill(surface,with:shade(palette.map{$0.opacity(mintMode ? 0.12:0.22)},size))
            for j in 0..<24{
                let offset=CGFloat(j-12)/12*spread
                let strand=main.enumerated().map{entry -> CGPoint in
                    let weight=CGFloat(sin(Double.pi*Double(entry.offset)/112))
                    return CGPoint(x:entry.element.x,y:entry.element.y+offset*weight)
                }
                mesh.addPath(curve(strand))
            }
            ctx.stroke(mesh,with:shade(palette.map{$0.opacity(mintMode ? 0.32:0.46)},size),lineWidth:0.5)
            glow(ctx,curve(upper),shade(palette,size),mintMode ? 1:1.8)
            ctx.stroke(curve(lower),with:shade(palette.map{$0.opacity(0.55)},size),lineWidth:0.8)
        }
    }
    static func stars(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double],_ phase:Double){
        let palette=[blue,cyan,Color.white,cyan,blue]
        let profile=energyProfile(levels,100)
        for layer in 0..<6{
            let pts=points(size,levels,phase,layer,100,profile:profile)
            var dots=Path()
            for (i,p) in pts.enumerated(){
                let energy=level(levels,Double(i)/100)
                let r=CGFloat(0.55+energy*1.65)
                let box=CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)
                dots.addEllipse(in:box)
                if layer==0 && i%4==0{
                    let height=CGFloat(energy)*size.height*0.30
                    dots.addEllipse(in:CGRect(x:p.x-r/2,y:p.y-height,width:r,height:r))
                    var beam=Path();beam.move(to:p);beam.addLine(to:CGPoint(x:p.x,y:p.y-height))
                    ctx.stroke(beam,with:.color(cyan.opacity(energy*0.32)),lineWidth:0.7)
                }
            }
            var soft=ctx;soft.addFilter(.blur(radius:3));soft.fill(dots,with:shade(palette,size))
            ctx.fill(dots,with:shade(palette.map{$0.opacity(0.96-Double(layer)*0.13)},size))
        }
    }
    static func mist(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double],_ phase:Double){
        let colors=[blue.opacity(0.33),cyan.opacity(0.46),mint.opacity(0.52),cyan.opacity(0.34),blue.opacity(0.23)]
        let profile=energyProfile(levels,80)
        for layer in (0..<5).reversed(){
            let pts=points(size,levels,phase*0.55,layer,80,1,profile:profile)
            let edge=curve(pts)
            var path=edge
            if let first=pts.first,let last=pts.last{
                path.addLine(to:CGPoint(x:last.x,y:size.height))
                path.addLine(to:CGPoint(x:first.x,y:size.height))
                path.closeSubpath()
            }
            let c=colors[layer]
            let paint=GraphicsContext.Shading.linearGradient(Gradient(colors:[c,.clear]),startPoint:.zero,endPoint:CGPoint(x:0,y:size.height))
            ctx.fill(path,with:paint)
            ctx.stroke(edge,with:.color(c.opacity(0.9)),lineWidth:1)
        }
    }
    static func bars(_ ctx:GraphicsContext,_ size:CGSize,_ levels:[Double]){
        let count=levels.count,dx=size.width/CGFloat(count),base=size.height*0.76
        let bw=max(1,min(7,dx*0.46))
        var columns=Path(),reflection=Path()
        for i in 0..<count{
            let amplitude=min(1,pow(levels[i],0.72)*1.35)
            let height=max(bw,CGFloat(amplitude)*size.height*0.72)
            let x=CGFloat(i)*dx+(dx-bw)/2
            columns.addRoundedRect(in:CGRect(x:x,y:base-height,width:bw,height:height),cornerSize:CGSize(width:bw/2,height:bw/2))
            let rh=height*0.24
            reflection.addRoundedRect(in:CGRect(x:x,y:base+3,width:bw,height:rh),cornerSize:CGSize(width:bw/2,height:bw/2))
        }
        let paint=shade([Color.white,cyan,Color.white,blue,cyan],size)
        var soft=ctx;soft.addFilter(.blur(radius:8));soft.fill(columns,with:paint)
        ctx.fill(columns,with:paint)
        ctx.fill(reflection,with:.color(cyan.opacity(0.13)))
    }
}

