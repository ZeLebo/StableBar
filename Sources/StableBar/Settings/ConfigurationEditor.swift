import AppKit
import Observation

@MainActor @Observable
final class ConfigurationEditor {
    let store: BarStore
    let gallery: ThemeGallery
    var history: ConfigurationHistory { store.customizationHistory }
    var undoSteps: [ConfigurationHistory.Step] { history.undoSteps }
    var redoSteps: [ConfigurationHistory.Step] { history.redoSteps }
    private var selection: String?
    var selectedID: String? {
        get { selection }
        set {
            guard newValue != selection else { return }
            finishEditing()
            selection = newValue
            searchTarget = nil
        }
    }
    var section: CustomizationSection? = .general {
        didSet { if ![.widgets, .appearance].contains(section) { endProfileEditing() } }
    }
    var showsValueSources = false
    var editingProfile: String? {
        get { history.editingProfile }
        set { history.editingProfile = newValue }
    }
    var barItem = BarItem.widget
    /// The group Settings shows while `barItem` is `group`.
    var selectedGroup: String?
    /// Set by Rename…: the group's Name field takes focus once it shows, and clears it.
    var renameGroupRequested = false
    var appearanceTab = AppearanceTab.themes
    /// The kind of screen whose own look Appearance opens on, as Open in Appearance asks; Appearance clears it.
    var appearanceScreen: ScreenKind?
    var widgetTab = WidgetTab.content
    var groupTab = GroupTab.members
    /// Whether the bar stage shows X-Ray: whose each pill is and why each widget is in it.
    var xray = false
    var barScreen = ScreenKind.laptop
    var themeChangesEveryBar = true
    var selectedPackageID: String?
    var helpSelection = HelpSelection.questions
    /// What Help's Status shows, or nil while Help shows Questions or Send feedback.
    var diagnosticSelection: DiagnosticsSelection? {
        get { if case let .status(selection) = helpSelection { selection } else { nil } }
        set { if let newValue { helpSelection = .status(newValue) } }
    }
    /// The question whose answer Help shows open.
    var expandedQuestion: String?
    var feedback = Feedback()
    /// Whether Send feedback is posting `feedback` through the GitHub CLI. The draft stays locked until it's done, and
    /// lives here so that leaving the pane can't unlock it.
    var postingFeedback = false
    var postedIssue: URL?
    var postFailure: String?
    var selectedProfileName: String?
    var search = ""
    var searchTarget: String?
    @ObservationIgnored private let endEditing: () -> Void
    @ObservationIgnored private var endingEditing = false
    var error: String? {
        get { history.error }
        set { history.error = newValue }
    }

    init(store: BarStore, endEditing: @escaping () -> Void = { NSApp?.keyWindow?.endEditing(for: nil) }) {
        self.store = store
        gallery = ThemeGallery(store: store)
        self.endEditing = endEditing
        selection = store.configuration?.widgets.first?.id
        Task { [gallery] in await gallery.loadChoices() }
    }

    /// Commit field-editor text before changing its widget or replacing the document it edits.
    func finishEditing() {
        guard !endingEditing else { return }
        endingEditing = true
        endEditing()
        endingEditing = false
    }

    func showWidget(_ id: String) {
        guard store.configuration?.widgets.contains(where: { $0.id == id }) == true else { return }
        if selectedID == id { finishEditing() }
        searchTarget = nil
        selectedID = id
        barItem = .widget
        widgetTab = .content
        section = .widgets
    }

    /// Shows `group`, which may be one that only the own theme of `kind`'s screens has.
    func showGroup(_ group: String, on kind: ScreenKind? = nil) {
        guard hasMembers(group, on: kind) else { return }
        finishEditing()
        searchTarget = nil
        if selectedGroup != group || barItem != .group { groupTab = .members }
        selectedGroup = group
        barItem = .group
        section = .widgets
    }

    /// Puts `id` in a group as `choice` says, and shows a group it starts so its look can be chosen.
    func group(_ id: String, _ choice: WidgetGrouping.Choice) {
        let grouping = WidgetGrouping(store: store)
        let group = grouping.group(of: choice)
        error = nil
        do { change(try grouping.edits(choice, for: id)) }
        catch { self.error = errorMessage(error) }
        if error == nil, case .groupWith = choice { showGroup(group) }
    }

    /// Whether a widget of the shared bar, or of `kind`'s screens, is in `group`.
    private func hasMembers(_ group: String?, on kind: ScreenKind? = nil) -> Bool {
        guard let group, let configuration = store.configuration else { return false }
        let kinds = kind.map { [$0] } ?? ScreenKind.allCases
        return configuration.widgets.contains { $0.group == group }
            || kinds.contains { configuration.onScreen($0).widgets.contains { $0.group == group } }
    }

    func leaveGroup(_ id: String) {
        do { change(try WidgetGrouping(store: store).leaving(id)) }
        catch { self.error = errorMessage(error) }
    }

    func ungroup(_ group: String) {
        do { change(try WidgetGrouping(store: store).dissolving(group)) }
        catch { self.error = errorMessage(error) }
    }

    /// Keeps a widget out of the group whose members took it in.
    func breakOut(_ id: String) { changeGrouping { try $0.breakingOut(id) } }

    /// Lets a widget kept out of groups join the one whose members match it again.
    func rejoin(_ id: String) { changeGrouping { try $0.rejoining(id) } }

    func add(_ id: String, to group: String) { changeGrouping { try $0.adding(id, to: group) } }

    /// Pauses or resumes the members of the selected theme's groups, as an edit of that theme.
    func setThemeGrouping(_ enabled: Bool) { changeGrouping { try $0.settingThemeMembers(enabled) } }

    /// Makes one of the selected theme's groups yours, under every theme, and shows the group it becomes.
    func adopt(_ group: String) {
        let member = store.configuration?.widgets.first { $0.group == group }?.id
        if changeGrouping({ try $0.adopting(group: group) }) { showGroup(of: member) }
    }

    /// Takes back how the selected theme's edits change its grouping, or only who is in `group`, keeping its other edits.
    func resetThemeGrouping(group: String? = nil) { changeGrouping { try $0.resettingThemeGrouping(group: group) } }

    /// Makes every group of the selected theme that holds widgets yours, and pauses the theme's grouping.
    func adoptAllThemeGroups() { changeGrouping { try $0.adoptingAllThemeGroups() } }

    func updateMembers(of group: String, to selectors: [WidgetGroupMember]) {
        changeGrouping { try $0.updatingMembers(of: group, to: selectors) }
    }

    /// Starts a group of `ids`, as Group Selected does, and shows it so its look can be chosen.
    func createGroup(with ids: [String], at position: WidgetPosition? = nil) {
        let grouping = WidgetGrouping(store: store)
        let group = grouping.group(of: .groupWith(ids.first ?? ""))
        if changeGrouping(using: grouping, { try $0.creatingGroup(with: ids, at: position) }) { showGroup(group) }
    }

    /// Starts a group of `other` and `id`, as dropping `id` on `other` does, and shows it so its look can be chosen.
    func fuse(_ id: String, with other: String) {
        if changeGrouping({ try $0.fusing(id, with: other) }) { showGroup(of: other) }
    }

    func merge(_ source: String, from: WidgetPosition? = nil, into target: String, at position: WidgetPosition? = nil,
               on kind: ScreenKind? = nil) {
        var members: [String]?
        var position = position
        if let kind, let configuration = store.configuration, configuration.screenLayouts[kind.rawValue] != nil {
            // That screen's layout places the pills, so the pill dragged there moves, and the shared layout keeps its
            // positions apart from those a group's members must share.
            let screen = configuration.onScreen(kind)
            let perPosition = screen.groups[source]?.hasPillPerPosition == true
            members = screen.widgets.filter { $0.group == source && (!perPosition || from == nil || $0.position == from) }.map(\.id)
            position = nil
        }
        if changeGrouping({ try $0.merging(source, from: from, into: target, at: position, members: members) }) { showGroup(target) }
    }

    /// Takes `id` out of its group and puts it before `anchor` in `position`, in one Undo step, as dropping it outside its
    /// pill does.
    func breakOutAndMove(_ id: String, to position: WidgetPosition, before anchor: String?, on kind: ScreenKind? = nil) {
        changeGrouping { grouping in
            try WidgetSetup(store: store).editsPlacing(id, inGroup: nil, at: position, before: anchor, on: kind, after: try grouping.leaving(id))
        }
    }

    /// Puts `id` in `group` before `anchor`, or after its last member, in one Undo step, as dropping it in the pill does.
    /// `position` names the pill of a group with one in each position; else the group's own position counts.
    func joinAndPlace(_ id: String, group: String, at position: WidgetPosition? = nil, before anchor: String?, on kind: ScreenKind? = nil) {
        let shown = (kind.flatMap { store.configuration?.onScreen($0) } ?? store.configuration)?.widgets ?? []
        guard let target = position ?? shown.first(where: { $0.group == group && $0.id != id })?.position
                ?? shown.first(where: { $0.id == id })?.position else { return }
        let setup = WidgetSetup(store: store)
        // A screen with its own layout leaves the widget where the shared layout has it.
        let shared = kind.map { !setup.hasOwnLayout($0) } ?? true
        changeGrouping { grouping in
            try setup.editsPlacing(id, inGroup: group, at: target, before: anchor, on: kind,
                                   after: try grouping.adding(id, to: group, at: shared ? target : nil))
        }
    }

    /// Does what dropping `subject` does, on `kind`'s bar.
    func perform(_ action: GroupDragStateMachine.DropAction, subject: GroupDragStateMachine.Subject, on kind: ScreenKind) {
        switch action {
        case let .reorderInside(id, group, before): reorder(id, inGroup: group, before: before, on: kind)
        case let .joinGroup(id, group, position, before): joinAndPlace(id, group: group, at: position, before: before, on: kind)
        case let .fuseNewGroup(id, other): fuse(id, with: other)
        case let .breakOut(id, _, position, before): breakOutAndMove(id, to: position, before: before, on: kind)
        case let .moveStandalone(id, position, before): move(id, to: position, before: before, on: kind)
        case let .moveGroup(group, position, before):
            // Moving a member moves its pill: for a group with one in each position, the pill that was dragged.
            let from: WidgetPosition? = if case let .group(_, from) = subject { from } else { nil }
            let members = store.configuration?.onScreen(kind).widgets.filter { $0.group == group } ?? []
            if let first = members.first(where: { $0.position == from }) ?? members.first {
                move(first.id, to: position, before: before, on: kind)
            }
        case let .mergeGroups(source, from, target, position): merge(source, from: from, into: target, at: position, on: kind)
        }
    }

    private func move(_ id: String, to position: WidgetPosition, before anchor: String?, on kind: ScreenKind) {
        error = nil
        do { try WidgetSetup(store: store).move(id, to: position, before: anchor, on: kind) }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    private func showGroup(of member: String?) {
        if let group = store.configuration?.widgets.first(where: { $0.id == member })?.group { showGroup(group) }
    }

    /// Moves `id` before `anchor` among its group's members, on `kind`'s own layout when it has one.
    func reorder(_ id: String, inGroup group: String, before anchor: String?, on kind: ScreenKind? = nil) {
        do { change(try WidgetSetup(store: store).editsReordering(id, inGroup: group, before: anchor, on: kind)) }
        catch { self.error = errorMessage(error) }
    }

    func moveInGroup(_ id: String, by delta: Int, on kind: ScreenKind? = nil) {
        do { change(try WidgetSetup(store: store).editsMovingInGroup(id, by: delta, on: kind)) }
        catch { self.error = errorMessage(error) }
    }

    @discardableResult
    private func changeGrouping(_ edits: (WidgetGrouping) throws -> [ConfigurationEdit]) -> Bool {
        changeGrouping(using: WidgetGrouping(store: store), edits)
    }

    /// Saves what `edits` returns as one Undo step, and shows why it can't.
    @discardableResult
    private func changeGrouping(using grouping: WidgetGrouping, _ edits: (WidgetGrouping) throws -> [ConfigurationEdit]) -> Bool {
        error = nil
        do { change(try edits(grouping)) }
        catch { self.error = errorMessage(error) }
        return error == nil
    }

    func startRenaming(_ group: String) {
        showGroup(group)
        // A group only a screen's own theme has shows no name field, which would take the request on to the next group.
        renameGroupRequested = barItem == .group && selectedGroup == group && store.configuration?.groups[group] != nil
    }

    /// Names `group`, or removes its name when `name` is blank. The name isn't part of the look, so it's saved for every
    /// theme rather than as an edit of the selected one.
    func renameGroup(_ group: String, to name: String) {
        // The field saves when it loses focus, which can come after Ungroup or Undo took the group away.
        guard let current = store.configuration?.groups[group],
              store.configuration?.widgets.contains(where: { $0.group == group }) == true else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            change([ConfigurationEdit(action: .groups, properties: [group: .object(["name": .string(name)])])])
            return
        }
        guard current.name != nil else { return }
        // A name another layer gives the group, such as an included file or the bar under a profile, needs a `null` here.
        let mainFile = store.configurationStore.configurationURL.standardizedFileURL.path
        let elsewhere = store.contributions["groups.\(group).name"]?.contains {
            $0.value != .null && ($0.origin.file != mainFile || $0.origin.profile != editingProfile)
        } == true
        change([elsewhere ? ConfigurationEdit(action: .groups, properties: [group: .object(["name": .null])])
                          : ConfigurationEdit(action: .unset, properties: ["groups": .object([group: .object(["name": .null])])])])
    }

    func showPackage(_ id: String) {
        finishEditing()
        searchTarget = nil
        selectedPackageID = id
        section = .packages
    }

    func reset(_ widget: WidgetConfiguration) {
        let keys = definedInMainFile(widget)
            ? ["style", "background", "popupBackground", "tooltipBackground", "role", "rules", "transition", "animation", "tooltip", "onClick", "open", "actions", "expandOnHover", "displayMode", "openOnHover", "rightClickInMenuBar", "shown", "hidden", "columns", "tiles", "format", "timeZone", "weekNumbers", "workspace", "click"]
            : WidgetConfiguration.CodingKeys.allCases.map(\.stringValue).filter { !["id", "position", "display", "enabled", "group", "autoGroup"].contains($0) }
        let main = (try? store.configurationStore.editedMainDocument(replaying: store.configurationStore.customizationEdits)) ?? [:]
        let themed = ThemeEdits.editedThemes(in: main).sorted().compactMap { theme in
            let edits = ThemeEdits(main: main, themeID: theme)
            return edits.removal(of: edits.widgetChanges(widget.id))
        }
        change([ConfigurationEdit(action: .unset, id: widget.id, properties: Dictionary(uniqueKeysWithValues: keys.map { ($0, .null) }))]
               + themed)
    }

    func definedInMainFile(_ widget: WidgetConfiguration) -> Bool {
        store.origins["widgets.\(widget.id).id"]?.file == store.configurationStore.configurationURL.standardizedFileURL.path
    }

    func canRemove(_ widget: WidgetConfiguration) -> Bool {
        store.widgetPackageIDs[widget.id] != nil || definedInMainFile(widget)
    }

    func troubleshoot(_ id: String) {
        finishEditing()
        searchTarget = nil
        diagnosticSelection = .widget(id)
        section = .help
    }

    func showCrashes() {
        finishEditing()
        searchTarget = nil
        diagnosticSelection = .crashes
        section = .help
    }

    func showStatus() {
        finishEditing()
        searchTarget = nil
        diagnosticSelection = .overview
        section = .help
    }

    func showFeedback() {
        finishEditing()
        searchTarget = nil
        helpSelection = .feedback
        section = .help
    }

    func showQuestion(_ id: String) {
        expandedQuestion = id
        helpSelection = .questions
    }

    func showProfile(_ name: String) {
        finishEditing()
        searchTarget = nil
        selectedProfileName = name
        section = .profiles
    }

    func editBar(for profile: String) {
        finishEditing()
        do {
            try history.flush()
            guard try store.configurationStore.customizationProfiles().contains(where: { $0.name == profile }) else {
                throw CommandFailure(message: "Save command-line changes before editing this profile.")
            }
            editingProfile = profile
            store.configurationStore.previewProfile(profile)
            if section != .appearance { section = .widgets }
            keepSelection()
        } catch { self.error = errorMessage(error) }
    }

    func endProfileEditing() {
        guard editingProfile != nil else { return }
        finishEditing()
        store.configurationStore.flushCustomization()
        editingProfile = nil
        store.configurationStore.previewProfile(nil)
        keepSelection()
    }

    func showSetting(_ result: SettingsSearchResult) {
        finishEditing()
        search = ""
        searchTarget = result.id
        section = result.section
    }

    var selected: [String: ConfigurationValue] {
        selectedID.map { properties(for: $0) } ?? [:]
    }

    var selectedStyle: [String: ConfigurationValue] {
        selectedID.map { style(for: $0) } ?? [:]
    }

    func properties(for id: String) -> [String: ConfigurationValue] {
        guard case let .array(widgets) = store.effectiveDocument["widgets"] else { return [:] }
        for case let .object(widget) in widgets where widget["id"] == .string(id) { return widget }
        return [:]
    }

    func style(for id: String) -> [String: ConfigurationValue] {
        guard let configuration = store.configuration,
              let widget = configuration.widgets.first(where: { $0.id == id }) else { return [:] }
        let style = resolveStyle([configuration.defaults, configuration.roleStyle(widget.role), configuration.groupStyle(of: widget), widget.style])
        if case let .object(properties) = style.configurationValue { return properties }
        return [:]
    }

    func change(_ edit: ConfigurationEdit, everyBar: Bool = false) {
        if edit.action == .remove { finishEditing() }
        do { try history.change(edit, everyBar: everyBar) }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    /// Related edits, saved together with one Undo step. A field that saves as it's typed in passes `endingEditing`
    /// false, so it keeps the keyboard.
    func change(_ edits: [ConfigurationEdit], everyBar: Bool = false, endingEditing: Bool = true) {
        if endingEditing { finishEditing() }
        do { try history.change(edits, everyBar: everyBar) }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    func set(_ properties: [String: ConfigurationValue]) {
        guard let selectedID else { return }
        set(properties, for: selectedID)
    }

    func set(_ properties: [String: ConfigurationValue], for id: String) {
        var current = self.properties(for: id)
        var style = style(for: id)
        if case let .object(changes) = properties["style"] {
            for key in changes.keys {
                let property = store.propertySources(path: "widgets.\(id).style", key: key, defaultsPath: "defaults",
                                                     widgetID: id, values: style)
                if let saved = property.saved { style[key] = saved.resolvedValue ?? saved.value }
            }
        }
        current["style"] = .object(style)
        if case let .object(changes) = properties["workspace"] {
            var workspace = (try? store.configuration?.workspaceDefaults.mergedProperties(current["workspace"])) ?? [:]
            for (key, change) in changes {
                if case let .object(nested) = change, !nested.isEmpty {
                    var values = (try? workspace[key]?.decoded([String: ConfigurationValue].self)) ?? [:]
                    for name in nested.keys {
                        let property = store.propertySources(path: "widgets.\(id).workspace.\(key)", key: name,
                            defaultsPath: "workspaceDefaults.\(key)", widgetID: id, values: values)
                        if let saved = property.saved { values[name] = saved.resolvedValue ?? saved.value }
                    }
                    workspace[key] = .object(values)
                } else {
                    let property = store.propertySources(path: "widgets.\(id).workspace", key: key,
                        defaultsPath: "workspaceDefaults", widgetID: id, values: workspace)
                    if let saved = property.saved { workspace[key] = saved.resolvedValue ?? saved.value }
                }
            }
            current["workspace"] = .object(workspace)
        }
        let previous = ConfigurationValue.object(current)
        if ConfigurationValue.object(properties).overriding(previous) == previous {
            error = nil
            return
        }
        changeLook(ConfigurationEdit(action: .set, id: id, properties: properties))
    }

    func setProvider(_ properties: [String: ConfigurationValue], for widget: WidgetConfiguration) {
        let name = widget.providerName!
        let provider = store.configuration!.providers[name]!
        var changes = properties
        changes["type"] = .string(provider.type)
        let configured = try! store.effectiveDocument["providers"]?.decoded([String: ConfigurationValue].self)
        if provider.type == "system", configured?[name] == nil {
            changes["interval"] = changes["interval"] ?? .number(provider.interval)
            changes["processes"] = changes["processes"] ?? .number(Double(provider.processes))
        }
        change(ConfigurationEdit(action: .providers, properties: [name: .object(changes)]))
    }

    func replaceProperties(_ properties: [String: ConfigurationValue]) {
        var current = selected
        current["id"] = nil
        set(changedProperties(from: current, to: properties))
    }

    func setProfileCondition<Value: Equatable>(_ name: String, _ key: WritableKeyPath<ProfileConditions, Value?>,
                                               value: Value?, control: String) {
        do { try history.setProfileCondition(name, key, value: value, control: control) }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    func addProfile(name: String) {
        setProfile(ConfigurationProfile(name: name, when: nil, configuration: [:]))
    }

    func setProfile(_ profile: ConfigurationProfile) {
        do {
            let current = store.profiles.first { $0.name == profile.name }
            if current != nil, try !store.configurationStore.customizationProfiles().contains(where: { $0.name == profile.name }) {
                throw CommandFailure(message: "Save command-line changes before editing this profile.")
            }
            let changes = try profileChanges(from: current, to: profile)
            if changes.isEmpty { error = nil; return }
            change(ConfigurationEdit(action: .profiles, profiles: [changes]))
        } catch { self.error = errorMessage(error) }
    }

    func setProfileConfiguration(name: String, configuration: [String: ConfigurationValue]) {
        do {
            error = nil
            store.configurationStore.flushCustomization()
            guard try store.configurationStore.customizationProfiles().contains(where: { $0.name == name }),
                  var profile = store.profiles.first(where: { $0.name == name }) else {
                throw CommandFailure(message: "Save command-line changes before editing this profile.")
            }
            let current = profile
            profile.configuration = configuration
            let changes = try profileChanges(from: current, to: profile)
            if changes.isEmpty { return }
            change(ConfigurationEdit(action: .profiles, profiles: [changes]))
        } catch { self.error = errorMessage(error) }
    }

    enum ProfileRemoval { case delete, removeChanges, unavailable }

    /// What removing the main file's entry for a profile does: a profile that a theme, package or include also defines
    /// stays with the values set there.
    func profileRemoval(_ name: String) -> ProfileRemoval {
        guard (try? mainFileDefinesProfile(name)) == true else { return .unavailable }
        let main = store.configurationStore.configurationURL.standardizedFileURL.path
        return store.configurationStore.profileFiles[name]?.contains { $0 != main } == true ? .removeChanges : .delete
    }

    func deleteProfile(_ name: String) {
        endProfileEditing()
        do {
            error = nil
            store.configurationStore.flushCustomization()
            guard try store.configurationStore.customizationProfiles().contains(where: { $0.name == name }) else {
                throw CommandFailure(message: "Save command-line changes before editing this profile.")
            }
            let removal = profileRemoval(name)
            guard removal != .unavailable else {
                throw CommandFailure(message: "This profile comes from your theme, a package or an included file. Turn it off instead.")
            }
            var properties: [String: ConfigurationValue] = ["profiles": .object([name: .null])]
            // A pin that names a missing profile fails to load.
            if removal == .delete, try store.configurationStore.editedMainDocument(replaying: store.configurationStore.customizationEdits)["profile"] == .string(name) {
                properties["profile"] = .null
            }
            change(ConfigurationEdit(action: .unset, properties: properties))
            if error == nil, removal == .delete, selectedProfileName == name { selectedProfileName = nil }
        } catch { self.error = errorMessage(error) }
    }

    private func mainFileDefinesProfile(_ name: String) throws -> Bool {
        try store.configurationStore.editedMainDocument(replaying: store.configurationStore.customizationEdits)["profiles"]?
            .decoded([[String: ConfigurationValue]].self).contains { $0["name"] == .string(name) } == true
    }

    func undo() {
        finishEditing()
        do { try history.undo() }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    func redo() {
        finishEditing()
        do { try history.redo() }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    func saveCommandLineChanges() {
        do { try history.saveCommandLineChanges() }
        catch { self.error = errorMessage(error) }
    }

    func discardCommandLineChanges() {
        finishEditing()
        do { try history.discardCommandLineChanges() }
        catch { self.error = errorMessage(error) }
        keepSelection()
    }

    func keepSelection() {
        if store.configuration?.widgets.contains(where: { $0.id == selectedID }) != true {
            selectedID = store.configuration?.widgets.first?.id
        }
        if barItem == .group, !hasMembers(selectedGroup) {
            barItem = .widget
        }
    }
}

func profileChanges(from current: ConfigurationProfile?, to edited: ConfigurationProfile) throws -> [String: ConfigurationValue] {
    let values = try JSONDecoder().decode([String: ConfigurationValue].self, from: JSONEncoder().encode(edited))
    let previous = try current.map {
        try JSONDecoder().decode([String: ConfigurationValue].self, from: JSONEncoder().encode($0))
    } ?? [:]
    var changes = changedProperties(from: previous, to: values)
    if !changes.isEmpty { changes["name"] = .string(edited.name) }
    return changes
}

private func changedProperties(from current: [String: ConfigurationValue], to edited: [String: ConfigurationValue]) -> [String: ConfigurationValue] {
    var changes: [String: ConfigurationValue] = [:]
    for (key, value) in edited where current[key] != value {
        if case let .object(old) = current[key], case let .object(new) = value {
            changes[key] = .object(changedProperties(from: old, to: new))
        } else {
            changes[key] = value
        }
    }
    for key in current.keys where edited[key] == nil { changes[key] = .null }
    return changes
}
