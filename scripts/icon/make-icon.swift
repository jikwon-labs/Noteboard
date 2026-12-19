// 앱 아이콘을 그린다. 사용: swift scripts/icon/make-icon.swift <출력.iconset 폴더>
// 그 뒤 `iconutil -c icns <출력.iconset> -o Resources/AppIcon.icns`.
// 어두운 판 위에 세리프 소문자 n 과 주황 커서(편집기의 커서 색). 글자와 커서를 한 덩어리로 판 가운데에 둔다.
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let ivory: UInt32 = 0xF2EEE6
let accent: UInt32 = 0xE2A658

func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    let g = ctx.cgContext
    // 1024 격자, 아래가 y=0.
    g.scaleBy(x: s / 1024, y: s / 1024)
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12 * s / 1024), blur: 26 * s / 1024, color: color(0x000000, 0.35))
    g.addPath(path); g.setFillColor(color(0x161617)); g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(path); g.clip()
    let gradient = CGGradient(colorsSpace: nil, colors: [color(0x2A2A2D), color(0x161617)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    g.restoreGState()
    g.addPath(path); g.setStrokeColor(color(0xFFFFFF, 0.08)); g.setLineWidth(3); g.strokePath()

    // 세리프 굵은 n.
    let descriptor = NSFont.systemFont(ofSize: 640, weight: .bold).fontDescriptor.withDesign(.serif)!
    let font = NSFont(descriptor: descriptor, size: 640)!
    let letter = NSAttributedString(string: "n", attributes: [.font: font, .foregroundColor: NSColor(cgColor: color(ivory))!])
    let line = CTLineCreateWithAttributedString(letter)
    g.textPosition = .zero
    let bounds = CTLineGetImageBounds(line, g)
    // 글자 + 사이 + 커서 폭을 합쳐 가운데에 둔다. 커서는 글자보다 위아래로 조금 길다.
    let gap: CGFloat = 50, barWidth: CGFloat = 44, barHeight: CGFloat = 470
    let left = 512 - (bounds.width + gap + barWidth) / 2
    g.textPosition = CGPoint(x: left - bounds.minX, y: 512 - bounds.height / 2 - bounds.minY)
    CTLineDraw(line, g)
    g.setFillColor(color(accent))
    g.addPath(CGPath(roundedRect: CGRect(x: left + bounds.width + gap, y: 512 - barHeight / 2, width: barWidth, height: barHeight),
                     cornerWidth: 22, cornerHeight: 22, transform: nil))
    g.fillPath()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(size: base * scale).write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    }
}
print("wrote \(out)")
