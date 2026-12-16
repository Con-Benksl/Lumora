//
//  NotchView.swift
//  Lumora
//

import AppKit
import Combine
import SwiftUI

struct NotchView: View {
    @ObservedObject var viewModel: NotchViewModel
    @StateObject private var sessionMonitor = SessionMonitor()
    @StateObject private var musicManager = MusicManager()
    @StateObject private var performanceMonitor = PerformanceMonitor()
    @ObservedObject private var l10n = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(AppSettings.notchAppearanceStyleKey) private var appearanceStyleRaw = NotchAppearanceStyle.geminiPlasma.rawValue
    @AppStorage(AppSettings.telemetryDashboardStyleKey) private var telemetryStyleRaw = TelemetryDashboardStyle.bentoPulse.rawValue
    @AppStorage(AppSettings.musicEdgeGlowEnabledKey) private var musicEdgeGlowEnabled = true
    @AppStorage(AppSettings.vibeGlowEnabledKey) private var vibeGlowEnabled = true
    @AppStorage(AppSettings.performanceMonitorEnabledKey) private var telemetryEnabled = true

    @State private var isVisible = false
    @State private var isHovering = false
    @State private var isBouncing = false
    @State private var previousPendingIds: Set<String> = []
    @State private var previousWaitingIds: Set<String> = []
    @State private var waitingTimestamps: [String: Date] = [:]

    private var appearanceStyle: NotchAppearanceStyle { NotchAppearanceStyle.resolve(appearanceStyleRaw) }
    private var isAnyProcessing: Bool { sessionMonitor.instances.contains { $0.phase.isWorking } }
    private var hasPendingPermission: Bool { sessionMonitor.instances.contains { $0.phase.isWaitingForApproval || $0.phase.isWaitingForTerminalApproval } }
    private var hasWaitingForInput: Bool { waitingTimestamps.values.contains { Date().timeIntervalSince($0) < 30 } }

    private var showClosedAura: Bool {
        (musicManager.isVisible && musicManager.playbackState.isPlaying && musicEdgeGlowEnabled)
            || ((isAnyProcessing || hasPendingPermission) && vibeGlowEnabled)
    }

    private var isPulsing: Bool { viewModel.status == .opened ? (appearanceStyle != .pureBlack) : showClosedAura }
    private var shouldShowPanel: Bool { !viewModel.hasPhysicalNotch || viewModel.status != .closed || isAnyProcessing || hasPendingPermission || hasWaitingForInput || showClosedAura }

    private var notchSize: CGSize {
        viewModel.status == .opened ? viewModel.openedSize : viewModel.geometry.closedPanelSize(expansionWidth: 0, auraRimOutset: 0)
    }

    private var panelShape: NotchShape {
        NotchShape(topCornerRadius: viewModel.animatedTopCornerRadius, bottomCornerRadius: viewModel.animatedBottomCornerRadius)
    }

    var body: some View {
        lifecycleObservedContainer
            .onChange(of: sessionMonitor.instances) { _, inst in syncLayoutFlags(); handleWaitingChange(inst) }
            .onChange(of: sessionMonitor.pendingInstances) { _, pending in handlePendingChange(pending) }
            .onChange(of: sessionMonitor.completionNotification) { _, note in if let note { notifyCompletion(pids: [note.pid]) } }
            .onChange(of: musicManager.playbackState) { _, _ in syncLayoutFlags() }
            .onChange(of: appearanceStyleRaw) { _, _ in
                withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.06)) { syncLayoutFlags() }
            }
    }

    private var baseContainer: some View {
        ZStack(alignment: .top) { panel }
            .opacity(isVisible ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .preferredColorScheme(.dark)
            .transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .onAppear {
                viewModel.desiredClosedExpansionWidth = 0
                viewModel.closedNotchExpansionWidth = 0
                sessionMonitor.startMonitoring()
                syncLayoutFlags()
                if !viewModel.hasPhysicalNotch { isVisible = true }
            }
            .onDisappear {
                performanceMonitor.stop()
            }
            .task(id: shouldShowPanel) {
                if shouldShowPanel {
                    isVisible = true
                } else {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 0 : PanelMotion.closeSpring.settlingDuration))
                    guard !Task.isCancelled else { return }
                    isVisible = false
                }
            }
    }

    private var lifecycleObservedContainer: some View {
        baseContainer
            .onChange(of: viewModel.status) { _, s in
                performanceMonitor.setActive(s == .opened && telemetryEnabled)
                performanceMonitor.setDetailedActive(s == .opened && viewModel.contentType == .telemetry)
                if s == .opened && [.click, .hover, .keyboard].contains(viewModel.openReason) { waitingTimestamps.removeAll() }
            }
            .onChange(of: viewModel.contentType) { _, type in
                performanceMonitor.setDetailedActive(viewModel.status == .opened && type == .telemetry)
            }
            .onChange(of: telemetryStyleRaw) { _, raw in
                withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0.08)) {
                    viewModel.telemetryStyle = TelemetryDashboardStyle.resolve(raw)
                }
            }
            .onChange(of: telemetryEnabled) { _, on in
                performanceMonitor.setActive(viewModel.status == .opened && on)
                syncLayoutFlags()
            }
    }

    private var panel: some View {
        let horizontalInset: CGFloat = 36
        let contentWidth = max(220, viewModel.openedSize.width - horizontalInset * 2)

        return VStack(alignment: .center, spacing: 0) {
            headerRow(contentWidth: contentWidth).frame(height: viewModel.headerHeight)
            if viewModel.status == .opened {
                expandedBody.frame(width: contentWidth, alignment: .top).transition(.panelContent(reduceMotion: reduceMotion))
            }
        }
        .padding(.horizontal, viewModel.status == .opened ? horizontalInset : 0)
        .padding(.bottom, viewModel.status == .opened ? 16 : 0)
        .frame(width: notchSize.width, height: notchSize.height, alignment: .top)
        .background(PanelPresentationReader(presentation: viewModel.panelPresentation).allowsHitTesting(false))
        .background {
            GeminiHardwareCore(style: appearanceStyle, isOpened: viewModel.status == .opened, isPulsing: isPulsing,
                               topRadius: viewModel.animatedTopCornerRadius, bottomRadius: viewModel.animatedBottomCornerRadius)
        }
        .clipShape(panelShape)
        .background {
            GeminiLockedBorderAndAura(style: appearanceStyle, isOpened: viewModel.status == .opened, isClosing: viewModel.isClosing,
                                      showClosedAura: showClosedAura, isFast: hasPendingPermission || isAnyProcessing,
                                      topRadius: viewModel.animatedTopCornerRadius, bottomRadius: viewModel.animatedBottomCornerRadius)
        }
        .overlay {
            NotchBottomEdge(topCornerRadius: viewModel.animatedTopCornerRadius, bottomCornerRadius: viewModel.animatedBottomCornerRadius)
                .stroke(LinearGradient(colors: [.white.opacity(appearanceStyle == .pureBlack ? 0.18 : 0.14), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.7)
                .opacity(viewModel.status == .opened ? 1 : 0).allowsHitTesting(false)
        }
        .shadow(color: viewModel.status == .opened ? .black.opacity(0.58) : (isHovering ? .black.opacity(0.28) : .clear),
                radius: viewModel.status == .opened ? 24 : 8, y: viewModel.status == .opened ? 10 : 3)
        .animation(reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose), value: viewModel.status)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isBouncing)
        .contentShape(panelShape)
        .onHover { hovering in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { isHovering = hovering } }
        .onTapGesture {
            guard viewModel.status != .opened else { return }
            if let closedAt = viewModel.closedByTapAt, Date().timeIntervalSince(closedAt) < 0.2 { return }
            viewModel.handleNotchTap()
        }
    }

    @ViewBuilder
    private func headerRow(contentWidth: CGFloat) -> some View {
        if viewModel.status == .opened {
            let notchClearance = viewModel.hasPhysicalNotch ? (viewModel.deviceNotchRect.width + 16) : 24
            let wingWidth = max(90, (contentWidth - notchClearance) / 2)

            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    GeminiSparkleIcon(size: 13, animate: isPulsing)
                    Text("Lumora").font(.system(size: 11.5, weight: .semibold, design: .rounded)).tracking(0.3).foregroundStyle(.white.opacity(0.84))
                }
                .frame(width: wingWidth, alignment: .leading)

                Spacer(minLength: notchClearance)

                HStack(spacing: 5) {
                    if telemetryEnabled { inlineTelemetryPill }
                    GlassCircleButton(systemName: "sparkles", size: 20, iconSize: 9,
                                      helpText: l10n.t("切换风格（\(styleName(appearanceStyle))）", "Switch Style (\(appearanceStyle.displayName))"),
                                      action: cycleAppearanceStyle)
                    GlassCircleButton(systemName: "gearshape.fill", size: 20, iconSize: 9,
                                      helpText: l10n.t("设置 (⌘,)", "Settings (⌘,)"),
                                      action: { viewModel.openSettingsWindow() })
                }
                .frame(width: wingWidth, alignment: .trailing)
            }
            .frame(width: contentWidth)
            .transition(.panelContent(reduceMotion: reduceMotion))
        } else {
            Color.clear.frame(width: viewModel.deviceNotchRect.width, height: viewModel.deviceNotchRect.height)
        }
    }

    private var inlineTelemetryPill: some View {
        let s = performanceMonitor.snapshot
        let open = viewModel.contentType == .telemetry
        return Button { viewModel.toggleTelemetry() } label: {
            HStack(spacing: 3) {
                Text("\(Int((s.cpuUsage * 100).rounded()))%")
                    .foregroundStyle(s.cpuUsage > 0.7 ? ObsidianTheme.amber : (open ? ObsidianTheme.geminiCyan : .white.opacity(0.68)))
                Text("·").foregroundStyle(.white.opacity(0.26))
                Text(s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC")
                    .foregroundStyle(s.isCharging ? ObsidianTheme.emerald : .white.opacity(0.68))
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(open ? ObsidianTheme.geminiViolet : .white.opacity(0.36))
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced)).monospacedDigit().lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Capsule().fill(open ? ObsidianTheme.geminiViolet.opacity(0.24) : .white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(open ? ObsidianTheme.geminiViolet.opacity(0.55) : .clear, lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help(l10n.t("点击展开硬件监控详情", "Toggle System Telemetry"))
    }

    @ViewBuilder
    private var expandedBody: some View {
        switch viewModel.contentType {
        case .home:
            if appearanceStyle == .prismRibbon && musicManager.isVisible {
                HStack(alignment: .center, spacing: 14) {
                    MusicCardView(musicManager: musicManager, compactHorizontal: true) { musicManager.openSourceApp(); viewModel.notchClose() }
                        .frame(maxWidth: .infinity)
                    Rectangle().fill(ObsidianTheme.hairline).frame(width: 0.75, height: 56)
                    SessionListView(sessionMonitor: sessionMonitor, viewModel: viewModel, hasMusicVisible: true, compactSideColumn: true)
                        .frame(width: 170)
                }
                .padding(.top, 8).padding(.bottom, 4)
                .transition(.opacity.animation(.easeInOut(duration: 0.22)))
            } else {
                VStack(spacing: 12) {
                    if musicManager.isVisible {
                        MusicCardView(musicManager: musicManager, compactHorizontal: false) { musicManager.openSourceApp(); viewModel.notchClose() }
                        Rectangle().fill(ObsidianTheme.hairline).frame(height: 0.7)
                    }
                    SessionListView(sessionMonitor: sessionMonitor, viewModel: viewModel, hasMusicVisible: musicManager.isVisible)
                }
                .padding(.top, 10)
                .transition(.opacity.animation(.easeInOut(duration: 0.22)))
            }
        case .telemetry:
            TelemetryDashboardView(monitor: performanceMonitor, viewModel: viewModel)
        case .inspect(let session):
            SessionInspectorView(initialSession: session, sessionMonitor: sessionMonitor, viewModel: viewModel).padding(.top, 6)
        }
    }

    private func styleName(_ s: NotchAppearanceStyle) -> String {
        switch s {
        case .geminiPlasma: return l10n.t("星云脉冲", "Gemini Plasma")
        case .prismRibbon:  return l10n.t("棱镜光带", "Prism Ribbon")
        case .pureBlack:    return l10n.t("纯粹黑曜", "Pure OLED")
        }
    }

    private func cycleAppearanceStyle() {
        let all = NotchAppearanceStyle.availableCases
        guard let idx = all.firstIndex(of: appearanceStyle) else { return }
        let next = all[(idx + 1) % all.count]
        withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.06)) {
            appearanceStyleRaw = next.rawValue
            viewModel.isCompactRibbonStyle = (next == .prismRibbon)
        }
    }

    private func syncLayoutFlags() {
        let count = sessionMonitor.instances.count
        let showsMusic = musicManager.isVisible
        let compact = (appearanceStyle == .prismRibbon)
        let tStyle = TelemetryDashboardStyle.resolve(telemetryStyleRaw)
        if viewModel.homeSessionCount != count { viewModel.homeSessionCount = count }
        if viewModel.homeShowsMusic != showsMusic { viewModel.homeShowsMusic = showsMusic }
        if viewModel.homeShowsTelemetry != telemetryEnabled { viewModel.homeShowsTelemetry = telemetryEnabled }
        if viewModel.isCompactRibbonStyle != compact { viewModel.isCompactRibbonStyle = compact }
        if viewModel.telemetryStyle != tStyle { viewModel.telemetryStyle = tStyle }
    }

    private func handlePendingChange(_ sessions: [SessionState]) {
        let current = Set(sessions.map(\.stableId))
        if !current.subtracting(previousPendingIds).isEmpty && viewModel.status == .closed && !WindowFocusService.isTerminalFrontmost() {
            viewModel.notchOpen(reason: .notification)
        }
        previousPendingIds = current
    }

    private func handleWaitingChange(_ instances: [SessionState]) {
        let now = Date()
        let waiting = instances.filter { $0.phase == .waitingForInput || $0.phase.isWaitingForTerminalApproval }
        let current = Set(waiting.map(\.stableId))
        let newly = current.subtracting(previousWaitingIds)
        for s in waiting where newly.contains(s.stableId) { waitingTimestamps[s.stableId] = now }
        waitingTimestamps = waitingTimestamps.filter { current.contains($0.key) && now.timeIntervalSince($0.value) < 30 }
        previousWaitingIds = current
    }

    private func notifyCompletion(pids: [Int?]) {
        isBouncing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { isBouncing = false }
        guard AppSettings.notificationSound.soundName != nil else { return }
        if pids.contains(where: { !WindowFocusService.isFrontmostApp(for: $0) }) {
            NotificationSoundPlayer.play(AppSettings.notificationSound)
        }
    }
}
