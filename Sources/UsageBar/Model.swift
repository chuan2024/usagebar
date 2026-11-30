import AppKit
import SwiftUI

// ── Shape of usage.json (written by scripts/ai-usage-data; every % is "% remaining") ──
struct UsageItem: Codable, Identifiable {
    let label: String
    let remaining: Int
    let resets_at: Int
    var id: String { label }
}

struct Coupon: Codable, Identifiable {
    let expires_at: Int
    let title: String?
    var id: Int { expires_at }
}

struct Provider: Codable, Identifiable {
    let id: String
    let name: String
    let account: String?
    let items: [UsageItem]?
    let fetched: Int?
    let error: String?
    let note: String?
    let coupons: [Coupon]?
    let coupons_source: String?
    let cached: Bool?          // Antigravity account that isn't signed in: numbers from its last sign-in
}

struct Usage: Codable {
    let updated: Int
    let providers: [Provider]
}

enum Level {
    case ok, warn, bad, stale

    var color: Color { Color(nsColor: nsColor) }
    var nsColor: NSColor {
        switch self {
        case .ok: return .systemGreen
        case .warn: return .systemOrange
        case .bad: return .systemRed
        case .stale: return .systemGray
        }
    }

    // <10% remaining = red, <20% = orange, otherwise green
    static func of(_ remaining: Int) -> Level {
        remaining < 10 ? .bad : (remaining < 20 ? .warn : .ok)
    }
}

@MainActor
final class Model: ObservableObject {
    static let dir: URL = {
        if let d = ProcessInfo.processInfo.environment["AI_USAGE_DIR"] { return URL(fileURLWithPath: d) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ai-usage")
    }()
    static let usageURL = dir.appendingPathComponent("usage.json")
    static let staleAfter = 30 * 60          // no update for 30 minutes = stale (gray)
    static let refreshEvery: TimeInterval = 5 * 60

    // The script is bundled inside the app (avoids a Documents-folder permission prompt);
    // during development, point AI_USAGE_SCRIPT at scripts/ai-usage-data
    static var scriptPath: String {
        if let s = ProcessInfo.processInfo.environment["AI_USAGE_SCRIPT"] { return s }
        return (Bundle.main.resourcePath ?? "") + "/ai-usage-data"
    }

    @Published var usage: Usage?
    @Published var now = Date()
    @Published var refreshing = false
    @Published var lastError: String?

    private var timers: [Timer] = []
    private let live: Bool

    init(live: Bool = true) {
        self.live = live
        load()
        guard live else { return }
        refresh()
        timers.append(Timer.scheduledTimer(withTimeInterval: Model.refreshEvery, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        // Redraw countdowns and "N min ago" every 30 seconds
        timers.append(Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date(); self?.writeBarState() }
        })
    }

    func load() {
        if let d = try? Data(contentsOf: Model.usageURL), let u = try? JSONDecoder().decode(Usage.self, from: d) {
            usage = u
        }
        now = Date()
        if live { writeBarState() }
    }

    func refresh(force: Bool = false) {
        guard !refreshing else { return }
        refreshing = true
        runScript(force ? ["refresh", "--force"] : ["refresh"]) { [weak self] ok, err in
            self?.refreshing = false
            self?.lastError = ok ? nil : err
            self?.load()
        }
    }

    func addCoupon(_ date: Date) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        runScript(["coupon", "add", f.string(from: date)]) { [weak self] _, _ in self?.refresh(force: true) }
    }

    func removeCoupon(_ c: Coupon) {
        runScript(["coupon", "rm", String(c.expires_at)]) { [weak self] _, _ in self?.refresh(force: true) }
    }

    /// Run /usr/bin/python3 ai-usage-data … in the background; calls back on the main thread
    private func runScript(_ args: [String], done: @escaping @MainActor (Bool, String?) -> Void) {
        let script = Model.scriptPath
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = [script] + args
            var env = ProcessInfo.processInfo.environment
            env["LC_ALL"] = "en_US.UTF-8"   // launchd starts us without a locale
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            let errPipe = Pipe()
            p.standardError = errPipe
            var ok = false
            var err: String?
            do {
                try p.run()
                let e = errPipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                ok = p.terminationStatus == 0
                if !ok { err = String(data: e, encoding: .utf8)?.split(separator: "\n").last.map(String.init) ?? "script failed" }
            } catch {
                err = "can't run the data script"
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(ok, err) } }
        }
    }

    // ── Display calculations ──
    var nowTs: Int { Int(now.timeIntervalSince1970) }

    /// Past the reset time = treat as 100% remaining instead of trusting old numbers
    func remaining(_ i: UsageItem) -> Int { i.resets_at > 0 && i.resets_at <= nowTs ? 100 : i.remaining }

    func isStale(_ p: Provider) -> Bool {
        if p.cached == true { return false }   // signed-out accounts are old numbers by design (resets still roll over to 100)
        guard let f = p.fetched else { return true }
        return nowTs - f > Model.staleAfter
    }

    func level(_ i: UsageItem, in p: Provider) -> Level { isStale(p) ? .stale : Level.of(remaining(i)) }

    static func short(_ p: Provider) -> String {
        switch p.name {
        case "Claude": return "Cl"
        case "Codex": return "Cx"
        case "Antigravity": return "AG"
        default: return String(p.name.prefix(2))
        }
    }

    // ── Clicking a provider name opens its app ──
    static let bundleIDs = ["Claude": "com.anthropic.claudefordesktop",
                            "Codex": "com.openai.codex",          // ChatGPT.app (Codex desktop)
                            "Antigravity": "com.google.antigravity"]

    static func appURL(_ p: Provider) -> URL? {
        guard let id = bundleIDs[p.name] else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    static func openApp(_ p: Provider) {
        guard let url = appURL(p) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Login expired -> open Terminal and run `claude` (first time macOS asks to allow controlling Terminal)
    static func relogin() {
        let src = "tell application \"Terminal\"\nactivate\ndo script \"claude\"\nend tell"
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
    }

    /// The single lowest remaining item (for the menu-bar label); prefers non-stale data
    var tightest: (text: String, level: Level)? {
        var best: (Int, Provider)?
        var bestStale: (Int, Provider)?
        for p in usage?.providers ?? [] where p.cached != true {   // signed-out accounts don't count for the menu bar
            for i in p.items ?? [] {
                let r = remaining(i)
                if isStale(p) {
                    if bestStale == nil || r < bestStale!.0 { bestStale = (r, p) }
                } else if best == nil || r < best!.0 {
                    best = (r, p)
                }
            }
        }
        if let (r, p) = best { return ("\(Model.short(p)) \(r)%", Level.of(r)) }
        if let (r, p) = bestStale { return ("\(Model.short(p)) \(r)%", .stale) }
        return nil
    }

    var menuIcon: NSImage {
        guard let t = tightest else {
            let base = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "AI usage") ?? NSImage()
            base.isTemplate = true
            return base
        }
        return t.level == .ok ? Model.plain(text: t.text) : Model.pill(text: t.text, color: t.level.nsColor)
    }

    /// Normal state: plain template text (follows the menu bar's light/dark appearance)
    static func plain(text: String) -> NSImage {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                                                    .foregroundColor: NSColor.black]
        let s = (text as NSString).size(withAttributes: attrs)
        let img = NSImage(size: NSSize(width: ceil(s.width) + 2, height: 18), flipped: false) { _ in
            (text as NSString).draw(at: NSPoint(x: 1, y: (18 - s.height) / 2), withAttributes: attrs)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Orange / red / gray: translucent capsule with a colored dot
    static func pill(text: String, color: NSColor) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let tw = ceil((text as NSString).size(withAttributes: attrs).width)
        let h: CGFloat = 18, w = tw + 24
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            let r = NSRect(x: 0.5, y: 0.5, width: w - 1, height: h - 1)
            let path = NSBezierPath(roundedRect: r, xRadius: (h - 1) / 2, yRadius: (h - 1) / 2)
            color.withAlphaComponent(0.2).setFill(); path.fill()
            color.withAlphaComponent(0.55).setStroke(); path.lineWidth = 1; path.stroke()
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 6, y: h / 2 - 3, width: 6, height: 6)).fill()
            let th = (text as NSString).size(withAttributes: attrs).height
            (text as NSString).draw(at: NSPoint(x: 16, y: (h - th) / 2), withAttributes: attrs)
            return true
        }
        img.isTemplate = false
        return img
    }

    /// For testing: write the current menu-bar label to a file (no screenshots needed)
    func writeBarState() {
        let t = tightest
        let lv: String = { switch t?.level { case .ok: return "ok"; case .warn: return "warn"; case .bad: return "bad"; case .stale: return "stale"; case nil: return "none" } }()
        let obj: [String: Any] = ["label": t?.text ?? "", "level": lv, "at": nowTs]
        if let d = try? JSONSerialization.data(withJSONObject: obj) {
            try? d.write(to: Model.dir.appendingPathComponent("bar-state.json"), options: .atomic)
        }
    }

    // ── Text formatting ──
    /// <24 h: 02:52 (hh:mm); ≥24 h: 4d07h
    func countdown(_ ts: Int) -> String {
        let s = max(0, ts - nowTs)
        if s < 86400 { return String(format: "%02d:%02d", s / 3600, (s % 3600) / 60) }
        return String(format: "%dd%02dh", s / 86400, (s % 86400) / 3600)
    }

    func ago(_ ts: Int?) -> String {
        guard let ts else { return "no data" }
        let s = max(0, nowTs - ts)
        if s < 90 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        return "\(s / 86400) d ago"
    }

    static func date(_ ts: Int, _ fmt: String = "MM/dd HH:mm") -> String {
        let f = DateFormatter()
        f.dateFormat = fmt
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    func expiresSoon(_ c: Coupon) -> Bool { c.expires_at - nowTs <= 86400 }
}
