"""Exercise the real WebRTC + Swift pipeline with synthetic speech and noise.
Optional --host sends only these synthetic WAVs to the chosen running engine.
No microphone access, desktop input, persistent audio, or captured screenshots.
"""
import argparse
import array
import base64
import json
import math
from pathlib import Path
import random
import re
import statistics
import subprocess
import tempfile
import urllib.request
import wave

root=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument('--host',choices=['mini','local'])
args=parser.parse_args()
if args.host:
    url='http://127.0.0.1:'+('17862' if args.host=='mini' else '17863')+'/'
    status=json.load(urllib.request.urlopen(url,timeout=5))
    assert 'BF16' in status['asr'] and status['asrReady'],status
    print(status['asr'])
swift=(root/'Relay.swift').read_text()
gate=swift[swift.index('nonisolated final class NativeSpeechGate'):swift.index('final class LiveMic:')]
main='''import Foundation
'''+gate+'''
for arg in CommandLine.arguments.dropFirst(){
    let path=URL(fileURLWithPath:arg)
    let data=try Data(contentsOf:path)
    var input=[Int16](repeating:0,count:data.count/2)
    _=input.withUnsafeMutableBytes{data.copyBytes(to:$0)}
    let gate=NativeSpeechGate()
    var clips=0
    var endpoint=0
    for start in stride(from:0,to:input.count,by:743){
        let samples=Array(input[start..<min(start+743,input.count)])
        if let words=gate.feed(samples,db:0) {
            endpoint=start+samples.count
            try wav(words).write(to:path.appendingPathExtension(String(clips)+".wav"))
            clips+=1
        }
    }
    let name=path.lastPathComponent
    let expected=name.hasPrefix("noise") ? 0:name.hasPrefix("multi") ? 5:1
    precondition(clips==expected && gate.gate.forced==0 && !gate.talking,name+" clips="+String(clips))
    if name.hasPrefix("end-"){
        let last=Int(name.split(separator:"-")[1])!
        let lag=(endpoint-last)/16
        precondition(lag>=0 && lag<560,name+" tail ms="+String(lag))
    }
}
'''
def samples(directory,text,rate):
    src=directory/('source-'+str(rate)+'.aiff')
    wav=src.with_suffix('.wav')
    subprocess.run(['say','-v','Yuna','-r',str(rate),'-o',str(src),text],check=True)
    subprocess.run(['afconvert',str(src),str(wav),'-d','LEI16@16000','-f','WAVE','-c','1'],check=True)
    with wave.open(str(wav)) as reader:
        assert reader.getnchannels()==1 and reader.getsampwidth()==2
        result=array.array('h',reader.readframes(reader.getnframes()))
    src.unlink();wav.unlink()
    return result

def save(directory,name,data,db,skip=0):
    rng=random.Random(name)
    sigma=32768*10**(db/20)
    noise=0.
    out=array.array('h')
    for i,value in enumerate(data):
        noise=0.85*noise+0.527*rng.gauss(0,sigma)
        v=value+(round(noise) if i>=skip else 0)
        out.append(max(-32768,min(32767,v)))
    dest=directory/(name+'.pcm')
    dest.write_bytes(out.tobytes())
    return dest

with tempfile.TemporaryDirectory() as temporary:
    temp=Path(temporary)
    native=temp/'native'
    subprocess.run([root/'compile-vad.sh',native],check=True)
    vendor=root/'ThirdParty/WebRTC'
    (temp/'Check.swift').write_text(main)
    subprocess.run(['swiftc','-O','-I',vendor,'-import-objc-header',vendor/'webrtc/common_audio/vad/include/webrtc_vad.h',
                   temp/'Check.swift',native/'libRelayVAD.a','-o',temp/'check'],check=True)
    fixtures=[]
    greetings={}
    for db in [-66,-50,-40,-32,-24]:
        fixtures.append(save(temp,'noise'+str(db),[0]*192000,db,skip=6400))
    def keys(data,offset,step):
        rng=random.Random(226)
        for i in range(offset,len(data)-540,step):
            for j in range(540):
                data[i+j]+=round(2000*rng.gauss(0,1)*math.exp(-4*j/540))
    taps=[0]*98000
    keys(taps,18500,2619)
    fixtures.append(save(temp,'noise-typing',taps,-58))
    for i,phrase in enumerate(['설정을 눌러 줘','아래로 스크롤해 줘','크롬에서 새 탭 열어서 유튜브 열어']):
        sample=samples(temp,phrase,185)
        peak=max(map(abs,sample))
        last=19200+max(j for j,v in enumerate(sample) if abs(v)>0.01*peak)
        for condition in ['hum','typing','quiet']:
            scale=(100 if condition=='quiet' else 5900)/peak
            data=[0]*19200+[round(v*scale) for v in sample]+[0]*96000
            if condition=='hum':
                for j in range(last+1,len(data)):
                    data[j]+=round(420*math.sin((j-last)*2*math.pi*91/16000))
            if condition=='typing':
                keys(data,last+1600,3222)
            fixtures.append(save(temp,'end-%d-%s-%d'%(last,condition,i),data,-79 if condition=='quiet' else -62))
    for word in ['안녕','안녕하세요']:
        for rate in [158,180,198,221,240]:
            sample=samples(temp,word,rate)
            for db in [-65,-40]:
                f=save(temp,word+str(rate)+'-'+str(-db),[0]*19200+list(sample)+[0]*19600,db)
                fixtures.append(f)
                greetings[f]=word
    navigation={}
    for rate in [160,185,198,205,226]:
        word="크롬에서 새 탭 열어서 유튜브 열어"
        sample=samples(temp,word,rate)
        f=save(temp,"nav"+str(rate),[0]*19200+list(sample)+[0]*19600,-55)
        fixtures.append(f)
        navigation[f]=word.replace(' ','')
    sequence=[0]*19200
    for label in ['설정을 눌러 줘','코덱스 눌러 줘','안녕하세요','팔 곱하기 칠은 얼마야','마이크 꺼 줘']:
        sequence+=list(samples(temp,label,185))+[0]*16500
    fixtures.append(save(temp,'multi',sequence,-45))
    subprocess.run([temp/'check',*fixtures],check=True)
    print('PASS: 6 noise streams, 9 endpoints, 20 greeting segments, 5 browser commands, 5 consecutive utterances')
    if args.host:
        def count_hits(group):
            hits=0
            for src,expected in group.items():
                payload={'role':args.host,'audio':base64.b64encode(Path(str(src)+'.0.wav').read_bytes()).decode()}
                req=urllib.request.Request(url,json.dumps(payload).encode(),{'Content-Type':'application/json'})
                reply=json.load(urllib.request.urlopen(req,timeout=20))
                if reply['action']=='transcript' and re.sub(r'[^가-힣]','',reply['note'])==expected:
                    hits+=1
                else:print(src.stem,reply['note'])
            return hits
        for name,group in [('Greeting',greetings),('Browser',navigation)]:
            hits=count_hits(group)
            print(name,'transcripts',hits,'/',len(group))
            assert hits==len(group)
