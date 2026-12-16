//
//  PerformanceMonitor.swift
//  Lumora
//
//  Ultra-lightweight system telemetry sampler (CPU, Memory, Battery, Network).
//

import Combine
import Darwin
import Foundation
import IOKit.ps

struct TelemetrySnapshot: Equatable {
    var cpuUsage: Double = 0
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var memoryRatio: Double = 0
    var batteryLevel: Double? = nil
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0

    static let empty = TelemetrySnapshot()
}

@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published private(set) var snapshot = TelemetrySnapshot.empty

    private var timer: Timer?
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64, time: Date)?
    private var isActive = false

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            sample()
            timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.sample() }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func sample() {
        var next = TelemetrySnapshot()
        next.cpuUsage = readCPU()
        let mem = readMemory()
        next.memoryUsedGB = mem.usedGB
        next.memoryTotalGB = mem.totalGB
        next.memoryRatio = mem.ratio
        let bat = readBattery()
        next.batteryLevel = bat.level
        next.isCharging = bat.charging
        next.isPluggedIn = bat.plugged
        let net = readNetwork()
        next.downloadBytesPerSec = net.down
        next.uploadBytesPerSec = net.up
        snapshot = next
    }

    private func readCPU() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return snapshot.cpuUsage }

        let cur = (
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
        defer { prevCPUTicks = cur }
        guard let prev = prevCPUTicks else { return snapshot.cpuUsage }

        let du = cur.user &- prev.user
        let ds = cur.system &- prev.system
        let di = cur.idle &- prev.idle
        let dn = cur.nice &- prev.nice
        let total = du + ds + di + dn
        guard total > 0 else { return 0 }
        return min(max(Double(du + ds + dn) / Double(total), 0), 1)
    }

    private func readMemory() -> (usedGB: Double, totalGB: Double, ratio: Double) {
        let total = Double(Foundation.ProcessInfo.processInfo.physicalMemory)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, total > 0 else { return (0, total / 1_073_741_824, 0) }
        let pageSize = Double(vm_kernel_page_size)
        let active = Double(stats.active_count)
        let wired = Double(stats.wire_count)
        let compressed = Double(stats.compressor_page_count)
        let used = (active + wired + compressed) * pageSize
        let gb = 1_073_741_824.0
        return (used / gb, total / gb, min(max(used / total, 0), 1))
    }

    private func readBattery() -> (level: Double?, charging: Bool, plugged: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, false, true)
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let cur = desc[kIOPSCurrentCapacityKey] as? Double,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Double, maxCap > 0 else { continue }
            let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (min(max(cur / maxCap, 0), 1), charging, plugged)
        }
        return (nil, false, true)
    }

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

    static func formatSpeed(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1_048_576 { return String(format: "%.1fM", bytesPerSec / 1_048_576) }
        if bytesPerSec >= 1_024 { return String(format: "%.0fK", bytesPerSec / 1_024) }
        return "0K"
    }
}
