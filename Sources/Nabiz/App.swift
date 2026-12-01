import SwiftUI
import AppKit

@main
struct NabizApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = Monitor.shared

    init() { SnapshotMode.runIfRequested() }

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: MenuIcon.make(cpu: monitor.recentCPU / 100,
                                         mem: monitor.snap.memory.usedFraction,
                                         cpuLevel: monitor.cpuLevel,
                                         memLevel: monitor.memoryLevel))
            if monitor.showPercent {
                Text("\(Int(monitor.snap.cpu.rounded()))%")
                    .monospacedDigit()
            }
        }
    }
}

/// Two tiny vertical meters (CPU, memory) drawn for the menu bar.
enum MenuIcon {
    static func make(cpu: Double, mem: Double, cpuLevel: Level, memLevel: Level) -> NSImage {
        let allGood = cpuLevel == .good && memLevel == .good
        let size = NSSize(width: 12, height: 16)
        let img = NSImage(size: size, flipped: false) { _ in
            let barW: CGFloat = 4.5, gap: CGFloat = 3, h: CGFloat = 13, y: CGFloat = 1.5
            let bars: [(Double, Level)] = [(cpu, cpuLevel), (mem, memLevel)]
            for (i, (value, level)) in bars.enumerated() {
                let x = CGFloat(i) * (barW + gap)
                let track = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: h), xRadius: 1.6, yRadius: 1.6)
                (allGood ? NSColor.black.withAlphaComponent(0.3) : NSColor.labelColor.withAlphaComponent(0.25)).setFill()
                track.fill()
                let fillH = max(2.5, h * CGFloat(min(1, max(0, value))))
                let fill = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: fillH), xRadius: 1.6, yRadius: 1.6)
                (allGood ? NSColor.black : (level == .good ? NSColor.labelColor : level.nsColor)).setFill()
                fill.fill()
            }
            return true
        }
        img.isTemplate = allGood
        return img
    }
}

/// Opening the app again (Spotlight, Finder, `open`) shows the panel in a floating window —
/// handy when the menu bar icon is hidden behind the notch.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSPanel?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in self.showWindow() }
        return false
    }

    @MainActor func showWindow() {
        if window == nil {
            let host = NSHostingView(rootView: PanelView().environmentObject(Monitor.shared))
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 384, height: 700),
                                styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.level = .floating
            panel.isReleasedWhenClosed = false
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.blendingMode = .behindWindow
            blur.state = .active
            host.translatesAutoresizingMaskIntoConstraints = false
            blur.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
                host.topAnchor.constraint(equalTo: blur.topAnchor, constant: 14),
                host.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
            ])
            panel.contentView = blur
            panel.setContentSize(NSSize(width: 384, height: host.fittingSize.height + 14))
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
