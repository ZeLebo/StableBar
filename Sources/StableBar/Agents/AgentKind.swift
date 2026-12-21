import Foundation

/// The coding agents StableBar connects to through their hooks: where each reads its hooks, which events StableBar hooks
/// into, and how each one's JSON reads.
enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, opencode, gemini, antigravity, droid, cursor, copilot, windsurf

    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .gemini: "Gemini CLI"
        case .antigravity: "Antigravity"
        case .droid: "Factory Droid"
        case .cursor: "Cursor"
        case .copilot: "GitHub Copilot"
        case .windsurf: "Windsurf"
        }
    }

    /// Whether a hook can hold a permission request until the user answers it on the bar. Other agents' hooks fire
    /// before every tool, or can only deny, so the bar shows their sessions without asking.
    var asksOnTheBar: Bool {
        switch self {
        case .claude, .codex, .opencode: true
        case .gemini, .antigravity, .droid, .cursor, .copilot, .windsurf: false
        }
    }

    /// How StableBar's hooks sit in the agent's file.
    enum Layout {
        /// Claude Code's: each event holds groups, each with its `hooks`.
        case grouped
        /// Each event holds the hooks themselves, in a file with this `version`, if any.
        case flat(version: Int?)
        /// Named hook blocks at top level, as Antigravity's `hooks.json` uses, with tool events wrapped in `matcher` + `hooks`.
        case named(key: String, matchers: [String: String])
        /// A file of StableBar's own: a hooks file with this `version`, which a folder of them holds.
        case ownFile(version: Int)
        /// An OpenCode plugin of StableBar's own.
        case plugin
    }

    var layout: Layout {
        switch self {
        case .claude, .codex, .gemini, .droid: .grouped
        case .antigravity: .named(key: "stablebar", matchers: ["PreToolUse": "ask_question", "PostToolUse": "*"])
        case .cursor: .flat(version: 1)
        case .windsurf: .flat(version: nil)
        case .copilot: .ownFile(version: 1)
        case .opencode: .plugin
        }
    }

    /// The files the agent reads StableBar's hooks from: Claude Code's in each of its configuration folders, such as
    /// one that `CLAUDE_CONFIG_DIR` names for a second account, and one file for any other agent.
    func hookFiles(home: URL) -> [URL] {
        switch self {
        case .claude:
            let others = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
            let folders = others.filter { ($0.hasPrefix(".claude-") || $0.hasPrefix(".claude_")) &&
                FileManager.default.fileExists(atPath: home.appending(path: "\($0)/settings.json").path) }
            return ([".claude"] + folders.sorted()).map { home.appending(path: "\($0)/settings.json") }
        case .codex: return [home.appending(path: ".codex/hooks.json")]
        case .opencode: return [home.appending(path: ".config/opencode/plugins/stablebar.js")]
        case .gemini: return [home.appending(path: ".gemini/settings.json")]
        case .antigravity: return [home.appending(path: ".gemini/config/hooks.json")]
        case .droid: return [home.appending(path: ".factory/settings.json")]
        case .cursor: return [home.appending(path: ".cursor/hooks.json")]
        case .copilot: return [home.appending(path: ".copilot/hooks/stablebar.json")]
        case .windsurf: return [home.appending(path: ".codeium/windsurf/hooks.json")]
        }
    }

    /// The agent's own folder, which shows it's on this Mac.
    func folder(home: URL) -> URL {
        switch self {
        case .claude: home.appending(path: ".claude")
        case .codex: home.appending(path: ".codex")
        case .opencode: home.appending(path: ".config/opencode")
        case .gemini: home.appending(path: ".gemini")
        case .antigravity: home.appending(path: ".gemini/antigravity-cli")
        case .droid: home.appending(path: ".factory")
        case .cursor: home.appending(path: ".cursor")
        case .copilot: home.appending(path: ".copilot")
        case .windsurf: home.appending(path: ".codeium/windsurf")
        }
    }

    /// The events whose hooks report to the bar.
    var events: [String] {
        switch self {
        case .claude: ["SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse", "PostToolUseFailure", "Notification", "Stop",
                       "StopFailure", "SubagentStart", "SubagentStop", "SessionEnd"]
        case .codex: ["SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "SubagentStart", "SubagentStop", "SessionEnd"]
        // The plugin reports OpenCode's own events in Claude Code's names.
        case .opencode: []
        case .gemini: ["SessionStart", "BeforeAgent", "AfterTool", "Notification", "AfterAgent", "SessionEnd"]
        case .antigravity: ["SessionStart", "PreInvocation", "PreToolUse", "PostToolUse", "Stop"]
        case .droid: ["SessionStart", "UserPromptSubmit", "PostToolUse", "Notification", "Stop", "SessionEnd"]
        // subagentStart isn't here: Cursor reads it as a permission hook, which blocks the subagent when it prints nothing.
        case .cursor: ["sessionStart", "beforeSubmitPrompt", "postToolUse", "afterShellExecution", "afterMCPExecution", "afterFileEdit", "stop",
                       "sessionEnd"]
        case .copilot: ["SessionStart", "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "Stop", "SessionEnd"]
        case .windsurf: ["pre_user_prompt", "post_run_command", "post_write_code", "post_mcp_tool_use", "post_cascade_response"]
        }
    }

    /// The event a hook's JSON describes, or nil for one the bar doesn't follow. `directory` is where the hook runs,
    /// for an event that doesn't name its folder.
    func event(from payload: ConfigurationValue, directory: String) -> AgentHookEvent? {
        guard case let .object(fields) = payload else { return nil }
        func text(_ key: String, in object: [String: ConfigurationValue] = fields) -> String? {
            if case let .string(value)? = object[key] { value } else { nil }
        }
        let session: String?
        let kind: AgentHookEvent.Kind?
        var cwd = text("cwd")
        switch self {
        case .claude, .codex, .opencode, .droid, .copilot:
            session = text("session_id")
            kind = text("hook_event_name").flatMap { Self.claudeKind($0, fields) }
        case .gemini:
            session = text("session_id")
            kind = switch text("hook_event_name") {
            case "SessionStart": .sessionStart
            case "BeforeAgent": .prompt(text("prompt") ?? "")
            case "AfterTool": Self.call(fields).map { .toolFinished($0) }
            case "Notification" where text("notification_type") == "ToolPermission": .needsInput
            case "AfterAgent": .stop(reply: nil)
            case "SessionEnd": .sessionEnd
            default: nil
            }
        case .antigravity:
            session = text("conversationId")
            if cwd == nil, case let .array(paths)? = fields["workspacePaths"], case let .string(first)? = paths.first {
                cwd = first
            }
            let invocationNum: Double = if case let .number(value)? = fields["invocationNum"] { value } else { 0 }
            kind = switch text("hookEventName") {
            case "SessionStart": .sessionStart
            case "PreInvocation" where invocationNum == 0: .prompt(text("lastUserInput") ?? "")
            case "PreToolUse" where Self.antigravityCall(fields)?.name == "ask_question": .needsInput
            case "PostToolUse": Self.antigravityCall(fields).map { .toolFinished($0) }
            case "Stop":
                if let error = text("error"), !error.isEmpty {
                    .failure(error)
                } else if text("terminationReason") == "ERROR" {
                    .failure("Antigravity stopped with an error.")
                } else {
                    .stop(reply: nil)
                }
            default: nil
            }
        case .cursor:
            session = text("conversation_id") ?? text("session_id")
            if case let .array(roots)? = fields["workspace_roots"], case let .string(root)? = roots.first { cwd = root }
            let name = text("hook_event_name") ?? ""
            kind = switch name {
            case "sessionStart": .sessionStart
            case "beforeSubmitPrompt": .prompt(text("prompt") ?? "")
            case "postToolUse", "afterShellExecution", "afterMCPExecution", "afterFileEdit": .toolFinished(AgentToolCall(name: name, input: .null))
            case "stop" where text("status") == "error": .failure("Cursor stopped with an error.")
            case "stop": .stop(reply: nil)
            case "sessionEnd": .sessionEnd
            default: nil
            }
        case .windsurf:
            session = text("trajectory_id")
            let info: [String: ConfigurationValue] = if case let .object(object)? = fields["tool_info"] { object } else { [:] }
            cwd = text("cwd", in: info) ?? cwd
            let name = text("agent_action_name") ?? ""
            kind = switch name {
            case "pre_user_prompt": .prompt(text("user_prompt", in: info) ?? "")
            case "post_run_command", "post_write_code", "post_mcp_tool_use": .toolFinished(AgentToolCall(name: name, input: .null))
            case "post_cascade_response": .stop(reply: nil)
            default: nil
            }
        }
        guard let session, let kind else { return nil }
        return AgentHookEvent(session: "\(rawValue):\(session)", cwd: cwd ?? directory, kind: kind)
    }

    /// An event in Claude Code's names, which Codex, Factory Droid, GitHub Copilot and StableBar's OpenCode plugin share.
    private static func claudeKind(_ name: String, _ fields: [String: ConfigurationValue]) -> AgentHookEvent.Kind? {
        func text(_ key: String) -> String? {
            if case let .string(value)? = fields[key] { value } else { nil }
        }
        switch name {
        case "SessionStart": return .sessionStart
        case "UserPromptSubmit": return .prompt(text("prompt") ?? "")
        case "PermissionRequest":
            guard let call = call(fields) else { return nil }
            // Claude Code approves a plan only in its own dialog, which also picks the mode it goes on in.
            if call.name == "ExitPlanMode" { return .needsInput }
            let suggestions: [ConfigurationValue] = if case let .array(items)? = fields["permission_suggestions"] { items } else { [] }
            // Claude Code can also suggest changing its permission mode, which only its own dialog explains.
            return .permissionRequest(call, alwaysAllow: suggestions.filter {
                guard case let .object(suggestion) = $0 else { return false }
                return suggestion["type"] == .string("addRules") && suggestion["behavior"] == .string("allow")
            })
        case "PostToolUse", "PostToolUseFailure": return call(fields).map { .toolFinished($0) }
        case "Notification":
            switch text("notification_type") {
            case "permission_prompt", "agent_needs_input", "elicitation_dialog", "elicitation_url_dialog": return .needsInput
            case "idle_prompt": return .idle
            default: return nil
            }
        case "Stop": return .stop(reply: text("last_assistant_message"))
        case "StopFailure": return .failure(text("error") ?? text("message") ?? "The agent stopped with an error.")
        case "SubagentStart": return .subagentStart
        case "SubagentStop": return .subagentStop
        case "SessionEnd": return .sessionEnd
        default: return nil
        }
    }

    private static func call(_ fields: [String: ConfigurationValue]) -> AgentToolCall? {
        guard case let .string(name)? = fields["tool_name"] else { return nil }
        return AgentToolCall(name: name, input: fields["tool_input"] ?? .null)
    }

    private static func antigravityCall(_ fields: [String: ConfigurationValue]) -> AgentToolCall? {
        guard case let .object(call)? = fields["toolCall"], case let .string(name)? = call["name"] else { return nil }
        return AgentToolCall(name: name, input: call["args"] ?? .null)
    }
}
