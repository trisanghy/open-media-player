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

enum OMPPlayerShellEngine{
    static let fixed=ProcessInfo.processInfo.environment["OMP_SHELL_ENGINE"] != "stack"
        && !UserDefaults.standard.bool(forKey:"media.layout.useLegacyShell")
}
@available(macOS 13.0,*)
struct OMPPlayerColumnLayout:Layout{
    let width:CGFloat
    let height:CGFloat
    let headerHeight:CGFloat
    let centerHeight:CGFloat
    let transportHeight:CGFloat
    static var layoutProperties:LayoutProperties{
        var properties=LayoutProperties()
        properties.stackOrientation = .vertical
        return properties
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Void)->CGSize{
        CGSize(width:max(0,width),height:max(0,height))
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Void){
        let slots=[max(0,headerHeight),max(0,centerHeight),max(0,transportHeight)]
        var y=bounds.minY
        for (index,child) in subviews.enumerated(){
            let h=index<slots.count ? slots[index]:max(0,bounds.maxY-y)
            child.place(at:CGPoint(x:bounds.midX,y:y),anchor:.top,proposal:ProposedViewSize(width:max(0,bounds.width),height:h))
            y += h
        }
    }
}
@available(macOS 13.0,*)
struct OMPPlayerRowLayout:Layout{
    let width:CGFloat
    let height:CGFloat
    static var layoutProperties:LayoutProperties{
        var properties=LayoutProperties()
        properties.stackOrientation = .horizontal
        return properties
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Void)->CGSize{
        CGSize(width:max(0,width),height:max(0,height))
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Void){
        let w=max(0,bounds.width),h=max(0,bounds.height)
        if subviews.count==3{
            let sidebar=min(218,w)
            // Only the divider is intrinsically sized; never probe the
            // expensive library or playback subtree for flexible width.
            let measured=subviews[1].sizeThatFits(ProposedViewSize(width:nil,height:h)).width
            let divider=min(max(0,w-sidebar),measured.isFinite ? max(0,measured):1)
            let center=max(0,w-sidebar-divider)
            var x=bounds.minX
            for (child,slot) in zip(subviews,[sidebar,divider,center]){
                child.place(at:CGPoint(x:x,y:bounds.midY),anchor:.leading,proposal:ProposedViewSize(width:slot,height:h))
                x += slot
            }
        }else if subviews.count==1{
            subviews[0].place(at:CGPoint(x:bounds.minX,y:bounds.midY),anchor:.leading,proposal:ProposedViewSize(width:w,height:h))
        }else{
            // Unexpected transitional subview counts: use the public
            // LayoutSubview API, not HStackLayout's internal cache/placement.
            // Keep normal 1/3-child fast paths unchanged. Measure only the
            // leading children here; the last (media canvas) gets the remainder.
            var x=bounds.minX
            var remaining=w
            for (index,child) in subviews.enumerated(){
                let slot:CGFloat
                if index==subviews.count-1{slot=remaining}
                else{
                    let measured=child.sizeThatFits(ProposedViewSize(width:nil,height:h)).width
                    let fairShare=remaining/CGFloat(subviews.count-index)
                    slot=min(remaining,measured.isFinite ? max(0,measured):fairShare)
                }
                child.place(at:CGPoint(x:x,y:bounds.midY),anchor:.leading,
                    proposal:ProposedViewSize(width:slot,height:h))
                x += slot
                remaining=max(0,remaining-slot)
            }
        }
    }
}
