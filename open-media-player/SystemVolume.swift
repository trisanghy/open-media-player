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

final class OMPSystemVolumeLink {
    private struct Endpoint:Equatable {
        let id:AudioDeviceID
        let uid:String
    }
    private struct Route {
        let selector:AudioObjectPropertySelector
        let elements:[AudioObjectPropertyElement]
    }
    private struct Snapshot {
        let endpoint:Endpoint
        let volume:Double
        let muted:Bool
        var effective:Double{muted ? 0 : volume}
    }
    private let io=DispatchQueue(label:"org.openprojects.mediaplayer.system-volume",qos:.userInitiated)
    private var onChange:((Double?)->Void)?
    private var snapshot:Snapshot?
    private var pending:Double?
    private var inFlight=false
    private var reading=false
    private var debounce:DispatchWorkItem?
    private var timer:Timer?
    // Listener registration and removal are serialized on io.
    private var listener:AudioObjectPropertyListenerBlock?
    private var registered:[(AudioObjectID,AudioObjectPropertyAddress)]=[]
    private var observed:Endpoint?
    private static let system=AudioObjectID(kAudioObjectSystemObject)
    private static func address(_ selector:AudioObjectPropertySelector,scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeOutput,element:AudioObjectPropertyElement=kAudioObjectPropertyElementMain)->AudioObjectPropertyAddress{
        AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:element)
    }
    private static func endpoint()->Endpoint?{
        var id:AudioDeviceID=0,size=UInt32(MemoryLayout<AudioDeviceID>.size)
        var a=address(kAudioHardwarePropertyDefaultOutputDevice,scope:kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(system,&a,0,nil,&size,&id)==noErr,id != 0 else{return nil}
        var uid:Unmanaged<CFString>?
        size=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        a=address(kAudioDevicePropertyDeviceUID,scope:kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(id,&a,0,nil,&size,&uid)==noErr,let uid else{return nil}
        let value=uid.takeRetainedValue() as String
        guard !value.isEmpty else{return nil}
        return Endpoint(id:id,uid:value)
    }
    private static func writable(_ id:AudioDeviceID,_ selector:AudioObjectPropertySelector,_ element:AudioObjectPropertyElement)->Bool{
        var a=address(selector,element:element),flag:DarwinBoolean=false
        return AudioObjectIsPropertySettable(id,&a,&flag)==noErr && flag.boolValue
    }
    private static func scalar(_ id:AudioDeviceID,_ selector:AudioObjectPropertySelector,_ element:AudioObjectPropertyElement)->Double?{
        var a=address(selector,element:element),v:Float32=0,size=UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id,&a,0,nil,&size,&v)==noErr,v.isFinite,v>=0,v<=1 else{return nil}
        return Double(v)
    }
    private static func channels(_ id:AudioDeviceID)->[AudioObjectPropertyElement]{
        var a=address(kAudioDevicePropertyPreferredChannelsForStereo)
        var pair:[UInt32]=[0,0],size=UInt32(MemoryLayout<UInt32>.size*2)
        let status=pair.withUnsafeMutableBytes{buffer in
            AudioObjectGetPropertyData(id,&a,0,nil,&size,buffer.baseAddress!)
        }
        return Array(Set(status==noErr && pair.allSatisfy{$0>0} ? pair:[1,2])).sorted()
    }
    private static func routes(_ id:AudioDeviceID)->[Route]{
        let main=kAudioObjectPropertyElementMain
        var result:[Route]=[]
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume,kAudioDevicePropertyVolumeScalar]{
            if writable(id,selector,main),scalar(id,selector,main) != nil{result.append(Route(selector:selector,elements:[main]))}
        }
        let stereo=channels(id).filter{scalar(id,kAudioDevicePropertyVolumeScalar,$0) != nil}
        if !stereo.isEmpty && stereo.allSatisfy({writable(id,kAudioDevicePropertyVolumeScalar,$0)}){
            result.append(Route(selector:kAudioDevicePropertyVolumeScalar,elements:stereo))
        }
        return result
    }
    private static func read(_ id:AudioDeviceID,_ route:Route)->Double?{
        let values=route.elements.compactMap{scalar(id,route.selector,$0)}
        guard !values.isEmpty,values.count==route.elements.count else{return nil}
        return values.reduce(0,+)/Double(values.count)
    }
    private static func mute(_ id:AudioDeviceID,_ element:AudioObjectPropertyElement)->Bool?{
        var a=address(kAudioDevicePropertyMute,element:element),value:UInt32=0,size=UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id,&a,0,nil,&size,&value)==noErr else{return nil}
        return value != 0
    }
    private static func muteElements(_ id:AudioDeviceID)->[AudioObjectPropertyElement]{
        let main=kAudioObjectPropertyElementMain
        if mute(id,main) != nil{return [main]}
        return channels(id).filter{mute(id,$0) != nil}
    }
    private static func snapshot(_ target:Endpoint)->Snapshot?{
        guard endpoint()==target else{return nil}
        guard let volume=routes(target.id).compactMap({read(target.id,$0)}).first else{return nil}
        let elements=muteElements(target.id)
        let muted = !elements.isEmpty && elements.allSatisfy{mute(target.id,$0)==true}
        guard endpoint()==target else{return nil}
        return Snapshot(endpoint:target,volume:volume,muted:muted)
    }
    private static func write(_ desired:Double,to target:Endpoint){
        guard endpoint()==target else{return}
        for route in routes(target.id){
            guard endpoint()==target else{return}
            let before=read(target.id,route)
            var success=true
            for element in route.elements{
                guard endpoint()==target else{return}
                var a=address(route.selector,element:element),v=Float32(desired)
                if AudioObjectSetPropertyData(target.id,&a,0,nil,UInt32(MemoryLayout<Float32>.size),&v) != noErr{success=false}
            }
            guard success else{continue}
            // Hardware/Bluetooth may quantize or acknowledge asynchronously.
            // Read back off the UI thread rather than trusting a successful setter.
            var confirmed=false
            for delay in [0.04,0.08,0.18]{
                Thread.sleep(forTimeInterval:delay)
                guard endpoint()==target else{return}
                if let actual=read(target.id,route),abs(actual-desired)<=0.04,
                   before.map({abs($0-desired)<=0.01 || abs(actual-$0)>=0.0005}) ?? true{
                    confirmed=true;break
                }
            }
            guard confirmed else{continue}
            if desired>0{
                for element in muteElements(target.id){
                    guard endpoint()==target else{return}
                    if mute(target.id,element)==true && writable(target.id,kAudioDevicePropertyMute,element){
                        var a=address(kAudioDevicePropertyMute,element:element),v:UInt32=0
                        _=AudioObjectSetPropertyData(target.id,&a,0,nil,UInt32(MemoryLayout<UInt32>.size),&v)
                    }
                }
            }
            return
        }
    }
    private func register(_ id:AudioObjectID,_ address:AudioObjectPropertyAddress){
        guard let listener else{return}
        var a=address
        guard AudioObjectHasProperty(id,&a) else{return}
        if AudioObjectAddPropertyListenerBlock(id,&a,DispatchQueue.main,listener)==noErr{registered.append((id,a))}
    }
    private func rebind(_ target:Endpoint?){
        if listener==nil{
            listener={[weak self] _,_ in self?.refresh()}
            register(Self.system,Self.address(kAudioHardwarePropertyDefaultOutputDevice,scope:kAudioObjectPropertyScopeGlobal))
        }
        guard observed != target else{return}
        if let listener{
            for (id,address) in registered where id != Self.system{
                var a=address
                _=AudioObjectRemovePropertyListenerBlock(id,&a,DispatchQueue.main,listener)
            }
        }
        registered.removeAll{$0.0 != Self.system}
        observed=target
        guard let target else{return}
        let id=target.id,main=kAudioObjectPropertyElementMain
        register(id,Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume))
        for element in [main]+Self.channels(id){
            register(id,Self.address(kAudioDevicePropertyVolumeScalar,element:element))
            register(id,Self.address(kAudioDevicePropertyMute,element:element))
        }
    }
    private func readCurrent()->Snapshot?{
        let target=Self.endpoint()
        rebind(target)
        return target.flatMap{Self.snapshot($0)}
    }
    // UI entry points and delivery run on the main queue.
    func start(_ onChange:@escaping (Double?)->Void){
        self.onChange=onChange
        // Listeners provide immediate changes. A slow safety refresh also covers
        // devices that do not deliver every virtual-volume notification.
        let timer=Timer(timeInterval:2,repeats:true){[weak self] _ in self?.refresh()}
        self.timer=timer;RunLoop.main.add(timer,forMode:.common)
        refresh()
    }
    // Explicit output selection should refresh immediately rather than waiting
    // for the periodic safety tick. Existing CoreAudio I/O remains serialized.
    func refreshRoute(){refresh()}
    private func refresh(){
        guard !reading,!inFlight,pending==nil else{return}
        reading=true
        io.async{[weak self] in
            guard let self else{return}
            let result=self.readCurrent()
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.reading=false
                guard !self.inFlight,self.pending==nil else{return}
                self.snapshot=result;self.onChange?(result?.effective)
            }
        }
    }
    @discardableResult func request(_ desired:Double)->Bool{
        guard snapshot != nil else{return false}
        pending=desired;onChange?(desired)
        debounce?.cancel()
        let work=DispatchWorkItem{[weak self] in self?.submit()}
        debounce=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.035,execute:work)
        return true
    }
    private func submit(){
        guard !inFlight,let desired=pending,let target=snapshot?.endpoint else{return}
        pending=nil;inFlight=true
        io.async{[weak self] in
            guard let self else{return}
            Self.write(desired,to:target)
            let result=self.readCurrent()
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.inFlight=false;self.snapshot=result
                // A pending slider gesture must never be sent to a newly
                // selected endpoint after the user switches audio output.
                if result?.endpoint==target,self.pending != nil{self.submit()}
                else{self.pending=nil;self.onChange?(result?.effective)}
            }
        }
    }
    deinit{
        debounce?.cancel();timer?.invalidate()
        if let listener{
            for (id,address) in registered{
                var a=address
                _=AudioObjectRemovePropertyListenerBlock(id,&a,DispatchQueue.main,listener)
            }
        }
    }
}
