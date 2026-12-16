"""Check that instructions in other languages reach the same routes as Korean ones.

No screen, microphone, model or input event is used. Everything here is text in, text out.
"""
import os
import pathlib
import re
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
source = (root / "Relay.swift").read_text()
execution = (root / "Execution.swift").read_text()

def section(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]

code = "import Foundation\nimport Vision\nimport ImageIO\nimport ApplicationServices\n"
code += (root / "Languages.swift").read_text().replace("import Foundation\n", "", 1)
code += section(source, "struct Step:", "final class Panel:")
code += section(source, "nonisolated func dockGoal(", "struct Target {")
code += section(source, "nonisolated struct QuickLabel:", "func findChatControl(")
code += section(source, "nonisolated struct WebNavigation:", "enum Failure:")
code += section(source, "enum Intent:", "final class DragControl")
code += section(execution, "struct RelayRequest {", "@MainActor final class Execution")

# Every fixed message the panel can show must have an English form.
shown = set()
for text in (source, execution):
    for call in (r'Failure\.message\("([^"\\]*[가-힣][^"\\]*)"\)', r'finishAction\("([^"\\]*[가-힣][^"\\]*)"',
                 r'status="([^"\\]*[가-힣][^"\\]*)"', r'\bshow\("([^"\\]*[가-힣][^"\\]*)"[,)]',
                 r'\bL\("([^"\\]*[가-힣][^"\\]*)"\)', r'case \.[a-z]+:return "([^"\\]*[가-힣][^"\\]*)"',
                 r'immediate="([^"\\]*[가-힣][^"\\]*)"', r'return "([^"\\]*[가-힣][^"\\]*[.요])"'):
        shown.update(re.findall(call, text))
phrases = "[" + ",".join('"' + s.replace('"', '\\"') + '"' for s in sorted(shown)) + "]"

CASES = [
    # language, said, internal form
    ("en", "click New chat", "New chat 눌러 줘"),
    ("en", "Please click the Save button", "Save 눌러 줘"),
    ("en", "press \"Continue\" for me", "Continue 눌러 줘"),
    ("en", "where is the search button?", "search 어디야"),
    ("en", "don't click, just show me Downloads", "Downloads 어디야"),
    ("en", "open Safari", "Safari 열어 줘"),
    ("en", "go to youtube", "youtube 열어 줘"),
    ("en", "go to Favorite Songs", "Favorite Songs 눌러 줘"),
    ("en", "in Apple Music, click Home", "Apple Music에서 Home 눌러 줘"),
    ("en", "click Home in Apple Music", "Apple Music에서 Home 눌러 줘"),
    ("en", "click Open in Finder", "Finder에서 Open 눌러 줘"),
    ("en", "click Sign in", "Sign in 눌러 줘"),
    ("en", "click Home in the sidebar", "사이드바 Home 눌러 줘"),
    ("en", "click Settings in the Dock", "도크 Settings 눌러 줘"),
    ("en", "open the Codex dropdown", "Codex 드롭다운 열어 줘"),
    ("en", "open a new tab in Chrome and go to youtube", "Chrome에서 새 탭 열어서 youtube 열어 줘"),
    ("en", "open github.com in Safari", "Safari에서 github.com 열어 줘"),
    ("en", "open youtube in a new tab", "새 탭에서 youtube 열어 줘"),
    ("en", "new tab", "새 탭 열어"),
    ("en", "scroll down", "아래로 스크롤"),
    ("en", "scroll up 3 lines", "위로 3줄 스크롤"),
    ("en", "scroll down a bit", "아래로 조금 스크롤"),
    ("en", "scroll to the top", "맨 위로"),
    ("en", "double-click Report", "Report 더블클릭"),
    ("en", "right click Trash", "Trash 우클릭"),
    ("en", "drag Notes to Trash", "Notes에서 Trash로 드래그"),
    ("en", "don't click Send", "Send 누르지 마"),
    ("en", "stop", "멈춰"),
    ("en", "hello", "안녕"),
    ("en", "copy that", "복사"),
    ("en", "go back", "뒤로가기"),
    ("en", "Hey Relay, open Safari", "relay, Safari 열어 줘"),
    ("ja", "新しいチャットをクリックして", "新しいチャット 눌러 줘"),
    ("ja", "設定ボタンを押してください", "設定 눌러 줘"),
    ("ja", "検索ボタンはどこ?", "検索 어디야"),
    ("ja", "Safariを開いて", "Safari 열어 줘"),
    ("ja", "下にスクロールして", "아래로 스크롤"),
    ("ja", "止めて", "멈춰"),
    ("ja", "新しいタブを開いて", "새 탭 열어"),
    ("zh", "点击新聊天", "新聊天 눌러 줘"),
    ("zh", "請點擊設定按鈕", "設定 눌러 줘"),
    ("zh", "搜索按钮在哪里", "搜索 어디야"),
    ("zh", "打开Safari", "Safari 열어 줘"),
    ("zh", "向下滚动", "아래로 스크롤"),
    ("zh", "停止", "멈춰"),
    ("zh", "不要点击发送", "发送 누르지 마"),
    ("es", "haz clic en Nuevo chat", "Nuevo chat 눌러 줘"),
    ("es", "pulsa el botón Guardar", "Guardar 눌러 줘"),
    ("es", "¿dónde está Descargas?", "Descargas 어디야"),
    ("es", "abre Safari", "Safari 열어 줘"),
    ("es", "desplázate hacia abajo", "아래로 스크롤"),
    ("es", "detente", "멈춰"),
    ("fr", "clique sur Nouvelle discussion", "Nouvelle discussion 눌러 줘"),
    ("fr", "où est le bouton Recherche ?", "Recherche 어디야"),
    ("fr", "ouvre Safari", "Safari 열어 줘"),
    ("fr", "défile vers le haut", "위로 스크롤"),
    ("fr", "défile vers le bas", "아래로 스크롤"),
    ("fr", "arrête", "멈춰"),
    ("de", "klicke auf Neuer Chat", "Neuer Chat 눌러 줘"),
    ("de", "wo ist die Suche?", "Suche 어디야"),
    ("de", "öffne Safari", "Safari 열어 줘"),
    ("de", "scrolle nach unten", "아래로 스크롤"),
    ("de", "stopp", "멈춰"),
    ("pt", "clique em Nova conversa", "Nova conversa 눌러 줘"),
    ("pt", "onde está o botão Pesquisar?", "Pesquisar 어디야"),
    ("pt", "abre o Safari", "Safari 열어 줘"),
    ("pt", "role para baixo", "아래로 스크롤"),
    ("it", "clicca su Nuova chat", "Nuova chat 눌러 줘"),
    ("it", "dov'è Impostazioni?", "Impostazioni 어디야"),
    ("it", "apri Safari", "Safari 열어 줘"),
    ("it", "scorri verso il basso", "아래로 스크롤"),
    ("nl", "klik op Nieuwe chat", "Nieuwe chat 눌러 줘"),
    ("nl", "waar is Downloads?", "Downloads 어디야"),
    ("nl", "scroll naar beneden", "아래로 스크롤"),
    ("pl", "kliknij Nowy czat", "Nowy czat 눌러 줘"),
    ("pl", "gdzie jest Pobrane?", "Pobrane 어디야"),
    ("pl", "otwórz Safari", "Safari 열어 줘"),
    ("pl", "przewiń w dół", "아래로 스크롤"),
    ("ru", "нажми Новый чат", "Новый чат 눌러 줘"),
    ("ru", "где Загрузки?", "Загрузки 어디야"),
    ("ru", "открой Safari", "Safari 열어 줘"),
    ("ru", "прокрути вниз", "아래로 스크롤"),
    ("ru", "стоп", "멈춰"),
    ("tr", "Yeni sohbete tıkla", "Yeni sohbet 눌러 줘"),
    ("tr", "İndirilenler nerede?", "İndirilenler 어디야"),
    ("tr", "Safari'yi aç", "Safari 열어 줘"),
    ("tr", "aşağı kaydır", "아래로 스크롤"),
    ("vi", "nhấp vào Cuộc trò chuyện mới", "Cuộc trò chuyện mới 눌러 줘"),
    ("vi", "Tải về ở đâu?", "Tải về 어디야"),
    ("vi", "mở Safari", "Safari 열어 줘"),
    ("vi", "cuộn xuống", "아래로 스크롤"),
    ("id", "klik Obrolan baru", "Obrolan baru 눌러 줘"),
    ("id", "di mana Unduhan?", "Unduhan 어디야"),
    ("id", "buka Safari", "Safari 열어 줘"),
    ("id", "gulir ke bawah", "아래로 스크롤"),
    ("ar", "اضغط على محادثة جديدة", "محادثة جديدة 눌러 줘"),
    ("ar", "أين التنزيلات؟", "التنزيلات 어디야"),
    ("ar", "افتح Safari", "Safari 열어 줘"),
    ("ar", "مرر لأسفل", "아래로 스크롤"),
    ("el", "κάνε κλικ στο Νέα συνομιλία", "Νέα συνομιλία 눌러 줘"),
    ("el", "πού είναι Λήψεις;", "Λήψεις 어디야"),
    ("el", "άνοιξε το Safari", "Safari 열어 줘"),
    ("el", "κύλισε κάτω", "아래로 스크롤"),
    ("hi", "नई चैट पर क्लिक करो", "नई चैट 눌러 줘"),
    ("hi", "डाउनलोड कहाँ है?", "डाउनलोड 어디야"),
    ("hi", "Safari खोलो", "Safari 열어 줘"),
    ("hi", "नीचे स्क्रॉल करो", "아래로 스크롤"),
    ("th", "คลิกแชทใหม่", "แชทใหม่ 눌러 줘"),
    ("th", "ดาวน์โหลดอยู่ที่ไหน", "ดาวน์โหลด 어디야"),
    ("th", "เปิด Safari", "Safari 열어 줘"),
    ("th", "เลื่อนลง", "아래로 스크롤"),
    # Korean and things that are not instructions pass through untouched.
    ("ko", "새 채팅 눌러 줘", None),
    ("ko", "Codex 눌러", None),
    ("en", "what is the capital of France?", None),
    ("en", "open settings?", None),
    ("en", "the weather is nice today", None),
]
table = ",\n".join('("%s","%s",%s)' % (lang, said.replace('"', '\\"'), 'nil' if want is None else '"%s"' % want) for lang, said, want in CASES)

code += """
let shown:[String]=%s
let cases:[(String,String,String?)]=[
%s]
@main struct Checks {
static func main() {
    var failed=0
    func expect(_ ok:Bool,_ what:String){if !ok{failed+=1;print("FAIL",what)}}
    expect(Lingua.broken.isEmpty,"patterns that do not compile: \\(Lingua.broken)")
    let mode=CommandLine.arguments.dropFirst().first ?? "en"
    if mode=="ko" {
        // A Korean user's speech is judged exactly as before.
        expect(Lang.korean,"language should be Korean here")
        expect(intent("click the link below",context:false,strict:false) == .ignore,"ko: overheard English")
        expect(intent("검색 창 눌러 줘.",context:false,strict:false) == .command("검색 창 눌러 줘."),"ko: click")
        expect(intent("엄마 밥 먹자",context:false,strict:false) == .ignore,"ko: conversation")
        expect(L("화면 확인 중")=="화면 확인 중","ko: panel text")
        expect(QuickLabel.languages==["ko-KR","en-US"] && Lang.reading==["ko-KR","en-US"],"ko: reading languages")
        // Typed text is explicit, so an English instruction still works.
        expect(RelayRequest("click New chat").route.id=="visual_click","ko: typed English")
        print(failed==0 ? "PASS ko":"FAILED \\(failed)");exit(failed==0 ? 0:1)
    }
    expect(!Lang.korean && Lang.code=="en","language should be English here")
    for (lang,said,want) in cases {
        Lang.code=lang=="ko" ? "en":lang
        let got=canonical(said)
        expect(got==want,"\\(lang) \\(said) -> \\(got ?? "nil"), wanted \\(want ?? "nil")")
    }
    Lang.code="en"
    for (said,route) in [("click New chat","visual_click"),("open Safari","open_app"),("open github.com in Safari","navigation"),
                         ("go to youtube","navigation"),("open a new tab in Chrome and go to youtube","navigation"),
                         ("what is the capital of France?","question"),("hello","question"),("don't click Send","no_action"),
                         ("in Apple Music, click Home","visual_click"),("scroll down","visual_click")] {
        expect(RelayRequest(said).route.id==route,"route of \\(said) is \\(RelayRequest(said).route.id), wanted \\(route)")
    }
    expect(RelayRequest("where is the search button?").readOnly,"a locate request must be read-only")
    expect(!RelayRequest("click New chat").readOnly,"a click request is not read-only")
    expect(DesktopGesture(canonical("scroll up 3 lines")!)?.steps==3,"scroll up 3 lines")
    expect(DesktopGesture(canonical("scroll down")!)?.steps == -4,"scroll down")
    expect(DesktopGesture(canonical("copy that")!)?.key=="copy","copy")
    expect(DesktopGesture(canonical("drag Notes to Trash")!)?.destination=="trash","drag")
    expect(QuickLabel(canonical("click New chat")!)?.click==true,"label of click New chat")
    expect(VisibleRequest(canonical("in Apple Music, click Home")!)?.app.bundle=="com.apple.Music","scope to Apple Music")
    expect(dockGoal(canonical("click Settings in the Dock")!)=="시스템설정","Dock settings")
    // A control with a consequential name is never pressed from its name alone.
    for said in ["click Delete","click Send","press Buy now","削除をクリックして","点击删除","haz clic en Eliminar","clique sur Supprimer",
                 "klicke auf Löschen","нажми Удалить","click Log in"] {
        Lang.code="en"
        expect(canonical(said).flatMap{QuickLabel($0)}==nil,"guarded label: \\(said)")
    }
    Lang.code="en"
    // Speech without the wake word.
    expect(intent("click New chat",context:false,strict:false) == .command("New chat 눌러 줘"),"voice: click")
    expect(intent("Open Safari.",context:false,strict:false) == .command("Safari 열어 줘"),"voice: open")
    expect(intent("stop",context:false,strict:false) == .halt,"voice: stop")
    expect(intent("Hey Relay, open Safari",context:false,strict:true) == .command("Safari 열어 줘"),"voice: wake word")
    expect(intent("Click the link in the description below",context:false,strict:false) == .ignore,"voice: video narration")
    expect(intent("then you can click the button and we will see what happens next time",context:false,strict:false) == .ignore,"voice: long narration")
    expect(intent("the weather is nice today",context:false,strict:false) == .ignore,"voice: conversation")
    expect(intent("hello",context:false,strict:false) == .command("안녕"),"voice: greeting")
    Lang.code="ja"
    expect(intent("新しいチャットをクリックして",context:false,strict:false) == .command("新しいチャット 눌러 줘"),"voice ja: click")
    Lang.code="en"
    // What the panel shows.
    expect(L("화면 확인 중")=="Checking the screen","panel text")
    expect(L("1/2 · 화면 확인 중")=="1/2 · Checking the screen","panel step text")
    expect(L("‘home’ 위치를 확인하지 못했어요.")=="Could not find “home” on the screen.","not found text")
    let missing=shown.filter{L($0)==$0}
    expect(missing.isEmpty,"no English for: \\(missing)")
    expect(Lang.reading==["en-US"],"reading languages for English")
    Lang.code="ja";expect(Lang.reading==["ja-JP","en-US"] && Lang.speech=="ja","Japanese reading and speech")
    Lang.code="ru";expect(Lang.speech=="auto","a language the speech model lacks falls to detection")
    print(failed==0 ? "PASS en · \\(cases.count) phrases · \\(Lingua.languages.count) languages":"FAILED \\(failed)")
    exit(failed==0 ? 0:1)
}
}
""" % (phrases, table)

with tempfile.TemporaryDirectory() as tmp:
    src = pathlib.Path(tmp) / "checks.swift"
    src.write_text(code)
    exe = pathlib.Path(tmp) / "checks"
    subprocess.run(["swiftc", "-parse-as-library", "-O", str(src), "-o", str(exe)], check=True)
    for mode in ("en", "ko"):
        subprocess.run([str(exe), mode], check=True, env={**os.environ, "RELAY_LANG": mode})
