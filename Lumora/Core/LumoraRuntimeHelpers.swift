//
//  LumoraRuntimeHelpers.swift
//  Lumora
//
//  Shared pure-Swift low-level utilities: zero-alloc ISO8601 parsing, safe non-mmap
//  file/tail readers, zero-copy JSONL line scanning, read-only SQLite3 helpers,
//  Codex date-directory lookup, and TTL-cached agent install detection.
//

import Darwin
import Foundation
import SQLite3

// MARK: - Fast Lock-Free ISO-8601 Parser (Zero Formatter Allocations on Common Paths)

nonisolated enum FastDateParser {
    private static let fallbackLock = NSLock()
    private nonisolated(unsafe) static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private nonisolated(unsafe) static let basicFormatter = ISO8601DateFormatter()

    /// Parses standard RFC3339 / ISO8601 strings (`YYYY-MM-DDTHH:MM:SS[.fff][Z|±HH:MM]`)
    /// directly from UTF-8 bytes via `timegm` — ~100x faster than allocating `ISO8601DateFormatter`.
    static func parseISO8601(_ string: String) -> Date? {
        if let fast = string.utf8.withContiguousStorageIfAvailable({ parseBytes($0) }) ?? parseBytes(Array(string.utf8)) {
            return fast
        }
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        return fractionalFormatter.date(from: string) ?? basicFormatter.date(from: string)
    }

    private static func parseBytes<C: Collection>(_ bytes: C) -> Date? where C.Element == UInt8 {
        let count = bytes.count
        guard count >= 20 else { return nil }
        var idx = bytes.startIndex

        @inline(__always) func digit() -> Int? {
            guard idx < bytes.endIndex else { return nil }
            let b = bytes[idx]
            guard b >= 0x30, b <= 0x39 else { return nil }
            idx = bytes.index(after: idx)
            return Int(b - 0x30)
        }
        @inline(__always) func digits(_ n: Int) -> Int? {
            var v = 0
            for _ in 0..<n {
                guard let d = digit() else { return nil }
                v = v * 10 + d
            }
            return v
        }
        @inline(__always) func expect(_ ch: UInt8) -> Bool {
            guard idx < bytes.endIndex, bytes[idx] == ch else { return false }
            idx = bytes.index(after: idx)
            return true
        }

        guard let year = digits(4), expect(0x2D),
              let month = digits(2), (1...12).contains(month), expect(0x2D),
              let day = digits(2), (1...31).contains(day),
              idx < bytes.endIndex, (bytes[idx] == 0x54 || bytes[idx] == 0x20) else { return nil }
        idx = bytes.index(after: idx)

        guard let hour = digits(2), (0...23).contains(hour), expect(0x3A),
              let minute = digits(2), (0...59).contains(minute), expect(0x3A),
              let second = digits(2), (0...60).contains(second) else { return nil }

        var fractional: Double = 0
        if idx < bytes.endIndex && bytes[idx] == 0x2E {
            idx = bytes.index(after: idx)
            var scale = 0.1
            while idx < bytes.endIndex, bytes[idx] >= 0x30, bytes[idx] <= 0x39 {
                fractional += Double(bytes[idx] - 0x30) * scale
                scale *= 0.1
                idx = bytes.index(after: idx)
            }
        }

        var tzOffsetSeconds = 0
        guard idx < bytes.endIndex else { return nil }
        let tz = bytes[idx]
        idx = bytes.index(after: idx)
        if tz == 0x5A || tz == 0x7A { // 'Z' / 'z'
            guard idx == bytes.endIndex else { return nil }
        } else if tz == 0x2B || tz == 0x2D { // '+' / '-'
            let sign = (tz == 0x2B) ? 1 : -1
            guard let tzH = digits(2), (0...23).contains(tzH) else { return nil }
            if idx < bytes.endIndex && bytes[idx] == 0x3A { idx = bytes.index(after: idx) }
            guard let tzM = digits(2), (0...59).contains(tzM), idx == bytes.endIndex else { return nil }
            tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
        } else {
            return nil
        }

        var tmVal = tm()
        tmVal.tm_year = Int32(year - 1900)
        tmVal.tm_mon = Int32(month - 1)
        tmVal.tm_mday = Int32(day)
        tmVal.tm_hour = Int32(hour)
        tmVal.tm_min = Int32(minute)
        tmVal.tm_sec = Int32(second)
        let epoch = timegm(&tmVal)
        return Date(timeIntervalSince1970: Double(epoch - tzOffsetSeconds) + fractional)
    }
}

// MARK: - Zero-Copy JSONL Byte Scanner & Safe File Tail Reader

nonisolated enum JSONLByteScanner {
    /// Scans raw UTF-8 bytes line-by-line via `memchr`/`memmem`, invoking `handler`
    /// with a zero-copy `Data` view (valid for the duration of the synchronous call).
    static func enumerateMatchingLines(
        in data: Data,
        needles: [[UInt8]],
        maxLineBytes: Int = Int.max,
        handler: (Data) -> Void
    ) {
        let totalLen = data.count
        guard totalLen > 0 else { return }
        data.withUnsafeBytes { (rawBuf: UnsafeRawBufferPointer) in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < totalLen {
                let ptr = base.advanced(by: offset)
                let remaining = totalLen - offset
                let lineLen: Int
                if let nlPtr = memchr(ptr, 0x0A, remaining) {
                    lineLen = UnsafeRawPointer(nlPtr) - ptr
                    offset += lineLen + 1
                } else {
                    lineLen = remaining
                    offset += lineLen
                }

                guard lineLen > 2, lineLen <= maxLineBytes else { continue }
                var matched = needles.isEmpty
                if !matched {
                    for needle in needles {
                        let hit = needle.withUnsafeBytes { (nBuf: UnsafeRawBufferPointer) -> Bool in
                            guard let nBase = nBuf.baseAddress, nBuf.count <= lineLen else { return false }
                            return memmem(ptr, lineLen, nBase, nBuf.count) != nil
                        }
                        if hit { matched = true; break }
                    }
                }
                if matched {
                    let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr), count: lineLen, deallocator: .none)
                    handler(view)
                }
            }
        }
    }

    /// Reads up to `tailBytes` from the end of `url`, advancing past the first newline
    /// when seeking mid-file so UTF-8 multibyte boundaries are never split.
    static func readTailData(of url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), fileSize > 0 else { return nil }
        if fileSize <= maxBytes {
            return try? handle.readToEnd()
        }
        let offset = UInt64(fileSize - maxBytes)
        guard (try? handle.seek(toOffset: offset)) != nil,
              let raw = try? handle.readToEnd(), !raw.isEmpty else { return nil }
        if let firstNL = raw.firstIndex(of: 0x0A), firstNL + 1 < raw.endIndex {
            return Data(raw[(firstNL + 1)...])
        }
        return raw
    }

    /// Reads complete lines from `offset` to EOF without memory-mapping (`SIGBUS`-safe on live logs).
    /// Returns `(data, newOffset)` where `newOffset` stops at the last complete newline.
    static func readCompleteDelta(of url: URL, fromOffset offset: UInt64) -> (data: Data, newOffset: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        if offset > 0 {
            guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
        }
        guard let raw = try? handle.readToEnd(), !raw.isEmpty else { return nil }
        guard let lastNL = raw.lastIndex(of: 0x0A) else { return nil }
        let len = lastNL + 1
        return (len == raw.count ? raw : Data(raw.prefix(len)), offset + UInt64(len))
    }
}

// MARK: - Shared Codex Date Directories

nonisolated enum CodexPaths {
    static var defaultSessionsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
    }

    static func recentDateDirectories(under root: URL, days: Int, now: Date) -> [URL] {
        let cal = Calendar.current
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return (0..<days).compactMap { offset -> URL? in
            guard let date = cal.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { return nil }
            let url = root.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d))
            return fm.fileExists(atPath: url.path) ? url : nil
        }
    }
}

// MARK: - Shared Read-Only SQLite3 Helper

nonisolated enum SQLiteReadOnly {
    static func withDatabase<T>(at dbURL: URL, busyTimeoutMs: Int32 = 150, _ body: (OpaquePointer) -> T) -> T? {
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, busyTimeoutMs)
        return body(db)
    }

    static func readItemTableValue(dbURL: URL, key: String) -> String? {
        withDatabase(at: dbURL) { db in
            var stmt: OpaquePointer?
            let sql = "SELECT value FROM ItemTable WHERE key = ?1 LIMIT 1"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, key, -1, transient)
            guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: ptr)
        } ?? nil
    }
}

// MARK: - TTL-Cached Agent Installation Check & Home Path Helper

nonisolated enum AgentInstallCache {
    private static let lock = NSLock()
    private static let ttl: TimeInterval = 30
    private nonisolated(unsafe) static var cachedAt: Date = .distantPast
    private nonisolated(unsafe) static var installed: [SessionProvider: Bool] = [:]

    static func isInstalled(_ provider: SessionProvider, now: Date = Date()) -> Bool {
        lock.lock()
        if now.timeIntervalSince(cachedAt) < ttl, let hit = installed[provider] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let value = AgentPathsResolver.isInstalled(provider)
        lock.lock()
        if now.timeIntervalSince(cachedAt) >= ttl {
            installed.removeAll(keepingCapacity: true)
            cachedAt = now
        }
        installed[provider] = value
        lock.unlock()
        return value
    }

    static func invalidate() {
        lock.lock()
        cachedAt = .distantPast
        installed.removeAll(keepingCapacity: true)
        lock.unlock()
    }
}

nonisolated enum PathFormatting {
    static let homeDirectoryPath: String = NSHomeDirectory()

    static func abbreviateHome(_ path: String) -> String {
        path.hasPrefix(homeDirectoryPath) ? "~" + path.dropFirst(homeDirectoryPath.count) : path
    }
}
