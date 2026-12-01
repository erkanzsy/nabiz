import Foundation
import AppKit
import SwiftUI
import ServiceManagement
import UserNotifications

enum Level: Int, Comparable {
    case good = 0, busy = 1, strained = 2
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

    var color: Color {
        switch self {
        case .good: return .green
        case .busy: return .orange
        case .strained: return .red
        }
    }
    var nsColor: NSColor {
        switch self {
        case .good: return .systemGreen
        case .busy: return .systemOrange
        case .strained: return .systemRed
        }
    }
}

struct Health {
    enum Kind: String { case memory, cpu, thermal, disk, none }
    var level: Level = .good
    var kind: Kind = .none
    var title = "Her şey yolunda"
    var detail = "Sistem rahat çalışıyor."
    var culpritID: String?
}

enum ProcSort: String, CaseIterable { case cpu = "İşlemci", memory = "Bellek" }

@MainActor
final class Monitor: ObservableObject {
    static let shared = Monitor()
    static let historyLength = 60
    static let interval: TimeInterval = 2

    @Published private(set) var snap = Snapshot()
    @Published private(set) var cpuHistory = [Double](repeating: 0, count: historyLength)
    @Published private(set) var memHistory = [Double](repeating: 0, count: historyLength)
    @Published private(set) var health = Health()
    @Published private(set) var ready = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?

    @AppStorage("notifications") var notificationsOn = true { didSet { objectWillChange.send(); if notificationsOn { requestNotifications() } } }
    @AppStorage("showPercent") var showPercent = true { didSet { objectWillChange.send() } }
    @AppStorage("didSetupLogin") private var didSetupLogin = false

    private let sampler = Sampler()
    private let queue = DispatchQueue(label: "nabiz.sampler", qos: .utility)
    private var timer: Timer?
    private var sampling = false
    private var sampleCount = 0
    var validSamples: Int { max(0, sampleCount - 1) }
    private var problemSince: [Health.Kind: Date] = [:]
    private var lastAlert: [Health.Kind: Date] = [:]

    init() {
        if !didSetupLogin {
            didSetupLogin = true
            setLaunchAtLogin(true)
        }
        if notificationsOn { requestNotifications() }
        tick()
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Sampling

    private func tick() {
        guard !sampling else { return }
        sampling = true
        let sampler = self.sampler
        queue.async {
            let s = sampler.sample()
            DispatchQueue.main.async { [weak self] in
                self?.apply(s)
            }
        }
    }

    private func apply(_ s: Snapshot) {
        sampling = false
        let first = sampleCount == 0
        sampleCount += 1
        snap = s
        if !first {
            cpuHistory.removeFirst(); cpuHistory.append(s.cpu)
            memHistory.removeFirst(); memHistory.append(s.memory.usedFraction * 100)
            ready = true
        } else {
            // prime memory history so the chart doesn't start from zero
            memHistory = memHistory.map { _ in s.memory.usedFraction * 100 }
        }
        health = evaluate(s)
        checkAlerts()
    }

    // MARK: Views helpers

    func topGroups(by sort: ProcSort, limit: Int = 6) -> [ProcGroup] {
        switch sort {
        case .cpu: return Array(snap.groups.sorted { $0.cpu > $1.cpu }.prefix(limit))
        case .memory: return Array(snap.groups.sorted { $0.memory > $1.memory }.prefix(limit))
        }
    }

    var recentCPU: Double {
        let tail = cpuHistory.suffix(3)
        return tail.reduce(0, +) / Double(tail.count)
    }

    var cpuLevel: Level {
        recentCPU > 85 ? .strained : recentCPU > 60 ? .busy : .good
    }

    var memoryLevel: Level {
        let m = snap.memory
        if m.pressure >= 4 { return .strained }
        if m.pressure >= 2 { return .busy }
        let swapFrac = snap.swap.total > 0 ? Double(snap.swap.used) / Double(snap.swap.total) : 0
        if m.usedFraction > 0.92 && swapFrac > 0.6 { return .busy }
        return .good
    }

    // MARK: Health

    private func evaluate(_ s: Snapshot) -> Health {
        var h = Health()
        let byMem = s.groups.max { $0.memory < $1.memory }
        let byCPU = s.groups.max { $0.cpu < $1.cpu }

        if s.thermal == .serious || s.thermal == .critical {
            h = Health(level: .strained, kind: .thermal, title: "Mac ısındı",
                       detail: "Sistem performansı düşürüyor. Yoğun işleri azaltmak iyi gelir.",
                       culpritID: byCPU?.id)
            return h
        }

        let mem = memoryLevel
        let cpu = cpuLevel
        if mem >= cpu && mem > .good, let g = byMem {
            h = Health(level: mem, kind: .memory,
                       title: mem == .strained ? "Bellek tükeniyor" : "Bellek sıkışık",
                       detail: "\(g.name) \(Fmt.bytes(g.memory)) kullanıyor. Kapatmak rahatlatır.",
                       culpritID: g.id)
        } else if cpu > .good, let g = byCPU {
            h = Health(level: cpu, kind: .cpu,
                       title: cpu == .strained ? "İşlemci zorlanıyor" : "İşlemci yoğun",
                       detail: "\(g.name) işlemciyi %\(Int(g.cpu.rounded())) kullanıyor.",
                       culpritID: g.id)
        } else if s.disk.total > 0 && s.disk.freeFraction < 0.08 {
            h = Health(level: .busy, kind: .disk, title: "Disk dolmak üzere",
                       detail: "Yalnızca \(Fmt.bytes(UInt64(max(0, s.disk.free)))) boş alan kaldı.")
        } else if s.thermal == .fair {
            h = Health(level: .good, kind: .none, title: "Her şey yolunda",
                       detail: "Mac biraz ılık ama sorun yok.")
        }
        return h
    }

    // MARK: Notifications

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func checkAlerts() {
        let now = Date()
        let kind = health.level == .strained ? health.kind : .none
        for k in problemSince.keys where k != kind { problemSince[k] = nil }
        guard kind != .none, notificationsOn else { return }
        let since = problemSince[kind] ?? now
        problemSince[kind] = since
        guard now.timeIntervalSince(since) >= 60 else { return }
        if let last = lastAlert[kind], now.timeIntervalSince(last) < 15 * 60 { return }
        lastAlert[kind] = now

        let content = UNMutableNotificationContent()
        content.title = health.title
        content.body = health.detail
        content.sound = .default
        let req = UNNotificationRequest(identifier: "nabiz.\(kind.rawValue)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: Actions

    func terminate(_ g: ProcGroup) {
        if let bundle = g.bundlePath {
            let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == bundle }
            if !apps.isEmpty {
                apps.forEach { $0.terminate() }
                return
            }
        }
        for pid in g.pids { kill(pid, SIGTERM) }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Başlangıç ayarı yapılamadı: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

// MARK: - Formatting

enum Fmt {
    static func bytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        if gb >= 10 { return String(format: "%.0f GB", gb).replacingOccurrences(of: ".", with: ",") }
        if gb >= 1 { return String(format: "%.1f GB", gb).replacingOccurrences(of: ".", with: ",") }
        let mb = Double(b) / 1_048_576
        return String(format: "%.0f MB", mb)
    }

    static func rate(_ bps: Double) -> String {
        if bps >= 1_048_576 { return String(format: "%.1f MB/s", bps / 1_048_576).replacingOccurrences(of: ".", with: ",") }
        if bps >= 1024 { return String(format: "%.0f KB/s", bps / 1024) }
        return "0 KB/s"
    }

    static func uptime(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, h = m / 60, d = h / 24
        if d > 0 { return "\(d) g \(h % 24) sa" }
        if h > 0 { return "\(h) sa \(m % 60) dk" }
        return "\(m) dk"
    }
}
