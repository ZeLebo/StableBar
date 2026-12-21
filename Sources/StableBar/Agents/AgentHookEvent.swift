import Foundation

/// What `StableBar hook` and `StableBar agent` send the bar: an agent's event, already read from the agent's own JSON,
/// and where the agent runs.
struct AgentHookRequest: Codable, Sendable {
    /// The agent's name as the bar shows it, such as Claude Code.
    var agent: String
    var event: AgentHookEvent
    /// The process that sends the event, which waits while the user answers a permission request.
    var hook: Int32
    /// Its parent: the agent, or a shell the agent started the hook with.
    var parent: Int32
    /// The folder of the repository the agent works in, and its branch.
    var project: String?
    var branch: String?
    /// The T3 Code thread the agent runs in, from T3 Code's `T3CODE_THREAD_ID`.
    var t3Thread: String?
    /// Whether another agent's thread started the session, as Codex marks its subagents. Older copies of StableBar
    /// leave it out.
    var delegated: Bool?
    /// The T3 Code thread a tool the agent ran delegated work to, from the `childThreadId` T3 Code's `delegate_task`
    /// answers with.
    var delegatedThread: String?
    /// The Rex terminal pane the agent runs in, from Rex's `REX_BLOCK`.
    var rexBlock: String?
    /// The folder holding the `rex` binary, from Rex's `REX_BIN_DIR`.
    var rexBinDir: String?
}

/// A tool an agent runs, by the name and input the agent gave it.
struct AgentToolCall: Codable, Equatable, Sendable {
    let name: String
    let input: ConfigurationValue
}

/// An event of an agent's session, the same whichever agent sent it.
struct AgentHookEvent: Codable, Equatable, Sendable {
    enum Kind: Codable, Equatable, Sendable {
        case sessionStart
        case prompt(String)
        /// The agent waits for the user's answer to run this tool, on the bar or in its own window. `alwaysAllow` holds
        /// the rules the agent offers to add so it stops asking, in Claude Code's shape.
        case permissionRequest(AgentToolCall, alwaysAllow: [ConfigurationValue])
        case toolFinished(AgentToolCall)
        /// The agent asks something only its own window can answer, such as a question or a permission.
        case needsInput
        /// The agent finished a while ago and still waits for the next prompt.
        case idle
        /// The agent finished its turn, with its last message when it gives it.
        case stop(reply: String?)
        case failure(String)
        case subagentStart
        case subagentStop
        case sessionEnd
    }

    /// Unique across agents.
    let session: String
    let cwd: String
    let kind: Kind
}

extension AgentToolCall {
    /// How an approval shows the call: the command it runs, the lines it changes in a file, or its input.
    enum Preview: Equatable {
        case command(String)
        case change(file: String, lines: [DiffLine])
        case input(String)
    }

    struct DiffLine: Equatable {
        enum Kind { case added, removed, unchanged }
        let kind: Kind
        let text: String
    }

    /// The agent's own words for what the call does, such as Claude Code's description of a command.
    var summary: String? {
        guard case let .object(input) = input, case let .string(text)? = input["description"], !text.isEmpty else { return nil }
        return text
    }

    /// A question the agent asks the user, with the answers it offers, as Claude Code's AskUserQuestion takes them.
    struct Question: Equatable {
        struct Option: Equatable {
            let label: String
            let description: String?
        }

        let question: String
        let options: [Option]
        /// Whether the user can pick several options, which the answer joins with commas.
        let multiSelect: Bool
    }

    /// The questions of an AskUserQuestion call, for the user to answer on the bar.
    var questions: [Question]? {
        guard name == "AskUserQuestion", case let .object(input) = input, case let .array(items)? = input["questions"] else { return nil }
        return items.compactMap { item in
            guard case let .object(fields) = item, case let .string(question)? = fields["question"],
                  case let .array(options)? = fields["options"] else { return nil }
            return Question(question: question, options: options.compactMap { option in
                guard case let .object(option) = option, case let .string(label)? = option["label"] else { return nil }
                if case let .string(description)? = option["description"] { return Question.Option(label: label, description: description) }
                return Question.Option(label: label, description: nil)
            }, multiSelect: fields["multiSelect"] == .bool(true))
        }
    }

    /// The tool's name as a person reads it: an MCP tool as its server and tool.
    var title: String {
        let parts = name.components(separatedBy: "__")
        return parts.count == 3 && parts[0] == "mcp" ? "\(parts[1]): \(parts[2])" : name
    }

    /// `cwd` shortens the paths inside it.
    func preview(cwd: String) -> Preview {
        guard case let .object(input) = input else { return .input("") }
        func text(_ key: String) -> String? {
            if case let .string(value)? = input[key] { value } else { nil }
        }
        func relative(_ path: String) -> String {
            path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path
        }
        func lines(_ text: String, _ kind: DiffLine.Kind) -> [DiffLine] {
            text.components(separatedBy: "\n").map { DiffLine(kind: kind, text: $0) }
        }
        if name == "apply_patch", let patch = text("command") { return Self.patchPreview(patch, relative: relative) }
        if let command = text("command") { return .command(command) }
        if let file = text("file_path") {
            if let old = text("old_string"), let new = text("new_string") {
                return .change(file: relative(file), lines: lines(old, .removed) + lines(new, .added))
            }
            if case let .array(edits)? = input["edits"] {
                return .change(file: relative(file), lines: edits.flatMap { edit -> [DiffLine] in
                    guard case let .object(edit) = edit, case let .string(old)? = edit["old_string"],
                          case let .string(new)? = edit["new_string"] else { return [] }
                    return lines(old, .removed) + lines(new, .added)
                })
            }
            if let content = text("content") { return .change(file: relative(file), lines: lines(content, .added)) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return .input((try? encoder.encode(self.input)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    /// The file a Codex patch changes, with the lines it adds, removes and keeps, or the patch itself when it deletes or
    /// moves a file or changes several, which one file's lines can't show.
    private static func patchPreview(_ patch: String, relative: (String) -> String) -> Preview {
        var files: [String] = []
        var lines: [DiffLine] = []
        for line in patch.components(separatedBy: "\n") {
            if line.hasPrefix("*** Delete File: ") || line.hasPrefix("*** Move to: ") { return .command(patch) }
            for header in ["*** Update File: ", "*** Add File: "] where line.hasPrefix(header) {
                files.append(relative(String(line.dropFirst(header.count))))
            }
            if line.hasPrefix("+") { lines.append(DiffLine(kind: .added, text: String(line.dropFirst()))) }
            else if line.hasPrefix("-") { lines.append(DiffLine(kind: .removed, text: String(line.dropFirst()))) }
            else if line.hasPrefix(" ") { lines.append(DiffLine(kind: .unchanged, text: String(line.dropFirst()))) }
        }
        guard files.count == 1, !lines.isEmpty else { return .command(patch) }
        return .change(file: files[0], lines: lines)
    }
}
