// Membuat AppIcon.icns: roket neon meluncur di luar angkasa.
// Pemakaian: swiftc make-icon.swift -o make-icon && ./make-icon <folder-keluaran>
import Cocoa

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func grad(_ colors: [CGColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)! }

func glow(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ color: (CGFloat, CGFloat, CGFloat), _ a: CGFloat) {
    let g = grad([rgb(color.0, color.1, color.2, a), rgb(color.0, color.1, color.2, 0)], [0, 1])
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
}

func render(_ S: CGFloat) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: S / 1024, y: S / 1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // bayangan lembut di bawah ikon
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgb(0, 0, 0, 0.45))
    ctx.addPath(shape); ctx.setFillColor(rgb(0.05, 0.03, 0.12)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState(); ctx.addPath(shape); ctx.clip()

    // langit angkasa
    ctx.drawLinearGradient(grad([rgb(0.30, 0.08, 0.48), rgb(0.09, 0.07, 0.30), rgb(0.02, 0.03, 0.14)], [0, 0.5, 1]),
                           start: CGPoint(x: 120, y: 924), end: CGPoint(x: 900, y: 100), options: [])
    glow(ctx, CGPoint(x: 250, y: 760), 420, (0.85, 0.3, 0.95), 0.40)
    glow(ctx, CGPoint(x: 800, y: 330), 360, (0.2, 0.6, 1.0), 0.30)
    glow(ctx, CGPoint(x: 520, y: 140), 460, (1.0, 0.4, 0.25), 0.20)

    // bintang
    var seed: UInt64 = 7
    func r01() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) & 0xFFFFF) / CGFloat(0xFFFFF) }
    for _ in 0..<90 {
        let x = 100 + r01() * 824, y = 100 + r01() * 824, s = 1.5 + r01() * 5
        ctx.setFillColor(rgb(1, 1, 0.95, 0.35 + r01() * 0.6)); ctx.fillEllipse(in: CGRect(x: x, y: y, width: s, height: s))
    }
    for p in [CGPoint(x: 250, y: 700), CGPoint(x: 780, y: 820), CGPoint(x: 170, y: 420), CGPoint(x: 860, y: 520)] {
        ctx.setStrokeColor(rgb(1, 1, 1, 0.85)); ctx.setLineWidth(3.5); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: p.x - 16, y: p.y)); ctx.addLine(to: CGPoint(x: p.x + 16, y: p.y))
        ctx.move(to: CGPoint(x: p.x, y: p.y - 16)); ctx.addLine(to: CGPoint(x: p.x, y: p.y + 16)); ctx.strokePath()
        glow(ctx, p, 40, (1, 1, 1), 0.25)
    }

    // planet bercincin (kiri atas)
    let pc = CGPoint(x: 245, y: 745), pr: CGFloat = 78
    ctx.saveGState()
    ctx.translateBy(x: pc.x, y: pc.y); ctx.rotate(by: 0.35)
    ctx.setStrokeColor(rgb(1, 0.85, 0.6, 0.75)); ctx.setLineWidth(9)
    ctx.strokeEllipse(in: CGRect(x: -130, y: -26, width: 260, height: 52))
    ctx.restoreGState()
    ctx.saveGState(); ctx.addEllipse(in: CGRect(x: pc.x - pr, y: pc.y - pr, width: pr * 2, height: pr * 2)); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(1, 0.78, 0.45), rgb(0.85, 0.3, 0.5), rgb(0.35, 0.12, 0.45)], [0, 0.55, 1]),
                           start: CGPoint(x: pc.x - pr, y: pc.y + pr), end: CGPoint(x: pc.x + pr, y: pc.y - pr), options: [])
    ctx.restoreGState()
    ctx.saveGState()
    ctx.translateBy(x: pc.x, y: pc.y); ctx.rotate(by: 0.35)
    ctx.clip(to: CGRect(x: -140, y: -60, width: 280, height: 60 - 8 + 0))
    ctx.setStrokeColor(rgb(1, 0.85, 0.6, 0.9)); ctx.setLineWidth(9)
    ctx.strokeEllipse(in: CGRect(x: -130, y: -26, width: 260, height: 52))
    ctx.restoreGState()

    // ---- roket (menunjuk ke kanan-atas)
    let rc = CGPoint(x: 590, y: 582), sc: CGFloat = 23, ang: CGFloat = .pi / 4

    // asap panjang di belakang roket
    for k in 0..<22 {
        let f = CGFloat(k) / 21
        let d = 120 + f * 380
        let x = rc.x - cos(ang) * d + sin(ang) * sin(f * 9) * 10 * f, y = rc.y - sin(ang) * d - cos(ang) * sin(f * 9) * 10 * f
        let r = 30 + f * 58
        let g = grad([rgb(1, 0.62, 0.35, 0.50 * (1 - f)), rgb(0.85, 0.8, 1, 0.20 * (1 - f)), rgb(0.85, 0.8, 1, 0)], [0, 0.5, 1])
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }
    // cahaya api
    glow(ctx, CGPoint(x: rc.x - cos(ang) * 190, y: rc.y - sin(ang) * 190), 210, (1, 0.5, 0.15), 0.55)

    ctx.saveGState()
    ctx.translateBy(x: rc.x, y: rc.y); ctx.rotate(by: ang); ctx.scaleBy(x: sc, y: sc)
    // api berlapis
    let outer = CGMutablePath()
    outer.move(to: CGPoint(x: -8, y: 3.4)); outer.addQuadCurve(to: CGPoint(x: -21, y: 0), control: CGPoint(x: -15, y: 3.5))
    outer.addQuadCurve(to: CGPoint(x: -8, y: -3.4), control: CGPoint(x: -15, y: -3.5)); outer.closeSubpath()
    ctx.addPath(outer); ctx.setFillColor(rgb(1, 0.4, 0.1)); ctx.fillPath()
    let inner = CGMutablePath()
    inner.move(to: CGPoint(x: -8, y: 2.0)); inner.addQuadCurve(to: CGPoint(x: -15, y: 0), control: CGPoint(x: -11.5, y: 2.0))
    inner.addQuadCurve(to: CGPoint(x: -8, y: -2.0), control: CGPoint(x: -11.5, y: -2.0)); inner.closeSubpath()
    ctx.addPath(inner); ctx.setFillColor(rgb(1, 0.92, 0.4)); ctx.fillPath()
    // sirip
    for sgn: CGFloat in [1, -1] {
        let fin = CGMutablePath()
        fin.move(to: CGPoint(x: -6.5, y: 3.8 * sgn)); fin.addLine(to: CGPoint(x: -11.5, y: 8.2 * sgn)); fin.addLine(to: CGPoint(x: -9.5, y: 3.0 * sgn))
        fin.addLine(to: CGPoint(x: -2, y: 3.8 * sgn)); fin.closeSubpath()
        ctx.addPath(fin); ctx.setFillColor(rgb(0.95, 0.22, 0.35)); ctx.fillPath()
    }
    // badan
    let body = CGMutablePath()
    body.move(to: CGPoint(x: -8.5, y: 4.2)); body.addLine(to: CGPoint(x: 3, y: 4.2))
    body.addQuadCurve(to: CGPoint(x: 12.5, y: 0), control: CGPoint(x: 9.5, y: 3.8))
    body.addQuadCurve(to: CGPoint(x: 3, y: -4.2), control: CGPoint(x: 9.5, y: -3.8)); body.addLine(to: CGPoint(x: -8.5, y: -4.2)); body.closeSubpath()
    ctx.saveGState(); ctx.addPath(body); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(1, 1, 1), rgb(0.82, 0.86, 0.98), rgb(0.55, 0.6, 0.85)], [0, 0.55, 1]), start: CGPoint(x: 0, y: 4.2), end: CGPoint(x: 0, y: -4.2), options: [])
    // pita merah + kilau
    ctx.setFillColor(rgb(0.95, 0.22, 0.35)); ctx.fill(CGRect(x: -8.5, y: -4.2, width: 2.4, height: 8.4))
    ctx.setFillColor(rgb(0.95, 0.22, 0.35)); ctx.fill(CGRect(x: 4.2, y: -4.2, width: 1.3, height: 8.4))
    ctx.setFillColor(rgb(1, 1, 1, 0.65)); ctx.fill(CGRect(x: -6, y: 2.4, width: 14, height: 0.9))
    ctx.restoreGState()
    ctx.setStrokeColor(rgb(0.3, 0.35, 0.65, 0.9)); ctx.setLineWidth(0.35); ctx.addPath(body); ctx.strokePath()
    // hidung
    let nose = CGMutablePath()
    nose.move(to: CGPoint(x: 5.5, y: 3.9)); nose.addQuadCurve(to: CGPoint(x: 12.5, y: 0), control: CGPoint(x: 10, y: 3.4))
    nose.addQuadCurve(to: CGPoint(x: 5.5, y: -3.9), control: CGPoint(x: 10, y: -3.4)); nose.closeSubpath()
    ctx.saveGState(); ctx.addPath(nose); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(1, 0.45, 0.4), rgb(0.85, 0.15, 0.3)], [0, 1]), start: CGPoint(x: 0, y: 4), end: CGPoint(x: 0, y: -4), options: [])
    ctx.restoreGState()
    // jendela
    ctx.setFillColor(rgb(0.75, 0.85, 1)); ctx.fillEllipse(in: CGRect(x: -2.9, y: -2.9, width: 5.8, height: 5.8))
    ctx.drawRadialGradient(grad([rgb(0.55, 0.95, 1), rgb(0.1, 0.45, 0.95), rgb(0.05, 0.15, 0.5)], [0, 0.5, 1]),
                           startCenter: CGPoint(x: -0.4, y: 0.6), startRadius: 0, endCenter: CGPoint(x: 0, y: 0), endRadius: 2.4, options: [])
    ctx.setFillColor(rgb(1, 1, 1, 0.85)); ctx.fillEllipse(in: CGRect(x: -1.4, y: 0.7, width: 1.4, height: 1.4))
    ctx.restoreGState()

    // percikan dan titik cahaya di jalur roket
    for k in 0..<9 {
        let f = CGFloat(k) / 8
        let x = rc.x - cos(ang) * (250 + f * 230) + (r01() - 0.5) * 120, y = rc.y - sin(ang) * (250 + f * 230) + (r01() - 0.5) * 120
        ctx.setFillColor(rgb(1, 0.85, 0.5, 0.8 * (1 - f))); ctx.fillEllipse(in: CGRect(x: x, y: y, width: 9 * (1 - f) + 3, height: 9 * (1 - f) + 3))
    }

    // pantulan kaca di sisi atas
    ctx.drawLinearGradient(grad([rgb(1, 1, 1, 0.18), rgb(1, 1, 1, 0)], [0, 1]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
    ctx.restoreGState()

    // tepi neon tipis
    ctx.addPath(shape); ctx.setStrokeColor(rgb(1, 1, 1, 0.22)); ctx.setLineWidth(3); ctx.strokePath()
    return ctx.makeImage()!
}

func savePNG(_ img: CGImage, size: Int, to path: String) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let set = out + "/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
let master = render(1024)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    savePNG(master, size: px, to: "\(set)/icon_\(name).png")
}
savePNG(master, size: 1024, to: out + "/AppIcon-preview.png")
print("ok")
