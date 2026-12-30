//
//  CommandRiskAnalyzer.swift
//  Lumora
//
//  Deterministic pure-Swift risk classifier for AI agent permission approvals
//  (shell commands and sensitive file mutations).
//

import Foundation

nonisolated enum CommandRiskLevel: Int, Equatable, Sendable, Comparable {
    case safe = 0
    case caution = 1
    case danger = 2

    static func < (lhs: CommandRiskLevel, rhs: CommandRiskLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

nonisolated struct CommandRiskAssessment: Equatable, Sendable {
    let level: CommandRiskLevel
    let reasonZh: String
    let reasonEn: String

    static let safe = CommandRiskAssessment(level: .safe, reasonZh: "", reasonEn: "")

    func localizedReason(isChinese: Bool) -> String {
        isChinese ? reasonZh : reasonEn
    }

    func badgeTitle(isChinese: Bool) -> String {
        switch level {
        case .danger:  return isChinese ? "高危" : "DANGER"
        case .caution: return isChinese ? "注意" : "CAUTION"
        case .safe:    return ""
        }
    }
}

nonisolated enum CommandRiskAnalyzer {
    private struct Rule {
        let pattern: String
        let level: CommandRiskLevel
        let reasonZh: String
        let reasonEn: String
    }

    private static let shellRules: [Rule] = [
        // Destructive filesystem & disk operations
        Rule(pattern: #"(?:^|[;&|]\s*|&&\s*|\|\|\s*)rm\s+(?:-[a-zA-Z]*[rR][a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*[rR]|-[a-zA-Z]*[rR]\s+-[a-zA-Z]*f|--recursive)"#,
             level: .danger, reasonZh: "递归强制删除文件", reasonEn: "Recursive force delete"),
        Rule(pattern: #"(?:^|[;&|]\s*)rm\s+-[a-zA-Z]*[rR][a-zA-Z]*\s+(?:/|~|\*|\.\.?)(?:\s|$)"#,
             level: .danger, reasonZh: "递归删除关键目录", reasonEn: "Recursive delete on critical path"),
        Rule(pattern: #"\b(?:mkfs|diskutil\s+erase|dd\s+if=)"#,
             level: .danger, reasonZh: "底层磁盘擦写操作", reasonEn: "Raw disk overwrite"),

        // Privilege escalation & insecure permissions
        Rule(pattern: #"(?:^|[;&|]\s*|&&\s*)sudo\s+"#,
             level: .danger, reasonZh: "请求管理员权限 (sudo)", reasonEn: "Elevated privileges (sudo)"),
        Rule(pattern: #"\bchmod\s+(?:-R\s+)?0?777\b"#,
             level: .danger, reasonZh: "开放全局 777 权限", reasonEn: "World-writable chmod 777"),

        // Remote pipe execution
        Rule(pattern: #"\b(?:curl|wget)\b[^|;\n]+\|\s*(?:sudo\s+)?(?:sh|bash|zsh)\b"#,
             level: .danger, reasonZh: "直接执行远程脚本", reasonEn: "Remote pipe-to-shell execution"),

        // Destructive Git history / working tree mutations
        Rule(pattern: #"\bgit\s+push\b[^\n]*(?:\s-f\b|\s--force\b)(?!-with-lease)"#,
             level: .danger, reasonZh: "强制覆盖远程 Git 分支", reasonEn: "Force push to remote branch"),
        Rule(pattern: #"\bgit\s+reset\s+--hard\b"#,
             level: .danger, reasonZh: "硬重置丢弃本地更改", reasonEn: "Hard reset discards changes"),
        Rule(pattern: #"\bgit\s+clean\s+-[a-zA-Z]*f[a-zA-Z]*d|\bgit\s+clean\s+-[a-zA-Z]*d[a-zA-Z]*f"#,
             level: .danger, reasonZh: "强制清除未跟踪文件", reasonEn: "Force clean untracked files"),

        // Destructive SQL
        Rule(pattern: #"(?i)\b(?:drop\s+(?:table|database|schema)|truncate\s+table)\b"#,
             level: .danger, reasonZh: "不可逆数据库删除", reasonEn: "Destructive SQL operation"),

        // Caution-level shell commands
        Rule(pattern: #"\bgit\s+push\b[^\n]*--force-with-lease\b"#,
             level: .caution, reasonZh: "带租约强制推送", reasonEn: "Force-with-lease push"),
        Rule(pattern: #"\bgit\s+(?:branch\s+-D|checkout\s+--\s|restore\s+--)"#,
             level: .caution, reasonZh: "丢弃分支或文件改动", reasonEn: "Discard branch or file changes"),
        Rule(pattern: #"(?:^|[;&|]\s*|&&\s*)rm\s+"#,
             level: .caution, reasonZh: "删除文件", reasonEn: "Deletes files"),
        Rule(pattern: #"\b(?:kill\s+-9|pkill|killall)\b"#,
             level: .caution, reasonZh: "强制终止系统进程", reasonEn: "Force-terminates processes"),
        Rule(pattern: #"\b(?:chmod|chown)\s+"#,
             level: .caution, reasonZh: "修改文件权限或属主", reasonEn: "Modifies file permissions"),
        Rule(pattern: #"\b(?:npm\s+publish|cargo\s+publish|twine\s+upload|docker\s+system\s+prune)\b"#,
             level: .caution, reasonZh: "发布包或清理容器缓存", reasonEn: "Package publish or prune"),
    ]

    static func assess(permission: PermissionContext) -> CommandRiskAssessment {
        assess(toolName: permission.toolName, rawInput: permission.rawCommandOrPath)
    }

    static func assess(toolName: String, rawInput: String?) -> CommandRiskAssessment {
        guard let rawInput else { return .safe }
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .safe }

        let kind = ToolKind.classify(toolName)
        switch kind {
        case .bash:
            return assessShellCommand(trimmed)
        case .write, .edit:
            return assessFileMutation(path: trimmed)
        default:
            // Some third-party agents use custom names for shell execution
            let lowerTool = toolName.lowercased()
            if lowerTool.contains("shell") || lowerTool.contains("exec") || lowerTool.contains("cmd") || lowerTool.contains("terminal") {
                return assessShellCommand(trimmed)
            }
            return .safe
        }
    }

    private static func assessShellCommand(_ command: String) -> CommandRiskAssessment {
        var highest = CommandRiskAssessment.safe
        for rule in shellRules {
            if command.range(of: rule.pattern, options: .regularExpression) != nil {
                if rule.level > highest.level {
                    highest = CommandRiskAssessment(level: rule.level, reasonZh: rule.reasonZh, reasonEn: rule.reasonEn)
                    if highest.level == .danger { return highest }
                }
            }
        }
        return highest
    }

    private static func assessFileMutation(path: String) -> CommandRiskAssessment {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let lower = normalized.lowercased()
        let fileName = URL(fileURLWithPath: normalized).lastPathComponent.lowercased()

        // Danger: secrets, keys, system directories
        let isTemplateEnv = fileName.hasSuffix(".example") || fileName.hasSuffix(".sample") || fileName.hasSuffix(".template")
        if (fileName == ".env" || fileName.hasPrefix(".env.")) && !isTemplateEnv {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改环境变量/密钥文件 (.env)", reasonEn: "Edits secrets file (.env)")
        }
        if lower.contains("/.ssh/") || lower.contains("/.aws/") || lower.contains("/.gnupg/")
            || fileName == "id_rsa" || fileName == "id_ed25519" || fileName == ".npmrc" || fileName == ".netrc" {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改凭证或私钥文件", reasonEn: "Edits credentials or private key")
        }
        if lower.hasPrefix("/etc/") || lower.hasPrefix("/system/") || lower.hasPrefix("/usr/local/") {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改系统级目录文件", reasonEn: "Modifies system path")
        }

        // Caution: shell profiles, CI workflows, Xcode project files
        if [".zshrc", ".bashrc", ".bash_profile", ".zprofile", ".gitconfig"].contains(fileName) {
            return CommandRiskAssessment(level: .caution, reasonZh: "修改全局 Shell / Git 配置", reasonEn: "Modifies global shell/Git config")
        }
        if lower.contains("/.github/workflows/") || fileName == "project.pbxproj" {
            return CommandRiskAssessment(level: .caution, reasonZh: "修改 CI 或工程构建配置", reasonEn: "Modifies CI or project config")
        }

        return .safe
    }
}
