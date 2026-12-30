//
//  DropShelfStore.swift
//  Lumora
//
//  Pure-Swift temporary Notch Drop Shelf manager with single-shot auto-expiry,
//  native AirDrop sharing, Finder reveal, drag-out URLs, and @path formatting for AI agents.
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

nonisolated struct DropShelfItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let path: String
    let fileName: String
    let fileSizeBytes: Int64
    let isDirectory: Bool
    let addedAt: Date
    let expiresAt: Date

    var url: URL { URL(fileURLWithPath: path) }
    var atReference: String { DropShelfFormatter.formatAtReference(path: path) }
}

nonisolated enum DropShelfFormatter {
    private static let needsQuotingChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`$&;()[]{}*?<>|"))

    /// Formats a file path as an AI-agent-friendly `@path` reference (Claude Code / Codex / Cursor / Gemini CLI).
    static func formatAtReference(path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.rangeOfCharacter(from: needsQuotingChars) != nil {
            let escaped = trimmed.replacingOccurrences(of: "\"", with: "\\\"")
            return "@\"\(escaped)\""
        }
        return "@\(trimmed)"
    }

    static func formatMultipleAtReferences(paths: [String]) -> String {
        paths.map(formatAtReference).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func formatByteSize(_ bytes: Int64, isDirectory: Bool) -> String {
        if isDirectory { return "DIR" }
        if bytes <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024
            idx += 1
        }
        if idx == 0 { return "\(Int(value)) B" }
        return value >= 10 ? String(format: "%.0f %@", value, units[idx]) : String(format: "%.1f %@", value, units[idx])
    }
}

@MainActor
final class DropShelfStore: ObservableObject {
    static let shared = DropShelfStore()

    private static let maxItems = 24

    @Published private(set) var items: [DropShelfItem] = []

    private var expiryTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    private init() {
        loadPersisted()
    }

    func icon(for item: DropShelfItem) -> NSImage {
        if let cached = iconCache[item.path] { return cached }
        let img = NSWorkspace.shared.icon(forFile: item.path)
        img.size = NSSize(width: 24, height: 24)
        if iconCache.count > 64 { iconCache.removeAll() }
        iconCache[item.path] = img
        return img
    }

    @discardableResult
    func addFiles(_ urls: [URL], now: Date = Date(), retentionHours: Int? = nil) -> Int {
        let hours = max(1, retentionHours ?? AppSettings.dropShelfRetentionHours)
        let expiresAt = now.addingTimeInterval(TimeInterval(hours) * 3600)
        let fm = FileManager.default
        var added = 0
        var next = items.filter { $0.expiresAt > now && fm.fileExists(atPath: $0.path) }

        for rawURL in urls {
            guard rawURL.isFileURL else { continue }
            let standardized = rawURL.standardizedFileURL
            let path = standardized.path
            guard !path.isEmpty, fm.fileExists(atPath: path) else { continue }

            let vals = try? standardized.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            let isDir = vals?.isDirectory ?? false
            let size = Int64(vals?.fileSize ?? 0)
            let item = DropShelfItem(
                id: path,
                path: path,
                fileName: standardized.lastPathComponent.isEmpty ? path : standardized.lastPathComponent,
                fileSizeBytes: size,
                isDirectory: isDir,
                addedAt: now,
                expiresAt: expiresAt
            )
            next.removeAll { $0.path == path }
            next.insert(item, at: 0)
            added += 1
        }

        if next.count > Self.maxItems {
            next = Array(next.prefix(Self.maxItems))
        }
        items = next
        persist()
        rescheduleExpiry(now: now)
        return added
    }

    func handleDropProviders(_ providers: [NSItemProvider], onComplete: (@MainActor (Int) -> Void)? = nil) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let resolved: URL?
                if let url = item as? URL {
                    resolved = url
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    resolved = URL(string: str)
                } else if let str = item as? String {
                    resolved = URL(string: str)
                } else {
                    resolved = nil
                }
                if let resolved, resolved.isFileURL {
                    lock.lock()
                    urls.append(resolved)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            let captured = urls
            MainActor.assumeIsolated {
                let count = self.addFiles(captured)
                onComplete?(count)
            }
        }
        return true
    }

    func remove(id: String) {
        let filtered = items.filter { $0.id != id }
        guard filtered.count != items.count else { return }
        items = filtered
        persist()
        rescheduleExpiry(now: Date())
    }

    func clearAll() {
        expiryTask?.cancel()
        expiryTask = nil
        items.removeAll()
        iconCache.removeAll()
        persist()
    }

    func pruneExpired(now: Date = Date()) {
        let fm = FileManager.default
        let valid = items.filter { $0.expiresAt > now && fm.fileExists(atPath: $0.path) }
        if valid.count != items.count {
            items = valid
            persist()
        }
        rescheduleExpiry(now: now)
    }

    func copyAtReference(for item: DropShelfItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.atReference, forType: .string)
    }

    func copyAllAtReferences() {
        let text = DropShelfFormatter.formatMultipleAtReferences(paths: items.map(\.path))
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func shareViaAirDrop(urls: [URL]) {
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return }
        service.perform(withItems: urls)
    }

    func revealInFinder(_ item: DropShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    private func loadPersisted() {
        guard let data = UserDefaults.standard.data(forKey: AppSettings.dropShelfStorageKey),
              let decoded = try? JSONDecoder().decode([DropShelfItem].self, from: data) else { return }
        let now = Date()
        let fm = FileManager.default
        items = decoded.filter { $0.expiresAt > now && fm.fileExists(atPath: $0.path) }
        rescheduleExpiry(now: now)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: AppSettings.dropShelfStorageKey)
        }
    }

    private func rescheduleExpiry(now: Date) {
        expiryTask?.cancel()
        expiryTask = nil
        guard let soonest = items.map(\.expiresAt).min() else { return }
        let delay = max(1.0, soonest.timeIntervalSince(now))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.pruneExpired(now: Date())
        }
    }
}
