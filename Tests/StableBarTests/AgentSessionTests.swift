import Foundation
import Testing
@testable import StableBar

private let bash = AgentToolCall(name: "Bash", input: .object(["command": .string("npm test"), "description": .string("Run the tests")]))
private let edit = AgentToolCall(name: "Edit", input: .object(["file_path": .string("/repo/a.swift"), "old_string": .string("a"),
                                                                "new_string": .string("b\nc")]))

@Test func aPermissionRequestWaitsUntilTheUserAnswersOnTheBar() {
    var machine = AgentSessionMachine()
    #expect(machine.handle(.prompted).isEmpty)
    let approval = AgentApproval(id: UUID(), call: bash, asked: .now)
    #expect(machine.handle(.asked(approval)) == [.cue(.attention)])
    #expect(machine.status == .waiting)
    // A second request while one waits doesn't sound again.
    let second = AgentApproval(id: UUID(), call: edit, asked: .now)
    #expect(machine.handle(.asked(second)).isEmpty)
    #expect(machine.handle(.decided(approval.id, .allow)) == [.answer(approval.id, .allow)])
    #expect(machine.handle(.decided(second.id, .deny("Use pnpm"))) == [.answer(second.id, .deny("Use pnpm"))])
    #expect(machine.status == .working)
    #expect(machine.handle(.decided(approval.id, .allow)).isEmpty)
}

@Test func anAnswerInTheTerminalLetsTheWaitingHookGo() {
    var machine = AgentSessionMachine()
    _ = machine.handle(.prompted)
    let approval = AgentApproval(id: UUID(), call: bash, asked: .now)
    let other = AgentApproval(id: UUID(), call: edit, asked: .now)
    _ = machine.handle(.asked(approval))
    _ = machine.handle(.asked(other))
    #expect(machine.handle(.toolFinished(bash)) == [.answer(approval.id, .release)])
    #expect(machine.approvals == [other])
    // Stopping, a new prompt or the session's end lets every hook go.
    #expect(machine.handle(.stopped) == [.answer(other.id, .release), .cue(.done)])
    #expect(machine.status == .done)
    _ = machine.handle(.asked(approval))
    #expect(machine.handle(.prompted) == [.answer(approval.id, .release)])
    _ = machine.handle(.asked(other))
    #expect(machine.handle(.ended) == [.answer(other.id, .release)])
}

@Test func aGoneHookForgetsItsApproval() {
    var machine = AgentSessionMachine()
    let approval = AgentApproval(id: UUID(), call: bash, asked: .now)
    _ = machine.handle(.asked(approval))
    #expect(machine.handle(.hookEnded(approval.id)).isEmpty)
    #expect(machine.approvals.isEmpty)
    #expect(machine.status == .working)
}

@Test func notificationsMarkASessionThatWaitsInItsTerminal() {
    var machine = AgentSessionMachine()
    // Idle before any work isn't waiting for anything.
    #expect(machine.handle(.idle).isEmpty)
    _ = machine.handle(.prompted)
    #expect(machine.handle(.idle) == [.cue(.attention)])
    #expect(machine.status == .waiting)
    #expect(machine.handle(.needsInput).isEmpty)
    _ = machine.handle(.prompted)
    // The terminal's prompt for a request the bar already shows doesn't count twice.
    _ = machine.handle(.asked(AgentApproval(id: UUID(), call: bash, asked: .now)))
    #expect(machine.handle(.needsInput).isEmpty)
}

@Test func failuresAndSubagentsShowOnTheSession() {
    var machine = AgentSessionMachine()
    _ = machine.handle(.prompted)
    _ = machine.handle(.subagentStarted)
    _ = machine.handle(.subagentStarted)
    _ = machine.handle(.subagentStopped)
    #expect(machine.subagents == 1)
    #expect(machine.handle(.failed("Rate limited")) == [.cue(.failure)])
    #expect(machine.mode == .failed("Rate limited"))
    #expect(machine.subagents == 0)
    #expect(machine.status == .failed)
    // OpenCode stops after a failure, which still shows.
    #expect(machine.handle(.stopped).isEmpty)
    #expect(machine.status == .failed)
}

@Test func claudeCodesPermissionRequestReadsAsAnEvent() throws {
    // As Claude Code 2.1 sends it, shortened.
    let json = #"""
        {"session_id":"31f3","transcript_path":"/t.jsonl","cwd":"/repo","permission_mode":"default","model":"claude-haiku-5-5",
         "hook_event_name":"PermissionRequest","tool_name":"Bash",
         "tool_input":{"command":"date > out.txt","description":"Write the date"},
         "permission_suggestions":[
           {"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"date:*"}],"behavior":"allow","destination":"localSettings"},
           {"type":"setMode","mode":"acceptEdits","destination":"session"},
           {"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"rm:*"}],"behavior":"deny","destination":"localSettings"}]}
        """#
    let payload = try JSONDecoder().decode(ConfigurationValue.self, from: Data(json.utf8))
    let event = try #require(AgentKind.claude.event(from: payload, directory: "/"))
    #expect(event.session == "claude:31f3")
    #expect(event.cwd == "/repo")
    guard case let .permissionRequest(call, alwaysAllow) = event.kind else { Issue.record("Not a permission request: \(event.kind)"); return }
    #expect(call.summary == "Write the date")
    #expect(call.preview(cwd: "/repo") == .command("date > out.txt"))
    // Only the rule that allows: a change of mode is for Claude Code's own dialog to explain.
    #expect(alwaysAllow == [.object(["type": .string("addRules"), "behavior": .string("allow"), "destination": .string("localSettings"),
                                     "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("date:*")])])])])
}

@Test(arguments: [
    ("SessionStart", AgentHookEvent.Kind.sessionStart), ("Stop", .stop(reply: nil)), ("SessionEnd", .sessionEnd),
    ("SubagentStart", .subagentStart), ("SubagentStop", .subagentStop),
])
func hookEventsReadByName(name: String, kind: AgentHookEvent.Kind) {
    let event = AgentKind.claude.event(from: .object(["session_id": .string("s"), "hook_event_name": .string(name), "cwd": .string("/r")]),
                                       directory: "/")
    #expect(event?.kind == kind)
}

@Test func eventsTheBarDoesntFollowAreLeftOut() {
    func event(_ fields: [String: ConfigurationValue]) -> AgentHookEvent? {
        AgentKind.claude.event(from: .object(fields), directory: "/")
    }
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("PreCompact")]) == nil)
    #expect(event(["hook_event_name": .string("Stop")]) == nil)
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("UserPromptSubmit"), "prompt": .string("Fix the clock")])?.kind
            == .prompt("Fix the clock"))
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("Stop"), "last_assistant_message": .string("Fixed.")])?.kind
            == .stop(reply: "Fixed."))
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("Notification"), "notification_type": .string("idle_prompt")])?.kind
            == .idle)
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("Notification"), "notification_type": .string("permission_prompt")])?
        .kind == .needsInput)
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("Notification"), "notification_type": .string("auth_success")]) == nil)
    // Claude Code approves plans only in its own window.
    #expect(event(["session_id": .string("s"), "hook_event_name": .string("PermissionRequest"), "tool_name": .string("ExitPlanMode"),
                   "tool_input": .object(["plan": .string("# Plan")])])?.kind == .needsInput)
}

// As each agent documents its hooks' input, shortened; Gemini CLI's as it sent it.
@Test(arguments: [
    (AgentKind.gemini, #"{"session_id":"g1","transcript_path":"/t","cwd":"/repo","hook_event_name":"SessionStart","source":"startup"}"#,
     AgentHookEvent(session: "gemini:g1", cwd: "/repo", kind: .sessionStart)),
    (.gemini, #"{"session_id":"g1","cwd":"/repo","hook_event_name":"BeforeAgent","prompt":"Fix the clock"}"#,
     AgentHookEvent(session: "gemini:g1", cwd: "/repo", kind: .prompt("Fix the clock"))),
    (.gemini, #"{"session_id":"g1","cwd":"/repo","hook_event_name":"Notification","notification_type":"ToolPermission"}"#,
     AgentHookEvent(session: "gemini:g1", cwd: "/repo", kind: .needsInput)),
    (.gemini, #"{"session_id":"g1","cwd":"/repo","hook_event_name":"AfterAgent","prompt_response":"Done."}"#,
     AgentHookEvent(session: "gemini:g1", cwd: "/repo", kind: .stop(reply: nil))),
    (.cursor, #"{"conversation_id":"c1","generation_id":"x","hook_event_name":"beforeSubmitPrompt","workspace_roots":["/repo"],"prompt":"Fix it"}"#,
     AgentHookEvent(session: "cursor:c1", cwd: "/repo", kind: .prompt("Fix it"))),
    (.cursor, #"{"conversation_id":"c1","hook_event_name":"stop","status":"error","workspace_roots":["/repo"]}"#,
     AgentHookEvent(session: "cursor:c1", cwd: "/repo", kind: .failure("Cursor stopped with an error."))),
    (.cursor, #"{"conversation_id":"c1","hook_event_name":"afterFileEdit","file_path":"/repo/a.swift"}"#,
     AgentHookEvent(session: "cursor:c1", cwd: "/here", kind: .toolFinished(AgentToolCall(name: "afterFileEdit", input: .null)))),
    (.windsurf, #"{"agent_action_name":"pre_user_prompt","trajectory_id":"w1","execution_id":"e","tool_info":{"user_prompt":"Fix it"}}"#,
     AgentHookEvent(session: "windsurf:w1", cwd: "/here", kind: .prompt("Fix it"))),
    (.windsurf, #"{"agent_action_name":"post_run_command","trajectory_id":"w1","tool_info":{"command_line":"ls","cwd":"/repo"}}"#,
     AgentHookEvent(session: "windsurf:w1", cwd: "/repo", kind: .toolFinished(AgentToolCall(name: "post_run_command", input: .null)))),
    (.copilot, #"{"session_id":"p1","cwd":"/repo","hook_event_name":"Stop"}"#,
     AgentHookEvent(session: "copilot:p1", cwd: "/repo", kind: .stop(reply: nil))),
    (.droid, #"{"session_id":"d1","cwd":"/repo","hook_event_name":"Notification","notification_type":"permission_prompt"}"#,
     AgentHookEvent(session: "droid:d1", cwd: "/repo", kind: .needsInput)),
    (.antigravity, #"{"conversationId":"a1","cwd":"/repo","hookEventName":"SessionStart"}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/repo", kind: .sessionStart)),
    (.antigravity, #"{"conversationId":"a1","workspacePaths":["/ws"],"hookEventName":"PreInvocation","invocationNum":0,"lastUserInput":"Fix tests"}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/ws", kind: .prompt("Fix tests"))),
    (.antigravity, #"{"conversationId":"a1","cwd":"/repo","hookEventName":"PreToolUse","toolCall":{"id":"t0","name":"ask_question","args":{}}}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/repo", kind: .needsInput)),
    (.antigravity, #"{"conversationId":"a1","cwd":"/repo","hookEventName":"PostToolUse","toolCall":{"id":"t1","name":"read_file","args":{"Path":"/repo/a.swift"}}}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/repo", kind: .toolFinished(AgentToolCall(name: "read_file", input: .object(["Path": .string("/repo/a.swift")]))))),
    (.antigravity, #"{"conversationId":"a1","cwd":"/repo","hookEventName":"Stop","terminationReason":"NO_TOOL_CALL"}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/repo", kind: .stop(reply: nil))),
    (.antigravity, #"{"conversationId":"a1","cwd":"/repo","hookEventName":"Stop","terminationReason":"ERROR","error":"Timed out"}"#,
     AgentHookEvent(session: "antigravity:a1", cwd: "/repo", kind: .failure("Timed out"))),
])
func eachAgentsHooksReadAsEvents(agent: AgentKind, json: String, event: AgentHookEvent) throws {
    let payload = try JSONDecoder().decode(ConfigurationValue.self, from: Data(json.utf8))
    #expect(agent.event(from: payload, directory: "/here") == event)
}

@Test func antigravityIgnoresFollowUpInvocationsAndNonQuestionPreToolUse() throws {
    let followUp = #"{"conversationId":"a1","cwd":"/repo","hookEventName":"PreInvocation","invocationNum":1,"lastUserInput":"Fix tests"}"#
    let readTool = #"{"conversationId":"a1","cwd":"/repo","hookEventName":"PreToolUse","toolCall":{"id":"t1","name":"read_file","args":{}}}"#
    #expect(try AgentKind.antigravity.event(from: JSONDecoder().decode(ConfigurationValue.self, from: Data(followUp.utf8)), directory: "/here") == nil)
    #expect(try AgentKind.antigravity.event(from: JSONDecoder().decode(ConfigurationValue.self, from: Data(readTool.utf8)), directory: "/here") == nil)
}

@Test func questionsReadAsTheAnswersTheAgentOffers() throws {
    // As Claude Code 2.1 sends AskUserQuestion, and as StableBar's OpenCode plugin passes OpenCode's questions on.
    let json = #"""
        {"questions":[{"question":"Do you prefer red or blue?","header":"Color","multiSelect":false,
                       "options":[{"label":"Red","description":"Pick red"},{"label":"Blue"}]},
                      {"question":"Which sizes?","header":"Size","multiSelect":true,"options":[{"label":"S"},{"label":"M"}]}]}
        """#
    let call = try AgentToolCall(name: "AskUserQuestion", input: JSONDecoder().decode(ConfigurationValue.self, from: Data(json.utf8)))
    #expect(call.questions == [
        .init(question: "Do you prefer red or blue?", options: [.init(label: "Red", description: "Pick red"), .init(label: "Blue", description: nil)],
              multiSelect: false),
        .init(question: "Which sizes?", options: [.init(label: "S", description: nil), .init(label: "M", description: nil)], multiSelect: true),
    ])
    #expect(AgentToolCall(name: "Bash", input: call.input).questions == nil)
}

@Test func approvalsPreviewWhatTheToolChanges() {
    #expect(edit.preview(cwd: "/repo") == .change(file: "a.swift", lines: [
        .init(kind: .removed, text: "a"), .init(kind: .added, text: "b"), .init(kind: .added, text: "c"),
    ]))
    let write = AgentToolCall(name: "Write", input: .object(["file_path": .string("/elsewhere/b.txt"), "content": .string("hi")]))
    #expect(write.preview(cwd: "/repo") == .change(file: "/elsewhere/b.txt", lines: [.init(kind: .added, text: "hi")]))
    let patch = AgentToolCall(name: "apply_patch", input: .object(["command": .string("""
        *** Begin Patch
        *** Update File: /repo/Sources/a.swift
        @@
         let a = 1
        -let b = 2
        +let b = 3
        *** End Patch
        """)]))
    #expect(patch.preview(cwd: "/repo") == .change(file: "Sources/a.swift", lines: [
        .init(kind: .unchanged, text: "let a = 1"), .init(kind: .removed, text: "let b = 2"), .init(kind: .added, text: "let b = 3"),
    ]))
    let twoFiles = """
        *** Begin Patch
        *** Update File: /repo/a.swift
        +let a = 1
        *** Delete File: /repo/b.swift
        *** End Patch
        """
    #expect(AgentToolCall(name: "apply_patch", input: .object(["command": .string(twoFiles)])).preview(cwd: "/repo") == .command(twoFiles))
    let mcp = AgentToolCall(name: "mcp__github__create_issue", input: .object(["title": .string("Bug")]))
    #expect(mcp.title == "github: create_issue")
    #expect(mcp.preview(cwd: "/repo") == .input("{\n  \"title\" : \"Bug\"\n}"))
}

@Test func theHookAnswersInTheShapeBothAgentsRead() {
    #expect(AgentHook.output(["behavior": .string("allow")])
            == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
    #expect(AgentHook.output(["behavior": .string("deny"), "message": .string("Use pnpm")])
            == #"{"hookSpecificOutput":{"decision":{"behavior":"deny","message":"Use pnpm"},"hookEventName":"PermissionRequest"}}"#)
}

@Test func theHookNamesTheRepositoryAndBranchItWorksIn() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "agent-repo-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = root.appending(path: "StableBar")
    try FileManager.default.createDirectory(at: repository.appending(path: ".git"), withIntermediateDirectories: true)
    try "ref: refs/heads/main\n".write(to: repository.appending(path: ".git/HEAD"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: repository.appending(path: "Sources"), withIntermediateDirectories: true)
    #expect(AgentHook.repository(at: repository.appending(path: "Sources").path) == ("StableBar", "main"))
    // A worktree's .git names the folder git keeps it in.
    let worktree = root.appending(path: "StableBar-agents")
    let gitFolder = repository.appending(path: ".git/worktrees/agents")
    try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: gitFolder, withIntermediateDirectories: true)
    try "gitdir: \(gitFolder.path)\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)
    try "0123456789abcdef\n".write(to: gitFolder.appending(path: "HEAD"), atomically: true, encoding: .utf8)
    #expect(AgentHook.repository(at: worktree.path) == ("StableBar-agents", "0123456"))
    let plain = root.appending(path: "notes")
    try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
    #expect(AgentHook.repository(at: plain.path).branch == nil)
}

@Test func hookIsACommandForEachAgent() throws {
    guard case let .agentHook(url, agent) = try LaunchCommand(arguments: ["--config", "/tmp/c.json", "hook", "codex"]) else {
        Issue.record("Not a hook command")
        return
    }
    #expect(url.path == "/tmp/c.json")
    #expect(agent == .codex)
    #expect(throws: CommandFailure.self) { try LaunchCommand(arguments: ["hook", "aider"]) }
}

@Test func agentReportsAnyProgramsSession() throws {
    guard case let .agentReport(_, name, kind) = try LaunchCommand(arguments: ["agent", "deploy", "ask", "Push to production"]) else {
        Issue.record("Not an agent command")
        return
    }
    #expect(name == "deploy")
    #expect(kind == .permissionRequest(AgentToolCall(name: "Command", input: .object(["command": .string("Push to production")])), alwaysAllow: []))
    #expect(throws: CommandFailure.self) { try LaunchCommand(arguments: ["agent", "deploy", "ask"]) }
    #expect(throws: CommandFailure.self) { try LaunchCommand(arguments: ["agent", "deploy", "sleeping"]) }
}

// MARK: Installing

private let app = "/Applications/StableBar.app/Contents/MacOS/StableBar"

@Test func connectingAddsAHookForEachEventAndKeepsTheRest() throws {
    let installer = AgentHookInstaller(.claude, file: URL(filePath: "/Users/me/.claude/settings.json"), executable: app, configuration: nil)
    #expect(installer.command == "'/Applications/StableBar.app/Contents/MacOS/StableBar' hook claude")
    let existing = Data(#"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#.utf8)
    #expect(!installer.isInstalled(in: existing))
    let added = try installer.adding(to: existing)
    #expect(installer.isInstalled(in: added))
    let root = try #require(JSONSerialization.jsonObject(with: added) as? [String: Any])
    #expect(root["model"] as? String == "opus")
    let hooks = try #require(root["hooks"] as? [String: [[String: Any]]])
    #expect(Set(hooks.keys) == Set(AgentKind.claude.events))
    #expect(hooks["Stop"]?.count == 2)
    #expect((hooks["PermissionRequest"]?.first?["hooks"] as? [[String: Any]])?.first?["timeout"] as? Int == 7200)
    // Connecting again changes nothing.
    #expect(try installer.adding(to: added) == added)
    let removed = try #require(try installer.removing(from: added))
    #expect(try JSONSerialization.jsonObject(with: removed) as? NSDictionary
            == JSONSerialization.jsonObject(with: existing) as? NSDictionary)
}

@Test func connectingReplacesAnotherCopysHooks() throws {
    let file = URL(filePath: "/Users/me/.codex/hooks.json")
    let old = AgentHookInstaller(.codex, file: file, executable: "/Users/me/dist/StableBar.app/Contents/MacOS/StableBar",
                                 configuration: URL(filePath: "/Users/me/it's.json"))
    #expect(old.command == #"'/Users/me/dist/StableBar.app/Contents/MacOS/StableBar' --config '/Users/me/it'\''s.json' hook codex"#)
    let new = AgentHookInstaller(.codex, file: file, executable: app, configuration: nil)
    let own = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo StableBar hook codex"}]}]}}"#.utf8)
    let data = try new.adding(to: old.adding(to: own))
    #expect(new.isInstalled(in: data))
    #expect(!old.isInstalled(in: data))
    #expect(try new.holdsStableBarHooks(in: old.adding(to: own)))
    #expect(!new.holdsStableBarHooks(in: own))
    // A command of the user's own that only looks like StableBar's stays.
    #expect(try new.removing(from: data) == new.removing(from: own))
}

@Test func codexKeysStableBarsHooksByTheirPlaceInTheFile() {
    let ours = "'/Applications/StableBar.app/Contents/MacOS/StableBar' hook codex"
    let file = Data(#"""
        {"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"say ask"}]},{"hooks":[{"type":"command","command":"\#(ours)"}]}],
                  "UserPromptSubmit":[{"hooks":[{"type":"command","command":"say go"},{"type":"command","command":"\#(ours)"}]}]}}
        """#.utf8)
    #expect(Set(CodexHookTrust.places(of: ours, in: file)) == ["permission_request:1:0", "user_prompt_submit:0:1"])
}

@Test func cursorsHooksSitInTheEventsThemselves() throws {
    let installer = AgentHookInstaller(.cursor, file: URL(filePath: "/Users/me/.cursor/hooks.json"), executable: app, configuration: nil)
    let existing = Data(#"{"hooks":{"stop":[{"command":"./audit.sh"}]},"version":1}"#.utf8)
    let added = try installer.adding(to: existing)
    #expect(installer.isInstalled(in: added))
    let root = try #require(JSONSerialization.jsonObject(with: added) as? [String: Any])
    #expect((root["hooks"] as? [String: [[String: String]]])?["stop"] == [["command": "./audit.sh"], ["command": installer.command]])
    #expect(try JSONSerialization.jsonObject(with: #require(try installer.removing(from: added))) as? NSDictionary
            == JSONSerialization.jsonObject(with: existing) as? NSDictionary)
    // A new file gets the version Cursor reads.
    let new = try #require(JSONSerialization.jsonObject(with: installer.adding(to: nil)) as? [String: Any])
    #expect(new["version"] as? Int == 1)
}

@Test func copilotAndOpenCodeGetAFileOfStableBarsOwn() throws {
    let copilot = AgentHookInstaller(.copilot, file: URL(filePath: "/Users/me/.copilot/hooks/stablebar.json"), executable: app, configuration: nil)
    let file = try copilot.adding(to: nil)
    #expect(copilot.isInstalled(in: file))
    let root = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
    #expect(root["version"] as? Int == 1)
    #expect((root["hooks"] as? [String: Any])?.keys.sorted() == AgentKind.copilot.events.sorted())
    // Disconnecting removes the whole file.
    #expect(try copilot.removing(from: file) == nil)

    let plugins = URL(filePath: "/Users/me/.config/opencode/plugins/stablebar.js")
    let opencode = AgentHookInstaller(.opencode, file: plugins, executable: app, configuration: nil)
    let plugin = try opencode.adding(to: nil)
    #expect(opencode.isInstalled(in: plugin))
    #expect(String(decoding: plugin, as: UTF8.self).contains(#"const command = "'\#(app)' hook opencode";"#))
    // Another copy's plugin is replaced, as another copy's hooks are.
    let moved = AgentHookInstaller(.opencode, file: plugins, executable: "/Users/me/StableBar.app/Contents/MacOS/StableBar", configuration: nil)
    #expect(!moved.isInstalled(in: plugin))
}

@Test func claudeCodesHooksGoInEachOfItsConfigurationFolders() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "agent-home-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    for file in [".claude_personal/settings.json", ".claude-work/settings.json", ".claude-monitor/cache.json"] {
        try FileManager.default.createDirectory(at: home.appending(path: file).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: home.appending(path: file))
    }
    let files = AgentKind.claude.hookFiles(home: home)
    #expect(files.map { $0.deletingLastPathComponent().lastPathComponent } == [".claude", ".claude-work", ".claude_personal"])
    #expect(files.allSatisfy { $0.lastPathComponent == "settings.json" })
}

// MARK: The bar

@MainActor @Test func aHookWaitsOnTheBarUntilTheUserAnswers() throws {
    let sessions = AgentSessions()
    defer { sessions.configure(AgentsConfiguration(), active: false) }
    func request(_ kind: AgentHookEvent.Kind) -> AgentHookRequest {
        AgentHookRequest(agent: "Claude Code", event: AgentHookEvent(session: "claude:s1", cwd: "/repo", kind: kind),
                         hook: getpid(), parent: getpid(), project: "repo", branch: "main")
    }
    // Without an Agents widget, hooks get no answer to wait for.
    #expect(sessions.receive(request(.sessionStart)) == .object(["tracking": .bool(false)]))
    #expect(sessions.sessions.isEmpty)
    var configuration = AgentsConfiguration()
    configuration.sounds = false
    sessions.configure(configuration, active: true)
    // A session shows from its first prompt.
    _ = sessions.receive(request(.sessionStart))
    #expect(sessions.sessions.isEmpty)
    _ = sessions.receive(request(.prompt("Fix the clock\nand the date")))
    #expect(sessions.sessions.map(\.task) == ["Fix the clock"])
    #expect(sessions.sessions.first?.branch == "main")
    // A start that comes after the prompt, as OpenCode's can, or after Claude Code compacts, leaves the work going.
    _ = sessions.receive(request(.sessionStart))
    #expect(sessions.sessions.first?.machine.status == .working)
    // Another agent's message, as T3 Code passes it on, and a background task's notice leave the user's task.
    _ = sessions.receive(request(.prompt("<agent-message from=\"Explorer\">\nFound it in Clock.swift\n</agent-message>")))
    _ = sessions.receive(request(.prompt("<task-notification>\n<task-id>b1</task-id>\n</task-notification>")))
    _ = sessions.receive(request(.prompt("Delegated task node:delegated-task:1 (Count the code) [completed]:\n| File | Lines |")))
    #expect(sessions.sessions.map(\.task) == ["Fix the clock"])
    _ = sessions.receive(request(.stop(reply: "Fixed the **clock**.\n\nIt now shows `seconds`.")))
    #expect(sessions.sessions.map(\.reply) == ["Fixed the clock. It now shows seconds."])
    func approval(_ reply: ConfigurationValue) throws -> UUID {
        guard case let .object(fields) = reply, case let .string(text)? = fields["approval"] else { throw CommandFailure(message: "No approval in \(reply)") }
        return try #require(UUID(uuidString: text))
    }
    let id = try approval(sessions.receive(request(.permissionRequest(bash, alwaysAllow: []))))
    #expect(sessions.answer(id) == .object(["decision": .string("pending")]))
    sessions.decide(id, .deny("Use pnpm"))
    #expect(sessions.answer(id) == .object(["decision": .string("deny"), "message": .string("Use pnpm")]))
    // Once collected, the answer is gone, and the hook lets the terminal decide.
    #expect(sessions.answer(id) == .object(["decision": .string("release")]))
    // Rules the agent offers show as Claude Code writes them, for the user to allow always.
    let rule: ConfigurationValue = .object(["type": .string("addRules"), "behavior": .string("allow"),
                                            "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("npm test:*")])])])
    let always = try approval(sessions.receive(request(.permissionRequest(bash, alwaysAllow: [rule]))))
    #expect(sessions.sessions.first?.machine.approvals.map(\.rules) == [["Bash(npm test:*)"]])
    sessions.decide(always, .allowAlways)
    #expect(sessions.answer(always) == .object(["decision": .string("always")]))
    let question = try approval(sessions.receive(request(.permissionRequest(AgentToolCall(name: "AskUserQuestion", input: .object([:])),
                                                                            alwaysAllow: []))))
    sessions.decide(question, .answer(["Do you prefer red or blue?": "Blue"]))
    #expect(sessions.answer(question) == .object(["decision": .string("answer"),
                                                  "answers": .object(["Do you prefer red or blue?": .string("Blue")])]))
    // A dismissed session leaves the bar and hands its request back to the terminal, until its agent reports again.
    let waiting = try approval(sessions.receive(request(.permissionRequest(bash, alwaysAllow: []))))
    sessions.dismiss(sessions.sessions[0])
    #expect(sessions.sessions.isEmpty)
    #expect(sessions.answer(waiting) == .object(["decision": .string("release")]))
    _ = sessions.receive(request(.prompt("Go on")))
    #expect(sessions.sessions.map(\.task) == ["Go on"])
    _ = sessions.receive(request(.sessionEnd))
    #expect(sessions.sessions.isEmpty)
}

@MainActor @Test func aThreadT3CodeDelegatedCountsUnderTheThreadThatStartedItAndLeavesOnceItStops() {
    var parent = AgentSession(id: "claude:p", agent: "Claude Code", project: "StableBar", cwd: "/repo", since: .now)
    parent.thread = "t1"
    _ = parent.machine.handle(.prompted)
    var delegate = AgentSession(id: "codex:d", agent: "Codex", project: "StableBar", cwd: "/repo", since: .now)
    delegate.delegated = true
    delegate.parentThread = "t1"
    _ = delegate.machine.handle(.prompted)
    var configuration = AgentsConfiguration()
    configuration.sounds = false
    let sessions = AgentSessions(sample: [parent, delegate], configuration: configuration)
    sessions.configure(configuration, active: true)
    defer { sessions.configure(AgentsConfiguration(), active: false) }
    #expect(sessions.listed.map(\.id) == ["claude:p"])
    #expect(sessions.delegates(of: parent).map(\.id) == ["codex:d"])
    func request(_ kind: AgentHookEvent.Kind) -> AgentHookRequest {
        AgentHookRequest(agent: "Codex", event: AgentHookEvent(session: "codex:d", cwd: "/repo", kind: kind), hook: getpid(), parent: getpid())
    }
    // Its request makes the thread that started it wait for you.
    _ = sessions.receive(request(.permissionRequest(bash, alwaysAllow: [])))
    #expect(sessions.status(of: parent) == .waiting)
    #expect(sessions.parent(of: sessions.sessions[1])?.id == "claude:p")
    _ = sessions.receive(request(.stop(reply: "Done.")))
    #expect(sessions.sessions.map(\.id) == ["claude:p"])
    #expect(sessions.status(of: parent) == .working)
}

@MainActor @Test func aDelegatedSessionsRequestKeepsTheWidgetOnTheBarWithNoSessionListed() {
    var delegate = AgentSession(id: "codex:d", agent: "Codex", project: "StableBar", cwd: "/repo", since: .now)
    delegate.delegated = true
    _ = delegate.machine.handle(.prompted)
    var configuration = AgentsConfiguration()
    configuration.sounds = false
    let sessions = AgentSessions(sample: [delegate], configuration: configuration)
    sessions.configure(configuration, active: true)
    defer { sessions.configure(AgentsConfiguration(), active: false) }
    func request(_ kind: AgentHookEvent.Kind) -> AgentHookRequest {
        AgentHookRequest(agent: "Codex", event: AgentHookEvent(session: "codex:d", cwd: "/repo", kind: kind), hook: getpid(), parent: getpid())
    }
    #expect(!sessions.showsWidget)
    _ = sessions.receive(request(.permissionRequest(bash, alwaysAllow: [])))
    #expect(sessions.listed.isEmpty)
    #expect(sessions.showsWidget)
    _ = sessions.receive(request(.stop(reply: "Done.")))
    #expect(!sessions.showsWidget)
}

@Test func codexSaysWhichSessionsItStartedAsSubagents() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "codex-sessions-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func transcript(_ source: String) throws -> String {
        let file = folder.appending(path: "\(source).jsonl")
        // Codex's instructions make the first line longer than one read.
        let instructions = String(repeating: "Be brief. ", count: 10_000)
        try Data(("{\"type\":\"session_meta\",\"payload\":{\"thread_source\":\"\(source)\",\"base_instructions\":\"\(instructions)\"}}\n"
                  + "{\"type\":\"response_item\",\"payload\":{\"thread_source\":\"subagent\"}}\n").utf8).write(to: file)
        return file.path
    }
    #expect(try AgentHook.startedAsSubagent(transcript("subagent")))
    #expect(try !AgentHook.startedAsSubagent(transcript("user")))
    #expect(!AgentHook.startedAsSubagent(folder.appending(path: "missing.jsonl").path))
    // The reviewer Codex starts to answer a thread's requests names that thread.
    let reviewer = folder.appending(path: "reviewer.jsonl")
    try Data(#"{"type":"session_meta","payload":{"thread_source":"guardian_review","parent_thread_id":"01a27ef7"}}"#.utf8).write(to: reviewer)
    #expect(AgentHook.startedAsSubagent(reviewer.path))
}

@Test func codexSaysWhenItsReviewerAnswersASessionsRequests() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "codex-turns-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    func turns(_ reviewers: [String]) throws -> String {
        let lines = reviewers.map { #"{"type":"turn_context","payload":{"approvals_reviewer":"\#($0)"}}"# + "\n"
            + #"{"type":"response_item","payload":{"type":"message","content":"Checking."}}"# }
        try Data(("{\"type\":\"session_meta\",\"payload\":{}}\n" + lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        return file.path
    }
    // The latest turn's settings count, as the user can change them between turns.
    #expect(try AgentHook.reviewsItsOwnRequests(turns(["user", "auto_review"])))
    #expect(try !AgentHook.reviewsItsOwnRequests(turns(["auto_review", "user"])))
    #expect(try !AgentHook.reviewsItsOwnRequests(turns([])))
}

@Test func t3CodesDelegateTaskNamesTheThreadItStarted() {
    // As Claude Code passes an MCP tool's answer: its content, with the answer as a text of JSON.
    let answer = #"{"taskId":"node:1","childThreadId":"thread:delegated-task:7","status":"starting"}"#
    #expect(AgentHook.childThread(in: .array([.object(["type": .string("text"), "text": .string(answer)])])) == "thread:delegated-task:7")
    #expect(AgentHook.childThread(in: .object(["structuredContent": .object(["childThreadId": .string("t2")])])) == "t2")
    #expect(AgentHook.childThread(in: .string("Started.")) == nil)
}

@Test func antigravityHooksSitUnderNamedStablebarBlockAndTitleReadsFromList() throws {
    let file = URL(filePath: "/Users/me/.gemini/config/hooks.json")
    let installer = AgentHookInstaller(.antigravity, file: file, executable: app, configuration: nil)
    let existing = Data(#"{"lint":{"PostToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"./lint.sh"}]}]}}"#.utf8)
    let added = try installer.adding(to: existing)
    #expect(installer.isInstalled(in: added))
    #expect(installer.holdsStableBarHooks(in: added))
    let root = try #require(JSONSerialization.jsonObject(with: added) as? [String: Any])
    #expect(root["lint"] != nil)
    let block = try #require(root["stablebar"] as? [String: [[String: Any]]])
    #expect(Set(block.keys) == Set(AgentKind.antigravity.events))
    #expect(block["PreToolUse"]?.first?["matcher"] as? String == "ask_question")
    #expect(block["PostToolUse"]?.first?["matcher"] as? String == "*")
    #expect((block["PostToolUse"]?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String == installer.command)
    #expect(block["Stop"]?.first?["command"] as? String == installer.command)
    // Connecting again is idempotent, and removing preserves other named hooks.
    #expect(try installer.adding(to: added) == added)
    let removed = try #require(try installer.removing(from: added))
    #expect(try JSONSerialization.jsonObject(with: removed) as? NSDictionary
            == JSONSerialization.jsonObject(with: existing) as? NSDictionary)

    let agyList = """
        ID                                    SIZE     MODIFIED          STATUS  TITLE
        60d03aab-6e8f-4b4a-a6fb-a445a49de8fc  12.4 MB  2026-12-20 22:06  active  Configuring Agy With Zed And Stablebar
        """
    #expect(AgentSessions.antigravityTitle(for: "60d03aab-6e8f-4b4a-a6fb-a445a49de8fc", in: agyList)
            == "Configuring Agy With Zed And Stablebar")
}

@Test func anAgentsTabIsFoundByItsTerminal() {
    #expect(AgentTerminalTab.tmuxPane(on: "/dev/ttys004", in: "/dev/ttys003 %1\n/dev/ttys004 %7\n") == "%7")
    #expect(AgentTerminalTab.tmuxPane(on: "/dev/ttys040", in: "/dev/ttys004 %7\n") == nil)
    // As `wezterm cli list --format json` lists panes, shortened.
    let panes = Data(#"[{"window_id":0,"tab_id":0,"pane_id":0,"tty_name":"/dev/ttys001"},{"window_id":0,"tab_id":1,"pane_id":3,"tty_name":"/dev/ttys004"}]"#.utf8)
    #expect(AgentTerminalTab.weztermPane(on: "/dev/ttys004", in: panes) == 3)
}

@Test func theWindowAnAgentWasPromptedInIsItsAppsFocusedOne() {
    func window(_ id: Int, _ bundleID: String, focused: Bool = false) -> WorkspaceWindow {
        WorkspaceWindow(id: id, title: "", app: WorkspaceApp(workspace: "", name: "", bundleID: bundleID), isFocused: focused)
    }
    func workspace(_ name: String, focused: Bool, _ windows: [WorkspaceWindow]) -> Workspace {
        var workspace = Workspace(name: name, isFocused: focused, isVisible: focused, monitor: 1)
        workspace.windows = windows
        return workspace
    }
    let terminal = "com.mitchellh.ghostty"
    #expect(AgentSessions.promptWindow(of: terminal, in: [
        workspace("1", focused: false, [window(1, terminal)]), workspace("2", focused: true, [window(2, terminal, focused: true)]),
    ])?.id == 2)
    // Without a focused window, the app's only one in the focused workspace.
    #expect(AgentSessions.promptWindow(of: terminal, in: [
        workspace("1", focused: false, [window(1, terminal)]), workspace("2", focused: true, [window(2, terminal), window(3, "other")]),
    ])?.id == 2)
    #expect(AgentSessions.promptWindow(of: terminal, in: [
        workspace("1", focused: false, [window(1, terminal)]), workspace("2", focused: true, [window(2, terminal), window(3, terminal)]),
    ]) == nil)
}
