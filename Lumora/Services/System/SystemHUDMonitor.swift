//
//  SystemHUDMonitor.swift
//  Lumora
//
//  100% event-driven, zero-idle-polling system HUD & hardware health rim monitor.
//  Uses native CoreAudio property listeners (volume/mute), IOKit power source RunLoop
//  notifications (AC plug/unplug + low battery <= 15%), and Darwin kernel memory
//  pressure DispatchSource (.warning/.critical).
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
            case .volume:          self.durationSeconds = 1.6
            case .power:           self.durationSeconds = 2.2
            case .lowBattery:      self.durationSeconds = 3.2
            case .memoryPressure:  self.durationSeconds = 3.2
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
        case .power(_, let pct):            return min(1, max(0, Double(pct) / 100.0))
        case .lowBattery(let pct):          return min(1, max(0, Double(pct) / 100.0))
        case .memoryPressure:               return nil
        }
    }

    var symbolName: String {
        switch kind {
        case .volume(let level, let muted):
            if muted || level <= 0.01 { return "speaker.slash.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .power(let pluggedIn, _):
            return pluggedIn ? "bolt.fill" : "battery.75percent"
        case .lowBattery:
            return "battery.25percent"
        case .memoryPressure:
            return "memorychip.fill"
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
            if critical { return isChinese ? "内存压力严重" : "Critical Memory Pressure" }
            return isChinese ? "内存压力升高" : "High Memory Pressure"
        }
    }

    var valueLabel: String? {
        switch kind {
        case .volume(let level, let muted):
            return muted ? "0%" : "\(Int((level * 100).rounded()))%"
        case .power(_, let pct), .lowBattery(let pct):
            return "\(pct)%"
        case .memoryPressure(let critical):
            return critical ? "CRIT" : "WARN"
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
        if let last = lastAlertPercent, percent >= last { return false }
        return true
    }

    static func shouldTriggerMemoryPressure(now: Date, lastAlertAt: Date?, cooldownSeconds: TimeInterval = 300) -> Bool {
        guard let last = lastAlertAt else { return true }
        return now.timeIntervalSince(last) >= cooldownSeconds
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

    private var lastKnownPluggedIn: Bool?
    private var lastLowBatteryAlertPercent: Int?
    private var lastMemoryPressureAlertAt: Date?
    private var isStarted = false

    private init() {}

    func configure(systemHUDEnabled: Bool, healthAlertsEnabled: Bool) {
        if !systemHUDEnabled && !healthAlertsEnabled {
            stop()
            return
        }
        if !isStarted {
            isStarted = true
            startMemoryPressureListener()
            startPowerSourceListener()
        }
        if systemHUDEnabled {
            startCoreAudioListener()
        } else {
            stopCoreAudioListener()
        }
    }

    func stop() {
        isStarted = false
        dismissTask?.cancel()
        dismissTask = nil
        activeEvent = nil
        stopCoreAudioListener()
        stopPowerSourceListener()
        if let source = memoryPressureSource {
            source.cancel()
            memoryPressureSource = nil
        }
    }

    func present(_ event: SystemHUDEvent) {
        dismissTask?.cancel()
        activeEvent = event
        let delay = max(0.8, event.durationSeconds)
        let targetId = event.id
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.activeEvent?.id == targetId else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self.activeEvent = nil
            }
        }
    }

    // MARK: - CoreAudio Event-Driven Volume Listener

    private func startCoreAudioListener() {
        guard defaultDeviceListenerBlock == nil else { return }
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.rebindActiveOutputDevice()
            }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddr, DispatchQueue.main, block) == noErr {
            defaultDeviceListenerBlock = block
        }
        rebindActiveOutputDevice()
    }

    private func stopCoreAudioListener() {
        unbindActiveOutputDevice()
        if let block = defaultDeviceListenerBlock {
            var defaultAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddr, DispatchQueue.main, block)
            defaultDeviceListenerBlock = nil
        }
    }

    private func rebindActiveOutputDevice() {
        unbindActiveOutputDevice()
        let deviceID = Self.defaultOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, AppSettings.systemHUDEnabled else { return }
                let (vol, muted) = Self.readVolumeAndMute(for: deviceID)
                self.present(SystemHUDEvent(kind: .volume(level: vol, muted: muted)))
            }
        }

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, block)
        _ = AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, block)
        watchedOutputDeviceID = deviceID
        deviceVolumeListenerBlock = block
    }

    private func unbindActiveOutputDevice() {
        guard watchedOutputDeviceID != kAudioObjectUnknown, let block = deviceVolumeListenerBlock else { return }
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(watchedOutputDeviceID, &volAddr, DispatchQueue.main, block)
        AudioObjectRemovePropertyListenerBlock(watchedOutputDeviceID, &muteAddr, DispatchQueue.main, block)
        watchedOutputDeviceID = kAudioObjectUnknown
        deviceVolumeListenerBlock = nil
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr else {
            return AudioDeviceID(kAudioObjectUnknown)
        }
        return deviceID
    }

    private static func readVolumeAndMute(for deviceID: AudioDeviceID) -> (Double, Bool) {
        var vol: Float32 = 0
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volOK = AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &vol) == noErr

        var mutedInt: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteOK = AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &mutedInt) == noErr
        return (volOK ? Double(min(1, max(0, vol))) : 0, muteOK && mutedInt != 0)
    }

    // MARK: - IOKit Power Source Listener (Zero Polling)

    private func startPowerSourceListener() {
        guard powerRunLoopSource == nil else { return }
        if let initial = Self.readPowerStatus() {
            lastKnownPluggedIn = initial.pluggedIn
        }
        let callback: IOPowerSourceCallbackType = { _ in
            Task { @MainActor in
                SystemHUDMonitor.shared.handlePowerSourceChanged()
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerRunLoopSource = source
        }
    }

    private func stopPowerSourceListener() {
        if let source = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            powerRunLoopSource = nil
        }
    }

    private func handlePowerSourceChanged() {
        guard let info = Self.readPowerStatus() else { return }
        let prevPlugged = lastKnownPluggedIn
        lastKnownPluggedIn = info.pluggedIn

        if info.pluggedIn {
            lastLowBatteryAlertPercent = nil
        }

        if let prevPlugged, prevPlugged != info.pluggedIn, AppSettings.systemHUDEnabled {
            present(SystemHUDEvent(kind: .power(pluggedIn: info.pluggedIn, percent: info.percent)))
            return
        }

        if AppSettings.healthAlertsEnabled,
           HealthAlertPolicy.shouldTriggerLowBattery(
            percent: info.percent,
            pluggedIn: info.pluggedIn,
            lastAlertPercent: lastLowBatteryAlertPercent
           ) {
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
            let state = desc[kIOPSPowerSourceStateKey] as? String
            let plugged = (state == kIOPSACPowerValue)
            let pct = Int((Double(cur) / Double(maxCap) * 100.0).rounded())
            return (plugged, min(100, max(0, pct)))
        }
        return nil
    }

    // MARK: - Darwin Kernel Memory Pressure Listener (Zero Polling)

    private func startMemoryPressureListener() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, AppSettings.healthAlertsEnabled else { return }
            let now = Date()
            guard HealthAlertPolicy.shouldTriggerMemoryPressure(now: now, lastAlertAt: self.lastMemoryPressureAlertAt) else { return }
            self.lastMemoryPressureAlertAt = now
            let isCritical = source.data.contains(.critical)
            self.present(SystemHUDEvent(kind: .memoryPressure(critical: isCritical)))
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)

            Text(event.title(isChinese: l10n.isChinese))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)

            if let progress = event.progressValue {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.10))
                        Capsule().fill(accent)
                            .frame(width: max(3, geo.size.width * CGFloat(progress)))
                    }
                }
                .frame(height: 4)
            } else {
                Spacer()
            }

            if let label = event.valueLabel {
                Text(label)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .obsidianCard(cornerRadius: 10, highlighted: event.isHealthAlert, tint: accent)
    }
}
