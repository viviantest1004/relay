import Foundation

// Relay's command rules are written for Korean. Every other language is handled in
// front of them: an instruction is rewritten into the same internal command form,
// with the name of the thing to press left exactly as the user gave it, so the
// screen match, the safety checks and the result checks stay one code path.

/// The language the user works in. It selects the speech language, the languages
/// read from the screen, the language of answers, and Korean or English for the panel.
nonisolated enum Lang {
    /// What the speech model transcribes. Anything else is left to its own detection.
    static let spoken=["ar","de","el","en","es","fr","it","ja","ko","nl","pl","pt","vi","zh"]
    static let menu:[(String,String)]=[
        ("ko","한국어"),("en","English"),("ja","日本語"),("zh","中文"),("es","Español"),("fr","Français"),
        ("de","Deutsch"),("pt","Português"),("it","Italiano"),("nl","Nederlands"),("pl","Polski"),("ru","Русский"),
        ("tr","Türkçe"),("vi","Tiếng Việt"),("id","Bahasa Indonesia"),("ar","العربية"),("el","Ελληνικά"),("hi","हिन्दी"),("th","ไทย")]
    private static let names=["ko":"Korean","en":"English","ja":"Japanese","zh":"Chinese","es":"Spanish","fr":"French","de":"German",
        "pt":"Portuguese","it":"Italian","nl":"Dutch","pl":"Polish","ru":"Russian","tr":"Turkish","vi":"Vietnamese","id":"Indonesian",
        "ar":"Arabic","el":"Greek","hi":"Hindi","th":"Thai","uk":"Ukrainian","cs":"Czech","da":"Danish","sv":"Swedish","fi":"Finnish",
        "nb":"Norwegian","no":"Norwegian","ro":"Romanian","ms":"Malay"]
    private static let vision=["ko":["ko-KR"],"en":[],"ja":["ja-JP"],"zh":["zh-Hans","zh-Hant"],"es":["es-ES"],"fr":["fr-FR"],"de":["de-DE"],
        "pt":["pt-BR"],"it":["it-IT"],"nl":["nl-NL"],"pl":["pl-PL"],"ru":["ru-RU"],"tr":["tr-TR"],"vi":["vi-VT"],"id":["id-ID"],
        "ar":["ar-SA"],"hi":["hi-IN"],"th":["th-TH"],"uk":["uk-UA"],"cs":["cs-CZ"],"da":["da-DK"],"sv":["sv-SE"],"fi":["fi-FI"],
        "nb":["nb-NO"],"no":["no-NO"],"ro":["ro-RO"],"ms":["ms-MY"]]
    static func short(_ id:String)->String{
        String(id.lowercased().prefix(while:{$0 != "-" && $0 != "_"}))
    }
    /// "system", or a language code chosen in the menu.
    static var saved:String{UserDefaults.standard.string(forKey:"RelayLanguage") ?? "system"}
    static func resolve(_ choice:String)->String{
        if let forced=ProcessInfo.processInfo.environment["RELAY_LANG"],!forced.isEmpty{return short(forced)}
        if choice.isEmpty || choice=="system"{return short(Locale.preferredLanguages.first ?? "ko")}
        return short(choice)
    }
    nonisolated(unsafe) static var code:String=resolve(saved)
    static func choose(_ choice:String){
        UserDefaults.standard.set(choice,forKey:"RelayLanguage")
        code=resolve(choice)
    }
    static var korean:Bool{code=="ko"}
    static var speech:String{spoken.contains(code) ? code:"auto"}
    static var name:String{names[code] ?? "the user's language"}
    /// Text recognition languages, most likely first. Korean keeps the pair it always had.
    static var reading:[String]{(vision[code] ?? [])+["en-US"]}
}

nonisolated enum Lingua {
    enum Parsed:Equatable {
        case text(String)
        /// "go to X": a site or an app when X names one, otherwise the visible label.
        case go(String)
        /// "click X in Y": scoped to the app when Y names one, otherwise `plain`.
        case scoped(app:String,label:String,plain:String)
    }
    struct Rules {
        let code:String
        let polite:String
        let tail:String
        let lead:String
        let frames:[(String,String)]
    }
    private struct Compiled {
        let code:String
        let polite:NSRegularExpression?
        let tail:NSRegularExpression?
        let lead:NSRegularExpression?
        let frames:[(NSRegularExpression,String)]
    }
    private static func regex(_ pattern:String)->NSRegularExpression?{
        pattern.isEmpty ? nil:try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive])
    }
    private static let compiled:[Compiled]=rules.map{r in
        Compiled(code:r.code,polite:regex(r.polite),tail:regex(r.tail),lead:regex(r.lead),
                 frames:r.frames.compactMap{f in regex(f.0).map{($0,f.1)}})
    }
    /// Patterns that failed to compile, for the test suite.
    static var broken:[String]{
        rules.flatMap{r in ([r.polite,r.tail,r.lead]+r.frames.map{$0.0}).filter{!$0.isEmpty && regex($0)==nil}.map{r.code+" "+$0}}
    }
    static var languages:[String]{rules.map{$0.code}}

    private static let wake=regex(#"^(?:(?:hey|ok|okay|oye|hola|hé|ehi|ei|hallo|hoi|cześć|привет|merhaba|ねえ|嘿|喂|này)[\s,、]*)?(?:relay|リレー)(?:\s*[,，、:!.]\s*|\s+|$)"#)
    private static let heardElsewhere=regex(#"subscribe|like button|link (?:below|in the description)|in the description|comments? below|notification bell|\byou guys\b|\beveryone\b|\blet's\b|\bwe(?:'ll| will| can| are|'re)\b|\byou(?:'ll| will| can| should| need| have)\b|\bi(?:'ll| will|'m| am) (?:going|gonna)\b|\bgoing to\b|\b(?:he|she|they) said\b|\btold (?:me|you|him|her|them)\b|suscr[ií]bete|abonnez|abonniere|inscreva|iscriviti|チャンネル登録|订阅|訂閱|подпис"#)

    /// Speech that reads like narration or a video, used only for utterances without the wake word.
    static func overheard(_ text:String)->Bool{
        guard let heardElsewhere else{return false}
        return heardElsewhere.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) != nil
    }

    private static func captures(_ re:NSRegularExpression,_ text:String)->[String]?{
        guard let m=re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else{return nil}
        return (1..<m.numberOfRanges).compactMap{i in
            Range(m.range(at:i),in:text).map{String(text[$0])}
        }.filter{!$0.isEmpty}
    }
    private static func strip(_ re:NSRegularExpression?,_ text:String)->String{
        guard let re else{return text}
        return re.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:"")
    }

    // Words that name the kind of control rather than the control itself.
    private static let spacedKinds:[(String,String)]=[
        (#"drop-?down(?: menu| list)?|pop-?up menu"#," 드롭다운"),
        (#"menu|menú|menü|меню|μενού"#," 메뉴"),
        (#"icon|icono|ícono|icône|icone|ícone|icona|ikona|ikonę|иконка|иконку|значок|simgesi|biểu tượng|ikon|εικονίδιο|आइकन"#," 아이콘"),
        (#"button|btn|botón|boton|bouton|schaltfläche|knopf|taste|botão|botao|pulsante|bottone|knop|przycisk|кнопка|кнопку|düğmesi|butonu|nút|tombol|κουμπί|बटन|tab|pestaña|onglet|reiter|aba|separador|scheda|tabblad|karta|kartę|вкладка|вкладку|sekmesi|thẻ|καρτέλα|टैब|link|enlace|lien|ligação|collegamento|ссылка|ссылку|bağlantısı|liên kết|tautan|σύνδεσμος|item|option|opción|opcion|opção|opzione|optie|opcja|opcję"#,"")]
    private static let fusedKinds:[(String,String)]=[
        ("ドロップダウン|下拉菜单|下拉選單|下拉列表"," 드롭다운"),
        ("メニュー|菜单|選單|菜單|เมนู|قائمة"," 메뉴"),
        ("アイコン|图标|圖示|圖標|ไอคอน|أيقونة"," 아이콘"),
        ("ボタン|按钮|按鈕|ปุ่ม|タブ|标签页|標籤頁|分頁|แท็บ|リンク|链接|連結|鏈接|ลิงก์","")]
    private static let places:[(String,String)]=[
        (#"(?:on|in|at|to|from) the (?:far |top |bottom |upper |lower )?left(?:[- ]hand)?(?: side| corner)?|(?:the )?left(?:[- ]hand)? side"#,"왼쪽 "),
        (#"(?:on|in|at|to|from) the (?:far |top |bottom |upper |lower )?right(?:[- ]hand)?(?: side| corner)?|(?:the )?right(?:[- ]hand)? side"#,"오른쪽 "),
        (#"(?:on|in|at|to|from) the (?:very )?top|at the top"#,"상단 "),
        (#"(?:on|in|at|to|from) the (?:very )?bottom|at the bottom"#,"하단 "),
        (#"(?:in|on|from) the side ?bar"#,"사이드바 "),
        (#"(?:in|on|from) the menu ?bar"#,"메뉴바 "),
        (#"(?:in|on|from) the dock"#,"도크 ")]

    /// The visible name the user gave, without articles, quotes or a trailing "button".
    private static func label(_ raw:String,_ rule:Compiled)->String?{
        var t=raw.trimmingCharacters(in:.whitespaces)
        var place=""
        if rule.code=="en"{
            for (pattern,word) in places{
                guard let r=t.range(of:"\\s+(?:"+pattern+")$",options:[.regularExpression,.caseInsensitive]) else{continue}
                t.removeSubrange(r);place=word;break
            }
        }
        t=strip(rule.lead,t)
        var kind=""
        for (pattern,word) in spacedKinds{
            guard let r=t.range(of:"\\s+(?:"+pattern+")$|^(?:"+pattern+")\\s+(?:(?:de|del|da|do|di|von|van|for|of|called|named|labeled|labelled)\\s+)?",options:[.regularExpression,.caseInsensitive]) else{continue}
            t.removeSubrange(r);kind=word;break
        }
        if kind.isEmpty{
            for (pattern,word) in fusedKinds{
                guard let r=t.range(of:"\\s*(?:の)?(?:"+pattern+")$",options:.regularExpression) else{continue}
                if r.lowerBound==t.startIndex{break}
                t.removeSubrange(r);kind=word;break
            }
        }
        t=t.trimmingCharacters(in:CharacterSet(charactersIn:" \"'“”‘’「」『』«»‹›„"))
        guard !t.isEmpty,t.count<=60,t.split(separator:" ").count<=8,
              t.range(of:#"[.!?。！？;]\s|[\n\r]"#,options:.regularExpression)==nil else{return nil}
        return place+t+kind
    }

    private static let browsers=#"google chrome|chrome|safari|firefox|microsoft edge|edge|brave"#

    private static func build(_ kind:String,_ caps:[String],_ rule:Compiled)->Parsed?{
        func x(_ i:Int=0)->String?{caps.indices.contains(i) ? label(caps[i],rule):nil}
        if kind.hasPrefix("key:"){return .text(String(kind.dropFirst(4)))}
        switch kind {
        case "stop":return .text("멈춰")
        case "mic":return .text("마이크 꺼 줘")
        case "hello":return .text("안녕")
        case "thanks":return .text("고마워")
        case "hear":return .text("내 말 들려")
        case "who":return .text("누구야")
        case "can":return .text("뭐 할 수 있어")
        case "time":return .text("지금 몇 시야")
        case "date":return .text("오늘 며칠이야")
        case "tab":return .text("새 탭 열어")
        case "top":return .text("맨 위로")
        case "bottom":return .text("맨 아래로")
        case "down","up","left","right":
            let way=["down":"아래로","up":"위로","left":"왼쪽으로","right":"오른쪽으로"][kind]!
            let amount=caps.first.map{$0.lowercased()} ?? ""
            let size=Int(amount).map{String(min(8,max(1,$0)))+"줄 "} ??
                (amount.isEmpty ? "":["a bit","a little","slightly","a tad"].contains(amount) ? "조금 ":"많이 ")
            return .text(way+" "+size+"스크롤")
        case "swing":
            // "scroll down 3", "scroll up a bit": direction first, amount second.
            guard let first=caps.first?.lowercased(),let way=["down":"down","up":"up","left":"left","right":"right"][first] else{return nil}
            return build(way,Array(caps.dropFirst()),rule)
        case "click":return x().map{.text($0+" 눌러 줘")}
        case "double":return x().map{.text($0+" 더블클릭")}
        case "rclick":return x().map{.text($0+" 우클릭")}
        case "hover":return x().map{.text($0+"에 마우스 올려")}
        case "where":return x().map{.text($0+" 어디야")}
        case "no":return x().map{.text($0+" 누르지 마")}
        case "open":return x().map{.text($0+" 열어 줘")}
        case "go":return x().map{.go($0)}
        case "drag":
            guard let a=x(0),let b=x(1) else{return nil}
            return .text(a+"에서 "+b+"로 드래그")
        case "openIn":
            guard let site=x(0),caps.count>1 else{return nil}
            return .text(caps[1]+"에서 "+site+" 열어 줘")
        case "openInTab":
            guard let site=x(0),caps.count>1 else{return nil}
            return .text(caps[1]+"에서 새 탭 열어서 "+site+" 열어 줘")
        case "tabIn":
            guard let browser=caps.first else{return nil}
            if caps.count>1,let site=label(caps[1],rule){return .text(browser+"에서 새 탭 열어서 "+site+" 열어 줘")}
            return .text(browser+" 새 탭 열어 줘")
        case "openNewTab":return x().map{.text("새 탭에서 "+$0+" 열어 줘")}
        case "scoped":
            guard caps.count>1,let name=label(caps[1],rule) else{return nil}
            return .scoped(app:caps[0],label:name,plain:name+" 눌러 줘")
        case "scopedAfter":
            guard caps.count>1,let name=label(caps[0],rule),let whole=label(caps[0]+" in "+caps[1],rule) else{return nil}
            return .scoped(app:caps[1],label:name,plain:whole+" 눌러 줘")
        default:return nil
        }
    }

    /// nil when the text is Korean already, or is not an instruction this layer knows.
    /// The Bool is true when the user addressed Relay by name.
    static func parse(_ raw:String)->(Bool,Parsed)?{
        var s=raw.precomposedStringWithCompatibilityMapping.replacingOccurrences(of:"[’‘`´]",with:"'",options:.regularExpression)
            .trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"¿¡")))
        guard !s.isEmpty,s.count<=200 else{return nil}
        let foreign=s.unicodeScalars.contains{CharacterSet.letters.contains($0) && !(0xAC00...0xD7A3).contains($0.value) && !(0x3131...0x318E).contains($0.value) && !(0x1100...0x11FF).contains($0.value)}
        guard foreign else{return nil}
        var called=false
        if let wake,let m=wake.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)),let r=Range(m.range,in:s){
            called=true;s=String(s[r.upperBound...])
        }
        let asked=s.range(of:#"[?？؟;;]\s*$"#,options:.regularExpression) != nil
        s=s.replacingOccurrences(of:#"[\s.!?。！？؟;;…~]+$"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
        guard !s.isEmpty else{return nil}
        // The user's own language first, so a word shared by two languages reads their way.
        let order=compiled.sorted{a,b in (a.code==Lang.code ? 0:a.code=="en" ? 1:2)<(b.code==Lang.code ? 0:b.code=="en" ? 1:2)}
        for rule in order{
            var t=s
            var softened=false
            for _ in 0..<3{
                let next=strip(rule.polite,t)
                if next==t{break}
                t=next;softened=true
            }
            let trimmed=strip(rule.tail,t)
            if trimmed != t{softened=true;t=trimmed}
            guard !t.isEmpty else{continue}
            for (re,kind) in rule.frames{
                guard let caps=captures(re,t),let out=build(kind,caps,rule) else{continue}
                // "open settings?" is a question about it. "can you open settings?" is a request.
                if asked && !softened && !["where","hear","who","can","time","date","hello"].contains(kind){return nil}
                return (called,out)
            }
        }
        return nil
    }

    static let rules:[Rules]=[
        Rules(code:"en",
            polite:#"^(?:please|pls|kindly|can you|could you|would you|will you|i want you to|i need you to|i'd like you to|go ahead and|now|just|then)[\s,]+"#,
            tail:#"[\s,]+(?:please|pls|for me|now|right now|thanks|thank you)$"#,
            lead:#"^(?:the|a|an|that|this|my)\s+"#,
            frames:[
            (#"^(?:stop|cancel|abort|halt|never ?mind|stop it|stop that|cancel that)$"#,"stop"),
            (#"^(?:stop listening|mute(?: the)?(?: mic| microphone)?|turn off the (?:mic|microphone)|pause (?:the )?(?:mic|microphone|listening))$"#,"mic"),
            (#"^(?:hi|hello|hey|hi there|hello there|good (?:morning|afternoon|evening))$"#,"hello"),
            (#"^(?:thanks|thank you|thanks a lot|thank you very much|thx)$"#,"thanks"),
            (#"^(?:can you hear me|do you hear me|mic test|microphone test|testing(?: one two three)?)$"#,"hear"),
            (#"^(?:who are you|what(?:'s| is) your name)$"#,"who"),
            (#"^(?:what can you do|what do you do|help)$"#,"can"),
            (#"^what time is it(?: now)?$|^what(?:'s| is) the time(?: now)?$"#,"time"),
            (#"^what(?:'s| is) (?:the date|today's date)(?: today)?$|^what day is it(?: today)?$"#,"date"),
            (#"^(?:press |hit )?(?:the )?(?:enter|return)(?: key)?$"#,"key:엔터"),
            (#"^(?:press |hit )?(?:the )?(?:esc|escape)(?: key)?$"#,"key:esc"),
            (#"^copy(?: that| this| it)?$"#,"key:복사"),
            (#"^paste(?: that| this| it| here)?$"#,"key:붙여넣기"),
            (#"^cut(?: that| this| it)?$"#,"key:잘라내기"),
            (#"^undo(?: that| this| it)?$"#,"key:실행취소"),
            (#"^redo(?: that| this| it)?$"#,"key:다시실행"),
            (#"^select (?:all|everything)$"#,"key:전체선택"),
            (#"^save(?: it| this| the file)?$"#,"key:저장"),
            (#"^(?:go )?back$"#,"key:뒤로가기"),
            (#"^(?:go )?forward$"#,"key:앞으로가기"),
            (#"^(?:reload|refresh)(?: the page| this page| it)?$"#,"key:새로고침"),
            (#"^zoom in$"#,"key:확대"),
            (#"^zoom out$"#,"key:축소"),
            (#"^(?:go to (?:the )?)?next tab$"#,"key:다음탭"),
            (#"^(?:go to (?:the )?)?(?:previous|prev|last) tab$"#,"key:이전탭"),
            (#"^page down$"#,"key:페이지다운"),
            (#"^page up$"#,"key:페이지업"),
            (#"^(?:open |make |create )?(?:a )?new tab$"#,"tab"),
            (#"^(?:scroll|go|jump)(?: all the way)?(?: back)? to (?:the )?(?:very )?(?:top|beginning|start)(?: of (?:the|this) page)?$"#,"top"),
            (#"^(?:scroll|go|jump)(?: all the way)? to (?:the )?(?:very )?(?:bottom|end)(?: of (?:the|this) page)?$"#,"bottom"),
            (#"^(?:scroll|page|swipe)(?: the page)? (down|up|left|right)(?:wards?)?(?: (?:by )?(\d{1,2}|a bit|a little|slightly|a tad|a lot|more|further|way)(?: lines?| times?| steps?| notches| pages?)?)?$"#,"swing"),
            (#"^(?:do not|don't|dont) click,? (?:just |only )?(?:show|point(?: to| at)?|tell)(?: me)?(?: where)? (.+?)(?: is)?$"#,"where"),
            (#"^(?:do not|don't|dont|never) (?:click|press|tap|open|touch|hit)(?: on)? (.+)$"#,"no"),
            (#"^double[- ]?click(?: on)? (.+)$"#,"double"),
            (#"^(?:right[- ]?click|secondary[- ]click|control[- ]click)(?: on)? (.+)$"#,"rclick"),
            (#"^(?:hover|mouse)(?: over| on) (.+)$|^(?:move|put) the (?:mouse|cursor|pointer) (?:over|on|onto|to) (.+)$"#,"hover"),
            (#"^drag (.+?) (?:to|onto|into|over to) (.+)$"#,"drag"),
            (#"^where(?:'s| is| are) (.+?)(?: located| at)?$|^show me where (.+?) is$|^(?:find|locate|show me|point to|point at|point out|highlight|mark|circle) (.+)$"#,"where"),
            (#"^open (?:a )?new tab (?:in|on|with) ("# + browsers + #")(?: and (?:go to|open|visit|load) (.+))?$"#,"tabIn"),
            (#"^(?:in|on|using|with) ("# + browsers + #"),? open (?:a )?new tab(?: and (?:go to|open|visit|load) (.+))?$"#,"tabIn"),
            (#"^(?:open|go to|visit|load) (.+?) in (?:a )?new tab (?:in|on|with) ("# + browsers + #")$"#,"openInTab"),
            (#"^(?:open|go to|visit|load) (.+?) (?:in|on|with|using) ("# + browsers + #") in (?:a )?new tab$"#,"openInTab"),
            (#"^(?:open|go to|visit|load) (.+?) (?:in|on|with|using) ("# + browsers + #")$"#,"openIn"),
            (#"^(?:open|go to|visit|load) (.+?) in (?:a )?new tab$"#,"openNewTab"),
            (#"^(?:in|on|inside) (.+?),? (?:click|press|tap|select|choose|open|go to)(?: on)? (.+)$"#,"scoped"),
            (#"^(?:click|press|tap|select|choose|go to)(?: on)? (.+) (?:in|inside|on) (?!the )(.+)$"#,"scopedAfter"),
            (#"^(?:click|press|tap|hit|push|select|choose|pick)(?: on)? (.+)$"#,"click"),
            (#"^(?:go to|navigate to|visit|head to|take me to|browse to|switch to|jump to) (.+)$"#,"go"),
            (#"^(?:open|launch|start|run|bring up|pull up|open up) (.+)$"#,"open")]),

        Rules(code:"ja",polite:#"^(?:すみません|ちょっと|今すぐ|今)[\s、,]*"#,tail:"",lead:"",frames:[
            (#"^(?:止めて|とめて|やめて|ストップ|中止|キャンセル|止まれ|停止)(?:ください|下さい)?$"#,"stop"),
            (#"^(?:こんにちは|こんばんは|おはよう|おはようございます|もしもし|やあ|ハロー)$"#,"hello"),
            (#"^(?:ありがとう|ありがとうございます|どうも)$"#,"thanks"),
            (#"^(?:聞こえる|聞こえますか|マイクテスト)$"#,"hear"),
            (#"^今何時(?:ですか)?$"#,"time"),
            (#"^新しいタブを?(?:開いて|開く|ひらいて)(?:ください|下さい)?$|^新規タブ$"#,"tab"),
            (#"^(?:一番上|先頭|トップ|最初)(?:に|へ|まで)(?:スクロール|戻って|移動)(?:して)?(?:ください)?$"#,"top"),
            (#"^(?:一番下|最後|末尾)(?:に|へ|まで)(?:スクロール|移動)(?:して)?(?:ください)?$"#,"bottom"),
            (#"^(?:下に|下へ|下|下の方に)スクロール(?:して)?(?:ください)?$"#,"down"),
            (#"^(?:上に|上へ|上|上の方に)スクロール(?:して)?(?:ください)?$"#,"up"),
            (#"^コピー(?:して)?(?:ください)?$"#,"key:복사"),
            (#"^(?:ペースト|貼り付け|貼り付けて|はりつけて)(?:して)?(?:ください)?$"#,"key:붙여넣기"),
            (#"^(?:元に戻して|元に戻す|取り消して|取り消し)(?:ください)?$"#,"key:실행취소"),
            (#"^(?:戻って|戻る|前のページ(?:に戻って)?)(?:ください)?$"#,"key:뒤로가기"),
            (#"^(?:再読み込み|リロード|更新)(?:して)?(?:ください)?$"#,"key:새로고침"),
            (#"^(?:エンター|エンターキー|リターン)(?:を押して)?(?:ください)?$"#,"key:엔터"),
            (#"^(.+?)(?:を|は)?(?:クリックしないで|押さないで|開かないで|触らないで)(?:ください)?$"#,"no"),
            (#"^(.+?)(?:は|って)?どこ(?:ですか|にありますか|にある|にあるの|だ)?$|^(.+?)の(?:場所|位置)を?(?:教えて|示して|表示して)(?:ください)?$"#,"where"),
            (#"^(.+?)を?ダブルクリック(?:して)?(?:ください|くれ)?$"#,"double"),
            (#"^(.+?)を?右クリック(?:して)?(?:ください|くれ)?$"#,"rclick"),
            (#"^(.+?)(?:を|に)?(?:クリック|タップ|選択)(?:して|する)?(?:ください|下さい|くれ|ね)?$|^(.+?)を?(?:押して|おして|選んで|押す)(?:ください|下さい|くれ|ね)?$"#,"click"),
            (#"^(.+?)(?:に|へ)(?:移動して|移動|行って|いって|アクセスして|飛んで)(?:ください|くれ)?$"#,"go"),
            (#"^(.+?)を?(?:開いて|ひらいて|開く|起動して|起動|立ち上げて|開けて)(?:ください|下さい|くれ|ね)?$"#,"open")]),

        Rules(code:"zh",polite:#"^(?:请|請|麻烦你?|麻煩你?|帮我|幫我|帮忙|幫忙|给我|給我|现在|現在)+"#,tail:#"(?:吧|好吗|好嗎|谢谢|謝謝)$"#,lead:"",frames:[
            (#"^(?:停|停止|停下|停下来|停下來|取消|别动|別動|算了)$"#,"stop"),
            (#"^(?:你好|您好|嗨|哈喽|哈囉|早上好|早安|晚上好)$"#,"hello"),
            (#"^(?:谢谢|謝謝|多谢|多謝|谢了|謝了)(?:你)?$"#,"thanks"),
            (#"^(?:听得到吗|聽得到嗎|能听到吗|能聽到嗎|听得见吗|聽得見嗎)$"#,"hear"),
            (#"^现在几点(?:了)?$|^現在幾點(?:了)?$"#,"time"),
            (#"^(?:打开|打開|开|開|新建|新增)(?:一个|一個)?(?:新标签页|新標籤頁|新分頁|新标签|新標籤|新分页)$|^(?:新标签页|新標籤頁|新分頁)$"#,"tab"),
            (#"^(?:滚动到|滾動到|回到|到|跳到|捲動到)(?:顶部|頂部|最上面|最顶端|最頂端|頁首|页首)$"#,"top"),
            (#"^(?:滚动到|滾動到|到|跳到|捲動到)(?:底部|最下面|最底端|頁尾|页尾)$"#,"bottom"),
            (#"^(?:向下|往下)(?:滚动|滾動|滚|滾|翻|滑动|滑動|捲動|拉)(?:一下|一点|一點)?$|^(?:下滑|往下翻|向下翻|下翻)$"#,"down"),
            (#"^(?:向上|往上)(?:滚动|滾動|滚|滾|翻|滑动|滑動|捲動|拉)(?:一下|一点|一點)?$|^(?:上滑|往上翻|向上翻|上翻)$"#,"up"),
            (#"^(?:复制|複製|拷贝|拷貝)$"#,"key:복사"),
            (#"^(?:粘贴|粘貼|貼上|贴上)$"#,"key:붙여넣기"),
            (#"^(?:撤销|撤銷|還原|还原|复原|復原)$"#,"key:실행취소"),
            (#"^(?:返回|后退|後退|上一頁|上一页|回上一頁|回上一页)$"#,"key:뒤로가기"),
            (#"^(?:刷新|重新整理|重新載入|重新加载|刷新页面|重新整理頁面)$"#,"key:새로고침"),
            (#"^(?:按)?(?:回车|回車|回车键|回車鍵|enter)$"#,"key:엔터"),
            (#"^(?:不要|别|別)(?:点击|點擊|点|點|按|打开|打開|碰)(.+)$"#,"no"),
            (#"^(.+?)在(?:哪里|哪裡|哪儿|哪兒|哪|什么地方|什麼地方)$|^(?:指出|标出|標出|定位|找到)(.+)$"#,"where"),
            (#"^(?:双击|雙擊|连按两下|連按兩下|点两下|點兩下)(.+)$"#,"double"),
            (#"^(?:右键点击|右键单击|右击|右鍵點擊|右鍵按一下|右鍵點選|右键)(.+)$"#,"rclick"),
            (#"^(?:点击|點擊|单击|單擊|点按|點按|点一下|點一下|按一下|点选|點選|选择|選擇|点|點|按|选|選)(.+)$"#,"click"),
            (#"^(?:前往|转到|轉到|进入|進入|跳到|访问|訪問|去)(.+)$"#,"go"),
            (#"^(?:打开|打開|启动|啟動|开启|開啟|运行|執行)(.+)$"#,"open")]),

        Rules(code:"es",polite:#"^(?:por favor|porfa|puedes|podrías|podrias|quiero que|necesito que|ahora)[\s,]+"#,tail:#"[\s,]+(?:por favor|porfa|gracias|ahora)$"#,
            lead:#"^(?:el|la|los|las|un|una|lo)\s+"#,frames:[
            (#"^(?:para|detente|detén|deten|alto|cancela|cancelar|basta|stop)$"#,"stop"),
            (#"^(?:hola|buenas|buenos días|buenos dias|buenas tardes|buenas noches)$"#,"hello"),
            (#"^(?:gracias|muchas gracias)$"#,"thanks"),
            (#"^(?:me oyes|me escuchas|puedes oírme|puedes oirme)$"#,"hear"),
            (#"^qué hora es$|^que hora es$"#,"time"),
            (#"^(?:abre|abrir) (?:una )?(?:nueva pestaña|pestaña nueva)$|^nueva pestaña$"#,"tab"),
            (#"^(?:ve|ir|vuelve|sube|desplázate|desplazate) (?:al|hasta el) (?:principio|inicio|tope)(?: de la página)?$"#,"top"),
            (#"^(?:ve|ir|baja|desplázate|desplazate) (?:al|hasta el) (?:final|fondo)(?: de la página)?$"#,"bottom"),
            (#"^(?:desplázate|desplazate|desplaza|scroll|desliza|deslizar|baja)(?: la página)? (?:hacia )?abajo$|^baja(?: la página)?$"#,"down"),
            (#"^(?:desplázate|desplazate|desplaza|scroll|desliza|deslizar|sube)(?: la página)? (?:hacia )?arriba$|^sube(?: la página)?$"#,"up"),
            (#"^copia(?:r|lo)?$"#,"key:복사"),
            (#"^pega(?:r|lo)?$"#,"key:붙여넣기"),
            (#"^(?:deshacer|deshaz|deshazlo)$"#,"key:실행취소"),
            (#"^(?:atrás|atras|vuelve atrás|vuelve atras|volver)$"#,"key:뒤로가기"),
            (#"^(?:recarga|recargar|actualiza|actualizar)(?: la página)?$"#,"key:새로고침"),
            (#"^no (?:hagas clic(?:k)? en|pulses|presiones|toques|abras) (.+)$"#,"no"),
            (#"^(?:dónde|donde) (?:está|esta|están|estan|queda) (.+)$|^(?:encuentra|localiza|señala|senala|muéstrame|muestrame|indica) (.+)$"#,"where"),
            (#"^(?:haz |hacer |da )?doble clic(?:k)? (?:en|sobre) (.+)$"#,"double"),
            (#"^(?:haz |hacer |da )?clic(?:k)? derecho (?:en|sobre) (.+)$"#,"rclick"),
            (#"^(?:haz |hacer |da |dale )?clic(?:k)?(?: (?:en|sobre))? (.+)$|^(?:pulsa|presiona|oprime|toca|selecciona|elige|pincha)(?: (?:en|sobre))? (.+)$"#,"click"),
            (#"^(?:ve|ir|vaya|navega|entra) (?:a la|al|a|en) (.+)$|^visita (.+)$"#,"go"),
            (#"^(?:abre|abrir|abra|inicia|lanza|ejecuta) (.+)$"#,"open")]),

        Rules(code:"fr",polite:#"^(?:s'il te pla[iî]t|s'il vous pla[iî]t|stp|svp|peux-tu|pouvez-vous|tu peux|vous pouvez|maintenant)[\s,]+"#,
            tail:#"[\s,]+(?:s'il te pla[iî]t|s'il vous pla[iî]t|stp|svp|merci)$"#,lead:#"^(?:(?:le|la|les|un|une|du|des)\s+|l')"#,frames:[
            (#"^(?:stop|arrête|arrete|arrêtez|annule|annuler|laisse tomber)$"#,"stop"),
            (#"^(?:bonjour|salut|bonsoir|coucou)$"#,"hello"),
            (#"^(?:merci|merci beaucoup)$"#,"thanks"),
            (#"^(?:tu m'entends|vous m'entendez|est-ce que tu m'entends)$"#,"hear"),
            (#"^quelle heure est-il$|^il est quelle heure$"#,"time"),
            (#"^(?:ouvre|ouvrir|ouvrez) un nouvel onglet$|^nouvel onglet$"#,"tab"),
            (#"^(?:va|retourne|remonte|défile|defile) (?:tout )?en haut(?: de la page)?$|^haut de (?:la )?page$"#,"top"),
            (#"^(?:va|descends|défile|defile) (?:tout )?en bas(?: de la page)?$|^bas de (?:la )?page$"#,"bottom"),
            (#"^(?:défile|defile|défiler|défilez|fais défiler|scroll|scrolle)(?: la page)? vers le haut$|^(?:remonte|monte)$"#,"up"),
            (#"^(?:défile|defile|défiler|défilez|fais défiler|scroll|scrolle)(?: la page)?(?: vers le bas)?$|^(?:descends|descendre)$"#,"down"),
            (#"^copie(?:r)?$"#,"key:복사"),
            (#"^colle(?:r)?$"#,"key:붙여넣기"),
            (#"^(?:retour|reviens en arrière|page précédente)$"#,"key:뒤로가기"),
            (#"^(?:recharge|recharger|actualise|actualiser|rafraîchis|rafraichis)(?: la page)?$"#,"key:새로고침"),
            (#"^ne (?:clique|cliquez|touche|appuie) pas (?:sur )?(.+)$|^n'ouvre pas (.+)$"#,"no"),
            (#"^(?:où|ou) (?:est|sont|se trouve|se trouvent) (.+)$|^(?:trouve|localise|montre-moi|montre moi|indique|pointe) (.+)$"#,"where"),
            (#"^(?:fais un |faire un )?double[- ]cli(?:c|que|quez)(?: sur)? (.+)$"#,"double"),
            (#"^(?:fais un |faire un )?cli(?:c|que|quez) droit(?: sur)? (.+)$"#,"rclick"),
            (#"^(?:clique|cliquez|cliquer|appuie|appuyez|appuyer|tape|touche|sélectionne|selectionne|sélectionnez|choisis|choisissez)(?: sur)? (.+)$|^(?:fais un )?clic sur (.+)$"#,"click"),
            (#"^(?:va|allez|aller|rends-toi|navigue) (?:à la |à l'|au |aux |à |sur |dans |vers )(.+)$|^visite (.+)$"#,"go"),
            (#"^(?:ouvre|ouvrez|ouvrir|lance|lancez|lancer|démarre|demarre|démarrez) (.+)$"#,"open")]),

        Rules(code:"de",polite:#"^(?:bitte|kannst du|könntest du|koenntest du|können sie|jetzt)[\s,]+"#,tail:#"[\s,]+(?:bitte|mal|danke)$"#,
            lead:#"^(?:den|die|das|der|dem|einen|eine|ein|einem)\s+"#,frames:[
            (#"^(?:stopp|stop|halt|aufhören|aufhoeren|hör auf|abbrechen|abbruch)$"#,"stop"),
            (#"^(?:hallo|hi|guten (?:morgen|tag|abend)|servus|moin)$"#,"hello"),
            (#"^(?:danke|vielen dank|danke schön|dankeschön)$"#,"thanks"),
            (#"^(?:hörst du mich|kannst du mich hören)$"#,"hear"),
            (#"^wie spät ist es$|^wie viel uhr ist es$"#,"time"),
            (#"^(?:öffne|oeffne) (?:einen )?neuen tab$|^neuer tab$|^neuen tab öffnen$"#,"tab"),
            (#"^(?:scroll |scrolle |geh |gehe )?(?:ganz nach oben|zum anfang|an den anfang|nach ganz oben)(?: scrollen| gehen)?$"#,"top"),
            (#"^(?:scroll |scrolle |geh |gehe )?(?:ganz nach unten|zum ende|ans ende|nach ganz unten)(?: scrollen| gehen)?$"#,"bottom"),
            (#"^(?:scroll|scrolle|scrollen|blättere|blättern) (?:nach )?(?:unten|runter)$|^(?:nach unten|runter) scrollen$"#,"down"),
            (#"^(?:scroll|scrolle|scrollen|blättere|blättern) (?:nach )?(?:oben|hoch)$|^(?:nach oben|hoch) scrollen$"#,"up"),
            (#"^kopier(?:e|en)?$"#,"key:복사"),
            (#"^(?:einfügen|füge ein|fuege ein)$"#,"key:붙여넣기"),
            (#"^rückgängig(?: machen)?$"#,"key:실행취소"),
            (#"^(?:zurück|geh zurück|gehe zurück)$"#,"key:뒤로가기"),
            (#"^(?:neu laden|lade neu|aktualisiere|aktualisieren|seite neu laden)$"#,"key:새로고침"),
            (#"^(?:klick|klicke|drück|drücke|öffne) nicht(?: auf)? (.+)$|^nicht(?: auf)? (.+) klicken$"#,"no"),
            (#"^wo (?:ist|sind|befindet sich|finde ich) (.+)$|^(?:finde|zeig mir|zeige mir|markiere) (.+)$"#,"where"),
            (#"^(?:doppelklick|doppelklicke)(?: auf)? (.+)$"#,"double"),
            (#"^(?:rechtsklick|rechtsklicke)(?: auf)? (.+)$"#,"rclick"),
            (#"^(?:klick|klicke|klicken sie|drück|drücke|druecke|tippe|wähle|waehle|wählen sie)(?: auf)? (.+?)(?: aus| an)?$|^(?:auf )?(.+) (?:klicken|drücken|tippen|auswählen)$"#,"click"),
            (#"^(?:geh|gehe|wechsle|wechsel|navigiere|spring|springe) (?:zur|zum|zu|auf|in|nach) (.+)$|^besuche (.+)$"#,"go"),
            (#"^(?:öffne|oeffne|öffnen sie|starte|starten sie) (.+)$|^(.+) (?:öffnen|starten)$"#,"open")]),

        Rules(code:"pt",polite:#"^(?:por favor|podes|você pode|voce pode|poderia|agora)[\s,]+"#,tail:#"[\s,]+(?:por favor|obrigado|obrigada|agora)$"#,
            lead:#"^(?:o|a|os|as|um|uma)\s+"#,frames:[
            (#"^(?:para|pare|parar|cancela|cancelar|chega|stop)$"#,"stop"),
            (#"^(?:olá|ola|oi|bom dia|boa tarde|boa noite)$"#,"hello"),
            (#"^(?:obrigado|obrigada|valeu|muito obrigado|muito obrigada)$"#,"thanks"),
            (#"^(?:você me ouve|voce me ouve|consegues ouvir-me|está me ouvindo)$"#,"hear"),
            (#"^que horas são$|^que horas sao$"#,"time"),
            (#"^(?:abre|abra|abrir) (?:uma |um )?nov[ao] (?:aba|separador|guia)$|^nov[ao] (?:aba|separador|guia)$"#,"tab"),
            (#"^(?:vai|vá|volta|volte|rola|role) (?:para o|ao|até o) (?:topo|início|inicio)(?: da página)?$"#,"top"),
            (#"^(?:vai|vá|rola|role) (?:para o|ao|até o) (?:fim|final|fundo)(?: da página)?$"#,"bottom"),
            (#"^(?:rola|role|rolar|desliza|deslize|scroll)(?: a página)? (?:para )?baixo$|^desce(?: a página)?$"#,"down"),
            (#"^(?:rola|role|rolar|desliza|deslize|scroll)(?: a página)? (?:para )?cima$|^sobe(?: a página)?$"#,"up"),
            (#"^(?:copia|copiar|copie)$"#,"key:복사"),
            (#"^(?:cola|colar|cole)$"#,"key:붙여넣기"),
            (#"^(?:desfaz|desfazer|desfaça)$"#,"key:실행취소"),
            (#"^(?:volta|voltar|volte)$"#,"key:뒤로가기"),
            (#"^(?:recarrega|recarregar|recarregue|atualiza|atualizar|atualize)(?: a página)?$"#,"key:새로고침"),
            (#"^não (?:clica|clique|cliques|toque|abra|abras|carregue|pressione)(?: (?:em|no|na))? (.+)$"#,"no"),
            (#"^onde (?:está|esta|estão|estao|fica|ficam) (.+)$|^(?:encontra|encontre|localiza|localize|mostra-me|mostre-me|me mostra|me mostre|aponta para|aponte para) (.+)$"#,"where"),
            (#"^(?:dá |dê |faz |faça )?(?:um )?(?:duplo clique|clique duplo)(?: (?:em|no|na|sobre))? (.+)$"#,"double"),
            (#"^(?:clica|clique|clicar) com o botão direito (?:em|no|na|sobre) (.+)$"#,"rclick"),
            (#"^(?:clica|clique|clicar|carrega|carregue|pressiona|pressione|toca|toque|seleciona|selecione|escolhe|escolha|aperta|aperte)(?: (?:em|no|na|nos|nas|sobre))? (.+)$"#,"click"),
            (#"^(?:vai|vá|ir|navega|navegue|entra|entre) (?:para a|para o|para|à|ao|a|em|no|na) (.+)$|^visit[ae] (.+)$"#,"go"),
            (#"^(?:abre|abra|abrir|inicia|inicie|lança|lance|executa|execute) (.+)$"#,"open")]),

        Rules(code:"it",polite:#"^(?:per favore|per piacere|puoi|potresti|ora|adesso)[\s,]+"#,tail:#"[\s,]+(?:per favore|per piacere|grazie)$"#,
            lead:#"^(?:(?:il|lo|la|i|gli|le|un|uno|una)\s+|l')"#,frames:[
            (#"^(?:stop|ferma|fermati|basta|annulla|interrompi)$"#,"stop"),
            (#"^(?:ciao|salve|buongiorno|buonasera)$"#,"hello"),
            (#"^(?:grazie|grazie mille)$"#,"thanks"),
            (#"^(?:mi senti|riesci a sentirmi)$"#,"hear"),
            (#"^che ore sono$|^che ora è$"#,"time"),
            (#"^(?:apri|aprire) una nuova scheda$|^nuova scheda$"#,"tab"),
            (#"^(?:vai|torna|scorri) (?:in cima|all'inizio)(?: (?:alla|della) pagina)?$"#,"top"),
            (#"^(?:vai|scorri) (?:in fondo|alla fine)(?: (?:alla|della) pagina)?$"#,"bottom"),
            (#"^(?:scorri|scorrere|scroll)(?: la pagina)? (?:verso il basso|in basso|in giù|giù|giu)$|^scendi$"#,"down"),
            (#"^(?:scorri|scorrere|scroll)(?: la pagina)? (?:verso l'alto|in alto|in su|su)$|^sali$"#,"up"),
            (#"^copia$"#,"key:복사"),
            (#"^incolla$"#,"key:붙여넣기"),
            (#"^(?:indietro|torna indietro)$"#,"key:뒤로가기"),
            (#"^(?:ricarica|aggiorna)(?: la pagina)?$"#,"key:새로고침"),
            (#"^non (?:cliccare|premere|toccare|aprire)(?: (?:su|sul|sulla))? (.+)$"#,"no"),
            (#"^(?:dov'è|dov'e|dove è|dove si trova|dove sono|dove sta) (.+)$|^(?:trova|individua|mostrami|indica) (.+)$"#,"where"),
            (#"^(?:fai )?doppio clic(?:k)? (?:sulla |sullo |sull'|sul |su )(.+)$"#,"double"),
            (#"^(?:fai )?clic(?:k)? (?:con il tasto )?destro (?:sulla |sullo |sull'|sul |su )(.+)$"#,"rclick"),
            (#"^(?:clicca|cliccare|premi|premere|tocca|seleziona|scegli|schiaccia)(?: (?:sulla|sullo|sulle|sui|sul|su))? (.+)$|^(?:clicca|premi) sull'(.+)$|^fai clic(?:k)? (?:sulla |sullo |sull'|sul |su )(.+)$"#,"click"),
            (#"^(?:vai|andare|vada|naviga|entra) (?:alla |allo |all'|al |ai |a |su |in |nel |nella )(.+)$|^visita (.+)$"#,"go"),
            (#"^(?:apri|aprire|avvia|avviare|lancia|esegui) (.+)$"#,"open")]),

        Rules(code:"nl",polite:#"^(?:alsjeblieft|alstublieft|kun je|kunt u|wil je|nu)[\s,]+"#,tail:#"[\s,]+(?:alsjeblieft|alstublieft|bedankt|even)$"#,
            lead:#"^(?:de|het|een)\s+"#,frames:[
            (#"^(?:stop|stoppen|hou op|annuleer|annuleren)$"#,"stop"),
            (#"^(?:hallo|hoi|goedemorgen|goedemiddag|goedenavond)$"#,"hello"),
            (#"^(?:bedankt|dank je|dank je wel|dank u|dankjewel)$"#,"thanks"),
            (#"^(?:hoor je me|kun je me horen)$"#,"hear"),
            (#"^hoe laat is het$"#,"time"),
            (#"^(?:open|maak) een nieuw tabblad$|^nieuw tabblad$"#,"tab"),
            (#"^(?:ga|scroll|scrol) helemaal naar boven$|^ga naar (?:de top|het begin)$"#,"top"),
            (#"^(?:ga|scroll|scrol) helemaal naar (?:beneden|onder)$|^ga naar het einde$"#,"bottom"),
            (#"^(?:scroll|scrol|blader) (?:naar )?(?:beneden|omlaag)$"#,"down"),
            (#"^(?:scroll|scrol|blader) (?:naar )?(?:boven|omhoog)$"#,"up"),
            (#"^(?:kopieer|kopiëren)$"#,"key:복사"),
            (#"^(?:plak|plakken)$"#,"key:붙여넣기"),
            (#"^(?:ongedaan maken|maak ongedaan)$"#,"key:실행취소"),
            (#"^(?:terug|ga terug)$"#,"key:뒤로가기"),
            (#"^(?:vernieuw|vernieuwen|herlaad|herladen|ververs)(?: de pagina)?$"#,"key:새로고침"),
            (#"^(?:klik|druk) niet(?: op)? (.+)$"#,"no"),
            (#"^waar (?:is|zijn|staat|zit|vind ik) (.+)$|^(?:toon me|wijs) (.+?)(?: aan)?$"#,"where"),
            (#"^dubbelklik(?: op)? (.+)$"#,"double"),
            (#"^(?:rechtsklik|klik met rechts)(?: op)? (.+)$"#,"rclick"),
            (#"^(?:klik|druk|tik|kies|selecteer)(?: op)? (.+)$"#,"click"),
            (#"^(?:ga|navigeer|spring) (?:terug )?naar (.+)$|^bezoek (.+)$"#,"go"),
            (#"^(?:open|start) (.+)$"#,"open")]),

        Rules(code:"pl",polite:#"^(?:proszę|prosze|czy możesz|czy mozesz|możesz|mozesz|teraz)[\s,]+"#,tail:#"[\s,]+(?:proszę|prosze|dziękuję|dziekuje|dzięki|dzieki)$"#,lead:"",frames:[
            (#"^(?:stop|przestań|przestan|zatrzymaj|zatrzymaj się|anuluj)$"#,"stop"),
            (#"^(?:cześć|czesc|hej|witaj|dzień dobry|dzien dobry|dobry wieczór)$"#,"hello"),
            (#"^(?:dziękuję|dziekuje|dzięki|dzieki)$"#,"thanks"),
            (#"^(?:słyszysz mnie|slyszysz mnie)$"#,"hear"),
            (#"^która (?:jest )?godzina$|^ktora (?:jest )?godzina$"#,"time"),
            (#"^(?:otwórz|otworz) now[ąa] kart[ęe]$|^nowa karta$"#,"tab"),
            (#"^(?:przewiń|przewin|idź|idz|wróć|wroc) (?:na (?:samą )?górę|na początek|na poczatek)$"#,"top"),
            (#"^(?:przewiń|przewin|idź|idz) (?:na (?:sam )?dół|na koniec)$"#,"bottom"),
            (#"^(?:przewiń|przewin|scrolluj|przesuń|przesun) (?:w dół|w dol|na dół|niżej|nizej)$"#,"down"),
            (#"^(?:przewiń|przewin|scrolluj|przesuń|przesun) (?:w górę|w gore|do góry|do gory|wyżej|wyzej)$"#,"up"),
            (#"^(?:kopiuj|skopiuj)$"#,"key:복사"),
            (#"^wklej$"#,"key:붙여넣기"),
            (#"^cofnij$"#,"key:실행취소"),
            (#"^(?:wstecz|wróć|wroc)$"#,"key:뒤로가기"),
            (#"^(?:odśwież|odswiez|przeładuj|przeladuj)(?: stronę)?$"#,"key:새로고침"),
            (#"^nie (?:klikaj|naciskaj|otwieraj)(?: (?:w|na))? (.+)$"#,"no"),
            (#"^gdzie (?:jest|są|sa|znajduje się|znajduje sie) (.+)$|^(?:znajdź|znajdz|pokaż mi|pokaz mi|wskaż|wskaz) (.+)$"#,"where"),
            (#"^kliknij (?:dwukrotnie|dwa razy)(?: (?:w|na))? (.+)$"#,"double"),
            (#"^kliknij prawym(?: przyciskiem(?: myszy)?)?(?: (?:w|na))? (.+)$"#,"rclick"),
            (#"^(?:kliknij|naciśnij|nacisnij|wciśnij|wcisnij|stuknij|wybierz|zaznacz)(?: (?:w|na))? (.+)$"#,"click"),
            (#"^(?:idź|idz|przejdź|przejdz|wejdź|wejdz) (?:do|na|w) (.+)$|^odwiedź (.+)$"#,"go"),
            (#"^(?:otwórz|otworz|uruchom|włącz|wlacz) (.+)$"#,"open")]),

        Rules(code:"ru",polite:#"^(?:пожалуйста|можешь|можете|сейчас)[\s,]+"#,tail:#"[\s,]+(?:пожалуйста|спасибо)$"#,lead:"",frames:[
            (#"^(?:стоп|остановись|останови|хватит|отмена|прекрати)$"#,"stop"),
            (#"^(?:привет|здравствуй|здравствуйте|добрый день|доброе утро|добрый вечер)$"#,"hello"),
            (#"^(?:спасибо|благодарю|спасибо большое)$"#,"thanks"),
            (#"^(?:ты меня слышишь|меня слышно|слышишь меня)$"#,"hear"),
            (#"^(?:который час|сколько времени)$"#,"time"),
            (#"^(?:открой|откройте) новую вкладку$|^новая вкладка$"#,"tab"),
            (#"^(?:прокрути |перейди |вернись )?(?:в начало|наверх|в самый верх)(?: страницы)?$"#,"top"),
            (#"^(?:прокрути |перейди )?(?:в конец|в самый низ)(?: страницы)?$"#,"bottom"),
            (#"^(?:прокрути|прокрутите|пролистай|листай|скролль|скроль)(?: страницу)? (?:вниз|ниже)$"#,"down"),
            (#"^(?:прокрути|прокрутите|пролистай|листай|скролль|скроль)(?: страницу)? (?:вверх|выше)$"#,"up"),
            (#"^(?:копируй|скопируй|копировать)$"#,"key:복사"),
            (#"^(?:вставь|вставить)$"#,"key:붙여넣기"),
            (#"^(?:отмени|отменить)(?: действие)?$"#,"key:실행취소"),
            (#"^(?:назад|вернись назад)$"#,"key:뒤로가기"),
            (#"^(?:обнови|обновить|перезагрузи)(?: страницу)?$"#,"key:새로고침"),
            (#"^не (?:нажимай|кликай|щ[её]лкай|открывай|трогай)(?: (?:на|по))? (.+)$"#,"no"),
            (#"^где (?:находится |находятся )?(.+)$|^(?:найди|покажи мне|покажи|укажи|отметь) (.+)$"#,"where"),
            (#"^(?:дважды (?:кликни|нажми|щ[её]лкни)|двойной (?:клик|щелчок))(?: (?:на|по))? (.+)$"#,"double"),
            (#"^(?:кликни|нажми|щ[её]лкни) правой(?: кнопкой(?: мыши)?)?(?: (?:на|по))? (.+)$|^правый клик(?: (?:на|по))? (.+)$"#,"rclick"),
            (#"^(?:нажми|нажмите|кликни|кликните|щ[её]лкни|щ[её]лкните|тапни|выбери|выберите|жми)(?: (?:на|по|в))? (.+)$"#,"click"),
            (#"^(?:перейди|перейдите|зайди|зайдите|иди) (?:на|во|в|к) (.+)$|^посети (.+)$"#,"go"),
            (#"^(?:открой|откройте|запусти|запустите|включи) (.+)$"#,"open")]),

        Rules(code:"tr",polite:#"^(?:lütfen|lutfen|şimdi|simdi)[\s,]+"#,tail:#"[\s,]+(?:lütfen|lutfen)$"#,lead:"",frames:[
            (#"^(?:dur|durdur|iptal|iptal et|yeter|vazgeç|vazgec)$"#,"stop"),
            (#"^(?:merhaba|selam|günaydın|gunaydin|iyi akşamlar|iyi günler)$"#,"hello"),
            (#"^(?:teşekkürler|tesekkurler|teşekkür ederim|sağ ol|sag ol|sağol)$"#,"thanks"),
            (#"^(?:beni duyuyor musun|sesim geliyor mu)$"#,"hear"),
            (#"^saat kaç$|^saat kac$"#,"time"),
            (#"^yeni (?:bir )?sekme(?: aç| ac)?$"#,"tab"),
            (#"^(?:en üste|en başa|sayfanın başına) (?:git|çık|kaydır)$"#,"top"),
            (#"^(?:en alta|en sona|sayfanın sonuna) (?:git|in|kaydır)$"#,"bottom"),
            (#"^(?:aşağı|asagi|aşağıya)(?: doğru)? kaydır$|^aşağı in$"#,"down"),
            (#"^(?:yukarı|yukari|yukarıya)(?: doğru)? kaydır$|^yukarı çık$"#,"up"),
            (#"^kopyala$"#,"key:복사"),
            (#"^yapıştır$"#,"key:붙여넣기"),
            (#"^geri al$"#,"key:실행취소"),
            (#"^geri(?: git| dön)?$"#,"key:뒤로가기"),
            (#"^(?:yenile|sayfayı yenile)$"#,"key:새로고침"),
            (#"^(.+?)(?:'?[yn]?[ae])? (?:tıklama|basma|dokunma)(?:yın)?$"#,"no"),
            (#"^(.+?) nerede(?:dir)?$|^(.+?)(?:'?[yn]?[ıiuü])? (?:bul|göster|goster)$"#,"where"),
            (#"^(.+?)(?:'?[yn]?[ae])? çift tıkla(?:yın)?$"#,"double"),
            (#"^(.+?)(?:'?[yn]?[ae])? sağ tıkla(?:yın)?$"#,"rclick"),
            (#"^(.+?)(?:'?[yn]?[ae])? (?:tıkla|tıklayın|tikla|bas|basın|dokun)$|^(.+?)(?:'?[yn]?[ıiuü])? (?:seç|sec|seçin)$"#,"click"),
            (#"^(.+?)(?:'?[yn]?[ae])? git$"#,"go"),
            (#"^(.+?)(?:'?[yn]?[ıiuü])? (?:aç|ac|açın|başlat|baslat|çalıştır)$"#,"open")]),

        Rules(code:"vi",polite:#"^(?:làm ơn|vui lòng|hãy|giúp tôi|bạn có thể|bây giờ)[\s,]+"#,tail:#"[\s,]+(?:đi|nhé|giúp tôi|giùm tôi|với|cảm ơn)$"#,lead:"",frames:[
            (#"^(?:dừng|dừng lại|ngừng|hủy|huỷ|thôi|stop)$"#,"stop"),
            (#"^(?:xin chào|chào|chào bạn|alo)$"#,"hello"),
            (#"^(?:cảm ơn|cám ơn|cảm ơn bạn|cảm ơn nhiều)$"#,"thanks"),
            (#"^(?:bạn có nghe tôi không|nghe rõ không)$"#,"hear"),
            (#"^(?:mấy giờ rồi|bây giờ là mấy giờ)$"#,"time"),
            (#"^mở (?:một )?(?:tab|thẻ) mới$|^(?:tab|thẻ) mới$"#,"tab"),
            (#"^(?:cuộn |kéo |lên |về )(?:lên )?đầu trang$"#,"top"),
            (#"^(?:cuộn |kéo |xuống )(?:xuống )?cuối trang$"#,"bottom"),
            (#"^(?:cuộn|kéo|lướt)(?: trang)? xuống(?: dưới)?$"#,"down"),
            (#"^(?:cuộn|kéo|lướt)(?: trang)? lên(?: trên)?$"#,"up"),
            (#"^(?:sao chép|copy)$"#,"key:복사"),
            (#"^dán$"#,"key:붙여넣기"),
            (#"^hoàn tác$"#,"key:실행취소"),
            (#"^(?:quay lại|trở lại|lùi lại)$"#,"key:뒤로가기"),
            (#"^(?:tải lại|làm mới)(?: trang)?$"#,"key:새로고침"),
            (#"^(?:đừng|không) (?:nhấp|bấm|nhấn|click|mở)(?: vào)? (.+)$"#,"no"),
            (#"^(.+?) (?:ở đâu|nằm ở đâu|đâu rồi)$|^(?:chỉ ra|chỉ cho tôi|đánh dấu) (.+)$"#,"where"),
            (#"^(?:nhấp đúp|nháy đúp|bấm đúp|nhấn đúp|click đúp)(?: chuột)?(?: vào)? (.+)$"#,"double"),
            (#"^(?:nhấp chuột phải|bấm chuột phải|click chuột phải|nhấn chuột phải)(?: vào)? (.+)$"#,"rclick"),
            (#"^(?:nhấp|bấm|nhấn|click|chọn|ấn|kích)(?: chuột)?(?: vào)? (.+)$"#,"click"),
            (#"^(?:đi tới|đi đến|truy cập|chuyển đến|chuyển tới|chuyển sang|đến|tới|vào) (.+)$"#,"go"),
            (#"^(?:mở|khởi động|chạy|bật) (.+)$"#,"open")]),

        Rules(code:"id",polite:#"^(?:tolong|mohon|silakan|coba|bisakah kamu|bisa kamu|sekarang)[\s,]+"#,tail:#"[\s,]+(?:dong|ya|tolong|terima kasih|sekarang)$"#,lead:"",frames:[
            (#"^(?:berhenti|stop|hentikan|batal|batalkan)$"#,"stop"),
            (#"^(?:halo|hai|selamat (?:pagi|siang|sore|malam))$"#,"hello"),
            (#"^(?:terima kasih|makasih|trims)$"#,"thanks"),
            (#"^(?:kamu dengar saya|apakah kamu mendengar saya)$"#,"hear"),
            (#"^(?:jam berapa sekarang|sekarang jam berapa|jam berapa)$"#,"time"),
            (#"^buka tab baru$|^tab baru$"#,"tab"),
            (#"^(?:gulir |scroll |kembali |pergi )?ke (?:paling atas|awal halaman|atas halaman)$"#,"top"),
            (#"^(?:gulir |scroll |pergi )?ke (?:paling bawah|akhir halaman|bawah halaman)$"#,"bottom"),
            (#"^(?:gulir|scroll|geser)(?: halaman)? ke bawah$|^turun$"#,"down"),
            (#"^(?:gulir|scroll|geser)(?: halaman)? ke atas$|^naik$"#,"up"),
            (#"^salin$"#,"key:복사"),
            (#"^tempel$"#,"key:붙여넣기"),
            (#"^urungkan$"#,"key:실행취소"),
            (#"^(?:kembali|mundur)$"#,"key:뒤로가기"),
            (#"^(?:muat ulang|segarkan|refresh)(?: halaman)?$"#,"key:새로고침"),
            (#"^jangan (?:klik|tekan|buka|sentuh)(?: (?:pada|di))? (.+)$"#,"no"),
            (#"^(?:di mana|dimana)(?: letak)? (.+)$|^(.+?) (?:ada di mana|di mana|dimana)$|^(?:temukan|tunjukkan|tandai) (.+)$"#,"where"),
            (#"^klik (?:dua kali|ganda)(?: (?:pada|di))? (.+)$"#,"double"),
            (#"^klik kanan(?: (?:pada|di))? (.+)$"#,"rclick"),
            (#"^(?:klik|tekan|ketuk|pilih|pencet)(?: (?:pada|di))? (.+)$"#,"click"),
            (#"^(?:pergi ke|masuk ke|kunjungi|pindah ke|ke) (.+)$"#,"go"),
            (#"^(?:buka|bukakan|jalankan|luncurkan|nyalakan) (.+)$"#,"open")]),

        Rules(code:"ar",polite:#"^(?:من فضلك|لو سمحت|رجاء|رجاءً|هل يمكنك|الآن)[\s,،]+"#,tail:#"[\s,،]+(?:من فضلك|لو سمحت|شكرا|شكراً)$"#,lead:"",frames:[
            (#"^(?:توقف|قف|أوقف|اوقف|إلغاء|الغاء|كفى)$"#,"stop"),
            (#"^(?:مرحبا|مرحباً|أهلا|اهلا|أهلاً|السلام عليكم|هلا)$"#,"hello"),
            (#"^(?:شكرا|شكراً|شكرا لك|شكراً لك|شكرا جزيلا)$"#,"thanks"),
            (#"^(?:هل تسمعني|تسمعني)$"#,"hear"),
            (#"^كم الساعة(?: الآن)?$"#,"time"),
            (#"^(?:افتح|إفتح) (?:علامة تبويب جديدة|تبويبا جديدا|تبويب جديد|تبويبة جديدة)$|^(?:علامة تبويب جديدة|تبويب جديد)$"#,"tab"),
            (#"^(?:اذهب |انتقل |مرر |ارجع )?(?:إلى|الى) (?:أعلى|اعلى|بداية) الصفحة$"#,"top"),
            (#"^(?:اذهب |انتقل |مرر )?(?:إلى|الى) (?:أسفل|اسفل|نهاية|آخر) الصفحة$"#,"bottom"),
            (#"^(?:مرر|مرّر|انزل|إنزل)(?: الصفحة)? (?:لأسفل|للأسفل|إلى الأسفل|الى الاسفل|لتحت|تحت)$|^انزل$"#,"down"),
            (#"^(?:مرر|مرّر|اصعد|اطلع)(?: الصفحة)? (?:لأعلى|للأعلى|إلى الأعلى|الى الاعلى|لفوق|فوق)$|^اصعد$"#,"up"),
            (#"^انسخ$"#,"key:복사"),
            (#"^(?:الصق|إلصق)$"#,"key:붙여넣기"),
            (#"^تراجع$"#,"key:실행취소"),
            (#"^(?:ارجع|رجوع|للخلف)$"#,"key:뒤로가기"),
            (#"^(?:أعد التحميل|اعد التحميل|حدث الصفحة|حدّث الصفحة|تحديث)$"#,"key:새로고침"),
            (#"^لا (?:تنقر|تضغط|تفتح)(?: (?:على|فوق))? (.+)$"#,"no"),
            (#"^(?:أين|اين|وين|فين)(?: يوجد| توجد| هو| هي)? (.+)$|^(?:أظهر|اظهر|حدد مكان|أشر إلى|اشر الى) (.+)$"#,"where"),
            (#"^(?:انقر|اضغط) (?:نقرا مزدوجا|نقراً مزدوجاً|مرتين)(?: (?:على|فوق))? (.+)$"#,"double"),
            (#"^(?:انقر|اضغط) بالزر الأيمن(?: (?:على|فوق))? (.+)$"#,"rclick"),
            (#"^(?:انقر|أنقر|اضغط|إضغط|انقري|اضغطي|اختر|إختر|حدد|اكبس)(?: (?:على|فوق))?(?: زر)? (.+)$"#,"click"),
            (#"^(?:اذهب|إذهب|انتقل|روح|ادخل) (?:إلى|الى|على) (.+)$"#,"go"),
            (#"^(?:افتح|إفتح|شغل|شغّل|أطلق) (.+)$"#,"open")]),

        Rules(code:"el",polite:#"^(?:παρακαλώ|σε παρακαλώ|μπορείς να|τώρα)[\s,]+"#,tail:#"[\s,]+(?:παρακαλώ|ευχαριστώ)$"#,lead:"",frames:[
            (#"^(?:σταμάτα|σταματα|στοπ|ακύρωση|ακυρωση|ακύρωσε|φτάνει)$"#,"stop"),
            (#"^(?:γεια|γεια σου|γειά σου|καλημέρα|καλησπέρα|γεια σας)$"#,"hello"),
            (#"^(?:ευχαριστώ|ευχαριστω|ευχαριστώ πολύ)$"#,"thanks"),
            (#"^(?:με ακούς|με ακους)$"#,"hear"),
            (#"^τι ώρα είναι$"#,"time"),
            (#"^άνοιξε (?:μια )?νέα καρτέλα$|^νέα καρτέλα$"#,"tab"),
            (#"^(?:πήγαινε|πηγαινε|κύλισε) στην (?:αρχή|κορυφή)(?: της σελίδας)?$"#,"top"),
            (#"^(?:πήγαινε|πηγαινε|κύλισε) στο (?:τέλος|κάτω μέρος)(?: της σελίδας)?$"#,"bottom"),
            (#"^(?:κύλισε|κυλισε|σκρόλαρε|σκρολαρε|κύλιση)(?: προς τα)? κάτω$|^κατέβα$"#,"down"),
            (#"^(?:κύλισε|κυλισε|σκρόλαρε|σκρολαρε|κύλιση)(?: προς τα)? (?:πάνω|επάνω)$|^ανέβα$"#,"up"),
            (#"^(?:αντιγραφή|αντίγραψε)$"#,"key:복사"),
            (#"^(?:επικόλληση|επικόλλησε)$"#,"key:붙여넣기"),
            (#"^αναίρεση$"#,"key:실행취소"),
            (#"^(?:πίσω|πήγαινε πίσω)$"#,"key:뒤로가기"),
            (#"^(?:ανανέωση|ανανέωσε|επαναφόρτωση)$"#,"key:새로고침"),
            (#"^μην (?:πατήσεις|πατησεις|κάνεις κλικ|κανεις κλικ|ανοίξεις|ανοιξεις)(?: (?:στον|στην|στη|στο|τον|την|τη|το))? (.+)$"#,"no"),
            (#"^(?:πού|που) (?:είναι|ειναι|βρίσκεται|βρισκεται) (.+)$|^(?:βρες|δείξε μου|δειξε μου|δείξε|εντόπισε) (.+)$"#,"where"),
            (#"^(?:κάνε |κανε )?διπλό κλικ(?: (?:στον|στην|στη|στο|σε))? (.+)$"#,"double"),
            (#"^(?:κάνε |κανε )?δεξί κλικ(?: (?:στον|στην|στη|στο|σε))? (.+)$"#,"rclick"),
            (#"^(?:κάνε κλικ|κανε κλικ|κλικ|πάτα|πατα|πάτησε|πατησε|επίλεξε|επιλεξε|διάλεξε)(?: (?:στον|στην|στη|στο|σε|τον|την|τη|το))? (.+)$"#,"click"),
            (#"^(?:πήγαινε|πηγαινε|πλοηγήσου) (?:στον|στην|στη|στο|σε) (.+)$"#,"go"),
            (#"^(?:άνοιξε|ανοιξε|ξεκίνα|ξεκινα|τρέξε|εκκίνησε)(?: (?:τον|την|τη|το))? (.+)$"#,"open")]),

        Rules(code:"hi",polite:#"^(?:कृपया|ज़रा|जरा|अब)[\s,]+"#,tail:"",lead:"",frames:[
            (#"^(?:रुको|रुकिए|रुक जाओ|बंद करो|रद्द करो|बस|स्टॉप)$"#,"stop"),
            (#"^(?:नमस्ते|नमस्कार|हेलो|हैलो|हाय)$"#,"hello"),
            (#"^(?:धन्यवाद|शुक्रिया|थैंक यू)$"#,"thanks"),
            (#"^(?:क्या आप मुझे सुन सकते हैं|सुनाई दे रहा है)$"#,"hear"),
            (#"^(?:कितने बजे हैं|समय क्या हुआ है|टाइम क्या हुआ है)$"#,"time"),
            (#"^(?:नया|नई) टैब (?:खोलो|खोलें|खोलिए)$"#,"tab"),
            (#"^(?:सबसे ऊपर|शुरू में|पेज के ऊपर) (?:जाओ|जाएं|जाएँ|स्क्रॉल करो|स्क्रॉल करें)$"#,"top"),
            (#"^(?:सबसे नीचे|अंत में|पेज के नीचे) (?:जाओ|जाएं|जाएँ|स्क्रॉल करो|स्क्रॉल करें)$"#,"bottom"),
            (#"^(?:नीचे|नीचे की ओर) (?:स्क्रॉल|स्क्रोल) (?:करो|करें|कीजिए)$|^नीचे (?:जाओ|चलो)$"#,"down"),
            (#"^(?:ऊपर|ऊपर की ओर) (?:स्क्रॉल|स्क्रोल) (?:करो|करें|कीजिए)$|^ऊपर (?:जाओ|चलो)$"#,"up"),
            (#"^कॉपी (?:करो|करें|कीजिए)$"#,"key:복사"),
            (#"^पेस्ट (?:करो|करें|कीजिए)$"#,"key:붙여넣기"),
            (#"^(?:अनडू|अनडू करो|अनडू करें|पूर्ववत करें)$"#,"key:실행취소"),
            (#"^(?:वापस|पीछे) (?:जाओ|जाएं|जाएँ)$"#,"key:뒤로가기"),
            (#"^(?:रीलोड|रिफ्रेश) (?:करो|करें|कीजिए)$"#,"key:새로고침"),
            (#"^(.+?) (?:पर |पे |को )?(?:क्लिक मत करो|क्लिक न करें|मत दबाओ|मत खोलो)$"#,"no"),
            (#"^(.+?) (?:कहाँ|कहां|किधर) (?:है|हैं)$|^(.+?) (?:दिखाओ|दिखाइए|दिखाएं)$"#,"where"),
            (#"^(.+?) (?:पर|पे) (?:डबल क्लिक|दो बार क्लिक) (?:करो|करें|कीजिए|करिए|कर दो)$"#,"double"),
            (#"^(.+?) (?:पर|पे) (?:राइट क्लिक|दायाँ क्लिक) (?:करो|करें|कीजिए|कर दो)$"#,"rclick"),
            (#"^(.+?) (?:पर|पे|को) (?:क्लिक|टैप) (?:करो|करें|कीजिए|करिए|कर दो|कर दीजिए)$|^(.+?)(?: को)? (?:दबाओ|दबाएं|दबाएँ|दबाइए|चुनो|चुनें|चुनिए)$"#,"click"),
            (#"^(.+?) (?:पर|में) (?:जाओ|जाएं|जाएँ|जाइए|चलो)$"#,"go"),
            (#"^(.+?)(?: को)? (?:खोलो|खोलें|खोलिए|खोल दो|चालू करो|शुरू करो|चलाओ)$"#,"open")]),

        Rules(code:"th",polite:#"^(?:ช่วย|กรุณา|รบกวน)\s*"#,tail:#"\s*(?:ให้หน่อย|ให้ที|หน่อย|ที|ด้วย|นะ|ครับ|ค่ะ|คะ)+$"#,lead:"",frames:[
            (#"^(?:หยุด|หยุดก่อน|ยกเลิก|พอ|พอแล้ว|เลิก)$"#,"stop"),
            (#"^(?:สวัสดี|หวัดดี|ฮัลโหล)$"#,"hello"),
            (#"^(?:ขอบคุณ|ขอบใจ|ขอบคุณมาก)$"#,"thanks"),
            (#"^(?:ได้ยินไหม|ได้ยินฉันไหม|ได้ยินผมไหม)$"#,"hear"),
            (#"^(?:กี่โมงแล้ว|ตอนนี้กี่โมง)$"#,"time"),
            (#"^เปิดแท็บใหม่$|^แท็บใหม่$"#,"tab"),
            (#"^(?:เลื่อน|ไป|กลับ)(?:ไป|ขึ้น)?(?:ที่)?(?:บนสุด|ด้านบนสุด|ต้นหน้า)$"#,"top"),
            (#"^(?:เลื่อน|ไป)(?:ไป|ลง)?(?:ที่)?(?:ล่างสุด|ด้านล่างสุด|ท้ายหน้า)$"#,"bottom"),
            (#"^(?:เลื่อน|สกรอลล์|สกรอล)(?:หน้า)?ลง(?:ล่าง|ข้างล่าง)?$"#,"down"),
            (#"^(?:เลื่อน|สกรอลล์|สกรอล)(?:หน้า)?ขึ้น(?:บน|ข้างบน)?$"#,"up"),
            (#"^(?:คัดลอก|ก๊อปปี้)$"#,"key:복사"),
            (#"^วาง$"#,"key:붙여넣기"),
            (#"^เลิกทำ$"#,"key:실행취소"),
            (#"^(?:ย้อนกลับ|กลับ)$"#,"key:뒤로가기"),
            (#"^(?:โหลดใหม่|รีเฟรช|รีโหลด)$"#,"key:새로고침"),
            (#"^(?:อย่า|ไม่ต้อง)(?:คลิก|กด|เปิด)(?:ที่)?\s*(.+)$"#,"no"),
            (#"^(.+?)\s*(?:อยู่ที่ไหน|อยู่ไหน|อยู่ตรงไหน)$|^(?:ชี้|แสดงตำแหน่ง)\s*(.+)$"#,"where"),
            (#"^(?:ดับเบิลคลิก|ดับเบิ้ลคลิก|คลิกสองครั้ง)(?:ที่)?\s*(.+)$"#,"double"),
            (#"^คลิกขวา(?:ที่)?\s*(.+)$"#,"rclick"),
            (#"^(?:คลิก|กด|แตะ|เลือก|จิ้ม)(?:ที่)?\s*(.+)$"#,"click"),
            (#"^(?:ไปที่|ไปยัง|เข้าไปที่)\s*(.+)$"#,"go"),
            (#"^(?:เปิด|เริ่ม|รัน)\s*(.+)$"#,"open")])
    ]
}

/// The panel is written in Korean. Other languages see English, looked up here.
nonisolated func L(_ korean:String)->String{
    Lang.korean ? korean:Phrases.english(korean)
}

nonisolated enum Phrases {
    static func english(_ text:String)->String{
        if let hit=exact[text]{return hit}
        let whole=NSRange(text.startIndex...,in:text)
        if let step=try? NSRegularExpression(pattern:#"^(\d+/\d+ · )(.+)$"#),let m=step.firstMatch(in:text,range:whole),
           let a=Range(m.range(at:1),in:text),let b=Range(m.range(at:2),in:text){
            return String(text[a])+english(String(text[b]))
        }
        for (pattern,template) in shaped{
            guard let re=try? NSRegularExpression(pattern:pattern),re.firstMatch(in:text,range:whole) != nil else{continue}
            return re.stringByReplacingMatches(in:text,range:whole,withTemplate:template)
        }
        return text
    }
    static let shaped:[(String,String)]=[
        (#"^‘(.+)’ 위치를 확인하지 못했어요\.$"#,"Could not find “$1” on the screen."),
        (#"^들은 말 · (.*)$"#,"Heard · $1"),
        (#"^(.+) 여는 중$"#,"Opening $1"),
        (#"^(.+) 새 탭 열림$"#,"$1 · new tab opened"),
        (#"^(.+) 열림$"#,"$1 opened"),
        (#"^(.+) 확인 필요$"#,"$1 · not confirmed"),
        (#"^(.+) 실행을 확인하지 못했어요\.$"#,"Could not confirm that $1 started."),
        (#"^(.+) 창이 앞에 있는지 확인하지 못했어요\.$"#,"Could not confirm that the $1 window is in front."),
        (#"^(\d+)개 화면 반응 확인$"#,"$1 steps · screen changed"),
        (#"^(.+) 선택됨$"#,"$1 selected"),
        (#"^‘(.+)’ 누르는 중$"#,"Pressing “$1”"),
        (#"^(.+) 그리기$"#,"Draw $1")]
    static let exact:[String:String]=[
        // status and results
        "작업 중":"Working","화면 확인 중":"Checking the screen","화면 분석 중":"Reading the screen","다른 방법 찾는 중":"Trying another way",
        "동작 확인 중":"Checking the result","다음 단계 확인 중":"Checking the next step","선택 상태 다시 확인 중":"Checking the selection again",
        "답변 중":"Answering","화면 읽는 중":"Reading the screen","계산 중":"Calculating","연결 중":"Connecting",
        "커서 이동":"Pointer moved","선택 확인":"Selection confirmed","이미 선택됨":"Already selected","펼침 상태 변경 확인":"Expanded state changed",
        "상태 변경 확인":"State changed","입력 위치 확인":"Field focused","앱 열림 확인":"App in front","메뉴 열림 확인":"Menu opened",
        "새 창 확인":"New window opened","화면 변경 확인":"Screen changed","결과 미확인":"Result not confirmed","미디어 키 보냄":"Media key sent","화면에서 비슷한 항목 찾는 중":"Looking for the closest item","실행 안 함":"Not run",
        "중단했습니다":"Stopped","여기예요.":"Here.","여기를 확인해 보세요.":"Look here.","여기에 표시했어요.":"Marked here.","새 채팅":"New chat","새 탭":"New tab",
        "드래그 앤 드롭":"Drag and drop","스크롤":"Scroll","가로 스크롤":"Horizontal scroll","길게 누르기":"Press and hold","우클릭":"Right-click",
        "휠 클릭":"Middle-click","더블 클릭":"Double-click","한 번 클릭":"Click","키 입력":"Key press","동작 완료":"Done",
        // voice
        "듣는 중":"Listening","인식 중":"Recognizing","마이크 켜짐":"Microphone on","음성 다시 연결 중":"Reconnecting speech",
        "마이크 다시 연결 중":"Reconnecting the microphone","마이크 일시정지":"Microphone paused","음성 대기":"Waiting for speech",
        "입력 중인 명령을 먼저 마쳐 주세요.":"Finish the command you are typing first.",
        "마이크 권한이 필요합니다.":"Microphone permission is needed.","사용할 마이크를 확인해 주세요.":"Check which microphone is in use.",
        "처리 위치를 이 Mac 또는 Mac mini로 바꿔 주세요.":"Switch the host to This Mac or Mac mini first.",
        // replies
        "네, 듣고 있어요.":"Yes, I'm listening.","안녕하세요. 무엇을 도와드릴까요?":"Hello. What can I do for you?","네, 잘 들려요.":"Yes, I can hear you.",
        "저는 Mac에서 화면을 보고 도와드리는 릴레이예요.":"I'm Relay. I look at the screen of your Mac and act on it for you.",
        "화면에서 버튼을 찾고, 클릭하거나 드래그할 수 있어요. 질문과 계산도 돼요.":"I can find a control on the screen, click it or drag it. I also answer questions and do arithmetic.",
        "천만에요.":"You're welcome.","Mac의 시스템 설정이 열려요.":"It opens System Settings.","새 대화가 열려요.":"It starts a new conversation.",
        "가상 커서는 조작할 때만 나타나요. 클릭하면 물결이 퍼진 뒤 사라져요.":"The virtual cursor appears only while acting. After a click a ripple spreads and it disappears.",
        "Cohere Transcribe 2.0 Nano 450M, 양자화 없는 BF16을 써요.":"Cohere Transcribe 2.0 Nano, 450M, unquantized BF16.",
        "숫자를 복사했어요.":"Number copied.","질문을 조금 더 구체적으로 말씀해 주세요.":"Please make the question a little more specific.",
        // things that stopped an action
        "화면의 항목이 바뀌어 멈췄어요.":"The item on screen changed, so I stopped.","이 항목은 독립 클릭을 받지 않았어요.":"This item did not accept a click without the real pointer.",
        "대상 창이 이동하거나 닫혀 멈췄어요.":"The target window moved or closed, so I stopped.","지원하지 않는 마우스 동작입니다.":"That mouse action is not supported.",
        "독립 마우스 이벤트를 만들지 못했어요.":"Could not create the mouse event.","스크롤할 창을 지정하지 못했어요.":"Could not tell which window to scroll.",
        "독립 스크롤을 지원하지 않는 창이에요.":"This window does not accept scrolling without the real pointer.","입력할 창이 바뀌었어요.":"The window to type into changed.",
        "비밀번호는 직접 입력해 주세요.":"Please type the password yourself.","해당 앱의 입력 대상이 바뀌었어요.":"The input target in that app changed.",
        "키보드 입력을 만들지 못했어요.":"Could not create the key event.",
        "같은 이름의 버튼이 두 곳에 보여요. 어느 쪽인지 알려 주세요.":"Two controls with that name are visible. Tell me which one.",
        "메뉴 막대에서 해당 항목을 찾지 못했어요.":"Could not find that item in the menu bar.",
        "화면 기록을 허용하고 Relay를 다시 열어 주세요.":"Allow Screen Recording, then open Relay again.","주 화면을 찾을 수 없어요.":"Could not find the main display.",
        "창의 화면을 받을 수 없어요. 창을 다시 선택해 주세요.":"Could not capture that window. Select the window again.",
        "답변을 확인할 수 없어 동작을 중단했어요.":"Could not verify the answer, so I stopped.","답변 수신이 끊겼어요. 다시 시도해 주세요.":"The answer was cut off. Please try again.",
        "데모 모드입니다.":"Demo mode.","선택한 추론 서버를 확인해 주세요.":"Check the selected inference host.","응답을 다시 확인해 주세요.":"Check the response again.",
        "로컬 엔진을 시작하지 못했어요. 연결을 확인해 주세요.":"Could not start the local engine. Check the setup.",
        "Mac mini 서버 또는 SSH 연결을 확인해 주세요.":"Check the inference host and the SSH connection.",
        "Relay 엔진을 현재 버전으로 업데이트해 주세요.":"Update the Relay engine to the current version.",
        "직접 인증한 뒤 계속을 눌러 주세요.":"Authenticate yourself, then press Continue.",
        "마지막으로 가리킨 위치가 바뀌었어요. 대상을 다시 말해 주세요.":"The last place I pointed at has changed. Name the target again.",
        "대상 이름을 명확하게 알려 주세요.":"Tell me the name of the target.","스크롤할 창을 찾지 못했어요.":"Could not find a window to scroll.",
        "앞 창의 내용이 가려져 있어요. 스크롤할 영역을 알려 주세요.":"The front window is covered. Tell me which area to scroll.",
        "스크롤할 창이 보이지 않아요.":"The window to scroll is not visible.","동작의 위치를 확인하지 못했어요.":"Could not confirm where to act.",
        "요청한 앱 창을 찾지 못했어요.":"Could not find a window of that app.","이 Mac에서 요청한 앱을 찾지 못했어요.":"That app was not found on this Mac.",
        "브라우저에 새 탭을 열 수 없어요.":"Could not open a new tab in the browser.","새 탭이 열렸는지 확인하지 못했어요.":"Could not confirm that a new tab opened.",
        "탭 수를 확인할 수 없어 추가로 열지 않았어요.":"Could not count the tabs, so I did not open another.",
        "지정한 브라우저를 찾지 못했어요.":"That browser was not found.","요청한 브라우저인지 확인하지 못했어요.":"Could not confirm it is the browser you asked for.",
        "열기 요청을 보냈지만 탭을 확인하지 못했어요.":"The page was requested, but the tab could not be confirmed.",
        "대상 위치를 찾지 못했어요.":"Could not find the target.","놓을 창이 가려져 드래그를 취소했어요.":"The drop window is covered, so the drag was cancelled.",
        "놓을 위치를 찾지 못했어요.":"Could not find where to drop.","대상 창이 바뀌어 멈췄어요.":"The target window changed, so I stopped.",
        "대상 위치가 바뀌어 멈췄어요.":"The target moved, so I stopped.","이 버전에서는 독립 마우스 입력을 지원하지 않아요.":"This macOS version does not support input without the real pointer.",
        "놓을 창이 바뀌었어요.":"The drop window changed.","놓을 위치가 달라져 드래그를 취소했어요.":"The drop position changed, so the drag was cancelled.",
        "출발 앱에서 다른 창으로 끌어 놓기를 시작하지 않았어요.":"The source app did not start a drag to another window.",
        "스크롤 양을 확인해 주세요.":"Check the scroll amount.","지원하지 않는 동작입니다.":"That action is not supported.",
        "화면에서 다음 단계를 확인하지 못했어요.":"Could not find the next step on the screen.","표시할 위치를 찾지 못했어요.":"Could not find the place to mark.",
        "손쉬운 사용에서 Relay를 허용한 뒤 다시 열어 주세요.":"Allow Relay in Accessibility, then open it again.",
        "표시할 위치를 조금 더 구체적으로 알려 주세요.":"Tell me more precisely what to mark.",
        "동작을 정확히 파악하지 못했어요. 대상을 다시 알려 주세요.":"I could not work out the action. Name the target again.",
        "음성 인식 준비 상태를 확인해 주세요.":"Check that speech recognition is ready.","추론 컴퓨터에서 Ollama가 실행 중인지 확인해 주세요.":"Check that Ollama is running on the inference computer.",
        "Mac mini의 MLX 모델 연결을 확인해 주세요.":"Check the MLX model on the inference host.","이 Mac의 2B 모델 설치를 확인해 주세요.":"Check that the 2B model is installed on this Mac.",
        "Mac mini에서 모델을 찾지 못했어요.":"The model was not found on the inference host.","글자를 확인할 수 없어요.":"The text could not be read.",
        "데모 모드에서는 연결이 필요 없어요.":"Demo mode needs no connection.",
        // panel
        "데모":"Demo","이 Mac":"This Mac","사각형":"Rectangle","원":"Circle","화살표":"Arrow","위치":"Point",
        "처리 위치":"Host","Mac 재생음 걸러내기":"Filter out this Mac's own audio","인식한 문장 표시":"Show what was heard","위치 초기화":"Reset position",
        "투명도":"Transparency","매우 높음":"Very high","높음":"High","보통":"Medium","낮음":"Low","안내 스타일":"Caption style","커서 속도":"Cursor speed",
        "빠르게":"Fast","천천히":"Slow","권한":"Permissions","현재 상태 확인":"Check current state","화면 기록 설정 열기":"Open Screen Recording settings",
        "손쉬운 사용 설정 열기":"Open Accessibility settings","마이크 설정 열기":"Open Microphone settings","마지막 음성 수정":"Edit the last utterance",
        "계산기":"Calculator","새 계산":"New calculation","이어서 계산":"Continue the calculation","마지막 결과 보기":"Show the last result",
        "계산 결과 복사":"Copy the result","계산 결과 지우기":"Clear the result","마지막 답변 다시 보기":"Show the last answer again",
        "마지막 안내 보기":"Show the last message","연결 확인":"Check connection","Relay 종료":"Quit Relay","처리 위치 및 설정":"Host and settings",
        "드래그해서 이동":"Drag to move","명령 입력창 펼치기":"Open the command field","중단 · Esc 두 번":"Stop · Esc twice","계속":"Continue",
        "추가로 지시하기":"Add an instruction","무엇을 할까요?":"What should I do?","계속 듣는 중 · 눌러서 일시정지":"Listening · click to pause",
        "연속 음성 명령":"Voice commands","작게 표시":"Collapse","모든 작업을 중단하고 종료":"Stop everything and quit","언어":"Language","시스템 설정 따름":"Follow the system",
        "화면에 직접 쓰기":"Write on the screen","흰 배경":"White background","검은 배경":"Black background","파란 배경":"Blue background"]
}
