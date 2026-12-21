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

// A directory watcher is required because the runner atomically replaces
// the request file. A watcher on the request inode would miss replacements.
// All callbacks only signal a bounded buffer; media/UI work stays on MainActor.
final class OMPBenchmarkWake {
    let events:AsyncStream<Void>
    private let source:DispatchSourceFileSystemObject
    private let fallback:DispatchSourceTimer
    private let continuation:AsyncStream<Void>.Continuation
    init?(directory:URL){
        let fd=open(directory.path,O_EVTONLY | O_CLOEXEC)
        guard fd>=0 else{return nil}
        let pair=AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        events=pair.stream;continuation=pair.continuation
        let queue=DispatchQueue(label:"org.openprojects.mediaplayer.benchmark.wake",qos:.utility)
        source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete,.revoke],queue:queue)
        fallback=DispatchSource.makeTimerSource(queue:queue)
        source.setEventHandler{_ = pair.continuation.yield(())}
        source.setCancelHandler{_ = close(fd)}
        fallback.schedule(deadline:.now()+1,repeating:1,leeway:.milliseconds(100))
        fallback.setEventHandler{_ = pair.continuation.yield(())}
        source.resume();fallback.resume()
    }
    func stop(){source.cancel();fallback.cancel();continuation.finish()}
}
// Local opt-in benchmark IPC. No listener, URL, token or remote commands.
// Only a launch argument plus an existing private temporary directory enables it.
enum OMPBenchmark{
    @MainActor private static var session:Task<Void,Never>?
    @MainActor static func start(_ operation:@escaping @MainActor () async -> Void){
        guard active,session==nil else{return}
        NSLog("OMP benchmark IPC session started")
        session=Task { @MainActor in
            await operation()
            session=nil
        }
    }
    static var active:Bool{
        guard let directory,FileManager.default.fileExists(atPath:directory.path) else{return false}
        return !FileManager.default.fileExists(atPath:directory.appendingPathComponent("finished").path)
    }
    static let expectedSyntheticVideo:URL?={
        guard let directory,let path=try? String(contentsOf:directory.appendingPathComponent("expected-synthetic-video"),encoding:.utf8),
              !path.isEmpty,path.hasPrefix("/") else{return nil}
        return URL(fileURLWithPath:path).resolvingSymlinksInPath().standardizedFileURL
    }()
    static let directory:URL?={
        let args=ProcessInfo.processInfo.arguments
        guard let i=args.firstIndex(of:"--omp-benchmark-dir"),i+1<args.count else{return nil}
        let url=URL(fileURLWithPath:args[i+1],isDirectory:true).standardizedFileURL
        guard url.lastPathComponent.hasPrefix("OMP-Benchmark-"),
              let attr=try? FileManager.default.attributesOfItem(atPath:url.path),
              attr[.type] as? FileAttributeType == .typeDirectory,
              let mode=attr[.posixPermissions] as? NSNumber,mode.intValue & 0o077 == 0,
              let owner=attr[.ownerAccountID] as? NSNumber,owner.uint32Value==getuid() else{
            NSLog("OMP benchmark IPC directory rejected (name, type, mode or owner)")
            return nil
        }
        return url
    }()
}
// Finder sends open-document Apple Events, not necessarily SwiftUI URL events.
// Buffer them until the shared player exists, including cold starts.
