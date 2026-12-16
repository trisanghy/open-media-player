import CoreGraphics
import ImageIO
import Foundation
let url=URL(fileURLWithPath:CommandLine.arguments[1])
guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),let image=CGImageSourceCreateImageAtIndex(source,0,nil) else{exit(2)}
let w=100,h=100
var pixels=[UInt8](repeating:0,count:w*h*4)
let valid=pixels.withUnsafeMutableBytes{buf -> Bool in
    guard let ctx=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
}
guard valid else{exit(2)}
var colored=0,total=0
for y in 32..<66{for x in 47..<90{
    let i=(y*w+x)*4
    let r=Int(pixels[i]),g=Int(pixels[i+1]),b=Int(pixels[i+2])
    if max(r,g,b)>65 && max(r,g,b)-min(r,g,b)>25{colored+=1}
    total+=1
}}
print("Visible video color samples: \(colored)/\(total)")
// The generated testsrc2 clip has strongly colored regions throughout.
if Double(colored)/Double(total)<0.12{exit(1)}
