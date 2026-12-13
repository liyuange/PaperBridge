// PaperBridge native macOS icon. Build with swiftc and pass a destination folder.
import Foundation
import CoreGraphics
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    return CGColor(colorSpace: rgb, components: [
        CGFloat(value >> 16 & 255) / 255, CGFloat(value >> 8 & 255) / 255,
        CGFloat(value & 255) / 255, alpha])!
}
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x:x, y:y) }
func backdrop() -> CGPath {
    let path = CGMutablePath()
    path.move(to:p(385,100))
    path.addLine(to:p(639,100))
    path.addCurve(to:p(853,153), control1:p(747,100), control2:p(807,110))
    path.addCurve(to:p(924,385), control1:p(908,204), control2:p(924,260))
    path.addLine(to:p(924,639))
    path.addCurve(to:p(871,853), control1:p(924,747), control2:p(914,807))
    path.addCurve(to:p(639,924), control1:p(820,908), control2:p(764,924))
    path.addLine(to:p(385,924))
    path.addCurve(to:p(171,871), control1:p(277,924), control2:p(217,914))
    path.addCurve(to:p(100,639), control1:p(116,820), control2:p(100,764))
    path.addLine(to:p(100,385))
    path.addCurve(to:p(153,171), control1:p(100,277), control2:p(110,217))
    path.addCurve(to:p(385,100), control1:p(204,116), control2:p(260,100))
    path.closeSubpath()
    return path
}
func paper() -> CGPath {
    let s=CGMutablePath()
    s.move(to:p(339,235))
    s.addLine(to:p(576,235))
    s.addCurve(to:p(616,252),control1:p(593,235),control2:p(605,241))
    s.addLine(to:p(719,355))
    s.addCurve(to:p(736,396),control1:p(730,366),control2:p(736,380))
    s.addLine(to:p(736,732))
    s.addCurve(to:p(682,786),control1:p(736,767),control2:p(717,786))
    s.addLine(to:p(342,786))
    s.addCurve(to:p(288,732),control1:p(307,786),control2:p(288,767))
    s.addLine(to:p(288,289))
    s.addCurve(to:p(339,235),control1:p(288,255),control2:p(306,235))
    s.closeSubpath()
    return s
}
func fold() -> CGPath {
    let s=CGMutablePath()
    s.move(to:p(576,235))
    s.addCurve(to:p(599,262),control1:p(592,235),control2:p(599,245))
    s.addLine(to:p(599,321))
    s.addCurve(to:p(650,372),control1:p(599,353),control2:p(618,372))
    s.addLine(to:p(710,372))
    s.addCurve(to:p(736,396),control1:p(726,372),control2:p(736,379))
    s.addLine(to:p(736,235))
    s.closeSubpath()
    return s
}
var icons=Data()
func makeIcon(_ pixels: Int) -> Data {
    let ct=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,
                     space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k=CGFloat(pixels)/1024
    let small=pixels <= 48
    ct.translateBy(x:0,y:CGFloat(pixels))
    ct.scaleBy(x:k,y:-k)
    ct.setAllowsAntialiasing(true)
    ct.setShouldAntialias(true)
    func solid(_ shape:CGPath,_ value:CGColor) {
        ct.addPath(shape); ct.setFillColor(value); ct.fillPath()
    }
    func clipped(_ shape:CGPath,_ body:()->Void) {
        ct.saveGState(); ct.addPath(shape); ct.clip(); body(); ct.restoreGState()
    }
    func gradient(_ a:CGPoint,_ b:CGPoint,_ colors:[CGColor]) {
        let g=CGGradient(colorsSpace:rgb,colors:colors as CFArray,locations:nil)!
        ct.drawLinearGradient(g,start:a,end:b,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    func shine(_ a:CGPoint,_ r:CGFloat,_ tone:UInt32,_ alpha:CGFloat) {
        let g=CGGradient(colorsSpace:rgb,colors:[color(tone,alpha),color(tone,0)] as CFArray,locations:nil)!
        ct.drawRadialGradient(g,startCenter:a,startRadius:0,endCenter:a,endRadius:r,options:[])
    }
    func outline(_ s:CGPath,_ width:CGFloat,_ ink:CGColor) {
        ct.addPath(s); ct.setStrokeColor(ink); ct.setLineWidth(width); ct.strokePath()
    }
    func shade(_ s:CGPath,_ shift:CGFloat,_ blur:CGFloat,_ ink:CGColor) {
        ct.saveGState()
        ct.setShadow(offset:CGSize(width:0,height:-k*shift),blur:k*blur,color:ink)
        solid(s,color(0x16242A))
        ct.restoreGState()
    }
    let base=backdrop()
    shade(base,12,18,color(0x001E24,0.30))
    clipped(base) {
        gradient(p(300,100),p(655,969),[color(0x1A7B78),color(0x0D5058),color(0x082E3F)])
        shine(p(232,84),618,0x60C7AF,0.31)
        shine(p(889,727),555,0x147F8B,0.20)
        outline(base,6,color(0x062535,0.37))
        if !small {
            ct.saveGState()
            ct.translateBy(x:0,y:3)
            outline(base,4,color(0x9FF2D6,0.22))
            ct.restoreGState()
        }
    }
    ct.translateBy(x:512,y:512)
    ct.rotate(by: -CGFloat.pi/24)
    let size:CGFloat = small ? 1.06 : 1
    ct.scaleBy(x:size,y:size)
    ct.translateBy(x:-512,y:-512)
    let sheet=paper()
    shade(sheet,30,33,color(0x00151F,0.50))
    shade(sheet,10,10,color(0x061819,0.27))
    ct.saveGState()
    ct.translateBy(x:0,y:6)
    solid(sheet,color(0xB2B3A4))
    ct.restoreGState()
    clipped(sheet) {
        gradient(p(415,238),p(570,820),[color(0xFFFFF7),color(0xFFFCF1),color(0xEEEADD)])
        if !small {
            shine(p(360,320),390,0xFFFFFF,0.81)
            outline(sheet,5,color(0xFFFFFF,0.63))
        }
        let corner=fold()
        shade(corner,9,16,color(0x4A4028,0.20))
        clipped(corner) {
            gradient(p(603,362),p(670,294),[color(0xD4CEBB),color(0xEBE8DB),color(0xFFFCF1)])
            outline(corner,3,color(0xFFFFFF,0.43))
        }
    }
    // Two complementary strokes. A slightly thicker nib holds at menu sizes.
    func arrow(_ ink:CGColor) {
        let a=CGMutablePath()
        a.move(to:p(-131,small ? -52 : -35))
        a.addCurve(to:p(113,-60),control1:p(-107,-153),control2:p(42,-175))
        a.addLine(to:p(124,-42))
        let b=CGMutablePath()
        b.move(to:p(33,-44)); b.addLine(to:p(124,-42)); b.addLine(to:p(131,-133))
        ct.setLineCap(.round); ct.setLineJoin(.round)
        outline(a,small ? 54 : 46,ink)
        outline(b,small ? 54 : 46,ink)
    }
    ct.translateBy(x:512,y:545)
    ct.rotate(by:CGFloat.pi/24)
    arrow(color(0x0A585C))
    ct.rotate(by:CGFloat.pi)
    arrow(color(small ? 0xC97710 : 0xD3841C))
    // Native 1x small icons use three RLE channels plus a separate alpha mask.
    if pixels <= 32 {
        let bytes=ct.data!.assumingMemoryBound(to:UInt8.self)
        var planes=Array(repeating:[UInt8](),count:4)
        for y in 0..<pixels {
            for x in 0..<pixels {
                let o=y*ct.bytesPerRow + x*4
                let alpha=Int(bytes[o+3])
                for c in 0..<3 {
                    planes[c].append(UInt8(clamping:(Int(bytes[o+c])*255 + alpha/2)/max(1,alpha)))
                }
                planes[3].append(UInt8(alpha))
            }
        }
        var bytesRGB=Data()
        for channel in planes.prefix(3) { bytesRGB.append(rle(channel)) }
        icons.append(chunk(pixels==16 ? "is32" : "il32",bytesRGB))
        icons.append(chunk(pixels==16 ? "s8mk" : "l8mk",Data(planes[3])))
    }
    let output=NSMutableData()
    let dest=CGImageDestinationCreateWithData(output,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(dest,ct.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(dest))
    return output as Data
}

let dir=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? ".",isDirectory:true)
let art=Dictionary(uniqueKeysWithValues:[16,32,64,128,256,512,1024].map { ($0,makeIcon($0)) })
try art[512]!.write(to:dir.appendingPathComponent("icon-preview.png"))


func rle(_ input:[UInt8])->Data {
    var output=Data(), i=0
    func run(_ start:Int)->Int {
        var end=start+1
        while end<input.count && end-start<130 && input[end]==input[start] {end+=1}
        return end-start
    }
    while i<input.count {
        let length=run(i)
        if length>=3 {
            output.append(UInt8(length+125))
            output.append(input[i])
            i+=length
        } else {
            let start=i
            repeat { i+=1 } while i<input.count && i-start<128 && run(i)<3
            output.append(UInt8(i-start-1))
            output.append(contentsOf:input[start..<i])
        }
    }
    return output
}
func chunk(_ type:String,_ payload:Data)->Data {
    var d=Data(type.utf8)
    var size=UInt32(8+payload.count).bigEndian
    withUnsafeBytes(of:&size) { d.append(contentsOf:$0) }
    d.append(payload)
    return d
}
let inventory=[("ic07",128),("ic08",256),("ic09",512),("ic10",1024),
               ("ic11",32),("ic12",64),("ic13",256),("ic14",512)]
for (tag,points) in inventory { icons.append(chunk(tag,art[points]!)) }
try chunk("icns",icons).write(to:dir.appendingPathComponent("PaperBridge.icns"))
