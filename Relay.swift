import SwiftUI
@preconcurrency import Vision
import ImageIO
@preconcurrency import AVFAudio
import ScreenCaptureKit
@preconcurrency import AVFoundation

struct Step: Codable {
    var action:String, note:String
    var x:Int?, y:Int?, x2:Int?, y2:Int?, steps:Int?, text:String?
    var version:Int?
    enum CodingKeys:String,CodingKey {
        case action,note,x,y,x2,y2,steps,text
        case version="protocol"
    }
    var description:String {
        [action, x.map{String($0)}, y.map{String($0)}, x2.map{String($0)}, y2.map{String($0)}, steps.map{String($0)}, text].compactMap{$0}.joined(separator:"  ")
    }
}
final class Panel:NSPanel {
    private var editing=false
    override var canBecomeKey:Bool {editing}
    override var canBecomeMain:Bool {false}
    weak var commandField:CommandField?
    func beginTyping(_ field:CommandField){
        guard field.window === self,isVisible else{return}
        editing=true
        makeKey()
        makeFirstResponder(field)
    }
    func releaseKeyboard(){
        guard editing else{return}
        makeFirstResponder(nil)
        if isKeyWindow {resignKey()}
        editing=false
    }
    override func resignKey(){
        super.resignKey()
        editing=false
    }
    override func sendEvent(_ event:NSEvent){
        if editing && [.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type),
           let field=commandField,!field.bounds.contains(field.convert(event.locationInWindow,from:nil)){
            releaseKeyboard()
        }
        super.sendEvent(event)
    }
}
final class CommandField:NSTextField,NSTextFieldDelegate {
    weak var desk:Desk?
    override var intrinsicContentSize:NSSize{NSSize(width:NSView.noIntrinsicMetric,height:super.intrinsicContentSize.height)}
    override var acceptsFirstResponder:Bool{window?.canBecomeKey==true}
    override var needsPanelToBecomeKey:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func mouseDown(with event:NSEvent){
        (window as? Panel)?.beginTyping(self)
        super.mouseDown(with:event)
    }
    override func setAccessibilityValue(_ value:Any?){
        guard let value=value as? String,isEditable,isEnabled,currentEditor()==nil else{
            super.setAccessibilityValue(value)
            return
        }
        stringValue=value
        desk?.input=value
    }
    func controlTextDidChange(_ notification:Notification){desk?.input=stringValue}
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool{
        if selector == #selector(NSResponder.insertNewline(_:)){
            desk?.input=stringValue
            desk?.start()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)){
            (window as? Panel)?.releaseKeyboard()
            return true
        }
        return false
    }
}
struct CommandInput:NSViewRepresentable {
    let desk:Desk
    let hint:String
    func makeNSView(context:Context)->CommandField {
        let field=CommandField()
        field.isBordered=false;field.drawsBackground=false;field.focusRingType = .none
        field.font = .systemFont(ofSize:15);field.usesSingleLineMode=true
        field.cell?.isScrollable=true
        field.delegate=field;field.desk=desk
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        relayPanel.commandField=field
        return field
    }
    func updateNSView(_ field:CommandField,context:Context){
        if field.placeholderString != hint {field.placeholderString=hint}
        if field.stringValue != desk.input && field.currentEditor()==nil{field.stringValue=desk.input}
    }
}
let relayPanel=Panel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
let overlay=NSWindow(contentRect:.zero,styleMask:.borderless,backing:.buffered,defer:false)
let bounds=CGDisplayBounds(CGMainDisplayID())
func point(_ x:Int?,_ y:Int?) -> CGPoint? {
    guard let x,let y,(0...1000).contains(x),(0...1000).contains(y) else{return nil}
    return CGPoint(x:CGFloat(x)*(bounds.width-1)/1000,y:CGFloat(y)*(bounds.height-1)/1000)
}
let keys:[String:CGKeyCode]=["enter":36,"tab":48,"esc":53,"space":49,"backspace":51,"left":123,"right":124,"up":126,"down":125,"copy":8,"paste":9,"select_all":0,"undo":6,"find":3,"location":37,
    "redo":6,"cut":7,"save":1,"new_tab":17,"next_tab":48,"prev_tab":48,"back":33,"forward":30,"reload":15,
    "zoom_in":24,"zoom_out":27,"zoom_reset":29,"page_up":116,"page_down":121,"top":126,"bottom":125,
    "shift_tab":48,"select_left":123,"select_right":124,"select_up":126,"select_down":125,"home":115,"end":119,
    "play_pause":0,"next_track":0,"prev_track":0,"volume_up":0,"volume_down":0,"mute":0]
/// Keys that belong to the system rather than to a window.
let mediaKeys:[String:Int32]=["play_pause":16,"next_track":17,"prev_track":18,"volume_up":0,"volume_down":1,"mute":7]
func postMedia(_ key:Int32){
    for down in [true,false]{
        let state:Int32=down ? 0xa:0xb
        NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:NSEvent.ModifierFlags(rawValue:UInt(state)<<8),timestamp:0,
                           windowNumber:0,context:nil,subtype:8,data1:Int((key<<16)|(state<<8)),data2:-1)?.cgEvent?.post(tap:.cghidEventTap)
    }
}
func valid(_ s:Step)->Bool {
    switch s.action {
    case "type":return s.text.map{!$0.isEmpty && $0.utf16.count<=500 && $0.rangeOfCharacter(from:.controlCharacters)==nil} ?? false
    case "key":return keys[s.text ?? ""] != nil
    case "scroll","hscroll":guard let n=s.steps,(-8...8).contains(n),n != 0 else{return false}
    case "drag","box","circle","arrow":guard point(s.x2,s.y2) != nil else{return false}
    case "click","double","right","point","middle","hover","hold":break
    case "done","ask","transcript":return true
    default:return false
    }
    return point(s.x,s.y) != nil
}
final class PointerLayer:NSView {
    var spot:CGPoint? { didSet{needsDisplay=true} }
    var waves=[(CGPoint,Double)]()
    var ticker:Task<Void,Never>?
    override var isFlipped:Bool{true}
    func pulse(_ p:CGPoint){
        waves.append((p,CACurrentMediaTime()))
        if ticker != nil{return}
        ticker=Task{
            while !waves.isEmpty && !Task.isCancelled{
                waves.removeAll{CACurrentMediaTime()-$0.1>0.47}
                needsDisplay=true
                try? await Task.sleep(for:.milliseconds(16))
            }
            ticker=nil
        }
    }
    override func draw(_ dirty:NSRect){
        let ink=NSColor(white:0.035,alpha:1)
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow();shadow.shadowBlurRadius=2.6;shadow.shadowColor=NSColor.black.withAlphaComponent(0.32);shadow.shadowOffset=NSSize(width:0,height:-1.2);shadow.set()
        var scale=1.0
        for (p,t) in waves {
            let a=min(1,max(0,(CACurrentMediaTime()-t)/0.47))
            let r=4+22*(1-pow(1-a,3))
            let ring=NSBezierPath(ovalIn:NSRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
            ink.withAlphaComponent(0.115*(1-a)).setFill();ring.fill()
            NSColor.white.withAlphaComponent(0.75*(1-a)).setStroke();ring.lineWidth=2.3*(1-a);ring.stroke()
            ink.withAlphaComponent(0.46*(1-a)).setStroke();ring.lineWidth=1.0;ring.stroke()
            if a<0.48 {scale=1-0.19*sin(.pi*a/0.48)}
        }
        if let p=spot{
            scale *= 0.85
            func q(_ x:CGFloat,_ y:CGFloat)->CGPoint{CGPoint(x:p.x+x*scale,y:p.y+y*scale)}
            let arrow=NSBezierPath()
            arrow.move(to:q(0.7,0.7))
            arrow.curve(to:q(4.5,0.4),controlPoint1:q(1.4,-0.1),controlPoint2:q(2.9,-0.2))
            arrow.line(to:q(15.9,4.6))
            arrow.curve(to:q(15.7,10),controlPoint1:q(19.5,5.9),controlPoint2:q(19.1,9))
            arrow.curve(to:q(10,15.7),controlPoint1:q(11.7,11.2),controlPoint2:q(11.1,11.9))
            arrow.curve(to:q(4.6,15.9),controlPoint1:q(9,19.1),controlPoint2:q(5.9,19.5))
            arrow.line(to:q(0.4,4.5))
            arrow.curve(to:q(0.7,0.7),controlPoint1:q(-0.2,2.9),controlPoint2:q(-0.1,1.4))
            arrow.close();arrow.lineJoinStyle = .round;arrow.lineWidth=2.5*0.85
            NSColor.white.setStroke();arrow.stroke()
            ink.setFill();arrow.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
let pointerWindow=NSWindow(contentRect:.zero,styleMask:.borderless,backing:.buffered,defer:false)
let pointer=PointerLayer(frame:bounds)
func movePointer(_ p:CGPoint){
    pointer.spot=p
    if !pointerWindow.isVisible{pointerWindow.orderFrontRegardless()}
}
func hidePointer(){
    pointerWindow.orderOut(nil);pointer.spot=nil;pointer.waves.removeAll()
}
// CoreGraphics' per-window location setter is optional and not public API.
// Never substitute a system-wide mouse event on unsupported systems.
typealias WindowPointSetter = @convention(c)(CGEvent,CGPoint)->Void
let setWindowPoint:WindowPointSetter? = dlsym(UnsafeMutableRawPointer(bitPattern:-2),"CGEventSetWindowLocation").map{unsafeBitCast($0,to:WindowPointSetter.self)}
struct DesktopControl {
    let element:AXUIElement
    let rect:CGRect
    let role:String
    let name:String
    let url:URL?
    var center:CGPoint{CGPoint(x:rect.midX,y:rect.midY)}
    static func read(_ e:AXUIElement,_ key:String)->CFTypeRef?{
        var out:CFTypeRef?
        AXUIElementCopyAttributeValue(e,key as CFString,&out)
        return out
    }
    init?(_ element:AXUIElement){
        var pid:pid_t=0
        guard AXUIElementGetPid(element,&pid) == .success,pid>1,pid != getpid(),
              let role=Self.read(element,"AXRole") as? String,
              let xy=Self.read(element,"AXPosition"),let size=Self.read(element,"AXSize"),
              CFGetTypeID(xy)==AXValueGetTypeID(),CFGetTypeID(size)==AXValueGetTypeID() else{return nil}
        var pt=CGPoint.zero,dim=CGSize.zero
        guard AXValueGetValue(xy as! AXValue,.cgPoint,&pt),AXValueGetValue(size as! AXValue,.cgSize,&dim),dim.width>0,dim.height>0 else{return nil}
        self.element=element;self.role=role;rect=CGRect(origin:pt,size:dim)
        name=Self.read(element,"AXTitle") as? String ?? Self.read(element,"AXDescription") as? String ?? ""
        url=Self.read(element,"AXURL") as? URL
    }
    static func at(_ point:CGPoint)->Self?{
        var item:AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&item) == .success,let item,let hit=Self(item),hit.rect.contains(point) else{return nil}
        return hit
    }
    struct Interaction {
        var pressable=false,field=false,blocked=false,menuBar=false
    }
    static func interaction(at p:CGPoint)->Interaction{
        var result=Interaction()
        var item:AXUIElement?
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        guard AXUIElementCopyElementAtPosition(system,Float(p.x),Float(p.y),&item) == .success else{return result}
        for _ in 0..<5{
            guard let element=item else{break}
            AXUIElementSetMessagingTimeout(element,0.10)
            let role=read(element,"AXRole") as? String ?? ""
            if ["AXScrollArea","AXWebArea","AXWindow","AXApplication"].contains(role){break}
            if ["AXTextArea","AXTextField","AXSearchField","AXComboBox"].contains(role){
                result.field=true;break
            }
            if role=="AXMenuBarItem"{result.menuBar=true}
            if role=="AXRow",let parent=read(element,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID(),
               read(parent as! AXUIElement,"AXRole") as? String=="AXOutline" {
                result.blocked=read(element,"AXEnabled") as? Bool==false
                result.pressable = !result.blocked
                break
            }
            if ["AXButton","AXPopUpButton","AXMenuButton","AXMenuBarItem","AXMenuItem","AXCheckBox","AXLink","AXRadioButton","AXDisclosureTriangle","AXTab","AXDockItem","AXSwitch"].contains(role){
                result.blocked=read(element,"AXEnabled") as? Bool == false
                result.pressable = !result.blocked
                break
            }
            if role=="AXImage" {result.blocked=true}
            guard let parent=read(element,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID() else{break}
            item=(parent as! AXUIElement)
        }
        if result.pressable{result.blocked=false}
        return result
    }
    static func menu(_ name:String)->Self?{
        guard let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let bar=read(AXUIElementCreateApplication(pid),"AXMenuBar") else{return nil}
        for e in read(bar as! AXUIElement,"AXChildren") as? [AXUIElement] ?? []{
            if let hit=Self(e),QuickLabel.normalize(hit.name)==name,let visible=at(hit.center),visible.role=="AXMenuBarItem",visible.name==hit.name{return visible}
        }
        return nil
    }
    static func dockItems()->[Self]{
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else{return []}
        let root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.2)
        var list=[Self]()
        for g in read(root,"AXChildren") as? [AXUIElement] ?? [] {
            for item in read(g,"AXChildren") as? [AXUIElement] ?? [] {
                if let candidate=Self(item),candidate.role=="AXDockItem",bounds.contains(candidate.center){list.append(candidate)}
            }
        }
        return list
    }
    func press(at p:CGPoint,right:Bool=false)throws{
        guard let now=Self.at(p),CFEqual(element,now.element),now.role==role,now.name==name else{throw Failure.message("화면의 항목이 바뀌어 멈췄어요.")}
        let action=right ? kAXShowMenuAction:kAXPressAction
        guard AXUIElementPerformAction(now.element,action as CFString) == .success else{throw Failure.message("이 항목은 독립 클릭을 받지 않았어요.")}
    }
    static func pixels(_ img:CGImage)->[UInt8]{
        var buf=[UInt8](repeating:0,count:32*32*4)
        buf.withUnsafeMutableBytes{bytes in
            let ctx=CGContext(data:bytes.baseAddress,width:32,height:32,bitsPerComponent:8,bytesPerRow:128,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(img,in:CGRect(x:0,y:0,width:32,height:32))
        }
        return buf
    }
    static func visualScore(_ frame:CGImage,_ rect:CGRect,_ icon:CGImage)->Double{
        let ref=pixels(icon)
        let sx=CGFloat(frame.width)/bounds.width,sy=CGFloat(frame.height)/bounds.height
        var best=Double.greatestFiniteMagnitude
        let side=min(rect.width,rect.height)
        for delta in [-0.08,0.0,0.08] {
            for offset in [-0.15,-0.075,0.0,0.075,0.15] {
                let w=side*(1+delta)
                let area=CGRect(x:(rect.midX-w/2)*sx,y:(rect.midY-w/2+side*offset)*sy,width:w*sx,height:w*sy)
                guard let sample=frame.cropping(to:area) else{continue}
                let pix=pixels(sample)
                var diff=0,n=0
                for i in stride(from:0,to:ref.count,by:4) where ref[i+3]>245 {
                    for k in 0...2 {diff+=abs(Int(pix[i+k])-Int(ref[i+k]));n+=1}
                }
                if n>200 {best=min(best,Double(diff)/Double(n))}
            }
        }
        return best
    }
}

nonisolated func dockGoal(_ raw:String)->String?{
    let q=QuickLabel.normalize(raw).replacingOccurrences(of:"시스템세팅",with:"시스템설정")
    guard !q.contains("말고"),!q.contains("하지마"),!q.contains("누르지") else{return nil}
    let clean=q.replacingOccurrences(of:"^(?:그|지금|맨아래|하단|밑에있는|아래에있는|화면아래|화면하단|독바|도크|독|dock|의|에서|에있는|있는|좀)+",with:"",options:.regularExpression)
        .replacingOccurrences(of:"(?:앱|아이콘|버튼|을|를|좀|한번|딱|만|클릭|눌러|누르라고|누르라니까|눌러달라고|하라고|열어|켜|실행|해|봐|줘|주세요|줄래|줘요|위치|표시|어디야|어딨어|찾아|가리켜)+$",with:"",options:.regularExpression)
    if ["설정","시스템설정","시스템환경설정","systemsettings","settings","systempreferences","톱니바퀴","환경설정","세팅"].contains(clean){return "시스템설정"}
    guard q.contains("도크") || q.contains("독바") || q.contains("dock") || q.hasPrefix("독에") else{return nil}
    return ["크롬":"googlechrome","구글크롬":"googlechrome","사파리":"safari","파인더":"finder","챗지피티":"chatgpt"].first(where:{$0.key==clean})?.value ?? clean
}
struct Target {
    let pid:pid_t
    let window:CGWindowID
    let frame:CGRect
    // A full-display input-transparent overlay can precede the actual window in
    // the compositor's list. Only follow the OS's independent hit test. Never
    // click through a modal dialog, a locked screen or a different AX owner.
    private static func hitOwner(at p:CGPoint)->pid_t?{
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        var item:AXUIElement?,owner:pid_t=0
        guard AXUIElementCopyElementAtPosition(system,Float(p.x),Float(p.y),&item) == .success,
              let item,AXUIElementGetPid(item,&owner) == .success,owner>1,owner != getpid() else{return nil}
        return owner
    }
    static func find(_ pid:pid_t?,id:CGWindowID?=nil,at spot:CGPoint?=nil,dragSource:pid_t?=nil)->Target?{
        let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        var expected:pid_t?
        for row in rows {
            guard let owner=row[kCGWindowOwnerPID as String] as? pid_t,owner != getpid(),owner>1,
                  pid==nil || pid==owner,
                  let layer=row[kCGWindowLayer as String] as? Int,layer>=0,
                  let wid=row[kCGWindowNumber as String] as? CGWindowID,id==nil || wid==id,
                  let dict=row[kCGWindowBounds as String] as? NSDictionary,
                  let rect=CGRect(dictionaryRepresentation:dict),rect.width>1,rect.height>1,rect.intersects(bounds),
                  spot.map({rect.contains($0)}) ?? true, (row[kCGWindowAlpha as String] as? Double ?? 1)>0
                  else{continue}
            if layer != 0 {
                if layer==20 && rect.contains(bounds) && NSRunningApplication(processIdentifier:owner)?.bundleIdentifier=="com.apple.dock"{continue}
                if spot == nil && id == nil {continue}
                // AppKit inserts its own full-screen tracking window while a
                // drag is in flight. Verify the drop recipient separately by AX.
                if let spot,owner==dragSource,layer==Int(CGWindowLevelForKey(.draggingWindow)),rect.equalTo(bounds){
                    guard let hit=expected ?? hitOwner(at:spot) else{return nil}
                    expected=hit
                    continue
                }
                if layer>100 || rect.contains(bounds){
                    guard let spot,rect.equalTo(bounds),
                          NSRunningApplication(processIdentifier:owner)?.bundleIdentifier=="com.openai.sky.dive",
                          let underneath=expected ?? hitOwner(at:spot),underneath != owner else{return nil}
                    expected=underneath
                    continue
                }
            }
            if let expected,expected != owner{return nil}
            return Target(pid:owner,window:wid,frame:rect)
        }
        return nil
    }
    func check() throws {
        try Task.checkCancellation()
        guard let current=Self.find(pid,id:window),current.frame.equalTo(frame) else{throw Failure.message("대상 창이 이동하거나 닫혀 멈췄어요.")}
    }
    func ownsDragSession()->Bool{
        let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        return rows.contains{row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                row[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.draggingWindow)),
                let raw=row[kCGWindowBounds as String] as? NSDictionary,
                let rect=CGRect(dictionaryRepresentation:raw) else{return false}
            return rect.equalTo(bounds)
        }
    }
    func post(_ e:CGEvent?,at p:CGPoint?=nil){
        guard let e else{return}
        e.setIntegerValueField(.eventSourceUserData,value:738091)
        if let p{
            guard let setWindowPoint else{return}
            e.location=p
            setWindowPoint(e,CGPoint(x:p.x-frame.minX,y:p.y-frame.minY))
            e.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(window))
            e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,value:Int64(window))
        }
        e.postToPid(pid)
    }
    func mouse(_ kind:CGEventType,_ p:CGPoint,_ count:Int=1,flags:CGEventFlags=[])throws{
        let type:NSEvent.EventType
        switch kind {
        case .leftMouseDown:type = .leftMouseDown
        case .leftMouseUp:type = .leftMouseUp
        case .leftMouseDragged:type = .leftMouseDragged
        case .rightMouseDown:type = .rightMouseDown
        case .rightMouseUp:type = .rightMouseUp
        case .otherMouseDown:type = .otherMouseDown
        case .otherMouseUp:type = .otherMouseUp
        case .mouseMoved:type = .mouseMoved
        default:throw Failure.message("지원하지 않는 마우스 동작입니다.")
        }
        let event=NSEvent.mouseEvent(with:type,location:.init(x:p.x-frame.minX,y:frame.maxY-p.y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:Int(window),context:nil,eventNumber:1,clickCount:kind == .mouseMoved ? 0:count,pressure:type == .leftMouseUp || type == .mouseMoved ? 0:1)
        guard let e=event?.cgEvent,setWindowPoint != nil else{throw Failure.message("독립 마우스 이벤트를 만들지 못했어요.")}
        e.flags=flags
        if type == .otherMouseDown || type == .otherMouseUp{e.setIntegerValueField(.mouseEventButtonNumber,value:2)}
        post(e,at:p)
    }
    func wheel(at p:CGPoint,horizontal:Bool,delta:Int)throws{
        // A standalone CG scroll event has windowNumber 0 and AppKit silently
        // discards the wheel in an inactive app. Seed it with the target window.
        let local=CGPoint(x:p.x-frame.minX,y:frame.maxY-p.y)
        guard let e=NSEvent.mouseEvent(with:.mouseMoved,location:local,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:Int(window),context:nil,
            eventNumber:1,clickCount:0,pressure:0)?.cgEvent,setWindowPoint != nil else{
            throw Failure.message("스크롤할 창을 지정하지 못했어요.")
        }
        e.type = .scrollWheel;e.flags=[]
        e.setIntegerValueField(.scrollWheelEventIsContinuous,value:0)
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1,value:horizontal ? 0:Int64(delta))
        e.setIntegerValueField(.scrollWheelEventDeltaAxis2,value:horizontal ? Int64(delta):0)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1,value:horizontal ? 0:Double(delta))
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2,value:horizontal ? Double(delta):0)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1,value:horizontal ? 0:Int64(delta*10))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2,value:horizontal ? Int64(delta*10):0)
        guard NSEvent(cgEvent:e)?.windowNumber==Int(window) else{throw Failure.message("독립 스크롤을 지원하지 않는 창이에요.")}
        post(e,at:p)
    }
    func keyboard(_ step:Step)throws{
        if step.action=="key",let media=mediaKeys[step.text ?? ""]{postMedia(media);return}
        guard let str=step.text,Target.find(pid)?.window==window else{throw Failure.message("입력할 창이 바뀌었어요.")}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.15)
        if let value=DesktopControl.read(app,"AXFocusedUIElement"),CFGetTypeID(value)==AXUIElementGetTypeID(){
            let field=value as! AXUIElement
            if DesktopControl.read(field,"AXSubrole") as? String=="AXSecureTextField"{throw Failure.message("비밀번호는 직접 입력해 주세요.")}
            if let win=DesktopControl.read(field,"AXWindow"),CFGetTypeID(win)==AXUIElementGetTypeID(),let focused=DesktopControl(win as! AXUIElement), !focused.rect.equalTo(frame){
                throw Failure.message("해당 앱의 입력 대상이 바뀌었어요.")
            }
        }
        var flags:CGEventFlags=[]
        if ["copy","cut","paste","select_all","undo","find","location","save","new_tab","back","forward","reload","zoom_in","zoom_out","zoom_reset","top","bottom"].contains(str){flags = .maskCommand}
        if ["select_left","select_right","select_up","select_down","shift_tab"].contains(str){flags = .maskShift}
        if str=="redo"{flags=[.maskCommand,.maskShift]}
        if str=="next_tab"{flags = .maskControl}
        if str=="prev_tab"{flags=[.maskControl,.maskShift]}
        if step.action=="type"{flags=[]}
        let chunks:[String]
        if step.action=="type" {
            var list=[String](),part=""
            for ch in str {
                if part.utf16.count+String(ch).utf16.count>18 && !part.isEmpty {list.append(part);part=""}
                part.append(ch)
            }
            if !part.isEmpty{list.append(part)}
            chunks=list
        }else{chunks=[str]}
        for chunk in chunks {
            let code:CGKeyCode=step.action=="type" ? 0:(keys[str] ?? 0)
            guard let down=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:true),
                  let up=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:false) else{throw Failure.message("키보드 입력을 만들지 못했어요.")}
            for e in [down,up] {
                e.flags=flags
                if step.action=="type"{
                    let chars=Array(chunk.utf16);e.keyboardSetUnicodeString(stringLength:chars.count,unicodeString:chars)
                }
                post(e)
            }
        }
    }
}
// Balance every mouse-down with exactly one matching release. The old task's
// cleanup must never release a new task's gesture.
final class HeldPointer {
    let target:Target
    let source:CGPoint
    let flags:CGEventFlags
    let drag:Bool
    let up:CGEventType
    let count:Int
    private(set) var active=false
    init(_ target:Target,_ p:CGPoint,flags:CGEventFlags,drag:Bool=false,down:CGEventType = .leftMouseDown,up:CGEventType = .leftMouseUp,count:Int=1)throws{
        self.target=target;source=p;self.flags=flags;self.drag=drag;self.up=up;self.count=count
        try target.mouse(down,p,count,flags:flags)
        active=true
    }
    func release(at p:CGPoint)throws{
        guard active else{return}
        active=false
        try target.mouse(up,p,count,flags:flags)
    }
    func cancel(){
        guard active else{return}
        if drag && target.ownsDragSession(){
            for down in [true,false]{
                let event=CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down)
                event?.flags=[]
                target.post(event)
            }
        }
        try? release(at:source)
    }
}
enum Destination:String,CaseIterable {
    case demo,local,mini
    var title:String {switch self{case .demo:return "데모";case .local:return "이 Mac";case .mini:return "Mac mini"}}
    var port:Int {self == .local ? 17863:17862}
}
enum Ink:String,CaseIterable {
    case box,circle,arrow,point
    var icon:String {switch self{case .box:return "rectangle";case .circle:return "circle";case .arrow:return "arrow.up.right";case .point:return "scope"}}
    var title:String {switch self{case .box:return "사각형";case .circle:return "원";case .arrow:return "화살표";case .point:return "위치"}}
}
enum Contrast:String,CaseIterable {
    case ink="화면에 직접 쓰기",light="흰 배경",dark="검은 배경",blue="파란 배경"
}
struct Stroke{
    var tool:Ink
    var from:CGPoint
    var to:CGPoint
    var rect:CGRect{
        if tool == .point || hypot(to.x-from.x,to.y-from.y)<5 {
            return CGRect(x:from.x-22,y:from.y-22,width:44,height:44)
        }
        return CGRect(x:min(from.x,to.x),y:min(from.y,to.y),width:max(1,abs(to.x-from.x)),height:max(1,abs(to.y-from.y)))
    }
}
final class CanvasView:NSView {
    override var isFlipped:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    var stroke:Stroke? {didSet{needsDisplay=true}}
    var tool:Ink?
    var answering=false {didSet{if oldValue != answering{needsDisplay=true}}}
    var note="" {didSet{if note != oldValue{needsDisplay=true}}}
    var contrast:Contrast = .light {didSet{needsDisplay=true}}
    var onFinish:(()->Void)?
    var abort:(()->Void)?
    override func resetCursorRects(){if tool != nil {addCursorRect(bounds,cursor:.crosshair)}}
    override func mouseDown(with event:NSEvent){
        guard let tool else{return}
        let p=convert(event.locationInWindow,from:nil)
        note="";stroke=Stroke(tool:tool,from:p,to:p)
    }
    override func mouseDragged(with event:NSEvent){stroke?.to=convert(event.locationInWindow,from:nil)}
    override func mouseUp(with event:NSEvent){
        guard tool != nil,stroke != nil else{return}
        mouseDragged(with:event);onFinish?()
    }
    override func rightMouseDown(with event:NSEvent){abort?()}
    override func draw(_ dirty:NSRect){
        if tool != nil {NSColor.black.withAlphaComponent(0.015).setFill();bounds.fill()}
        let blue=NSColor(srgbRed:0.075,green:0.425,blue:1,alpha:1)
        if let s=stroke {
            let r=s.rect
            let path:NSBezierPath
            if s.tool == .box {path=NSBezierPath(roundedRect:r,xRadius:min(11,r.width/4),yRadius:min(11,r.height/4))}
            else if s.tool == .arrow && hypot(s.to.x-s.from.x,s.to.y-s.from.y)>6{
                let a=atan2(s.to.y-s.from.y,s.to.x-s.from.x)
                let head=min(20,hypot(s.to.x-s.from.x,s.to.y-s.from.y)*0.4)
                path=NSBezierPath();path.move(to:s.from);path.line(to:s.to)
                for d in [-0.47,0.47] {
                    path.move(to:s.to);path.line(to:CGPoint(x:s.to.x-head*cos(a+d),y:s.to.y-head*sin(a+d)))
                }
            }else{path=NSBezierPath(ovalIn:r)}
            path.lineJoinStyle = .round;path.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.9).setStroke();path.lineWidth=5.4;path.stroke()
            blue.setStroke();path.lineWidth=3;path.stroke()
        }
        if note.isEmpty{return}
        var title=note.replacingOccurrences(of:"\n",with:" ")
        let style=NSMutableParagraphStyle();style.alignment = .center;style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = [.hangulWordPriority]
        let font=NSFont.systemFont(ofSize:answering ? 15:contrast == .ink ? 18:14,weight:.medium)
        let measure=min(answering ? 445:520,bounds.width-64)
        if answering {
            style.lineSpacing=2
            func width(_ s:String)->CGFloat{(s as NSString).size(withAttributes:[.font:font]).width}
            let natural=width(title)
            if natural>measure && natural<measure*2 {
                var best:CGFloat = .infinity,cut:String.Index?
                for i in title.indices where title[i]==" " {
                    let a=String(title[..<i]),b=String(title[title.index(after:i)...])
                    let l=width(a),r=width(b),cost=abs(l-r)-(a.hasSuffix(".") ? 85:0)
                    if max(l,r)<=measure && cost<best{cut=i;best=cost}
                }
                if let cut {title.replaceSubrange(cut...cut,with:"\n")}
            }
        }
        let attr:NSAttributedString=NSAttributedString(string:title,attributes:[.font:font,.foregroundColor:contrast == .light ? NSColor(white:0.095,alpha:1):NSColor.white,.paragraphStyle:style])
        let opts:NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        let size=attr.boundingRect(with:NSSize(width:measure,height:max(100,bounds.height*0.65)),options:opts).integral.size
        let w=size.width+32, h=size.height+19
        let focus=stroke?.rect
        let x=min(max(14,(focus?.midX ?? relayPanel.frame.midX)-w/2),bounds.width-w-14)
        var y=(focus?.maxY ?? (bounds.height-relayPanel.frame.minY))+12
        if focus==nil && y+h>bounds.height-20 {y=bounds.height-relayPanel.frame.maxY-h-14}
        if y+h>bounds.height-22,let focus {y=max(42,focus.minY-h-12)}
        let frame=CGRect(x:x,y:max(14,y),width:w,height:h)
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow();shadow.shadowBlurRadius=13;shadow.shadowOffset = .init(width:0,height:-2);shadow.shadowColor=NSColor.black.withAlphaComponent(0.19);shadow.set()
        if contrast == .ink && !answering {
            shadow.shadowBlurRadius=4;shadow.shadowOffset = .init(width:0,height:-1);shadow.shadowColor=NSColor.black.withAlphaComponent(0.82);shadow.set()
            attr.draw(with:frame.insetBy(dx:14,dy:9),options:opts)
            attr.draw(with:frame.insetBy(dx:14,dy:9),options:opts)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        let plate=NSBezierPath(roundedRect:frame,xRadius:min(h/2,19),yRadius:min(h/2,19))
        (contrast == .light ? NSColor.white : contrast == .blue ? blue:NSColor(white:0.10,alpha:1)).withAlphaComponent(answering ? 0.87:0.69).setFill()
        plate.fill()
        NSGraphicsContext.restoreGraphicsState()
        attr.draw(with:frame.insetBy(dx:14,dy:9),options:opts)
    }
}
let canvas=CanvasView(frame:bounds)
nonisolated struct ViewFrame: @unchecked Sendable {
    let image:CGImage
    let grid:[UInt8]
    let stamp:Double
    // The stream's own pixels. The screen index samples them densely per tile.
    let bytes:Data
    let rowBytes:Int
    static let cols=192,rows=120
    init?(_ buffer:CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(buffer)==kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer,.readOnly)==kCVReturnSuccess else{return nil}
        defer{CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
        let width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer),row=CVPixelBufferGetBytesPerRow(buffer)
        guard let ptr=CVPixelBufferGetBaseAddress(buffer),width>0,height>0 else{return nil}
        let bytes=Data(bytes:ptr,count:row*height)
        let info=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider=CGDataProvider(data:bytes as CFData),let img=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:info),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else{return nil}
        image=img;stamp=CACurrentMediaTime()
        self.bytes=bytes;rowBytes=row
        var samples=[UInt8]()
        samples.reserveCapacity(Self.cols*Self.rows)
        let p=ptr.assumingMemoryBound(to:UInt8.self)
        for y in 0..<Self.rows {
            let offset=(y*height/Self.rows)*row
            for x in 0..<Self.cols {
                let i=offset+(x*width/Self.cols)*4
                samples.append(UInt8((Int(p[i])+2*Int(p[i+1])+Int(p[i+2]))/4))
            }
        }
        grid=samples
    }
    func changed(_ other:ViewFrame,x:Int?=nil,y:Int?=nil)->Bool{
        if stamp==other.stamp{return false}
        let cx=(x ?? 500)*Self.cols/1000,cy=(y ?? 500)*Self.rows/1000
        let local=x != nil && y != nil
        var count=0
        let left=local ? max(0,cx-7):0,right=local ? min(Self.cols,cx+8):Self.cols
        let top=local ? max(0,cy-4):0,bottom=local ? min(Self.rows,cy+5):Self.rows
        let limit=local ? 4:grid.count/16
        for row in top..<bottom{
            for col in left..<right{
                let i=row*Self.cols+col
                if abs(Int(grid[i])-Int(other.grid[i]))>24 {count+=1;if count>=limit{return true}}
            }
        }
        return false
    }
    // A system control has a known outline. Movement in a window next to it is
    // not a change of the control.
    func changed(_ other:ViewFrame,within rect:CGRect,of display:CGRect)->Bool{
        if stamp==other.stamp || display.width<=0 || display.height<=0{return false}
        let left=max(0,Int(rect.minX/display.width*CGFloat(Self.cols))),right=min(Self.cols,Int(ceil(rect.maxX/display.width*CGFloat(Self.cols))))
        let top=max(0,Int(rect.minY/display.height*CGFloat(Self.rows))),bottom=min(Self.rows,Int(ceil(rect.maxY/display.height*CGFloat(Self.rows))))
        guard right>left,bottom>top else{return false}
        var count=0
        for row in top..<bottom{
            for col in left..<right{
                let i=row*Self.cols+col
                if abs(Int(grid[i])-Int(other.grid[i]))>24 {count+=1;if count>=4{return true}}
            }
        }
        return false
    }
    func jpeg() throws ->String{
        let ratio=min(1.0,1088.0/Double(max(image.width,image.height)))
        let w=Int(Double(image.width)*ratio),h=Int(Double(image.height)*ratio)
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw CocoaError(.fileReadUnknown)}
        ctx.interpolationQuality = .medium
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let out=NSMutableData()
        guard let cg=ctx.makeImage(),let dest=CGImageDestinationCreateWithData(out,"public.jpeg" as CFString,1,nil) else{throw CocoaError(.fileReadUnknown)}
        CGImageDestinationAddImage(dest,cg,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else{throw CocoaError(.fileReadUnknown)}
        return out.base64EncodedString()
    }
}
nonisolated final class LiveFrames:NSObject,SCStreamOutput,SCStreamDelegate,@unchecked Sendable {
    private let lock=NSLock()
    private var latest:ViewFrame?
    private var stopped=false
    func stream(_ stream:SCStream,didStopWithError error:Error){lock.withLock{stopped=true;latest=nil}}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .screen,sampleBuffer.isValid,
              let meta=(CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let code=meta[.status] as? Int,let status=SCFrameStatus(rawValue:code) else{return}
        if status == .idle{return}
        guard status == .complete,let buffer=sampleBuffer.imageBuffer,let frame=ViewFrame(buffer) else{
            lock.withLock{latest=nil};return
        }
        lock.withLock{latest=frame}
    }
    var failed:Bool{lock.withLock{stopped}}
    func current()->ViewFrame?{lock.withLock{stopped ? nil:latest}}
}
final class LiveWindow{
    let frames:LiveFrames
    private var sharedFeed:LiveWindow?
    private var users=0
    private var stopping=false
    init(borrowing live:LiveWindow?=nil){
        if let live,live.stream != nil,live.frames.current() != nil,!live.stopping {
            frames=live.frames;sharedFeed=live;displayFilter=live.displayFilter;indexer=live.indexer;live.users+=1
        }else{frames=LiveFrames()}
    }
    var requiredPID:pid_t?
    var preferNavigation=false
    // Continuous reading of the display. Shared by every job on this stream.
    private(set) var indexer:ScreenIndex?
    // The stream frame that accompanied the last confirming look. Staleness of
    // a click is judged from that moment, not from when the request began.
    private(set) var sight:ViewFrame?
    /// The label that was actually matched, when the user's wording was only close to it.
    private(set) var resolved:QuickLabel?
    private(set) var resolvedText:String?
    /// Short names visible in the app being worked on, top to bottom.
    func visibleNames(budget:Int=560) async->[String]{
        guard let indexer,let seen=await indexer.view(within:0.6) else{return []}
        let size=indexer.pixels
        let sx=size.width/bounds.width,sy=size.height/bounds.height
        let area=Target.find(requiredPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier).map{
            CGRect(x:$0.frame.minX*sx,y:$0.frame.minY*sy,width:$0.frame.width*sx,height:$0.frame.height*sy)}
        var names=[String](),used=Set<String>(),length=0
        let rows=seen.rows.sorted{abs($0.box.minY-$1.box.minY)>8 ? $0.box.minY<$1.box.minY:$0.box.minX<$1.box.minX}
        for row in rows where row.text.count<=28 && row.confidence>=0.4 {
            if let area,!area.contains(row.center){continue}
            let text=row.text.trimmingCharacters(in:.whitespaces)
            guard row.name.count>=2,used.insert(row.name).inserted,!QuickLabel.guarded.contains(where:row.name.contains) else{continue}
            length+=text.count+5
            if length>budget{break}
            names.append(text)
        }
        return names
    }
    private var stream:SCStream?
    private var displayFilter:SCContentFilter?
    // Keep a single frame for the two endpoints of a drag. Never reuse the
    // index across changed frames, separate requests, or different resolutions.
    private var indexStamp:Double?
    private var nativeImage:CGImage?
    private var index=[Int:[QuickLabel.Row]]()
    // Rank the actual window under each visible row, without following text inside a message.
    private func choose(_ evidence:[QuickLabel.Evidence],label:QuickLabel,goal:String,size:CGSize,fast:Bool)throws->CGPoint? {
        var ranked=[(score:Int,position:CGPoint)]()
        let q=QuickLabel.normalize(goal)
        for e in evidence {
            let location=e.row.position(in:size)
            let p=CGPoint(x:location.x*bounds.width/1000,y:location.y*bounds.height/1000)
            let info=DesktopControl.interaction(at:p)
            if info.blocked || (info.field && !label.wantsField) || (info.menuBar && !q.contains("메뉴바")){continue}
            let app=Target.find(nil,at:p)
            if let requiredPID,app?.pid != requiredPID{continue}
            let rect=app?.frame ?? bounds
            guard rect.contains(p),!e.embedded || info.pressable else{continue}
            let x=(p.x-rect.minX)/rect.width,y=(p.y-rect.minY)/rect.height
            let side=(x<0.27 || x>0.73)
            let top=(y<0.17 || p.y-rect.minY<85)
            let edge=side || top || y>0.91
            let height=e.row.box.height*bounds.height/size.height
            var score=label.score(e,pressable:info.pressable,top:top,side:side,edge:edge,height:height)
            if score>0 && side && e.stack && (preferNavigation || q.contains("사이드바")) {score+=95}
            if score==0 && !fast && label.click && !e.embedded && !info.field && height>=17 &&
                e.row.name==label.name && e.row.confidence>=0.6 && app != nil && !label.wantsMenu {score=34}
            if score>0 && (!fast || score>=80) {ranked.append((score,location))}
        }
        ranked.sort{$0.score>$1.score}
        guard let best=ranked.first else{return nil}
        if ranked.count>1 && best.score-ranked[1].score<20 {
            if fast{return nil}
            throw Failure.message("같은 이름의 버튼이 두 곳에 보여요. 어느 쪽인지 알려 주세요.")
        }
        return best.position
    }
    func match(_ label:QuickLabel,goal:String,frame:ViewFrame) async throws->CGPoint?{
        if indexStamp != frame.stamp {indexStamp=frame.stamp;index.removeAll();nativeImage=nil}
        let q=QuickLabel.normalize(goal)
        if q.contains("메뉴바"){
            guard let menu=DesktopControl.menu(label.name) else{throw Failure.message("메뉴 막대에서 해당 항목을 찾지 못했어요.")}
            return CGPoint(x:menu.center.x*1000/(bounds.width-1),y:menu.center.y*1000/(bounds.height-1))
        }
        // The display is read continuously. A request starts from rows that are
        // already current, and the click is authorized by one more look at
        // the same pixels immediately before it is sent.
        sight=nil;resolved=nil;resolvedText=nil
        if let indexer {
            let size=indexer.pixels
            let sx=size.width/bounds.width,sy=size.height/bounds.height
            let target=Target.find(requiredPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier)
            // Look where a navigation label normally is first, then at the
            // whole app or display. Only the pieces being asked about must be current.
            var zones=[CGRect?]()
            if label.name.count<=3 || requiredPID != nil || preferNavigation,!q.contains("오른쪽"),!q.contains("하단"),let r=target?.frame {
                let wide=min(268,max(215,r.width*0.20))
                let tall=(label.name.count<=3 && !preferNavigation) ? min(316,r.height):r.height
                zones.append(CGRect(x:r.minX*sx,y:r.minY*sy,width:min(wide,r.width)*sx,height:tall*sy))
            }
            if requiredPID != nil,let r=target?.frame {zones.append(CGRect(x:r.minX*sx,y:r.minY*sy,width:r.width*sx,height:r.height*sy))}
            else{zones.append(nil)}
            var complete=true
            for zone in zones {
                guard let seen=await indexer.view(within:zone==nil ? 2.6:1.6,covering:zone) else{complete=false;break}
                try Task.checkCancellation()
                let img=seen.image
                // Exact text first. Otherwise the one visible name that is clearly closest to what was said.
                let exists=seen.rows.contains{$0.name==label.name || $0.name.hasSuffix(label.name)}
                let near=zone.map{area in seen.rows.filter{area.contains($0.center)}} ?? seen.rows
                let use=exists ? label:label.adapted(to:near)
                let all=await Task.detached(priority:.userInitiated){use.evidence(img,rows:seen.rows,goal:goal)}.value
                try Task.checkCancellation()
                let pool=zone.map{area in all.filter{area.contains($0.row.center)}} ?? all
                guard let pick=try choose(pool,label:use,goal:goal,size:size,fast:false),
                      let hit=pool.first(where:{$0.row.position(in:size)==pick}) else{continue}
                if let sure=try await confirm(hit.row,size:size) {
                    if use.name != label.name{resolved=use;resolvedText=hit.row.text.trimmingCharacters(in:.whitespaces)}
                    return sure
                }
                indexer.forget(hit.row.box)
                return nil
            }
            if complete {
                if requiredPID==nil,!["하단","사이드바","왼쪽","오른쪽","드롭다운","화살표"].contains(where:q.contains), let menu=DesktopControl.menu(label.name){
                    return CGPoint(x:menu.center.x*1000/(bounds.width-1),y:menu.center.y*1000/(bounds.height-1))
                }
                return nil
            }
        }
        // Without a current index, read small controls again from the unscaled
        // display. The hit test below also rejects occluded controls.
        if label.name.count<=3 || requiredPID != nil || preferNavigation,
           let target=Target.find(requiredPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier),
           let displayFilter {
            if nativeImage==nil{
                let native=SCStreamConfiguration()
                native.width=Int(bounds.width*2);native.height=Int(bounds.height*2)
                native.showsCursor=false;nativeImage=try? await SCScreenshotManager.captureImage(contentFilter:displayFilter,configuration:native)
            }
            if let img=nativeImage {
                let size=CGSize(width:img.width,height:img.height),r=target.frame
                let sx=size.width/bounds.width,sy=size.height/bounds.height
                let wide=min(268,max(215,r.width*0.20))
                let bands=Int(ceil(r.height/260))
                let first=(label.name.count<=3 && !preferNavigation) ? 1:bands
                for i in 0..<first{
                    let offset=max(0,CGFloat(i)*260-28)
                    let rect=CGRect(x:r.minX*sx,y:(r.minY+offset)*sy,width:min(wide,r.width)*sx,height:min(316,r.height-offset)*sy)
                    let area=rect.intersection(CGRect(origin:.zero,size:size)).integral
                    if area.isNull || q.contains("오른쪽") || q.contains("하단"){continue}
                    let hits=await Task.detached(priority:.userInitiated){
                        let rows=QuickLabel.read(img,in:area)
                        return label.evidence(img,rows:rows,goal:goal)
                    }.value
                    try Task.checkCancellation()
                    if let pick=try choose(hits,label:label,goal:goal,size:size,fast:false){return pick}
                }
            }
        }
        let ascii=label.name.allSatisfy{$0.isASCII}
        for pass in (ascii ? [0,1,2]:[1,2]){
            if pass != 1,nativeImage == nil,let displayFilter {
                let native=SCStreamConfiguration()
                native.width=Int(bounds.width*2);native.height=Int(bounds.height*2);native.showsCursor=false
                nativeImage=try? await SCScreenshotManager.captureImage(contentFilter:displayFilter,configuration:native)
            }
            try Task.checkCancellation()
            let img=pass==1 ? frame.image:nativeImage ?? frame.image
            let size=CGSize(width:img.width,height:img.height)
            let cached=index[pass]
            let scan=Task.detached(priority:.userInitiated){
                let rows=cached ?? (pass==2 ? QuickLabel.readTiles(img):QuickLabel.read(img,in:CGRect(origin:.zero,size:size),fast:pass==0))
                return (rows,label.evidence(img,rows:rows,goal:goal))
            }
            let (rows,evidence)=await withTaskCancellationHandler(operation:{await scan.value},onCancel:{scan.cancel()})
            try Task.checkCancellation()
            index[pass]=rows
            if let best=try choose(evidence,label:label,goal:goal,size:size,fast:pass != 2){return best}
        }
        if requiredPID==nil,!["하단","사이드바","왼쪽","오른쪽","드롭다운","화살표"].contains(where:q.contains), let menu=DesktopControl.menu(label.name){
            return CGPoint(x:menu.center.x*1000/(bounds.width-1),y:menu.center.y*1000/(bounds.height-1))
        }
        // Unmatched names must not fall through to an unconstrained model coordinate.
        return nil
    }
    func open() async throws{
        if sharedFeed != nil{return}
        let content:SCShareableContent
        do{content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)}
        catch{throw Failure.message("화면 기록을 허용하고 Relay를 다시 열어 주세요.")}
        try Task.checkCancellation()
        guard let display=content.displays.first(where:{$0.displayID==CGMainDisplayID()}) else{throw Failure.message("주 화면을 찾을 수 없어요.")}
        let excluded=content.applications.filter{$0.processID==getpid()}
        let filter=SCContentFilter(display:display,excludingApplications:excluded,exceptingWindows:[])
        filter.includeMenuBar=true
        let cfg=SCStreamConfiguration()
        let ratio=min(2.0,1600/max(bounds.width,bounds.height))
        cfg.width=Int(bounds.width*ratio);cfg.height=Int(bounds.height*ratio)
        cfg.showsCursor=false
        cfg.capturesAudio=false;cfg.pixelFormat=kCVPixelFormatType_32BGRA
        cfg.queueDepth=3;cfg.minimumFrameInterval=CMTime(value:1,timescale:12)
        displayFilter=filter
        let pipe=SCStream(filter:filter,configuration:cfg,delegate:frames)
        try pipe.addStreamOutput(frames,type:.screen,sampleHandlerQueue:DispatchQueue(label:"relay.frames",qos:.userInitiated))
        try await pipe.startCapture()
        stream=pipe
        let watcher=ScreenIndex(frames:frames,filter:filter,pixels:CGSize(width:Int(bounds.width*2),height:Int(bounds.height*2)))
        watcher.start();indexer=watcher
        try Task.checkCancellation()
    }
    func stop(){
        if let parent=sharedFeed {
            sharedFeed=nil;parent.users-=1
            if parent.stopping && parent.users==0 {parent.stop()}
            return
        }
        stopping=true
        guard users==0,let stream else{return}
        indexer?.stop();indexer=nil
        self.stream=nil
        stream.stopCapture(completionHandler:{_ in})
    }
    func frame() async throws ->ViewFrame{
        for _ in 0..<125{
            try Task.checkCancellation()
            if let f=frames.current(){return f}
            try await Task.sleep(for:.milliseconds(16))
        }
        throw Failure.message("창의 화면을 받을 수 없어요. 창을 다시 선택해 주세요.")
    }
    func stale(_ f:ViewFrame,_ s:Step?=nil)->Bool{
        guard let latest=frames.current() else{return true}
        guard let s, s.x != nil && s.y != nil else{return f.changed(latest)}
        if f.changed(latest,x:s.x,y:s.y){return true}
        return s.x2 != nil && f.changed(latest,x:s.x2,y:s.y2)
    }
    func afterAction(_ old:ViewFrame) async throws{
        let end=CACurrentMediaTime()+0.36
        repeat{
            try await Task.sleep(for:.milliseconds(25))
            if let f=frames.current(),f.stamp>old.stamp && CACurrentMediaTime()-f.stamp>0.055{return}
        }while CACurrentMediaTime()<end
    }
}
extension LiveWindow {
    // One fresh native-scale look at the chosen row. The same words must still
    // be at the same place, otherwise nothing is clicked.
    func confirm(_ row:QuickLabel.Row,size:CGSize) async throws->CGPoint? {
        guard let displayFilter else{return nil}
        let h=row.box.height
        let zone=row.box.insetBy(dx:-max(4*h,110),dy:-max(2.6*h,56)).intersection(CGRect(origin:.zero,size:size)).integral
        guard !zone.isNull,zone.width>8,zone.height>8 else{return nil}
        let sx=size.width/bounds.width,sy=size.height/bounds.height
        let cfg=SCStreamConfiguration()
        cfg.sourceRect=CGRect(x:zone.minX/sx,y:zone.minY/sy,width:zone.width/sx,height:zone.height/sy)
        cfg.width=Int(zone.width);cfg.height=Int(zone.height);cfg.showsCursor=false
        let image=try await SCScreenshotManager.captureImage(contentFilter:displayFilter,configuration:cfg)
        try Task.checkCancellation()
        let name=row.name
        let kx=CGFloat(image.width)/zone.width,ky=CGFloat(image.height)/zone.height
        let local=CGRect(x:(row.box.minX-zone.minX)*kx,y:(row.box.minY-zone.minY)*ky,width:row.box.width*kx,height:row.box.height*ky)
        let rows=await Task.detached(priority:.userInitiated){QuickLabel.read(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))}.value
        try Task.checkCancellation()
        guard let now=rows.first(where:{$0.name==name && abs($0.box.midY-local.midY)<0.5*local.height && abs($0.box.midX-local.midX)<max(0.6*local.height,local.width*0.12)}) else{return nil}
        sight=frames.current()
        return CGPoint(x:1000*(zone.minX+now.box.midX/kx)/size.width,y:1000*(zone.minY+now.box.midY/ky)/size.height)
    }
}
/// When an initial view is missing or stale, take a NEW native-scale capture
/// and search overlapping regions of the requested app. Only visible pixels can
/// authorize this click. Occlusion, a changed owner or a moved window invalidates it.
extension LiveWindow {
    func zoomed(_ label:QuickLabel,goal:String,window:Target) async throws -> CGPoint? {
        guard let displayFilter else{return nil}
        let cfg=SCStreamConfiguration()
        cfg.width=Int(bounds.width*2);cfg.height=Int(bounds.height*2);cfg.showsCursor=false
        let image=try await SCScreenshotManager.captureImage(contentFilter:displayFilter,configuration:cfg)
        try Task.checkCancellation()
        try window.check()
        let size=CGSize(width:image.width,height:image.height)
        let sx=size.width/bounds.width,sy=size.height/bounds.height
        let win=window.frame.intersection(bounds)
        let zone=CGRect(x:win.minX*sx,y:win.minY*sy,width:win.width*sx,height:win.height*sy).integral
        guard !zone.isNull else{return nil}
        let hits=await Task.detached(priority:.userInitiated){
            var combined=[QuickLabel.Row]()
            let cols=max(1,Int(ceil(zone.width/650))),rows=max(1,Int(ceil(zone.height/650)))
            for col in 0..<cols{
                for row in 0..<rows{
                    if Task.isCancelled {return [QuickLabel.Evidence]()}
                    let w=zone.width/CGFloat(cols),h=zone.height/CGFloat(rows)
                    let tile=CGRect(x:zone.minX+CGFloat(col)*w,y:zone.minY+CGFloat(row)*h,width:w,height:h).insetBy(dx:-48,dy:-32).intersection(zone).integral
                    for r in QuickLabel.read(image,in:tile){
                        if let i=combined.firstIndex(where:{abs($0.box.midY-r.box.midY)<5 && abs($0.box.midX-r.box.midX)<8}){
                            if combined[i].box.width<r.box.width {combined[i]=r}
                        }else{combined.append(r)}
                    }
                }
            }
            return label.evidence(image,rows:combined,goal:goal)
        }.value
        try Task.checkCancellation();try window.check()
        let candidates=hits.filter{e in
            let p=CGPoint(x:e.row.box.midX/sx,y:e.row.box.midY/sy)
            return Target.find(nil,at:p)?.window==window.window
        }
        return try choose(candidates,label:label,goal:goal,size:size,fast:false)
    }
}

nonisolated struct QuickLabel:Sendable{
    /// Languages read from the screen, most likely first. Set from the user's language at launch.
    nonisolated(unsafe) static var languages=["ko-KR","en-US"]
    /// A control with one of these names is never pressed from its name alone, in any language.
    static let guarded=["삭제","결제","구매","보내기","전송","승인","허용","인증","로그인","제출","동의","공유","게시",
        "delete","submit","allow","purchase","send","buy","pay","approve","signin","login","publish","post","share","agree","confirm","remove",
        "削除","支払","購入","送信","承認","許可","認証","ログイン","提出","同意","共有","投稿",
        "删除","刪除","支付","付款","购买","購買","发送","發送","傳送","批准","允许","允許","验证","驗證","登录","登入","提交","分享","发布","發布",
        "eliminar","borrar","pagar","comprar","enviar","aprobar","permitir","iniciarsesión","publicar","compartir","aceptar",
        "supprimer","payer","acheter","envoyer","approuver","autoriser","connexion","seconnecter","publier","partager","accepter",
        "löschen","bezahlen","kaufen","senden","genehmigen","erlauben","anmelden","veröffentlichen","teilen","zustimmen",
        "excluir","apagar","aprovar","entrar","compartilhar","aceitar","elimina","paga","acquista","invia","approva","consenti","accedi","pubblica","condividi","accetta",
        "verwijderen","betalen","kopen","verzenden","toestaan","inloggen","delen","usuń","zapłać","kup","wyślij","zezwól","zalogujsię","udostępnij",
        "удалить","оплатить","купить","отправить","разрешить","войти","опубликовать","поделиться","принять",
        "sil","öde","satınal","gönder","izinver","girişyap","paylaş","xóa","thanhtoán","mua","gửi","chophép","đăngnhập","chiasẻ",
        "hapus","bayar","beli","kirim","izinkan","masuk","bagikan","حذف","ادفع","شراء","إرسال","سماح","تسجيلالدخول","مشاركة",
        "διαγραφή","πληρωμή","αγορά","αποστολή","σύνδεση","हटाएं","भुगतान","खरीदें","भेजें","लॉगिन","ลบ","ชำระเงิน","ซื้อ","ส่ง","เข้าสู่ระบบ","แชร์"]
    let name:String
    let click:Bool
    let wantsMenu:Bool
    let wantsField:Bool
    let descriptive:Bool
    init?(_ goal:String){
        var q=Self.normalize(goal)
        q=q.replacingOccurrences(of:"새로운채팅",with:"새채팅").replacingOccurrences(of:"새폴더만드는버튼",with:"새폴더버튼")
        q=q.replacingOccurrences(of:"버튼이어디에있어누르지말고",with:"버튼누르지말고")
        q=q.replacingOccurrences(of:"(?:딱한번만|딱한번|한번만|한번|좀)(?=클릭|눌러|누르)",with:"",options:.regularExpression)
        let verbs=["누르지말고위치만표시해줘","누르지말고위치만알려줘","누르지말고표시해줘","어디에있어","어디있어","어딨어","어디야","위치만표시해줘","위치알려줘","표시해줘","가리켜줘","찾아줘","클릭해줄수있어","눌러줄수있어","클릭해줄래","눌러줄래","클릭해줘요","눌러줘요","클릭해주세요","눌러주세요","클릭해봐","눌러봐","클릭해줘","눌러줘","클릭해","클릭하라고","눌러달라고","누르라고","누르라니까","클릭하라니까","눌러","클릭","click","열어줘","열어","펼쳐줘","펼쳐"]
        guard let end=verbs.first(where:{q.hasSuffix($0)}) else{return nil}
        let open=end.hasPrefix("열어") || end.hasPrefix("펼쳐")
        click=open || end.hasPrefix("클릭") || end.hasPrefix("눌러") || ["누르라고","누르라니까","click"].contains(end)
        var label=String(q.dropLast(end.count))
        guard !label.contains("하고"),!label.contains("누르고"),!label.contains("말고"),!label.contains("하지"),!label.contains("누르지") else{return nil}
        wantsMenu=["드롭다운","드랍다운","메뉴","펼침","화살표","펼쳐"].contains(where:q.contains)
        wantsField=["입력창","검색창","채팅창","텍스트필드","입력란"].contains(where:q.contains)
        label=label.replacingOccurrences(of:"^(?:지금|거기|저기|좀|빨리|맨왼쪽|맨오른쪽|왼쪽|오른쪽|좌측|우측|위쪽|아래쪽|위에|아래에|상단|하단바|하단|사이드바|패널|메뉴바|화면|가운데|중앙|에있는|에서|쪽에있는|에보이는|있는|보이는|맨위|맨아래|그(?=왼쪽|오른쪽|상단|하단|사이드바)|에(?=있는|보이는))+",with:"",options:.regularExpression)
        if q != label+end {label=label.replacingOccurrences(of:"^(?:에|의|위(?!키|치|젯)|아래|있는|보이는)+",with:"",options:.regularExpression)}
        label=label.replacingOccurrences(of:"(?:옆에있는|옆의|옆|아래쪽|아래|드롭다운|드랍다운|펼침|화살표|메뉴|항목|버튼|탭|(?:이?라고)?(?:적힌|적혀있는|써진|써있는|쓰여있는|돼있는|되어있는)(?:거|곳|데)?|이라는|라는|이라고된|라고된|을|를|버튼이|좀)+$",with:"",options:.regularExpression)
        if label.hasSuffix("두번") || label.hasSuffix("더블") || goal.contains("우클릭"){return nil}
        guard (1...38).contains(label.count) else{return nil}
        if click && Self.guarded.contains(where:label.contains){return nil}
        name=Self.canonical(label)
        descriptive=wantsField || (open && !wantsMenu) || ["이거","그거","저거","여기","저기","거기","이것","저것","그것"].contains(label) || ["아이콘","모양","생긴","처럼","색깔","빨간","파란","하얀","까만","초록","옆에","두번째","세번째","첫번째","번째","더블클릭","우클릭","위치에","보이는","그림","기호","점세개","톱니","마우스","커서"].contains(where:label.contains)
    }
    private init(name:String,like other:QuickLabel){
        self.name=name;click=other.click;wantsMenu=other.wantsMenu;wantsField=other.wantsField;descriptive=other.descriptive
    }
    func renamed(_ name:String)->QuickLabel{QuickLabel(name:name,like:self)}
    /// Hangul syllables as their letters, so two syllables that share most letters count as near.
    static func letters(_ text:String)->[UInt32]{
        var out=[UInt32]()
        for u in text.unicodeScalars{
            let v=u.value
            if (0xAC00...0xD7A3).contains(v){
                let i=v-0xAC00
                out.append(0x1100+i/588);out.append(0x1161+(i%588)/28)
                if i%28>0{out.append(0x11A7+i%28)}
            }else{out.append(v)}
        }
        return out
    }
    static func shared<T:Equatable>(_ a:[T],_ b:[T])->Int{
        guard !a.isEmpty,!b.isEmpty else{return 0}
        var row=[Int](repeating:0,count:b.count+1)
        for x in a{
            var diagonal=0
            for (j,y) in b.enumerated(){
                let above=row[j+1]
                row[j+1]=x==y ? diagonal+1:max(row[j+1],row[j])
                diagonal=above
            }
        }
        return row[b.count]
    }
    /// 0...1: how close a visible name is to what the user called it.
    static func closeness(_ said:String,_ seen:String)->Double{
        if said==seen{return 1}
        let a=Array(said),b=Array(seen)
        guard a.count>=2,b.count>=2 else{return 0}
        let whole=Double(2*shared(a,b))/Double(a.count+b.count)
        let la=letters(said),lb=letters(seen)
        let fine=Double(2*shared(la,lb))/Double(la.count+lb.count)
        let lead=zip(a,b).prefix{$0.0==$0.1}.count
        return min(1,0.6*whole+0.4*fine+(lead>=2 ? 0.05:0))
    }
    /// People rarely say a label letter for letter. When nothing on screen has the exact name,
    /// take the one visible name that is clearly the closest. The click still needs that text on screen.
    func adapted(to rows:[Row])->QuickLabel{
        guard name.count>=3 else{return self}
        var best="",top=0.0,next=0.0
        var seen=Set<String>()
        for row in rows where row.text.count<=28 {
            let other=row.name
            guard other.count>=2,seen.insert(other).inserted else{continue}
            let s=Self.closeness(name,other)
            if s>top{next=top;top=s;best=other}else if s>next{next=s}
        }
        guard (top>=0.70 && top-next>=0.08) || (top>=0.62 && top-next>=0.25),!(click && Self.guarded.contains(where:best.contains)) else{return self}
        return renamed(best)
    }
    static func normalize(_ v:String)->String{
        v.lowercased().filter{!$0.isWhitespace && !"‘’“”‘'\".?!,".contains($0)}
    }
    static func labelText(_ title:String)->String{
        let cleaned=title.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
        return normalize(cleaned.replacingOccurrences(of:"^[0Oo] +(?=[가-힣])",with:"",options:.regularExpression))
    }
    // Keep the whole OCR row. A word in a sentence is not a button label.
    struct Row:Sendable {
        let text:String
        let box:CGRect
        let confidence:Float
        var name:String{QuickLabel.canonical(QuickLabel.labelText(text))}
        var center:CGPoint{CGPoint(x:box.midX,y:box.midY)}
        func position(in size:CGSize)->CGPoint{
            CGPoint(x:1000*box.midX/size.width,y:1000*box.midY/size.height)
        }
    }
    static func canonical(_ word:String)->String{
        switch word {
        case "코덱스","코댁스","코텍스","코덱쓰","코데스","코덱수","코덱스앱":return "codex"
        case "챗지피티","챗gpt","채팅지피티":return "chatgpt"
        case "노션":return "notion"
        case "새대화","newchat","새로운채팅":return "새채팅"
        default:return word
        }
    }
    static func read(_ image:CGImage,in region:CGRect,fast:Bool=false)->[Row]{
        guard !Task.isCancelled,let tile=image.cropping(to:region) else{return []}
        return autoreleasepool{
            let req=VNRecognizeTextRequest()
            req.recognitionLanguages=fast ? ["en-US"]:QuickLabel.languages
            req.usesLanguageCorrection=false
            req.recognitionLevel=fast ? .fast:.accurate
            req.minimumTextHeight=0.005
            do{try VNImageRequestHandler(cgImage:tile).perform([req])}catch{return []}
            return (req.results ?? []).compactMap{observation in
                guard let t=observation.topCandidates(1).first,t.confidence>=0.25 else{return nil}
                let b=observation.boundingBox
                // Never turn a clipped piece of a longer sentence into an exact hit.
                if (b.minX<0.012 && region.minX>0) || (b.maxX>0.988 && region.maxX<CGFloat(image.width))
                    || (b.minY<0.006 && region.maxY<CGFloat(image.height)) || (b.maxY>0.994 && region.minY>0){return nil}
                let box=CGRect(x:region.minX+b.minX*region.width,y:region.minY+(1-b.maxY)*region.height,
                               width:b.width*region.width,height:b.height*region.height)
                return Row(text:t.string,box:box,confidence:t.confidence)
            }
        }
    }
    static func readTiles(_ image:CGImage,goal:String="")->[Row]{
        let q=normalize(goal)
        let w=CGFloat(image.width),h=CGFloat(image.height)
        let cols=max(1,Int(ceil(w/810))),rows=max(1,Int(ceil(h/820)))
        var results=[Row]()
        for row in 0..<rows{
            for col in 0..<cols{
                if Task.isCancelled{return []}
                let r=CGRect(x:w*CGFloat(col)/CGFloat(cols),y:h*CGFloat(row)/CGFloat(rows),width:w/CGFloat(cols),height:h/CGFloat(rows)).insetBy(dx:-72,dy:-36).intersection(CGRect(x:0,y:0,width:w,height:h)).integral
                if (q.contains("왼쪽") && r.minX>w*0.52) || (q.contains("오른쪽") && r.maxX<w*0.48) {continue}
                if (q.contains("하단") && r.maxY<h*0.55) || (q.contains("상단") && r.minY>h*0.45) {continue}
                for line in read(image,in:r) {
                    if let i=results.firstIndex(where:{$0.box.intersection(line.box).width>min($0.box.width,line.box.width)*0.7 && abs($0.box.midY-line.box.midY)<min($0.box.height,line.box.height)*0.5}){
                        if line.box.width>results[i].box.width+6 || (abs(line.box.width-results[i].box.width)<7 && line.confidence>results[i].confidence){results[i]=line}
                    }else{results.append(line)}
                }
            }
        }
        return results
    }
    // Verify both arms of a chevron in the original pixels, even when OCR calls it "-" or "~".
    static func hasChevron(_ image:CGImage,_ box:CGRect)->Bool {
        let h=box.height
        guard h>=8,h<128 else{return false}
        let band=CGRect(x:max(box.midX,box.maxX-1.1*h),y:box.minY,width:3.35*h,height:h)
            .intersection(CGRect(x:0,y:0,width:image.width,height:image.height)).integral
        guard !band.isNull,let crop=image.cropping(to:band) else{return false}
        let w=crop.width,n=crop.height
        var bytes=[UInt8](repeating:0,count:w*n)
        let ok=bytes.withUnsafeMutableBytes{raw -> Bool in
            guard let c=CGContext(data:raw.baseAddress,width:w,height:n,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else{return false}
            c.draw(crop,in:CGRect(x:0,y:0,width:w,height:n));return true
        }
        guard ok,w>8,n>7 else{return false}
        let gap=max(2,Int((h*0.123).rounded()))
        let smallest=max(3,Int(h*0.17)),largest=min((w-3)/2,Int(h*0.37))
        guard smallest<=largest else{return false}
        for radius in smallest...largest {
            for depth in Set([radius,Int(Double(radius)*0.82)]) {
                let minY=max(gap,n/2-depth/2-max(2,n/7)),maxY=min(n-gap-depth-1,n/2-depth/2+max(2,n/7))
                guard minY<=maxY else{continue}
                for y in minY...maxY {
                    for x in radius..<(w-radius) {
                        var hits=0,sign=0,contrast=0
                        for j in 0...radius {
                            let i=(y+depth*(radius-j)/radius)*w+x
                            let a=2*Int(bytes[i-j])-Int(bytes[i-j-gap*w])-Int(bytes[i-j+gap*w])
                            let b=2*Int(bytes[i+j])-Int(bytes[i+j-gap*w])-Int(bytes[i+j+gap*w])
                            if a*b>0 && min(abs(a),abs(b))>55{
                                let dir=a>0 ? 1:-1
                                if sign==0{sign=dir}
                                if sign==dir{hits+=1;contrast+=min(abs(a),abs(b))}
                            }
                        }
                        if hits*5>=(radius+1)*4 && contrast>(radius+1)*86{
                            // The glyph must be isolated. A letter with diagonal strokes is not a control.
                            let padding=max(2,Int(h*0.13))
                            let left=x-radius-padding,right=x+radius+padding
                            guard left>=0,right<w else{continue}
                            let bg=Int(bytes[y*w+left])
                            var outside=0,total=0
                            for yy in max(0,y-gap-1)...min(n-1,y+depth+gap+1){
                                for xx in left...right{
                                    let dx=abs(xx-x)
                                    if dx<=radius+1 && abs(yy-y-depth*(radius-dx)/radius)<=max(1,gap-1){continue}
                                    total+=1
                                    if abs(Int(bytes[yy*w+xx])-bg)>34{outside+=1}
                                }
                            }
                            if outside*22<=total{return true}
                        }
                    }
                }
            }
        }
        return false
    }
    // Some web and canvas widgets expose no individual AX element. A filled button
    // must have a compact, centered label and four distinct edges in the same image.
    static func filledControl(_ image:CGImage,_ box:CGRect)->Bool{
        let h=box.height
        guard h>=8,h<=120,box.width>h*0.62,box.width<=h*13 else{return false}
        let area=box.insetBy(dx:-4.8*h,dy:-1.8*h)
            .intersection(CGRect(x:0,y:0,width:image.width,height:image.height)).integral
        guard !area.isNull,let crop=image.cropping(to:area) else{return false}
        let w=crop.width,n=crop.height
        let x=Int((box.midX-area.minX).rounded()),y=Int((box.midY-area.minY).rounded())
        let above=Int((0.65*h).rounded()),side=Int((box.width/2+0.22*h).rounded())
        guard x>side,x+side<w-1,y>above,y+above<n-1 else{return false}
        var data=[UInt8](repeating:0,count:w*n*4)
        let ok=data.withUnsafeMutableBytes{bytes -> Bool in
            guard let c=CGContext(data:bytes.baseAddress,width:w,height:n,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            c.draw(crop,in:CGRect(x:0,y:0,width:w,height:n))
            return true
        }
        guard ok else{return false}
        let ref=4*(w*(y-above)+x)
        let r=Int(data[ref]),g=Int(data[ref+1]),b=Int(data[ref+2])
        let color=max(r,g,b)-min(r,g,b)
        func difference(_ a:Int,_ b0:Int)->Int{
            let i=4*(b0*w+a)
            return max(abs(Int(data[i])-r),abs(Int(data[i+1])-g),abs(Int(data[i+2])-b))
        }
        for col in [x-side,x,x+side]{
            if difference(col,y-above)>39 || difference(col,y+above)>39{return false}
        }
        func extent(_ dx:Int,_ dy:Int)->Int?{
            var k=dx==0 ? above:side
            let limit=dx==0 ? Int(h*1.96):side+Int(4.25*h)
            while k<=limit{
                let a=x+k*dx,c=y+k*dy
                if a<0 || a>=w || c<0 || c>=n{return nil}
                if difference(a,c)>46 {
                    let aa=a+dx*2,cc=c+dy*2
                    guard aa>=0,aa<w,cc>=0,cc<n else{return nil}
                    if difference(aa,cc)>=(color>55 ? 64:120){return k}
                }
                k+=1
            }
            return nil
        }
        guard let t=extent(0,-1),let down=extent(0,1),let l=extent(-1,0),let right=extent(1,0),
              abs(t-down)<=max(4,Int(h*0.42)),abs(l-right)<=max(5,Int(h*0.67)),
              CGFloat(t+down)>1.51*h,CGFloat(t+down)<3.2*h,l+right>t+down else{return false}
        // Reject a join between several rows or a large solid panel.
        for yy in [y-t-2,y+down+2]{
            if difference(x-side/2,yy)<43 || difference(x+side/2,yy)<43{return false}
        }
        return true
    }
    func inDirection(_ p:CGPoint,goal:String)->Bool{
        let q=Self.normalize(goal)
        if (q.contains("왼쪽") || q.contains("좌측")) && p.x>520{return false}
        if (q.contains("오른쪽") || q.contains("우측")) && p.x<480{return false}
        if q.contains("메뉴바") && p.y>60{return false}
        if q.contains("사이드바") && p.x>360 && p.x<640{return false}
        if (q.contains("상단") || q.contains("왼쪽위") || q.contains("오른쪽위")) && p.y>450{return false}
        if (q.contains("하단") || q.contains("왼쪽아래") || q.contains("오른쪽아래")) && p.y<550{return false}
        return true
    }
    struct Evidence:Sendable {
        let row:Row
        let arrow:Bool
        let stack:Bool
        let aligned:Bool
        let embedded:Bool
        var framed:Bool=false
    }
    // Vision can join a small leading icon to a label ("8? …", "③ …").
    // Require a short non-word prefix, a navigation column and a second read of the label alone.
    func excludingLeadingIcon(_ row:Row,image:CGImage)->Row?{
        let parts=row.text.split(maxSplits:1,whereSeparator:{$0.isWhitespace})
        guard parts.count==2,parts[0].count<=3,
              parts[0].allSatisfy({!$0.isLetter || "Oo".contains($0)}),
              Self.canonical(Self.labelText(String(parts[1])))==name else{return nil}
        let b=row.box,h=b.height
        guard b.width>h*2 else{return nil}
        let area=CGRect(x:b.minX+1.04*h,y:b.minY-h*2.6,width:b.width+3*h,height:h*6.2)
            .intersection(CGRect(x:0,y:0,width:image.width,height:image.height)).integral
        guard !area.isNull else{return nil}
        return Self.read(image,in:area).first{$0.name==name && abs($0.box.midY-b.midY)<h*0.35}
    }
    // A single OCR substitution only authorizes a second, local read. The click
    // still requires an entire matching row centered in the same visual button.
    func readAgain(_ row:Row,image:CGImage)->Row?{
        let word=row.name
        guard name.count>=3,word.count==name.count,
              zip(word,name).lazy.filter({$0.0 != $0.1}).prefix(2).count==1,
              Self.filledControl(image,row.box) else{return nil}
        let b=row.box,h=b.height
        let area=b.insetBy(dx:-4*h,dy:-2.8*h)
            .intersection(CGRect(x:0,y:0,width:image.width,height:image.height)).integral
        guard !area.isNull else{return nil}
        return Self.read(image,in:area).first{
            $0.name==name && abs($0.box.midY-b.midY)<0.35*h &&
            abs($0.box.midX-b.midX)<0.55*h && abs($0.box.width-b.width)<h
        }
    }
    func evidence(_ image:CGImage,rows:[Row],goal:String)->[Evidence]{
        let size=CGSize(width:image.width,height:image.height)
        return rows.compactMap{row in
            guard inDirection(row.position(in:size),goal:goal) else{return nil}
            let exact=row.name==name
            let trailingV=row.name==name+"v" && row.text.dropLast().last?.isWhitespace==true && Self.hasChevron(image,row.box)
            let reread=(exact || trailingV) ? nil:readAgain(row,image:image)
            guard exact || trailingV || reread != nil || row.name.hasSuffix(name) else{return nil}
            let b=row.box,h=b.height
            let other=rows.filter{!$0.box.intersects(b)}
            let vertical=other.filter{
                let dy=abs($0.box.midY-b.midY)
                return dy>h*1.1 && dy<h*6.5 && abs($0.box.minX-b.minX)<max(9,h*0.75) && $0.text.count<=25
            }
            let horizontal=other.filter{
                abs($0.box.midY-b.midY)<0.45*h && min(abs($0.box.minX-b.maxX),abs($0.box.maxX-b.minX))<h*6
            }
            let embedded=other.contains{
                abs($0.box.midY-b.midY)<0.62*h && min(abs($0.box.minX-b.maxX),abs($0.box.maxX-b.minX))<h*0.55 && $0.text.count>3
            }
            let column=vertical.count>=2 && vertical.contains{abs($0.box.midY-b.midY)>h*1.6}
            let candidate:Row
            if exact || trailingV{candidate=row}
            else if let reread{candidate=reread}
            else if column,let clean=excludingLeadingIcon(row,image:image){candidate=clean}
            else{return nil}
            return Evidence(row:candidate,arrow:Self.hasChevron(image,candidate.box),stack:column,aligned:horizontal.count>=2,embedded:embedded,framed:!embedded && Self.filledControl(image,candidate.box))
        }
    }
    func score(_ e:Evidence,pressable:Bool,top:Bool,side:Bool,edge:Bool,height:CGFloat)->Int{
        if e.embedded && !pressable{return 0}
        if height<7 && !pressable{return 0}
        let nav=e.stack && side || e.aligned && top
        guard pressable || e.arrow || e.framed || nav || (!click && !e.embedded) else{return 0}
        if wantsMenu && !e.arrow && !pressable && !nav{return 0}
        var weight=pressable ? 105:0
        if e.arrow{weight+=wantsMenu ? 96:72}
        if e.framed{weight+=82}
        if nav{weight+=50}
        if edge{weight+=10}
        if side && top {weight+=14}
        if height>=12{weight+=6}
        if !click{weight+=2}
        return weight
    }
    func matches(_ img:CGImage)->[CGPoint] {
        let req=VNRecognizeTextRequest()
        req.recognitionLevel = .accurate;req.recognitionLanguages=QuickLabel.languages;req.usesLanguageCorrection=false
        do{try VNImageRequestHandler(cgImage:img).perform([req])}catch{return []}
        var hits=[CGPoint]()
        for row in req.results ?? []{
            guard let text=row.topCandidates(1).first else{continue}
            let value=Self.labelText(text.string)
            let names=["새채팅","새대화","newchat"]
            guard value==name || (names.contains(value) && names.contains(name)) else{continue}
            if click && text.confidence<0.28{continue}
            hits.append(CGPoint(x:row.boundingBox.midX*1000,y:(1-row.boundingBox.midY)*1000))
        }
        return hits
    }
    func locate(_ img:CGImage)->CGPoint?{
        let hits=matches(img)
        return hits.count==1 ? hits[0]:nil
    }
}

nonisolated struct SidebarText {
    let title:String
    let box:CGRect
    static func exact(_ rows:[SidebarText])->CGPoint?{
        let candidates=rows.filter{item in
            let b=item.box
            guard ["새채팅","새대화","newchat"].contains(item.title),
                (20...115).contains(b.minX),b.width<120,b.height<38,b.midY>30,b.midY<220 else{return false}
            return rows.contains{row in
                let gap=row.box.midY-b.midY
                return gap>18 && gap<76 && abs(row.box.minX-b.minX)<12
            }
        }
        guard candidates.count==1 else{return nil}
        let b=candidates[0].box
        return CGPoint(x:b.midX,y:b.midY)
    }
    static func read(_ image:CGImage,_ size:CGSize)->CGPoint?{
        let req=VNRecognizeTextRequest()
        req.recognitionLanguages=QuickLabel.languages;req.usesLanguageCorrection=false
        do{try VNImageRequestHandler(cgImage:image).perform([req])}catch{return nil}
        let rows:[SidebarText]=(req.results ?? []).compactMap{item in
            guard let c=item.topCandidates(1).first else{return nil}
            let b=item.boundingBox
            let title=QuickLabel.labelText(c.string)
            return SidebarText(title:title,box:CGRect(x:b.minX*size.width,y:(1-b.maxY)*size.height,width:b.width*size.width,height:b.height*size.height))
        }
        return exact(rows)
    }
}
func findChatControl(preferred:pid_t?) async throws ->(Target,CGPoint)?{
    let apps=NSWorkspace.shared.runningApplications.filter{["com.openai.codex","com.openai.chat"].contains($0.bundleIdentifier ?? "")}
    let wins=apps.compactMap{Target.find($0.processIdentifier)}
    guard let win=wins.first(where:{$0.pid==preferred}) ?? (wins.count==1 ? wins.first:nil) else{return nil}
    let region=CGRect(x:win.frame.minX,y:win.frame.minY,width:min(300,win.frame.width),height:min(240,win.frame.height))
    guard #available(macOS 15.2, *),bounds.contains(region) else{return nil}
    let image:CGImage=try await withCheckedThrowingContinuation{c in
        SCScreenshotManager.captureImage(in:region){im,err in
            if let im{c.resume(returning:im)}else{c.resume(throwing:err ?? NSError(domain:"Relay",code:1))}
        }
    }
    try Task.checkCancellation()
    let location=await Task.detached(priority:.userInitiated){SidebarText.read(image,region.size)}.value
    try win.check()
    guard let location else{return nil}
    let p=CGPoint(x:region.minX+location.x,y:region.minY+location.y)
    guard Target.find(nil,at:p)?.window==win.window else{return nil}
    return (win,p)
}

/// Resolve complete, explicit navigation requests before screen inference.
/// A single URL-open event creates the destination tab without an empty tab first.
nonisolated struct WebNavigation:Sendable {
    let browser:String?
    let site:String
    let host:String
    let requestsTab:Bool
    let foreground:Bool
    var url:URL{URL(string:"https://"+host+"/")!}
    static let browsers:[(String,String)]=[
        ("구글크롬","com.google.Chrome"),("googlechrome","com.google.Chrome"),
        ("크롬","com.google.Chrome"),("chrome","com.google.Chrome"),
        ("사파리","com.apple.Safari"),("safari","com.apple.Safari"),
        ("브레이브","com.brave.Browser"),("brave","com.brave.Browser"),
        ("파이어폭스","org.mozilla.firefox"),("firefox","org.mozilla.firefox"),
        ("마이크로소프트엣지","com.microsoft.edgemac"),("엣지","com.microsoft.edgemac"),("edge","com.microsoft.edgemac")]
    static let sites:[(String,String,[String])]=[
        ("유튜브 뮤직","music.youtube.com",["유튜브뮤직","유튜브음악","youtubemusic"]),
        ("유튜브","www.youtube.com",["유튜브","youtube","유투브","유튜브홈"]),
        ("구글 지도","maps.google.com",["구글지도","구글맵","googlemaps"]),
        ("구글 드라이브","drive.google.com",["구글드라이브","googledrive"]),
        ("Gmail","mail.google.com",["지메일","gmail","구글메일"]),
        ("구글","www.google.com",["구글","google"]),
        ("네이버","www.naver.com",["네이버","naver"]),
        ("다음","www.daum.net",["다음사이트","다음포털","daum"]),
        ("ChatGPT","chatgpt.com",["chatgpt","챗지피티","챗gpt","챗지피티웹"]),
        ("GitHub","github.com",["github","깃허브","깃헙"]),
        ("Notion","www.notion.so",["노션","notion"]),
        ("위키백과","ko.wikipedia.org",["위키백과","위키피디아","wikipedia"])]
    static func strip(_ input:String,_ pattern:String)->String{
        input.replacingOccurrences(of:pattern,with:"",options:.regularExpression)
    }
    init?(_ raw:String){
        guard raw.count<170 else{return nil}
        var q=raw.precomposedStringWithCompatibilityMapping.lowercased().filter{!$0.isWhitespace}
        q=Self.strip(q,#"[.?!。？！]+$"#)
        q=Self.strip(q,#"^(?:릴레이야?|relay)[,，]?"#)
        q=Self.strip(q,#"^(?:지금|빨리|좀|바로|일단)+"#)
        let lead=q
        let ending=#"(?:열어|열어봐|열어줘봐|띄워|켜|켜봐|틀어|들어가|접속해|실행해|보여줘|접속|이동해|이동|열기|열어다오|켜줘봐|가줘|열어봐줘)(?:줘|줘요|주세요|줄래|줄래요|줄수있어|주시겠어요|주실래요|봐|봐요|주어|줄수있니|줘봐)?$"#
        q=Self.strip(q,ending)
        guard q != lead else{return nil}
        foreground=lead.contains("보여줘") || lead.contains("앞으로")
        q=Self.strip(q,#"(?:으로|로|에|을|를|좀|한번|한번만|바로|앞으로)+$"#)
        var choice:String?
        var hasTab=false
        func consumeBrowser(_ s:String,allowBare:Bool=false)->String{
            for (name,bundle) in Self.browsers where s.hasPrefix(name) {
                let rest=String(s.dropFirst(name.count))
                if (rest.isEmpty && !allowBare) || rest.hasPrefix("."){continue}
                choice=bundle
                return Self.strip(rest,#"^(?:브라우저|앱)?(?:을|를)?(?:실행하고|실행해서|열어서|열고|켜고|켜서|띄우고|띄워서|에서|으로|로|에|의)?(?:그리고|,|，)?"#)
            }
            return s
        }
        func consumeTab(_ s:String)->String{
            let after=Self.strip(s,#"^(?:새로운|신규|새|세)(?:탭|텝|tab)(?:(?:을|를)?(?:하나|한개))?(?:을|를|에서|으로|로|에다가|에다|에)?(?:열어가지고|열어서|열어주고|열고나서|열고서|열고|열어놓고|열어|띄우고|띄워서|켜고|켜서|만들어서|만들고|추가해서|추가하고|연다음에|연다음|연후에|연후)?(?:거기에서|거기에|그리고|,|，)?"#)
            if after != s {hasTab=true}
            return after
        }
        q=consumeTab(q)
        q=consumeBrowser(q)
        q=consumeTab(q)
        q=Self.strip(q,#"^(?:그리고|거기에|거기서|바로|좀|,|，)+"#)
        if let idx=q.range(of:#"(?:을|를)?(?:(?:구글)?크롬|googlechrome|chrome|사파리|safari|브레이브|brave|파이어폭스|firefox|엣지|edge|새탭|새로운탭)(?:에서|에|으로|로|을|를|새탭|새로운탭|하나)*$"#,options:.regularExpression) {
            let suffix=String(q[idx])
            var tail=Self.strip(suffix,#"^(?:을|를)"#)
            if !tail.isEmpty && idx.lowerBound != q.startIndex {
                let old=choice
                tail=consumeTab(tail)
                tail=consumeBrowser(tail,allowBare:true)
                tail=consumeTab(tail)
                guard tail.isEmpty,old==nil || old==choice else{return nil}
                q=String(q[..<idx.lowerBound])
            }
        }
        q=Self.strip(q,#"(?:홈페이지|웹사이트|메인페이지|사이트|페이지|홈화면|주소|을|를|좀|한번)+$"#)
        q=Self.strip(q,#"^https?://"#)
        q=Self.strip(q,#"/$"#)
        guard !q.isEmpty else{return nil}
        if let (name,address,_)=Self.sites.first(where:{$0.2.contains(q) || $0.1==q || $0.1=="www."+q}) {
            // An unqualified app name can refer to an installed Mac app.
            guard choice != nil || hasTab || !["노션","챗지피티","챗gpt","chatgpt","notion"].contains(q) else{return nil}
            site=name;host=address
        }else{
            // Only a public DNS name explicitly named by the user, no credentials,
            // URL parameters, arbitrary schemes or links taken from the display.
            guard q.count<=100,q.range(of:#"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$"#,options:.regularExpression) != nil,
                  !q.hasSuffix(".local"),!q.hasSuffix(".internal"),!q.hasSuffix(".localhost") else{return nil}
            host=q;site=q
        }
        browser=choice
        requestsTab=hasTab
    }
}

/// Whole utterances only. No app name, path or launch option comes from a screenshot.
nonisolated struct ApplicationRequest:Sendable {
    let bundle:String
    let newTab:Bool
    static let aliases:[String:String]={
        var map=Dictionary(uniqueKeysWithValues:WebNavigation.browsers)
        for (id,names) in [
            ("com.apple.finder",["파인더","finder"]),
            ("com.apple.systempreferences",["설정","시스템설정","시스템환경설정","systemsettings"]),
            ("com.apple.calculator",["계산기","calculator"]),
            ("com.apple.Notes",["메모","메모장","notes"]),
            ("com.apple.TextEdit",["텍스트편집기","textedit"]),
            ("com.apple.Terminal",["터미널","terminal"]),
            ("com.apple.Preview",["미리보기","preview"]),
            ("com.apple.ActivityMonitor",["활성상태보기","activitymonitor"]),
            ("com.apple.iCal",["캘린더","달력","calendar"]),
            ("com.apple.Music",["애플뮤직","애플의뮤직","애플음악","applemusic","음악앱","뮤직앱","뮤직","music"]),
            ("com.apple.Photos",["사진앱","photos"]),
            ("com.apple.mail",["메일앱","메일","mail"]),
            ("com.apple.reminders",["미리알림","reminders"]),
            ("com.apple.AppStore",["앱스토어","appstore"]),
            ("com.openai.chat",["챗지피티","챗지피티앱","챗gpt","chatgpt","채팅지피티","쳇gpt","챗지피티앱","챗지피티이","챗쥐피티","채지피티"]),
            ("com.openai.codex",["코덱스","codex"]),
            ("notion.id",["노션","notion"]),
            ("com.microsoft.VSCode",["비주얼스튜디오코드","브이에스코드","vscode"]),
            ("com.hnc.Discord",["디스코드","discord"]),
            ("com.kakao.KakaoTalkMac",["카톡","카카오톡","kakaotalk"])
        ] {for name in names{map[name]=id}}
        // Only exact, unambiguous .app names from standard install folders.
        // ChatGPT now ships with com.openai.codex on some installations.
        var found=[String:Set<String>]()
        for dir in ["/Applications","/System/Applications","/System/Applications/Utilities"]{
            let urls=(try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:dir),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
            for url in urls where url.pathExtension=="app" {
                let name=QuickLabel.normalize(url.deletingPathExtension().lastPathComponent)
                guard name.count>1,let id=Bundle(url:url)?.bundleIdentifier,id != "studio.relay.desktop",
                      url.resolvingSymlinksInPath().path==url.path else{continue}
                found[name,default:[]].insert(id)
            }
        }
        for (name,ids) in found where ids.count==1 && map[name]==nil {map[name]=ids.first}
        if found["chatgpt"]==Set(["com.openai.codex"]){
            for key in Array(map.keys) where map[key]=="com.openai.chat"{map[key]="com.openai.codex"}
        }
        return map
    }()
    static let ordered=aliases.keys.sorted{$0.count>$1.count}
    init?(_ raw:String){
        guard raw.count<=96 else{return nil}
        var q=raw.precomposedStringWithCompatibilityMapping.lowercased().filter{!$0.isWhitespace}
        func strip(_ pat:String){q=q.replacingOccurrences(of:pat,with:"",options:.regularExpression)}
        strip(#"[.!?~。！？…]+$"#)
        strip(#"^(?:릴레이야?|릴레야|relay)[,，]?"#)
        strip(#"^(?:지금|빨리|바로|일단|다시|한번|좀|제발|혹시|먼저)+[,，]?"#)
        let before=q
        strip(#"(?:열어|열기|실행해|실행시켜|실행|켜|켜기|띄워|띄우기|불러와|보여줘|가져와|전환해|시작해|활성화해)(?:줘|주어|줘요|주세요|봐|봐줘|줘봐|봐요|줄래요?|줄수있어|줄수있니|주시겠어요|주실래요|줘볼래)?$"#)
        if q==before {
            guard q.hasPrefix("open") else{return nil}
            q.removeFirst(4)
        }
        strip(#"(?:을|를|좀|한번|만|바로|다시|빨리|앞으로|지금|하나|으로|로)+$"#)
        let tab=q.range(of:#"(?:새로운|새|신규)(?:탭|텝|tab)$"#,options:.regularExpression)
        newTab=tab != nil
        if let tab {q=String(q[..<tab.lowerBound]);strip(#"(?:에서|에|으로|로|의|열고|열어서|켜서|켜고)$"#)}
        if Self.aliases[q]==nil {strip(#"(?:브라우저|어플리케이션|애플리케이션|어플|앱|창)$"#)}
        guard let id=Self.aliases[q],!newTab || WebNavigation.browsers.contains(where:{$0.1==id}) else{return nil}
        bundle=id
    }
}

/// A named app scopes a normal visual click. The label comes from the user's
/// instruction, never from any chat message or predicted screen coordinate.
/// Normalize directions to visible labels. An ambiguous speech ending can
/// trigger visual search only, never arbitrary text entry or a model action.
nonisolated struct NavigationTarget {
    let instruction:String
    let exact:Bool
    init?(_ raw:String){
        var q=QuickLabel.normalize(raw.precomposedStringWithCompatibilityMapping)
        guard !q.isEmpty,q.count<110, !["말고","않아","하지마","클릭하지","누르지","보내","삭제","구매","결제","인증","승인","허용","로그인","메시지","전화","카톡해","시키","달라","해보자","가는법","예를들","폐기"].contains(where:q.contains),
              !raw.hasPrefix("'"),!raw.hasPrefix("\""),!raw.hasPrefix("“") else{return nil}
        q=q.replacingOccurrences(of:"^(?:릴레이야?|릴레야|relay|지금|빨리|일단|다시|좀|제발)+",with:"",options:.regularExpression)
        let original=q
        q=q.replacingOccurrences(of:#"(?:쪽으로|으로|로|에)?(?:좀|한번|다시|바로)?(?:들어가|이동해|이동시켜|이동|넘어가|돌아가|가)(?:봐줘|보자|봐요|봐|과|바|화|줘요|줘봐|줘|죠|주어|주세요|줄래|줄래요|줄수있어|보라고|보라니까)?$"#,with:"",options:.regularExpression)
        let typed=q != original
        q=q.replacingOccurrences(of:#"(?:플레이리스트|재생목록|목록|페이지|쪽|을|를|좀|한번)+$"#,with:"",options:.regularExpression)
        let favorites=["즐겨찾는노래","즐겨찾기한노래","즐겨찾은노래","즐겨찾기노래","즐겨찾는음악","favoritesongs"]
        let library=favorites.contains(q)
        let visual=original.hasSuffix("가과") || original.hasSuffix("가바") || original.hasSuffix("가화") || original.hasSuffix("가죠")
        if ["애플뮤직폼","애플의뮤직폼","애플뮤직홈","애플의뮤직홈"].contains(original) {
            instruction="애플뮤직홈눌러줘";exact=true;return
        }
        guard (typed || library),q.count>0,q.count<=58,
            q.range(of:"^(?:집|학교|학원|잠깐|지금|거기|이거|저거|그거|저기|여기|어디|왜|너|우리|나도|나랑|엄마|아빠|형|밥|병원|식당|편의점|화장실|밖|같이|먼저|방에|내일|버스|오늘|빨리|아까|나중에)|하는건|인것|인가$|나$|야$|했|하러|갈까|일까|뭐야|아닌|있는것|그런|그냥|따라서|뭐라|물어|친구|얘기|생각|싶어|목소리",options:.regularExpression)==nil else{return nil}
        let cue=q.range(of:"음악|뮤직|노래|재생목록|보관함|즐겨찾|앨범|아티스트|홈$|탭$|설정|메뉴|화면|사이드바|목록|페이지|파일|폴더|채팅|대화|검색|버튼|인기차트|저장함|라디오|플레이리스트|라이브러리|보관함|동영상|다운로드|코드리뷰|플러그인|로비|스페이스|결과물|새로운|기록|방문기록",options:.regularExpression) != nil
        guard cue || ApplicationRequest.ordered.contains(where:{q.hasPrefix($0)}) else{return nil}
        if library {q="애플뮤직즐겨찾는노래"}
        guard !q.isEmpty else{return nil}
        instruction=q+"눌러줘";exact=visual || library
    }
}

nonisolated struct VisibleRequest:Sendable {
    let app:ApplicationRequest
    let instruction:String
    init?(_ raw:String){
        guard raw.count<160,!raw.hasPrefix("“"),!raw.hasPrefix("\""),WebNavigation(raw)==nil else{return nil}
        var q=QuickLabel.normalize(raw.precomposedStringWithCompatibilityMapping)
        q=q.replacingOccurrences(of:"^(?:릴레이야?|릴레야|relay|지금|빨리|일단|좀|다시|바로|먼저)+",with:"",options:.regularExpression)
        guard let key=ApplicationRequest.ordered.first(where:{q.hasPrefix($0)}),
              let request=ApplicationRequest(key+"열어") else{return nil}
        q.removeFirst(key.count)
        q=q.replacingOccurrences(of:#"^(?:앱|창|어플)?(?:에서|으로|에|의|을|를)?(?:열어서|열고|켜고|켜서|들어가서|띄우고|띄워서|가서|실행해서|실행하고|있는)?"#,with:"",options:.regularExpression)
        q=q.replacingOccurrences(of:#"^(?:그리고|그다음|들어가서|에있는|에보이는|있는|보이는|왼쪽에있는)"#,with:"",options:.regularExpression)
        guard !q.isEmpty,!q.contains("말고"),!q.contains("하지마"),!q.contains("누르지"),!q.contains("마세요") else{return nil}
        let original=q
        q=q.replacingOccurrences(of:#"(?:으로|로|에)(?:가|가줘|가죠|가봐|이동|이동해|이동해줘|들어가|들어가줘)$"#,with:"눌러줘",options:.regularExpression)
        q=q.replacingOccurrences(of:#"(?:선택해|클릭해|클릭|눌러|열어|펼쳐)(?:줘|주세요|줘요|봐|줄래요?|봐줘|줘봐|줄수있어|주어)?$"#,with:"눌러줘",options:.regularExpression)
        if original==q && ["홈","home","라이브러리","검색","보관함","라디오","새로운음악","새채팅","설정","사이드바","앨범","아티스트"].contains(q){q+="눌러줘"}
        guard !q.hasPrefix("말고"),let label=QuickLabel(q),label.click,!["여기","거기","이거","저거"].contains(label.name) else{return nil}
        app=request;instruction=q
    }
}

/// An instruction in another language, rewritten into the form the rules above read.
/// Korean, and anything that is not a known instruction, comes back as nil.
nonisolated func canonical(_ raw:String)->String?{
    guard let (called,parsed)=Lingua.parse(raw) else{return nil}
    let body:String
    switch parsed {
    case .text(let text):body=text
    case .go(let place):
        let open=place+" 열어 줘"
        body=WebNavigation(open) != nil || ApplicationRequest(open) != nil ? open:place+" 눌러 줘"
    case .scoped(let app,let label,let plain):
        body=ApplicationRequest(app+" 열어") != nil ? app+"에서 "+label+" 눌러 줘":plain
    }
    return called ? "relay, "+body:body
}

/// Track attempts separately from changes that were actually observed.
struct ProgressLog {
    var observed=[String]()
    var pending:Step?
    var alternatives=0
    var attempted=0
    var settled=false
    mutating func record(_ step:Step,changed:Bool) {
        attempted+=1
        pending=step
        settled=changed
        alternatives=0
        if changed {observed.append(step.description)}
    }
    func repeated(_ next:Step)->Bool {
        guard let last=pending,last.action==next.action, !["scroll","hscroll"].contains(next.action) else{return false}
        if ["key","type"].contains(next.action){return last.text==next.text}
        if ["click","right","double","middle"].contains(next.action),let x=next.x,let y=next.y,let a=last.x,let b=last.y{
            return abs(x-a)<18 && abs(y-b)<16
        }
        return last.description==next.description
    }
    var hint:String{
        guard alternatives>0 || (pending != nil && !settled) else{return ""}
        let status=settled ? "Screen changed. That step was performed. Find the next unfinished step. If the goal is reached return done." :
            "No visible result confirmed yet. Inspect this new frame and choose a different visible route, such as a menu or a supported shortcut."
        return "Observation: "+status+" Last attempt: "+String((pending?.description ?? "").prefix(120))+". Do not repeat it. Never act on a message quoting the user."
    }
}

/// Split only fully specified visual clicks. Each item is grounded from
/// another live frame, so the preceding button cannot become the next target.
nonisolated struct ClickSeries {
    let items:[String]
    init?(_ raw:String){
        let q=QuickLabel.normalize(raw)
        let separated=q.replacingOccurrences(of:#"(?:클릭하고나서|클릭한뒤에?|클릭한다음에?|클릭해서|클릭하고|클릭후에?|누르고나서|누르고|누른뒤에?|누른후에?|누른다음에?)(?:그리고|그다음에?|이어서)?"#,with:"눌러줘|",options:.regularExpression)
        let split=separated.components(separatedBy:"|")
        guard (2...8).contains(split.count),!raw.contains("|"),!q.contains("말고"),!q.contains("하지"),
              !q.contains("누르지"),split.allSatisfy({phrase in
                  guard let name=QuickLabel(VisibleRequest(phrase)?.instruction ?? phrase),name.click,!name.descriptive else{return false}
                  return DesktopGesture(phrase)==nil && !CommandLimit(phrase).newChat && !phrase.contains("설정") && !phrase.contains("독바") && !phrase.contains("도크")
              }) else{return nil}
        items=split
    }
}

nonisolated struct CommandLimit {
    let budget:Int
    let doubleAllowed:Bool
    let newChat:Bool
    let clickOnly:Bool
    var used=0
    var clicks=[(Int,Int)]()
    init(_ goal:String){
        let q=QuickLabel.normalize(goal)
        newChat=["새채팅","새대화","새로운채팅","새로운대화","newchat","세채팅","새체팅"].contains{q.contains($0)}
        doubleAllowed = !newChat && ["더블클릭","두번클릭","두번눌","더블탭","doubleclick"].contains{q.contains($0)}
        let sequence=["클릭하고","누르고","누른후","누른다음","한다음","클릭후","열고","열어서","클릭해서","입력하고","그리고","차례로","순서대로","한뒤","한다음","까지해"].contains{q.contains($0)}
        budget=sequence ? 8:1
        clickOnly = !sequence && DesktopGesture(goal)==nil && (newChat || q.contains("클릭") || q.contains("눌러") || q.contains("누르"))
    }
    var complete:Bool{used>=budget}
    mutating func take(_ s:Step)->Bool{
        guard !complete else{return false}
        if clickOnly && !["click","double","right"].contains(s.action){return false}
        if s.action=="double" && !doubleAllowed{return false}
        if ["click","double","right"].contains(s.action),let x=s.x,let y=s.y{
            if clicks.contains(where:{abs($0.0-x)<18 && abs($0.1-y)<16}){return false}
            clicks.append((x,y))
        }
        used+=1
        return true
    }
}
/// Compute metric conversions exactly on the Mac before any model request.
nonisolated enum MetricQuestion {
    private static let units:[(Int,Decimal,String,[String])]=[
        (0,1,"mg",["밀리그램","밀리그람","mg"]),
        (0,1000,"g",["그램","그람","g"]),
        (0,1000000,"kg",["킬로그램","키로그램","킬로그람","키로그람","킬로","키로","kg"]),
        (0,1000000000,"t",["톤","t"]),
        (1,1,"mm",["밀리미터","밀리메터","mm"]),
        (1,10,"cm",["센티미터","센티메터","센치","센티","cm"]),
        (1,1000,"m",["미터","메터","m"]),
        (1,1000000,"km",["킬로미터","키로미터","킬로메터","km"]),
        (2,1,"mL",["밀리리터","밀리리타","ml"]),
        (2,1000,"L",["리터","리타","l"]),
        (3,1,"초",["초"]), (3,60,"분",["분"]), (3,3600,"시간",["시간"]), (3,86400,"일",["일","하루"])
    ]
    static func number(_ text:String)->Decimal?{
        if text.range(of:#"^[0-9]{1,15}(?:\.[0-9]{1,12})?$"#,options:.regularExpression) != nil{
            return Decimal(string:text,locale:Locale(identifier:"en_US_POSIX"))
        }
        let digits=Array("영일이삼사오육칠팔구")
        let bases:[Character:Int]=["십":10,"백":100,"천":1000,"만":10000]
        var sum=0,part=0,n=0,prev=10000
        guard !text.isEmpty,text.count<=12 else{return nil}
        for ch in text{
            if let i=digits.firstIndex(of:ch){guard n==0 else{return nil};n=i;continue}
            guard let b=bases[ch] else{return nil}
            if b==10000{guard sum==0 else{return nil};sum=max(1,part+n)*b;part=0;prev=10000}
            else{guard b<prev else{return nil};part+=max(1,n)*b;prev=b}
            n=0
        }
        return Decimal(sum+part+n)
    }
    static func answer(_ raw:String)->String?{
        guard raw.count<120 else{return nil}
        var q=raw.precomposedStringWithCompatibilityMapping.lowercased().filter{!$0.isWhitespace}
        q=q.replacingOccurrences(of:#"[?!。？！.]+$"#,with:"",options:.regularExpression)
        q=q.replacingOccurrences(of:#"^(?:릴레이야?|relay)[,，]?"#,with:"",options:.regularExpression)
        let alternatives=units.flatMap{$0.3}.sorted{$0.count>$1.count}.joined(separator:"|")
        guard let m=DesktopGesture.parts(q,#"^((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?|[영일이삼사오육칠팔구십백천만]+)(\#(alternatives))(?:은|는|이|가|을|를|이면|하면)?(?:도대체|대략|약)?(?:몇|몇개|얼마나|얼마|몇으로)?(\#(alternatives))(?:단위)?(?:으)?(?:로|가|이|은|는)?(?:환산하면|바꾸면|변환하면|바꿔|환산해|변환해|변환|환산|계산해|하면|해)?(?:얼마|몇|되는거|되는거야|되나요|나와|돼|돼요|인지|일까|일까요|이죠|죠|인가요|야|이야|이지|지|이니|니|이에요|예요|임|인가|인가요|이라고|냐)?(?:알려줘|알려주세요|줘|줘요|주세요)?$"#),
              let n=number(m[0].replacingOccurrences(of:",",with:"")),
              let from=units.first(where:{$0.3.contains(m[1])}),let to=units.first(where:{$0.3.contains(m[2])}),from.0==to.0 else{return nil}
        let value=n*from.1/to.1
        var result=Decimal(),unrounded=value
        NSDecimalRound(&result,&unrounded,8,.plain)
        let out=result==value ? " = ":" ≈ "
        return NSDecimalNumber(decimal:n).stringValue+" "+from.2+out+NSDecimalNumber(decimal:result).stringValue+" "+to.2
    }
}

/// Questions resolve to text here, before a planner can be asked for input events.
nonisolated struct BriefQuery {
    let screen:Bool
    let local:String?
    let followup:Bool
    let handsFree:Bool
    let calculate:Bool
    static func greeting(_ phrase:String)->String? {
        let q=QuickLabel.normalize(phrase).filter{!$0.isPunctuation && $0 != "~"}
        switch q {
        case "릴레이","릴레이야","릴레야","야릴레이","relay","여보세요","저기요":return "네, 듣고 있어요."
        case "안녕","안뇽","릴리안녕","안녕하세요","안녕하시오","안녕하십니까","안녕하세용","하이","헬로","헬로우","hi","hello","안녕릴레이","안녕릴레이야","릴레이안녕","릴레이야안녕","릴레이안녕하세요","반가워","반갑습니다":return "안녕하세요. 무엇을 도와드릴까요?"
        case "잘들려","잘들려요","들려","들리니","내말들려","내말잘들려","제말들리세요","내목소리들려","내말들리니","듣고있어","듣고있니","듣고있나요","마이크테스트","음성인식테스트","테스트하나둘셋":return "네, 잘 들려요."
        case "누구야","넌누구야","너누구야","너는누구야","이름이뭐야","네이름이뭐야","너이름이뭐야":return "저는 Mac에서 화면을 보고 도와드리는 릴레이예요."
        case "뭐할수있어","뭘할수있어","어떤기능이있어","뭐해","뭐하고있어":return "화면에서 버튼을 찾고, 클릭하거나 드래그할 수 있어요. 질문과 계산도 돼요."
        case "감사합니다","고마워","고마워요","땡큐":return "천만에요."
        default:return nil
        }
    }
    static func factual(_ raw:String)->Bool{
        let q=QuickLabel.normalize(raw)
        func has(_ p:String)->Bool{q.range(of:p,options:.regularExpression) != nil}
        guard (3...190).contains(q.count),!has("^(?:아까|메뉴뭐야|(?:아|아이|어|야|아니)(?:이거|저거|여기|거기)|이거|저거|그거|이게|그게|저게|저기|여기|거기|걔|그사람|내가|나는|너는|너|넌|니가|우리|다들|뭐해|지금뭐|지금여기|오늘저녁|오늘학교|왜이래)|밥먹|뭐먹|뭐하|언제와|몇시에와|볼까|할까|했어|학교몇시|어디서샀|어디뒀|같아|맞지|눌러|클릭해|열어줘|하지마") else{return false}
        if has("^[가-힣a-z0-9]{1,30}(?:은|는|이|가)[가-힣a-z0-9]{2,40}(?:이야|야|인가요|맞아|인가|인가요|니|나요|이니|냐)$") &&
            (raw.hasSuffix("?") || raw.hasSuffix("？") || has("인가요|이야|이니|나요")){return true}
        if has("^(what|why|who|when|where|which|how|tellme|explain)") {return true}
        if has("(?:어디|누구|언제|뭐|무엇|얼마|몇[가-힣]{0,6}|어느나라|무슨뜻|무슨의미|뭔뜻|뭔가|무슨색|무슨요일|어떤거|어떤것|몇살)(?:야|이야|니|이니|지|이지|임|인가요|예요|이에요|인가|일까|일까요|죠|이죠|냐|에요|이냐|인지|인지알려줘|인지알려주세요|야알려줘|나와|돼|야해|짜리야|있어|있나요|있니|걸려|되나요|해|도야|라고해|하는곳이야|되니|인거야)?$"){return true}
        if has("왜|어떻게|얼마나|무슨|어느|어떤|몇|무엇|언제|누가|어디|뭐가|차이|원리|이유|의미|정의|영어로|한국어로") &&
           has("(?:야|니|까|지|나|죠|돼|나요|요|해|줘|어|아|해줘|다는거야|건데|인지|거임|원리|설명|차이|뜻|정의)$"){return true}
        return has("(?:에대해|에대해서|에관해|뜻을|의미를|차이를|원리를|방법을|쉽게|간단히|간단하게|한줄로)?(?:설명해줘|알려줘|알려주세요|번역해줘|설명해주세요|요약해줘|뭔지알려줘|말해줘)$") && q.count>5
    }
    static func needsCalculator(_ raw:String)->Bool {
        let q=raw.precomposedStringWithCompatibilityMapping.lowercased().filter{!$0.isWhitespace}
        func has(_ pattern:String)->Bool{q.range(of:pattern,options:.regularExpression) != nil}
        if has("(클릭|눌러|붙여넣|입력해|타이핑|스크롤|드래그|밝기|음량|볼륨|바꿔|조절해|설정해|맞춰|확대해|축소해|열어|띄워|설명해|사용법|뭐하는|더하기버튼|플러스버튼|계산기앱|계산기아이콘)"){return false}
        if has("^(거기에|거기서|거기다|그결과에|그값에|그거에|아까답에|이어서|ans|방금답에|이전결과)") && has("[0-9+*/×÷^-]|곱해|나눠|더해|빼줘|배|제곱"){return true}
        if has("^[0-9.,+*/()×÷^%=−x?-]+$") && has("[0-9]") && has("[+*/×÷^%x−-]"){return true}
        if has("더하기|빼기|나누기|곱하기|플러스|마이너스|제곱|분의|루트|곱해|더해|빼줘|나눠|괄호열|sqrt|[0-9][0-9.]*[+*/×÷^x−-][0-9(]|[0-9]의[0-9]+승") && has("[0-9영일이삼사오육칠팔구십백천만억]|화면|여기|금액|가격|숫자|합계"){return true}
        if has("계산|합계|총액|합쳐|총얼마|다합|할인|부가세|퍼센트|[0-9]%|[0-9]프로|[0-9]원.*얼마|[0-9]원.*개|[0-9]배") && has("[0-9]|[일이삼사오육칠팔구십백천만억]|화면|여기|보이는|가격|숫자|금액"){return true}
        return false
    }
    init?(_ raw:String,now:Date=Date()){
        let q=QuickLabel.normalize(raw)
        guard !q.isEmpty else{return nil}
        if let reply=Self.greeting(raw) ?? MetricQuestion.answer(raw) {
            calculate=false;local=reply;handsFree=true;followup=false;screen=false
            return
        }
        calculate=Self.needsCalculator(raw)
        if calculate{
            local=nil;handsFree=true;followup=false
            screen=q.range(of:"화면|사진속|보이는|표에|여기있는|이표|이영수증|이숫자|선택한금액",options:.regularExpression) != nil
            return
        }
        func has(_ pattern:String)->Bool{q.range(of:pattern,options:.regularExpression) != nil}
        let ui=has("메뉴|버튼|아이콘|링크|탭|설정|입력창|사이드바|도크|코덱스|codex|검색|새채팅|새대화|파인더|폴더|클릭|커서|스크롤|드래그")
        let screenCue=has("지금보|여기|저기|화면|이창|이앱|이페이지|이문서|이메시지|이내용|이그림|이사진|현재창|이표|보이는|써있|적혀|쓰여|저버튼|이거|이게|이건|이것|저거|저게|저건|무슨오류|에러메시지|무슨창|지금무슨앱|선택된")
        let follow=has("^(그거|그게|그건|그것|그럼|그러면|좀더|다시말해|더짧게|한줄로|왜$)")
        let locate=has("어디야|어디있|어디에있|어딨|어딘지|어딨어|위치만|위치알려|찾아줘|가리켜|표시해|동그라미|네모로|화살표로")
        let explicitAct=has("(눌러|클릭|클릭해|켜|꺼|열어|이동해|바꿔|드래그해|드롭해|끌어|옮겨|닫아|스크롤해|스크롤|내려|올려|복사해|붙여넣어|입력해|선택해|실행해|조절해|보여|가리켜|표시해|찾아|해봐|읽어내려)(줘|줘요|주세요|줄래|줄래요|줄수있어|주겠어|주실래요|봐|봐줘|봐요|해줘|해봐|줘봐)?$")
        let explanation=has("누르면|클릭하면|눌러도|클릭해도|해도돼|해도되|해야돼|해야해|어떻게|어떤|왜|뭐지|무슨|어떡|방법|뜻|사용법|뭔지|뭐하는|몇개|차이|차이가|궁금|가능해|설명|요약|해석|번역|알려줘|원리|의미|뭐라고|몇시|몇분|며칠|무슨요일|얼마|계산")
        if locate && (ui || has("위치만|가리켜|표시해|찾아줘|어딨어|어디있어|화살표로|동그라미|네모로")) && !has("하면|누르면|어떻게|왜|무슨|설명|사용법|뭐라고|몇개|뭐야"){return nil}
        if explicitAct && !has("어떻게|왜|누르면|클릭하면|해도돼|해야해|방법|사용법|설명|요약|번역|뭐라고|뭐하는|얼마|뭔지|몇개|뜻이"){return nil}
        let factual=Self.factual(raw)
        let punctuation=raw.trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("?") || raw.hasSuffix("？")
        let ending=has("(뭐야|뭐예요|뭐에요|뭐냐|뭐임|뭔데|뭔가요|뭐지|뭔뜻이야|어디야|어때|어때요|맞아|맞나요|알아|보여요|보이니|보여|인가요|되나요|할까요|할까|될까|있나요|있니|얼마야|몇이야|알려줘|알려주세요|설명해줘|정리해줘|요약해줘|번역해줘|간단히|한줄로|더짧게|왜)$")
        let general=has("^(what|why|when|who|which|where|how|explain|summarize|tellme|누가|누구|언제|어느|왜|뭐가|몇시|어떻게|이유가|무엇)")
        let equation=has("^[0-9]+([+*/×÷-]|곱하기|더하기|빼기|나누기)[0-9]+(은|는|이|가)?(얼마|몇|뭐)?(야|이야|지)?$")
        guard factual || punctuation || ending || general || equation || (explanation && !explicitAct && has("(돼|돼요|되니|건데|어|어줘|니|야|지|임|좀|줘|주세요|해|해줘|해봐|할래|되나|거야|것같아|바람|있다|차이|방법|뜻|원리|사용법|요약|설명|해석|번역|정리|몇시)$")) else{return nil}
        followup=follow
        var immediate:String?
        if has("^(지금|현재|오늘|오늘은|지금은)?(몇시|시간|현재시간|몇시몇분)(이야|야|지|야지|예요|인가요|알려줘|알려주세요|좀알려줘)?$"){
            let df=DateFormatter()
            if Lang.korean{df.locale=Locale(identifier:"ko_KR");df.dateFormat="a h시 mm분";immediate=df.string(from:now)+"이에요."}
            else{df.locale=Locale(identifier:Lang.code);df.timeStyle = .short;df.dateStyle = .none;immediate=df.string(from:now)}
        }else if has("^(오늘|오늘은|지금|현재)?(날짜|며칠|무슨요일|몇월며칠)(이야|야|지|예요|인가요|알려줘|알려주세요)?$"){
            let df=DateFormatter()
            if Lang.korean{df.locale=Locale(identifier:"ko_KR");df.dateFormat="M월 d일 EEEE";immediate=df.string(from:now)+"이에요."}
            else{df.locale=Locale(identifier:Lang.code);df.dateStyle = .full;df.timeStyle = .none;immediate=df.string(from:now)}
        }else if has("^(독에있는|도크의|dock의|dock에있는)?(시스템)?설정(버튼|아이콘)?(을|를)?(누르면|클릭하면|열면)"){
            immediate="Mac의 시스템 설정이 열려요."
        }else if has("^새채팅(버튼|아이콘)?(을|를)?(누르면|클릭하면)"){
            immediate="새 대화가 열려요."
        }else if has("^(가상)?(마우스)?커서(는|가)?(왜)?(안보|어떻게보|언제보|왜안보)"){
            immediate="가상 커서는 조작할 때만 나타나요. 클릭하면 물결이 퍼진 뒤 사라져요."
        }else if has("^(지금|현재|지금쓰는|현재쓰는)?(음성인식|받아쓰기)(에|은|하는|쓰는)?(무슨|어떤)?모델"){
            immediate="Cohere Transcribe 2.0 Nano 450M, 양자화 없는 BF16을 써요."
        }
        local=immediate
        screen=immediate == nil && !equation && (screenCue || (ui && !has("방법|사용법|뜻|원리|단축키|어떻게해|차이|정의|드래그앤드롭이뭐|드래그앤드롭이란|스크롤이뭐")))
        handsFree=screen || ui || equation || immediate != nil || has("알려줘|알려주세요|설명해줘|요약해줘|계산해줘|번역해줘|한줄로정리|수도는|수도가|무슨뜻|몇곱하기|몇더하기|몇빼기|나누기|곱하기|더하기|단축키|사용법|차이가뭐")
    }
}

/// Commands with unambiguous mechanics are resolved locally. A model may
/// locate a drawn control, but cannot replace a gesture with a different action.
nonisolated struct DesktopGesture {
    var action:String
    var anchor=""
    var destination=""
    var steps=0
    var key=""
    var modifier=""
    var edge=""
    static let shortcuts:[String:String]=[
        "복사":"copy","복사해":"copy","붙여넣기":"paste","붙여넣어":"paste","잘라내기":"cut","잘라내":"cut",
        "전체선택":"select_all","모두선택":"select_all","실행취소":"undo","되돌려":"undo","다시실행":"redo",
        "저장":"save","저장해":"save","페이지에서찾기":"find","검색창단축키":"find","주소창선택":"location",
        "주소표시줄선택":"location","새탭":"new_tab","새탭열어":"new_tab","다음탭":"next_tab","이전탭":"prev_tab","다음탭으로":"next_tab","이전탭으로":"prev_tab",
        "뒤로가":"back","뒤로가기":"back","앞으로가기":"forward","새로고침":"reload","새로고쳐":"reload",
        "확대":"zoom_in","축소":"zoom_out","확대초기화":"zoom_reset","원래크기로":"zoom_reset",
        "맨위로":"top","맨아래로":"bottom","맨끝으로":"bottom","맨위로스크롤":"top","맨아래로스크롤":"bottom",
        "맨위로올려":"top","맨아래로내려":"bottom","페이지업":"page_up","페이지다운":"page_down",
        "한페이지위로":"page_up","한페이지아래로":"page_down","엔터":"enter","리턴":"enter","enter":"enter",
        "백스페이스":"backspace","탭키":"tab","탭":"tab","쉬프트탭":"shift_tab","시프트탭":"shift_tab","esc":"esc",
        "이스케이프":"esc","스페이스바":"space","홈키":"home","엔드키":"end","위쪽화살표":"up","아래쪽화살표":"down",
        "왼쪽화살표":"left","오른쪽화살표":"right","왼쪽선택":"select_left","오른쪽선택":"select_right",
        "위로선택":"select_up","아래로선택":"select_down",
        "다음곡":"next_track","다음노래":"next_track","다음곡으로":"next_track","다음곡으로넘겨":"next_track","다음곡틀어":"next_track","다음노래틀어":"next_track",
        "다음노래로넘겨":"next_track","다음트랙":"next_track","노래넘겨":"next_track","곡넘겨":"next_track","다음거틀어":"next_track",
        "이전곡":"prev_track","이전노래":"prev_track","이전곡으로":"prev_track","이전곡틀어":"prev_track","이전노래틀어":"prev_track","전곡":"prev_track",
        "이전곡으로넘겨":"prev_track","이전트랙":"prev_track","앞곡":"prev_track",
        "일시정지":"play_pause","재생":"play_pause","음악재생":"play_pause","노래재생":"play_pause","음악틀어":"play_pause","노래틀어":"play_pause",
        "음악멈춰":"play_pause","노래멈춰":"play_pause","음악꺼":"play_pause","노래꺼":"play_pause","음악일시정지":"play_pause","노래일시정지":"play_pause",
        "다시재생":"play_pause","계속재생":"play_pause","재생멈춰":"play_pause","음악정지":"play_pause",
        "볼륨올려":"volume_up","소리올려":"volume_up","소리키워":"volume_up","볼륨키워":"volume_up","볼륨높여":"volume_up","소리크게":"volume_up","볼륨업":"volume_up",
        "볼륨내려":"volume_down","소리내려":"volume_down","소리줄여":"volume_down","볼륨줄여":"volume_down","볼륨낮춰":"volume_down","소리작게":"volume_down","볼륨다운":"volume_down",
        "음소거":"mute","음소거해제":"mute","소리꺼":"mute","소리켜":"mute"]
    static func strip(_ input:String,_ pattern:String)->String{
        input.replacingOccurrences(of:pattern,with:"",options:.regularExpression)
    }
    static func parts(_ q:String,_ pattern:String)->[String]?{
        guard let regex=try? NSRegularExpression(pattern:pattern),let match=regex.firstMatch(in:q,range:NSRange(q.startIndex...,in:q)) else{return nil}
        return (1..<match.numberOfRanges).map{i in Range(match.range(at:i),in:q).map{String(q[$0])} ?? ""}
    }
    init?(_ raw:String){
        let q=QuickLabel.normalize(raw)
        guard !q.isEmpty,!["하지마","말고","누르지","클릭하지","드래그하지","설명해","보여줘","어디야","어떻게","라고했","표시해"].contains(where:q.contains) else{return nil}
        func has(_ p:String)->Bool{q.range(of:p,options:.regularExpression) != nil}
        let clean=Self.strip(q,"(?:좀|해|해봐|봐|해줘|해줄래|줄래|주세요|줘|줘요|줘봐|주라|해줘요|해주세요)+$")
        let stem=Self.strip(clean,"(?:키를|키|을|를|눌러|해|좀)+$")
        if let op=Self.shortcuts[clean] ?? Self.shortcuts[stem] ?? Self.shortcuts[clean.replacingOccurrences(of:"좀",with:"")] {
            action="key";key=op;return
        }
        if has("드래그|드래그앤드롭|드롭|끌어다|끌어서|끌어놓|draganddrop|drag") {
            action="drag"
            let names=Self.strip(clean,"(?:로|으로|까지|에|에다|위에|위로|쪽으로)?(?:드래그앤드롭|드래그해서놓아|드래그해서놔|드래그해|드래그|드롭|끌어다놔|끌어다놓아|끌어놔|끌어놓아|끌어서놓아|draganddrop|drag)$")
            if let pair=Self.parts(names,"^(.+?)(?:에서부터|에서|부터|을|를)(.+)$"){
                anchor=pair[0];destination=pair[1]
            }else if let pair=Self.parts(clean,"^(.+?)(?:을|를)?(?:드래그해서|끌어서|끌어다가|끌어)(.+?)(?:에|으로|로|까지)(?:놓아|놔|놓기|드롭|옮겨|이동)?$"){
                anchor=pair[0];destination=pair[1]
            }
            return
        }
        if has("^(위로|아래로|왼쪽으로|오른쪽으로)(한|두|세|[0-9]+)(줄|칸)$|스크롤|스크로울|scroll|휠을?(굴려|올려|내려)|^(화면|페이지|여기|조금|많이|살짝|한번|두번|세번|위로|아래로|좀|더|밑으로)*(올려|내려)(줘|봐|주세요|줘요|줄래)?$"){
            action="scroll"
            let body=Self.strip(clean,"(?:스크롤|스크로울|scroll|휠|해|굴려|좀)+$")
            let horiz=has("가로|수평|왼쪽으로|오른쪽으로|좌로|우로|왼쪽스크롤|오른쪽스크롤|scroll(left|right)")
            action=horiz ? "hscroll":"scroll"
            let sign=horiz ? (has("왼쪽으로|좌로|왼쪽스크롤|scrollleft") ? 1:-1):(has("위로|위쪽|올려|올라|위스크롤|스크롤위|scrollup") ? 1:-1)
            let n=Self.parts(q,"([0-9]{1,2})(?:줄|칸|번|단계)")?.first.flatMap(Int.init)
            let amount=n ?? (has("한줄|한칸|한번|살짝|조금") ? 1:has("두줄|두칸|두번") ? 2:has("세번|세줄|세칸") ? 3:has("크게|많이|쭉|빠르게") ? 8:4)
            steps=sign*min(8,max(1,amount))
            let area=Self.strip(body,"(?:위쪽으로|아래쪽으로|왼쪽으로|오른쪽으로|위로|아래로|밑으로|위쪽|아래쪽|왼쪽|오른쪽|좌로|우로|밑|위|아래|내려|올려|한번|두번|세번|한줄|두줄|세줄|한칸|두칸|세칸|[0-9]+(?:줄|칸|번|단계)|크게|많이|쭉|빠르게|가로로?|수평으로|살짝|조금|여기서|여기|지금|더|좀|스크롤|scroll|up|down|left|right|마우스휠|휠을|휠)+$")
            if let side=Self.parts(area,"^(왼쪽|오른쪽|좌측|우측)(?:창|화면|패널|영역|페이지)(?:을|를|에서|에)?$") {
                edge=["왼쪽","좌측"].contains(side[0]) ? "left":"right"
            }else if !["","화면","화면을","화면에서","현재창을","페이지를","페이지","창","창을","문서를","브라우저를","현재창","이창","이창을","여기서","지금있는창"].contains(area){
                anchor=Self.strip(area,"(?:에서|에|을|를|위에서|위에)+$")
            }
            return
        }
        let options=[("hover","(?:에|위에|위로|에다가)?(?:마우스커서|마우스|포인터|커서)(?:를|을)?(?:올려놔|올려|갖다대|가져다대|옮겨|이동시켜|이동)$|(?:호버|hover)$"),
                     ("hold","(?:길게|꾹|계속)(?:눌러|누르기|클릭)$|(?:롱프레스|길게누른채)$"),
                     ("right","(?:마우스)?(?:오른쪽버튼으로클릭|오른쪽버튼클릭|오른쪽클릭|우클릭|우측클릭|보조클릭|rightclick)$"),
                     ("middle","(?:마우스)?(?:가운데버튼클릭|가운데클릭|휠클릭|중간클릭|middleclick)$"),
                     ("double","(?:더블클릭|두번클릭|두번눌러|더블탭|doubleclick)$")]
        for (op,pattern) in options where clean.range(of:pattern,options:.regularExpression) != nil {
            action=op;anchor=Self.strip(Self.strip(clean,pattern),"(?:을|를|에|위에|한번|좀)+$");return
        }
        if let parts=Self.parts(clean,"^(.+?)(?:을|를)?(시프트|쉬프트|shift|커맨드|command|옵션|option|컨트롤|control)(?:를|키를?)?(?:누른채|누르고)?(?:클릭|눌러)$"){
            action="click";anchor=parts[0];modifier=parts[1];return
        }
        return nil
    }
    var spatial:Bool{action != "key"}
    var scrolling:Bool{action=="scroll" || action=="hscroll"}
    static func title(_ op:String)->String{
        ["drag":"드래그 앤 드롭","scroll":"스크롤","hscroll":"가로 스크롤","hover":"커서 이동","hold":"길게 누르기","right":"우클릭","middle":"휠 클릭","double":"더블 클릭","click":"한 번 클릭","key":"키 입력"][op] ?? "동작 완료"
    }
}

nonisolated struct VoiceDebounce {
    private var through = -Double.infinity
    mutating func accepts(ended:Double)->Bool{
        guard ended.isFinite,ended>through else{return false}
        through=ended
        return true
    }
}

struct EscapePair{
    var first:Double?
    mutating func hit(at t:Double,repeatKey:Bool=false)->Bool{
        guard !repeatKey else{return false}
        if let a=first,t>a,t-a<=0.42 {first=nil;return true}
        first=t;return false
    }
}
enum Failure:LocalizedError{
    case message(String)
    var errorDescription:String?{switch self{case .message(let text):return L(text)}}
}
/// Inspect browser chrome only. Never descend into page contents or collect
/// browsing history. Discard field text after comparing the destination host.
nonisolated struct BrowserTabs:Sendable {
    var tabs=0
    var matchingWindows=0
    var toolbarRead=false
    static func sameSite(_ text:String,_ target:String)->Bool{
        var value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty,value.count<=4096 else{return false}
        if !value.contains("://"){value="https://"+value}
        guard let c=URLComponents(string:value),let host=c.host?.lowercased(),c.user==nil,c.password==nil,c.scheme=="https" || c.scheme=="http" else{return false}
        func plain(_ domain:String)->String{domain.hasPrefix("www.") ? String(domain.dropFirst(4)):domain}
        return plain(host)==plain(target)
    }
    static func read(_ pid:pid_t?,host:String)->Self {
        guard let pid,AXIsProcessTrusted() else{return Self()}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        func get(_ item:AXUIElement,_ key:String)->CFTypeRef? {
            var value:CFTypeRef?
            guard AXUIElementCopyAttributeValue(item,key as CFString,&value) == .success else{return nil}
            return value
        }
        let windows=(get(app,"AXWindows") as? [AXUIElement]) ?? []
        let limit=ProcessInfo.processInfo.systemUptime+0.34
        var result=Self()
        for w in windows.prefix(12) {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime>limit {break}
            var found=false,count=0,visited=0
            func visit(_ e:AXUIElement,_ level:Int,_ inToolbar:Bool=false){
                guard !Task.isCancelled,level<15,visited<185,ProcessInfo.processInfo.systemUptime<limit else{return}
                visited+=1
                let role=get(e,"AXRole") as? String ?? ""
                switch role {
                case "AXTextField","AXComboBox":
                    if inToolbar,let field=get(e,"AXValue") as? String {
                        result.toolbarRead=true
                        if sameSite(field,host){found=true}
                    }
                    return
                case "AXTabGroup":
                    let tabs=(get(e,"AXTabs") as? [AXUIElement]) ?? (get(e,"AXChildren") as? [AXUIElement]) ?? []
                    count=max(count,tabs.count)
                    return
                case "AXWindow","AXGroup","AXSplitGroup","AXToolbar","AXLayoutArea":break
                default:return
                }
                for child in (get(e,"AXChildren") as? [AXUIElement]) ?? [] {
                    if count>0 && found {break}
                    visit(child,level+1,inToolbar || role=="AXToolbar")
                }
            }
            visit(w,0)
            result.tabs+=count
            if found {result.matchingWindows+=1}
        }
        return result
    }
}

@MainActor final class Desk:ObservableObject{
    private(set) var jobCount=0,jobStarted=0.0,jobMillis=0
    private var jobRoute="idle",jobOutcome="idle",jobSource="none"
    private var dispatchingVoice=false
    func outcome(_ state:String){
        guard jobOutcome=="running" else{return}
        jobOutcome=state
        jobMillis=Int(max(0,CACurrentMediaTime()-jobStarted)*1000)
    }
    @Published var input=""
    @Published var status="Relay"
    @Published var completion=""
    private var clearCompletion:Task<Void,Never>?
    private(set) var confirmedActions=0,unconfirmedActions=0,visualChanges=0
    var retryCount=0
    func record(_ result:ActionResult) {
        switch result {
        case .screen:visualChanges+=1
        case .unknown:unconfirmedActions+=1
        default:confirmedActions+=1
        }
    }
    func finishAction(_ text:String,verified:Bool=true){
        clearCompletion?.cancel()
        outcome(!verified || text.contains("확인 필요") ? (text.contains("화면") ? "visual_change":"unverified"):"completed")
        busy=false;status=text;completion=text
        clearCompletion=Task{
            try? await Task.sleep(for:.seconds(2))
            if !Task.isCancelled{completion=""}
        }
    }
    @Published var timing=""
    @Published var whereTo=Destination(rawValue:UserDefaults.standard.string(forKey:"host") ?? "") ?? .demo
    @Published var speed=0.085
    @Published var expanded=true {willSet{if !newValue{relayPanel.releaseKeyboard()}}}
    @Published var verification:String?
    // A physical stop, a newer typed task, or microphone pause can invalidate
    // older speech. Finishing a job is NOT an invalidation boundary.
    private(set) var screenFeed:LiveWindow?
    private var startingScreen:Task<Void,Never>?
    private var screenSeq=0
    private func stopScreen(){
        screenSeq+=1
        startingScreen?.cancel();startingScreen=nil
        screenFeed?.stop();screenFeed=nil
    }
    // The display is watched for as long as Relay is open on a real host, not
    // only while the microphone is on, so a request never starts from a cold read.
    func watchScreen(){
        guard !closed,whereTo != .demo,CGPreflightScreenCaptureAccess(),startingScreen==nil else{return}
        if let screenFeed,!screenFeed.frames.failed{
            if recording || busy {screenFeed.indexer?.touch()}
            return
        }
        stopScreen()
        let session=screenSeq
        startingScreen=Task{ @MainActor [weak self] in
            guard let self else{return}
            let view=LiveWindow()
            defer{if screenSeq==session{startingScreen=nil}}
            do{
                try await view.open()
                _=try await view.frame()
                guard !closed,whereTo != .demo,session==screenSeq,!Task.isCancelled else{view.stop();return}
                screenFeed=view
            }catch{view.stop()}
        }
    }
    private var manualBoundary = -100.0
    private var waitingForSpeechServer=false
    private func dropPending(){manualBoundary=ProcessInfo.processInfo.systemUptime}
    @Published var busy=false {
        didSet{if !oldValue && busy && !dispatchingVoice{dropPending()}}
    }
    @Published var recording=false
    @Published var drawing=false
    @Published var level:CGFloat=0
    @Published var contrast=Contrast(rawValue:UserDefaults.standard.string(forKey:"contrast") ?? "") ?? .ink {
        didSet{canvas.contrast=contrast; UserDefaults.standard.set(contrast.rawValue,forKey:"contrast")}
    }
    var task:Task<Void,Never>?, expiry:Task<Void,Never>?
    var recognitionReady=false
    var warmupTime:Double=0
    func prepareRecognition(){
        let sample=NSImage(size:NSSize(width:480,height:144))
        sample.lockFocus()
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:480,height:144).fill()
        ("검색    가져오기    미리보기" as NSString).draw(at:NSPoint(x:20,y:50),withAttributes:[.foregroundColor:NSColor.black,.font:NSFont.systemFont(ofSize:22)])
        sample.unlockFocus()
        guard let picture=sample.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return}
        Task{
            let began=CACurrentMediaTime()
            await Task.detached(priority:.utility){
                _=QuickLabel("검색 버튼 어디야")?.locate(picture)
            }.value
            warmupTime=CACurrentMediaTime()-began
            recognitionReady=true
        }
    }
    var context=""
    var lastContext:Double=0
    @Published var opacity:Double = UserDefaults.standard.object(forKey:"opacity") as? Double ?? 0.47 {
        didSet{UserDefaults.standard.set(opacity,forKey:"opacity")}
    }
    var observeOnly=false

    var pair=EscapePair()
    var running:Bool{busy || recording || drawing}
    var monitorOK=false
    var localProcess:Process?
    var url:URL{URL(string:"http://127.0.0.1:\(whereTo.port)/")!}
    func switchTo(_ dest:Destination){
        pause();cancel()
        if dest != .local {releaseEngine()}
        whereTo=dest;UserDefaults.standard.set(dest.rawValue,forKey:"host")
        context="";timing="";status=dest.title+" 선택됨"
        show(status,seconds:1.7)
        if dest == .demo {stopScreen()} else {watchScreen()}
        if dest == .local {Task{if self.whereTo == .local{try? await self.connect()}}}
    }
    func releaseEngine(){
        if let p=localProcess,p.isRunning{p.terminate()}
        localProcess=nil
    }
    func clear(){
        expiry?.cancel();expiry=nil;overlay.orderOut(nil)
        canvas.tool=nil;canvas.note="";canvas.stroke=nil;canvas.answering=false;canvas.setAccessibilityLabel(nil);overlay.ignoresMouseEvents=true
    }
    func show(_ text:String,_ stroke:Stroke?=nil,seconds:Double=4,answer:Bool=false){
        let msg=L(text)
        expiry?.cancel();expiry=nil
        canvas.tool=nil;overlay.ignoresMouseEvents=true
        canvas.answering=answer;canvas.contrast=contrast;canvas.stroke=stroke;canvas.note=msg
        canvas.setAccessibilityLabel(msg)
        if !overlay.isVisible{overlay.orderFrontRegardless()}
        if seconds>0 {expiry=Task{
            try? await Task.sleep(for:.seconds(seconds))
            guard !Task.isCancelled else{return}
            self.clear()
        }}
    }
    func cancel(){
        outcome("stopped")
        held?.cancel();held=nil
        task?.cancel();task=nil;clearCompletion?.cancel();completion="";clear();hidePointer()
        busy=false;drawing=false;pair=EscapePair();observeOnly=false
        if !closed && !relayPanel.isVisible{relayPanel.orderFrontRegardless()}
    }
    func stop(){
        dropPending();expanded=true;verification=nil;cancel();context="";status="중단했습니다";show(status,seconds:1.2)
    }
    func beginDrawing(_ tool:Ink){
        dropPending();relayPanel.releaseKeyboard();cancel();drawing=true;relayPanel.orderOut(nil)
        canvas.tool=tool;canvas.contrast=contrast
        canvas.note=Lang.korean ? "드래그해서 "+tool.title+" 표시  ·  우클릭으로 취소":"Drag to draw "+L(tool.title).lowercased()+"  ·  right-click to cancel"
        overlay.ignoresMouseEvents=false;overlay.invalidateCursorRects(for:canvas);overlay.orderFrontRegardless()
    }
    func finishDrawing(){
        let shape=canvas.stroke
        drawing=false;relayPanel.orderFrontRegardless();show("",shape,seconds:5)
    }
    func inputEvent(_ e:NSEvent){
        if e.cgEvent?.getIntegerValueField(.eventSourceUserData)==738091{return}
        if e.type == .keyDown {
            if e.keyCode==53 {
                if pair.hit(at:e.timestamp,repeatKey:e.isARepeat){
                    if running {pause();stop()} else {clear()}
                }
            } else if e.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.control,.option],!e.isARepeat,let tool=[11:Ink.box,8:.circle,0:.arrow][Int(e.keyCode)] {beginDrawing(tool)}
            return
        }
        if drawing && e.window === overlay{return}
        if e.window === relayPanel{return}
        relayPanel.releaseKeyboard()
        if busy || canvas.answering{return}
        if drawing {stop()}else if overlay.isVisible {clear()}
    }
    @Published var lastAnswer=""
    @Published var lastNumber=""
    @Published var lastCalculation=""
    func clearCalculation() {
        if lastAnswer==lastCalculation{lastAnswer=""}
        if status==lastCalculation{status="Relay"}
        if canvas.answering && canvas.note==lastCalculation{clear()}
        if context.hasSuffix(lastCalculation){context=""}
        lastNumber="";lastCalculation=""
    }
    private func showAnswer(_ text:String,complete:Bool) {
        let short=String(text.prefix(90)).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !short.isEmpty else{return}
        show(short,seconds:complete ? min(9,max(3.6,Double(short.count)/9.5+1.0)):0,answer:true)
        if complete {
            lastAnswer=short
            status=short
            busy=false
            lastContext=CACurrentMediaTime()
        }
    }
    func answer(_ query:BriefQuery,goal:String,previous:String) async throws {
        status="답변 중"
        var text:String
        if let fact=query.local {text=fact}
        else {
            var data:[String:Any]=["mode":query.calculate ? "calculate":"answer","task":goal,"history":[]]
            if query.calculate && !lastNumber.isEmpty{
                data["previous"]=lastNumber
                if lastCalculation.hasSuffix("원"){data["previousUnit"]="원"}
            }
            if query.followup && !previous.isEmpty {data["context"]=previous}
            if query.screen {
                status="화면 읽는 중"
                let live=LiveWindow(borrowing:screenFeed)
                defer {live.stop()}
                try await live.open()
                let frame=try await live.frame()
                data["image"]=try await Task.detached(priority:.userInitiated){try frame.jpeg()}.value
                try Task.checkCancellation()
            }
            try await connect()
            status=query.calculate ? "계산 중":"답변 중"
            let response=try await request(data)
            guard response.action=="done" || response.action=="ask" else{throw Failure.message("답변을 확인할 수 없어 동작을 중단했어요.")}
            if query.calculate,response.action=="done",let numeric=response.text,numeric.count<=64,
               numeric.range(of:"^-?[0-9]+([.][0-9]+)?$",options:.regularExpression) != nil {
                lastNumber=numeric
                lastCalculation=response.note
            }
            text=response.note
        }
        try Task.checkCancellation()
        context=String((goal+" → "+text).prefix(230))
        showAnswer(text,complete:true)
    }
    struct StreamFrame:Decodable {
        let preview:String?
        let result:Step?
    }
    func receive(_ req:URLRequest,answerOnly:Bool=false) async throws->Step {
        let (bytes,response)=try await URLSession.shared.bytes(for:req)
        defer{bytes.task.cancel()}
        let invalid=Failure.message("답변 수신이 끊겼어요. 다시 시도해 주세요.")
        guard (response as? HTTPURLResponse)?.statusCode==200 else{throw invalid}
        let streaming=response.mimeType=="application/x-ndjson"
        let decoder=JSONDecoder()
        var shown=""
        // Each complete UTF-8 line is a preview or a final, validated action.
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !closed,line.utf8.count<20000 else{throw invalid}
            let data=Data(line.utf8)
            if !streaming{return try decoder.decode(Step.self,from:data)}
            let frame=try decoder.decode(StreamFrame.self,from:data)
            if let result=frame.result,frame.preview==nil{return result}
            guard let text=frame.preview,frame.result==nil,text.utf8.starts(with:shown.utf8),text.count<=800 else{throw invalid}
            if text != shown {
                shown=text
                if answerOnly{showAnswer(text,complete:false)}
            }
        }
        throw invalid
    }
    /// Ask the model which visible name the user means. Nothing is pressed here: the caller
    /// still has to find that exact text on screen and look at it again.
    func pick(_ said:String,from names:[String]) async->String?{
        guard whereTo != .demo,names.count>=2 else{return nil}
        let list=names.enumerated().map{"\($0.offset+1). \($0.element)"}.joined(separator:"\n")
        let task=Lang.korean
            ? "사용자가 화면에서 고르려는 것: \""+String(said.prefix(60))+"\"\n아래는 지금 화면에 보이는 항목이다. 사용자가 뜻한 항목의 번호만 숫자로 답해라. 뜻이 맞는 항목이 없으면 0.\n"+list
            : "The user wants this item on the screen: \""+String(said.prefix(60))+"\"\nBelow are the items visible now. Reply with only the number of the item the user means, or 0 if none matches.\n"+list
        guard (try? await connect()) != nil,
              let step=try? await request(["mode":"answer","task":String(task.prefix(790)),"history":[]],quiet:true) else{return nil}
        let reply=step.note
        if let m=reply.range(of:"[0-9]+",options:.regularExpression),let n=Int(reply[m]){
            return (1...names.count).contains(n) ? names[n-1]:nil
        }
        let named=names.filter{reply.contains($0)}
        return named.count==1 ? named[0]:nil
    }
    func request(_ body:[String:Any]?,quiet:Bool=false) async throws->Step{
        guard whereTo != .demo else {throw Failure.message("데모 모드입니다.")}
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:body == nil ? 2:70)
        if var body{
            body["role"]=whereTo.rawValue
            if !Lang.korean{body["lang"]=Lang.code;body["language"]=Lang.name}
            req.httpMethod="POST";req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody=try JSONSerialization.data(withJSONObject:body)
        }
        let s:Step
        let answerOnly=["answer","calculate"].contains(body?["mode"] as? String ?? "")
        if body?["image"] != nil || answerOnly {
            req.setValue("application/x-ndjson",forHTTPHeaderField:"Accept")
            s=try await receive(req,answerOnly:answerOnly && !quiet)
        }else{
            let(data,res)=try await URLSession.shared.data(for:req)
            guard (res as? HTTPURLResponse)?.statusCode==200,data.count<20000 else{throw Failure.message("선택한 추론 서버를 확인해 주세요.")}
            s=try JSONDecoder().decode(Step.self,from:data)
        }
        try Task.checkCancellation()
        guard valid(s),!s.note.isEmpty,s.note.count<=800 else{throw Failure.message("응답을 다시 확인해 주세요.")}
        return s
    }
    func connect() async throws {
        guard !closed else {throw CancellationError()}
        var info:Step?
        do{info=try await request(nil)}
        catch{
            try Task.checkCancellation()
            if !closed && whereTo == .local {
                let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Relay/Engine")
                let py=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Relay/venv/bin/python")
                if FileManager.default.isExecutableFile(atPath:py.path){
                    if localProcess?.isRunning != true {
                        let p=Process();p.executableURL=py;p.arguments=[base.appendingPathComponent("engine.py").path,"--role","local"]
                        p.environment=ProcessInfo.processInfo.environment.merging(["RELAY_OFFLINE":"1","PYTHONDONTWRITEBYTECODE":"1"]){_,b in b}
                        try p.run();localProcess=p
                    }
                    for _ in 0..<24{
                        try await Task.sleep(for:.milliseconds(120))
                        if let r=try? await request(nil){info=r;break}
                    }
                }
            }
        }
        try Task.checkCancellation()
        guard let info,info.note.hasPrefix("Relay Engine · \(whereTo.rawValue) · ") else{
            throw Failure.message(whereTo == .local ? "로컬 엔진을 시작하지 못했어요. 연결을 확인해 주세요.":"Mac mini 서버 또는 SSH 연결을 확인해 주세요.")
        }
        guard (info.version ?? 0) >= 7 else {throw Failure.message("Relay 엔진을 현재 버전으로 업데이트해 주세요.")}
    }
    func result(_ text:String,shape:Stroke?=nil,hold:Bool=false){
        if closed{return}
        outcome(hold ? "needs_input":"response")
        busy=false;status=text;hidePointer()
        if hold {expanded=true}
        if text=="직접 인증한 뒤 계속을 눌러 주세요." || text==L("직접 인증한 뒤 계속을 눌러 주세요.") {verification=activeGoal;pause();expanded=true}
        relayPanel.orderFrontRegardless()
        show(text,shape,seconds:max(hold ? 8 : shape == nil ? 4:6,min(45,Double(text.count)/9)))
    }
    func fail(_ error:Error){
        if Task.isCancelled{return}
        outcome("error");expanded=true
        cancel();result(error.localizedDescription);permissions()
    }
    @Published var captions=(UserDefaults.standard.object(forKey:"captions") as? Bool ?? false) {didSet{UserDefaults.standard.set(captions,forKey:"captions")}}
    @Published var hearing=false
    let mic=LiveMic()
    var listening:Task<Void,Never>?, speechJob:Task<Void,Never>?
    var voiceSeq=0
    // Only active voice should look like an unfinished utterance.
    var voiceState:String {
        guard recording else{return "Relay"}
        if waitingForSpeechServer{return L("음성 다시 연결 중")}
        if speaking{return L("듣는 중")}
        return L(hearing ? "인식 중":"마이크 켜짐")
    }
    var barTitle:String{
        if busy{return String(L(status).prefix(Lang.korean ? 20:26))}
        if !completion.isEmpty{return L(completion)}
        return voiceState
    }
    /// "system", or a language code. Changing it takes effect at once.
    @Published var language=Lang.saved {didSet{
        Lang.choose(language)
        QuickLabel.languages=Lang.reading
        screenFeed?.indexer?.forget(CGRect(x:0,y:0,width:100000,height:100000))
    }}
    @Published var lastHeard=""
    var lastBuffer=0.0
    var voiceSegments=0,recognized=0,commands=0,clipMs=0,unmatched=0,unclear=0,forcedClips=0
    var micCheck:Task<Void,Never>?
    func startMicCheck(){
        lastBuffer=CACurrentMediaTime()
        micCheck?.cancel()
        micCheck=Task{
            while recording && !Task.isCancelled {
                try? await Task.sleep(for:.seconds(2))
                guard !Task.isCancelled && recording else{return}
                watchScreen()
                if CACurrentMediaTime()-lastBuffer>2.8 {
                    guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,let worker=frontEnd else{pause();return}
                    do{mic.pause();try captureMic(worker,voiceSeq);lastBuffer=CACurrentMediaTime()}
                    catch{if !busy{status="마이크 다시 연결 중"}}
                }
                permissions()
            }
        }
    }
    var debounce=VoiceDebounce()
    private var frontEnd:VoiceFrontEnd?
    private var speech:SpeechChannel?
    @Published private(set) var speaking=false
    private var activeSpeech:Double=0
    private var queue=[SpeechClip]()
    private var rejectedPlayback=0
    private var playback:PlaybackReference?
    private var playbackTask:Task<Void,Never>?
    @Published var filterPlayback=(UserDefaults.standard.object(forKey:"filterPlayback") as? Bool ?? true){
        didSet{
            UserDefaults.standard.set(filterPlayback,forKey:"filterPlayback")
            updatePlayback()
        }
    }
    private func updatePlayback(){
        playbackTask?.cancel();playbackTask=nil
        playback?.stop();playback=nil;frontEnd?.compare(with:nil)
        guard recording,filterPlayback else{return}
        let reference=PlaybackReference()
        playback=reference;frontEnd?.compare(with:reference)
        playbackTask=Task{await reference.begin()}
    }
    var activeGoal=""
    func permissions(display:Bool=false){
        let screen=CGPreflightScreenCaptureAccess()
        let ax=AXIsProcessTrusted()
        let post=CGPreflightPostEventAccess()
        let audio=AVCaptureDevice.authorizationStatus(for:.audio)
        let seen=screenFeed?.indexer?.health()
        let data:[String:Any]=["indexTiles":seen?.tiles ?? 0,"indexCurrent":seen?.current ?? 0,"indexReads":seen?.reads ?? 0,"liveScreen":screenFeed?.frames.current() != nil,"voiceReconnecting":waitingForSpeechServer,"jobCount":jobCount,"jobActive":busy,"jobSource":jobSource,
            "confirmedActions":confirmedActions,"visualChanges":visualChanges,"unconfirmedActions":unconfirmedActions,"retries":retryCount,"jobRoute":jobRoute,"jobOutcome":jobOutcome,"jobMillis":jobMillis,
            "playbackFilter":playback?.active ?? false,"playbackRejected":rejectedPlayback,"speechMillis":clipMs,"unmatched":unmatched,"unclear":unclear,"forcedClips":forcedClips,"recognizing":hearing,"speaking":recording && speaking,"speechActiveMs":Int(activeSpeech*1000),"recording":recording,"voiceSegments":voiceSegments,"recognized":recognized,"commands":commands,"receivingAudio":recording && CACurrentMediaTime()-lastBuffer<2,"ocrReady":recognitionReady,"warmupTime":warmupTime,"screen":screen,"accessibility":ax,"post":post,"microphone":audio.rawValue,"time":Date().timeIntervalSince1970,"pid":getpid()]
        let dir=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Relay")
        if let bytes=try? JSONSerialization.data(withJSONObject:data){try? bytes.write(to:dir.appendingPathComponent("permissions.json"),options:.atomic)}
        if display{
            if Lang.korean{
                let note="화면 기록 "+(screen ? "허용":"필요")+"  ·  손쉬운 사용 "+(ax ? "허용":"필요")+"  ·  마이크 "+(audio == .authorized ? "허용":"미허용")
                let mode=filterPlayback ? (recording ? (playback?.active==true ? "작동 중":"연결 중"):"마이크를 켜면 시작"):"꺼짐"
                show(note+"  ·  재생음 필터 "+mode,seconds:6)
            }else{
                let note="Screen Recording "+(screen ? "allowed":"needed")+"  ·  Accessibility "+(ax ? "allowed":"needed")+"  ·  Microphone "+(audio == .authorized ? "allowed":"not allowed")
                let mode=filterPlayback ? (recording ? (playback?.active==true ? "on":"connecting"):"starts with the microphone"):"off"
                show(note+"  ·  playback filter "+mode,seconds:6)
            }
        }
    }
    func privacy(_ service:String){
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+service){NSWorkspace.shared.open(url)}
    }

    var closed=false
    func pause(){
        dropPending();waitingForSpeechServer=false
        micCheck?.cancel();micCheck=nil;voiceSeq+=1;listening?.cancel();listening=nil;speechJob?.cancel();speechJob=nil
        mic.pause();recording=false;hearing=false;level=0;queue=[];speaking=false;activeSpeech=0
        updatePlayback();frontEnd=nil;speech=nil;debounce=VoiceDebounce()
    }
    func close(){
        guard !closed else{return}
        closed=true;pause();stopScreen();cancel();releaseEngine();relayPanel.orderOut(nil);overlay.orderOut(nil)
    }
    private func captureMic(_ worker:VoiceFrontEnd,_ generation:Int)throws{
                try mic.start{[weak self] pcm,db in
                    worker.feed(pcm,db:db){[weak self] event in
                        DispatchQueue.main.async{[weak self] in
                            guard let self,self.recording,self.voiceSeq==generation else{return}
                            self.microphoneUpdate(event)
                        }
                    }
                }
    }
    func voice(){
        if recording || listening != nil {pause();if !busy{show("마이크 일시정지",seconds:1.2)};return}
        guard whereTo != .demo else {show("처리 위치를 이 Mac 또는 Mac mini로 바꿔 주세요.");return}
        let generation=voiceSeq
        listening=Task{
            do{
                try await connect()
                let granted=await AVCaptureDevice.requestAccess(for:.audio)
                try Task.checkCancellation()
                guard granted else{throw Failure.message("마이크 권한이 필요합니다.")}
                let worker=VoiceFrontEnd()
                self.frontEnd=worker
                self.speech=SpeechChannel()
                try captureMic(worker,generation)
                recording=true;forcedClips=0;updatePlayback();startMicCheck();watchScreen();expanded=false
            }catch{if !Task.isCancelled{pause();if !busy{show(error.localizedDescription)}}}
        }
    }
    private func microphoneUpdate(_ event:VoiceFrontEnd.Update){
        lastBuffer=CACurrentMediaTime()
        if speaking != event.speaking {speaking=event.speaking}
        activeSpeech=event.elapsed
        let next=speaking ? CGFloat(max(0,min(1,(event.level+58)/45))):0
        if abs(level-next)>0.06 {level=next}
        if event.count>0 {
            let cut=event.cuts != forcedClips
            voiceSegments+=1;clipMs=event.count/16;forcedClips=event.cuts
            if let samples=event.samples{
                if waitingForSpeechServer{return}
                // Two instructions spoken back to back are two requests. Keep
                // them in order; only a backlog older than a few turns is dropped.
                if queue.count>=3{queue.removeFirst(queue.count-2)}
                queue.append(SpeechClip(samples:samples,ended:event.timestamp,cut:cut))
                decodeVoice()
            }else{rejectedPlayback+=1}
        }
    }
    func decodeVoice(){
        guard recording,speechJob==nil,let speech else{return}
        // An utterance that waited too long is no longer what the user means now.
        while let first=queue.first,queue.count>1,ProcessInfo.processInfo.systemUptime-first.ended>9 {queue.removeFirst()}
        guard !queue.isEmpty else{return}
        let clip=queue.removeFirst()
        let generation=voiceSeq
        let occupied=drawing || clip.ended<manualBoundary
        hearing=true
        speechJob=Task{
            defer{if !Task.isCancelled && generation==voiceSeq{speechJob=nil;hearing=false;decodeVoice()}}
            do{
                let result=try await speech.decode(clip,url:url,role:whereTo.rawValue,strict:false,occupied:occupied)
                try Task.checkCancellation()
                guard recording,generation==voiceSeq else{return}
                acceptSpeech(result,clip:clip,occupied:occupied)
            }catch{
                if !Task.isCancelled && generation==voiceSeq{
                    queue.removeAll()
                    retryVoiceConnection()
                }
            }
        }
    }
    /// With --voice-log, every recognized sentence and what was decided about it is appended
    /// to voice.log next to the other Relay files on this Mac. Off by default.
    private let voiceLog=CommandLine.arguments.contains("--voice-log")
    private func remember(_ text:String,_ intent:Intent,occupied:Bool){
        let verdict:String
        switch intent {
        case .command(let value):verdict=(occupied ? "late ":"command ")+value
        case .ignore:verdict="ignored"
        case .halt:verdict="stop"
        case .pause:verdict="pause"
        }
        let url=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Relay/voice.log")
        let line=Data((ISO8601DateFormatter().string(from:Date())+"\t"+verdict+"\t"+text+"\n").utf8)
        if let handle=try? FileHandle(forWritingTo:url){handle.seekToEndOfFile();handle.write(line);try? handle.close()}
        else{try? line.write(to:url)}
    }
    private func acceptSpeech(_ result:SpeechChannel.Decision,clip:SpeechClip,occupied:Bool){
        if result.text.isEmpty{unclear+=1;return}
        recognized+=1
        if voiceLog{remember(result.text,result.intent,occupied:occupied)}
        switch result.intent {
        case .halt:
            dropPending()
            if busy || drawing || overlay.isVisible {stop()}
        case .pause:
            pause()
            if !busy{show("마이크 일시정지",seconds:1.2)}
        case .ignore:
            unmatched+=1
            if !busy && !drawing && captions {
                lastHeard=result.text
                show("들은 말 · "+String(result.text.prefix(64)),seconds:3.5)
            }
        case .command(let value):
            // The audio end time identifies the physical utterance. Identical
            // words from two different turns are two separate user requests.
            guard !occupied,!drawing,!closed,recording,clip.ended>=manualBoundary,
                  verification==nil,debounce.accepts(ended:clip.ended) else{unmatched+=1;return}
            lastHeard=result.text
            if !input.isEmpty {if !busy{show("입력 중인 명령을 먼저 마쳐 주세요.")};return}
            commands+=1
            submit(value,spoken:true)
            if captions {show(String(value.prefix(70)),seconds:1.4)}
        }
    }
    private func retryVoiceConnection(){
        guard recording,!closed,!waitingForSpeechServer else{return}
        waitingForSpeechServer=true
        let session=voiceSeq
        Task{ @MainActor [weak self] in
            guard let self else{return}
            while !closed && recording && voiceSeq==session {
                do{
                    try await connect()
                    guard recording,voiceSeq==session else{return}
                    waitingForSpeechServer=false
                    queue.removeAll()
                    return
                }catch{
                    guard recording,voiceSeq==session else{return}
                    try? await Task.sleep(for:.seconds(2))
                }
            }
        }
    }
    var lastSpot:CGPoint?
    private var held:HeldPointer?
    var lastSpotWindow:CGWindowID?
    var lastSpotTime:Double = -100
    func resolve(_ g:DesktopGesture,active:Target?,live:LiveWindow,frame:ViewFrame) async throws->Step?{
        let title=DesktopGesture.title(g.action)
        if g.action=="key"{return Step(action:"key",note:title,text:g.key)}
        func normalize(_ p:CGPoint)->CGPoint{CGPoint(x:p.x*1000/(bounds.width-1),y:p.y*1000/(bounds.height-1))}
        func atLabel(_ name:String) async throws->CGPoint?{
            if ["여기","이거","그거","저기","거기","현재위치","이위치","커서위치","마우스위치"].contains(name){
                guard let p=lastSpot,CACurrentMediaTime()-lastSpotTime<30,
                      let prior=lastSpotWindow,Target.find(nil,at:p)?.window==prior else{
                    throw Failure.message("마지막으로 가리킨 위치가 바뀌었어요. 대상을 다시 말해 주세요.")
                }
                return normalize(p)
            }
            if name.range(of:"색|모양|그림|슬라이더|조절점|상자|핸들|손잡이|노란|빨간|파란|초록|하얀|보라|블록|그래프|그림판|도형|아이콘|첫번째|두번째|세번째|막대",options:.regularExpression) != nil{return nil}
            guard let label=QuickLabel(name+" 클릭") else{throw Failure.message("대상 이름을 명확하게 알려 주세요.")}
            return try await live.match(label,goal:name+" 클릭",frame:frame)
        }
        var from:CGPoint?
        if g.anchor.isEmpty && g.scrolling{
            if !g.edge.isEmpty{
                let p=CGPoint(x:bounds.width*(g.edge=="left" ? 0.24:0.76),y:bounds.midY)
                guard Target.find(nil,at:p) != nil else{throw Failure.message("스크롤할 창을 찾지 못했어요.")}
                from=normalize(p)
            }else if let active {
                let rect=active.frame.intersection(bounds)
                let p=CGPoint(x:rect.midX,y:rect.midY)
                guard Target.find(nil,at:p)?.window==active.window else{throw Failure.message("앞 창의 내용이 가려져 있어요. 스크롤할 영역을 알려 주세요.")}
                from=normalize(p)
            }else{throw Failure.message("스크롤할 창이 보이지 않아요.")}
        }else if g.anchor.isEmpty {
            if g.action=="drag" {return nil}
            from=try await atLabel("여기")
        }else{from=try await atLabel(g.anchor)}
        guard let a=from else{return nil}
        var step=Step(action:g.action,note:title,x:Int(a.x.rounded()),y:Int(a.y.rounded()))
        if g.action=="drag"{
            guard !g.destination.isEmpty,let b=try await atLabel(g.destination) else{return nil}
            step.x2=Int(b.x.rounded());step.y2=Int(b.y.rounded())
        }
        if g.scrolling{step.steps=g.steps}
        guard valid(step) else{throw Failure.message("동작의 위치를 확인하지 못했어요.")}
        return step
    }
    func plan(_ goal:String,_ history:[String],_ previous:String,_ live:LiveWindow,_ frame:ViewFrame,gesture:DesktopGesture?=nil) async throws->Step?{
        let img=try await Task.detached(priority:.userInitiated){try frame.jpeg()}.value
        try Task.checkCancellation()
        if live.stale(frame){return nil}
        var data:[String:Any]=["image":img,"task":goal,"history":history,"context":previous]
        if let gesture{
            data["gesture"]=gesture.action
            if !gesture.anchor.isEmpty && (gesture.action != "drag" || !gesture.destination.isEmpty){
                data["targets"]=gesture.action=="drag" ? [gesture.anchor,gesture.destination]:[gesture.anchor]
                if gesture.scrolling{data["steps"]=gesture.steps}
            }
        }else if history.isEmpty,let label=QuickLabel(goal),(label.descriptive || whereTo == .mini) {
            data["gesture"]=label.click && !observeOnly ? "click":"point"
            data["targets"]=[label.name]
        }
        let job=Task{try await request(data)}
        let monitor=Task{
            while !Task.isCancelled {
                try await Task.sleep(for:.milliseconds(100))
                if live.stale(frame){job.cancel();return}
            }
        }
        defer{monitor.cancel()}
        do{
            let result=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
            try Task.checkCancellation()
            return result
        }catch{
            try Task.checkCancellation()
            if job.isCancelled{return nil}
            throw error
        }
    }
    /// Bring the requested app forward once and check the real front window.
    /// NSWorkspace handles cold launch, hidden apps, and reopening a closed window.
    func expose(_ app:ApplicationRequest) async throws -> pid_t {
        try Task.checkCancellation()
        guard !closed else{throw CancellationError()}
        let id=app.bundle
        if let running=NSRunningApplication.runningApplications(withBundleIdentifier:id).first {
            let pid=running.processIdentifier
            if !running.isHidden && running.isActive && Target.find(pid) != nil {return pid}
            if running.isHidden {running.unhide()}
            if Target.find(pid)==nil && AXIsProcessTrusted(){
                let ax=AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(ax,0.15)
                let wins=DesktopControl.read(ax,"AXWindows") as? [AXUIElement] ?? []
                if let window=wins.first(where:{DesktopControl.read($0,"AXMinimized") as? Bool==true}){
                    _=AXUIElementSetAttributeValue(window,"AXMinimized" as CFString,kCFBooleanFalse)
                    try await Task.sleep(for:.milliseconds(180))
                }
            }
        }
        try await launch(app,finish:false)
        try await Task.sleep(for:.milliseconds(115))
        guard let scoped=NSRunningApplication.runningApplications(withBundleIdentifier:id).first else{throw Failure.message("요청한 앱 창을 찾지 못했어요.")}
        return scoped.processIdentifier
    }
    func launch(_ request:ApplicationRequest,finish:Bool=true) async throws {
        let workspace=NSWorkspace.shared
        let bundle=request.bundle
        guard let url=workspace.urlForApplication(withBundleIdentifier:bundle),
              Bundle(url:url)?.bundleIdentifier==bundle else{throw Failure.message("이 Mac에서 요청한 앱을 찾지 못했어요.")}
        let name=FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
        status=name+" 여는 중"
        let started=CACurrentMediaTime()
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first
        let prior=running?.processIdentifier
        let count=request.newTab ? await Task.detached(priority:.userInitiated){BrowserTabs.read(prior,host:"").tabs}.value : 0
        try Task.checkCancellation()
        guard !closed else{throw CancellationError()}
        // An already visible front window does not need a reopen event.
        let selected:NSRunningApplication
        if let running, running.isActive,Target.find(running.processIdentifier) != nil {
            selected=running
        }else{
            let cfg=NSWorkspace.OpenConfiguration()
            cfg.activates=true;cfg.createsNewApplicationInstance=false;cfg.addsToRecentItems=false
            selected=try await workspace.openApplication(at:url,configuration:cfg)
        }
        try Task.checkCancellation()
        guard selected.bundleIdentifier==bundle,!selected.isTerminated else{throw Failure.message(name+" 실행을 확인하지 못했어요.")}
        let pid=selected.processIdentifier
        var target:Target?
        for delay in [0,35,65,110,180,260,330,430,520,700,950,1200] {
            if delay>0 {try await Task.sleep(for:.milliseconds(delay))}
            try Task.checkCancellation()
            if selected.isTerminated{break}
            if workspace.frontmostApplication?.processIdentifier==pid,!selected.isHidden,let visible=Target.find(pid){
                target=visible;break
            }
        }
        guard let target else{throw Failure.message(name+" 창이 앞에 있는지 확인하지 못했어요.")}
        if request.newTab {
            let atLaunch=await Task.detached(priority:.userInitiated){BrowserTabs.read(pid,host:"").tabs}.value
            try Task.checkCancellation()
            guard workspace.frontmostApplication?.processIdentifier==pid,AXIsProcessTrusted(),monitorOK else{throw Failure.message("브라우저에 새 탭을 열 수 없어요.")}
            if atLaunch==count && count>0 {
                try target.keyboard(Step(action:"key",note:"새 탭",text:"new_tab"))
                var added=false
                for delay in [55,110,190,310,530] {
                    try await Task.sleep(for:.milliseconds(delay))
                    let num=await Task.detached(priority:.userInitiated){BrowserTabs.read(pid,host:"").tabs}.value
                    try Task.checkCancellation()
                    if num==atLaunch+1 {added=true;break}
                }
                guard added else{throw Failure.message("새 탭이 열렸는지 확인하지 못했어요.")}
            }else if count != 0 || atLaunch != 1 {throw Failure.message("탭 수를 확인할 수 없어 추가로 열지 않았어요.")}
        }
        timing=String(format:"앱 실행 %.2f초",CACurrentMediaTime()-started)
        context=name+" 열림";lastContext=CACurrentMediaTime()
        if finish{finishAction(name+(request.newTab ? " 새 탭 열림":" 열림"))}
    }
    func navigate(_ nav:WebNavigation) async throws{
        status=nav.site+" 여는 중"
        let workspace=NSWorkspace.shared
        let destination=nav.url
        let chosen:URL?
        if let bundle=nav.browser {
            chosen=workspace.urlForApplication(withBundleIdentifier:bundle)
        }else{chosen=workspace.urlForApplication(toOpen:destination)}
        guard let applicationURL=chosen,let bundle=Bundle(url:applicationURL)?.bundleIdentifier,
              nav.browser == nil || nav.browser==bundle else{throw Failure.message("지정한 브라우저를 찾지 못했어요.")}
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first
        let original=running?.processIdentifier
        let before=await Task.detached(priority:.userInitiated){BrowserTabs.read(original,host:nav.host)}.value
        try Task.checkCancellation()
        guard !closed else{throw CancellationError()}
        let config=NSWorkspace.OpenConfiguration()
        config.activates=nav.foreground || running==nil || running?.isActive==true
        config.addsToRecentItems=false
        config.createsNewApplicationInstance=false
        let started=CACurrentMediaTime()
        // Dispatch once. A delayed response or a switched foreground window
        // must never issue another open or a second Command-T.
        let app=try await workspace.open([destination],withApplicationAt:applicationURL,configuration:config)
        try Task.checkCancellation()
        guard app.bundleIdentifier==bundle else{throw Failure.message("요청한 브라우저인지 확인하지 못했어요.")}
        let pid=app.processIdentifier
        var verified=false,newTab=false
        for delay in [50,110,210,340,500,680] {
            try await Task.sleep(for:.milliseconds(delay))
            let state=await Task.detached(priority:.userInitiated){BrowserTabs.read(pid,host:nav.host)}.value
            try Task.checkCancellation()
            if state.matchingWindows>0 && state.tabs==before.tabs+1 {verified=true;newTab=true;break}
            if !nav.requestsTab && state.matchingWindows>before.matchingWindows {verified=true;break}
            if !AXIsProcessTrusted() || CACurrentMediaTime()-started>3.0 {break}
        }
        try Task.checkCancellation()
        timing=String(format:"사이트 열기 %.2f초",CACurrentMediaTime()-started)
        if verified {
            context=nav.site+" 열림";lastContext=CACurrentMediaTime()
            finishAction(nav.site+(newTab ? " 새 탭 열림":" 열림"))
        }else{
            finishAction(nav.site+" 확인 필요")
            show("열기 요청을 보냈지만 탭을 확인하지 못했어요.",seconds:3)
        }
    }
    func start(){
        let text=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !closed,!text.isEmpty else{return}
        submit(text,spoken:false)
    }
    func submit(_ text:String,spoken:Bool) {
        guard !closed,!text.isEmpty else{return}
        let request=RelayRequest(text)
        let prior=(!busy && CACurrentMediaTime()-lastContext<100) ? context:""
        cancel()
        dispatchingVoice=spoken
        defer{dispatchingVoice=false}
        if !spoken{input=""}
        verification=nil;expanded=false;activeGoal=text
        timing="";context="";busy=true;status="작업 중";observeOnly=request.readOnly
        jobCount+=1;jobStarted=CACurrentMediaTime();jobMillis=0
        jobRoute=request.route.id;jobOutcome="running";jobSource=spoken ? "voice":"typed"
        if whereTo != .demo{permissions()}
        let job=Execution(self,request:request,previous:prior,id:jobCount)
        task=Task{
            do{try await job.run()}
            catch is CancellationError {if jobCount==job.id && !Task.isCancelled{cancel()}}
            catch{if jobCount==job.id && !Task.isCancelled{fail(error)}}
        }
    }
    func perform(_ s:Step,target:Target,live:LiveWindow,frame:ViewFrame,modifier:String="") async throws {
        try Task.checkCancellation()
        try target.check()
        if ["key","type"].contains(s.action){try target.keyboard(s);return}
        guard let p=point(s.x,s.y) else{throw Failure.message("대상 위치를 찾지 못했어요.")}
        let flags:CGEventFlags
        switch modifier{
        case "시프트","쉬프트","shift":flags = .maskShift
        case "커맨드","command":flags = .maskCommand
        case "옵션","option":flags = .maskAlternate
        case "컨트롤","control":flags = .maskControl
        default:flags=[]
        }
        var pos=pointer.spot ?? (CACurrentMediaTime()-lastSpotTime<8 ? lastSpot:nil) ?? CGPoint(x:target.frame.midX,y:target.frame.midY)
        @MainActor func glide(_ end:CGPoint,droppingOn destination:Target?=nil) async throws{
            let initial=pos
            let n=destination != nil ? max(16,min(50,Int(hypot(initial.x-end.x,initial.y-end.y)/16)),Int(speed*70)):max(3,Int(speed*60))
            for i in 1...n{
                try Task.checkCancellation()
                let t=CGFloat(i)/CGFloat(n),f=t*t*(3-2*t)
                let next=CGPoint(x:initial.x+(end.x-initial.x)*f,y:initial.y+(end.y-initial.y)*f)
                if let destination {
                    if i%4==0 || i==n {
                        try target.check();try destination.check()
                        guard Target.find(nil,at:end,dragSource:target.pid)?.window==destination.window else{
                            throw Failure.message("놓을 창이 가려져 드래그를 취소했어요.")
                        }
                    }
                    // Cocoa delivers the complete drag stream to its source.
                    // The native drag manager negotiates the drop with the
                    // window under the virtual point, including other apps.
                    try target.mouse(.leftMouseDragged,next,flags:flags)
                }
                pos=next;movePointer(pos)
                try await Task.sleep(for:.milliseconds(16))
            }
        }
        let end=point(s.x2,s.y2)
        var destination:Target?
        if s.action=="drag"{
            guard let end,hypot(end.x-p.x,end.y-p.y)>5,let receiver=Target.find(nil,at:end) else{throw Failure.message("놓을 위치를 찾지 못했어요.")}
            destination=receiver
        }
        try await glide(p);try target.check()
        func verify(_ location:CGPoint)throws{
            guard Target.find(nil,at:location)?.window==target.window else{throw Failure.message("대상 창이 바뀌어 멈췄어요.")}
        }
        try verify(p)
        guard !live.stale(frame,s) else{throw Failure.message("대상 위치가 바뀌어 멈췄어요.")}
        lastSpot=p;lastSpotWindow=target.window;lastSpotTime=CACurrentMediaTime()
        guard setWindowPoint != nil else{throw Failure.message("이 버전에서는 독립 마우스 입력을 지원하지 않아요.")}
        try verify(p)
        try Task.checkCancellation()
        switch s.action{
        case "drag","hold":
            if let end,let destination{
                try destination.check()
                guard Target.find(nil,at:end)?.window==destination.window else{throw Failure.message("놓을 창이 바뀌었어요.")}
            }
            pointer.pulse(p)
            let press=try HeldPointer(target,p,flags:flags,drag:s.action=="drag")
            held=press
            defer{press.cancel();if held===press{held=nil}}
            if let end,let destination{
                try await Task.sleep(for:.milliseconds(110))
                try target.check();try destination.check()
                try await glide(end,droppingOn:destination)
                try await Task.sleep(for:.milliseconds(80))
                try target.check();try destination.check()
                guard Target.find(nil,at:end,dragSource:target.pid)?.window==destination.window else{
                    throw Failure.message("놓을 위치가 달라져 드래그를 취소했어요.")
                }
                if target.window != destination.window && !target.ownsDragSession(){
                    throw Failure.message("출발 앱에서 다른 창으로 끌어 놓기를 시작하지 않았어요.")
                }
            }else{
                try await Task.sleep(for:.milliseconds(680))
                try target.check();try verify(pos)
            }
            try Task.checkCancellation()
            try press.release(at:pos)
            pointer.pulse(pos)
            lastSpotWindow=destination?.window ?? target.window;lastSpot=pos;lastSpotTime=CACurrentMediaTime()
        case "scroll","hscroll":
            guard let count=s.steps else{throw Failure.message("스크롤 양을 확인해 주세요.")}
            let delta=count>0 ? 1:-1
            for i in 0..<abs(count) {
                try Task.checkCancellation();try verify(p)
                try target.wheel(at:p,horizontal:s.action=="hscroll",delta:delta)
                if i+1<abs(count){try await Task.sleep(for:.milliseconds(22))}
            }
        case "hover":try target.mouse(.mouseMoved,p)
        case "right","middle","click","double":
            let down:CGEventType=s.action=="right" ? .rightMouseDown:s.action=="middle" ? .otherMouseDown:.leftMouseDown
            let up:CGEventType=s.action=="right" ? .rightMouseUp:s.action=="middle" ? .otherMouseUp:.leftMouseUp
            for i in 1...(s.action=="double" ? 2:1) {
                if i>1 {try await Task.sleep(for:.milliseconds(98));try target.check();try verify(p)}
                pointer.pulse(p)
                let press=try HeldPointer(target,p,flags:flags,down:down,up:up,count:i)
                held=press
                defer {press.cancel();if held===press{held=nil}}
                try await Task.sleep(for:.milliseconds(24))
                try press.release(at:p)
                try Task.checkCancellation()
            }
        default:throw Failure.message("지원하지 않는 동작입니다.")
        }
    }
}
/// Only short-lived sound levels in six bands survive a system audio callback.
/// The microphone and the speaker path need not have the same sample rate,
/// gain, frequency response, start time or device latency.
nonisolated struct SoundPrint:Sendable {
    typealias Frame=SIMD8<Float>
    private var s1=Frame.zero,s2=Frame.zero,power=Frame.zero
    private var b=Frame.zero,a1=Frame.zero,a2=Frame.zero
    private var stride=320,n=0
    let rate:Int
    init(rate:Int){
        self.rate=rate
        stride=max(1,rate/50)
        for (i,f) in [215.0,430,800,1450,2580,4350].enumerated(){
            let w=2*Double.pi*f/Double(rate)
            let alpha=sin(w)/(2*1.35)
            b[i]=Float(alpha/(1+alpha))
            a1[i]=Float(-2*cos(w)/(1+alpha))
            a2[i]=Float((1-alpha)/(1+alpha))
        }
    }
    mutating func feed(_ x:Float)->Frame?{
        let v=b*x
        let y=v+s1
        s1=s2-a1*y
        s2 = -v-a2*y
        power+=y*y
        n+=1
        if n<stride{return nil}
        n=0
        // Fourth-root power reduces sensitivity to changes in room gain.
        let frame=(power/Float(stride)).squareRoot().squareRoot()
        power = .zero
        return frame
    }
    static func voice(_ pcm:[Int16])->[Frame]{
        var bank=Self(rate:16000)
        var fs=[Frame]()
        fs.reserveCapacity(pcm.count/320)
        for sample in pcm {
            if let f=bank.feed(Float(sample)/32768){fs.append(f)}
        }
        return fs
    }
    static func score(_ voice:[Frame],against room:[Frame])->Float{
        let m=voice.count,r=room.count
        guard m>=10 && r>=10 else{return 0}
        let levels=voice.map{$0.sum()}.sorted()
        let peak=levels[m-1],floor=levels[m/10]
        guard peak>0.025 else{return 0}
        let cutoff=max(floor+(peak-floor)*0.27,0.01)
        let active=voice.indices.filter{voice[$0].sum()>cutoff}
        guard let first=active.first,let last=active.last,active.count>=6 else{return 0}
        var best:Float=0
        // Sweep speaker delay and the short silence trimmed by VAD. A long
        // silent lead-in or tail must not make unrelated speech look alike.
        for offset in -20...53 {
            let lag=r-m-offset
            let start=max(0,-lag,first-2)
            let end=min(m,r-lag,last+3)
            guard end-start>=9, start<=first+3,end>last-3 else{continue}
            var sx=Frame.zero,sy=Frame.zero,xx=Frame.zero,yy=Frame.zero,xy=Frame.zero
            var dx=Frame.zero,dy=Frame.zero,dxy=Frame.zero
            for i in start..<end{
                let x=voice[i],y=room[i+lag]
                sx+=x;sy+=y;xx+=x*x;yy+=y*y;xy+=x*y
                if i>=start+2{
                    let a=x-voice[i-2],b=y-room[i+lag-2]
                    dx+=a*a;dy+=b*b;dxy+=a*b
                }
            }
            let count=Float(end-start)
            let vx=(xx-sx*sx/count).sum(),vy=(yy-sy*sy/count).sum()
            guard vx>0.00001,vy>0.00001,sy.sum()/count>0.009 else{continue}
            let shape=(xy-sx*sy/count).sum()/sqrt(vx*vy)
            let changes=dxy.sum()/sqrt(max(1e-12,dx.sum()*dy.sum()))
            best=max(best,0.60*shape+0.40*changes)
        }
        return best
    }
}

/// The playback reference never enters the transcription request. No screen
/// output, file, microphone stream, or retained PCM is attached here.
nonisolated final class PlaybackReference:NSObject,SCStreamOutput,SCStreamDelegate,@unchecked Sendable {
    private let guardLock=NSLock()
    private let queue=DispatchQueue(label:"relay.playback.prints",qos:.userInitiated)
    private var bank=SoundPrint(rate:48000)
    private var prints=[SoundPrint.Frame]()
    private var last=0.0
    private var closed=false
    private var capture:SCStream?
    var active:Bool {guardLock.withLock{!closed && capture != nil}}
    func begin() async {
        guard CGPreflightScreenCaptureAccess(),!Task.isCancelled else{return}
        do {
            let content=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            guard let display=content.displays.first(where:{$0.displayID==CGMainDisplayID()}),
                  !Task.isCancelled,!guardLock.withLock({closed}) else{return}
            let filter=SCContentFilter(display:display,excludingApplications:[],exceptingWindows:[])
            let cfg=SCStreamConfiguration()
            cfg.capturesAudio=true;cfg.captureMicrophone=false
            cfg.excludesCurrentProcessAudio=true;cfg.sampleRate=48000;cfg.channelCount=1
            cfg.width=16;cfg.height=16;cfg.showsCursor=false
            cfg.minimumFrameInterval=CMTime(value:1,timescale:1)
            let pipe=SCStream(filter:filter,configuration:cfg,delegate:self)
            try pipe.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)
            try await pipe.startCapture()
            let retire=guardLock.withLock{
                if closed || Task.isCancelled{return true}
                capture=pipe
                return false
            }
            if retire{try? await pipe.stopCapture()}
        }catch{stop()}
    }
    func stop(){
        let pipe=guardLock.withLock{
            closed=true
            prints.removeAll();last=0
            defer{capture=nil}
            return capture
        }
        pipe?.stopCapture(completionHandler:{_ in})
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){stop()}
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .audio else{return}
        consume(sample,now:ProcessInfo.processInfo.systemUptime)
    }
    // Called only on the serial audio queue. Handle planar and interleaved
    // 32-bit Float PCM. ScreenCaptureKit normally supplies one mono buffer.
    func consume(_ sample:CMSampleBuffer,now:Double){
        guard sample.isValid,sample.dataReadiness == .ready,
              let desc=sample.formatDescription,let ptr=CMAudioFormatDescriptionGetStreamBasicDescription(desc) else{return}
        let format=ptr.pointee,rate=Int(format.mSampleRate)
        guard format.mFormatID==kAudioFormatLinearPCM,format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel==32,(12000...192000).contains(rate) else{return}
        var made=[SoundPrint.Frame]()
        if bank.rate != rate {bank=SoundPrint(rate:rate)}
        do{
            try sample.withAudioBufferList { buffers,_ in
                guard let first=buffers.first,let raw=first.mData else{return}
                let stride=max(1,Int(first.mNumberChannels))
                let length=min(sample.numSamples,Int(first.mDataByteSize)/4/stride)
                let values=raw.assumingMemoryBound(to:Float.self)
                for i in 0..<length{
                    if let frame=bank.feed(values[i*stride]){made.append(frame)}
                }
            }
        }catch{return}
        if made.isEmpty{return}
        guardLock.withLock{
            guard !closed else{return}
            if last>0,now-last>0.15 {
                let gap=min(360,max(0,Int((now-last)*50)-made.count))
                prints.append(contentsOf:repeatElement(.zero,count:gap))
            }
            prints+=made
            if prints.count>360{prints.removeFirst(prints.count-360)}
            last=now
        }
    }
    func isPlayback(_ pcm:[Int16],now:Double)->Bool{
        score(pcm,now:now)>=0.69
    }
    func score(_ pcm:[Int16],now:Double)->Float{
        let frames=guardLock.withLock{()->[SoundPrint.Frame] in
            guard !closed,last>0,now-last<1.1 else{return []}
            return Array(prints.suffix(pcm.count/320+56))
        }
        guard frames.count>8,frames.contains(where:{$0.sum()>0.02}) else{return 0}
        return SoundPrint.score(SoundPrint.voice(pcm),against:frames)
    }
}

/// Frames are always 20 ms at 16 kHz, independent of the hardware tap size.
nonisolated final class NativeSpeechGate {
    private var instance:OpaquePointer?
    private var frames=[Int16]()
    private var previousX=0.0,previousY=0.0
    private(set) var gate=ListenerGate()
    var talking:Bool {gate.talking}
    var elapsed:Double {Double(gate.elapsed)/16000}
    init() {
        if WebRtcVad_Create(&instance)==0,WebRtcVad_Init(instance)==0,
           WebRtcVad_set_mode(instance,2)==0 {return}
        if let instance {WebRtcVad_Free(instance)}
        instance=nil
    }
    deinit {if let instance {WebRtcVad_Free(instance)}}
    func feed(_ pcm:[Int16],db:Double)->[Int16]? {
        // A short high-pass filter attenuates desk and fan rumble.
        for v in pcm {
            let x=Double(v)
            previousY=0.965*(previousY+x-previousX);previousX=x
            frames.append(Int16(clamping:Int(previousY)))
        }
        var offset=0
        var result:[Int16]?
        while offset+320<=frames.count {
            let block=Array(frames[offset..<(offset+320)])
            offset+=320
            let rms=sqrt(block.reduce(0.0){$0+Double($1)*Double($1)}/320)/32768
            let actual=20*log10(max(0.00001,rms))
            // Boost the VAD copy in quiet rooms. Measure ambient levels first.
            let gain=gate.noise < -59 && gate.noise > -93 ? min(32.0,pow(10.0,(-47-gate.noise)/20)):1.0
            let detector=gain>1.1 && actual < -29 ? block.map{Int16(clamping:Int(Double($0)*gain))}:block
            let activity=instance.map{WebRtcVad_Process($0,16000,detector,320)} ?? -1
            if let chunk=gate.feed(block,db:actual,speech:activity<0 ? nil:activity>0){result=chunk}
        }
        if offset>0 {frames.removeFirst(offset)}
        return result
    }
}
nonisolated struct ListenerGate {
    var samples=[Int16](),talking=false,loud=0,quiet=0,elapsed=0
    var noise:Double = -62
    private var levels=[Double]()
    private var onset=0
    private var crest:Double = -100
    private var lastStrong=0
    private var resumed=0
    private let minimumRun=960
    // A near-sinusoidal low-frequency drone can fool a periodicity check.
    // Only use this test after a steady quarter-second, never on a vowel onset.
    private func lowHum()->Bool {
        guard samples.count>=1280 else{return false}
        var power=0.0,difference=0.0
        for i in (samples.count-1200)..<samples.count {
            let x=Double(samples[i])
            let delta=x-Double(samples[i-4])
            power+=x*x
            difference+=delta*delta
        }
        return power>0 && difference<0.065*power
    }
    private(set) var forced=0
    // A sustained Korean vowel can be as steady in level as a fan. Test
    // periodicity before ever replacing the noise estimate during speech.
    private func voicedTail()->Bool {
        guard samples.count>=640 else{return false}
        let signal=samples.suffix(640).map(Double.init)
        var ref=0.0
        for i in 240..<640 {ref+=signal[i]*signal[i]}
        guard ref>0 else{return false}
        for lag in stride(from:34,through:238,by:2) {
            var dot=0.0,power=0.0
            for i in 240..<640 {
                let delayed=signal[i-lag]
                dot+=signal[i]*delayed;power+=delayed*delayed
            }
            if dot>0 && dot*dot>0.20*ref*power{return true}
        }
        return false
    }
    mutating func feed(_ pcm:[Int16],db:Double,speech:Bool?=nil)->[Int16]? {
        // Adapt to a rising noise floor as well as a falling one. The former
        // minimum-ever estimate kept a fan above the speech threshold forever.
        levels.append(db)
        if levels.count>115 {levels.removeFirst(levels.count-115)}
        let ordered=levels.sorted()
        let ambient=ordered[(ordered.count-1)/5]
        if levels.count<10 {noise=min(-57,ambient)}
        else if !talking {noise=0.65*noise+0.35*ambient}
        else {noise=min(noise+0.16,max(noise-0.6,ambient))}
        // Device startup can contain digital silence followed by a loud, steady
        // input. Recalibrate after a flat quarter-second instead of treating
        // this step as speech for an entire utterance.
        if speech != nil && levels.count>=13 && db>noise+5 {
            let tail=levels.suffix(13).sorted()
            if tail[11]-tail[1]<2.6 && tail[1]>noise+4 && (!voicedTail() || lowHum()) {
                if talking && elapsed>6500 {
                    quiet=max(quiet,3840)
                    lastStrong=min(lastStrong,elapsed-quiet)
                }
                noise=tail[3]
                levels=Array(levels.suffix(13))
                if talking && elapsed<=6500 && crest<tail[11]+3.5 {
                    talking=false;loud=0;quiet=0;onset=0;elapsed=0;crest = -100;lastStrong=0
                }
            }
        }
        let aboveFloor=db>max(-71,noise+(talking ? 2.7:4.8))
        let present=(speech ?? aboveFloor) && aboveFloor
        samples+=pcm
        if !talking {
            // Retain 280 ms before the 80 ms onset so the initial
            // consonant survives the stronger impulse rejection.
            if samples.count>5760 {samples.removeFirst(samples.count-5760)}
            onset=present ? onset+pcm.count:0
            guard onset>=1280 else{return nil}
            talking=true;loud=onset;quiet=0;resumed=0;elapsed=onset;crest=db;lastStrong=elapsed
            return nil
        }
        elapsed+=pcm.count
        crest-=0.10
        let strong=present && db>crest-25
        if strong && (quiet<640 || resumed+pcm.count>=minimumRun){
            crest=max(db,crest)
            loud+=resumed+pcm.count;resumed=0;quiet=0;lastStrong=elapsed
        }else{
            // A key tap or a rebound during the trailing silence must not
            // reset the timer. Give real speech 60 ms to resume before closing.
            resumed=strong ? resumed+pcm.count:0
            quiet+=pcm.count
        }
        let endGap = speech != nil && (crest-noise < 17 || crest < -49) ? 6400:4480
        let cut=elapsed>=80000
        if (quiet>=endGap && resumed==0) || cut {
            if cut {forced+=1}
            let end=min(samples.count,samples.count-(elapsed-lastStrong)+3520)
            // A confirmed quiet utterance can fall below the server floor.
            // Apply one bounded gain to the whole clip, preserving its envelope.
            var clip=loud>=1920 ? Array(samples.prefix(end)):nil
            if let values=clip{
                let peak=values.reduce(0){max($0,abs(Int($1)))}
                if peak>=24 && peak<1200{
                    let gain=min(32.0,1400.0/Double(peak))
                    clip=values.map{Int16(clamping:Int(Double($0)*gain))}
                }
            }
            samples=Array(samples.suffix(cut ? 1280:2560))
            talking=false;loud=0;quiet=0;onset=0;elapsed=0;crest = -100;lastStrong=0
            return clip
        }
        return nil
    }
}
nonisolated func wav(_ samples:[Int16])->Data{
    var data=Data()
    func tag(_ str:String){data.append(contentsOf:str.utf8)}
    func n(_ num:Int,_ count:Int=4){var value=UInt32(num).littleEndian;withUnsafeBytes(of:&value){data.append(contentsOf:$0.prefix(count))}}
    tag("RIFF");n(36+2*samples.count);tag("WAVEfmt ");n(16);n(1,2);n(1,2);n(16000);n(32000);n(2,2);n(16,2);tag("data");n(samples.count*2)
    samples.withUnsafeBytes{data.append(contentsOf:$0)}
    return data
}
final class LiveMic:@unchecked Sendable {
    private let engine=AVAudioEngine()
    private var tap=false
    func start(_ feed:@escaping @Sendable ([Int16],Double)->Void)throws{
        let node=engine.inputNode,fmt=node.outputFormat(forBus:0)
        guard fmt.sampleRate>0,fmt.channelCount>0,
            let target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false),
            let converter=AVAudioConverter(from:fmt,to:target) else{throw Failure.message("사용할 마이크를 확인해 주세요.")}
        node.installTap(onBus:0,bufferSize:2048,format:fmt,block:Self.makeTap(converter,target,feed))
        tap=true
        engine.prepare();try engine.start()
    }
    nonisolated static func makeTap(_ converter:AVAudioConverter,_ format:AVAudioFormat,_ feed:@escaping @Sendable ([Int16],Double)->Void)->AVAudioNodeTapBlock {
        return { buf,_ in
            let size=AVAudioFrameCount(Double(buf.frameLength)*16000/buf.format.sampleRate+128)
            guard let out=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:size) else{return}
            var used=false,err:NSError?
            _=converter.convert(to:out,error:&err){_,status in
                if used {status.pointee = .noDataNow;return nil}
                used=true;status.pointee = .haveData;return buf
            }
            guard err==nil,let p=out.int16ChannelData?[0],out.frameLength>0 else{return}
            let a=Array(UnsafeBufferPointer(start:p,count:Int(out.frameLength)))
            let rms=sqrt(a.reduce(0.0){$0+Double($1)*Double($1)}/Double(a.count))/32768
            feed(a,20*log10(max(0.00001,rms)))
        }
    }
    func pause(){
        if tap {engine.inputNode.removeTap(onBus:0);tap=false}
        engine.stop()
    }
}
/// A dedicated serial queue owns the VAD and echo matcher. It only forwards
/// a meter reading or a complete utterance to the UI, never a raw tap callback.
nonisolated final class VoiceFrontEnd:@unchecked Sendable {
    struct Update:Sendable{
        var level:Double
        var speaking:Bool
        var elapsed:Double
        var cuts:Int
        var count:Int
        var samples:[Int16]?
        var timestamp:Double
    }
    private let work=DispatchQueue(label:"relay.microphone",qos:.userInitiated)
    private let gate=NativeSpeechGate()
    private var output:PlaybackReference?
    private var lastReport=0.0
    private var peak = -100.0
    func compare(with playback:PlaybackReference?){
        work.async{self.output=playback}
    }
    func feed(_ pcm:[Int16],db:Double,returning callback:@escaping @Sendable (Update)->Void){
        let now=ProcessInfo.processInfo.systemUptime
        work.async{[self] in
            var words=gate.feed(pcm,db:db)
            let count=words?.count ?? 0
            peak=max(db,peak)
            guard count>0 || now-lastReport>=0.075 else{return}
            if let samples=words,output?.isPlayback(samples,now:now)==true {words=nil}
            let event=Update(level:peak,speaking:gate.talking && gate.gate.loud>=1920,elapsed:gate.elapsed,cuts:gate.gate.forced,
                             count:count,samples:words,timestamp:now)
            lastReport=now;peak = -100
            callback(event)
        }
    }
}

nonisolated struct SpeechClip:Sendable{
    let samples:[Int16]
    let ended:Double
    let cut:Bool
    var duration:Double {Double(samples.count)/16000}
    var began:Double {ended-max(0,duration-0.45)}
}
/// Speech has its own network session and isolation domain. A blocked speech
/// response cannot hold a screen request or drive the pointer from this actor.
actor SpeechChannel{
    private let transport:URLSession
    private var session=VoiceSession()
    nonisolated struct Transcript:Decodable,Sendable{var action:String;var note:String}
    nonisolated struct Decision:Sendable{var text:String;var intent:Intent}
    init(){
        let config=URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost=2
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache=nil;config.httpCookieStorage=nil
        transport=URLSession(configuration:config)
    }
    deinit{transport.invalidateAndCancel()}
    func decode(_ clip:SpeechClip,url:URL,role:String,strict:Bool,occupied:Bool) async throws->Decision {
        try Task.checkCancellation()
        var req=URLRequest(url:url,timeoutInterval:12)
        req.httpMethod="POST"
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        var body=["role":role,"audio":wav(clip.samples).base64EncodedString()]
        if !Lang.korean{body["lang"]=Lang.speech}
        req.httpBody=try JSONSerialization.data(withJSONObject:body)
        let (data,res)=try await transport.data(for:req)
        try Task.checkCancellation()
        guard (res as? HTTPURLResponse)?.statusCode==200,data.count<20000 else{throw URLError(.badServerResponse)}
        let response=try JSONDecoder().decode(Transcript.self,from:data)
        let words=response.action=="transcript" && response.note.count<=800 ? response.note:""
        let result=session.classify(words,ended:clip.ended,duration:clip.duration,cut:clip.cut,strict:strict,busy:occupied)
        return Decision(text:words,intent:result)
    }
}

nonisolated enum Intent:Equatable,Sendable {case ignore,command(String),halt,pause}

/// Speech is opt-in per utterance. Text typed in the command field does not
/// pass through this filter. A noun on its own never authorizes a plan.
nonisolated struct SpokenLine {
    let raw:String
    let words:String
    let compact:String
    let called:Bool
    let quoted:Bool
    /// What was heard, when it was not Korean. A recognized instruction is carried in `raw` in the internal form.
    let heard:String?
    init(_ transcript:String){
        let spoken=String(transcript.prefix(800)).precomposedStringWithCompatibilityMapping.trimmingCharacters(in:.whitespacesAndNewlines)
        heard=Lang.korean ? nil:spoken
        let t=(Lang.korean ? nil:canonical(spoken)) ?? spoken
        raw=t.replacingOccurrences(of:#"(클릭해|눌러|열어|표시해|꺼|켜)\s*주어(?=[.!? ]*$)"#,with:"$1 줘",options:.regularExpression)
        let prefix=#"^(?:야[\s,]*)?(?:릴레이씨|릴레이야?|릴레야|relay)(?!가[\s,]|는|를|한테|에게|라고|에서|로[\s,]|의|라는|같은|이란|에다|랑|하고)[, .!?~…]*"#
        words=raw.replacingOccurrences(of:prefix,with:"",options:[.regularExpression,.caseInsensitive])
        called=raw != words
        compact=words.lowercased().filter{!$0.isWhitespace && !".,!?…~‘’“”'\"".contains($0)}
        let end=words.trimmingCharacters(in:CharacterSet(charactersIn:" .?!"))
        quoted=["'","\"","‘","“","「","『"].contains{end.hasPrefix($0)} && ["'","\"","’","”","」","』"].contains{end.hasSuffix($0)}
    }
    func has(_ expression:String)->Bool{compact.range(of:expression,options:.regularExpression) != nil}
    var stopIntent:Intent? {
        if has("^(마이크|마이클|듣기|음성인식)(꺼줘?|꺼져|멈춰|중지|일시정지|일시청지|그만|꺼줄래|꺼주세요)$"){return .pause}
        if has("^(멈춰줘?|중단해?|정지|그만해?|취소해?|스톱|stop)$"){return .halt}
        return nil
    }
    var apart:Bool{
        // Vocatives carry over to a second clip after a pause, e.g. "수민아,
        // [pause] 새 탭 열어 줘". Do not treat the assistant name as a person.
        if words.range(of:#"^(?:(?:저기|그런데|근데|아니|지금|저기요|야|그럼|잠깐)[, ]+)?(?:[가-힣]{1,4} ?(?:과장|팀장|부장|선생|사장|선배|대리|대표)?(?:씨|님)|[가-힣]{1,4}(?:아|야)|엄마|아빠|너|형|누나|언니|선배|오빠|자기야)(?:[, ]+)"#,options:.regularExpression) != nil &&
            !has("^(?:지금몇시야|안녕|뭐야|다시|오늘|지금화면|저장|위키백과|시간|내말)") {return true}
        if has("^(여보|엄마|아빠|어머니|아버지|오빠|언니|누나|형아?|선생님|선배|팀장님|사장님|자기야|친구야|얘들아|다들|여러분|시청자|친구들|잠깐만요|야너|너가|네가|니가|쟤가|걔가|너는|너희|우리집|저사람|옆사람|친구한테)") {return true}
        if words.range(of:#"^(?:야[, ]+)?(?:[가-힣]{1,4}\s*(?:씨|님)|[가-힣]{1,4}(?:아|야))(?=\s|,|$)"#,options:.regularExpression) != nil &&
            !has("^(지금|진짜|이야|몇시야|안녕|아니야|뭐야|여기야|노래야|릴레이|어디야|검색창|사파리|크롬|새탭|코덱스|다시|저기|위키백과|엔터|바로|저장|시간|한국|내말)") {return true}
        if has("^(?:릴레이|relay)(?:가|는|를|한테|에게|라고|의|라는|같은|이란|에다|에게|랑|하고)"){return true}
        return has("^(?:내가|니가|얘가|나는|저는|너도|넌|나도|저도|너지금|너핸드폰|너휴대폰|있잖아|그사람|누가이거)|한테|보고싶다|해달래|밥먹|전화해|문자해|카톡해|여보세요")
    }
    var reported:Bool{
        if quoted{return true}
        if has("(?:라|다|냐|자)고(?:했|하[면는니지더고]|말|물|들|부탁|전해|해|그랬|했었)|(?:클릭|누르|하|달|보|열|눌러달)라고|라고해봐|라던데|다던데|했다던데|했대|했잖|달라그|라는말|말한건|말한적|말하면|예를들|예시로|이런식으로|내가아까|말하듯|그랬잖"){return true}
        if has("(?:열지|켜지|끄지|누르지|클릭하지|드래그하지|스크롤하지|실행하지|접속하지|들어가지|입력하지|검색하지|하지|보내지|건드리지|바꾸지|틀지|닫지|만지지)(?:마|말|않)") && !has("말고.*(?:위치만|표시만|가리켜|표시해)"){return true}
        return words.range(of:#"[!?。]|(?<![0-9])\.(?=\s)"#,options:.regularExpression).map{range in
            !words[range.upperBound...].trimmingCharacters(in:.punctuationCharacters.union(.whitespacesAndNewlines)).isEmpty
        } ?? false
    }
    var strayLead:Bool{
        // Recognition may fuse a name and its vocative suffix ("민준아" →
        // "민주나"). A full command after an unexplained lead-in should not
        // fall through to the generic planner with a made-up target.
        let tokens=words.lowercased().split(whereSeparator:{$0.isWhitespace || $0==","})
        guard tokens.count>=2,let first=tokens.first else{return false}
        let lead=String(first)
        if lead.range(of:"^(?:카메라|사파리|하나|안녕|두개|지금|일단|빨리|좀|바로|먼저|다시|한번|혹시|제발|여기|현재|저기|왼쪽|오른쪽|아래|위쪽|상단|하단|화면|시스템|구글|새|이번|저|이|내|그|다음|처음|큰|작은|웹|독|도크|앱|검색|메뉴|왼쪽에|오른쪽에|새로운)$",options:.regularExpression) != nil{return false}
        if lead.range(of:"^[가-힣]{1,4}(?:나|라|야|아|씨|님|형|군|양)$",options:.regularExpression) != nil{return true}
        if lead.range(of:"^[가-힣]{1,4}$",options:.regularExpression) != nil && words.contains(",") &&
           !has("^(?:크롬|파인더|사파리|유튜브|노션|설정|코덱스|네이버|오른쪽|왼쪽|화면|새탭|빨간|파란)") {
            let after=words.split(separator:",",maxSplits:1)
            if after.count==2 && after[0].trimmingCharacters(in:.whitespaces)==lead{return true}
        }
        return false
    }
    var broadcast:Bool{
        (compact.count>9 || has("(?:세요|니다|게요)$")) && has("여러분|구독|좋아요(?:와|버튼|도|를|눌러|한번)|한번씩|알림설정|시청해|시청자|댓글(?:에|로|란)|더보기란|영상이|영상에서|이번영상|다음영상|소개해|알아보겠|알려드리|알려드릴|보도록하|해볼게요|따라해보|협찬|광고를|자막제공|^자이제|아래링크를클릭|^(?:그럼|지금바로|이아래).*?(?:링크|사이트).*?(?:클릭|눌러|들어가)|^그다음.*(?:드롭|클릭|드래그).*주세요")
    }
    var narration:Bool{
        has("(?:더라|하더라|같아|거든|하잖아|했어|했어요|해봤어|봤는데|그랬어|싶어|줄게|할게|드릴게|볼게|보자|해보자|됐어|이래|잖아|던데|는데|가봐|보이네|그렇지|거야|건가|한다|한다니까|합니다|됩니다|하세요|시면|드려요|습니다|이구나|할까|줄까|을래|볼래|해야지|지마|중이야|같네|있네)$")
    }
    var ambiguousPlace:Bool {has("^(?:이거|저거|그거|이게|그게|저게|거기|여기|저기|그쪽|이쪽|저쪽)(?:를|을|좀|한번|에|서|다가|만)*(?:눌러|클릭|열어|켜|꺼|올려|내려|드래그|우클릭|해|보여|봐)(?:해)?(?:줘|줘요|주세요|줄래|봐)?$")}
    func decide(context:Bool,strict:Bool,woken:Bool=false)->Intent{
        guard !quoted else{return .ignore}
        if let control=stopIntent{return control}
        let direct=called || woken
        guard !strict || direct else{return .ignore}
        if called && compact.isEmpty{return .command(BriefQuery.greeting(raw)==nil ? "릴레이":raw)}
        guard !compact.isEmpty,compact.count<=150,!reported else{return .ignore}
        if direct{
            // Calling the assistant explicitly allows open questions and
            // uncommon requests. A mention or quoted command is still inert.
            if called,BriefQuery.greeting(raw) != nil{return .command(raw)}
            return .command(words)
        }
        let q=compact
        guard q.count>=2,!apart,!broadcast,!strayLead else{return .ignore}
        // Without the wake word, a long sentence or one that reads like narration is not for Relay.
        if let heard,Lingua.overheard(heard) || heard.split(whereSeparator:{$0.isWhitespace}).count>9{return .ignore}
        if BriefQuery.greeting(words) != nil{
            return has("^(?:안녕|안뇽|안녕하세요|안녕하십니까|안녕하시오|안녕하세용|안녕릴레이야?|내말잘들려|내말들려|내목소리들려|제말들리세요|내말들리니|마이크테스트|음성인식테스트|테스트하나둘셋)$") ? .command(words):.ignore
        }
        if has("보고나서|왜.*(?:클릭|클릭해|눌러|열어|꺼|켜)(?:줘|요)?$"){return .ignore}
        if !context && has("^(?:아|어|야|저기|근데|그런데)?(?:이거|저거|그거)(?:그냥|대충|또|한번만|좀)*(?:한번)?(?:눌러|클릭)$"){return .ignore}
        if ApplicationRequest(words) != nil || WebNavigation(words) != nil || VisibleRequest(words) != nil || NavigationTarget(words) != nil{return .command(words)}
        guard !has("엘리베이터|승강기|현관|창문|차문|방문좀|전화기|휴대폰|핸드폰|리모컨|자동차|이름불러|밥먹|저녁메뉴|오늘메뉴|점심메뉴|선풍기|에어컨|냉장고|초인종|가스레인지|교실|식당|어디서샀|내가할|아무거나|가져다|보내줘|^(?:나|너|저)한테") else{return .ignore}
        if has("(?:버튼|메뉴|아이콘|새채팅|새대화|세채팅)(?:물러|불러)(?:줘|주어|줘요)$"){return .ignore}
        let ui=has("코덱스|codex|시스템설정|설정|로비|스페이스|코드리뷰|편집|도움말|윈도우|결과물|소스|더보기|세팅|플러그인|톱니바퀴|도크|독바|dock|세채팅|새체팅|새채팅|새대화|새로운채팅|새로운대화|가져오기|미리보기|화면|버튼|폴더|입력창|사이드바|검색창|주소창|메뉴바|메뉴막대|현재창|이창|왼쪽창|오른쪽창|사파리|파인더|크롬|노션|유튜브|앱|브라우저|파일|문서|페이지|사이트|링크|탭|스크롤|드래그|마우스|텍스트|커서|아이콘|레이어|웹|다운로드|바탕|검색|오른쪽|왼쪽|가운데|상단|하단|클립보드|동그라미|화살표|사각형|메모장|계산기|챗지피티|chatgpt|키보드|단축키|선택한|음성인식|선택된")
        if let ask=BriefQuery(words){
            if ask.local != nil{return .command(words)}
            if ask.calculate{
                // Counters in a shopping list or an already answered equation
                // are not instructions to open the calculator.
                if has("(?:개|장|잔|명|번|마리|병|봉지|그릇|인분)(?:더해|빼|시켜|넣어)(?:줘|줘요|주세요)?$") && !has("금액|가격|합계|계산|총액|화면|숫자"){return .ignore}
                if has("(?:은|는|이|가)[0-9일이삼사오육칠팔구십백천만]+(?:야|이야|지|이지|입니다|라고)$") && !has("얼마|몇|뭐"){return .ignore}
                let expression=has("더하기|빼기|곱하기|나누기|분의|제곱|루트|^[0-9.,+*/×÷()^%=−x-]+$|[0-9][0-9.,]*원의?[0-9.]+%$|[0-9]의[0-9.]+%$|^[0-9.,]+%$")
                let askMath=has("(?:얼마|몇이|몇개|뭐|계산|합계|총액|더해|빼|곱해|나눠|구해|두배|세배|[0-9]+배|합쳐|알려)(?:줘|줘요|주세요|야|이야|지|예요|인가요|해|해줘|해줄래|야해)?$")
                return !narration && (expression || askMath) ? .command(words):.ignore
            }
            // "이거 뭐야" is ambiguous on its own. Only a recent direct
            // interaction, or an explicit screen/object cue, grounds it.
            let follow=context && has("^(?:이거|이게|그거|그게|저거|저게|그건|이건|그럼|그러면|다시말해|한줄로|더짧게|좀더짧게)(?:뭐야|뭐지|뭔데|무슨뜻이야|뭐하는거야|어떻게해|설명해줘|요약해줘|정리해줘|줘|말해줘|알려줘)?$")
            if !narration && BriefQuery.factual(words){return .command(words)}
            let facts=has("수도는|수도가|무슨뜻|무슨의미|사용법|차이가뭐|원리가뭐|번역해|요약해|설명해|몇시야|몇시지|무슨요일|오늘날짜|오늘며칠|몇월며칠")
            let screen=ui || has("이앱|저메뉴|이메뉴|메뉴를|메뉴에|열려있는|써있|적혀있|보이는|이메시지|무슨오류|에러메시지|이사진|이이미지|이그림|이문장|현재보|이표|이코드|이내용")
            let queryEnd=has("(?:뭐야|뭐지|뭐임|뭐가있어|무엇이있어|무슨뜻|무슨뜻이야|뭐예요|뭐에요|뭐냐|뭔가요|뭔지|뭔데|왜그래|어디야|어딨어|어디있어|어디에있어|어딨지|어떤거야|몇개야|뭐라고돼있어|써있어|적혀있어|쓰여있어|떠있어|보여|보여요|돼|되니|되나요|돼요|하는거야|할수있어|사용해|쓰는거야|알려줘|알려주세요|해줘|해줄래|해주세요|해봐|해줄래요|요약|번역|설명|몇시야|몇시지|며칠이야|몇개있어|보이니|어떻게해|얼마야|얼마지)$")
            return follow || (ask.handsFree && (screen || facts) && queryEnd && (!narration || has("하는거야|쓰는거야"))) ? .command(words):.ignore
        }
        guard !narration else{return .ignore}
        if ambiguousPlace && !context{return .ignore}
        if let g=DesktopGesture(words){
            if g.action=="key"{
                if ["enter","tab","esc","backspace","cut","paste","save"].contains(g.key),!context,has("^(?:엔터|리턴|탭|취소|저장|잘라내기|붙여넣기|esc|이스케이프|백스페이스)$"){return .ignore}
                return .command(words)
            }
            let end=has("(?:스크롤|스크로울|드래그|드롭|끌어놔|놓아|놔|내려|올려|올려놔|갖다대|가져다대|옮겨|이동|이동시켜|클릭|눌러|호버|굴려|줄|칸|탭|scroll|drag|click)(?:해)?(?:주세요|줘|줄래|봐|줘요|봐줘|줘봐|보여줘)?$")
            let validTarget=g.scrolling || (!g.anchor.isEmpty && (g.action != "drag" || !g.destination.isEmpty)) || context
            return end && validTarget ? .command(words):.ignore
        }
        let click=has("(?:눌러|클릭|클릭해)(?:줘|주세요|줘요|줄래|줄수있어|해줘|봐|봐요|봐줘|줘봐)?$")
        if click && q.count>=3 && !has("^(?:나이|너이|이게|그게|아까|나좀|한번만|좀|아니|그냥|어디를|무엇을|뭘|어떻게|누가|왜)") {
            return .command(words)
        }
        let action=has("(?:열어|켜|꺼|닫아|띄워|실행해|들어가|접속해|입력해|써|풀어|캡처해|캡쳐해|검색해|찾아|선택해|요약해|복사해|표시해|표시|가리켜|설명해|읽어|저장해|붙여넣어|바꿔|지워|그려|이동해|옮겨|올려|내려|보여|맞춰|확대해|축소해|어디야|어딨어|어딨지|어디있어|어디에있어|위치알려|위치만알려|눌러|클릭해|번역해|정리해)(?:줘|주세요|줘요|줄래|줄래요|줄수있어|봐|봐요|봐줘|줘봐|줄수있니|해줘)?$")
        if action && (ui || has("^(?:새창|창(?:을|좀|닫아|열어|이동|옮겨|내려|올려|최소화|최대화)|메뉴|텍스트|그림|터미널|미리알림|메모|음악앱|캘린더|구글|메일앱|메시지앱|결과|전체선택)")){return .command(words)}
        if context && action && has("^(?:그거|저거|이거|거기|그옆|조금더|다시|왼쪽|오른쪽)"){return .command(words)}
        // A short, plain request that is not addressed to someone else is for Relay.
        // Things in the room rather than on the screen stay out.
        let room=has("문(?:좀)?(?:열어|닫아|잠가)|^불|불좀|^문|방문|티비|텔레비전|^물|커피|이리와|저리가|조용|기다려|일어나|앉아|^나와|들어와|가져와|갖다|빌려|사줘|데려|^나좀|^나도|^말해|^대답|숙제|청소|설거지|빨래")
        let asking=has("(?:줘|줘요|주세요|줄래|줄래요|주라|줘봐|봐줘)$")
        let doing=has("(?:틀어|재생해|재생|멈춰|넘겨|넘어가|줄여|키워|높여|낮춰|최대화해|최소화해|만들어|닫아|들어가|들어가봐|눌러봐|가봐)$")
        let wondering=words.trimmingCharacters(in:.whitespaces).hasSuffix("?") && !asking
        let aside=has("^(?:나이|너이|이게|그게|아까|나좀|한번만|아니|그냥|어디를|무엇을|뭘|뭐를|어떻게|누가|왜)")
        if !room && !wondering && !aside && (3...30).contains(q.count) && (asking || action || doing){return .command(words)}
        return .ignore
    }
}

func intent(_ transcript:String,context:Bool,strict:Bool)->Intent{
    SpokenLine(transcript).decide(context:context,strict:strict)
}

/// Use the recorded boundary of each utterance, not the response time of the
/// server. A pause after a person's name cannot turn their request into ours.
nonisolated struct VoiceSession {
    private var conversationUntil = -100.0
    private var addressedUntil = -100.0
    private var followUntil = -100.0
    private var continuationUntil = -100.0
    mutating func classify(_ raw:String,ended:Double,duration:Double,cut:Bool=false,strict:Bool=false,busy:Bool=false)->Intent {
        let line=SpokenLine(raw)
        let started=ended-max(0,duration-0.35)
        let woken=started<addressedUntil && !line.apart
        let continuation=started<continuationUntil
        continuationUntil=cut ? ended+0.45 : -100
        if line.compact.isEmpty && !line.called{return .ignore}
        addressedUntil = -100
        if let control=line.stopIntent,!line.quoted{
            self=VoiceSession()
            return control
        }
        if busy || cut || (continuation && !line.called){
            followUntil = -100
            return .ignore
        }
        if !line.called {
            let other=line.apart || line.broadcast || line.strayLead
            if other || line.reported{
                if other {conversationUntil=ended+2.4}
                followUntil = -100
                return .ignore
            }
        }
        if !line.called && !woken && started<conversationUntil{return .ignore}
        let result=line.decide(context:started<followUntil,strict:strict,woken:woken)
        switch result{
        case .command:
            if line.called {conversationUntil = -100}
            if line.called && line.compact.isEmpty{addressedUntil=ended+4}
            followUntil=ended+6
        case .ignore:followUntil = -100
        default:break
        }
        return result
    }
}

final class DragControl:NSView {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.openHand)}
    override func mouseDown(with event:NSEvent){window?.performDrag(with:event);storePosition()}
}
struct Handle:NSViewRepresentable{
    func makeNSView(context:Context)->DragControl{DragControl()}
    func updateNSView(_ v:DragControl,context:Context){}
}
func storePosition(){
    UserDefaults.standard.set(Double(relayPanel.frame.midX-252.5),forKey:"originX")
    UserDefaults.standard.set(Double(relayPanel.frame.maxY),forKey:"originY")
}
func placePanel(reset:Bool=false){
    let prefs=UserDefaults.standard
    let saved = !reset && prefs.object(forKey:"originX") != nil
    let x=saved ? prefs.double(forKey:"originX")+252.5-relayPanel.frame.width/2:(bounds.width-relayPanel.frame.width)/2
    let y=saved ? prefs.double(forKey:"originY"):bounds.height-48
    relayPanel.setFrameTopLeftPoint(.init(x:min(max(0,x),bounds.width-relayPanel.frame.width),y:min(bounds.height-26,max(relayPanel.frame.height,y))))
    if reset {storePosition()}
}
struct Halo:Shape{
    func path(in rect:CGRect)->Path{
        var p=Path()
        for i in 0...160{
            let a=Double(i)*Double.pi/80
            let r=rect.width*0.461*(1-0.053*cos(8*a+0.7))
            let v=CGPoint(x:rect.midX+cos(a)*r,y:rect.midY+sin(a)*r)
            if i==0{p.move(to:v)}else{p.addLine(to:v)}
        }
        p.closeSubpath()
        return p
    }
}
struct Signal:View {
    let volume:CGFloat
    var body:some View {
        ZStack{
            Halo().fill(.cyan.opacity(0.3)).blur(radius:6)
            Halo().fill(LinearGradient(colors:[Color(red:0.77,green:0.97,blue:1),Color(red:0.21,green:0.69,blue:0.98),Color(red:0.35,green:0.46,blue:1)],startPoint:.top,endPoint:.bottom))
            ZStack{
                Circle().fill(.white.opacity(0.72)).frame(width:24).offset(x:-10,y:-12)
                Circle().fill(.cyan.opacity(0.80)).frame(width:22).offset(x:10,y:-1)
                Circle().fill(Color.indigo.opacity(0.63)).frame(width:23).offset(x:-4,y:10)
            }.blur(radius:5).clipShape(Halo())
            Halo().stroke(.white.opacity(0.72),lineWidth:2).blur(radius:0.65)
            Path{p in
                p.move(to:CGPoint(x:0.5,y:0.22))
                p.addQuadCurve(to:CGPoint(x:3.4,y:0.1),control:CGPoint(x:1.2,y:-0.6))
                p.addLine(to:CGPoint(x:13,y:3.6))
                p.addQuadCurve(to:CGPoint(x:13.2,y:7.8),control:CGPoint(x:16.8,y:5.4))
                p.addQuadCurve(to:CGPoint(x:8,y:13.1),control:CGPoint(x:8.6,y:8.6))
                p.addQuadCurve(to:CGPoint(x:3.6,y:13),control:CGPoint(x:5.5,y:17))
                p.addLine(to:CGPoint(x:0,y:3))
                p.addQuadCurve(to:CGPoint(x:0.5,y:0.22),control:CGPoint(x:-0.7,y:1.1))
            }.fill(Color(red:0.04,green:0.18,blue:0.32).opacity(0.69)).frame(width:14,height:14)
        }.frame(width:43,height:43).scaleEffect(0.91+0.09*volume).animation(.easeOut(duration:0.14),value:volume)
    }
}
struct Bar:View {
    @ObservedObject var d:Desk
    var settings:some View{
        Menu{
            Picker(L("처리 위치"),selection:Binding(get:{d.whereTo},set:{d.switchTo($0)})){
                ForEach(Destination.allCases,id:\.self){dest in Text(L(dest.title)).tag(dest)}
            }.pickerStyle(.inline)
            Picker(L("언어"),selection:$d.language){
                Text(L("시스템 설정 따름")).tag("system")
                ForEach(Lang.menu,id:\.0){item in Text(item.1).tag(item.0)}
            }
            Divider()
            Toggle(L("Mac 재생음 걸러내기"),isOn:$d.filterPlayback)
            Toggle(L("인식한 문장 표시"),isOn:$d.captions)
            Button(L("위치 초기화")){placePanel(reset:true)}
            Picker(L("투명도"),selection:$d.opacity){
                Text(L("매우 높음")).tag(0.32);Text(L("높음")).tag(0.47);Text(L("보통")).tag(0.73);Text(L("낮음")).tag(0.95)
            }
            Picker(L("안내 스타일"),selection:$d.contrast){
                ForEach(Contrast.allCases,id:\.self){c in Text(L(c.rawValue)).tag(c)}
            }
            Picker(L("커서 속도"),selection:$d.speed){
                Text(L("빠르게")).tag(0.02);Text(L("보통")).tag(0.085);Text(L("천천히")).tag(0.4)
            }
            Menu(L("권한")){
                Button(L("현재 상태 확인")){d.permissions(display:true)}
                Button(L("화면 기록 설정 열기")){d.privacy("ScreenCapture")}
                Button(L("손쉬운 사용 설정 열기")){d.privacy("Accessibility")}
                Button(L("마이크 설정 열기")){d.privacy("Microphone")}
            }
            Button(L("마지막 음성 수정")){d.input=d.lastHeard;d.expanded=true}.disabled(d.lastHeard.isEmpty || !d.input.isEmpty)
            Menu(L("계산기")){
                Button(L("새 계산")){d.expanded=true;d.input="계산 ";DispatchQueue.main.asyncAfter(deadline:.now()+0.15){if let field=relayPanel.commandField{relayPanel.beginTyping(field);field.currentEditor()?.selectedRange=NSRange(location:field.stringValue.utf16.count,length:0)}}}.disabled(d.busy || !d.input.isEmpty)
                Button(L("이어서 계산")){d.expanded=true;d.input="거기에 ";DispatchQueue.main.asyncAfter(deadline:.now()+0.15){if let field=relayPanel.commandField{relayPanel.beginTyping(field);field.currentEditor()?.selectedRange=NSRange(location:field.stringValue.utf16.count,length:0)}}}.disabled(d.busy || !d.input.isEmpty || d.lastNumber.isEmpty)
                Button(L("마지막 결과 보기")){d.show(d.lastCalculation,seconds:6,answer:true)}.disabled(d.lastCalculation.isEmpty)
                Button(L("계산 결과 복사")){let p=NSPasteboard.general;p.clearContents();p.setString(d.lastNumber,forType:.string);d.show("숫자를 복사했어요.",seconds:1.5)}.disabled(d.lastNumber.isEmpty)
                Button(L("계산 결과 지우기")){d.clearCalculation()}.disabled(d.busy || d.lastNumber.isEmpty)
            }
            Button(L("마지막 답변 다시 보기")){d.show(d.lastAnswer,seconds:8,answer:true)}.disabled(d.lastAnswer.isEmpty)
            Button(L("마지막 안내 보기")){d.show(d.status,seconds:7)}
            Button(L("연결 확인")){
                if d.whereTo == .demo{d.show("데모 모드에서는 연결이 필요 없어요.");return}
                d.cancel();d.busy=true;d.status="연결 중";d.task=Task{
                    do{try await d.connect();let s=try await d.request(nil);d.result(s.note)}catch{d.fail(error)}
                }
            }
            Divider()
            Button(L("Relay 종료")){d.close();NSApp.terminate(nil)}
        } label:{HStack(spacing:3){Text(L(d.whereTo.title)).font(.system(size:12,weight:.medium));Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))}}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityHint(L("처리 위치 및 설정"))
    }
    var body:some View{
        if d.expanded {
            inputRow
        }else{
            VStack(spacing:-2){
                Signal(volume:d.recording ? d.level : d.busy ? 0.95:0.54)
                    .overlay(Handle()).accessibilityHint(L("드래그해서 이동"))
                HStack(spacing:6){
                    Button{d.expanded=true}label:{
                        Text(d.barTitle)
                            .font(.system(size:12,weight:.medium)).lineLimit(1).foregroundStyle(.black)
                    }.accessibilityHint(L("명령 입력창 펼치기"))
                    Button{
                        if d.running {d.pause();d.stop()}else{d.expanded=true}
                    }label:{ZStack{
                        Circle().fill(.black).frame(width:17,height:17)
                        if d.running{RoundedRectangle(cornerRadius:1.5).fill(.white).frame(width:7,height:7)}
                        else{Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(.white)}
                    }}.accessibilityHint(L("중단 · Esc 두 번"))
                }.buttonStyle(.plain).padding(.leading,11).padding(.trailing,5).padding(.vertical,5)
                    .background{Capsule().fill(.ultraThinMaterial).environment(\.colorScheme,.light).opacity(0.74)}
                    .background(Color.white.opacity(0.34),in:Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.48),lineWidth:0.65))
            }.frame(width:238,height:72,alignment:.top)
        }
    }
    var inputRow:some View{
        HStack(spacing:9){
            Signal(volume:d.recording ? d.level:0.7).scaleEffect(0.73).frame(width:30,height:34).overlay(Handle()).accessibilityHint(L("드래그해서 이동"))
            if let resume=d.verification {
                Button(L("계속")){d.input=resume;d.start()}.foregroundStyle(.blue)
            }
            CommandInput(desk:d,hint:d.busy ? L("추가로 지시하기") : d.recording ? d.voiceState : L("무엇을 할까요?"))
                .frame(minWidth:64,maxWidth:.infinity)
            if d.busy{
                Button{d.stop()}label:{Image(systemName:"stop.circle.fill").font(.system(size:21))}.accessibilityHint(L("중단 · Esc 두 번"))
            }
            settings
            Divider().frame(height:16)
            ForEach([Ink.box,.circle,.arrow],id:\.self){item in
                Button{d.beginDrawing(item)}label:{Image(systemName:item.icon).frame(width:16,height:24)}.accessibilityHint(Lang.korean ? item.title+" 그리기":"Draw "+L(item.title).lowercased())
            }
            Button{d.voice()}label:{
                Image(systemName:d.recording ? "pause.circle.fill":"mic.fill").font(.system(size:d.recording ? 21:16)).foregroundStyle(d.recording ? Color.cyan:Color.primary)
            }.accessibilityHint(L(d.recording ? "계속 듣는 중 · 눌러서 일시정지":"연속 음성 명령"))
            Button{d.start()}label:{Image(systemName:"arrow.up.circle.fill").font(.system(size:25))}.disabled(d.input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Button{d.expanded=false}label:{Image(systemName:"chevron.up").font(.system(size:10,weight:.semibold)).frame(width:13,height:24)}.accessibilityHint(L("작게 표시"))
            Button{d.close();NSApp.terminate(nil)}label:{Image(systemName:"xmark").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary).frame(width:20,height:26)}.accessibilityHint(L("모든 작업을 중단하고 종료"))
        }.buttonStyle(.plain).padding(.horizontal,13).frame(width:505,height:49)
        .background{Capsule().fill(.ultraThinMaterial).opacity(d.opacity)}
        .overlay(Capsule().stroke(.white.opacity(0.24)))
    }
}

@main
struct RelayEntry {
@MainActor static func main(){
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
QuickLabel.languages=Lang.reading
let desk=Desk()
for w in [relayPanel,overlay,pointerWindow] as [NSWindow] {
    w.isOpaque=false;w.backgroundColor = .clear;w.level = .floating;w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
}
pointerWindow.ignoresMouseEvents=true;pointerWindow.hasShadow=false;pointerWindow.setFrame(NSScreen.screens[0].frame,display:false)
pointerWindow.contentView=pointer;pointerWindow.level = .statusBar
overlay.ignoresMouseEvents=true;overlay.hasShadow=false;overlay.setFrame(NSScreen.screens[0].frame,display:false)
overlay.contentView=canvas;canvas.setAccessibilityElement(true);canvas.setAccessibilityRole(.staticText);canvas.onFinish={desk.finishDrawing()};canvas.abort={desk.cancel()}
relayPanel.becomesKeyOnlyIfNeeded=true
relayPanel.isMovableByWindowBackground=true;relayPanel.hidesOnDeactivate=false;relayPanel.isFloatingPanel=true
let view=NSHostingView(rootView:Bar(d:desk))
relayPanel.contentView=view;relayPanel.setContentSize(view.fittingSize)
placePanel()
if CommandLine.arguments.contains("--test"){
    precondition(valid(Step(action:"click",note:"",x:0,y:1000)))
    precondition(!valid(Step(action:"drag",note:"",x:1,y:1)))
    precondition(!valid(Step(action:"type",note:"",text:"a\nb")))
    precondition(valid(Step(action:"arrow",note:"",x:1,y:10,x2:20,y2:30)))
    var esc=EscapePair()
    precondition(!esc.hit(at:1) && !esc.hit(at:1.7) && !esc.hit(at:1.8,repeatKey:true) && esc.hit(at:1.95))
    desk.whereTo = .local;precondition(desk.url.port==17863)
    desk.whereTo = .mini;precondition(desk.url.port==17862)
    desk.whereTo = .demo;desk.input="테스트";desk.start()
    DispatchQueue.main.asyncAfter(deadline:.now()+1.15){
        precondition(overlay.isVisible && canvas.stroke?.tool == .circle)
        desk.beginDrawing(.arrow);precondition(!overlay.ignoresMouseEvents)
        desk.finishDrawing();precondition(overlay.ignoresMouseEvents)
        desk.input="테스트";desk.start()
        precondition(intent("엄마 밥 먹자",context:false,strict:false) == .ignore)
        precondition(intent("검색 창 눌러 줘.",context:false,strict:false) == .command("검색 창 눌러 줘."))
        precondition(intent("릴레이, 새 폴더 열어 줘.",context:false,strict:true) == .command("새 폴더 열어 줘."))
        precondition(intent("마이크 꺼 줘",context:true,strict:false) == .pause)
        let click=NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:[],timestamp:1,windowNumber:0,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        desk.inputEvent(click);precondition(desk.busy);desk.stop();precondition(!desk.busy)
        desk.close();precondition(!desk.running && !relayPanel.isVisible && !overlay.isVisible);print("OK",view.fittingSize);exit(0)
    }
    app.run()
}
if CommandLine.arguments.contains("--mini"){desk.switchTo(.mini)}
if CommandLine.arguments.contains("--local"){desk.switchTo(.local)}
if desk.whereTo == .local && !CommandLine.arguments.contains("--local"){
    Task{try? await desk.connect()}
}
relayPanel.orderFrontRegardless()
desk.prepareRecognition()
if CommandLine.arguments.contains("--setup") && !CGPreflightScreenCaptureAccess(){
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){_ = CGRequestScreenCaptureAccess()}
}
desk.permissions(display:CommandLine.arguments.contains("--status"))
desk.watchScreen()
let heartbeat=Task { @MainActor in
    while !desk.closed {
        try await Task.sleep(for:.seconds(5))
        if !desk.closed && !desk.recording {desk.permissions()}
        desk.watchScreen()
    }
}
let events:NSEvent.EventTypeMask=[.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown]
let monitor=NSEvent.addGlobalMonitorForEvents(matching:events){e in desk.inputEvent(e)}
desk.monitorOK=monitor != nil
let local=NSEvent.addLocalMonitorForEvents(matching:events){e in desk.inputEvent(e);return e}
let resize=NotificationCenter.default.addObserver(forName:NSWindow.didResizeNotification,object:relayPanel,queue:.main){_ in
    MainActor.assumeIsolated {placePanel()}
}
let switched=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){n in
    MainActor.assumeIsolated {
        if let active=n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,active.processIdentifier != getpid(){
            relayPanel.releaseKeyboard()
        }
    }
}
let closed=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:relayPanel,queue:.main){_ in
    MainActor.assumeIsolated {desk.close();NSApp.terminate(nil)}
}
let terminate=NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main){_ in
    MainActor.assumeIsolated {desk.close()}
}
app.run()
heartbeat.cancel()
withExtendedLifetime((monitor,local,closed,resize,switched,terminate)) {}
}
}
