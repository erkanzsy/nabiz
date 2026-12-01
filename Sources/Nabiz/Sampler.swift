import Foundation
import Darwin
import IOKit.ps

// MARK: - Data

struct MemoryInfo {
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory
    var used: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    /// 1 = normal, 2 = warning, 4 = critical (kern.memorystatus_vm_pressure_level)
    var pressure: Int = 1
    var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }
}

struct SwapInfo {
    var total: UInt64 = 0
    var used: UInt64 = 0
}

struct DiskInfo {
    var free: Int64 = 0
    var total: Int64 = 0
    var freeFraction: Double { total > 0 ? Double(free) / Double(total) : 1 }
}

struct BatteryInfo {
    var percent: Int
    var charging: Bool
    var onAC: Bool
    var minutesLeft: Int?
}

struct ProcGroup: Identifiable, Hashable {
    let id: String
    let name: String
    let bundlePath: String?
    let iconPath: String
    var cpu: Double
    var memory: UInt64
    var count: Int
    var topChild: String
    var pids: [pid_t]
    var killable: Bool
}

struct Snapshot {
    var cpu: Double = 0
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var memory = MemoryInfo()
    var swap = SwapInfo()
    var disk = DiskInfo()
    var battery: BatteryInfo?
    var thermal: ProcessInfo.ThermalState = .nominal
    var netIn: Double = 0
    var netOut: Double = 0
    var load: Double = 0
    var uptime: TimeInterval = 0
    var groups: [ProcGroup] = []
}

// MARK: - Sampler (runs on a private serial queue)

final class Sampler: @unchecked Sendable {
    private var prevTicks: (busyUser: UInt64, system: UInt64, idle: UInt64)?
    private var prevProc: [pid_t: (ns: UInt64, precise: Bool)] = [:]
    private var prevStamp: UInt64 = 0
    private var prevNet: (UInt64, UInt64)?
    private var prevGroupCPU: [String: Double] = [:]
    private var groupCache: [String: (key: String, name: String, bundle: String?, icon: String)] = [:]
    private var disk = DiskInfo()
    private var diskStamp: UInt64 = 0
    private let numer: UInt64
    private let denom: UInt64
    private let myUID = getuid()
    private let myPID = getpid()

    init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        numer = UInt64(tb.numer)
        denom = UInt64(max(tb.denom, 1))
    }

    func sample() -> Snapshot {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let elapsed = prevStamp > 0 ? Double(now - prevStamp) : 0
        prevStamp = now

        var s = Snapshot()
        readCPU(&s)
        s.memory = readMemory()
        s.swap = readSwap()
        s.groups = readProcesses(elapsedNs: elapsed)
        readNetwork(&s, elapsedNs: elapsed)
        if now - diskStamp > 30_000_000_000 || diskStamp == 0 {
            disk = readDisk()
            diskStamp = now
        }
        s.disk = disk
        s.battery = readBattery()
        s.thermal = ProcessInfo.processInfo.thermalState
        var boot = timeval()
        var bsz = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &bsz, nil, 0) == 0 {
            s.uptime = Date().timeIntervalSince1970 - Double(boot.tv_sec)
        }
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { s.load = loads[0] }
        return s
    }

    // MARK: CPU

    private func readCPU(_ s: inout Snapshot) {
        var n: natural_t = 0
        var info: processor_info_array_t?
        var cnt: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &cnt) == KERN_SUCCESS,
              let info else { return }
        var user: UInt64 = 0, sys: UInt64 = 0, idle: UInt64 = 0
        for i in 0..<Int(n) {
            let b = Int(CPU_STATE_MAX) * i
            user += UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]))
            user += UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)]))
            sys += UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]))
        }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                      vm_size_t(Int(cnt) * MemoryLayout<integer_t>.stride))
        if let p = prevTicks, user >= p.busyUser, sys >= p.system, idle >= p.idle {
            let du = Double(user - p.busyUser), ds = Double(sys - p.system), di = Double(idle - p.idle)
            let total = du + ds + di
            if total > 0 {
                s.cpuUser = du / total * 100
                s.cpuSystem = ds / total * 100
                s.cpu = s.cpuUser + s.cpuSystem
            }
        }
        prevTicks = (user, sys, idle)
    }

    // MARK: Memory

    private func readMemory() -> MemoryInfo {
        var m = MemoryInfo()
        var st = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &st) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if r == KERN_SUCCESS {
            let pg = UInt64(vm_kernel_page_size)
            let internalPages = UInt64(st.internal_page_count)
            let purge = UInt64(st.purgeable_count)
            m.app = (internalPages > purge ? internalPages - purge : 0) * pg
            m.wired = UInt64(st.wire_count) * pg
            m.compressed = UInt64(st.compressor_page_count) * pg
            m.cached = (UInt64(st.external_page_count) + purge) * pg
            m.used = min(m.total, m.app + m.wired + m.compressed)
            let rest = m.used + m.cached
            m.free = m.total > rest ? m.total - rest : 0
        }
        var lvl: Int32 = 1
        var sz = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &lvl, &sz, nil, 0) == 0 {
            m.pressure = Int(lvl)
        }
        return m
    }

    private func readSwap() -> SwapInfo {
        var x = xsw_usage()
        var sz = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &x, &sz, nil, 0) == 0 else { return SwapInfo() }
        return SwapInfo(total: x.xsu_total, used: x.xsu_used)
    }

    // MARK: Processes

    private struct PSRow {
        let pid: pid_t
        let uid: uid_t
        let rssKB: UInt64
        let seconds: Double
        let path: String
    }

    private func runPS() -> [PSRow] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,uid=,rss=,time=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let psPID = p.processIdentifier
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var rows: [PSRow] = []
        rows.reserveCapacity(700)
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5,
                  let pid = pid_t(parts[0]), let uid = uid_t(parts[1]), let rss = UInt64(parts[2]),
                  pid != psPID else { continue }
            rows.append(PSRow(pid: pid, uid: uid, rssKB: rss,
                              seconds: Self.parseTime(parts[3]),
                              path: parts[4].trimmingCharacters(in: .whitespaces)))
        }
        return rows
    }

    /// [[dd-]hh:]mm:ss.ss
    private static func parseTime(_ s: Substring) -> Double {
        var days = 0.0
        var rest = s
        if let dash = s.firstIndex(of: "-") {
            days = Double(s[..<dash]) ?? 0
            rest = s[s.index(after: dash)...]
        }
        var total = 0.0
        var mult = 1.0
        for comp in rest.split(separator: ":").reversed() {
            total += (Double(comp) ?? 0) * mult
            mult *= 60
        }
        return total + days * 86400
    }

    private func groupInfo(for path: String) -> (key: String, name: String, bundle: String?, icon: String) {
        if let c = groupCache[path] { return c }
        let result: (String, String, String?, String)
        if let r = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app") : nil) {
            let bundle = String(path[..<r.lowerBound]) + ".app"
            let name = FileManager.default.displayName(atPath: bundle).replacingOccurrences(of: ".app", with: "")
            if name == "claude" {
                // Claude Code sessions run from a helper bundle; group them with the CLI
                result = ("n:Claude Code", "Claude Code", nil, path)
            } else {
                result = (bundle, name, bundle, bundle)
            }
        } else {
            let url = URL(fileURLWithPath: path)
            var name = url.lastPathComponent
            if let first = name.first, first.isNumber {
                // e.g. ~/.local/share/claude/versions/2.1.332 → "claude"
                let parent = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                if !parent.isEmpty { name = parent }
            }
            if name.isEmpty { name = path }
            if name == "claude" { name = "Claude Code" }
            result = (name == "Claude Code" ? "n:Claude Code" : "p:" + path, name, nil, path)
        }
        groupCache[path] = result
        return result
    }

    private func readProcesses(elapsedNs: Double) -> [ProcGroup] {
        let rows = runPS()
        var current: [pid_t: (ns: UInt64, precise: Bool)] = [:]
        current.reserveCapacity(rows.count)

        struct Acc {
            var name: String
            var bundle: String?
            var icon: String
            var cpu = 0.0
            var mem: UInt64 = 0
            var count = 0
            var top = ""
            var topScore = -1.0
            var pids: [pid_t] = []
            var killable = true
        }
        var groups: [String: Acc] = [:]

        for row in rows {
            if row.pid == myPID { continue }
            var ns = UInt64(row.seconds * 1_000_000_000)
            var mem = row.rssKB * 1024
            var precise = false
            var ru = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &ru) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(row.pid, RUSAGE_INFO_V4, $0)
                }
            }
            if ok == 0 {
                ns = (ru.ri_user_time &+ ru.ri_system_time) &* numer / denom
                mem = ru.ri_phys_footprint
                precise = true
            }
            current[row.pid] = (ns, precise)

            var cpu = 0.0
            if elapsedNs > 0, let prev = prevProc[row.pid], prev.precise == precise, ns >= prev.ns {
                cpu = Double(ns - prev.ns) / elapsedNs * 100
            }

            let info = groupInfo(for: row.path)
            var acc = groups[info.key] ?? Acc(name: info.name, bundle: info.bundle, icon: info.icon)
            acc.cpu += cpu
            acc.mem += mem
            acc.count += 1
            acc.pids.append(row.pid)
            if row.uid != myUID { acc.killable = false }
            let score = cpu * 1e10 + Double(mem)
            if score > acc.topScore {
                acc.topScore = score
                acc.top = URL(fileURLWithPath: row.path).lastPathComponent
            }
            groups[info.key] = acc
        }
        prevProc = current

        var smoothed: [String: Double] = [:]
        let result: [ProcGroup] = groups.map { key, a in
            let cpu = prevGroupCPU[key].map { $0 * 0.4 + a.cpu * 0.6 } ?? a.cpu
            smoothed[key] = a.cpu
            return ProcGroup(id: key, name: a.name, bundlePath: a.bundle, iconPath: a.icon,
                             cpu: cpu, memory: a.mem, count: a.count, topChild: a.top,
                             pids: a.pids, killable: a.killable)
        }
        prevGroupCPU = smoothed
        return result
    }

    // MARK: Network (en* interfaces)

    private func readNetwork(_ s: inout Snapshot, elapsedNs: Double) {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return }
        defer { freeifaddrs(ifap) }
        var inB: UInt64 = 0, outB: UInt64 = 0
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let data = ifa.ifa_data, String(cString: ifa.ifa_name).hasPrefix("en") {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                inB += UInt64(d.ifi_ibytes)
                outB += UInt64(d.ifi_obytes)
            }
            p = ifa.ifa_next
        }
        if let prev = prevNet, elapsedNs > 0 {
            let secs = elapsedNs / 1e9
            // counters are 32-bit and may wrap
            let di = inB >= prev.0 ? inB - prev.0 : (inB &+ (1 << 32)) &- prev.0
            let dout = outB >= prev.1 ? outB - prev.1 : (outB &+ (1 << 32)) &- prev.1
            s.netIn = Double(di) / secs
            s.netOut = Double(dout) / secs
        }
        prevNet = (inB, outB)
    }

    // MARK: Disk & battery

    private func readDisk() -> DiskInfo {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        else { return DiskInfo() }
        return DiskInfo(free: v.volumeAvailableCapacityForImportantUsage ?? 0, total: Int64(v.volumeTotalCapacity ?? 0))
    }

    private func readBattery() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cap = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maxCap = max(d[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let tte = d[kIOPSTimeToEmptyKey] as? Int ?? -1
            return BatteryInfo(percent: cap * 100 / maxCap, charging: charging, onAC: onAC,
                               minutesLeft: (!onAC && tte > 0) ? tte : nil)
        }
        return nil
    }
}
