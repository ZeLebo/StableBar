import SwiftUI

/// Labs › Coding agents, and the Agents widget's settings: connects the coding agents on this Mac to the widget through
/// their hooks, the shortcut that opens its popup, its sounds, whether its popup opens by itself, and how it lists
/// sessions.
struct AgentsSettings: View {
    let editor: ConfigurationEditor
    private var store: BarStore { editor.store }
    /// The agents found on this Mac, one for each file it reads hooks from, and whether StableBar's are in it.
    @State private var installers: [(installer: AgentHookInstaller, installed: Bool)] = []
    @State private var connecting: AgentHookInstaller?
    @State private var trusting = false
    @State private var error: String?

    /// Shortcuts the popup can take, as the configuration writes them.
    private static let shortcuts = ["ctrl+shift+a", "opt+cmd+a", "ctrl+opt+cmd+a"]
    /// Delays Clear Finished offers, in seconds.
    private static let clearDelays: [Double] = [300, 900, 3600]
    private static let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        let fields = StyleFields(store: store, path: "agents",
                                 values: (try? store.effectiveDocument["agents"]?.decoded([String: ConfigurationValue].self)) ?? [:],
                                 set: { editor.change(ConfigurationEdit(action: .agents, properties: $0)) },
                                 unset: { editor.change(ConfigurationEdit(action: .unset, properties: ["agents": .object($0)])) })
        VStack(spacing: 0) {
            if store.configuration?.widgets.contains(where: { $0.content == .agents }) != true {
                SettingRow(title: "Agents widget", hint: "Shows each session on the bar, with the permission requests to approve.") {
                    Button("Add to Bar") {
                        editor.change(ConfigurationEdit(action: .add, properties: ["id": .string("agents"), "type": .string("agents"),
                                                                                   "position": .string("right")]))
                    }
                }
            }
            ForEach(installers, id: \.installer.file) { item in
                SettingRow(title: title(item.installer), hint: hint(item.installer, installed: item.installed)) {
                    if trusting, item.installer.agent == .codex { ProgressView().controlSize(.small) }
                    if item.installed {
                        Button("Disconnect") { change(item.installer, connecting: false) }
                            .disabled(trusting && item.installer.agent == .codex)
                    } else {
                        Button("Connect…") { connecting = item.installer }
                    }
                }
            }
            if installers.isEmpty {
                Text("No coding agent StableBar connects to is on this Mac. Programs can still report to the bar with StableBar agent.")
                    .font(.system(size: 12)).opacity(0.6).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
            shortcutRow(fields)
            fields.toggle("Sounds", "sounds", default: true, hint: "Plays a sound when a session needs you, finishes or fails.")
            fields.toggle("Open popup", "openPopup", default: false,
                          hint: "Opens the popup when a session needs you, finishes or fails. Typing stays with the app you’re in.")
            fields.toggle("Group by project", "groupByProject", default: false, hint: "Lists the popup’s sessions under their project.")
            fields.toggle("Show source", "showSource", default: false,
                          hint: "Shows each session’s agent, such as Claude Code, and the icon of the app it runs in.")
            clearRow(fields)
        }
        .onAppear(perform: refresh)
        .sheet(item: $connecting) { installer in
            AgentConnectSheet(installer: installer, current: try? Data(contentsOf: installer.file), path: path(installer)) {
                connecting = nil
                change(installer, connecting: true)
            } cancel: {
                connecting = nil
            }
        }
    }

    private func shortcutRow(_ fields: StyleFields) -> some View {
        let current = fields.values["hotkey"].flatMap { try? $0.decoded(String.self) }
        let choices = Self.shortcuts + (current.map { Self.shortcuts.contains($0) ? [] : [$0] } ?? [])
        let hint = "Opens the Agents widget’s popup in any app, where ⌘↩ approves the oldest request and ⌘⌫ starts to deny it."
        return SettingRow(title: "Shortcut", hint: AgentSessions.shared.hotkeyConflict ?? hint) {
            Picker("Shortcut", selection: Binding(get: { current ?? "" }, set: { choice in
                fields.set(["hotkey": choice.isEmpty ? .null : .string(choice)])
            })) {
                Text("Off").tag("")
                Divider()
                ForEach(choices, id: \.self) { Text(HotKeyShortcut($0)?.display ?? $0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 140)
        }
    }

    private func clearRow(_ fields: StyleFields) -> some View {
        let current = fields.values["clearFinishedAfter"].flatMap { try? $0.decoded(Double.self) }
        return SettingRow(title: "Clear finished", hint: "Removes a finished session from the bar once it has waited this long.") {
            Picker("Clear finished", selection: Binding(get: { current ?? 0 }, set: { seconds in
                fields.set(["clearFinishedAfter": seconds == 0 ? .null : .number(seconds)])
            })) {
                Text("Never").tag(0.0)
                Divider()
                ForEach(Self.clearDelays + (current.map { Self.clearDelays.contains($0) ? [] : [$0] } ?? []), id: \.self) { seconds in
                    Text(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))).tag(seconds)
                }
            }
            .labelsHidden()
            .frame(width: 140)
        }
    }

    /// The agent's name, with its folder for an agent with several, such as a second Claude Code account.
    private func title(_ installer: AgentHookInstaller) -> String {
        guard installers.filter({ $0.installer.agent == installer.agent }).count > 1 else { return installer.agent.name }
        return "\(installer.agent.name) (\(path(installer.file.deletingLastPathComponent())))"
    }

    private func hint(_ installer: AgentHookInstaller, installed: Bool) -> String {
        let agent = installer.agent
        if installed {
            return switch agent {
            case .opencode: "StableBar’s plugin, \(path(installer)), reports to the bar from OpenCode’s next start."
            default: "Its hooks in \(path(installer)) report to the bar."
            }
        }
        let what = agent.asksOnTheBar ? "its sessions to the bar, and ask you there before it runs a tool" : "its sessions to the bar"
        return agent == .opencode ? "Adds a plugin to OpenCode that reports \(what)." : "Adds hooks to \(path(installer)) that report \(what)."
    }

    /// Trusts StableBar's hooks in Codex, which runs a hook only once it's trusted.
    private func trust(_ installer: AgentHookInstaller) {
        trusting = true
        Task {
            do {
                try await CodexHookTrust.trust(installer)
            } catch {
                self.error = "Codex runs StableBar’s hooks only once it trusts them, and trusting them failed: \(errorMessage(error)). " +
                    "Type /hooks in Codex to trust them."
            }
            trusting = false
        }
    }

    private func path(_ installer: AgentHookInstaller) -> String { path(installer.file) }

    private func path(_ url: URL) -> String { url.path.replacingOccurrences(of: Self.home.path, with: "~") }

    private func refresh() {
        let url = store.configurationStore.sharedConfigurationURL
        let isDefault = url.standardizedFileURL == LaunchCommand.configurationURL.standardizedFileURL
        installers = AgentKind.allCases.filter { FileManager.default.fileExists(atPath: $0.folder(home: Self.home).path) }.flatMap { agent in
            agent.hookFiles(home: Self.home).map { file in
                let installer = AgentHookInstaller(agent, file: file, executable: Bundle.main.executablePath!, configuration: isDefault ? nil : url)
                return (installer, installer.isInstalled(in: try? Data(contentsOf: file)))
            }
        }
    }

    private func change(_ installer: AgentHookInstaller, connecting: Bool) {
        do {
            let current = FileManager.default.fileExists(atPath: installer.file.path) ? try Data(contentsOf: installer.file) : nil
            if connecting {
                try installer.write(try installer.adding(to: current), replacing: current)
                if installer.agent == .codex { trust(installer) }
            } else if let current {
                try installer.write(try installer.removing(from: current), replacing: current)
            }
            error = nil
        } catch {
            self.error = "Couldn’t change \(installer.file.path): \(errorMessage(error))"
        }
        refresh()
    }
}

extension AgentHookInstaller: Identifiable {
    var id: URL { file }
}

/// What connecting an agent writes, to read before it does.
private struct AgentConnectSheet: View {
    let installer: AgentHookInstaller
    let current: Data?
    /// The file, as the user reads it.
    let path: String
    let connect: () -> Void
    let cancel: () -> Void

    var body: some View {
        let result = (try? installer.adding(to: current)).map { String(decoding: $0, as: UTF8.self) }
        let agent = installer.agent
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect \(agent.name)").font(.headline)
            Text(explanation)
                .fixedSize(horizontal: false, vertical: true)
            Text(note)
                .font(.system(size: 12)).opacity(0.7)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(result ?? "\(installer.file.lastPathComponent) isn’t JSON StableBar can read, so it can’t add its hooks.")
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 220)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Connect", action: connect).keyboardShortcut(.defaultAction).disabled(result == nil)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var explanation: String {
        let agent = installer.agent
        let asks = agent.asksOnTheBar
            ? ", and for a permission request waits for your answer on the bar while \(agent.name) also asks in its own window"
            : ". \(agent.name) asks for its permissions in its own window, as it always does"
        if case .plugin = agent.layout {
            return "StableBar adds a plugin to OpenCode, \(path). It tells the bar what each session does\(asks)."
        }
        return "StableBar adds a hook for each of \(agent.name)’s \(agent.events.joined(separator: ", ")) events to \(path). Each runs StableBar, " +
            "which tells the bar what the session does\(asks)."
    }

    private var note: String {
        var notes: [String] = []
        switch installer.agent.layout {
        case .grouped, .flat, .named:
            notes.append("The file keeps its other settings, with its keys in alphabetical order.")
            if current != nil { notes.append("Its current contents are saved beside it, in \(installer.file.lastPathComponent).stablebar-backup.") }
        case .ownFile, .plugin:
            notes.append("The file is StableBar’s own, and Disconnect removes it.")
        }
        switch installer.agent {
        case .codex: notes.append("Codex runs a hook only once it’s trusted, so StableBar then trusts its own in config.toml beside it, as /hooks in Codex does.")
        case .opencode: notes.append("OpenCode loads it when it next starts.")
        default: break
        }
        return notes.joined(separator: " ")
    }
}
