import AppKit
let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
 for scale in [1,2] {
  let n = size*scale
  let img = NSImage(size: NSSize(width:n,height:n)); img.lockFocus()
  let t = CGFloat(n)/512
  NSColor(red:0.07,green:0.12,blue:0.15,alpha:1).setFill()
  NSBezierPath(roundedRect:NSRect(x:20*t,y:20*t,width:472*t,height:472*t),xRadius:108*t,yRadius:108*t).fill()
  let series: [(NSColor, [CGPoint])] = [(.init(red:0.40,green:0.79,blue:0.67,alpha:1),[CGPoint(x:108,y:155),CGPoint(x:191,y:253),CGPoint(x:266,y:215),CGPoint(x:402,y:365)]),(.init(red:0.92,green:0.73,blue:0.43,alpha:1),[CGPoint(x:108,y:320),CGPoint(x:200,y:290),CGPoint(x:280,y:335),CGPoint(x:402,y:217)])]
  for (color,points) in series { color.setStroke(); let p=NSBezierPath(); p.lineWidth=22*t;p.lineCapStyle = .round;p.lineJoinStyle = .round;for (i,v) in points.enumerated() {let q=CGPoint(x:v.x*t,y:v.y*t);if i==0 {p.move(to:q)} else {p.line(to:q)}};p.stroke() }
  img.unlockFocus()
  let rep=NSBitmapImageRep(data:img.tiffRepresentation!)!
  let name="icon_\(size)x\(size)" + (scale==2 ? "@2x" : "") + ".png"
  try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:folder+"/"+name))
 }
}
