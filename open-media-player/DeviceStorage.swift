import Foundation
import AppKit
import Network
import Combine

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
        case .mtp: return "MTP (Android)"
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
        return combo.isEmpty ? "MTP Device" : combo
    }
}

struct OMPMTPDeviceListResponse: Decodable {
    let devices: [OMPMTPDevice]?
    let busyDetected: Bool?
    let busyDevices: [String]?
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
        return result.isEmpty ? "mtp-file" : result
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
        return base.appendingPathComponent("OpenMediaPlayer/MTP", isDirectory: true)
    }

    static func mtpThumbCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("OpenMediaPlayer/MTPThumbs", isDirectory: true)
    }

    static func mtpCachedFileURL(deviceID: String, objectID: UInt32, filename: String) -> URL {
        let safeDev = sanitizeFilename(deviceID.replacingOccurrences(of: ":", with: "_"))
        let safeName = sanitizeFilename(filename)
        return mtpCacheDirectory()
            .appendingPathComponent(safeDev, isDirectory: true)
            .appendingPathComponent("\(objectID)_\(safeName)", isDirectory: false)
    }

    static func pruneMTPCache(maxBytes: Int64 = 2 * 1024 * 1024 * 1024) {
        let root = mtpCacheDirectory()
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentAccessDateKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
        var files: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]),
                  vals.isRegularFile == true else { continue }
            let size = Int64(vals.fileSize ?? 0)
            let date = vals.contentAccessDate ?? vals.contentModificationDate ?? .distantPast
            files.append((url, size, date))
            total += size
        }
        guard total > maxBytes else { return }
        files.sort { $0.date < $1.date }
        for entry in files where total > maxBytes {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

// Persistent line-oriented IPC worker around `omp-mtp-helper serve`.
// Holding one USB MTP session prevents macOS ptpcamerad from re-claiming the phone
// between device discovery and folder clicks, and makes browsing instantaneous.
private final class OMPMTPServeWorker {
    private let executablePath: String
    private let queue = DispatchQueue(label: "org.openprojects.mediaplayer.mtp.worker", qos: .userInitiated)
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
                completion(Data(), "MTP worker released")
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
            return (Data(), err.isEmpty ? "Cannot start MTP helper" : err)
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
            return (Data(), "Invalid MTP IPC pipe")
        }

        do {
            try writer.write(contentsOf: payload)
        } catch {
            terminateCurrent()
            return (Data(), error.localizedDescription)
        }

        // Read until newline from stdout.
        while true {
            if let nl = readBuffer.firstIndex(of: 0x0A) {
                let lineData = Data(readBuffer[..<nl])
                readBuffer.removeSubrange(...nl)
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
                return (Data(), err.isEmpty ? "MTP helper exited unexpectedly" : err)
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

    @Published var browseTarget: OMPDeviceBrowseTarget = .overview
    @Published var browseLoading: Bool = false
    @Published var browseError: String = ""
    @Published var fsFolders: [OMPFilesystemFolder] = []
    @Published var fsMedia: [MediaEntry] = []
    @Published var mtpItems: [OMPMTPItem] = []
    @Published var mtpThumbs: [UInt32: NSImage] = [:]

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
    private var mtpThumbTask: Task<Void, Never>?
    private var mtpTransferToken = UUID()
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
        refreshVolumes()
        startLANDiscovery()
        refreshMTP()
    }

    func deactivate() {
        guard activeMonitoring else { return }
        activeMonitoring = false
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        stopLANDiscovery()
        mtpThumbTask?.cancel()
        mtpThumbTask = nil
        // Release USB claim cleanly when leaving Devices view so other apps are never blocked.
        if !mtpTransferring {
            mtpWorker?.stop()
        }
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
            refreshMTP()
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
            fsFolders = []
            fsMedia = []
        }
    }

    func ejectVolume(_ volume: OMPStorageVolume) -> String? {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
            if case .volume(let current, _) = browseTarget, current.id == volume.id {
                browseTarget = .overview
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
        mtpThumbTask?.cancel()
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

    // MARK: - Native MTP Engine (Persistent Darwin IOKit Session)

    func refreshMTP() {
        guard let worker = mtpWorker else {
            mtpHelperAvailable = false
            mtpDevices = []
            mtpStatusMessage = "MTP helper not bundled"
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
                    self.mtpDevices = devices
                    self.mtpBusyDetected = parsed.busyDetected ?? false
                    if let err = parsed.error, !err.isEmpty {
                        self.mtpStatusMessage = err
                    } else if devices.isEmpty && (parsed.busyDetected == true) {
                        self.mtpStatusMessage = "MTP device busy"
                    }
                } else {
                    self.mtpDevices = []
                    self.mtpBusyDetected = false
                    let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    self.mtpStatusMessage = !stderrLine.isEmpty ? stderrLine : raw
                }
            }
        }
    }

    func disconnectMTP() {
        mtpThumbTask?.cancel()
        mtpThumbTask = nil
        cancelMTPTransfer()
        mtpWorker?.stop()
        if case .mtp = browseTarget {
            browseTarget = .overview
            mtpItems = []
        }
    }

    func releaseCameraDaemonAndRescan() {
        mtpWorker?.terminateCurrent()
        Task.detached(priority: .userInitiated) { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = ["ptpcamerad"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
            p.waitUntilExit()
            try? await Task.sleep(nanoseconds: 500_000_000)
            await MainActor.run { [weak self] in
                self?.refreshMTP()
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
        mtpThumbTask?.cancel()
        mtpThumbTask = nil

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
                        self.prefetchMTPThumbnails(device: device, items: rows, generation: gen)
                    }
                } else {
                    self.mtpItems = []
                    let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let detail = !stderrLine.isEmpty ? stderrLine : (!raw.isEmpty ? String(raw.prefix(200)) : "Unable to read MTP folder")
                    self.browseError = detail
                }
            }
        }
    }

    private func prefetchMTPThumbnails(device: OMPMTPDevice, items: [OMPMTPItem], generation: UUID) {
        guard let worker = mtpWorker else { return }
        let candidates = Array(items.filter { !$0.isFolder && $0.hasThumb && ($0.mediaKind == .photos || $0.mediaKind == .video) }.prefix(36))
        guard !candidates.isEmpty else { return }
        let thumbDir = OMPDeviceStorageTools.mtpThumbCacheDirectory()
            .appendingPathComponent(OMPDeviceStorageTools.sanitizeFilename(device.id.replacingOccurrences(of: ":", with: "_")), isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)

        mtpThumbTask = Task { [weak self] in
            for item in candidates {
                guard !Task.isCancelled, let self else { return }
                let stillSame = await MainActor.run { self.browseGeneration == generation && !self.mtpTransferring }
                guard stillSame else { return }
                let dest = thumbDir.appendingPathComponent("\(item.id).jpg")
                if !FileManager.default.fileExists(atPath: dest.path) {
                    let cmd = "THUMB\t\(device.filter)\t\(item.id)\t\(dest.path)"
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        worker.send(cmd) { _, _ in cont.resume() }
                    }
                }
                guard !Task.isCancelled else { return }
                if let img = NSImage(contentsOf: dest) {
                    await MainActor.run { [weak self] in
                        guard let self, self.browseGeneration == generation else { return }
                        self.mtpThumbs[item.id] = img
                    }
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

    func fetchMTPItemToCache(device: OMPMTPDevice, item: OMPMTPItem, onReady: @escaping (URL) -> Void) {
        let dest = OMPDeviceStorageTools.mtpCachedFileURL(deviceID: device.id, objectID: item.id, filename: item.name)
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            let existingSize = UInt64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if existingSize > 0 && (item.size == 0 || existingSize == item.size) {
                onReady(dest)
                return
            }
        }
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        downloadMTPFile(device: device, item: item, dest: dest) { [weak self] result in
            Task.detached(priority: .utility) { OMPDeviceStorageTools.pruneMTPCache() }
            if case .success(let url) = result {
                onReady(url)
            } else if case .failure(let err) = result {
                self?.browseError = err.localizedDescription
            }
        }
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
            completion(.failure(NSError(domain: "OMP.MTP", code: -1, userInfo: [NSLocalizedDescriptionKey: "MTP helper unavailable"])))
            return
        }
        mtpThumbTask?.cancel()
        mtpThumbTask = nil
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
                    let msg = parsed?.error ?? (!stderrLine.isEmpty ? stderrLine : "MTP transfer failed")
                    completion(.failure(NSError(domain: "OMP.MTP", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
            }
        }
    }

    func clearMTPCache() {
        try? FileManager.default.removeItem(at: OMPDeviceStorageTools.mtpCacheDirectory())
        try? FileManager.default.removeItem(at: OMPDeviceStorageTools.mtpThumbCacheDirectory())
        mtpThumbs.removeAll()
    }
}
