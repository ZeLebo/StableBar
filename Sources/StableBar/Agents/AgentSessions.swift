import AppKit
import Observation

/// One coding agent's session, as its hooks report it.
struct AgentSession: Identifiable, Equatable {
    let id: String
    /// The agent's name, such as Claude Code.
    let agent: String
    var project: String
    /// The title of the T3 Code thread it runs in, which it goes by in place of its project.
    var title: String?
    var branch: String?
    var cwd: String
    /// The first line of the prompt it works on.
    var task: String?
    /// The start of the agent's last message, once it finished.
    var reply: String?
    var machine = AgentSessionMachine()
    /// When it last changed status.
    var since: Date
    /// The app it runs in, such as a terminal or an editor.
    var host: AgentHost?
    /// The terminal the agent runs in, such as /dev/ttys003, to find its tab.
    var tty: String?
    /// The Rex pane ID (`REX_BLOCK`) and binary folder (`REX_BIN_DIR`) when the agent runs in Rex.
    var rexBlock: String?
    var rexBinDir: String?
    /// Opens its thread in the app it runs in, as T3 Code links to its threads.
    var link: URL?
    /// The T3 Code thread it runs in.
    var thread: String?
    /// Whether another agent's thread started it, as T3 Code delegates a thread and Codex starts a subagent. Its work
    /// and result are that thread's, so it has no row of its own and only its requests show.
    var delegated = false
    /// The T3 Code thread that delegated it, which T3 Code lists it under instead of in its sidebar.
    var parentThread: String?
    /// Whether T3 Code is still being asked about its thread, which keeps it off the bar until it's known whether
    /// another thread delegated it.
    var awaitsThread = false
    /// The T3 Code threads its thread delegated, in the order it started them.
    var subthreads: [AgentSubthread] = []

    var name: String { title ?? project }
    /// Its agent's own subagents and the T3 Code threads it delegated that still work.
    var subagents: Int { machine.subagents + subthreads.filter { $0.status == .working }.count }
}

/// A T3 Code thread that a session's thread delegated, as T3 Code lists it under that thread.
struct AgentSubthread: Identifiable, Equatable {
    let id: String
    var title = ""
    var status = AgentSessionMachine.Status.working
    var link: URL?
}

/// The app an agent runs in, and its window where the user last prompted the agent, when the workspace manager knows it.
struct AgentHost: Equatable {
    let pid: pid_t
    let bundleID: String
    /// Its name, such as Terminal or T3 Code.
    let name: String
    var windowID: Int?
}

/// The sessions of the coding agents whose hooks report to the bar, while an Agents widget is on it. It holds each
/// hook that waits for the user's answer to a permission request until the user answers, here or in the terminal.
@MainActor @Observable
final class AgentSessions {
    static var shared = AgentSessions()

    /// In the order they started.
    private(set) var sessions: [AgentSession] = [] {
        didSet { if Self.showsWidget(sessions) != Self.showsWidget(oldValue) { store?.barPresentation.updatePresentations() } }
    }
    @ObservationIgnored weak var store: BarStore?
    private(set) var configuration = AgentsConfiguration()
    /// Why the shortcut doesn't open the popup, when another app or macOS has it.
    private(set) var hotkeyConflict: String?
    @ObservationIgnored private var isActive = false
    /// Answers given and not yet collected by their hooks.
    @ObservationIgnored private var answers: [UUID: AgentDecision] = [:]
    /// The agents' processes, to forget a session whose agent quit without saying so.
    @ObservationIgnored private var agentWatches: [String: any DispatchSourceProcess] = [:]
    /// The hooks waiting for answers, to forget an approval whose hook the agent stopped waiting for.
    @ObservationIgnored private var hookWatches: [UUID: any DispatchSourceProcess] = [:]
    /// The checks for T3 Code sessions that stopped while T3 Code's run may go on.
    @ObservationIgnored private var runChecks: [String: Task<Void, Never>] = [:]
    /// The check that follows the delegated T3 Code threads still working.
    @ObservationIgnored private var subthreadCheck: Task<Void, Never>?
    /// The sessions whose delegated threads the popup lists.
    var expanded: Set<String> = []
    @ObservationIgnored private let hotKey = PaletteHotKeyRegistration(id: 3)

    init() {}

    /// The sessions as a scene draws them, with no hooks to answer.
    init(sample sessions: [AgentSession], configuration: AgentsConfiguration) {
        self.sessions = sessions
        self.configuration = configuration
    }

    /// `active` while an Agents widget is on the bar; without one, hooks get no answer and the agents ask as usual.
    func configure(_ configuration: AgentsConfiguration, active: Bool) {
        if self.configuration != configuration {
            let delayChanged = self.configuration.clearFinishedAfter != configuration.clearFinishedAfter
            self.configuration = configuration
            if delayChanged, let delay = configuration.clearFinishedAfter {
                for session in sessions where session.machine.status == .done { clear(session.id, finishedAt: session.since, after: delay) }
            }
        }
        isActive = active
        let shortcut = active ? configuration.hotkey : nil
        let registered = hotKey.register(shortcut) { [weak self] in self?.togglePopup() }
        let conflict = registered ? nil : shortcut.map { "“\($0.display)” is already in use by another app or macOS." }
        if hotkeyConflict != conflict { hotkeyConflict = conflict }
        if !active {
            for session in sessions { send(.ended, to: session.id) }
            for watch in agentWatches.values { watch.cancel() }
            agentWatches = [:]
            for check in runChecks.values { check.cancel() }
            runChecks = [:]
            subthreadCheck?.cancel()
            if !sessions.isEmpty { sessions = [] }
        }
    }

    /// The sessions the bar and the popup list: all but delegated ones, and those T3 Code hasn't yet said that of.
    var listed: [AgentSession] { Self.listed(sessions) }

    private static func listed(_ sessions: [AgentSession]) -> [AgentSession] {
        sessions.filter { !$0.awaitsThread && !$0.delegated }
    }

    /// Whether the widget is on the bar: while a session runs, or a delegated session's request waits.
    var showsWidget: Bool { Self.showsWidget(sessions) }

    private static func showsWidget(_ sessions: [AgentSession]) -> Bool {
        !listed(sessions).isEmpty || sessions.contains { !$0.machine.approvals.isEmpty }
    }

    /// The T3 Code threads that `session`'s thread delegated.
    func delegates(of session: AgentSession) -> [AgentSession] {
        guard let thread = session.thread else { return [] }
        return sessions.filter { $0.parentThread == thread }
    }

    /// The session whose T3 Code thread delegated `session`'s.
    func parent(of session: AgentSession) -> AgentSession? {
        guard let thread = session.parentThread else { return nil }
        return sessions.first { $0.thread == thread }
    }

    /// `session`'s status, or a delegated thread's when that one waits for you.
    func status(of session: AgentSession) -> AgentSessionMachine.Status {
        delegates(of: session).map(\.machine.status).reduce(session.machine.status, max)
    }

    // MARK: Hooks

    /// Takes a hook's event, and for a permission request, the approval the hook then waits on.
    func receive(_ request: AgentHookRequest) -> ConfigurationValue {
        guard isActive else { return .object(["tracking": .bool(false)]) }
        let event = request.event
        if event.kind == .sessionEnd {
            send(.ended, to: event.session)
            forget(event.session)
            return .object(["tracking": .bool(true)])
        }
        // An agent opened and left at its prompt has nothing to show until it's given something to do.
        if event.kind == .sessionStart || event.kind == .idle, !sessions.contains(where: { $0.id == event.session }) {
            return .object(["tracking": .bool(true)])
        }
        track(event, request)
        var reply: [String: ConfigurationValue] = ["tracking": .bool(true)]
        switch event.kind {
        case .sessionStart: noteWindow(of: event.session)
        case let .prompt(text):
            runChecks.removeValue(forKey: event.session)?.cancel()
            update(event.session) { session in
                // A message that opens with a tag, as T3 Code and Claude Code pass on another agent's or a background task's,
                // isn't the user's, nor is T3 Code's notice that a thread it delegated finished.
                if !text.hasPrefix("<"), !text.hasPrefix("Delegated task node:"), let task = Self.firstLine(text) { session.task = task }
                session.reply = nil
            }
            send(.prompted, to: event.session)
            noteWindow(of: event.session)
            refreshRexTitle(for: event.session)
        case let .permissionRequest(call, alwaysAllow):
            let approval = AgentApproval(id: UUID(), call: call, rules: alwaysAllow.flatMap(Self.rules), asked: .now)
            send(.asked(approval), to: event.session)
            watchHook(request.hook, approval: approval.id, session: event.session)
            reply["approval"] = .string(approval.id.uuidString)
        case let .toolFinished(call): send(.toolFinished(call), to: event.session)
        case .needsInput: send(.needsInput, to: event.session)
        case .idle: send(.idle, to: event.session)
        case let .stop(reply):
            update(event.session) { $0.reply = reply.map(Self.excerpt) }
            if let thread = sessions.first(where: { $0.id == event.session })?.thread {
                stopWhenT3RunEnds(event.session, thread: thread)
            } else {
                send(.stopped, to: event.session)
                if event.session.hasPrefix("codex:") { Task { await findT3Thread(ofCodex: event.session) } }
                refreshRexTitle(for: event.session)
            }
        case let .failure(message): send(.failed(message), to: event.session)
        case .subagentStart: send(.subagentStarted, to: event.session)
        case .subagentStop: send(.subagentStopped, to: event.session)
        case .sessionEnd: break
        }
        if let thread = request.delegatedThread {
            update(event.session) { $0.subthreads.append(AgentSubthread(id: thread)) }
            checkSubthreads()
        }
        return .object(reply)
    }

    /// What a waiting hook answers: `pending` while the user hasn't, `release` once the hook should let the terminal ask.
    func answer(_ id: UUID) -> ConfigurationValue {
        if let decision = answers.removeValue(forKey: id) {
            hookWatches.removeValue(forKey: id)?.cancel()
            return switch decision {
            case .allow: .object(["decision": .string("allow")])
            case .allowAlways: .object(["decision": .string("always")])
            case let .answer(answers): .object(["decision": .string("answer"), "answers": .object(answers.mapValues { .string($0) })])
            case let .deny(message): .object(["decision": .string("deny"), "message": .string(message)])
            case .release: .object(["decision": .string("release")])
            }
        }
        let waiting = sessions.contains { $0.machine.approvals.contains { $0.id == id } }
        return .object(["decision": .string(waiting ? "pending" : "release")])
    }

    // MARK: The user

    func decide(_ approval: UUID, _ decision: AgentDecision) {
        guard let session = sessions.first(where: { $0.machine.approvals.contains { $0.id == approval } }) else { return }
        send(.decided(approval, decision), to: session.id)
    }

    /// Takes `session` off the bar until its agent reports again, and leaves its requests to its terminal.
    func dismiss(_ session: AgentSession) {
        send(.ended, to: session.id)
        forget(session.id)
    }

    /// Closes the popup and brings the window the agent was last prompted in to the front, through the workspace manager,
    /// or else its app, then opens its thread or selects the tab or pane it runs in.
    func jump(to session: AgentSession) {
        store?.popup.close()
        if let link = session.link { NSWorkspace.shared.open(link) }
        if let rexBlock = session.rexBlock {
            Task { await AgentTerminalTab.selectRexBlock(rexBlock, binDir: session.rexBinDir) }
        } else if let tty = session.tty {
            Task { await AgentTerminalTab.select(tty, host: session.host) }
        }
        guard let host = session.host else { return }
        let pid = host.pid
        let activate: @MainActor @Sendable () -> Void = { _ = NSRunningApplication(processIdentifier: pid)?.activate() }
        if let store, let id = host.windowID,
           let window = store.workspaceStore.workspaces.lazy.flatMap(\.windows).first(where: { $0.id == id }),
           store.workspaceStore.focus(window, otherwise: activate) != nil || store.workspaceStore.source == .spaces { return }
        activate()
    }

    /// Closes the popup and opens `subthread` in T3 Code.
    func open(_ subthread: AgentSubthread) {
        store?.popup.close()
        if let link = subthread.link { NSWorkspace.shared.open(link) }
    }

    func toggleSubthreads(of session: AgentSession) {
        if expanded.remove(session.id) == nil { expanded.insert(session.id) }
    }

    /// The most pressing status of the sessions last prompted in these windows, for their workspace's cell.
    func status(inWindows ids: [Int]) -> AgentSessionMachine.Status? {
        sessions.filter { $0.host?.windowID.map(ids.contains) == true }.map(\.machine.status).max()
    }

    /// Opens the Agents widget's popup on the active display, or closes it.
    private func togglePopup() {
        guard let store, let widget = store.configuration?.widgets.first(where: { $0.enabled && $0.content == .agents }) else { return }
        _ = try? store.handle(RuntimeRequest(action: .popup, id: widget.id))
    }

    /// Opens the Agents widget's popup on the active display, unless it's open, and leaves typing with the app in front.
    private func openPopup() {
        guard let store, let widget = store.configuration?.widgets.first(where: { $0.enabled && $0.content == .agents }),
              store.widgetScripts.popupWidgetID != widget.id else { return }
        try? store.openPopup(widget.id, leavesKeyboard: true)
    }

    // MARK: Sessions

    /// Adds the session `event` comes from, the first time, with the app its agent runs in; then keeps where it works
    /// up to date.
    private func track(_ event: AgentHookEvent, _ request: AgentHookRequest) {
        // T3 Code runs a thread outside its projects in a scratch folder of its own, and lists it under No project.
        let project = request.project ?? (event.cwd.hasPrefix(Self.t3Scratch) ? "No project" : URL(filePath: event.cwd).lastPathComponent)
        if sessions.contains(where: { $0.id == event.session }) {
            // Codex sends a tool's events from the folder the tool runs in, which can be a scratch folder.
            switch event.kind {
            case .permissionRequest, .toolFinished: return
            default: break
            }
            update(event.session) {
                $0.cwd = event.cwd
                $0.project = project
                $0.branch = request.branch
                if let rexBlock = request.rexBlock, !rexBlock.isEmpty { $0.rexBlock = rexBlock }
                if let rexBinDir = request.rexBinDir, !rexBinDir.isEmpty { $0.rexBinDir = rexBinDir }
            }
            return
        }
        let processes = Self.ancestors(of: request.parent)
        let agent = processes.first { !Self.shells.contains($0.name) }
        var session = AgentSession(id: event.session, agent: request.agent, project: project, branch: request.branch, cwd: event.cwd, since: .now)
        session.thread = request.t3Thread
        session.awaitsThread = request.t3Thread != nil
        session.delegated = request.delegated ?? false
        if let rexBlock = request.rexBlock, !rexBlock.isEmpty { session.rexBlock = rexBlock }
        if let rexBinDir = request.rexBinDir, !rexBinDir.isEmpty { session.rexBinDir = rexBinDir }
        if let app = Self.app(among: processes) {
            session.host = AgentHost(pid: app.processIdentifier, bundleID: app.bundleIdentifier!, name: app.localizedName ?? app.bundleIdentifier!)
        } else if session.rexBlock != nil,
                  let rex = NSRunningApplication.runningApplications(withBundleIdentifier: "com.superlogical.rex").first {
            // Rex terminal panes descend from the headless Rex Server daemon under launchd, not Rex.app.
            session.host = AgentHost(pid: rex.processIdentifier, bundleID: "com.superlogical.rex", name: rex.localizedName ?? "Rex")
        }
        session.tty = agent.flatMap { KernelProcess(pid: $0.pid)?.tty }
        sessions.append(session)
        if let agent { watchAgent(agent.pid, session: event.session) }
        if let thread = request.t3Thread {
            Task { _ = await fetchThread(of: event.session, thread: thread) }
        } else if event.session.hasPrefix("codex:") {
            Task { await findT3Thread(ofCodex: event.session) }
        }
        refreshRexTitle(for: event.session)
    }

    /// Names a session running in Rex after its custom Rex tab label so multiple sessions in the same folder stay distinct.
    private func refreshRexTitle(for id: String) {
        guard let session = sessions.first(where: { $0.id == id }), session.thread == nil,
              let rexBlock = session.rexBlock else { return }
        let rexBinDir = session.rexBinDir
        Task { [weak self] in
            // Keep the previous title on a transient lookup failure; only an explicit `.unnamed` clears it.
            guard let result = await AgentTerminalTab.rexWindowLabel(for: rexBlock, binDir: rexBinDir),
                  let self else { return }
            self.update(id) { session in
                guard session.thread == nil else { return }
                session.title = switch result {
                case let .named(label): label
                case .unnamed: nil
                }
            }
        }
    }

    /// Finds the T3 Code thread a Codex session runs in, then names the session after it. T3 Code runs one Codex for all
    /// its threads and gives a thread's `T3CODE_THREAD_ID` to the commands Codex runs, not to Codex's hooks, so this reads
    /// it from T3 Code's log of the thread that started or resumed the session's Codex thread. A new thread's log can
    /// trail its first events, so a session without a thread looks again each time it stops.
    private func findT3Thread(ofCodex id: String) async {
        let codexThread = id.dropFirst("codex:".count)
        guard let files = try? await runCommand("/usr/bin/grep", arguments: ["-rlF", #""thread":{"id":"\#(codexThread)""#, Self.t3Logs]),
              let file = String(decoding: files, as: UTF8.self).split(separator: "\n").first,
              let match = try? await runCommand("/usr/bin/grep", arguments: ["-m1", "-oE", #"T3CODE_THREAD_ID":"[^"]+"#, String(file)]) else { return }
        let thread = String(String(decoding: match, as: UTF8.self).trimmingCharacters(in: .newlines).dropFirst(#"T3CODE_THREAD_ID":""#.count))
        update(id) { $0.thread = thread }
        _ = await fetchThread(of: id, thread: thread)
    }

    /// Names a session after its T3 Code thread, as T3 Code's `t3` command titles it, links to the thread, and notes the
    /// thread that delegated it. T3 Code titles a new thread after its first prompt, so the title is asked for again each
    /// time the session stops.
    private func fetchThread(of id: String, thread: String) async -> T3ThreadReply.Thread? {
        let data = try? await runCommand(Self.t3, arguments: ["thread", "show", thread, "--json", "--messages", "0"])
        let reply = data.flatMap { try? JSONDecoder().decode(T3ThreadReply.self, from: $0) }
        update(id) {
            $0.awaitsThread = false
            guard let thread = reply?.thread else { return }
            $0.title = thread.title
            $0.link = thread.appLink
            if thread.relationshipToParent == "subagent" {
                $0.delegated = true
                $0.parentThread = thread.parentThreadId
            }
        }
        return reply?.thread
    }

    /// Marks a T3 Code session done once T3 Code ends its run, checking less often as it goes on up to every 15 seconds.
    /// A turn that waits on background work or on another thread stops while its run goes on, and T3 Code resumes it by
    /// itself, so a run still going keeps it working. After three checks in a row fail, it's done, as without T3 Code.
    private func stopWhenT3RunEnds(_ id: String, thread: String) {
        runChecks[id]?.cancel()
        runChecks[id] = Task { [weak self] in
            var delay = 1
            var failures = 0
            while true {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self else { return }
                let reply = await fetchThread(of: id, thread: thread)
                if Task.isCancelled { return }
                let running = reply.map { Self.runGoesOn.contains($0.status) }
                failures = running == nil ? failures + 1 : 0
                if running == true || running == nil && failures < 3 {
                    delay = min(delay * 2, 15)
                } else {
                    runChecks[id] = nil
                    send(.stopped, to: id)
                    return
                }
            }
        }
    }

    /// Follows the delegated T3 Code threads that still work, every 3 seconds, until each ends. One whose thread T3 Code
    /// can't show three times in a row counts as done.
    private func checkSubthreads() {
        subthreadCheck?.cancel()
        subthreadCheck = Task { [weak self] in
            var failures: [String: Int] = [:]
            while true {
                guard let self else { return }
                let working = sessions.flatMap { session in session.subthreads.filter { $0.status == .working }.map { (session: session.id, thread: $0.id) } }
                if working.isEmpty { return }
                for item in working {
                    let data = try? await runCommand(Self.t3, arguments: ["thread", "show", item.thread, "--json", "--messages", "0"])
                    if Task.isCancelled { return }
                    let thread = data.flatMap { try? JSONDecoder().decode(T3ThreadReply.self, from: $0) }?.thread
                    failures[item.thread] = thread == nil ? failures[item.thread, default: 0] + 1 : 0
                    update(item.session) { session in
                        guard let index = session.subthreads.firstIndex(where: { $0.id == item.thread }) else { return }
                        if let thread {
                            session.subthreads[index].title = thread.title
                            session.subthreads[index].link = thread.appLink
                            session.subthreads[index].status = switch thread.status {
                            case let status where Self.runGoesOn.contains(status): .working
                            case "failed": .failed
                            default: .done
                            }
                        } else if failures[item.thread] == 3 {
                            session.subthreads[index].status = .done
                        }
                    }
                }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private struct T3ThreadReply: Decodable {
        struct Thread: Decodable {
            let title: String
            /// idle, or the status of its run, such as running or completed.
            let status: String
            /// The thread on T3 Code's website, such as https://app.t3.codes/threads/ENVIRONMENT/THREAD, whose path the
            /// desktop app opens as t3code://threads/ENVIRONMENT/THREAD.
            let link: URL
            let parentThreadId: String?
            /// subagent for a thread another thread delegated.
            let relationshipToParent: String?

            var appLink: URL? { URL(string: "t3code:/" + link.path(percentEncoded: true)) }
        }
        let thread: Thread
    }

    /// The statuses of a T3 Code run that hasn't ended.
    private static let runGoesOn: Set = ["preparing", "queued", "starting", "running", "waiting"]

    private static let t3 = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/bin/t3").path
    private static let t3Scratch = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/scratch/").path
    /// T3 Code's logs of each thread's provider events.
    private static let t3Logs = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/userdata/logs/provider").path

    private func forget(_ id: String) {
        agentWatches.removeValue(forKey: id)?.cancel()
        runChecks.removeValue(forKey: id)?.cancel()
        sessions.removeAll { $0.id == id }
    }

    private func update(_ id: String, _ change: (inout AgentSession) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        var session = sessions[index]
        change(&session)
        if session != sessions[index] { sessions[index] = session }
    }

    private func send(_ event: AgentSessionMachine.Event, to id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        var session = sessions[index]
        let status = session.machine.status
        let effects = session.machine.handle(event)
        if session.machine.status != status { session.since = .now }
        if session.machine.status != status, session.machine.status == .done, let delay = configuration.clearFinishedAfter {
            clear(id, finishedAt: session.since, after: delay)
        }
        if session != sessions[index] { sessions[index] = session }
        for effect in effects {
            switch effect {
            case let .answer(approval, decision):
                // A hook that's gone has nothing to collect.
                if hookWatches[approval] != nil { answers[approval] = decision }
            case let .cue(cue):
                guard !session.delegated || cue == .attention else { continue }
                if configuration.sounds { ControlSounds.shared.play(cue.sound) }
                if configuration.openPopup { openPopup() }
            }
        }
        if session.delegated, [.done, .failed].contains(session.machine.status) { forget(id) }
    }

    /// Dismisses a session that stays finished for `delay` seconds.
    private func clear(_ id: String, finishedAt: Date, after delay: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay - Date.now.timeIntervalSince(finishedAt)))
            guard let self, let session = sessions.first(where: { $0.id == id }), session.machine.status == .done,
                  session.since == finishedAt, configuration.clearFinishedAfter == delay else { return }
            dismiss(session)
        }
    }

    /// Notes the window the user prompts the agent from: the focused one of its app, as the workspace manager sees it,
    /// while that app is in front.
    private func noteWindow(of id: String) {
        guard let store, let host = sessions.first(where: { $0.id == id })?.host,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == host.pid,
              let window = Self.promptWindow(of: host.bundleID, in: store.workspaceStore.workspaces) else { return }
        update(id) { $0.host?.windowID = window.id }
    }

    /// The window of the app with `bundleID` that has the focus: the focused window, else the app's only window in the
    /// focused workspace, else its only window.
    nonisolated static func promptWindow(of bundleID: String, in workspaces: [Workspace]) -> WorkspaceWindow? {
        let windows = workspaces.flatMap(\.windows).filter { $0.app.bundleID == bundleID }
        if let focused = windows.first(where: \.isFocused) { return focused }
        let inFocus = workspaces.first(where: \.isFocused)?.windows.filter { $0.app.bundleID == bundleID } ?? []
        if inFocus.count == 1 { return inFocus[0] }
        return windows.count == 1 ? windows[0] : nil
    }

    nonisolated static func firstLine(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? ""
        return line.isEmpty ? nil : line
    }

    /// The start of an agent's message on one line, as much as two lines of the popup show, without its Markdown.
    nonisolated static func excerpt(_ message: String) -> String {
        let text = (try? AttributedString(markdown: message, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? message
        return String(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(300))
    }

    /// A suggestion's rules as Claude Code writes them in its settings, such as `Bash(npm test:*)`.
    private static func rules(_ suggestion: ConfigurationValue) -> [String] {
        guard case let .object(fields) = suggestion, case let .array(rules)? = fields["rules"] else { return [] }
        return rules.compactMap { rule in
            guard case let .object(rule) = rule, case let .string(tool)? = rule["toolName"] else { return nil }
            if case let .string(content)? = rule["ruleContent"] { return "\(tool)(\(content))" }
            return tool
        }
    }

    // MARK: Processes

    /// Shells an agent may start its hooks with, between the hook and the agent.
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env"]

    /// `pid` and the processes it descends from, nearest first, up to launchd.
    static func ancestors(of pid: pid_t) -> [(pid: pid_t, name: String)] {
        var chain: [(pid: pid_t, name: String)] = []
        var pid = pid
        while pid > 1, let process = KernelProcess(pid: pid) {
            chain.append((pid, process.name))
            pid = process.parent
        }
        return chain
    }

    /// The regular app among `processes`, nearest first, such as the terminal an agent runs in.
    static func app(among processes: [(pid: pid_t, name: String)]) -> NSRunningApplication? {
        processes.lazy.compactMap { NSRunningApplication(processIdentifier: $0.pid) }
            .first { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
    }

    private func watchAgent(_ pid: pid_t, session: String) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.send(.ended, to: session)
                self?.forget(session)
            }
        }
        agentWatches[session] = source
        source.resume()
    }

    private func watchHook(_ pid: pid_t, approval: UUID, session: String) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hookWatches.removeValue(forKey: approval)?.cancel()
                self.answers[approval] = nil
                self.send(.hookEnded(approval), to: session)
            }
        }
        hookWatches[approval] = source
        source.resume()
    }
}

extension AgentCue {
    var sound: ControlSounds.Kind {
        switch self {
        case .attention: .attention
        case .done: .success
        case .failure: .failure
        }
    }
}
