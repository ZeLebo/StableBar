# Coding agents

The **Agents** widget shows each session of your coding agents, wherever it runs: what it's doing, and when it needs you. It follows Claude Code, Codex, OpenCode, Cursor, Gemini CLI, Antigravity, GitHub Copilot's CLI, Factory Droid and Windsurf, and any other program through [`StableBar agent`](#any-other-program). Approve or deny a tool Claude Code, Codex or OpenCode wants to run from the bar, without going back to its terminal.

## Connect an agent

Open **Settings → Labs → Coding agents**. It lists each agent it finds on this Mac; click **Connect…** beside one. StableBar shows the file it changes and what it writes there before it does:

| Agent | What StableBar adds | Approve from the bar |
| --- | --- | --- |
| Claude Code | Hooks in `~/.claude/settings.json`, and in each other Claude Code folder, such as `~/.claude_personal` for an account that `CLAUDE_CONFIG_DIR` points to. Each folder has its own row. | Yes |
| Codex | Hooks in `~/.codex/hooks.json`. Codex runs a hook only once it's trusted, so **Connect** also trusts StableBar's in `~/.codex/config.toml`, as `/hooks` in Codex does. When it can't, such as without the `codex` command, it says so, and `/hooks` in Codex trusts them. | Yes |
| OpenCode | A plugin, `~/.config/opencode/plugins/stablebar.js`, which OpenCode loads when it next starts. It works with OpenCode 1. | Yes |
| Cursor | Hooks in `~/.cursor/hooks.json`, for the editor's agent and `cursor-agent`. | No |
| Gemini CLI | Hooks in `~/.gemini/settings.json`. | No |
| Antigravity | Hooks under `"stablebar"` in `~/.gemini/config/hooks.json`, for `agy` 1.5.30 or later. | No |
| GitHub Copilot | A hooks file, `~/.copilot/hooks/stablebar.json`, for the Copilot CLI. | No |
| Factory Droid | Hooks in `~/.factory/settings.json`. | No |
| Windsurf | Hooks in `~/.codeium/windsurf/hooks.json`, for Cascade. | No |

The other agents' hooks can't hold a request until you answer it, so those agents ask in their own window, as always. While they do, Gemini CLI and Factory Droid show the session as waiting for you.

A file the agent shares with its other settings keeps them, with its keys in alphabetical order, and its contents before the change are kept beside it, such as `settings.json.stablebar-backup`. The Copilot hooks file and the OpenCode plugin are StableBar's own. **Disconnect** takes StableBar's hooks out again, or removes its own file. **Add to Bar** puts the Agents widget on the bar when it isn't there:

```json
{ "id": "agents", "type": "agents", "position": "right" }
```

Each hook runs `StableBar hook AGENT`, where `AGENT` is `claude`, `codex`, `opencode`, `cursor`, `gemini`, `antigravity`, `copilot`, `droid` or `windsurf`, for the session's start and end, each prompt, each permission request, each tool that ran, its notifications, its subagents, and its stop or failure, as far as the agent has hooks for them. To add them by hand, give each of those events a command hook that runs the app's binary, such as for Claude Code:

```json
{ "hooks": { "PermissionRequest": [{ "hooks": [{ "type": "command", "timeout": 7200,
    "command": "'/Applications/StableBar.app/Contents/MacOS/StableBar' hook claude" }] }] } }
```

With a bar that runs another configuration, put `--config PATH` before `hook`; **Connect…** does so. Without a running bar or an Agents widget, the hook does nothing, and the agent works as it always does.

## Any other program

A script or an agent StableBar doesn't connect to can report its own session with `StableBar agent NAME STATUS`:

- `working TEXT`: it works on `TEXT`, which the popup shows as its task.
- `waiting`: it needs you in its own window.
- `done`, or `done TEXT` with what it says it did, which the popup shows under its task. `failed TEXT` with what went wrong.
- `ask TEXT`: it asks you to approve `TEXT` on the bar, and waits for your answer. It exits with status 0 once you approve, 1 once you deny, after printing what you said to do instead, and 2 when there's no bar to ask or no answer, such as after `ended`.
- `ended`: takes the session off the bar. So does the end of the program that ran the command, the first one that isn't a shell, such as a Python program, or the terminal a shell script runs in.

The session is `NAME` in the folder the command runs in. For example, in a deploy script:

```sh
StableBar agent deploy working "Deploy to production"
StableBar agent deploy ask "Push 3 commits to production" || exit 1
if ./deploy.sh; then StableBar agent deploy done; else StableBar agent deploy failed "The deploy failed."; fi
```

## On the bar

Each session shows from its first prompt, as a mark for what it's doing, in the order they started, with its project beside it. From three sessions on, only the sessions that wait for you or failed keep their mark and project there, and the others are counted beside one mark for each status, such as two working and one finished, so many sessions still fit on the bar; the popup names them all. The project is the folder of the session's repository, or outside one the folder it works in. A session in a T3 Code thread shows the thread's title instead, which StableBar asks T3 Code's `t3` command for when the session starts and each time it stops. An Antigravity session shows its conversation's title once `agy` has given it one, which StableBar asks `agy conversations list` for at each prompt and each time the session finishes, until it has it. T3 Code doesn't name its thread to Codex's hooks, so for a Codex thread StableBar finds the thread in T3 Code's logs in `~/.t3/userdata/logs`. It finishes when T3 Code ends its run: while the thread waits on background work or on another thread, it keeps working. A session that another agent's thread started, such as a thread T3 Code delegated, which it lists under that thread instead of in its sidebar, or a Codex subagent, doesn't get a mark of its own, makes no sound and leaves when it stops; only a request it asks you shows in the popup. When an agent in a T3 Code thread delegates a thread with T3 Code's `delegate_task`, the thread's row counts it as a subagent while it works, and the popup lists it under the row: click the line that counts them to show each one's title and status, and click one to open it in T3 Code. A Claude Code thread T3 Code delegated also makes the thread that started it wait for you while it asks, and its request shows under that thread's title. Codex doesn't say which thread started its subagents, so theirs show under their project. Codex's own jobs, such as writing its memories in `~/.codex`, don't show. When Codex reviews its requests itself, as with auto-review in T3 Code's Codex threads, they don't come to the bar, since nobody asks you, and the reviewer doesn't show either. While no session runs, the widget leaves the bar, and it comes back with the first one:

| Mark | The session |
| --- | --- |
| A breathing dot | Works on your prompt. `+2` beside it counts the subagents it runs. |
| An orange pulse | Waits for you: to approve a tool, or to answer it in its terminal. |
| A green check | Finished and waits for your next prompt. |
| A red cross | Stopped with an error, such as a rate limit. |

A theme that gives the `warning` and `critical` [data states](styling.md#data-states) an accent colors the pulse, the approval cards and the cross with them, and a session's row takes the theme's hover colors.

When a session starts to wait, the bar plays two soft taps, a rising chime when one finishes and a low tone when one fails. Turn **Sounds** off in **Settings → Labs → Coding agents**, or with `"agents": { "sounds": false }`. Turn on **Open popup** there for the popup to open at those moments too, under the widget on the display you're using; typing stays with the app you're in until you click the popup. The same settings show when you select the Agents widget in **Settings → Widgets**.

With a [workspace manager](widgets.md#workspace-managers), a workspace's cell shows a dot for the agents last prompted in its windows: orange while one waits, green when one is done, red when one failed. StableBar notes the window when you prompt the agent, as the focused window of the app the agent runs in, such as Terminal, Ghostty or an editor, so it needs no permission.

## Approve or deny

Click the widget to open its popup. Each request waiting on you comes first, oldest at the top: the project and branch, the session's task, the tool, the agent's own description of it, and what it runs, as a command, the lines it changes in a file, or the input of an MCP tool.

- **Approve** runs it once, as **Yes** in the terminal does.
- **Always Allow** appears when the agent offers a rule for requests like this one, such as `Bash(npm test:*)`, which the card names. It runs the request and adds the rule, so the agent stops asking. Claude Code saves the rule in the project's `.claude/settings.local.json`; OpenCode applies it as its own **Allow always** does.
- **Deny…** asks what the agent should do instead, such as "use pnpm and skip the integration tests", and tells the agent so. Leave it empty to deny without a reason.
- **Terminal** brings the agent's window to the front and leaves the answer to its terminal.

When Claude Code or OpenCode asks you a question, its card lists the answers it offers. Pick one, or several where the question allows it, and click **Answer**, or press **⌘↩**. For an answer of your own, click **Terminal**.

The agent asks in its terminal at the same time, and whichever you answer first counts: answering in the terminal takes the request off the bar once the tool has run, or when the agent stops. A Claude Code or Codex request leaves the bar after two hours, and its terminal still asks. Claude Code approves a plan only in its own window, so a session with a plan to approve shows as waiting for you, and the answer stays in the terminal. The popup takes the keyboard only after you click the widget or press its shortcut, so typing elsewhere never answers a request. In the popup, **⌘↩** approves the oldest request, and **⌘⌫** opens its **Deny…** field, where Return denies it.

Below the requests, every session lists its project, branch, the first line of its prompt and how long it has been doing so. Once a Claude Code or Codex session finishes, the start of its last message shows under its prompt. A message that isn't yours, such as another agent's in T3 Code, T3 Code's notice that a delegated thread finished, or a background task's notice, doesn't take the place of your prompt.

Click a session to close the popup and bring its window to the front, through the workspace manager when it knows the window. A T3 Code session opens its thread. In tmux, Terminal, iTerm2, Ghostty and WezTerm, StableBar also selects the tab or pane the agent runs in; the first time, macOS asks whether StableBar may control the terminal. Point at one and click the **×** that takes the place of its mark to dismiss it: it leaves the bar until its agent reports again, and a request it waits on goes back to its terminal.

```json
{ "agents": { "hotkey": "ctrl+shift+a", "sounds": true, "openPopup": true, "groupByProject": true, "showSource": true, "clearFinishedAfter": 900 } }
```

- `hotkey` opens the popup from any app while a session runs, written as the [command palette's](command-palette.md#command-palette) is. **Settings → Labs → Coding agents** offers ⌃⇧A, ⌥⌘A and ⌃⌥⌘A.
- `sounds` plays the sounds above; on when omitted.
- `openPopup` opens the popup when a session needs you, finishes or fails; off when omitted.
- `groupByProject` lists the popup's sessions under their project, as T3 Code's sidebar does: each by its T3 Code thread's or Antigravity conversation's title, or else its prompt, with its status, branch and how long ago it changed. A T3 Code thread outside a project lists under No project. Off when omitted.
- `showSource` shows each session's agent, such as Claude Code or Codex, and the icon of the app it runs in, such as Terminal or T3 Code; off when omitted.
- `clearFinishedAfter` takes a finished session off the bar once it has waited that many seconds for a new prompt; it stays when omitted. A session that failed stays.

**Settings → Labs → Coding agents** sets them as **Shortcut**, **Sounds**, **Open popup**, **Group by project**, **Show source** and **Clear finished**.
