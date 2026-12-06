import Foundation
import CoreGraphics
import ImageIO

// Examine actual window screenshot pixels, not a mock layout or a synthetic view.
let args=CommandLine.arguments
guard args.count==4,let src=CGImageSourceCreateWithURL(URL(fileURLWithPath:args[1]) as CFURL,nil),
      let image=CGImageSourceCreateImageAtIndex(src,0,nil),image.width>=300,image.height>=160 else{
    fputs("Invalid or undersized native window capture\n",stderr);exit(2)
}
// Preserve native text pixels; downscaling to 380x250 erases thin glyph strokes.
let w=image.width,h=image.height
var pixels=[UInt8](repeating:0,count:w*h*4)
let ok=pixels.withUnsafeMutableBytes{buf -> Bool in
    guard let context=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
    context.interpolationQuality = .high
    context.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
}
guard ok else{exit(2)}
func samples(_ x1:Double,_ x2:Double,_ y1:Double,_ y2:Double)->[Double]{
    var values:[Double]=[]
    for y in Int(y1*Double(h))..<Int(y2*Double(h)){
        for x in Int(x1*Double(w))..<Int(x2*Double(w)){
            let i=(y*w+x)*4
            if pixels[i+3]<220{continue}
            let v=(0.2126*Double(pixels[i])+0.7152*Double(pixels[i+1])+0.0722*Double(pixels[i+2]))/255
            values.append(v)
        }
    }
    return values
}
let all=samples(0.04,0.96,0.05,0.95)
guard !all.isEmpty,let lo=all.min(),let hi=all.max(),hi-lo>0.16 else{
    fputs("Blank or almost uniform screenshot\n",stderr);exit(1)
}
if args[3].hasPrefix("settings-"){
    // Broad interior regions cover unselected nav labels and page content.
    // They deliberately exclude the outline, selected icon, and outside shadow.
    let light=args[2]=="Light Minimal"
    // screencapture includes the parent window with its centered settings sheet.
    // Three independent label bands prevent a single selected accent from masking
    // invisible text in the remaining navigation. Thresholds verified on the
    // 45 native CI settings captures and the original white-on-white regression.
    for (name,v,minText) in [
        ("sidebar-top",samples(0.105,0.24,0.23,0.43),0.004),
        ("sidebar-middle",samples(0.105,0.24,0.43,0.63),0.004),
        ("sidebar-bottom",samples(0.105,0.24,0.63,0.84),0.004),
        ("content",samples(0.34,0.91,0.18,0.90),0.0015)]{
        let foreground=v.filter{light ? $0<0.29:$0>0.70}.count
        let background=v.filter{light ? $0>0.76:$0<0.40}.count
        let ratio=Double(foreground)/Double(max(1,v.count))
        let surface=Double(background)/Double(max(1,v.count))
        print("\(name): foreground=\(ratio), surface=\(surface)")
        if ratio<minText || surface<0.38{
            fputs("Settings contrast regression: \(name)\n",stderr);exit(1)
        }
    }
}
print("Window capture \(image.width)x\(image.height), luminance range \(lo)...\(hi)")
