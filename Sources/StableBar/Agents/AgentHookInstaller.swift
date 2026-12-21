import Foundation

/// StableBar's hooks in one of a coding agent's files, each running this app's `hook` command for one of the agent's
/// events, or StableBar's OpenCode plugin.
struct AgentHookInstaller: Hashable {
    let agent: AgentKind
    let file: URL
    /// What each hook runs: this app's `hook` command.
    let command: String

    init(_ agent: AgentKind, file: URL, executable: String, configuration: URL?) {
        self.agent = agent
        self.file = file
        let target = configuration.map { " --config \(Self.quoted($0.path))" } ?? ""
        command = "\(Self.quoted(executable))\(target) hook \(agent.rawValue)"
    }

    /// Whether `data`, the file's contents, runs this app's hook command for every event, or is this app's plugin.
    func isInstalled(in data: Data?) -> Bool {
        guard let data else { return false }
        if case .plugin = agent.layout { return data == Data(AgentOpenCodePlugin.source(command: command).utf8) }
        if case let .named(key, _) = agent.layout {
            guard let block = (try? Self.object(data))?[key] as? [String: Any] else { return false }
            return agent.events.allSatisfy { event in
                (block[event] as? [[String: Any]])?.contains { entry in
                    entry["command"] as? String == command || (entry["hooks"] as? [[String: Any]])?.contains { $0["command"] as? String == command } == true
                } == true
            }
        }
        guard let hooks = (try? Self.object(data))?["hooks"] as? [String: Any] else { return false }
        return agent.events.allSatisfy { event in
            (hooks[event] as? [[String: Any]])?.contains { entry in
                entry["command"] as? String == command || (entry["hooks"] as? [[String: Any]])?.contains { $0["command"] as? String == command } == true
            } == true
        }
    }

    /// Whether `data`, the file's contents, runs a hook from any copy of StableBar, or is StableBar's own file.
    func holdsStableBarHooks(in data: Data) -> Bool {
        switch agent.layout {
        case .plugin, .ownFile: return true
        case let .named(key, _):
            let block = (try? Self.object(data))?[key] as? [String: Any] ?? [:]
            let items = block.values.compactMap { $0 as? [[String: Any]] }.joined()
            return items.flatMap { [$0] + ($0["hooks"] as? [[String: Any]] ?? []) }.contains { isOurs($0["command"] as? String) }
        case .grouped, .flat:
            let hooks = (try? Self.object(data))?["hooks"] as? [String: Any] ?? [:]
            let items = hooks.values.compactMap { $0 as? [[String: Any]] }.joined()
            return items.flatMap { [$0] + ($0["hooks"] as? [[String: Any]] ?? []) }.contains { isOurs($0["command"] as? String) }
        }
    }

    /// The file with this app's hooks, in place of StableBar's own, such as another copy's.
    func adding(to data: Data?) throws -> Data {
        let hook: [String: Any] = ["type": "command", "command": command]
        switch agent.layout {
        case .plugin:
            return Data(AgentOpenCodePlugin.source(command: command).utf8)
        case let .ownFile(version):
            return try Self.data(["version": version, "hooks": Dictionary(uniqueKeysWithValues: agent.events.map { ($0, [hook]) })])
        case let .named(key, matchers):
            var root = try Self.object(data)
            var block = removingOurs(from: root[key] as? [String: Any] ?? [:])
            for event in agent.events {
                let entry: [String: Any] = if let matcher = matchers[event] {
                    ["matcher": matcher, "hooks": [hook]]
                } else {
                    hook
                }
                block[event] = (block[event] as? [[String: Any]] ?? []) + [entry]
            }
            root[key] = block
            return try Self.data(root)
        case .grouped, .flat:
            var root = try Self.object(data)
            var hooks = removingOurs(from: root["hooks"] as? [String: Any] ?? [:])
            for event in agent.events {
                // A permission request waits for the user, longer than the minutes Claude Code and Codex give a hook.
                let handler = event == "PermissionRequest" ? hook.merging(["timeout": 7200]) { $1 } : hook
                let entry: [String: Any] = if case .grouped = agent.layout { ["hooks": [handler]] } else { ["command": command] }
                hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [entry]
            }
            root["hooks"] = hooks
            if case let .flat(version?) = agent.layout, root["version"] == nil { root["version"] = version }
            return try Self.data(root)
        }
    }

    /// The file without StableBar's hooks, from any copy of it, or nil when the file is StableBar's own.
    func removing(from data: Data) throws -> Data? {
        switch agent.layout {
        case .plugin, .ownFile: return nil
        case let .named(key, _):
            var root = try Self.object(data)
            let block = removingOurs(from: root[key] as? [String: Any] ?? [:])
            root[key] = block.isEmpty ? nil : block
            return try Self.data(root)
        case .grouped, .flat:
            var root = try Self.object(data)
            let hooks = removingOurs(from: root["hooks"] as? [String: Any] ?? [:])
            root["hooks"] = hooks.isEmpty ? nil : hooks
            return try Self.data(root)
        }
    }

    /// Writes `data` over the file, or removes the file for nil. A file the agent shares with other settings is kept
    /// beside it first, as `settings.json.stablebar-backup`.
    func write(_ data: Data?, replacing current: Data?) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch agent.layout {
        case .grouped, .flat, .named:
            if let current {
                try current.write(to: file.deletingLastPathComponent().appending(path: file.lastPathComponent + ".stablebar-backup"), options: .atomic)
            }
        case .ownFile, .plugin:
            break
        }
        if let data {
            try data.write(to: file, options: .atomic)
        } else {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Every hook but those that run a StableBar `hook` command for this agent, without groups or events left empty.
    private func removingOurs(from hooks: [String: Any]) -> [String: Any] {
        hooks.reduce(into: [:]) { result, entry in
            guard let items = entry.value as? [[String: Any]] else { result[entry.key] = entry.value; return }
            let kept = items.compactMap { item -> [String: Any]? in
                if isOurs(item["command"] as? String) { return nil }
                guard let handlers = item["hooks"] as? [[String: Any]] else { return item }
                let others = handlers.filter { !isOurs($0["command"] as? String) }
                if others.isEmpty { return nil }
                var item = item
                item["hooks"] = others
                return item
            }
            if !kept.isEmpty { result[entry.key] = kept }
        }
    }

    /// Whether `command` is one this installer writes, from any copy of StableBar and for any configuration.
    private func isOurs(_ command: String?) -> Bool {
        guard let match = command?.wholeMatch(of: #/'(?:[^']|'\\'')*/StableBar'(?: --config '(?:[^']|'\\'')*')? hook (\w+)/#) else {
            return false
        }
        return match.1 == agent.rawValue
    }

    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CommandFailure(message: "The file doesn't hold a JSON object.")
        }
        return object
    }

    private static func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
    }

    /// `text` in single quotes for the shell.
    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
