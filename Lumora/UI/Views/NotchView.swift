//
//  NotchView.swift
//  Lumora
//
//  Gemini Rainbow Pulse & Prism Ribbon Dynamic Island main view.
//

import AppKit
import Combine
import SwiftUI

struct NotchView: View {
    @ObservedObject var viewModel: NotchViewModel
    @StateObject private var sessionMonitor = SessionMonitor()
    @StateObject private var activityCoordinator = NotchActivityCoordinator.shared
    @StateObject private var musicManager = MusicManager()
    @StateObject private var performanceMonitor = PerformanceMonitor()
    @ObservedObject private var menuBarOrganizer = MenuBarOrganizer.shared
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

    // MARK: - Derived State

    private var appearanceStyle: NotchAppearanceStyle {
        NotchAppearanceStyle.resolve(appearanceStyleRaw)
    }

    private var activeProcessingProviders: [SessionProvider] {
        SessionProvider.allCases.filter { provider in
            sessionMonitor.instances.contains {
                $0.provider == provider && ($0.phase == .processing || $0.phase == .compacting)
            }
        }
    }

    private var isAnyProcessing: Bool { !activeProcessingProviders.isEmpty }

    private var hasPendingPermission: Bool {
        sessionMonitor.instances.contains { $0.phase.isWaitingForApproval || $0.phase.isWaitingForTerminalApproval }
    }

    private var hasWaitingForInput: Bool {
        let now = Date()
        return waitingTimestamps.values.contains { now.timeIntervalSince($0) < 30 }
    }

    private var showClosedAura: Bool {
        let musicPulse = musicManager.isVisible && musicManager.playbackState.isPlaying && musicEdgeGlowEnabled
        let aiPulse = (isAnyProcessing || hasPendingPermission) && vibeGlowEnabled
        return musicPulse || aiPulse
    }

    private var isPulsing: Bool {
        viewModel.status == .opened ? (appearanceStyle != .pureBlack) : showClosedAura
    }

    private var shouldShowPanel: Bool {
        !viewModel.hasPhysicalNotch || viewModel.status != .closed
            || isAnyProcessing || hasPendingPermission || hasWaitingForInput
            || showClosedAura || activityCoordinator.expandingActivity.show
    }

    private var closedNotchSize: CGSize {
        CGSize(width: viewModel.deviceNotchRect.width, height: viewModel.deviceNotchRect.height)
    }

    /// Music never expands horizontally into the menu bar — only pulses along the physical notch rim.
    private var desiredExpansionWidth: CGFloat { 0 }
    private var expansionWidth: CGFloat { 0 }

    /// Closed state strictly equals the physical MacBook notch — LiquidAuraEdge projects soft
    /// glass-blurred light outward around it without enlarging the black notch body at all!
    private var closedAuraOutset: CGFloat { 0 }

    private var notchSize: CGSize {
        switch viewModel.status {
        case .closed, .popping:
            return viewModel.geometry.closedPanelSize(
                expansionWidth: 0,
                auraRimOutset: closedAuraOutset
            )
        case .opened:
            return viewModel.openedSize
        }
    }

    private var closedContentWidth: CGFloat {
        closedNotchSize.width + closedAuraOutset * 2
    }

    private var panelShape: NotchShape {
        NotchShape(
            topCornerRadius: viewModel.animatedTopCornerRadius,
            bottomCornerRadius: viewModel.animatedBottomCornerRadius
        )
    }

    // MARK: - Body

    var body: some View {
        ZStack(alignment: .top) {
            panel
        }
        .opacity(isVisible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .transaction { tx in
            if reduceMotion {
                tx.animation = nil
                tx.disablesAnimations = true
            }
        }
        .onAppear {
            viewModel.desiredClosedExpansionWidth = desiredExpansionWidth
            viewModel.closedNotchExpansionWidth = expansionWidth
            sessionMonitor.startMonitoring()
            syncLayoutFlags()
            syncActivityCoordinator()
            if !viewModel.hasPhysicalNotch { isVisible = true }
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
        .onChange(of: viewModel.status) { _, newStatus in
            performanceMonitor.setActive(newStatus == .opened && telemetryEnabled)
            performanceMonitor.setDetailedActive(newStatus == .opened && viewModel.contentType == .telemetry)
            if newStatus == .opened && (viewModel.openReason == .click || viewModel.openReason == .hover || viewModel.openReason == .keyboard) {
                waitingTimestamps.removeAll()
            }
        }
        .onChange(of: viewModel.contentType) { _, newType in
            performanceMonitor.setDetailedActive(viewModel.status == .opened && newType == .telemetry)
        }
        .onChange(of: telemetryStyleRaw) { _, raw in
            withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0.08)) {
                viewModel.telemetryStyle = TelemetryDashboardStyle.resolve(raw)
            }
        }
        .onChange(of: telemetryEnabled) { _, enabled in
            performanceMonitor.setActive(viewModel.status == .opened && enabled)
            syncLayoutFlags()
        }
        .onChange(of: sessionMonitor.instances) { _, instances in
            syncLayoutFlags()
            syncActivityCoordinator()
            handleWaitingForInputChange(instances)
        }
        .onChange(of: sessionMonitor.pendingInstances) { _, pending in
            handlePendingChange(pending)
        }
        .onChange(of: sessionMonitor.completionNotification) { _, note in
            guard let note else { return }
            notifyCompletion(pids: [note.pid])
        }
        .onChange(of: musicManager.playbackState) { _, _ in
            syncLayoutFlags()
        }
        .onChange(of: desiredExpansionWidth) { _, width in
            viewModel.desiredClosedExpansionWidth = width
        }
        .onChange(of: expansionWidth) { _, width in
            viewModel.closedNotchExpansionWidth = width
        }
        .onChange(of: appearanceStyleRaw) { _, _ in
            withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.06)) {
                syncLayoutFlags()
            }
        }
    }

    // MARK: - Panel Shell

    private var panel: some View {
        // NotchShape insets left/right walls by animatedTopCornerRadius (16pt) when opened;
        // 36pt per side gives a clean, luxurious 20pt inner visual breathing margin!
        let horizontalInset: CGFloat = 36
        let contentWidth = max(220, viewModel.openedSize.width - horizontalInset * 2)

        return VStack(alignment: .center, spacing: 0) {
            headerRow(contentWidth: contentWidth)
                .frame(height: viewModel.headerHeight)

            if viewModel.status == .opened {
                expandedBody
                    .frame(width: contentWidth, alignment: .top)
                    .transition(.panelContent(reduceMotion: reduceMotion))
            }
        }
        .padding(.horizontal, viewModel.status == .opened ? horizontalInset : 0)
        .padding(.bottom, viewModel.status == .opened ? 16 : 0)
        .frame(width: notchSize.width, height: notchSize.height, alignment: .top)
        .background(PanelPresentationReader(presentation: viewModel.panelPresentation).allowsHitTesting(false))
        .background {
            GeminiHardwareCore(
                style: appearanceStyle,
                isOpened: viewModel.status == .opened,
                isPulsing: isPulsing,
                topRadius: viewModel.animatedTopCornerRadius,
                bottomRadius: viewModel.animatedBottomCornerRadius
            )
        }
        // Strictly clip inner content inside the morphing top-center notch silhouette
        .clipShape(panelShape)
        // Liquid-glass rainbow aura sits cleanly BEHIND the pitch-black hardware shell so it
        // blooms purely outward and never overlaps or clashes with the resizing black frame.
        .background {
            GeminiLockedBorderAndAura(
                style: appearanceStyle,
                isOpened: viewModel.status == .opened,
                isClosing: viewModel.isClosing,
                showClosedAura: showClosedAura,
                isFast: hasPendingPermission || isAnyProcessing,
                topRadius: viewModel.animatedTopCornerRadius,
                bottomRadius: viewModel.animatedBottomCornerRadius
            )
        }
        // Whisper-thin glass specular rim stays crisp in front along the notch edge
        .overlay {
            NotchBottomEdge(
                topCornerRadius: viewModel.animatedTopCornerRadius,
                bottomCornerRadius: viewModel.animatedBottomCornerRadius
            )
            .stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(appearanceStyle == .pureBlack ? 0.18 : 0.14),
                        Color.white.opacity(0.05)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.7
            )
            .opacity(viewModel.status == .opened ? 1 : 0)
            .allowsHitTesting(false)
        }
        .shadow(
            color: viewModel.status == .opened ? Color.black.opacity(0.58) : (isHovering ? Color.black.opacity(0.28) : .clear),
            radius: viewModel.status == .opened ? 24 : 8,
            y: viewModel.status == .opened ? 10 : 3
        )
        .animation(
            reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose),
            value: viewModel.status
        )
        .animation(reduceMotion ? nil : .notchMorph, value: expansionWidth)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isBouncing)
        .contentShape(panelShape)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { isHovering = hovering }
        }
        .onTapGesture {
            guard viewModel.status != .opened else { return }
            if let closedAt = viewModel.closedByTapAt, Date().timeIntervalSince(closedAt) < 0.2 { return }
            viewModel.handleNotchTap()
        }
    }

    // MARK: - Header Row (Straddles Physical Camera Notch Cleanly)

    @ViewBuilder
    private func headerRow(contentWidth: CGFloat) -> some View {
        if viewModel.status == .opened {
            // Reserve exact physical camera notch width + 16pt safety clearance so header pills
            // NEVER collide with the physical MacBook notch housing.
            let notchClearance = viewModel.hasPhysicalNotch ? (viewModel.deviceNotchRect.width + 16) : 24
            let wingWidth = max(90, (contentWidth - notchClearance) / 2)

            HStack(spacing: 0) {
                // Left of camera notch: Gemini Sparkle + Lumora
                HStack(spacing: 6) {
                    GeminiSparkleIcon(size: 13, animate: isPulsing)
                    Text("Lumora")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .tracking(0.3)
                        .foregroundStyle(Color.white.opacity(0.84))
                }
                .frame(width: wingWidth, alignment: .leading)

                Spacer(minLength: notchClearance)

                // Right of camera notch: strictly fits inside right clear wing
                HStack(spacing: 5) {
                    if telemetryEnabled {
                        inlineTelemetryText
                    }

                    GlassCircleButton(
                        systemName: "sparkles",
                        size: 20,
                        iconSize: 9,
                        helpText: l10n.t("切换风格（\(styleLocalizedName(appearanceStyle))）", "Switch Style (\(appearanceStyle.displayName))"),
                        action: cycleAppearanceStyle
                    )

                    GlassCircleButton(
                        systemName: "gearshape.fill",
                        size: 20,
                        iconSize: 9,
                        helpText: l10n.t("设置 (⌘,)", "Settings (⌘,)"),
                        action: { viewModel.openSettingsWindow() }
                    )
                }
                .frame(width: wingWidth, alignment: .trailing)
            }
            .frame(width: contentWidth)
            .transition(.panelContent(reduceMotion: reduceMotion))
        } else {
            // Closed state: clean physical-notch footprint (zero menu bar intrusion, rainbow rim pulses around edge)
            Color.clear
                .frame(width: closedContentWidth, height: closedNotchSize.height)
        }
    }

    private var inlineTelemetryText: some View {
        let s = performanceMonitor.snapshot
        let cpu = "\(Int((s.cpuUsage * 100).rounded()))%"
        let bat = s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC"
        let isTelemetryOpen = viewModel.contentType == .telemetry
        return Button {
            viewModel.toggleTelemetry()
        } label: {
            HStack(spacing: 3) {
                Text(cpu)
                    .foregroundStyle(s.cpuUsage > 0.7 ? ObsidianTheme.amber : (isTelemetryOpen ? ObsidianTheme.geminiCyan : Color.white.opacity(0.68)))
                Text("·")
                    .foregroundStyle(Color.white.opacity(0.26))
                Text(bat)
                    .foregroundStyle(s.isCharging ? ObsidianTheme.emerald : Color.white.opacity(0.68))
                Image(systemName: isTelemetryOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(isTelemetryOpen ? ObsidianTheme.geminiViolet : Color.white.opacity(0.36))
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(isTelemetryOpen ? ObsidianTheme.geminiViolet.opacity(0.24) : Color.white.opacity(0.07))
            )
            .overlay(
                Capsule().strokeBorder(isTelemetryOpen ? ObsidianTheme.geminiViolet.opacity(0.55) : Color.clear, lineWidth: 0.6)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
        .help(l10n.t("点击展开硬件监控详情", "Toggle System Telemetry"))
    }

    // MARK: - Expanded Body (Style A Borderless Vertical vs Style B Editorial Wide Split)

    @ViewBuilder
    private var expandedBody: some View {
        switch viewModel.contentType {
        case .home:
            if appearanceStyle == .prismRibbon && musicManager.isVisible {
                // Style B: Compact wide 2-column editorial split (Music left | Hairline | AI right)
                HStack(alignment: .center, spacing: 14) {
                    MusicCardView(musicManager: musicManager, compactHorizontal: true) {
                        musicManager.openSourceApp()
                        viewModel.notchClose()
                    }
                    .frame(maxWidth: .infinity)

                    Rectangle()
                        .fill(ObsidianTheme.hairline)
                        .frame(width: 0.75, height: 56)

                    SessionListView(
                        sessionMonitor: sessionMonitor,
                        viewModel: viewModel,
                        hasMusicVisible: true,
                        compactSideColumn: true
                    )
                    .frame(width: 170)
                }
                .padding(.top, 8)
                .padding(.bottom, 4)
                .transition(.opacity.animation(.easeInOut(duration: 0.22)))
            } else {
                // Style A (Gemini Plasma) & Pure OLED: Borderless stacked floating content
                VStack(spacing: 12) {
                    if musicManager.isVisible {
                        MusicCardView(musicManager: musicManager, compactHorizontal: false) {
                            musicManager.openSourceApp()
                            viewModel.notchClose()
                        }

                        Rectangle()
                            .fill(ObsidianTheme.hairline)
                            .frame(height: 0.7)
                    }

                    SessionListView(
                        sessionMonitor: sessionMonitor,
                        viewModel: viewModel,
                        hasMusicVisible: musicManager.isVisible,
                        compactSideColumn: false
                    )
                }
                .padding(.top, 10)
                .transition(.opacity.animation(.easeInOut(duration: 0.22)))
            }

        case .telemetry:
            TelemetryDashboardView(
                monitor: performanceMonitor,
                viewModel: viewModel
            )

        case .inspect(let session):
            SessionInspectorView(
                initialSession: session,
                sessionMonitor: sessionMonitor,
                viewModel: viewModel
            )
            .padding(.top, 6)
        }
    }

    // MARK: - Actions & Sync

    private func styleLocalizedName(_ style: NotchAppearanceStyle) -> String {
        switch style {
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
        viewModel.homeSessionCount = sessionMonitor.instances.count
        viewModel.homeShowsMusic = musicManager.isVisible
        viewModel.homeShowsTelemetry = telemetryEnabled
        viewModel.isCompactRibbonStyle = (appearanceStyle == .prismRibbon)
        viewModel.telemetryStyle = TelemetryDashboardStyle.resolve(telemetryStyleRaw)
    }

    private func syncActivityCoordinator() {
        if let first = activeProcessingProviders.first {
            activityCoordinator.showActivity(type: activityType(for: first))
        } else if hasPendingPermission {
            let p = sessionMonitor.instances.first { $0.phase.isWaitingForApproval || $0.phase.isWaitingForTerminalApproval }?.provider ?? .claude
            activityCoordinator.showActivity(type: activityType(for: p))
        } else {
            activityCoordinator.hideActivity()
        }
    }

    private func activityType(for provider: SessionProvider) -> NotchActivityType {
        switch provider {
        case .antigravity: return .antigravity
        case .claude:      return .claude
        case .codex:       return .codex
        case .cursor:      return .cursor
        case .copilot:     return .copilot
        case .pi:          return .pi
        case .opencode:    return .opencode
        case .gemini:      return .gemini
        case .windsurf:    return .windsurf
        case .droid:       return .droid
        }
    }

    private func handlePendingChange(_ sessions: [SessionState]) {
        let current = Set(sessions.map(\.stableId))
        let newlyPending = current.subtracting(previousPendingIds)
        if !newlyPending.isEmpty && viewModel.status == .closed && !TerminalVisibilityDetector.isTerminalVisibleOnCurrentSpace() {
            viewModel.notchOpen(reason: .notification)
        }
        previousPendingIds = current
    }

    private func handleWaitingForInputChange(_ instances: [SessionState]) {
        let now = Date()
        let waiting = instances.filter { $0.phase == .waitingForInput || $0.phase.isWaitingForTerminalApproval }
        let current = Set(waiting.map(\.stableId))
        let newlyWaiting = current.subtracting(previousWaitingIds)

        for s in waiting where newlyWaiting.contains(s.stableId) {
            waitingTimestamps[s.stableId] = now
        }
        waitingTimestamps = waitingTimestamps.filter { current.contains($0.key) && now.timeIntervalSince($0.value) < 30 }

        if !newlyWaiting.isEmpty {
            let pids = waiting.filter { newlyWaiting.contains($0.stableId) }.map(\.pid)
            notifyCompletion(pids: pids)
        }
        previousWaitingIds = current
    }

    private func notifyCompletion(pids: [Int?]) {
        isBouncing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { isBouncing = false }

        guard AppSettings.notificationSound.soundName != nil else { return }
        Task {
            var shouldPlay = false
            for pid in pids {
                guard let pid else { shouldPlay = true; break }
                if !(await TerminalVisibilityDetector.isSessionFocused(sessionPid: pid)) {
                    shouldPlay = true
                    break
                }
            }
            if shouldPlay {
                await MainActor.run { NotificationSoundPlayer.play(AppSettings.notificationSound) }
            }
        }
    }
}
