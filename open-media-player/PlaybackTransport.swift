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


// Volume changes invalidate only transport controls; local gain is used
// only when system output does not expose a writable volume route.
final class OMPVolumeState:ObservableObject{
    @Published var value:Double=UserDefaults.standard.object(forKey:"media.volume") as? Double ?? 0.8
}
struct OMPVolumeReader<Content:View>:View{
    @ObservedObject var model:OMPVolumeState
    let setVolume:(Double)->Void
    @ViewBuilder var content:(Double,Binding<Double>)->Content
    var body:some View{
        content(model.value,Binding(get:{model.value},set:setVolume))
    }
}
// Keep steady playback time independent of the full player view graph.
final class OMPPlaybackClock:ObservableObject{
    @Published var elapsed:Double=0
}
struct OMPPlaybackClockReader<Content:View>:View{
    @ObservedObject var clock:OMPPlaybackClock
    @ViewBuilder var content:(Double)->Content
    var body:some View{content(clock.elapsed)}
}
// Transport ticks must not retain the large PlayerView value or recreate its
// control builders. The slider still consumes every original clock update;
// text changes only when the formatted integer second changes.
private struct OMPTransportTimeLabel:View,Equatable{
    let seconds:Int
    let remaining:Bool
    init(_ value:Double,remaining:Bool=false){
        seconds=Int(max(0,min(value.isFinite ? value:0,999999)))
        self.remaining=remaining
    }
    var body:some View{
        Text((remaining ? "-":"")+String(format:"%02d:%02d",seconds/60,seconds%60)).monospacedDigit()
    }
}
// Only the slider observes fractional clock ticks. Labels receive distinct
// integer seconds; the surrounding HStack does not subscribe to the clock.
private struct OMPTransportClockLabel:View{
    let clock:OMPPlaybackClock
    let duration:Double
    let remaining:Bool
    @OMPState private var label:OMPTransportTimeLabel
    init(clock:OMPPlaybackClock,duration:Double,remaining:Bool=false){
        self.clock=clock;self.duration=duration;self.remaining=remaining
        _label=OMPState(initialValue:Self.label(clock.elapsed,duration,remaining))
    }
    private static func label(_ elapsed:Double,_ duration:Double,_ remaining:Bool)->OMPTransportTimeLabel{
        OMPTransportTimeLabel(remaining ? max(0,duration-elapsed):elapsed,remaining:remaining)
    }
    var body:some View{
        label.equatable()
            .onReceive(clock.$elapsed.map{Self.label($0,duration,remaining)}.removeDuplicates()){value in
                if label != value{label=value}
            }
            .onChange(of:duration){_ in
                let value=Self.label(clock.elapsed,duration,remaining)
                if label != value{label=value}
            }
    }
}
private struct OMPTransportClockSlider:View{
    @ObservedObject var clock:OMPPlaybackClock
    let duration:Double
    let canSeek:Bool
    let accent:Color
    let seek:(Double)->Void
    var body:some View{
        Slider(value:Binding(get:{min(clock.elapsed,max(1,duration))},set:seek),in:0...max(1,duration))
            .tint(accent).disabled(!canSeek)
    }
}
// Native transport slider: keep fractional clock updates inside AppKit
// instead of scheduling a SwiftUI graph transaction every tick.
// Isolate intrinsic-size updates so NSSlider value changes do not bubble
// layout invalidations back up into NSHostingView.
private final class OMPClockSliderControl:NSSlider{
    var freezeIntrinsicSize=false
    override func invalidateIntrinsicContentSize(){
        if !freezeIntrinsicSize{super.invalidateIntrinsicContentSize()}
    }
}
private final class OMPClockSliderContainer:NSView{
    let slider:OMPClockSliderControl
    let sliderHeight:CGFloat
    init(target:AnyObject?,action:Selector?,freeze:Bool){
        let control=OMPClockSliderControl(value:0,minValue:0,maxValue:1,target:target,action:action)
        control.isContinuous=true
        control.setContentHuggingPriority(.defaultLow,for:.horizontal)
        control.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        control.autoresizingMask=[.width,.height]
        let height=max(20,ceil(control.fittingSize.height))
        self.slider=control
        self.sliderHeight=height
        super.init(frame:.zero)
        addSubview(control)
        control.freezeIntrinsicSize=freeze
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
    override var intrinsicContentSize:NSSize{
        NSSize(width:NSView.noIntrinsicMetric,height:sliderHeight)
    }
    override func layout(){
        super.layout()
        if slider.frame != bounds{slider.frame=bounds}
    }
}
private struct OMPNativeMusicClockSlider:NSViewRepresentable{
    private static let legacySliderLayout=UserDefaults.standard.bool(forKey:"media.transport.legacySliderLayout")
    let clock:OMPPlaybackClock
    let duration:Double
    let canSeek:Bool
    let accent:Color
    let seek:(Double)->Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme
    final class Coordinator:NSObject{
        weak var slider:NSSlider?
        weak var clock:OMPPlaybackClock?
        var subscription:AnyCancellable?
        var seek:((Double)->Void)?
        var lastAccent:Color?
        var lastScheme:ColorScheme?
        func bind(_ clock:OMPPlaybackClock){
            if self.clock === clock{return}
            subscription?.cancel()
            self.clock=clock
            subscription=clock.$elapsed.sink{[weak self] elapsed in
                self?.display(elapsed)
            }
        }
        func display(_ elapsed:Double){
            guard let slider else{return}
            let value=max(slider.minValue,min(slider.maxValue,elapsed.isFinite ? elapsed:0))
            if slider.doubleValue != value{slider.doubleValue=value}
        }
        @objc func changed(_ sender:NSSlider){
            guard sender.isEnabled else{return}
            seek?(sender.doubleValue)
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPClockSliderContainer{
        let container=OMPClockSliderContainer(target:context.coordinator,action:#selector(Coordinator.changed(_:)),freeze:!Self.legacySliderLayout)
        context.coordinator.slider=container.slider
        return container
    }
    func updateNSView(_ container:OMPClockSliderContainer,context:Context){
        let slider=container.slider
        let c=context.coordinator
        c.seek=seek
        let maximum=max(1,duration.isFinite ? duration:1)
        if slider.maxValue != maximum{slider.maxValue=maximum}
        let active=canSeek && enabled
        if slider.isEnabled != active{slider.isEnabled=active}
        if c.lastAccent != accent || c.lastScheme != colorScheme{
            let tint=NSColor(accent)
            if slider.trackFillColor != tint{slider.trackFillColor=tint}
            c.lastAccent=accent;c.lastScheme=colorScheme
        }
        c.bind(clock);c.display(clock.elapsed)
    }
    @available(macOS 13.0,*)
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:OMPClockSliderContainer,context:Context)->CGSize?{
        guard !Self.legacySliderLayout,let w=proposal.width,w.isFinite else{return nil}
        return CGSize(width:max(1,w),height:nsView.sliderHeight)
    }
    static func dismantleNSView(_ container:OMPClockSliderContainer,coordinator:Coordinator){
        coordinator.subscription?.cancel();coordinator.subscription=nil
        coordinator.clock=nil;coordinator.seek=nil;coordinator.slider=nil
        container.slider.target=nil;container.slider.action=nil
    }
}
private final class OMPClockTextContainer:NSView{
    let field:NSTextField
    private var fixedSize:NSSize
    private var minuteDigits:Int=2
    private var currentFontSize:CGFloat=10
    private let remaining:Bool
    private static func font(pointSize:CGFloat)->NSFont{
        NSFont.monospacedDigitSystemFont(ofSize:max(9,min(22,pointSize)),weight:.regular)
    }
    private static func measure(digits:Int,remaining:Bool,font:NSFont)->NSSize{
        let template=(remaining ? "-":"")+String(repeating:"8",count:max(2,digits))+":88"
        let s=NSAttributedString(string:template,attributes:[.font:font]).size()
        return NSSize(width:ceil(s.width)+2,height:ceil(s.height))
    }
    init(remaining:Bool){
        self.remaining=remaining
        let font=Self.font(pointSize:Self.caption2BaseSize())
        self.currentFontSize=font.pointSize
        self.fixedSize=Self.measure(digits:2,remaining:remaining,font:font)
        let label=NSTextField(labelWithString:remaining ? "-00:00":"00:00")
        label.font=font
        label.textColor = .secondaryLabelColor
        label.alignment = remaining ? .left:.right
        label.lineBreakMode = .byClipping
        label.drawsBackground=false
        label.isBezeled=false
        label.isEditable=false
        label.isSelectable=false
        label.setAccessibilityElement(true)
        label.setAccessibilityRole(.staticText)
        label.autoresizingMask=[.width,.height]
        self.field=label
        super.init(frame:.zero)
        setAccessibilityElement(false)
        addSubview(label)
    }
    private static func caption2BaseSize()->CGFloat{
        if #available(macOS 11.0,*){return NSFont.preferredFont(forTextStyle:.caption2).pointSize}
        return 10
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
    override var intrinsicContentSize:NSSize{fixedSize}
    override func layout(){
        super.layout()
        if field.frame != bounds{field.frame=bounds}
    }
    func updateStyle(colorScheme:ColorScheme,pointSize:CGFloat,accessibilityTitle:String){
        let targetName:NSAppearance.Name = colorScheme == .light ? .aqua:.darkAqua
        if appearance?.name != targetName{
            appearance=NSAppearance(named:targetName)
        }
        if field.accessibilityLabel() != accessibilityTitle{
            field.setAccessibilityLabel(accessibilityTitle)
        }
        let clamped=max(9,min(22,pointSize))
        if abs(currentFontSize-clamped)>0.25{
            currentFontSize=clamped
            let font=Self.font(pointSize:clamped)
            field.font=font
            fixedSize=Self.measure(digits:minuteDigits,remaining:remaining,font:font)
            invalidateIntrinsicContentSize()
        }
    }
    func updateFormat(maxSeconds:Int){
        let mins=max(0,maxSeconds)/60
        let digits=mins>=10000 ? 5:(mins>=1000 ? 4:(mins>=100 ? 3:2))
        guard minuteDigits != digits else{return}
        minuteDigits=digits
        fixedSize=Self.measure(digits:digits,remaining:remaining,font:Self.font(pointSize:currentFontSize))
        invalidateIntrinsicContentSize()
    }
}
private struct OMPNativeWindowedClockLabel:NSViewRepresentable{
    let clock:OMPPlaybackClock
    let duration:Double
    let remaining:Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var scaledPointSize:CGFloat{
        let base:CGFloat = {
            if #available(macOS 11.0,*){return NSFont.preferredFont(forTextStyle:.caption2).pointSize}
            return 10
        }()
        switch dynamicTypeSize{
        case .xSmall:return base*0.85
        case .small:return base*0.92
        case .medium,.large:return base
        case .xLarge:return base*1.12
        case .xxLarge:return base*1.24
        case .xxxLarge:return base*1.36
        default:return base*1.50
        }
    }
    final class Coordinator:NSObject{
        weak var container:OMPClockTextContainer?
        weak var clock:OMPPlaybackClock?
        var subscription:AnyCancellable?
        var duration:Double=0
        var remaining:Bool=false
        var lastSeconds:Int = -1
        func bind(_ clock:OMPPlaybackClock){
            if self.clock === clock{return}
            subscription?.cancel()
            self.clock=clock
            subscription=clock.$elapsed.sink{[weak self] elapsed in
                self?.display(elapsed)
            }
        }
        func display(_ elapsed:Double){
            guard let container else{return}
            let shown=remaining ? max(0,duration-elapsed):elapsed
            let seconds=Int(max(0,min(shown.isFinite ? shown:0,999999)))
            let maxBound=Int(max(Double(seconds),duration.isFinite ? min(duration,999999):0))
            container.updateFormat(maxSeconds:maxBound)
            guard seconds != lastSeconds else{return}
            lastSeconds=seconds
            let text=(remaining ? "-":"")+String(format:"%02d:%02d",seconds/60,seconds%60)
            if container.field.stringValue != text{
                container.field.stringValue=text
                container.field.setAccessibilityValue(text)
            }
        }
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->OMPClockTextContainer{
        let container=OMPClockTextContainer(remaining:remaining)
        context.coordinator.container=container
        return container
    }
    func updateNSView(_ container:OMPClockTextContainer,context:Context){
        let c=context.coordinator
        c.duration=duration;c.remaining=remaining
        let label=I18n.text(remaining ? "Remaining time":"Elapsed time")
        container.updateStyle(colorScheme:colorScheme,pointSize:scaledPointSize,accessibilityTitle:label)
        c.bind(clock);c.display(clock.elapsed)
    }
    @available(macOS 13.0,*)
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:OMPClockTextContainer,context:Context)->CGSize?{
        nsView.intrinsicContentSize
    }
    static func dismantleNSView(_ container:OMPClockTextContainer,coordinator:Coordinator){
        coordinator.subscription?.cancel();coordinator.subscription=nil
        coordinator.clock=nil;coordinator.container=nil
    }
}
struct OMPTransportTimeline:View{
    let clock:OMPPlaybackClock
    let duration:Double
    let canSeek:Bool
    let accent:Color
    let spacing:CGFloat
    var nativeSlider=false
    var nativeLabels=false
    let seek:(Double)->Void
    var body:some View{
        HStack(spacing:spacing){
            if nativeLabels{
                OMPNativeWindowedClockLabel(clock:clock,duration:duration,remaining:false)
            }else{
                OMPTransportClockLabel(clock:clock,duration:duration)
            }
            if nativeSlider{
                OMPNativeMusicClockSlider(clock:clock,duration:duration,canSeek:canSeek,accent:accent,seek:seek)
                    .frame(maxWidth:.infinity)
            }else{
                OMPTransportClockSlider(clock:clock,duration:duration,canSeek:canSeek,accent:accent,seek:seek)
            }
            if nativeLabels{
                OMPNativeWindowedClockLabel(clock:clock,duration:duration,remaining:true)
            }else{
                OMPTransportClockLabel(clock:clock,duration:duration,remaining:true)
            }
        }
    }
}
// The windowed transport has a stable seek target (the same PlayerState).
// Isolate its clock subscribers from unrelated parent graph publications.
// The fullscreen transport keeps its separate wake-on-seek action.
struct OMPWindowedTransportTimeline:View,Equatable{
    let state:PlayerState
    let duration:Double
    let canSeek:Bool
    let accent:Color
    let music:Bool
    private static let legacyMusicSlider=UserDefaults.standard.bool(forKey:"media.transport.legacyMusicSlider")
    private static let legacyVideoSlider=UserDefaults.standard.bool(forKey:"media.transport.legacyVideoSlider")
    private static let legacyClockLabels=UserDefaults.standard.bool(forKey:"media.transport.legacyClockLabels")
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.state === rhs.state && lhs.duration==rhs.duration &&
        lhs.canSeek==rhs.canSeek && lhs.accent==rhs.accent && lhs.music==rhs.music
    }
    var body:some View{
        // The windowed video/IPTV transport uses the same native control
        // already used for music. Keep the live seek action and full clock
        // precision; do not throttle ticks or modify playback.
        OMPTransportTimeline(clock:state.playbackClock,duration:duration,
            canSeek:canSeek,accent:accent,spacing:6,nativeSlider:music ? !Self.legacyMusicSlider : !Self.legacyVideoSlider,nativeLabels:!Self.legacyClockLabels,seek:state.seek)
    }
}
// Keep the windowed volume slider and mute button independent of the
// parent navigation/layout graph. Live writes still use PlayerState.volume.
struct OMPWindowedVolumeControl:View,Equatable{
    // One logical width for all media and presentation modes. Only the
    // user's transport scale / available space may resize the control.
    static func preferredWidth(scale:CGFloat)->CGFloat{174*max(0.1,scale)}
    let state:PlayerState
    let accent:Color
    let effectsEnabled:Bool
    let muteTitle:String
    static func ==(lhs:Self,rhs:Self)->Bool{
        lhs.state === rhs.state && lhs.accent==rhs.accent &&
        lhs.effectsEnabled==rhs.effectsEnabled && lhs.muteTitle==rhs.muteTitle
    }
    var body:some View{
        OMPVolumeReader(model:state.volumeState,setVolume:{state.volume=$0}){value,binding in
            HStack(spacing:3){
                Button{state.toggleMute()}label:{
                    OMPTransportSymbol(name:value==0 ? "speaker.slash":"speaker.wave.2").equatable()
                }.buttonStyle(OMPLibraryPressFadeStyle(effectsEnabled:effectsEnabled))
                    .help(muteTitle).accessibilityLabel(muteTitle)
                Slider(value:binding,in:0...1).tint(accent)
            }
        }
    }
}
// Countdown ticks are independent of the player graph, just like playback time.
final class OMPSleepCountdown:ObservableObject{
    @Published var remaining:Int=0
}
// Keep per-second countdown invalidations within a small tooltip modifier.
// The control and its action do not depend on the remaining seconds.
private struct OMPSleepTimerHelp:ViewModifier{
    @ObservedObject var clock:OMPSleepCountdown
    let label:String
    func body(content:Content)->some View{
        let seconds=max(0,min(clock.remaining,999999))
        content.help(label+" · "+String(format:"%02d:%02d",seconds/60,seconds%60))
    }
}
struct OMPSleepTimerControl:View{
    let clock:OMPSleepCountdown
    let active:Bool
    let accent:Color
    let label:String
    let action:()->Void
    private var control:some View{
        Button(action:action){
            ZStack(alignment:.topTrailing){
                OMPTransportSymbol(name:"timer").equatable()
                if active{Circle().fill(accent).frame(width:6,height:6).offset(x:-3,y:3)}
            }.foregroundStyle(active ? accent:Color.primary)
        }.buttonStyle(OMPPressFadeStyle()).accessibilityLabel(label)
    }
    var body:some View{
        if active{control.modifier(OMPSleepTimerHelp(clock:clock,label:label))}
        else{control.help(label)}
    }
}
struct OMPSleepTimerTimeLabel:View,Equatable{
    let seconds:Int
    let accent:Color
    var body:some View{
        let value=max(0,min(seconds,999999))
        Text(String(format:"%02d:%02d",value/60,value%60))
            .font(.system(size:30,weight:.semibold,design:.monospaced)).foregroundStyle(accent)
    }
}
struct OMPSleepCountdownReader<Content:View>:View{
    @ObservedObject var clock:OMPSleepCountdown
    @ViewBuilder var content:(Int)->Content
    var body:some View{content(clock.remaining)}
}

// A common optical grid, not an SF Symbol point-size approximation.
private struct OMPTransportGlyph:Shape{
    let name:String
    static let names:Set<String>=["captions.bubble","aspectratio","pip.enter","pip.exit","ellipsis.circle","rectangle.split.1x2","rectangle","arrow.up.left.and.arrow.down.right","arrow.down.right.and.arrow.up.left","airplay.video","tv","tv.fill","timer","heart","heart.fill"]
    func path(in rect:CGRect)->Path{
        var p=Path()
        func line(_ points:[CGPoint]){
            guard let first=points.first else{return};p.move(to:first)
            for point in points.dropFirst(){p.addLine(to:point)}
        }
        func pt(_ x:CGFloat,_ y:CGFloat)->CGPoint{CGPoint(x:x,y:y)}
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat=2){
            p.addRoundedRect(in:CGRect(x:x,y:y,width:w,height:h),cornerSize:CGSize(width:r,height:r))
        }
        switch name{
        case "heart","heart.fill":
            p.move(to:pt(12,21))
            p.addCurve(to:pt(2,9),control1:pt(8,17),control2:pt(2,13))
            p.addCurve(to:pt(12,6),control1:pt(2,2),control2:pt(9,1))
            p.addCurve(to:pt(22,9),control1:pt(15,1),control2:pt(22,2))
            p.addCurve(to:pt(12,21),control1:pt(22,13),control2:pt(16,17))
            p.closeSubpath()
        case "captions.bubble":
            box(2,3,20,18)
            for x:CGFloat in [5,13]{
                line([pt(x+5,9),pt(x+1,9),pt(x,10),pt(x,14),pt(x+1,15),pt(x+5,15)])
            }
        case "aspectratio":
            box(2,3,20,18)
            line([pt(5,10),pt(5,6),pt(10,6)])
            line([pt(14,18),pt(19,18),pt(19,14)])
        case "pip.enter","pip.exit":
            box(2,3,20,18)
            box(11,12,8,6,1)
            if name=="pip.enter"{line([pt(5,6),pt(9,10),pt(9,6)]);line([pt(5,10),pt(9,10)])}
            else{line([pt(10,11),pt(5,6),pt(5,10)]);line([pt(5,6),pt(9,6)])}
        case "airplay.video":
            line([pt(7,18),pt(4,18),pt(2,16),pt(2,5),pt(4,3),pt(20,3),pt(22,5),pt(22,16),pt(20,18),pt(17,18)])
            line([pt(6,22),pt(12,14),pt(18,22),pt(6,22)])
        case "tv","tv.fill":
            box(2,3,20,15)
            line([pt(12,18),pt(12,21)])
            line([pt(7,21),pt(17,21)])
            if name=="tv.fill"{
                line([pt(8,10),pt(11,13),pt(16,8)])
            }
        case "timer":
            p.addArc(center:pt(12,13),radius:9,startAngle:.degrees(-58),endAngle:.degrees(224),clockwise:false)
            line([pt(12,3),pt(12,1)])
            line([pt(12,13),pt(7.5,8.5)])
        case "ellipsis.circle":
            p.addEllipse(in:CGRect(x:2,y:2,width:20,height:20))
            for x:CGFloat in [7,12,17]{p.addEllipse(in:CGRect(x:x-0.5,y:11.5,width:1,height:1))}
        case "rectangle.split.1x2","rectangle":
            box(2,3,20,18)
            if name=="rectangle.split.1x2"{line([pt(2,12),pt(22,12)])}
        case "arrow.up.left.and.arrow.down.right":
            line([pt(10,10),pt(3,3),pt(3,9)])
            line([pt(3,3),pt(9,3)])
            line([pt(14,14),pt(21,21),pt(21,15)])
            line([pt(21,21),pt(15,21)])
        case "arrow.down.right.and.arrow.up.left":
            line([pt(3,3),pt(10,10),pt(10,4)])
            line([pt(10,10),pt(4,10)])
            line([pt(21,21),pt(14,14),pt(14,20)])
            line([pt(14,14),pt(20,14)])
        default:break
        }
        let scale=min(rect.width,rect.height)/24
        return p.applying(CGAffineTransform(scaleX:scale,y:scale)).offsetBy(dx:rect.midX-12*scale,dy:rect.midY-12*scale)
    }
}
private struct OMPTransportButtonScaleKey:EnvironmentKey{
    static let defaultValue:CGFloat=1
}
extension EnvironmentValues{
    var ompTransportButtonScale:CGFloat{
        get{self[OMPTransportButtonScaleKey.self]}
        set{self[OMPTransportButtonScaleKey.self]=newValue}
    }
}
struct OMPTransportSymbol:View,Equatable{
    let name:String
    static func ==(lhs:Self,rhs:Self)->Bool{lhs.name==rhs.name}
    @Environment(\.ompTransportButtonScale) private var scale
    var body:some View{
        Group{
            if OMPTransportGlyph.names.contains(name){
                ZStack{
                    if name=="heart.fill"{OMPTransportGlyph(name:name).fill()}
                    OMPTransportGlyph(name:name).stroke(style:StrokeStyle(lineWidth:1.8*scale,lineCap:.round,lineJoin:.round))
                }.frame(width:24*scale,height:24*scale)
            }else{
                Image(systemName:name)
                    .font(.system(size:21*scale,weight:.regular))
                    .imageScale(.medium)
                    .frame(width:24*scale,height:24*scale)
            }
        }.frame(width:34*scale,height:34*scale).contentShape(Rectangle())
    }
}
struct OMPTransportModeSymbol:View,Equatable{
    let name:String
    let active:Bool
    static func ==(lhs:Self,rhs:Self)->Bool{lhs.name==rhs.name && lhs.active==rhs.active}
    @Environment(\.ompTransportButtonScale) private var scale
    var body:some View{
        Image(systemName:name)
            .font(.system(size:21*scale,weight:.regular))
            .imageScale(.medium)
            .frame(width:24*scale,height:24*scale)
            .frame(width:34*scale,height:34*scale)
            .contentShape(Rectangle())
    }
}
