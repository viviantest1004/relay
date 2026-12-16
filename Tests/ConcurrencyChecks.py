"""Exercise Relay's audio path and task controller without using a microphone,
screen capture or input events. The local fake server delays speech on purpose.
--mini additionally sends one included fixture and synthetic speech to the
already configured inference host. No command can dispatch to the desktop.
"""
import os
import argparse
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import tempfile
from threading import Thread
import time
import wave

tests=Path(__file__).resolve().parent
root=tests.parent
parser=argparse.ArgumentParser()
parser.add_argument('--mini',action='store_true')
options=parser.parse_args()

class DelayedSpeech(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass
    def do_POST(self):
        request=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if 'audio' in request:
            assert base64.b64decode(request['audio']).startswith(b'RIFF')
            time.sleep(.48)
            body={'action':'transcript','note':'릴레이, 설정 눌러 줘'}
        else:
            assert request['task']=='왼쪽 파란 버튼에 뭐라고 써 있어?'
            time.sleep(.06)
            body={'action':'done','note':'해오름'}
        content=json.dumps(body).encode()
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(content)))
        self.end_headers()
        self.wfile.write(content)

swift=(root/'Relay.swift').read_text().split('\n@main\nstruct RelayEntry {')[0]
swift+="\n"+(root/'Execution.swift').read_text()
swift+="\n"+(root/'Languages.swift').read_text().replace('import Foundation\n','',1)
os.environ['RELAY_LANG']='ko'
swift=swift.replace('        let request=RelayRequest(text)','        fatalError("speech attempted to preempt a task")\n        let request=RelayRequest(text)')
a=swift.index('    var url:URL{URL(string:"http://127.')
b=swift.index('\n',a)
swift=swift[:a]+'    var url:URL{URL(string:CommandLine.arguments[1])!}'+swift[b:]
swift+=r"""
extension Desk {
    func overlapTest(_ samples:[Int16],image:String,delayed:Bool) async throws {
        whereTo = .mini
        let worker=VoiceFrontEnd()
        frontEnd=worker
        speech=SpeechChannel()
        recording=true
        precondition(barTitle=="마이크 켜짐")
        microphoneUpdate(.init(level:-25,speaking:true,elapsed:0.46,cuts:0,count:0,samples:nil,timestamp:0))
        precondition(barTitle=="듣는 중")
        microphoneUpdate(.init(level:-76,speaking:false,elapsed:0,cuts:0,count:0,samples:nil,timestamp:0.9))
        precondition(barTitle=="마이크 켜짐" && recording)
        status="작업 중"
        let began=ProcessInfo.processInfo.systemUptime
        // A genuine VAD segment is sent by the same path used for mic input.
        // No audio input device is started.
        for offset in stride(from:0,to:samples.count,by:743){
            let chunk=Array(samples[offset..<min(samples.count,offset+743)])
            worker.feed(chunk,db:-38){[weak self] event in
                DispatchQueue.main.async{self?.microphoneUpdate(event)}
            }
        }
        for _ in 0..<300{
            if hearing{break}
            try await Task.sleep(for:.milliseconds(5))
        }
        precondition(hearing && voiceSegments==1 && barTitle=="인식 중")
        let sent=ProcessInfo.processInfo.systemUptime
        busy=true
        precondition(barTitle=="작업 중")
        var steps=0
        var during=0
        let movement=Task{ @MainActor in
            while !Task.isCancelled && (self.busy || self.hearing) {
                steps+=1
                if self.hearing{during+=1}
                try? await Task.sleep(for:.milliseconds(16))
            }
        }
        task=movement
        let response=try await request(["mode":"answer","image":image,"task":"왼쪽 파란 버튼에 뭐라고 써 있어?","history":[]])
        let vision=ProcessInfo.processInfo.systemUptime
        precondition(response.note.contains("해오름") && busy)
        if delayed {precondition(hearing,"image should finish during simulated ASR")}
        finishAction("작업 완료")
        for _ in 0..<600{
            if !hearing {break}
            try await Task.sleep(for:.milliseconds(5))
        }
        let end=ProcessInfo.processInfo.systemUptime
        precondition(!hearing && recording && recognized==1 && unmatched==1 && commands==0)
        precondition(!movement.isCancelled && !busy && status=="작업 완료" && input.isEmpty)
        precondition(steps>=1 && during>=1)
        print("PASS, image response ms",Int((vision-sent)*1000),"total ms",Int((end-began)*1000),"ticks during ASR",during)
        movement.cancel()
        // A late action must not undo an intervening job. Microphone pause
        // can still take effect without stopping work or overwriting status.
        let clip=SpeechClip(samples:samples,ended:sent,cut:false)
        acceptSpeech(.init(text:"크롬에서 유튜브 열어",intent:.command("크롬에서 유튜브 열어")),clip:clip,occupied:false)
        precondition(commands==0 && unmatched==2)
        busy=true;status="계속 작업 중"
        acceptSpeech(.init(text:"마이크 꺼 줘",intent:.pause),clip:clip,occupied:true)
        precondition(!recording && busy && status=="계속 작업 중")
        busy=false;completion=""
        precondition(barTitle=="Relay" && voiceState=="Relay")
        print("PASS late result, voice indicators and pause")
    }
}
let app=NSApplication.shared
app.setActivationPolicy(.prohibited)
let fixture=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2]))
var samples=[Int16](repeating:0,count:fixture.count/2)
_=samples.withUnsafeMutableBytes{fixture.copyBytes(to:$0)}
let image=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[3])).base64EncodedString()
let desk=Desk()
try await desk.overlapTest(samples,image:image,delayed:CommandLine.arguments[4]=="mock")
"""
with tempfile.TemporaryDirectory() as tmp:
    tmp=Path(tmp)
    vendor=root/'ThirdParty/WebRTC'
    native=tmp/'native'
    subprocess.run([root/'compile-vad.sh',native],check=True)
    (tmp/'check.swift').write_text(swift)
    subprocess.run(['swiftc','-target','arm64-apple-macosx15.0','-default-isolation','MainActor',
                    '-I',vendor,'-import-objc-header',vendor/'webrtc/common_audio/vad/include/webrtc_vad.h',
                    tmp/'check.swift',native/'libRelayVAD.a','-o',tmp/'check'],check=True)
    subprocess.run(['say','-v','Yuna','-r','190','-o',tmp/'voice.aiff','왼쪽 코드 리뷰 눌러 줘'],check=True)
    subprocess.run(['afconvert',tmp/'voice.aiff',tmp/'voice.wav','-d','LEI16@16000','-f','WAVE','-c','1'],check=True)
    with wave.open(str(tmp/'voice.wav')) as w:
        (tmp/'source.pcm').write_bytes(bytes(32000)+w.readframes(w.getnframes())+bytes(24000))
    def run(url,kind):
        subprocess.run([tmp/'check',url,tmp/'source.pcm',tests/'Examples'/'Controls.png',kind],timeout=25,check=True)
    with ThreadingHTTPServer(('127.0.0.1',0),DelayedSpeech) as http:
        t=Thread(target=http.serve_forever,daemon=True)
        t.start()
        try:run('http://127.0.0.1:%d/'%http.server_port,'mock')
        finally:http.shutdown()
    if options.mini:run('http://127.0.0.1:17862/','mini')
