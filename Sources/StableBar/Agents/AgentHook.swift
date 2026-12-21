import Foundation

/// `StableBar hook AGENT`, the command a coding agent's hooks run: it reads the agent's event, tells the bar, and for a
/// permission request waits for the answer the user gives there and prints it for the agent. With no bar to tell, or no
/// answer, it prints nothing and the agent asks as it always does. `StableBar agent` does the same for any other program.
enum AgentHook {
    /// How often a waiting hook asks the bar for the user's answer.
    static let pollInterval = 0.25

    @MainActor static func run(_ agent: AgentKind, url: URL) {
        // Antigravity parses hook stdout strictly as protojson.
        defer { if agent == .antigravity { print("{}") } }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let payload = try? JSONDecoder().decode(ConfigurationValue.self, from: input) else { return }
        // Cursor sends a prompt only once its beforeSubmitPrompt hook lets it go on.
        if agent == .cursor, case let .object(fields) = payload, fields["hook_event_name"] == .string("beforeSubmitPrompt") {
            print(#"{"continue":true}"#)
        }
        guard let event = agent.event(from: payload, directory: FileManager.default.currentDirectoryPath) else { return }
        // Codex runs jobs of its own, such as writing its memories, in its own folder.
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex").path
        if agent == .codex, event.cwd.hasPrefix(codexHome + "/") { return }
        var delegated = false
        var delegatedThread: String?
        if case let .object(fields) = payload {
            if agent == .codex, case let .string(transcript)? = fields["transcript_path"] {
                // With its reviewer on, as in T3 Code's threads, Codex answers its requests itself and nobody asks the user.
                if case .permissionRequest = event.kind, reviewsItsOwnRequests(transcript) { return }
                delegated = startedAsSubagent(transcript)
            }
            if case let .string(tool)? = fields["tool_name"], tool.hasSuffix("delegate_task"), let response = fields["tool_response"] {
                delegatedThread = childThread(in: response)
            }
        }
        guard let decision = send(event, agent: agent.name, delegated: delegated, delegatedThread: delegatedThread, url: url) else { return }
        switch decision {
        case .allow: print(output(["behavior": .string("allow")]))
        case .allowAlways:
            if case let .permissionRequest(_, alwaysAllow) = event.kind {
                print(output(["behavior": .string("allow"), "updatedPermissions": .array(alwaysAllow)]))
            }
        case let .answer(answers):
            if case let .permissionRequest(call, _) = event.kind, case let .object(input) = call.input {
                let updated = input.merging(["answers": .object(answers.mapValues { .string($0) })]) { $1 }
                print(output(["behavior": .string("allow"), "updatedInput": .object(updated)]))
            }
        case let .deny(message): print(output(["behavior": .string("deny"), "message": .string(message)]))
        case .release: break
        }
    }

    /// `StableBar agent NAME STATUS [TEXT]`: a session of a program without hooks, named `name` in the folder it runs in.
    /// For `ask` it returns 0 once the user approves, 1 once the user denies, after printing what to do instead, and 2
    /// without an answer.
    @MainActor static func report(name: String, kind: AgentHookEvent.Kind, url: URL) -> Int32 {
        let cwd = FileManager.default.currentDirectoryPath
        switch send(AgentHookEvent(session: "\(name):\(cwd)", cwd: cwd, kind: kind), agent: name, delegated: false, delegatedThread: nil, url: url) {
        case .allow, .allowAlways, .answer: return 0
        case let .deny(message):
            print(message)
            return 1
        case .release, nil:
            if case .permissionRequest = kind { return 2 }
            return 0
        }
    }

    /// What `StableBar agent` reports for `status`.
    static func kind(status: String, text: String?) throws -> AgentHookEvent.Kind {
        switch (status, text) {
        case ("working", _): return .prompt(text ?? "")
        case ("waiting", _): return .needsInput
        case ("done", _): return .stop(reply: text)
        case ("failed", _): return .failure(text ?? "Failed.")
        case ("ended", _): return .sessionEnd
        case let ("ask", text?):
            return .permissionRequest(AgentToolCall(name: "Command", input: .object(["command": .string(text)])), alwaysAllow: [])
        default: throw CommandFailure(message: "agent takes a name, then working, waiting, done, failed, ended, or ask with what to approve.")
        }
    }

    /// Whether Codex started the session in `transcript` for another thread, as the first line of its session file says:
    /// one T3 Code delegated, a subagent of Codex's own, or the reviewer that answers another thread's requests.
    static func startedAsSubagent(_ transcript: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: transcript) else { return false }
        defer { try? file.close() }
        var line = Data()
        while let chunk = try? file.read(upToCount: 65_536), !chunk.isEmpty {
            if let newline = chunk.firstIndex(of: 10) {
                line += chunk[..<newline]
                break
            }
            line += chunk
        }
        let meta = try? JSONDecoder().decode(CodexSessionMeta.self, from: line)
        return meta?.payload.thread_source == "subagent" || meta?.payload.parent_thread_id != nil
    }

    /// Whether Codex's reviewer answers the requests of the session in `transcript`, as the settings of its latest turn
    /// say. The file is mapped, so finding them from its end reads only the latest turn.
    static func reviewsItsOwnRequests(_ transcript: String) -> Bool {
        guard let data = try? Data(contentsOf: URL(filePath: transcript), options: .alwaysMapped),
              let marker = data.range(of: Data(#""type":"turn_context""#.utf8), options: .backwards) else { return false }
        let start = data[..<marker.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex
        let end = data[marker.upperBound...].firstIndex(of: 10) ?? data.endIndex
        return (try? JSONDecoder().decode(CodexTurnContext.self, from: data[start..<end]))?.payload.approvals_reviewer == "auto_review"
    }

    /// The `childThreadId` in a tool's answer, wherever the agent puts it: in the answer itself, in its content, or in a
    /// text of JSON there, as an MCP tool answers.
    static func childThread(in response: ConfigurationValue) -> String? {
        switch response {
        case let .object(fields):
            if case let .string(thread)? = fields["childThreadId"] { return thread }
            return fields.values.lazy.compactMap(childThread).first
        case let .array(items):
            return items.lazy.compactMap(childThread).first
        case let .string(text):
            return (try? JSONDecoder().decode(ConfigurationValue.self, from: Data(text.utf8))).flatMap(childThread)
        default:
            return nil
        }
    }

    private struct CodexSessionMeta: Decodable {
        struct Payload: Decodable {
            let thread_source: String?
            let parent_thread_id: String?
        }
        let payload: Payload
    }

    private struct CodexTurnContext: Decodable {
        struct Payload: Decodable { let approvals_reviewer: String? }
        let payload: Payload
    }

    /// Tells the bar about `event`, and for a permission request, waits for the user's answer there.
    @MainActor private static func send(_ event: AgentHookEvent, agent: String, delegated: Bool, delegatedThread: String?,
                                        url: URL) -> AgentDecision? {
        let (project, branch) = repository(at: event.cwd)
        let request = AgentHookRequest(agent: agent, event: event, hook: getpid(), parent: getppid(), project: project, branch: branch,
                                       t3Thread: ProcessInfo.processInfo.environment["T3CODE_THREAD_ID"], delegated: delegated,
                                       delegatedThread: delegatedThread)
        guard case let .object(reply)? = try? RuntimeControl.send(RuntimeRequest(action: .agent, agentEvent: request), url: url),
              case let .string(approval)? = reply["approval"] else { return nil }
        while true {
            Thread.sleep(forTimeInterval: pollInterval)
            guard case let .object(answer)? = try? RuntimeControl.send(RuntimeRequest(action: .agentAnswer, id: approval), url: url),
                  case let .string(decision)? = answer["decision"] else { return nil }
            switch decision {
            case "pending": continue
            case "allow": return .allow
            case "always": return .allowAlways
            case "answer":
                guard case let .object(answers)? = answer["answers"] else { return nil }
                return .answer(answers.compactMapValues { if case let .string(text) = $0 { text } else { nil } })
            case "deny":
                guard case let .string(message)? = answer["message"] else { return nil }
                return .deny(message)
            default: return .release
            }
        }
    }

    /// A permission request's answer, which Claude Code, Codex and StableBar's OpenCode plugin read alike.
    static func output(_ decision: [String: ConfigurationValue]) -> String {
        let output = ConfigurationValue.object(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"), "decision": .object(decision),
        ])])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try! encoder.encode(output), as: UTF8.self)
    }

    /// The folder holding the repository `path` is in, and its branch, or `path`'s own folder outside a repository. A
    /// worktree's `.git` is a file naming its git folder.
    static func repository(at path: String) -> (project: String, branch: String?) {
        var folder = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL
        while folder.path != "/" {
            let git = folder.appending(path: ".git")
            if let link = try? String(contentsOf: git, encoding: .utf8), link.hasPrefix("gitdir: ") {
                let target = link.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
                let gitFolder = target.hasPrefix("/") ? URL(filePath: target) : folder.appending(path: target)
                return (folder.lastPathComponent, branch(head: gitFolder.appending(path: "HEAD")))
            }
            if FileManager.default.fileExists(atPath: git.appending(path: "HEAD").path) {
                return (folder.lastPathComponent, branch(head: git.appending(path: "HEAD")))
            }
            folder = folder.deletingLastPathComponent()
        }
        return (URL(filePath: path).lastPathComponent, nil)
    }

    /// The branch `HEAD` names, or its commit's first seven digits when it's detached.
    private static func branch(head: URL) -> String? {
        guard let text = try? String(contentsOf: head, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if text.hasPrefix("ref: refs/heads/") { return String(text.dropFirst("ref: refs/heads/".count)) }
        return text.isEmpty ? nil : String(text.prefix(7))
    }
}
