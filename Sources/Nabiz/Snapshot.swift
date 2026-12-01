import SwiftUI
import AppKit

/// Debug helper: `Nabiz --snapshot /path/prefix` renders the panel to PNGs (light + dark) and exits.
/// Renders through a real NSHostingView so AppKit-backed controls (segmented picker, menus) draw correctly.
enum SnapshotMode {
    @MainActor static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let prefix = args[i + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            for (name, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                render(appearance: NSAppearance(named: name)!, to: "\(prefix)-\(suffix).png")
            }
            exit(0)
        }
    }

    @MainActor private static func render(appearance: NSAppearance, to path: String) {
        let dark = appearance.name == .darkAqua
        let host = NSHostingView(rootView:
            PanelView()
                .environmentObject(Monitor.shared)
                .padding(.top, 4)
                .background(Color(nsColor: dark ? NSColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 1)
                                                : NSColor(red: 0.965, green: 0.965, blue: 0.975, alpha: 1)))
        )
        host.appearance = appearance
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
