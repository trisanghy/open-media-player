import Foundation
import CoreGraphics
import ImageIO
import CoreImage

let w=4032, h=3024
let root=FileManager.default.temporaryDirectory.appendingPathComponent("omp-photo-bench-"+UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:root)}
guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{fatalError("fixture")}
for y in stride(from:0,to:h,by:12){
    for x in stride(from:0,to:w,by:12){
        let v=(x*73+y*113+(x*y)%997)%256
        ctx.setFillColor(red:CGFloat(v)/255,green:CGFloat((v*7+y)%256)/255,blue:CGFloat((v*11+x)%256)/255,alpha:1)
        ctx.fill(CGRect(x:x,y:y,width:12,height:12))
    }
}
guard let image=ctx.makeImage() else{fatalError("fixture")}
let ci=CIContext(options:[.cacheIntermediates:false])
for (ext,uti) in [("jpg","public.jpeg"),("heic","public.heic")]{
    let url=root.appendingPathComponent("synthetic."+ext)
    guard let dest=CGImageDestinationCreateWithURL(url as CFURL,uti as CFString,1,nil) else{print("SKIP "+ext+" encoder unavailable");continue}
    CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else{print("SKIP "+ext+" encode failed");continue}
    let size=(try? FileManager.default.attributesOfItem(atPath:url.path)[.size] as? NSNumber)?.intValue ?? 0
    print("fixture \(ext) \(w)x\(h) bytes=\(size)")
    for method in ["old-thumbnail","native-primary","subsample-2","coreimage-hardware"]{
        var times:[Double]=[]
        for _ in 0..<5{
            let start=ProcessInfo.processInfo.systemUptime
            var decoded:CGImage?
            if method=="coreimage-hardware"{
                if let input=CIImage(contentsOf:url,options:[.useHardwareAcceleration:true,.applyOrientationProperty:true]){
                    decoded=ci.createCGImage(input,from:input.extent)
                }
            }else if let src=CGImageSourceCreateWithURL(url as CFURL,nil){
                let index=ext=="heic" ? CGImageSourceGetPrimaryImageIndex(src):0
                if method=="native-primary"{
                    decoded=CGImageSourceCreateImageAtIndex(src,index,[kCGImageSourceShouldCache:true,kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
                }else{
                    var options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600,kCGImageSourceShouldCacheImmediately:true]
                    if method=="subsample-2"{options[kCGImageSourceSubsampleFactor]=2}
                    decoded=CGImageSourceCreateThumbnailAtIndex(src,index,options as CFDictionary)
                }
            }
            guard let decoded else{print("FAIL \(ext) \(method)");break}
            // Force a representative render so deferred decoding is not hidden.
            guard let sink=CGContext(data:nil,width:decoded.width,height:decoded.height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{fatalError("render")}
            sink.draw(decoded,in:CGRect(x:0,y:0,width:decoded.width,height:decoded.height))
            times.append((ProcessInfo.processInfo.systemUptime-start)*1000)
        }
        if !times.isEmpty{let sorted=times.sorted();print(String(format:"%@ %@ median=%.1fms min=%.1fms max=%.1fms",ext,method,sorted[sorted.count/2],sorted.first!,sorted.last!))}
    }
}
