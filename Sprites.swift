import Cocoa

// Karakter cameo yang digambar sendiri dengan vektor (bukan emoji). Semua menghadap ke kanan, tinggi sekitar 30 satuan.
// spriteT = waktu animasi global yang di-set sebelum menggambar.

var spriteT: CGFloat = 0

@inline(__always) func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func sGlow(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ col: CGColor) {
    let k = col.components ?? [1, 1, 1, 1]
    let a: CGFloat = k.count > 3 ? k[3] : 1
    let g = cachedGradient([rgb(k[0], k[1], k[2], a), rgb(k[0], k[1], k[2], 0)], [0, 1])
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
}

func sPath(_ build: (CGMutablePath) -> Void) -> CGPath { let p = CGMutablePath(); build(p); return p }

func sFill(_ ctx: CGContext, _ col: CGColor, _ path: CGPath) { ctx.addPath(path); ctx.setFillColor(col); ctx.fillPath() }

func sGrad(_ ctx: CGContext, _ path: CGPath, _ cols: [CGColor], _ locs: [CGFloat], _ a: CGPoint, _ b: CGPoint, outline: CGColor? = nil, lw: CGFloat = 0.5) {
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(cachedGradient(cols, locs), start: a, end: b, options: [])
    ctx.restoreGState()
    if let o = outline { ctx.addPath(path); ctx.setStrokeColor(o); ctx.setLineWidth(lw); ctx.strokePath() }
}

func sLimb(_ ctx: CGContext, _ pts: [CGPoint], _ w: CGFloat, _ col: CGColor) {
    guard let f = pts.first else { return }
    ctx.saveGState(); ctx.setStrokeColor(col); ctx.setLineWidth(w); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: f); for p in pts.dropFirst() { ctx.addLine(to: p) }
    ctx.strokePath(); ctx.restoreGState()
}

func sDot(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ col: CGColor) {
    ctx.setFillColor(col); ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
}

func sStar(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ col: CGColor) {
    ctx.setFillColor(col)
    for k in 0..<10 {
        let a = CGFloat(k) * .pi / 5 + .pi / 2, rr = k % 2 == 0 ? r : r * 0.42
        let p = pt(c.x + cos(a) * rr, c.y + sin(a) * rr)
        if k == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
    }
    ctx.closePath(); ctx.fillPath()
}

// MARK: - Unicorn

func uniWing(_ ctx: CGContext, far: Bool) {
    let fl = sin(spriteT * 9 + (far ? 0.4 : 0))
    ctx.saveGState(); ctx.translateBy(x: 3, y: 5.5); ctx.rotate(by: 1.75 + fl * 0.6); if far { ctx.setAlpha(0.65) }
    for k in 0..<7 {
        let kk = CGFloat(k), a = -0.35 + kk * 0.2, len = 21 - abs(kk - 1.5) * 1.6
        ctx.saveGState(); ctx.rotate(by: a)
        let f = sPath { q in q.move(to: pt(0, 0)); q.addQuadCurve(to: pt(len, 0), control: pt(len * 0.5, 4.4)); q.addQuadCurve(to: pt(0, 0), control: pt(len * 0.5, -2.6)) }
        sGrad(ctx, f, [rgb(1, 1, 1), rgb(0.93, 0.9, 1), rgb(0.78, 0.72, 0.96)], [0, 0.6, 1], pt(0, 0), pt(len, 0), outline: rgb(0.6, 0.55, 0.85, 0.6), lw: 0.35)
        ctx.restoreGState()
    }
    ctx.restoreGState()
}

func drawUnicorn(_ ctx: CGContext, flying: Bool = false) {
    let t = spriteT, p = t * 13
    ctx.saveGState(); ctx.translateBy(x: 0, y: flying ? sin(t * 3) * 0.7 : sin(p * 2) * 1.0)
    sGlow(ctx, pt(0, 2), 30, rgb(1, 0.72, 0.96, 0.35))
    let white = rgb(0.99, 0.98, 1), shade = rgb(0.80, 0.77, 0.92), dark = rgb(0.68, 0.64, 0.84)
    // ekor pelangi
    ctx.setLineCap(.round)
    for k in 0..<6 {
        let w = sin(t * 9 + CGFloat(k) * 0.6) * 3, kk = CGFloat(k)
        ctx.setStrokeColor(hsb(kk / 6 * 0.82, 0.72, 1, 0.95)); ctx.setLineWidth(1.9)
        ctx.move(to: pt(-12, 3 + kk * 0.3))
        ctx.addCurve(to: pt(-31 + w, -5 - kk * 1.1 + w * 0.5), control1: pt(-19, 9 + w), control2: pt(-23, -1 - w))
        ctx.strokePath()
    }
    func leg(_ hx: CGFloat, _ ph: CGFloat, _ col: CGColor, _ front: Bool) {
        let a1 = flying ? 0.4 + sin(t * 5 + ph) * 0.15 : sin(p + ph) * 0.75 + (front ? 0.2 : -0.15), a2 = flying ? -0.9 + sin(t * 5 + ph) * 0.15 : sin(p + ph - 1.2) * 0.55 - 0.5
        let k = pt(hx + sin(a1) * 6.5, -2 - cos(a1) * 6.5), f = pt(k.x + sin(a1 + a2) * 6.5, k.y - cos(a1 + a2) * 6.5)
        sLimb(ctx, [pt(hx, -2), k, f], 2.4, col)
        sDot(ctx, f, 1.5, rgb(0.97, 0.82, 0.38))
    }
    if flying { uniWing(ctx, far: true) }
    leg(-9, 2.6, dark, false); leg(9, 3.4, dark, true)
    // badan & leher
    let body = sPath { $0.addEllipse(in: CGRect(x: -13.5, y: -5.5, width: 27, height: 12)) }
    sGrad(ctx, body, [rgb(1, 1, 1), white, shade], [0, 0.5, 1], pt(0, 6.5), pt(0, -5.5), outline: rgb(0.62, 0.58, 0.8, 0.6))
    let neck = sPath { n in
        n.move(to: pt(6, 5)); n.addQuadCurve(to: pt(16, 15.5), control: pt(8, 12))
        n.addLine(to: pt(20, 12.5)); n.addQuadCurve(to: pt(12, -1), control: pt(17, 6)); n.closeSubpath()
    }
    sGrad(ctx, neck, [white, shade], [0, 1], pt(10, 14), pt(14, 0), outline: rgb(0.62, 0.58, 0.8, 0.45))
    leg(-7, 0, shade, false); leg(11, 0.8, shade, true)
    if flying { uniWing(ctx, far: false) }
    // kepala
    let head = sPath { h in
        h.move(to: pt(14, 14)); h.addQuadCurve(to: pt(19.5, 18.2), control: pt(15, 18))
        h.addQuadCurve(to: pt(26, 13.2), control: pt(24.5, 17.5)); h.addQuadCurve(to: pt(24.8, 10.8), control: pt(27, 11.6))
        h.addQuadCurve(to: pt(18, 11.4), control: pt(21.5, 10)); h.addQuadCurve(to: pt(14, 14), control: pt(15, 11.8)); h.closeSubpath()
    }
    sGrad(ctx, head, [rgb(1, 1, 1), shade], [0, 1], pt(19, 18), pt(19, 10.5), outline: rgb(0.62, 0.58, 0.8, 0.55))
    sDot(ctx, pt(24.6, 12.1), 0.5, rgb(0.8, 0.55, 0.7))              // lubang hidung
    sDot(ctx, pt(21.4, 13.1), 1.7, rgb(1, 0.62, 0.8, 0.45))          // pipi merona
    sDot(ctx, pt(19.8, 15), 0.95, rgb(0.15, 0.08, 0.3))              // mata
    sDot(ctx, pt(20.1, 15.3), 0.35, rgb(1, 1, 1))
    ctx.setStrokeColor(rgb(0.15, 0.08, 0.3)); ctx.setLineWidth(0.45)
    ctx.move(to: pt(19, 15.7)); ctx.addLine(to: pt(18.2, 16.5)); ctx.strokePath()
    sFill(ctx, white, sPath { e in e.move(to: pt(15.2, 17)); e.addLine(to: pt(14.8, 21.2)); e.addLine(to: pt(17.4, 18.3)); e.closeSubpath() })   // telinga
    // tanduk emas berpilin
    let horn = sPath { h in h.move(to: pt(18.2, 18.3)); h.addLine(to: pt(24.2, 29.5)); h.addLine(to: pt(21.2, 17.4)); h.closeSubpath() }
    sGrad(ctx, horn, [rgb(1, 0.95, 0.55), rgb(1, 0.78, 0.25)], [0, 1], pt(18, 20), pt(24, 28), outline: rgb(0.85, 0.6, 0.1, 0.7))
    ctx.setStrokeColor(rgb(0.9, 0.62, 0.15, 0.85)); ctx.setLineWidth(0.45)
    for k in 1...4 { let u = CGFloat(k) * 0.2; let cx = 18.8 + 3.4 * u + (k % 2 == 0 ? 0.4 : -0.4)
        ctx.move(to: pt(cx - 1.2 + u * 1.0, 18.2 + 10 * u * 0.9)); ctx.addLine(to: pt(cx + 1.0 - u * 1.0, 18.9 + 10 * u * 0.9)); ctx.strokePath() }
    sStar(ctx, pt(24.2, 29.5), 1.5 + sin(t * 10) * 0.4, rgb(1, 1, 0.85))
    // surai pelangi
    for k in 0..<5 {
        let w = sin(t * 10 + CGFloat(k) * 0.7) * 2.2, kk = CGFloat(k)
        ctx.setStrokeColor(hsb(kk / 5 * 0.8 + 0.02, 0.7, 1, 0.95)); ctx.setLineWidth(1.7)
        ctx.move(to: pt(15.5 - kk * 0.2, 18.3 - kk * 1.7))
        ctx.addCurve(to: pt(3 + w - kk * 1.2, 14.2 - kk * 2.6 + w * 0.4), control1: pt(12, 22.2 + w * 0.4), control2: pt(7, 17 - kk))
        ctx.strokePath()
    }
    ctx.restoreGState()
}

// MARK: - Penyihir naik sapu

func drawWitch(_ ctx: CGContext) {
    let t = spriteT, w = sin(t * 8) * 1.4
    sGlow(ctx, pt(-2, 6), 28, rgb(0.7, 0.45, 1, 0.30))
    // jejak bintang ajaib di belakang sapu
    for k in 0..<7 {
        let kk = CGFloat(k), x = -26 - kk * 5.5, y = -5 + sin(t * 9 + kk * 1.1) * 2.5
        sStar(ctx, pt(x, y), 1.9 - kk * 0.17, hsb(0.72 + kk * 0.04, 0.5, 1, 0.9 - kk * 0.12))
    }
    // sapu
    ctx.setStrokeColor(rgb(0.45, 0.28, 0.14)); ctx.setLineWidth(1.7); ctx.setLineCap(.round)
    ctx.move(to: pt(-15, -4.2)); ctx.addLine(to: pt(16, -1.2)); ctx.strokePath()
    let bristles = sPath { b in
        b.move(to: pt(-15, -4.2)); b.addLine(to: pt(-25.5, -9 + w * 0.3)); b.addQuadCurve(to: pt(-26.5, -3.5 + w * 0.3), control: pt(-28, -6))
        b.addLine(to: pt(-24.5, 0.5 + w * 0.3)); b.closeSubpath()
    }
    sGrad(ctx, bristles, [rgb(0.95, 0.8, 0.35), rgb(0.72, 0.5, 0.16)], [0, 1], pt(-15, -4), pt(-26, -4), outline: rgb(0.4, 0.25, 0.08, 0.7))
    ctx.setStrokeColor(rgb(0.45, 0.28, 0.1, 0.8)); ctx.setLineWidth(0.4)
    for k in 0..<4 { let y0 = -8 + CGFloat(k) * 2.2; ctx.move(to: pt(-16.5, -4.5)); ctx.addLine(to: pt(-25.5, y0 + w * 0.3)); ctx.strokePath() }
    sLimb(ctx, [pt(-14.8, -4.1), pt(-15, -4.1)], 2.5, rgb(0.55, 0.15, 0.2))
    // kaki belakang
    sLimb(ctx, [pt(0, -3), pt(-1, -8), pt(1.8, -10.6)], 2.2, rgb(0.14, 0.1, 0.2))
    // jubah mengalir
    let cloak = sPath { c in
        c.move(to: pt(-1, 9.5)); c.addQuadCurve(to: pt(3.2, 3), control: pt(3.8, 8)); c.addQuadCurve(to: pt(3, -2.2), control: pt(3.6, 0))
        c.addQuadCurve(to: pt(-19, -1.5 + w), control: pt(-8, -6 + w * 0.5)); c.addQuadCurve(to: pt(-14, 3 + w * 0.6), control: pt(-17, 1 + w))
        c.addQuadCurve(to: pt(-6, 4), control: pt(-11, 5)); c.addQuadCurve(to: pt(-1, 9.5), control: pt(-5, 8)); c.closeSubpath()
    }
    sGrad(ctx, cloak, [rgb(0.55, 0.3, 0.85), rgb(0.28, 0.12, 0.5)], [0, 1], pt(0, 9), pt(-12, -4), outline: rgb(0.18, 0.06, 0.34, 0.8))
    sLimb(ctx, [pt(0.5, -2.5), pt(1.5, -8), pt(4.8, -10.2)], 2.4, rgb(0.2, 0.14, 0.28))   // kaki depan
    sDot(ctx, pt(5.4, -10.4), 1.3, rgb(0.08, 0.05, 0.12))
    // rambut oranye berkibar
    for k in 0..<4 {
        let kk = CGFloat(k), ww = sin(t * 9 + kk) * 1.6
        ctx.setStrokeColor(rgb(0.95, 0.5 + kk * 0.05, 0.2)); ctx.setLineWidth(1.8); ctx.setLineCap(.round)
        ctx.move(to: pt(0.5, 13.5 - kk * 0.9)); ctx.addQuadCurve(to: pt(-10 - kk * 1.2, 11 - kk * 1.6 + ww), control: pt(-4, 16 - kk + ww)); ctx.strokePath()
    }
    // kepala
    sDot(ctx, pt(2.2, 12.3), 3.2, rgb(1, 0.85, 0.72))
    sDot(ctx, pt(4.2, 11.4), 1.0, rgb(1, 0.6, 0.62, 0.55))
    sDot(ctx, pt(3.8, 12.9), 0.55, rgb(0.15, 0.08, 0.2))
    ctx.setStrokeColor(rgb(0.6, 0.2, 0.25)); ctx.setLineWidth(0.4); ctx.move(to: pt(3.2, 10.5)); ctx.addQuadCurve(to: pt(5, 10.8), control: pt(4.1, 10)); ctx.strokePath()
    // topi runcing melengkung
    let hat = sPath { h in
        h.move(to: pt(-2.6, 14.6)); h.addQuadCurve(to: pt(-9.5, 25.5 + w * 0.4), control: pt(-3.2, 21))
        h.addQuadCurve(to: pt(6, 15.2), control: pt(0, 21.5)); h.closeSubpath()
    }
    sGrad(ctx, hat, [rgb(0.42, 0.2, 0.68), rgb(0.16, 0.06, 0.3)], [0, 1], pt(0, 22), pt(0, 14.5), outline: rgb(0.1, 0.03, 0.2))
    sFill(ctx, rgb(0.14, 0.05, 0.26), sPath { $0.addEllipse(in: CGRect(x: -3.8, y: 13.5, width: 12.2, height: 3.0)) })
    sFill(ctx, rgb(1, 0.82, 0.3), sPath { $0.addRect(CGRect(x: -2.2, y: 15.3, width: 7.2, height: 1.5)) })
    sStar(ctx, pt(-1.8, 19.3), 1.5, rgb(1, 0.92, 0.5))
    // lengan memegang sapu
    sLimb(ctx, [pt(1.5, 8), pt(6.8, 4), pt(9, -0.6)], 2.4, rgb(0.42, 0.22, 0.7))
    sDot(ctx, pt(9.2, -0.8), 1.3, rgb(1, 0.85, 0.72))
}

// MARK: - Peri

func drawFairy(_ ctx: CGContext) {
    let t = spriteT, flap = sin(t * 30)
    sGlow(ctx, pt(0, 2), 30, rgb(1, 1, 0.75, 0.42 + 0.1 * sin(t * 6)))
    func wing(_ ang: CGFloat, _ len: CGFloat, _ wid: CGFloat, _ hue: CGFloat) {
        ctx.saveGState(); ctx.translateBy(x: -1, y: 4.5); ctx.rotate(by: ang)
        let p = sPath { $0.addEllipse(in: CGRect(x: -len, y: -wid / 2, width: len, height: wid)) }
        sGrad(ctx, p, [hsb(hue, 0.25, 1, 0.75), hsb(hue + 0.12, 0.35, 1, 0.35)], [0, 1], pt(0, 0), pt(-len, 0), outline: rgb(1, 1, 1, 0.8), lw: 0.5)
        ctx.setStrokeColor(rgb(1, 1, 1, 0.55)); ctx.setLineWidth(0.3); ctx.move(to: pt(0, 0)); ctx.addLine(to: pt(-len * 0.9, 0)); ctx.strokePath()
        ctx.restoreGState()
    }
    wing(2.5 + flap * 0.45, 14, 6.5, 0.5); wing(3.7 - flap * 0.35, 10, 5, 0.85)
    wing(0.75 - flap * 0.45 + 2.4, 13, 6, 0.55)
    // kaki
    sLimb(ctx, [pt(-0.8, -4), pt(-1.8, -9), pt(-2.8, -12)], 1.4, rgb(1, 0.82, 0.7))
    sLimb(ctx, [pt(1.4, -4), pt(2.6, -8.5), pt(4.2, -11)], 1.4, rgb(1, 0.82, 0.7))
    sDot(ctx, pt(-3, -12.3), 1.0, rgb(1, 0.5, 0.75)); sDot(ctx, pt(4.4, -11.4), 1.0, rgb(1, 0.5, 0.75))
    // gaun
    let skirt = sPath { s in
        s.move(to: pt(-1.6, 3)); s.addQuadCurve(to: pt(-7, -6.4), control: pt(-4, -1))
        s.addQuadCurve(to: pt(-4, -5), control: pt(-6.2, -7.4)); s.addQuadCurve(to: pt(-1, -6.6), control: pt(-2.8, -7.6))
        s.addQuadCurve(to: pt(2.4, -5.4), control: pt(0.6, -7.8)); s.addQuadCurve(to: pt(6.4, -6.2), control: pt(4.6, -7.4))
        s.addQuadCurve(to: pt(2.8, 3), control: pt(5, -1)); s.closeSubpath()
    }
    sGrad(ctx, skirt, [rgb(1, 0.65, 0.88), rgb(0.85, 0.3, 0.7)], [0, 1], pt(0, 3), pt(0, -7), outline: rgb(0.6, 0.15, 0.5, 0.6))
    sFill(ctx, rgb(1, 0.78, 0.92), sPath { b in b.move(to: pt(-1.8, 3)); b.addLine(to: pt(-1.2, 8)); b.addLine(to: pt(2.6, 8)); b.addLine(to: pt(3, 3)); b.closeSubpath() })
    // lengan: belakang & depan memegang tongkat
    sLimb(ctx, [pt(-1, 7.4), pt(-4.5, 4.5), pt(-6, 2)], 1.3, rgb(1, 0.82, 0.7))
    sLimb(ctx, [pt(2.4, 7.6), pt(6.4, 10), pt(8.6, 13)], 1.3, rgb(1, 0.82, 0.7))
    sLimb(ctx, [pt(8.6, 13), pt(12.2, 17.2)], 0.7, rgb(1, 0.9, 0.5))
    let sp = 1 + 0.25 * sin(t * 12)
    sGlow(ctx, pt(12.6, 17.8), 7, rgb(1, 1, 0.6, 0.8)); sStar(ctx, pt(12.6, 17.8), 3.2 * sp, rgb(1, 1, 0.85))
    // kepala & rambut
    sDot(ctx, pt(0.6, 12.2), 3.2, rgb(1, 0.85, 0.74))
    for k in 0..<3 {
        let kk = CGFloat(k), w = sin(t * 8 + kk) * 1.3
        ctx.setStrokeColor(rgb(0.98, 0.78, 0.3)); ctx.setLineWidth(1.6); ctx.setLineCap(.round)
        ctx.move(to: pt(-1.5, 13.8 - kk)); ctx.addQuadCurve(to: pt(-9 - kk, 9.5 - kk * 2.4 + w), control: pt(-5, 15 - kk + w)); ctx.strokePath()
    }
    sFill(ctx, rgb(0.98, 0.78, 0.3), sPath { $0.addEllipse(in: CGRect(x: -2.4, y: 12.8, width: 5.4, height: 3.6)) })
    sDot(ctx, pt(-0.8, 16.8), 1.5, rgb(0.98, 0.78, 0.3))
    sStar(ctx, pt(0.8, 16.3), 1.1, rgb(1, 0.5, 0.8))
    sDot(ctx, pt(2.2, 12.5), 0.5, rgb(0.2, 0.1, 0.25)); sDot(ctx, pt(2.9, 11.2), 0.9, rgb(1, 0.55, 0.65, 0.5))
}

// MARK: - Rusa

func drawDeer(_ ctx: CGContext, rudolph: Bool) {
    let t = spriteT, p = t * 12
    let fur = rgb(0.62, 0.40, 0.22), furDark = rgb(0.42, 0.26, 0.13), belly = rgb(0.9, 0.78, 0.6)
    func leg(_ hx: CGFloat, _ ph: CGFloat, _ col: CGColor) {
        let a1 = sin(p + ph) * 0.7, a2 = sin(p + ph - 1.2) * 0.5 - 0.4
        let k = pt(hx + sin(a1) * 5.5, -2 - cos(a1) * 5.5), f = pt(k.x + sin(a1 + a2) * 5.5, k.y - cos(a1 + a2) * 5.5)
        sLimb(ctx, [pt(hx, -2), k, f], 1.9, col); sDot(ctx, f, 1.1, rgb(0.15, 0.1, 0.07))
    }
    leg(-8, 2.4, furDark); leg(8, 3.1, furDark)
    sFill(ctx, rgb(1, 1, 1), sPath { s in s.move(to: pt(-12, 2)); s.addQuadCurve(to: pt(-15, 5), control: pt(-14, 2.5)); s.addQuadCurve(to: pt(-11.5, 0), control: pt(-13.5, 4)); s.closeSubpath() })   // ekor
    let body = sPath { $0.addEllipse(in: CGRect(x: -12.5, y: -4.6, width: 25, height: 10)) }
    sGrad(ctx, body, [fur, rgb(0.5, 0.32, 0.17), belly], [0, 0.6, 1], pt(0, 5.4), pt(0, -4.6), outline: rgb(0.3, 0.18, 0.08, 0.6))
    let neck = sPath { n in
        n.move(to: pt(6, 4)); n.addQuadCurve(to: pt(15, 13), control: pt(7.5, 10)); n.addLine(to: pt(18, 10.4)); n.addQuadCurve(to: pt(11, -1), control: pt(15, 5)); n.closeSubpath()
    }
    sGrad(ctx, neck, [fur, furDark], [0, 1], pt(10, 13), pt(13, 0))
    sFill(ctx, rgb(0.95, 0.9, 0.8), sPath { n in n.move(to: pt(11, 4)); n.addQuadCurve(to: pt(16.4, 10.8), control: pt(12.4, 9)); n.addLine(to: pt(15.4, 11.4)); n.addQuadCurve(to: pt(10.2, 3.5), control: pt(11.6, 7)); n.closeSubpath() })
    leg(-5.5, 0, fur); leg(10.5, 0.7, fur)
    // kepala
    let head = sPath { h in
        h.move(to: pt(13.6, 12.6)); h.addQuadCurve(to: pt(18.5, 15), control: pt(14.5, 15)); h.addQuadCurve(to: pt(23.6, 11), control: pt(22, 14.6))
        h.addQuadCurve(to: pt(22.2, 9.2), control: pt(24.6, 9.6)); h.addQuadCurve(to: pt(16.6, 9.8), control: pt(19.6, 8.4)); h.closeSubpath()
    }
    sGrad(ctx, head, [fur, furDark], [0, 1], pt(18, 15), pt(18, 9), outline: rgb(0.3, 0.18, 0.08, 0.6))
    sFill(ctx, rgb(0.93, 0.85, 0.72), sPath { $0.addEllipse(in: CGRect(x: 19.4, y: 9.2, width: 5, height: 3.3)) })
    sFill(ctx, fur, sPath { e in e.move(to: pt(14.6, 14.4)); e.addLine(to: pt(12, 17.6)); e.addLine(to: pt(16.4, 15.6)); e.closeSubpath() })
    sDot(ctx, pt(18.6, 12.6), 0.8, rgb(0.08, 0.05, 0.05)); sDot(ctx, pt(18.9, 12.9), 0.3, rgb(1, 1, 1))
    if rudolph {
        let g = 0.75 + 0.25 * sin(t * 8)
        sGlow(ctx, pt(24, 11.3), 8, rgb(1, 0.1, 0.1, 0.9 * g)); sDot(ctx, pt(24, 11.3), 1.7, rgb(1, 0.2, 0.15))
    } else { sDot(ctx, pt(24, 11.2), 1.2, rgb(0.1, 0.06, 0.05)) }
    // tanduk bercabang
    ctx.setStrokeColor(rgb(0.78, 0.62, 0.38)); ctx.setLineWidth(1.3); ctx.setLineCap(.round)
    ctx.move(to: pt(16, 15.2)); ctx.addQuadCurve(to: pt(12, 24), control: pt(13, 19)); ctx.strokePath()
    ctx.setLineWidth(0.95)
    ctx.move(to: pt(14, 19.6)); ctx.addLine(to: pt(16.8, 22.4)); ctx.move(to: pt(13, 21.8)); ctx.addLine(to: pt(10.2, 23)); ctx.move(to: pt(12.2, 23.6)); ctx.addLine(to: pt(13.4, 26.4)); ctx.strokePath()
}

// MARK: - Kereta salju Santa

func drawSleigh(_ ctx: CGContext) {
    let t = spriteT
    // tali kekang ke rusa
    ctx.setStrokeColor(rgb(0.9, 0.78, 0.4)); ctx.setLineWidth(0.5)
    ctx.move(to: pt(15, 3)); ctx.addQuadCurve(to: pt(38, 4), control: pt(26, 1)); ctx.move(to: pt(15, 3)); ctx.addQuadCurve(to: pt(60, 5), control: pt(38, -1)); ctx.strokePath()
    // karung hadiah
    sFill(ctx, rgb(0.55, 0.38, 0.2), sPath { s in s.move(to: pt(-15, 1)); s.addQuadCurve(to: pt(-10, 12), control: pt(-21, 8)); s.addQuadCurve(to: pt(-5, 1), control: pt(-6, 8)); s.closeSubpath() })
    sFill(ctx, rgb(0.9, 0.2, 0.25), sPath { $0.addRect(CGRect(x: -11.2, y: 9.5, width: 2.8, height: 2)) })
    sFill(ctx, rgb(0.3, 0.7, 0.4), sPath { $0.addRect(CGRect(x: -7, y: 0.5, width: 4, height: 4)) })
    sFill(ctx, rgb(1, 0.85, 0.3), sPath { $0.addRect(CGRect(x: -5.3, y: 0.5, width: 0.8, height: 4)) })
    // badan kereta
    let hull = sPath { h in
        h.move(to: pt(-18, 7)); h.addQuadCurve(to: pt(-16, -4), control: pt(-19, 1)); h.addLine(to: pt(14, -4))
        h.addQuadCurve(to: pt(21, 5), control: pt(20, -2)); h.addQuadCurve(to: pt(12, 1.5), control: pt(17, 2.4)); h.addLine(to: pt(-6, 1.5))
        h.addQuadCurve(to: pt(-18, 7), control: pt(-12, 1)); h.closeSubpath()
    }
    sGrad(ctx, hull, [rgb(0.95, 0.2, 0.22), rgb(0.6, 0.05, 0.1)], [0, 1], pt(0, 6), pt(0, -4), outline: rgb(0.35, 0.02, 0.05), lw: 0.6)
    ctx.setStrokeColor(rgb(1, 0.85, 0.35)); ctx.setLineWidth(0.9)
    ctx.move(to: pt(-16, -2.6)); ctx.addLine(to: pt(14, -2.6)); ctx.strokePath()
    // landasan emas melengkung
    ctx.setStrokeColor(rgb(0.98, 0.8, 0.3)); ctx.setLineWidth(1.4); ctx.setLineCap(.round)
    ctx.move(to: pt(-19, -8)); ctx.addLine(to: pt(17, -8)); ctx.addQuadCurve(to: pt(23, -2), control: pt(23, -8)); ctx.addQuadCurve(to: pt(19.6, -1), control: pt(22, 0)); ctx.strokePath()
    ctx.setLineWidth(0.9); ctx.move(to: pt(-10, -4)); ctx.addLine(to: pt(-10, -8)); ctx.move(to: pt(8, -4)); ctx.addLine(to: pt(8, -8)); ctx.strokePath()
    // Santa
    let coat = sPath { c in c.move(to: pt(-6, 1.5)); c.addQuadCurve(to: pt(-3, 12), control: pt(-8, 8)); c.addLine(to: pt(4, 12)); c.addQuadCurve(to: pt(6, 1.5), control: pt(7, 8)); c.closeSubpath() }
    sGrad(ctx, coat, [rgb(0.98, 0.25, 0.25), rgb(0.7, 0.08, 0.12)], [0, 1], pt(0, 12), pt(0, 1.5), outline: rgb(0.4, 0.03, 0.06, 0.8))
    sFill(ctx, rgb(0.15, 0.1, 0.1), sPath { $0.addRect(CGRect(x: -5.6, y: 4.6, width: 11.4, height: 1.3)) })
    sFill(ctx, rgb(1, 0.85, 0.3), sPath { $0.addRect(CGRect(x: -0.6, y: 4.5, width: 1.6, height: 1.5)) })
    sFill(ctx, rgb(1, 1, 1), sPath { $0.addRect(CGRect(x: -0.4, y: 1.8, width: 1.4, height: 9.4)) })
    sLimb(ctx, [pt(4, 9.5), pt(8.8, 6.4), pt(13.6, 4.2)], 2.6, rgb(0.9, 0.15, 0.2)); sDot(ctx, pt(14, 4.1), 1.4, rgb(0.15, 0.1, 0.1))
    sDot(ctx, pt(0.8, 15.4), 3.4, rgb(1, 0.82, 0.7))
    sFill(ctx, rgb(1, 1, 1), sPath { b in b.move(to: pt(-2.6, 15)); b.addQuadCurve(to: pt(0.8, 9.6), control: pt(-3.4, 10.6)); b.addQuadCurve(to: pt(4.4, 15), control: pt(5, 10.6)); b.addQuadCurve(to: pt(0.8, 13), control: pt(2.6, 12.8)); b.addQuadCurve(to: pt(-2.6, 15), control: pt(-1, 12.8)); b.closeSubpath() })
    sDot(ctx, pt(2.2, 16), 0.5, rgb(0.1, 0.05, 0.05)); sDot(ctx, pt(2.5, 15.4), 0.7, rgb(1, 0.55, 0.6, 0.6))
    let hat = sPath { h in h.move(to: pt(-2.8, 17.2)); h.addQuadCurve(to: pt(-6.6, 22 + sin(t * 8) * 0.5), control: pt(-3.6, 21.5)); h.addQuadCurve(to: pt(4.4, 17.4), control: pt(1, 23)); h.closeSubpath() }
    sGrad(ctx, hat, [rgb(0.98, 0.25, 0.25), rgb(0.7, 0.08, 0.12)], [0, 1], pt(0, 22), pt(0, 17))
    sFill(ctx, rgb(1, 1, 1), sPath { $0.addRoundedRect(in: CGRect(x: -3.6, y: 16.2, width: 9, height: 2.2), cornerWidth: 1.1, cornerHeight: 1.1) })
    sDot(ctx, pt(-6.8, 22.2 + sin(t * 8) * 0.5), 1.5, rgb(1, 1, 1))
}

// MARK: - Astronot

func drawAstronaut(_ ctx: CGContext) {
    let t = spriteT, w = sin(t * 2.6)
    // tali pengaman
    ctx.setStrokeColor(rgb(0.9, 0.9, 1, 0.6)); ctx.setLineWidth(0.6)
    ctx.move(to: pt(-9, 0)); ctx.addCurve(to: pt(-70, -6), control1: pt(-26, 8 + w * 3), control2: pt(-45, -10)); ctx.strokePath()
    sGlow(ctx, pt(0, 2), 26, rgb(0.55, 0.7, 1, 0.28))
    let suit = rgb(0.96, 0.97, 1), suitShade = rgb(0.72, 0.76, 0.88)
    // tangan & kaki melayang
    sLimb(ctx, [pt(-3, -6), pt(-7 + w, -11), pt(-11 + w, -12.4 - w)], 3.4, suitShade); sDot(ctx, pt(-11.5 + w, -12.6 - w), 1.7, rgb(0.5, 0.52, 0.6))
    sLimb(ctx, [pt(2, -6), pt(7, -9), pt(11.5, -7.6 + w)], 3.4, suit); sDot(ctx, pt(12, -7.6 + w), 1.7, rgb(0.5, 0.52, 0.6))
    // ransel
    sFill(ctx, rgb(0.78, 0.8, 0.9), sPath { $0.addRoundedRect(in: CGRect(x: -11.4, y: -6, width: 6.6, height: 13), cornerWidth: 2, cornerHeight: 2) })
    sFill(ctx, rgb(0.4, 0.45, 0.6), sPath { $0.addRect(CGRect(x: -11, y: -2, width: 1.8, height: 6)) })
    // semburan kecil dari ransel
    sGlow(ctx, pt(-13, -3), 5 + abs(sin(t * 20)) * 2, rgb(0.6, 0.85, 1, 0.75))
    // badan
    let torso = sPath { $0.addRoundedRect(in: CGRect(x: -6, y: -8, width: 12.4, height: 15), cornerWidth: 5, cornerHeight: 5) }
    sGrad(ctx, torso, [rgb(1, 1, 1), suit, suitShade], [0, 0.5, 1], pt(-6, 7), pt(6, -8), outline: rgb(0.55, 0.6, 0.78, 0.7))
    sFill(ctx, rgb(0.3, 0.35, 0.5), sPath { $0.addRoundedRect(in: CGRect(x: -1.6, y: -1.2, width: 7.4, height: 5), cornerWidth: 1, cornerHeight: 1) })
    sDot(ctx, pt(0.4, 1.6), 0.8, rgb(1, 0.4, 0.4)); sDot(ctx, pt(2.8, 1.6), 0.8, rgb(0.4, 1, 0.5)); sDot(ctx, pt(5, 1.6), 0.8, rgb(0.4, 0.7, 1))
    sFill(ctx, rgb(0.9, 0.2, 0.25), sPath { $0.addRect(CGRect(x: -4.8, y: 3.6, width: 3.2, height: 1.1)) }); sFill(ctx, rgb(0.2, 0.3, 0.8), sPath { $0.addRect(CGRect(x: -4.8, y: 4.7, width: 3.2, height: 1.1)) })
    // kaki bawah
    sLimb(ctx, [pt(-2, -7), pt(-4.5, -12), pt(-8, -14.4 + w)], 3.6, suit); sDot(ctx, pt(-8.6, -14.8 + w), 2, rgb(0.45, 0.48, 0.58))
    sLimb(ctx, [pt(3, -7), pt(6, -12.4), pt(5.2, -17 - w)], 3.6, suitShade); sDot(ctx, pt(5.2, -17.6 - w), 2, rgb(0.45, 0.48, 0.58))
    // lengan melambai
    sLimb(ctx, [pt(4, 5), pt(9.4, 9), pt(12.6 + w * 1.5, 14 + w)], 3.3, suit); sDot(ctx, pt(12.8 + w * 1.5, 14.6 + w), 1.8, rgb(0.5, 0.52, 0.6))
    // helm
    sDot(ctx, pt(1.5, 11), 7.6, suitShade)
    sGrad(ctx, sPath { $0.addEllipse(in: CGRect(x: -6, y: 3.6, width: 15, height: 15)) }, [rgb(1, 1, 1), rgb(0.86, 0.9, 1)], [0, 1], pt(-5, 18), pt(8, 4), outline: rgb(0.55, 0.6, 0.78, 0.8))
    let visor = sPath { $0.addEllipse(in: CGRect(x: 0, y: 6.8, width: 9.8, height: 8.6)) }
    sGrad(ctx, visor, [rgb(1, 0.82, 0.4), rgb(0.35, 0.3, 0.55), rgb(0.1, 0.12, 0.3)], [0, 0.5, 1], pt(1, 15.4), pt(9, 7), outline: rgb(0.2, 0.2, 0.35), lw: 0.6)
    sFill(ctx, rgb(1, 1, 1, 0.75), sPath { $0.addEllipse(in: CGRect(x: 1.8, y: 11.6, width: 3.6, height: 1.8)) })
    sDot(ctx, pt(7.6, 8.6), 0.7, rgb(1, 1, 1, 0.6))
}

// MARK: - Lumba-lumba (menghadap kanan)

func drawDolphin(_ ctx: CGContext) {
    let t = spriteT, fl = sin(t * 10) * 0.35
    // tetesan air di belakang
    for k in 0..<6 {
        let kk = CGFloat(k), x = -22 - kk * 5.2, y = sin(t * 8 + kk * 1.4) * 5 - kk * 0.6
        sDot(ctx, pt(x, y), 1.5 - kk * 0.18, rgb(0.7, 0.92, 1, 0.85 - kk * 0.12))
    }
    // ekor (fluke)
    ctx.saveGState(); ctx.translateBy(x: -15, y: 0.4); ctx.rotate(by: fl)
    let fluke = sPath { f in
        f.move(to: pt(2, 1.4)); f.addQuadCurve(to: pt(-10, 8), control: pt(-4, 3)); f.addQuadCurve(to: pt(-6.5, 0), control: pt(-8.5, 3.5))
        f.addQuadCurve(to: pt(-10, -8), control: pt(-8.5, -3.5)); f.addQuadCurve(to: pt(2, -1.4), control: pt(-4, -3)); f.closeSubpath()
    }
    sGrad(ctx, fluke, [rgb(0.3, 0.5, 0.72), rgb(0.2, 0.36, 0.56)], [0, 1], pt(0, 4), pt(0, -4), outline: rgb(0.1, 0.22, 0.38, 0.7))
    ctx.restoreGState()
    // sirip punggung
    sFill(ctx, rgb(0.24, 0.42, 0.64), sPath { d in d.move(to: pt(2, 6.4)); d.addQuadCurve(to: pt(-5.4, 13.4), control: pt(-1, 11.5)); d.addQuadCurve(to: pt(-7.5, 4.4), control: pt(-5.6, 8)); d.closeSubpath() })
    // badan
    let body = sPath { b in
        b.move(to: pt(26, 1.2)); b.addQuadCurve(to: pt(19, 4.6), control: pt(23, 1.6)); b.addQuadCurve(to: pt(10, 8), control: pt(15, 8.2))
        b.addCurve(to: pt(-15, 1.6), control1: pt(0, 8.6), control2: pt(-9, 5)); b.addLine(to: pt(-15, -1.4))
        b.addCurve(to: pt(9, -6), control1: pt(-8, -4.5), control2: pt(0, -6.6)); b.addQuadCurve(to: pt(21, -2.2), control: pt(17, -5.2)); b.addQuadCurve(to: pt(26, 1.2), control: pt(24.4, -1.2)); b.closeSubpath()
    }
    sGrad(ctx, body, [rgb(0.32, 0.56, 0.82), rgb(0.55, 0.78, 0.95), rgb(0.93, 0.97, 1)], [0, 0.55, 1], pt(0, 8.4), pt(0, -6.4), outline: rgb(0.12, 0.28, 0.5, 0.7), lw: 0.6)
    sFill(ctx, rgb(1, 1, 1, 0.3), sPath { $0.addEllipse(in: CGRect(x: -2, y: 4.8, width: 14, height: 1.8)) })
    // sirip dada
    sFill(ctx, rgb(0.28, 0.5, 0.76), sPath { f in f.move(to: pt(10, -3)); f.addQuadCurve(to: pt(2, -10.6), control: pt(8, -8)); f.addQuadCurve(to: pt(5.4, -2.6), control: pt(2.6, -5.6)); f.closeSubpath() })
    // mulut tersenyum & mata
    ctx.setStrokeColor(rgb(0.12, 0.25, 0.42)); ctx.setLineWidth(0.5)
    ctx.move(to: pt(25.6, 0.4)); ctx.addQuadCurve(to: pt(17, -1.3), control: pt(21.6, -2.3)); ctx.strokePath()
    sDot(ctx, pt(16.2, 2.8), 1.15, rgb(0.04, 0.08, 0.15)); sDot(ctx, pt(16.5, 3.2), 0.4, rgb(1, 1, 1))
}

// MARK: - Penari disko

func drawDancer(_ ctx: CGContext) {
    let t = spriteT, s = sin(t * 9), bob = abs(s) * 1.1
    let hue = t * 0.6
    sGlow(ctx, pt(0, 4), 28, hsb(hue, 0.8, 1, 0.45))
    ctx.saveGState(); ctx.translateBy(x: 0, y: bob); ctx.rotate(by: s * 0.04)
    let suit = rgb(0.97, 0.97, 1), suitShade = rgb(0.76, 0.78, 0.9), skin = rgb(0.92, 0.72, 0.58)
    // kaki: tumpuan & tendangan ke samping
    sLimb(ctx, [pt(-2, 0), pt(-3, -7.4), pt(-3.4, -14)], 3.6, suitShade)
    sFill(ctx, suitShade, sPath { f in f.move(to: pt(-4.6, -11)); f.addLine(to: pt(-6.4, -15)); f.addLine(to: pt(-1.2, -15)); f.addLine(to: pt(-2.2, -11)); f.closeSubpath() })
    sFill(ctx, rgb(0.08, 0.07, 0.1), sPath { $0.addRoundedRect(in: CGRect(x: -7.2, y: -17, width: 5.6, height: 2.4), cornerWidth: 1, cornerHeight: 1) })
    let kick = sin(t * 9) * 0.25
    sLimb(ctx, [pt(2, 0), pt(6 + kick * 3, -6), pt(9.4 + kick * 5, -11.2)], 3.6, suit)
    sFill(ctx, suit, sPath { f in f.move(to: pt(8 + kick * 5, -8.6)); f.addLine(to: pt(12.8 + kick * 5, -13.2)); f.addLine(to: pt(8.6 + kick * 5, -13.4)); f.closeSubpath() })
    sFill(ctx, rgb(0.08, 0.07, 0.1), sPath { $0.addRoundedRect(in: CGRect(x: 9 + kick * 5, y: -15.6, width: 5.4, height: 2.4), cornerWidth: 1, cornerHeight: 1) })
    // lengan di pinggang
    sLimb(ctx, [pt(-3.6, 10.5), pt(-8.6, 6.6), pt(-4.4, 2.6)], 2.8, suitShade); sDot(ctx, pt(-4.2, 2.4), 1.4, skin)
    // badan jas putih & kemeja gelap
    let torso = sPath { b in b.move(to: pt(-4.6, 11.4)); b.addLine(to: pt(4.6, 11.4)); b.addQuadCurve(to: pt(3.4, 0), control: pt(4.8, 6)); b.addLine(to: pt(-3.4, 0)); b.addQuadCurve(to: pt(-4.6, 11.4), control: pt(-4.8, 6)); b.closeSubpath() }
    sGrad(ctx, torso, [rgb(1, 1, 1), suit, suitShade], [0, 0.5, 1], pt(-4, 11), pt(4, 0), outline: rgb(0.6, 0.62, 0.78, 0.6))
    sFill(ctx, rgb(0.28, 0.1, 0.4), sPath { v in v.move(to: pt(-1.6, 11.4)); v.addLine(to: pt(1.6, 11.4)); v.addLine(to: pt(0, 3.6)); v.closeSubpath() })
    sFill(ctx, suit, sPath { l in l.move(to: pt(-1.8, 11.4)); l.addLine(to: pt(-6.4, 10.6)); l.addLine(to: pt(-2.2, 7.2)); l.closeSubpath() })
    sFill(ctx, suit, sPath { l in l.move(to: pt(1.8, 11.4)); l.addLine(to: pt(6.4, 10.6)); l.addLine(to: pt(2.2, 7.2)); l.closeSubpath() })
    ctx.setStrokeColor(rgb(0.6, 0.62, 0.78, 0.6)); ctx.setLineWidth(0.4); ctx.move(to: pt(-1.8, 11.4)); ctx.addLine(to: pt(-6.4, 10.6)); ctx.addLine(to: pt(-2.2, 7.2)); ctx.move(to: pt(1.8, 11.4)); ctx.addLine(to: pt(6.4, 10.6)); ctx.addLine(to: pt(2.2, 7.2)); ctx.strokePath()
    // lengan menunjuk ke atas (gaya disko)
    let up = sin(t * 9 + 0.6) * 1.2
    sLimb(ctx, [pt(3.6, 10.6), pt(8.6, 15.4), pt(12 + up, 21.4)], 2.8, suit)
    sDot(ctx, pt(12.2 + up, 21.8), 1.4, skin)
    ctx.setStrokeColor(skin); ctx.setLineWidth(0.8); ctx.setLineCap(.round); ctx.move(to: pt(12.4 + up, 22.2)); ctx.addLine(to: pt(13.6 + up, 25)); ctx.strokePath()
    // kepala: rambut afro, kacamata hitam, senyum
    sDot(ctx, pt(-0.4, 16.8), 4.6, rgb(0.16, 0.09, 0.06))
    sDot(ctx, pt(0.6, 15.4), 3.3, skin)
    sFill(ctx, rgb(0.05, 0.05, 0.08), sPath { $0.addRoundedRect(in: CGRect(x: 0.6, y: 15.4, width: 4.2, height: 1.8), cornerWidth: 0.8, cornerHeight: 0.8) })
    sFill(ctx, rgb(1, 1, 1, 0.5), sPath { $0.addRect(CGRect(x: 1.4, y: 16.4, width: 1.2, height: 0.5)) })
    ctx.setStrokeColor(rgb(0.5, 0.15, 0.15)); ctx.setLineWidth(0.5); ctx.move(to: pt(1.6, 13.4)); ctx.addQuadCurve(to: pt(3.6, 13.9), control: pt(2.6, 12.6)); ctx.strokePath()
    ctx.restoreGState()
    // pantulan lampu warna-warni di siluet
    ctx.saveGState(); ctx.setBlendMode(.plusLighter); sGlow(ctx, pt(3, 8), 14, hsb(hue + 0.4, 0.9, 1, 0.3)); ctx.restoreGState()
}

// MARK: - Bola disko

func drawDiscoBall(_ ctx: CGContext) {
    let t = spriteT
    ctx.setStrokeColor(rgb(0.8, 0.8, 0.85)); ctx.setLineWidth(0.5); ctx.move(to: pt(0, 8)); ctx.addLine(to: pt(0, 30)); ctx.strokePath()
    sGlow(ctx, pt(0, 0), 16, rgb(1, 1, 1, 0.35))
    let ball = sPath { $0.addEllipse(in: CGRect(x: -8, y: -8, width: 16, height: 16)) }
    sGrad(ctx, ball, [rgb(1, 1, 1), rgb(0.7, 0.72, 0.8), rgb(0.35, 0.36, 0.45)], [0, 0.5, 1], pt(-6, 7), pt(6, -7), outline: rgb(0.3, 0.3, 0.4), lw: 0.5)
    ctx.saveGState(); ctx.addPath(ball); ctx.clip()
    ctx.setStrokeColor(rgb(0.2, 0.2, 0.3, 0.45)); ctx.setLineWidth(0.35)
    for k in -3...3 { let y = CGFloat(k) * 2.4; ctx.move(to: pt(-8, y)); ctx.addLine(to: pt(8, y)) }
    for k in -3...3 { let x = CGFloat(k) * 2.4 + sin(t * 2) * 1.2; ctx.move(to: pt(x, -8)); ctx.addQuadCurve(to: pt(x, 8), control: pt(x * 1.5, 0)) }
    ctx.strokePath()
    for k in 0..<6 {
        let kk = CGFloat(k), x = cos(t * 2 + kk * 1.1) * 6, y = sin(t * 3 + kk * 2.3) * 6
        sDot(ctx, pt(x, y), 1.1, hsb(t * 0.5 + kk * 0.17, 0.5, 1, 0.9))
    }
    ctx.restoreGState()
}

// MARK: - Utilitas animasi

func sstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat { let u = max(0, min(1, (x - a) / (b - a))); return u * u * (3 - 2 * u) }

// MARK: - Tikus (kaki di y = 0, menghadap kanan). mood: 0 lari, 1 pusing, 2 meledek, 3 tertawa

func drawMouse(_ ctx: CGContext, mood: Int) {
    let t = spriteT, run = mood == 0 ? sin(t * 24) : 0
    let fur = rgb(0.62, 0.62, 0.7), furD = rgb(0.45, 0.45, 0.55), pink = rgb(1, 0.65, 0.72)
    // ekor
    ctx.setStrokeColor(pink); ctx.setLineWidth(0.9); ctx.setLineCap(.round)
    ctx.move(to: pt(-8, 4)); ctx.addCurve(to: pt(-19, 6 + sin(t * 9) * 2.4), control1: pt(-13, 0), control2: pt(-14, 8)); ctx.strokePath()
    // kaki lari
    let lg: CGFloat = 1.3 * run
    sLimb(ctx, [pt(-4, 2.4), pt(-5 + lg, 0.2)], 1.5, furD); sLimb(ctx, [pt(3, 2.4), pt(4 - lg, 0.2)], 1.5, furD)
    let body = sPath { $0.addEllipse(in: CGRect(x: -9, y: 1.6, width: 17, height: 8)) }
    sGrad(ctx, body, [rgb(0.8, 0.8, 0.86), fur, furD], [0, 0.5, 1], pt(0, 9.6), pt(0, 1.6), outline: rgb(0.3, 0.3, 0.4, 0.6))
    sFill(ctx, rgb(0.95, 0.88, 0.9), sPath { $0.addEllipse(in: CGRect(x: -3, y: 2, width: 9, height: 3.6)) })
    // kepala, telinga besar
    sDot(ctx, pt(6.4, 5.6), 0.01, fur)
    let head = sPath { h in h.move(to: pt(5, 8.6)); h.addQuadCurve(to: pt(14.4, 5.2), control: pt(11, 9.8)); h.addQuadCurve(to: pt(5.6, 2.4), control: pt(11, 2.2)); h.closeSubpath() }
    sGrad(ctx, head, [rgb(0.8, 0.8, 0.86), fur], [0, 1], pt(8, 9), pt(8, 2.4), outline: rgb(0.3, 0.3, 0.4, 0.6))
    sDot(ctx, pt(5.6, 10.2), 3.0, furD); sDot(ctx, pt(5.6, 10.2), 2.0, pink)
    sDot(ctx, pt(9.4, 10), 2.4, furD); sDot(ctx, pt(9.4, 10), 1.5, pink)
    sDot(ctx, pt(14.2, 5.2), 0.9, rgb(1, 0.4, 0.55))
    // mata
    if mood == 1 {
        ctx.setStrokeColor(rgb(0.1, 0.05, 0.1)); ctx.setLineWidth(0.5)
        ctx.move(to: pt(9.4, 6.2)); ctx.addLine(to: pt(11, 7.8)); ctx.move(to: pt(9.4, 7.8)); ctx.addLine(to: pt(11, 6.2)); ctx.strokePath()
    } else if mood == 2 || mood == 3 {
        ctx.setStrokeColor(rgb(0.1, 0.05, 0.1)); ctx.setLineWidth(0.55); ctx.move(to: pt(9.2, 6.6)); ctx.addQuadCurve(to: pt(11.2, 6.6), control: pt(10.2, 8.4)); ctx.strokePath()
    } else { sDot(ctx, pt(10.2, 6.9), 0.9, rgb(0.05, 0.03, 0.08)); sDot(ctx, pt(10.5, 7.2), 0.3, rgb(1, 1, 1)) }
    // kumis
    ctx.setStrokeColor(rgb(0.2, 0.2, 0.3, 0.7)); ctx.setLineWidth(0.3)
    ctx.move(to: pt(12, 4.4)); ctx.addLine(to: pt(17, 5.4)); ctx.move(to: pt(12, 4)); ctx.addLine(to: pt(17, 3.4)); ctx.strokePath()
    if mood == 2 { sFill(ctx, rgb(1, 0.35, 0.5), sPath { $0.addRoundedRect(in: CGRect(x: 11.6, y: 1.6, width: 2.4, height: 3.2), cornerWidth: 1.1, cornerHeight: 1.1) }) }   // lidah menjulur
    if mood == 3 { sFill(ctx, rgb(0.4, 0.05, 0.1), sPath { $0.addEllipse(in: CGRect(x: 10.6, y: 2.2, width: 3.4, height: 2.4)) }); sFill(ctx, rgb(1, 1, 1), sPath { $0.addRect(CGRect(x: 11.2, y: 4.2, width: 2, height: 0.7)) }) }
}

// MARK: - Palu mainan (pegangan di y = 0, kepala di atas)

func drawHammer(_ ctx: CGContext, angle: CGFloat) {
    ctx.saveGState(); ctx.rotate(by: angle)
    sLimb(ctx, [pt(0, -2), pt(0, 13)], 1.6, rgb(0.6, 0.4, 0.2))
    let head = sPath { $0.addRoundedRect(in: CGRect(x: -5.5, y: 12, width: 11, height: 7), cornerWidth: 1.8, cornerHeight: 1.8) }
    sGrad(ctx, head, [rgb(1, 0.5, 0.5), rgb(0.85, 0.15, 0.2), rgb(0.55, 0.05, 0.1)], [0, 0.5, 1], pt(0, 19), pt(0, 12), outline: rgb(0.3, 0.02, 0.05), lw: 0.5)
    sFill(ctx, rgb(1, 0.85, 0.3), sPath { $0.addRect(CGRect(x: -5.5, y: 14.2, width: 11, height: 1)) })
    ctx.restoreGState()
}

// MARK: - Bintang pusing & ledakan teks

func drawDizzy(_ ctx: CGContext) {
    for k in 0..<3 {
        let a = spriteT * 6 + CGFloat(k) * 2.094
        sStar(ctx, pt(cos(a) * 7, sin(a) * 2.2 + 2), 2.1, rgb(1, 0.9, 0.25))
    }
}

func drawBurst(_ ctx: CGContext, _ text: String, _ s: CGFloat, _ col: CGColor) {
    ctx.saveGState(); ctx.scaleBy(x: s, y: s)
    ctx.beginPath()
    for k in 0..<16 { let a = CGFloat(k) * .pi / 8, r: CGFloat = k % 2 == 0 ? 14 : 8.5; let q = pt(cos(a) * r * 1.5, sin(a) * r)
        if k == 0 { ctx.move(to: q) } else { ctx.addLine(to: q) } }
    ctx.closePath(); ctx.setFillColor(col); ctx.setStrokeColor(rgb(0.7, 0.05, 0.05)); ctx.setLineWidth(0.9); ctx.drawPath(using: .fillStroke)
    let font = NSFont.systemFont(ofSize: 8.5, weight: .black)
    let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(red: 0.75, green: 0.05, blue: 0.05, alpha: 1)])
    let z = str.size(); str.draw(at: NSPoint(x: -z.width / 2, y: -z.height / 2))
    ctx.restoreGState()
}

// MARK: - Ikan kecil (menghadap kanan)

func drawSmallFish(_ ctx: CGContext, hue: CGFloat) {
    let t = spriteT, sw = sin(t * 14 + hue * 9) * 2
    sFill(ctx, hsb(hue, 0.8, 0.9), sPath { f in f.move(to: pt(-5, 0)); f.addLine(to: pt(-11, 4 + sw * 0.4)); f.addLine(to: pt(-10, 0)); f.addLine(to: pt(-11, -4 - sw * 0.4)); f.closeSubpath() })
    let body = sPath { $0.addEllipse(in: CGRect(x: -7, y: -4, width: 14, height: 8)) }
    sGrad(ctx, body, [hsb(hue, 0.5, 1), hsb(hue, 0.9, 0.95), hsb(hue + 0.03, 0.9, 0.7)], [0, 0.5, 1], pt(0, 4), pt(0, -4), outline: hsb(hue, 0.9, 0.5, 0.7))
    sFill(ctx, rgb(1, 1, 1, 0.55), sPath { $0.addRect(CGRect(x: -1.5, y: -3.6, width: 1.3, height: 7.2)) })
    sDot(ctx, pt(4, 1), 1.1, rgb(1, 1, 1)); sDot(ctx, pt(4.3, 1), 0.55, rgb(0, 0, 0))
}

// MARK: - Burung phoenix

func drawPhoenix(_ ctx: CGContext) {
    let t = spriteT, fl = sin(t * 9)
    sGlow(ctx, pt(0, 0), 42, rgb(1, 0.55, 0.1, 0.5 + 0.1 * sin(t * 7)))
    for k in 0..<3 {   // ekor api
        let kk = CGFloat(k), w = sin(t * 7 + kk * 1.2) * 3.5
        let tail = sPath { p in p.move(to: pt(-6, kk * 1.2 - 1)); p.addCurve(to: pt(-36 - kk * 4, -6 + kk * 5 + w), control1: pt(-16, 6 + w), control2: pt(-24, -8 - w)); p.addCurve(to: pt(-6, kk * 1.2 + 1.4), control1: pt(-24, -2 + w), control2: pt(-16, 1)); p.closeSubpath() }
        sGrad(ctx, tail, [rgb(1, 0.9, 0.3, 0.9), rgb(1, 0.4, 0.1, 0.8), rgb(0.9, 0.1, 0.1, 0)], [0, 0.5, 1], pt(-6, 0), pt(-36, 0))
    }
    func wing(_ far: Bool) {
        ctx.saveGState(); ctx.translateBy(x: 1, y: 2); ctx.rotate(by: 1.5 + fl * 0.7 + (far ? 0.25 : 0)); if far { ctx.setAlpha(0.7) }
        for k in 0..<7 {
            let kk = CGFloat(k), a = -0.3 + kk * 0.2, len = 24 - abs(kk - 2) * 2.2
            ctx.saveGState(); ctx.rotate(by: a)
            let f = sPath { p in p.move(to: pt(0, 0)); p.addQuadCurve(to: pt(len, 0), control: pt(len * 0.5, 4.2)); p.addQuadCurve(to: pt(0, 0), control: pt(len * 0.5, -2.8)) }
            sGrad(ctx, f, [rgb(1, 0.25, 0.1), rgb(1, 0.6, 0.15), rgb(1, 0.95, 0.4)], [0, 0.6, 1], pt(0, 0), pt(len, 0), outline: rgb(0.7, 0.1, 0.05, 0.5), lw: 0.3)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }
    wing(true)
    let body = sPath { p in p.move(to: pt(-7, 0)); p.addQuadCurve(to: pt(9, 4), control: pt(0, 8)); p.addQuadCurve(to: pt(-7, 0), control: pt(2, -5)); p.closeSubpath() }
    sGrad(ctx, body, [rgb(1, 0.95, 0.5), rgb(1, 0.5, 0.1), rgb(0.85, 0.1, 0.1)], [0, 0.5, 1], pt(0, 7), pt(0, -4), outline: rgb(0.6, 0.05, 0.05, 0.6))
    sDot(ctx, pt(11, 5.6), 3.2, rgb(1, 0.6, 0.15))
    sFill(ctx, rgb(1, 0.85, 0.2), sPath { b in b.move(to: pt(13.6, 6.6)); b.addLine(to: pt(19, 5.2)); b.addLine(to: pt(13.8, 4.2)); b.closeSubpath() })
    sDot(ctx, pt(11.6, 6.4), 0.8, rgb(0.1, 0.02, 0.02)); sDot(ctx, pt(11.9, 6.7), 0.3, rgb(1, 1, 1))
    for k in 0..<3 { let kk = CGFloat(k), w = sin(t * 12 + kk) * 1.2   // jambul api
        sFill(ctx, rgb(1, 0.4 + kk * 0.2, 0.1), sPath { p in p.move(to: pt(9.6 - kk, 8)); p.addQuadCurve(to: pt(5 - kk * 2.4, 13 + w), control: pt(7, 11)); p.addQuadCurve(to: pt(11.4 - kk, 8.4), control: pt(9, 11)); p.closeSubpath() }) }
    wing(false)
}

// MARK: - Matahari, bumi, lingkaran sihir

func drawSun(_ ctx: CGContext, _ r: CGFloat) {
    let t = spriteT
    sGlow(ctx, pt(0, 0), r * 5, rgb(1, 0.8, 0.3, 0.55 + 0.1 * sin(t * 3)))
    ctx.saveGState(); ctx.rotate(by: t * 0.6)
    for k in 0..<12 {
        let a = CGFloat(k) * .pi / 6, l = k % 2 == 0 ? r * 1.9 : r * 1.5
        ctx.setStrokeColor(rgb(1, 0.85, 0.3, 0.9)); ctx.setLineWidth(1.2); ctx.setLineCap(.round)
        ctx.move(to: pt(cos(a) * r * 1.2, sin(a) * r * 1.2)); ctx.addLine(to: pt(cos(a) * l, sin(a) * l)); ctx.strokePath()
    }
    ctx.restoreGState()
    let disc = sPath { $0.addEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }
    sGrad(ctx, disc, [rgb(1, 1, 0.8), rgb(1, 0.85, 0.25), rgb(1, 0.55, 0.1)], [0, 0.5, 1], pt(0, r), pt(0, -r))
}

func drawRainbowRings(_ ctx: CGContext) {
    let t = spriteT
    for k in 0..<3 {
        let u = (t * 0.45 + CGFloat(k) / 3).truncatingRemainder(dividingBy: 1), rx = 18 + u * 150, ry = 3 + u * 11
        ctx.setLineWidth(1.4)
        for b in 0..<5 {
            ctx.setStrokeColor(hsb(CGFloat(b) / 5 * 0.8, 0.8, 1, 0.55 * (1 - u)))
            ctx.strokeEllipse(in: CGRect(x: -rx - CGFloat(b), y: -ry - CGFloat(b) * 0.35, width: 2 * (rx + CGFloat(b)), height: 2 * (ry + CGFloat(b) * 0.35)))
        }
    }
}

func drawEarth(_ ctx: CGContext) {
    let r: CGFloat = 30
    sGlow(ctx, pt(0, 0), r * 1.45, rgb(0.4, 0.7, 1, 0.55))
    let globe = sPath { $0.addEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }
    sGrad(ctx, globe, [rgb(0.45, 0.75, 1), rgb(0.1, 0.35, 0.8), rgb(0.02, 0.1, 0.35)], [0, 0.5, 1], pt(-r * 0.6, r * 0.7), pt(r * 0.7, -r * 0.7), outline: rgb(0.6, 0.85, 1, 0.8), lw: 0.8)
    ctx.saveGState(); ctx.addPath(globe); ctx.clip()
    let rot = spriteT * 2.5
    ctx.setFillColor(rgb(0.25, 0.65, 0.3))
    for k in 0..<4 {
        let kk = CGFloat(k), cx = (kk * 22 + rot).truncatingRemainder(dividingBy: 90) - 38, cy = 6 + sin(kk * 2.1) * 14
        ctx.fillEllipse(in: CGRect(x: cx - 10, y: cy - 5, width: 20, height: 10)); ctx.fillEllipse(in: CGRect(x: cx - 4, y: cy - 1, width: 14, height: 11))
    }
    ctx.setFillColor(rgb(1, 1, 1, 0.55))
    for k in 0..<5 { let kk = CGFloat(k), cx = (kk * 19 - rot * 1.3).truncatingRemainder(dividingBy: 90) - 38; ctx.fillEllipse(in: CGRect(x: cx - 8, y: 14 + sin(kk * 1.7) * 10, width: 16, height: 4)) }
    ctx.restoreGState()
}

func drawMagicCircle(_ ctx: CGContext, _ prog: CGFloat) {
    let t = spriteT, r = 34 * prog
    ctx.saveGState(); ctx.scaleBy(x: 1, y: 0.28)
    sGlow(ctx, pt(0, 0), r * 1.4, rgb(0.7, 0.3, 1, 0.5 * prog))
    ctx.setLineWidth(1.6)
    ctx.setStrokeColor(hsb(0.78 + 0.05 * sin(t * 4), 0.6, 1, 0.9 * prog)); ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
    ctx.setLineWidth(1); ctx.setStrokeColor(rgb(1, 0.85, 0.4, 0.9 * prog)); ctx.strokeEllipse(in: CGRect(x: -r * 0.78, y: -r * 0.78, width: r * 1.56, height: r * 1.56))
    ctx.rotate(by: t * 1.2)
    for k in 0..<8 { let a = CGFloat(k) * .pi / 4; sStar(ctx, pt(cos(a) * r * 0.89, sin(a) * r * 0.89), 3.2 * prog, rgb(1, 0.9, 0.5, 0.95 * prog)) }
    ctx.setStrokeColor(rgb(0.9, 0.7, 1, 0.8 * prog)); ctx.setLineWidth(0.9)
    for k in 0..<3 { let a = CGFloat(k) * 2.094; ctx.move(to: pt(cos(a) * r * 0.78, sin(a) * r * 0.78)); ctx.addLine(to: pt(cos(a + 2.094) * r * 0.78, sin(a + 2.094) * r * 0.78)); ctx.addLine(to: pt(cos(a + 4.188) * r * 0.78, sin(a + 4.188) * r * 0.78)) }
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - Bunga ajaib, kupu-kupu, hadiah

func drawFlower(_ ctx: CGContext, _ g: CGFloat) {
    let t = spriteT, h = 14 * g
    sGlow(ctx, pt(0, h), 22 * g, rgb(1, 0.6, 0.85, 0.5))
    ctx.setStrokeColor(rgb(0.25, 0.7, 0.35)); ctx.setLineWidth(1.4); ctx.setLineCap(.round)
    ctx.move(to: pt(0, 0)); ctx.addQuadCurve(to: pt(1, h), control: pt(-3 * g, h * 0.5)); ctx.strokePath()
    sFill(ctx, rgb(0.3, 0.78, 0.4), sPath { l in l.move(to: pt(-0.6, h * 0.35)); l.addQuadCurve(to: pt(-7 * g, h * 0.55), control: pt(-4 * g, h * 0.28)); l.addQuadCurve(to: pt(-0.6, h * 0.4), control: pt(-3 * g, h * 0.52)); l.closeSubpath() })
    ctx.saveGState(); ctx.translateBy(x: 1, y: h); ctx.rotate(by: sin(t * 2) * 0.1)
    for k in 0..<8 {
        let a = CGFloat(k) * .pi / 4
        ctx.saveGState(); ctx.rotate(by: a)
        sFill(ctx, hsb(0.92 - CGFloat(k % 2) * 0.04, 0.5, 1), sPath { $0.addEllipse(in: CGRect(x: 1, y: -2.2 * g, width: 7 * g, height: 4.4 * g)) })
        ctx.restoreGState()
    }
    sDot(ctx, pt(0, 0), 2.4 * g, rgb(1, 0.85, 0.3))
    ctx.restoreGState()
}

func drawSmallButterfly(_ ctx: CGContext, hue: CGFloat) {
    let fl = 0.3 + 0.7 * abs(sin(spriteT * 14 + hue * 8))
    sFill(ctx, hsb(hue, 0.6, 1), sPath { $0.addEllipse(in: CGRect(x: -5 * fl, y: 0, width: 5 * fl, height: 5)) }); sFill(ctx, hsb(hue, 0.6, 1), sPath { $0.addEllipse(in: CGRect(x: 0, y: 0, width: 5 * fl, height: 5)) })
    sFill(ctx, hsb(hue + 0.12, 0.7, 1), sPath { $0.addEllipse(in: CGRect(x: -3.6 * fl, y: -3.2, width: 3.6 * fl, height: 3.4)) }); sFill(ctx, hsb(hue + 0.12, 0.7, 1), sPath { $0.addEllipse(in: CGRect(x: 0, y: -3.2, width: 3.6 * fl, height: 3.4)) })
    sFill(ctx, rgb(0.2, 0.1, 0.25), sPath { $0.addRect(CGRect(x: -0.4, y: -3.4, width: 0.8, height: 7.4)) })
}

func drawGift(_ ctx: CGContext, hue: CGFloat) {
    sFill(ctx, hsb(hue, 0.8, 0.95), sPath { $0.addRect(CGRect(x: -4, y: -3.4, width: 8, height: 6.8)) })
    sFill(ctx, rgb(1, 0.9, 0.35), sPath { $0.addRect(CGRect(x: -0.7, y: -3.4, width: 1.4, height: 6.8)) }); sFill(ctx, rgb(1, 0.9, 0.35), sPath { $0.addRect(CGRect(x: -4, y: -0.7, width: 8, height: 1.4)) })
    sDot(ctx, pt(-1.2, 4), 1.3, rgb(1, 0.9, 0.35)); sDot(ctx, pt(1.2, 4), 1.3, rgb(1, 0.9, 0.35))
}

// MARK: - Penari wanita

func drawDancerF(_ ctx: CGContext) {
    let t = spriteT, s = sin(t * 9 + 0.5), bob = abs(s) * 1.1, hue = t * 0.6 + 0.5
    sGlow(ctx, pt(0, 4), 28, hsb(hue, 0.8, 1, 0.4))
    ctx.saveGState(); ctx.translateBy(x: 0, y: bob); ctx.rotate(by: s * 0.05)
    let skin = rgb(0.95, 0.76, 0.64), dress = rgb(0.9, 0.1, 0.4)
    // rambut panjang bergelombang di belakang
    for k in 0..<4 {
        let kk = CGFloat(k), w = sin(t * 7 + kk * 1.1) * 2.4
        ctx.setStrokeColor(rgb(0.55 - kk * 0.03, 0.28, 0.1)); ctx.setLineWidth(2.3); ctx.setLineCap(.round)
        ctx.move(to: pt(-0.6, 17 - kk * 0.8)); ctx.addCurve(to: pt(-6 - kk, 3 - kk * 1.5 + w * 0.5), control1: pt(-5, 17 + w * 0.3), control2: pt(-8 - w, 10)); ctx.strokePath()
    }
    // kaki ramping, lutut menekuk
    let bend = sin(t * 9) * 0.5
    sLimb(ctx, [pt(-1.2, 1), pt(-2 + bend, -7), pt(-1.4, -14)], 1.9, skin)
    sLimb(ctx, [pt(1.6, 1), pt(4 - bend, -6.4), pt(6 + bend * 2, -12.4)], 1.9, skin)
    sFill(ctx, rgb(0.9, 0.1, 0.3), sPath { f in f.move(to: pt(-3.2, -14.6)); f.addLine(to: pt(0.4, -14.6)); f.addLine(to: pt(-0.4, -16.8)); f.addLine(to: pt(-3.6, -16)); f.closeSubpath() })
    sFill(ctx, rgb(0.9, 0.1, 0.3), sPath { f in f.move(to: pt(4.4, -12.6 + bend)); f.addLine(to: pt(8, -12.6 + bend)); f.addLine(to: pt(7.4, -14.8 + bend)); f.addLine(to: pt(4, -14.2 + bend)); f.closeSubpath() })
    // gaun berkilau mengayun
    let sw = sin(t * 9 + 1.2) * 2.6
    let gown = sPath { g in
        g.move(to: pt(-3.4, 11)); g.addQuadCurve(to: pt(-2.6, 3), control: pt(-4, 7)); g.addQuadCurve(to: pt(-8 + sw, -6), control: pt(-5, -1))
        g.addQuadCurve(to: pt(9 + sw, -6.4), control: pt(0.6, -9)); g.addQuadCurve(to: pt(2.8, 3), control: pt(5.4, -1)); g.addQuadCurve(to: pt(3.4, 11), control: pt(4, 7)); g.closeSubpath()
    }
    sGrad(ctx, gown, [rgb(1, 0.5, 0.7), dress, rgb(0.55, 0.03, 0.25)], [0, 0.5, 1], pt(0, 11), pt(0, -7), outline: rgb(0.4, 0.02, 0.18, 0.7))
    for k in 0..<7 { let kk = CGFloat(k), tw = abs(sin(t * 8 + kk * 1.9)); sStar(ctx, pt(-4 + kk * 1.6 + sw * 0.3, 7 - CGFloat(k % 4) * 3.2 - 1), 0.5 + tw * 0.8, rgb(1, 1, 0.9, 0.5 + tw * 0.5)) }
    // lengan: satu terangkat (bergandengan), satu di pinggul
    sLimb(ctx, [pt(-2.4, 10), pt(-7, 6), pt(-3.6, 2.6)], 1.7, skin)
    sLimb(ctx, [pt(2.6, 10.6), pt(8.4, 15.4), pt(12, 21.4)], 1.7, skin)
    sDot(ctx, pt(12.2, 21.8), 1.2, skin)
    // kepala
    sDot(ctx, pt(0, 15.4), 3.2, skin)
    let hair = sPath { h in h.move(to: pt(-3.6, 15)); h.addQuadCurve(to: pt(0.4, 19.6), control: pt(-3.6, 19.6)); h.addQuadCurve(to: pt(3.5, 16.4), control: pt(3.2, 19)); h.addQuadCurve(to: pt(0, 17), control: pt(2.4, 16)); h.addQuadCurve(to: pt(-3.6, 15), control: pt(-2.4, 16.4)); h.closeSubpath() }
    sFill(ctx, rgb(0.5, 0.25, 0.08), hair)
    sDot(ctx, pt(1.8, 15.6), 0.5, rgb(0.15, 0.05, 0.1)); sDot(ctx, pt(2.3, 13.9), 0.8, rgb(1, 0.5, 0.6, 0.5))
    ctx.setStrokeColor(rgb(0.85, 0.15, 0.3)); ctx.setLineWidth(0.5); ctx.move(to: pt(1, 13.2)); ctx.addQuadCurve(to: pt(2.8, 13.5), control: pt(1.9, 12.4)); ctx.strokePath()
    sDot(ctx, pt(-1.8, 14.2), 0.6, rgb(1, 0.9, 0.4))   // anting
    ctx.restoreGState()
}
