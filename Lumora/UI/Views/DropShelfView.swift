//
//  DropShelfView.swift
//  Lumora
//
//  Obsidian x Gemini Notch Drop Shelf with drag-in, drag-out, native AirDrop,
//  auto-expiry cleanup, and one-click @path copy for AI coding agents.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DropShelfView: View {
    @ObservedObject var store: DropShelfStore
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject private var l10n = LocalizationManager.shared
    let telemetryEnabled: Bool

    @State private var isDropTargeted = false
    @State private var copiedId: String?
    @State private var copiedAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topControlRow
            shelfContentArea
        }
        .padding(.top, 6)
        .onAppear { store.pruneExpired() }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            viewModel.isExternalFileDragActive = false
            return store.handleDropProviders(providers)
        }
    }

    private var topControlRow: some View {
        HStack(spacing: 6) {
            Button(action: { viewModel.navigateHome() }) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 9.5, weight: .bold))
                    Text(l10n.t("返回", "Back")).font(.system(size: 11, weight: .semibold))
                }
                .lineLimit(1).fixedSize()
                .foregroundStyle(Color.white.opacity(0.84))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle())

            if telemetryEnabled {
                navChip(icon: "cpu", title: l10n.t("硬件", "HW")) { viewModel.toggleTelemetry() }
            }
            navChip(icon: "chart.bar.xaxis", title: l10n.t("用量", "AI")) { viewModel.toggleUsage() }
            navChip(icon: "network", title: l10n.t("端口", "Ports")) { viewModel.togglePorts() }

            Spacer()

            if !store.items.isEmpty {
                actionToolbar
            }
        }
    }

    private var actionToolbar: some View {
        HStack(spacing: 4) {
            Button {
                store.copyAllAtReferences()
                flashCopiedAll()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: copiedAll ? "checkmark" : "at")
                        .font(.system(size: 9, weight: .bold))
                    Text(copiedAll ? l10n.t("已复制", "Copied") : l10n.t("全部", "All"))
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .lineLimit(1).fixedSize()
                .foregroundStyle(copiedAll ? ObsidianTheme.emerald : ObsidianTheme.geminiCyan)
                .padding(.horizontal, 7).padding(.vertical, 3.5)
                .background(ObsidianTheme.geminiViolet.opacity(0.18), in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle())
            .help(l10n.t("复制全部文件的 @path 路径（喂给 AI Agent）", "Copy all @path references for AI Agents"))

            GlassCircleButton(
                systemName: "airplayaudio",
                size: 22,
                iconSize: 9.5,
                helpText: l10n.t("通过隔空投送分享全部", "AirDrop All")
            ) {
                store.shareViaAirDrop(urls: store.items.map(\.url))
            }

            GlassCircleButton(
                systemName: "trash",
                size: 22,
                iconSize: 9,
                helpText: l10n.t("清空暂存架", "Clear Shelf")
            ) {
                withAnimation(.easeOut(duration: 0.18)) { store.clearAll() }
            }
        }
    }

    @ViewBuilder
    private var shelfContentArea: some View {
        if store.items.isEmpty {
            dropZoneEmptyCard
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(store.items) { item in
                        shelfItemRow(item)
                    }
                }
            }
            .frame(maxHeight: 164)
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ObsidianTheme.geminiCyan, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .background(ObsidianTheme.geminiCyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var dropZoneEmptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isDropTargeted ? ObsidianTheme.geminiCyan : ObsidianTheme.geminiViolet.opacity(0.85))
            Text(isDropTargeted
                 ? l10n.t("松手即可暂存到灵动岛", "Release to stash in Lumora")
                 : l10n.t("将文件或截图拖到此处暂存", "Drag files or screenshots here"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
            Text(l10n.t("支持跨桌面拖出 · 原生 AirDrop · 一键复制 @path 给 AI 助手", "Drag out across Spaces · Native AirDrop · 1-click @path for AI Agents"))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 164)
        .obsidianCard(cornerRadius: 13, highlighted: isDropTargeted, tint: isDropTargeted ? ObsidianTheme.geminiCyan : nil)
    }

    private func shelfItemRow(_ item: DropShelfItem) -> some View {
        let isCopied = copiedId == item.id
        return HStack(spacing: 8) {
            Button { store.revealInFinder(item) } label: {
                Image(nsImage: store.icon(for: item))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(l10n.t("在访达中显示", "Reveal in Finder"))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.fileName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text("\(DropShelfFormatter.formatByteSize(item.fileSizeBytes, isDirectory: item.isDirectory)) · \(abbreviatedPath(item.path))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Button {
                    store.copyAtReference(for: item)
                    flashCopied(item.id)
                } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: isCopied ? "checkmark" : "at")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(isCopied ? l10n.t("已复制", "OK") : "path")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    }
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(isCopied ? ObsidianTheme.emerald : ObsidianTheme.geminiCyan)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background((isCopied ? ObsidianTheme.emerald : ObsidianTheme.geminiCyan).opacity(0.14), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())
                .help(l10n.t("复制 \(item.atReference)", "Copy \(item.atReference)"))

                GlassCircleButton(
                    systemName: "square.and.arrow.up",
                    size: 21,
                    iconSize: 9,
                    helpText: l10n.t("隔空投送 (AirDrop)", "Share via AirDrop")
                ) {
                    store.shareViaAirDrop(urls: [item.url])
                }

                GlassCircleButton(
                    systemName: "xmark",
                    size: 21,
                    iconSize: 8.5,
                    helpText: l10n.t("移除", "Remove")
                ) {
                    withAnimation(.easeOut(duration: 0.16)) { store.remove(id: item.id) }
                }
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6.5)
        .obsidianCard(cornerRadius: 11)
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
    }

    private func navChip(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(Color.white.opacity(0.62))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        return parent.hasPrefix(home) ? "~" + parent.dropFirst(home.count) : parent
    }

    private func flashCopied(_ id: String) {
        copiedId = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedId == id { copiedId = nil }
        }
    }

    private func flashCopiedAll() {
        copiedAll = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            copiedAll = false
        }
    }
}
