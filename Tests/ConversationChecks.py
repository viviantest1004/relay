"""Run the same utterance routing as Relay without opening the microphone,
sending audio anywhere, or creating mouse, keyboard or browser events.
"""
import os
from pathlib import Path
import subprocess
import tempfile

tests=Path(__file__).resolve().parent
source=(tests.parent/"Relay.swift").read_text()
def section(start,end):
    i=source.index(start)
    return source[i:source.index(end,i)]

# These checks describe a Korean user. Other languages are covered by LanguageChecks.
os.environ["RELAY_LANG"]="ko"
swift="import Foundation\nimport Vision\n"
swift+=(tests.parent/"Languages.swift").read_text().replace("import Foundation\n","",1)
swift+=section("struct Step:", "final class Panel:")
swift+=section("nonisolated func dockGoal(", "struct Target {")
swift+=section("nonisolated struct QuickLabel:", "func findChatControl(")
swift+=section("nonisolated struct WebNavigation:", "enum Failure:")
swift+=section("enum Intent:", "final class DragControl")
swift+=r"""
let samples=try JSONDecoder().decode([String:[String]].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
var errors=0
func check(_ condition:Bool,_ why:String){
    if !condition{errors+=1;print("FAIL",why)}
}
for key in samples.keys.sorted(){
    let list=samples[key]!
    let before=errors
    for text in list{
        var session=VoiceSession()
        let result=session.classify(text,ended:100,duration:2.4)
        check((result != .ignore) == (key=="명령"),text)
        if key != "명령"{
            var locked=VoiceSession()
            check(locked.classify(text,ended:100,duration:1.7,strict:true) == .ignore,"strict "+text)
        }
    }
    print(key,list.count-(errors-before),"/",list.count)
}
let click="설정 눌러 줘"
let site="크롬에서 새 탭 열어서 유튜브 열어"
for name in ["민수야","수빈아,","엄마","이현 씨","자기야","여러분","아빠","선생님"]{
    var session=VoiceSession()
    check(session.classify(name,ended:1,duration:0.6) == .ignore,name)
    check(session.classify(site,ended:4,duration:2.8) == .ignore,"after "+name)
    check(session.classify("릴레이, "+click,ended:5,duration:1.3) == .command(click),"direct "+name)
    check(session.classify(site,ended:10,duration:2.9) == .command(site),"recovery "+name)
}
var session=VoiceSession()
check(session.classify("민주나 "+site,ended:1,duration:3) == .ignore,"ASR name fusion")
check(session.classify(click,ended:6,duration:1.2) == .command(click),"resumed")
check(session.classify("아니",ended:7,duration:0.6) == .ignore,"fragment after task")
check(session.classify("저거",ended:8,duration:0.7) == .ignore,"fragment 2")
check(session.classify(site,ended:10,duration:2,busy:true) == .ignore,"busy interrupt")
check(session.classify("릴레이, "+site,ended:11,duration:2,busy:true) == .ignore,"do not preempt an active task")
check(session.classify("멈춰",ended:13,duration:1,strict:true,busy:true) == .halt,"stop")
check(session.classify("마이크 꺼 줘",ended:14,duration:1,strict:true,busy:true) == .pause,"pause")
check(session.classify("릴레이",ended:16,duration:0.6,strict:true) == .command("릴레이"),"wake")
check(session.classify(click,ended:18,duration:1,strict:true) == .command(click),"one turn")
check(session.classify(click,ended:19,duration:1,strict:true) == .ignore,"end wake")
check(session.classify("릴레이",ended:20,duration:0.6,strict:true) == .command("릴레이"),"wake 2")
check(session.classify(click,ended:28,duration:1,strict:true) == .ignore,"expiry")
check(session.classify("영상에서 들은 이야기",ended:35,duration:5,cut:true) == .ignore,"split")
check(session.classify(site,ended:38,duration:3) == .ignore,"split tail")
check(session.classify(site,ended:42,duration:3) == .command(site),"after split")
check(session.classify("이거 뭐야?",ended:43,duration:1) != .ignore,"follow-up")
check(session.classify("이거 뭐야?",ended:55,duration:1) == .ignore,"expired follow-up")
check(session.classify("릴레이, 이거 뭐야?",ended:57,duration:1) != .ignore,"explicit question")
check(session.classify("릴레이, 유튜브 열지 마",ended:59,duration:1) == .ignore,"negative")
check(session.classify("릴레이야, 안녕",ended:61,duration:1) != .ignore,"hello")
check(session.classify("릴레이한테 설정 눌러 달라고 해",ended:64,duration:1) == .ignore,"reported")
if errors>0{exit(1)}
print("PASS conversation and wake transitions")
"""
with tempfile.TemporaryDirectory() as tmp:
    file=Path(tmp)/"Check.swift"
    file.write_text(swift)
    subprocess.run(["swift",file,tests/"VoicePhrases.json"],check=True)
