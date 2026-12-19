// RocketBar Installer — installer bergaya luar angkasa untuk "RocketBar by Himawan".
// Menyalin aplikasi ke /Applications, mendaftarkan jalan-otomatis saat login, lalu meluncurkannya.

import Cocoa

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func rnd(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a < b ? CGFloat.random(in: a...b) : a }

let appName = "RocketBar by Himawan"
let appFile = "RocketBar by Himawan.app"
let agentId = "id.hiasan.touchbar"

// MARK: - Pekerjaan instalasi

enum Job {
    @discardableResult
    static func sh(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static var agentPath: String { NSHomeDirectory() + "/Library/LaunchAgents/\(agentId).plist" }
    static var dest: String { "/Applications/\(appFile)" }
    static let legacy = ["Awesome Bar by Himawan.app", "Hiasan Touch Bar.app"]

    static func stopRunning() {
        sh("/usr/bin/pkill", ["-x", "HiasanTouchBar"])
        sh("/bin/launchctl", ["bootout", "gui/\(getuid())/\(agentId)"])
    }

    static func install(progress: @escaping (CGFloat, String) -> Void) throws {
        guard let payload = Bundle.main.resourceURL?.appendingPathComponent("payload/\(appFile)").path,
              FileManager.default.fileExists(atPath: payload) else { throw NSError(domain: "installer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Berkas aplikasi tidak ditemukan di dalam installer."]) }
        progress(0.12, "Menutup RocketBar yang sedang berjalan…")
        stopRunning(); Thread.sleep(forTimeInterval: 1.0)

        progress(0.35, "Menyalin RocketBar ke Applications…")
        for l in legacy { try? FileManager.default.removeItem(atPath: "/Applications/\(l)") }
        try? FileManager.default.removeItem(atPath: dest)
        guard sh("/usr/bin/ditto", [payload, dest]) == 0 else { throw NSError(domain: "installer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gagal menyalin ke folder Applications."]) }
        sh("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest])
        Thread.sleep(forTimeInterval: 0.6)

        progress(0.65, "Mendaftarkan agar menyala otomatis saat login…")
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(agentId)</string>
          <key>ProgramArguments</key>
          <array><string>/usr/bin/open</string><string>-a</string><string>\(dest)</string></array>
          <key>RunAtLoad</key><true/>
        </dict>
        </plist>
        """
        try FileManager.default.createDirectory(atPath: NSHomeDirectory() + "/Library/LaunchAgents", withIntermediateDirectories: true)
        try plist.write(toFile: agentPath, atomically: true, encoding: .utf8)
        sh("/bin/launchctl", ["bootstrap", "gui/\(getuid())", agentPath])
        Thread.sleep(forTimeInterval: 0.6)

        progress(0.92, "Meluncurkan RocketBar…")
        if pgrepRunning() == false { sh("/usr/bin/open", [dest]) }
        Thread.sleep(forTimeInterval: 1.2)
        progress(1.0, "Selesai!")
    }

    static func pgrepRunning() -> Bool { sh("/usr/bin/pgrep", ["-x", "HiasanTouchBar"]) == 0 }

    static func uninstall(progress: @escaping (CGFloat, String) -> Void) throws {
        progress(0.2, "Menutup RocketBar…")
        stopRunning(); Thread.sleep(forTimeInterval: 0.9)
        progress(0.55, "Menghapus pendaftaran jalan-otomatis…")
        try? FileManager.default.removeItem(atPath: agentPath); Thread.sleep(forTimeInterval: 0.6)
        progress(0.85, "Menghapus aplikasi dari Applications…")
        try? FileManager.default.removeItem(atPath: dest)
        for l in legacy { try? FileManager.default.removeItem(atPath: "/Applications/\(l)") }
        Thread.sleep(forTimeInterval: 0.8)
        progress(1.0, "Selesai")
    }
}

// MARK: - Tampilan

final class InstallerView: NSView {
    enum State { case welcome, installing, done, removed, failed }
    var state = State.welcome
    var message = ""
    var progress: CGFloat = 0, shown: CGFloat = 0
    var t: CGFloat = 0, doneT: CGFloat = 0
    var hover = -1
    var stars: [(x: CGFloat, y: CGFloat, s: CGFloat, ph: CGFloat, v: CGFloat)] = []
    var smoke: [(x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat, life: CGFloat, max: CGFloat, r: CGFloat)] = []
    var spark: [(x: CGFloat, y: CGFloat, vx: CGFloat, vy: CGFloat, life: CGFloat, h: CGFloat)] = []
    var last = CACurrentMediaTime()
    var working = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for _ in 0..<170 { stars.append((rnd(0, frame.width), rnd(0, frame.height), rnd(0.5, 1.9), rnd(0, 6.3), rnd(4, 18))) }
        let tm = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(tm, forMode: .common)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    var W: CGFloat { bounds.width }
    var H: CGFloat { bounds.height }

    // Tombol: 0 = utama, 1 = tautan hapus instalasi
    var primaryRect: NSRect { NSRect(x: W / 2 - 120, y: 48, width: 240, height: 46) }
    var linkRect: NSRect { NSRect(x: W - 190, y: 10, width: 170, height: 20) }

    @objc func tick() {
        let now = CACurrentMediaTime(), dt = CGFloat(min(now - last, 0.05)); last = now
        t += dt
        for i in stars.indices { stars[i].x -= stars[i].v * dt * (state == .installing ? 6 : 1); if stars[i].x < -4 { stars[i].x = W + 4; stars[i].y = rnd(0, H) } }
        shown += (progress - shown) * min(1, dt * 4)
        if state == .installing || state == .removed {
            let hx = trackX0 + (trackX1 - trackX0) * shown
            for _ in 0..<3 { smoke.append((hx - 14, trackY + rnd(-2, 2), -rnd(15, 50), rnd(-6, 10), 0.8, 0.8, rnd(2, 4))) }
        }
        if state == .done {
            doneT += dt
            if doneT < 1.3 { for _ in 0..<3 { smoke.append((W / 2 + rnd(-6, 6), rocketY - 34, rnd(-20, 20), -rnd(30, 90), 0.9, 0.9, rnd(3, 6))) } }
            if doneT < 2.0 && rnd(0, 1) < 0.5 { spark.append((rnd(60, W - 60), rnd(H * 0.4, H), rnd(-20, 20), -rnd(20, 50), rnd(1, 2), rnd(0, 1))) }
        }
        for i in smoke.indices { smoke[i].x += smoke[i].vx * dt; smoke[i].y += smoke[i].vy * dt; smoke[i].life -= dt }
        smoke.removeAll { $0.life <= 0 }
        for i in spark.indices { spark[i].x += spark[i].vx * dt; spark[i].y += spark[i].vy * dt; spark[i].life -= dt }
        spark.removeAll { $0.life <= 0 }
        needsDisplay = true
    }

    var trackX0: CGFloat { 90 }
    var trackX1: CGFloat { W - 90 }
    var trackY: CGFloat { 74 }

    var rocketY: CGFloat {
        let hover = sin(t * 1.6) * 4
        if state == .done { let p = min(1, max(0, (doneT - 0.4) / 1.5)); return 342 + hover + p * p * 420 }
        return 342 + hover + (state == .installing ? sin(t * 40) * 0.8 : 0)
    }

    // MARK: Aksi

    func startInstall() {
        guard !working else { return }
        working = true; state = .installing; progress = 0.04; shown = 0; message = "Bersiap…"
        DispatchQueue.global().async {
            do {
                try Job.install { p, m in DispatchQueue.main.async { self.progress = p; self.message = m } }
                DispatchQueue.main.async { self.state = .done; self.doneT = 0; self.working = false }
            } catch {
                DispatchQueue.main.async { self.state = .failed; self.message = error.localizedDescription; self.working = false }
            }
        }
    }

    func startUninstall() {
        guard !working else { return }
        working = true; state = .removed; progress = 0.04; shown = 0; message = "Bersiap…"
        DispatchQueue.global().async {
            do {
                try Job.uninstall { p, m in DispatchQueue.main.async { self.progress = p; self.message = m } }
                DispatchQueue.main.async { self.message = "RocketBar sudah dihapus. Sampai jumpa!"; self.working = false }
            } catch {
                DispatchQueue.main.async { self.state = .failed; self.message = error.localizedDescription; self.working = false }
            }
        }
    }

    func primaryAction() {
        switch state {
        case .welcome: startInstall()
        case .done: NSApp.terminate(nil)
        case .removed: if !working { NSApp.terminate(nil) }
        case .failed: state = .welcome; progress = 0; shown = 0
        case .installing: break
        }
    }

    var primaryTitle: String? {
        switch state {
        case .welcome: return "🚀  Pasang RocketBar"
        case .done: return "Selesai"
        case .removed: return working ? nil : "Tutup"
        case .failed: return "Coba lagi"
        case .installing: return nil
        }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        hover = (primaryTitle != nil && primaryRect.contains(p)) ? 0 : (state == .welcome && linkRect.contains(p) ? 1 : -1)
        if hover >= 0 { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if primaryTitle != nil && primaryRect.contains(p) { primaryAction() }
        else if state == .welcome && linkRect.contains(p) { startUninstall() }
    }

    // MARK: Gambar

    func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .white,
              align: NSTextAlignment = .center, kern: CGFloat = 0, glow: NSColor? = nil) {
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: kern]
        if let g = glow { let sh = NSShadow(); sh.shadowColor = g; sh.shadowBlurRadius = 16; sh.shadowOffset = .zero; attrs[.shadow] = sh }
        let str = NSAttributedString(string: s, attributes: attrs), sz = str.size()
        var px = x
        if align == .center { px -= sz.width / 2 } else if align == .right { px -= sz.width }
        str.draw(at: NSPoint(x: px, y: y - sz.height / 2))
    }

    func rocket(_ ctx: CGContext, x: CGFloat, y: CGFloat, scale sc: CGFloat, flame fl: CGFloat, angle: CGFloat) {
        ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: angle); ctx.scaleBy(x: sc, y: sc)
        if fl > 0.05 {
            ctx.setFillColor(rgb(1, 0.45, 0.1)); ctx.move(to: CGPoint(x: -8, y: 3)); ctx.addLine(to: CGPoint(x: -8 - 9 * fl, y: 0)); ctx.addLine(to: CGPoint(x: -8, y: -3)); ctx.fillPath()
            ctx.setFillColor(rgb(1, 0.9, 0.3)); ctx.move(to: CGPoint(x: -8, y: 1.8)); ctx.addLine(to: CGPoint(x: -8 - 5 * fl, y: 0)); ctx.addLine(to: CGPoint(x: -8, y: -1.8)); ctx.fillPath()
        }
        ctx.setFillColor(rgb(0.85, 0.2, 0.3))
        ctx.move(to: CGPoint(x: -6, y: 4)); ctx.addLine(to: CGPoint(x: -10, y: 7)); ctx.addLine(to: CGPoint(x: -2, y: 4)); ctx.fillPath()
        ctx.move(to: CGPoint(x: -6, y: -4)); ctx.addLine(to: CGPoint(x: -10, y: -7)); ctx.addLine(to: CGPoint(x: -2, y: -4)); ctx.fillPath()
        ctx.setFillColor(rgb(0.93, 0.93, 0.97))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -8, y: -4, width: 14, height: 8), cornerWidth: 3, cornerHeight: 3, transform: nil)); ctx.fillPath()
        ctx.setFillColor(rgb(0.85, 0.2, 0.3)); ctx.move(to: CGPoint(x: 5, y: 3.6)); ctx.addLine(to: CGPoint(x: 11, y: 0)); ctx.addLine(to: CGPoint(x: 5, y: -3.6)); ctx.fillPath()
        ctx.setFillColor(rgb(0.3, 0.7, 1)); ctx.fillEllipse(in: CGRect(x: -0.5, y: -1.8, width: 3.6, height: 3.6))
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // latar luar angkasa
        let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0.1, 0.04, 0.2), rgb(0.02, 0.03, 0.12), rgb(0.0, 0.0, 0.04)] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: H), options: [])
        ctx.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0.0, 0.0, 0.04), rgb(0.1, 0.04, 0.2)] as CFArray, locations: [0, 1])!,
                               start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
        for (cx, cy, hue, r) in [(W * 0.2, H * 0.7, CGFloat(0.78), CGFloat(170)), (W * 0.85, H * 0.35, CGFloat(0.55), CGFloat(150))] {
            let c = NSColor(hue: hue, saturation: 0.7, brightness: 0.8, alpha: 0.16).cgColor
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [c, NSColor(hue: hue, saturation: 0.7, brightness: 0.8, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: cx, y: cy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: [])
        }
        for s in stars {
            ctx.setFillColor(rgb(1, 1, 0.95, 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 2 + s.ph))))
            ctx.fillEllipse(in: CGRect(x: s.x, y: s.y, width: s.s, height: s.s))
        }
        // roket di atas judul
        if state != .removed {
            let boost: CGFloat = state == .installing ? 1.7 : (state == .done ? 2.2 : 1.0)
            if state == .done && doneT > 0.3 { rocketGlow(ctx) }
            rocket(ctx, x: W / 2, y: rocketY, scale: 3.4, flame: (0.8 + rnd(0, 0.5)) * boost, angle: .pi / 2)
        }
        for sm in smoke {
            let a = max(0, sm.life / sm.max), r = sm.r * (1 + (1 - a) * 2.5)
            ctx.setFillColor(a > 0.8 ? rgb(1, 0.75, 0.4, 0.6 * a) : rgb(0.9, 0.9, 1, 0.45 * a))
            ctx.fillEllipse(in: CGRect(x: sm.x - r, y: sm.y - r, width: r * 2, height: r * 2))
        }
        // judul
        text("RocketBar", x: W / 2, y: 258, size: 56, weight: .heavy, glow: NSColor(red: 1, green: 0.5, blue: 0.25, alpha: 0.9))
        text("B Y   H I M A W A N", x: W / 2, y: 218, size: 15, weight: .semibold, color: NSColor(red: 1, green: 0.62, blue: 0.4, alpha: 1), kern: 5)
        text("Hiasan  •  Game  •  Tamagotchi untuk Touch Bar", x: W / 2, y: 190, size: 13, color: NSColor(white: 1, alpha: 0.6))
        drawStrip(ctx)
        // area bawah: tombol / progres
        switch state {
        case .welcome, .done, .failed: drawButtons(ctx)
        case .installing, .removed: drawProgress(ctx)
        }
        if state == .done { text("RocketBar terpasang dan akan menyala otomatis setiap kamu login.", x: W / 2, y: 112, size: 13, color: NSColor(red: 0.6, green: 1, blue: 0.7, alpha: 1)) }
        if state == .failed { text(message, x: W / 2, y: 112, size: 12, color: NSColor(red: 1, green: 0.5, blue: 0.5, alpha: 1)) }
        for sp in spark {
            ctx.setStrokeColor(NSColor(hue: sp.h, saturation: 0.5, brightness: 1, alpha: min(1, sp.life)).cgColor); ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: sp.x - 3, y: sp.y)); ctx.addLine(to: CGPoint(x: sp.x + 3, y: sp.y))
            ctx.move(to: CGPoint(x: sp.x, y: sp.y - 3)); ctx.addLine(to: CGPoint(x: sp.x, y: sp.y + 3)); ctx.strokePath()
        }
        // credits
        text("Dibuat dengan ♥ oleh Himawan", x: 22, y: 20, size: 11, weight: .medium, color: NSColor(white: 1, alpha: 0.55), align: .left)
        if state == .welcome {
            text("Hapus instalasi", x: linkRect.maxX, y: 20, size: 11, color: NSColor(white: 1, alpha: hover == 1 ? 0.95 : 0.4), align: .right)
        }
    }

    func rocketGlow(_ ctx: CGContext) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(1, 0.6, 0.2, 0.35), rgb(1, 0.6, 0.2, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: W / 2, y: rocketY - 30), startRadius: 0, endCenter: CGPoint(x: W / 2, y: rocketY - 30), endRadius: 90, options: [])
    }

    /// Pratinjau Touch Bar neon di tengah jendela.
    func drawStrip(_ ctx: CGContext) {
        let r = CGRect(x: W / 2 - 270, y: 138, width: 540, height: 30)
        ctx.setFillColor(rgb(0, 0, 0, 0.75)); ctx.addPath(CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(rgb(1, 1, 1, 0.12)); ctx.setLineWidth(1); ctx.addPath(CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.strokePath()
        let cols: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.78, 0.25), (1, 0.45, 0.25), (0.35, 0.6, 1), (0.72, 0.5, 1), (0.25, 0.85, 0.8), (0.4, 0.9, 0.55), (1, 0.45, 0.65)]
        let n = 13, tw: CGFloat = 34, gap: CGFloat = 5.5, x0 = r.minX + (r.width - (CGFloat(n) * tw + CGFloat(n - 1) * gap)) / 2
        for i in 0..<n {
            let c = cols[i % cols.count], x = x0 + CGFloat(i) * (tw + gap)
            let pulse = 0.5 + 0.5 * sin(t * 2.4 - CGFloat(i) * 0.5)
            let tile = CGRect(x: x, y: r.minY + 4, width: tw, height: r.height - 8)
            ctx.setFillColor(rgb(c.0, c.1, c.2, 0.18 + 0.3 * pulse)); ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
            ctx.setStrokeColor(rgb(c.0, c.1, c.2, 0.6)); ctx.setLineWidth(0.7); ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.strokePath()
        }
    }

    func drawButtons(_ ctx: CGContext) {
        guard let title = primaryTitle else { return }
        let r = primaryRect, hot = hover == 0
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: hot ? 26 : 16, color: rgb(1, 0.45, 0.25, hot ? 0.95 : 0.6))
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(1, 0.35, 0.3), rgb(1, 0.62, 0.25)] as CFArray, locations: [0, 1])!
        let path = CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)
        ctx.addPath(path); ctx.setFillColor(rgb(1, 0.5, 0.28)); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        ctx.drawLinearGradient(grad, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.maxX, y: r.maxY), options: [])
        ctx.setFillColor(rgb(1, 1, 1, hot ? 0.28 : 0.14)); ctx.fill(CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2))
        ctx.restoreGState()
        text(title, x: r.midX, y: r.midY, size: 16, weight: .bold)
    }

    func drawProgress(_ ctx: CGContext) {
        let tr = CGRect(x: trackX0, y: trackY - 4, width: trackX1 - trackX0, height: 8)
        ctx.setFillColor(rgb(1, 1, 1, 0.12)); ctx.addPath(CGPath(roundedRect: tr, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
        let fw = max(8, tr.width * shown)
        let fr = CGRect(x: tr.minX, y: tr.minY, width: fw, height: tr.height)
        ctx.saveGState(); ctx.addPath(CGPath(roundedRect: fr, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.clip()
        ctx.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(1, 0.35, 0.4), rgb(1, 0.75, 0.3)] as CFArray, locations: [0, 1])!,
                               start: CGPoint(x: tr.minX, y: 0), end: CGPoint(x: tr.maxX, y: 0), options: [])
        ctx.restoreGState()
        rocket(ctx, x: trackX0 + (trackX1 - trackX0) * shown + 6, y: trackY, scale: 1.5, flame: 0.8 + rnd(0, 0.6), angle: 0)
        text(message, x: W / 2, y: trackY + 36, size: 13, color: NSColor(white: 1, alpha: 0.85))
        text("\(Int(shown * 100))%", x: trackX1, y: trackY - 22, size: 11, weight: .semibold, color: NSColor(white: 1, alpha: 0.6), align: .right)
    }
}

// MARK: - Aplikasi

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        let size = NSSize(width: 680, height: 440)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .black
        window.title = "RocketBar Installer"
        window.contentView = InstallerView(frame: NSRect(origin: .zero, size: size))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// Mode tanpa tampilan: "RocketBarInstaller --silent" (pasang) atau "--uninstall" (hapus).
if CommandLine.arguments.contains("--silent") || CommandLine.arguments.contains("--uninstall") {
    do {
        if CommandLine.arguments.contains("--uninstall") { try Job.uninstall { _, m in print(m) } }
        else { try Job.install { _, m in print(m) } }
        exit(0)
    } catch { print("Gagal: \(error.localizedDescription)"); exit(1) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
