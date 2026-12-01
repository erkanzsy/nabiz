import SwiftUI
import AppKit

// MARK: - Palette

enum Palette {
    static let cpu = Color(red: 0.25, green: 0.56, blue: 1.0)
    static let memory = Color(red: 0.62, green: 0.40, blue: 1.0)
    static let wired = Color(red: 1.0, green: 0.62, blue: 0.20)
    static let compressed = Color(red: 1.0, green: 0.36, blue: 0.56)
    static let cached = Color(red: 0.20, green: 0.78, blue: 0.80)
    static let brand = LinearGradient(colors: [Color(red: 0.33, green: 0.45, blue: 1.0),
                                               Color(red: 0.80, green: 0.35, blue: 0.95)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

enum Machine {
    static let summary: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        let chip = String(cString: buf)
        let gb = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
        return "\(chip.isEmpty ? "Mac" : chip) · \(gb) GB bellek"
    }()
}

struct Card: ViewModifier {
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

extension View {
    func card(padding: CGFloat = 12) -> some View { modifier(Card(padding: padding)) }
}

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject var m: Monitor
    @State private var sort: ProcSort = .cpu

    var body: some View {
        VStack(spacing: 10) {
            HeaderView()
            HealthBanner()
            HStack(spacing: 10) {
                CPUCard()
                MemoryCard()
            }
            MemoryBreakdown()
            StatStrip()
            ProcessSection(sort: $sort)
            FooterView()
        }
        .padding(14)
        .frame(width: 384)
    }
}

// MARK: - Header

struct HeaderView: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.brand)
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .shadow(color: Color(red: 0.5, green: 0.4, blue: 1).opacity(0.35), radius: 6, y: 2)

            VStack(alignment: .leading, spacing: 1) {
                Text("Nabız").font(.system(size: 15, weight: .semibold))
                Text(Machine.summary).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Label(Fmt.uptime(m.snap.uptime), systemImage: "clock")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Son yeniden başlatmadan bu yana geçen süre")
                Text(String(format: "Yük %.1f", m.snap.load).replacingOccurrences(of: ".", with: ","))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.bottom, 2)
    }
}

// MARK: - Health banner

struct HealthBanner: View {
    @EnvironmentObject var m: Monitor
    @State private var confirming = false

    var body: some View {
        let h = m.health
        let culprit = h.culpritID.flatMap { id in m.snap.groups.first { $0.id == id } }
        HStack(spacing: 11) {
            PulseDot(color: h.level.color, active: h.level != .good)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(h.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if h.level > .good, let g = culprit, g.killable {
                KillButton(confirming: $confirming, prominent: true) { m.terminate(g) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(h.level.color.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(h.level.color.opacity(0.28), lineWidth: 0.6))
    }
}

struct PulseDot: View {
    let color: Color
    let active: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.18))
                .frame(width: 22, height: 22)
            Image(systemName: "circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(color)
                .opacity(active ? 1 : 0.9)
        }
        .frame(width: 22, height: 22)
    }
}

// MARK: - Metric cards

struct LevelChip: View {
    let level: Level
    var body: some View {
        Text(level == .good ? "Rahat" : level == .busy ? "Yoğun" : "Zorlanıyor")
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(level.color)
            .background(Capsule().fill(level.color.opacity(0.14)))
    }
}

struct CardTitle: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
    }
}

struct BigNumber: View {
    let value: String
    let unit: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(unit)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }
}

struct CPUCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                CardTitle(title: "İşlemci", icon: "cpu")
                Spacer()
                LevelChip(level: m.cpuLevel)
            }
            BigNumber(value: "\(Int(m.snap.cpu.rounded()))", unit: "%")
            Sparkline(data: m.cpuHistory, valid: m.validSamples, color: Palette.cpu)
            HStack {
                Text("Kullanıcı \(Int(m.snap.cpuUser.rounded()))%")
                Spacer()
                Text("Sistem \(Int(m.snap.cpuSystem.rounded()))%")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .card()
    }
}

struct MemoryCard: View {
    @EnvironmentObject var m: Monitor
    var body: some View {
        let mem = m.snap.memory
        let usedGB = Double(mem.used) / 1_073_741_824
        let totalGB = Double(mem.total) / 1_073_741_824
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                CardTitle(title: "Bellek", icon: "memorychip")
                Spacer()
                LevelChip(level: m.memoryLevel)
            }
            BigNumber(value: String(format: "%.1f", usedGB).replacingOccurrences(of: ".", with: ","),
                      unit: "/ \(Int(totalGB.rounded())) GB")
            Sparkline(data: m.memHistory, color: Palette.memory)
            HStack {
                Text("Swap \(Fmt.bytes(m.snap.swap.used))")
                Spacer()
                Text(pressureText(mem.pressure))
                    .foregroundStyle(mem.pressure >= 4 ? .red : mem.pressure >= 2 ? .orange : .secondary)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .card()
    }

    private func pressureText(_ p: Int) -> String {
        p >= 4 ? "Baskı kritik" : p >= 2 ? "Baskı yüksek" : "Baskı normal"
    }
}

struct Sparkline: View {
    let data: [Double]
    var valid: Int = .max
    let color: Color

    var body: some View {
        let start = max(0, data.count - min(valid, data.count))
        let n = data.count
        ZStack {
            SparkShape(data: data, start: start, count: n, closed: true)
                .fill(LinearGradient(colors: [color.opacity(0.38), color.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))
            SparkShape(data: data, start: start, count: n, closed: false)
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 40)
        .drawingGroup()
    }
}

/// Smoothed line through the samples, right-aligned on a fixed time axis (0...100 scale).
struct SparkShape: Shape {
    let data: [Double]
    let start: Int
    let count: Int
    let closed: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard count > 1, data.count - start > 1 else { return p }
        let dx = rect.width / CGFloat(count - 1)
        func pt(_ i: Int) -> CGPoint {
            let v = CGFloat(min(100, max(0, data[i]))) / 100
            return CGPoint(x: CGFloat(i) * dx, y: rect.maxY - v * (rect.height - 2) - 1)
        }
        p.move(to: pt(start))
        for i in (start + 1)..<data.count {
            let a = pt(i - 1), b = pt(i)
            let mid = (a.x + b.x) / 2
            p.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
        }
        if closed {
            p.addLine(to: CGPoint(x: pt(data.count - 1).x, y: rect.maxY))
            p.addLine(to: CGPoint(x: pt(start).x, y: rect.maxY))
            p.closeSubpath()
        }
        return p
    }
}

// MARK: - Memory breakdown

struct MemoryBreakdown: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        let mem = m.snap.memory
        let segments: [(String, UInt64, Color)] = [
            ("Uygulama", mem.app, Palette.memory),
            ("Sabit", mem.wired, Palette.wired),
            ("Sıkıştırılmış", mem.compressed, Palette.compressed),
            ("Önbellek", mem.cached, Palette.cached),
            ("Boş", mem.free, Color.primary.opacity(0.15)),
        ]
        let total = Double(max(mem.total, 1))
        VStack(alignment: .leading, spacing: 9) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(segments, id: \.0) { seg in
                        let w = geo.size.width * CGFloat(Double(seg.1) / total)
                        if w > 0.5 {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(seg.2)
                                .frame(width: max(0, w - 2))
                        }
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())

            HStack(alignment: .top, spacing: 0) {
                ForEach(segments, id: \.0) { seg in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Circle().fill(seg.2).frame(width: 6, height: 6)
                            Text(seg.0).lineLimit(1)
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        Text(Fmt.bytes(seg.1))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .padding(.leading, 10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .card()
    }
}

// MARK: - Stat strip

struct StatTile: View {
    let icon: String
    let value: String
    let label: String
    var tint: Color = .secondary

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(height: 16)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

struct StatStrip: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        let s = m.snap
        HStack(spacing: 8) {
            StatTile(icon: "internaldrive", value: Fmt.bytes(UInt64(max(0, s.disk.free))), label: "Boş disk",
                     tint: s.disk.freeFraction < 0.08 ? .red : .secondary)
            StatTile(icon: "arrow.down.circle", value: Fmt.rate(s.netIn), label: "↑ " + Fmt.rate(s.netOut))
            batteryTile(s.battery)
            thermalTile(s.thermal)
        }
    }

    @ViewBuilder
    private func batteryTile(_ b: BatteryInfo?) -> some View {
        if let b {
            let bucket = b.percent > 87 ? 100 : b.percent > 62 ? 75 : b.percent > 37 ? 50 : b.percent > 12 ? 25 : 0
            let icon = b.charging ? "battery.100percent.bolt" : "battery.\(bucket)percent"
            let label: String = {
                if b.charging { return "Şarj oluyor" }
                if b.onAC { return "Prizde" }
                if let mins = b.minutesLeft { return "\(mins / 60) sa \(mins % 60) dk" }
                return "Pilde"
            }()
            StatTile(icon: icon, value: "%\(b.percent)", label: label,
                     tint: b.charging ? .green : b.percent <= 15 ? .red : .secondary)
        } else {
            StatTile(icon: "powerplug", value: "Prizde", label: "Güç")
        }
    }

    private func thermalTile(_ t: ProcessInfo.ThermalState) -> some View {
        let (text, color): (String, Color) = {
            switch t {
            case .nominal: return ("Normal", .secondary)
            case .fair: return ("Ilık", .yellow)
            case .serious: return ("Sıcak", .orange)
            case .critical: return ("Kritik", .red)
            @unknown default: return ("—", .secondary)
            }
        }()
        return StatTile(icon: "thermometer.medium", value: text, label: "Sıcaklık", tint: color)
    }
}

// MARK: - Processes

struct ProcessSection: View {
    @EnvironmentObject var m: Monitor
    @Binding var sort: ProcSort

    var body: some View {
        let groups = m.topGroups(by: sort)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("En çok kullananlar")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker("", selection: $sort) {
                    ForEach(ProcSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 150)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 1) {
                ForEach(groups) { g in
                    ProcessRow(group: g, sort: sort, totalMemory: m.snap.memory.total,
                               highlighted: g.id == m.health.culpritID && m.health.level > .good)
                }
            }
            .padding(4)
            .card(padding: 0)
        }
    }
}

struct ProcessRow: View {
    @EnvironmentObject var m: Monitor
    let group: ProcGroup
    let sort: ProcSort
    let totalMemory: UInt64
    let highlighted: Bool
    @State private var hover = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(group: group)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if (hover || confirming) && group.killable {
                KillButton(confirming: $confirming) { m.terminate(group) }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(primary)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 56, height: 3)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(barColor)
                                .frame(width: 56 * fraction, height: 3)
                        }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(highlighted ? m.health.level.color.opacity(0.10) : hover ? Color.primary.opacity(0.06) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help(group.killable ? "\(group.topChild) — kapatmak için ✕" : "\(group.topChild) — sistem işlemi")
    }

    private var fraction: CGFloat {
        switch sort {
        case .cpu: return CGFloat(min(1, group.cpu / 100))
        case .memory: return CGFloat(min(1, Double(group.memory) / Double(max(totalMemory, 1)) * 2))
        }
    }

    private var barColor: Color {
        switch sort {
        case .cpu: return group.cpu > 80 ? .red : group.cpu > 40 ? .orange : Palette.cpu
        case .memory: return Double(group.memory) > Double(totalMemory) * 0.3 ? .red : Palette.memory
        }
    }

    private var primary: String {
        switch sort {
        case .cpu: return String(format: "%.0f%%", group.cpu)
        case .memory: return Fmt.bytes(group.memory)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if group.count > 1 { parts.append("\(group.count) işlem") }
        switch sort {
        case .cpu: parts.append(Fmt.bytes(group.memory))
        case .memory: parts.append(String(format: "%%%.0f işlemci", group.cpu))
        }
        if !group.killable { parts.append("sistem") }
        return parts.joined(separator: " · ")
    }
}

struct KillButton: View {
    @Binding var confirming: Bool
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button {
            if confirming {
                action()
                confirming = false
            } else {
                withAnimation(.snappy) { confirming = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    withAnimation(.snappy) { confirming = false }
                }
            }
        } label: {
            if confirming {
                Text("Emin misin?")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Color.red))
            } else if prominent {
                Text("Kapat")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .foregroundStyle(.primary)
                    .background(Capsule().fill(Color.primary.opacity(0.1)))
            } else {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .help("Uygulamayı kapat")
    }
}

struct AppIcon: View {
    let group: ProcGroup
    private static var cache: [String: NSImage] = [:]

    var body: some View {
        if let bundle = group.bundlePath {
            Image(nsImage: Self.icon(for: bundle))
                .resizable()
                .interpolation(.high)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                Image(systemName: group.killable ? "terminal.fill" : "gearshape.2.fill")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(1.5)
        }
    }

    private static func icon(for path: String) -> NSImage {
        if let c = cache[path] { return c }
        let img = NSWorkspace.shared.icon(forFile: path)
        cache[path] = img
        return img
    }
}

// MARK: - Footer

struct FooterView: View {
    @EnvironmentObject var m: Monitor

    var body: some View {
        VStack(spacing: 6) {
            if let err = m.loginError {
                Text(err).font(.system(size: 10)).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                Menu {
                    Toggle("Oturum açılışında başlat", isOn: Binding(get: { m.launchAtLogin },
                                                                     set: { m.setLaunchAtLogin($0) }))
                    Toggle("Sorun olunca bildirim gönder", isOn: $m.notificationsOn)
                    Toggle("Menü çubuğunda yüzdeyi göster", isOn: $m.showPercent)
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 6)
                .help("Ayarlar")

                FooterButton(title: "Etkinlik Monitörü", icon: "chart.bar.xaxis") { m.openActivityMonitor() }
                Spacer()
                HStack(spacing: 4) {
                    Circle().fill(Color.green).frame(width: 5, height: 5)
                    Text("Canlı · 2 sn").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                FooterButton(title: "Çık", icon: "power") { NSApp.terminate(nil) }
            }
        }
        .padding(.top, 2)
    }
}

struct FooterButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hover ? Color.primary.opacity(0.08) : .clear))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { hover = $0 }
    }
}
