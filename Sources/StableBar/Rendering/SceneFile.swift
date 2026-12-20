import Foundation

/// One screen to draw offscreen: a configuration, the sample data its widgets show, and what to draw.
/// `StableBar --render-scenes` reads these from `scenes/`, and scene.schema.json describes them. A scene
/// runs nothing: commands, providers and window managers are replaced by the samples it gives.
struct SceneFile: Decodable {
    enum Draw: String, Decodable, CaseIterable {
        case bar, editBar, popup, settings, uninstall, update, setup, accessibilityGuide, share, shareLink, sharePost, shareDock, barLinkReview,
             palette, notes, dropZone, shelf, shelfTab

        /// Share My Bar, alone or with its bar link or Share card open, and the dock it shows while a post is open.
        static let shares: [Draw] = [.share, .shareLink, .sharePost, .shareDock]
        /// The drop zone's overlay, its shelf and the shelf's tab at the bar's edge.
        static let dropZones: [Draw] = [.dropZone, .shelf, .shelfTab]
    }
    enum Appearance: String, Decodable, CaseIterable { case dark, light }
    /// A Settings section, named as the toolbar names it, `feedback` for Send feedback in Help, or `crashes` for Crashes in Status.
    enum Section: String, Decodable, CaseIterable { case general, bar, theme, profiles, packages, labs, help, feedback, crashes, quits }
    /// A tab of a widget's Settings page (content, style, behavior), or, without a widget in the Bar or Theme section, Appearance's
    /// Bar page, which holds what the bar's look and placement tabs held (look, placement).
    enum Tab: String, Decodable, CaseIterable {
        case content, members, style, behavior, look, placement

        var isBarTab: Bool { [.look, .placement].contains(self) }
    }
    /// The Uninstall sheet's confirmation, or the steps that failed before StableBar quits.
    enum Uninstall: String, Decodable, CaseIterable { case confirm, failed }
    enum StarRequestLine: String, Decodable, CaseIterable {
        case repository, gitHubCLI, thanked

        var state: StarRequest.State {
            switch self {
            case .repository: .repository
            case .gitHubCLI: .gitHubCLI(account: "octocat")
            case .thanked: .thanked(account: "octocat")
            }
        }
    }
    /// A setting in System Settings → Accessibility → Display.
    enum AccessibilityDisplay: String, Decodable, CaseIterable { case increaseContrast, reduceTransparency }
    /// The configuration inline, or the path of a configuration file relative to the scene file.
    enum Configuration: Equatable { case inline([String: ConfigurationValue]), file(String) }

    var configuration: Configuration
    /// Package folders, relative to the scene file, installed as `--install-package` installs them. Packages are read
    /// from beside the configuration, so a scene with packages gives its configuration inline, and it's written to the
    /// scene's work folder. With `barLink` or `shareLink`, they're installed from the Store, and with `barLink` the Store
    /// lists them.
    var packages: [String] = []
    /// Why packages, by their path in `packages`, were installed from no source; the others came from a folder.
    var packageOrigins: [String: PackageInstallRecord.Origin] = [:]
    /// Script outputs keyed by widget id or provider name: an object as a script prints it, or plain text.
    var outputs: [String: ConfigurationValue] = [:]
    /// Graph samples keyed by widget id or provider name.
    var history: [String: [Double]] = [:]
    /// AeroSpace's `list-workspaces --json` objects.
    var workspaces: [ConfigurationValue]?
    /// AeroSpace's `list-windows --json` objects.
    var windows: [ConfigurationValue]?
    /// yabai's `query --spaces` objects, drawn in place of `workspaces`, every space on display 1.
    var yabaiSpaces: [ConfigurationValue]?
    /// yabai's `query --windows` objects.
    var yabaiWindows: [ConfigurationValue]?
    /// The bundle identifier of each yabai window's `pid`, which StableBar otherwise reads from the running apps.
    var yabaiApps: [Int: String] = [:]
    /// Dock badge labels by bundle identifier.
    var dockBadges: [String: String] = [:]
    /// The workspace whose window preview the bar shows open under `widget`, and its windows that show a capture.
    var workspacePreview: WorkspacePreviewSample?
    /// The `window-id` of the window the stand-in window manager reports as focused.
    var focusedWindow: Int?
    /// Switch to Desktop shortcuts enabled on the stand-in Mac, for setup and Settings. All are off by default.
    var desktopShortcuts: [Int] = []
    /// The bundle identifier of the active app, Finder by default.
    var activeApp: String?
    /// The menu a popup scene shows in place of the widget's popup, as an app menu widget opens one.
    var menu: [MenuItem]?
    /// Sample items in the macOS menu bar, for popup, settings and bar scenes.
    var menuBarItems: [MenuBarItemSample]?
    /// The Sound details' mixer, as on a Mac where its apps play.
    var mixer: Mixer?
    /// The docked apps open and out, and a window dragged onto them.
    var dock: Dock?
    /// The Quick toggles' panel, as on a Mac with these settings.
    var quickToggles: QuickToggles?
    /// The coding agents' sessions the Agents widget shows, in the order they started.
    var agents: [Agent] = []
    /// What the command palette lists and what's typed in it, for `palette`.
    var palette: Palette?
    /// The texts of the floating notes, newest first, for `notes`, which shows the first.
    var notes: [String] = []
    /// What a drag carries over the drop zone and what its shelf holds, for `dropZone`, `shelf` and `shelfTab`, or how far
    /// a drag is from the bar, for `bar`.
    var dropZone: DropZone?
    var draw: Draw
    /// The widget whose popup or Settings page to draw, or whose popup the bar shows open.
    var widget: String?
    /// The group whose Settings page to draw, in place of a widget's.
    var group: String?
    /// The view of the widget's popup to draw in place of its layout, for `popup`.
    var view: String?
    /// The Settings section to draw when no widget is named.
    var section: Section?
    /// The tab of the widget's Settings page, or of the bar's when the scene opens the Bar section without a widget.
    var tab: Tab?
    /// The installed package whose settings the Store section shows.
    var package: String?
    /// A linked theme's folder, relative to the scene file, shown above the Theme gallery.
    var themeLink: String?
    /// A bar link's JSON payload, relative to the scene file, shown above the Theme gallery, or whose review `barLinkReview` draws.
    var barLink: String?
    /// The bar link's widgets that its card shows unticked.
    var untickedWidgets: [String] = []
    /// Whether the bar stage of Settings → Bar shows X-Ray.
    var xray = false
    /// What the Uninstall sheet shows, for `uninstall`.
    var uninstall: Uninstall?
    /// The star request the update popup shows, for `update`.
    var starRequest: StarRequestLine?
    /// The step setup shows and the Mac it shows it on, for `setup`.
    var setup: Setup?
    /// A move row outside Applications, for setup or Settings → General.
    var applicationMove: ApplicationMove?
    enum ApplicationMove: String, Decodable, CaseIterable { case ready, replace, useExisting, failed, moving, setupOpen }
    /// The window manager whose windows start under the bar, which Settings → General warns about.
    var windowsUnderBar: WorkspaceSource?
    /// The window managers Settings General finds; every one when nil, whatever the Mac that draws has.
    var workspaceManagers: [WorkspaceSource]?
    /// The screen Share My Bar draws the bar on.
    var shareScreen = BarShareScreen.this
    /// The shape of the image Share My Bar draws.
    var sharePreset = BarSharePreset.bar
    /// The macOS version for feature availability in setup and Settings, pinned independently of the render host.
    var macOSMajorVersion = 26
    var appearances: [Appearance] = Appearance.allCases
    /// The Accessibility display settings a bar or popup scene draws with, all off by default, whatever the Mac that draws has.
    var accessibilityDisplay: [AccessibilityDisplay] = []
    /// An image, relative to the scene file, drawn behind the bar or popup in place of the setup tour's wallpaper, or
    /// behind the previews of the bar in Settings, setup and Share My Bar as the Mac's wallpaper.
    var wallpaper: String?
    var width: Double?
    var height: Double?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case configuration, packages, packageOrigins, outputs, history, workspaces, windows, yabaiSpaces, yabaiWindows, yabaiApps, focusedWindow, dockBadges, workspacePreview, desktopShortcuts, activeApp, menu, menuBarItems, mixer, dock, quickToggles, agents, palette, notes, dropZone, draw, widget, group, view, section, tab, package, uninstall,
             themeLink, barLink, untickedWidgets, xray, starRequest, setup, applicationMove, windowsUnderBar, workspaceManagers, shareScreen, sharePreset, macOSMajorVersion, appearances,
             accessibilityDisplay, wallpaper, width, height
    }

    /// A step of setup's tour, the choices made before it, and what setup reads from the Mac, pinned so a drawing
    /// doesn't depend on the Mac that draws it.
    struct Setup: Equatable {
        /// The step the tour shows.
        var step = SetupSession.Step.intro
        /// The preset picked on Make it yours.
        var preset: SetupPreferences.Preset?
        /// Whether macOS hides its menu bar automatically.
        var menuBarHides = false
        /// Whether macOS allows StableBar Accessibility, control of System Events and full Calendar access.
        var accessibility = true
        var automation = true
        var calendars = true
        /// Whether Automation's Allow has been clicked on Allow; until then the bar waits on the stage. Once clicked, the
        /// bar is the menu bar, or sits below it when `automation` is false.
        var automationAsked = true
        /// Whether the Mac has an internal battery, which presets add Battery for.
        var battery = true
        /// Whether StableBar runs from an Applications folder, which Open at login needs.
        var inApplications = true
        /// Store entries Make it yours shows under Found on your Mac, as if the Mac had their tools.
        var suggested: [PackageIndex.Entry] = []
        /// The Store's widgets presets can add, as if the Store listed them; without them, the Store can't be reached.
        var storeWidgets: [PackageIndex.Entry]?
    }

    /// A coding agent's session: working on `task` unless it's `done` or stopped with an `error`, and waiting while it
    /// asks to run tools. `window` is the window it runs in, by `window-id`, which marks its workspace.
    struct Agent: Equatable {
        var agent = AgentKind.claude
        var project: String
        var branch: String?
        var task: String?
        /// The start of its last message, once done.
        var reply: String?
        /// Minutes since it last changed status.
        var minutes = 0
        var subagents = 0
        var done = false
        var error: String?
        var asks: [Ask] = []
        var window: Int?
        /// The T3 Code threads its thread delegated, which the popup lists under it once `expanded`.
        var threads: [Subthread] = []
        var expanded = false

        struct Subthread: Equatable, Decodable {
            var title: String
            var done = false
            var error = false

            enum CodingKeys: String, CodingKey, CaseIterable { case title, done, error }

            init(from decoder: Decoder) throws {
                try decoder.rejectUnknownKeys(CodingKeys.self)
                let values = try decoder.container(keyedBy: CodingKeys.self)
                title = try values.decode(String.self, forKey: .title)
                done = try values.decodeIfPresent(Bool.self, forKey: .done) ?? false
                error = try values.decodeIfPresent(Bool.self, forKey: .error) ?? false
            }
        }

        /// A tool it asks to run, with its input as the agent gives it, and the rules the agent offers to always allow.
        struct Ask: Equatable, Decodable {
            var tool: String
            var input: ConfigurationValue
            var always: [String]?

            enum CodingKeys: String, CodingKey, CaseIterable { case tool, input, always }

            init(from decoder: Decoder) throws {
                try decoder.rejectUnknownKeys(CodingKeys.self)
                let values = try decoder.container(keyedBy: CodingKeys.self)
                tool = try values.decode(String.self, forKey: .tool)
                input = try values.decode(ConfigurationValue.self, forKey: .input)
                always = try values.decodeIfPresent([String].self, forKey: .always)
            }
        }
    }

    /// The docked apps, by bundle ID, that are open, whose window is out or still coming out, and a window dragged
    /// toward them: over the `dockedApp` widget `hovered`, when given. `justDocked`, an app's entry ID, shows the
    /// greeting of an app just docked, and `pulled` an icon dragged out of its station.
    struct Dock: Equatable {
        var open: [String] = []
        var revealed: [String] = []
        var revealing: [String] = []
        var dragging = false
        var hovered: String?
        var justDocked: String?
        var pulled: Pulled?

        /// The entry ID of the app whose icon is dragged, how far in points, and whether it has torn loose.
        struct Pulled: Equatable, Decodable {
            var entry: String
            var x = 0.0
            var y = 0.0
            var torn = false

            enum CodingKeys: String, CodingKey, CaseIterable { case entry, x, y, torn }

            init(from decoder: Decoder) throws {
                try decoder.rejectUnknownKeys(CodingKeys.self)
                let values = try decoder.container(keyedBy: CodingKeys.self)
                entry = try values.decode(String.self, forKey: .entry)
                x = try values.decodeIfPresent(Double.self, forKey: .x) ?? 0
                y = try values.decodeIfPresent(Double.self, forKey: .y) ?? 0
                torn = try values.decodeIfPresent(Bool.self, forKey: .torn) ?? false
            }
        }
    }

    /// A workspace's window preview: the windows, by `window-id`, that show a stand-in capture of their size, since a
    /// scene captures nothing, and the tile under the pointer. The others show their app's icon, as a window that can't
    /// be captured does.
    struct WorkspacePreviewSample: Equatable {
        var workspace: String
        var captured: [Int: CGSize] = [:]
        var hovered: Int?
    }

    /// Regular apps that talk to CoreAudio, each with its own choice and whether it plays, and the output devices, the
    /// first being the default.
    struct Mixer: Equatable {
        struct App: Equatable {
            var id: String
            var name: String
            var volume: Double?
            var muted: Bool?
            var output: String?
            var boost: Double?
            /// Whether it levels its loudness.
            var normalize: Bool?
            var playing: Bool?
            /// The seconds its rewind buffer holds, which turns rewind on for it.
            var rewind: Double?
            /// Whether Autopilot mutes it for now, as a reflex does.
            var autoMuted: Bool?
        }

        struct Output: Equatable {
            var uid: String
            var name: String
        }

        /// A replay of an app's last `seconds`, `elapsed` seconds in.
        struct Replay: Equatable {
            var app: String
            var seconds: Double
            var elapsed: Double
        }

        var apps: [App]
        var outputs: [Output]
        var replay: Replay?

        var rewind: [String: Double] { Dictionary(uniqueKeysWithValues: apps.compactMap { app in app.rewind.map { (app.id, $0) } }) }

        /// The mixer's state with these apps running and System Audio Recording allowed.
        var state: MixerState {
            var state = MixerState(settings: Dictionary(uniqueKeysWithValues: apps.compactMap { app in
                let setting = MixerState.Setting(volume: app.volume ?? 1, muted: app.muted ?? false, output: app.output, boost: app.boost ?? 1,
                                                 normalize: app.normalize ?? false, rewind: app.rewind != nil)
                return setting.isDefault ? nil : (app.id, setting)
            }))
            _ = state.handle(.outputsChanged(outputs.map { MixerState.Output(uid: $0.uid, name: $0.name) }, defaultOutput: outputs.first?.uid))
            _ = state.handle(.processesChanged(apps.enumerated().map { MixerState.Client(object: UInt32($0.offset), bundleID: $0.element.id,
                                                                                         name: $0.element.name, playing: $0.element.playing ?? false) },
                                               apps: Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.name) })))
            _ = state.handle(.permissionChecked(.allowed))
            _ = state.handle(.setTemporaryMuted(Set(apps.filter { $0.autoMuted == true }.map(\.id))))
            return state
        }
    }

    /// What the Quick toggles' panel shows, without reading or changing the Mac that draws it.
    struct QuickToggles: Equatable {
        /// Each toggle that shows, on or off. The others hide, as on a Mac without them.
        var states: [QuickTile: Bool]
        var brightness: Double?
        /// The minutes Keep awake has left; nil while it's off.
        var keepAwakeMinutes: Int?
        var pickedColor: HexColor?
        /// The names of the disks Eject Disks ejects.
        var disks: [String]
        /// What a Wi-Fi scan found.
        var networks: [WiFiNetwork]?
        /// The network whose password the Wi-Fi card asks for, with its list open.
        var asking: String?
        /// Whether a Wi-Fi scan is under way.
        var scanning: Bool
        /// The tile whose details the panel shows open: wifi, bluetooth, network or keepAwake.
        var expanded: QuickTile?
        /// The displays, the first being the main one; without them, `brightness` is the built-in display's.
        var displays: [Display]
        /// The display whose resolutions the panel shows, by name.
        var expandedDisplay: String?
        var mirrored: Bool
        var nightShiftStrength: Double?
        var network: Network?

        struct Display: Equatable {
            var name: String
            var builtIn: Bool
            var level: Double
            /// Whether the slider sets the display's own brightness, as DDC/CI does when the display answers.
            var ownBrightness: Bool
            /// Sizes in points, such as `1512x982`, drawn at twice as many pixels, from larger text to more space.
            var modes: [String]
            var current: String?
            var defaultMode: String?
        }

        struct Network: Equatable {
            var interface: String
            var address: String
            var publicAddress: String?
            var speedTest: NetworkDetails.SpeedTest?
        }
    }

    /// The command palette searching everything, with commands in place of its sources.
    struct Palette: Equatable {
        struct Command: Equatable {
            var title: String
            var kind = PaletteCommand.Kind.menu
            var path: [String] = []
            var subtitle: String?
            var shortcut: String?
            var symbol: String?
            var enabled = true
            var on: Bool?
            var fallback = false
            var favorite = false
            /// Run lately, so it's listed under Suggestions before anything's typed.
            var suggested = false
            var argument: String?
            /// What's typed for its argument, which starts asking for it.
            var input: String?
            var actions: [Action] = []
        }

        struct Action: Equatable {
            var title: String
            var symbol: String
            var shortcut: String?
        }

        var query = ""
        var clocks = false
        var commands: [Command] = []
        /// Whether ⌘K's list of actions is open on the selected command.
        var showsActions = false
        /// What the agent asked answers, once its command's input is sent.
        var reply: String?
    }

    /// A drag over the drop zone, the slot it's over or the target running, and the items on the shelf.
    struct DropZone: Equatable {
        enum Payload: String, Decodable, CaseIterable { case files, image, text, link }
        enum Item: Equatable {
            /// A file's name; nothing reads it.
            case file(String)
            case link(URL)
            case text(String)
        }

        var payload = Payload.files
        /// The target whose slot the drag is over.
        var hover: String?
        /// The target running on the drop.
        var processing: String?
        /// The shelf's items, newest first.
        var items: [Item] = []
        var tab = DropShelfEdgeTabPlacement.Style.topAttached
        /// How far a drag from another app is from the bar, in points, for a `bar` scene, which draws the bar swelling toward it.
        var approach: Double?
    }

    /// An item of a sample menu, with the values Accessibility gives a menu item. An empty title is a separator.
    struct MenuItem: Equatable {
        var title: String
        /// `AXMenuItemCmdChar`: the shortcut's character.
        var key: String?
        /// `AXMenuItemCmdVirtualKey`: the virtual key code of a key without a character.
        var virtualKey: Int?
        /// `AXMenuItemCmdGlyph`: the menu glyph of a key without a character.
        var glyph: Int?
        /// `AXMenuItemCmdModifiers`: 0 is ⌘ alone, then 1 adds ⇧, 2 ⌥, 4 ⌃, 8 removes ⌘ and 16 adds fn.
        var modifiers = 0
        var enabled = true
        var checked = false
        var submenu = false
    }

    /// A sample item in the macOS menu bar, drawn with an SF Symbol so a scene depends on no installed app.
    struct MenuBarItemSample: Equatable {
        var title: String
        var symbol: String
        var app: String?
        var bundleID: String?
        var identifier: String?
    }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self, allowing: ["$schema"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let path = try? values.decode(String.self, forKey: .configuration) {
            configuration = .file(path)
        } else {
            configuration = .inline(try values.decode([String: ConfigurationValue].self, forKey: .configuration))
        }
        packages = try values.decodeIfPresent([String].self, forKey: .packages) ?? []
        if !packages.isEmpty, case .file = configuration {
            throw DecodingError.dataCorruptedError(forKey: .packages, in: values, debugDescription: "A scene with packages gives its configuration inline.")
        }
        packageOrigins = try values.decodeIfPresent([String: PackageInstallRecord.Origin].self, forKey: .packageOrigins) ?? [:]
        outputs = try values.decodeIfPresent([String: ConfigurationValue].self, forKey: .outputs) ?? [:]
        history = try values.decodeIfPresent([String: [Double]].self, forKey: .history) ?? [:]
        workspaces = try values.decodeIfPresent([ConfigurationValue].self, forKey: .workspaces)
        windows = try values.decodeIfPresent([ConfigurationValue].self, forKey: .windows)
        yabaiSpaces = try values.decodeIfPresent([ConfigurationValue].self, forKey: .yabaiSpaces)
        yabaiWindows = try values.decodeIfPresent([ConfigurationValue].self, forKey: .yabaiWindows)
        yabaiApps = try values.decodeIfPresent([Int: String].self, forKey: .yabaiApps) ?? [:]
        dockBadges = try values.decodeIfPresent([String: String].self, forKey: .dockBadges) ?? [:]
        workspacePreview = try values.decodeIfPresent(WorkspacePreviewSample.self, forKey: .workspacePreview)
        desktopShortcuts = try values.decodeIfPresent([Int].self, forKey: .desktopShortcuts) ?? []
        if desktopShortcuts.contains(where: { !DesktopShortcuts.desktops.contains($0) }) || Set(desktopShortcuts).count != desktopShortcuts.count {
            throw DecodingError.dataCorruptedError(forKey: .desktopShortcuts, in: values,
                                                   debugDescription: "Desktop shortcuts name desktops 1 to 16, each once.")
        }
        focusedWindow = try values.decodeIfPresent(Int.self, forKey: .focusedWindow)
        activeApp = try values.decodeIfPresent(String.self, forKey: .activeApp)
        menu = try values.decodeIfPresent([MenuItem].self, forKey: .menu)
        menuBarItems = try values.decodeIfPresent([MenuBarItemSample].self, forKey: .menuBarItems)
        mixer = try values.decodeIfPresent(Mixer.self, forKey: .mixer)
        dock = try values.decodeIfPresent(Dock.self, forKey: .dock)
        quickToggles = try values.decodeIfPresent(QuickToggles.self, forKey: .quickToggles)
        agents = try values.decodeIfPresent([Agent].self, forKey: .agents) ?? []
        palette = try values.decodeIfPresent(Palette.self, forKey: .palette)
        dropZone = try values.decodeIfPresent(DropZone.self, forKey: .dropZone)
        draw = try values.decode(Draw.self, forKey: .draw)
        if palette != nil, draw != .palette {
            throw DecodingError.dataCorruptedError(forKey: .palette, in: values, debugDescription: "palette belongs to a palette scene.")
        }
        notes = try values.decodeIfPresent([String].self, forKey: .notes) ?? []
        if !notes.isEmpty, draw != .notes {
            throw DecodingError.dataCorruptedError(forKey: .notes, in: values, debugDescription: "notes belongs to a notes scene.")
        }
        if let dropZone, draw == .bar ? dropZone.approach == nil : !Draw.dropZones.contains(draw) || dropZone.approach != nil {
            throw DecodingError.dataCorruptedError(forKey: .dropZone, in: values, debugDescription:
                "dropZone belongs to a dropZone, shelf or shelfTab scene, or gives a bar scene's approach alone.")
        }
        widget = try values.decodeIfPresent(String.self, forKey: .widget)
        if widget != nil, dropZone?.approach != nil {
            throw DecodingError.dataCorruptedError(forKey: .widget, in: values,
                                                   debugDescription: "A bar scene draws a widget's popup or a drag on its way, not both.")
        }
        group = try values.decodeIfPresent(String.self, forKey: .group)
        view = try values.decodeIfPresent(String.self, forKey: .view)
        section = try values.decodeIfPresent(Section.self, forKey: .section)
        tab = try values.decodeIfPresent(Tab.self, forKey: .tab)
        package = try values.decodeIfPresent(String.self, forKey: .package)
        themeLink = try values.decodeIfPresent(String.self, forKey: .themeLink)
        barLink = try values.decodeIfPresent(String.self, forKey: .barLink)
        untickedWidgets = try values.decodeIfPresent([String].self, forKey: .untickedWidgets) ?? []
        xray = try values.decodeIfPresent(Bool.self, forKey: .xray) ?? false
        uninstall = try values.decodeIfPresent(Uninstall.self, forKey: .uninstall)
        starRequest = try values.decodeIfPresent(StarRequestLine.self, forKey: .starRequest)
        setup = try values.decodeIfPresent(Setup.self, forKey: .setup)
        applicationMove = try values.decodeIfPresent(ApplicationMove.self, forKey: .applicationMove)
        if applicationMove != nil, draw != .setup && !(draw == .settings && section == .general) {
            throw DecodingError.dataCorruptedError(forKey: .applicationMove, in: values,
                debugDescription: "applicationMove draws a setup row or Settings General.")
        }
        // Setup shows the move row only outside Applications, and a setup scene is in Applications by default.
        if applicationMove != nil, draw == .setup, setup?.inApplications != false {
            throw DecodingError.dataCorruptedError(forKey: .applicationMove, in: values,
                debugDescription: "A setup scene draws applicationMove only with setup.inApplications false.")
        }
        windowsUnderBar = try values.decodeIfPresent(WorkspaceSource.self, forKey: .windowsUnderBar)
        if windowsUnderBar != nil, !(draw == .settings && section == .general || draw == .setup) {
            throw DecodingError.dataCorruptedError(forKey: .windowsUnderBar, in: values,
                debugDescription: "windowsUnderBar draws Settings General or setup.")
        }
        workspaceManagers = try values.decodeIfPresent([WorkspaceSource].self, forKey: .workspaceManagers)
        if let workspaceManagers {
            if draw != .settings || section != .general || widget != nil {
                throw DecodingError.dataCorruptedError(forKey: .workspaceManagers, in: values,
                    debugDescription: "workspaceManagers draws Settings General.")
            }
            if workspaceManagers.contains(.spaces) {
                throw DecodingError.dataCorruptedError(forKey: .workspaceManagers, in: values,
                    debugDescription: "workspaceManagers lists window managers; macOS Spaces is always listed.")
            }
        }
        shareScreen = try values.decodeIfPresent(BarShareScreen.self, forKey: .shareScreen) ?? .this
        if values.contains(.shareScreen), !Draw.shares.contains(draw) {
            throw DecodingError.dataCorruptedError(forKey: .shareScreen, in: values, debugDescription: "shareScreen draws share, shareLink, sharePost or shareDock.")
        }
        sharePreset = try values.decodeIfPresent(BarSharePreset.self, forKey: .sharePreset) ?? .bar
        if values.contains(.sharePreset), !Draw.shares.contains(draw) {
            throw DecodingError.dataCorruptedError(forKey: .sharePreset, in: values, debugDescription: "sharePreset draws share, shareLink, sharePost or shareDock.")
        }
        macOSMajorVersion = try values.decodeIfPresent(Int.self, forKey: .macOSMajorVersion) ?? 26
        if macOSMajorVersion < 14 {
            throw DecodingError.dataCorruptedError(forKey: .macOSMajorVersion, in: values,
                                                   debugDescription: "A macOS major version is 14 or later.")
        }
        appearances = try values.decodeIfPresent([Appearance].self, forKey: .appearances) ?? Appearance.allCases
        if appearances.isEmpty || Set(appearances).count != appearances.count {
            throw DecodingError.dataCorruptedError(forKey: .appearances, in: values,
                                                   debugDescription: "Appearances name dark, light or both, each once.")
        }
        accessibilityDisplay = try values.decodeIfPresent([AccessibilityDisplay].self, forKey: .accessibilityDisplay) ?? []
        wallpaper = try values.decodeIfPresent(String.self, forKey: .wallpaper)
        width = try values.decodeIfPresent(Double.self, forKey: .width)
        height = try values.decodeIfPresent(Double.self, forKey: .height)
        if let width, !(100...4000).contains(width) {
            throw DecodingError.dataCorruptedError(forKey: .width, in: values, debugDescription: "A width is 100 to 4000 points.")
        }
        if let height, !(20...4000).contains(height) {
            throw DecodingError.dataCorruptedError(forKey: .height, in: values, debugDescription: "A height is 20 to 4000 points.")
        }
        if draw == .popup, widget == nil {
            throw DecodingError.dataCorruptedError(forKey: .widget, in: values, debugDescription: "A popup scene names its widget.")
        }
        if draw == .settings, widget == nil, group == nil, section == nil {
            throw DecodingError.dataCorruptedError(forKey: .section, in: values,
                                                   debugDescription: "A settings scene names a widget, a group or a section.")
        }
        if group != nil, draw != .settings || widget != nil || section != nil || tab?.isBarTab == true || tab == .content {
            throw DecodingError.dataCorruptedError(forKey: .group, in: values,
                                                   debugDescription: "group belongs to a settings scene without a widget or a section, on its members, style or behavior tab.")
        }
        if package != nil, draw != .settings || widget != nil || section != .packages {
            throw DecodingError.dataCorruptedError(forKey: .package, in: values, debugDescription: "package belongs to the packages section of Settings.")
        }
        if themeLink != nil, draw != .settings || widget != nil || section != .theme {
            throw DecodingError.dataCorruptedError(forKey: .themeLink, in: values,
                                                   debugDescription: "themeLink belongs to the theme section of Settings.")
        }
        if barLink != nil, draw != .barLinkReview, draw != .settings || widget != nil || section != .theme {
            throw DecodingError.dataCorruptedError(forKey: .barLink, in: values,
                                                   debugDescription: "barLink belongs to the theme section of Settings or to a barLinkReview scene.")
        }
        if draw == .barLinkReview, barLink == nil {
            throw DecodingError.dataCorruptedError(forKey: .barLink, in: values, debugDescription: "A barLinkReview scene names its barLink.")
        }
        if xray, draw != .settings || (widget == nil && group == nil && section != .bar) {
            throw DecodingError.dataCorruptedError(forKey: .xray, in: values, debugDescription: "xray belongs to a settings scene of the Bar section.")
        }
        if !untickedWidgets.isEmpty, barLink == nil {
            throw DecodingError.dataCorruptedError(forKey: .untickedWidgets, in: values, debugDescription: "untickedWidgets belongs to a barLink.")
        }
        if menu != nil, draw != .popup {
            throw DecodingError.dataCorruptedError(forKey: .menu, in: values, debugDescription: "A menu belongs to a popup scene.")
        }
        if menuBarItems != nil, ![.popup, .settings, .bar].contains(draw) {
            throw DecodingError.dataCorruptedError(forKey: .menuBarItems, in: values,
                                                   debugDescription: "menuBarItems belongs to a popup, settings or bar scene.")
        }
        if view != nil, draw != .popup {
            throw DecodingError.dataCorruptedError(forKey: .view, in: values, debugDescription: "A view belongs to a popup scene.")
        }
        if uninstall != nil, draw != .uninstall {
            throw DecodingError.dataCorruptedError(forKey: .uninstall, in: values, debugDescription: "uninstall belongs to an uninstall scene.")
        }
        if starRequest != nil, draw != .update, !(draw == .settings && widget == nil && section == .help) {
            throw DecodingError.dataCorruptedError(forKey: .starRequest, in: values,
                                                   debugDescription: "starRequest belongs to an update scene or to Help in Settings.")
        }
        if setup != nil, draw != .setup {
            throw DecodingError.dataCorruptedError(forKey: .setup, in: values, debugDescription: "setup belongs to a setup scene.")
        }
        if !accessibilityDisplay.isEmpty, draw != .bar, draw != .popup {
            throw DecodingError.dataCorruptedError(forKey: .accessibilityDisplay, in: values,
                                                   debugDescription: "accessibilityDisplay belongs to a bar or popup scene.")
        }
        if wallpaper != nil, ![.bar, .popup, .settings, .setup].contains(draw), !Draw.shares.contains(draw) {
            throw DecodingError.dataCorruptedError(forKey: .wallpaper, in: values,
                                                   debugDescription: "wallpaper belongs to a bar, popup, settings, setup or share scene.")
        }
        if let tab, tab.isBarTab, widget != nil || ![.bar, .theme].contains(section) {
            throw DecodingError.dataCorruptedError(forKey: .tab, in: values,
                                                   debugDescription: "\(tab.rawValue) draws Appearance's Bar page, in the bar or theme section without a widget.")
        }
        if let tab, !tab.isBarTab, widget == nil, group == nil {
            throw DecodingError.dataCorruptedError(forKey: .tab, in: values, debugDescription: "\(tab.rawValue) is a tab of a widget's or a group's Settings page.")
        }
        if tab == .members, widget != nil {
            throw DecodingError.dataCorruptedError(forKey: .tab, in: values, debugDescription: "members is a tab of a group's Settings page.")
        }
    }

    static func read(_ url: URL) throws -> SceneFile {
        try JSONDecoder().decode(SceneFile.self, from: Data(contentsOf: url))
    }
}

extension SceneFile.Setup: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case step, preset, menuBarHides, accessibility, automation, automationAsked, calendars, battery, inApplications, suggested,
             storeWidgets
    }

    /// Steps and presets go by the names the app gives them, such as `allow` or `workday`.
    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func named<Value>(_ key: CodingKeys, among choices: [Value]) throws -> Value? {
            guard let name = try values.decodeIfPresent(String.self, forKey: key) else { return nil }
            guard let value = choices.first(where: { "\($0)" == name }) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription:
                    "\(key.stringValue) is one of \(choices.map { "\($0)" }.joined(separator: ", ")).")
            }
            return value
        }
        step = try named(.step, among: SetupSession.Step.allCases) ?? .intro
        preset = try named(.preset, among: SetupPreferences.Preset.allCases)
        menuBarHides = try values.decodeIfPresent(Bool.self, forKey: .menuBarHides) ?? false
        accessibility = try values.decodeIfPresent(Bool.self, forKey: .accessibility) ?? true
        automation = try values.decodeIfPresent(Bool.self, forKey: .automation) ?? true
        automationAsked = try values.decodeIfPresent(Bool.self, forKey: .automationAsked) ?? true
        calendars = try values.decodeIfPresent(Bool.self, forKey: .calendars) ?? true
        battery = try values.decodeIfPresent(Bool.self, forKey: .battery) ?? true
        inApplications = try values.decodeIfPresent(Bool.self, forKey: .inApplications) ?? true
        suggested = try values.decodeIfPresent([PackageIndex.Entry].self, forKey: .suggested) ?? []
        storeWidgets = try values.decodeIfPresent([PackageIndex.Entry].self, forKey: .storeWidgets)
    }
}

extension SceneFile.Palette: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case query, clocks, commands, showsActions, reply }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        query = try values.decodeIfPresent(String.self, forKey: .query) ?? ""
        clocks = try values.decodeIfPresent(Bool.self, forKey: .clocks) ?? false
        commands = try values.decodeIfPresent([Command].self, forKey: .commands) ?? []
        showsActions = try values.decodeIfPresent(Bool.self, forKey: .showsActions) ?? false
        reply = try values.decodeIfPresent(String.self, forKey: .reply)
    }
}

extension SceneFile.Palette.Action: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case title, symbol, shortcut }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        symbol = try values.decode(String.self, forKey: .symbol)
        shortcut = try values.decodeIfPresent(String.self, forKey: .shortcut)
    }
}

extension SceneFile.DropZone: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case payload, hover, processing, items, tab, approach }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        payload = try values.decodeIfPresent(Payload.self, forKey: .payload) ?? .files
        hover = try values.decodeIfPresent(String.self, forKey: .hover)
        processing = try values.decodeIfPresent(String.self, forKey: .processing)
        if hover != nil, processing != nil {
            throw DecodingError.dataCorruptedError(forKey: .processing, in: values,
                                                   debugDescription: "A drag is either over a slot or dropped on it: give hover or processing.")
        }
        items = try values.decodeIfPresent([Item].self, forKey: .items) ?? []
        if let name = try values.decodeIfPresent(String.self, forKey: .tab) {
            let styles: [String: DropShelfEdgeTabPlacement.Style] = ["underNotch": .underNotch, "topAttached": .topAttached,
                                                                     "bottomAttached": .bottomAttached, "floating": .floating]
            guard let style = styles[name] else {
                throw DecodingError.dataCorruptedError(forKey: .tab, in: values, debugDescription: "\(name) isn't a style of the shelf's tab.")
            }
            tab = style
        }
        approach = try values.decodeIfPresent(Double.self, forKey: .approach)
        if approach != nil, values.allKeys.contains(where: { $0 != .approach }) {
            throw DecodingError.dataCorruptedError(forKey: .approach, in: values,
                                                   debugDescription: "A bar scene's drag on its way is its approach alone.")
        }
        if let approach, !(approach > 0 && approach < DropZoneStateMachine.approachReach) {
            throw DecodingError.dataCorruptedError(forKey: .approach, in: values,
                                                   debugDescription: "A drag swells the bar from 0 to \(Int(DropZoneStateMachine.approachReach)) points away.")
        }
    }
}

extension SceneFile.DropZone.Item: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case file, link, text }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard values.allKeys.count == 1, let key = values.allKeys.first else {
            throw DecodingError.dataCorruptedError(forKey: .file, in: values, debugDescription: "A shelf item is one file, link or text.")
        }
        switch key {
        case .file: self = .file(try values.decode(String.self, forKey: .file))
        case .link: self = .link(try values.decode(URL.self, forKey: .link))
        case .text: self = .text(try values.decode(String.self, forKey: .text))
        }
    }
}

extension SceneFile.Palette.Command: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case title, kind, path, subtitle, shortcut, symbol, enabled, on, fallback, favorite, suggested, argument, input, actions }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        if let name = try values.decodeIfPresent(String.self, forKey: .kind) {
            // An answer is worked out from the query, never given.
            guard let kind = PaletteCommand.Kind(rawValue: name), kind != .answer else {
                throw DecodingError.dataCorruptedError(forKey: .kind, in: values, debugDescription: "\(name) isn't a kind of command.")
            }
            self.kind = kind
        }
        path = try values.decodeIfPresent([String].self, forKey: .path) ?? []
        subtitle = try values.decodeIfPresent(String.self, forKey: .subtitle)
        shortcut = try values.decodeIfPresent(String.self, forKey: .shortcut)
        symbol = try values.decodeIfPresent(String.self, forKey: .symbol)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        on = try values.decodeIfPresent(Bool.self, forKey: .on)
        fallback = try values.decodeIfPresent(Bool.self, forKey: .fallback) ?? false
        favorite = try values.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        suggested = try values.decodeIfPresent(Bool.self, forKey: .suggested) ?? false
        argument = try values.decodeIfPresent(String.self, forKey: .argument)
        input = try values.decodeIfPresent(String.self, forKey: .input)
        actions = try values.decodeIfPresent([SceneFile.Palette.Action].self, forKey: .actions) ?? []
    }
}

extension SceneFile.WorkspacePreviewSample: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case workspace, captured, hovered }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        workspace = try values.decode(String.self, forKey: .workspace)
        captured = try values.decodeIfPresent([Int: CGSize].self, forKey: .captured) ?? [:]
        hovered = try values.decodeIfPresent(Int.self, forKey: .hovered)
    }
}

extension SceneFile.Dock: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case open, revealed, revealing, dragging, hovered, justDocked, pulled }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        open = try values.decodeIfPresent([String].self, forKey: .open) ?? []
        revealed = try values.decodeIfPresent([String].self, forKey: .revealed) ?? []
        revealing = try values.decodeIfPresent([String].self, forKey: .revealing) ?? []
        dragging = try values.decodeIfPresent(Bool.self, forKey: .dragging) ?? false
        hovered = try values.decodeIfPresent(String.self, forKey: .hovered)
        justDocked = try values.decodeIfPresent(String.self, forKey: .justDocked)
        pulled = try values.decodeIfPresent(Pulled.self, forKey: .pulled)
    }
}

extension SceneFile.Agent: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case agent, project, branch, task, reply, minutes, subagents, done, error, asks, window, threads, expanded }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        agent = try values.decodeIfPresent(AgentKind.self, forKey: .agent) ?? .claude
        project = try values.decode(String.self, forKey: .project)
        branch = try values.decodeIfPresent(String.self, forKey: .branch)
        task = try values.decodeIfPresent(String.self, forKey: .task)
        reply = try values.decodeIfPresent(String.self, forKey: .reply)
        minutes = try values.decodeIfPresent(Int.self, forKey: .minutes) ?? 0
        subagents = try values.decodeIfPresent(Int.self, forKey: .subagents) ?? 0
        done = try values.decodeIfPresent(Bool.self, forKey: .done) ?? false
        error = try values.decodeIfPresent(String.self, forKey: .error)
        asks = try values.decodeIfPresent([Ask].self, forKey: .asks) ?? []
        window = try values.decodeIfPresent(Int.self, forKey: .window)
        threads = try values.decodeIfPresent([Subthread].self, forKey: .threads) ?? []
        expanded = try values.decodeIfPresent(Bool.self, forKey: .expanded) ?? false
    }
}

extension SceneFile.Mixer: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case apps, outputs, replay }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        apps = try values.decode([App].self, forKey: .apps)
        outputs = try values.decode([Output].self, forKey: .outputs)
        replay = try values.decodeIfPresent(Replay.self, forKey: .replay)
        if Set(apps.map(\.id)).count != apps.count {
            throw DecodingError.dataCorruptedError(forKey: .apps, in: values, debugDescription: "The mixer names each app once.")
        }
        if let replay, (apps.first(where: { $0.id == replay.app })?.rewind ?? 0) <= 0 {
            throw DecodingError.dataCorruptedError(forKey: .replay, in: values, debugDescription: "A replay plays an app that keeps its sound.")
        }
    }
}

extension SceneFile.Mixer.Replay: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case app, seconds, elapsed }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        app = try values.decode(String.self, forKey: .app)
        seconds = try values.decode(Double.self, forKey: .seconds)
        elapsed = try values.decodeIfPresent(Double.self, forKey: .elapsed) ?? 0
    }
}

extension SceneFile.QuickToggles: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case states, brightness, keepAwakeMinutes, pickedColor, disks, networks, asking, scanning, expanded, displays, expandedDisplay,
                                                       mirrored, nightShiftStrength, network }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        states = [:]
        for (name, on) in try values.decodeIfPresent([String: Bool].self, forKey: .states) ?? [:] {
            guard let tile = QuickTile(rawValue: name), ![.wifi, .network, .keepAwake, .brightness, .mirror].contains(tile), tile.group != .tools else {
                throw DecodingError.dataCorruptedError(forKey: .states, in: values, debugDescription: "\(name) isn't a toggle.")
            }
            states[tile] = on
        }
        brightness = try values.decodeIfPresent(Double.self, forKey: .brightness)
        keepAwakeMinutes = try values.decodeIfPresent(Int.self, forKey: .keepAwakeMinutes)
        pickedColor = try values.decodeIfPresent(HexColor.self, forKey: .pickedColor)
        disks = try values.decodeIfPresent([String].self, forKey: .disks) ?? []
        networks = try values.decodeIfPresent([WiFiNetwork].self, forKey: .networks)
        asking = try values.decodeIfPresent(String.self, forKey: .asking)
        scanning = try values.decodeIfPresent(Bool.self, forKey: .scanning) ?? false
        expanded = try values.decodeIfPresent(QuickTile.self, forKey: .expanded)
        displays = try values.decodeIfPresent([Display].self, forKey: .displays) ?? []
        expandedDisplay = try values.decodeIfPresent(String.self, forKey: .expandedDisplay)
        mirrored = try values.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        nightShiftStrength = try values.decodeIfPresent(Double.self, forKey: .nightShiftStrength)
        network = try values.decodeIfPresent(Network.self, forKey: .network)
    }
}

extension SceneFile.QuickToggles.Display: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case name, builtIn, level, ownBrightness, modes, current, defaultMode }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        builtIn = try values.decodeIfPresent(Bool.self, forKey: .builtIn) ?? false
        level = try values.decode(Double.self, forKey: .level)
        ownBrightness = try values.decodeIfPresent(Bool.self, forKey: .ownBrightness) ?? true
        modes = try values.decodeIfPresent([String].self, forKey: .modes) ?? []
        if let size = modes.first(where: { $0.range(of: "^[1-9][0-9]{0,4}x[1-9][0-9]{0,4}$", options: .regularExpression) == nil }) {
            throw DecodingError.dataCorruptedError(forKey: .modes, in: values, debugDescription: "\(size) isn't a size such as 1512x982.")
        }
        current = try values.decodeIfPresent(String.self, forKey: .current)
        defaultMode = try values.decodeIfPresent(String.self, forKey: .defaultMode)
        if let size = ([current, defaultMode].compactMap { $0 }).first(where: { !modes.contains($0) }) {
            throw DecodingError.dataCorruptedError(forKey: .modes, in: values, debugDescription: "\(size) isn't one of the modes.")
        }
    }
}

extension SceneFile.QuickToggles.Network: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case interface, address, publicAddress, download, upload, responsiveness }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        interface = try values.decode(String.self, forKey: .interface)
        address = try values.decode(String.self, forKey: .address)
        publicAddress = try values.decodeIfPresent(String.self, forKey: .publicAddress)
        let test = NetworkDetails.SpeedTest(download: try values.decodeIfPresent(Double.self, forKey: .download),
                                            upload: try values.decodeIfPresent(Double.self, forKey: .upload),
                                            responsiveness: try values.decodeIfPresent(Double.self, forKey: .responsiveness))
        speedTest = test == NetworkDetails.SpeedTest() ? nil : test
    }
}

extension WiFiNetwork: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case ssid, rssi, secure, known }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(ssid: try values.decode(String.self, forKey: .ssid), rssi: try values.decode(Int.self, forKey: .rssi),
                  secure: try values.decodeIfPresent(Bool.self, forKey: .secure) ?? true,
                  known: try values.decodeIfPresent(Bool.self, forKey: .known) ?? false)
    }
}

extension SceneFile.Mixer.App: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case id, name, volume, muted, output, boost, normalize, playing, rewind, autoMuted }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        volume = try values.decodeIfPresent(Double.self, forKey: .volume)
        muted = try values.decodeIfPresent(Bool.self, forKey: .muted)
        output = try values.decodeIfPresent(String.self, forKey: .output)
        boost = try values.decodeIfPresent(Double.self, forKey: .boost)
        normalize = try values.decodeIfPresent(Bool.self, forKey: .normalize)
        playing = try values.decodeIfPresent(Bool.self, forKey: .playing)
        rewind = try values.decodeIfPresent(Double.self, forKey: .rewind)
        autoMuted = try values.decodeIfPresent(Bool.self, forKey: .autoMuted)
    }
}

extension SceneFile.Mixer.Output: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case uid, name }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        uid = try values.decode(String.self, forKey: .uid)
        name = try values.decode(String.self, forKey: .name)
    }
}

extension SceneFile.MenuItem: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case title, key, virtualKey, glyph, modifiers, enabled, checked, submenu }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        key = try values.decodeIfPresent(String.self, forKey: .key)
        virtualKey = try values.decodeIfPresent(Int.self, forKey: .virtualKey)
        glyph = try values.decodeIfPresent(Int.self, forKey: .glyph)
        modifiers = try values.decodeIfPresent(Int.self, forKey: .modifiers) ?? 0
        if modifiers < 0 {
            throw DecodingError.dataCorruptedError(forKey: .modifiers, in: values,
                                                   debugDescription: "Modifiers are flags added up from 0.")
        }
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        checked = try values.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        submenu = try values.decodeIfPresent(Bool.self, forKey: .submenu) ?? false
    }
}

extension SceneFile.MenuBarItemSample: Decodable {
    enum CodingKeys: String, CodingKey, CaseIterable { case title, symbol, app, bundleID, identifier }

    init(from decoder: Decoder) throws {
        try decoder.rejectUnknownKeys(CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        symbol = try values.decode(String.self, forKey: .symbol)
        app = try values.decodeIfPresent(String.self, forKey: .app)
        bundleID = try values.decodeIfPresent(String.self, forKey: .bundleID)
        identifier = try values.decodeIfPresent(String.self, forKey: .identifier)
    }
}
