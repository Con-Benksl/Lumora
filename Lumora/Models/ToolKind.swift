//
//  ToolKind.swift
//  Lumora
//

import Foundation

enum ToolKind: Sendable, Equatable {
    case bash, read, edit, write, grep, glob, task, todoWrite
    case webFetch, webSearch, askUserQuestion, unknown

    nonisolated static func classify(_ name: String?) -> ToolKind {
        guard let n = name?.lowercased(), !n.isEmpty else { return .unknown }
        switch n {
        case "bash", "shell", "exec_command": return .bash
        case "read", "read_file": return .read
        case "edit", "apply_patch": return .edit
        case "write", "write_file": return .write
        case "grep": return .grep
        case "glob": return .glob
        case "task", "agent": return .task
        case "todowrite", "todo", "taskupdate": return .todoWrite
        case "webfetch": return .webFetch
        case "websearch": return .webSearch
        case "question", "askuserquestion": return .askUserQuestion
        default: return .unknown
        }
    }

    nonisolated static func displayName(_ raw: String) -> String {
        if raw.hasPrefix("mcp__") {
            let parts = raw.dropFirst(5).components(separatedBy: "__")
            if parts.count >= 2 { return "\(parts[0]): \(parts[1])" }
        }
        return raw
    }
}
