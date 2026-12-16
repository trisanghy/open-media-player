import AppKit
import CoreGraphics
let pid = pid_t(CommandLine.arguments[1])!
if let app=NSRunningApplication(processIdentifier:pid){ _=app.activate(options:[.activateAllWindows]) }
let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
for w in windows {
 guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
 let bounds=w[kCGWindowBounds as String] as? [String:Any],
 (bounds["Width"] as? NSNumber)?.intValue ?? 0 >= 800,
 (bounds["Height"] as? NSNumber)?.intValue ?? 0 >= 500,
 let id=w[kCGWindowNumber as String] as? NSNumber else {continue}
 print(id);exit(0)
}
exit(1)
