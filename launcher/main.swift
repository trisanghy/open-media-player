import AppKit
import Foundation

final class Launcher: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:630,height:470),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let appInfo = NSTextField(labelWithString:"ASO2: đang kiểm tra…")
    let launcherInfo = NSTextField(labelWithString:"Launcher: đang kiểm tra…")
    let status = NSTextField(wrappingLabelWithString:"Sẵn sàng.")
    let progress = NSProgressIndicator()
    let log = NSTextView()
    var controls:[NSButton] = []
    var process:Process?
    var logURL:URL?
    var timer:Timer?
    var mode = ""
    var appLatest = ""
    var launcherLatest = ""
    var lastLog = ""
    let home = FileManager.default.homeDirectoryForCurrentUser
    var launcherVersion:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?" }
    func installedApp() -> URL? {
        for u in [URL(fileURLWithPath:"/Applications/ASO2.app"),home.appendingPathComponent("Applications/ASO2.app")] {
            if Bundle(url:u)?.bundleIdentifier == "com.trisanghy.aso2" { return u }
        }
        return nil
    }
    func installedVersion() -> String {
        guard let u=installedApp() else {return "Chưa cài"}
        return Bundle(url:u)?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu=NSMenu(); let item=NSMenuItem(); let submenu=NSMenu()
        submenu.addItem(withTitle:"Thoát ASO2 Launcher",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.submenu=submenu;menu.addItem(item);NSApp.mainMenu=menu
        window.title="ASO2 Launcher "+launcherVersion
        window.isReleasedWhenClosed=false
        let heading=NSTextField(labelWithString:"ASO2 Launcher");heading.font = .systemFont(ofSize:26,weight:.bold)
        let desc=NSTextField(wrappingLabelWithString:"Cài đặt, mở và cập nhật ASO2. Launcher có phiên bản riêng.")
        desc.textColor = .secondaryLabelColor
        func button(_ title:String,_ action:Selector)->NSButton {let b=NSButton(title:title,target:self,action:action);controls.append(b);return b}
        let appRow=NSStackView(views:[button("Mở ASO2",#selector(openApp)),button("Cài / cập nhật ASO2",#selector(updateApp))])
        let launcherRow=NSStackView(views:[button("Kiểm tra bản mới",#selector(check)),button("Cập nhật Launcher",#selector(updateLauncher))])
        for row in [appRow,launcherRow] {row.distribution = .fillEqually;row.spacing=8}
        progress.minValue=0;progress.maxValue=100;progress.isIndeterminate=false;progress.style = .bar
        log.isEditable=false;log.isSelectable=true;log.font = .monospacedSystemFont(ofSize:11,weight:.regular)
        let scroll=NSScrollView();scroll.documentView=log;scroll.hasVerticalScroller=true;scroll.borderType = .bezelBorder
        log.isVerticallyResizable=true;log.isHorizontallyResizable=false
        log.autoresizingMask=[.width];log.textContainer?.widthTracksTextView=true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant:150).isActive=true
        let stack=NSStackView(views:[heading,desc,appInfo,appRow,launcherInfo,launcherRow,progress,status,scroll])
        stack.orientation = .vertical;stack.alignment = .leading;stack.spacing=11;stack.translatesAutoresizingMaskIntoConstraints=false
        let content=NSView();window.contentView=content;content.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:20),stack.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-20),stack.topAnchor.constraint(equalTo:content.topAnchor,constant:18),stack.bottomAnchor.constraint(equalTo:content.bottomAnchor,constant:-18)])
        for v in [desc,appRow,launcherRow,progress,status,scroll] as [NSView] {v.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true}
        window.center();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        refresh();check()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {process == nil}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if process != nil && mode != "launcher" {status.stringValue="Đang cập nhật; hãy đợi hoàn tất.";return .terminateCancel}
        return .terminateNow
    }
    func refresh(){
        appInfo.stringValue="ASO2: "+installedVersion()+(appLatest.isEmpty ? "" : "  →  "+appLatest)
        launcherInfo.stringValue="Launcher: "+launcherVersion+(launcherLatest.isEmpty ? "" : "  →  "+launcherLatest)
    }
    @objc func openApp(){if let u=installedApp(){NSWorkspace.shared.open(u)}else{updateApp()}}
    @objc func check(){run("check")}
    @objc func updateApp(){run("app")}
    @objc func updateLauncher(){run("launcher")}
    func run(_ action:String){
        guard process == nil,let worker=Bundle.main.url(forResource:"worker",withExtension:"sh") else{return}
        let dir=home.appendingPathComponent("Library/Caches/ASO2Launcher")
        do{
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let file=dir.appendingPathComponent(UUID().uuidString+".log")
            guard FileManager.default.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600]) else{throw CocoaError(.fileWriteUnknown)}
            let handle=try FileHandle(forWritingTo:file)
            let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/bash");p.arguments=[worker.path,action]
            p.standardOutput=handle;p.standardError=handle;p.standardInput=FileHandle.nullDevice
            try p.run();try? handle.close()
            logURL=file;process=p;mode=action;lastLog="";log.string="";progress.doubleValue=0
            controls.forEach{$0.isEnabled=false};status.stringValue="Đang thực hiện…"
            timer=Timer.scheduledTimer(withTimeInterval:0.3,repeats:true){[weak self] _ in self?.poll()}
        }catch{status.stringValue="Không chạy được trình cập nhật: "+error.localizedDescription}
    }
    func poll(){
        guard let p=process,let url=logURL else{return}
        if let data=try? Data(contentsOf:url) {
            let text=String(decoding:data.suffix(100000),as:UTF8.self)
            if text != lastLog {
                lastLog=text
                let lines=text.components(separatedBy:.newlines)
                for line in lines {
                    if line.hasPrefix("ASO2_AVAILABLE="){appLatest=String(line.dropFirst(15))}
                    if line.hasPrefix("LAUNCHER_AVAILABLE="){launcherLatest=String(line.dropFirst(19))}
                    if let range=line.range(of:#"\[Tổng\s+([0-9]+)%\]"#,options:.regularExpression){
                        let digits=line[range].filter{$0.isASCII && $0.isNumber}
                        if let n=Double(digits){progress.doubleValue=n;status.stringValue=line}
                    }
                }
                log.string=text.replacingOccurrences(of:"\r",with:"\n")
                log.scrollRangeToVisible(NSRange(location:(log.string as NSString).length,length:0))
                refresh()
            }
        }
        if !p.isRunning {
            timer?.invalidate();timer=nil;process=nil
            controls.forEach{$0.isEnabled=true}
            if p.terminationStatus==0{progress.doubleValue=100;status.stringValue="Hoàn tất."}
            else{status.stringValue="Chưa hoàn tất. Xem nhật ký lỗi bên dưới."}
            refresh()
        }
    }
}
let app=NSApplication.shared
let delegate=Launcher()
app.delegate=delegate
app.run()
