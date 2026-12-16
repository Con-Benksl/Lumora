//
//  NotchView.swift
//  Lumora
//
//  Flagship Obsidian Liquid Glass Dynamic Island main view.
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @AppStorage(AppSettings.notchAppearanceStyleKey) private var appearanceStyleRaw = NotchAppearanceStyle.liquidGlass.rawValue
    @AppStorage(AppSettings.musicEdgeGlowEnabledKey) private var musicEdgeGlowEnabled = true
    @AppStorage(AppSettings.vibeGlowEnabledKey) private var vibeGlowEnabled = true
    @AppStorage(AppSettings.performanceMonitorEnabledKey) private var telemetryEnabled = true

    @State private var isVisible = false
    @State private var isHovering = false
    @State private var isBouncing = false
    @State private var previousPendingIds: Set<String> = []
    @State private var previousWaitingIds: Set<String> = []
    @State private var waitingTimestamps: [String: Date] = [:]
    @State private var carouselFront: SessionProvider?

    private let carouselTimer = Timer.publish(every: 2.2, on: .main, in: .common).autoconnect()

    // MARK: - Derived State

    private var appearanceStyle: NotchAppearanceStyle {
        if reduceTransparency { return .pureBlack }
        return (NotchAppearanceStyle(rawValue: appearanceStyleRaw) ?? .liquidGlass).resolvedForCurrentSystem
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

    private var accentColors: [Color] {
        if musicManager.isVisible && musicManager.hasArtworkGradient {
            return musicManager.artworkGradient.map(Color.init(nsColor:))
        }
        return []
    }

    private var closedEdgeAuraColors: [Color]? {
        guard viewModel.status == .closed else { return nil }
        if isAnyProcessing && vibeGlowEnabled {
            let lead = ObsidianTheme.providerTint(activeProcessingProviders.first ?? .claude)
            return [lead, ObsidianTheme.violet, ObsidianTheme.sky]
        }
        if hasPendingPermission {
            return [ObsidianTheme.amber, ObsidianTheme.coral, ObsidianTheme.amber]
        }
        if musicManager.isVisible && musicManager.playbackState.isPlaying && musicEdgeGlowEnabled {
            return musicManager.edgeGlowGradient.map(Color.init(nsColor:))
        }
        return nil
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

    private var panelShape: NotchShape {
        NotchShape(
            topCornerRadius: viewModel.animatedTopCornerRadius,
            bottomCornerRadius: viewModel.animatedBottomCornerRadius
        )
    }

    private var panel: some View {
        VStack(alignment: .center, spacing: 0) {
            headerRow
                .frame(height: viewModel.headerHeight)

            if viewModel.status == .opened {
                expandedBody
                    .frame(width: viewModel.openedSize.width - 28, alignment: .top)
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
        .padding(.horizontal, 14)
        .padding(.bottom, viewModel.status == .opened ? 15 : 0)
        .frame(width: notchSize.width, height: notchSize.height, alignment: .top)
        .background(PanelPresentationReader(presentation: viewModel.panelPresentation).allowsHitTesting(false))
        .background {
            ObsidianShellBackground(
                style: appearanceStyle,
                isOpened: viewModel.status == .opened,
                topRadius: viewModel.animatedTopCornerRadius,
                bottomRadius: viewModel.animatedBottomCornerRadius,
                accentColors: accentColors,
                hasArtworkTint: musicManager.isVisible && musicManager.hasArtworkGradient
            )
        }
        .clipShape(panelShape)
        .overlay {
            if let auraColors = closedEdgeAuraColors {
                ObsidianEdgeAura(
                    topRadius: viewModel.animatedTopCornerRadius,
                    bottomRadius: viewModel.animatedBottomCornerRadius,
                    colors: auraColors,
                    isAnimated: true
                )
            }
        }
        .shadow(
            color: viewModel.status == .opened ? Color.black.opacity(0.50) : (isHovering ? Color.black.opacity(0.30) : .clear),
            radius: viewModel.status == .opened ? 28 : 8,
            y: viewModel.status == .opened ? 12 : 3
        )
        .scaleEffect(
            viewModel.status != .opened && isHovering && !reduceMotion ? 1.015 : 1.0,
            anchor: .top
        )
        .animation(
            reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose),
            value: notchSize
        )
        .animation(
            reduceMotion ? nil : (viewModel.status == .opened ? .panelOpen : .panelClose),
            value: viewModel.status
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: musicManager.playbackState.artworkData)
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

    // MARK: - Header Row

    @ViewBuilder
    private var headerRow: some View {
        if showCompactMusic {
            CompactMusicActivityView(musicManager: musicManager)
                .frame(width: closedContentWidth, height: closedNotchSize.height)
                .transition(.panelCompact(reduceMotion: reduceMotion))
        } else if viewModel.status == .opened {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(headerStatusColor)
                        .frame(width: 6.5, height: 6.5)
                        .shadow(color: headerStatusColor.opacity(0.75), radius: 4)

                    Text("Lumora")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .tracking(0.3)
                        .foregroundStyle(Color.white.opacity(0.78))

                    Text(headerBadgeText)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(headerStatusColor.opacity(0.95))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(headerStatusColor.opacity(0.14), in: Capsule())
                }

                Spacer()

                HStack(spacing: 5) {
                    GlassCircleButton(
                        systemName: "sparkles",
                        size: 22,
                        iconSize: 9.5,
                        helpText: "Switch Material (\(appearanceStyle.displayName))",
                        action: cycleAppearanceStyle
                    )

                    GlassCircleButton(
                        systemName: "gearshape.fill",
                        size: 22,
                        iconSize: 10,
                        helpText: "Settings (⌘,)",
                        action: { viewModel.openSettingsWindow() }
                    )

                    GlassCircleButton(
                        systemName: "chevron.up",
                        size: 22,
                        iconSize: 9.5,
                        helpText: "Collapse (Esc)",
                        action: { viewModel.notchClose() }
                    )
                }
            }
            .padding(.horizontal, 2)
            .frame(width: viewModel.openedSize.width - 28)
            .transition(.panelContent(reduceMotion: reduceMotion))
        } else {
            closedAgentWings
                .frame(width: closedContentWidth, height: closedNotchSize.height)
                .opacity(isBouncing && !reduceMotion ? 0.65 : 1)
                .transition(.panelCompact(reduceMotion: reduceMotion))
        }
    }

    private func cycleAppearanceStyle() {
        let all = NotchAppearanceStyle.availableCases
        guard let idx = all.firstIndex(of: appearanceStyle) else { return }
        let next = all[(idx + 1) % all.count]
        withAnimation(.easeInOut(duration: 0.28)) {
            appearanceStyleRaw = next.rawValue
        }
    }

    private var headerBadgeText: String {
        if hasPendingPermission { return "APPROVE" }
        if isAnyProcessing { return "ACTIVE" }
        if musicManager.playbackState.isPlaying { return "LIVE" }
        return appearanceStyle == .liquidGlass ? "GLASS" : (appearanceStyle == .adaptiveArtwork ? "ART" : "OLED")
    }

    private var closedAgentWings: some View {
        HStack(spacing: 0) {
            if showHeaderAgentActivity {
                HStack(spacing: 4) {
                    if let front = resolvedCarouselProvider {
                        AgentIcon(
                            provider: front,
                            size: 15,
                            color: ObsidianTheme.providerTint(front),
                            animate: !reduceMotion
                        )
                        .onReceive(carouselTimer) { _ in
                            let active = activeProcessingProviders
                            guard active.count > 1 else { return }
                            let idx = carouselFront.flatMap { active.firstIndex(of: $0) } ?? 0
                            withAnimation(.easeInOut(duration: 0.4)) {
                                carouselFront = active[(idx + 1) % active.count]
                            }
                        }
                    }

                    if hasPendingPermission {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ObsidianTheme.amber)
                    }
                }
                .padding(.leading, 8)
            }

            Spacer(minLength: 0)

            if showHeaderAgentActivity {
                Group {
                    if isAnyProcessing || hasPendingPermission {
                        ProcessingSpinner(color: ObsidianTheme.providerTint(resolvedCarouselProvider ?? .claude))
                    } else if hasWaitingForInput {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(ObsidianTheme.emerald)
                    }
                }
                .padding(.trailing, 8)
            }
        }
    }

    private var resolvedCarouselProvider: SessionProvider? {
        let active = activeProcessingProviders
        if let front = carouselFront, active.contains(front) { return front }
        return active.first
    }

    private var headerStatusColor: Color {
        if hasPendingPermission { return ObsidianTheme.amber }
        if isAnyProcessing { return ObsidianTheme.providerTint(activeProcessingProviders.first ?? .claude) }
        if musicManager.playbackState.isPlaying { return accentColors.first ?? ObsidianTheme.emerald }
        return ObsidianTheme.sky
    }

    // MARK: - Expanded Body

    @ViewBuilder
    private var expandedBody: some View {
        switch viewModel.contentType {
        case .home:
            VStack(spacing: 10) {
                if musicManager.isVisible {
                    MusicCardView(musicManager: musicManager) {
                        musicManager.openSourceApp()
                        viewModel.notchClose()
                    }
                }

                SessionListView(
                    sessionMonitor: sessionMonitor,
                    viewModel: viewModel,
                    hasMusicVisible: musicManager.isVisible
                )

                if telemetryEnabled {
                    TelemetryBarView(monitor: performanceMonitor)
                }
            }
            .padding(.top, 5)

        case .inspect(let session):
            SessionInspectorView(
                initialSession: session,
                sessionMonitor: sessionMonitor,
                viewModel: viewModel
            )
            .padding(.top, 5)
        }
    }

    // MARK: - Sync & Notifications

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
