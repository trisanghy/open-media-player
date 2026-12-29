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

struct TrisanghyEcosystemCredits: View {
    let vietnamese: Bool
    @OMPState private var expanded = false
    @OMPState private var selectedApp = -1
    @OMPState private var copied = ""
    private let apps: [(name:String, repo:String, icon:String, vi:String, en:String, mac:String?, win:String?, macArch:String, winArch:String?)] = [
        (#"Open Media Player"#, #"open-media-player"#, #"music.note"#, #"Trình phát nhạc và quản lý thư viện"#, #"Media player and library"#, #"/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-mac-stable.sh -o "$p"; /bin/bash "$p"'"#, #"powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-windows-stable.ps1').Content))""#, #"Apple Silicon"#, #"x64"#),
        (#"Open IPTV Pro"#, #"open-iptv-pro"#, #"tv"#, #"Xem truyền hình trực tuyến"#, #"Online television"#, #"/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-iptv-pro/main/scripts/install-mac-stable.sh -o "$p"; /bin/bash "$p" electron'"#, #"powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-iptv-pro/main/scripts/install-windows-stable.ps1').Content)) -Edition electron""#, #"Apple Silicon / Intel"#, #"x64"#),
        (#"Keep Screen On"#, #"keep-screen-on-apps-schedule"#, #"display"#, #"Quản lý màn hình và lịch trình"#, #"Screen and schedule management"#, #"/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/keep-screen-on-apps-schedule/main/scripts/INSTALL_MAC_STABLE.sh -o "$p"; /bin/bash "$p"'"#, #"powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/keep-screen-on-apps-schedule/main/scripts/INSTALL_WINDOWS_STABLE.ps1').Content))""#, #"Apple Silicon / Intel"#, #"x64 / ARM64"#),
        (#"UE BOOM Control"#, #"ue-boom-control"#, #"speaker.wave.2"#, #"Quản lý và điều khiển loa"#, #"Speaker control"#, #"/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/ue-boom-control/main/ue-boom-control/scripts/install-mac-stable.sh -o "$p"; /bin/bash "$p"'"#, nil, #"Apple Silicon"#, nil),
        (#"Open Clipboard Pro"#, #"open-clipboard-pro"#, #"clipboard"#, #"Lịch sử và đồng bộ clipboard"#, #"Clipboard history and sync"#, #"/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-clipboard-pro/main/install/macos.sh -o "$p"; /bin/bash "$p" --stable'"#, #"powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-clipboard-pro/main/install/windows.ps1').Content))""#, #"Apple Silicon / Intel"#, #"x64 / x86"#)
    ]
    private func t(_ vi:String,_ en:String)->String { vietnamese ? vi : en }
    private func homepage(_ repo:String) -> URL {
        let paths = ["open-media-player":"/#du-an", "open-iptv-pro":"/projects/open-iptv-pro/", "keep-screen-on-apps-schedule":"/projects/open-awake/", "ue-boom-control":"/ue/", "open-clipboard-pro":"/projects/open-clipboard-pro/"]
        return URL(string:"https://trisanghy.github.io" + (paths[repo] ?? "/"))!
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Button {
                expanded.toggle()
                if !expanded { selectedApp = -1 }
            } label: {
                HStack(spacing:8) {
                    Image(systemName:"info.circle")
                    Text(t("Credits & Khám phá ứng dụng","Credits & Discover apps")).fontWeight(.medium)
                    Spacer(minLength:4)
                    Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.caption)
                }.padding(.horizontal,12).padding(.vertical,11).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.09),lineWidth:1))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).frame(maxWidth:.infinity)
            if expanded {
                Text("Developed by Trisanghy").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Link("GitHub",destination:URL(string:"https://github.com/trisanghy")!)
                    Link(t("Trang chủ","Homepage"),destination:URL(string:"https://trisanghy.github.io/")!)
                }.font(.caption)
                ForEach(apps.indices,id:\.self) { i in
                    let app=apps[i]

                    Button {
                        selectedApp = selectedApp == i ? -1 : i
                    } label: {
                        HStack(spacing:9) {
                            Image(systemName:app.icon).frame(width:24)
                            Text(app.name).fontWeight(.semibold)
                            Spacer(minLength:4)
                            Image(systemName:selectedApp == i ? "chevron.down" : "chevron.right").font(.caption)
                        }.padding(.horizontal,12).padding(.vertical,11).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.09),lineWidth:1))
                    .contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth:.infinity)
                    if selectedApp == i {
                        VStack(alignment:.leading,spacing:8) {
                            Text(t(app.vi,app.en)).font(.caption).foregroundStyle(.secondary)
                            Link("github.com/trisanghy/"+app.repo,destination:URL(string:"https://github.com/trisanghy/"+app.repo)!).font(.caption)
                            Link(t("Trang chủ","Homepage"),destination:homepage(app.repo)).font(.caption)
                            Link("GitHub Releases",destination:URL(string:"https://github.com/trisanghy/"+app.repo+"/releases")!).font(.caption)
                            commandRow("macOS · Stable",app.macArch,app.mac)
                            commandRow("Windows · Stable",app.winArch,app.win)
                        }.padding(.leading, 8).padding(.bottom,6)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func commandRow(_ platform:String,_ arch:String?,_ command:String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(platform + (arch.map { " · " + $0 } ?? "")).font(.caption.weight(.medium))
                Spacer(minLength: 2)
                if let command = command {
                    Button(copied == command ? t("Đã sao chép","Copied") : t("Sao chép lệnh","Copy command")) {
                        let board = NSPasteboard.general
                        board.clearContents()
                        if board.setString(command, forType: .string) { copied = command }
                    }.controlSize(.small)
                }
            }
            if command != nil {
                Text(platform.hasPrefix("macOS")
                    ? t("1. Mở Terminal (⌘ + Space, tìm Terminal). 2. Sao chép lệnh ở trên, dán bằng ⌘ + V và nhấn Return. 3. Chờ cài đặt hoàn tất, làm theo thông báo nếu có.","1. Open Terminal (⌘ + Space, search Terminal). 2. Copy the command above, paste with ⌘ + V and press Return. 3. Wait for installation and follow any prompts.")
                    : t("1. Mở Start, tìm Windows PowerShell rồi mở. 2. Sao chép lệnh ở trên, dán bằng Ctrl + V và nhấn Enter. 3. Chờ cài đặt hoàn tất, làm theo thông báo nếu có.","1. Open Start, search for Windows PowerShell and open it. 2. Copy the command above, paste with Ctrl + V and press Enter. 3. Wait for installation and follow any prompts."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
                Text(t("Chưa phát hành trên nền tảng này","Not released on this platform")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

