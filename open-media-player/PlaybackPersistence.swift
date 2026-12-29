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
import Darwin

// Playback recovery is frequently written state, not a UI preference.
// Keep the entry and its position together in one atomic checkpoint.
enum OMPPlaybackSessionStore{
    struct Record:Codable,Equatable{
        let entry:Data?
        let position:Double
    }
    private static let file=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("OpenMediaPlayer/PlaybackSession-v1.plist")
    private static let fallbackKey="media.lastSessionStorageFallback.v1"
    // All reads, writes and clears share this FIFO. Periodic and media-switch
    // checkpoints need not block SwiftUI; explicit saves wait for earlier
    // writes to finish. Normal termination drains the queue even with no item.
    private static let queue=DispatchQueue(label:"org.openprojects.mediaplayer.session",qos:.utility)
    private static var lastWritten:Record?
    // The directory is shared by every checkpoint. Recreate it after a
    // failed write (including deletion while the player is running), not
    // before each successful atomic replacement.
    private static var directoryReady=false
    private static func legacy()->Record{
        let defaults=UserDefaults.standard
        return Record(entry:defaults.data(forKey:"media.lastSession"),position:defaults.double(forKey:"media.lastSessionPosition"))
    }
    static func read()->Record{
        queue.sync{
            if UserDefaults.standard.bool(forKey:fallbackKey){return legacy()}
            if let lastWritten{return lastWritten}
            if let data=try? Data(contentsOf:file),let record=try? PropertyListDecoder().decode(Record.self,from:data){
                lastWritten=record;return record
            }
            return legacy()
        }
    }
    static func save(_ entry:Data?,position:Double,asynchronously:Bool=false){
        let record=Record(entry:entry,position:position.isFinite ? position:0)
        if asynchronously{queue.async{write(record)}}
        else{queue.sync{write(record)}}
    }
    private static func write(_ record:Record){
        if lastWritten==record{return}
        let defaults=UserDefaults.standard
        do{
            if !directoryReady{
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                directoryReady=true
            }
            let data=try PropertyListEncoder().encode(record)
            do{try data.write(to:file,options:.atomic)}
            catch{
                // Retry once if the parent was removed or replaced after
                // a successful checkpoint. Preserve the existing fallback.
                directoryReady=false
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                directoryReady=true
                try data.write(to:file,options:.atomic)
            }
            lastWritten=record
            if defaults.bool(forKey:fallbackKey){defaults.removeObject(forKey:fallbackKey)}
        }catch{
            directoryReady=false
            // If Application Support is unavailable, preserve recovery through
            // the old preference keys, and give those keys priority on restart.
            lastWritten=nil
            if let entry=record.entry{defaults.set(entry,forKey:"media.lastSession");defaults.set(record.position,forKey:"media.lastSessionPosition")}
            else{defaults.removeObject(forKey:"media.lastSession");defaults.removeObject(forKey:"media.lastSessionPosition")}
            defaults.set(true,forKey:fallbackKey)
        }
    }
    static func flush(){queue.sync{}}
    static func clear(){
        // A tombstone prevents an old legacy entry from being restored.
        queue.sync{
            write(Record(entry:nil,position:0))
            let defaults=UserDefaults.standard
            defaults.removeObject(forKey:"media.lastSession")
            defaults.removeObject(forKey:"media.lastSessionPosition")
        }
    }
}
