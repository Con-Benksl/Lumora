//
//  NotchView.swift
//  Lumora
//
//  Gemini Rainbow Pulse & Prism Ribbon Dynamic Island main view.
//

import AppKit
import Combine
import SwiftUI

private struct ContentHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct NotchView: View {
    @ObservedObject var viewModel: NotchViewModel
    @StateObject private var sessionMonitor = SessionMonitor()
    @StateObject private var activityCoordinator = NotchActivityCoordinator.shared
    @StateObject private var musicManager = MusicManager()
    @StateObject private var performanceMonitor = PerformanceMonitor()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(AppSettings.notchAppearanceStyleKey) private var appearanceStyleRaw = NotchAppearanceStyle.geminiPlasma.rawValue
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

    private var showMusicActivity: Bool {
        musicManager.isVisible && (!hasPendingPermission && !isAnyProcessing)
    }

    private var showCompactMusic: Bool {
        viewModel.status != .opened && showMusicActivity
    }

    private var showHeaderAgentActivity: Bool {
        isAnyProcessing || hasPendingPermission || hasWaitingForInput
    }

    private var isPulsing: Bool {
        let musicPulse = musicManager.isVisible && musicManager.playbackState.isPlaying && musicEdgeGlowEnabled
        let aiPulse = (isAnyProcessing || hasPendingPermission) && vibeGlowEnabled
        return viewModel.status == .opened ? (appearanceStyle != .pureBlack) : (musicPulse || aiPulse)
    }

    private var shouldShowPanel: Bool {
        !viewModel.hasPhysicalNotch || viewModel.status != .closed
            || isAnyProcessing || hasPendingPermission || hasWaitingForInput
            || showMusicActivity || activityCoordinator.expandingActivity.show
    }

    private var closedNotchSize: CGSize {
        CGSize(width: viewModel.deviceNotchRect.width, height: viewModel.deviceNotchRect.height)
    }

    private var expansionWidth: CGFloat {
        let wings = 2 * max(22, closedNotchSize.height - 4) + 20
        if showMusicActivity { return wings }
        if hasPendingPermission { return wings + 16 }
        if isAnyProcessing || hasWaitingForInput { return wings }
        return 0
    }

    private var notchSize: CGSize {
        switch viewModel.status {
        case .closed, .popping:
            return viewModel.geometry.closedPanelSize(expansionWidth: expansionWidth)
        case .opened:
            return viewModel.openedSize
        }
    }

    private var closedContentWidth: CGFloat {
        closedNotchSize.width + expansionWidth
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
            if newStatus == .opened && (viewModel.openReason == .click || viewModel.openReason == .hover || viewModel.openReason == .keyboard) {
                waitingTimestamps.removeAll()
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
        .onChange(of: expansionWidth) { _, width in
            viewModel.closedNotchExpansionWidth = width
        }
    }

    // MARK: - Panel Shell

    private var panel: some View {
        let contentWidth = max(220, viewModel.openedSize.width - 36)

        return VStack(alignment: .center, spacing: 0) {
            headerRow(contentWidth: contentWidth)
                .frame(height: viewModel.headerHeight)

            if viewModel.status == .opened {
                expandedBody
                    .frame(width: contentWidth, alignment: .top)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(key: ContentHeightPreferenceKey.self, value: geo.size.height)
                        }
                    }
                    .onPreferenceChange(ContentHeightPreferenceKey.self) { height in
                        if abs(viewModel.measuredContentHeight - height) > 1 {
                            viewModel.measuredContentHeight = height
                        }
                    }
                    .transition(.panelContent(reduceMotion: reduceMotion))
            }
        }
        .padding(.horizontal, 18)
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
        // Precision chromatic edge border hugs the exact clipped silhouette
        .overlay {
            GeminiShellBorderOverlay(
                style: appearanceStyle,
                isOpened: viewModel.status == .opened,
                isPulsing: isPulsing,
                isFast: hasPendingPermission || isAnyProcessing,
                topRadius: viewModel.animatedTopCornerRadius,
                bottomRadius: viewModel.animatedBottomCornerRadius
            )
        }
        // Outer luminous Gemini Plasma halo & pulse wave bloom freely outside the silhouette
        .background {
            GeminiOuterAuraBackground(
                style: appearanceStyle,
                isOpened: viewModel.status == .opened,
                isPulsing: isPulsing,
                isFast: hasPendingPermission || isAnyProcessing,
                topRadius: viewModel.animatedTopCornerRadius,
                bottomRadius: viewModel.animatedBottomCornerRadius
            )
        }
        .shadow(
            color: viewModel.status == .opened ? Color.black.opacity(0.62) : (isHovering ? Color.black.opacity(0.30) : .clear),
            radius: viewModel.status == .opened ? 26 : 8,
            y: viewModel.status == .opened ? 12 : 3
        )
        .animation(
            reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose),
            value: notchSize
        )
        .animation(
            reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose),
            value: viewModel.status
        )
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
        if showCompactMusic {
            CompactMusicActivityView(musicManager: musicManager)
                .frame(width: closedContentWidth, height: closedNotchSize.height)
                .transition(.panelCompact(reduceMotion: reduceMotion))
        } else if viewModel.status == .opened {
            HStack(spacing: 8) {
                // Left of camera notch: Gemini Sparkle + Lumora
                HStack(spacing: 6) {
                    GeminiSparkleIcon(size: 13, animate: isPulsing)
                    Text("Lumora")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .tracking(0.3)
                        .foregroundStyle(Color.white.opacity(0.84))
                }

                Spacer()

                // Right of camera notch: whisper-clean inline telemetry + quick style & settings
                HStack(spacing: 8) {
                    if telemetryEnabled {
                        inlineTelemetryText
                    }

                    GlassCircleButton(
                        systemName: "sparkles",
                        size: 21,
                        iconSize: 9.5,
                        helpText: "Switch Style (\(appearanceStyle.displayName))",
                        action: cycleAppearanceStyle
                    )

                    GlassCircleButton(
                        systemName: "gearshape.fill",
                        size: 21,
                        iconSize: 9.5,
                        helpText: "Settings (⌘,)",
                        action: { viewModel.openSettingsWindow() }
                    )
                }
            }
            .frame(width: contentWidth)
            .transition(.panelContent(reduceMotion: reduceMotion))
        } else {
            closedAgentWings
                .frame(width: closedContentWidth, height: closedNotchSize.height)
                .opacity(isBouncing && !reduceMotion ? 0.65 : 1)
                .transition(.panelCompact(reduceMotion: reduceMotion))
        }
    }

    private var inlineTelemetryText: some View {
        let s = performanceMonitor.snapshot
        let cpu = "\(Int((s.cpuUsage * 100).rounded()))%"
        let bat = s.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "AC"
        return HStack(spacing: 6) {
            Text(cpu)
                .foregroundStyle(s.cpuUsage > 0.7 ? ObsidianTheme.amber : Color.white.opacity(0.46))
            Text("·")
                .foregroundStyle(Color.white.opacity(0.22))
            Text(bat)
                .foregroundStyle(s.isCharging ? ObsidianTheme.emerald : Color.white.opacity(0.46))
        }
        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        .monospacedDigit()
    }

    private var closedAgentWings: some View {
        HStack(spacing: 0) {
            if showHeaderAgentActivity {
                HStack(spacing: 4) {
                    GeminiSparkleIcon(size: 13.5, animate: isAnyProcessing || hasPendingPermission)
                    if hasPendingPermission {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ObsidianTheme.amber)
                    }
                }
                .padding(.leading, 9)
            }

            Spacer(minLength: 0)

            if showHeaderAgentActivity {
                Group {
                    if isAnyProcessing || hasPendingPermission {
                        ProcessingSpinner(color: ObsidianTheme.geminiViolet)
                    } else if hasWaitingForInput {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(ObsidianTheme.emerald)
                    }
                }
                .padding(.trailing, 9)
            }
        }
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
            } else {
                // Style A (Gemini Plasma) & Pure OLED: Borderless stacked floating content
                VStack(spacing: 10) {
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
                .padding(.top, 6)
            }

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

    private func cycleAppearanceStyle() {
        let all = NotchAppearanceStyle.availableCases
        guard let idx = all.firstIndex(of: appearanceStyle) else { return }
        let next = all[(idx + 1) % all.count]
        withAnimation(.spring(duration: 0.34, bounce: 0.12)) {
            appearanceStyleRaw = next.rawValue
        }
    }

    private func syncLayoutFlags() {
        viewModel.homeSessionCount = sessionMonitor.instances.count
        viewModel.homeShowsMusic = musicManager.isVisible
        viewModel.homeShowsTelemetry = telemetryEnabled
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
        case .claude: return .claude
        case .codex: return .codex
        case .opencode: return .opencode
        case .cursor: return .cursor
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
