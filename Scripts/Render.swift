import SwiftUI
import AppKit
import CryptoKit

@main @MainActor
struct Render {
    static func render<V: View>(_ view: V, _ path: String, _ scale: CGFloat = 1) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
        renderer.scale = scale
        let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: path))
    }
    static func main() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        let journal = Journal(file:temp.appendingPathComponent("preview.json"),testingKey:SymmetricKey(size:.bits256))
        for compact in [true, false] {
            let view = AppView(compact: compact).environmentObject(journal)
                .frame(width: compact ? 390 : 1050, height: compact ? 800 : 910)
            try render(view, ".build/\(compact ? "phone" : "mac").png")
        }
        try render(Cat().frame(width: 152, height: 74), "Client/cat.png", 3)
        try render(Blossom().frame(width: 36, height: 36), "Client/daisy.png", 3)
        let icon = ZStack {
            LinearGradient(colors: [Color(0xFFAEC7),Color(0xE27296)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { c, size in
                c.translateBy(x: size.width/2, y: size.height/2)
                c.rotate(by: .degrees(-9))
                for i in 0..<10 {
                    c.fill(Path(ellipseIn: CGRect(x: -106, y: -387, width: 212, height: 355)),
                           with: .color(Color(i % 2 == 0 ? 0xFFEFE5 : 0xFFFBF4)))
                    c.rotate(by: .degrees(36))
                }
                c.fill(Path(ellipseIn: CGRect(x:-133,y:-133,width:266,height:266)),with:.color(Color(0xFFCD69)))
                for x:CGFloat in [-49,49] {
                    c.fill(Path(ellipseIn: CGRect(x:x-10,y:-22,width:20,height:30)),with:.color(Color.ink))
                }
                var smile = Path()
                smile.move(to: CGPoint(x:-22,y:17))
                smile.addQuadCurve(to: CGPoint(x:22,y:17), control:CGPoint(x:0,y:44))
                c.stroke(smile, with:.color(Color.ink),style:StrokeStyle(lineWidth:9,lineCap:.round))
            }
        }.frame(width:1024,height:1024)
        try render(icon, ".build/ios.png")
        try render(icon.clipShape(RoundedRectangle(cornerRadius:221)).scaleEffect(0.82)
            .shadow(color: .black.opacity(0.2), radius: 12, y: 10), ".build/mac-icon.png")
    }
}
