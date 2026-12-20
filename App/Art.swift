import SwiftUI

extension Color {
    init(_ rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let ink = Color(0x362D32)
    static let secondaryInk = Color(0x76646D)
    static let berry = Color(0xAD4266)
    static let blush = Color(0xFBE5ED)
    static let paper = Color(0xFFFCFD)
    static let edge = Color(0xF2DFE6)
}

struct Blossom: View {
    var body: some View {
        Canvas { ctx, size in
            let unit = min(size.width, size.height) / 100
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.scaleBy(x: unit, y: unit)
            for i in 0..<9 {
                ctx.fill(Path(ellipseIn: CGRect(x: -10, y: -48, width: 20, height: 43)),
                         with: .color(Color(i % 2 == 0 ? 0xED8CAC : 0xE77FA0)))
                ctx.rotate(by: .degrees(40))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: -13, y: -13, width: 26, height: 26)), with: .color(Color(0xFFCE69)))
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct Cat: View {
    var body: some View {
        Canvas { context, size in
            var c = context
            let k = min(size.width / 152, size.height / 74)
            c.scaleBy(x: k, y: k)
            let ink = Color(0x714858), pink = Color(0xEE9AB6)
            func draw(_ pts: [[CGFloat]], fill: Color? = nil, line: Color? = Color(0x714858), width: CGFloat = 2.1) {
                var path = Path()
                for (i,p) in pts.enumerated() {
                    let end = CGPoint(x:p[p.count-2],y:p[p.count-1])
                    if i == 0 { path.move(to: end) }
                    else if p.count == 6 { path.addCurve(to:end,control1:.init(x:p[0],y:p[1]),control2:.init(x:p[2],y:p[3])) }
                    else if p.count == 4 { path.addQuadCurve(to:end,control:.init(x:p[0],y:p[1])) }
                    else { path.addLine(to:end) }
                }
                if let fill { c.fill(path, with:.color(fill)) }
                if let line { c.stroke(path, with:.color(line), style:.init(lineWidth:width,lineCap:.round,lineJoin:.round)) }
            }
            func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:Color) {
                c.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(color))
            }
            let cheek = Color(0xF9B8C6)
            let fur = Color(0xFFFAF4)
            let patch = Color(0xF8D5BF)
            for (x,y,r):(CGFloat,CGFloat,CGFloat) in [(15,29,6),(134,17,8)] {
                draw([[x,y-r],[x+1,y-1,x+r*0.7,y],[x+1,y+1,x,y+r],[x-1,y+1,x-r*0.7,y],[x-1,y-1,x,y-r]],fill:pink,line:pink,width:1.6)
            }

            // The back and haunch form one arc around the tucked head.
            let back: [[CGFloat]] = [
                [42,47], [43,25,61,6,87,6],
                [111,6,128,20,128,40], [128,58,108,66,85,65],
                [58,63,42,57,42,47]
            ]
            draw(back,fill:fur,line:nil)
            draw([[83,6],[82,21,91,21,93,6]],fill:patch,line:nil)
            draw([[98,7],[95,21,102,24,107,10]],fill:patch,line:nil)
            draw(Array(back.prefix(3)),width:2.3)
            draw([[91,41],[94,32,105,31,110,38]],width:1.9)

            // Front paws support the chin.
            for x:CGFloat in [47,64] {
                draw([[x-10,61],[x-10,52,x+10,52,x+10,61],
                      [x+10,68.5,x-10,68.5,x-10,61]],fill:fur,width:2)
                draw([[x-3,64],[x-3,66]],width:1.3)
            }

            // Keep the eyes, ears and cheeks paired around the same centre.
            let face = c
            c.translateBy(x:55,y:45)
            draw([[0,-17],[-6,-17,-10,-16,-13,-15],
                  [-20,-21,-26,-26,-28,-23],[-30,-20,-29,-12,-28,-6],
                  [-38,9,-23,16,0,16],[23,16,38,9,28,-6],
                  [29,-12,30,-20,28,-23],[26,-26,20,-21,13,-15],
                  [10,-16,6,-17,0,-17]],fill:fur,width:2.2)
            for side:CGFloat in [1,-1] {
                let old=c
                c.scaleBy(x:side,y:1)
                draw([[-24,-10],[-26,-19,-24,-18],[-22,-17,-18,-13]],fill:cheek,line:nil)
                draw([[-18,-1],[-16,2.7,-11,2.7,-9,-1]],width:2.1)
                draw([[-23,3],[-36,1]],width:1.45)
                draw([[-23,7],[-35,10]],width:1.45)
                draw([[-19,7],[-15,7]],line:cheek,width:3.7)
                draw([[0,5],[0,8,-3.5,9,-5,7]],width:1.45)
                c=old
            }
            draw([[-2.2,3],[-2,1.9,2,1.9,2.2,3],[2.2,4,0.8,5.3,0,5.3],
                  [-0.8,5.3,-2.2,4,-2.2,3]],fill:Color(0xF394A8),line:ink,width:1)
            for i in 0..<7 {
                let t = Double(i)*Double.pi*2/7
                dot(22+5*cos(t),-13+5*sin(t),3.1,Color(0xF49BB7))
            }
            dot(22,-13,3,Color(0xFFD476))
            c=face

            // A single tapered tail curls back under the chin.
            let tail: [[CGFloat]] = [
                [128,39],[129,60,105,72,76,69],
                [63,68,64,56,74,55],[90,54,104,61,112,43]
            ]
            draw(tail,fill:fur,line:nil)
            draw([[83,55],[80,60,81,66,84,69],[92,69],
                  [88,65,88,60,91,55]],fill:patch,line:nil)
            draw([[98,54],[96,59,98,63,101,67],[108,64],
                  [104,61,103,57,104,51]],fill:patch,line:nil)
            draw(tail,width:2.3)
        }.aspectRatio(152/74,contentMode:.fit).accessibilityHidden(true)
    }
}
