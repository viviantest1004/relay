"""Run the app's visual matcher on fixed screenshots. No input events or live captures."""
from pathlib import Path
import tempfile
import subprocess

here = Path(__file__).resolve().parent
source = (here.parent / "Relay.swift").read_text()
a = source.index("nonisolated struct QuickLabel:")
b = source.index("nonisolated struct SidebarText {", a)
test = "import AppKit\nimport Vision\n" + source[a:b] + r"""
let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func image(_ file:String)->CGImage {
    let url=root.appendingPathComponent(file)
    guard let input=CGImageSourceCreateWithURL(url as CFURL,nil),
          let cg=CGImageSourceCreateImageAtIndex(input,0,nil) else{fatalError(file)}
    return cg
}
// No AX metadata. The menu strip in the fixture is a separate menu, so exclude it.
func find(_ goal:String,_ im:CGImage,_ rows:[QuickLabel.Row],menu:CGFloat=0)->CGPoint?{
    guard let label=QuickLabel(goal) else{return nil}
    let width=CGFloat(im.width),height=CGFloat(im.height)
    var ranked=[(Int,CGPoint)]()
    for e in label.evidence(im,rows:rows,goal:goal) {
        let pos=e.row.center
        if pos.y<menu{continue}
        let side=pos.x<0.27*width || pos.x>0.73*width
        let top=pos.y<0.17*height || pos.y<85
        let score=label.score(e,pressable:false,top:top,side:side,
                              edge:side || top || pos.y>0.91*height,height:e.row.box.height)
        if score>0{ranked.append((score,pos))}
    }
    ranked.sort{$0.0>$1.0}
    guard let best=ranked.first,ranked.count==1 || best.0-ranked[1].0>=20 else{return nil}
    return best.1
}
var hits=0,misses=0,wrong=0
func check(_ input:String,_ point:CGPoint?,_ area:CGRect){
    if let point{
        if area.contains(point){hits+=1}
        else{wrong+=1;print("Wrong location",input,point)}
    }else{misses+=1;print("Missing",input)}
}
let locations=[CGPoint(x:814,y:146),CGPoint(x:1044,y:146),CGPoint(x:609,y:693),
               CGPoint(x:793,y:693),CGPoint(x:238,y:609)]
let titles=["새 폴더","가져오기","미리보기","편집","새 문서"]
for i in 0..<6{
    let im=image("Workroom/screen-1280-\(i).jpg")
    let rows=QuickLabel.readTiles(im)
    for j in locations.indices{
        let name=titles[(i+j)%titles.count]+" 버튼 눌러줘"
        let p=locations[j]
        check(name,find(name,im,rows,menu:30),CGRect(x:p.x-58,y:p.y-20,width:116,height:40))
    }
}
print("Workroom",hits,"of 30")
for (file,goal) in [("Left.png","Orbit 클릭"),("Right.png","Nova 눌러 줘")]{
    let im=image(file)
    let rows=QuickLabel.read(im,in:CGRect(x:0,y:0,width:im.width,height:im.height),fast:true)
    check(goal,find(goal,im,rows),CGRect(x:20,y:12,width:210,height:68))
}
let painted=image("Controls.png")
let lines=QuickLabel.readTiles(painted)
for (word,x) in [("해오름",36),("보름달",342)]{
    let goal=word+" 눌러 줘"
    check(goal,find(goal,painted,lines),CGRect(x:x,y:258,width:256,height:76))
}
let negatives=["해오름과 함께 작업하세요","해오름 버튼을 한 번만 클릭해 줘","해오름과함께"]
let region=CGRect(x:53,y:163,width:334,height:41)
for text in negatives{
    let fake=QuickLabel.Row(text:text,box:region,confidence:1)
    precondition(find("해오름 클릭",painted,[fake])==nil)
}
print("Hits",hits,"misses",misses,"wrong",wrong)
if misses+wrong>0 || hits != 34{exit(1)}
"""
with tempfile.TemporaryDirectory() as temp:
    swift = Path(temp) / "ScreenChecks.swift"
    swift.write_text(test)
    subprocess.run(["swift", str(swift), str(here / "Examples")], check=True)
