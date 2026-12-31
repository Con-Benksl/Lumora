//
//  SystemHUDMonitor.swift
//  Lumora
//
//  100% event-driven, zero-idle-polling system HUD & hardware health rim monitor.
//

import AudioToolbox
import Combine
import CoreAudio
import Dispatch
import Foundation
import IOKit.ps
import SwiftUI

nonisolated enum SystemHUDKind: Equatable, Sendable {
    case volume(level: Double, muted: Bool)
    case power(pluggedIn: Bool, percent: Int)
    case lowBattery(percent: Int)
    case memoryPressure(critical: Bool)
}

nonisolated struct SystemHUDEvent: Equatable, Identifiable, Sendable {
    let id: UUID
    let kind: SystemHUDKind
    let durationSeconds: Double

    init(id: UUID = UUID(), kind: SystemHUDKind, durationSeconds: Double? = nil) {
        self.id = id
        self.kind = kind
        if let durationSeconds {
            self.durationSeconds = durationSeconds
        } else {
            switch kind {
            case .volume:                       self.durationSeconds = 1.6
            case .power:                        self.durationSeconds = 2.2
            case .lowBattery, .memoryPressure:  self.durationSeconds = 3.2
            }
        }
    }

    var isHealthAlert: Bool {
        switch kind {
        case .lowBattery, .memoryPressure: return true
        case .volume, .power:              return false
        }
    }

    var progressValue: Double? {
        switch kind {
        case .volume(let level, let muted): return muted ? 0 : min(1, max(0, level))
        case .power(_, let pct), .lowBattery(let pct): return min(1, max(0, Double(pct) / 100.0))
        case .memoryPressure: return nil
        }
    }

    var symbolName: String {
        switch kind {
        case .volume(let level, let muted):
            if muted || level <= 0.01 { return "speaker.slash.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .power(let pluggedIn, _): return pluggedIn ? "bolt.fill" : "battery.75percent"
        case .lowBattery:              return "battery.25percent"
        case .memoryPressure:          return "memorychip.fill"
        }
    }

    func title(isChinese: Bool) -> String {
        switch kind {
        case .volume(_, let muted):
            return muted ? (isChinese ? "已静音" : "Muted") : (isChinese ? "音量" : "Volume")
        case .power(let pluggedIn, _):
            return pluggedIn ? (isChinese ? "已接通电源" : "Power Connected") : (isChinese ? "已切换电池" : "On Battery")
        case .lowBattery(let pct):
            return isChinese ? "低电量提醒 (\(pct)%)" : "Low Battery (\(pct)%)"
        case .memoryPressure(let critical):
            return critical
                ? (isChinese ? "内存压力严重" : "Critical Memory Pressure")
                : (isChinese ? "内存压力升高" : "High Memory Pressure")
        }
    }

    var valueLabel: String? {
        switch kind {
        case .volume(let level, let muted): return muted ? "0%" : "\(Int((level * 100).rounded()))%"
        case .power(_, let pct), .lowBattery(let pct): return "\(pct)%"
        case .memoryPressure(let critical): return critical ? "CRIT" : "WARN"
        }
    }

    @MainActor
    var rimColors: [Color] {
        switch kind {
        case .volume:
            return [ObsidianTheme.geminiCyan, ObsidianTheme.geminiBlue, ObsidianTheme.geminiViolet, ObsidianTheme.geminiCyan]
        case .power(let pluggedIn, _):
            return pluggedIn
                ? [ObsidianTheme.emerald, ObsidianTheme.geminiCyan, ObsidianTheme.emerald]
                : [ObsidianTheme.amber, ObsidianTheme.geminiCoral, ObsidianTheme.amber]
        case .lowBattery:
            return [ObsidianTheme.amber, ObsidianTheme.coral, ObsidianTheme.amber]
        case .memoryPressure:
            return [ObsidianTheme.coral, ObsidianTheme.geminiPink, ObsidianTheme.amber, ObsidianTheme.coral]
        }
    }
}

nonisolated enum HealthAlertPolicy {
    static let lowBatteryThreshold = 15

    static func shouldTriggerLowBattery(percent: Int, pluggedIn: Bool, lastAlertPercent: Int?) -> Bool {
        guard !pluggedIn, percent > 0, percent <= lowBatteryThreshold else { return false }
        return lastAlertPercent.map { percent < $0 } ?? true
    }

    static func shouldTriggerMemoryPressure(now: Date, lastAlertAt: Date?, cooldownSeconds: TimeInterval = 300) -> Bool {
        lastAlertAt.map { now.timeIntervalSince($0) >= cooldownSeconds } ?? true
    }
}

@MainActor
final class SystemHUDMonitor: ObservableObject {
    static let shared = SystemHUDMonitor()

    @Published private(set) var activeEvent: SystemHUDEvent?

    private var dismissTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var powerRunLoopSource: CFRunLoopSource?

    private var watchedOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceVolumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var lastReportedVolume: (percent: Int, muted: Bool)?

    private var lastKnownPluggedIn: Bool?
    private var lastLowBatteryAlertPercent: Int?
    private var lastMemoryPressureAlertAt: Date?
    private var isStarted = false

    private init() {}

    isolated deinit { stop() }

    func configure(systemHUDEnabled: Bool, healthAlertsEnabled: Bool) {
        guard systemHUDEnabled || healthAlertsEnabled else { stop(); return }
        if !isStarted {
            isStarted = true
            startMemoryPressureListener()
            startPowerSourceListener()
        }
        systemHUDEnabled ? startCoreAudioListener() : stopCoreAudioListener()
    }

    func stop() {
        isStarted = false
        dismissTask?.cancel()
        dismissTask = nil
        activeEvent = nil
        lastReportedVolume = nil
        stopCoreAudioListener()
        stopPowerSourceListener()
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    func present(_ event: SystemHUDEvent) {
        dismissTask?.cancel()
        activeEvent = event
        let delay = max(0.8, event.durationSeconds)
        let targetId = event.id
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.activeEvent?.id == targetId else { return }
            withAnimation(.easeOut(duration: 0.22)) { self.activeEvent = nil }
        }
    }

    // MARK: - CoreAudio Event-Driven Volume Listener

    private static func audioAddress(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func startCoreAudioListener() {
        guard defaultDeviceListenerBlock == nil else { return }
        var addr = Self.audioAddress(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.rebindActiveOutputDevice() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block) == noErr {
            defaultDeviceListenerBlock = block
        }
        rebindActiveOutputDevice()
    }

    private func stopCoreAudioListener() {
        unbindActiveOutputDevice()
        if let block = defaultDeviceListenerBlock {
            var addr = Self.audioAddress(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
            defaultDeviceListenerBlock = nil
        }
    }

    private func rebindActiveOutputDevice() {
        unbindActiveOutputDevice()
        let deviceID = Self.defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return }
        lastReportedVolume = Self.readVolumeAndMute(for: deviceID).map { (Int(($0.0 * 100).rounded()), $0.1) }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.watchedOutputDeviceID == deviceID, AppSettings.systemHUDEnabled,
                      let (vol, muted) = Self.readVolumeAndMute(for: deviceID) else { return }
                let rounded = Int((vol * 100).rounded())
                if let prev = self.lastReportedVolume, prev.percent == rounded && prev.muted == muted { return }
                self.lastReportedVolume = (rounded, muted)
                self.present(SystemHUDEvent(kind: .volume(level: vol, muted: muted)))
            }
        }

        var volAddr = Self.audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        var muteAddr = Self.audioAddress(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        let vOK = AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, block) == noErr
        let mOK = AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, block) == noErr
        if vOK || mOK {
            watchedOutputDeviceID = deviceID
            deviceVolumeListenerBlock = block
        }
    }

    private func unbindActiveOutputDevice() {
        guard watchedOutputDeviceID != kAudioObjectUnknown, let block = deviceVolumeListenerBlock else { return }
        var volAddr = Self.audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        var muteAddr = Self.audioAddress(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        AudioObjectRemovePropertyListenerBlock(watchedOutputDeviceID, &volAddr, DispatchQueue.main, block)
        AudioObjectRemovePropertyListenerBlock(watchedOutputDeviceID, &muteAddr, DispatchQueue.main, block)
        watchedOutputDeviceID = kAudioObjectUnknown
        deviceVolumeListenerBlock = nil
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = audioAddress(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr
        return ok ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    private static func readVolumeAndMute(for deviceID: AudioDeviceID) -> (Double, Bool)? {
        var vol: Float32 = 0
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        let volOK = AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &vol) == noErr

        var mutedInt: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = audioAddress(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        let muteOK = AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &mutedInt) == noErr
        guard volOK || muteOK else { return nil }
        return (volOK ? Double(min(1, max(0, vol))) : 0, muteOK && mutedInt != 0)
    }

    // MARK: - IOKit Power Source Listener (Zero Polling)

    private func startPowerSourceListener() {
        guard powerRunLoopSource == nil else { return }
        lastKnownPluggedIn = Self.readPowerStatus()?.pluggedIn
        let callback: IOPowerSourceCallbackType = { _ in
            MainActor.assumeIsolated { SystemHUDMonitor.shared.handlePowerSourceChanged() }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerRunLoopSource = source
        }
    }

    private func stopPowerSourceListener() {
        if let source = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
            powerRunLoopSource = nil
        }
    }

    private func handlePowerSourceChanged() {
        guard let info = Self.readPowerStatus() else { return }
        let prevPlugged = lastKnownPluggedIn
        lastKnownPluggedIn = info.pluggedIn
        if info.pluggedIn { lastLowBatteryAlertPercent = nil }

        if let prevPlugged, prevPlugged != info.pluggedIn, AppSettings.systemHUDEnabled {
            present(SystemHUDEvent(kind: .power(pluggedIn: info.pluggedIn, percent: info.percent)))
            return
        }
        if AppSettings.healthAlertsEnabled,
           HealthAlertPolicy.shouldTriggerLowBattery(percent: info.percent, pluggedIn: info.pluggedIn, lastAlertPercent: lastLowBatteryAlertPercent) {
            lastLowBatteryAlertPercent = info.percent
            present(SystemHUDEvent(kind: .lowBattery(percent: info.percent)))
        }
    }

    private static func readPowerStatus() -> (pluggedIn: Bool, percent: Int)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  let cur = desc[kIOPSCurrentCapacityKey] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Int, maxCap > 0 else { continue }
            let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (plugged, min(100, max(0, Int((Double(cur) / Double(maxCap) * 100.0).rounded()))))
        }
        return nil
    }

    // MARK: - Darwin Kernel Memory Pressure Listener (Zero Polling, Leak-Free)

    private func startMemoryPressureListener() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, AppSettings.healthAlertsEnabled, let activeSource = self.memoryPressureSource else { return }
            let now = Date()
            guard HealthAlertPolicy.shouldTriggerMemoryPressure(now: now, lastAlertAt: self.lastMemoryPressureAlertAt) else { return }
            self.lastMemoryPressureAlertAt = now
            self.present(SystemHUDEvent(kind: .memoryPressure(critical: activeSource.data.contains(.critical))))
        }
        source.resume()
        memoryPressureSource = source
    }
}

struct SystemHUDBannerView: View {
    let event: SystemHUDEvent
    @ObservedObject private var l10n = LocalizationManager.shared

    private var accent: Color { event.rimColors.first ?? ObsidianTheme.geminiCyan }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: event.symbolName)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
            Text(event.title(isChinese: l10n.isChinese))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)

            if let progress = event.progressValue {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.10))
                    Capsule().fill(accent)
                        .scaleEffect(x: max(0.02, CGFloat(progress)), y: 1, anchor: .leading)
                }
                .frame(height: 4)
            } else {
                Spacer()
            }

            if let label = event.valueLabel {
                Text(label)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent).monospacedDigit()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .obsidianCard(cornerRadius: 10, highlighted: event.isHealthAlert, tint: accent)
    }
}
