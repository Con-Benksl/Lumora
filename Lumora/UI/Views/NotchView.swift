//
//  NotchView.swift
//  Lumora
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Non-observed container for subpage stores so their updates never invalidate root `NotchView.body`.
@MainActor
private final class NotchSubpageStores {
    let performanceMonitor = PerformanceMonitor()
    let usageStore = AIUsageStore()
    let portStore = DevPortStore()
}

struct NotchView: View {
    @ObservedObject var viewModel: NotchViewModel
    @StateObject private var sessionMonitor = SessionMonitor()
    @StateObject private var musicManager = MusicManager()
    @State private var stores = NotchSubpageStores()
    @ObservedObject private var activityStore = LiveActivityStore.shared
    @ObservedObject private var hudMonitor = SystemHUDMonitor.shared
    @ObservedObject private var l10n = LocalizationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(AppSettings.notchAppearanceStyleKey) private var appearanceStyleRaw = NotchAppearanceStyle.geminiPlasma.rawValue
    @AppStorage(AppSettings.telemetryDashboardStyleKey) private var telemetryStyleRaw = TelemetryDashboardStyle.bentoPulse.rawValue
    @AppStorage(AppSettings.musicEdgeGlowEnabledKey) private var musicEdgeGlowEnabled = true
    @AppStorage(AppSettings.adaptiveMusicAuraEnabledKey) private var adaptiveMusicAuraEnabled = true
    @AppStorage(AppSettings.vibeGlowEnabledKey) private var vibeGlowEnabled = true
    @AppStorage(AppSettings.performanceMonitorEnabledKey) private var telemetryEnabled = true
    @AppStorage(AppSettings.systemHUDEnabledKey) private var systemHUDEnabled = false
    @AppStorage(AppSettings.healthAlertsEnabledKey) private var healthAlertsEnabled = true

    @State private var isVisible = false
    @State private var isHovering = false
    @State private var previousPendingIds: Set<String> = []
    @State private var previousWaitingIds: Set<String> = []
    @State private var waitingTimestamps: [String: Date] = [:]

    private var appearanceStyle: NotchAppearanceStyle { NotchAppearanceStyle.resolve(appearanceStyleRaw) }
    private var isAnyProcessing: Bool { sessionMonitor.instances.contains { $0.phase.isWorking } }
    private var hasRunningActivity: Bool { activityStore.activities.contains { $0.status == .running } }
    private var hasPendingPermission: Bool { sessionMonitor.instances.contains { $0.phase.isWaitingForApproval || $0.phase.isWaitingForTerminalApproval } }
    private var hasWaitingForInput: Bool { waitingTimestamps.values.contains { Date().timeIntervalSince($0) < 30 } }

    private var showClosedAura: Bool {
        (musicManager.isVisible && musicManager.playbackState.isPlaying && musicEdgeGlowEnabled)
            || ((isAnyProcessing || hasPendingPermission || hasRunningActivity) && vibeGlowEnabled)
            || hudMonitor.activeEvent != nil
    }

    private var isPulsing: Bool { viewModel.status == .opened ? (appearanceStyle != .pureBlack) : showClosedAura }
    private var shouldShowPanel: Bool {
        !viewModel.hasPhysicalNotch || viewModel.status != .closed || isAnyProcessing
            || hasPendingPermission || hasWaitingForInput || !activityStore.activities.isEmpty
            || hudMonitor.activeEvent != nil || showClosedAura
    }

    private var adaptiveAuraColors: [Color]? {
        if let hud = hudMonitor.activeEvent { return hud.rimColors }
        guard adaptiveMusicAuraEnabled, musicManager.isVisible, musicManager.playbackState.isPlaying,
              !isAnyProcessing, !hasPendingPermission, !hasRunningActivity else { return nil }
        return musicManager.adaptivePalette?.auraGradientStops
    }

    private var notchSize: CGSize {
        viewModel.status == .opened ? viewModel.openedSize : viewModel.geometry.closedPanelSize(expansionWidth: 0, auraRimOutset: 0)
    }

    private var panelShape: NotchShape {
        NotchShape(topCornerRadius: viewModel.animatedTopCornerRadius, bottomCornerRadius: viewModel.animatedBottomCornerRadius)
    }

    var body: some View {
        lifecycleObservedContainer
            .onChange(of: sessionMonitor.instances) { _, inst in
                syncLayoutFlags()
                handleWaitingChange(inst)
                WebhookBridge.shared.syncPendingApprovals(inst)
            }
            .onChange(of: sessionMonitor.pendingInstances) { _, pending in handlePendingChange(pending) }
            .onChange(of: sessionMonitor.completionNotification) { _, note in
                if let note {
                    notifyCompletion(pids: [note.pid])
                    if let completed = sessionMonitor.instances.first(where: { $0.sessionId == note.sessionId }) {
                        WebhookBridge.shared.notifySessionCompleted(completed)
                    }
                }
            }
            .onChange(of: musicManager.playbackState) { _, _ in syncLayoutFlags() }
            .onChange(of: appearanceStyleRaw) { _, _ in syncLayoutFlags() }
    }

    private var baseContainer: some View {
        ZStack(alignment: .top) { panel }
            .opacity(isVisible ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .preferredColorScheme(.dark)
            .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
            .onAppear {
                sessionMonitor.startMonitoring()
                hudMonitor.configure(systemHUDEnabled: systemHUDEnabled, healthAlertsEnabled: healthAlertsEnabled)
                syncLayoutFlags()
                if !viewModel.hasPhysicalNotch { isVisible = true }
            }
            .onDisappear {
                stores.performanceMonitor.stop()
                stores.usageStore.cancel()
                stores.portStore.cancel()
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
                stores.performanceMonitor.setActive(s == .opened && telemetryEnabled)
                stores.performanceMonitor.setDetailedActive(s == .opened && viewModel.contentType == .telemetry)
                if s == .opened && [.click, .hover, .keyboard].contains(viewModel.openReason) { waitingTimestamps.removeAll() }
            }
            .onChange(of: viewModel.contentType) { _, type in
                stores.performanceMonitor.setDetailedActive(viewModel.status == .opened && type == .telemetry)
            }
            .onChange(of: telemetryStyleRaw) { _, raw in
                withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0.08)) {
                    viewModel.telemetryStyle = TelemetryDashboardStyle.resolve(raw)
                }
            }
            .onChange(of: telemetryEnabled) { _, on in
                stores.performanceMonitor.setActive(viewModel.status == .opened && on)
            }
            .onReceive(viewModel.$keyboardApprovalTrigger) { trigger in
                if let trigger { handleKeyboardApproval(approve: trigger.approve) }
            }
            .onChange(of: activityStore.activities) { _, _ in syncLayoutFlags() }
            .onChange(of: hudMonitor.activeEvent) { _, _ in syncLayoutFlags() }
            .onChange(of: systemHUDEnabled) { _, on in hudMonitor.configure(systemHUDEnabled: on, healthAlertsEnabled: healthAlertsEnabled) }
            .onChange(of: healthAlertsEnabled) { _, on in hudMonitor.configure(systemHUDEnabled: systemHUDEnabled, healthAlertsEnabled: on) }
    }

    private var panel: some View {
        panelSurface
            .overlay(panelRimOverlay)
            .overlay(alignment: .bottom) {
                if viewModel.status != .opened { ClosedFocusProgressEdgeView() }
            }
            .animation(reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose), value: viewModel.status)
            .contentShape(panelShape)
            .onHover { hovering in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { isHovering = hovering } }
            .onTapGesture(perform: handleClosedTap)
            .onDrop(of: [.fileURL], isTargeted: nil, perform: handleFileDrop)
    }

    private var panelSurface: some View {
        let horizontalInset: CGFloat = 36
        let contentWidth = max(220, viewModel.openedSize.width - horizontalInset * 2)
        let opened = viewModel.status == .opened

        return VStack(alignment: .center, spacing: 0) {
            headerRow(contentWidth: contentWidth).frame(height: viewModel.headerHeight)
            if opened {
                if let hudEvent = hudMonitor.activeEvent {
                    SystemHUDBannerView(event: hudEvent)
                        .frame(width: contentWidth).padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                expandedBody.frame(width: contentWidth, alignment: .top)
                    .transition(.panelContent(reduceMotion: reduceMotion))
            }
        }
        .padding(.horizontal, opened ? horizontalInset : 0)
        .padding(.bottom, opened ? 12 : 0)
        .frame(width: notchSize.width, height: notchSize.height, alignment: .top)
        .background(PanelPresentationReader(presentation: viewModel.panelPresentation).allowsHitTesting(false))
        .background {
            GeminiHardwareCore(style: appearanceStyle, isOpened: opened,
                               topRadius: viewModel.animatedTopCornerRadius, bottomRadius: viewModel.animatedBottomCornerRadius)
        }
        .clipShape(panelShape)
        .shadow(color: opened ? .black.opacity(0.58) : (isHovering ? .black.opacity(0.28) : .clear),
                radius: opened ? 24 : 8, y: opened ? 10 : 3)
        .background {
            GeminiLockedBorderAndAura(style: appearanceStyle, isOpened: opened, showClosedAura: showClosedAura,
                                      topRadius: viewModel.animatedTopCornerRadius, bottomRadius: viewModel.animatedBottomCornerRadius,
                                      customColors: adaptiveAuraColors)
        }
    }

    private var panelRimOverlay: some View {
        NotchBottomEdge(topCornerRadius: viewModel.animatedTopCornerRadius, bottomCornerRadius: viewModel.animatedBottomCornerRadius)
            .stroke(LinearGradient(colors: [.white.opacity(appearanceStyle == .pureBlack ? 0.18 : 0.14), .white.opacity(0.05)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.7)
            .opacity(viewModel.status == .opened ? 1 : 0)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func headerRow(contentWidth: CGFloat) -> some View {
        if viewModel.status == .opened {
            let notchClearance = viewModel.hasPhysicalNotch ? (viewModel.deviceNotchRect.width + 16) : 24
            let wingWidth = max(60, (contentWidth - notchClearance) / 2)

            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    GeminiSparkleIcon(size: 13, animate: isPulsing)
                    Text("Lumora")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .tracking(0.3).foregroundStyle(.white.opacity(0.84)).lineLimit(1).fixedSize()
                    inlineUsageButton
                    InlineShelfButtonView(viewModel: viewModel)
                }
                .frame(width: wingWidth, alignment: .leading)
                .clipped()

                Spacer(minLength: notchClearance)

                HStack(spacing: 5) {
                    if telemetryEnabled { InlineTelemetryPillView(monitor: stores.performanceMonitor, viewModel: viewModel) }
                    GlassCircleButton(systemName: "sparkles", size: 20, iconSize: 9,
                                      helpText: l10n.t("切换风格（\(appearanceStyle.localizedTitle(isChinese: true))）",
                                                       "Switch Style (\(appearanceStyle.displayName))"),
                                      action: cycleAppearanceStyle)
                    GlassCircleButton(systemName: "gearshape.fill", size: 20, iconSize: 9,
                                      helpText: l10n.t("设置 (⌘,)", "Settings (⌘,)"),
                                      action: { viewModel.openSettingsWindow() })
                }
                .frame(width: wingWidth, alignment: .trailing)
                .clipped()
            }
            .frame(width: contentWidth)
            .transition(.panelContent(reduceMotion: reduceMotion))
        } else {
            Color.clear.frame(width: viewModel.deviceNotchRect.width, height: viewModel.deviceNotchRect.height)
        }
    }

    private var inlineUsageButton: some View {
        let open = viewModel.contentType == .usage
        return Button { viewModel.toggleUsage() } label: {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(open ? ObsidianTheme.geminiCyan : .white.opacity(0.62))
                .frame(width: 20, height: 20)
                .background(Circle().fill(open ? ObsidianTheme.geminiViolet.opacity(0.28) : .white.opacity(0.07)))
                .overlay(Circle().strokeBorder(open ? ObsidianTheme.geminiCyan.opacity(0.55) : .clear, lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help(l10n.t("本地 AI 用量与费用面板", "AI Usage & Cost Hub"))
    }

    @ViewBuilder
    private var expandedBody: some View {
        switch viewModel.contentType {
        case .home:
            if appearanceStyle == .prismRibbon && musicManager.isVisible && activityStore.activities.isEmpty {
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
                VStack(spacing: 10) {
                    if musicManager.isVisible {
                        MusicCardView(musicManager: musicManager, compactHorizontal: false) { musicManager.openSourceApp(); viewModel.notchClose() }
                        Rectangle().fill(ObsidianTheme.hairline).frame(height: 0.7)
                    }
                    if !activityStore.activities.isEmpty { LiveActivityStripView(store: activityStore) }
                    SessionListView(sessionMonitor: sessionMonitor, viewModel: viewModel, hasMusicVisible: musicManager.isVisible)
                }
                .padding(.top, 8)
                .transition(.opacity.animation(.easeInOut(duration: 0.22)))
            }
        case .telemetry: TelemetryDashboardView(monitor: stores.performanceMonitor, viewModel: viewModel)
        case .usage:     AIUsageDashboardView(store: stores.usageStore, viewModel: viewModel, telemetryEnabled: telemetryEnabled)
        case .ports:     DevPortRadarView(store: stores.portStore, sessionMonitor: sessionMonitor, viewModel: viewModel, telemetryEnabled: telemetryEnabled)
        case .shelf:     DropShelfView(store: DropShelfStore.shared, viewModel: viewModel, telemetryEnabled: telemetryEnabled)
        case .focus:     FocusTimerView(timer: FocusTimerManager.shared, viewModel: viewModel, telemetryEnabled: telemetryEnabled)
        case .inspect(let session):
            SessionInspectorView(initialSession: session, sessionMonitor: sessionMonitor, viewModel: viewModel).padding(.top, 6)
        }
    }

    private func handleClosedTap() {
        guard viewModel.status != .opened else { return }
        if let closedAt = viewModel.closedByTapAt, Date().timeIntervalSince(closedAt) < 0.2 { return }
        viewModel.handleNotchTap()
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        viewModel.isExternalFileDragActive = false
        return DropShelfStore.shared.handleDropProviders(providers) { count in
            if count > 0, viewModel.contentType != .shelf { viewModel.toggleShelf() }
        }
    }

    private func cycleAppearanceStyle() {
        let all = NotchAppearanceStyle.allCases
        guard let idx = all.firstIndex(of: appearanceStyle) else { return }
        let next = all[(idx + 1) % all.count]
        withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.06)) {
            appearanceStyleRaw = next.rawValue
            viewModel.isCompactRibbonStyle = (next == .prismRibbon)
        }
    }

    private func syncLayoutFlags() {
        let count = sessionMonitor.instances.count
        let actCount = activityStore.activities.count
        let showsMusic = musicManager.isVisible
        let showsHUD = hudMonitor.activeEvent != nil
        let compact = (appearanceStyle == .prismRibbon)
        let tStyle = TelemetryDashboardStyle.resolve(telemetryStyleRaw)
        if viewModel.homeSessionCount != count { viewModel.homeSessionCount = count }
        if viewModel.homeActivityCount != actCount { viewModel.homeActivityCount = actCount }
        if viewModel.homeShowsMusic != showsMusic { viewModel.homeShowsMusic = showsMusic }
        if viewModel.showsHUDBanner != showsHUD { viewModel.showsHUDBanner = showsHUD }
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
        for s in waiting where !previousWaitingIds.contains(s.stableId) { waitingTimestamps[s.stableId] = now }
        waitingTimestamps = waitingTimestamps.filter { current.contains($0.key) && now.timeIntervalSince($0.value) < 30 }
        previousWaitingIds = current
    }

    private func handleKeyboardApproval(approve: Bool) {
        guard viewModel.status == .opened else { return }
        let target: SessionState?
        if case .inspect(let inspected) = viewModel.contentType,
           let live = sessionMonitor.instances.first(where: { $0.sessionId == inspected.sessionId }),
           live.phase.isWaitingForApproval {
            target = live
        } else {
            target = sessionMonitor.instances
                .filter { $0.phase.isWaitingForApproval }
                .sorted { ($0.lastUserMessageDate ?? $0.lastActivity) > ($1.lastUserMessageDate ?? $1.lastActivity) }
                .first
        }
        guard let session = target, let toolUseId = session.pendingToolId else { return }
        if approve { sessionMonitor.approvePermission(sessionId: session.sessionId, toolUseId: toolUseId) }
        else { sessionMonitor.denyPermission(sessionId: session.sessionId, toolUseId: toolUseId) }
    }

    private func notifyCompletion(pids: [Int?]) {
        let sound = AppSettings.notificationSound
        guard sound.soundName != nil else { return }
        if pids.contains(where: { !WindowFocusService.isFrontmostApp(for: $0) }) {
            NotificationSoundPlayer.play(sound)
        }
    }
}

// MARK: - Isolated Leaf Observer Views (Prevents Root NotchView Re-evaluation Storms)

private struct InlineTelemetryPillView: View {
    @ObservedObject var monitor: PerformanceMonitor
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared

    var body: some View {
        let s = monitor.snapshot
        let open = viewModel.contentType == .telemetry
        Button { viewModel.toggleTelemetry() } label: {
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
}

private struct InlineShelfButtonView: View {
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var shelfStore = DropShelfStore.shared
    @ObservedObject private var l10n = LocalizationManager.shared

    var body: some View {
        let open = viewModel.contentType == .shelf
        let hasItems = !shelfStore.items.isEmpty
        Button { viewModel.toggleShelf() } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: hasItems ? "tray.full.fill" : "tray.and.arrow.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(open ? ObsidianTheme.geminiCyan : .white.opacity(hasItems ? 0.78 : 0.52))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(open ? ObsidianTheme.geminiViolet.opacity(0.28) : .white.opacity(0.07)))
                    .overlay(Circle().strokeBorder(open ? ObsidianTheme.geminiCyan.opacity(0.55) : .clear, lineWidth: 0.6))
                if hasItems && !open {
                    Circle().fill(ObsidianTheme.geminiCyan).frame(width: 4.5, height: 4.5).offset(x: -1, y: 1)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help(l10n.t("刘海文件暂存架（支持拖放、AirDrop 与 @path）", "Drop Shelf (Drag & Drop, AirDrop & @path)"))
    }
}

private struct ClosedFocusProgressEdgeView: View {
    @ObservedObject private var focusTimer = FocusTimerManager.shared

    var body: some View {
        if focusTimer.isActive {
            ObsidianProgressBar(ratio: focusTimer.progress, fill: ObsidianTheme.geminiLinear, trackOpacity: 0.14, height: 2.2)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
                .allowsHitTesting(false)
        }
    }
}
