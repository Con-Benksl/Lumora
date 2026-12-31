//
//  CommandRiskAnalyzer.swift
//  Lumora
//
//  Deterministic pure-Swift risk classifier with precompiled NSRegularExpression rules.
//

import Foundation

nonisolated enum CommandRiskLevel: Int, Equatable, Sendable, Comparable {
    case safe = 0, caution = 1, danger = 2
    static func < (lhs: CommandRiskLevel, rhs: CommandRiskLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

nonisolated struct CommandRiskAssessment: Equatable, Sendable {
    let level: CommandRiskLevel
    let reasonZh: String
    let reasonEn: String

    static let safe = CommandRiskAssessment(level: .safe, reasonZh: "", reasonEn: "")

    func localizedReason(isChinese: Bool) -> String { isChinese ? reasonZh : reasonEn }

    func badgeTitle(isChinese: Bool) -> String {
        switch level {
        case .danger:  return isChinese ? "高危" : "DANGER"
        case .caution: return isChinese ? "注意" : "CAUTION"
        case .safe:    return ""
        }
    }
}

nonisolated enum CommandRiskAnalyzer {
    private struct CompiledRule: @unchecked Sendable {
        let regex: NSRegularExpression
        let assessment: CommandRiskAssessment

        init(_ pattern: String, _ level: CommandRiskLevel, _ zh: String, _ en: String) {
            self.regex = (try? NSRegularExpression(pattern: pattern)) ?? (try! NSRegularExpression(pattern: "(?!)"))
            self.assessment = CommandRiskAssessment(level: level, reasonZh: zh, reasonEn: en)
        }
    }

    private static let cmdSep = #"(?:^|[;&|\n]\s*|&&\s*|\|\|\s*|\$\(\s*)"#

    private static let shellRules: [CompiledRule] = [
        CompiledRule(#"\#(cmdSep)rm\s+(?:-[a-zA-Z]*[rR][a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*[rR]|-[a-zA-Z]*[rR]\s+-[a-zA-Z]*f|--recursive)"#, .danger, "递归强制删除文件", "Recursive force delete"),
        CompiledRule(#"\#(cmdSep)rm\s+-[a-zA-Z]*[rR][a-zA-Z]*\s+(?:/|~|\*|\.\.?)(?:\s|$)"#, .danger, "递归删除关键目录", "Recursive delete on critical path"),
        CompiledRule(#"\b(?:mkfs|diskutil\s+erase|dd\s+if=)"#, .danger, "底层磁盘擦写操作", "Raw disk overwrite"),
        CompiledRule(#"\#(cmdSep)sudo\s+"#, .danger, "请求管理员权限 (sudo)", "Elevated privileges (sudo)"),
        CompiledRule(#"\bchmod\s+(?:-R\s+)?0?777\b"#, .danger, "开放全局 777 权限", "World-writable chmod 777"),
        CompiledRule(#"\b(?:curl|wget)\b[^|;\n]+\|\s*(?:sudo\s+)?(?:sh|bash|zsh)\b"#, .danger, "直接执行远程脚本", "Remote pipe-to-shell execution"),
        CompiledRule(#"\bgit\s+push\b[^\n]*(?:\s-f\b|\s--force\b)(?!-with-lease)"#, .danger, "强制覆盖远程 Git 分支", "Force push to remote branch"),
        CompiledRule(#"\bgit\s+reset\s+--hard\b"#, .danger, "硬重置丢弃本地更改", "Hard reset discards changes"),
        CompiledRule(#"\bgit\s+clean\s+-[a-zA-Z]*f[a-zA-Z]*d|\bgit\s+clean\s+-[a-zA-Z]*d[a-zA-Z]*f"#, .danger, "强制清除未跟踪文件", "Force clean untracked files"),
        CompiledRule(#"(?i)\b(?:drop\s+(?:table|database|schema)|truncate\s+table)\b"#, .danger, "不可逆数据库删除", "Destructive SQL operation"),
        CompiledRule(#"\bgit\s+push\b[^\n]*--force-with-lease\b"#, .caution, "带租约强制推送", "Force-with-lease push"),
        CompiledRule(#"\bgit\s+(?:branch\s+-D|checkout\s+--\s|restore\s+--)"#, .caution, "丢弃分支或文件改动", "Discard branch or file changes"),
        CompiledRule(#"\#(cmdSep)rm\s+"#, .caution, "删除文件", "Deletes files"),
        CompiledRule(#"\b(?:kill\s+-9|pkill|killall)\b"#, .caution, "强制终止系统进程", "Force-terminates processes"),
        CompiledRule(#"\b(?:chmod|chown)\s+"#, .caution, "修改文件权限或属主", "Modifies file permissions"),
        CompiledRule(#"\b(?:npm\s+publish|cargo\s+publish|twine\s+upload|docker\s+system\s+prune)\b"#, .caution, "发布包或清理容器缓存", "Package publish or prune"),
    ]

    static func assess(permission: PermissionContext) -> CommandRiskAssessment {
        assess(toolName: permission.toolName, rawInput: permission.rawCommandOrPath)
    }

    static func assess(toolName: String, rawInput: String?) -> CommandRiskAssessment {
        guard let rawInput else { return .safe }
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .safe }

        switch ToolKind.classify(toolName) {
        case .bash:         return assessShellCommand(trimmed)
        case .write, .edit: return assessFileMutation(path: trimmed)
        default:
            let lower = toolName.lowercased()
            if ["shell", "exec", "cmd", "terminal"].contains(where: { lower.contains($0) }) {
                return assessShellCommand(trimmed)
            }
            return .safe
        }
    }

    private static func assessShellCommand(_ command: String) -> CommandRiskAssessment {
        let range = NSRange(location: 0, length: (command as NSString).length)
        var highest = CommandRiskAssessment.safe
        for rule in shellRules {
            if rule.assessment.level > highest.level,
               rule.regex.firstMatch(in: command, options: [], range: range) != nil {
                highest = rule.assessment
                if highest.level == .danger { return highest }
            }
        }
        return highest
    }

    private static func assessFileMutation(path: String) -> CommandRiskAssessment {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let lower = normalized.lowercased()
        let fileName = (normalized as NSString).lastPathComponent.lowercased()

        let isTemplateEnv = [".example", ".sample", ".template"].contains { fileName.hasSuffix($0) }
        if (fileName == ".env" || fileName.hasPrefix(".env.")) && !isTemplateEnv {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改环境变量/密钥文件 (.env)", reasonEn: "Edits secrets file (.env)")
        }
        if ["/.ssh/", "/.aws/", "/.gnupg/"].contains(where: { lower.contains($0) })
            || ["id_rsa", "id_ed25519", ".npmrc", ".netrc"].contains(fileName) {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改凭证或私钥文件", reasonEn: "Edits credentials or private key")
        }
        if ["/etc/", "/system/", "/usr/local/"].contains(where: { lower.hasPrefix($0) }) {
            return CommandRiskAssessment(level: .danger, reasonZh: "修改系统级目录文件", reasonEn: "Modifies system path")
        }
        if [".zshrc", ".bashrc", ".bash_profile", ".zprofile", ".gitconfig"].contains(fileName) {
            return CommandRiskAssessment(level: .caution, reasonZh: "修改全局 Shell / Git 配置", reasonEn: "Modifies global shell/Git config")
        }
        if lower.contains("/.github/workflows/") || fileName == "project.pbxproj" {
            return CommandRiskAssessment(level: .caution, reasonZh: "修改 CI 或工程构建配置", reasonEn: "Modifies CI or project config")
        }
        return .safe
    }
}
