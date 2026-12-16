import AppKit
import ScreenCaptureKit

// Each typed or spoken instruction is compiled once. A job owns its frame
// source, app scope, cancellation identity and observations until completion.
struct RelayRequest {
    enum Route {
        case ignore, launch(ApplicationRequest), browse(WebNavigation), answer(BriefQuery)
        case desktop([String])
        var id:String {
            switch self {
            case .ignore:return "no_action"
            case .launch(let app):return app.newTab ? "browser_tab":"open_app"
            case .browse:return "navigation"
            case .answer:return "question"
            case .desktop(let steps):return steps.count>1 ? "visual_sequence":"visual_click"
            }
        }
    }
    let original:String
    let route:Route
    let readOnly:Bool
    init(_ typed:String) {
        original=typed
        // Another language is rewritten into the internal command form first. A question keeps its own words.
        let raw=canonical(typed) ?? typed
        let q=QuickLabel.normalize(raw)
        readOnly=["표시","어디","어딨","어딘","어딨어","알려줘","설명","클릭하지","누르지","가리켜","보여줘","동그라미로","화살표로"].contains(where:q.contains)
        if q.range(of:"(?:열지|켜지|누르지|클릭하지|실행하지|접속하지|들어가지|입력하지|검색하지)(?:마|마라|말아줘|마세요|마줘)$",options:.regularExpression) != nil {route = .ignore}
        else if !readOnly,let sequence=ClickSeries(raw) {route = .desktop(sequence.items)}
        else if !readOnly,let site=WebNavigation(raw){route = .browse(site)}
        else if !readOnly,let app=ApplicationRequest(raw){route = .launch(app)}
        else if VisibleRequest(raw) != nil || NavigationTarget(raw) != nil {route = .desktop([raw])}
        else if let query=BriefQuery(raw){route = .answer(query)}
        else {route = .desktop([raw])}
    }
}

@MainActor final class Execution {
    let desk:Desk
    let id:Int
    let request:RelayRequest
    let previous:String
    var keyboard:Target?
    var live:LiveWindow!
    init(_ ui:Desk,request:RelayRequest,previous:String,id:Int) {
        desk=ui;self.request=request;self.previous=previous;self.id=id
    }
    func check() throws {
        try Task.checkCancellation()
        guard desk.jobCount==id,!desk.closed else{throw CancellationError()}
    }
    func run() async throws {
        try check()
        if desk.whereTo == .demo {try await demo();return}
        switch request.route {
        case .ignore:desk.finishAction("실행 안 함")
        case .launch(let app):try await desk.launch(app)
        case .browse(let site):try await desk.navigate(site)
        case .answer(let question):
            try await desk.answer(question,goal:request.original,previous:previous)
            try check()
            desk.outcome("response")
        case .desktop(let tasks):
            keyboard=NSWorkspace.shared.frontmostApplication.flatMap{Target.find($0.processIdentifier)}
            live=LiveWindow(borrowing:desk.screenFeed)
            defer{live.stop()}
            try await live.open()
            var last=ActionResult.unknown
            for (i,raw) in tasks.enumerated() {
                try check()
                let prefix=tasks.count>1 ? String(i+1)+"/"+String(tasks.count)+" · ":""
                desk.status=prefix+"화면 확인 중"
                guard let receipt=try await execute(raw,sequence:tasks.count>1) else{return}
                try check()
                if receipt == .unknown {
                    desk.finishAction(prefix+receipt.text,verified:false)
                    try await clearCursor()
                    return
                }
                last=receipt
            }
            if tasks.count==1 {desk.finishAction(last.text,verified:last != .screen)}
            else {desk.finishAction(String(tasks.count)+"개 화면 반응 확인",verified:false)}
            try await clearCursor()
        }
    }
    func clearCursor() async throws {
        if pointer.spot != nil {
            try await Task.sleep(for:.milliseconds(720))
            try check()
            hidePointer()
        }
    }
    func demo() async throws {
        let c=CGPoint(x:bounds.midX,y:bounds.midY)
        for i in 0...18 {
            try await Task.sleep(for:.milliseconds(16))
            movePointer(CGPoint(x:c.x-165*(1-CGFloat(i)/18),y:c.y+65*(1-CGFloat(i)/18)))
        }
        pointer.pulse(c)
        try await Task.sleep(for:.milliseconds(410))
        desk.result("여기를 확인해 보세요.",shape:Stroke(tool:.circle,from:.init(x:c.x-100,y:c.y-32),to:.init(x:c.x+100,y:c.y+32)))
    }

    // Visual grounding never dispatches input. A stale frame invalidates the
    // candidate only, so no click or retry budget is spent on an unseen target.
    struct Candidate {
        var step:Step
        var window:Target?
        var system:DesktopControl?
        var anchor:QuickLabel?
        var seen:ViewFrame?
        init(_ s:Step,window:Target?=nil,system:DesktopControl?=nil,anchor:QuickLabel?=nil,seen:ViewFrame?=nil){
            step=s;self.window=window;self.system=system;self.anchor=anchor;self.seen=seen
        }
    }
    func locate(_ goal:String,frame:ViewFrame,trace:ProgressLog,budget:CommandLimit,gesture:DesktopGesture?,retry:Int) async throws -> Candidate? {
        let readOnly=request.readOnly
        let first=trace.attempted==0
        let q=QuickLabel.normalize(goal)
        if let gesture,first {
            if let s=try await desk.resolve(gesture,active:keyboard,live:live,frame:frame){return Candidate(s)}
            try await desk.connect()
            guard var s=try await desk.plan(goal,[],previous,live,frame,gesture:gesture) else{return nil}
            guard s.action==gesture.action || s.action=="ask" else{return nil}
            if gesture.scrolling && s.action != "ask" {s.steps=gesture.steps}
            return Candidate(s)
        }
        if first,live.requiredPID==nil,let name=dockGoal(goal),readOnly || ["클릭","누르","눌러","열어","켜","실행","click","open"].contains(where:q.contains) {
            let matches=DesktopControl.dockItems().filter { hit in
                if name=="시스템설정" {return hit.url?.lastPathComponent=="System Settings.app"}
                return QuickLabel.normalize(hit.name)==name || hit.url.map{QuickLabel.normalize($0.deletingPathExtension().lastPathComponent)==name}==true
            }
            if matches.count==1,let hit=matches.first,let url=hit.url,
               let icon=NSWorkspace.shared.icon(forFile:url.path).cgImage(forProposedRect:nil,context:nil,hints:nil),
               DesktopControl.visualScore(frame.image,hit.rect,icon)<31 {
                let p=hit.center
                return Candidate(Step(action:readOnly ? "point":"click",note:hit.name,x:Int((1000*p.x/(bounds.width-1)).rounded()),y:Int((1000*p.y/(bounds.height-1)).rounded())),system:hit)
            }
            if q.contains("dock") || q.contains("아이콘") || q.hasPrefix("독") {return nil}
        }
        if first && budget.newChat {
            guard let (win,p)=try await findChatControl(preferred:live.requiredPID ?? keyboard?.pid) else{return nil}
            return Candidate(Step(action:readOnly ? "point":"click",note:"새 채팅",x:Int((1000*p.x/(bounds.width-1)).rounded()),y:Int((1000*p.y/(bounds.height-1)).rounded())),window:win)
        }
        if first,budget.budget==1,let label=QuickLabel(goal) {
            let spot:CGPoint?
            if retry==1,let window=Target.find(live.requiredPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier) {
                spot=try await live.zoomed(label,goal:goal,window:window)
            }else{spot=try await live.match(label,goal:goal,frame:frame)}
            if let p=spot {
                if let text=live.resolvedText{desk.status="‘"+text+"’ 누르는 중"}
                return Candidate(Step(action:label.click && !readOnly ? "click":"point",note:"여기예요.",x:Int(p.x.rounded()),y:Int(p.y.rounded())),anchor:live.resolved ?? label,seen:retry==1 ? nil:live.sight)
            }
            // Nothing on screen is spelled like that. Ask which visible name is meant,
            // then find and confirm that exact text the usual way.
            if retry==0,!label.descriptive,label.name.count>=2 {
                desk.status="화면에서 비슷한 항목 찾는 중"
                let names=await live.visibleNames()
                try check()
                if let chosen=await desk.pick(request.original,from:names) {
                    try check()
                    let other=label.renamed(QuickLabel.canonical(QuickLabel.labelText(chosen)))
                    if !(other.click && QuickLabel.guarded.contains(where:other.name.contains)),
                       let p=try await live.match(other,goal:goal,frame:frame) {
                        desk.status="‘"+chosen+"’ 누르는 중"
                        return Candidate(Step(action:label.click && !readOnly ? "click":"point",note:"여기예요.",x:Int(p.x.rounded()),y:Int(p.y.rounded())),anchor:other,seen:live.sight)
                    }
                }
            }
            if !label.descriptive {return nil}
        }
        desk.status=retry==0 ? "화면 분석 중":"다른 방법 찾는 중"
        try await desk.connect()
        let context=trace.hint.isEmpty ? previous:trace.hint
        guard let result=try await desk.plan(goal,trace.observed,context,live,frame) else{return nil}
        return Candidate(result)
    }
    func execute(_ instruction:String,sequence:Bool) async throws ->ActionResult? {
        let nav=NavigationTarget(instruction)
        let raw=nav?.instruction ?? instruction
        let scope=VisibleRequest(raw)
        let goal=scope?.instruction ?? raw
        let q=QuickLabel.normalize(goal)
        var limit=CommandLimit(goal)
        let gesture=limit.budget==1 && !request.readOnly ? DesktopGesture(goal):nil
        live.preferNavigation=nav != nil || scope != nil
        live.requiredPID=nil
        if let scope {
            let pid=try await desk.expose(scope.app)
            try check()
            live.requiredPID=pid
            keyboard=Target.find(pid)
            desk.status="화면 확인 중"
        }else if limit.newChat && !request.readOnly && !q.contains("웹") &&
              !["com.openai.chat","com.openai.codex"].contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""),
              let app=ApplicationRequest("챗지피티 열어") {
            let pid=try await desk.expose(app)
            try check()
            live.requiredPID=pid;keyboard=Target.find(pid)
        }
        var trace=ProgressLog()
        var misses=0
        var last=ActionResult.unknown
        var unresolved=false
        while !limit.complete {
            try check()
            if misses>=3 {
                if unresolved {return .unknown}
                let name=QuickLabel(goal)?.name
                throw Failure.message(name.map{"‘"+$0+"’ 위치를 확인하지 못했어요."} ?? "화면에서 다음 단계를 확인하지 못했어요.")
            }
            if misses>0 {
                desk.retryCount+=1;trace.alternatives+=1
                desk.status="다른 방법 찾는 중"
                try await Task.sleep(for:.milliseconds(75))
            }
            let started=try await live.frame()
            let t=CACurrentMediaTime()
            guard let found=try await locate(goal,frame:started,trace:trace,budget:limit,gesture:gesture,retry:misses) else{
                try check()
                if misses==0,let scope,NSWorkspace.shared.frontmostApplication?.bundleIdentifier != scope.app.bundle {
                    live.requiredPID=try await desk.expose(scope.app)
                }
                misses+=1;continue
            }
            try check()
            // A target that was looked at again just now is judged from that look.
            let frame=found.seen ?? started
            var s=found.step
            if s.action=="double" && !limit.doubleAllowed{s.action="click"}
            if limit.newChat && limit.clickOnly && s.action=="right"{s.action="click"}
            if !valid(s) || s.action=="transcript" || (s.x==0 && s.y==0 && ["click","right","double","drag"].contains(s.action)) || trace.repeated(s) {
                misses+=1;continue
            }
            if let x=s.x,let y=s.y,let current=live.frames.current(),
               found.system.map({frame.changed(current,within:$0.rect,of:bounds)}) ?? frame.changed(current,x:x,y:y) {
                misses+=1;continue
            }
            desk.timing=String(format:"화면 확인 %.2f초",CACurrentMediaTime()-t)
            if s.action=="ask" || s.action=="done" || Ink(rawValue:s.action) != nil {
                if !request.readOnly && (sequence || limit.clickOnly || unresolved) {
                    if s.note=="직접 인증한 뒤 계속을 눌러 주세요." {desk.result(s.note,hold:true);return nil}
                    misses+=1;continue
                }
                if !request.readOnly && s.action=="done" && trace.attempted==0 {return .unknown}
                var shape:Stroke?
                if let ink=Ink(rawValue:s.action),let p=point(s.x,s.y){
                    shape=Stroke(tool:ink,from:p,to:ink == .point ? p : (point(s.x2,s.y2) ?? p))
                }
                if s.action=="done" && trace.attempted>0 {return last}
                desk.context=String((goal+" → "+s.note).prefix(580))
                desk.lastContext=CACurrentMediaTime()
                desk.result(s.note,shape:shape,hold:s.action=="ask")
                return nil
            }
            guard !request.readOnly else{throw Failure.message("표시할 위치를 찾지 못했어요.")}
            if sequence && s.action != "click" {misses+=1;continue}
            guard desk.monitorOK,AXIsProcessTrusted() else{throw Failure.message("손쉬운 사용에서 Relay를 허용한 뒤 다시 열어 주세요.")}
            var nextLimit=limit
            guard nextLimit.take(s) else{misses+=1;continue}
            desk.clear()
            desk.status="동작 확인 중"
            guard let receipt=try await dispatch(s,found:found,frame:frame,modifier:gesture?.modifier ?? "",goal:goal) else{misses+=1;continue}
            try check()
            limit=nextLimit
            last=receipt
            desk.record(receipt)
            trace.record(s,changed:receipt.observed)
            if !receipt.observed {unresolved=true}
            misses=0
            if limit.complete || gesture != nil {return unresolved ? .unknown:receipt}
            desk.status=receipt.observed ? "다음 단계 확인 중":"다른 방법 찾는 중"
        }
        return unresolved ? .unknown:last
    }

    func dispatch(_ step:Step,found:Candidate,frame:ViewFrame,modifier:String,goal:String) async throws ->ActionResult? {
        try check()
        let p=point(step.x,step.y)
        if let p,live.requiredPID==nil,["click","right"].contains(step.action),
           let control=found.system ?? DesktopControl.at(p),
           ["AXDockItem","AXMenuItem","AXMenuBarItem","AXDesktopIcon"].contains(control.role) {
            movePointer(p)
            try await Task.sleep(for:.milliseconds(55))
            try check()
            guard let baseline=live.frames.current(),!frame.changed(baseline,within:control.rect,of:bounds) else{return nil}
            try control.press(at:p,right:step.action=="right")
            pointer.pulse(p)
            return try await live.observe(step,from:baseline,probe:nil,dock:control)
        }
        guard found.system==nil else{return nil}
        if step.action=="key",let name=step.text,let media=mediaKeys[name] {
            try check()
            for _ in 0..<(name.hasPrefix("volume") ? 2:1){postMedia(media)}
            return .sent
        }
        let destination=["type","key"].contains(step.action) ? keyboard:p.flatMap{Target.find(nil,at:$0)}
        guard let target=destination,live.requiredPID.map({$0==target.pid}) ?? true else{return nil}
        if let bound=found.window, bound.window != target.window || bound.frame != target.frame {return nil}
        if let p,let anchor=found.anchor {
            let flags=DesktopControl.interaction(at:p)
            if flags.blocked || (flags.field && !anchor.wantsField) {return nil}
        }
        let probe=step.action=="click" && modifier.isEmpty ? p.flatMap{ClickProbe.at($0,pid:target.pid)}:nil
        let census=["click","right","double"].contains(step.action) ? WindowCensus(target.pid):nil
        try check()
        let baseline=live.frames.current() ?? frame
        try await desk.perform(step,target:target,live:live,frame:frame,modifier:modifier)
        try check()
        if ["click","double","right"].contains(step.action){keyboard=target}
        if step.action=="hover" {return .pointed}
        let result=try await live.observe(step,from:baseline,probe:probe,target:target,census:census)
        guard result == .unknown,let probe,probe.role=="AXRow",!probe.before,
              let p,let anchor=found.anchor,modifier.isEmpty else{return result}
        // A missed row selection is recoverable without replaying the click.
        // Re-read the visible label from the same window before selecting it.
        try check()
        desk.status="선택 상태 다시 확인 중"
        guard let pos=try await live.zoomed(anchor,goal:goal,window:target),
              let checked=point(Int(pos.x.rounded()),Int(pos.y.rounded())),
              hypot(checked.x-p.x,checked.y-p.y)<18 else{return .unknown}
        try check()
        if let now=probe.readResult(){return now}
        let fresh=try await live.frame()
        guard probe.selectIfUnchanged(at:p,in:target) else{return .unknown}
        desk.retryCount+=1
        return try await live.observe(step,from:fresh,probe:probe,target:target)
    }
}

extension LiveWindow {
    // Dispatch and observation are separate. A ripple, a different app's
    // animation, or a mouse-up without a lasting effect is not a receipt.
    func observe(_ step:Step,from base:ViewFrame,probe:ClickProbe?,dock:DesktopControl?=nil,target:Target?=nil,census:WindowCensus?=nil) async throws -> ActionResult {
        let start=CACurrentMediaTime()
        let appID=dock.flatMap { hit in step.action=="click" ? hit.url.flatMap { Bundle(url:$0)?.bundleIdentifier }:nil }
        var changedAt:Double?
        for delay in [45,65,85,105,140,185,230] {
            try await Task.sleep(for:.milliseconds(delay))
            try Task.checkCancellation()
            if let appID {
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier==appID,
                   let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier, Target.find(pid) != nil {return .opened}
                continue
            }
            if let probe,let result=probe.readResult() {return result}
            if let census,let result=census.result() {return result}
            if probe?.requiresState==true {continue}
            guard let next=frames.current(),next.stamp>start else{continue}
            if let target,let p=point(step.x,step.y),Target.find(nil,at:p)?.window != target.window {
                if let now=Target.find(nil,at:p),now.pid==target.pid,now.window != target.window,
                   next.stamp-start>0.07 {return .screen}
                if step.action != "drag" {continue}
            }
            // ScreenCaptureKit need not send another frame for a static result.
            // Check the most recent sample twice after the transient press ends.
            let local=base.changed(next,x:step.x,y:step.y) || (step.action=="drag" && base.changed(next,x:step.x2,y:step.y2))
            if local && next.stamp-start>0.055 {
                if let changedAt,CACurrentMediaTime()-changedAt>0.115 {return .screen}
                if changedAt==nil{changedAt=CACurrentMediaTime()}
            }else{changedAt=nil}
        }
        return .unknown
    }
}

enum ActionResult:Equatable {
    case pointed,selected,already,expanded,toggled,focused,opened,menu,window,screen,sent,unknown
    var observed:Bool {self != .unknown}
    var text:String {
        switch self {
        case .pointed:return "커서 이동"
        case .selected:return "선택 확인"
        case .already:return "이미 선택됨"
        case .expanded:return "펼침 상태 변경 확인"
        case .toggled:return "상태 변경 확인"
        case .focused:return "입력 위치 확인"
        case .opened:return "앱 열림 확인"
        case .menu:return "메뉴 열림 확인"
        case .window:return "새 창 확인"
        case .screen:return "화면 변경 확인"
        case .sent:return "미디어 키 보냄"
        case .unknown:return "결과 미확인"
        }
    }
}

// Only the element at the visual coordinate and its own ancestors qualify.
// A matching title elsewhere in the accessibility tree cannot verify input.
struct ClickProbe {
    let element:AXUIElement,role:String,attribute:String
    let before:Bool
    let marker:String
    var requiresState:Bool {attribute != "AXFocused"}
    static func identity(_ e:AXUIElement)->String {
        ["AXIdentifier","AXTitle","AXDescription"].compactMap{DesktopControl.read(e,$0) as? String}.joined(separator:"|")
    }
    static func at(_ p:CGPoint,pid:pid_t) ->Self? {
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.09)
        var current:AXUIElement?
        guard AXUIElementCopyElementAtPosition(app,Float(p.x),Float(p.y),&current) == .success else{return nil}
        for _ in 0..<7 {
            guard let e=current else{break}
            AXUIElementSetMessagingTimeout(e,0.08)
            var owner:pid_t=0
            guard AXUIElementGetPid(e,&owner) == .success,owner==pid,
                  let role=DesktopControl.read(e,"AXRole") as? String else{break}
            if ["AXWindow","AXApplication","AXWebArea","AXScrollArea","AXTable","AXOutline"].contains(role) {break}
            var keys=[String]()
            switch role {
            case "AXRow","AXTab","AXListItem","AXOutlineRow":keys=["AXSelected"]
            case "AXCheckBox","AXSwitch","AXRadioButton","AXToggle":keys=["AXValue","AXSelected"]
            case "AXTextField","AXTextArea","AXSearchField":keys=["AXFocused"]
            case "AXButton","AXDisclosureTriangle","AXPopUpButton","AXMenuButton":keys=["AXExpanded"]
            default:break
            }
            for k in keys {
                if let v=DesktopControl.read(e,k) as? NSNumber {
                    return Self(element:e,role:role,attribute:k,before:v.boolValue,marker:identity(e))
                }
            }
            if !keys.isEmpty && role != "AXRow" {break}
            guard let parent=DesktopControl.read(e,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID() else{break}
            current=(parent as! AXUIElement)
        }
        return nil
    }
    func readResult()->ActionResult? {
        guard DesktopControl.read(element,"AXRole") as? String==role,
              let v=DesktopControl.read(element,attribute) as? NSNumber else{return nil}
        switch attribute {
        case "AXSelected":
            guard v.boolValue,Self.identity(element)==marker else{return nil}
            return before ? .already:.selected
        case "AXValue":return v.boolValue != before ? .toggled:nil
        case "AXExpanded":return v.boolValue != before ? .expanded:nil
        case "AXFocused":return v.boolValue && !before ? .focused:nil
        default:return nil
        }
    }
    // A second route is only permitted for a single-selection navigation row.
    // Never replay an arbitrary button, send, toggle, purchase or double-click.
    func selectIfUnchanged(at p:CGPoint,in target:Target)->Bool {
        guard role=="AXRow",attribute=="AXSelected",!before,
              Target.find(nil,at:p)?.window==target.window,
              let fresh=Self.at(p,pid:target.pid),CFEqual(element,fresh.element),
              fresh.marker==marker,!fresh.before,fresh.attribute==attribute,
              DesktopControl.read(element,"AXEnabled") as? Bool != false,
              let parent=DesktopControl.read(element,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID() else{return false}
        let list=parent as! AXUIElement
        guard DesktopControl.read(list,"AXRole") as? String=="AXOutline",
              let rows=DesktopControl.read(list,"AXSelectedRows") as? [AXUIElement],rows.count<=1,
              !rows.contains(where:{CFEqual($0,element)}) else{return false}
        var settable=DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(list,"AXSelectedRows" as CFString,&settable) == .success,settable.boolValue else{return false}
        return AXUIElementSetAttributeValue(list,"AXSelectedRows" as CFString,[element] as CFArray) == .success
    }
}


// A menu or a new window that belongs to the clicked app is a result in
// itself. It is read from the window server, not inferred from moving pixels.
struct WindowCensus {
    let pid:pid_t
    let before:Set<CGWindowID>
    static func list(_ pid:pid_t)->[(id:CGWindowID,layer:Int)] {
        let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        return rows.compactMap{row in
            guard row[kCGWindowOwnerPID as String] as? pid_t==pid,
                  let id=row[kCGWindowNumber as String] as? CGWindowID,
                  let layer=row[kCGWindowLayer as String] as? Int,
                  let raw=row[kCGWindowBounds as String] as? NSDictionary,
                  let rect=CGRect(dictionaryRepresentation:raw),rect.width>=40,rect.height>=18,
                  (row[kCGWindowAlpha as String] as? Double ?? 1)>0 else{return nil}
            return (id,layer)
        }
    }
    init(_ pid:pid_t){self.pid=pid;before=Set(Self.list(pid).map{$0.id})}
    func result()->ActionResult? {
        let fresh=Self.list(pid).filter{!before.contains($0.id)}
        if fresh.contains(where:{$0.layer==Int(CGWindowLevelForKey(.popUpMenuWindow))}) {return .menu}
        if fresh.contains(where:{[0,3,8].contains($0.layer)}) {return .window}
        return nil
    }
}

// The display is read continuously, not on request. The stream says which
// parts changed; only those parts are captured at native scale and read again.
// A request therefore starts from text that is already current, and waits only
// for the pieces that are still moving.
nonisolated final class ScreenIndex:@unchecked Sendable {
    struct View:@unchecked Sendable {
        let image:CGImage
        let rows:[QuickLabel.Row]
    }
    private struct Tile {
        let area:CGRect
        var rows=[QuickLabel.Row]()
        var mark:[UInt8]?
        var last:[UInt8]?
        var quiet=0
        var readAt = -100.0
        var urgent=false
    }
    private let lock=NSLock()
    private var tiles=[Tile]()
    private var image:CGImage?
    private var demand = -100.0
    private var reads=0
    private var worker:Task<Void,Never>?
    private let frames:LiveFrames
    private let filter:SCContentFilter
    let pixels:CGSize
    init(frames:LiveFrames,filter:SCContentFilter,pixels:CGSize) {
        self.frames=frames;self.filter=filter;self.pixels=pixels
        let w=pixels.width,h=pixels.height
        let cols=max(1,Int(ceil(w/640))),rows=max(1,Int(ceil(h/520)))
        let whole=CGRect(x:0,y:0,width:w,height:h)
        for row in 0..<rows {
            for col in 0..<cols {
                let core=CGRect(x:w*CGFloat(col)/CGFloat(cols),y:h*CGFloat(row)/CGFloat(rows),width:w/CGFloat(cols),height:h/CGFloat(rows))
                tiles.append(Tile(area:core.insetBy(dx:-72,dy:-36).intersection(whole).integral))
            }
        }
    }
    func start() {
        guard worker==nil else{return}
        worker=Task.detached(priority:.userInitiated){[self] in await run()}
    }
    func stop() {worker?.cancel();worker=nil}
    func touch() {lock.withLock{demand=CACurrentMediaTime()}}
    func health()->(tiles:Int,current:Int,reads:Int) {
        guard let f=frames.current() else{return lock.withLock{(tiles.count,0,reads)}}
        return lock.withLock{(tiles.count,tiles.filter{t in t.mark.map{!differs($0,signature(f,t.area))} ?? false}.count,reads)}
    }
    // A row that failed the last look is read again before it is offered.
    func forget(_ box:CGRect) {
        lock.withLock{for i in tiles.indices where tiles[i].area.intersects(box){tiles[i].mark=nil;tiles[i].readAt = -100}}
    }
    private func signature(_ f:ViewFrame,_ r:CGRect)->[UInt8] {
        let sx=CGFloat(f.image.width)/pixels.width,sy=CGFloat(f.image.height)/pixels.height
        let x0=max(0,Int(r.minX*sx)),x1=min(f.image.width,Int(r.maxX*sx))
        let y0=max(0,Int(r.minY*sy)),y1=min(f.image.height,Int(r.maxY*sy))
        var out=[UInt8]()
        guard x1>x0,y1>y0,f.bytes.count>=f.rowBytes*f.image.height else{return out}
        out.reserveCapacity(((x1-x0)/3+1)*((y1-y0)/3+1))
        f.bytes.withUnsafeBytes{raw in
            let p=raw.bindMemory(to:UInt8.self)
            var y=y0
            while y<y1 {
                var i=y*f.rowBytes+x0*4
                let end=y*f.rowBytes+x1*4
                while i<end {
                    let blue=Int(p[i]),green=Int(p[i+1]),red=Int(p[i+2])
                    let light:Int=(blue+2*green+red)/4
                    out.append(UInt8(light));i+=12
                }
                y+=3
            }
        }
        return out
    }
    private func differs(_ a:[UInt8],_ b:[UInt8])->Bool {
        guard a.count==b.count,!a.isEmpty else{return true}
        var n=0
        for i in a.indices where abs(Int(a[i])-Int(b[i]))>18 {n+=1;if n>=2{return true}}
        return false
    }
    // One pass over the newest stream frame: which pieces need reading now.
    private func plan(_ f:ViewFrame,sweep:inout Double)->(batch:[Int],before:[Int:[UInt8]]) {
        let now=CACurrentMediaTime()
        var batch=[Int](),before=[Int:[UInt8]]()
        var changed:(i:Int,age:Double)?,oldest:(i:Int,age:Double)?
        lock.withLock{
            let warm=now-demand<90
            for i in tiles.indices {
                let sig=signature(f,tiles[i].area)
                tiles[i].quiet=(tiles[i].last.map{!differs($0,sig)} ?? false) ? tiles[i].quiet+1:0
                tiles[i].last=sig
                before[i]=sig
                let current=tiles[i].mark.map{!differs($0,sig)} ?? false
                let age=now-tiles[i].readAt
                if current {
                    tiles[i].urgent=false
                    if warm && age>10 && age>(oldest?.age ?? 0) {oldest=(i,age)}
                }else if tiles[i].urgent {batch.append(i)}
                else if tiles[i].quiet>=1 && age>(warm ? 0.3:1.5) && age>(changed?.age ?? 0) {changed=(i,age)}
            }
        }
        if batch.isEmpty,let changed {batch=[changed.i]}
        if batch.isEmpty,let oldest,now-sweep>1 {batch=[oldest.i];sweep=now}
        return (batch,before)
    }
    private func store(_ i:Int,rows:[QuickLabel.Row],shot:CGImage,was:[UInt8]?,after:[UInt8]?) {
        lock.withLock{
            tiles[i].rows=rows;tiles[i].readAt=CACurrentMediaTime();tiles[i].urgent=false
            // Text that moved while it was being read is kept for this
            // request only and is read again on the next pass.
            if let after,let was,!differs(was,after) {tiles[i].mark=after}else{tiles[i].mark=nil}
            image=shot;reads+=1
        }
    }
    private func run() async {
        let cfg=SCStreamConfiguration()
        cfg.width=Int(pixels.width);cfg.height=Int(pixels.height);cfg.showsCursor=false
        var sweep = -100.0
        while !Task.isCancelled {
            guard let f=frames.current() else{try? await Task.sleep(for:.milliseconds(120));continue}
            let (batch,before)=plan(f,sweep:&sweep)
            guard !batch.isEmpty else{try? await Task.sleep(for:.milliseconds(45));continue}
            guard let shot=try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg) else{
                try? await Task.sleep(for:.milliseconds(250));continue
            }
            for i in batch {
                if Task.isCancelled {return}
                let area=lock.withLock{tiles[i].area}
                let rows=QuickLabel.read(shot,in:area)
                store(i,rows:rows,shot:shot,was:before[i],after:frames.current().map{signature($0,area)})
            }
        }
    }
    // Every part of the display must either match the newest stream frame or
    // have been read after this call began. Parts that keep moving are read once.
    private func collect(_ f:ViewFrame,asked:Double,zone:CGRect?)->View? {
        lock.withLock{
            var pending=false
            let wanted=tiles.indices.filter{i in zone.map{tiles[i].area.intersects($0)} ?? true}
            for i in wanted {
                let current=tiles[i].mark.map{!differs($0,signature(f,tiles[i].area))} ?? false
                if current || tiles[i].readAt>=asked {continue}
                tiles[i].urgent=true;pending=true
            }
            guard !pending,let image else{return nil}
            var merged=[QuickLabel.Row]()
            for i in wanted {
                for line in tiles[i].rows {
                    if let k=merged.firstIndex(where:{$0.box.intersection(line.box).width>min($0.box.width,line.box.width)*0.7 && abs($0.box.midY-line.box.midY)<min($0.box.height,line.box.height)*0.5}) {
                        if line.box.width>merged[k].box.width+6 || (abs(line.box.width-merged[k].box.width)<7 && line.confidence>merged[k].confidence) {merged[k]=line}
                    }else{merged.append(line)}
                }
            }
            return View(image:image,rows:merged)
        }
    }
    func view(within limit:Double,covering zone:CGRect?=nil) async -> View? {
        let asked=CACurrentMediaTime()
        touch()
        while CACurrentMediaTime()-asked<limit {
            if Task.isCancelled {return nil}
            if let f=frames.current(),let seen=collect(f,asked:asked,zone:zone) {return seen}
            try? await Task.sleep(for:.milliseconds(12))
        }
        return nil
    }
}
