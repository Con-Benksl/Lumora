//
//  PerformanceMonitor.swift
//  Lumora
//
//  Zero-fork, zero-leak, off-main-thread system telemetry sampler (CPU, Memory,
//  Battery, Network, Disk, Top Processes via Darwin proc_pidinfo CPU deltas).
//

import Combine
import Darwin
import Foundation
import IOKit
import IOKit.ps

nonisolated struct ProcessCPUItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let cpuPercent: Double
}

nonisolated struct TelemetrySnapshot: Equatable, Sendable {
    var cpuUsage: Double = 0
    var cpuUserRatio: Double = 0
    var cpuSystemRatio: Double = 0
    var loadAverage1m: Double = 0
    var cpuHistory: [Double] = []

    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var memoryRatio: Double = 0
    var memoryActiveGB: Double = 0
    var memoryWiredGB: Double = 0
    var memoryCompressedGB: Double = 0

    var batteryLevel: Double? = nil
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var batteryWatts: Double? = nil
    var batteryTempC: Double? = nil
    var batteryCycleCount: Int? = nil
    var batteryHealthPercent: Int? = nil
    var batteryTimeRemainingMin: Int? = nil

    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var netDownHistory: [Double] = []

    var diskFreeGB: Double = 0
    var diskTotalGB: Double = 0
    var diskUsedRatio: Double = 0

    var topProcesses: [ProcessCPUItem] = []

    static let empty = TelemetrySnapshot()
}

private nonisolated final class TelemetrySamplerEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.conbenksl.lumora.telemetry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNet: (rx: UInt32, tx: UInt32, time: Date)?
    private var prevProcCPUNs: [pid_t: UInt64] = [:]
    private var prevProcTime: Date?
    private var lastSlowMetaPoll: Date = .distantPast
    private var lastProcessPoll: Date = .distantPast
    private var current = TelemetrySnapshot.empty
    private var isActive = false
    private var isDetailed = false

    func configure(active: Bool, detailed: Bool, onSnapshot: @escaping @Sendable (TelemetrySnapshot) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let wantRunning = active || detailed
            if self.isActive == active && self.isDetailed == detailed && (self.timer != nil) == wantRunning {
                return
            }
            let becameDetailed = detailed && !self.isDetailed
            self.isActive = active
            self.isDetailed = detailed
            if becameDetailed {
                self.lastProcessPoll = .distantPast
                self.lastSlowMetaPoll = .distantPast
            }

            self.timer?.cancel()
            self.timer = nil
            guard wantRunning else {
                self.prevProcCPUNs.removeAll(keepingCapacity: false)
                self.prevProcTime = nil
                return
            }

            let intervalMs = detailed ? 1500 : 2000
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(intervalMs), leeway: .milliseconds(250))
            t.setEventHandler { [weak self] in
                guard let self else { return }
                onSnapshot(self.collect())
            }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
            self.isActive = false
            self.isDetailed = false
            self.prevProcCPUNs.removeAll(keepingCapacity: false)
            self.prevProcTime = nil
        }
    }

    private func collect() -> TelemetrySnapshot {
        let now = Date()
        var next = current

        // Share a single mach_host_self() port across CPU & Memory reads in this tick
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let cpu = readCPU(host: host)
        next.cpuUsage = cpu.total
        next.cpuUserRatio = cpu.user
        next.cpuSystemRatio = cpu.system
        next.cpuHistory.append(cpu.total)
        if next.cpuHistory.count > 24 { next.cpuHistory.removeFirst(next.cpuHistory.count - 24) }

        let bat = readBatteryBasic()
        next.batteryLevel = bat.level
        next.isCharging = bat.charging
        next.isPluggedIn = bat.plugged
        next.batteryTimeRemainingMin = bat.timeRemainingMin

        if isDetailed {
            var loads = [Double](repeating: 0, count: 3)
            if getloadavg(&loads, 3) > 0 { next.loadAverage1m = loads[0] }

            let mem = readMemory(host: host)
            next.memoryUsedGB = mem.usedGB
            next.memoryTotalGB = mem.totalGB
            next.memoryRatio = mem.ratio
            next.memoryActiveGB = mem.activeGB
            next.memoryWiredGB = mem.wiredGB
            next.memoryCompressedGB = mem.compressedGB

            let net = readNetwork(now: now)
            next.downloadBytesPerSec = net.down
            next.uploadBytesPerSec = net.up
            next.netDownHistory.append(net.down / 1_048_576.0)
            if next.netDownHistory.count > 24 { next.netDownHistory.removeFirst(next.netDownHistory.count - 24) }

            // Throttle slow-changing disk & SmartBattery IORegistry queries to every 10s
            if now.timeIntervalSince(lastSlowMetaPoll) >= 10.0 {
                lastSlowMetaPoll = now
                let disk = readDisk()
                next.diskFreeGB = disk.freeGB
                next.diskTotalGB = disk.totalGB
                next.diskUsedRatio = disk.usedRatio

                let smart = readSmartBatteryDetails()
                next.batteryWatts = smart.watts
                next.batteryTempC = smart.tempC
                next.batteryCycleCount = smart.cycles
                next.batteryHealthPercent = smart.healthPct
            }

            if now.timeIntervalSince(lastProcessPoll) >= 2.8 {
                lastProcessPoll = now
                next.topProcesses = readTopProcessesNative(now: now)
            }
        }

        current = next
        return next
    }

    private func readCPU(host: mach_port_t) -> (total: Double, user: Double, system: Double) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (current.cpuUsage, current.cpuUserRatio, current.cpuSystemRatio) }

        let cur = (user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                   idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
        defer { prevCPUTicks = cur }
        guard let prev = prevCPUTicks else { return (current.cpuUsage, current.cpuUserRatio, current.cpuSystemRatio) }

        // Safe monotonic deltas (prevents UInt64 overflow trap if counters ever dip)
        let du = cur.user >= prev.user ? cur.user - prev.user : 0
        let ds = cur.system >= prev.system ? cur.system - prev.system : 0
        let di = cur.idle >= prev.idle ? cur.idle - prev.idle : 0
        let dn = cur.nice >= prev.nice ? cur.nice - prev.nice : 0
        let total = du &+ ds &+ di &+ dn
        guard total > 0 else { return (0, 0, 0) }
        let u = min(max(Double(du &+ dn) / Double(total), 0), 1)
        let s = min(max(Double(ds) / Double(total), 0), 1)
        return (min(max(u + s, 0), 1), u, s)
    }

    private func readMemory(host: mach_port_t) -> (usedGB: Double, totalGB: Double, ratio: Double, activeGB: Double, wiredGB: Double, compressedGB: Double) {
        let total = Double(Foundation.ProcessInfo.processInfo.physicalMemory)
        let gb = 1_073_741_824.0
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, total > 0 else { return (0, total / gb, 0, 0, 0, 0) }
        let pageSize = Double(vm_kernel_page_size)
        let active = Double(stats.active_count) * pageSize
        let wired = Double(stats.wire_count) * pageSize
        let comp = Double(stats.compressor_page_count) * pageSize
        let used = active + wired + comp
        return (used / gb, total / gb, min(max(used / total, 0), 1), active / gb, wired / gb, comp / gb)
    }

    private func readBatteryBasic() -> (level: Double?, charging: Bool, plugged: Bool, timeRemainingMin: Int?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, false, true, nil)
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let cur = desc[kIOPSCurrentCapacityKey] as? Double,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Double, maxCap > 0 else { continue }
            let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let rawTime = (charging ? desc[kIOPSTimeToFullChargeKey] : desc[kIOPSTimeToEmptyKey]) as? Int
            let validTime = rawTime.flatMap { ($0 > 0 && $0 < 3000) ? $0 : nil }
            return (min(max(cur / maxCap, 0), 1), charging, plugged, validTime)
        }
        return (nil, false, true, nil)
    }

    private func readSmartBatteryDetails() -> (watts: Double?, tempC: Double?, cycles: Int?, healthPct: Int?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return (nil, nil, nil, nil) }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else { return (nil, nil, nil, nil) }

        var watts: Double?
        if let vMV = (props["Voltage"] as? NSNumber)?.doubleValue,
           let aMA = (props["InstantAmperage"] as? NSNumber)?.int64Value {
            let w = abs(vMV * Double(aMA)) / 1_000_000.0
            if w > 0.1 && w < 200 { watts = w }
        }
        if watts == nil, let adapter = props["AdapterDetails"] as? [String: Any],
           let aw = (adapter["Watts"] as? NSNumber)?.doubleValue, aw > 0 { watts = aw }

        var tempC: Double?
        if let rawTemp = (props["Temperature"] as? NSNumber)?.doubleValue, rawTemp > 1000 {
            let c = (rawTemp - 2731.5) / 10.0
            tempC = (c >= 0 && c <= 95) ? c : (rawTemp / 100.0)
        }

        let cycles = (props["CycleCount"] as? NSNumber)?.intValue
        var healthPct: Int?
        let rawMax = (props["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue ?? (props["NominalChargeCapacity"] as? NSNumber)?.doubleValue
        if let rawMax, let design = (props["DesignCapacity"] as? NSNumber)?.doubleValue, design > 0 {
            healthPct = min(100, max(1, Int((rawMax / design * 100.0).rounded())))
        }
        return (watts, tempC, cycles, healthPct)
    }

    private func readNetwork(now: Date) -> (down: Double, up: Double) {
        var ptr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ptr) == 0, let first = ptr else { return (0, 0) }
        defer { freeifaddrs(ptr) }

        var rx: UInt32 = 0, tx: UInt32 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = cursor {
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
               let namePtr = cur.pointee.ifa_name,
               let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let data = cur.pointee.ifa_data {
                // Only count physical/tethered en* interfaces (avoids VPN utun*/bridge*/awdl* double counting)
                let c0 = namePtr[0], c1 = namePtr[1]
                if c0 == CChar(UInt8(ascii: "e")) && c1 == CChar(UInt8(ascii: "n")) {
                    let net = data.assumingMemoryBound(to: if_data.self).pointee
                    rx &+= net.ifi_ibytes
                    tx &+= net.ifi_obytes
                }
            }
            cursor = cur.pointee.ifa_next
        }
        defer { prevNet = (rx, tx, now) }
        guard let prev = prevNet else { return (0, 0) }
        let dt = now.timeIntervalSince(prev.time)
        guard dt > 0.1 else { return (current.downloadBytesPerSec, current.uploadBytesPerSec) }
        // Unsigned 32-bit wrap-safe subtraction handles 4GB rollover cleanly
        let drx = Double(rx &- prev.rx)
        let dtx = Double(tx &- prev.tx)
        return (drx / dt, dtx / dt)
    }

    private func readDisk() -> (freeGB: Double, totalGB: Double, usedRatio: Double) {
        let gb = 1_000_000_000.0
        guard let vals = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let total = vals.volumeTotalCapacity, total > 0 else { return (0, 0, 0) }
        let free = Double(vals.volumeAvailableCapacityForImportantUsage ?? 0)
        let totalD = Double(total)
        return (free / gb, totalD / gb, min(max((totalD - free) / totalD, 0), 1))
    }

    /// Zero-fork native Darwin top-CPU process sampler using `proc_pidinfo(PROC_PIDTASKINFO)`.
    private func readTopProcessesNative(now: Date) -> [ProcessCPUItem] {
        let rawCount = proc_listallpids(nil, 0)
        guard rawCount > 0 else { return current.topProcesses }
        let capacity = Int(rawCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let pidCount = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard pidCount > 0 else { return current.topProcesses }
        let actualCount = min(Int(pidCount), capacity)

        var newCPUNs: [pid_t: UInt64] = [:]
        newCPUNs.reserveCapacity(actualCount)
        var deltas: [(pid: pid_t, cpuPct: Double)] = []
        let dtNs = prevProcTime.map { max(0.1, now.timeIntervalSince($0)) * 1_000_000_000.0 }
        let infoSize = Int32(MemoryLayout<proc_taskinfo>.size)

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 1 else { continue }
            var tinfo = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &tinfo, infoSize) == infoSize else { continue }
            let totalNs = tinfo.pti_total_user &+ tinfo.pti_total_system
            newCPUNs[pid] = totalNs
            if let dtNs, let prev = prevProcCPUNs[pid], totalNs >= prev {
                let pct = Double(totalNs - prev) / dtNs * 100.0
                if pct >= 0.3 { deltas.append((pid, pct)) }
            }
        }

        prevProcCPUNs = newCPUNs
        prevProcTime = now
        guard !deltas.isEmpty else { return current.topProcesses }

        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var grouped: [String: Double] = [:]
        for entry in deltas {
            let len = proc_name(entry.pid, &nameBuf, UInt32(nameBuf.count))
            guard len > 0 else { continue }
            var name = String(cString: nameBuf)
            if let range = name.range(of: " Helper") { name = String(name[..<range.lowerBound]) }
            guard !name.isEmpty, name != "kernel_task" else { continue }
            grouped[name, default: 0] += entry.cpuPct
        }
        return grouped.sorted { $0.value > $1.value }.prefix(3)
            .map { ProcessCPUItem(id: $0.key, name: $0.key, cpuPercent: $0.value) }
    }
}

@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published private(set) var snapshot = TelemetrySnapshot.empty

    private let engine = TelemetrySamplerEngine()
    private var isActive = false
    private var isDetailed = false

    isolated deinit { engine.stop() }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        syncEngine()
    }

    func setDetailedActive(_ detailed: Bool) {
        guard detailed != isDetailed else { return }
        isDetailed = detailed
        syncEngine()
    }

    func stop() {
        isActive = false
        isDetailed = false
        engine.stop()
    }

    private func syncEngine() {
        engine.configure(active: isActive, detailed: isDetailed) { [weak self] snap in
            Task { @MainActor [weak self] in self?.snapshot = snap }
        }
    }

    static func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 { return String(format: "%.1f MB/s", bytesPerSec / 1_048_576) }
        if bytesPerSec >= 1_024 { return String(format: "%.0f KB/s", bytesPerSec / 1_024) }
        return "0 KB/s"
    }
}
