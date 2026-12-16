"""Simulate loudspeaker echo in memory, through native CMSampleBuffers,
the app's WebRTC gate, and the playback matcher. Does not start the microphone,
play audio, capture system sound, send requests, or dispatch app commands.
"""
from pathlib import Path
import subprocess
import tempfile
import wave

root=Path(__file__).resolve().parents[1]
source=(root/"Relay.swift").read_text()
swift="""import Foundation
import ScreenCaptureKit
@preconcurrency import AVFoundation
"""
swift+=source[source.index("nonisolated struct SoundPrint:"):source.index("final class LiveMic:")]
swift+=r"""
func buffer(_ samples:ArraySlice<Float>,_ rate:Double) throws->CMSampleBuffer {
    let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)!
    let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count))!
    pcm.frameLength=pcm.frameCapacity
    samples.withUnsafeBufferPointer{pcm.floatChannelData![0].initialize(from:$0.baseAddress!,count:$0.count)}
    var sample:CMSampleBuffer?
    let status=CMAudioSampleBufferCreateWithPacketDescriptions(allocator:kCFAllocatorDefault,dataBuffer:nil,dataReady:false,makeDataReadyCallback:nil,refcon:nil,formatDescription:format.formatDescription,sampleCount:samples.count,presentationTimeStamp:.zero,packetDescriptions:nil,sampleBufferOut:&sample)
    precondition(status==noErr)
    let result=sample!
    let stored=CMSampleBufferSetDataBufferFromAudioBufferList(result,blockBufferAllocator:kCFAllocatorDefault,blockBufferMemoryAllocator:kCFAllocatorDefault,flags:0,bufferList:pcm.audioBufferList)
    precondition(stored==noErr)
    precondition(CMSampleBufferSetDataReady(result)==noErr)
    return result
}
func load(_ path:String)->[Int16]{
 let data=try! Data(contentsOf:URL(fileURLWithPath:path))
 var samples=[Int16](repeating:0,count:data.count/2)
 _=samples.withUnsafeMutableBytes{data.copyBytes(to:$0)}
 return samples
}

func simulate(_ media:[Int16],_ mic:[Int16],_ delay:Int,_ user:Bool)throws->(Int,Int){
    let monitor=PlaybackReference()
    let vad=NativeSpeechGate()
    var clips=0,blocked=0
    var now=100.0
    var state:Float=0
    var seed:UInt32=874
    func signal(_ v:[Int16],_ i:Int)->Float{i>=0 && i<v.count ? Float(v[i]):0}
    let stop=max(mic.count,media.count)+delay+36800
    for base in stride(from:0,to:stop,by:320){
        var pcm=[Int16](),ref=[Float]()
        for index in base..<base+320 {
            let pos=index-16000
            let y=signal(media,pos)/32768,z=signal(media,pos+1)/32768
            ref.append(y);ref.append((2*y+z)/3);ref.append((y+2*z)/3)
            let later=pos-delay
            let reflected=signal(media,later)+0.32*signal(media,later-132)+0.14*signal(media,later-781)
            state+=0.58*(reflected-state)
            seed &*= 1664525;seed &+= 1013904223
            let noise=Float(Int(seed>>24)-127)*0.13
            let level=(user ? 0.09:0.38)*state+0.81*signal(mic,pos)+noise
            pcm.append(Int16(clamping:Int(level)))
        }
        now+=0.02
        let packet=try buffer(ref[...],48000)
        monitor.consume(packet,now:now)
        if let heard=vad.feed(pcm,db:0){
            clips+=1
            let reject=monitor.isPlayback(heard,now:now)
            if reject{blocked+=1}
            if !user && !reject{print("miss",delay,heard.count,monitor.score(heard,now:now))}
            if user && !reject{return (clips,blocked)}
            if !user{
                precondition(!monitor.isPlayback(heard,now:now+2))
                monitor.stop()
                precondition(!monitor.isPlayback(heard,now:now))
                return (clips,blocked)
            }
        }
    }
    monitor.stop()
    return (clips,blocked)
}
let tracks=CommandLine.arguments.dropFirst().map(load)
var echoes=0,passed=0
for i in tracks.indices{
    let speech=tracks[i]
    for delay in [353,1873,3761]{
        let (count,blocked)=try simulate(speech,[],delay,false)
        if count==1 && blocked==1 {echoes+=1}
    }
    let (heard,rejected)=try simulate(tracks[(i+3)%tracks.count],speech,990,true)
    if heard>rejected {passed+=1}
}
print("Playback blocked",echoes,"/",tracks.count*3,"Overlapping commands passed",passed,"/",tracks.count)
guard echoes==tracks.count*3,passed==tracks.count else{exit(1)}
"""
with tempfile.TemporaryDirectory() as d:
    temp=Path(d)
    native=temp/"native"
    subprocess.run([root/"compile-vad.sh",native],check=True)
    vendor=root/"ThirdParty/WebRTC"
    (temp/"Check.swift").write_text(swift)
    subprocess.run(["swiftc","-O","-I",vendor,"-import-objc-header",vendor/"webrtc/common_audio/vad/include/webrtc_vad.h",
                    temp/"Check.swift",native/"libRelayVAD.a","-o",temp/"check"],check=True)
    files=[]
    phrases=["크롬에서 새 탭 열어서 유튜브 열어","설정을 눌러 줘","안녕하세요","아래로 스크롤해 줘",
             "검색 버튼 어디야","코덱스 눌러 줘","지금 몇 시야","릴레이 멈춰",
             "마이크 꺼 줘","안녕","새 채팅 한 번만 클릭해 줘","여러분 구독 버튼을 눌러 주세요"]
    for i,phrase in enumerate(phrases):
        source=temp/(str(i)+".aiff")
        out=source.with_suffix(".wav")
        subprocess.run(["say","-v","Yuna","-r",str([162,185,205][i%3]),"-o",source,phrase],check=True)
        subprocess.run(["afconvert",source,out,"-d","LEI16@16000","-f","WAVE","-c","1"],check=True)
        with wave.open(str(out)) as w:
            assert w.getsampwidth()==2 and w.getnchannels()==1 and w.getframerate()==16000
            dest=source.with_suffix(".pcm")
            dest.write_bytes(w.readframes(w.getnframes()))
            files.append(dest)
    subprocess.run([temp/"check",*files],check=True)
