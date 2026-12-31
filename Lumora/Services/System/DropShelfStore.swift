//
//  DropShelfStore.swift
//  Lumora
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
    private static let needsQuotingChars = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'`$&;()[]{}*?<>|"))

    static func formatAtReference(path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.rangeOfCharacter(from: needsQuotingChars) != nil {
            return "@\"\(trimmed.replacingOccurrences(of: "\"", with: "\\\""))\""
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
        var value = Double(bytes), idx = 0
        while value >= 1024 && idx < units.count - 1 { value /= 1024; idx += 1 }
        if idx == 0 { return "\(Int(value)) B" }
        return value >= 10 ? String(format: "%.0f %@", value, units[idx]) : String(format: "%.1f %@", value, units[idx])
    }
}

@MainActor
final class DropShelfStore: ObservableObject {
    static let shared = DropShelfStore()
    private static let maxItems = 24
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    @Published private(set) var items: [DropShelfItem] = []

    private var expiryTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]

    private init() { loadPersisted() }

    func icon(for item: DropShelfItem) -> NSImage {
        if let cached = iconCache[item.path] { return cached }
        let img = NSWorkspace.shared.icon(forFile: item.path)
        img.size = NSSize(width: 24, height: 24)
        if iconCache.count >= 64, let firstKey = iconCache.keys.first { iconCache.removeValue(forKey: firstKey) }
        iconCache[item.path] = img
        return img
    }

    @discardableResult
    func addFiles(_ urls: [URL], now: Date = Date(), retentionHours: Int? = nil) -> Int {
        let expiresAt = now.addingTimeInterval(TimeInterval(max(1, retentionHours ?? AppSettings.dropShelfRetentionHours)) * 3600)
        let fm = FileManager.default
        var added = 0
        var next = activeItems(from: items, now: now)

        for rawURL in urls where rawURL.isFileURL {
            let standardized = rawURL.standardizedFileURL
            let path = standardized.path
            guard !path.isEmpty, fm.fileExists(atPath: path) else { continue }
            let vals = try? standardized.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            let item = DropShelfItem(
                id: path, path: path,
                fileName: standardized.lastPathComponent.isEmpty ? path : standardized.lastPathComponent,
                fileSizeBytes: Int64(vals?.fileSize ?? 0), isDirectory: vals?.isDirectory ?? false,
                addedAt: now, expiresAt: expiresAt
            )
            next.removeAll { $0.path == path }
            next.insert(item, at: 0)
            added += 1
        }

        if next.count > Self.maxItems { next = Array(next.prefix(Self.maxItems)) }
        items = next
        pruneIconCache()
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
                } else if let data = item as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                        ?? String(data: data, encoding: .utf8).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                } else if let str = item as? String {
                    resolved = URL(string: str.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    resolved = nil
                }
                if let resolved, resolved.isFileURL {
                    lock.lock(); urls.append(resolved); lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            let captured = urls
            MainActor.assumeIsolated { onComplete?(self.addFiles(captured)) }
        }
        return true
    }

    func remove(id: String) {
        let filtered = items.filter { $0.id != id }
        guard filtered.count != items.count else { return }
        items = filtered
        iconCache.removeValue(forKey: id)
        persist()
        rescheduleExpiry(now: Date())
    }

    func clearAll() {
        expiryTask?.cancel(); expiryTask = nil
        items.removeAll(); iconCache.removeAll()
        persist()
    }

    func pruneExpired(now: Date = Date()) {
        let valid = activeItems(from: items, now: now)
        if valid.count != items.count {
            items = valid
            pruneIconCache()
            persist()
        }
        rescheduleExpiry(now: now)
    }

    func copyAtReference(for item: DropShelfItem) { copyString(item.atReference) }

    func copyAllAtReferences() {
        let text = DropShelfFormatter.formatMultipleAtReferences(paths: items.map(\.path))
        if !text.isEmpty { copyString(text) }
    }

    func shareViaAirDrop(urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return }
        service.perform(withItems: urls)
    }

    func revealInFinder(_ item: DropShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    private func copyString(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func activeItems(from source: [DropShelfItem], now: Date) -> [DropShelfItem] {
        let fm = FileManager.default
        return source.filter { $0.expiresAt > now && fm.fileExists(atPath: $0.path) }
    }

    private func pruneIconCache() {
        let livePaths = Set(items.map(\.path))
        iconCache = iconCache.filter { livePaths.contains($0.key) }
    }

    private func loadPersisted() {
        guard let data = UserDefaults.standard.data(forKey: AppSettings.dropShelfStorageKey),
              let decoded = try? Self.decoder.decode([DropShelfItem].self, from: data) else { return }
        let now = Date()
        items = activeItems(from: decoded, now: now)
        rescheduleExpiry(now: now)
    }

    private func persist() {
        if let data = try? Self.encoder.encode(items) {
            UserDefaults.standard.set(data, forKey: AppSettings.dropShelfStorageKey)
        }
    }

    private func rescheduleExpiry(now: Date) {
        expiryTask?.cancel(); expiryTask = nil
        guard let soonest = items.map(\.expiresAt).min() else { return }
        let delay = max(1.0, soonest.timeIntervalSince(now))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.pruneExpired(now: Date())
        }
    }
}
