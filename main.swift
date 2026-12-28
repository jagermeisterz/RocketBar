// RocketBar by Himawan — hiasan animasi yang selalu tampil di Touch Bar MacBook.
// Muncul di aplikasi apa pun (lewat "system modal" Touch Bar), bisa diganti tema dari ikon ✨ di menu bar.

import Cocoa
import CoreAudio
import AudioToolbox

// MARK: - API Touch Bar tingkat sistem (private, dipakai juga oleh app seperti Pock/MTMR)

enum TouchBarSystem {
    static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        typealias Fn = @convention(c) (CFString, Bool) -> Void
        guard let h = dfr, let s = dlsym(h, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(s, to: Fn.self)(id.rawValue as CFString, on)
    }

    static func showsCloseBox(_ on: Bool) {
        typealias Fn = @convention(c) (Bool) -> Void
        guard let h = dfr, let s = dlsym(h, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(s, to: Fn.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        if NSTouchBarItem.responds(to: sel) { _ = NSTouchBarItem.perform(sel, with: item) }
    }

    private static func call(_ names: [String], _ bar: NSTouchBar, _ extra: Any? = nil) {
        for name in names {
            let sel = NSSelectorFromString(name)
            if NSTouchBar.responds(to: sel) {
                if let extra { _ = NSTouchBar.perform(sel, with: bar, with: extra) } else { _ = NSTouchBar.perform(sel, with: bar) }
                return
            }
        }
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        showsCloseBox(false)
        // Varian dengan placement (dipakai Pock/MTMR) lebih dulu, lalu varian lama sebagai cadangan.
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if NSTouchBar.responds(to: sel), let m = class_getClassMethod(NSTouchBar.self, sel) {
            typealias Fn = @convention(c) (AnyObject, Selector, NSTouchBar, Int64, NSString) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(NSTouchBar.self, sel, bar, 1, trayId.rawValue as NSString)
            showsCloseBox(false)
            return
        }
        call(["presentSystemModalTouchBar:systemTrayItemIdentifier:",
              "presentSystemModalFunctionBar:systemTrayItemIdentifier:"], bar, trayId.rawValue as NSString)
    }
    static func minimize(_ bar: NSTouchBar) {
        call(["minimizeSystemModalTouchBar:", "minimizeSystemModalFunctionBar:"], bar)
    }
    static func dismiss(_ bar: NSTouchBar) {
        call(["dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:"], bar)
    }
}

// MARK: - Suara sistem untuk Neon Equalizer (CoreAudio tap, macOS 14.2+)

/// Menangkap suara yang keluar dari speaker/headphone, lalu menghitung 64 pita spektrum (skala log).
/// Butuh izin "System Audio Recording"; kalau ditolak atau hening, equalizer kembali ke animasi biasa.
final class AudioCapture {
    static let shared = AudioCapture()
    static let bandCount = 64

    private let lock = NSLock()
    private var bandsBuf = [Float](repeating: 0, count: AudioCapture.bandCount)
    private var lastLoud: Double = 0
    private var running = false
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var sampleRate: Double = 48000
    private let queue = DispatchQueue(label: "rocketbar.audio", qos: .userInteractive)
    private let ctl = DispatchQueue(label: "rocketbar.audio.ctl", qos: .utility)   // start/stop di antrean sendiri: dialog izin tidak membekukan UI

    // FFT
    private let N = 2048
    private var win: [Float] = []
    private var cosT: [Float] = [], sinT: [Float] = [], rev: [Int] = []
    private var samples: [Float] = []

    private init() {
        win = (0..<N).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(N)) }
        cosT = (0..<N / 2).map { cos(-2 * Float.pi * Float($0) / Float(N)) }
        sinT = (0..<N / 2).map { sin(-2 * Float.pi * Float($0) / Float(N)) }
        let bits = Int(log2(Double(N)))
        rev = (0..<N).map { i in var r = 0; for b in 0..<bits where i & (1 << b) != 0 { r |= 1 << (bits - 1 - b) }; return r }
    }

    /// Pita spektrum terbaru (0...1) dan apakah sedang ada suara.
    func snapshot() -> ([Float], Bool) {
        lock.lock(); defer { lock.unlock() }
        return (bandsBuf, CACurrentMediaTime() - lastLoud < 0.6)
    }

    /// Tap CoreAudio menangkap suara SEBELUM volume sistem diterapkan, jadi bar tetap tinggi walau volume kecil.
    /// Kompensasi: kalikan sinyal dengan volume keluaran saat ini (kuadrat ≈ kurva volume macOS); bisu = 0.
    private var gain: Float = 1
    private var gainAt: Double = 0
    private func currentGain() -> Float {
        let now = CACurrentMediaTime()
        if now - gainAt < 0.1 { return gain }
        gainAt = now
        var dev = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return gain }
        var muted: UInt32 = 0, msize = UInt32(4)
        var maddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(dev, &maddr, 0, nil, &msize, &muted) == noErr, muted != 0 { gain = 0; return 0 }
        var vol: Float32 = 1, vsize = UInt32(4)
        var vaddr = AudioObjectPropertyAddress(mSelector: 0x766D7663 /* 'vmvc' VirtualMainVolume */, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(dev, &vaddr, 0, nil, &vsize, &vol) == noErr { gain = max(0, min(1, vol)) * max(0, min(1, vol)) }
        return gain
    }

    private func defaultOutputUID() -> String? {
        var dev = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        var usize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var uaddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &uaddr, 0, nil, &usize, &uid) == noErr, let u = uid else { return nil }
        return u.takeRetainedValue() as String
    }

    func start() { ctl.async { self.startImpl() } }
    func stop() { ctl.async { self.stopImpl() } }
    /// Dipakai saat quit: tunggu sebentar saja, jangan sampai macet kalau dialog izin audio sedang terbuka.
    func stopSync() { let sem = DispatchSemaphore(value: 0); ctl.async { self.stopImpl(); sem.signal() }; _ = sem.wait(timeout: .now() + 0.4) }

    private func startImpl() {
        guard !running else { return }
        guard #available(macOS 14.2, *) else { return }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.name = "RocketBar"; desc.isPrivate = true; desc.muteBehavior = .unmuted
        var tid = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tid) == noErr else { return }
        tapID = tid
        var dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "RocketBarAudio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        if let out = defaultOutputUID() {
            dict[kAudioAggregateDeviceMainSubDeviceKey] = out
            dict[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: out]]
        }
        var agg = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(dict as CFDictionary, &agg) == noErr else { teardown(); return }
        aggID = agg
        var rate: Float64 = 48000, rsize = UInt32(MemoryLayout<Float64>.size)
        var raddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(agg, &raddr, 0, nil, &rsize, &rate) == noErr, rate > 8000 { sampleRate = rate }
        var pid: AudioDeviceIOProcID?
        let st = AudioDeviceCreateIOProcIDWithBlock(&pid, agg, queue) { [weak self] _, inData, _, _, _ in self?.process(inData) }
        guard st == noErr, let pid else { teardown(); return }
        procID = pid
        guard AudioDeviceStart(agg, pid) == noErr else { teardown(); return }
        running = true
    }

    private func stopImpl() {
        guard running || tapID != kAudioObjectUnknown || aggID != kAudioObjectUnknown else { return }
        teardown()
        lock.lock(); bandsBuf = [Float](repeating: 0, count: AudioCapture.bandCount); lastLoud = 0; lock.unlock()
    }

    private func teardown() {
        if aggID != kAudioObjectUnknown {
            if let pid = procID { AudioDeviceStop(aggID, pid); AudioDeviceDestroyIOProcID(aggID, pid) }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if #available(macOS 14.2, *), tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil; aggID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown)
        running = false
    }

    private func process(_ inData: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard abl.count > 0 else { return }
        var mono: [Float]
        if abl.count > 1 {                               // tiap kanal di buffer sendiri
            let frames = Int(abl[0].mDataByteSize) / 4
            mono = [Float](repeating: 0, count: frames)
            for b in abl {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<min(frames, Int(b.mDataByteSize) / 4) { mono[i] += p[i] }
            }
            let inv = 1 / Float(abl.count)
            for i in 0..<frames { mono[i] *= inv }
        } else {                                         // kanal bergantian (interleaved)
            let b = abl[0], ch = max(1, Int(b.mNumberChannels))
            guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { return }
            let frames = Int(b.mDataByteSize) / 4 / ch
            mono = (0..<frames).map { i in var v: Float = 0; for c in 0..<ch { v += p[i * ch + c] }; return v / Float(ch) }
        }
        // "ada suara" dinilai dari sinyal SEBELUM volume: musik jalan tapi volume 0/mute -> bar rata, bukan animasi idle
        var sum: Float = 0
        for v in mono { sum += v * v }
        let rms = (sum / Float(max(1, mono.count))).squareRoot()
        if rms > 0.0012 { lock.lock(); lastLoud = CACurrentMediaTime(); lock.unlock() }
        let g = currentGain()
        if g < 0.999 { for i in mono.indices { mono[i] *= g } }
        samples.append(contentsOf: mono)
        while samples.count >= N {
            analyze()
            samples.removeFirst(N / 2)                    // tumpang tindih 50% agar responsif
        }
        if samples.count > N * 4 { samples.removeFirst(samples.count - N) }
    }

    private func analyze() {
        var re = [Float](repeating: 0, count: N), im = [Float](repeating: 0, count: N)
        for i in 0..<N { re[rev[i]] = samples[i] * win[i] }
        var len = 2
        while len <= N {                                  // FFT radix-2
            let half = len / 2, step = N / len
            var i = 0
            while i < N {
                for j in 0..<half {
                    let c = cosT[j * step], s = sinT[j * step]
                    let a = i + j, b = a + half
                    let tr = re[b] * c - im[b] * s, ti = re[b] * s + im[b] * c
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                i += len
            }
            len <<= 1
        }
        let binHz = Float(sampleRate) / Float(N), top = min(16000, Float(sampleRate) / 2 - 200), low: Float = 45
        let count = AudioCapture.bandCount
        var out = [Float](repeating: 0, count: count)
        for k in 0..<count {
            let f0 = low * pow(top / low, Float(k) / Float(count)), f1 = low * pow(top / low, Float(k + 1) / Float(count))
            let b0 = max(1, Int(f0 / binHz)), b1 = min(N / 2 - 1, max(b0 + 1, Int((f1 / binHz).rounded(.up))))
            var m: Float = 0
            for b in b0..<b1 { m = max(m, (re[b] * re[b] + im[b] * im[b]).squareRoot()) }
            let amp = m / Float(N / 4)                    // 1.0 = sinus amplitudo penuh
            let db = 20 * log10(amp + 1e-7)
            let tilt = Float(k) / Float(count) * 16        // treble biasanya lebih lemah: dikompensasi
            out[k] = min(1, max(0, (db + 66 + tilt) / 52))
        }
        lock.lock(); bandsBuf = out; lock.unlock()
    }
}

// MARK: - Fungsi sistem untuk mode kontrol (kecerahan, volume, media, buka aplikasi)

enum Sys {
    static let q = DispatchQueue(label: "awesome.sys")
    static let lock = NSLock()
    static var pendingVol: Int? = nil
    static var workerOn = false
    static let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    static func async(_ f: @escaping () -> Void) { q.async(execute: f) }

    /// Menampilkan HUD bawaan macOS (bar kecerahan/volume di layar) lewat OSDManager.
    /// image: 1 = kecerahan, 3 = volume, 4 = bisu. API privat; kalau tidak ada, diam saja.
    static func showHUD(_ image: Int64, level: CGFloat) {
        _ = dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW)
        let sel = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
        guard let cls = NSClassFromString("OSDManager") as? NSObject.Type,
              let mgr = cls.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject,
              mgr.responds(to: sel), let m = class_getInstanceMethod(type(of: mgr), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let filled = UInt32((max(0, min(1, level)) * 16).rounded())
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(mgr, sel, image, CGMainDisplayID(), 0x1F4, 1500, filled, 16, false)
    }

    @discardableResult
    static func runSync(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func getBrightness() -> Float? {
        typealias Fn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
        guard let h = ds, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(sym, to: Fn.self)(CGMainDisplayID(), &v) == 0 ? v : nil
    }

    @discardableResult
    static func setBrightness(_ v: Float) -> Bool {
        typealias Fn = @convention(c) (UInt32, Float) -> Int32
        guard let h = ds, let sym = dlsym(h, "DisplayServicesSetBrightness") else { return false }
        return unsafeBitCast(sym, to: Fn.self)(CGMainDisplayID(), v) == 0
    }

    /// Volume: hanya nilai terbaru yang dikirim, supaya tahan lama ditekan tidak menumpuk perintah.
    static func setVolume(_ pct: Int) {
        lock.lock(); pendingVol = pct; let start = !workerOn; workerOn = true; lock.unlock()
        guard start else { return }
        q.async {
            while true {
                lock.lock(); let v = pendingVol; pendingVol = nil
                if v == nil { workerOn = false; lock.unlock(); break }
                lock.unlock()
                runSync("/usr/bin/osascript", ["-e", "set volume output volume \(v!)"])
            }
        }
    }

    static func setMuted(_ m: Bool) {
        async { runSync("/usr/bin/osascript", ["-e", "set volume output muted \(m)"]) }
    }

    /// Buka aplikasi; coba beberapa nama sampai ada yang berhasil.
    static func openFirst(_ options: [[String]]) {
        async { for a in options where runSync("/usr/bin/open", a).0 == 0 { break } }
    }

    /// Kunci layar sungguhan (minta kata sandi), bukan hanya mematikan layar.
    static func lockScreen() {
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
           let sym = dlsym(h, "SACLockScreenImmediate") {
            typealias Fn = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: Fn.self)()
        } else {
            runSync("/usr/bin/pmset", ["displaysleepnow"])
        }
    }

    /// Buka Spotlight dengan pintasan ⌘Spasi (app Spotlight tidak bisa dibuka lewat `open` di macOS ini).
    static func spotlight() {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Perintah media lewat MediaRemote (tanpa izin Aksesibilitas): 2 = putar/jeda, 4 = berikutnya, 5 = sebelumnya.
    private static let mediaRemote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    static func mediaCommand(_ cmd: UInt32, fallbackKey: Int) {
        typealias Fn = @convention(c) (UInt32, CFDictionary?) -> Bool
        if let h = mediaRemote, let sym = dlsym(h, "MRMediaRemoteSendCommand") {
            _ = unsafeBitCast(sym, to: Fn.self)(cmd, nil)
        } else {
            mediaKey(fallbackKey)
        }
    }

    /// Tombol media sistem (putar/jeda, berikutnya, sebelumnya).
    static func mediaKey(_ key: Int) {
        for down in [true, false] {
            let flags = down ? 0xA00 : 0xB00
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                       subtype: 8, data1: (key << 16) | flags, data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Tema

enum Theme: String, CaseIterable {
    case kucing, akuarium, langitMalam, pelangi, kunangKunang, aurora, luarAngkasa, equalizer, sunset
    var title: String {
        switch self {
        case .kucing: return "🐱  Cat"
        case .akuarium: return "🐠  Aquarium"
        case .langitMalam: return "🌙  Night Sky"
        case .pelangi: return "🌈  Rainbow"
        case .kunangKunang: return "✨  Fireflies"
        case .aurora: return "🌌  Aurora"
        case .luarAngkasa: return "🚀  Outer Space"
        case .equalizer: return "🎛️  Neon Equalizer"
        case .sunset: return "🌅  Beach Sunset"
        }
    }
}

struct P {
    var x: CGFloat = 0, y: CGFloat = 0, vx: CGFloat = 0, vy: CGFloat = 0
    var size: CGFloat = 1, phase: CGFloat = 0, hue: CGFloat = 0, life: CGFloat = 0
    var kind = 0 // partikel: 0 gelembung, 1 bintang jatuh, 2 kilau
}

func rnd(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a < b ? CGFloat.random(in: a...b) : a }
// Warna di-cache (dikuantisasi 8-bit, tidak terlihat bedanya): membuat CGColor tiap frame adalah biaya CPU terbesar.
private var colorCache: [UInt32: CGColor] = [:]
private let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    @inline(__always) func q(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
    let key = q(r) << 24 | q(g) << 16 | q(b) << 8 | q(a)
    if let c = colorCache[key] { return c }
    if colorCache.count > 6000 { colorCache.removeAll(keepingCapacity: true) }
    let c = CGColor(colorSpace: sRGBSpace, components: [CGFloat(q(r)) / 255, CGFloat(q(g)) / 255, CGFloat(q(b)) / 255, CGFloat(q(a)) / 255])!
    colorCache[key] = c
    return c
}
func hsb(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    var hh = h.truncatingRemainder(dividingBy: 1); if hh < 0 { hh += 1 }
    let sat = max(0, min(1, s)), v = max(0, min(1, b))
    let i = Int(hh * 6), f = hh * 6 - CGFloat(i), p = v * (1 - sat), qq = v * (1 - f * sat), t = v * (1 - (1 - f) * sat)
    switch i % 6 {
    case 0: return rgb(v, t, p, a)
    case 1: return rgb(qq, v, p, a)
    case 2: return rgb(p, v, t, a)
    case 3: return rgb(p, qq, v, a)
    case 4: return rgb(t, p, v, a)
    default: return rgb(v, p, qq, a)
    }
}
private var gradCache: [String: CGGradient] = [:]
/// Gradien di-cache berdasarkan warna & posisi.
func cachedGradient(_ colors: [CGColor], _ locs: [CGFloat]) -> CGGradient {
    let key = colors.map { ($0.components ?? []).map { String(Int($0 * 255)) }.joined(separator: ",") }.joined(separator: "|") + "@" + locs.map { String(Int($0 * 100)) }.joined(separator: ",")
    if let g = gradCache[key] { return g }
    if gradCache.count > 300 { gradCache.removeAll() }
    let g = CGGradient(colorsSpace: sRGBSpace, colors: colors as CFArray, locations: locs)!
    gradCache[key] = g
    return g
}

// MARK: - View hiasan

final class DecorView: NSView {
    var theme: Theme { didSet { particles.removeAll(); builtW = 0; fade = 1; needsDisplay = true; syncAudio(); cameoT = 0; cameoX = 0; cameoAux = 0; cameoNext = UserDefaults.standard.bool(forKey: "cameoNow") ? 3 : rnd(305, 800) } }
    private var fade: CGFloat = 0

    private var t: CGFloat = 0
    private var last = CACurrentMediaTime()
    private var builtW: CGFloat = 0
    private var fish: [P] = [], weeds: [P] = [], stars: [P] = [], buildings: [P] = []
    private var aquaBG: CGImage?, aquaBGW: CGFloat = 0   // latar akuarium (karang dll.) digambar sekali lalu di-cache
    private var windows: [P] = [], blades: [P] = [], flies: [P] = [], particles: [P] = []
    private var attractX: CGFloat = 0, attractTime: CGFloat = 0
    private var warp: [P] = [], ridge: [CGFloat] = [], birds: [P] = [], palms: [P] = []
    private var levels: [CGFloat] = [], peaks: [CGFloat] = [], kicks: [CGFloat] = []
    private var beat: CGFloat = 0, boost: CGFloat = 0, audioMix: CGFloat = 0
    // kucing & kupu-kupu
    private var catX: CGFloat = 100, catY: CGFloat = 0, catVY: CGFloat = 0, catDir: CGFloat = 1
    private var catSpeed: CGFloat = 0, legPhase: CGFloat = 0, blink: CGFloat = 0, chaseTime: CGFloat = 0
    private var catTarget: CGFloat = 0, pounceCooldown: CGFloat = 0
    private var bfX: CGFloat = 300, bfVX: CGFloat = 15, bfY: CGFloat = 20, bfScare: CGFloat = 0
    private var clouds: [P] = [], flowers: [P] = []
    private var timer: Timer?
    private var prefWidth: NSLayoutConstraint?
    private var paused = false { didSet { if paused != oldValue { syncAudio() } } }
    private var audioChecked = false
    private var eggT: CGFloat = 0, eggKind = 0, eggNext: CGFloat = CGFloat.random(in: 120...420)
    private var cameoT: CGFloat = 0, cameoNext: CGFloat = CGFloat.random(in: 305...800), cameoX: CGFloat = 0, loveAcc: CGFloat = 0, cameoAux = 0
    private var catWhite = false
    private var sagaPhase = 0, sagaT: CGFloat = 0, mouseX: CGFloat = 0, catSquash: CGFloat = 1
    private var cameoVar = 0, cameoP: CGFloat = 0, loveM: CGFloat = 0, loveEnd = false
    private var lastDraw: Double = 0
    private var activeUntil: Double = 0   // sampai kapan tetap 60 fps setelah sentuhan terakhir
    private let eggHold: Double = 1.0
    private var zoneAlt = false   // area easter egg di akuarium: bergantian parade / hiu
    private var holdStart: Double = 0, holdX: CGFloat = 0   // tahan di samping tombol roket 3 dtk -> cameo
    // Panel kontrol di layar utama: muncul saat Touch Bar ditahan (mode animasi), bisa diklik mouse/trackpad.
    private var panelWin: NSPanel?
    private var panelView: ControlPanelView?
    private var panelShown = false, panelPending = false
    private var clickMonitor: Any?
    private var dotWin: NSPanel?
    private var dotView: HoldDotView?
    private var panelTouchStart: Double = 0, panelTouchX: CGFloat = 0, panelTouchActive = false, panelLastTouch: Double = 0, panelLastX: CGFloat = 0
    private var panelFingerDown = false, panelShownAt: Double = 0, panelSuppress = false, panelSuppressX: CGFloat = 0
    private var panelHideAt: Double = 0, panelMouseInside = false
    private var matrixCols: [(y: CGFloat, v: CGFloat, ch: [String])] = []
    // Menu 🚀: tap untuk memanjangkan menu berisi ✕ dan pintasan semua tema.
    var onHide: (() -> Void)?
    var onPick: ((Theme) -> Void)?
    private var menuOpen = false
    private var menuT: CGFloat = 0
    private var menuIdle: CGFloat = 0
    private var pressed = -1
    private var pressT: CGFloat = 0
    private let slot: CGFloat = 36
    // Peluncuran roket saat ganti tema: tema lama dibekukan, tema baru muncul di belakang roket.
    private var launching = false
    private var launchT: CGFloat = 0
    private let launchDur: CGFloat = 1.5
    private var rocketX: CGFloat = 0
    private var snapshot: CGImage?
    private var smoke: [P] = []
    private var smokeAcc: CGFloat = 0
    // Roket baru mendarat di tombol 🚀 setelah roket lama hilang di kanan.
    private var landing = false
    private var landT: CGFloat = 0
    private var landX: CGFloat = -40
    private let landDur: CGFloat = 1.2
    enum Mode { case animation, control, runner, asteroid, pet }
    private(set) var mode: Mode = .animation
    var onModeChange: (() -> Void)?
    private var skipLanding = false
    private var isGame: Bool { mode == .runner || mode == .asteroid || mode == .pet }
    // permainan & tamagotchi (logikanya ada di extension di bawah)
    private var catScale: CGFloat = 1
    private var gState = 0              // 0 menunggu, 1 main, 2 selesai
    private var gScore: CGFloat = 0, gBest: CGFloat = 0, gT: CGFloat = 0, gLock: CGFloat = 0
    private var rnY: CGFloat = 0, rnVY: CGFloat = 0, rnObs: [P] = [], rnGap: CGFloat = 200, rnScroll: CGFloat = 0
    private var asY: CGFloat = 15, asTarget: CGFloat = 15, asMet: [P] = [], asStars: [P] = [], asSpawn: CGFloat = 0, asStarSpawn: CGFloat = 0
    private var petHunger: CGFloat = 80, petHappy: CGFloat = 80, petEnergy: CGFloat = 80, petClean: CGFloat = 80
    private var petSleep = false, petAnim = 0, petAnimT: CGFloat = 0, petSaveT: CGFloat = 0, petLoaded = false
    private var petTargetX: CGFloat = 520, petWander: CGFloat = 0
    private var petFlash = [CGFloat](repeating: 0, count: 4)
    private var petItems: [P] = []
    private var brightness: CGFloat = 0.5, volume: CGFloat = 0.5, muted = false
    private var ctlFlash = [CGFloat](repeating: 0, count: 13)
    private var holdIdx = -1, holdT: CGFloat = 0, holdRep: CGFloat = 0
    private enum RocketState { case idle, liftoff, away, descend }
    private var rocketState = RocketState.idle
    private var liftT: CGFloat = 0
    private var fromIdle = true
    private var padCX: CGFloat { slot / 2 + 1 }
    private var padY: CGFloat { H / 2 - 0.5 }
    private var padEmpty: Bool { launching || landing || rocketState == .away }
    private lazy var icons: [NSAttributedString] = {
        let font = NSFont.systemFont(ofSize: 16)
        let emojis = ["🚀"] + Theme.allCases.map { String($0.title.split(separator: " ").first ?? "?") } + ["🏃", "☄️", "🐾"] + ["✕"]
        return emojis.enumerated().map { i, e in
            NSAttributedString(string: e, attributes: [.font: i == emojis.count - 1 ? NSFont.systemFont(ofSize: 15, weight: .bold) : font,
                                                       .foregroundColor: NSColor.white])
        }
    }()

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: NSRect(x: 0, y: 0, width: 1000, height: 30))
        translatesAutoresizingMaskIntoConstraints = false
        allowedTouchTypes = [.direct]
        let pref = widthAnchor.constraint(equalToConstant: 1000)
        pref.priority = .defaultLow
        prefWidth = pref
        NSLayoutConstraint.activate([pref, widthAnchor.constraint(greaterThanOrEqualToConstant: 200)])
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.paused = true }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.paused = false }
        }
        let tm = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        tm.tolerance = 0.004   // beri kesempatan CPU digabung/tidur
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }
    required init?(coder: NSCoder) { fatalError() }

    private var W: CGFloat { bounds.width }
    private var H: CGFloat { bounds.height }

    // Susun ulang objek tetap (bintang, rumput, dst.) sesuai lebar.
    private func build() {
        builtW = W
        // 0 ikan biasa, 1 ikan badut, 2 blue tang, 3 kuda laut, 4 ubur-ubur, 5 kepiting, 6 buntal, 7 angelfish
        fish = [0, 0, 0, 1, 1, 2, 2, 7, 6, 3, 3, 4, 4, 4, 5, 5].map { k in
            let dir: CGFloat = Bool.random() ? 1 : -1
            var f = P(x: rnd(0, W), y: rnd(7, H - 7), vx: dir * rnd(14, 40), size: rnd(0.7, 1.25), phase: rnd(0, 6.3), hue: rnd(0, 1))
            f.kind = k
            switch k {
            case 3: f.vx = dir * rnd(5, 9); f.size = rnd(0.85, 1.1)
            case 4: f.vx = dir * rnd(3, 7); f.y = rnd(10, H - 8); f.size = rnd(0.8, 1.1); f.hue = rnd(0.75, 0.97)
            case 5: f.vx = dir * rnd(7, 13); f.y = 4.6; f.size = rnd(0.8, 1)
            case 6: f.vx = dir * rnd(10, 18); f.size = rnd(0.85, 1.1)
            default: break
            }
            return f
        }
        aquaBG = nil
        weeds = stride(from: rnd(10, 40), to: W, by: 70).map { P(x: $0 + rnd(-15, 15), size: rnd(H * 0.45, H * 0.9), phase: rnd(0, 6.3), hue: rnd(0.28, 0.4)) }
        stars = (0..<Int(W / 7)).map { _ in P(x: rnd(0, W), y: rnd(4, H), size: rnd(0.5, 1.6), phase: rnd(0, 6.3), hue: rnd(1, 4)) }
        buildings = []; windows = []
        var bx: CGFloat = 0
        while bx < W * 0.7 {
            let w = rnd(8, 22), h = rnd(3, 11)
            buildings.append(P(x: bx, y: h, size: w))
            var wy: CGFloat = 1.5
            while wy < h - 1.5 {
                var wx = bx + 1.5
                while wx < bx + w - 1.5 { if Bool.random() { windows.append(P(x: wx, y: wy, phase: rnd(0, 100))) }; wx += 3 }
                wy += 3
            }
            bx += w + rnd(0, 6)
        }
        blades = stride(from: 0, to: W, by: 2.5).map { P(x: $0 + rnd(-1, 1), size: rnd(3, 9), phase: rnd(0, 6.3)) }
        warp = (0..<Int(W / 6)).map { _ in let d = rnd(0.2, 1); return P(x: rnd(0, W), y: rnd(1, H - 1), vx: -d * 260, size: d) }
        ridge = stride(from: CGFloat(0), through: W + 4, by: 4).map { x in
            let a1: CGFloat = sin(x * 0.011) * 3, a2: CGFloat = sin(x * 0.037 + 1) * 2.5, a3: CGFloat = abs(sin(x * 0.05)) * 3
            return 6 + a1 + a2 + a3
        }
        let bars = Int(W / 8)
        levels = Array(repeating: 0, count: bars); peaks = levels; kicks = levels
        birds = (0..<3).map { _ in P(x: rnd(0, W), y: rnd(H * 0.6, H - 4), vx: rnd(12, 22), size: rnd(0.8, 1.2), phase: rnd(0, 6.3)) }
        palms = [P(x: 70, size: 1, phase: 0), P(x: 104, size: 0.75, phase: 1.5), P(x: W - 160, size: 0.9, phase: 3)]
        clouds = (0..<Int(W / 180) + 1).map { _ in P(x: rnd(0, W), y: rnd(H * 0.55, H * 0.85), vx: rnd(3, 7), size: rnd(0.7, 1.2)) }
        flowers = stride(from: CGFloat(8), to: W, by: 23).map { P(x: $0 + rnd(-8, 8), y: rnd(2, 5), hue: [0.95, 0.12, 0.8, 0.0, 0.58].randomElement()!) }
        catX = min(catX, W - 20); bfX = min(bfX, W - 20)
        flies = (0..<Int(W / 25)).map { _ in P(x: rnd(0, W), y: rnd(6, H - 3), vx: rnd(-8, 8), vy: rnd(-4, 4), phase: rnd(0, 6.3)) }
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        if paused { last = now; return }    // layar tidur/terkunci: tidak perlu menggambar
        if !audioChecked, window != nil { audioChecked = true; syncAudio(); if UserDefaults.standard.bool(forKey: "cameoNow") { cameoNext = 3 } }
        // Hemat daya: 30 fps saat santai (20 fps di Low Power Mode), 60 fps hanya saat ada interaksi/transisi/permainan.
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let busy = launching || landing || menuT > 0.01 || menuOpen || rocketState != .idle || isGame || eggT > 0
            || panelShown || panelPending || panelTouchActive || now < activeUntil
        let minGap: Double = busy ? (lowPower ? 0.0325 : 0.0145) : (mode == .control ? 0.5 : (lowPower ? 0.048 : 0.0315))
        if now - last < minGap { return }
        let dt = CGFloat(min(now - last, 0.05))
        last = now
        guard let win = window, W > 50, H > 10 else { return }
        // Lebar hiasan harus pas dengan jendela Touch Bar, kalau lebih ujung kanan (tombol ✕) terpotong.
        if let pw = prefWidth, win.frame.width > 100, abs(pw.constant - win.frame.width) > 0.5 { pw.constant = win.frame.width }
        if abs(W - builtW) > 1 { build() }
        t += dt
        step(dt)
        if eggT > 0 { eggT += dt; if eggT > 4.3 { eggT = 0 } }
        if holdStart > 0 {
            if mode != .animation || launching || menuT > 0.05 || cameoT > 0 { holdStart = 0 }
            else if now - holdStart >= eggHold { holdStart = 0; zoneAlt.toggle(); beginCameo(); if theme == .akuarium { cameoVar = zoneAlt ? 1 : 0 }; sparkles(x: holdX, y: H / 2, n: 18) }
        }
        stepPanel(now)
        if mode == .control, !busy, fade <= 0, ctlFlash.allSatisfy({ $0 <= 0 }), now - lastDraw < 0.5 { return }   // Mode Kontrol diam: tidak perlu menggambar ulang
        lastDraw = now
        needsDisplay = true
        displayIfNeeded()                   // gambar langsung di frame ini, bukan menunggu siklus berikutnya
    }

    private func step(_ dt: CGFloat) {
        fade = max(0, fade - dt * 2.5)
        stepMenu(dt)
        stepLaunch(dt)
        stepRocket(dt)
        stepControl(dt)
        if mode != .animation { stepMode(dt) }
        if mode == .animation {
        if cameoT > 0 { stepCameo(dt) } else if !launching && fade <= 0 && menuT < 0.05 && eggT == 0 { cameoNext -= dt; if cameoNext <= 0 { beginCameo() } }
        if eggT == 0, cameoT == 0, !launching, fade <= 0, menuT < 0.05, !panelShown, !panelPending {
            eggNext -= dt
            if eggNext <= 0 { eggNext = rnd(240, 720); startEgg() }
        }
        switch theme {
        case .kucing: stepCat(dt)
        case .aurora:
            if rnd(0, 1) < dt * 0.15 { shootingStar(x: rnd(W * 0.3, W), y: H) }
        case .luarAngkasa:
            boost = max(0, boost - dt)
            let mult: CGFloat = 1 + boost * 3
            for i in warp.indices {
                warp[i].x += warp[i].vx * mult * dt
                if warp[i].x < -40 { warp[i].x = W + rnd(0, 40); warp[i].y = rnd(1, H - 1) }
            }
        case .equalizer:
            beat -= dt
            if beat <= 0 { beat = 0.46; for i in kicks.indices { kicks[i] = max(kicks[i], rnd(0.15, 0.45)) } }
            let n = CGFloat(levels.count)
            // ada suara di Mac -> ikuti spektrum asli; hening -> animasi biasa
            let (bands, active) = AudioCapture.shared.snapshot()
            audioMix += ((active ? 1 : 0) - audioMix) * min(1, dt * (active ? 9 : 2.2))
            for i in levels.indices {
                let x = CGFloat(i)
                var target = (0.5 + 0.5 * sin(x * 0.35 + t * 3.1)) * (0.45 + 0.55 * sin(x * 0.09 - t * 1.6 + 1).magnitude)
                target = min(1, target * 0.75 + kicks[i] * (1 - abs(x / n - 0.5)))
                if audioMix > 0.01 {
                    let pos = x / max(1, n - 1) * CGFloat(AudioCapture.bandCount - 1), i0 = Int(pos), fr = pos - CGFloat(i0)
                    let real = CGFloat(bands[i0]) * (1 - fr) + CGFloat(bands[min(i0 + 1, bands.count - 1)]) * fr
                    target = target * (1 - audioMix) + real * audioMix
                }
                levels[i] += (target - levels[i]) * min(1, dt * (target > levels[i] ? 14 + 28 * audioMix : 14 - 4 * audioMix))
                kicks[i] = max(0, kicks[i] - dt * 1.4)
                peaks[i] = max(levels[i], peaks[i] - dt * 0.5)
            }
        case .sunset:
            for i in birds.indices {
                birds[i].x += birds[i].vx * dt
                if birds[i].x > W + 10 { birds[i].x = -10; birds[i].y = rnd(H * 0.6, H - 4) }
            }
        case .akuarium:
            for i in fish.indices {
                var f = fish[i]
                let boost: CGFloat = f.life > 0 ? 3.5 : 1
                f.x += f.vx * boost * dt
                f.life -= dt
                let ny: CGFloat = f.kind == 5 ? 4.6 : (f.kind == 4 ? rnd(10, H - 8) : rnd(7, H - 7))
                if f.vx > 0, f.x > W + 20 { f.x = -20; f.y = ny }
                if f.vx < 0, f.x < -20 { f.x = W + 20; f.y = ny }
                fish[i] = f
            }
            if rnd(0, 1) < dt * 4 { particles.append(P(x: rnd(0, W), y: 2, vy: rnd(8, 16), size: rnd(0.8, 2), phase: rnd(0, 6.3), life: 10, kind: 0)) }
        case .langitMalam:
            if rnd(0, 1) < dt * 0.35 { shootingStar(x: rnd(W * 0.2, W), y: H) }
        case .pelangi:
            if rnd(0, 1) < dt * 18 {
                let x = rnd(0, W)
                particles.append(P(x: x, y: waveY(x, band: 3), vx: rnd(-6, 6), vy: rnd(-6, 6), size: rnd(1.5, 3), hue: rnd(0, 1), life: rnd(0.5, 1.2), kind: 2))
            }
        case .kunangKunang:
            attractTime -= dt
            for i in flies.indices {
                var f = flies[i]
                f.vx += rnd(-1, 1) * 60 * dt
                f.vy += rnd(-1, 1) * 30 * dt
                if attractTime > 0 { f.vx += (attractX - f.x) * 1.2 * dt }
                let maxV: CGFloat = attractTime > 0 ? 60 : 14
                let drag = pow(0.99, dt * 30); f.vx = max(-maxV, min(maxV, f.vx * drag)); f.vy = max(-6, min(6, f.vy * drag))
                f.x += f.vx * dt; f.y += f.vy * dt
                if f.x < -5 { f.x = W + 5 }; if f.x > W + 5 { f.x = -5 }
                if f.y < 5 { f.y = 5; f.vy = abs(f.vy) }; if f.y > H - 3 { f.y = H - 3; f.vy = -abs(f.vy) }
                flies[i] = f
            }
        }
        }
        for i in particles.indices {
            var p = particles[i]
            if p.kind == 0 { p.x += sin(t * 3 + p.phase) * 6 * dt }
            if p.kind == 2 { p.vy -= 10 * dt }
            p.x += p.vx * dt; p.y += p.vy * dt; p.life -= dt
            particles[i] = p
        }
        particles.removeAll { $0.life <= 0 || $0.y > H + 5 || $0.x < -60 }
        if particles.count > 400 { particles.removeFirst(particles.count - 400) }
    }

    private func shootingStar(x: CGFloat, y: CGFloat) {
        particles.append(P(x: x, y: y, vx: -rnd(180, 260), vy: -rnd(40, 70), life: 0.9, kind: 1))
    }

    private func sparkles(x: CGFloat, y: CGFloat, n: Int) {
        for _ in 0..<n {
            let a = rnd(0, 6.3), s = rnd(15, 45)
            particles.append(P(x: x, y: y, vx: cos(a) * s, vy: sin(a) * s * 0.5, size: rnd(1.5, 3), hue: rnd(0, 1), life: rnd(0.5, 1), kind: 2))
        }
    }

    // MARK: Sentuhan — hiasan bereaksi saat Touch Bar disentuh

    /// Posisi jari dibaca dari setiap kejadian sentuhan supaya lingkaran petunjuk mengikuti jari secara langsung.
    private func trackFinger(_ event: NSEvent) {
        activeUntil = CACurrentMediaTime() + 2.5
        guard let t = event.touches(matching: .touching, in: self).first else { return }
        panelLastX = t.location(in: self).x
        if panelPending || panelShown { updateDotPosition() }
    }
    override func touchesBegan(with event: NSEvent) { trackFinger(event); handle(event, began: true) }
    override func touchesMoved(with event: NSEvent) { trackFinger(event); handle(event, began: false) }
    override func touchesEnded(with event: NSEvent) { holdIdx = -1; holdStart = 0; panelTouchEnded() }
    override func touchesCancelled(with event: NSEvent) { holdIdx = -1; holdStart = 0; panelTouchEnded() }

    private func handle(_ event: NSEvent, began: Bool) {
        if eggT > 0 { return }
        if mode == .control {
            guard began, !launching else { return }
            for touch in event.touches(matching: .began, in: self) {
                let x = touch.location(in: self).x
                if let i = ctlRects().firstIndex(where: { $0.insetBy(dx: -2.5, dy: 0).contains(CGPoint(x: x, y: H / 2)) }) { pressCtl(i, initial: true) }
            }
            return
        }
        if isGame { handleGame(event); return }
        if panelShown {   // panel kontrol terbuka: tiap ketukan di Touch Bar menjalankan tombol kontrol di posisi yang sama
            let n = CACurrentMediaTime()
            for touch in event.touches(matching: began ? .began : .moved, in: self) {
                let x = touch.location(in: self).x
                if began {
                    // jari yang masih menahan sejak panel muncul tidak dihitung, sampai jari diangkat atau pindah posisi
                    if panelSuppress, abs(x - panelSuppressX) > 25 { panelSuppress = false }
                    if !panelSuppress, let i = ctlRects().firstIndex(where: { $0.insetBy(dx: -2.5, dy: 0).contains(CGPoint(x: x, y: H / 2)) }) { pressCtl(i, initial: true) }
                    panelTouchActive = true; panelFingerDown = true
                }
                panelLastTouch = n; panelLastX = x
            }
            return
        }
        for touch in event.touches(matching: began ? .began : .moved, in: self) {
            let p = touch.location(in: self)
            if let i = menuItem(at: p.x) {
                if began { tapMenu(i) }
                continue
            }
            // area tepat di kanan tombol roket: tahan 3 detik memunculkan easter egg tema ini
            let inZone = p.x > slot + 1 && p.x < 2 * slot + 3 && menuT < 0.05
            if began {
                let n = CACurrentMediaTime()
                // sentuhan tahan dikirim sistem sebagai rentetan began/ended pendek: satu tahanan = rentetan di posisi yang sama
                if n - panelLastTouch > 0.7 || abs(p.x - panelTouchX) > 40 { panelTouchStart = inZone ? 0 : n; panelTouchX = p.x }   // area easter egg tidak membuka panel kontrol
                panelLastTouch = n; panelLastX = p.x; panelTouchActive = true; panelFingerDown = true
            } else { panelLastTouch = CACurrentMediaTime(); panelLastX = p.x }
            if !began, panelTouchStart > 0, abs(p.x - panelTouchX) > 90 { panelTouchStart = 0 }
            if began, inZone, !launching, cameoT == 0, eggT == 0 { holdStart = CACurrentMediaTime(); holdX = p.x }
            else if !began, holdStart > 0, !inZone { holdStart = 0 }
            let x = p.x, y = min(max(p.y, 4), H - 4)
            switch theme {
            case .akuarium:
                for _ in 0..<(began ? 8 : 2) {
                    particles.append(P(x: x + rnd(-6, 6), y: y + rnd(-4, 4), vy: rnd(10, 22), size: rnd(0.8, 2.2), phase: rnd(0, 6.3), life: 10, kind: 0))
                }
                for i in fish.indices where abs(fish[i].x - x) < 90 {
                    fish[i].life = 1.2
                    if (fish[i].x - x) * fish[i].vx < 0 { fish[i].vx = -fish[i].vx }
                }
            case .langitMalam:
                if began { shootingStar(x: x, y: H) }
                sparkles(x: x, y: y, n: began ? 10 : 2)
            case .pelangi:
                sparkles(x: x, y: y, n: began ? 18 : 4)
            case .kunangKunang:
                attractX = x; attractTime = 3
                sparkles(x: x, y: y, n: began ? 4 : 1)
            case .kucing:
                catTarget = x; chaseTime = 3
                if began { hearts(x: x, y: y, n: 2) }
            case .aurora:
                if began { shootingStar(x: x, y: H) }
                sparkles(x: x, y: y, n: began ? 8 : 2)
            case .luarAngkasa:
                boost = 2
                sparkles(x: x, y: y, n: began ? 10 : 2)
            case .equalizer:
                let i = Int(x / 8)
                guard !kicks.isEmpty, i - 4 < kicks.count, i + 4 >= 0 else { break }
                for j in max(0, i - 4)...min(kicks.count - 1, i + 4) { kicks[j] = 1 - CGFloat(abs(j - i)) * 0.12 }
            case .sunset:
                if began { birds.append(P(x: x, y: max(y, H * 0.5), vx: rnd(18, 30), size: rnd(0.8, 1.2), phase: rnd(0, 6.3))); if birds.count > 12 { birds.removeFirst() } }
                sparkles(x: x, y: y, n: began ? 6 : 1)
            }
        }
    }

    // MARK: Gambar

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard W > 50, H > 10 else { return }
        if launching, let snap = snapshot {
            // kanan roket: tema lama (beku). kiri roket: tema baru (hidup).
            ctx.saveGState(); ctx.clip(to: CGRect(x: rocketX, y: 0, width: max(0, W - rocketX), height: H))
            ctx.draw(snap, in: bounds); ctx.restoreGState()
            ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: max(0, rocketX), height: H))
            renderScene(ctx); ctx.restoreGState()
        } else {
            renderScene(ctx)
        }
        if fade > 0 { ctx.setFillColor(rgb(0, 0, 0, fade)); ctx.fill(bounds) }
        if mode == .animation { drawMenu(ctx) }
        drawLaunch(ctx)
        if mode == .animation { drawCloseButton(ctx) }
        if eggT > 0 { drawEgg(ctx) }
        if holdStart > 0 {   // cincin progres tahan 3 detik
            let h = min(1, CGFloat(CACurrentMediaTime() - holdStart) / CGFloat(eggHold))
            if h > 0.12 {
                ctx.saveGState(); ctx.setLineCap(.round); ctx.setLineWidth(2)
                ctx.setStrokeColor(rgb(1, 1, 1, 0.18 + 0.2 * h)); ctx.strokeEllipse(in: CGRect(x: holdX - 9, y: H / 2 - 9, width: 18, height: 18))
                ctx.setStrokeColor(hsb(0.08 + 0.5 * h, 0.55, 1, 0.95))
                ctx.addArc(center: CGPoint(x: holdX, y: H / 2), radius: 9, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * h, clockwise: true); ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    private func renderScene(_ ctx: CGContext) {
        if abs(W - builtW) > 1 { build() }
        switch mode {
        case .control: drawControls(ctx); return
        case .runner: drawRunner(ctx); drawBackTile(ctx); drawParticles(ctx); return
        case .asteroid: drawAsteroid(ctx); drawBackTile(ctx); drawParticles(ctx); return
        case .pet: drawPet(ctx); drawBackTile(ctx); drawParticles(ctx); return
        case .animation: break
        }
        switch theme {
        case .kucing: drawCatScene(ctx)
        case .akuarium: drawAquarium(ctx)
        case .langitMalam: drawNight(ctx)
        case .pelangi: drawRainbow(ctx)
        case .kunangKunang: drawFireflies(ctx)
        case .aurora: drawAurora(ctx)
        case .luarAngkasa: drawSpace(ctx)
        case .equalizer: drawEqualizer(ctx)
        case .sunset: drawSunset(ctx)
        }
        drawParticles(ctx)
        if cameoT > 0 { drawCameo(ctx) }
    }

    private func vgrad(_ ctx: CGContext, top: CGColor, bottom: CGColor) {
        let g = cachedGradient([bottom, top], [0, 1])
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
    }

    // MARK: Kucing

    private func hearts(x: CGFloat, y: CGFloat, n: Int) {
        for _ in 0..<n {
            particles.append(P(x: x + rnd(-5, 5), y: y, vx: rnd(-4, 4), vy: rnd(8, 14), size: rnd(1.8, 2.8), phase: rnd(0, 6.3), life: rnd(1.2, 1.8), kind: 3))
        }
    }

    private func stepCat(_ dt: CGFloat) {
        // kupu-kupu terbang ke sana kemari
        bfScare = max(0, bfScare - dt)
        bfVX += rnd(-1, 1) * 40 * dt
        let maxBF: CGFloat = bfScare > 0 ? 70 : 25
        bfVX = max(-maxBF, min(maxBF, bfVX))
        if bfX < 30 { bfVX = abs(bfVX) + 2 }; if bfX > W - 30 { bfVX = -abs(bfVX) - 2 }
        bfX += bfVX * dt
        bfY = H * 0.62 + sin(t * 1.3) * 4 + sin(t * 3.1) * 1.5 + bfScare * 2

        for i in clouds.indices {
            clouds[i].x += clouds[i].vx * dt
            if clouds[i].x > W + 30 { clouds[i].x = -30 }
        }

        if cameoT > 0 && theme == .kucing && cameoVar == 0 && sagaPhase >= 1 { return }   // saga tikus: kucing digerakkan skrip
        // kucing: kejar jari kalau disentuh, kalau tidak ikuti kupu-kupu
        chaseTime -= dt; pounceCooldown -= dt
        let target = chaseTime > 0 ? catTarget : bfX - (bfVX >= 0 ? 22 : -22)
        let dx = target - catX
        let want: CGFloat = abs(dx) < 5 ? 0 : (chaseTime > 0 ? (cameoT > 0 ? 130 : 75) : min(30, abs(dx) * 0.6))
        catSpeed += (want - catSpeed) * min(1, dt * 6)
        if abs(dx) >= 5 { catDir = dx > 0 ? 1 : -1 }
        catX += catDir * catSpeed * dt
        legPhase += catSpeed * dt * 0.45

        // loncat: saat sampai di jari, atau sesekali mencoba menangkap kupu-kupu
        if catY == 0 && pounceCooldown <= 0 {
            if chaseTime > 0 && abs(dx) < 6 {
                catVY = 95; pounceCooldown = 0.6; hearts(x: catX + catDir * 8, y: 20, n: 3)
            } else if chaseTime <= 0 && abs(bfX - catX) < 30 && rnd(0, 1) < dt * 0.8 {
                catVY = 105; pounceCooldown = 2.5; bfScare = 1.5; bfVX = (bfX > catX ? 1 : -1) * 60
            }
        }
        if catY > 0 || catVY > 0 {
            catVY -= 380 * dt; catY += catVY * dt
            if catY <= 0 { catY = 0; catVY = 0 }
        }

        blink -= dt
        if blink < -rnd(2.5, 5) { blink = 0.15 }
    }

    private func drawCatScene(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.62, 0.84, 1), bottom: rgb(1, 0.9, 0.86))
        // awan
        ctx.setFillColor(rgb(1, 1, 1, 0.85))
        for c in clouds {
            let s = c.size
            ctx.fillEllipse(in: CGRect(x: c.x - 10 * s, y: c.y - 2.5 * s, width: 20 * s, height: 5 * s))
            ctx.fillEllipse(in: CGRect(x: c.x - 5 * s, y: c.y - 1 * s, width: 9 * s, height: 6 * s))
            ctx.fillEllipse(in: CGRect(x: c.x + 1 * s, y: c.y - 1.5 * s, width: 7 * s, height: 5 * s))
        }
        // rumput & bunga
        ctx.setFillColor(rgb(0.55, 0.85, 0.45)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: 3))
        for f in flowers {
            ctx.setStrokeColor(rgb(0.35, 0.65, 0.3)); ctx.setLineWidth(0.6)
            ctx.move(to: CGPoint(x: f.x, y: 2)); ctx.addLine(to: CGPoint(x: f.x, y: f.y + 2)); ctx.strokePath()
            ctx.setFillColor(hsb(f.hue, 0.45, 1))
            for k in 0..<5 {
                let a = CGFloat(k) * 1.2566 + t * 0.3
                ctx.fillEllipse(in: CGRect(x: f.x + cos(a) * 1.3 - 0.9, y: f.y + 2 + sin(a) * 1.3 - 0.9, width: 1.8, height: 1.8))
            }
            ctx.setFillColor(rgb(1, 0.85, 0.3)); ctx.fillEllipse(in: CGRect(x: f.x - 0.7, y: f.y + 1.3, width: 1.4, height: 1.4))
        }
        drawButterfly(ctx)
        drawCat(ctx)
    }

    private func drawButterfly(_ ctx: CGContext) {
        let flap = 0.35 + 0.65 * abs(sin(t * (bfScare > 0 ? 22 : 12)))
        ctx.saveGState(); ctx.translateBy(x: bfX, y: bfY)
        ctx.setFillColor(rgb(0.75, 0.45, 1, 0.9))
        ctx.fillEllipse(in: CGRect(x: -4 * flap, y: 0, width: 4 * flap, height: 3.6))
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 4 * flap, height: 3.6))
        ctx.setFillColor(rgb(1, 0.55, 0.8, 0.9))
        ctx.fillEllipse(in: CGRect(x: -3 * flap, y: -2.4, width: 3 * flap, height: 2.6))
        ctx.fillEllipse(in: CGRect(x: 0, y: -2.4, width: 3 * flap, height: 2.6))
        ctx.setFillColor(rgb(0.25, 0.15, 0.3)); ctx.fill(CGRect(x: -0.4, y: -2.5, width: 0.8, height: 5.5))
        ctx.restoreGState()
    }

    private func drawCat(_ ctx: CGContext) {
        let fur = catWhite ? rgb(0.98, 0.98, 1) : rgb(1, 0.66, 0.32), dark = catWhite ? rgb(0.74, 0.76, 0.84) : rgb(0.86, 0.45, 0.16), pink = rgb(1, 0.6, 0.65)
        let moving = catSpeed > 2
        let bob = moving ? abs(sin(legPhase)) * 0.8 : sin(t * 2) * 0.3
        ctx.saveGState()
        ctx.translateBy(x: catX, y: 2.5 + catY)
        ctx.scaleBy(x: catDir * catScale, y: catScale * catSquash)

        // ekor bergoyang
        let sway = sin(t * (moving ? 6 : 2.5)) * 3
        ctx.setStrokeColor(fur); ctx.setLineWidth(2.4); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -8, y: 8 + bob))
        ctx.addQuadCurve(to: CGPoint(x: -12 + sway * 0.4, y: 17 + sway * 0.3), control: CGPoint(x: -14, y: 9 + sway))
        ctx.strokePath()

        // kaki (berayun saat jalan, melipat saat loncat)
        ctx.setFillColor(fur)
        for (k, lx) in [-6.0, -3.5, 2.0, 4.5].enumerated() {
            let ph = legPhase + (k % 2 == 0 ? 0 : .pi)
            let swing = moving && catY == 0 ? sin(ph) * 1.8 : 0
            let len: CGFloat = catY > 0 ? 2.5 : 4.5
            ctx.addPath(CGPath(roundedRect: CGRect(x: CGFloat(lx) + swing - 1.1, y: 0, width: 2.2, height: len + 1.5), cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
            ctx.fillPath()
        }
        // badan + belang
        ctx.fillEllipse(in: CGRect(x: -9, y: 3.5 + bob, width: 16, height: 9.5))
        ctx.setStrokeColor(dark); ctx.setLineWidth(1)
        for sx in [-5.0, -2.0, 1.0] as [CGFloat] {
            ctx.move(to: CGPoint(x: sx, y: 12.6 + bob)); ctx.addLine(to: CGPoint(x: sx + 0.8, y: 9.5 + bob))
        }
        ctx.strokePath()

        // kepala
        let hx: CGFloat = 8, hy: CGFloat = 14 + bob
        ctx.setFillColor(fur)
        ctx.move(to: CGPoint(x: hx - 5.5, y: hy + 2)); ctx.addLine(to: CGPoint(x: hx - 4.5, y: hy + 9)); ctx.addLine(to: CGPoint(x: hx - 0.5, y: hy + 5)); ctx.fillPath()
        ctx.move(to: CGPoint(x: hx + 0.5, y: hy + 5)); ctx.addLine(to: CGPoint(x: hx + 4.5, y: hy + 9)); ctx.addLine(to: CGPoint(x: hx + 5.5, y: hy + 2)); ctx.fillPath()
        ctx.setFillColor(pink)
        ctx.move(to: CGPoint(x: hx - 4.3, y: hy + 3.5)); ctx.addLine(to: CGPoint(x: hx - 3.9, y: hy + 7.3)); ctx.addLine(to: CGPoint(x: hx - 1.8, y: hy + 5)); ctx.fillPath()
        ctx.move(to: CGPoint(x: hx + 1.8, y: hy + 5)); ctx.addLine(to: CGPoint(x: hx + 3.9, y: hy + 7.3)); ctx.addLine(to: CGPoint(x: hx + 4.3, y: hy + 3.5)); ctx.fillPath()
        ctx.setFillColor(fur)
        ctx.fillEllipse(in: CGRect(x: hx - 6, y: hy - 5, width: 12, height: 10.5))
        ctx.setStrokeColor(dark); ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: hx - 1.2, y: hy + 5)); ctx.addLine(to: CGPoint(x: hx - 0.8, y: hy + 2.8))
        ctx.move(to: CGPoint(x: hx + 1.2, y: hy + 5)); ctx.addLine(to: CGPoint(x: hx + 0.8, y: hy + 2.8))
        ctx.strokePath()

        // mata (berkedip, atau ^ ^ saat loncat senang)
        ctx.setStrokeColor(rgb(0.2, 0.12, 0.1)); ctx.setFillColor(rgb(0.2, 0.12, 0.1)); ctx.setLineWidth(0.8)
        for ex in [hx - 0.6, hx + 3.4] {
            if catY > 0 {
                ctx.move(to: CGPoint(x: ex - 1.1, y: hy)); ctx.addLine(to: CGPoint(x: ex, y: hy + 1.1)); ctx.addLine(to: CGPoint(x: ex + 1.1, y: hy)); ctx.strokePath()
            } else if blink > 0 {
                ctx.move(to: CGPoint(x: ex - 1, y: hy + 0.4)); ctx.addLine(to: CGPoint(x: ex + 1, y: hy + 0.4)); ctx.strokePath()
            } else {
                ctx.fillEllipse(in: CGRect(x: ex - 1, y: hy - 0.8, width: 2, height: 2.4))
                ctx.setFillColor(rgb(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: ex - 0.2, y: hy + 0.6, width: 0.7, height: 0.7))
                ctx.setFillColor(rgb(0.2, 0.12, 0.1))
            }
        }
        // pipi merona, hidung, mulut, kumis
        ctx.setFillColor(rgb(1, 0.45, 0.5, 0.45))
        ctx.fillEllipse(in: CGRect(x: hx - 3.6, y: hy - 2.6, width: 2.2, height: 1.4))
        ctx.fillEllipse(in: CGRect(x: hx + 3.4, y: hy - 2.6, width: 2.2, height: 1.4))
        ctx.setFillColor(pink)
        ctx.move(to: CGPoint(x: hx + 0.6, y: hy - 1.2)); ctx.addLine(to: CGPoint(x: hx + 2.2, y: hy - 1.2)); ctx.addLine(to: CGPoint(x: hx + 1.4, y: hy - 2.1)); ctx.fillPath()
        ctx.setStrokeColor(rgb(0.35, 0.2, 0.15)); ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: hx + 0.4, y: hy - 2.9)); ctx.addQuadCurve(to: CGPoint(x: hx + 1.4, y: hy - 2.2), control: CGPoint(x: hx + 0.9, y: hy - 3.4))
        ctx.addQuadCurve(to: CGPoint(x: hx + 2.4, y: hy - 2.9), control: CGPoint(x: hx + 1.9, y: hy - 3.4))
        ctx.strokePath()
        ctx.setStrokeColor(rgb(1, 1, 1, 0.8)); ctx.setLineWidth(0.4)
        for (dy, ey) in [(0.0, 0.6), (-0.6, -0.8)] as [(CGFloat, CGFloat)] {
            ctx.move(to: CGPoint(x: hx + 4.5, y: hy - 1.6 + dy)); ctx.addLine(to: CGPoint(x: hx + 8, y: hy - 1.6 + ey))
            ctx.move(to: CGPoint(x: hx - 2.5, y: hy - 1.6 + dy)); ctx.addLine(to: CGPoint(x: hx - 6, y: hy - 1.6 + ey))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawAquarium(_ ctx: CGContext) {
        if aquaBG == nil || abs(aquaBGW - W) > 1 { aquaBG = renderAquaBG(); aquaBGW = W }
        if let bg = aquaBG { ctx.draw(bg, in: bounds) } else { vgrad(ctx, top: rgb(0.12, 0.5, 0.8), bottom: rgb(0.02, 0.15, 0.38)) }
        // berkas cahaya
        ctx.setFillColor(rgb(1, 1, 1, 0.05))
        for k in 0..<6 {
            let x0 = (CGFloat(k) * W / 6 + t * 6).truncatingRemainder(dividingBy: W + 60) - 30
            ctx.move(to: CGPoint(x: x0, y: H)); ctx.addLine(to: CGPoint(x: x0 + 22, y: H))
            ctx.addLine(to: CGPoint(x: x0 + 8, y: 0)); ctx.addLine(to: CGPoint(x: x0 - 14, y: 0)); ctx.fillPath()
        }
        // rumput laut
        ctx.setLineCap(.round); ctx.setLineWidth(2.2)
        for (i, w) in weeds.enumerated() {
            ctx.setStrokeColor(hsb(w.hue, 0.7, 0.55))
            ctx.move(to: CGPoint(x: w.x, y: 0))
            for k in 1...6 {
                let f = CGFloat(k) / 6
                ctx.addLine(to: CGPoint(x: w.x + sin(t * 1.3 + CGFloat(i) + f * 3) * 3.5 * f, y: f * w.size))
            }
            ctx.strokePath()
        }
        for f in fish { drawAquaFish(ctx, f) }
    }

    private func drawAquaFish(_ ctx: CGContext, _ f: P) {
        let dir: CGFloat = f.vx >= 0 ? 1 : -1
        var y = f.y
        switch f.kind {
        case 5: break
        case 4: y += sin(t * 0.9 + f.phase) * 4
        case 3: y += sin(t * 1.1 + f.phase) * 3
        default: y += sin(t * 2 + f.phase) * 1.5
        }
        let fast = f.life > 0
        let wig = sin(t * (fast ? 22 : 9) + f.phase) * 1.3
        ctx.saveGState()
        ctx.translateBy(x: f.x, y: y)
        ctx.scaleBy(x: dir * f.size, y: f.size)
        switch f.kind {
        case 1: drawClownfish(ctx, wig)
        case 2: drawBlueTang(ctx, wig)
        case 3: drawSeahorse(ctx, f.phase)
        case 4: drawJellyfish(ctx, f.phase, f.hue)
        case 5: drawCrab(ctx, f.phase, fast)
        case 6: drawPufferfish(ctx, wig)
        case 7: drawAngelfish(ctx, wig)
        default: drawGenericFish(ctx, hue: f.hue, wig: wig)
        }
        ctx.restoreGState()
    }

    /// Bentuk badan ikan: hidung di (nose,0), puncak punggung di x=peak, pangkal ekor di tailX.
    private func fishBody(nose: CGFloat, tailX: CGFloat, top: CGFloat, bot: CGFloat, peak: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: nose, y: -0.2))
        p.addCurve(to: CGPoint(x: peak, y: top), control1: CGPoint(x: nose, y: top * 0.55), control2: CGPoint(x: peak + 3.5, y: top))
        p.addCurve(to: CGPoint(x: tailX, y: 0.9), control1: CGPoint(x: peak - 4, y: top), control2: CGPoint(x: tailX + 2, y: 1.8))
        p.addLine(to: CGPoint(x: tailX, y: -0.9))
        p.addCurve(to: CGPoint(x: peak, y: -bot), control1: CGPoint(x: tailX + 2, y: -1.8), control2: CGPoint(x: peak - 4, y: -bot))
        p.addCurve(to: CGPoint(x: nose, y: -0.2), control1: CGPoint(x: peak + 3.5, y: -bot), control2: CGPoint(x: nose, y: -bot * 0.55))
        p.closeSubpath()
        return p
    }

    /// Isi badan dengan gradasi punggung→perut + kilau, lalu `inner` (garis, bercak) dipotong sesuai badan.
    private func paintBody(_ ctx: CGContext, _ path: CGPath, top: CGColor, mid: CGColor, belly: CGColor, h: CGFloat, outline: CGColor, inner: (() -> Void)? = nil) {
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        ctx.drawLinearGradient(cachedGradient([belly, mid, top], [0, 0.5, 1]), start: CGPoint(x: 0, y: -h), end: CGPoint(x: 0, y: h), options: [])
        inner?()
        ctx.setFillColor(rgb(1, 1, 1, 0.28)); ctx.fillEllipse(in: CGRect(x: -3.5, y: h * 0.38, width: 8, height: h * 0.22))
        ctx.restoreGState()
        ctx.setStrokeColor(outline); ctx.setLineWidth(0.35); ctx.addPath(path); ctx.strokePath()
    }

    /// Ekor bercabang yang melengkung dan mengibas.
    private func fishTail(_ ctx: CGContext, _ c: CGColor, x: CGFloat, len: CGFloat, h: CGFloat, wig: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x + 1, y: 0.8))
        p.addQuadCurve(to: CGPoint(x: x - len, y: h + wig), control: CGPoint(x: x - len * 0.4, y: h * 0.7 + wig * 0.4))
        p.addQuadCurve(to: CGPoint(x: x - len * 0.62, y: wig * 0.6), control: CGPoint(x: x - len * 0.55, y: h * 0.45 + wig * 0.6))
        p.addQuadCurve(to: CGPoint(x: x - len, y: -h + wig), control: CGPoint(x: x - len * 0.55, y: -h * 0.45 + wig * 0.6))
        p.addQuadCurve(to: CGPoint(x: x + 1, y: -0.8), control: CGPoint(x: x - len * 0.4, y: -h * 0.7 + wig * 0.4))
        p.closeSubpath()
        ctx.setFillColor(c); ctx.addPath(p); ctx.fillPath()
        ctx.setStrokeColor(rgb(0, 0, 0, 0.22)); ctx.setLineWidth(0.25)
        for k in -2...2 { ctx.move(to: CGPoint(x: x + 0.5, y: 0)); ctx.addLine(to: CGPoint(x: x - len * 0.9, y: CGFloat(k) * h * 0.4 + wig * 0.8)) }
        ctx.strokePath()
    }

    private func finDorsal(_ ctx: CGContext, _ c: CGColor, x0: CGFloat, x1: CGFloat, y: CGFloat, hgt: CGFloat, sway: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0, y: y)); p.addQuadCurve(to: CGPoint(x: (x0 + x1) / 2 - 0.5, y: y + hgt), control: CGPoint(x: x0, y: y + hgt * 0.9))
        p.addQuadCurve(to: CGPoint(x: x1 + sway, y: y + hgt * 0.5), control: CGPoint(x: (x0 + x1) / 2, y: y + hgt * 1.05)); p.addLine(to: CGPoint(x: x1, y: y - 0.4)); p.closeSubpath()
        ctx.setFillColor(c); ctx.addPath(p); ctx.fillPath()
    }

    private func finPectoral(_ ctx: CGContext, _ c: CGColor, x: CGFloat, y: CGFloat, len: CGFloat, flap: CGFloat) {
        ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: flap)
        ctx.setFillColor(c); ctx.move(to: .zero); ctx.addQuadCurve(to: CGPoint(x: -len, y: -len * 0.45), control: CGPoint(x: -len * 0.4, y: len * 0.3))
        ctx.addQuadCurve(to: .zero, control: CGPoint(x: -len * 0.4, y: -len * 0.5)); ctx.fillPath(); ctx.restoreGState()
    }

    private func fishEye(_ ctx: CGContext, x: CGFloat, y: CGFloat, r: CGFloat = 1.3, iris: CGColor = rgb(0.95, 0.75, 0.2)) {
        ctx.setFillColor(rgb(0.05, 0.05, 0.08)); ctx.fillEllipse(in: CGRect(x: x - r - 0.2, y: y - r - 0.2, width: r * 2 + 0.4, height: r * 2 + 0.4))
        ctx.setFillColor(iris); ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        ctx.setFillColor(rgb(0.02, 0.02, 0.05)); ctx.fillEllipse(in: CGRect(x: x - r * 0.55, y: y - r * 0.55, width: r * 1.1, height: r * 1.1))
        ctx.setFillColor(rgb(1, 1, 1, 0.95)); ctx.fillEllipse(in: CGRect(x: x + r * 0.05, y: y + r * 0.15, width: r * 0.55, height: r * 0.55))
    }

    private func gillAndMouth(_ ctx: CGContext, gx: CGFloat, h: CGFloat, nose: CGFloat) {
        ctx.setStrokeColor(rgb(0, 0, 0, 0.3)); ctx.setLineWidth(0.4); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: gx, y: h * 0.6)); ctx.addQuadCurve(to: CGPoint(x: gx, y: -h * 0.6), control: CGPoint(x: gx - 1.3, y: 0)); ctx.strokePath()
        ctx.setStrokeColor(rgb(0, 0, 0, 0.5)); ctx.move(to: CGPoint(x: nose, y: -0.6)); ctx.addLine(to: CGPoint(x: nose - 1.2, y: -0.9)); ctx.strokePath()
    }

    private func scaleHint(_ ctx: CGContext, x0: CGFloat, x1: CGFloat, h: CGFloat) {
        ctx.setStrokeColor(rgb(0, 0, 0, 0.11)); ctx.setLineWidth(0.3)
        var row = 0
        for y in stride(from: -h * 0.7, through: h * 0.7, by: 1.5) {
            for x in stride(from: x0 + (row % 2 == 0 ? 0 : 0.9), to: x1, by: 1.8) { ctx.addArc(center: CGPoint(x: x, y: y), radius: 0.9, startAngle: .pi * 0.6, endAngle: .pi * 1.4, clockwise: false) }
            row += 1
        }
        ctx.strokePath()
    }

    private func drawGenericFish(_ ctx: CGContext, hue: CGFloat, wig: CGFloat) {
        let c1 = hsb(hue, 0.8, 0.95), c2 = hsb(hue + 0.04, 0.65, 1), c3 = hsb(hue + 0.1, 0.25, 1)
        fishTail(ctx, hsb(hue + 0.03, 0.85, 0.9, 0.95), x: -6, len: 5.5, h: 4, wig: wig)
        finDorsal(ctx, hsb(hue + 0.03, 0.85, 0.85, 0.95), x0: -4, x1: 2.5, y: 3.5, hgt: 2.6, sway: wig * 0.3)
        let body = fishBody(nose: 7, tailX: -6.2, top: 3.9, bot: 3.6, peak: 0.5)
        paintBody(ctx, body, top: c1, mid: c2, belly: c3, h: 4, outline: rgb(0, 0, 0, 0.3)) { self.scaleHint(ctx, x0: -5, x1: 3.5, h: 3.4) }
        finPectoral(ctx, hsb(hue + 0.03, 0.7, 1, 0.9), x: 1.2, y: -1, len: 3, flap: sin(t * 8) * 0.3)
        gillAndMouth(ctx, gx: 2.8, h: 3, nose: 7)
        fishEye(ctx, x: 4.4, y: 0.9, r: 1.2)
    }

    /// Ikan badut (spesies umum: oranye bergaris putih).
    private func drawClownfish(_ ctx: CGContext, _ wig: CGFloat) {
        let orange = rgb(1, 0.5, 0.1)
        fishTail(ctx, orange, x: -5.5, len: 4.8, h: 3.6, wig: wig)
        for (x0, x1) in [(-4.0, 1.0), (-1.5, 3.0)] as [(CGFloat, CGFloat)] {
            finDorsal(ctx, orange, x0: x0, x1: x1, y: 3.5, hgt: 2.4, sway: wig * 0.25)
            ctx.setStrokeColor(rgb(0.08, 0.05, 0.04)); ctx.setLineWidth(0.4)
            ctx.move(to: CGPoint(x: x0, y: 3.6)); ctx.addQuadCurve(to: CGPoint(x: x1, y: 4.6), control: CGPoint(x: (x0 + x1) / 2, y: 6.6)); ctx.strokePath()
        }
        let body = fishBody(nose: 7, tailX: -5.8, top: 3.9, bot: 3.8, peak: 0.8)
        paintBody(ctx, body, top: rgb(1, 0.5, 0.08), mid: rgb(1, 0.6, 0.15), belly: rgb(1, 0.78, 0.4), h: 4, outline: rgb(0.1, 0.05, 0.02, 0.5)) {
            for (bx, w) in [(3.4, 2.0), (-1.4, 2.4), (-5.2, 1.4)] as [(CGFloat, CGFloat)] {
                ctx.setFillColor(rgb(0.07, 0.05, 0.05)); ctx.fill(CGRect(x: bx - w / 2 - 0.45, y: -5, width: w + 0.9, height: 10))
                ctx.setFillColor(rgb(0.98, 0.98, 0.96)); ctx.fill(CGRect(x: bx - w / 2, y: -5, width: w, height: 10))
            }
        }
        finPectoral(ctx, rgb(1, 0.55, 0.12), x: 2, y: -1, len: 2.8, flap: sin(t * 9) * 0.35)
        ctx.setFillColor(orange); ctx.move(to: CGPoint(x: -0.5, y: -3.5)); ctx.addQuadCurve(to: CGPoint(x: 1.6, y: -5.4), control: CGPoint(x: 0.4, y: -4.8)); ctx.addLine(to: CGPoint(x: 2.2, y: -3.4)); ctx.fillPath()
        fishEye(ctx, x: 4.7, y: 1, r: 1.1, iris: rgb(0.9, 0.7, 0.2))
        ctx.setStrokeColor(rgb(0, 0, 0, 0.5)); ctx.setLineWidth(0.4); ctx.move(to: CGPoint(x: 6.9, y: -0.8)); ctx.addLine(to: CGPoint(x: 5.9, y: -1)); ctx.strokePath()
    }

    /// Ikan blue tang (spesies umum: biru dengan ekor kuning).
    private func drawBlueTang(_ ctx: CGContext, _ wig: CGFloat) {
        let yellow = rgb(1, 0.85, 0.12)
        fishTail(ctx, yellow, x: -5, len: 5, h: 4.2, wig: wig)
        finDorsal(ctx, rgb(0.1, 0.3, 0.85), x0: -4.5, x1: 3, y: 4.2, hgt: 2.4, sway: wig * 0.3)
        ctx.setStrokeColor(rgb(0.9, 0.8, 0.2)); ctx.setLineWidth(0.4); ctx.move(to: CGPoint(x: -4.5, y: 4.3)); ctx.addLine(to: CGPoint(x: 3, y: 4.3)); ctx.strokePath()
        let body = fishBody(nose: 6.8, tailX: -5.4, top: 4.7, bot: 4.4, peak: -0.2)
        paintBody(ctx, body, top: rgb(0.1, 0.3, 0.9), mid: rgb(0.2, 0.55, 1), belly: rgb(0.45, 0.75, 1), h: 4.7, outline: rgb(0.02, 0.1, 0.4, 0.6)) {
            ctx.setStrokeColor(rgb(0.03, 0.05, 0.22)); ctx.setLineWidth(1.5); ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: -4.5, y: 1.2)); ctx.addCurve(to: CGPoint(x: 2.2, y: -1.2), control1: CGPoint(x: -2, y: 4.2), control2: CGPoint(x: 1.5, y: 3.4))
            ctx.addQuadCurve(to: CGPoint(x: 0, y: -3.4), control: CGPoint(x: 3.4, y: -3)); ctx.strokePath()
            ctx.setFillColor(rgb(0.03, 0.05, 0.22)); ctx.fillEllipse(in: CGRect(x: 4.4, y: 0.2, width: 3, height: 3))
        }
        finPectoral(ctx, yellow, x: 1.8, y: -1.4, len: 3.2, flap: sin(t * 8) * 0.3)
        fishEye(ctx, x: 4.6, y: 1.3, r: 1, iris: rgb(0.9, 0.8, 0.3))
    }

    private func drawAngelfish(_ ctx: CGContext, _ wig: CGFloat) {
        let fin = rgb(1, 0.85, 0.45, 0.85)
        fishTail(ctx, fin, x: -4, len: 4.2, h: 3, wig: wig)
        ctx.setFillColor(fin)
        ctx.move(to: CGPoint(x: 0, y: 3.6)); ctx.addQuadCurve(to: CGPoint(x: -7.5, y: 11), control: CGPoint(x: -1.8, y: 9.5)); ctx.addQuadCurve(to: CGPoint(x: -3.6, y: 2.4), control: CGPoint(x: -4, y: 6)); ctx.fillPath()
        ctx.move(to: CGPoint(x: 0, y: -3.6)); ctx.addQuadCurve(to: CGPoint(x: -7.5, y: -11), control: CGPoint(x: -1.8, y: -9.5)); ctx.addQuadCurve(to: CGPoint(x: -3.6, y: -2.4), control: CGPoint(x: -4, y: -6)); ctx.fillPath()
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 7, y: -0.2)); body.addCurve(to: CGPoint(x: 0, y: 6.6), control1: CGPoint(x: 6.6, y: 3.6), control2: CGPoint(x: 3.8, y: 6.4))
        body.addCurve(to: CGPoint(x: -4.6, y: 0.8), control1: CGPoint(x: -3, y: 6.6), control2: CGPoint(x: -4.6, y: 3.6)); body.addLine(to: CGPoint(x: -4.6, y: -0.8))
        body.addCurve(to: CGPoint(x: 0, y: -6.6), control1: CGPoint(x: -4.6, y: -3.6), control2: CGPoint(x: -3, y: -6.6)); body.addCurve(to: CGPoint(x: 7, y: -0.2), control1: CGPoint(x: 3.8, y: -6.4), control2: CGPoint(x: 6.6, y: -3.6)); body.closeSubpath()
        paintBody(ctx, body, top: rgb(0.95, 0.85, 0.5), mid: rgb(0.98, 0.92, 0.7), belly: rgb(1, 0.97, 0.88), h: 6.6, outline: rgb(0.35, 0.25, 0.1, 0.5)) {
            ctx.setFillColor(rgb(0.1, 0.09, 0.1, 0.85))
            for (bx, w) in [(-2.4, 1.2), (0.4, 1.0), (3.2, 0.9)] as [(CGFloat, CGFloat)] { ctx.fill(CGRect(x: bx - w / 2, y: -8, width: w, height: 16)) }
            self.scaleHint(ctx, x0: -3, x1: 5, h: 5)
        }
        fishEye(ctx, x: 4.6, y: 1, r: 1, iris: rgb(0.85, 0.2, 0.15))
        gillAndMouth(ctx, gx: 3, h: 3.6, nose: 7)
    }

    private func drawPufferfish(_ ctx: CGContext, _ wig: CGFloat) {
        fishTail(ctx, rgb(0.88, 0.68, 0.25), x: -4.2, len: 3.8, h: 2.6, wig: wig)
        ctx.setStrokeColor(rgb(0.62, 0.45, 0.15)); ctx.setLineWidth(0.5); ctx.setLineCap(.round)
        for k in 0..<14 { let a = CGFloat(k) / 14 * 2 * .pi; ctx.move(to: CGPoint(x: cos(a) * 4.8, y: sin(a) * 4.8)); ctx.addLine(to: CGPoint(x: cos(a) * 6.1, y: sin(a) * 6.1)) }
        ctx.strokePath()
        let body = CGPath(ellipseIn: CGRect(x: -5.2, y: -5.2, width: 10.4, height: 10.4), transform: nil)
        paintBody(ctx, body, top: rgb(0.72, 0.58, 0.25), mid: rgb(0.92, 0.78, 0.38), belly: rgb(1, 0.96, 0.8), h: 5.2, outline: rgb(0.4, 0.3, 0.1, 0.6)) {
            ctx.setFillColor(rgb(0.35, 0.25, 0.1, 0.55))
            for (px, py) in [(-3.0, 2.6), (-0.8, 3.6), (1.6, 3.0), (-3.6, 0.2), (-1.6, 1.2), (0.6, 1.6), (-2.4, -1.4)] as [(CGFloat, CGFloat)] { ctx.fillEllipse(in: CGRect(x: px - 0.5, y: py - 0.5, width: 1, height: 1)) }
        }
        finPectoral(ctx, rgb(0.95, 0.85, 0.5, 0.9), x: 0.8, y: -1, len: 3, flap: sin(t * 12) * 0.5)
        fishEye(ctx, x: 2.4, y: 1.4, r: 1.5, iris: rgb(0.3, 0.7, 0.4))
        ctx.setFillColor(rgb(0.85, 0.5, 0.4)); ctx.fillEllipse(in: CGRect(x: 4.3, y: -1.5, width: 1.6, height: 1.1))
    }

    private func drawSeahorse(_ ctx: CGContext, _ ph: CGFloat) {
        let sway = sin(t * 2 + ph) * 0.7
        let col = rgb(1, 0.7, 0.15), dark = rgb(0.85, 0.45, 0.1)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        // ekor melingkar
        ctx.setStrokeColor(col); ctx.setLineWidth(2.1)
        ctx.move(to: CGPoint(x: 0, y: 3)); ctx.addCurve(to: CGPoint(x: -1.5, y: -5), control1: CGPoint(x: 2.2, y: -1), control2: CGPoint(x: 0.5, y: -4 + sway))
        ctx.addCurve(to: CGPoint(x: -3.4, y: -4.4), control1: CGPoint(x: -3, y: -6.6), control2: CGPoint(x: -4.8, y: -6)); ctx.strokePath()
        // badan
        ctx.setLineWidth(4.2); ctx.move(to: CGPoint(x: 1.2, y: 6)); ctx.addQuadCurve(to: CGPoint(x: 0, y: 1), control: CGPoint(x: -1.2, y: 3.5)); ctx.strokePath()
        // kepala & moncong
        ctx.setFillColor(col); ctx.fillEllipse(in: CGRect(x: -0.2, y: 5.4, width: 5, height: 4))
        ctx.setStrokeColor(col); ctx.setLineWidth(1.5); ctx.move(to: CGPoint(x: 3.8, y: 7.2)); ctx.addLine(to: CGPoint(x: 7.4, y: 6.6)); ctx.strokePath()
        // sirip punggung & mahkota
        ctx.setFillColor(dark); ctx.move(to: CGPoint(x: -1, y: 4.6)); ctx.addLine(to: CGPoint(x: -4.2, y: 3.4 + sway * 0.6)); ctx.addLine(to: CGPoint(x: -1, y: 1.4)); ctx.fillPath()
        ctx.move(to: CGPoint(x: 0.5, y: 9)); ctx.addLine(to: CGPoint(x: 1.6, y: 11)); ctx.addLine(to: CGPoint(x: 2.6, y: 9)); ctx.fillPath()
        fishEye(ctx, x: 2.8, y: 7.7, r: 0.9)
    }

    private func drawJellyfish(_ ctx: CGContext, _ ph: CGFloat, _ hue: CGFloat) {
        let pulse = sin(t * 2.4 + ph)
        let w = 6.2 + pulse * 0.9, h = 4.4 - pulse * 0.8
        // tentakel
        ctx.setLineCap(.round); ctx.setLineWidth(0.8)
        for k in -2...2 {
            let bx = CGFloat(k) * 2.2
            ctx.setStrokeColor(hsb(hue, 0.35, 1, 0.55))
            ctx.move(to: CGPoint(x: bx, y: 0))
            for j in 1...4 { let f = CGFloat(j) / 4; ctx.addLine(to: CGPoint(x: bx + sin(t * 3 + ph + f * 4 + CGFloat(k)) * 1.4 * f, y: -f * (7 + abs(CGFloat(k)) * 0.8) + pulse)) }
            ctx.strokePath()
        }
        // kubah
        let dome = CGMutablePath()
        dome.move(to: CGPoint(x: -w, y: 0)); dome.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: 0, y: h * 2.1))
        dome.addQuadCurve(to: CGPoint(x: -w, y: 0), control: CGPoint(x: 0, y: -1.8))
        ctx.setFillColor(hsb(hue, 0.5, 1, 0.7)); ctx.addPath(dome); ctx.fillPath()
        ctx.setFillColor(rgb(1, 1, 1, 0.35)); ctx.fillEllipse(in: CGRect(x: -w * 0.45, y: h * 0.7, width: w * 0.6, height: 1.2))
    }

    private func drawCrab(_ ctx: CGContext, _ ph: CGFloat, _ fast: Bool) {
        let step = sin(t * (fast ? 22 : 9) + ph), red = rgb(0.92, 0.28, 0.2)
        ctx.setStrokeColor(rgb(0.8, 0.22, 0.16)); ctx.setLineWidth(0.8); ctx.setLineCap(.round)
        for k in 0..<3 {   // 3 kaki tiap sisi
            let lx = -3.2 + CGFloat(k) * 2.8, sw = (k % 2 == 0 ? step : -step) * 0.9
            ctx.move(to: CGPoint(x: lx, y: 0.5)); ctx.addLine(to: CGPoint(x: lx - 2.6, y: -1.2 + sw)); ctx.addLine(to: CGPoint(x: lx - 3.3, y: -3.2))
            ctx.move(to: CGPoint(x: lx, y: 0.5)); ctx.addLine(to: CGPoint(x: lx + 2.6, y: -1.2 - sw)); ctx.addLine(to: CGPoint(x: lx + 3.3, y: -3.2))
        }
        ctx.strokePath()
        ctx.setFillColor(red); ctx.fillEllipse(in: CGRect(x: -5, y: -1.6, width: 10, height: 6))
        for sx: CGFloat in [-1, 1] {   // capit
            let cl = sin(t * 3 + ph) * 0.4
            ctx.setStrokeColor(red); ctx.setLineWidth(1.1)
            ctx.move(to: CGPoint(x: sx * 4, y: 2.2)); ctx.addLine(to: CGPoint(x: sx * 6.4, y: 5.4)); ctx.strokePath()
            ctx.setFillColor(red); ctx.fillEllipse(in: CGRect(x: sx * 6.6 - 1.7, y: 5.2 + cl, width: 3.4, height: 3))
            ctx.setFillColor(rgb(0.03, 0.03, 0.08)); ctx.fillEllipse(in: CGRect(x: sx * 6.6 - 0.35, y: 6.4 + cl, width: 0.7, height: 1.6))
        }
        for ex: CGFloat in [-1.6, 1.6] {   // mata di tangkai
            ctx.setStrokeColor(red); ctx.setLineWidth(0.6); ctx.move(to: CGPoint(x: ex, y: 3.8)); ctx.addLine(to: CGPoint(x: ex, y: 5.3)); ctx.strokePath()
            ctx.setFillColor(rgb(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: ex - 0.9, y: 5, width: 1.8, height: 1.8))
            ctx.setFillColor(rgb(0, 0, 0)); ctx.fillEllipse(in: CGRect(x: ex - 0.4, y: 5.3, width: 0.9, height: 0.9))
        }
    }

    // MARK: Easter egg akuarium: iring-iringan tokoh orisinal dikejar ikan lentera galak

    private var paradeSpeed: CGFloat { (W + 420) / 10.5 }

    private func paradeSprites(_ c: CGFloat) -> [Spr] {
        let mid = H / 2, sp = paradeSpeed
        var out: [Spr] = []
        let ids = ["PBLOB", "POCTO", "PTURTLE"]
        for (i, id) in ids.enumerated() {
            let x = W + 40 + CGFloat(i) * 56 - sp * c
            out.append(Spr(e: id, x: x, y: mid + sin(c * 8 + CGFloat(i) * 1.7) * 3, size: 25, flip: true, rot: sin(c * 8 + CGFloat(i)) * 0.07))
        }
        let ax = W + 40 + 200 - sp * c
        out.append(Spr(e: "PANGLER", x: ax, y: mid + sin(c * 5) * 2, size: 40, flip: true, p: 0.5 + 0.5 * sin(c * 7)))
        if c > 1.0 && c < 7.5 { out.append(Spr(e: "BURST|TUNGGU!", x: ax - 6, y: H - 6, size: 26, p: 0.75 + 0.2 * sin(c * 10))) }
        return out
    }

    /// Bulat biru-oranye, panik, menoleh ke belakang.
    private func drawParadeBlob(_ ctx: CGContext) {
        let fl = sin(t * 20) * 0.45
        ctx.saveGState(); ctx.translateBy(x: -11, y: 0); ctx.rotate(by: fl)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: -8, y: 6)); ctx.addLine(to: CGPoint(x: -8, y: -6)); ctx.closePath()
        ctx.setFillColor(rgb(0.95, 0.6, 0.3)); ctx.fillPath(); ctx.restoreGState()
        let body = CGRect(x: -12, y: -11, width: 24, height: 22)
        ctx.setFillColor(rgb(0.25, 0.68, 0.82)); ctx.fillEllipse(in: body)
        ctx.saveGState(); ctx.addEllipse(in: body); ctx.clip()
        ctx.setFillColor(rgb(1, 0.8, 0.5)); ctx.fillEllipse(in: CGRect(x: -9, y: -14, width: 22, height: 13))
        ctx.restoreGState()
        ctx.setFillColor(rgb(0.12, 0.45, 0.62))
        for (px, py) in [(-6.0, 5.0), (-1.0, 7.5), (4.0, 5.5)] as [(CGFloat, CGFloat)] { ctx.fillEllipse(in: CGRect(x: px - 1.6, y: py - 1.6, width: 3.2, height: 3.2)) }
        ctx.setFillColor(rgb(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: 0, y: 0.5, width: 9, height: 9)); ctx.fillEllipse(in: CGRect(x: 6, y: -0.5, width: 7.5, height: 7.5))
        ctx.setFillColor(rgb(0.05, 0.05, 0.1)); ctx.fillEllipse(in: CGRect(x: 0.8, y: 3, width: 3.4, height: 3.4)); ctx.fillEllipse(in: CGRect(x: 6.8, y: 1.8, width: 3, height: 3))
        ctx.setFillColor(rgb(0.15, 0.05, 0.1)); ctx.fillEllipse(in: CGRect(x: 8, y: -7, width: 4, height: 4.6))
        ctx.setFillColor(rgb(0.6, 0.85, 1, 0.9)); ctx.fillEllipse(in: CGRect(x: -2, y: 9.5 + sin(t * 12) * 0.8, width: 2.6, height: 3.4))
    }

    /// Gurita oranye berkacamata bulat, gugup.
    private func drawParadeOcto(_ ctx: CGContext) {
        ctx.setLineCap(.round); ctx.setLineWidth(2.6); ctx.setStrokeColor(rgb(0.92, 0.5, 0.2))
        for k in 0..<4 {
            let bx = -7 + CGFloat(k) * 4.6
            ctx.move(to: CGPoint(x: bx, y: -3))
            ctx.addCurve(to: CGPoint(x: bx - 5 - CGFloat(k % 2) * 2, y: -12), control1: CGPoint(x: bx + sin(t * 14 + CGFloat(k)) * 3, y: -6), control2: CGPoint(x: bx - 3 + cos(t * 14 + CGFloat(k)) * 3, y: -9))
            ctx.strokePath()
        }
        let head = CGRect(x: -9, y: -5, width: 20, height: 22)
        ctx.setFillColor(rgb(0.98, 0.58, 0.25)); ctx.fillEllipse(in: head)
        ctx.setFillColor(rgb(1, 0.78, 0.5, 0.6)); ctx.fillEllipse(in: CGRect(x: -5, y: 9, width: 7, height: 4))
        // kacamata bulat
        ctx.setFillColor(rgb(1, 1, 1)); ctx.setStrokeColor(rgb(0.25, 0.15, 0.1)); ctx.setLineWidth(1.1)
        for gx: CGFloat in [-1.5, 6.6] { let r = CGRect(x: gx - 3.8, y: 3.6, width: 7.6, height: 7.6); ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r) }
        ctx.move(to: CGPoint(x: 2.2, y: 7.4)); ctx.addLine(to: CGPoint(x: 2.9, y: 7.4)); ctx.strokePath()
        ctx.setFillColor(rgb(0.05, 0.05, 0.1)); ctx.fillEllipse(in: CGRect(x: -3.4, y: 6.2, width: 2.4, height: 2.6)); ctx.fillEllipse(in: CGRect(x: 4.8, y: 6.2, width: 2.4, height: 2.6))
        ctx.setStrokeColor(rgb(0.4, 0.15, 0.1)); ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: -1.5, y: 1.2)); ctx.addQuadCurve(to: CGPoint(x: 5.5, y: 1.2), control: CGPoint(x: 2, y: 3.4)); ctx.strokePath()
    }

    /// Kura-kura hijau berlari dengan sirip.
    private func drawParadeTurtle(_ ctx: CGContext) {
        let sw = sin(t * 16)
        ctx.setFillColor(rgb(0.45, 0.72, 0.4))
        for (fx, ph) in [(-6.0, 0.0), (5.0, .pi)] as [(CGFloat, CGFloat)] {
            ctx.saveGState(); ctx.translateBy(x: fx, y: -6); ctx.rotate(by: sin(t * 16 + ph) * 0.7)
            ctx.fillEllipse(in: CGRect(x: -2.2, y: -6, width: 4.4, height: 7)); ctx.restoreGState()
        }
        ctx.move(to: CGPoint(x: -12, y: 0)); ctx.addLine(to: CGPoint(x: -16, y: 1 + sw)); ctx.addLine(to: CGPoint(x: -12, y: -2)); ctx.fillPath()
        ctx.setFillColor(rgb(0.5, 0.78, 0.42)); ctx.fillEllipse(in: CGRect(x: 8, y: -4, width: 10, height: 9))
        let shell = CGRect(x: -12, y: -5, width: 22, height: 17)
        ctx.setFillColor(rgb(0.25, 0.55, 0.35)); ctx.fillEllipse(in: shell)
        ctx.saveGState(); ctx.addEllipse(in: shell); ctx.clip()
        ctx.setStrokeColor(rgb(0.14, 0.38, 0.24)); ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: -12, y: 3)); ctx.addLine(to: CGPoint(x: 10, y: 3)); ctx.move(to: CGPoint(x: -1, y: -5)); ctx.addLine(to: CGPoint(x: -1, y: 12))
        ctx.move(to: CGPoint(x: -6, y: -5)); ctx.addLine(to: CGPoint(x: -8, y: 12)); ctx.move(to: CGPoint(x: 4, y: -5)); ctx.addLine(to: CGPoint(x: 6, y: 12)); ctx.strokePath()
        ctx.restoreGState()
        ctx.setFillColor(rgb(1, 1, 1)); ctx.fillEllipse(in: CGRect(x: 12, y: 1.2, width: 4.6, height: 4.6))
        ctx.setFillColor(rgb(0.05, 0.05, 0.1)); ctx.fillEllipse(in: CGRect(x: 12.2, y: 2.6, width: 2, height: 2))
        ctx.setFillColor(rgb(0.15, 0.05, 0.1)); ctx.fillEllipse(in: CGRect(x: 14.6, y: -2, width: 2.6, height: 2.4))
        ctx.setFillColor(rgb(0.6, 0.85, 1, 0.9)); ctx.fillEllipse(in: CGRect(x: 6, y: 9 + sin(t * 12) * 0.7, width: 2.4, height: 3.2))
    }

    /// Ikan lentera besar yang galak dengan lampu menyala di dahi.
    private func drawParadeAngler(_ ctx: CGContext, mouth m: CGFloat) {
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 15, y: 0)); body.addCurve(to: CGPoint(x: -2, y: 12), control1: CGPoint(x: 15, y: 7), control2: CGPoint(x: 8, y: 12))
        body.addCurve(to: CGPoint(x: -17, y: 2), control1: CGPoint(x: -11, y: 12), control2: CGPoint(x: -17, y: 8)); body.addLine(to: CGPoint(x: -17, y: -2))
        body.addCurve(to: CGPoint(x: -2, y: -11), control1: CGPoint(x: -17, y: -8), control2: CGPoint(x: -11, y: -11)); body.addCurve(to: CGPoint(x: 15, y: 0), control1: CGPoint(x: 8, y: -11), control2: CGPoint(x: 15, y: -7))
        body.closeSubpath()
        ctx.saveGState(); ctx.translateBy(x: -17, y: 0); ctx.rotate(by: sin(t * 8) * 0.25)
        ctx.move(to: CGPoint(x: 1, y: 0)); ctx.addLine(to: CGPoint(x: -9, y: 8)); ctx.addLine(to: CGPoint(x: -7, y: 0)); ctx.addLine(to: CGPoint(x: -9, y: -8)); ctx.closePath()
        ctx.setFillColor(rgb(0.42, 0.12, 0.3)); ctx.fillPath(); ctx.restoreGState()
        ctx.setFillColor(rgb(0.52, 0.15, 0.35)); ctx.addPath(body); ctx.fillPath()
        ctx.setFillColor(rgb(0.72, 0.3, 0.45, 0.6)); ctx.fillEllipse(in: CGRect(x: -8, y: -9, width: 16, height: 6))
        // rahang bawah terbuka + gigi
        let open = 2 + m * 5
        ctx.saveGState(); ctx.translateBy(x: 14, y: -4); ctx.rotate(by: -open * 0.05)
        ctx.setFillColor(rgb(0.15, 0.03, 0.08)); ctx.fill(CGRect(x: -17, y: -open, width: 19, height: open + 4))
        ctx.setFillColor(rgb(1, 1, 1))
        for k in 0..<6 { let gx = -15 + CGFloat(k) * 3; ctx.move(to: CGPoint(x: gx, y: 3.4)); ctx.addLine(to: CGPoint(x: gx + 1.3, y: -0.8)); ctx.addLine(to: CGPoint(x: gx + 2.6, y: 3.4)); ctx.fillPath() }
        for k in 0..<5 { let gx = -14 + CGFloat(k) * 3.2; ctx.move(to: CGPoint(x: gx, y: -open)); ctx.addLine(to: CGPoint(x: gx + 1.4, y: -open + 3.4)); ctx.addLine(to: CGPoint(x: gx + 2.8, y: -open)); ctx.fillPath() }
        ctx.restoreGState()
        // lampu di dahi
        let bob = sin(t * 6) * 1.2
        ctx.setStrokeColor(rgb(0.3, 0.08, 0.2)); ctx.setLineWidth(1.1); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 4, y: 11)); ctx.addQuadCurve(to: CGPoint(x: 14, y: 15 + bob), control: CGPoint(x: 9, y: 19)); ctx.strokePath()
        for (r, a) in [(6.0, 0.18), (4.2, 0.3), (2.6, 0.9)] as [(CGFloat, CGFloat)] {
            ctx.setFillColor(rgb(1, 0.95, 0.4, a)); ctx.fillEllipse(in: CGRect(x: 14 - r, y: 15 + bob - r, width: r * 2, height: r * 2))
        }
        // mata marah
        ctx.setFillColor(rgb(1, 0.95, 0.8)); ctx.fillEllipse(in: CGRect(x: 4, y: 2, width: 8, height: 7))
        ctx.setFillColor(rgb(0.8, 0.05, 0.05)); ctx.fillEllipse(in: CGRect(x: 7, y: 3.6, width: 3.6, height: 3.6))
        ctx.setStrokeColor(rgb(0.1, 0.02, 0.05)); ctx.setLineWidth(1.5); ctx.move(to: CGPoint(x: 2.6, y: 10.6)); ctx.addLine(to: CGPoint(x: 11.6, y: 7.6)); ctx.strokePath()
    }

    // MARK: Latar akuarium (digambar sekali, di-cache sebagai gambar)

    private func renderAquaBG() -> CGImage? {
        let scale: CGFloat = 2
        guard W > 50, H > 10, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        c.drawLinearGradient(cachedGradient([rgb(0.02, 0.15, 0.38), rgb(0.12, 0.5, 0.8)], [0, 1]), start: .zero, end: CGPoint(x: 0, y: H), options: [])
        c.setFillColor(rgb(0.78, 0.68, 0.46)); c.fill(CGRect(x: 0, y: 0, width: W, height: 2.5))
        c.setFillColor(rgb(0.7, 0.6, 0.4))
        for dx in stride(from: CGFloat(10), to: W, by: 37) { c.fillEllipse(in: CGRect(x: dx, y: 1.6, width: 18, height: 2)) }
        var x: CGFloat = rnd(6, 24), lastK = -1
        while x < W {
            var k = Int.random(in: 0..<8); if k == lastK { k = (k + 1) % 8 }; lastK = k
            switch k {
            case 0: aquaBranchCoral(c, x, hue: rnd(0.93, 1.0), s: rnd(0.85, 1.2))
            case 1: aquaBrainCoral(c, x)
            case 2: aquaSeaFan(c, x)
            case 3: aquaTubeSponge(c, x)
            case 4: aquaAnemone(c, x)
            case 5: aquaRock(c, x)
            case 6: aquaStarfish(c, x)
            default: aquaBranchCoral(c, x, hue: rnd(0.72, 0.8), s: rnd(0.8, 1.1))
            }
            x += rnd(30, 70)
        }
        return c.makeImage()
    }

    private func aquaBranchCoral(_ c: CGContext, _ x: CGFloat, hue: CGFloat, s: CGFloat) {
        c.setLineCap(.round); c.setStrokeColor(hsb(hue, 0.65, 0.95)); c.setLineWidth(2 * s)
        for k in -2...2 {
            let dx = CGFloat(k) * 4 * s, h = (11 - abs(CGFloat(k)) * 2) * s
            c.move(to: CGPoint(x: x, y: 2)); c.addQuadCurve(to: CGPoint(x: x + dx * 1.4, y: 2 + h), control: CGPoint(x: x + dx * 0.3, y: 2 + h * 0.5)); c.strokePath()
            c.setFillColor(hsb(hue, 0.4, 1)); c.fillEllipse(in: CGRect(x: x + dx * 1.4 - 1.4 * s, y: 2 + h - 1.4 * s, width: 2.8 * s, height: 2.8 * s))
        }
    }

    private func aquaBrainCoral(_ c: CGContext, _ x: CGFloat) {
        let r = CGRect(x: x - 9, y: 1.2, width: 18, height: 15)
        c.saveGState(); c.addEllipse(in: r); c.clip()
        c.setFillColor(rgb(0.93, 0.62, 0.42)); c.fill(r)
        c.setStrokeColor(rgb(0.72, 0.4, 0.28)); c.setLineWidth(0.7)
        for k in 0..<4 { c.addArc(center: CGPoint(x: x, y: 2), radius: 3 + CGFloat(k) * 2.4, startAngle: 0, endAngle: .pi, clockwise: false); c.strokePath() }
        c.restoreGState()
    }

    private func aquaSeaFan(_ c: CGContext, _ x: CGFloat) {
        c.setLineCap(.round); c.setStrokeColor(rgb(0.72, 0.38, 0.78, 0.9)); c.setLineWidth(0.7)
        c.move(to: CGPoint(x: x, y: 1.5)); c.addLine(to: CGPoint(x: x, y: 4)); c.strokePath()
        for i in 0..<9 {
            let a = CGFloat.pi * (0.2 + 0.6 * CGFloat(i) / 8)
            c.move(to: CGPoint(x: x, y: 4)); c.addLine(to: CGPoint(x: x + cos(a) * 12, y: 4 + sin(a) * 12)); c.strokePath()
        }
        for r: CGFloat in [5, 8, 11] { c.addArc(center: CGPoint(x: x, y: 4), radius: r, startAngle: .pi * 0.2, endAngle: .pi * 0.8, clockwise: false); c.strokePath() }
    }

    private func aquaTubeSponge(_ c: CGContext, _ x: CGFloat) {
        for (dx, h) in [(-3.6, 9.0), (0.0, 13.0), (3.6, 7.5)] as [(CGFloat, CGFloat)] {
            c.setFillColor(rgb(0.98, 0.78, 0.2)); c.addPath(CGPath(roundedRect: CGRect(x: x + dx - 1.6, y: 1.5, width: 3.2, height: h), cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)); c.fillPath()
            c.setFillColor(rgb(0.75, 0.5, 0.1)); c.fillEllipse(in: CGRect(x: x + dx - 1.2, y: 1.5 + h - 1.1, width: 2.4, height: 1.3))
        }
    }

    private func aquaAnemone(_ c: CGContext, _ x: CGFloat) {
        c.setFillColor(rgb(0.55, 0.3, 0.6)); c.fillEllipse(in: CGRect(x: x - 4, y: 1.6, width: 8, height: 4))
        c.setLineCap(.round); c.setLineWidth(1.1)
        for k in 0..<11 {
            let a = CGFloat.pi * (0.1 + 0.8 * CGFloat(k) / 10), ex = x + cos(a) * 8, ey = 3 + sin(a) * 9
            c.setStrokeColor(rgb(1, 0.55, 0.7)); c.move(to: CGPoint(x: x + cos(a) * 2.5, y: 3.5)); c.addQuadCurve(to: CGPoint(x: ex, y: ey), control: CGPoint(x: x + cos(a) * 5, y: 3 + sin(a) * 4)); c.strokePath()
            c.setFillColor(rgb(1, 0.85, 0.9)); c.fillEllipse(in: CGRect(x: ex - 0.9, y: ey - 0.9, width: 1.8, height: 1.8))
        }
    }

    private func aquaRock(_ c: CGContext, _ x: CGFloat) {
        let w = rnd(12, 20), h = rnd(6, 10)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x - w / 2, y: 1.5)); path.addLine(to: CGPoint(x: x - w * 0.38, y: 1.5 + h * 0.7)); path.addLine(to: CGPoint(x: x - w * 0.1, y: 1.5 + h))
        path.addLine(to: CGPoint(x: x + w * 0.25, y: 1.5 + h * 0.85)); path.addLine(to: CGPoint(x: x + w / 2, y: 1.5)); path.closeSubpath()
        c.setFillColor(rgb(0.36, 0.42, 0.48)); c.addPath(path); c.fillPath()
        c.setFillColor(rgb(0.5, 0.57, 0.62, 0.7)); c.fillEllipse(in: CGRect(x: x - w * 0.25, y: 1.5 + h * 0.55, width: w * 0.3, height: h * 0.2))
    }

    private func aquaStarfish(_ c: CGContext, _ x: CGFloat) {
        let cy: CGFloat = 4.2, path = CGMutablePath()
        for k in 0..<10 {
            let a = CGFloat.pi / 2 + CGFloat(k) * .pi / 5, r: CGFloat = k % 2 == 0 ? 5 : 2.2
            let pt = CGPoint(x: x + cos(a) * r, y: cy + sin(a) * r)
            if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        c.setFillColor(rgb(0.98, 0.5, 0.25)); c.addPath(path); c.fillPath()
        c.setFillColor(rgb(1, 0.85, 0.5)); for k in 0..<5 { let a = CGFloat.pi / 2 + CGFloat(k) * 2 * .pi / 5; c.fillEllipse(in: CGRect(x: x + cos(a) * 2.4 - 0.5, y: cy + sin(a) * 2.4 - 0.5, width: 1, height: 1)) }
    }

    private func drawNight(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.02, 0.02, 0.1), bottom: rgb(0.12, 0.06, 0.28))
        for s in stars {
            let a = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * s.hue + s.phase))
            ctx.setFillColor(rgb(1, 1, 0.92, a))
            ctx.fillEllipse(in: CGRect(x: s.x, y: s.y, width: s.size, height: s.size))
        }
        // bulan sabit
        let mc = CGPoint(x: W - 70, y: H * 0.58), r: CGFloat = 8.5
        for (rr, a) in [(17.0, 0.05), (13.0, 0.08), (10.5, 0.12)] as [(CGFloat, CGFloat)] {
            ctx.setFillColor(rgb(1, 0.95, 0.75, a))
            ctx.fillEllipse(in: CGRect(x: mc.x - rr, y: mc.y - rr, width: rr * 2, height: rr * 2))
        }
        let moon = CGRect(x: mc.x - r, y: mc.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: moon); ctx.clip()
        ctx.setFillColor(rgb(1, 0.96, 0.8)); ctx.fill(moon)
        ctx.setFillColor(rgb(0.055, 0.035, 0.17))
        ctx.fillEllipse(in: moon.offsetBy(dx: 4.5, dy: 2.5))
        ctx.restoreGState()
        // siluet kota
        ctx.setFillColor(rgb(0.03, 0.02, 0.07))
        for b in buildings { ctx.fill(CGRect(x: b.x, y: 0, width: b.size, height: b.y)) }
        for w in windows where sin(t * 0.15 + w.phase) > -0.2 {
            ctx.setFillColor(rgb(1, 0.85, 0.45, 0.85))
            ctx.fill(CGRect(x: w.x, y: w.y, width: 1, height: 1))
        }
    }

    private func waveY(_ x: CGFloat, band: Int) -> CGFloat {
        H / 2 + sin(x * 0.018 - t * 2.2) * 6 + sin(x * 0.007 + t * 0.9) * 3 + CGFloat(3 - band) * 3
    }

    private func drawRainbow(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.07, 0.04, 0.14), bottom: rgb(0.02, 0.02, 0.06))
        let hues: [CGFloat] = [0.0, 0.07, 0.14, 0.33, 0.55, 0.66, 0.78]
        ctx.setLineWidth(3.3); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for (b, h) in hues.enumerated() {
            ctx.setStrokeColor(hsb(h, 0.8, 1, 0.92))
            ctx.move(to: CGPoint(x: 0, y: waveY(0, band: b)))
            var x: CGFloat = 3
            while x <= W + 3 { ctx.addLine(to: CGPoint(x: x, y: waveY(x, band: b))); x += 3 }
            ctx.strokePath()
        }
    }

    private func drawFireflies(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.02, 0.04, 0.1), bottom: rgb(0.03, 0.1, 0.09))
        for s in stars.prefix(stars.count / 2) {
            ctx.setFillColor(rgb(1, 1, 1, 0.25 + 0.2 * sin(t * s.hue + s.phase)))
            ctx.fillEllipse(in: CGRect(x: s.x, y: s.y + 6, width: s.size * 0.8, height: s.size * 0.8))
        }
        for f in flies {
            let g = max(0, sin(t * 2.2 + f.phase)) * 0.85 + 0.15
            for (r, a) in [(6.0, 0.12), (3.0, 0.3), (1.2, 1.0)] as [(CGFloat, CGFloat)] {
                ctx.setFillColor(rgb(0.85, 1, 0.4, a * g))
                ctx.fillEllipse(in: CGRect(x: f.x - r, y: f.y - r, width: r * 2, height: r * 2))
            }
        }
        ctx.setFillColor(rgb(0.04, 0.2, 0.09))
        for b in blades {
            ctx.move(to: CGPoint(x: b.x - 1.6, y: 0)); ctx.addLine(to: CGPoint(x: b.x + 1.6, y: 0))
            ctx.addLine(to: CGPoint(x: b.x + sin(t * 1.2 + b.phase) * 2, y: b.size)); ctx.closePath(); ctx.fillPath()
        }
    }

    private var auroraBatch: [Int: ([CGRect], [CGRect])] = [:]
    private func drawAurora(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.01, 0.02, 0.07), bottom: rgb(0.03, 0.09, 0.16))
        for s in stars.prefix(stars.count / 2) {
            ctx.setFillColor(rgb(1, 1, 1, 0.3 + 0.3 * sin(t * s.hue + s.phase)))
            ctx.fillEllipse(in: CGRect(x: s.x, y: s.y, width: s.size * 0.8, height: s.size * 0.8))
        }
        // tirai aurora: kolom-kolom tipis dengan tinggi & terang yang bergelombang
        for (k, baseHue) in [(0, 0.36), (1, 0.78), (2, 0.47)] as [(Int, CGFloat)] {
            let kk = CGFloat(k)
            var x: CGFloat = 0
            while x < W {
                let base = H * 0.28 + sin(x * 0.009 + t * 0.5 + kk * 2) * 4 + sin(x * 0.031 - t * 1.1) * 2
                let h = 9 + 9 * (0.5 + 0.5 * sin(x * 0.017 + t * 0.7 + kk * 2.3))
                let inten = pow(0.5 + 0.5 * sin(x * 0.045 - t * 1.8 + kk * 1.7), 2) * (k == 2 ? 0.5 : 1)
                let hue = baseHue + 0.06 * sin(x * 0.004 + t * 0.25)
                if inten > 0.04 {
                    // hue & intensitas dikuantisasi halus -> kolom ber-warna sama digabung, jauh lebih sedikit panggilan gambar
                    let hq = Int((hue * 48).rounded()), iq = Int((inten * 20).rounded())
                    let key = hq * 100 + iq
                    auroraBatch[key, default: ([], [])].0.append(CGRect(x: x, y: base, width: 4.2, height: h * 0.4))
                    auroraBatch[key, default: ([], [])].1.append(CGRect(x: x, y: base + h * 0.4, width: 4.2, height: h * 0.6))
                }
                x += 4
            }
            for (key, rects) in auroraBatch {
                let hh = CGFloat(key / 100) / 48, ii = CGFloat(key % 100) / 20
                ctx.setFillColor(hsb(hh, 0.75, 1, 0.5 * ii)); ctx.fill(rects.0)
                ctx.setFillColor(hsb(hh, 0.75, 1, 0.18 * ii)); ctx.fill(rects.1)
            }
            auroraBatch.removeAll(keepingCapacity: true)
        }
        // pegunungan bersalju
        ctx.setFillColor(rgb(0.02, 0.03, 0.06))
        ctx.move(to: CGPoint(x: 0, y: 0))
        for (i, y) in ridge.enumerated() { ctx.addLine(to: CGPoint(x: CGFloat(i) * 4, y: y)) }
        ctx.addLine(to: CGPoint(x: W + 4, y: 0)); ctx.closePath(); ctx.fillPath()
        ctx.setStrokeColor(rgb(0.75, 0.85, 1, 0.35)); ctx.setLineWidth(0.7)
        for (i, y) in ridge.enumerated() {
            if i == 0 { ctx.move(to: CGPoint(x: 0, y: y)) } else { ctx.addLine(to: CGPoint(x: CGFloat(i) * 4, y: y)) }
        }
        ctx.strokePath()
    }

    private func drawSpace(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.0, 0.0, 0.03), bottom: rgb(0.04, 0.02, 0.1))
        // nebula
        for (cx, hue) in [(W * 0.35, 0.75), (W * 0.62, 0.55)] as [(CGFloat, CGFloat)] {
            for r in stride(from: CGFloat(40), to: 8, by: -8) {
                ctx.setFillColor(hsb(hue, 0.7, 0.7, 0.035))
                ctx.fillEllipse(in: CGRect(x: cx - r * 2.5, y: H / 2 - r / 2, width: r * 5, height: r))
            }
        }
        let mult: CGFloat = 1 + boost * 3
        ctx.setLineCap(.round)
        for s in warp {
            ctx.setStrokeColor(rgb(0.8, 0.9, 1, 0.25 + 0.75 * s.size)); ctx.setLineWidth(0.4 + s.size * 0.9)
            ctx.move(to: CGPoint(x: s.x, y: s.y)); ctx.addLine(to: CGPoint(x: s.x - s.vx * 0.02 * mult, y: s.y)); ctx.strokePath()
        }
        // planet bercincin
        let pc = CGPoint(x: W * 0.8, y: H * 0.5), pr: CGFloat = 10.5
        let ring = CGRect(x: pc.x - 21, y: pc.y - 4, width: 42, height: 8)
        ctx.setStrokeColor(rgb(1, 0.85, 0.6, 0.7)); ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: ring)
        let pg = cachedGradient([rgb(1, 0.7, 0.4), rgb(0.75, 0.25, 0.45)], [0, 1])
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: pc.x - pr, y: pc.y - pr, width: pr * 2, height: pr * 2)); ctx.clip()
        ctx.drawLinearGradient(pg, start: CGPoint(x: pc.x - pr, y: pc.y + pr), end: CGPoint(x: pc.x + pr, y: pc.y - pr), options: [])
        ctx.restoreGState()
        ctx.saveGState(); ctx.clip(to: CGRect(x: pc.x - 30, y: 0, width: 60, height: pc.y)); ctx.strokeEllipse(in: ring); ctx.restoreGState()
        // roket
        let rx = W * 0.25 + sin(t * 0.35) * 50 + boost * 15, ry = H / 2 + sin(t * 1.7) * 3
        ctx.saveGState(); ctx.translateBy(x: rx, y: ry)
        let fl = rnd(0.7, 1.2) * (1 + boost * 0.8)
        ctx.setFillColor(rgb(1, 0.5, 0.1)); ctx.move(to: CGPoint(x: -8, y: 3)); ctx.addLine(to: CGPoint(x: -8 - 9 * fl, y: 0)); ctx.addLine(to: CGPoint(x: -8, y: -3)); ctx.fillPath()
        ctx.setFillColor(rgb(1, 0.9, 0.3)); ctx.move(to: CGPoint(x: -8, y: 1.8)); ctx.addLine(to: CGPoint(x: -8 - 5 * fl, y: 0)); ctx.addLine(to: CGPoint(x: -8, y: -1.8)); ctx.fillPath()
        ctx.setFillColor(rgb(0.85, 0.2, 0.3))
        ctx.move(to: CGPoint(x: -6, y: 4)); ctx.addLine(to: CGPoint(x: -10, y: 7)); ctx.addLine(to: CGPoint(x: -2, y: 4)); ctx.fillPath()
        ctx.move(to: CGPoint(x: -6, y: -4)); ctx.addLine(to: CGPoint(x: -10, y: -7)); ctx.addLine(to: CGPoint(x: -2, y: -4)); ctx.fillPath()
        ctx.setFillColor(rgb(0.93, 0.93, 0.97))
        ctx.addPath(CGPath(roundedRect: CGRect(x: -8, y: -4, width: 14, height: 8), cornerWidth: 3, cornerHeight: 3, transform: nil)); ctx.fillPath()
        ctx.setFillColor(rgb(0.85, 0.2, 0.3)); ctx.move(to: CGPoint(x: 5, y: 3.6)); ctx.addLine(to: CGPoint(x: 11, y: 0)); ctx.addLine(to: CGPoint(x: 5, y: -3.6)); ctx.fillPath()
        ctx.setFillColor(rgb(0.3, 0.7, 1)); ctx.fillEllipse(in: CGRect(x: -0.5, y: -1.8, width: 3.6, height: 3.6))
        ctx.restoreGState()
    }

    private func drawEqualizer(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.03, 0.01, 0.06), bottom: rgb(0.01, 0.01, 0.02))
        ctx.setStrokeColor(rgb(1, 1, 1, 0.04)); ctx.setLineWidth(0.5)
        for y in stride(from: CGFloat(4), to: H, by: 4) { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)) }
        ctx.strokePath()
        let n = CGFloat(max(levels.count, 1))
        for i in levels.indices {
            let x = CGFloat(i) * 8 + 1.5
            let h = 2 + levels[i] * (H - 5)
            let hue = CGFloat(i) / n * 0.8 + t * 0.06
            ctx.setFillColor(hsb(hue, 0.85, 1, 0.18)); ctx.fill(CGRect(x: x - 1.5, y: 0, width: 8, height: h + 1.5))
            ctx.setFillColor(hsb(hue, 0.8, 1)); ctx.fill(CGRect(x: x, y: 0, width: 5, height: h))
            ctx.setFillColor(rgb(1, 1, 1, 0.9)); ctx.fill(CGRect(x: x, y: 2 + peaks[i] * (H - 5) + 1, width: 5, height: 1))
        }
    }

    private func drawSunset(_ ctx: CGContext) {
        let sea = H * 0.38
        let sky = cachedGradient([rgb(1, 0.6, 0.3), rgb(0.95, 0.35, 0.4), rgb(0.35, 0.18, 0.5)], [0, 0.45, 1])
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: sea), end: CGPoint(x: 0, y: H), options: [])
        let sun = CGPoint(x: W * 0.58, y: sea + 3), sr: CGFloat = 11
        for (r, a) in [(30.0, 0.08), (20.0, 0.12)] as [(CGFloat, CGFloat)] {
            ctx.setFillColor(rgb(1, 0.85, 0.5, a)); ctx.fillEllipse(in: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2))
        }
        ctx.setFillColor(rgb(1, 0.88, 0.5)); ctx.fillEllipse(in: CGRect(x: sun.x - sr, y: sun.y - sr, width: sr * 2, height: sr * 2))
        let seaG = cachedGradient([rgb(0.08, 0.1, 0.3), rgb(0.3, 0.22, 0.45)], [0, 1])
        ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: sea))
        ctx.drawLinearGradient(seaG, start: .zero, end: CGPoint(x: 0, y: sea), options: [])
        // pantulan matahari yang berkilau
        var y = sea - 1.5
        while y > 0 {
            let f = y / sea
            let w = (sr * 1.6) * f + sin(t * 3 + y * 2) * 3
            ctx.setFillColor(rgb(1, 0.85, 0.5, 0.25 + 0.35 * f))
            ctx.fill(CGRect(x: sun.x - w / 2 + sin(t * 2 + y) * 2, y: y, width: w, height: 0.8))
            y -= 2
        }
        ctx.setStrokeColor(rgb(1, 1, 1, 0.12)); ctx.setLineWidth(0.6)
        for k in 0..<3 {
            let wy = sea * (0.25 + CGFloat(k) * 0.25)
            ctx.move(to: CGPoint(x: 0, y: wy))
            var x: CGFloat = 0
            while x <= W { ctx.addLine(to: CGPoint(x: x, y: wy + sin(x * 0.08 + t * 1.5 + CGFloat(k)) * 0.6)); x += 6 }
        }
        ctx.strokePath()
        ctx.restoreGState()
        // burung
        ctx.setStrokeColor(rgb(0.15, 0.05, 0.15, 0.85)); ctx.setLineWidth(0.9); ctx.setLineCap(.round)
        for b in birds {
            let flap = sin(t * 7 + b.phase) * 1.6 * b.size, s = 3 * b.size
            ctx.move(to: CGPoint(x: b.x - s, y: b.y + flap)); ctx.addLine(to: CGPoint(x: b.x, y: b.y))
            ctx.addLine(to: CGPoint(x: b.x + s, y: b.y + flap))
        }
        ctx.strokePath()
        // pohon kelapa
        let dark = rgb(0.08, 0.03, 0.1)
        for p in palms {
            let top = CGPoint(x: p.x + 7 * p.size, y: H * 0.85 * p.size + 2)
            ctx.setStrokeColor(dark); ctx.setLineWidth(2.2 * p.size)
            ctx.move(to: CGPoint(x: p.x, y: 0))
            ctx.addQuadCurve(to: top, control: CGPoint(x: p.x + 1, y: top.y * 0.6))
            ctx.strokePath()
            ctx.setLineWidth(1.6 * p.size)
            for (k, ang) in [-2.7, -2.2, -0.9, -0.4, 0.4, 2.5].enumerated() {
                let a = CGFloat(ang) + sin(t * 1.1 + p.phase + CGFloat(k)) * 0.08
                let L: CGFloat = 13 * p.size
                let end = CGPoint(x: top.x + cos(a) * L, y: top.y + sin(a) * L * 0.6 - 2)
                let ctl = CGPoint(x: top.x + cos(a) * L * 0.5, y: top.y + 3 * p.size)
                ctx.move(to: top); ctx.addQuadCurve(to: end, control: ctl)
            }
            ctx.strokePath()
        }
    }

    // MARK: Menu 🚀

    private var itemCount: Int { 1 + Theme.allCases.count + 3 } // 0 = 🚀, 1... = tema
    private var closeIndex: Int { icons.count - 1 }          // ✕ di ujung kanan

    private func menuItem(at x: CGFloat) -> Int? {
        if x > W - slot - 1 { return menuT > 0.85 ? closeIndex : nil } // ✕ hanya bisa ditekan saat menu terbuka
        if x < slot + 1 {
            return (launching || landing || rocketState == .liftoff || rocketState == .descend) ? nil : 0
        }
        guard menuT > 0.85 else { return nil }
        let i = Int((x - 2) / slot)
        return (1..<itemCount).contains(i) ? i : nil
    }

    private func tapMenu(_ i: Int) {
        pressed = i; pressT = 0.25; menuIdle = 0
        if i == 0 {
            if rocketState == .idle {          // roket menyala lalu meluncur ke atas, menu memanjang
                menuOpen = true; rocketState = .liftoff; liftT = 0
            } else if rocketState == .away {   // roket dipanggil pulang untuk mendarat lagi
                closeMenu()
            }
        } else if i == closeIndex {
            menuOpen = false
            onHide?()
        } else if !launching {
            menuOpen = false
            let tc = Theme.allCases.count
            if i <= tc { onPick?(Theme.allCases[i - 1]) } else { setMode([.runner, .asteroid, .pet][i - 1 - tc]) }
        }
    }

    private func closeMenu() {
        menuOpen = false
        if rocketState == .away { rocketState = .descend; liftT = 0 }
    }

    private func stepRocket(_ dt: CGFloat) {
        func puff(_ rate: CGFloat) {
            smokeAcc += dt * rate
            let n = Int(smokeAcc); smokeAcc -= CGFloat(n)
            for _ in 0..<n {
                let life = rnd(0.35, 0.8)
                smoke.append(P(x: padCX + rnd(-4, 4), y: 3 + rnd(0, 3), vx: rnd(-22, 22), vy: rnd(-1, 7), size: rnd(1.4, 2.6), phase: life, life: life))
            }
        }
        switch rocketState {
        case .liftoff:
            liftT += dt / 0.8
            if liftT > 0.15 { puff(120) }
            if liftT >= 1 { rocketState = .away }
        case .descend:
            liftT += dt / 0.9
            if liftT > 0.55 { puff(120) }
            if liftT >= 1 {
                rocketState = .idle; pressed = 0; pressT = 0.3
                for _ in 0..<8 {
                    particles.append(P(x: padCX, y: 5, vx: rnd(-35, 35), vy: rnd(5, 25), size: rnd(1.2, 2.2), hue: rnd(0.02, 0.14), life: rnd(0.3, 0.6), kind: 2))
                }
            }
        default: break
        }
    }

    private func stepMenu(_ dt: CGFloat) {
        let target: CGFloat = menuOpen ? 1 : 0
        menuT += (target > menuT ? 1 : -1) * min(abs(target - menuT), dt / 0.4)
        pressT = max(0, pressT - dt)
        if menuOpen {
            menuIdle += dt
            if menuIdle > 6 { closeMenu() } // tutup sendiri kalau dibiarkan
        }
    }

    // MARK: Roket ganti tema

    /// Ganti tema: roket meluncur dari kiri ke kanan dengan asap, tema baru muncul setelah dilewati roket.
    func transition(to th: Theme) {
        guard th != theme else { return }
        if mode == .control { theme = th; return } // mode kontrol tidak menampilkan tema
        guard window != nil, W > 50, H > 10 else { theme = th; return }
        if launching { theme = th; fade = 0; return } // sedang meluncur: ganti saja yang di belakang roket
        guard let snap = makeSnapshot() else { theme = th; return }
        snapshot = snap
        theme = th; fade = 0
        fromIdle = rocketState == .idle
        rocketState = .idle
        launching = true; launchT = 0; rocketX = padCX; skipLanding = false
        menuOpen = false
    }

    /// Pindah antara mode animasi dan mode kontrol; roket meluncur dan mode baru muncul di belakangnya.
    func setMode(_ m: Mode) {
        guard m != mode else { return }
        guard window != nil, W > 50, H > 10, !launching, let snap = makeSnapshot() else { if mode == .pet { savePet() }; mode = m; enterMode(m); onModeChange?(); return }
        snapshot = snap
        let wasControl = mode == .control, wasAnim = mode == .animation
        if mode == .pet { savePet() }
        mode = m; fade = 0
        enterMode(m)
        fromIdle = wasAnim && rocketState == .idle
        rocketState = .idle
        launching = true; launchT = 0; skipLanding = (m != .animation); menuOpen = false
        rocketX = wasControl ? ctlRects()[Ctl.rocket.rawValue].midX : padCX
        onModeChange?()
    }

    func queueParade() { cameoNext = 2; forceParade = true }
    private var forceParade = false
    func debugDump(_ dir: String) {
        frame = NSRect(x: 0, y: 0, width: 1085, height: 30)
        theme = .akuarium
        build()
        func shot(_ name: String) {
            let sc: CGFloat = 3
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: nil, width: Int(W * sc), height: Int(H * sc), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.scaleBy(x: sc, y: sc)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            renderScene(c)
            NSGraphicsContext.restoreGraphicsState()
            guard let img = c.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(dir)/\(name).png") as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
        }
        t = 5; shot("aqua0")
        t = 9; shot("aqua1")
        cameoVar = 1
        for (i, c) in [1.5, 3.2, 4.6, 6.2].enumerated() { cameoT = CGFloat(c); t = CGFloat(c) * 3; shot("parade\(i)") }
    }

    private func makeSnapshot() -> CGImage? {
        let scale: CGFloat = 2
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        renderScene(c)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }

    private func stepLaunch(_ dt: CGFloat) {
        if launching {
            launchT += dt / launchDur
            let p = min(1, launchT), prevX = rocketX
            rocketX = slot / 2 + (W + 50 - slot / 2) * pow(p, 1.7)
            let ry = H / 2 + sin(t * 30) * 0.5
            smokeAcc += dt * 170
            let n = Int(smokeAcc); smokeAcc -= CGFloat(n)
            for k in 0..<n {   // jejak diinterpolasi sepanjang jalur roket supaya rapat dan mulus
                let sx = prevX + (rocketX - prevX) * CGFloat(k + 1) / CGFloat(n)
                let life = rnd(0.6, 1.1)
                smoke.append(P(x: sx - 14 - rnd(0, 6), y: ry + rnd(-2, 2), vx: -rnd(8, 28), vy: rnd(-4, 9), size: rnd(2, 3.6), phase: life, life: life))
            }
            if launchT >= 1 {
                launching = false; snapshot = nil
                if skipLanding { ctlFlash[Ctl.rocket.rawValue] = 1 } else { landing = true; landT = 0; landX = -40 }
            }
        } else if landing {
            landT += dt / landDur
            let p = min(1, landT), a = min(1, p / 0.65), e = 1 - pow(1 - a, 3), prevX = landX // melambat saat mendekati landasan
            landX = -40 + (padCX + 40) * e
            let ry = H / 2
            smokeAcc += dt * (p < 0.65 ? 120 : 0)
            let n = Int(smokeAcc); smokeAcc -= CGFloat(n)
            for k in 0..<n {
                let sx = prevX + (landX - prevX) * CGFloat(k + 1) / CGFloat(n)
                let life = rnd(0.4, 0.8)
                smoke.append(P(x: sx - 12 - rnd(0, 5), y: ry + rnd(-2, 2), vx: -rnd(6, 20), vy: rnd(-4, 8), size: rnd(1.6, 2.8), phase: life, life: life))
            }
            if landT >= 1 {
                landing = false; pressed = 0; pressT = 0.3
                for _ in 0..<10 {
                    particles.append(P(x: slot / 2 + 2, y: H / 2, vx: rnd(-35, 55), vy: rnd(-25, 25), size: rnd(1.2, 2.4), hue: rnd(0.02, 0.14), life: rnd(0.3, 0.7), kind: 2))
                }
            }
        }
        for i in smoke.indices {
            smoke[i].x += smoke[i].vx * dt; smoke[i].y += smoke[i].vy * dt; smoke[i].life -= dt
        }
        smoke.removeAll { $0.life <= 0 }
        if smoke.count > 900 { smoke.removeFirst(smoke.count - 900) }
    }

    private func drawLaunch(_ ctx: CGContext) {
        // asap: gumpalan abu-abu yang mengembang dan memudar (yang baru berwarna hangat)
        for sm in smoke {
            let a = max(0, sm.life / sm.phase)
            let r = sm.size * (1 + (1 - a) * 2.4)
            ctx.setFillColor(a > 0.85 ? rgb(1, 0.8, 0.5, 0.55 * a) : rgb(0.92, 0.92, 0.96, 0.5 * a))
            ctx.fillEllipse(in: CGRect(x: sm.x - r, y: sm.y - r, width: r * 2, height: r * 2))
        }
        if launching {
            let ang: CGFloat = fromIdle ? (.pi / 2) * (1 - min(1, launchT / 0.12)) : 0 // dari tegak berputar menghadap kanan
            drawRocket(ctx, x: rocketX, y: H / 2 + sin(t * 30) * 0.5, scale: 1.5, flame: rnd(1.1, 1.6) * 1.6, angle: ang)
        } else if landing {
            let p = min(1, landT), b = max(0, (p - 0.65) / 0.35), eb = b * b * (3 - 2 * b)
            drawRocket(ctx, x: landX, y: H / 2 + (padY - H / 2) * eb, scale: 1.5 - 0.5 * p,
                       flame: rnd(1.0, 1.5) * (1 - b) * 1.3, angle: (.pi / 2) * eb)
        }
    }

    private func drawRocket(_ ctx: CGContext, x: CGFloat, y: CGFloat, scale sc: CGFloat, flame fl: CGFloat, angle: CGFloat = 0) {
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

    private func drawCloseButton(_ ctx: CGContext) {
        guard menuT > 0.01 else { return }   // tersembunyi sampai tombol roket kiri ditekan
        // meluncur masuk dari kanan sambil memantul, mengikuti animasi menu
        let pe = easeOutBack(min(1, menuT)), a = min(1, menuT * 1.6)
        let r = CGRect(x: W - slot + 1 + (1 - pe) * (slot + 8), y: 2, width: slot - 3, height: H - 4)
        let hot = pressed == closeIndex && pressT > 0
        ctx.saveGState(); ctx.setAlpha(a)
        ctx.setFillColor(rgb(0.85, 0.2, 0.25, hot ? 1 : 0.9))
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
        drawIcon(closeIndex, center: CGPoint(x: r.midX, y: H / 2), scale: (0.5 + 0.5 * min(pe, 1.1)) * (hot ? 0.85 : 1))
        ctx.restoreGState()
    }

    private func easeOutBack(_ x: CGFloat) -> CGFloat {
        let c1: CGFloat = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }

    private func drawIcon(_ i: Int, center: CGPoint, scale: CGFloat, angle: CGFloat = 0) {
        let str = icons[i], sz = str.size()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y); ctx.rotate(by: angle); ctx.scaleBy(x: scale, y: scale)
        str.draw(at: NSPoint(x: -sz.width / 2, y: -sz.height / 2))
        ctx.restoreGState()
    }

    private func drawMenu(_ ctx: CGContext) {
        let n = itemCount
        let open = menuT * menuT * (3 - 2 * menuT)
        // panel kaca gelap yang memanjang dari kiri
        let panelW = slot + 2 + CGFloat(n - 1) * slot * open
        if open > 0.001 {
            ctx.setFillColor(rgb(0, 0, 0, 0.55 * min(1, open * 2)))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: panelW + 2, height: H), cornerWidth: 8, cornerHeight: 8, transform: nil))
            ctx.fillPath()
        }
        // tombol-tombol muncul bergantian (stagger) dengan efek memantul
        let current = Theme.allCases.firstIndex(of: theme)! + 1
        for i in (1..<n).reversed() {
            let stag = CGFloat(i - 1) * 0.045
            let pi = max(0, min(1, (menuT - stag) / max(0.001, 1 - stag * 1.2)))
            guard pi > 0 else { continue }
            let pe = easeOutBack(pi)
            let cx = 2 + slot / 2 + slot * CGFloat(i) * pe
            let r = CGRect(x: cx - slot / 2 + 1, y: 2, width: slot - 2, height: H - 4)
            let hot = pressed == i && pressT > 0
            let bg: CGColor = i == current ? rgb(1, 1, 1, 0.32 * pi) : rgb(1, 1, 1, (hot ? 0.3 : 0.14) * pi)
            ctx.setFillColor(bg)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
            if i == current {
                ctx.setStrokeColor(rgb(1, 1, 1, 0.8 * pi)); ctx.setLineWidth(1)
                ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.strokePath()
            }
            drawIcon(i, center: CGPoint(x: cx, y: H / 2), scale: (0.4 + 0.6 * min(pe, 1.1)) * (hot ? 0.85 : 1))
        }
        // tombol roket: berputar menghadap kanan saat menu terbuka, bergetar seperti mau meluncur
        let rr = CGRect(x: 2, y: 2, width: slot - 2, height: H - 4)
        ctx.setFillColor(rgb(0.15, 0.12, 0.3, padEmpty ? 0.3 : 0.85))
        ctx.addPath(CGPath(roundedRect: rr, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
        if padEmpty { return } // landasan kosong: roketnya sedang terbang
        // roket idle berdiri tegak di landasan (api mati); saat ditekan menyala lalu meluncur ke atas
        let pop: CGFloat = pressed == 0 && pressT > 0 ? 1 + pressT * 0.5 : 1
        switch rocketState {
        case .idle:
            drawRocket(ctx, x: padCX, y: padY, scale: pop, flame: 0, angle: .pi / 2)
        case .liftoff:
            let p = min(1, liftT), shake = p < 0.4 ? sin(t * 60) * 0.8 : 0
            let rise = p < 0.35 ? 0 : pow((p - 0.35) / 0.65, 2) * (H + 24)
            drawRocket(ctx, x: padCX + shake, y: padY + rise, scale: 1, flame: min(1, p / 0.3) * rnd(1.2, 1.8), angle: .pi / 2)
        case .descend:
            let p = min(1, liftT), e = 1 - pow(1 - p, 3)
            drawRocket(ctx, x: padCX, y: padY + (H + 16) * (1 - e), scale: 1, flame: (1 - p) * rnd(1.2, 1.8), angle: .pi / 2)
        case .away: break
        }
    }

    // MARK: Mode kontrol (pengganti Touch Bar bawaan, desain neon)

    private enum Ctl: Int, CaseIterable { case brightDown, brightUp, rocket, apps, rewind, play, forward, search, shot, mute, volDown, volUp, lock }

    private func ctlRects() -> [CGRect] {
        let groups: [[Ctl]] = [[.brightDown, .brightUp], [.rocket, .apps], [.rewind, .play, .forward], [.search, .shot], [.mute, .volDown, .volUp], [.lock]]
        let m: CGFloat = 8, gapG: CGFloat = 14, gapI: CGFloat = 3
        let n = CGFloat(Ctl.allCases.count), g = CGFloat(groups.count)
        let tw = (W - 2 * m - gapG * (g - 1) - gapI * (n - g)) / n
        var out = [CGRect](repeating: .zero, count: Ctl.allCases.count)
        var x = m
        for (gi, grp) in groups.enumerated() {
            for (k, c) in grp.enumerated() {
                out[c.rawValue] = CGRect(x: x, y: 2, width: tw, height: H - 4)
                x += tw + (k < grp.count - 1 ? gapI : 0)
            }
            if gi < groups.count - 1 { x += gapG }
        }
        return out
    }

    private func accent(_ c: Ctl) -> (CGFloat, CGFloat, CGFloat) {
        switch c {
        case .brightDown, .brightUp: return (1.0, 0.78, 0.25)
        case .rocket: return (1.0, 0.45, 0.25)
        case .apps: return (0.35, 0.6, 1.0)
        case .rewind, .play, .forward: return (0.72, 0.5, 1.0)
        case .search, .shot: return (0.25, 0.85, 0.8)
        case .mute: return muted ? (1.0, 0.3, 0.35) : (0.4, 0.9, 0.55)
        case .volDown, .volUp: return (0.4, 0.9, 0.55)
        case .lock: return (1.0, 0.45, 0.65)
        }
    }

    private func level(_ c: Ctl) -> CGFloat? {
        switch c {
        case .brightDown, .brightUp: return brightness
        case .mute, .volDown, .volUp: return muted ? 0 : volume
        default: return nil
        }
    }

    private func refreshLevels() {
        if let b = Sys.getBrightness() { brightness = CGFloat(b) }
        Sys.async { [weak self] in
            let (st, out) = Sys.runSync("/usr/bin/osascript", ["-e", "set s to get volume settings", "-e", "return ((output volume of s) as text) & \",\" & ((output muted of s) as text)"])
            guard st == 0 else { return }
            let parts = out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
            guard parts.count == 2, let v = Double(parts[0]) else { return }
            let m = parts[1] == "true"
            DispatchQueue.main.async { self?.volume = CGFloat(v / 100); self?.muted = m }
        }
    }

    private func stepBrightness(_ d: CGFloat) {
        brightness = max(0, min(1, brightness + d))
        if !Sys.setBrightness(Float(brightness)) { Sys.mediaKey(d > 0 ? 2 : 3) }
        Sys.showHUD(1, level: brightness)
    }

    private func stepVolume(_ d: CGFloat) {
        if muted && d > 0 { muted = false; Sys.setMuted(false) }
        volume = max(0, min(1, volume + d))
        Sys.setVolume(Int((volume * 100).rounded()))
        Sys.showHUD(muted ? 4 : 3, level: muted ? 0 : volume)
    }

    private func pressCtl(_ i: Int, initial: Bool) {
        guard let c = Ctl(rawValue: i) else { return }
        ctlFlash[i] = 1
        let step: CGFloat = 1.0 / 16
        switch c {
        case .brightDown: stepBrightness(-step)
        case .brightUp: stepBrightness(step)
        case .volDown: stepVolume(-step)
        case .volUp: stepVolume(step)
        default: break
        }
        guard initial else { return }
        holdIdx = [Ctl.brightDown, .brightUp, .volDown, .volUp].contains(c) ? i : -1
        holdT = 0; holdRep = 0
        switch c {
        case .rocket:
            if mode == .control { setMode(.animation) }   // di Mode Kontrol: kembali ke animasi
            else if let i = Theme.allCases.firstIndex(of: theme) { onPick?(Theme.allCases[(i + 1) % Theme.allCases.count]) }   // di panel: tema berikutnya (roket meluncur)
        case .apps: Sys.openFirst([["-b", "com.apple.apps.launcher"], ["-a", "Launchpad"], ["-b", "com.apple.launchpad.launcher"]])
        case .rewind: Sys.mediaCommand(5, fallbackKey: 18)
        case .play: Sys.mediaCommand(2, fallbackKey: 16)
        case .forward: Sys.mediaCommand(4, fallbackKey: 17)
        case .search: Sys.openFirst([["-a", "Finder", NSHomeDirectory()]])   // buka Finder (folder Home)
        case .shot: Sys.openFirst([["-a", "Screenshot"]])
        case .mute: muted.toggle(); Sys.setMuted(muted); Sys.showHUD(muted ? 4 : 3, level: muted ? 0 : volume)
        case .lock: Sys.async { Sys.lockScreen() }
        default: break
        }
    }

    private func stepControl(_ dt: CGFloat) {
        for i in ctlFlash.indices { ctlFlash[i] = max(0, ctlFlash[i] - dt * 5) }
        guard mode == .control || panelShown, holdIdx >= 0 else { return }
        holdT += dt
        if holdT > 0.45 { holdRep += dt; if holdRep > 0.09 { holdRep = 0; pressCtl(holdIdx, initial: false) } }
    }

    // MARK: Panel kontrol di layar utama (muncul saat Touch Bar ditahan)

    private func panelTouchEnded() {
        panelFingerDown = false; panelLastTouch = CACurrentMediaTime()
        panelSuppress = false   // jari yang menahan sudah diangkat: ketukan berikutnya langsung berfungsi
        if !panelShown {   // jari diangkat sebelum hitung mundur selesai: batalkan seketika, lingkaran langsung hilang
            panelTouchStart = 0; panelTouchActive = false
            if panelPending { dotWin?.orderOut(nil); panelPending = false }
        }
    }

    private let panelHoldTime = 0.5

    private func stepPanel(_ now: Double) {
        if panelTouchActive, !panelFingerDown, now - panelLastTouch > 0.7 { panelTouchActive = false; panelTouchStart = 0 }   // jari sudah lepas
        if !panelShown {
            let holding = panelTouchStart > 0 && mode == .animation && !launching && menuT < 0.05
            if holding {
                let e = now - panelTouchStart
                if e >= panelHoldTime { activatePanel() }
                else if e >= 0.12 { showHoldDot(progress: CGFloat(e / panelHoldTime)) }   // petunjuk tahan: lingkaran posisi jari + cincin hitung mundur
            } else if panelPending { hidePanel() }
        }
        guard panelPending || panelShown else { return }
        if mode != .animation { hidePanel(); return }
        if panelShown { panelView?.needsDisplay = true }
        // tutup sendiri kalau 3 detik tidak ada ketukan di Touch Bar atau klik di panel
        if panelShown, !panelFingerDown, now - max(panelLastTouch, panelShownAt) > 3.0 { hidePanel() }
    }

    /// Posisi & skala panel di layar utama (bagian bawah, di atas Dock).
    private func panelGeometry() -> (rect: NSRect, scale: CGFloat)? {
        guard let screen = NSScreen.screens.first, W > 50, H > 10 else { return nil }
        let vf = screen.visibleFrame
        let sc = max(1, min(1.8, (vf.width - 40) / W))
        let size = NSSize(width: W * sc, height: H * sc)
        return (NSRect(x: vf.midX - size.width / 2, y: vf.minY + 14, width: size.width, height: size.height), sc)
    }

    private func updateDotPosition() {
        guard panelPending, let g = panelGeometry() else { return }
        let cx = g.rect.minX + max(0, min(W, panelLastX)) * g.scale
        dotWin?.setFrameOrigin(NSPoint(x: cx - 28, y: g.rect.midY - 28))
    }

    /// Selama menahan: hanya lingkaran kecil di posisi jari (dipetakan ke tempat panel nanti muncul) + cincin hitung mundur. Panel belum tampil.
    private func showHoldDot(progress: CGFloat) {
        guard let g = panelGeometry() else { return }
        ensurePanelWindow()   // siapkan jendela panel lebih dulu supaya tidak ada jeda saat aktif
        if dotWin == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 56, height: 56), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .statusBar; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false; w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let v = HoldDotView(frame: NSRect(x: 0, y: 0, width: 56, height: 56))
            w.contentView = v
            dotWin = w; dotView = v
        }
        updateDotPosition()
        dotView?.progress = min(1, max(0, progress))
        dotView?.needsDisplay = true
        dotWin?.orderFrontRegardless()
        panelPending = true
    }

    /// Tahan sudah cukup lama: panel muncul dan aktif, ketukan di Touch Bar dan klik di panel berfungsi.
    private func ensurePanelWindow() {
        if panelWin == nil {
            let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .statusBar; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true
            w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let v = ControlPanelView(); v.owner = self
            // Liquid Glass bawaan Apple (cadangan: blur biasa di macOS lama)
            let g = makeGlassContainer(v, size: NSSize(width: 400, height: 40), radius: 16)
            w.contentView = g.view
            panelWin = w; panelView = v
        }
    }

    private func activatePanel() {
        guard !panelShown, let g = panelGeometry() else { return }
        ensurePanelWindow()
        dotWin?.orderOut(nil)
        panelView?.scale = g.scale
        panelWin?.setFrame(g.rect, display: true)
        panelWin?.invalidateShadow()
        panelWin?.ignoresMouseEvents = false
        panelWin?.orderFrontRegardless()
        panelPending = false; panelShown = true
        panelShownAt = CACurrentMediaTime(); panelSuppress = true; panelSuppressX = panelLastX
        DispatchQueue.main.async { [weak self] in self?.refreshLevels() }
        // klik di mana pun di luar panel (desktop atau app lain) menutupnya
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.hidePanel()
        }
    }

    private func hidePanel() {
        panelWin?.orderOut(nil); dotWin?.orderOut(nil)
        panelShown = false; panelPending = false
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        if holdIdx >= 0 { holdIdx = -1 }
    }

    func drawPanel(_ ctx: CGContext, scale: CGFloat) {
        let now = CACurrentMediaTime()
        ctx.saveGState(); ctx.scaleBy(x: scale, y: scale)
        ctx.setAlpha(panelShown ? 1 : 0.55)
        let rects = ctlRects()   // latar kaca dari NSVisualEffectView, tombol semi-transparan di atasnya
        for c in Ctl.allCases { drawTile(ctx, c, rects[c.rawValue], glass: true) }
        ctx.setAlpha(1)
        // penunjuk posisi jari di Touch Bar
        let age = now - panelLastTouch
        let shows = panelFingerDown || age < 0.6
        if shows || panelPending {
            let a: CGFloat = panelFingerDown || panelPending ? 1 : CGFloat(max(0, 1 - age / 0.6))
            let c = CGPoint(x: panelLastX, y: H / 2)
            ctx.setFillColor(rgb(1, 1, 1, 0.22 * a)); ctx.fillEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            ctx.setStrokeColor(rgb(1, 1, 1, 0.95 * a)); ctx.setLineWidth(1.6); ctx.strokeEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            ctx.setFillColor(rgb(1, 1, 1, a)); ctx.fillEllipse(in: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4))
            if panelPending, panelTouchStart > 0 {   // cincin hitung mundur menuju panel aktif
                let f = min(1, CGFloat((now - panelTouchStart) / panelHoldTime))
                ctx.setStrokeColor(rgb(1.0, 0.62, 0.25, 1)); ctx.setLineWidth(2.4); ctx.setLineCap(.round)
                ctx.addArc(center: c, radius: 13, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * f, clockwise: true); ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    func panelClick(_ p: CGPoint) {
        guard panelShown else { return }
        panelLastTouch = CACurrentMediaTime()
        let y = H / 2
        if let i = ctlRects().firstIndex(where: { $0.insetBy(dx: -2.5, dy: 0).contains(CGPoint(x: p.x, y: y)) }) { pressCtl(i, initial: true) }
    }

    func panelRelease() { holdIdx = -1 }

    private func drawControls(_ ctx: CGContext) {
        // tampilan kalem & formal: latar gelap polos, tombol abu-abu netral
        ctx.setFillColor(rgb(0.04, 0.04, 0.05)); ctx.fill(bounds)
        let rects = ctlRects()
        for c in Ctl.allCases { drawTile(ctx, c, rects[c.rawValue]) }
    }

    private func drawTile(_ ctx: CGContext, _ c: Ctl, _ rect: CGRect, glass: Bool = false) {
        let flash = ctlFlash[c.rawValue]
        let rr = rect.insetBy(dx: flash * 1.2, dy: flash * 1.2)
        let path = CGPath(roundedRect: rr, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        let lift = 0.05 * flash
        let grad = glass
            ? cachedGradient([rgb(1, 1, 1, 0.10 + lift), rgb(1, 1, 1, 0.20 + lift)], [0, 1])
            : cachedGradient([rgb(0.20 + lift, 0.20 + lift, 0.22 + lift), rgb(0.30 + lift, 0.30 + lift, 0.32 + lift)], [0, 1])
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rr.minY), end: CGPoint(x: 0, y: rr.maxY), options: [])
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(1, 1, 1, (glass ? 0.20 : 0.10) + 0.12 * flash)); ctx.setLineWidth(0.6); ctx.addPath(path); ctx.strokePath()
        drawCtlIcon(ctx, c, CGPoint(x: rr.midX, y: rr.midY))
    }

    private func drawCtlIcon(_ ctx: CGContext, _ c: Ctl, _ p: CGPoint) {
        ctx.saveGState(); ctx.translateBy(x: p.x, y: p.y)
        let w = rgb(0.92, 0.92, 0.94, 0.96)
        ctx.setStrokeColor(w); ctx.setFillColor(w); ctx.setLineWidth(1.5); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        func tri(_ x0: CGFloat, _ dir: CGFloat) {
            ctx.move(to: CGPoint(x: x0 + dir * 6.5, y: 0)); ctx.addLine(to: CGPoint(x: x0, y: 5.5)); ctx.addLine(to: CGPoint(x: x0, y: -5.5))
            ctx.closePath(); ctx.fillPath()
        }
        func speaker() {
            ctx.move(to: CGPoint(x: -9, y: -2.2)); ctx.addLine(to: CGPoint(x: -5.8, y: -2.2)); ctx.addLine(to: CGPoint(x: -1.2, y: -5.8))
            ctx.addLine(to: CGPoint(x: -1.2, y: 5.8)); ctx.addLine(to: CGPoint(x: -5.8, y: 2.2)); ctx.addLine(to: CGPoint(x: -9, y: 2.2))
            ctx.closePath(); ctx.fillPath()
        }
        switch c {
        case .brightDown, .brightUp:
            let big = c == .brightUp, r: CGFloat = big ? 4.2 : 3.0
            let disc = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
            if big { ctx.fillEllipse(in: disc) } else { ctx.strokeEllipse(in: disc) }
            let r0 = r + 2.4, r1 = r0 + (big ? 3.4 : 2.2)
            for k in 0..<8 {
                let a = CGFloat(k) * .pi / 4
                ctx.move(to: CGPoint(x: cos(a) * r0, y: sin(a) * r0)); ctx.addLine(to: CGPoint(x: cos(a) * r1, y: sin(a) * r1))
            }
            ctx.strokePath()
        case .rocket:
            drawRocket(ctx, x: 0, y: 0, scale: 0.85 + ctlFlash[c.rawValue] * 0.2, flame: ctlFlash[c.rawValue] * 1.6, angle: .pi / 2)
        case .apps:
            for i in 0..<3 { for j in 0..<3 {
                ctx.addPath(CGPath(roundedRect: CGRect(x: CGFloat(i - 1) * 5.6 - 1.8, y: CGFloat(j - 1) * 5.6 - 1.8, width: 3.6, height: 3.6),
                                   cornerWidth: 1, cornerHeight: 1, transform: nil))
            } }
            ctx.fillPath()
        case .rewind: tri(6.5, -1); tri(0, -1)
        case .forward: tri(-6.5, 1); tri(0, 1)
        case .play:
            tri(-8, 1)
            ctx.fill(CGRect(x: 1.5, y: -5.5, width: 2.2, height: 11)); ctx.fill(CGRect(x: 5.5, y: -5.5, width: 2.2, height: 11))
        case .search:
            // ikon folder (membuka Finder)
            ctx.addPath(CGPath(roundedRect: CGRect(x: -8, y: -6, width: 16, height: 11), cornerWidth: 2, cornerHeight: 2, transform: nil))
            ctx.addPath(CGPath(roundedRect: CGRect(x: -8, y: 3.5, width: 6.5, height: 3), cornerWidth: 1.2, cornerHeight: 1.2, transform: nil))
            ctx.strokePath()
        case .shot:
            ctx.addPath(CGPath(roundedRect: CGRect(x: -8, y: -5.5, width: 16, height: 10.5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            ctx.addPath(CGPath(roundedRect: CGRect(x: -3, y: 5, width: 6, height: 1.8), cornerWidth: 0.8, cornerHeight: 0.8, transform: nil))
            ctx.strokePath()
            ctx.strokeEllipse(in: CGRect(x: -3.2, y: -3.2, width: 6.4, height: 6.4))
        case .mute:
            ctx.translateBy(x: 1.5, y: 0); speaker()
            ctx.move(to: CGPoint(x: 2, y: -3)); ctx.addLine(to: CGPoint(x: 8, y: 3)); ctx.move(to: CGPoint(x: 2, y: 3)); ctx.addLine(to: CGPoint(x: 8, y: -3)); ctx.strokePath()
        case .volDown, .volUp:
            ctx.translateBy(x: 1.5, y: 0); speaker()
            ctx.addArc(center: CGPoint(x: -1.2, y: 0), radius: 4.6, startAngle: -0.75, endAngle: 0.75, clockwise: false)
            if c == .volUp {
                ctx.move(to: CGPoint(x: -1.2 + cos(-0.75) * 8.2, y: sin(-0.75) * 8.2))
                ctx.addArc(center: CGPoint(x: -1.2, y: 0), radius: 8.2, startAngle: -0.75, endAngle: 0.75, clockwise: false)
            }
            ctx.strokePath()
        case .lock:
            ctx.addPath(CGPath(roundedRect: CGRect(x: -5.5, y: -6.5, width: 11, height: 8.5), cornerWidth: 2, cornerHeight: 2, transform: nil)); ctx.fillPath()
            ctx.addArc(center: CGPoint(x: 0, y: 2), radius: 3.4, startAngle: 0, endAngle: .pi, clockwise: false); ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawParticles(_ ctx: CGContext) {
        for p in particles {
            switch p.kind {
            case 0:
                ctx.setStrokeColor(rgb(0.85, 0.95, 1, 0.7)); ctx.setLineWidth(0.6)
                ctx.strokeEllipse(in: CGRect(x: p.x - p.size, y: p.y - p.size, width: p.size * 2, height: p.size * 2))
            case 3:
                let a = min(1, p.life), s = p.size, x = p.x + sin(t * 4 + p.phase) * 1.5
                ctx.setFillColor(rgb(1, 0.4, 0.6, a))
                ctx.fillEllipse(in: CGRect(x: x - s, y: p.y, width: s, height: s))
                ctx.fillEllipse(in: CGRect(x: x, y: p.y, width: s, height: s))
                ctx.move(to: CGPoint(x: x - s + 0.1, y: p.y + s * 0.45)); ctx.addLine(to: CGPoint(x: x + s - 0.1, y: p.y + s * 0.45))
                ctx.addLine(to: CGPoint(x: x, y: p.y - s * 0.7)); ctx.closePath(); ctx.fillPath()
            case 1:
                let a = max(0, p.life / 0.9)
                ctx.setLineCap(.round)
                for k in 0..<8 {
                    let f0 = CGFloat(k) * 0.02, f1 = f0 + 0.02
                    ctx.setStrokeColor(rgb(1, 1, 0.9, a * (1 - CGFloat(k) / 8)))
                    ctx.setLineWidth(1.6 - CGFloat(k) * 0.15)
                    ctx.move(to: CGPoint(x: p.x - p.vx * f0, y: p.y - p.vy * f0))
                    ctx.addLine(to: CGPoint(x: p.x - p.vx * f1, y: p.y - p.vy * f1))
                    ctx.strokePath()
                }
            default:
                let a = min(1, p.life * 1.5), s = p.size
                ctx.setStrokeColor(hsb(p.hue, theme == .pelangi ? 0.5 : 0.25, 1, a)); ctx.setLineWidth(0.8)
                ctx.move(to: CGPoint(x: p.x - s, y: p.y)); ctx.addLine(to: CGPoint(x: p.x + s, y: p.y))
                ctx.move(to: CGPoint(x: p.x, y: p.y - s)); ctx.addLine(to: CGPoint(x: p.x, y: p.y + s))
                ctx.strokePath()
            }
        }
    }
}

// MARK: - Kaca (Liquid Glass bawaan Apple, dengan cadangan blur biasa)

/// Bungkus `content` dengan NSGlassEffectView (macOS 26+). Di macOS lama dipakai NSVisualEffectView sebagai cadangan.
func makeGlassContainer(_ content: NSView, size: NSSize, radius: CGFloat) -> (view: NSView, isGlass: Bool) {
    if #available(macOS 26.0, *) {
        let g = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        g.cornerRadius = radius
        content.frame = g.bounds; content.autoresizingMask = [.width, .height]
        g.contentView = content
        return (g, true)
    }
    let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    fx.material = .hudWindow; fx.blendingMode = .behindWindow; fx.state = .active
    let mask = NSImage(size: NSSize(width: radius * 2 + 2, height: radius * 2 + 2), flipped: false) { rect in
        NSColor.black.setFill(); NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill(); return true
    }
    mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius); mask.resizingMode = .stretch
    fx.maskImage = mask
    content.frame = fx.bounds; content.autoresizingMask = [.width, .height]
    fx.addSubview(content)
    return (fx, false)
}

// MARK: - Panel kontrol di layar utama

/// Lingkaran posisi jari + cincin hitung mundur yang tampil selama Touch Bar ditahan (sebelum panel muncul).
final class HoldDotView: NSView {
    var progress: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        ctx.setFillColor(rgb(0.04, 0.04, 0.05, 0.55)); ctx.fillEllipse(in: CGRect(x: c.x - 24, y: c.y - 24, width: 48, height: 48))
        ctx.setFillColor(rgb(1, 1, 1, 0.22)); ctx.fillEllipse(in: CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22))
        ctx.setStrokeColor(rgb(1, 1, 1, 0.95)); ctx.setLineWidth(2); ctx.strokeEllipse(in: CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22))
        ctx.setFillColor(rgb(1, 1, 1, 1)); ctx.fillEllipse(in: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
        ctx.setStrokeColor(rgb(1.0, 0.62, 0.25, 1)); ctx.setLineWidth(3); ctx.setLineCap(.round)
        ctx.addArc(center: c, radius: 19, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * progress, clockwise: true); ctx.strokePath()
    }
}

final class ControlPanelView: NSView {
    weak var owner: DecorView?
    var scale: CGFloat = 1

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        owner?.drawPanel(ctx, scale: scale)
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        owner?.panelClick(CGPoint(x: p.x / scale, y: p.y / scale))
    }
    override func mouseUp(with event: NSEvent) { owner?.panelRelease() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
}

// MARK: - Permainan & Tamagotchi

extension DecorView {
    /// Tangkap suara sistem hanya saat Neon Equalizer benar-benar tampil (hemat daya, indikator mikrofon tidak menyala sia-sia).
    func syncAudio() {
        if mode == .animation && theme == .equalizer && !paused { AudioCapture.shared.start() } else { AudioCapture.shared.stop() }
    }

    func enterMode(_ m: Mode) {
        defer { syncAudio() }
        catScale = m == .runner ? 0.72 : 1
        gState = 0; gScore = 0; gLock = 0; holdIdx = -1
        switch m {
        case .control: refreshLevels()
        case .runner: resetRunner()
        case .asteroid: resetAsteroid()
        case .pet: loadPet()
        default: break
        }
    }

    func stepMode(_ dt: CGFloat) {
        gLock = max(0, gLock - dt)
        switch mode {
        case .runner: stepRunner(dt)
        case .asteroid: stepAsteroid(dt)
        case .pet: stepPet(dt)
        default: break
        }
    }

    func handleGame(_ event: NSEvent) {
        for touch in event.touches(matching: [.began, .moved], in: self) {
            let isBegan = touch.phase == .began
            let p = touch.location(in: self)
            if p.x < slot + 2 { if isBegan && !launching { setMode(.animation) }; continue }
            guard !launching else { continue }
            switch mode {
            case .runner: if isBegan { runnerTap() }
            case .asteroid: asTarget = min(max(p.y, 4), H - 4); if isBegan { asteroidTap() }
            case .pet: if isBegan { petTouch(p) }
            default: break
            }
        }
    }

    // MARK: Cameo otomatis (kejutan langka, muncul sendiri di tiap tema animasi)

    private static var spriteCache: [String: CGImage] = [:]

    private func spriteImage(_ e: String) -> CGImage? {
        if let g = DecorView.spriteCache[e] { return g }
        let sc: CGFloat = 3
        guard let c = CGContext(data: nil, width: Int(28 * sc), height: Int(28 * sc), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: sc, y: sc)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let str = NSAttributedString(string: e, attributes: [.font: NSFont.systemFont(ofSize: 22)])
        let z = str.size(); str.draw(at: NSPoint(x: 14 - z.width / 2, y: 14 - z.height / 2))
        NSGraphicsContext.restoreGraphicsState()
        let img = c.makeImage()
        if let img { DecorView.spriteCache[e] = img }
        return img
    }

    /// Hiu gambar sendiri (menghadap kanan): badan ramping bergradasi, perut putih, sirip punggung & dada, ekor bergoyang, insang, mata, mulut bergigi.
    private func drawShark(_ ctx: CGContext, mouth m: CGFloat = 0) {
        let sw = sin(t * 7) * 0.32
        ctx.saveGState(); ctx.scaleBy(x: 0.92, y: 0.92)
        // ekor (berayun di pangkalnya)
        ctx.saveGState(); ctx.translateBy(x: -19, y: 0); ctx.rotate(by: sw)
        ctx.move(to: CGPoint(x: 1, y: 2)); ctx.addQuadCurve(to: CGPoint(x: -11, y: 11), control: CGPoint(x: -4, y: 6))
        ctx.addQuadCurve(to: CGPoint(x: -6, y: 0), control: CGPoint(x: -8, y: 5))
        ctx.addQuadCurve(to: CGPoint(x: -9, y: -7), control: CGPoint(x: -8, y: -4))
        ctx.addQuadCurve(to: CGPoint(x: 1, y: -2), control: CGPoint(x: -3, y: -5)); ctx.closePath()
        ctx.setFillColor(rgb(0.30, 0.40, 0.55)); ctx.fillPath(); ctx.restoreGState()
        // sirip punggung
        ctx.move(to: CGPoint(x: 3, y: 5.5)); ctx.addQuadCurve(to: CGPoint(x: -5, y: 14), control: CGPoint(x: 0, y: 11))
        ctx.addQuadCurve(to: CGPoint(x: -10, y: 4), control: CGPoint(x: -7, y: 9)); ctx.closePath()
        ctx.setFillColor(rgb(0.28, 0.38, 0.52)); ctx.fillPath()
        // badan
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 25, y: -0.5))
        body.addCurve(to: CGPoint(x: 6, y: 7.5), control1: CGPoint(x: 22, y: 4), control2: CGPoint(x: 14, y: 7.5))
        body.addCurve(to: CGPoint(x: -19, y: 1.6), control1: CGPoint(x: -4, y: 7.5), control2: CGPoint(x: -13, y: 4))
        body.addLine(to: CGPoint(x: -19, y: -1.6))
        body.addCurve(to: CGPoint(x: 6, y: -6.5), control1: CGPoint(x: -13, y: -4), control2: CGPoint(x: -4, y: -6.5))
        body.addCurve(to: CGPoint(x: 25, y: -0.5), control1: CGPoint(x: 14, y: -6.5), control2: CGPoint(x: 22, y: -4)); body.closeSubpath()
        ctx.saveGState(); ctx.addPath(body); ctx.clip()
        ctx.drawLinearGradient(cachedGradient([rgb(0.92, 0.95, 0.98), rgb(0.80, 0.86, 0.92), rgb(0.40, 0.52, 0.66), rgb(0.24, 0.33, 0.47)], [0, 0.38, 0.62, 1]),
                               start: CGPoint(x: 0, y: -7), end: CGPoint(x: 0, y: 8), options: [])
        ctx.setFillColor(rgb(1, 1, 1, 0.22)); ctx.fillEllipse(in: CGRect(x: -6, y: 3.2, width: 18, height: 2.2))   // kilau di punggung
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(0.15, 0.22, 0.34, 0.55)); ctx.setLineWidth(0.5); ctx.addPath(body); ctx.strokePath()
        // sirip dada
        ctx.move(to: CGPoint(x: 8, y: -4.5)); ctx.addQuadCurve(to: CGPoint(x: -4, y: -12), control: CGPoint(x: 4, y: -9))
        ctx.addQuadCurve(to: CGPoint(x: 0, y: -4), control: CGPoint(x: -3, y: -7)); ctx.closePath()
        ctx.setFillColor(rgb(0.36, 0.47, 0.62)); ctx.fillPath()
        // insang
        ctx.setStrokeColor(rgb(0.15, 0.22, 0.34, 0.6)); ctx.setLineWidth(0.55)
        for k in 0..<3 { let gx = 9 - CGFloat(k) * 2.4; ctx.move(to: CGPoint(x: gx, y: 3.4)); ctx.addQuadCurve(to: CGPoint(x: gx - 0.4, y: -2.6), control: CGPoint(x: gx - 1.6, y: 0.4)) }
        ctx.strokePath()
        // mulut & gigi
        ctx.setStrokeColor(rgb(0.1, 0.13, 0.2)); ctx.setLineWidth(0.7)
        ctx.move(to: CGPoint(x: 24.2, y: -1.8)); ctx.addQuadCurve(to: CGPoint(x: 15, y: -3.2), control: CGPoint(x: 20, y: -4.2)); ctx.strokePath()
        ctx.setFillColor(rgb(1, 1, 1))
        for k in 0..<5 {
            let u = CGFloat(k) / 4, tx = 23.2 - u * 7.4, ty = -2.0 - u * 1.1 - sin(u * .pi) * 0.7
            ctx.move(to: CGPoint(x: tx, y: ty)); ctx.addLine(to: CGPoint(x: tx - 0.9, y: ty)); ctx.addLine(to: CGPoint(x: tx - 0.45, y: ty - 1.5)); ctx.closePath()
        }
        ctx.fillPath()
        // mulut terbuka (menelan ikan)
        if m > 0.02 {
            let ang = m * 0.62, hinge = CGPoint(x: 15, y: -3.2), ux: CGFloat = 25.4, uy: CGFloat = -0.6
            func rot(_ x: CGFloat, _ y: CGFloat) -> CGPoint { let dx = x - hinge.x, dy = y - hinge.y; return pt(hinge.x + dx * cos(ang) + dy * sin(ang), hinge.y - dx * sin(ang) + dy * cos(ang)) }
            let lower = rot(24.4, -2.4), lowerB = rot(23, -5.6), lowerC = rot(15, -6.2)
            sFill(ctx, rgb(0.42, 0.04, 0.1), sPath { w in w.move(to: hinge); w.addLine(to: pt(ux, uy)); w.addLine(to: lower); w.closeSubpath() })
            sFill(ctx, rgb(0.95, 0.4, 0.5), sPath { w in w.move(to: pt(hinge.x + 2, hinge.y)); w.addQuadCurve(to: pt(lower.x - 4, lower.y + 0.6), control: pt(18, (hinge.y + lower.y) / 2 + 1)); w.addLine(to: pt(hinge.x + 2, hinge.y - 0.5)); w.closeSubpath() })
            let jaw = sPath { w in w.move(to: hinge); w.addLine(to: lower); w.addLine(to: lowerB); w.addLine(to: lowerC); w.closeSubpath() }
            sGrad(ctx, jaw, [rgb(0.96, 0.98, 1), rgb(0.78, 0.85, 0.92)], [0, 1], pt(0, -2), pt(0, -8), outline: rgb(0.15, 0.22, 0.34, 0.55))
            ctx.setFillColor(rgb(1, 1, 1))
            for k in 0..<6 {
                let u = CGFloat(k) / 5, ux2 = 24.4 - u * 8.4
                ctx.move(to: pt(ux2, uy - 0.4 - u * 2.4)); ctx.addLine(to: pt(ux2 - 1.1, uy - 0.4 - u * 2.4)); ctx.addLine(to: pt(ux2 - 0.5, uy - 2.4 - u * 2.4)); ctx.closePath()   // gigi atas
                let lp = rot(ux2, -2.5 - u * 0.7)
                ctx.move(to: pt(lp.x, lp.y)); ctx.addLine(to: pt(lp.x - 1.1, lp.y)); ctx.addLine(to: pt(lp.x - 0.5, lp.y + 2.3)); ctx.closePath()   // gigi bawah
            }
            ctx.fillPath()
        }
        // mata
        ctx.setFillColor(rgb(0.02, 0.03, 0.06)); ctx.fillEllipse(in: CGRect(x: 15.2, y: 1.6, width: 2.8, height: 2.8))
        ctx.setFillColor(rgb(1, 1, 1, 0.95)); ctx.fillEllipse(in: CGRect(x: 16.2, y: 2.9, width: 0.9, height: 0.9))
        ctx.restoreGState()
    }

    /// Lampu disko: sorot berputar dari bola disko + petak warna berkedip di seluruh Touch Bar.
    private func drawDisco(_ ctx: CGContext, _ c: CGFloat) {
        let k = sstep(0, 0.8, c) * (1 - sstep(16.6, 17.4, c))
        guard k > 0.02 else { return }
        ctx.saveGState(); ctx.setBlendMode(.plusLighter)
        let step = Int(c * 5.5)
        let cw: CGFloat = 26
        for i in 0..<Int(W / cw) + 1 {
            let h = (i &* 73856093) ^ (step &* 19349663), v = abs(h) % 100
            if v < 38 { ctx.setFillColor(hsb(CGFloat(abs(h >> 5) % 100) / 100, 0.9, 1, 0.20 * k)); ctx.fill(CGRect(x: CGFloat(i) * cw, y: 0, width: cw, height: H)) }
        }
        let bx = W / 2, by = H + 4
        for b in 0..<9 {
            let a = c * (b % 2 == 0 ? 1.3 : -1.7) + CGFloat(b) * 0.7
            let tx = bx + sin(a) * W * 0.55, w = 16 + 10 * abs(cos(a * 0.7))
            ctx.move(to: CGPoint(x: bx - 2, y: by)); ctx.addLine(to: CGPoint(x: tx - w, y: 0)); ctx.addLine(to: CGPoint(x: tx + w, y: 0)); ctx.addLine(to: CGPoint(x: bx + 2, y: by)); ctx.closePath()
            ctx.setFillColor(hsb(c * 0.25 + CGFloat(b) * 0.13, 0.85, 1, 0.16 * k)); ctx.fillPath()
        }
        if Int(c * 11) % 7 == 0 { ctx.setFillColor(rgb(1, 1, 1, 0.12 * k)); ctx.fill(bounds) }   // strobe tipis
        for q in 0..<16 {   // kilau bintang kecil
            let sx = CGFloat(abs((q &* 7919) ^ (step &* 104729)) % 1000) / 1000 * W, sy = CGFloat(abs((q &* 131) ^ (step &* 31)) % 100) / 100 * H
            ctx.setFillColor(rgb(1, 1, 1, 0.85 * k)); ctx.fill(CGRect(x: sx - 0.7, y: sy - 0.7, width: 1.4, height: 1.4))
        }
        ctx.restoreGState()
    }

    // MARK: Cameo otomatis v2 (koreografi per tema, muncul sendiri secara acak, jarang)

    private struct Spr { var e: String; var x: CGFloat; var y: CGFloat; var size: CGFloat = 22; var flip = false; var rot: CGFloat = 0; var a: CGFloat = 1; var sx: CGFloat = 1; var sy: CGFloat = 1; var p: CGFloat = 0 }

    private func bit(_ n: Int) -> Bool { cameoAux & (1 << n) != 0 }
    private func setBit(_ n: Int) { cameoAux |= (1 << n) }
    private func cameoSprite(_ id: String, _ c: CGFloat) -> Spr? { cameoSprites(c).first { $0.e == id } }

    private func drawSprite(_ ctx: CGContext, _ sp: Spr) {
        if sp.e == "FLASH" { ctx.setFillColor(rgb(1, 1, 1, sp.a)); ctx.fill(bounds); return }
        if sp.e == "DISCO" { drawDisco(ctx, sp.p); return }
        if sp.e == "TRAIL" { drawUnicornTrail(ctx, sp.p, sp.a); return }
        if sp.e.count > 2 && sp.e.unicodeScalars.allSatisfy({ $0.isASCII }) {   // karakter vektor buatan sendiri
            guard sp.x > -130, sp.x < W + 130 else { return }
            spriteT = t
            ctx.saveGState(); ctx.setAlpha(sp.a)
            ctx.translateBy(x: sp.x, y: sp.y); ctx.rotate(by: sp.rot)
            ctx.scaleBy(x: (sp.flip ? -1 : 1) * sp.sx * sp.size / 30, y: sp.sy * sp.size / 30)
            if sp.e.hasPrefix("BURST|") { drawBurst(ctx, String(sp.e.dropFirst(6)), sp.p, rgb(1, 0.9, 0.25)) } else {
                switch sp.e {
                case "SHARK": drawShark(ctx, mouth: sp.p)
                case "PBLOB": drawParadeBlob(ctx)
                case "POCTO": drawParadeOcto(ctx)
                case "PTURTLE": drawParadeTurtle(ctx)
                case "PANGLER": drawParadeAngler(ctx, mouth: sp.p)
                case "FISH0": drawSmallFish(ctx, hue: 0.06)
                case "FISH1": drawSmallFish(ctx, hue: 0.55)
                case "FISH2": drawSmallFish(ctx, hue: 0.14)
                case "UNICORNF": drawUnicorn(ctx, flying: true)
                case "SUN": drawSun(ctx, 7)
                case "RRINGS": drawRainbowRings(ctx)
                case "WITCH": drawWitch(ctx)
                case "CIRCLE": drawMagicCircle(ctx, sp.p)
                case "PHOENIX": drawPhoenix(ctx)
                case "FAIRY": drawFairy(ctx)
                case "FLOWER": drawFlower(ctx, sp.p)
                case "BFLY": drawSmallButterfly(ctx, hue: sp.p)
                case "DEER": drawDeer(ctx, rudolph: false)
                case "DEERR": drawDeer(ctx, rudolph: true)
                case "SLEIGH": drawSleigh(ctx)
                case "GIFT": drawGift(ctx, hue: sp.p)
                case "ASTRO": drawAstronaut(ctx)
                case "EARTH": drawEarth(ctx)
                case "DOLPHIN": drawDolphin(ctx)
                case "DANCER": drawDancer(ctx)
                case "DANCERF": drawDancerF(ctx)
                case "BALL": drawDiscoBall(ctx)
                case "MOUSE": drawMouse(ctx, mood: Int(sp.p))
                case "HAMMER": drawHammer(ctx, angle: sp.p)
                case "DIZZY": drawDizzy(ctx)
                default: break
                }
            }
            ctx.restoreGState(); return
        }
        guard let img = spriteImage(sp.e), sp.x > -40, sp.x < W + 40 else { return }
        ctx.saveGState(); ctx.setAlpha(sp.a)
        ctx.translateBy(x: sp.x, y: sp.y); ctx.rotate(by: sp.rot); ctx.scaleBy(x: (sp.flip ? -1 : 1) * sp.size / 22, y: sp.size / 22)
        ctx.draw(img, in: CGRect(x: -14, y: -14, width: 28, height: 28))
        ctx.restoreGState()
    }

    /// Kucing punya 2 cameo: 0 = saga tikus bandel, 1 = kucing putih datang. Tema lain 1 cameo. Muncul acak & sangat jarang.
    private func beginCameo() {
        cameoT = 0.001; cameoX = 0; cameoAux = 0; cameoP = 0; loveEnd = false; sagaPhase = 0; sagaT = 0; catSquash = 1
        cameoVar = (theme == .kucing || theme == .akuarium) ? Int.random(in: 0..<2) : 0
        if forceParade, theme == .akuarium { cameoVar = 1; forceParade = false }   // akuarium: 0 = hiu, 1 = iring-iringan tokoh orisinal
        if theme == .kucing {
            if cameoVar == 0 { mouseX = min(W - 170, max(rnd(0.22, 0.4) * W, catX + 150)); sparkles(x: mouseX, y: 10, n: 12) }
            else { loveM = rnd(0.42, 0.62) * W }
        }
    }

    private func cameoDur() -> CGFloat {
        switch theme {
        case .kucing: return 120
        case .akuarium: return cameoVar == 1 ? 11 : 17
        case .langitMalam: return 20
        case .pelangi: return 16
        case .kunangKunang: return 22
        case .aurora: return 14
        case .luarAngkasa: return 16
        case .equalizer: return 18
        case .sunset: return 15
        }
    }

    // --- pose bersama ---

    private func unicornPose(_ c: CGFloat) -> (x: CGFloat, y: CGFloat, s: CGFloat, flip: Bool, rot: CGFloat, front: Bool) {
        let cx = W / 2, mid = H / 2, rx: CGFloat = 125, ry: CGFloat = 8, o0: CGFloat = 2.8, o1: CGFloat = 12.2
        if c < o0 { let u = sstep(0, 1, c / o0); return (-50 + (cx - rx + 50) * u, mid + sin(c * 3) * 2, 1, false, 0.05, true) }
        if c <= o1 {
            let th = CGFloat.pi + 4 * CGFloat.pi * (c - o0) / (o1 - o0), z = sin(th)
            let slope = (ry * cos(th)) / (-rx * (abs(z) < 0.05 ? 0.05 * (z < 0 ? -1 : 1) : z))
            return (cx + rx * cos(th), mid + ry * z, 1 - 0.24 * z, z > 0, max(-0.45, min(0.45, atan(slope) * 0.8)), z < 0)
        }
        let u = sstep(0, 1, (c - o1) / 3.8)
        return (cx - rx + (W + 80 - (cx - rx)) * u, mid + sin(c * 3) * 2, 1, false, 0.05, true)
    }

    private func drawUnicornTrail(_ ctx: CGContext, _ c: CGFloat, _ alpha: CGFloat) {
        ctx.saveGState(); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for b in 0..<6 {
            let off = (CGFloat(b) - 2.5) * 1.15
            ctx.setStrokeColor(hsb(CGFloat(b) / 6 * 0.82, 0.75, 1, 0.8 * alpha)); ctx.setLineWidth(1.3)
            var started = false
            for k in 0..<22 {
                let tt = c - CGFloat(k) * 0.045; if tt < 0 { break }
                let q = unicornPose(tt)
                if abs(q.x - unicornPose(tt + 0.045).x) > 60 { started = false; continue }
                let pnt = CGPoint(x: q.x - 12 * q.s * (q.flip ? -1 : 1), y: q.y + off + 2)
                if !started { ctx.move(to: pnt); started = true } else { ctx.addLine(to: pnt) }
            }
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func fairyBase(_ c: CGFloat) -> CGPoint {
        let cx = W * 0.5 + 20, mid = H / 2
        let wB = sstep(6, 8, c) * (1 - sstep(14, 16, c))
        var x: CGFloat
        if c < 7 { x = W + 40 + (cx - (W + 40)) * sstep(0, 7, c) }
        else if c < 15 { x = cx }
        else { x = cx - (cx + 100) * pow((c - 15) / 7, 1.25) }
        x += cos(c * 3.3) * 15 * (1 - wB) + cos(c * 1.7) * 38 * wB
        let y = mid + 1 + sin(c * 3.3) * 8 * (1 - wB) + sin(c * 1.7) * 7 * wB + sin(c * 0.9) * 2
        return CGPoint(x: x, y: y)
    }

    private func santaPose(_ c: CGFloat) -> (gx: CGFloat, gy: CGFloat, k: CGFloat) {
        let s = 0.28 + 0.6 * sin(.pi * min(c, 14) / 14), k = s / 0.88
        return (-110 + (W + 220) * c / 14, H * 0.5 + (1 - k) * H * 0.12 + sin(c * 1.6) * 2 * k, k)
    }

    // --- daftar sprite per tema (urutan = urutan gambar, dari belakang ke depan) ---

    private func cameoSprites(_ c: CGFloat) -> [Spr] {
        let mid = H / 2, cx = W / 2
        switch theme {
        case .kucing:
            if cameoVar == 1 {
                if cameoP > 0, c - cameoP - 8 >= 1.2, c - cameoP - 8 < 6 { return [Spr(e: "💕", x: (catX + cameoX) / 2, y: 24 + sin(c * 4) * 2, size: 12)] }
                return []
            }
            let ph = sagaPhase, st = sagaT
            var out: [Spr] = []
            var mood: CGFloat = ph == 0 || ph == 4 ? 0 : (ph == 1 ? (st < 0.55 ? 0 : 1) : (ph == 2 ? 2 : 3))
            var sy: CGFloat = 1
            if ph == 1 && st >= 0.55 { sy = 0.28 } else if ph == 2 { sy = min(1, 0.28 + st * 3.5) }
            var mx = mouseX, my: CGFloat = 3.2, flip = false
            if ph == 2 {   // meledek lalu melompati kucing
                flip = st < 1.3
                if st > 1.3 { let u = min(1, (st - 1.3) / 0.8); mx = (mouseX) + (catX - 24 - mouseX) * u; my = 3.2 + sin(u * .pi) * 14; flip = false; mood = 3 }
            }
            if ph == 3 { mx = catX - 24; mood = 3 }
            if ph == 4 { mood = 0 }
            if ph == 0 || ph == 4 { my += abs(sin(c * 22)) * 1.1 }
            out.append(Spr(e: "MOUSE", x: mx, y: my, size: 26, flip: flip, sy: sy, p: mood))
            if ph == 3 || ph == 4 {
                var ang: CGFloat = 0.9 + sin(c * 14) * 0.15
                if ph == 3 { ang = st < 0.55 ? -0.2 + (st / 0.55) * 1.1 : (st < 0.7 ? 0.9 - ((st - 0.55) / 0.15) * 2.4 : -1.5 + sin(st * 20) * 0.05) }
                out.append(Spr(e: "HAMMER", x: mx + 4, y: my + 5, size: 26, p: ang))
            }
            if ph == 1 && st >= 0.55 { out.append(Spr(e: "DIZZY", x: mx, y: 11, size: 26)) }
            if ph == 3 && st >= 0.55 && st < 2.2 { out.append(Spr(e: "DIZZY", x: catX, y: 17, size: 26)) }
            if ph == 1 && st >= 0.55 && st < 1.4 { out.append(Spr(e: "BURST|POW!", x: mx - 4, y: 19, size: 28, p: 0.7 + 0.5 * sin(min(1, (st - 0.55) / 0.3) * .pi / 2))) }
            if ph == 2 && st >= 0.5 && st < 1.6 { out.append(Spr(e: "BURST|NYAH!", x: mx + 6, y: 19, size: 28, p: 0.8)) }
            if ph == 3 && st >= 0.55 && st < 1.4 { out.append(Spr(e: "BURST|BONK!", x: catX, y: 19, size: 28, p: 0.7 + 0.5 * sin(min(1, (st - 0.55) / 0.3) * .pi / 2))) }
            return out

        case .pelangi:
            let u = unicornPose(c), sunA = sstep(0.5, 2.4, c) * (1 - sstep(14, 16, c))
            var out: [Spr] = [Spr(e: "RRINGS", x: cx, y: mid, size: 30, a: sunA * 0.9), Spr(e: "TRAIL", x: 0, y: 0, a: min(1, c / 1.5) * (1 - sstep(14, 16, c)), p: c)]
            let uni = Spr(e: "UNICORNF", x: u.x, y: u.y, size: 20 * u.s, flip: u.flip, rot: u.rot)
            let sun = Spr(e: "SUN", x: cx, y: mid, size: 30 * (0.55 + 0.45 * sunA), a: sunA)
            if u.front { out += [sun, uni] } else { out += [uni, sun] }
            return out

        case .akuarium:
            let sx = W + 50 - (W + 100) * c / 17, sy = mid + sin(c * 1.5) * 4
            if cameoVar == 1 { return paradeSprites(c) }
            let d0: [CGFloat] = [90, 200, 310]
            var out: [Spr] = [], mouth: CGFloat = 0
            for i in 0..<3 {
                let fx = W + 50 - d0[i] - 38 * c, dn = sx - 24 - fx
                if dn > 1 {
                    let zig = mid + sin(c * 2.6 + CGFloat(i) * 2) * 8, fy = zig + (sy - zig) * sstep(60, 15, dn)
                    out.append(Spr(e: "FISH\(i)", x: fx, y: fy, size: 28, flip: true, rot: cos(c * 2.6 + CGFloat(i) * 2) * 0.25, a: sstep(0, 0.9, c)))
                }
                let m: CGFloat = dn > 40 ? 0 : dn > 14 ? (40 - dn) / 26 : dn > -2 ? 1 : dn > -16 ? (dn + 16) / 14 : 0
                mouth = max(mouth, m)
            }
            out.append(Spr(e: "SHARK", x: sx, y: sy, size: 30, flip: true, rot: sin(c * 1.5) * 0.05 + cos(c * 1.5) * 0.04, p: mouth))
            return out

        case .langitMalam:
            let hoverX = W * 0.40, circleX = W * 0.60
            var wx: CGFloat
            if c < 6 { wx = -40 + (hoverX + 40) * (1 - pow(1 - c / 6, 3)) }
            else if c < 11.5 { wx = hoverX + sin(c * 1.5) * 3 }
            else { wx = hoverX + (W - hoverX + 90) * pow((c - 11.5) / 8, 1.7) }
            let sp = sstep(6.4, 8.6, c)
            var out: [Spr] = []
            let prog = sstep(8.4, 9.6, c) * (1 - sstep(13, 14.5, c))
            if prog > 0.01 { out.append(Spr(e: "CIRCLE", x: circleX, y: 5, size: 30, p: prog)) }
            if c > 9.6 && c < 19 {
                let rise = sstep(9.6, 11.6, c), tt = max(0, c - 11.5)
                let px = circleX + pow(tt / 6.5, 1.3) * (W - circleX + 100), py = 6 + rise * (mid - 2) + (c > 11.5 ? sin(tt * 2.2) * 6 : 0)
                out.append(Spr(e: "PHOENIX", x: px, y: py, size: 30 * rise, rot: sin(tt * 2.2) * 0.12))
            }
            out.append(Spr(e: "WITCH", x: wx, y: H * 0.52 + sin(c * 2.2) * 3, size: 26 * (1 + 0.16 * sin(sp * .pi)), rot: 0.08 + sp * 4 * .pi))
            if c > 8.5 && c < 9.1 { out.append(Spr(e: "FLASH", x: 0, y: 0, a: 0.4 * (1 - (c - 8.5) / 0.6))) }
            return out

        case .kunangKunang:
            let b = fairyBase(c), b1 = fairyBase(c + 0.03), b0 = fairyBase(c - 0.03)
            let vx = b1.x - b0.x, vy = b1.y - b0.y
            var out: [Spr] = []
            let g = sstep(7.3, 10, c) * (1 - sstep(16, 18.5, c)), fx = W * 0.5 + 20
            if g > 0.01 { out.append(Spr(e: "FLOWER", x: fx, y: 2, size: 30, p: g)) }
            if c > 11.2 {
                for k in 0..<7 {
                    let tau = c - 11.2, kk = CGFloat(k), dirx: CGFloat = k % 2 == 0 ? 1 : -1
                    let bx = fx + dirx * (10 + 16 * kk) * tau * 0.55 + sin(tau * 3 + kk) * 6
                    let by = min(H - 4, 16 + (CGFloat(k % 3) * 3 + 4) * tau * 0.4 + sin(tau * 4 + kk * 1.3) * 4)
                    out.append(Spr(e: "BFLY", x: bx, y: by, size: 54, a: (1 - sstep(17, 19.5, c)) * sstep(0, 0.6, tau), p: 0.05 + kk * 0.13))
                }
            }
            out.append(Spr(e: "FAIRY", x: b.x, y: b.y, size: 27, flip: vx < 0, rot: max(-0.5, min(0.5, atan2(vy, abs(vx) + 4) * 0.7)) * (vx < 0 ? -1 : 1)))
            return out

        case .aurora:
            let a = santaPose(c), ds = a.k
            var out: [Spr] = []
            // hadiah jatuh dari kereta
            for k in 0..<3 {
                let t0 = 6.2 + CGFloat(k) * 0.55, tau = c - t0
                if tau > 0 {
                    let q = santaPose(t0), gx0 = q.gx - 52 * q.k * 26 / 26, gy0 = q.gy
                    let y = gy0 - 0.5 * 170 * tau * tau, land = sqrt(2 * max(0.1, gy0 - 4) / 170)
                    out.append(Spr(e: "GIFT", x: gx0, y: max(4, y), size: 26 * q.k, a: tau < land ? 1 : 1 - sstep(land, land + 0.5, tau), p: 0.02 + CGFloat(k) * 0.3))
                }
            }
            out.append(Spr(e: "DEERR", x: a.gx, y: a.gy, size: 26 * ds))
            out.append(Spr(e: "DEER", x: a.gx - 22 * ds, y: a.gy + sin(c * 9) * 0.8 * ds, size: 26 * ds))
            out.append(Spr(e: "SLEIGH", x: a.gx - 52 * ds, y: a.gy - 1 * ds, size: 28 * ds))
            if c > 5.8 && c < 8.2 { out.append(Spr(e: "BURST|HO HO HO!", x: a.gx - 52 * ds - 46 * ds, y: mid + 2, size: 30, p: (0.75 + 0.25 * sin(c * 12)) * min(1, (c - 5.8) / 0.3) * (1 - sstep(7.8, 8.2, c)))) }
            return out

        case .luarAngkasa:
            let hoverX = W * 0.45
            var ax: CGFloat, rot: CGFloat
            if c < 6 { ax = -40 + (hoverX + 40) * sstep(0, 6, c); rot = sin(c * 0.8) * 0.45 * (1 - sstep(4, 6, c)) }
            else if c < 11 { ax = hoverX + sin(c * 1.2) * 2; rot = sin(c * 1.3) * 0.06 }
            else { ax = hoverX + (W - hoverX + 90) * pow((c - 11) / 5, 1.6); rot = (c - 11) * 1.1 }
            let ey = -34 + 24 * sstep(4, 7.5, c) - 24 * sstep(13, 16, c)
            var out: [Spr] = [Spr(e: "EARTH", x: hoverX + 72, y: ey, size: 30)]
            out.append(Spr(e: "ASTRO", x: ax, y: mid + (c < 6 ? sin(c * 0.9) * 4 : sin(c * 1.1) * 1.5), size: 24, rot: rot))
            if c > 8.8 && c < 9.8 { out.append(Spr(e: "BURST|CLICK!", x: hoverX + 30, y: H - 9, size: 24, p: 0.9)) }
            if c > 8.8 && c < 9.3 { out.append(Spr(e: "FLASH", x: 0, y: 0, a: 0.85 * (1 - (c - 8.8) / 0.5))) }
            return out

        case .equalizer:
            let lift = sstep(0, 0.8, c) * (1 - sstep(16.6, 17.4, c))
            let base = cx + sin(c * 1.5) * 30, pairX = cx - 9, join = sstep(6.5, 8, c) * (1 - sstep(15, 16, c))
            let mx = base + (pairX - base) * join, my = mid - 28 * (1 - lift) - 1
            var out: [Spr] = [Spr(e: "DISCO", x: 0, y: 0, p: c), Spr(e: "BALL", x: cx, y: H + 6 - 14 * lift, size: 30)]
            out.append(Spr(e: "DANCER", x: mx, y: my, size: 22))
            let wa = sstep(7.5, 8.2, c) * (1 - sstep(15.5, 16.5, c))
            if wa > 0.01 {
                let ang = 4 * CGFloat.pi * sstep(10.5, 12.5, c)
                out.append(Spr(e: "DANCERF", x: mx + 17.8, y: my, size: 22, flip: true, a: wa, sx: cos(ang)))
            }
            for k in 0..<3 { out.append(Spr(e: "🎶", x: cx + (k == 0 ? -46 : k == 1 ? 50 : 82), y: (c * 14 + CGFloat(k) * 11).truncatingRemainder(dividingBy: H), size: 11, a: lift * 0.9)) }
            return out

        case .sunset:
            let sizes: [CGFloat] = [11, 18, 9, 15, 12, 20], xs: [CGFloat] = [0.14, 0.34, 0.5, 0.66, 0.8, 0.92]
            for k in 0..<6 {
                let st = 0.6 + CGFloat(k) * 2.3, u = (c - st) / 1.7
                if u >= 0 && u <= 1 {
                    let size = sizes[k], amp = H - 6 - size * 0.25
                    return [Spr(e: "DOLPHIN", x: xs[k] * W - 60 + 119 * u, y: 3 + sin(u * .pi) * amp, size: size, rot: atan2(cos(u * .pi) * amp * .pi, 119 * 0.9))]
                }
            }
            return []
        }
    }

    // --- logika waktu (partikel, kejadian, saga kucing) ---

    private func stepCameo(_ dt: CGFloat) {
        cameoT += dt
        let c = cameoT, mid = H / 2, cx = W / 2
        switch theme {
        case .kucing: if cameoVar == 0 { stepSaga(dt, c) } else { stepWhiteCat(dt, c) }

        case .pelangi:
            let u = unicornPose(c)
            if rnd(0, 1) < dt * 40 { sparkles(x: u.x - 16 * u.s * (u.flip ? -1 : 1), y: u.y + rnd(-6, 6), n: 1) }
            if !bit(0) && c > 1.5 { setBit(0); sparkles(x: cx, y: mid, n: 26) }

        case .langitMalam:
            if let w = cameoSprite("WITCH", c) {
                if rnd(0, 1) < dt * 34 { sparkles(x: w.x - 26 + rnd(-8, 4), y: w.y - 6 + rnd(-6, 6), n: 1) }
                if c > 6.4 && c < 8.6 && rnd(0, 1) < dt * 60 { let a = rnd(0, 6.28); sparkles(x: w.x + cos(a) * 18, y: w.y + sin(a) * 12, n: 1) }
            }
            if c > 8.6 && !bit(0) { setBit(0); sparkles(x: W * 0.6, y: 6, n: 40) }
            if let ph = cameoSprite("PHOENIX", c), c > 10 {
                if !bit(1) { setBit(1); sparkles(x: ph.x, y: ph.y, n: 30) }
                if rnd(0, 1) < dt * 50 { sparkles(x: ph.x - 22 + rnd(-8, 6), y: ph.y + rnd(-8, 8), n: 1) }
            }

        case .akuarium:
            if cameoVar == 1 {   // ikan minggir saat rombongan lewat
                let px = W + 40 + 90 - paradeSpeed * c
                for i in fish.indices where abs(fish[i].x - px) < 110 { fish[i].life = 0.8 }
                break
            }
            let sx = W + 50 - (W + 100) * c / 17, sy = mid + sin(c * 1.5) * 4
            let d0: [CGFloat] = [90, 200, 310]
            for i in 0..<3 where !bit(i) {
                let fx = W + 50 - d0[i] - 38 * c, dn = sx - 24 - fx
                if dn < 1 { setBit(i); for _ in 0..<9 { particles.append(P(x: fx + rnd(-4, 4), y: sy + rnd(-5, 5), vy: rnd(14, 30), size: rnd(0.8, 2), phase: rnd(0, 6.3), life: 10, kind: 0)) }; sparkles(x: fx, y: sy, n: 6) }
            }
            for i in fish.indices where abs(fish[i].x - sx) < 80 { fish[i].life = 1.2; fish[i].vx = (fish[i].x < sx ? -1 : 1) * abs(fish[i].vx) }
            if rnd(0, 1) < dt * 4 { particles.append(P(x: sx - 20, y: sy, vy: rnd(10, 22), size: rnd(0.8, 1.8), phase: rnd(0, 6.3), life: 10, kind: 0)) }

        case .kunangKunang:
            let b = fairyBase(c)
            attractX = b.x; attractTime = 1
            if rnd(0, 1) < dt * 45 { sparkles(x: b.x + rnd(-14, 8), y: b.y + rnd(-8, 6), n: 1) }
            if c > 7.4 && !bit(0) { setBit(0); sparkles(x: cx + 20, y: 4, n: 26) }
            if c > 11.2 && !bit(1) { setBit(1); sparkles(x: cx + 20, y: 20, n: 40) }

        case .aurora:
            let a = santaPose(c)
            if rnd(0, 1) < dt * 30 { sparkles(x: a.gx - 66 * a.k + rnd(-10, 4), y: a.gy + rnd(-6, 6), n: 1) }
            if c > 6.5 && !bit(0) { setBit(0); sparkles(x: a.gx + 8 * a.k, y: a.gy + 3, n: 14) }
            for k in 0..<3 where !bit(k + 1) {
                let t0 = 6.2 + CGFloat(k) * 0.55, q = santaPose(t0), land = sqrt(2 * max(0.1, q.gy - 4) / 170)
                if c - t0 > land { setBit(k + 1); sparkles(x: q.gx - 52 * q.k, y: 5, n: 20) }
            }

        case .luarAngkasa:
            if let a = cameoSprite("ASTRO", c), rnd(0, 1) < dt * 18 { sparkles(x: a.x - 12, y: a.y - 3 + rnd(-3, 3), n: 1) }
            if c > 8.8 && !bit(0) { setBit(0); sparkles(x: W * 0.45 + 10, y: mid + 4, n: 18) }
            if c > 9.4 && !bit(1) { setBit(1); shootingStar(x: rnd(W * 0.3, W), y: H); shootingStar(x: rnd(W * 0.3, W), y: H) }
            if c > 10.4 && !bit(2) { setBit(2); shootingStar(x: rnd(W * 0.3, W), y: H) }

        case .equalizer:
            if c > 7.5 && !bit(0) { setBit(0); sparkles(x: cx + 8, y: mid, n: 30) }
            if c > 12.6 && !bit(1) { setBit(1); sparkles(x: cx + 4, y: mid + 6, n: 20) }

        case .sunset:
            let sizes: [CGFloat] = [11, 18, 9, 15, 12, 20], xs: [CGFloat] = [0.14, 0.34, 0.5, 0.66, 0.8, 0.92]
            for k in 0..<6 {
                let st = 0.6 + CGFloat(k) * 2.3, u = (c - st) / 1.7
                _ = sizes
                if u >= 0 && !bit(k * 2) { setBit(k * 2); sparkles(x: xs[k] * W - 60, y: 3, n: 6) }
                if u >= 1 && !bit(k * 2 + 1) { setBit(k * 2 + 1); sparkles(x: xs[k] * W - 60 + 119, y: 3, n: 8) }
            }
        }
        if c > cameoDur() || (theme == .kucing && loveEnd) {
            cameoT = 0; cameoX = 0; cameoAux = 0; catSquash = 1
            if theme == .kucing { chaseTime = 0; sagaPhase = 0 }
            cameoNext = rnd(310, 900) + (Bool.random() ? rnd(0, 420) : 0)
        }
    }

    private func stepWhiteCat(_ dt: CGFloat, _ c: CGFloat) {
        if cameoP == 0 {
            chaseTime = 0.4; catTarget = loveM
            if abs(catX - loveM) < 8 || c > 12 { cameoP = c; cameoX = W + 25; catTarget = catX }
        } else {
            let lc = c - cameoP, meet = min(W - 40, catX + 46)
            chaseTime = 0.4; catTarget = catX
            if lc < 8 && cameoX > meet && !loveEnd { cameoX = max(meet, cameoX - 70 * dt); if cameoX <= meet { cameoP = c - 8; sparkles(x: cameoX, y: 12, n: 10) } }
            let love = c - cameoP - 8
            if love >= 0 && love < 5.5 { catDir = cameoX > catX ? 1 : -1; loveAcc += dt; if loveAcc > 0.25 { loveAcc = 0; hearts(x: (catX + cameoX) / 2, y: 20, n: 1) } }
            if love >= 5.5 { cameoX += 55 * dt; if cameoX > W + 30 { loveEnd = true } }
        }
    }

    /// Saga tikus bandel: dikejar → dipukul (POW!) → pusing → meledek → melompati kucing → balas memalu (BONK!) → kucing kabur dikejar.
    private func stepSaga(_ dt: CGFloat, _ c: CGFloat) {
        sagaT += dt
        if sagaPhase >= 1 && (catY > 0 || catVY > 0) { catVY -= 380 * dt; catY += catVY * dt; if catY <= 0 { catY = 0; catVY = 0 } }
        switch sagaPhase {
        case 0:
            mouseX += 95 * dt; chaseTime = 0.4; catTarget = min(W - 30, mouseX - 12)
            if (mouseX - catX < 22 && mouseX > catX) || mouseX > W - 70 {
                if mouseX > W - 70 { catX = mouseX - 20 }
                sagaPhase = 1; sagaT = 0; cameoAux = 0; catSpeed = 0; catDir = 1; chaseTime = 0
            }
        case 1:
            catSpeed = 0; catDir = 1
            if sagaT > 0.25 && !bit(0) { setBit(0); catVY = 80 }
            if sagaT > 0.55 && !bit(1) { setBit(1); sparkles(x: mouseX, y: 8, n: 18) }
            if sagaT > 2.6 { sagaPhase = 2; sagaT = 0; cameoAux = 0 }
        case 2:
            catSpeed = 0
            if sagaT > 0.55 && !bit(0) { setBit(0); sparkles(x: mouseX + 6, y: 14, n: 8) }
            if sagaT > 2.2 { sagaPhase = 3; sagaT = 0; cameoAux = 0; mouseX = catX - 24; catDir = -1 }
        case 3:
            catSpeed = 0; catDir = -1
            if sagaT > 0.7 && !bit(0) { setBit(0); catSquash = 0.3; sparkles(x: catX, y: 6, n: 20) }
            if sagaT > 2.5 { sagaPhase = 4; sagaT = 0; cameoAux = 0; catDir = 1 }
        default:
            catSquash += (1 - catSquash) * min(1, dt * 8)
            catDir = 1; catSpeed = 150; catX += 150 * dt; legPhase += catSpeed * dt * 0.45
            mouseX = catX - max(8, 24 - sagaT * 9)
            if sagaT > 0.3 && sagaT < 0.35 { sparkles(x: catX, y: 14, n: 4) }
            if catX > W + 40 { loveEnd = true }
        }
    }

    private func drawCameo(_ ctx: CGContext) {
        spriteT = t
        for sp in cameoSprites(cameoT) { drawSprite(ctx, sp) }
        if theme == .kucing, cameoVar == 1, cameoX > 0 {
            let love = cameoP > 0 ? cameoT - cameoP - 8 : -1
            let hop = love >= 1 && love < 5.5 ? abs(sin(love * 6)) * 2 : 0
            let walkingIn = love < 0, walkingOut = love >= 5.5
            let sx = catX, sd = catDir, sy = catY, ss = catSpeed, sl = legPhase
            catWhite = true; catX = cameoX
            catDir = walkingIn ? -1 : (walkingOut ? 1 : (cameoX > sx ? -1 : 1))
            catY = hop; catSpeed = (walkingIn || walkingOut) ? 45 : 0; legPhase = (walkingIn || walkingOut) ? cameoT * 12 : sl
            drawCat(ctx)
            catWhite = false; catX = sx; catDir = sd; catY = sy; catSpeed = ss; legPhase = sl
        }
    }

    // MARK: Easter egg (UFO & hujan kode, muncul acak)

    private static var glyphCache: [String: CGImage] = [:]
    private func glyphImage(_ ch: String, head: Bool) -> CGImage? {
        let key = ch + (head ? "!" : "")
        if let g = DecorView.glyphCache[key] { return g }
        let sc: CGFloat = 2
        guard let c = CGContext(data: nil, width: Int(10 * sc), height: Int(12 * sc), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: sc, y: sc)
        let ns = NSGraphicsContext(cgContext: c, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        let str = NSAttributedString(string: ch, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .bold),
            .foregroundColor: head ? NSColor.white : NSColor(red: 0.1, green: 1, blue: 0.35, alpha: 1)])
        let z = str.size(); str.draw(at: NSPoint(x: 5 - z.width / 2, y: 6 - z.height / 2))
        NSGraphicsContext.restoreGraphicsState()
        let img = c.makeImage()
        if let img { DecorView.glyphCache[key] = img }
        return img
    }

    /// UFO / hujan kode muncul sendiri pada waktu acak (bukan lagi karena ketukan).
    func startEgg() {
        eggT = 0.001; eggKind = Int.random(in: 0..<2)
        matrixCols = (0..<Int(W / 9)).map { _ in (y: rnd(0, H), v: rnd(30, 70), ch: (0..<5).map { _ in String(["0", "1", "ｱ", "ｲ", "ｳ", "ｴ", "ｵ", "ﾊ", "ﾐ", "ﾇ", "7", "9"].randomElement()!) }) }
    }

    func drawEgg(_ ctx: CGContext) {
        let e = eggT, total: CGFloat = 4.3
        let fadeIn = min(1, e / 0.25), fadeOut = min(1, (total - e) / 0.5), a = min(fadeIn, fadeOut)
        ctx.setFillColor(rgb(0, 0, 0, 0.82 * a)); ctx.fill(bounds)
        if eggKind == 0 {
            // 👽 UFO menculik layar
            let enter = min(1, e / 1.1), ease = 1 - pow(1 - enter, 3)
            let leave = max(0, (e - 3.4) / 0.9)
            let ux = W + 60 - (W / 2 + 60) * ease - leave * leave * (W + 200)
            let uy = H * 0.74 + sin(e * 6) * 1.2
            let beamOn = e > 1.2 && e < 3.3
            for k in 0..<14 {   // bintang latar melintas cepat
                let sx = (W - (CGFloat(k) * 97 + e * (120 + CGFloat(k % 4) * 60)).truncatingRemainder(dividingBy: W))
                ctx.setFillColor(rgb(1, 1, 1, 0.5 * a)); ctx.fill(CGRect(x: sx, y: CGFloat((k * 7) % 26) + 2, width: 2.5, height: 0.8))
            }
            if beamOn {
                let flick = 0.55 + 0.25 * sin(e * 40)
                ctx.saveGState()
                ctx.move(to: CGPoint(x: ux - 7, y: uy - 3)); ctx.addLine(to: CGPoint(x: ux + 7, y: uy - 3))
                ctx.addLine(to: CGPoint(x: ux + 24, y: 0)); ctx.addLine(to: CGPoint(x: ux - 24, y: 0)); ctx.closePath()
                ctx.setFillColor(rgb(0.6, 1, 0.55, 0.38 * flick * a)); ctx.fillPath(); ctx.restoreGState()
                for k in 0..<5 {   // partikel terhisap ke atas
                    let py = (e * 18 + CGFloat(k) * 6).truncatingRemainder(dividingBy: H * 0.7)
                    ctx.setFillColor(rgb(0.8, 1, 0.7, 0.8 * a)); ctx.fillEllipse(in: CGRect(x: ux + sin(e * 5 + CGFloat(k) * 2) * 9 * (1 - py / H), y: py, width: 1.8, height: 1.8))
                }
            }
            // badan UFO
            ctx.setFillColor(rgb(0.55, 0.6, 0.7, a)); ctx.fillEllipse(in: CGRect(x: ux - 18, y: uy - 4, width: 36, height: 8))
            ctx.setFillColor(rgb(0.4, 1, 0.75, 0.9 * a)); ctx.fillEllipse(in: CGRect(x: ux - 8, y: uy, width: 16, height: 10))
            ctx.setFillColor(rgb(1, 1, 1, 0.5 * a)); ctx.fillEllipse(in: CGRect(x: ux - 4, y: uy + 4, width: 4, height: 3))
            for k in -2...2 {
                let on = Int(e * 8 + CGFloat(k)) % 2 == 0
                ctx.setFillColor(on ? rgb(1, 0.9, 0.3, a) : rgb(1, 0.4, 0.4, a)); ctx.fillEllipse(in: CGRect(x: ux + CGFloat(k) * 7 - 1.4, y: uy - 2.6, width: 2.8, height: 2.8))
            }
            if e > 1.3 && e < 3.3 { drawText("WE COME IN PEACE 👽", x: W / 2 - 110, y: H / 2 + 2, size: 12, color: NSColor(red: 0.6, green: 1, blue: 0.6, alpha: a), align: .right) }
            if e > 0.3 && e < 1.2 { drawText("⚠️ UNIDENTIFIED OBJECT", x: W / 2 - 80, y: H / 2, size: 11, color: NSColor(red: 1, green: 0.4, blue: 0.4, alpha: a), align: .right) }
        } else {
            // 🟩 hujan kode ala Matrix
            for (i, c) in matrixCols.enumerated() {
                let x = CGFloat(i) * 9 + 4
                let head = (c.y + e * c.v).truncatingRemainder(dividingBy: H + 40)
                for (k, ch) in c.ch.enumerated() {
                    let y = H - head + CGFloat(k) * 6.5 - 14
                    if y < -6 || y > H + 6 { continue }
                    let al = (k == 0 ? 1.0 : 0.75 - CGFloat(k) * 0.14) * a
                    if let img = glyphImage(ch, head: k == 0) {   // glyph di-cache sebagai gambar: jauh lebih murah dari menggambar teks tiap frame
                        ctx.saveGState(); ctx.setAlpha(al); ctx.draw(img, in: CGRect(x: x - 5, y: y - 6, width: 10, height: 12)); ctx.restoreGState()
                    }
                }
            }
            if e < 0.5 { for _ in 0..<4 { ctx.setFillColor(rgb(0, 1, 0.4, 0.25)); ctx.fill(CGRect(x: 0, y: rnd(0, H), width: W, height: rnd(1, 4))) } }
            let msg = e < 2.3 ? "WAKE UP, HUMAN..." : "...just kidding. Keep coding 🚀"
            let shown = e < 2.3 ? String(msg.prefix(Int(e * 14))) : msg
            ctx.setFillColor(rgb(0, 0, 0, 0.55 * a)); ctx.fill(CGRect(x: W / 2 - 170, y: H / 2 - 9, width: 340, height: 18))
            drawText(shown, x: W / 2, y: H / 2, size: 12, color: NSColor(red: 0.3, green: 1, blue: 0.5, alpha: a), align: .center)
        }
        if e < 0.15 { ctx.setFillColor(rgb(1, 1, 1, 0.9 * (1 - e / 0.15))); ctx.fill(bounds) }   // kilatan awal
    }

    // MARK: Umum

    func drawText(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor = .white, align: NSTextAlignment = .left, emoji: Bool = false) {
        let font = emoji ? NSFont.systemFont(ofSize: size) : NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        func make(_ c: NSColor) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c]) }
        let str = make(color), sz = str.size()
        var px = x
        if align == .center { px -= sz.width / 2 } else if align == .right { px -= sz.width }
        if !emoji { make(NSColor(white: 0, alpha: 0.45)).draw(at: NSPoint(x: px + 0.8, y: y - sz.height / 2 - 0.8)) }
        str.draw(at: NSPoint(x: px, y: y - sz.height / 2))
    }

    func drawBackTile(_ ctx: CGContext) {
        let rr = CGRect(x: 2, y: 2, width: slot - 2, height: H - 4)
        ctx.setFillColor(rgb(0.15, 0.12, 0.3, 0.9))
        ctx.addPath(CGPath(roundedRect: rr, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(rgb(1, 0.5, 0.3, 0.5)); ctx.setLineWidth(0.8)
        ctx.addPath(CGPath(roundedRect: rr, cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.strokePath()
        drawRocket(ctx, x: padCX, y: padY, scale: 1, flame: 0, angle: .pi / 2)
    }

    func glassTile(_ ctx: CGContext, _ rect: CGRect, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, flash: CGFloat = 0, glow: CGFloat = 0) {
        let rr = rect.insetBy(dx: flash * 1.4, dy: flash * 1.4)
        let path = CGPath(roundedRect: rr, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [rgb(r, g, b, 0.12 + 0.3 * flash + 0.2 * glow), rgb(r, g, b, 0.42 + 0.3 * flash + 0.25 * glow)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: rr.minY), end: CGPoint(x: 0, y: rr.maxY), options: [])
        ctx.setFillColor(rgb(1, 1, 1, 0.09)); ctx.fill(CGRect(x: rr.minX, y: rr.midY, width: rr.width, height: rr.height / 2))
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(r, g, b, 0.65 + 0.3 * glow)); ctx.setLineWidth(0.8); ctx.addPath(path); ctx.strokePath()
    }

    func sparkBurst(x: CGFloat, y: CGFloat, n: Int, warm: Bool) {
        for _ in 0..<n {
            let a = rnd(0, 6.3), sp = rnd(20, 70)
            particles.append(P(x: x, y: y, vx: cos(a) * sp, vy: sin(a) * sp * 0.6, size: rnd(1.4, 2.8), hue: warm ? rnd(0.0, 0.13) : rnd(0.4, 0.9), life: rnd(0.4, 0.9), kind: 2))
        }
    }

    func saveBest(_ key: String) {
        if gScore > gBest { gBest = gScore; UserDefaults.standard.set(Double(gBest), forKey: key) }
    }

    func scoreLabel() {
        drawText("SCORE \(Int(gScore))  BEST \(Int(max(gBest, gScore)))", x: W - 10, y: H - 7, size: 9, align: .right)
    }

    func overlayLabel(_ wait: String) {
        if gState == 0 { drawText(wait, x: W / 2, y: H / 2, size: 11, align: .center) }
        if gState == 2 { drawText("GAME OVER  -  tap to play again", x: W / 2, y: H / 2, size: 11, color: NSColor(red: 1, green: 0.85, blue: 0.4, alpha: 1), align: .center) }
    }

    // MARK: Game 1: Kucing Lari

    func resetRunner() {
        rnY = 0; rnVY = 0; rnObs = []; rnGap = 160; rnScroll = 0; gScore = 0
        catX = 90; catDir = 1; catY = 0; catSpeed = 0; legPhase = 0; blink = 0
        gBest = CGFloat(UserDefaults.standard.double(forKey: "best.runner"))
    }

    func runnerTap() {
        switch gState {
        case 0: resetRunner(); gState = 1; rnVY = 112; rnY = 0.01
        case 1: if rnY <= 0 { rnVY = 112; rnY = 0.01 }
        default: if gLock <= 0 { resetRunner(); gState = 1; rnVY = 112; rnY = 0.01 }
        }
    }

    func stepRunner(_ dt: CGFloat) {
        for i in clouds.indices { clouds[i].x -= (gState == 1 ? 22 : 8) * dt; if clouds[i].x < -30 { clouds[i].x = W + 30 } }
        blink -= dt; if blink < -rnd(2.5, 5) { blink = 0.15 }
        guard gState == 1 else { catY = rnY; return }
        let speed = 130 + min(170, gScore * 0.6)
        gScore += speed * dt / 10
        rnScroll += speed * dt
        if rnY > 0 || rnVY > 0 { rnVY -= 620 * dt; rnY += rnVY * dt; if rnY <= 0 { rnY = 0; rnVY = 0 } }
        catY = rnY
        catSpeed = rnY > 0 ? 0 : 70
        legPhase += catSpeed * dt * 0.45
        for i in rnObs.indices { rnObs[i].x -= speed * dt }
        rnObs.removeAll { $0.x < -20 }
        rnGap -= speed * dt
        if rnGap <= 0 {
            rnObs.append(P(x: W + 10, y: 0, size: rnd(3.5, 6.5), phase: rnd(5, 9)))
            rnGap = rnd(150, 300) + speed * 0.35
        }
        let box = CGRect(x: catX - 4.5, y: 2.5 + rnY, width: 9, height: 12)
        for o in rnObs where box.intersects(CGRect(x: o.x + 0.8, y: 2.5, width: o.size - 1.6, height: o.phase - 0.8)) {
            gState = 2; gLock = 0.7; saveBest("best.runner")
            sparkBurst(x: catX, y: 2.5 + rnY + 8, n: 16, warm: true)
            break
        }
    }

    func drawRunner(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.62, 0.84, 1), bottom: rgb(1, 0.9, 0.86))
        ctx.setFillColor(rgb(1, 1, 1, 0.85))
        for c in clouds {
            let s = c.size
            ctx.fillEllipse(in: CGRect(x: c.x - 10 * s, y: c.y - 2.5 * s, width: 20 * s, height: 5 * s))
            ctx.fillEllipse(in: CGRect(x: c.x - 5 * s, y: c.y - 1 * s, width: 9 * s, height: 6 * s))
        }
        ctx.setFillColor(rgb(0.55, 0.85, 0.45)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: 2.5))
        ctx.setFillColor(rgb(0.38, 0.68, 0.33))
        var gx = -(rnScroll.truncatingRemainder(dividingBy: 36))
        while gx < W { ctx.fill(CGRect(x: gx, y: 0.8, width: 9, height: 1)); gx += 36 }
        for o in rnObs {
            ctx.setFillColor(rgb(0.16, 0.55, 0.28))
            ctx.addPath(CGPath(roundedRect: CGRect(x: o.x, y: 2.5, width: o.size, height: o.phase), cornerWidth: o.size / 2, cornerHeight: o.size / 2, transform: nil)); ctx.fillPath()
            if o.size > 4.5 {
                ctx.fill(CGRect(x: o.x - 2, y: 2.5 + o.phase * 0.45, width: 2.2, height: 2.4))
                ctx.fill(CGRect(x: o.x + o.size - 0.2, y: 2.5 + o.phase * 0.6, width: 2.2, height: 2.4))
            }
        }
        drawCat(ctx)
        scoreLabel(); overlayLabel("Tap to start - tap again to jump  🐱")
    }

    // MARK: Game 2: Roket Meteor

    var asX: CGFloat { 64 }

    func resetAsteroid() {
        asY = H / 2; asTarget = H / 2; asMet = []; asStars = []; asSpawn = 0.8; asStarSpawn = 1.2; gScore = 0
        gBest = CGFloat(UserDefaults.standard.double(forKey: "best.asteroid"))
    }

    func asteroidTap() {
        if gState == 0 || (gState == 2 && gLock <= 0) { resetAsteroid(); asTarget = asY; gState = 1 }
    }

    func stepAsteroid(_ dt: CGFloat) {
        let base: CGFloat = gState == 1 ? 1 + min(2.2, gScore / 400) : 0.5
        for i in warp.indices { warp[i].x += warp[i].vx * base * dt; if warp[i].x < -40 { warp[i].x = W + rnd(0, 40); warp[i].y = rnd(1, H - 1) } }
        asY += (asTarget - asY) * min(1, dt * 14)
        guard gState == 1 else { if gState == 0 { asY = H / 2 + sin(gT * 2) * 3 }; gT += dt; return }
        gT += dt
        gScore += dt * 10
        let speed = 130 + min(190, gScore * 0.5)
        asSpawn -= dt
        if asSpawn <= 0 {
            asSpawn = rnd(0.3, 0.75) * (1 - min(0.45, gScore / 900))
            asMet.append(P(x: W + 12, y: rnd(4, H - 4), vx: -speed * rnd(0.9, 1.35), size: rnd(2.6, 5), phase: rnd(0, 6.3)))
        }
        asStarSpawn -= dt
        if asStarSpawn <= 0 { asStarSpawn = rnd(1.1, 2.3); asStars.append(P(x: W + 8, y: rnd(6, H - 6), vx: -speed * 0.8, size: 3)) }
        for i in asMet.indices { asMet[i].x += asMet[i].vx * dt }
        for i in asStars.indices { asStars[i].x += asStars[i].vx * dt }
        asMet.removeAll { $0.x < -15 }; asStars.removeAll { $0.x < -15 }
        let life: CGFloat = 0.35
        if rnd(0, 1) < dt * 45 { smoke.append(P(x: asX - 9, y: asY + rnd(-1, 1), vx: -rnd(40, 90), vy: rnd(-3, 3), size: rnd(1.2, 2.2), phase: life, life: life)) }
        for m in asMet where hypot(m.x - asX, m.y - asY) < m.size + 3.2 {
            gState = 2; gLock = 0.7; saveBest("best.asteroid")
            sparkBurst(x: asX, y: asY, n: 22, warm: true)
            break
        }
        if gState == 1 {
            let before = asStars.count
            asStars.removeAll { hypot($0.x - asX, $0.y - asY) < 7.5 }
            if asStars.count < before { gScore += 50; sparkBurst(x: asX + 4, y: asY, n: 8, warm: false) }
        }
    }

    func drawAsteroid(_ ctx: CGContext) {
        vgrad(ctx, top: rgb(0.0, 0.0, 0.04), bottom: rgb(0.08, 0.03, 0.16))
        ctx.setLineCap(.round)
        for s in warp {
            ctx.setStrokeColor(rgb(0.8, 0.9, 1, 0.25 + 0.75 * s.size)); ctx.setLineWidth(0.4 + s.size * 0.8)
            ctx.move(to: CGPoint(x: s.x, y: s.y)); ctx.addLine(to: CGPoint(x: s.x - s.vx * 0.02, y: s.y)); ctx.strokePath()
        }
        for st in asStars {
            ctx.setFillColor(rgb(1, 0.9, 0.3, 0.25)); ctx.fillEllipse(in: CGRect(x: st.x - 6, y: st.y - 6, width: 12, height: 12))
            ctx.setFillColor(rgb(1, 0.9, 0.3))
            for k in 0..<10 {
                let a = CGFloat(k) * .pi / 5 + gT * 2, r: CGFloat = k % 2 == 0 ? 4.2 : 1.8
                let pt = CGPoint(x: st.x + cos(a) * r, y: st.y + sin(a) * r)
                if k == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
            }
            ctx.closePath(); ctx.fillPath()
        }
        for m in asMet {
            ctx.setFillColor(rgb(1, 0.5, 0.15, 0.18)); ctx.fillEllipse(in: CGRect(x: m.x - m.size * 0.5, y: m.y - m.size * 0.8, width: m.size * 3.4, height: m.size * 1.6))
            ctx.setFillColor(rgb(0.55, 0.45, 0.42)); ctx.fillEllipse(in: CGRect(x: m.x - m.size, y: m.y - m.size, width: m.size * 2, height: m.size * 2))
            ctx.setFillColor(rgb(0.72, 0.62, 0.58)); ctx.fillEllipse(in: CGRect(x: m.x - m.size * 0.75, y: m.y - m.size * 0.2, width: m.size * 0.9, height: m.size * 0.9))
            let a = gT * 2 + m.phase
            ctx.setFillColor(rgb(0.36, 0.3, 0.28))
            ctx.fillEllipse(in: CGRect(x: m.x + cos(a) * m.size * 0.4 - 0.9, y: m.y + sin(a) * m.size * 0.4 - 0.9, width: 1.8, height: 1.8))
        }
        if gState != 2 { drawRocket(ctx, x: asX, y: asY, scale: 0.72, flame: rnd(1.0, 1.5) * (gState == 1 ? 1 : 0.5), angle: 0) }
        scoreLabel(); overlayLabel("Tap to start - slide up/down to dodge  ☄️")
    }

    // MARK: Tamagotchi: kucing peliharaan

    var petField: (CGFloat, CGFloat) { (350, W - 330) }

    func petBtnRects() -> [CGRect] {
        let bw: CGFloat = 66, gap: CGFloat = 5, x0 = W - 4 * bw - 3 * gap - 8
        return (0..<4).map { CGRect(x: x0 + CGFloat($0) * (bw + gap), y: 2, width: bw, height: H - 4) }
    }

    func loadPet() {
        let d = UserDefaults.standard
        if d.object(forKey: "pet.saved") != nil {
            let el = CGFloat(max(0, Date().timeIntervalSince1970 - d.double(forKey: "pet.saved")))
            func off(_ key: String, _ rate: CGFloat) -> CGFloat { let v = CGFloat(d.double(forKey: key)); return min(v, max(15, v - el * rate)) }
            petHunger = off("pet.hunger", 0.012); petHappy = off("pet.happy", 0.010)
            petEnergy = off("pet.energy", 0.005); petClean = off("pet.clean", 0.008)
        } else { petHunger = 80; petHappy = 80; petEnergy = 80; petClean = 80 }
        petLoaded = true; petSleep = false; petAnim = 0; petItems = []
        catX = (petField.0 + petField.1) / 2; petTargetX = catX; catDir = 1; catY = 0; catVY = 0; catSpeed = 0
    }

    func savePet() {
        guard petLoaded else { return }
        let d = UserDefaults.standard
        d.set(Double(petHunger), forKey: "pet.hunger"); d.set(Double(petHappy), forKey: "pet.happy")
        d.set(Double(petEnergy), forKey: "pet.energy"); d.set(Double(petClean), forKey: "pet.clean")
        d.set(Date().timeIntervalSince1970, forKey: "pet.saved")
    }

    func petTouch(_ p: CGPoint) {
        for (i, r) in petBtnRects().enumerated() where r.insetBy(dx: -2.5, dy: 0).contains(CGPoint(x: p.x, y: H / 2)) { petAction(i); return }
        if abs(p.x - catX) < 24 {
            petSleep = false
            petHappy = min(100, petHappy + 4); catVY = 55
            hearts(x: catX, y: 24, n: 3)
        }
    }

    func petAction(_ i: Int) {
        petFlash[i] = 1
        switch i {
        case 0:
            petSleep = false; petAnim = 1; petAnimT = 1.8; petHunger = min(100, petHunger + 35)
            petItems.append(P(x: catX + catDir * 6, y: H - 2, vx: 0, vy: -26, size: 1, life: 4, kind: 0))
        case 1:
            if petEnergy < 15 { petItems.append(P(x: catX + 8, y: 22, vx: 0, vy: 10, size: 1, life: 1.2, kind: 3)); return }
            petSleep = false; petAnim = 2; petAnimT = 2.6
            petHappy = min(100, petHappy + 30); petEnergy = max(0, petEnergy - 12); petHunger = max(0, petHunger - 8)
            petItems.append(P(x: catX + 26, y: 10, vx: 38, vy: 70, size: 1, life: 2.6, kind: 1))
        case 2:
            petSleep.toggle()
        default:
            petSleep = false; petAnim = 3; petAnimT = 1.8; petClean = min(100, petClean + 45); petHappy = max(0, petHappy - 2)
            for _ in 0..<16 { petItems.append(P(x: catX + rnd(-14, 14), y: rnd(2, 12), vx: rnd(-4, 4), vy: rnd(10, 22), size: rnd(1.2, 2.6), phase: rnd(0, 6.3), life: rnd(0.9, 1.7), kind: 2)) }
        }
    }

    func stepPet(_ dt: CGFloat) {
        gT += dt
        let slow: CGFloat = petSleep ? 0.4 : 1
        petHunger = max(0, petHunger - 0.020 * dt * slow); petHappy = max(0, petHappy - 0.015 * dt * slow); petClean = max(0, petClean - 0.012 * dt * slow)
        if petSleep { petEnergy = min(100, petEnergy + 1.6 * dt); if petEnergy >= 100 { petSleep = false } }
        else { petEnergy = max(0, petEnergy - 0.010 * dt) }
        petAnimT -= dt; if petAnimT <= 0 { petAnim = 0 }
        for i in petFlash.indices { petFlash[i] = max(0, petFlash[i] - dt * 5) }
        let (f0, f1) = petField
        if petSleep || petAnim == 1 { catSpeed += (0 - catSpeed) * min(1, dt * 8) }
        else {
            petWander -= dt
            if petWander <= 0 { petWander = rnd(1.5, 4); petTargetX = rnd(f0 + 20, f1 - 20) }
            let dx = petTargetX - catX
            let want: CGFloat = abs(dx) < 4 ? 0 : 24
            catSpeed += (want - catSpeed) * min(1, dt * 6)
            if abs(dx) >= 4 { catDir = dx > 0 ? 1 : -1 }
            catX += catDir * catSpeed * dt
        }
        catX = min(max(catX, f0), f1)
        legPhase += catSpeed * dt * 0.45
        if petAnim == 2 && catY <= 0 && catVY <= 0 && rnd(0, 1) < dt * 2.5 { catVY = 85 }
        if catY > 0 || catVY > 0 { catVY -= 380 * dt; catY += catVY * dt; if catY <= 0 { catY = 0; catVY = 0 } }
        if petSleep { blink = 1 } else { blink -= dt; if blink < -rnd(2.5, 5) { blink = 0.15 } }
        for i in petItems.indices {
            var it = petItems[i]
            it.life -= dt
            switch it.kind {
            case 0: it.y += it.vy * dt; it.x = catX + catDir * 6
                if it.y < 11 { it.life = 0; hearts(x: catX, y: 22, n: 2) }
            case 1: it.vy -= 420 * dt; it.y += it.vy * dt; it.x += it.vx * dt
                if it.y < 4 { it.y = 4; it.vy = abs(it.vy) * 0.85 }
                if it.x > f1 || it.x < f0 { it.vx = -it.vx }
            case 2: it.y += it.vy * dt; it.x += sin(gT * 4 + it.phase) * 6 * dt
            default: it.y += it.vy * dt
            }
            petItems[i] = it
        }
        petItems.removeAll { $0.life <= 0 || $0.y > H + 4 }
        petSaveT += dt; if petSaveT > 5 { petSaveT = 0; savePet() }
    }

    func drawPet(_ ctx: CGContext) {
        let (f0, f1) = petField
        vgrad(ctx, top: rgb(1.0, 0.94, 0.84), bottom: rgb(0.98, 0.8, 0.7))
        ctx.setFillColor(rgb(0.72, 0.5, 0.34)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: 3))
        ctx.setFillColor(rgb(0.6, 0.4, 0.27)); ctx.fill(CGRect(x: 0, y: 2.4, width: W, height: 0.8))
        // jendela dan bingkai foto
        let wx = f0 + 36
        ctx.setFillColor(rgb(0.55, 0.8, 1)); ctx.fill(CGRect(x: wx, y: 8, width: 26, height: 17))
        ctx.setFillColor(rgb(1, 1, 1, 0.9)); ctx.fillEllipse(in: CGRect(x: wx + 3 + (gT * 2).truncatingRemainder(dividingBy: 12), y: 17, width: 8, height: 3.5))
        ctx.setStrokeColor(rgb(0.95, 0.9, 0.85)); ctx.setLineWidth(1.4)
        ctx.stroke(CGRect(x: wx, y: 8, width: 26, height: 17)); ctx.move(to: CGPoint(x: wx + 13, y: 8)); ctx.addLine(to: CGPoint(x: wx + 13, y: 25)); ctx.strokePath()
        ctx.setFillColor(rgb(0.9, 0.55, 0.6)); ctx.fill(CGRect(x: f1 - 70, y: 11, width: 16, height: 12))
        ctx.setFillColor(rgb(1, 0.95, 0.85)); ctx.fillEllipse(in: CGRect(x: f1 - 66, y: 14, width: 8, height: 6))
        // item
        for it in petItems {
            switch it.kind {
            case 0:
                ctx.setFillColor(rgb(0.4, 0.7, 1)); ctx.fillEllipse(in: CGRect(x: it.x - 4, y: it.y - 2, width: 8, height: 4))
                ctx.move(to: CGPoint(x: it.x + 3, y: it.y)); ctx.addLine(to: CGPoint(x: it.x + 7, y: it.y + 2.5)); ctx.addLine(to: CGPoint(x: it.x + 7, y: it.y - 2.5)); ctx.fillPath()
            case 1:
                ctx.setFillColor(rgb(0.9, 0.25, 0.3)); ctx.fillEllipse(in: CGRect(x: it.x - 3.5, y: it.y - 3.5, width: 7, height: 7))
                ctx.setFillColor(rgb(1, 1, 1, 0.5)); ctx.fillEllipse(in: CGRect(x: it.x - 1.5, y: it.y + 0.2, width: 2.2, height: 2.2))
            case 2:
                ctx.setStrokeColor(rgb(0.4, 0.7, 0.95, min(1, it.life))); ctx.setLineWidth(0.7)
                ctx.strokeEllipse(in: CGRect(x: it.x - it.size, y: it.y - it.size, width: it.size * 2, height: it.size * 2))
            default: break
            }
        }
        drawCat(ctx)
        // gelembung pikiran saat ada kebutuhan
        let needs: [(CGFloat, String)] = [(petHunger, "🍖"), (petHappy, "🎾"), (petEnergy, "💤"), (petClean, "🫧")]
        if !petSleep, let n = needs.min(by: { $0.0 < $1.0 }), n.0 < 25 {
            let bx = catX + 14, by: CGFloat = 17 + sin(gT * 4) * 0.8
            ctx.setFillColor(rgb(1, 1, 1, 0.95)); ctx.addPath(CGPath(roundedRect: CGRect(x: bx, y: by, width: 16, height: 12), cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
            drawText(n.1, x: bx + 8, y: by + 6, size: 9, align: .center, emoji: true)
        }
        for it in petItems where it.kind == 3 { drawText("💤", x: it.x, y: it.y, size: 9, align: .center, emoji: true) }
        if petSleep {
            ctx.setFillColor(rgb(0.04, 0.04, 0.2, 0.5)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            for k in 0..<3 {
                let ph = (gT * 0.9 + CGFloat(k) * 0.33).truncatingRemainder(dividingBy: 1)
                drawText("z", x: catX + 8 + CGFloat(k) * 4 + ph * 4, y: 14 + ph * 12, size: 6 + CGFloat(k) * 2, color: NSColor(white: 1, alpha: 1 - ph))
            }
        }
        // panel status (kiri) + tombol aksi (kanan)
        ctx.setFillColor(rgb(0, 0, 0, 0.5)); ctx.addPath(CGPath(roundedRect: CGRect(x: 44, y: 2, width: 292, height: H - 4), cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.fillPath()
        let stats: [(CGFloat, String)] = [(petHunger, "🍖"), (petHappy, "💖"), (petEnergy, "⚡"), (petClean, "🫧")]
        for (i, st) in stats.enumerated() {
            let x = 52 + CGFloat(i) * 71, v = st.0 / 100
            drawText(st.1, x: x + 6, y: H / 2, size: 11, align: .center, emoji: true)
            let low = st.0 < 25, pulse = low ? 0.6 + 0.4 * sin(gT * 8) : 1
            ctx.setFillColor(rgb(1, 1, 1, 0.18)); ctx.addPath(CGPath(roundedRect: CGRect(x: x + 15, y: H / 2 - 2.5, width: 48, height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)); ctx.fillPath()
            ctx.setFillColor(low ? rgb(1, 0.3, 0.3, pulse) : (v < 0.5 ? rgb(1, 0.75, 0.25) : rgb(0.35, 0.9, 0.5)))
            ctx.addPath(CGPath(roundedRect: CGRect(x: x + 15, y: H / 2 - 2.5, width: max(2.5, 48 * v), height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)); ctx.fillPath()
        }
        let cols: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.6, 0.25), (0.4, 0.9, 0.5), (0.55, 0.55, 1), (0.3, 0.85, 0.95)]
        let icons = ["🍖", "🎾", petSleep ? "☀️" : "💤", "🫧"], labels = ["Feed", "Play", petSleep ? "Wake" : "Sleep", "Bath"]
        for (i, r) in petBtnRects().enumerated() {
            glassTile(ctx, r, cols[i].0, cols[i].1, cols[i].2, flash: petFlash[i], glow: i == 2 && petSleep ? 1 : 0)
            drawText(icons[i], x: r.midX, y: r.midY + 4, size: 11, align: .center, emoji: true)
            drawText(labels[i], x: r.midX, y: r.minY + 5.5, size: 6.5, align: .center)
        }
    }
}

// MARK: - Aplikasi

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    let decorId = NSTouchBarItem.Identifier("id.hiasan.touchbar.decor")
    let trayId = NSTouchBarItem.Identifier("id.hiasan.touchbar.tray")
    let nextId = NSTouchBarItem.Identifier("id.hiasan.touchbar.next")
    var autoTimer: Timer?
    var termSource: DispatchSourceSignal?
    let autoOptions: [(String, TimeInterval)] = [("Off", 0), ("Every 5 minutes", 300), ("Every 15 minutes", 900), ("Every 30 minutes", 1800), ("Every hour", 3600)]
    var bar = NSTouchBar()
    var decor: DecorView!
    var trayItem: NSCustomTouchBarItem!
    var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let showParade = UserDefaults.standard.bool(forKey: "showParade")
        if showParade { UserDefaults.standard.removeObject(forKey: "showParade") }
        let saved = showParade ? Theme.akuarium : Theme.equalizer   // selalu mulai dari Neon Equalizer (tema pilihan sebelumnya tidak dipulihkan)
        decor = DecorView(theme: saved)
        if showParade { decor.queueParade() }
        if let d = ProcessInfo.processInfo.environment["ROCKETBAR_DUMP"] { decor.debugDump(d); exit(0) }
        bar.delegate = self
        bar.defaultItemIdentifiers = [decorId]
        decor.onHide = { [weak self] in self?.decor.setMode(.control) }
        decor.onModeChange = { [weak self] in self?.rebuildMenu() }
        decor.onPick = { [weak self] th in self?.setTheme(th, present: false) }

        // Tombol ✨ di Control Strip untuk memunculkan hiasan lagi setelah ditutup.
        trayItem = NSCustomTouchBarItem(identifier: trayId)
        trayItem.view = NSButton(title: "✨", target: self, action: #selector(showDecor))
        // Bersihkan sisa dari sesi sebelumnya yang mungkin tertutup paksa, lalu daftar ulang.
        TouchBarSystem.setControlStripPresence(trayId, false)
        TouchBarSystem.addSystemTrayItem(trayItem)
        TouchBarSystem.setControlStripPresence(trayId, true)

        // Tutup dengan rapi juga saat dihentikan dari luar (kill / logout).
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { NSApp.terminate(nil) }
        src.resume()
        termSource = src

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "✨"
        rebuildMenu()
        setAuto(UserDefaults.standard.double(forKey: "autoInterval"))
        if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }   // izin mengirim tombol (media, Spotlight)
        showDecor()
        // Saat baru login, Touch Bar kadang belum siap: tampilkan ulang beberapa kali.
        for delay in [1.0, 3.0, 8.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                NSLog("RocketBar: hiasan tampil = %@", self.decor.window != nil ? "ya" : "tidak")
                guard self.decor.window == nil else { return }
                self.showDecor()
            }
        }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == nextId {
            let item = NSCustomTouchBarItem(identifier: identifier)
            let b = NSButton(title: "🎨", target: self, action: #selector(nextTheme))
            b.bezelColor = NSColor(white: 0.2, alpha: 1)
            item.view = b
            return item
        }
        guard identifier == decorId else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = decor
        return item
    }

    func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "RocketBar by Himawan", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        for (i, th) in Theme.allCases.enumerated() {
            let it = NSMenuItem(title: th.title, action: #selector(pickTheme(_:)), keyEquivalent: "")
            it.tag = i; it.target = self; it.state = th == decor.theme ? .on : .off
            menu.addItem(it)
        }
        let next = NSMenuItem(title: "Next theme", action: #selector(nextTheme), keyEquivalent: "")
        next.target = self; menu.addItem(next)
        let autoItem = NSMenuItem(title: "Auto-switch themes", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let cur = UserDefaults.standard.double(forKey: "autoInterval")
        for (i, opt) in autoOptions.enumerated() {
            let it = NSMenuItem(title: opt.0, action: #selector(pickAuto(_:)), keyEquivalent: "")
            it.tag = i; it.target = self; it.state = opt.1 == cur ? .on : .off
            sub.addItem(it)
        }
        autoItem.submenu = sub; menu.addItem(autoItem)
        menu.addItem(.separator())
        let modeItem = NSMenuItem(title: decor.mode == .control ? "Animation Mode" : "Control Mode", action: #selector(toggleMode), keyEquivalent: "")
        modeItem.target = self; menu.addItem(modeItem)
        for (i, name) in ["🏃  Game: Cat Runner", "☄️  Game: Meteor Dodge", "🐾  Pet Cat (Tamagotchi)"].enumerated() {
            let it = NSMenuItem(title: name, action: #selector(startMode(_:)), keyEquivalent: "")
            it.tag = i; it.target = self; menu.addItem(it)
        }
        let show = NSMenuItem(title: "Show on Touch Bar", action: #selector(showDecor), keyEquivalent: "")
        show.target = self; menu.addItem(show)
        let hide = NSMenuItem(title: "Hide", action: #selector(hideDecor), keyEquivalent: "")
        hide.target = self; menu.addItem(hide)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About RocketBar…", action: #selector(showAbout), keyEquivalent: "")
        about.target = self; menu.addItem(about)
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func setTheme(_ th: Theme, present: Bool) {
        decor.transition(to: th)
        UserDefaults.standard.set(th.rawValue, forKey: "theme")
        rebuildMenu()
        if present { showDecor() }
    }

    @objc func startMode(_ sender: NSMenuItem) { decor.setMode([.runner, .asteroid, .pet][sender.tag]) }

    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let jokes = [
            "Bored at work? Same, bro. Pet the cat. Touch grass. Pet the cat again.",
            "Deadline? Never heard of her. 🚀",
            "No cap, a rocket on your keyboard hits harder than any coffee.",
            "That meeting could've been an email. This rocket could've been a bigger rocket.",
            "Your Touch Bar is lowkey the coolest thing on this laptop. Fight me.",
            "Sus: your Tamagotchi is hungry. Feed it before it files a complaint with HR.",
            "Ngl, productivity is mid today. Vibes? Immaculate. 🔥",
            "RIP function keys. Long live the rocket.",
            "Skill issue? Nah. One round of Cat Runner and you're a legend.",
            "Ctrl+Z can't undo the cringe, but this rocket can yeet it into orbit.",
            "Touch grass? Can't. Touch Bar? Absolutely.",
            "Plot twist: the real treasure was the procrastination we made along the way.",
        ]
        let body = NSMutableAttributedString(string: "Made with ♥\n\n",
                                             attributes: [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
        body.append(NSAttributedString(string: "Bored at work? Here's your daily dose of chaos:\n",
                                       attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        body.append(NSAttributedString(string: "\"\(jokes.randomElement()!)\"",
                                       attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor]))
        let center = NSMutableParagraphStyle(); center.alignment = .center
        body.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: body.length))
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "RocketBar by Himawan", .applicationVersion: "1.0", .credits: body,
                                                     NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© Himawan"])
    }

    @objc func toggleMode() { decor.setMode(decor.mode == .control ? .animation : .control) }

    @objc func pickTheme(_ sender: NSMenuItem) { setTheme(Theme.allCases[sender.tag], present: true) }

    @objc func nextTheme() {
        let all = Theme.allCases
        setTheme(all[(all.firstIndex(of: decor.theme)! + 1) % all.count], present: false)
    }

    @objc func pickAuto(_ sender: NSMenuItem) {
        UserDefaults.standard.set(autoOptions[sender.tag].1, forKey: "autoInterval")
        setAuto(autoOptions[sender.tag].1)
        rebuildMenu()
    }

    func setAuto(_ seconds: TimeInterval) {
        autoTimer?.invalidate(); autoTimer = nil
        guard seconds > 0 else { return }
        let tm = Timer(timeInterval: seconds, target: self, selector: #selector(nextTheme), userInfo: nil, repeats: true)
        RunLoop.main.add(tm, forMode: .common)
        autoTimer = tm
    }

    @objc func showDecor() {
        TouchBarSystem.showsCloseBox(false) // tombol ✕ bawaan diganti tombol 🚀
        TouchBarSystem.present(bar, trayId: trayId)
    }

    @objc func hideDecor() { TouchBarSystem.minimize(bar) }

    func applicationWillTerminate(_ notification: Notification) {
        decor.savePet()
        AudioCapture.shared.stopSync()
        TouchBarSystem.dismiss(bar)
        TouchBarSystem.setControlStripPresence(trayId, false)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
