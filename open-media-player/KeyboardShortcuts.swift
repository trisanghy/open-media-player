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

private typealias OMPState<Value> = SwiftUI.State<Value>

enum OMPKeyAction:String,CaseIterable,Identifiable{
    case toggle,stop,back,forward,previous,next,fullscreen,volumeUp,volumeDown,mute,lyrics,spectrum
    var id:String{rawValue}
    var title:String{switch self{
        case .toggle:return "Play / Pause";case .stop:return "Stop";case .back:return "Previous / hold ← to seek backward 5 seconds";case .forward:return "Next / hold → to seek forward 5 seconds";case .previous:return "Previous";case .next:return "Next";case .fullscreen:return "Fullscreen";case .volumeUp:return "Volume up";case .volumeDown:return "Volume down";case .mute:return "Mute";case .lyrics:return "Lyrics";case .spectrum:return "Toggle spectrum"
    }}
    var vi:String{switch self{
        case .toggle:return "Phát / Tạm dừng";case .stop:return "Dừng phát";case .back:return "Tệp trước / giữ ← để tua lùi 5 giây";case .forward:return "Tệp tiếp / giữ → để tua tới 5 giây";case .previous:return "Bài / tệp trước";case .next:return "Bài / tệp tiếp";case .fullscreen:return "Bật / thoát toàn màn hình";case .volumeUp:return "Tăng âm lượng";case .volumeDown:return "Giảm âm lượng";case .mute:return "Tắt / bật tiếng";case .lyrics:return "Ẩn / hiện lời nhạc";case .spectrum:return "Bật / tắt Spectrum"
    }}
    var repeats:Bool{self == .back || self == .forward || self == .volumeUp || self == .volumeDown || self == .next || self == .previous}
}
struct OMPKeyBinding:Codable,Equatable{
    let code:UInt16
    let modifiers:UInt
    let key:String
    static let mask:NSEvent.ModifierFlags=[.control,.option,.shift,.command]
    var label:String{
        let flags=NSEvent.ModifierFlags(rawValue:modifiers)
        var prefix=""
        if flags.contains(.control){prefix+="⌃"};if flags.contains(.option){prefix+="⌥"};if flags.contains(.shift){prefix+="⇧"};if flags.contains(.command){prefix+="⌘"}
        return prefix+key
    }
    func matches(_ event:NSEvent)->Bool{code==event.keyCode && modifiers==event.modifierFlags.intersection(Self.mask).rawValue}
    func conflicts(_ other:Self)->Bool{code==other.code && modifiers==other.modifiers}
    static let keys:[Self]={
        let letters:[UInt16]=[0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
        let digits:[UInt16]=[29,18,19,20,21,23,22,26,28,25]
        let functions:[UInt16]=[122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        var result=zip(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init),letters).map{Self(code:$0.1,modifiers:0,key:$0.0)}
        result += digits.enumerated().map{Self(code:$0.element,modifiers:0,key:String($0.offset))}
        result += functions.enumerated().map{Self(code:$0.element,modifiers:0,key:"F\($0.offset+1)")}
        let extras:[(UInt16,String)]=[(49,"Space"),(36,"Return"),(48,"Tab"),(53,"Esc"),(51,"Delete"),(117,"Forward Delete"),(123,"←"),(124,"→"),(125,"↓"),(126,"↑"),(115,"Home"),(119,"End"),(116,"Page Up"),(121,"Page Down"),(27,"-"),(24,"="),(33,"["),(30,"]"),(42,"Backslash"),(41,";"),(39,"'"),(43,","),(47,"."),(44,"/"),(50,"Grave"),(76,"Keypad Enter"),(82,"Keypad 0"),(83,"Keypad 1"),(84,"Keypad 2"),(85,"Keypad 3"),(86,"Keypad 4"),(87,"Keypad 5"),(88,"Keypad 6"),(89,"Keypad 7"),(91,"Keypad 8"),(92,"Keypad 9")]
        result += extras.map{Self(code:$0.0,modifiers:0,key:$0.1)}
        return result
    }()
    static func capture(_ event:NSEvent)->Self?{
        let code=event.keyCode
        let key=keys.first{$0.code==code}?.key ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        guard !key.isEmpty,!key.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0) || ($0.value>=0xF700 && $0.value<=0xF8FF)}) else{return nil}
        return Self(code:code,modifiers:event.modifierFlags.intersection(mask).rawValue,key:key)
    }
    var reserved:Bool{
        // Keep Escape for safe exit and standard application menu commands.
        let cmd=NSEvent.ModifierFlags.command.rawValue
        return (modifiers==0 && code==53) || (modifiers==cmd && [UInt16(12),13,46,4,31,43].contains(code))
    }
    static let defaults:[String:Self]={
        let cmd=NSEvent.ModifierFlags.command.rawValue
        let values:[(OMPKeyAction,UInt16,UInt,String)]=[(.toggle,49,0,"Space"),(.stop,1,0,"S"),(.back,123,0,"←"),(.forward,124,0,"→"),(.previous,35,0,"P"),(.next,45,0,"N"),(.fullscreen,3,0,"F"),(.volumeUp,126,0,"↑"),(.volumeDown,125,0,"↓"),(.mute,46,0,"M"),(.lyrics,37,cmd,"L"),(.spectrum,9,cmd,"V")]
        return Dictionary(uniqueKeysWithValues:values.map{($0.0.rawValue,Self(code:$0.1,modifiers:$0.2,key:$0.3))})
    }()
    static func decode(_ data:Data)->[String:Self]{(try? JSONDecoder().decode([String:Self].self,from:data)) ?? defaults}
}
struct OMPShortcutSettings:View{
    @Binding var data:Data
    let vi:Bool
    var onRecordingChanged:(Bool)->Void={_ in}
    @OMPState private var recording:OMPKeyAction?
    @OMPState private var choosing:OMPKeyAction?
    @OMPState private var monitor:Any?
    @OMPState private var message=""
    @OMPState private var chosenCode:UInt16=49
    @OMPState private var ctrl=false
    @OMPState private var opt=false
    @OMPState private var shift=false
    @OMPState private var cmd=false
    private var bindings:[String:OMPKeyBinding]{OMPKeyBinding.decode(data)}
    private func tr(_ en:String,_ vn:String)->String{vi ? vn:en}
    private func write(_ value:[String:OMPKeyBinding]){if let bytes=try? JSONEncoder().encode(value){data=bytes}}
    private func finish(){
        if let monitor{NSEvent.removeMonitor(monitor);self.monitor=nil}
        recording=nil;choosing=nil
        onRecordingChanged(false)
    }
    private func save(_ action:OMPKeyAction,_ value:OMPKeyBinding){
        if value.reserved{message=tr("Reserved system or exit shortcut.","Phím dành cho hệ thống hoặc thoát.");return}
        if let conflict=OMPKeyAction.allCases.first(where:{$0 != action && bindings[$0.rawValue]?.conflicts(value)==true}){
            message=tr("Already assigned: ","Đã gán cho: ")+(vi ? conflict.vi:I18n.text(conflict.title));return
        }
        var next=bindings;next[action.rawValue]=value;write(next);finish();message=tr("Shortcut saved.","Đã lưu phím tắt.")
    }
    private func record(_ action:OMPKeyAction){
        finish();recording=action;message=""
        onRecordingChanged(true)
        weak var window=NSApp.keyWindow
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){event in
            guard let window,event.window === window else{return event}
            if event.keyCode==53 && event.modifierFlags.intersection(OMPKeyBinding.mask).isEmpty{finish();return nil}
            if event.isARepeat{return nil}
            if let value=OMPKeyBinding.capture(event){save(action,value)}
            return nil
        }
    }
    private func choose(_ action:OMPKeyAction){
        finish();choosing=action
        let value=bindings[action.rawValue] ?? OMPKeyBinding.defaults[action.rawValue]!
        chosenCode=OMPKeyBinding.keys.contains(where:{$0.code==value.code}) ? value.code:49
        let flags=NSEvent.ModifierFlags(rawValue:value.modifiers)
        ctrl=flags.contains(.control);opt=flags.contains(.option);shift=flags.contains(.shift);cmd=flags.contains(.command)
    }
    private var chosen:OMPKeyBinding{
        var flags=NSEvent.ModifierFlags()
        if ctrl{flags.insert(.control)};if opt{flags.insert(.option)};if shift{flags.insert(.shift)};if cmd{flags.insert(.command)}
        return OMPKeyBinding(code:chosenCode,modifiers:flags.rawValue,key:OMPKeyBinding.keys.first{$0.code==chosenCode}?.key ?? "?")
    }
    var body:some View{
        // Decode once per body, not for every shortcut label and button.
        // Mutating actions still read the latest binding through bindings.
        let displayedBindings=bindings
        return VStack(alignment:.leading,spacing:10){
            Text(tr("Keyboard shortcuts","Phím tắt")).font(.title2.bold())
            Text(tr("Click a shortcut and press a key or combination. Esc cancels. Shortcuts work in the player window, not while typing.","Bấm ô phím tắt rồi nhấn phím hoặc tổ hợp phím. Esc để hủy. Chỉ hoạt động trong cửa sổ trình phát, không chặn khi nhập văn bản.")).font(.caption).foregroundStyle(.secondary)
            HStack{
                Button(tr("Reset defaults","Khôi phục mặc định")){finish();write(OMPKeyBinding.defaults);message=""}
                if recording != nil || choosing != nil{Button(tr("Cancel","Hủy")){finish()}}
            }
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            VStack(alignment:.leading,spacing:10){
            ForEach(OMPKeyAction.allCases){action in
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Text(vi ? action.vi:I18n.text(action.title))
                        Spacer(minLength:4)
                        Button(recording==action ? tr("Press keys…","Nhấn phím…"):(displayedBindings[action.rawValue]?.label ?? "—")){
                            if recording==action{finish()}else{record(action)}
                        }.monospaced().frame(minWidth:78)
                        Button{choose(action)}label:{Image(systemName:"slider.horizontal.3")}.help(tr("Choose keys","Chọn phím"))
                        Button{finish();var next=bindings;next.removeValue(forKey:action.rawValue);write(next)}label:{Image(systemName:"xmark.circle")}.buttonStyle(.borderless).disabled(displayedBindings[action.rawValue]==nil).help(tr("Remove shortcut","Bỏ phím tắt"))
                    }
                    if choosing==action{
                        HStack(spacing:8){
                            Toggle("⌃",isOn:$ctrl);Toggle("⌥",isOn:$opt);Toggle("⇧",isOn:$shift);Toggle("⌘",isOn:$cmd)
                        }.toggleStyle(.checkbox)
                        HStack{
                            Picker("",selection:$chosenCode){ForEach(OMPKeyBinding.keys,id:\.code){Text($0.key).tag($0.code)}}.labelsHidden().frame(width:125)
                            Text(chosen.label).monospaced()
                            Spacer()
                            Button(tr("Save","Lưu")){save(action,chosen)}
                        }
                    }
                }.padding(.vertical,5)
                Divider()
            }
            }
        }.onDisappear{finish()}
    }
}
