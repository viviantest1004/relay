"""Check the command budget without a microphone, a running agent, or desktop input."""
import os
import pathlib
import subprocess
import tempfile

source = (pathlib.Path(__file__).resolve().parents[1] / "Relay.swift").read_text()

def section(start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]

os.environ["RELAY_LANG"] = "ko"
code = "import Foundation\nimport Vision\nimport ImageIO\nimport ApplicationServices\n"
code += (pathlib.Path(__file__).resolve().parents[1]/"Languages.swift").read_text().replace("import Foundation\n","",1)
code += section("struct Step:", "final class Panel:")
code += section("nonisolated func dockGoal(", "struct Target {")
code += section("nonisolated struct QuickLabel:", "func findChatControl(")
code += section("nonisolated struct WebNavigation:", "enum Failure:")
code += section("nonisolated struct BrowserTabs:", "@MainActor final class Desk:")
code += section("struct ListenerGate {", "final class LiveMic:")
code += section("enum Intent:", "final class DragControl")
code += """
for phrase in ["새 채팅 클릭", "새 채팅 눌러 줘", "새 채팅 버튼을 한 번만 클릭해 줘", "새로운 채팅 클릭하라고", "새 채팅", "New Chat click", "가져오기 눌러줘"] {
    var limit = CommandLimit(phrase)
    var sent = 0
    for i in 0..<20 {
        let proposed = Step(action:"click",note:"",x:20+i*35,y:45)
        if limit.take(proposed) { sent += 1 }
    }
    precondition(sent == 1 && limit.complete, phrase)
}
// Exercise both the text and speech entry points. These tests never open a URL.
for raw in ["크롬열어", "크롬 열어 줘.", "구글 크롬을 열어줘", "크롬을 열어", "크롬 켜", "크롬 실행해 줘", "Chrome 열어", "GOOGLE CHROME 켜줘", "릴레이, 크롬 열어", "일단 크롬 좀 띄워줘", "크롬 창 열어줘", "크롬 보여줘"] {
    guard let app=ApplicationRequest(raw),app.bundle=="com.google.Chrome",!app.newTab,
          case .command(let text)=intent(raw,context:false,strict:false),
          ApplicationRequest(text)?.bundle==app.bundle else{fatalError(raw)}
}
for raw in ["크롬에서 새 탭 열어", "크롬 새 탭 하나 열어 줘", "크롬 열고 새 탭 열어", "구글크롬에 새탭열어"] {
    guard let app=ApplicationRequest(raw),app.bundle=="com.google.Chrome",app.newTab else{fatalError(raw)}
}
for raw in ["크롬을 열지마","크롬","그럼 열어","그럼 열어줘","크롬이 뭐야","구글 그룹 열어","엄마 크롬 열어","설정 아이콘 클릭","크롬 눌러줘","크롬에서 새 탭 열어서 유튜브 열어","문 열어","크롬 열어 달래","크롬 열어줘 라고 했어","'크롬 열어'","크롬 말고 사파리 열어","크롬 열고 검색해","크롬을 어떻게 열어?","크롬 새 탭 열어서 결제해","file:///Applications/Bad.app 열어","새 탭 열어","크롬 열어 그리고 종료해"] {
    precondition(ApplicationRequest(raw)==nil,raw)
}
for (raw,id) in [("계산기 열어","com.apple.calculator"),("파인더 열어","com.apple.finder"),("사파리 실행해","com.apple.Safari"),("설정 열어","com.apple.systempreferences"),("메모 열어","com.apple.Notes"),("VS Code 열어","com.microsoft.VSCode")]{
    precondition(ApplicationRequest(raw)?.bundle==id,raw)
}
let webCommand="크롬에서 새탭열어서 유튜브열어"
for phrase in [webCommand,"크롬에서 새 탭 열어서 유튜브 열어.","크롬에서 새 탭을 열고 youtube.com에 들어가",
               "유튜브를 크롬에서 새 탭으로 열어","구글 크롬에서 새 탭 열어서 유튜브 열어 줘.",
               "크롬에서 새 탭 열고 유튜브 틀어줘.","크롬에서 새 탭을 하나 열고 유튜브 열어줘","크롬 새 탭으로 유튜브 켜 줘","크롬 세 탭으로 유튜브 켜줘."] {
    guard let nav=WebNavigation(phrase),nav.requestsTab,nav.browser=="com.google.Chrome",
          nav.url.absoluteString=="https://www.youtube.com/" else{fatalError(phrase)}
    guard case .command(let text)=intent(phrase,context:false,strict:false),
          WebNavigation(text)?.host==nav.host else{fatalError(phrase)}
}
for phrase in ["크롬에서 유튜브 열지 마","유튜브 여는 법 알려줘","크롬에서 새 탭 여는 방법이 뭐야?",
               "유튜브 클릭","크롬에서 새탭 열기","크롬에서 유튜브 열고 좋아요 눌러줘","크롬에서 유튜브 열고 보내줘",
               "크롬에서 file:///tmp/a 열어줘","크롬에서 user@example.com 열어","크롬에서 127.0.0.1 열어",
               "크롬에서 유튜브 열고 네이버 열어","엄마, 크롬에서 유튜브 열어줘"]{
    precondition(WebNavigation(phrase)==nil,phrase)
}
for phrase in ["유튜브를 크롬으로 열어줘","유튜브 크롬으로 열어","유튜브를 구글 크롬에서 열어"] {
    guard let nav=WebNavigation(phrase),nav.browser=="com.google.Chrome",nav.host=="www.youtube.com" else{fatalError(phrase)}
}
precondition(intent(webCommand,context:false,strict:true) == .ignore)
precondition(intent("릴레이, "+webCommand,context:false,strict:true) == .command(webCommand))
precondition(intent("엄마, 크롬에서 유튜브 열어줘",context:false,strict:false) == .ignore)
precondition(WebNavigation("사파리에서 새 탭으로 네이버 열어줘.")?.browser=="com.apple.Safari")
precondition(WebNavigation("사파리에서 새 탭으로 네이버 열어줘.")?.host=="www.naver.com")
precondition(WebNavigation("유튜브 뮤직 열어 줘.")?.host=="music.youtube.com")
precondition(WebNavigation("크롬에서 https://example.com/ 열어")?.host=="example.com")
precondition(BrowserTabs.sameSite("https://www.youtube.com/","www.youtube.com"))
precondition(BrowserTabs.sameSite("youtube.com","www.youtube.com"))
for value in ["https://youtube.com.evil.invalid/","https://evil.invalid/youtube.com","https://name@youtube.com/",
              "https://music.youtube.com/","file:///youtube.com",""] {
    precondition(!BrowserTabs.sameSite(value,"www.youtube.com"),value)
}
var duplicate=VoiceDebounce()
precondition(duplicate.accepts(ended:0))
precondition(!duplicate.accepts(ended:0))
precondition(!duplicate.accepts(ended:-0.2))
precondition(duplicate.accepts(ended:0.8))
precondition(duplicate.accepts(ended:1.7))
for (raw,expected) in [
    ("1000그램은 몇키로그램이야","1000 g = 1 kg"),
    ("1,000 g은 몇 kg이야?","1000 g = 1 kg"),
    ("천 그램은 몇 킬로그램이야?","1000 g = 1 kg"),
    ("1000그램은 몇 키로야","1000 g = 1 kg"),
    ("1키로그램은 몇 그램이야","1 kg = 1000 g"),
    ("2.5kg을 g으로 바꿔줘","2.5 kg = 2500 g"),
    ("1킬로미터는 몇 미터야","1 km = 1000 m"),
    ("1시간은 몇 초야","1 시간 = 3600 초"),
    ("500밀리리터는 몇 리터야","500 mL = 0.5 L")
] {
    guard BriefQuery(raw)?.local==expected,case .command=VoiceSessionTest(raw) else{fatalError(raw+" / "+(BriefQuery(raw)?.local ?? "nil"))}
}
func VoiceSessionTest(_ line:String)->Intent{
    var v=VoiceSession()
    return v.classify(line,ended:5,duration:2)
}
for raw in ["1000그램은 몇미터야","1kg짜리 사과 두개 가격","2kg는 몇 칼로리야"]{
    precondition(MetricQuestion.answer(raw)==nil,raw)
}
for raw in ["물은 왜 투명해?", "프랑스 수도는 어디야", "하늘은 왜 파란색이야", "한국의 수도는 뭐야", "광합성이 뭔지 알려줘", "태양계 행성은 몇 개야", "지구가 왜 둥글어", "피타고라스 정리가 뭐야", "중력은 뭐야", "프랑스의 수도가 어디인가요?", "세종대왕이 누구야", "고래는 포유류야?", "미국의 수도는 어디야"] {
    guard BriefQuery(raw) != nil,case .command=VoiceSessionTest(raw) else{fatalError("query "+raw)}
}
for raw in ["애플 뮤직 홈", "애플 뮤직에서 홈 눌러 줘", "애플의 뮤직 홈을 클릭해", "Apple Music 홈 버튼 눌러줘", "애플뮤직 홈으로 가줘", "애플 뮤직 홈 버튼 클릭해.", "애플 뮤직 열어서 홈 눌러 줘"] {
    guard let req=VisibleRequest(raw),req.app.bundle=="com.apple.Music", QuickLabel(req.instruction)?.name=="홈",case .command=VoiceSessionTest(raw) else{fatalError("scope "+raw)}
}
print("Verified app launch, speech deduplication, units, questions, and visual targets")
var multi = CommandLimit("검색창 누르고 검색어 입력해 줘")
precondition(multi.take(Step(action:"click",note:"",x:210,y:155)))
precondition(!multi.take(Step(action:"click",note:"",x:212,y:161)))
precondition(multi.take(Step(action:"type",note:"",text:"검색어")))
precondition(intent("새 채팅 눌러줘.",context:false,strict:false) == .command("새 채팅 눌러줘."))
precondition(intent("새 채팅 눌러줘.",context:false,strict:true) == .ignore)
precondition(QuickLabel("새 폴더 만드는 버튼이 어디에 있어? 누르지 말고 위치만 표시해줘.")?.name=="새폴더")
let button=SidebarText(title:"새채팅",box:CGRect(x:40,y:108,width:40,height:14))
let nearby=SidebarText(title:"검색",box:CGRect(x:40,y:170,width:43,height:15))
let message=SidebarText(title:"새채팅클릭하라하면계속새채팅을클릭하고",box:CGRect(x:40,y:108,width:230,height:14))
precondition(SidebarText.exact([button,nearby])==CGPoint(x:60,y:115))
precondition(SidebarText.exact([message,nearby])==nil)
for phrase in ["코덱스 눌러 줘", "왼쪽 위에 있는 Codex 드롭다운 눌러줘", "코덱스 메뉴를 눌러줘", "화면 왼쪽 위 코덱스를 클릭해줘", "Codex 옆 화살표 클릭", "코덱스라고 적힌 버튼을 눌러줘"]{
    guard let q=QuickLabel(phrase),q.name=="codex",q.click else{fatalError(phrase)}
}
for phrase in ["설정을 눌러 줘", "Dock의 시스템 설정 아이콘 클릭", "설정 눌러봐", "독에 있는 설정 아이콘을 눌러줘"] {
    precondition(dockGoal(phrase)=="시스템설정",phrase)
}
precondition(dockGoal("설정 말고 다른 아이콘 눌러줘")==nil)
precondition(QuickLabel("코덱스 위치 알려 줘")?.click==false)
precondition(QuickLabel("코덱스 누르지 마")==nil)
precondition(QuickLabel.labelText("Codex와 함께 작업하세요") != "codex")
precondition(QuickLabel.labelText("Codex ~")=="codex")
precondition(QuickLabel.labelText("Codex -")=="codex")
let q=QuickLabel("코덱스 눌러 줘")!
let row=QuickLabel.Row(text:"Codex",box:CGRect(x:50,y:75,width:90,height:21),confidence:1)
func rank(_ arrow:Bool,_ stack:Bool,_ side:Bool,_ embedded:Bool=false,_ button:Bool=false)->Int{
    let item=QuickLabel.Evidence(row:row,arrow:arrow,stack:stack,aligned:false,embedded:embedded)
    return q.score(item,pressable:button,top:true,side:side,edge:true,height:14)
}
precondition(rank(false,false,false)==0)
precondition(rank(true,true,true)>rank(false,true,true))
precondition(rank(false,true,true,true)==0)
precondition(rank(false,false,false,false,true)>0)
precondition(q.inDirection(CGPoint(x:30,y:100),goal:"왼쪽 위 코덱스 클릭"))
precondition(!q.inDirection(CGPoint(x:480,y:820),goal:"왼쪽 위 코덱스 클릭"))
// The captured menu shows an additional Codex label below the real dropdown.
if CommandLine.arguments.count>1{
    let url=URL(fileURLWithPath:CommandLine.arguments[1])
    let source=CGImageSourceCreateWithURL(url as CFURL,nil)!
    let picture=CGImageSourceCreateImageAtIndex(source,0,nil)!
    let full=CGRect(x:0,y:0,width:picture.width,height:picture.height)
    let seen=QuickLabel.read(picture,in:full,fast:true)
    let results=q.evidence(picture,rows:seen,goal:"코덱스 클릭")
    let arrows=results.filter{$0.arrow}
    precondition(arrows.count==1 && arrows[0].row.box.midY<170,"menu arrow")
    let placeholder=QuickLabel.Row(text:"Codex와 함께 작업하세요",box:row.box,confidence:1)
    precondition(q.evidence(picture,rows:[placeholder],goal:"코덱스 클릭").isEmpty)
    print("Verified dropdown in captured menu")
}
precondition(intent("마이크 꺼져.",context:false,strict:false) == .pause)
precondition(intent("설정을 눌러주어.",context:false,strict:false) == .command("설정을 눌러 줘."))
precondition(intent("릴레이 멈춰",context:true,strict:true) == .halt)
for phrase in ["안녕.", "안녕하세요!", "내 말 들려?", "릴레이", "릴레이 안녕.", "안녕, 릴레이."]{
    guard case .command(let text)=intent(phrase,context:false,strict:false),
          let query=BriefQuery(text),query.local != nil,!query.screen,!query.calculate
    else{fatalError(phrase)}
}
precondition(intent("안녕",context:false,strict:true) == .ignore)
precondition(intent("릴레이 안녕",context:false,strict:true) == .command("릴레이 안녕"))
precondition(BriefQuery.greeting("안녕히 계세요") == nil)
precondition(BriefQuery.greeting("엄마 안녕") == nil)
precondition(BriefQuery("설정 버튼을 누르면 어떻게 돼?")?.local=="Mac의 시스템 설정이 열려요.")
precondition(BriefQuery("설정 눌러 줘")==nil)
precondition(BriefQuery("설정 눌러줄래?")==nil)
precondition(BriefQuery("한국의 수도가 어디야?")?.screen==false)
precondition(BriefQuery("화면에 뭐라고 써 있어?")?.screen==true)
for phrase in ["거기에 두 배 해 줘", "괄호 열고 8 더하기 4 괄호 닫고 곱하기 3", "12,500원의 15%", "칠 곱하기 팔은 얼마야?",
               "2^10", "2−1","8*7+4","0.1+0.2","1/3","루트 16은 얼마야?", "50,000원에 부가세 10% 더해줘"] {
    precondition(BriefQuery(phrase)?.calculate==true,phrase)
    precondition(BriefQuery(phrase)?.screen==false,phrase)
    guard case .command = intent(phrase,context:false,strict:false) else{fatalError(phrase)}
}
for phrase in ["1+2 입력해","볼륨 50%로 맞춰","설정 버튼 클릭", "더하기 버튼 눌러","계산기 열어줘"]{
    precondition(!BriefQuery.needsCalculator(phrase),phrase)
}
precondition(BriefQuery("화면에 보이는 금액을 모두 더해 줘")?.screen==true)
precondition(BriefQuery("화면에 보이는 금액을 모두 더해 줘")?.calculate==true)
precondition(DesktopGesture("아래로 세 줄 스크롤해 줘")?.steps == -3)
precondition(DesktopGesture("오른쪽으로 두 칸 스크롤해 줘")?.steps == -2)
precondition(DesktopGesture("왼쪽으로 스크롤해 줘")?.action == "hscroll")
precondition(DesktopGesture("Lime에서 Plum까지 드래그해 줘")?.anchor == "lime")
precondition(DesktopGesture("Lime에서 Plum까지 드래그해 줘")?.destination == "plum")
precondition(DesktopGesture("복사해 줘")?.key == "copy")
for (phrase,action) in [("Lime 우클릭","right"),("Lime 휠 클릭","middle"),("Lime 길게 눌러줘","hold"),
                          ("Lime에 마우스 올려줘","hover"),("Lime 더블 클릭","double")]{
    precondition(DesktopGesture(phrase)?.action==action,phrase)
}
for text in ["엄마, 설정 눌러 줘", "아까 새 채팅 눌러 달라고 했잖아", "코덱스 메뉴 물러줘", "오늘 저녁 뭐 먹을까?"]{
    precondition(intent(text,context:false,strict:false) == .ignore)
}
var escape=EscapePair()
precondition(!escape.hit(at:1.0))
precondition(!escape.hit(at:1.6))
precondition(!escape.hit(at:1.61,repeatKey:true))
precondition(escape.hit(at:1.73))
var gate=ListenerGate()
var chunks=0
func sample(_ count:Int,_ level:Double){
    for _ in 0..<count{
        if let clip=gate.feed([Int16](repeating:level > -55 ? 400:0,count:320),db:level){
            let blob=wav(clip)
            precondition(blob.count==44+2*clip.count && String(data:blob.prefix(4),encoding:.utf8)=="RIFF")
            chunks+=1
        }
    }
}
sample(60,-86)
sample(1,-29)
sample(40,-80)
precondition(chunks==0)
sample(35,-35)
sample(12,-85)
sample(22,-26)
sample(40,-85)
precondition(chunks==1)
sample(30,-35)
sample(45,-85)
precondition(chunks==2)
print("PASS")
"""
with tempfile.TemporaryDirectory() as directory:
    test = pathlib.Path(directory) / "Verify.swift"
    test.write_text(code)
    capture = pathlib.Path(__file__).resolve().parents[2] / "Relay-Codex-Menu.png"
    args = [str(capture)] if capture.is_file() else []
    subprocess.run(["swift", str(test), *args], check=True)
