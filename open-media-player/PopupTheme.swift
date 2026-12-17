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

// Shared player presentation: both the interactive Mac player and the passive
// TV window use these same layout metrics, spectrum layers and lyric content.
// Sample once per cover publication, not on the playback clock.
struct OMPArtworkTint:Hashable{
    let red:Double
    let green:Double
    let blue:Double
    static func sample(_ source:CGImage?)->Self?{
        guard let cg=source else{return nil}
        let side=8
        var bytes=[UInt8](repeating:0,count:side*side*4)
        let ok=bytes.withUnsafeMutableBytes{ (raw:UnsafeMutableRawBufferPointer) -> Bool in
            guard let ctx=CGContext(data:raw.baseAddress,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,space:CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(cg,in:CGRect(x:0,y:0,width:CGFloat(side),height:CGFloat(side)))
            return true
        }
        guard ok else{return nil}
        var r=0.0,g=0.0,b=0.0,total=0.0
        for i in stride(from:0,to:bytes.count,by:4){
            let alpha=Double(bytes[i+3])/255
            guard alpha>0.1 else{continue}
            let x=min(1,Double(bytes[i])/255/alpha),y=min(1,Double(bytes[i+1])/255/alpha),z=min(1,Double(bytes[i+2])/255/alpha)
            let weight=alpha*(0.4+max(x,max(y,z))-min(x,min(y,z)))
            r+=x*weight;g+=y*weight;b+=z*weight;total+=weight
        }
        guard total>0 else{return nil}
        return Self(red:r/total,green:g/total,blue:b/total)
    }
    func color(floor:Double,range:Double)->Color{
        Color(red:floor+red*range,green:floor+green*range,blue:floor+blue*range)
    }
}
struct OMPMusicPalette {
    let theme:String
    let artwork:OMPArtworkTint?
    init(theme:String,artwork:OMPArtworkTint?=nil){self.theme=theme;self.artwork=artwork}
    private var light:Bool{theme=="Light Minimal"}
    var accent: Color {
        if let artwork{return light ? artwork.color(floor:0.06,range:0.34):artwork.color(floor:0.50,range:0.47)}
        switch theme {case "Midnight Blue":return Color(red:0.42,green:0.65,blue:0.93);case "Forest Green":return Color(red:0.55,green:0.78,blue:0.67);case "Pure Black":return .white;case "Light Minimal":return Color(red:0.45,green:0.28,blue:0.75);default:return Color(red:0.63,green:0.66,blue:0.80)}
    }
    var panel: Color {
        if let artwork{return light ? artwork.color(floor:0.81,range:0.17):artwork.color(floor:0.095,range:0.22)}
        switch theme {case "Midnight Blue":return Color(red:0.13,green:0.16,blue:0.21);case "Forest Green":return Color(red:0.14,green:0.24,blue:0.2);case "Pure Black":return Color(white:0.11);case "Light Minimal":return .white;default:return Color(red:0.15,green:0.145,blue:0.17)}
    }
    var dark: Color {
        if let artwork{return light ? artwork.color(floor:0.84,range:0.14):artwork.color(floor:0.045,range:0.17)}
        switch theme {case "Midnight Blue":return Color(red:0.075,green:0.092,blue:0.13);case "Forest Green":return Color(red:0.07,green:0.14,blue:0.11);case "Pure Black":return .black;case "Light Minimal":return Color(white:0.94);default:return Color(red:0.085,green:0.08,blue:0.10)}
    }

}
// Shared translucent UI surfaces take their color from the already-rendered
// artwork underneath. No material, extra blur, or artwork observer is needed.
// A disclosure is a full-width button; no tiny arrow or nested tap gesture.
struct OMPFullRowDisclosureStyle:DisclosureGroupStyle{
    func makeBody(configuration:Configuration)->some View{
        VStack(alignment:.leading,spacing:8){
            Button{configuration.isExpanded.toggle()}label:{
                configuration.label.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,7).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityValue(configuration.isExpanded ? Text("Expanded"):Text("Collapsed"))
            if configuration.isExpanded{configuration.content.frame(maxWidth:.infinity,alignment:.leading)}
        }
    }
}
enum OMPControlSurface{
    static var card:Color{Color.primary.opacity(0.085)}
    static var field:Color{Color.primary.opacity(0.075)}
    static var border:Color{Color.primary.opacity(0.12)}
}
struct OMPSoftTextFieldStyle:TextFieldStyle{
    func _body(configuration:TextField<Self._Label>)->some View{
        configuration.textFieldStyle(.plain)
            .padding(.horizontal,10).padding(.vertical,6)
            .background(OMPControlSurface.field,in:RoundedRectangle(cornerRadius:8))
            .overlay{RoundedRectangle(cornerRadius:8).strokeBorder(OMPControlSurface.border,lineWidth:1).allowsHitTesting(false)}
    }
}
// Keep one stable gradient across library tabs. The .114 drawingGroup
// experiment coincided with higher RSS and no new passing interactions.
// Avoid allocating a separate full-size offscreen render surface; preserve
// the original gradient, colors and transition in the shared leaf.
// Shared popup surface: material behind a contrast-preserving theme tint.
// Match the original theme background without live material or album art.
private struct OMPNativePopupBlur:NSViewRepresentable{
    let light:Bool
    final class Surface:NSVisualEffectView{
        override func hitTest(_ point:NSPoint)->NSView?{nil}
    }
    func makeNSView(context:Context)->Surface{
        let view=Surface()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        updateNSView(view,context:context)
        return view
    }
    func updateNSView(_ view:Surface,context:Context){
        let appearance=light ? NSAppearance.Name.aqua:.darkAqua
        if view.appearance?.name != appearance{view.appearance=NSAppearance(named:appearance)}
    }
}
private struct OMPOpaqueDialogKey:EnvironmentKey{
    static let defaultValue=false
}
extension EnvironmentValues{
    var ompOpaqueDialog:Bool{
        get{self[OMPOpaqueDialogKey.self]}
        set{self[OMPOpaqueDialogKey.self]=newValue}
    }
}
private struct OMPGlassPopupSurface:View,Equatable{
    let theme:String
    @Environment(\.ompOpaqueDialog) private var opaqueDialog
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    static func ==(lhs:Self,rhs:Self)->Bool{lhs.theme==rhs.theme}
    var body:some View{
        Group{
            if opaqueDialog || reduceTransparency{OMPMusicPalette(theme:theme).dark}
            else{
                ZStack{
                    OMPNativePopupBlur(light:theme=="Light Minimal")
                    OMPMusicPalette(theme:theme).dark.opacity(0.78)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
extension View{
    func ompPopupSurface(theme:String,palette:OMPMusicPalette?=nil,model:OMPCoverState?=nil,music:Bool=false,owner:NSWindow?=nil)->some View{
        background{
            // Extend only the cached background underneath native title-bar chrome,
            // just like Settings. Content retains its own safe area and hit testing.
            Group{
                if let model{OMPSharedNativeBackdrop(model:model,theme:theme,music:music,utility:true).equatable()}
                else{OMPGlassPopupSurface(theme:theme).equatable()}
            }.ignoresSafeArea(.container,edges:.top)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        // Native popover ordering belongs to AppKit; do not mutate its window level on view updates.
        .disclosureGroupStyle(OMPFullRowDisclosureStyle())
        .buttonStyle(OMPSidebarActionStyle(accent:(palette ?? OMPMusicPalette(theme:theme)).accent))
        .accentColor((palette ?? OMPMusicPalette(theme:theme)).accent)
        .tint((palette ?? OMPMusicPalette(theme:theme)).accent)
        .environment(\.colorScheme,theme=="Light Minimal" ? .light:.dark)
    }
}
struct OMPPopupThemeFallback:View{
    @AppStorage("media.theme") private var theme="Graphite Purple"
    var body:some View{OMPGlassPopupSurface(theme:theme).equatable()}
}

 // A single retained AppKit layer surface for the player and its utility windows.
 // Cover blur is prepared by the existing shared texture cache; movement only
 // composites that raster. No live desktop sampling or SwiftUI material pass.
struct OMPNativeSharedBackdrop:NSViewRepresentable{
    let theme:String
    let texture:NSImage?
    var animate:Bool=true
    var utility:Bool=false
    final class Surface:NSView{
        private let composite=CALayer()
        private let imageLayer=CALayer()
        private let shade=CAGradientLayer()
        private var previousTheme:String?
        private var previousTexture:NSImage?
        private var previousUtility:Bool?
        override init(frame:NSRect){
            super.init(frame:frame)
            wantsLayer=true
            imageLayer.contentsGravity = .resize
            imageLayer.magnificationFilter = .linear
            layer?.addSublayer(composite)
            composite.addSublayer(imageLayer)
            shade.startPoint=CGPoint(x:0.5,y:1)
            shade.endPoint=CGPoint(x:0.5,y:0)
            composite.addSublayer(shade)
        }
        required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
        override func hitTest(_ point:NSPoint)->NSView?{nil}
        override func layout(){
            super.layout()
            CATransaction.begin();CATransaction.setDisableActions(true)
            composite.frame=bounds
            imageLayer.frame=composite.bounds
            shade.frame=composite.bounds
            CATransaction.commit()
        }
        func apply(theme:String,texture:NSImage?,animate:Bool,utility:Bool){
            if !animate{composite.removeAnimation(forKey:"ompArtworkFade")}
            guard previousTheme != theme || previousTexture !== texture || previousUtility != utility else{return}
            let shouldFade=animate && previousTheme==theme && previousTexture !== texture && !bounds.isEmpty
            // One bounded compositor transition per changed raster.
            if shouldFade{
                let fade=CATransition()
                fade.type = .fade
                fade.duration=1.2
                fade.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
                composite.add(fade,forKey:"ompArtworkFade")
            }else{composite.removeAnimation(forKey:"ompArtworkFade")}
            previousTheme=theme;previousTexture=texture;previousUtility=utility
            let light=theme=="Light Minimal"
            CATransaction.begin();CATransaction.setDisableActions(true)
            imageLayer.backgroundColor=NSColor(OMPMusicPalette(theme:theme).dark).cgColor
            imageLayer.contents=texture?.cgImage(forProposedRect:nil,context:nil,hints:nil)
            composite.frame=bounds
            imageLayer.frame=composite.bounds
            shade.isHidden=texture==nil && !utility
            // Utility windows are visibly recessed, without a live blur pass.
            // Light appearance remains readable with dark text and a gentler tint.
            if utility{
                shade.colors=light ?
                    [NSColor.white.withAlphaComponent(0.36).cgColor,NSColor.white.withAlphaComponent(0.40).cgColor]:
                    [NSColor.black.withAlphaComponent(0.56).cgColor,NSColor.black.withAlphaComponent(0.65).cgColor]
                if texture==nil{shade.colors=[NSColor.black.withAlphaComponent(light ? 0.07:0.16).cgColor,NSColor.black.withAlphaComponent(light ? 0.09:0.21).cgColor]}
            }else{
                shade.colors=light ?
                    [NSColor.white.withAlphaComponent(0.51).cgColor,NSColor.white.withAlphaComponent(0.55).cgColor]:
                    [NSColor.black.withAlphaComponent(0.38).cgColor,NSColor.black.withAlphaComponent(0.47).cgColor]
            }
            shade.frame=composite.bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context:Context)->Surface{
        let view=Surface(frame:.zero)
        view.apply(theme:theme,texture:texture,animate:animate,utility:utility)
        return view
    }
    func updateNSView(_ view:Surface,context:Context){view.apply(theme:theme,texture:texture,animate:animate,utility:utility)}
}

struct OMPLibraryBackdrop:View,Equatable {
    let theme:String
    var body:some View {
        let palette=OMPMusicPalette(theme:theme)
        RadialGradient(colors:[palette.accent.opacity(0.17),palette.dark],
                       center:.topLeading,startRadius:0,endRadius:700)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct OMPPressFadeStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("media.effectsEnabled") private var effectsEnabled=true
    private var reduceMotion:Bool{systemReduceMotion || !effectsEnabled}
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .opacity(configuration.isPressed && !reduceMotion ? 0.66:1)
            .animation(reduceMotion ? nil : .easeOut(duration:configuration.isPressed ? 0.07:0.16),value:configuration.isPressed)
    }
}
// Library buttons already receive the preference from PlayerView. Avoid
// constructing an independent AppStorage subscription for every lazy cell.
// Cover-only press feedback, with no layout changes or new clock observers.
struct OMPCoverPressStyle:ButtonStyle{
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    let effectsEnabled:Bool
    func makeBody(configuration:Configuration)->some View{
        let animated=effectsEnabled && !systemReduceMotion
        let pressed=configuration.isPressed && animated
        configuration.label
            .scaleEffect(pressed ? 0.975:1)
            .brightness(pressed ? -0.075:0)
            .animation(animated ? .easeOut(duration:pressed ? 0.08:0.16):nil,value:pressed)
    }
}
struct OMPLibraryPressFadeStyle:ButtonStyle{
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    let effectsEnabled:Bool
    func makeBody(configuration:Configuration)->some View{
        let reduceMotion=systemReduceMotion || !effectsEnabled
        configuration.label
            .opacity(configuration.isPressed && !reduceMotion ? 0.66:1)
            .animation(reduceMotion ? nil:.easeOut(duration:configuration.isPressed ? 0.07:0.16),value:configuration.isPressed)
    }
}

struct OMPSidebarActionStyle:ButtonStyle{
    var prominent=false
    var accent:Color = .accentColor
    func makeBody(configuration:Configuration)->some View{
        Surface(configuration:configuration,prominent:prominent,accent:accent)
    }
    private struct Surface:View{
        let configuration:ButtonStyle.Configuration
        let prominent:Bool
        let accent:Color
        @Environment(\.isEnabled) private var enabled
        @OMPState private var hovered=false
        var body:some View{
            configuration.label
                .padding(.horizontal,8).frame(minHeight:30)
                .background(accent.opacity(prominent ? (hovered ? 0.24:0.19):(hovered ? 0.19:0.09)),in:RoundedRectangle(cornerRadius:8))
                .foregroundStyle(configuration.role == .destructive ? Color.red:Color.primary)
                .opacity(enabled ? (configuration.isPressed ? 0.66:1):0.45)
                .contentShape(RoundedRectangle(cornerRadius:8))
                .onHover{hovered=$0}
        }
    }
}
