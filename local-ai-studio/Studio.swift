import SwiftUI
import AppKit
final class Studio: ObservableObject {
    @Published var phase = "STARTING"
    @Published var detail = "Đang kết nối"
    @Published var task = ""
    @Published var paused = false
    @Published var lastResult = "Chưa có kết quả"
    private var worker: Process?
    private var timer: Timer?
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OMP Local AI Studio")
    init() {
        paused = FileManager.default.fileExists(atPath: root.appendingPathComponent("paused").path)
        start()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func start() {
        guard worker?.isRunning != true, let script = Bundle.main.url(forResource: "worker", withExtension: "py") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", script.path]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        do { try p.run(); worker = p } catch { detail = "Không khởi động được Python: \(error.localizedDescription)" }
    }
    func refresh() {
        if let data = try? Data(contentsOf: root.appendingPathComponent("status.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            phase = json["phase"] as? String ?? "UNKNOWN"
            detail = json["detail"] as? String ?? ""
            task = json["task"] as? String ?? ""
        }
        if let data = try? Data(contentsOf: root.appendingPathComponent("last_result.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            lastResult = (json["id"] as? String ?? "") + " · " + (json["status"] as? String ?? "")
        }
        if worker?.isRunning == false { start() }
    }
    func toggle() {
        let p = root.appendingPathComponent("paused")
        if paused { try? FileManager.default.removeItem(at: p) }
        else { _ = FileManager.default.createFile(atPath: p.path, contents: Data()) }
        paused = FileManager.default.fileExists(atPath: p.path)
    }
}
@main struct LocalStudioApp: App {
    @StateObject private var studio = Studio()
    var body: some Scene {
        WindowGroup("OMP Local AI Studio") {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Image(systemName: "cpu").font(.system(size: 38))
                    VStack(alignment: .leading) {
                        Text("OMP Local AI Studio").font(.title2.bold())
                        Text("Qwen3 4B · Ollama · 0 phí API").foregroundColor(.secondary)
                    }
                    Spacer()
                }
                Divider()
                Text(studio.phase).font(.title3.monospaced().bold())
                Text(studio.detail).fixedSize(horizontal: false, vertical: true)
                Text("Nhiệm vụ: " + (studio.task.isEmpty ? "—" : studio.task)).foregroundColor(.secondary)
                Text("Kết quả gần nhất: " + studio.lastResult).font(.caption)
                Text("Nhánh: experiment/omp-local-agent").font(.caption)
                Spacer()
                HStack {
                    Button(studio.paused ? "Tiếp tục" : "Tạm dừng sau nhiệm vụ") { studio.toggle() }
                    Button("Mở thư mục log") { NSWorkspace.shared.open(studio.root) }
                    Button("GitHub") { if let url = URL(string:"https://github.com/trisanghy/open-media-player/tree/experiment/omp-local-agent/local-ai-studio") { NSWorkspace.shared.open(url) } }
                }
                Text("Gửi yêu cầu bằng ChatGPT qua GitHub. Không tự cấp quyền hệ thống; không chạy lệnh từ chat.").font(.caption).foregroundColor(.secondary)
            }.padding(26).frame(minWidth: 560, minHeight: 330)
        }
    }
}
