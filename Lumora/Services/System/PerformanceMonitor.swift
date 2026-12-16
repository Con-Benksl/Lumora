//
//  PerformanceMonitor.swift
//  Lumora
//
//  Ultra-lightweight system telemetry sampler (CPU, Memory, Battery, Network, Disk, Top Processes).
//  Heavy metrics (battery IORegistry details, disk, top CPU processes, sparkline history) are
//  sampled ONLY while the Telemetry dashboard is actively open.
//

import Combine
import Darwin
import Foundation
import IOKit
import IOKit.ps

struct ProcessCPUItem: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let cpuPercent: Double
}

struct TelemetrySnapshot: Equatable {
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

@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published private(set) var snapshot = TelemetrySnapshot.empty

    private var timer: Timer?
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64, time: Date)?
    private var isActive = false
    private var isDetailed = false
    private var lastProcessPoll: Date = .distantPast
    private var cachedTopProcesses: [ProcessCPUItem] = []

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        reconfigureTimer()
    }

    func setDetailedActive(_ detailed: Bool) {
        guard detailed != isDetailed else { return }
        isDetailed = detailed
        if detailed {
            lastProcessPoll = .distantPast
        }
        reconfigureTimer()
    }

    private func reconfigureTimer() {
        timer?.invalidate()
        timer = nil
        guard isActive || isDetailed else { return }
        let interval: TimeInterval = isDetailed ? 1.5 : 2.0
        sample()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func sample() {
        var next = snapshot
        let cpu = readCPU()
        next.cpuUsage = cpu.total
        next.cpuUserRatio = cpu.user
        next.cpuSystemRatio = cpu.system

        var cpuHist = next.cpuHistory
        cpuHist.append(cpu.total)
        if cpuHist.count > 24 { cpuHist.removeFirst(cpuHist.count - 24) }
        next.cpuHistory = cpuHist

        let bat = readBatteryBasic()
        next.batteryLevel = bat.level
        next.isCharging = bat.charging
        next.isPluggedIn = bat.plugged
        next.batteryTimeRemainingMin = bat.timeRemainingMin

        if isDetailed {
            next.loadAverage1m = readLoadAverage()

            let mem = readMemory()
            next.memoryUsedGB = mem.usedGB
            next.memoryTotalGB = mem.totalGB
            next.memoryRatio = mem.ratio
            next.memoryActiveGB = mem.activeGB
            next.memoryWiredGB = mem.wiredGB
            next.memoryCompressedGB = mem.compressedGB

            let net = readNetwork()
            next.downloadBytesPerSec = net.down
            next.uploadBytesPerSec = net.up
            var netHist = next.netDownHistory
            netHist.append(net.down / 1_048_576.0)
            if netHist.count > 24 { netHist.removeFirst(netHist.count - 24) }
            next.netDownHistory = netHist

            let disk = readDisk()
            next.diskFreeGB = disk.freeGB
            next.diskTotalGB = disk.totalGB
            next.diskUsedRatio = disk.usedRatio

            let smartBat = readSmartBatteryDetails()
            next.batteryWatts = smartBat.watts
            next.batteryTempC = smartBat.tempC
            next.batteryCycleCount = smartBat.cycles
            next.batteryHealthPercent = smartBat.healthPct

            next.topProcesses = cachedTopProcesses
            if Date().timeIntervalSince(lastProcessPoll) >= 2.8 {
                lastProcessPoll = Date()
                pollTopProcessesAsync()
            }
        }

        snapshot = next
    }

    // MARK: - CPU & Load

    private func readCPU() -> (total: Double, user: Double, system: Double) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (snapshot.cpuUsage, snapshot.cpuUserRatio, snapshot.cpuSystemRatio)
        }

        let cur = (
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
        defer { prevCPUTicks = cur }
        guard let prev = prevCPUTicks else {
            return (snapshot.cpuUsage, snapshot.cpuUserRatio, snapshot.cpuSystemRatio)
        }

        let du = cur.user &- prev.user
        let ds = cur.system &- prev.system
        let di = cur.idle &- prev.idle
        let dn = cur.nice &- prev.nice
        let total = du + ds + di + dn
        guard total > 0 else { return (0, 0, 0) }
        let u = min(max(Double(du + dn) / Double(total), 0), 1)
        let s = min(max(Double(ds) / Double(total), 0), 1)
        return (min(max(u + s, 0), 1), u, s)
    }

    private func readLoadAverage() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 {
            return loads[0]
        }
        return 0
    }

    // MARK: - Memory

    private func readMemory() -> (usedGB: Double, totalGB: Double, ratio: Double, activeGB: Double, wiredGB: Double, compressedGB: Double) {
        let total = Double(Foundation.ProcessInfo.processInfo.physicalMemory)
        let gb = 1_073_741_824.0
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, total > 0 else { return (0, total / gb, 0, 0, 0, 0) }
        let pageSize = Double(vm_kernel_page_size)
        let active = Double(stats.active_count) * pageSize
        let wired = Double(stats.wire_count) * pageSize
        let compressed = Double(stats.compressor_page_count) * pageSize
        let used = active + wired + compressed
        return (used / gb, total / gb, min(max(used / total, 0), 1), active / gb, wired / gb, compressed / gb)
    }

    // MARK: - Battery (IOPS + AppleSmartBattery IORegistry)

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
            let validTime = (rawTime != nil && rawTime! > 0 && rawTime! < 3000) ? rawTime : nil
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
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return (nil, nil, nil, nil)
        }

        var watts: Double? = nil
        if let voltageMV = (props["Voltage"] as? NSNumber)?.doubleValue,
           let ampMA = (props["InstantAmperage"] as? NSNumber)?.int64Value {
            let signedMA = Double(ampMA)
            let w = abs(voltageMV * signedMA) / 1_000_000.0
            if w > 0.1 && w < 200 {
                watts = w
            }
        }
        if watts == nil, let adapter = props["AdapterDetails"] as? [String: Any],
           let adapterWatts = (adapter["Watts"] as? NSNumber)?.doubleValue, adapterWatts > 0 {
            watts = adapterWatts
        }

        var tempC: Double? = nil
        if let rawTemp = (props["Temperature"] as? NSNumber)?.doubleValue, rawTemp > 1000 {
            tempC = (rawTemp - 2731.5) / 10.0
            if tempC! < 0 || tempC! > 95 {
                tempC = rawTemp / 100.0
            }
        }

        let cycles = (props["CycleCount"] as? NSNumber)?.intValue

        var healthPct: Int? = nil
        let rawMax = (props["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
            ?? (props["NominalChargeCapacity"] as? NSNumber)?.doubleValue
        let design = (props["DesignCapacity"] as? NSNumber)?.doubleValue
        if let rawMax, let design, design > 0 {
            healthPct = min(100, max(1, Int((rawMax / design * 100.0).rounded())))
        }

        return (watts, tempC, cycles, healthPct)
    }

    // MARK: - Network & Disk

    private func readNetwork() -> (down: Double, up: Double) {
        var ptr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ptr) == 0, let first = ptr else { return (0, 0) }
        defer { freeifaddrs(ptr) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data {
                let netData = data.assumingMemoryBound(to: if_data.self).pointee
                rx &+= UInt64(netData.ifi_ibytes)
                tx &+= UInt64(netData.ifi_obytes)
            }
            cursor = current.pointee.ifa_next
        }

        let now = Date()
        defer { prevNet = (rx, tx, now) }
        guard let prev = prevNet else { return (0, 0) }
        let dt = now.timeIntervalSince(prev.time)
        guard dt > 0.1 else { return (snapshot.downloadBytesPerSec, snapshot.uploadBytesPerSec) }
        let down = rx >= prev.rx ? Double(rx - prev.rx) / dt : 0
        let up = tx >= prev.tx ? Double(tx - prev.tx) / dt : 0
        return (down, up)
    }

    private func readDisk() -> (freeGB: Double, totalGB: Double, usedRatio: Double) {
        let gb = 1_000_000_000.0
        guard let vals = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let total = vals.volumeTotalCapacity, total > 0 else {
            return (0, 0, 0)
        }
        let free = Double(vals.volumeAvailableCapacityForImportantUsage ?? 0)
        let totalD = Double(total)
        let ratio = min(max((totalD - free) / totalD, 0), 1)
        return (free / gb, totalD / gb, ratio)
    }

    // MARK: - Top CPU Processes (Async, Detailed-Only)

    private func pollTopProcessesAsync() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/ps")
            proc.arguments = ["-Aceo", "pcpu=,comm="]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard let text = String(data: data, encoding: .utf8) else { return }

                var grouped: [String: Double] = [:]
                for line in text.split(separator: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { continue }
                    let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
                    guard parts.count == 2, let cpu = Double(parts[0]), cpu >= 0.3 else { continue }
                    let rawName = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    var shortName = URL(fileURLWithPath: rawName).lastPathComponent
                    if let helperRange = shortName.range(of: " Helper") {
                        shortName = String(shortName[..<helperRange.lowerBound])
                    }
                    guard shortName != "ps", shortName != "kernel_task" else { continue }
                    grouped[shortName, default: 0] += cpu
                }

                let top = grouped
                    .sorted { $0.value > $1.value }
                    .prefix(3)
                    .map { ProcessCPUItem(id: $0.key, name: $0.key, cpuPercent: $0.value) }

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.cachedTopProcesses = top
                    if self.isDetailed {
                        var updated = self.snapshot
                        updated.topProcesses = top
                        self.snapshot = updated
                    }
                }
            } catch {}
        }
    }

    static func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 { return String(format: "%.1f MB/s", bytesPerSec / 1_048_576) }
        if bytesPerSec >= 1_024 { return String(format: "%.0f KB/s", bytesPerSec / 1_024) }
        return "0 KB/s"
    }
}
