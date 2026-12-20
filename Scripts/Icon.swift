import Foundation

let base = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset")
let types = ["icp4", "ic11", "icp5", "ic12", "ic07", "ic13", "ic08", "ic14", "ic09", "ic10"]
func chunk(_ code: String, _ contents: Data) -> Data {
    var length = UInt32(contents.count + 8).bigEndian
    return Data(code.utf8) + Data(bytes: &length, count: 4) + contents
}
var icons = Data()
for (i, code) in types.enumerated() {
    let edge = [16, 32, 128, 256, 512][i/2]
    let name = "icon_\(edge)x\(edge)" + (i.isMultiple(of: 2) ? "" : "@2x") + ".png"
    icons.append(chunk(code, try Data(contentsOf: base.appendingPathComponent(name))))
}
try chunk("icns", icons).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
