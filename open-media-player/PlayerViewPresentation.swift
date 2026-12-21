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

extension PlayerView{
    var secondaryPresentationAnchor:AnyView {
        AnyView(Color.clear.frame(width:0,height:0)
            .accessibilityHidden(true)
        .ompMovablePanel(isPresented:$showFolders,id:"folders",title:I18n.text("Manage folders"),width:620,height:470){sourceManagerSheet(close:{showFolders=false}).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showFolders)}
        .ompMovablePanel(isPresented:$showSubtitles,id:"subtitles",title:I18n.text("Subtitles"),width:680,height:540) {
            subtitleSheet.ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showSubtitles)
        }
        .ompMovablePanel(isPresented:$showStreamSources,id:"stream-sources",title:I18n.text("Manage IPTV sources"),width:620,height:470){sourceManagerSheet(close:{showStreamSources=false}).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showStreamSources)}
        .ompMovablePanel(isPresented:$showURL,id:"network-stream",title:I18n.text("Open network stream"),width:440,height:150) { VStack(alignment:.leading,spacing:14) { Text(I18n.text("Open network stream")).font(.headline); TextField("https://…",text:$url).textFieldStyle(OMPSoftTextFieldStyle()); HStack{Spacer();Button(I18n.text("Cancel")){showURL=false};Button(I18n.text("Play")){state.addURL(url);showURL=false}.buttonStyle(OMPSidebarActionStyle(prominent:true))} }.padding(24).frame(width:440).ompPopupSurface(theme:theme,palette:activePalette,model:state.coverState,music:musicBackdropActive,owner:playerHostWindow).ompDismissibleSheet($showURL) })
    }
}
