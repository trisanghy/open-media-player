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
struct OMPMusicPalette {
    let theme:String
    var accent: Color {
        switch theme {case "Midnight Blue":return Color(red:0.42,green:0.65,blue:0.93);case "Forest Green":return Color(red:0.55,green:0.78,blue:0.67);case "Pure Black":return .white;case "Light Minimal":return Color(red:0.45,green:0.28,blue:0.75);default:return Color(red:0.63,green:0.66,blue:0.80)}
    }
    var panel: Color {
        switch theme {case "Midnight Blue":return Color(red:0.13,green:0.16,blue:0.21);case "Forest Green":return Color(red:0.14,green:0.24,blue:0.2);case "Pure Black":return Color(white:0.11);case "Light Minimal":return .white;default:return Color(red:0.15,green:0.145,blue:0.17)}
    }
    var dark: Color {
        switch theme {case "Midnight Blue":return Color(red:0.075,green:0.092,blue:0.13);case "Forest Green":return Color(red:0.07,green:0.14,blue:0.11);case "Pure Black":return .black;case "Light Minimal":return Color(white:0.94);default:return Color(red:0.085,green:0.08,blue:0.10)}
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
private struct OMPGlassPopupSurface:View,Equatable{
    let theme:String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    static func ==(lhs:Self,rhs:Self)->Bool{lhs.theme==rhs.theme}
    var body:some View{
        Group{
            if reduceTransparency{OMPMusicPalette(theme:theme).dark}
            else{OMPNativePopupBlur(light:theme=="Light Minimal")}
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
extension View{
    func ompPopupSurface(theme:String)->some View{
        background{OMPGlassPopupSurface(theme:theme).equatable()}
            .tint(OMPMusicPalette(theme:theme).accent)
            .environment(\.colorScheme,theme=="Light Minimal" ? .light:.dark)
    }
}
struct OMPPopupThemeFallback:View{
    @AppStorage("media.theme") private var theme="Graphite Purple"
    var body:some View{OMPGlassPopupSurface(theme:theme).equatable()}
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
