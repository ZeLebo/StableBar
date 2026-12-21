import AppKit

/// Selects the tab or pane an agent runs in, found by its terminal: a tmux pane, or a tab of Terminal, iTerm2, Ghostty or
/// WezTerm. The first time, macOS asks to let StableBar control the terminal app.
enum AgentTerminalTab {
    static func select(_ tty: String, host: AgentHost?) async {
        if await selectTmuxPane(tty) { return }
        guard let host else { return }
        if host.bundleID == "com.github.wez.wezterm" {
            await selectWezTermPane(tty, app: host)
        } else if let script = script(selecting: tty, in: host.bundleID) {
            _ = try? await runCommand("/usr/bin/osascript", arguments: ["-e", script])
        }
    }

    /// The AppleScript that selects the tab on `tty` in the app with `bundleID`, for the apps that tell a tab's terminal.
    static func script(selecting tty: String, in bundleID: String) -> String? {
        switch bundleID {
        case "com.apple.Terminal":
            """
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected of t to true
                            set index of w to 1
                            return
                        end if
                    end repeat
                end repeat
            end tell
            """
        case "com.googlecode.iterm2":
            """
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                select w
                                select t
                                select s
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            """
        case "com.mitchellh.ghostty":
            """
            tell application id "com.mitchellh.ghostty"
                repeat with t in terminals
                    if tty of t is "\(tty)" then
                        focus t
                        return
                    end if
                end repeat
            end tell
            """
        default: nil
        }
    }

    /// Selects the tmux pane on `tty`, if one is, in a client attached to tmux, and brings that client's tab to the front.
    private static func selectTmuxPane(_ tty: String) async -> Bool {
        guard let tmux = executableFile(named: "tmux", path: shellEnvironment.withLock { $0["PATH"] ?? "" })?.path,
              let panes = try? await runCommand(tmux, arguments: ["list-panes", "-a", "-F", "#{pane_tty} #{pane_id}"]),
              let pane = tmuxPane(on: tty, in: String(decoding: panes, as: UTF8.self)) else { return false }
        let client = (try? await runCommand(tmux, arguments: ["list-clients", "-F", "#{client_pid} #{client_tty}"]))
            .flatMap { String(decoding: $0, as: UTF8.self).split(separator: "\n").first?.split(separator: " ") }
        _ = try? await runCommand(tmux, arguments: ["select-window", "-t", pane, ";", "select-pane", "-t", pane, ";", "switch-client"]
            + (client.map { ["-c", String($0[1])] } ?? []) + ["-t", pane])
        if let client, let pid = pid_t(client[0]) {
            let bundleID = await MainActor.run { () -> String? in
                let app = AgentSessions.app(among: AgentSessions.ancestors(of: pid))
                app?.activate()
                return app?.bundleIdentifier
            }
            if let bundleID, let script = script(selecting: String(client[1]), in: bundleID) {
                _ = try? await runCommand("/usr/bin/osascript", arguments: ["-e", script])
            }
        }
        return true
    }

    /// The pane on `tty` in tmux's `list-panes -F '#{pane_tty} #{pane_id}'`, such as %3.
    static func tmuxPane(on tty: String, in listing: String) -> String? {
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.count == 2, fields[0] == tty { return String(fields[1]) }
        }
        return nil
    }

    private static func selectWezTermPane(_ tty: String, app: AgentHost) async {
        guard let wezterm = NSRunningApplication(processIdentifier: app.pid)?.bundleURL?.appending(path: "Contents/MacOS/wezterm").path,
              let list = try? await runCommand(wezterm, arguments: ["cli", "list", "--format", "json"]),
              let pane = weztermPane(on: tty, in: list) else { return }
        _ = try? await runCommand(wezterm, arguments: ["cli", "activate-pane", "--pane-id", String(pane)])
    }

    /// The pane on `tty` in `wezterm cli list --format json`.
    static func weztermPane(on tty: String, in list: Data) -> Int? {
        struct Pane: Decodable {
            let paneId: Int
            let ttyName: String?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode([Pane].self, from: list))?.first { $0.ttyName == tty }?.paneId
    }

    // MARK: Rex

    static func rexExecutable(binDir: String?) -> String? {
        var candidates: [String] = []
        if let binDir, !binDir.isEmpty {
            candidates.append(URL(filePath: binDir).appending(path: "rex").path)
        }
        candidates.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appending(path: "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex")
                .path
        )
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return executableFile(named: "rex", path: shellEnvironment.withLock { $0["PATH"] ?? "" })?.path
    }

    /// Selects the Rex session, tab (window), and pane (block) holding `blockID`.
    static func selectRexBlock(_ blockID: String, binDir: String?) async {
        guard let rex = rexExecutable(binDir: binDir),
              let inspected = try? await runCommand(rex, arguments: ["block", "inspect", blockID, "--json"]),
              let location = rexBlockLocation(from: inspected) else { return }
        if let windowID = location.windowID {
            _ = try? await runCommand(rex, arguments: ["window", "focus", "-s", location.sessionID, windowID])
        }
        _ = try? await runCommand(rex, arguments: ["focus", "-s", location.sessionID, blockID])
        if let clients = try? await runCommand(rex, arguments: ["client", "ls", "--json"]),
           let clientID = rexAppClient(in: clients) {
            _ = try? await runCommand(rex, arguments: ["-C", clientID, "do", "session.select", "session_id=\(location.sessionID)"])
        }
    }

    /// Outcome of looking up a Rex window's label, separating a missing/failed lookup (`nil`) from an unnamed window.
    enum RexWindowLabel: Equatable, Sendable {
        case named(String)
        case unnamed
    }

    /// Fetches the user-assigned label of the Rex window holding `blockID`, `.unnamed` for an auto-generated name, or
    /// `nil` when the lookup fails.
    static func rexWindowLabel(for blockID: String, binDir: String?) async -> RexWindowLabel? {
        guard let rex = rexExecutable(binDir: binDir),
              let listing = try? await runCommand(rex, arguments: ["window", "ls", "-s", blockID, "--json"]) else { return nil }
        return rexWindowLabel(for: blockID, in: listing)
    }

    /// The session and window holding a block in `rex block inspect BLOCK --json`.
    static func rexBlockLocation(from data: Data) -> (sessionID: String, windowID: String?)? {
        struct Reply: Decodable {
            struct Block: Decodable { let window_id: String? }
            let session_id: String
            let block: Block?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        return (reply.session_id, reply.block?.window_id)
    }

    /// The first connected macOS app client in `rex client ls --json`.
    static func rexAppClient(in data: Data) -> String? {
        struct Reply: Decodable {
            struct Client: Decodable {
                struct Info: Decodable { let kind: String? }
                let client_id: String
                let connection_state: String?
                let info: Info?
            }
            let clients: [Client]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        return reply.clients.first { $0.info?.kind == "app" && $0.connection_state == "connected" }?.client_id
    }

    /// The custom label of the Rex window containing `blockID` in `rex window ls --json`, `.unnamed` for auto-generated
    /// or empty names, or `nil` when `blockID` isn't found or the JSON doesn't decode.
    static func rexWindowLabel(for blockID: String, in data: Data) -> RexWindowLabel? {
        struct Reply: Decodable {
            struct Window: Decodable {
                struct Layer: Decodable {
                    struct Block: Decodable { let block_id: String }
                    let blocks: [Block]?
                }
                let label: String?
                let layers: [Layer]?
            }
            let windows: [Window]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        for window in reply.windows {
            let hasBlock = (window.layers ?? []).contains { layer in
                (layer.blocks ?? []).contains { $0.block_id == blockID }
            }
            guard hasBlock else { continue }
            let label = (window.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty, !isDefaultRexWindowLabel(label) { return .named(label) }
            return .unnamed
        }
        return nil
    }

    /// Default label Rex gives an unnamed window, such as `Window 7ce27fdd`.
    private static func isDefaultRexWindowLabel(_ label: String) -> Bool {
        guard label.hasPrefix("Window ") else { return false }
        let suffix = label.dropFirst("Window ".count)
        return suffix.count >= 6 && suffix.allSatisfy(\.isHexDigit)
    }
}
