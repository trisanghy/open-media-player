import Foundation
import AppKit
import Network
import Combine
import ImageIO
import AVFoundation
import IOKit
import IOKit.usb

extension URL {
    var ompIsAndroidStream: Bool {
        scheme == "http" && host == "127.0.0.1" && path.hasPrefix("/mtp/")
    }

    var ompAndroidObjectID: UInt32? {
        guard ompIsAndroidStream else { return nil }
        let comps = pathComponents
        guard let idx = comps.firstIndex(of: "object"), idx + 1 < comps.count else { return nil }
        return UInt32(comps[idx + 1])
    }

    var ompAndroidFilter: String? {
        guard ompIsAndroidStream, let comps = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        return comps.queryItems?.first(where: { $0.name == "filter" })?.value
    }

    func ompAndroidThumbURL(isPhoto: Bool) -> URL? {
        guard ompIsAndroidStream, var comps = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        let parts = pathComponents
        guard let idx = parts.firstIndex(of: "object") else { return nil }
        var newParts = parts
        newParts[idx] = "thumb"
        comps.path = "/" + newParts.dropFirst().joined(separator: "/")
        var items = comps.queryItems ?? []
        items.removeAll { $0.name == "kind" }
        items.append(URLQueryItem(name: "kind", value: isPhoto ? "photo" : "video"))
        comps.queryItems = items
        return comps.url
    }
}

extension Notification.Name {
    static let ompDeviceSourcesChanged = Notification.Name("ompDeviceSourcesChanged")
}

enum OMPAndroidActiveSources {
    private static let lock = NSLock()
    private static var port: Int = 0
    private static var token: String = ""
    private static var filters: Set<String> = []

    static func update(port: Int, token: String, filters: Set<String>) {
        lock.lock()
        self.port = port
        self.token = token
        self.filters = filters
        lock.unlock()
    }

    static func isAvailable(_ url: URL) -> Bool {
        guard url.ompIsAndroidStream else { return true }
        lock.lock()
        let activePort = port
        let activeToken = token
        let activeFilters = filters
        lock.unlock()
        guard activePort > 0, !activeToken.isEmpty, url.port == activePort else { return false }
        let comps = url.pathComponents
        guard comps.count > 2, comps[1] == "mtp", comps[2] == activeToken else { return false }
        if let filter = url.ompAndroidFilter, !filter.isEmpty {
            return activeFilters.contains(filter)
        }
        return !activeFilters.isEmpty
    }
}

extension MediaEntry {
    var ompResumeKey: String {
        guard url.ompIsAndroidStream else { return id }
        let comps = url.pathComponents
        let oid = (comps.firstIndex(of: "object").flatMap { $0 + 1 < comps.count ? comps[$0 + 1] : nil }) ?? "0"
        let filter = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "filter" })?.value ?? "android"
        return "android://\(filter)/\(oid)/\(name)"
    }
}

enum OMPStorageCategory: String, CaseIterable, Identifiable, Equatable {
    case all
    case usb
    case disk
    case lan
    case mtp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All devices"
        case .usb: return "USB & External"
        case .disk: return "Local Disks"
        case .lan: return "LAN / Network"
        case .mtp: return "Android Devices"
        }
    }

    var icon: String {
        switch self {
        case .all: return "externaldrive.connected.to.line.below"
        case .usb: return "externaldrive.badge.plus"
        case .disk: return "internaldrive"
        case .lan: return "network"
        case .mtp: return "iphone"
        }
    }
}

struct OMPStorageVolume: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let category: OMPStorageCategory
    let totalBytes: Int64
    let freeBytes: Int64
    let ejectable: Bool
    let format: String
    let remoteLocation: String

    var usedBytes: Int64 { max(0, totalBytes - freeBytes) }
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }
    var icon: String {
        switch category {
        case .usb: return ejectable ? "externaldrive.fill" : "externaldrive"
        case .disk: return "internaldrive.fill"
        case .lan: return "externaldrive.connected.to.line.below.fill"
        case .mtp: return "iphone"
        case .all: return "externaldrive"
        }
    }
}

struct OMPLANServer: Identifiable, Equatable {
    let id: String
    let name: String
    let serviceType: String
    let address: String

    var connectURL: URL? {
        OMPDeviceStorageTools.normalizeLANURL(address)
    }
}

struct OMPMTPStorage: Identifiable, Equatable, Decodable {
    let id: UInt32
    let name: String
    let maxCapacity: UInt64
    let freeSpace: UInt64
    let storageType: UInt16?

    var usedBytes: UInt64 { maxCapacity >= freeSpace ? maxCapacity - freeSpace : 0 }
    var usedFraction: Double {
        guard maxCapacity > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(maxCapacity)))
    }
}

struct OMPMTPDevice: Identifiable, Equatable, Decodable {
    let id: String
    let filter: String
    let vendorId: String
    let productId: String
    let manufacturer: String
    let model: String
    let friendlyName: String
    let serial: String
    let storages: [OMPMTPStorage]

    var displayName: String {
        let trimmed = friendlyName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let combo = [manufacturer, model].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        return combo.isEmpty ? "Android Device" : combo
    }
}

struct OMPMTPDeviceListResponse: Decodable {
    let devices: [OMPMTPDevice]?
    let busyDetected: Bool?
    let busyDevices: [String]?
    let httpPort: Int?
    let httpToken: String?
    let error: String?
}

struct OMPMTPItem: Identifiable, Equatable, Decodable {
    let id: UInt32
    let parentId: UInt32
    let storageId: UInt32
    let name: String
    let isFolder: Bool
    let size: UInt64
    let modified: String
    let hasThumb: Bool
    let format: UInt32?

    var mediaKind: MediaKind? {
        guard !isFolder else { return nil }
        return MediaKind.classify(URL(fileURLWithPath: name))
    }

    var fileExtension: String {
        URL(fileURLWithPath: name).pathExtension.uppercased()
    }
}

struct OMPMTPListResponse: Decodable {
    let entries: [OMPMTPItem]?
    let error: String?
}

struct OMPMTPTransferResponse: Decodable {
    let ok: Bool
    let path: String?
    let bytes: UInt64?
    let error: String?
}

struct OMPFilesystemFolder: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let modified: Date
}

enum OMPDeviceBrowseTarget: Equatable {
    case overview
    case volume(OMPStorageVolume, path: URL)
    case mtp(device: OMPMTPDevice, storage: OMPMTPStorage, parentId: UInt32, trail: [OMPMTPBreadcrumb])
}

struct OMPMTPBreadcrumb: Identifiable, Equatable {
    let id: UInt32
    let name: String
}

enum OMPDeviceStorageTools {
    static func classifyVolume(isLocal: Bool, isInternal: Bool, isRemovable: Bool, isEjectable: Bool, path: String) -> OMPStorageCategory {
        if !isLocal { return .lan }
        if isRemovable || !isInternal || isEjectable {
            if path == "/" { return .disk }
            return .usb
        }
        return .disk
    }

    static func normalizeLANURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        let candidate: String
        if lowered.hasPrefix("smb://") || lowered.hasPrefix("afp://") || lowered.hasPrefix("nfs://") || lowered.hasPrefix("cifs://") || lowered.hasPrefix("http://") || lowered.hasPrefix("https://") || lowered.hasPrefix("ftp://") {
            candidate = trimmed
        } else if trimmed.hasPrefix("\\\\") {
            candidate = "smb://" + trimmed.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
        } else {
            candidate = "smb://" + trimmed
        }
        let encoded = candidate.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? candidate
        guard let url = URL(string: encoded), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func sanitizeFilename(_ name: String) -> String {
        let base = URL(fileURLWithPath: name).lastPathComponent
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = base.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) }
        let result = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? "android-file" : result
    }

    static func formatCapacity(free: Int64, total: Int64, language: String) -> String {
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        let freeText = fmt.string(fromByteCount: max(0, free))
        let totalText = fmt.string(fromByteCount: max(0, total))
        if total <= 0 { return freeText }
        if language == "vi" {
            return "Còn \(freeText) / \(totalText)"
        }
        return "\(freeText) free of \(totalText)"
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return fmt.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func parseMTPDevicesJSON(_ data: Data) -> OMPMTPDeviceListResponse? {
        try? JSONDecoder().decode(OMPMTPDeviceListResponse.self, from: data)
    }

    static func parseMTPListJSON(_ data: Data) -> OMPMTPListResponse? {
        try? JSONDecoder().decode(OMPMTPListResponse.self, from: data)
    }

    static func mtpCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("OpenMediaPlayer/AndroidCache", isDirectory: true)
    }

    static func mtpThumbCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("OpenMediaPlayer/AndroidThumbs", isDirectory: true)
    }

    static func decodeThumbnail(from data: Data, maxPixel: Int = 340) -> NSImage? {
        guard !data.isEmpty else { return nil }
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCache: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return NSImage(cgImage: cg, size: .zero)
            }
        }
        return NSImage(data: data)
    }
}

// Tracks live initial buffer progress for Android streamed videos.
final class OMPAndroidStreamProgress {
    static let shared = OMPAndroidStreamProgress()
    private let lock = NSLock()
    private var bytesByObject: [UInt32: (sent: UInt64, total: UInt64, updated: TimeInterval)] = [:]

    func record(objectID: UInt32, sent: UInt64, total: UInt64) {
        lock.lock()
        let prev = bytesByObject[objectID]?.sent ?? 0
        bytesByObject[objectID] = (max(prev, sent), total, ProcessInfo.processInfo.systemUptime)
        lock.unlock()
    }

    func reset(objectID: UInt32) {
        lock.lock()
        bytesByObject.removeValue(forKey: objectID)
        lock.unlock()
    }

    func startupBufferPercent(for url: URL) -> Int? {
        guard let oid = url.ompAndroidObjectID else { return nil }
        lock.lock()
        let entry = bytesByObject[oid]
        lock.unlock()
        guard let entry else { return nil }
        // VLC needs roughly 2.5 MB (or full small file) to parse container & decode the first frame.
        let target = min(max(entry.total, 1), 3 * 1024 * 1024)
        let pct = Int(min(99, max(1, (Double(entry.sent) / Double(target)) * 99.0)))
        return pct
    }
}

// Persistent per-device thumbnail cache for Android devices.
// Thumbnails stay retained while the device is connected and are ONLY released
// when the device disconnects (unplug) or the user explicitly clears cache.
final class OMPAndroidThumbnailCache {
    static let shared = OMPAndroidThumbnailCache()

    private let queue = OperationQueue()
    private let lock = NSLock()
    private var byDevice: [String: [UInt32: NSImage]] = [:]
    private var byObjectId: [UInt32: NSImage] = [:]
    private var inFlight: [String: [(NSImage?) -> Void]] = [:]
    private var failedKeys = Set<String>()

    private init() {
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
    }

    private func deviceDirName(_ deviceID: String) -> String {
        OMPDeviceStorageTools.sanitizeFilename(deviceID.replacingOccurrences(of: ":", with: "_"))
    }

    private func compositeKey(deviceID: String, objectID: UInt32) -> String {
        deviceDirName(deviceID) + "_\(objectID)"
    }

    func cachedImage(deviceID: String, objectID: UInt32) -> NSImage? {
        lock.lock()
        let img = byDevice[deviceID]?[objectID] ?? byObjectId[objectID]
        lock.unlock()
        return img
    }

    func cachedImage(forObjectURL url: URL) -> NSImage? {
        guard let oid = url.ompAndroidObjectID else { return nil }
        lock.lock()
        let img = byObjectId[oid]
        lock.unlock()
        return img
    }

    func clearDevice(_ deviceID: String) {
        lock.lock()
        if let removed = byDevice.removeValue(forKey: deviceID) {
            for oid in removed.keys { byObjectId.removeValue(forKey: oid) }
        }
        let prefix = deviceDirName(deviceID) + "_"
        failedKeys = failedKeys.filter { !$0.hasPrefix(prefix) }
        lock.unlock()
        let dir = OMPDeviceStorageTools.mtpThumbCacheDirectory().appendingPathComponent(deviceDirName(deviceID), isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    func clear() {
        lock.lock()
        byDevice.removeAll()
        byObjectId.removeAll()
        failedKeys.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: OMPDeviceStorageTools.mtpThumbCacheDirectory())
    }

    func load(
        deviceID: String,
        objectID: UInt32,
        thumbURL: URL?,
        streamURL: URL?,
        isVideo: Bool,
        completion: @escaping (NSImage?) -> Void
    ) {
        if let hit = cachedImage(deviceID: deviceID, objectID: objectID) {
            completion(hit)
            return
        }
        let key = compositeKey(deviceID: deviceID, objectID: objectID)
        lock.lock()
        if failedKeys.contains(key) {
            lock.unlock()
            completion(nil)
            return
        }
        if var list = inFlight[key] {
            list.append(completion)
            inFlight[key] = list
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        lock.unlock()

        queue.addOperation { [weak self] in
            guard let self else { return }
            let diskDir = OMPDeviceStorageTools.mtpThumbCacheDirectory().appendingPathComponent(self.deviceDirName(deviceID), isDirectory: true)
            let diskURL = diskDir.appendingPathComponent("\(objectID).jpg")
            var image: NSImage?
            if let data = try? Data(contentsOf: diskURL), !data.isEmpty {
                image = OMPDeviceStorageTools.decodeThumbnail(from: data)
            }

            if image == nil, let thumbURL {
                var req = URLRequest(url: thumbURL, timeoutInterval: 10)
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let sem = DispatchSemaphore(value: 0)
                var fetched: Data?
                URLSession.shared.dataTask(with: req) { data, resp, _ in
                    if let http = resp as? HTTPURLResponse, http.statusCode == 200, let data, !data.isEmpty {
                        fetched = data
                    }
                    sem.signal()
                }.resume()
                _ = sem.wait(timeout: .now() + 11)
                if let fetched, let decoded = OMPDeviceStorageTools.decodeThumbnail(from: fetched) {
                    image = decoded
                }
            }

            // Video thumbnail fallback via AVAssetImageGenerator over local HTTP Range streaming (~200-400 KB read, zero full download).
            if image == nil, isVideo, let streamURL {
                let asset = AVURLAsset(url: streamURL)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 360, height: 360)
                gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
                gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
                let times = [CMTime(seconds: 1.0, preferredTimescale: 600), CMTime.zero]
                for t in times {
                    if let cg = try? gen.copyCGImage(at: t, actualTime: nil) {
                        image = NSImage(cgImage: cg, size: .zero)
                        break
                    }
                }
            }

            if let image {
                if !FileManager.default.fileExists(atPath: diskURL.path) {
                    try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
                    if let tiff = image.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff),
                       let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) {
                        try? jpg.write(to: diskURL, options: .atomic)
                    }
                }
                self.lock.lock()
                var bucket = self.byDevice[deviceID] ?? [:]
                bucket[objectID] = image
                self.byDevice[deviceID] = bucket
                self.byObjectId[objectID] = image
                self.lock.unlock()
            } else {
                self.lock.lock()
                self.failedKeys.insert(key)
                self.lock.unlock()
            }

            self.lock.lock()
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for cb in callbacks { cb(image) }
            }
        }
    }

    func loadAsync(forObjectURL url: URL, kind: MediaKind) async -> NSImage? {
        guard let oid = url.ompAndroidObjectID else { return nil }
        if let hit = cachedImage(forObjectURL: url) { return hit }
        let filter = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "filter" })?.value ?? "android"
        let thumbURL = url.ompAndroidThumbURL(isPhoto: kind == .photos)
        return await withCheckedContinuation { cont in
            load(
                deviceID: filter,
                objectID: oid,
                thumbURL: thumbURL,
                streamURL: kind == .video ? url : nil,
                isVideo: kind == .video
            ) { img in
                cont.resume(returning: img)
            }
        }
    }
}

// Kernel event-driven macOS IOKit USB plug-in / unplug monitor (0% CPU when idle).
private final class OMPUSBHotplugMonitor {
    private var notifyPort: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0
    private let queue = DispatchQueue(label: "org.openprojects.mediaplayer.usb.hotplug", qos: .utility)
    private let onPlugged: () -> Void
    private let onUnplugged: () -> Void
    private var started = false

    init(onPlugged: @escaping () -> Void, onUnplugged: @escaping () -> Void) {
        self.onPlugged = onPlugged
        self.onUnplugged = onUnplugged
    }

    deinit {
        stop()
    }

    func start() {
        guard !started else { return }
        started = true
        let port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, queue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let addedCallback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let monitor = Unmanaged<OMPUSBHotplugMonitor>.fromOpaque(refcon).takeUnretainedValue()
            var sawAny = false
            while case let svc = IOIteratorNext(iterator), svc != 0 {
                sawAny = true
                IOObjectRelease(svc)
            }
            if sawAny { monitor.onPlugged() }
        }
        let removedCallback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let monitor = Unmanaged<OMPUSBHotplugMonitor>.fromOpaque(refcon).takeUnretainedValue()
            var sawAny = false
            while case let svc = IOIteratorNext(iterator), svc != 0 {
                sawAny = true
                IOObjectRelease(svc)
            }
            if sawAny { monitor.onUnplugged() }
        }

        if let matchAdd = IOServiceMatching("IOUSBDevice") {
            let kr = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, matchAdd, addedCallback, selfPtr, &addedIter)
            if kr == KERN_SUCCESS {
                // Drain initial iterator without firing a spurious hotplug callback.
                while case let svc = IOIteratorNext(addedIter), svc != 0 { IOObjectRelease(svc) }
            }
        }
        if let matchRem = IOServiceMatching("IOUSBDevice") {
            let kr = IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matchRem, removedCallback, selfPtr, &removedIter)
            if kr == KERN_SUCCESS {
                while case let svc = IOIteratorNext(removedIter), svc != 0 { IOObjectRelease(svc) }
            }
        }
    }

    func stop() {
        guard started else { return }
        started = false
        if addedIter != 0 { IOObjectRelease(addedIter); addedIter = 0 }
        if removedIter != 0 { IOObjectRelease(removedIter); removedIter = 0 }
        if let port = notifyPort { IONotificationPortDestroy(port); notifyPort = nil }
    }
}

// Persistent line-oriented IPC worker + localhost HTTP/1.1 streaming server.
private final class OMPMTPServeWorker {
    private let executablePath: String
    private let queue = DispatchQueue(label: "org.openprojects.mediaplayer.android.worker", qos: .userInitiated)
    private let lock = NSLock()
    private var process: Process?
    private var inPipe: Pipe?
    private var outPipe: Pipe?
    private var errPipe: Pipe?
    private var readBuffer = Data()
    private var progressHandler: ((UInt64, UInt64) -> Void)?
    private var recentStderr = ""

    init(executablePath: String) {
        self.executablePath = executablePath
    }

    deinit {
        terminateCurrent()
    }

    func terminateCurrent() {
        lock.lock()
        let proc = process
        let err = errPipe
        process = nil
        inPipe = nil
        outPipe = nil
        errPipe = nil
        progressHandler = nil
        lock.unlock()
        err?.fileHandleForReading.readabilityHandler = nil
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            _ = self.sendLineLocked("QUIT", progress: nil)
            self.terminateCurrent()
        }
    }

    func send(_ line: String, progress: ((UInt64, UInt64) -> Void)? = nil, completion: @escaping (Data, String) -> Void) {
        queue.async { [weak self] in
            guard let self else {
                completion(Data(), "Android helper released")
                return
            }
            let (data, err) = self.sendLineLocked(line, progress: progress)
            completion(data, err)
        }
    }

    private func ensureStartedLocked() -> Bool {
        if let proc = process, proc.isRunning, inPipe != nil, outPipe != nil {
            return true
        }
        terminateCurrent()
        readBuffer.removeAll(keepingCapacity: true)
        recentStderr = ""

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = ["serve"]
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8), let self else { return }
            for rawLine in text.split(separator: "\n") {
                if rawLine.hasPrefix("PROGRESS ") {
                    let parts = rawLine.split(separator: " ")
                    if parts.count >= 3, let cur = UInt64(parts[1]), let tot = UInt64(parts[2]) {
                        self.lock.lock()
                        let cb = self.progressHandler
                        self.lock.unlock()
                        cb?(cur, tot)
                    }
                } else if rawLine.hasPrefix("STREAM ") {
                    let parts = rawLine.split(separator: " ")
                    if parts.count >= 4, let oid = UInt32(parts[1]), let sent = UInt64(parts[2]), let tot = UInt64(parts[3]) {
                        OMPAndroidStreamProgress.shared.record(objectID: oid, sent: sent, total: tot)
                    }
                } else {
                    self.lock.lock()
                    self.recentStderr = String(rawLine)
                    self.lock.unlock()
                }
            }
        }

        do {
            try proc.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            recentStderr = error.localizedDescription
            lock.unlock()
            return false
        }

        lock.lock()
        process = proc
        inPipe = stdinPipe
        outPipe = stdoutPipe
        errPipe = stderrPipe
        lock.unlock()
        return true
    }

    private func sendLineLocked(_ line: String, progress: ((UInt64, UInt64) -> Void)?) -> (Data, String) {
        guard ensureStartedLocked() else {
            lock.lock()
            let err = recentStderr
            lock.unlock()
            return (Data(), err.isEmpty ? "Cannot start Android helper" : err)
        }
        lock.lock()
        progressHandler = progress
        recentStderr = ""
        let writer = inPipe?.fileHandleForWriting
        let reader = outPipe?.fileHandleForReading
        lock.unlock()

        defer {
            lock.lock()
            progressHandler = nil
            lock.unlock()
        }

        guard let writer, let reader, let payload = (line + "\n").data(using: .utf8) else {
            return (Data(), "Invalid Android IPC pipe")
        }

        do {
            try writer.write(contentsOf: payload)
        } catch {
            terminateCurrent()
            return (Data(), error.localizedDescription)
        }

        while true {
            if let nl = readBuffer.firstIndex(of: 0x0A) {
                let lineData = Data(readBuffer[..<nl])
                readBuffer.removeSubrange(...nl)
                if lineData.isEmpty { continue }
                lock.lock()
                let err = recentStderr
                lock.unlock()
                return (lineData, err)
            }
            let chunk = reader.availableData
            if chunk.isEmpty {
                terminateCurrent()
                lock.lock()
                let err = recentStderr
                lock.unlock()
                return (Data(), err.isEmpty ? "Android helper exited unexpectedly" : err)
            }
            readBuffer.append(chunk)
        }
    }
}

final class OMPDeviceStorageManager: ObservableObject {
    @Published var volumes: [OMPStorageVolume] = []
    @Published var lanServers: [OMPLANServer] = []
    @Published var recentLANAddresses: [String] = UserDefaults.standard.stringArray(forKey: "media.devices.recentLAN.v1") ?? []
    @Published var mtpDevices: [OMPMTPDevice] = []
    @Published var mtpHelperAvailable: Bool = false
    @Published var mtpBusyDetected: Bool = false
    @Published var mtpScanning: Bool = false
    @Published var mtpStatusMessage: String = ""
    @Published var androidHttpPort: Int = 0
    @Published var androidHttpToken: String = ""

    @Published var browseTarget: OMPDeviceBrowseTarget = .overview
    @Published var browseLoading: Bool = false
    @Published var browseError: String = ""
    @Published var fsFolders: [OMPFilesystemFolder] = []
    @Published var fsMedia: [MediaEntry] = []
    @Published var mtpItems: [OMPMTPItem] = []

    @Published var mtpTransferring: Bool = false
    @Published var mtpTransferTitle: String = ""
    @Published var mtpTransferProgress: Double = 0
    @Published var mtpTransferDetail: String = ""

    private var workspaceObservers: [NSObjectProtocol] = []
    private var smbBrowser: NWBrowser?
    private var afpBrowser: NWBrowser?
    private var observedLANMap: [String: OMPLANServer] = [:]
    private var activeMonitoring: Bool = false
    private var browseGeneration = UUID()
    private var mtpTransferToken = UUID()
    private var lastAutoReleaseAt: Date = .distantPast
    private var hotplugMonitor: OMPUSBHotplugMonitor?
    private var hotplugPlugTask: Task<Void, Never>?
    private var hotplugUnplugTask: Task<Void, Never>?
    private let mtpWorker: OMPMTPServeWorker?

    init() {
        if let helper = Self.locateMTPHelper() {
            self.mtpWorker = OMPMTPServeWorker(executablePath: helper)
            self.mtpHelperAvailable = true
        } else {
            self.mtpWorker = nil
            self.mtpHelperAvailable = false
        }
    }

    deinit {
        hotplugMonitor?.stop()
        hotplugPlugTask?.cancel()
        hotplugUnplugTask?.cancel()
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        smbBrowser?.cancel()
        afpBrowser?.cancel()
        mtpWorker?.terminateCurrent()
    }

    private static func locateMTPHelper() -> String? {
        let fm = FileManager.default
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let bundled = execDir.appendingPathComponent("omp-mtp-helper").path
            if fm.isExecutableFile(atPath: bundled) { return bundled }
        }
        let devFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("dist/omp-mtp-helper").path
        if fm.isExecutableFile(atPath: devFallback) { return devFallback }
        return nil
    }

    func activate() {
        guard !activeMonitoring else { return }
        activeMonitoring = true
        installWorkspaceObservers()
        startUSBHotplugMonitor()
        refreshVolumes()
        startLANDiscovery()
        if mtpDevices.isEmpty {
            refreshMTP(autoReleaseIfBusy: true)
        }
    }

    func deactivate(keepAndroidAlive: Bool = false) {
        guard activeMonitoring else { return }
        activeMonitoring = false
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        stopLANDiscovery()
        if !keepAndroidAlive && !mtpTransferring {
            hotplugMonitor?.stop()
            hotplugMonitor = nil
            mtpWorker?.stop()
        }
    }

    private func startUSBHotplugMonitor() {
        guard hotplugMonitor == nil else { return }
        let monitor = OMPUSBHotplugMonitor(
            onPlugged: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleUSBPluggedIn()
                }
            },
            onUnplugged: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleUSBUnplugged()
                }
            }
        )
        monitor.start()
        hotplugMonitor = monitor
    }

    private func handleUSBPluggedIn() {
        hotplugPlugTask?.cancel()
        hotplugPlugTask = Task { @MainActor [weak self] in
            // Give Android USB interface time to enumerate (and re-enumerate when user taps File Transfer).
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self else { return }
            self.refreshMTP(autoReleaseIfBusy: true)
            // Secondary retry 1.8s later in case Xiaomi/Android switched USB configuration from Charging -> MTP.
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            if self.mtpDevices.isEmpty || self.mtpDevices.allSatisfy({ $0.storages.isEmpty }) {
                self.refreshMTP(autoReleaseIfBusy: true)
            }
        }
    }

    private func handleUSBUnplugged() {
        hotplugUnplugTask?.cancel()
        hotplugUnplugTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            guard !self.mtpDevices.isEmpty || self.mtpBusyDetected else { return }
            self.refreshMTP(autoReleaseIfBusy: false)
        }
    }

    func returnToOverview() {
        browseTarget = .overview
        browseError = ""
    }

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification
        ]
        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshVolumes()
                }
            }
            workspaceObservers.append(token)
        }
    }

    func refreshAll() {
        refreshVolumes()
        if case .volume(let vol, let path) = browseTarget {
            loadVolumeFolder(vol, path: path)
        } else if case .mtp(let dev, let storage, let parentId, let trail) = browseTarget {
            loadMTPFolder(device: dev, storage: storage, parentId: parentId, trail: trail)
        } else {
            refreshMTP(autoReleaseIfBusy: true)
        }
    }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeLocalizedNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsBrowsableKey,
            .volumeURLForRemountingKey,
            .volumeLocalizedFormatDescriptionKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var found: [OMPStorageVolume] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if vals.volumeIsBrowsable == false { continue }
            let path = url.standardizedFileURL.path
            if path.hasPrefix("/System/Volumes/") { continue }
            let isLocal = vals.volumeIsLocal ?? true
            let isInternal = vals.volumeIsInternal ?? true
            let isRemovable = vals.volumeIsRemovable ?? false
            let isEjectable = vals.volumeIsEjectable ?? false
            let category = OMPDeviceStorageTools.classifyVolume(
                isLocal: isLocal,
                isInternal: isInternal,
                isRemovable: isRemovable,
                isEjectable: isEjectable,
                path: path
            )
            let name = vals.volumeLocalizedName ?? vals.volumeName ?? url.lastPathComponent
            let total = Int64(vals.volumeTotalCapacity ?? 0)
            let free: Int64
            if let important = vals.volumeAvailableCapacityForImportantUsage, important > 0 {
                free = important
            } else {
                free = Int64(vals.volumeAvailableCapacity ?? 0)
            }
            let remount = vals.volumeURLForRemounting?.absoluteString ?? ""
            let format = vals.volumeLocalizedFormatDescription ?? ""
            found.append(OMPStorageVolume(
                id: path,
                name: name.isEmpty ? path : name,
                url: url,
                category: category,
                totalBytes: total,
                freeBytes: free,
                ejectable: isEjectable || !isLocal,
                format: format,
                remoteLocation: remount
            ))
        }
        found.sort { a, b in
            if a.category != b.category {
                let order: [OMPStorageCategory] = [.usb, .disk, .lan, .mtp, .all]
                return (order.firstIndex(of: a.category) ?? 9) < (order.firstIndex(of: b.category) ?? 9)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        volumes = found
        if case .volume(let vol, _) = browseTarget, !FileManager.default.fileExists(atPath: vol.url.path) {
            browseTarget = .overview
            browseError = ""
            fsFolders = []
            fsMedia = []
        }
    }

    func ejectVolume(_ volume: OMPStorageVolume) -> String? {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
            if case .volume(let current, _) = browseTarget, current.id == volume.id {
                browseTarget = .overview
                browseError = ""
                fsFolders = []
                fsMedia = []
            }
            refreshVolumes()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - LAN / SMB Discovery & Mounting

    private func startLANDiscovery() {
        stopLANDiscovery()
        observedLANMap.removeAll()
        let params = NWParameters()
        params.includePeerToPeer = true

        let smb = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: params)
        smb.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.updateLANResults(results, scheme: "smb", serviceType: "SMB")
            }
        }
        smb.start(queue: DispatchQueue.global(qos: .utility))
        smbBrowser = smb

        let afp = NWBrowser(for: .bonjour(type: "_afpovertcp._tcp", domain: nil), using: params)
        afp.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                self?.updateLANResults(results, scheme: "afp", serviceType: "AFP")
            }
        }
        afp.start(queue: DispatchQueue.global(qos: .utility))
        afpBrowser = afp
    }

    private func stopLANDiscovery() {
        smbBrowser?.cancel()
        smbBrowser = nil
        afpBrowser?.cancel()
        afpBrowser = nil
    }

    private func updateLANResults(_ results: Set<NWBrowser.Result>, scheme: String, serviceType: String) {
        observedLANMap = observedLANMap.filter { $0.value.serviceType != serviceType }
        for result in results {
            if case .service(let name, _, let domain, _) = result.endpoint {
                let host = name.replacingOccurrences(of: " ", with: "-") + "." + (domain.isEmpty ? "local" : domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                let id = "\(serviceType):\(name)"
                observedLANMap[id] = OMPLANServer(
                    id: id,
                    name: name,
                    serviceType: serviceType,
                    address: "\(scheme)://\(host)"
                )
            }
        }
        lanServers = observedLANMap.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    @discardableResult
    func connectLAN(address: String) -> Bool {
        guard let url = OMPDeviceStorageTools.normalizeLANURL(address) else { return false }
        let normalized = url.absoluteString
        if !recentLANAddresses.contains(normalized) {
            recentLANAddresses.insert(normalized, at: 0)
            if recentLANAddresses.count > 12 { recentLANAddresses = Array(recentLANAddresses.prefix(12)) }
            UserDefaults.standard.set(recentLANAddresses, forKey: "media.devices.recentLAN.v1")
        }
        return NSWorkspace.shared.open(url)
    }

    func removeRecentLAN(_ address: String) {
        recentLANAddresses.removeAll { $0 == address }
        UserDefaults.standard.set(recentLANAddresses, forKey: "media.devices.recentLAN.v1")
    }

    // MARK: - Filesystem Folder Browsing (USB / Disk / LAN)

    func openVolume(_ volume: OMPStorageVolume) {
        loadVolumeFolder(volume, path: volume.url)
    }

    func chooseFolderOnVolume(_ volume: OMPStorageVolume, startingAt startURL: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = startURL ?? volume.url
        panel.message = I18n.text("Choose a folder to browse or add to library")
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        loadVolumeFolder(volume, path: chosen)
        return chosen
    }

    func loadVolumeFolder(_ volume: OMPStorageVolume, path: URL) {
        let gen = UUID()
        browseGeneration = gen
        browseTarget = .volume(volume, path: path)
        browseLoading = true
        browseError = ""
        mtpItems = []

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isHiddenKey, .contentModificationDateKey, .nameKey]
            do {
                let children = try fm.contentsOfDirectory(at: path, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
                var folders: [OMPFilesystemFolder] = []
                var media: [MediaEntry] = []
                for child in children {
                    guard let vals = try? child.resourceValues(forKeys: Set(keys)) else { continue }
                    if vals.isDirectory == true {
                        folders.append(OMPFilesystemFolder(
                            id: child.standardizedFileURL.path,
                            name: vals.name ?? child.lastPathComponent,
                            url: child,
                            modified: vals.contentModificationDate ?? .distantPast
                        ))
                    } else if vals.isRegularFile == true, MediaKind.classify(child) != nil {
                        media.append(MediaEntry(url: child))
                    }
                }
                folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                media.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                await MainActor.run { [weak self] in
                    guard let self, self.browseGeneration == gen else { return }
                    self.fsFolders = folders
                    self.fsMedia = media
                    self.browseLoading = false
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.browseGeneration == gen else { return }
                    self.fsFolders = []
                    self.fsMedia = []
                    self.browseError = error.localizedDescription
                    self.browseLoading = false
                }
            }
        }
    }

    // MARK: - Android Device Engine (Persistent USB + Hotplug + Localhost HTTP Streaming)

    func androidStreamURL(device: OMPMTPDevice, item: OMPMTPItem) -> URL? {
        guard androidHttpPort > 0, !androidHttpToken.isEmpty else { return nil }
        let safeName = item.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "media"
        let encodedFilter = device.filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? device.filter
        return URL(string: "http://127.0.0.1:\(androidHttpPort)/mtp/\(androidHttpToken)/object/\(item.id)/\(safeName)?filter=\(encodedFilter)&size=\(item.size)")
    }

    func androidThumbURL(device: OMPMTPDevice, item: OMPMTPItem) -> URL? {
        guard androidHttpPort > 0, !androidHttpToken.isEmpty else { return nil }
        let safeName = item.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "thumb.jpg"
        let encodedFilter = device.filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? device.filter
        let kind = item.mediaKind == .photos ? "photo" : "video"
        return URL(string: "http://127.0.0.1:\(androidHttpPort)/mtp/\(androidHttpToken)/thumb/\(item.id)/\(safeName)?filter=\(encodedFilter)&size=\(item.size)&kind=\(kind)")
    }

    func androidMediaEntry(device: OMPMTPDevice, item: OMPMTPItem) -> MediaEntry? {
        guard let url = androidStreamURL(device: device, item: item), let kind = item.mediaKind else { return nil }
        return MediaEntry(url: url, title: item.name, kindOverride: kind)
    }

    func currentAndroidMediaEntries() -> [MediaEntry] {
        guard case .mtp(let device, _, _, _) = browseTarget else { return [] }
        return mtpItems.compactMap { androidMediaEntry(device: device, item: $0) }
    }

    func refreshMTP(autoReleaseIfBusy: Bool = true) {
        guard let worker = mtpWorker else {
            mtpHelperAvailable = false
            mtpDevices = []
            mtpStatusMessage = "Android helper not bundled"
            return
        }
        mtpHelperAvailable = true
        mtpScanning = true
        mtpStatusMessage = ""

        worker.send("DEVICES") { [weak self] data, stderrLine in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mtpScanning = false
                if let parsed = OMPDeviceStorageTools.parseMTPDevicesJSON(data) {
                    let devices = parsed.devices ?? []
                    if let port = parsed.httpPort, port > 0 { self.androidHttpPort = port }
                    if let tok = parsed.httpToken, !tok.isEmpty { self.androidHttpToken = tok }

                    // Release thumbnail cache ONLY for devices that actually disconnected.
                    let previousIDs = Set(self.mtpDevices.map(\.id))
                    let currentIDs = Set(devices.map(\.id))
                    let removedIDs = previousIDs.subtracting(currentIDs)
                    for gone in removedIDs {
                        OMPAndroidThumbnailCache.shared.clearDevice(gone)
                    }
                    if case .mtp(let browsingDev, _, _, _) = self.browseTarget, !currentIDs.contains(browsingDev.id) {
                        self.browseTarget = .overview
                        self.browseError = ""
                        self.mtpItems = []
                    }

                    self.mtpDevices = devices
                    OMPAndroidActiveSources.update(port: self.androidHttpPort, token: self.androidHttpToken, filters: Set(devices.map(\.filter)))
                    if !removedIDs.isEmpty {
                        NotificationCenter.default.post(name: .ompDeviceSourcesChanged, object: nil)
                    }
                    let busy = parsed.busyDetected ?? false
                    self.mtpBusyDetected = busy
                    if autoReleaseIfBusy && devices.isEmpty && Date().timeIntervalSince(self.lastAutoReleaseAt) > 8 {
                        if busy || Self.isCameraDaemonRunning() {
                            self.lastAutoReleaseAt = Date()
                            self.releaseCameraDaemonAndRescan(autoRetry: false)
                            return
                        }
                    }
                    if let err = parsed.error, !err.isEmpty {
                        self.mtpStatusMessage = err
                    } else if devices.isEmpty && busy {
                        self.mtpStatusMessage = "Android device busy"
                    }
                } else {
                    let hadDevices = !self.mtpDevices.isEmpty
                    for gone in self.mtpDevices {
                        OMPAndroidThumbnailCache.shared.clearDevice(gone.id)
                    }
                    self.mtpDevices = []
                    OMPAndroidActiveSources.update(port: self.androidHttpPort, token: self.androidHttpToken, filters: [])
                    if hadDevices {
                        NotificationCenter.default.post(name: .ompDeviceSourcesChanged, object: nil)
                    }
                    self.mtpBusyDetected = false
                    if case .mtp = self.browseTarget {
                        self.browseTarget = .overview
                        self.mtpItems = []
                    }
                    let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    self.mtpStatusMessage = !stderrLine.isEmpty ? stderrLine : raw
                }
            }
        }
    }

    private static func isCameraDaemonRunning() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-x", "ptpcamerad"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    func disconnectMTP() {
        cancelMTPTransfer()
        let hadDevices = !mtpDevices.isEmpty
        for dev in mtpDevices {
            OMPAndroidThumbnailCache.shared.clearDevice(dev.id)
        }
        mtpWorker?.stop()
        androidHttpPort = 0
        androidHttpToken = ""
        mtpDevices = []
        OMPAndroidActiveSources.update(port: 0, token: "", filters: [])
        if hadDevices {
            NotificationCenter.default.post(name: .ompDeviceSourcesChanged, object: nil)
        }
        if case .mtp = browseTarget {
            browseTarget = .overview
            browseError = ""
            mtpItems = []
        }
    }

    func releaseCameraDaemonAndRescan(autoRetry: Bool = false) {
        mtpWorker?.terminateCurrent()
        mtpScanning = true
        Task.detached(priority: .userInitiated) { [weak self] in
            for procName in ["ptpcamerad", "ICDD"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                p.arguments = [procName]
                p.standardOutput = Pipe()
                p.standardError = Pipe()
                try? p.run()
                p.waitUntilExit()
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if case .mtp(let dev, let storage, let parentId, let trail) = self.browseTarget {
                    self.loadMTPFolder(device: dev, storage: storage, parentId: parentId, trail: trail)
                } else {
                    self.refreshMTP(autoReleaseIfBusy: autoRetry)
                }
            }
        }
    }

    func openMTPStorage(device: OMPMTPDevice, storage: OMPMTPStorage) {
        let rootCrumb = OMPMTPBreadcrumb(id: 0, name: storage.name)
        loadMTPFolder(device: device, storage: storage, parentId: 0, trail: [rootCrumb])
    }

    func openMTPFolder(device: OMPMTPDevice, storage: OMPMTPStorage, folder: OMPMTPItem, currentTrail: [OMPMTPBreadcrumb]) {
        let nextTrail = currentTrail + [OMPMTPBreadcrumb(id: folder.id, name: folder.name)]
        loadMTPFolder(device: device, storage: storage, parentId: folder.id, trail: nextTrail)
    }

    func navigateMTPBreadcrumb(device: OMPMTPDevice, storage: OMPMTPStorage, to index: Int, currentTrail: [OMPMTPBreadcrumb]) {
        guard currentTrail.indices.contains(index) else { return }
        let sliced = Array(currentTrail.prefix(index + 1))
        loadMTPFolder(device: device, storage: storage, parentId: sliced.last?.id ?? 0, trail: sliced)
    }

    func loadMTPFolder(device: OMPMTPDevice, storage: OMPMTPStorage, parentId: UInt32, trail: [OMPMTPBreadcrumb]) {
        guard let worker = mtpWorker else { return }
        let gen = UUID()
        browseGeneration = gen
        browseTarget = .mtp(device: device, storage: storage, parentId: parentId, trail: trail)
        browseLoading = true
        browseError = ""
        fsFolders = []
        fsMedia = []

        let cmd = "LIST\t\(device.filter)\t\(storage.id)\t\(parentId)"
        worker.send(cmd) { [weak self] data, stderrLine in
            let parsed = OMPDeviceStorageTools.parseMTPListJSON(data)
            Task { @MainActor [weak self] in
                guard let self, self.browseGeneration == gen else { return }
                self.browseLoading = false
                if let parsed {
                    if let err = parsed.error, !err.isEmpty {
                        self.browseError = err
                        self.mtpItems = []
                    } else {
                        let entries = parsed.entries ?? []
                        var rows = entries.filter { $0.isFolder || $0.mediaKind != nil }
                        rows.sort { a, b in
                            if a.isFolder != b.isFolder { return a.isFolder }
                            return a.name.localizedStandardCompare(b.name) == .orderedAscending
                        }
                        self.mtpItems = rows
                    }
                } else {
                    self.mtpItems = []
                    let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    let detail = !stderrLine.isEmpty ? stderrLine : (!raw.isEmpty ? String(raw.prefix(200)) : "Unable to read Android folder")
                    self.browseError = detail
                }
            }
        }
    }

    func cancelMTPTransfer() {
        mtpTransferToken = UUID()
        if mtpTransferring {
            mtpWorker?.terminateCurrent()
        }
        mtpTransferring = false
        mtpTransferTitle = ""
        mtpTransferProgress = 0
        mtpTransferDetail = ""
    }

    func exportMTPItemToMac(device: OMPMTPDevice, item: OMPMTPItem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        downloadMTPFile(device: device, item: item, dest: dest) { [weak self] result in
            if case .failure(let err) = result {
                self?.browseError = err.localizedDescription
            }
        }
    }

    private func downloadMTPFile(device: OMPMTPDevice, item: OMPMTPItem, dest: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let worker = mtpWorker else {
            completion(.failure(NSError(domain: "OMP.Android", code: -1, userInfo: [NSLocalizedDescriptionKey: "Android helper unavailable"])))
            return
        }
        let token = UUID()
        mtpTransferToken = token
        mtpTransferring = true
        mtpTransferTitle = item.name
        mtpTransferProgress = 0
        mtpTransferDetail = OMPDeviceStorageTools.formatBytes(item.size)
        browseError = ""

        let expectedTotal = item.size
        let cmd = "GET\t\(device.filter)\t\(item.id)\t\(dest.path)"
        worker.send(cmd, progress: { [weak self] cur, tot in
            let denom = tot > 0 ? tot : expectedTotal
            let pct = denom > 0 ? min(1, Double(cur) / Double(denom)) : 0
            let detail = "\(OMPDeviceStorageTools.formatBytes(cur)) / \(OMPDeviceStorageTools.formatBytes(denom))"
            Task { @MainActor [weak self] in
                guard let self, self.mtpTransferToken == token else { return }
                self.mtpTransferProgress = pct
                self.mtpTransferDetail = detail
            }
        }) { [weak self] data, stderrLine in
            let parsed = try? JSONDecoder().decode(OMPMTPTransferResponse.self, from: data)
            Task { @MainActor [weak self] in
                guard let self, self.mtpTransferToken == token else { return }
                self.mtpTransferring = false
                self.mtpTransferProgress = 1
                if parsed?.ok == true, FileManager.default.fileExists(atPath: dest.path) {
                    completion(.success(dest))
                } else {
                    let msg = parsed?.error ?? (!stderrLine.isEmpty ? stderrLine : "Transfer failed")
                    completion(.failure(NSError(domain: "OMP.Android", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
            }
        }
    }

    func clearMTPCache() {
        try? FileManager.default.removeItem(at: OMPDeviceStorageTools.mtpCacheDirectory())
        OMPAndroidThumbnailCache.shared.clear()
    }
}
