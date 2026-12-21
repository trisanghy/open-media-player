import SwiftUI
import AppKit

// Minimalist theme-synchronized button style matching Open Media Player's surface language.
private struct OMPMinimalDeviceButtonStyle: ButtonStyle {
    let accent: Color
    var prominent: Bool = false
    var compact: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let baseFill: Color = destructive
            ? Color.red.opacity(prominent ? 0.22 : 0.12)
            : (prominent ? accent.opacity(0.24) : Color.primary.opacity(0.065))
        let strokeColor: Color = destructive
            ? Color.red.opacity(0.32)
            : (prominent ? accent.opacity(0.45) : Color.primary.opacity(0.10))
        return configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: prominent ? .semibold : .medium))
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 5 : 6.5)
            .background(baseFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(strokeColor, lineWidth: 1).allowsHitTesting(false))
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

// Lazy on-demand thumbnail view for Android photos and videos (no item cap, memory + disk cached).
private struct OMPAndroidThumbnailView: View {
    let deviceID: String
    let objectID: UInt32
    let thumbURL: URL?
    let streamURL: URL?
    let isVideo: Bool
    let fallbackIcon: String
    let accent: Color

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                accent.opacity(0.08)
                Image(systemName: fallbackIcon)
                    .font(.title2)
                    .foregroundStyle(accent)
            }
        }
        .onAppear { loadIfNeeded() }
        .onChange(of: objectID) { _ in
            image = nil
            loadIfNeeded()
        }
    }

    private func loadIfNeeded() {
        if let cached = OMPAndroidThumbnailCache.shared.cachedImage(deviceID: deviceID, objectID: objectID) {
            image = cached
            return
        }
        guard thumbURL != nil || (isVideo && streamURL != nil) else { return }
        OMPAndroidThumbnailCache.shared.load(
            deviceID: deviceID,
            objectID: objectID,
            thumbURL: thumbURL,
            streamURL: streamURL,
            isVideo: isVideo
        ) { loaded in
            if let loaded { image = loaded }
        }
    }
}

extension PlayerView {
    private var androidPlaybackActive: Bool {
        state.current?.url.ompIsAndroidStream == true ||
        state.playbackList.contains(where: { $0.url.ompIsAndroidStream })
    }

    var devicesPanel: some View {
        let strings = I18n.viewTranslations(uiLanguage)
        return VStack(alignment: .leading, spacing: 10) {
            devicesToolbar(strings: strings)
            if deviceStorage.mtpTransferring {
                mtpTransferBanner(strings: strings)
            }
            if !deviceStorage.browseError.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(deviceStorage.browseError).font(.caption).lineLimit(3)
                    Spacer()
                    if case .mtp = deviceStorage.browseTarget {
                        Button(strings.text("Reconnect Android")) {
                            deviceStorage.releaseCameraDaemonAndRescan()
                        }
                        .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, prominent: true, compact: true))
                    }
                    Button { deviceStorage.browseError = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.28), lineWidth: 1).allowsHitTesting(false))
            }
            Divider().opacity(0.5)
            switch deviceStorage.browseTarget {
            case .overview:
                devicesOverview(strings: strings)
            case .volume(let volume, let path):
                volumeBrowserView(volume: volume, path: path, strings: strings)
            case .mtp(let device, let storage, _, let trail):
                mtpBrowserView(device: device, storage: storage, trail: trail, strings: strings)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { deviceStorage.activate() }
        .onDisappear { deviceStorage.deactivate(keepAndroidAlive: androidPlaybackActive) }
        .sheet(isPresented: $showLANConnectSheet) {
            lanConnectSheet(strings: strings)
                .ompPopupSurface(theme: theme, palette: activePalette, model: state.coverState, music: musicBackdropActive, owner: playerHostWindow)
        }
    }

    private func devicesToolbar(strings: I18n.ViewTranslations) -> some View {
        HStack(spacing: 8) {
            if deviceStorage.browseTarget != .overview {
                Button {
                    navigateDeviceBack()
                } label: {
                    Label(strings.text("Back"), systemImage: "chevron.left")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(devicesHeaderTitle(strings: strings)).font(.title2.bold()).lineLimit(1)
                if case .volume(_, let path) = deviceStorage.browseTarget {
                    Text(path.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if case .mtp(let device, _, _, let trail) = deviceStorage.browseTarget {
                    Text(([device.displayName] + trail.map(\.name)).joined(separator: " › "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if case .overview = deviceStorage.browseTarget {
                Button {
                    lanAddressInput = ""
                    showLANConnectSheet = true
                } label: {
                    Label(strings.text("Connect LAN"), systemImage: "network")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
            } else if case .volume(let volume, let path) = deviceStorage.browseTarget {
                Button {
                    _ = deviceStorage.chooseFolderOnVolume(volume, startingAt: path)
                } label: {
                    Label(strings.text("Choose folder…"), systemImage: "folder")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
                Button {
                    if path.standardizedFileURL.path == "/" {
                        if let chosen = deviceStorage.chooseFolderOnVolume(volume, startingAt: volume.url) {
                            state.addScanFolder(chosen.path)
                        }
                    } else {
                        state.addScanFolder(path.path)
                    }
                } label: {
                    Label(strings.text("Add to library"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))

                let playable = filteredDeviceVolumeMedia
                let photos = playable.filter { $0.kind == .photos }
                if photos.count >= 2 {
                    Button {
                        startDeviceFolderSlideshow(photos: photos)
                    } label: {
                        Label(strings.text("Slideshow"), systemImage: "play.rectangle.on.rectangle")
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
                }
                Button {
                    if let first = playable.first { playDeviceMedia(first, in: playable) }
                } label: {
                    Label(strings.text("Play"), systemImage: "play.fill")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, prominent: true))
                .disabled(playable.isEmpty)
            } else if case .mtp(let device, let storage, _, let trail) = deviceStorage.browseTarget {
                let subfolders = deviceStorage.mtpItems.filter { $0.isFolder }
                let androidEntries = filteredAndroidMediaEntries(device: device)
                let androidPhotos = androidEntries.filter { $0.kind == .photos }

                if !subfolders.isEmpty || trail.count > 1 {
                    Menu {
                        if trail.count > 1 {
                            ForEach(Array(trail.dropLast().enumerated()), id: \.element.id) { idx, crumb in
                                Button(strings.text("Go to {0}", crumb.name)) {
                                    deviceStorage.navigateMTPBreadcrumb(device: device, storage: storage, to: idx, currentTrail: trail)
                                }
                            }
                            if !subfolders.isEmpty { Divider() }
                        }
                        ForEach(subfolders) { folder in
                            Button(folder.name) {
                                deviceStorage.openMTPFolder(device: device, storage: storage, folder: folder, currentTrail: trail)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder")
                            Text(strings.text("Choose folder…"))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                if androidPhotos.count >= 2 {
                    Button {
                        startDeviceFolderSlideshow(photos: androidPhotos)
                    } label: {
                        Label(strings.text("Slideshow"), systemImage: "play.rectangle.on.rectangle")
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
                }
                if !androidEntries.isEmpty {
                    Button {
                        if let first = androidEntries.first { playAndroidEntries(first, in: androidEntries) }
                    } label: {
                        Label(strings.text("Play"), systemImage: "play.fill")
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, prominent: true))
                }
                Menu {
                    Button(strings.text("Disconnect Android")) { deviceStorage.disconnectMTP() }
                    Button(strings.text("Clear Android cache")) { deviceStorage.clearMTPCache() }
                    Button(strings.text("Reconnect Android")) { deviceStorage.releaseCameraDaemonAndRescan() }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 30, height: 30)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Button {
                deviceStorage.refreshAll()
            } label: {
                if deviceStorage.mtpScanning || deviceStorage.browseLoading {
                    ProgressView().controlSize(.small).frame(width: 30, height: 30)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 15)).frame(width: 30, height: 30)
                }
            }
            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
            .help(strings.text("Refresh devices"))
            if deviceStorage.browseTarget != .overview {
                Divider().frame(height: 20)
                densityMenu
                icon("square.grid.2x2", "Grid view") { gridView = true }.foregroundStyle(gridView ? accent : Color.secondary)
                icon("list.bullet", "List view") { gridView = false }.foregroundStyle(!gridView ? accent : Color.secondary)
            }
        }
    }

    private func devicesHeaderTitle(strings: I18n.ViewTranslations) -> String {
        switch deviceStorage.browseTarget {
        case .overview:
            return strings.text(deviceCategory == .all ? "Devices & Drives" : deviceCategory.label)
        case .volume(let vol, let path):
            return path == vol.url ? vol.name : path.lastPathComponent
        case .mtp(let device, let storage, _, let trail):
            return trail.last?.name ?? storage.name + " · " + device.displayName
        }
    }

    private func navigateDeviceBack() {
        switch deviceStorage.browseTarget {
        case .overview:
            return
        case .volume(let vol, let path):
            let current = path.standardizedFileURL
            let root = vol.url.standardizedFileURL
            if current == root || current.path.count <= root.path.count {
                deviceStorage.returnToOverview()
            } else {
                deviceStorage.loadVolumeFolder(vol, path: current.deletingLastPathComponent())
            }
        case .mtp(let device, let storage, _, let trail):
            if trail.count <= 1 {
                deviceStorage.returnToOverview()
            } else {
                deviceStorage.navigateMTPBreadcrumb(device: device, storage: storage, to: trail.count - 2, currentTrail: trail)
            }
        }
    }

    private func mtpTransferBanner(strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(accent)
                Text(strings.text("Copying from Android device: {0}", deviceStorage.mtpTransferTitle))
                    .font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                Text(deviceStorage.mtpTransferDetail).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                Button(strings.text("Cancel")) { deviceStorage.cancelMTPTransfer() }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
            }
            ProgressView(value: deviceStorage.mtpTransferProgress, total: 1.0)
                .tint(accent)
        }
        .padding(10)
        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Overview ("This PC" style)

    private func devicesOverview(strings: I18n.ViewTranslations) -> some View {
        let usbVolumes = deviceStorage.volumes.filter { $0.category == .usb }
        let diskVolumes = deviceStorage.volumes.filter { $0.category == .disk }
        let lanVolumes = deviceStorage.volumes.filter { $0.category == .lan }

        return VStack(alignment: .leading, spacing: 10) {
            OMPScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(OMPStorageCategory.allCases) { cat in
                        Button { deviceCategory = cat } label: {
                            OMPLibraryFilterLabel(
                                title: strings.text(cat.label),
                                symbol: cat.icon,
                                selected: deviceCategory == cat,
                                accent: accent
                            ).equatable()
                        }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                    }
                }
            }

            OMPScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if deviceCategory == .all || deviceCategory == .mtp {
                        androidOverviewSection(strings: strings)
                    }
                    if deviceCategory == .all || deviceCategory == .usb {
                        volumeGroupSection(
                            title: strings.text("USB & External"),
                            symbol: "externaldrive.badge.plus",
                            volumes: usbVolumes,
                            emptyText: strings.text("No USB or external drives connected."),
                            strings: strings
                        )
                    }
                    if deviceCategory == .all || deviceCategory == .disk {
                        volumeGroupSection(
                            title: strings.text("Local Disks"),
                            symbol: "internaldrive",
                            volumes: diskVolumes,
                            emptyText: strings.text("No local disks found."),
                            strings: strings
                        )
                    }
                    if deviceCategory == .all || deviceCategory == .lan {
                        lanOverviewSection(mountedLAN: lanVolumes, strings: strings)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func androidOverviewSection(strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(strings.text("Android Devices"), systemImage: "iphone").font(.headline)
                Spacer()
                if deviceStorage.mtpScanning {
                    ProgressView().controlSize(.small)
                }
                Button(strings.text("Rescan Android")) {
                    deviceStorage.refreshMTP(autoReleaseIfBusy: true)
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
                .disabled(deviceStorage.mtpScanning)
            }

            if deviceStorage.mtpBusyDetected && deviceStorage.mtpDevices.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.text("Android device is busy")).font(.caption.weight(.semibold))
                        Text(strings.text("Another macOS process or transfer app is holding the USB connection."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(strings.text("Reconnect Android")) {
                        deviceStorage.releaseCameraDaemonAndRescan()
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, prominent: true, compact: true))
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.25), lineWidth: 1).allowsHitTesting(false))
            }

            if deviceStorage.mtpDevices.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "cable.connector").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strings.text("No Android devices connected")).font(.subheadline.weight(.medium))
                        Text(strings.text("Connect your Android phone via USB, unlock the screen, choose File Transfer, then click Rescan Android."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(strings.text("Reconnect Android")) {
                        deviceStorage.releaseCameraDaemonAndRescan()
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
                }
                .padding(12)
                .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10)], spacing: 10) {
                    ForEach(deviceStorage.mtpDevices) { device in
                        if device.storages.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Image(systemName: "iphone").font(.system(size: 26)).foregroundStyle(accent)
                                        .frame(width: 40, height: 40)
                                        .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.displayName).font(.headline).lineLimit(1)
                                        Text(strings.text("Unlock phone and allow File Transfer"))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(12)
                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
                        } else {
                            ForEach(device.storages) { storage in
                                Button {
                                    deviceStorage.openMTPStorage(device: device, storage: storage)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack(spacing: 10) {
                                            Image(systemName: "iphone").font(.system(size: 26)).foregroundStyle(accent)
                                                .frame(width: 40, height: 40)
                                                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(device.displayName).font(.headline).lineLimit(1)
                                                Text(storage.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                            Text("Android").font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                                .background(accent.opacity(0.16), in: Capsule())
                                        }
                                        if storage.maxCapacity > 0 {
                                            capacityBar(fraction: storage.usedFraction)
                                            Text(OMPDeviceStorageTools.formatCapacity(
                                                free: Int64(min(storage.freeSpace, UInt64(Int64.max))),
                                                total: Int64(min(storage.maxCapacity, UInt64(Int64.max))),
                                                language: uiLanguage
                                            ))
                                            .font(.caption2).foregroundStyle(.secondary)
                                        }
                                        HStack {
                                            Label(strings.text("Browse folders"), systemImage: "folder").font(.caption).foregroundStyle(accent)
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                            }
                        }
                    }
                }
            }
        }
    }

    private func volumeGroupSection(
        title: String,
        symbol: String,
        volumes: [OMPStorageVolume],
        emptyText: String,
        strings: I18n.ViewTranslations
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Text(String(volumes.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            if volumes.isEmpty {
                Text(emptyText).font(.caption).foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10)], spacing: 10) {
                    ForEach(volumes) { volume in
                        volumeCard(volume, strings: strings)
                    }
                }
            }
        }
    }

    private func volumeCard(_ volume: OMPStorageVolume, strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                deviceStorage.openVolume(volume)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: volume.icon).font(.system(size: 24)).foregroundStyle(accent)
                            .frame(width: 40, height: 40)
                            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(volume.name).font(.headline).lineLimit(1)
                            Text((volume.remoteLocation.isEmpty ? volume.url.path : volume.remoteLocation).removingPercentEncoding ?? volume.url.path)
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if !volume.format.isEmpty {
                            Text(volume.format).font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                    }
                    if volume.totalBytes > 0 {
                        capacityBar(fraction: volume.usedFraction)
                        Text(OMPDeviceStorageTools.formatCapacity(free: volume.freeBytes, total: volume.totalBytes, language: uiLanguage))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))

            HStack(spacing: 6) {
                Button {
                    _ = deviceStorage.chooseFolderOnVolume(volume)
                } label: {
                    Label(strings.text("Choose folder…"), systemImage: "folder")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))

                Button {
                    deviceStorage.openVolume(volume)
                } label: {
                    Label(strings.text("Browse"), systemImage: "arrow.right.circle")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))

                Spacer(minLength: 0)

                if volume.ejectable {
                    Button {
                        if let err = deviceStorage.ejectVolume(volume) {
                            deviceStorage.browseError = err
                        }
                    } label: {
                        Image(systemName: "eject.fill")
                    }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
                    .help(strings.text("Eject"))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
        .contextMenu {
            Button(strings.text("Choose folder…")) { _ = deviceStorage.chooseFolderOnVolume(volume) }
            Button(strings.text("Browse")) { deviceStorage.openVolume(volume) }
            Button(strings.text("Add to library")) {
                if volume.url.standardizedFileURL.path == "/" {
                    if let chosen = deviceStorage.chooseFolderOnVolume(volume) {
                        state.addScanFolder(chosen.path)
                    }
                } else {
                    state.addScanFolder(volume.url.path)
                }
            }
            Button(strings.text("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([volume.url]) }
            if volume.ejectable {
                Divider()
                Button(strings.text("Eject")) {
                    if let err = deviceStorage.ejectVolume(volume) {
                        deviceStorage.browseError = err
                    }
                }
            }
        }
    }

    private func lanOverviewSection(mountedLAN: [OMPStorageVolume], strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(strings.text("LAN / Network"), systemImage: "network").font(.headline)
                Spacer()
                Button {
                    lanAddressInput = ""
                    showLANConnectSheet = true
                } label: {
                    Label(strings.text("Connect LAN"), systemImage: "plus")
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
            }

            if !mountedLAN.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10)], spacing: 10) {
                    ForEach(mountedLAN) { volume in
                        volumeCard(volume, strings: strings)
                    }
                }
            }

            if !deviceStorage.lanServers.isEmpty {
                Text(strings.text("Discovered on LAN")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 8)], spacing: 8) {
                    ForEach(deviceStorage.lanServers) { server in
                        HStack(spacing: 10) {
                            Image(systemName: "server.rack").foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(server.serviceType + " · " + (server.address.removingPercentEncoding ?? server.address))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button(strings.text("Connect")) {
                                _ = deviceStorage.connectLAN(address: server.address)
                            }
                            .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
                        }
                        .padding(10)
                        .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(accent.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
                    }
                }
            }

            if !deviceStorage.recentLANAddresses.isEmpty {
                Text(strings.text("Recent LAN addresses")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(deviceStorage.recentLANAddresses, id: \.self) { addr in
                        HStack(spacing: 8) {
                            Image(systemName: "network").foregroundStyle(.secondary)
                            Text(addr.removingPercentEncoding ?? addr).font(.caption).lineLimit(1)
                            Spacer()
                            Button(strings.text("Connect")) {
                                _ = deviceStorage.connectLAN(address: addr)
                            }
                            .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, compact: true))
                            Button {
                                deviceStorage.removeRecentLAN(addr)
                            } label: {
                                Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1).allowsHitTesting(false))
                    }
                }
            }

            if mountedLAN.isEmpty && deviceStorage.lanServers.isEmpty && deviceStorage.recentLANAddresses.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "network").font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.text("No LAN shares mounted yet")).font(.subheadline.weight(.medium))
                        Text(strings.text("Connect to an SMB, AFP, or NFS network share (e.g. smb://192.168.1.10/Media). Mounted shares appear here automatically."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func capacityBar(fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(fraction > 0.9 ? Color.red.opacity(0.85) : accent)
                    .frame(width: max(4, geo.size.width * CGFloat(fraction)))
            }
        }
        .frame(height: 6)
    }

    // MARK: - Filesystem Folder Browser (USB / Disk / LAN — identical UX & thumbnails to main Library)

    private var filteredDeviceVolumeMedia: [MediaEntry] {
        let prepared = LibraryTools.prepareSearch(query)
        return deviceStorage.fsMedia.filter { item in
            (deviceMediaFilter == "all" || item.kind.rawValue == deviceMediaFilter) &&
            (query.isEmpty || LibraryTools.matches(item.name, prepared))
        }
    }

    private var filteredDeviceVolumeFolders: [OMPFilesystemFolder] {
        let prepared = LibraryTools.prepareSearch(query)
        return deviceStorage.fsFolders.filter { query.isEmpty || LibraryTools.matches($0.name, prepared) }
    }

    private func deviceLibraryCellStyle(strings: I18n.ViewTranslations) -> LibraryCellStyle {
        let palette = OMPMusicPalette(theme: theme)
        let cardAccent = palette.accent
        let cardPanel = Color.primary.opacity(0.065)
        return LibraryCellStyle(
            density: CGFloat(safeFileDensity),
            accent: cardAccent,
            panel: cardPanel,
            online: state.onlineMetadata,
            effects: effectsEnabled,
            favoriteTitle: strings.text("Favorites"),
            streamTitle: strings.text("IPTV / Streams"),
            selectedIDs: selectedMedia,
            favoriteIDs: state.favorites,
            keyboardID: keyboardItemID,
            normalFill: LinearGradient(colors: [cardPanel, Color.primary.opacity(0.035)], startPoint: .top, endPoint: .bottomTrailing),
            selectedFill: LinearGradient(colors: [Color.primary.opacity(0.12), Color.primary.opacity(0.075)], startPoint: .top, endPoint: .bottomTrailing),
            selectedRowFill: cardAccent.opacity(0.2)
        )
    }

    private func volumeBrowserView(volume: OMPStorageVolume, path: URL, strings: I18n.ViewTranslations) -> some View {
        let folders = filteredDeviceVolumeFolders
        let media = filteredDeviceVolumeMedia
        let mediaOnly = media.filter { $0.kind != .playlists }
        let style = deviceLibraryCellStyle(strings: strings)
        let scrollKey = "dev-vol:\(path.path):\(deviceMediaFilter):\(gridView ? "g" : "l"):\(query)"

        return VStack(alignment: .leading, spacing: 10) {
            deviceMediaFilterBar(strings: strings, countText: strings.text("{0} folders · {1} media", String(folders.count), String(media.count)))
            if deviceStorage.browseLoading {
                VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if folders.isEmpty && media.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder").font(.largeTitle).foregroundStyle(.secondary)
                    Text(strings.text("No media found")).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let available = max(1, geo.size.width - 24)
                    let gap: CGFloat = style.dense ? 4 : 10
                    let columns = max(1, Int((available + gap) / (158 * style.density)))
                    let tileWidth = max(1, floor((available - CGFloat(columns - 1) * gap) / CGFloat(columns)))
                    let cellGeometry = LibraryGridGeometry(width: tileWidth, dense: style.dense)

                    ScrollViewReader { proxy in
                        OMPScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if !folders.isEmpty {
                                    Text(strings.text("Folders")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8)], spacing: 8) {
                                        ForEach(folders) { folder in
                                            HStack(spacing: 6) {
                                                Button {
                                                    deviceStorage.loadVolumeFolder(volume, path: folder.url)
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        Image(systemName: "folder.fill").foregroundStyle(accent)
                                                        Text(folder.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                                        Spacer(minLength: 0)
                                                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))

                                                Button {
                                                    state.addScanFolder(folder.url.path)
                                                } label: {
                                                    Image(systemName: "plus.circle").font(.caption).foregroundStyle(.secondary)
                                                }
                                                .buttonStyle(.plain)
                                                .help(strings.text("Add to library"))
                                            }
                                            .padding(9)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
                                            .contextMenu {
                                                Button(strings.text("Browse")) { deviceStorage.loadVolumeFolder(volume, path: folder.url) }
                                                Button(strings.text("Add to library")) { state.addScanFolder(folder.url.path) }
                                                Button(strings.text("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                                            }
                                        }
                                    }
                                }

                                if !media.isEmpty {
                                    if !folders.isEmpty {
                                        Text(strings.text("Media files")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    }
                                    if gridView {
                                        LazyVGrid(
                                            columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: gap, alignment: .topLeading), count: columns),
                                            alignment: .leading,
                                            spacing: gap
                                        ) {
                                            ForEach(media) { item in
                                                let selected = style.selectedIDs.contains(item.id)
                                                let favorite = style.favoriteIDs.contains(item.id)
                                                let label = OMPLibraryCellLabel(
                                                    item: item,
                                                    title: state.mediaDisplay(item),
                                                    detail: style.dense ? "" : libraryCellDetail(item, streamTitle: style.streamTitle),
                                                    accent: style.accent,
                                                    online: style.online,
                                                    revision: state.artworkRevision(item.id),
                                                    thumbWidth: cellGeometry.thumbWidth,
                                                    thumbHeight: cellGeometry.thumbHeight,
                                                    grid: true,
                                                    dense: style.dense,
                                                    fixedGridLayout: OMPLibraryCellLayoutEngine.fixed && libraryLayoutDirection == .leftToRight
                                                )
                                                OMPLibraryGridTile(
                                                    label: label,
                                                    width: cellGeometry.width,
                                                    height: cellGeometry.tileHeight,
                                                    padding: cellGeometry.padding,
                                                    selected: selected,
                                                    keyboardSelected: style.keyboardID == item.id,
                                                    favorite: favorite,
                                                    accent: style.accent,
                                                    fill: selected ? style.selectedFill : style.normalFill,
                                                    effectsEnabled: style.effects,
                                                    favoriteTitle: style.favoriteTitle,
                                                    open: { playDeviceMedia(item, in: mediaOnly) },
                                                    toggleFavorite: { state.toggleFavorite(item) },
                                                    menu: { AnyView(songMenu(item, play: { playDeviceMedia(item, in: mediaOnly) })) }
                                                )
                                            }
                                        }
                                    } else {
                                        LazyVStack(spacing: style.dense ? 2 : 5) {
                                            ForEach(media) { item in
                                                let favorite = style.favoriteIDs.contains(item.id)
                                                let label = OMPLibraryCellLabel(
                                                    item: item,
                                                    title: state.mediaDisplay(item),
                                                    detail: libraryCellDetail(item, streamTitle: style.streamTitle),
                                                    accent: style.accent,
                                                    online: style.online,
                                                    revision: state.artworkRevision(item.id),
                                                    thumbWidth: 84 * style.density,
                                                    thumbHeight: 48 * style.density,
                                                    grid: false,
                                                    dense: false,
                                                    fixedGridLayout: false
                                                )
                                                OMPLibraryListCell(
                                                    label: label,
                                                    favorite: favorite,
                                                    fill: style.selectedIDs.contains(item.id) || style.keyboardID == item.id ? style.selectedRowFill : style.panel,
                                                    effectsEnabled: style.effects,
                                                    favoriteTitle: style.favoriteTitle,
                                                    open: { playDeviceMedia(item, in: mediaOnly) },
                                                    toggleFavorite: { state.toggleFavorite(item) },
                                                    menu: { AnyView(songMenu(item, play: { playDeviceMedia(item, in: mediaOnly) })) }
                                                )
                                            }
                                        }
                                    }
                                }
                                Color.clear.frame(height: 0)
                                    .background(OMPLibraryScrollMemory(key: scrollKey, ready: !folders.isEmpty || !media.isEmpty).frame(width: 0, height: 0).allowsHitTesting(false))
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 4)
                        }
                        .onChange(of: keyboardItemID) { id in
                            if let id {
                                var tx = Transaction(animation: nil); tx.disablesAnimations = true
                                withTransaction(tx) { proxy.scrollTo(id, anchor: .center) }
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .background(libraryDensityGesture)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: - Android Folder Browser (Direct HTTP Streaming, Lazy Thumbnails, Full Gestures & Slideshow)

    private func filteredAndroidItems() -> (folders: [OMPMTPItem], files: [OMPMTPItem]) {
        let prepared = LibraryTools.prepareSearch(query)
        let folders = deviceStorage.mtpItems.filter { $0.isFolder && (query.isEmpty || LibraryTools.matches($0.name, prepared)) }
        let files = deviceStorage.mtpItems.filter { item in
            !item.isFolder &&
            (deviceMediaFilter == "all" || item.mediaKind?.rawValue == deviceMediaFilter) &&
            (query.isEmpty || LibraryTools.matches(item.name, prepared))
        }
        return (folders, files)
    }

    private func filteredAndroidMediaEntries(device: OMPMTPDevice) -> [MediaEntry] {
        let (_, files) = filteredAndroidItems()
        return files.compactMap { deviceStorage.androidMediaEntry(device: device, item: $0) }
    }

    private func mtpBrowserView(device: OMPMTPDevice, storage: OMPMTPStorage, trail: [OMPMTPBreadcrumb], strings: I18n.ViewTranslations) -> some View {
        let (folders, files) = filteredAndroidItems()
        let allEntries = files.compactMap { deviceStorage.androidMediaEntry(device: device, item: $0) }
        let entryByObjectID: [UInt32: MediaEntry] = Dictionary(
            uniqueKeysWithValues: files.compactMap { item in
                deviceStorage.androidMediaEntry(device: device, item: item).map { (item.id, $0) }
            }
        )
        let parentKey = trail.last?.id ?? 0
        let scrollKey = "dev-android:\(device.id):\(storage.id):\(parentKey):\(deviceMediaFilter):\(gridView ? "g" : "l"):\(query)"

        return VStack(alignment: .leading, spacing: 10) {
            OMPScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button(strings.text("Devices")) { deviceStorage.returnToOverview() }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(accent)
                    ForEach(Array(trail.enumerated()), id: \.element.id) { index, crumb in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        Button(crumb.name) {
                            deviceStorage.navigateMTPBreadcrumb(device: device, storage: storage, to: index, currentTrail: trail)
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(index == trail.count - 1 ? .semibold : .regular))
                        .foregroundStyle(index == trail.count - 1 ? Color.primary : accent)
                    }
                }
            }
            deviceMediaFilterBar(strings: strings, countText: strings.text("{0} folders · {1} media", String(folders.count), String(files.count)))

            if deviceStorage.browseLoading {
                VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if folders.isEmpty && files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "iphone").font(.largeTitle).foregroundStyle(.secondary)
                    Text(strings.text("No media found")).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    OMPScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !folders.isEmpty {
                                HStack {
                                    Text(strings.text("Folders")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    if files.isEmpty {
                                        Text("· " + strings.text("Select a folder to browse media")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], spacing: 8) {
                                    ForEach(folders) { folder in
                                        Button {
                                            deviceStorage.openMTPFolder(device: device, storage: storage, folder: folder, currentTrail: trail)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: "folder.fill").foregroundStyle(accent)
                                                Text(folder.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                                Spacer(minLength: 0)
                                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                            }
                                            .padding(10)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                    }
                                }
                            }

                            if !files.isEmpty {
                                if !folders.isEmpty {
                                    Text(strings.text("Media files")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                if gridView {
                                    let thumbHeight = max(72, 108 * CGFloat(safeFileDensity))
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 162 * CGFloat(safeFileDensity)), spacing: 10)], spacing: 10) {
                                        ForEach(files) { item in
                                            let entry = entryByObjectID[item.id]
                                            let isKeySelected = entry != nil && keyboardItemID == entry?.id
                                            Button {
                                                if let entry {
                                                    playAndroidEntries(entry, in: allEntries)
                                                }
                                            } label: {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    OMPAndroidThumbnailView(
                                                        deviceID: device.id,
                                                        objectID: item.id,
                                                        thumbURL: (item.mediaKind == .photos || item.mediaKind == .video) ? deviceStorage.androidThumbURL(device: device, item: item) : nil,
                                                        streamURL: item.mediaKind == .video ? deviceStorage.androidStreamURL(device: device, item: item) : nil,
                                                        isVideo: item.mediaKind == .video,
                                                        fallbackIcon: item.mediaKind?.icon ?? "doc",
                                                        accent: accent
                                                    )
                                                    .frame(height: thumbHeight)
                                                    .frame(maxWidth: .infinity)
                                                    .clipped()
                                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                                    Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                                                    Text(item.fileExtension + " · " + OMPDeviceStorageTools.formatBytes(item.size))
                                                        .font(.caption2).foregroundStyle(.secondary)
                                                }
                                                .padding(8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(libraryCardFill(selected: isKeySelected), in: RoundedRectangle(cornerRadius: 10))
                                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(isKeySelected ? 0.65 : 0.15), lineWidth: 1).allowsHitTesting(false))
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                            .id(entry?.id ?? String(item.id))
                                            .contextMenu {
                                                Button(strings.text("Play")) {
                                                    if let entry { playAndroidEntries(entry, in: allEntries) }
                                                }
                                                if item.mediaKind == .photos {
                                                    let photos = allEntries.filter { $0.kind == .photos }
                                                    if photos.count >= 2, let entry {
                                                        Button(strings.text("Slideshow")) {
                                                            startDeviceFolderSlideshow(photos: photos, startingAt: entry)
                                                        }
                                                    }
                                                }
                                                Button(strings.text("Save copy to Mac…")) {
                                                    deviceStorage.exportMTPItemToMac(device: device, item: item)
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    LazyVStack(spacing: 5) {
                                        ForEach(files) { item in
                                            let entry = entryByObjectID[item.id]
                                            let isKeySelected = entry != nil && keyboardItemID == entry?.id
                                            Button {
                                                if let entry {
                                                    playAndroidEntries(entry, in: allEntries)
                                                }
                                            } label: {
                                                HStack(spacing: 10) {
                                                    OMPAndroidThumbnailView(
                                                        deviceID: device.id,
                                                        objectID: item.id,
                                                        thumbURL: (item.mediaKind == .photos || item.mediaKind == .video) ? deviceStorage.androidThumbURL(device: device, item: item) : nil,
                                                        streamURL: item.mediaKind == .video ? deviceStorage.androidStreamURL(device: device, item: item) : nil,
                                                        isVideo: item.mediaKind == .video,
                                                        fallbackIcon: item.mediaKind?.icon ?? "doc",
                                                        accent: accent
                                                    )
                                                    .frame(width: 56 * CGFloat(safeFileDensity), height: 38 * CGFloat(safeFileDensity))
                                                    .clipped()
                                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                                        Text(item.fileExtension + " · " + OMPDeviceStorageTools.formatBytes(item.size))
                                                            .font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "play.circle").foregroundStyle(accent)
                                                }
                                                .padding(.horizontal, 10).padding(.vertical, 6)
                                                .background(libraryCardFill(selected: isKeySelected), in: RoundedRectangle(cornerRadius: 8))
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                            .id(entry?.id ?? String(item.id))
                                            .contextMenu {
                                                Button(strings.text("Play")) {
                                                    if let entry { playAndroidEntries(entry, in: allEntries) }
                                                }
                                                Button(strings.text("Save copy to Mac…")) {
                                                    deviceStorage.exportMTPItemToMac(device: device, item: item)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            Color.clear.frame(height: 0)
                                .background(OMPLibraryScrollMemory(key: scrollKey, ready: !folders.isEmpty || !files.isEmpty).frame(width: 0, height: 0).allowsHitTesting(false))
                        }
                        .padding(.vertical, 4)
                    }
                    .background(libraryDensityGesture)
                    .onChange(of: keyboardItemID) { id in
                        if let id {
                            var tx = Transaction(animation: nil); tx.disablesAnimations = true
                            withTransaction(tx) { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            }
        }
    }

    private func deviceMediaFilterBar(strings: I18n.ViewTranslations, countText: String) -> some View {
        HStack(spacing: 6) {
            ForEach([("all", "All media", "square.stack"), ("video", "Videos", "film"), ("music", "Music", "music.note"), ("photos", "Photos", "photo")], id: \.0) { key, label, glyph in
                Button { deviceMediaFilter = key } label: {
                    OMPLibraryFilterLabel(title: strings.text(label), symbol: glyph, selected: deviceMediaFilter == key, accent: accent).equatable()
                }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
            }
            Spacer()
            Text(countText).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func playDeviceMedia(_ item: MediaEntry, in context: [MediaEntry]) {
        rememberLibraryReturn()
        if item.kind == .playlists {
            state.add([item.url], playFirst: true)
        } else {
            state.select(item, context: context.isEmpty ? [item] : context)
        }
        setLibraryRoute(OMPLibraryRoute(section: "queue", mediaFilter: "all", folderFilter: "", expandedPlayer: true))
        clearMediaSelection()
    }

    private func playAndroidEntries(_ item: MediaEntry, in context: [MediaEntry]) {
        rememberLibraryReturn()
        state.select(item, context: context.isEmpty ? [item] : context)
        setLibraryRoute(OMPLibraryRoute(section: "queue", mediaFilter: "all", folderFilter: "", expandedPlayer: true))
        clearMediaSelection()
    }

    private func startDeviceFolderSlideshow(photos: [MediaEntry], startingAt first: MediaEntry? = nil) {
        guard let target = first ?? photos.first else { return }
        rememberLibraryReturn()
        state.select(target, context: photos)
        setLibraryRoute(OMPLibraryRoute(section: "queue", mediaFilter: "all", folderFilter: "", expandedPlayer: true))
        clearMediaSelection()
        state.startSlideshow(
            interval: slideshowSeconds,
            random: slideshowRandom,
            loop: slideshowRepeat,
            pairPortraits: slideshowPairPortraits,
            effect: preferredSlideshowEffect
        )
    }

    private func lanConnectSheet(strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings.text("Connect to LAN / Network Share")).font(.headline)
            Text(strings.text("Enter an SMB, AFP, or NFS server address. macOS will mount the share and it will appear under LAN / Network."))
                .font(.caption).foregroundStyle(.secondary)
            TextField("smb://192.168.1.10/Movies", text: $lanAddressInput)
                .textFieldStyle(OMPSoftTextFieldStyle())
                .onSubmit {
                    if deviceStorage.connectLAN(address: lanAddressInput) {
                        showLANConnectSheet = false
                    }
                }
            HStack {
                Button(strings.text("Cancel")) { showLANConnectSheet = false }
                    .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent))
                Spacer()
                Button(strings.text("Connect")) {
                    if deviceStorage.connectLAN(address: lanAddressInput) {
                        showLANConnectSheet = false
                    }
                }
                .buttonStyle(OMPMinimalDeviceButtonStyle(accent: accent, prominent: true))
                .disabled(OMPDeviceStorageTools.normalizeLANURL(lanAddressInput) == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
