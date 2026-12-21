import SwiftUI
import AppKit

extension PlayerView {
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
                        Button(strings.text("Release macOS Camera process")) {
                            deviceStorage.releaseCameraDaemonAndRescan()
                        }.controlSize(.small)
                    }
                    Button { deviceStorage.browseError = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }
            Divider()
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
        .onDisappear { deviceStorage.deactivate() }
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
            } else if case .volume(let volume, let path) = deviceStorage.browseTarget {
                Button {
                    _ = deviceStorage.chooseFolderOnVolume(volume, startingAt: path)
                } label: {
                    Label(strings.text("Choose folder…"), systemImage: "folder.badge.questionmark")
                }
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
                let playable = filteredDeviceVolumeMedia
                Button {
                    if let first = playable.first { playDeviceMedia(first, in: playable) }
                } label: {
                    Label(strings.text("Play"), systemImage: "play.fill")
                }.disabled(playable.isEmpty)
            } else if case .mtp(let device, let storage, _, let trail) = deviceStorage.browseTarget {
                let subfolders = deviceStorage.mtpItems.filter { $0.isFolder }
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
                        Label(strings.text("Choose folder…"), systemImage: "folder")
                    }
                    .menuStyle(.borderlessButton)
                }
                Menu {
                    Button(strings.text("Disconnect MTP")) { deviceStorage.disconnectMTP() }
                    Button(strings.text("Clear MTP cache")) { deviceStorage.clearMTPCache() }
                    Button(strings.text("Release macOS Camera process")) { deviceStorage.releaseCameraDaemonAndRescan() }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 28, height: 28)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            Button {
                deviceStorage.refreshAll()
            } label: {
                if deviceStorage.mtpScanning || deviceStorage.browseLoading {
                    ProgressView().controlSize(.small).frame(width: 28, height: 28)
                } else {
                    Image(systemName: "arrow.clockwise").frame(width: 28, height: 28)
                }
            }
            .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
            .help(strings.text("Refresh devices"))
            if deviceStorage.browseTarget != .overview {
                Divider().frame(height: 20)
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
                deviceStorage.browseTarget = .overview
            } else {
                deviceStorage.loadVolumeFolder(vol, path: current.deletingLastPathComponent())
            }
        case .mtp(let device, let storage, _, let trail):
            if trail.count <= 1 {
                deviceStorage.browseTarget = .overview
            } else {
                deviceStorage.navigateMTPBreadcrumb(device: device, storage: storage, to: trail.count - 2, currentTrail: trail)
            }
        }
    }

    private func mtpTransferBanner(strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(accent)
                Text(strings.text("Loading from MTP device: {0}", deviceStorage.mtpTransferTitle))
                    .font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                Text(deviceStorage.mtpTransferDetail).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                Button(strings.text("Cancel")) { deviceStorage.cancelMTPTransfer() }.controlSize(.small)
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
                        mtpOverviewSection(strings: strings)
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

    private func mtpOverviewSection(strings: I18n.ViewTranslations) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(strings.text("MTP (Android)"), systemImage: "iphone").font(.headline)
                Spacer()
                if deviceStorage.mtpScanning {
                    ProgressView().controlSize(.small)
                }
                Button(strings.text("Rescan MTP")) { deviceStorage.refreshMTP() }
                    .controlSize(.small)
                    .disabled(deviceStorage.mtpScanning)
            }

            if deviceStorage.mtpBusyDetected {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.text("Android / MTP device is busy")).font(.caption.weight(.semibold))
                        Text(strings.text("macOS Camera daemon (ptpcamerad) or another MTP app is holding the USB connection."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(strings.text("Release macOS Camera process")) {
                        deviceStorage.releaseCameraDaemonAndRescan()
                    }.buttonStyle(OMPSidebarActionStyle(prominent: true))
                }
                .padding(10)
                .background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            }

            if deviceStorage.mtpDevices.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "cable.connector").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strings.text("No MTP devices connected")).font(.subheadline.weight(.medium))
                        Text(strings.text("Connect your Android phone via USB, unlock the screen, choose File Transfer (MTP), then click Rescan MTP."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(strings.text("Release macOS Camera process")) {
                        deviceStorage.releaseCameraDaemonAndRescan()
                    }.controlSize(.small)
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
                                        Text(strings.text("Unlock phone and allow File Transfer (MTP)"))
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
                                            Text("MTP").font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(accent.opacity(0.18), in: Capsule())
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
        VStack(alignment: .leading, spacing: 8) {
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
                            Text(volume.remoteLocation.isEmpty ? volume.url.path : volume.remoteLocation)
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if !volume.format.isEmpty {
                            Text(volume.format).font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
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
                    Label(strings.text("Choose folder…"), systemImage: "folder.badge.questionmark").font(.caption)
                }.controlSize(.small)

                Button {
                    deviceStorage.openVolume(volume)
                } label: {
                    Label(strings.text("Browse"), systemImage: "folder").font(.caption)
                }.controlSize(.small)

                Spacer(minLength: 0)

                if volume.ejectable {
                    Button {
                        if let err = deviceStorage.ejectVolume(volume) {
                            deviceStorage.browseError = err
                        }
                    } label: {
                        Image(systemName: "eject.fill").font(.caption)
                    }
                    .controlSize(.small)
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
                }.controlSize(.small)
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8)], spacing: 8) {
                    ForEach(deviceStorage.lanServers) { server in
                        HStack(spacing: 10) {
                            Image(systemName: "server.rack").foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(server.serviceType + " · " + server.address).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button(strings.text("Connect")) {
                                _ = deviceStorage.connectLAN(address: server.address)
                            }.controlSize(.small)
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
                            Text(addr).font(.caption).lineLimit(1)
                            Spacer()
                            Button(strings.text("Connect")) {
                                _ = deviceStorage.connectLAN(address: addr)
                            }.controlSize(.small)
                            Button {
                                deviceStorage.removeRecentLAN(addr)
                            } label: {
                                Image(systemName: "xmark").font(.caption2)
                            }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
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

    // MARK: - Filesystem Folder Browser (USB / Disk / LAN)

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

    private func volumeBrowserView(volume: OMPStorageVolume, path: URL, strings: I18n.ViewTranslations) -> some View {
        let folders = filteredDeviceVolumeFolders
        let media = filteredDeviceVolumeMedia
        let mediaOnly = media.filter { $0.kind != .playlists }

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
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170 * CGFloat(safeFileDensity)), spacing: 10)], spacing: 10) {
                                    ForEach(media) { item in
                                        Button {
                                            playDeviceMedia(item, in: mediaOnly)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                HStack {
                                                    Image(systemName: item.kind.icon).font(.title2).foregroundStyle(accent)
                                                    Spacer()
                                                    Text(item.url.pathExtension.uppercased()).font(.caption2).foregroundStyle(.secondary)
                                                }
                                                .frame(height: 44)
                                                .padding(.horizontal, 10)
                                                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                                Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                                                Text(fileFacts.sizeLabel(mediaFileSize(item))).font(.caption2).foregroundStyle(.secondary)
                                            }
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
                                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                        .contextMenu { songMenu(item, play: { playDeviceMedia(item, in: mediaOnly) }) }
                                    }
                                }
                            } else {
                                LazyVStack(spacing: 5) {
                                    ForEach(media) { item in
                                        Button {
                                            playDeviceMedia(item, in: mediaOnly)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: item.kind.icon).foregroundStyle(accent)
                                                    .frame(width: 30, height: 30)
                                                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                                    Text(item.url.pathExtension.uppercased() + " · " + fileFacts.sizeLabel(mediaFileSize(item)))
                                                        .font(.caption2).foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Image(systemName: "play.circle").foregroundStyle(accent)
                                            }
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                        .contextMenu { songMenu(item, play: { playDeviceMedia(item, in: mediaOnly) }) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - MTP Folder Browser (Android / Camera USB)

    private func mtpBrowserView(device: OMPMTPDevice, storage: OMPMTPStorage, trail: [OMPMTPBreadcrumb], strings: I18n.ViewTranslations) -> some View {
        let prepared = LibraryTools.prepareSearch(query)
        let folders = deviceStorage.mtpItems.filter { $0.isFolder && (query.isEmpty || LibraryTools.matches($0.name, prepared)) }
        let files = deviceStorage.mtpItems.filter { item in
            !item.isFolder &&
            (deviceMediaFilter == "all" || item.mediaKind?.rawValue == deviceMediaFilter) &&
            (query.isEmpty || LibraryTools.matches(item.name, prepared))
        }

        return VStack(alignment: .leading, spacing: 10) {
            OMPScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button(strings.text("Devices")) { deviceStorage.browseTarget = .overview }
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
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170 * CGFloat(safeFileDensity)), spacing: 10)], spacing: 10) {
                                    ForEach(files) { item in
                                        Button {
                                            playMTPItem(device: device, item: item)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                ZStack {
                                                    if let thumb = deviceStorage.mtpThumbs[item.id] {
                                                        Image(nsImage: thumb).resizable().scaledToFill()
                                                    } else {
                                                        accent.opacity(0.08)
                                                        Image(systemName: item.mediaKind?.icon ?? "doc")
                                                            .font(.title2).foregroundStyle(accent)
                                                    }
                                                }
                                                .frame(height: 92)
                                                .frame(maxWidth: .infinity)
                                                .clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                                                Text(item.fileExtension + " · " + OMPDeviceStorageTools.formatBytes(item.size))
                                                    .font(.caption2).foregroundStyle(.secondary)
                                            }
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 10))
                                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                        .contextMenu {
                                            Button(strings.text("Play")) { playMTPItem(device: device, item: item) }
                                            Button(strings.text("Save copy to Mac…")) { deviceStorage.exportMTPItemToMac(device: device, item: item) }
                                        }
                                    }
                                }
                            } else {
                                LazyVStack(spacing: 5) {
                                    ForEach(files) { item in
                                        Button {
                                            playMTPItem(device: device, item: item)
                                        } label: {
                                            HStack(spacing: 10) {
                                                if let thumb = deviceStorage.mtpThumbs[item.id] {
                                                    Image(nsImage: thumb).resizable().scaledToFill()
                                                        .frame(width: 44, height: 32).clipped()
                                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                                } else {
                                                    Image(systemName: item.mediaKind?.icon ?? "doc").foregroundStyle(accent)
                                                        .frame(width: 32, height: 32)
                                                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                                                }
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                                    Text(item.fileExtension + " · " + OMPDeviceStorageTools.formatBytes(item.size))
                                                        .font(.caption2).foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Image(systemName: "play.circle").foregroundStyle(accent)
                                            }
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(libraryCardFill(), in: RoundedRectangle(cornerRadius: 8))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled: effectsEnabled))
                                        .contextMenu {
                                            Button(strings.text("Play")) { playMTPItem(device: device, item: item) }
                                            Button(strings.text("Save copy to Mac…")) { deviceStorage.exportMTPItemToMac(device: device, item: item) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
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

    private func playMTPItem(device: OMPMTPDevice, item: OMPMTPItem) {
        deviceStorage.fetchMTPItemToCache(device: device, item: item) { localURL in
            rememberLibraryReturn()
            if MediaKind.classify(localURL) == .playlists {
                state.add([localURL], playFirst: true)
            } else {
                let entry = MediaEntry(url: localURL, title: item.name)
                state.select(entry, context: [entry])
            }
            setLibraryRoute(OMPLibraryRoute(section: "queue", mediaFilter: "all", folderFilter: "", expandedPlayer: true))
            clearMediaSelection()
        }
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
                Spacer()
                Button(strings.text("Connect")) {
                    if deviceStorage.connectLAN(address: lanAddressInput) {
                        showLANConnectSheet = false
                    }
                }
                .buttonStyle(OMPSidebarActionStyle(prominent: true))
                .disabled(OMPDeviceStorageTools.normalizeLANURL(lanAddressInput) == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
