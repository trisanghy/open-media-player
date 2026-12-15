import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import ScreenCaptureKit
import AVFoundation

// Native capture entry points. The existing owner/consent checks in the bot
// remain authoritative; this entry point independently rechecks local consent.
enum NativeCaptureError: Error {
    case invalidArguments, permission, missingDisplay, image, recording, timeout, stopped
}

enum NativeCapture {
    static let fm = FileManager.default
    static var root: URL {
        fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ASO2",isDirectory:true).resolvingSymlinksInPath()
    }
    static func read(_ url:URL) -> [String:Any] {
        guard let data=try? Data(contentsOf:url),data.count<=300_000,
              let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {return [:]}
        return object
    }
    static func allowed(_ output:URL) -> Bool {
        let work=output.deletingLastPathComponent()
        let bot=work.deletingLastPathComponent()
        guard work.lastPathComponent.hasPrefix("aso2-media-"),bot.lastPathComponent.hasPrefix("bot-"),
              bot.deletingLastPathComponent().resolvingSymlinksInPath().path==root.path,
              work.resolvingSymlinksInPath().path==work.path,
              ["screen.png","screen.jpg","screen.mov"].contains(output.lastPathComponent),
              !fm.fileExists(atPath:bot.appendingPathComponent("update-pending").path),
              !fm.fileExists(atPath:bot.appendingPathComponent("stop-media").path),
              !fm.fileExists(atPath:output.path),
              CGPreflightScreenCaptureAccess() else {return false}
        let cfg=read(root.appendingPathComponent("settings.json"))
        return cfg["remote"] as? Bool == true && cfg["owner"] is NSNumber &&
            read(root.appendingPathComponent("media-consent.json"))["enabled"] as? Bool == true
    }
    static func dimensions(width:Int,height:Int,maxEdge:Int,even:Bool=false) -> (Int,Int) {
        guard width>0,height>0 else {return (0,0)}
        let scale=min(1,Double(maxEdge)/Double(max(width,height)))
        let w=max(2,Int(Double(width)*scale)),h=max(2,Int(Double(height)*scale))
        return even ? (w-w%2,h-h%2):(w,h)
    }
    static func encode(_ image:CGImage,jpeg:Bool,quality:Int) throws -> Data {
        let data=NSMutableData()
        let kind=(jpeg ? UTType.jpeg:UTType.png).identifier as CFString
        guard let dest=CGImageDestinationCreateWithData(data as CFMutableData,kind,1,nil) else {throw NativeCaptureError.image}
        let options: [CFString:Any] = jpeg ? [kCGImageDestinationLossyCompressionQuality:Double(quality)/100] : [:]
        CGImageDestinationAddImage(dest,image,options as CFDictionary)
        guard CGImageDestinationFinalize(dest),data.length>0,data.length<=45*1024*1024 else {throw NativeCaptureError.image}
        return data as Data
    }
    @available(macOS 14.0, *)
    static func configuration(maxEdge:Int,recording:Bool=false) async throws -> (SCContentFilter,SCStreamConfiguration) {
        let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        let id=CGMainDisplayID()
        guard let display=content.displays.first(where:{$0.displayID==id}) else {throw NativeCaptureError.missingDisplay}
        let size=dimensions(width:CGDisplayPixelsWide(id),height:CGDisplayPixelsHigh(id),maxEdge:maxEdge,even:recording)
        guard size.0>0,size.1>0 else {throw NativeCaptureError.missingDisplay}
        let config=SCStreamConfiguration()
        config.width=size.0;config.height=size.1
        config.showsCursor=true;config.capturesAudio=false
        config.minimumFrameInterval=CMTime(value:1,timescale:30)
        let filter=SCContentFilter(display:display,excludingWindows:[])
        return (filter,config)
    }
    @available(macOS 14.0, *)
    static func photo(_ output:URL,maxEdge:Int,quality:Int) async throws {
        guard allowed(output) else {throw NativeCaptureError.permission}
        let (filter,config)=try await configuration(maxEdge:maxEdge)
        let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        guard allowed(output) else {throw NativeCaptureError.stopped}
        let data=try encode(image,jpeg:output.pathExtension=="jpg",quality:quality)
        try data.write(to:output,options:.withoutOverwriting)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:output.path)
    }
    @available(macOS 15.0, *)
    final class RecorderDelegate:NSObject,SCRecordingOutputDelegate {
        private let lock=NSLock()
        private var started=false
        private var finished=false
        private var failed=false
        func recordingOutputDidStartRecording(_ recordingOutput:SCRecordingOutput) {lock.lock();started=true;lock.unlock()}
        func recordingOutputDidFinishRecording(_ recordingOutput:SCRecordingOutput) {lock.lock();finished=true;lock.unlock()}
        func recordingOutput(_ recordingOutput:SCRecordingOutput,didFailWithError error:Error) {lock.lock();failed=true;lock.unlock()}
        func snapshot() -> (Bool,Bool,Bool) {lock.lock();defer{lock.unlock()};return(started,finished,failed)}
    }
    @available(macOS 15.0, *)
    static func record(_ output:URL,seconds:Int) async throws {
        guard allowed(output) else {throw NativeCaptureError.permission}
        let (filter,config)=try await configuration(maxEdge:1920,recording:true)
        let delegate=RecorderDelegate()
        let stream=SCStream(filter:filter,configuration:config,delegate:nil)
        let rc=SCRecordingOutputConfiguration()
        rc.outputURL=output;rc.outputFileType = .mov;rc.videoCodecType = .h264
        let recorder=SCRecordingOutput(configuration:rc,delegate:delegate)
        try stream.addRecordingOutput(recorder)
        try await stream.startCapture()
        do {
            let startDeadline=ProcessInfo.processInfo.systemUptime+8
            while !delegate.snapshot().0 {
                if delegate.snapshot().2 || ProcessInfo.processInfo.systemUptime>startDeadline {throw NativeCaptureError.recording}
                try await Task.sleep(nanoseconds:100_000_000)
            }
            let deadline=ProcessInfo.processInfo.systemUptime+Double(seconds)
            while ProcessInfo.processInfo.systemUptime<deadline {
                let work=output.deletingLastPathComponent()
                let bot=work.deletingLastPathComponent()
                let settings=read(root.appendingPathComponent("settings.json"))
                guard settings["remote"] as? Bool == true,settings["owner"] is NSNumber,
                      read(root.appendingPathComponent("media-consent.json"))["enabled"] as? Bool == true,
                      !fm.fileExists(atPath:bot.appendingPathComponent("update-pending").path),
                      !fm.fileExists(atPath:bot.appendingPathComponent("stop-media").path),
                      CGPreflightScreenCaptureAccess(),!delegate.snapshot().2 else {throw NativeCaptureError.stopped}
                try await Task.sleep(nanoseconds:150_000_000)
            }
            try await stream.stopCapture()
            let finishDeadline=ProcessInfo.processInfo.systemUptime+8
            while !delegate.snapshot().1 {
                if delegate.snapshot().2 || ProcessInfo.processInfo.systemUptime>finishDeadline {throw NativeCaptureError.recording}
                try await Task.sleep(nanoseconds:100_000_000)
            }
            guard let size=(try fm.attributesOfItem(atPath:output.path)[.size]) as? NSNumber,
                  size.int64Value>0,size.int64Value<=45*1024*1024 else {throw NativeCaptureError.recording}
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:output.path)
        } catch {
            try? await stream.stopCapture()
            try? fm.removeItem(at:output)
            throw error
        }
    }
    static func run(_ args:[String]) async throws {
        guard let mode=args.first else {throw NativeCaptureError.invalidArguments}
        if mode=="--native-capture-selftest" {
            try selftest();return
        }
        if mode=="--native-photo",args.count==4,let edge=Int(args[2]),let q=Int(args[3]),
           (2...8192).contains(edge),(1...100).contains(q),#available(macOS 14.0,*) {
            try await photo(URL(fileURLWithPath:args[1]),maxEdge:edge,quality:q);return
        }
        if mode=="--native-record",args.count==3,let seconds=Int(args[2]),[5,15,30,60].contains(seconds),#available(macOS 15.0,*) {
            try await record(URL(fileURLWithPath:args[1]),seconds:seconds);return
        }
        throw NativeCaptureError.invalidArguments
    }
    static func selftest() throws {
        let s=dimensions(width:3024,height:1964,maxEdge:1280)
        guard s.0==1280,s.1==831,dimensions(width:100,height:50,maxEdge:1280).0==100,
              let ctx=CGContext(data:nil,width:64,height:48,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else {throw NativeCaptureError.image}
        ctx.setFillColor(red:0.5,green:0.2,blue:0.9,alpha:1);ctx.fill(CGRect(x:0,y:0,width:64,height:48))
        guard let image=ctx.makeImage() else {throw NativeCaptureError.image}
        for jpeg in [false,true] {
            let data=try encode(image,jpeg:jpeg,quality:65)
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let decoded=CGImageSourceCreateImageAtIndex(source,0,nil),
                  decoded.width==64,decoded.height==48 else {throw NativeCaptureError.image}
        }
        print("ASO2_NATIVE_IMAGEIO_ROUNDTRIP_PASS")
    }
}
