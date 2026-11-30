import SwiftUI

@main
struct Main {
    static func main() {
        // Testing / screenshots: UsageBar --render out.png [--open] [--dark] -> render the panel to a PNG and exit.
        //   Combine with AI_USAGE_DIR=<fake dir> to render any state without touching real data.
        //   --open expands the Codex reset-credit list.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            MainActor.assumeIsolated {
                Renderer.render(to: args[i + 1], open: args.contains("--open"), dark: args.contains("--dark"))
            }
            return
        }
        UsageBarApp.main()
    }
}

struct UsageBarApp: App {
    @StateObject private var model = Model()
    @StateObject private var ui = UIState()

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model, ui: ui)
        } label: {
            Image(nsImage: model.menuIcon)
        }
        .menuBarExtraStyle(.window)
    }
}

enum Renderer {
    @MainActor
    static func render(to path: String, open: Bool, dark: Bool) {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let model = Model(live: false)
        let ui = UIState()
        ui.couponsOpen = open
        let view = VStack(spacing: 0) {
            HStack { Spacer(); Image(nsImage: model.menuIcon) }
                .padding(4).background(Color.gray.opacity(0.2))
            PanelView(model: model, ui: ui)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // Render off-screen with a real NSHostingView (ImageRenderer cannot draw native buttons)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let win = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: size.width, height: size.height),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.appearance = app.appearance
        win.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("render failed"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { print("render failed"); return }
        try? png.write(to: URL(fileURLWithPath: path))
        let t = model.tightest
        print("rendered \(path) \(Int(size.width))x\(Int(size.height)) label=\(t?.text ?? "-") level=\(String(describing: t?.level))")
    }
}
