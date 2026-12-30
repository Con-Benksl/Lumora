//
//  DevPortRadar.swift
//  Lumora
//
//  Zero-fork native Darwin libproc scanner for active localhost Dev Servers.
//  Runs strictly on demand off the main thread while the Port Radar view is open,
//  correlating listening process CWDs with running AI coding agent sessions.
//

import Combine
import Darwin
import Foundation

nonisolated struct DevServerPort: Equatable, Identifiable, Sendable {
    let id: String
    let pid: Int32
    let port: UInt16
    let processName: String
    let cwd: String?
    let projectName: String
    let matchedProvider: SessionProvider?
    let matchedSessionTitle: String?

    var urlString: String { "http://localhost:\(port)" }
}

nonisolated enum DevPortClassifier {
    private static let ignoredDaemons: Set<String> = [
        "launchd", "controlcenter", "rapportd", "airplayxpchelper", "mdnsresponder",
        "sharingd", "remotepairingd", "systemuiserver", "identityservicesd", "apsd",
        "cloudd", "nsurlsessiond", "trustd", "usbmuxd", "bluetoothd", "airportd",
        "commcenter", "coreaudiod", "windowserver", "loginwindow", "dock", "finder",
        "spotlight", "mds", "mds_stores", "lumora", "raycast", "1password", "spotify",
        "music", "itunes", "dropbox", "google drive", "onedrive", "slack", "discord",
        "wechat", "lark", "feishu", "telegram", "zoom.us", "figma_agent"
    ]

    private static let knownDevProcesses: Set<String> = [
        "node", "bun", "deno", "npm", "pnpm", "yarn", "tsx", "vite", "next-server",
        "esbuild", "webpack", "turbo", "wrangler", "workerd", "astro", "nuxt",
        "python", "python3", "uvicorn", "gunicorn", "flask", "django", "pytest",
        "ruby", "rails", "puma", "bundle", "go", "air", "cargo", "rustc", "swift",
        "vapor", "java", "gradle", "mvn", "php", "artisan", "hugo", "jekyll",
        "mkdocs", "storybook", "caddy", "nginx", "httpd", "redis-server", "postgres",
        "mysqld", "mongod", "minio", "ollama", "mlx_lm", "vllm", "docker-proxy",
        "com.docker.backend", "orbstack", "colima", "qemu-system-aarch64", "cloudflared"
    ]

    static func isLikelyDevServer(port: UInt16, processName: String, cwd: String?) -> Bool {
        guard port >= 1024 else { return false }
        let lowerName = processName.lowercased()
        if ignoredDaemons.contains(lowerName) { return false }
        if lowerName.hasSuffix("helper") || lowerName.hasSuffix("agent") || lowerName.hasSuffix("daemon") {
            // Allow explicit dev runtimes even if they end with a helper suffix
            if !knownDevProcesses.contains(where: { lowerName.contains($0) }) { return false }
        }

        if knownDevProcesses.contains(lowerName)
            || knownDevProcesses.contains(where: { lowerName.hasPrefix($0) }) {
            return true
        }

        // Common dev port bands with a user workspace CWD
        let isDevPortBand = (3000...3999).contains(port)
            || (4000...4999).contains(port)
            || (5000...5999).contains(port)
            || (8000...9999).contains(port)
            || [1313, 24678, 27017, 5432, 6379, 11434].contains(port)

        if let cwd, !cwd.isEmpty {
            let norm = cwd.lowercased()
            if norm.hasPrefix("/users/") || norm.hasPrefix("/tmp/") || norm.hasPrefix("/private/tmp/") {
                return isDevPortBand || !norm.hasPrefix("/users/shared")
            }
        }
        return isDevPortBand
    }

    static func matchSession(cwd: String?, sessions: [SessionState]) -> SessionState? {
        guard let cwd, !cwd.isEmpty else { return nil }
        let normPortCwd = URL(fileURLWithPath: cwd).standardizedFileURL.path

        // Prefer exact match first, then parent/child containment
        if let exact = sessions.first(where: {
            URL(fileURLWithPath: $0.cwd).standardizedFileURL.path == normPortCwd
        }) {
            return exact
        }
        return sessions.first(where: {
            let sessionPath = URL(fileURLWithPath: $0.cwd).standardizedFileURL.path
            guard sessionPath.count > 1 else { return false }
            return normPortCwd.hasPrefix(sessionPath + "/") || sessionPath.hasPrefix(normPortCwd + "/")
        })
    }

    static func projectLabel(cwd: String?, processName: String) -> String {
        if let cwd, !cwd.isEmpty {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let standardized = URL(fileURLWithPath: cwd).standardizedFileURL.path
            if standardized != "/" && standardized != home {
                let name = URL(fileURLWithPath: standardized).lastPathComponent
                if !name.isEmpty { return name }
            }
        }
        return processName
    }
}

nonisolated enum DevPortScanner {
    static func scan(sessions: [SessionState] = []) -> [DevServerPort] {
        let selfPid = getpid()
        let rawCount = proc_listallpids(nil, 0)
        guard rawCount > 0 else { return [] }

        let capacity = Int(rawCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesFilled = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard bytesFilled > 0 else { return [] }
        let actualCount = Int(bytesFilled) / MemoryLayout<pid_t>.stride

        var seenKeys = Set<String>()
        var found: [DevServerPort] = []

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 1, pid != selfPid else { continue }

            let listeningPorts = listeningTCPPorts(for: pid)
            guard !listeningPorts.isEmpty else { continue }

            let name = processName(for: pid)
            let cwd = processCWD(for: pid)

            for port in listeningPorts {
                guard DevPortClassifier.isLikelyDevServer(port: port, processName: name, cwd: cwd) else { continue }
                let dedupKey = "\(pid):\(port)"
                guard seenKeys.insert(dedupKey).inserted else { continue }

                let matched = DevPortClassifier.matchSession(cwd: cwd, sessions: sessions)
                let label = matched?.projectName ?? DevPortClassifier.projectLabel(cwd: cwd, processName: name)

                found.append(DevServerPort(
                    id: dedupKey,
                    pid: pid,
                    port: port,
                    processName: name,
                    cwd: cwd,
                    projectName: label,
                    matchedProvider: matched?.provider,
                    matchedSessionTitle: matched?.displayTitle
                ))
            }
        }

        return found.sorted { a, b in
            let aMatched = a.matchedProvider != nil
            let bMatched = b.matchedProvider != nil
            if aMatched != bMatched { return aMatched }
            if a.port != b.port { return a.port < b.port }
            return a.pid < b.pid
        }
    }

    @discardableResult
    static func terminate(pid: Int32) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        return Darwin.kill(pid, SIGTERM) == 0
    }

    private static func listeningTCPPorts(for pid: pid_t) -> [UInt16] {
        let estimated = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard estimated > 0 else { return [] }

        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let count = Int(estimated) / fdStride + 8
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(count * fdStride))
        guard actualBytes > 0 else { return [] }

        let actualCount = Int(actualBytes) / fdStride
        var ports: [UInt16] = []
        let sockSize = Int32(MemoryLayout<socket_fdinfo>.size)

        for i in 0..<actualCount {
            let fd = fds[i]
            guard fd.proc_fdtype == PROX_FDTYPE_SOCKET else { continue }
            var sock = socket_fdinfo()
            let readBytes = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &sock, sockSize)
            guard readBytes == sockSize else { continue }
            guard sock.psi.soi_kind == SOCKINFO_TCP else { continue }
            guard sock.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }

            let family = sock.psi.soi_family
            guard family == AF_INET || family == AF_INET6 else { continue }

            let rawPort = UInt16(truncatingIfNeeded: sock.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            let hostPort = UInt16(bigEndian: rawPort)
            if hostPort > 0 {
                ports.append(hostPort)
            }
        }
        return ports
    }

    private static func processName(for pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let len = proc_name(pid, &buf, UInt32(buf.count))
        if len > 0 {
            return String(cString: buf)
        }
        return "pid-\(pid)"
    }

    private static func processCWD(for pid: pid_t) -> String? {
        var vnode = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let readBytes = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, size)
        guard readBytes == size else { return nil }
        let path = withUnsafePointer(to: &vnode.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                String(cString: $0)
            }
        }
        return path.isEmpty ? nil : path
    }
}

@MainActor
final class DevPortStore: ObservableObject {
    @Published private(set) var ports: [DevServerPort] = []
    @Published private(set) var isScanning = false

    private var scanTask: Task<Void, Never>?

    func refresh(sessions: [SessionState]) {
        scanTask?.cancel()
        isScanning = true
        let snapshot = sessions
        scanTask = Task.detached(priority: .utility) {
            let discovered = DevPortScanner.scan(sessions: snapshot)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.ports = discovered
                self?.isScanning = false
            }
        }
    }

    func stop(port: DevServerPort, sessions: [SessionState]) {
        let pid = port.pid
        let snapshot = sessions
        scanTask?.cancel()
        scanTask = Task.detached(priority: .userInitiated) {
            _ = DevPortScanner.terminate(pid: pid)
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let discovered = DevPortScanner.scan(sessions: snapshot)
            await MainActor.run { [weak self] in
                self?.ports = discovered
                self?.isScanning = false
            }
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
    }
}
