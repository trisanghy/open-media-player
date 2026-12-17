import SwiftUI
import Combine
import AppKit

// Per-dialog draft, independent of PlayerView invalidation.
final class OMPSongEditorState:ObservableObject{
    @Published var editingSong:MediaEntry?
    @Published var manualTitle:String = ""
    @Published var manualArtist:String = ""
    @Published var lyricResults:[OMPManualLyric] = []
    @Published var lyricSearching:Bool = false
    @Published var lyricSearchMessage:String = ""
    @Published var lyricSelectedID:String?
    @Published var lyricUseTiming:Bool = false
    var manualLyricTask:Task<Void,Never>?
    @Published var importedLyricText:String = ""
    @Published var importedLyricMessage:String = ""
    @Published var sharingLyrics:Bool = false
    @Published var copiedLyricPrompt:Bool = false
    @Published var lightLyricsBusy:Bool = false
    @Published var lyricQuery:String = ""
    @Published var coverQuery:String = ""
    @Published var coverResults:[OMPManualCover] = []
    var coverTask:Task<Void,Never>?
    @Published var coverBusy:Bool = false
    @Published var coverMessage:String = ""
    @Published var editorTab:String = "lyrics"
    @Published var editorCover:NSImage?
    func binding<Value>(_ key:ReferenceWritableKeyPath<OMPSongEditorState,Value>)->Binding<Value>{
        Binding(get:{self[keyPath:key]},set:{self[keyPath:key]=$0})
    }
}
struct OMPSongEditorRoot<Content:View>:View{
    @ObservedObject var model:OMPSongEditorState
    @ViewBuilder var content:()->Content
    var body:some View{content()}
}
