import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum BarItem {
    case bar, widget, group
}

enum WidgetTab: CaseIterable {
    case content, style, behavior

    var title: String {
        switch self {
        case .content: "Content"
        case .style: "Style"
        case .behavior: "Behavior"
        }
    }
}

private extension WidgetTransition {
    var title: String {
        switch self {
        case .none: "None"
        case .fade: "Fade"
        case .roll: "Roll"
        case .numeric: "Numeric"
        }
    }
}

struct BarInspector: View {
    @Bindable var editor: ConfigurationEditor
    let screen: ScreenKind
    @Environment(\.fixedDate) private var fixedDate
    let kinds: [ScreenKind]
    let names: [String: String]
    let provenance: GroupProvenance
    let source: (WidgetConfiguration) -> PackageOrigin
    let useSharedBar: (ScreenSetup) -> Void
    let remove: (String) -> Void
    @Binding var scrollPositions: [String: String]
    @State private var fontFamilies: [String] = []
    @State private var customClockFormat = false
    @State private var json = ""
    @State private var editingJSON = false
    @State private var webPage = ""
    @State private var editingWebPage = false
    @State private var clickError: String?
    @State private var explainingSetup = false
    @State private var resetting: WidgetConfiguration?
    /// The docked app whose window settings show, by its `app`.
    @State private var dockedAppOptions: String?
    private var store: BarStore { editor.store }

    var body: some View {
        let widget = editor.barItem == .widget ? store.configuration?.onScreen(screen).widgets.first { $0.id == editor.selectedID } : nil
        let group = editor.barItem == .group ? editor.selectedGroup.flatMap { store.configuration?.onScreen(screen).groups[$0] != nil ? $0 : nil } : nil
        let studio = group.map { GroupStudio(editor: editor, group: $0, screen: screen, names: names, provenance: provenance) }
        let key = widget.map { "widget/\($0.id)/\(editor.widgetTab)" } ?? group.map { "group/\($0)/\(editor.groupTab)" }
            ?? "bar"
        VStack(spacing: 0) {
            Group {
                if let widget {
                    widgetHeader(widget)
                } else if let studio {
                    GroupInspectorHeader(editor: editor, studio: studio)
                } else {
                    header(Image(systemName: "display.2").font(.system(size: 18)), title: "Screens") { Text("Shared or per-screen bar") }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 14)
            if widget != nil {
                SettingsSegments(selection: $editor.widgetTab, options: WidgetTab.allCases.map { ($0, $0.title) })
                    .frame(maxWidth: 330)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            } else if group != nil {
                SettingsSegments(selection: $editor.groupTab, options: GroupTab.allCases.map { ($0, $0.title) })
                    .frame(maxWidth: 330)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if let widget {
                        widgetPanel(widget)
                    } else if let studio {
                        GroupInspectorPanel(editor: editor, studio: studio)
                    } else {
                        barPanel
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 24)
            }
            .scrollPosition(id: Binding(get: { scrollPositions[key] }, set: { scrollPositions[key] = $0 }), anchor: .top)
            .id(key)
        }
        .task {
            fontFamilies = NSFontManager.shared.availableFontFamilies
            editor.gallery.contextChanged()
        }
        .onChange(of: store.effectiveDocument) { _, _ in editor.gallery.contextChanged() }
        .onChange(of: editor.selectedID) {
            customClockFormat = false
            clickError = nil
        }
        .sheet(isPresented: $editingJSON) {
            JSONSheet(title: "\(names[editor.selectedID ?? ""] ?? "Widget") as JSON", text: json,
                      apply: { editor.replaceProperties($0); return editor.error }, close: { editingJSON = false })
        }
        .sheet(isPresented: $editingWebPage) { webPageSheet }
        .confirmationDialog("Reset \(resetting.map { names[$0.id] ?? $0.id } ?? "")?",
                            isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }), presenting: resetting) { widget in
            Button("Reset") { editor.reset(widget) }
        } message: { widget in
            if case .quickToggles = widget.content, editor.definedInMainFile(widget) {
                Text("Its tiles go back to the standard ones in their order, and its style, role, rules, transition, tooltip and click action to the defaults. Where it sits stays.")
            } else {
                Text(editor.definedInMainFile(widget)
                     ? "Its style, role, rules, transition, tooltip, click action, format and workspace options go back to the defaults. What it shows and where it sits stay."
                     : "Everything you changed goes back to how its package or imported file defines it. Where it sits and the screens it shows on stay.")
            }
        }
    }


    private func header<Icon: View, Subtitle: View>(_ icon: Icon, title: String, @ViewBuilder subtitle: () -> Subtitle) -> some View {
        HStack(spacing: 10) {
            icon
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                HStack(spacing: 6) { subtitle() }.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func widgetHeader(_ widget: WidgetConfiguration) -> some View {
        HStack(spacing: 10) {
            header(Image(systemName: widget.content.symbol).font(.system(size: 18)), title: names[widget.id] ?? widget.id) {
                Text(typeName(widget))
                PackageOriginBadge(source: source(widget))
                groupChip(widget)
            }
            Text("Shows on").font(.system(size: 12)).foregroundStyle(.secondary)
            Menu {
                WidgetScreensMenu(store: store, widget: widget, screen: screen) { editor.set($0, for: widget.id) }
            } label: {
                Text(store.screensTitle(for: widget))
            }
            .fixedSize()
            .help("Choose the screens this widget shows on")
            moreMenu(widget)
        }
    }

    /// The group the widget is in, as a chip that opens it, or that it broke out of one.
    @ViewBuilder private func groupChip(_ widget: WidgetConfiguration) -> some View {
        let groups = store.configuration?.onScreen(screen).groups ?? [:]
        if let group = widget.group {
            let origin = GroupOrigin(provenance.groups[group])
            Button { editor.showGroup(group, on: screen) } label: {
                HStack(spacing: 3) {
                    Image(systemName: WidgetGrouping.symbol).font(.system(size: 8.5, weight: .semibold))
                    Text(WidgetGroupConfiguration.title(of: group, in: groups))
                    if origin.isTheme, let theme = origin.themeName { Text("· \(theme)").foregroundStyle(origin.tint.opacity(0.8)) }
                    Image(systemName: "arrow.up.forward").font(.system(size: 7.5, weight: .bold))
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(origin.tint)
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(origin.tint.opacity(0.13), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Open the group “\(WidgetGroupConfiguration.title(of: group, in: groups))”")
        } else if case let .brokenOut(from, _)? = provenance.memberships[widget.id] {
            Text("Broken out of \(WidgetGroupConfiguration.title(of: from, in: groups))")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 17)
                .overlay(Capsule().pixelBorder(SettingsPalette.groupBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .fixedSize()
        }
    }

    private func moreMenu(_ widget: WidgetConfiguration) -> some View {
        Menu {
            Button("Edit as JSON…") {
                var properties = editor.properties(for: widget.id)
                properties["id"] = nil
                json = (try? String(decoding: configurationData(properties), as: UTF8.self)) ?? "{}"
                editingJSON = true
            }
            Button("Copy widget ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(widget.id, forType: .string)
            }
            Divider()
            Section("Advanced") {
                Picker("Presentation role", selection: Binding(get: { widget.role?.rawValue ?? "" }, set: {
                    if $0 != (widget.role?.rawValue ?? "") { editor.set(["role": $0.isEmpty ? .null : .string($0)], for: widget.id) }
                })) {
                    Text("None").tag("")
                    // The slider role styles slider blocks, not a whole widget.
                    ForEach(PresentationRole.allCases.filter { $0 != .slider || widget.role == .slider }, id: \.rawValue) {
                        Text($0.rawValue.capitalized).tag($0.rawValue)
                    }
                }
                if widget.drawsTransitions {
                    Picker("Transition", selection: string("transition", for: widget,
                                                            fallback: (store.configuration?.bar.motion.transition ?? .none).rawValue)) {
                        ForEach(WidgetTransition.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                }
                Button("Troubleshoot…") { editor.troubleshoot(widget.id) }
            }
            Divider()
            Button("Reset widget…") { resetting = widget }
            Button("Remove from bar", role: .destructive) { remove(widget.id) }
                .disabled(!editor.canRemove(widget))
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }


    @ViewBuilder private var barPanel: some View {
        SettingsCallout(systemImage: "paintpalette", text: Text("The bar’s position, size, colors and Liquid Glass are in Appearance.")) {
            Button("Open Appearance") {
                editor.appearanceTab = .bar
                editor.section = .appearance
            }
            .controlSize(.small)
        }
        if let setup = store.configurationStore.screenSetup {
            let ownsBar = store.configurationStore.configurationURL != store.configurationStore.sharedConfigurationURL
            let screens = kinds.map(\.name).joined(separator: " + ")
            SettingsGroup("These screens") {
                SettingRow(title: ownsBar ? "\(screens) \(setup.kinds.count == 1 ? "has its" : "have their") own bar"
                                          : "\(screens) \(setup.kinds.count == 1 ? "uses" : "use") the shared bar",
                           hint: "Each set of connected screens can have its own widgets, theme and size.") {
                    Button(ownsBar ? "Manage…" : "Give them their own bar…") { explainingSetup = true }
                        .controlSize(.small)
                        .popover(isPresented: $explainingSetup, arrowEdge: .bottom) {
                            ScreenSetupPopover(editor: editor, setup: setup, title: screens) {
                                explainingSetup = false
                                useSharedBar($0)
                            }
                        }
                }
            }
        }
    }


    @ViewBuilder private func stylePanel(_ style: StyleFields, widget: WidgetConfiguration) -> some View {
        if editor.editingProfile == nil {
            styleState(widget)
        }
        SettingsGroup("Colors") {
            LightDarkHeader()
            style.color("Text color", "foreground")
            let configuration = store.configuration!.onScreen(screen)
            let defaults = configuration.popupDefaults.popupStyle(over: configuration.defaults)
            let popup = widgetPopup(widget, store: store)
            let backgrounds = StyleFields(store: store, path: "widgets.\(widget.id)", widgetID: widget.id, values: [
                "background": resolveStyle([configuration.defaults, configuration.roleStyle(widget.role), widget.barStyle]).background?.configurationValue ?? .null,
                "popupBackground": (popup?.baseStyle(widget: widget, defaults: defaults)
                    ?? resolveStyle([defaults, widget.style, WidgetStyle(background: widget.popupBackground)])).background?.configurationValue ?? .null,
                "tooltipBackground": widget.tooltipStyle.inheriting(defaults).background?.configurationValue ?? .null
            ], set: { editor.set($0, for: widget.id) },
                unset: { editor.changeLook(ConfigurationEdit(action: .unset, id: widget.id, properties: $0)) })
            backgrounds.color("Widget background", "background")
            backgrounds.color("Popup background", "popupBackground")
            backgrounds.color("Tooltip background", "tooltipBackground")
            style.hoverBackground("Hover background")
            style.color("Border color", "borderColor")
            style.color("Accent", "accent")
            style.choice("App icons", "appIcons", choices: AppIcons.allCases.map(\.rawValue), default: AppIcons.color.rawValue)
        }
        SettingsGroup("Text") {
            style.font(fontFamilies)
            style.weight()
            style.number("Text size", "fontSize", default: 13, in: 6...40, slider: true)
        }
        SettingsGroup("Padding and corners") {
            style.padding(default: 10, 6)
            style.number("Corner radius", "cornerRadius", default: 14, in: 0...40, slider: true)
            style.number("Border width", "borderWidth", default: 0, in: 0...6, step: 0.5)
        }
        if widget.drawsMenuBarItems {
            SettingsGroup("Menu bar items") {
                StyleFields(store: store, path: style.path, widgetID: widget.id, values: widget.style.spacing.map { ["spacing": .number($0)] } ?? [:],
                            set: style.set, unset: style.unset)
                    .number("Space between icons", "spacing", default: 14, in: 0...30, slider: true)
            }
        }
        if widget.content == .workspaces {
            SettingsGroup("Workspaces") {
                WorkspacePresentationFields(store: store, path: "widgets.\(widget.id).workspace", defaultsPath: "workspaceDefaults", widgetID: widget.id,
                    values: (try? store.configuration?.workspaceDefaults.mergedProperties(editor.properties(for: widget.id)["workspace"])) ?? [:],
                    set: { editor.set(["workspace": .object($0)], for: widget.id) },
                    unset: { editor.change(ConfigurationEdit(action: .unset, id: widget.id, properties: ["workspace": .object($0)])) })
            }
        }
    }

    private func styleState(_ widget: WidgetConfiguration) -> some View {
        let own = editor.ownStyle(of: widget)
        let count = own.everyTheme + own.onTheme
        let theme = editor.selectedTheme.name
        let state = if own.onTheme > 0 {
            Text("\(Text("Own style on \(theme)").fontWeight(.semibold)) \(Text("· \(count) \(count == 1 ? "change" : "changes")").foregroundStyle(.secondary))")
        } else if count > 0 {
            Text("\(Text("Own style").fontWeight(.semibold)) \(Text("· \(count) \(count == 1 ? "value" : "values")").foregroundStyle(.secondary))")
        } else {
            Text("Follows \(theme)").foregroundStyle(.secondary)
        }
        return HStack(spacing: 10) {
            Image(systemName: count > 0 ? "pencil" : "paintbrush").foregroundStyle(count > 0 ? Color.teal : Color.secondary)
            state
            Spacer(minLength: 8)
            if count > 0 {
                Button("Reset style") { editor.resetStyle(of: widget) }.controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 42)
        .settingsCard()
        .padding(.top, 12)
    }


    @ViewBuilder private func widgetPanel(_ widget: WidgetConfiguration) -> some View {
        if !screen.shows(widget.display, among: NSScreen.screens.map(BarDisplay.init), activeID: store.appWatcher.activeDisplayID) {
            SettingsCallout(systemImage: "eye.slash", text: Text("Not shown on \(screen.phrase).")) {
                Button("Show here") { editor.setWidget(widget, shown: true, on: screen) }.controlSize(.small)
            }
            .padding(.top, 12)
        }
        let status = store.widgetScripts.widgetStatus(for: widget)
        if status.needsAttention {
            SettingsCallout(systemImage: status.symbol, text: Text("**\(status.title).** \(status.detail)")) {
                Button("Troubleshoot…") { editor.troubleshoot(widget.id) }.controlSize(.small)
            }
            .padding(.top, 12)
        }
        switch editor.widgetTab {
        case .content: contentPanel(widget)
        case .style:
            stylePanel(StyleFields(store: store, path: "widgets.\(widget.id).style", defaultsPath: "defaults", widgetID: widget.id,
                                   values: editor.style(for: widget.id), set: { editor.set(["style": .object($0)], for: widget.id) },
                                   unset: { editor.changeLook(ConfigurationEdit(action: .unset, id: widget.id, properties: ["style": .object($0)])) }),
                       widget: widget)
        case .behavior: behaviorPanel(widget)
        }
    }

    @ViewBuilder private func contentPanel(_ widget: WidgetConfiguration) -> some View {
        if let name = widget.providerName, let type = store.configuration?.providers[name]?.type,
           let source = ["battery": "percent", "audio": "volume", "system": "cpu", "disk": "disk"][type] {
            let layout = editor.properties(for: widget.id)["layout"]
            let metrics = type == "system" ? WidgetSystemMetrics.current(layout) : nil
            let sources = metrics?.sources ?? [source]
            let current = WidgetMetricDisplay.current(layout, sources: sources)
            SettingsGroup("Display") {
                if let metrics, current != .custom {
                    SettingRow(title: "Shows") {
                        Picker("Shows", selection: Binding(get: { metrics }, set: { metrics in
                            editor.set(["layout": current.layout(for: metrics.sources)!], for: widget.id)
                        })) {
                            ForEach(WidgetSystemMetrics.allCases, id: \.self) { metrics in
                                Text(metrics.title).tag(metrics)
                            }
                        }
                        .labelsHidden().frame(width: 180)
                    }
                }
                SettingRow(title: "Show") {
                    Picker("Show", selection: Binding(get: { current }, set: { choice in
                        if let layout = choice.layout(for: sources) { editor.set(["layout": layout], for: widget.id) }
                    })) {
                        ForEach(WidgetMetricDisplay.choices(for: source).filter { $0 != .custom || current == .custom }, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .labelsHidden().frame(width: 180)
                }
            }
        }
        let layoutChoices: [WidgetLayoutChoice]? = if case .clock = widget.content { WidgetLayoutChoice.clock }
            else if let name = widget.providerName, store.configuration?.providers[name]?.type == "calendar" { WidgetLayoutChoice.calendar }
            else { nil }
        if let layoutChoices {
            let tokens = (try? store.effectiveDocument["tokens"]?.decoded([String: ConfigurationValue].self)) ?? [:]
            let current = WidgetLayoutChoice.current(editor.properties(for: widget.id)["layout"], in: layoutChoices, tokens: tokens)
            SettingsGroup("Display") {
                SettingRow(title: "Show") {
                    Picker("Show", selection: Binding(get: { current?.title ?? "" }, set: { title in
                        if let choice = layoutChoices.first(where: { $0.title == title }) { editor.set(["layout": choice.layout], for: widget.id) }
                    })) {
                        ForEach(layoutChoices, id: \.title) { choice in
                            Text(choice.title).tag(choice.title)
                        }
                        if current == nil { Text("Custom layout").tag("") }
                    }
                    .labelsHidden().frame(width: 180)
                }
            }
        }
        if let packageID = store.widgetPackageIDs[widget.id], !store.builtInWidgetIDs.contains(widget.id) {
            SettingsCallout(systemImage: source(widget).symbol,
                            text: Text("Settings from the **\(store.widgetPackageNames[widget.id] ?? packageID)** package, shared by its widgets.")) {
                Button("Open package") { editor.showPackage(packageID) }.controlSize(.small)
            }
            .padding(.top, 12)
            SettingsGroup("Package settings") {
                WidgetPackageSettings(store: store, packageID: packageID) { editor.showPackage(packageID) }.groupRow()
            }
            if let apps = widget.dockedApps { dockedAppsGroup(widget, apps: apps) }
            iconGroup(widget)
        } else {
            switch widget.content {
            case let .clock(format):
                SettingsGroup("Clock & date") {
                    TimelineView(.periodic(from: .now, by: format.contains("s") ? 1 : 60)) { context in
                        Text(widget.label(output: nil, activeApp: nil, date: fixedDate ?? context.date).text)
                            .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    }
                    .groupRow()
                    clockFormats(widget, format: format).groupRow()
                    SettingRow(title: "Time zone") {
                        Picker("Time zone", selection: Binding(get: { widget.timeZone ?? "" }, set: {
                            editor.set(["timeZone": $0.isEmpty ? .null : .string($0)], for: widget.id)
                        })) {
                            Text("Follow this Mac").tag("")
                            Text("UTC").tag("UTC")
                            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { zone in
                                Text(zone.replacingOccurrences(of: "_", with: " ")).tag(zone)
                            }
                        }
                        .labelsHidden().frame(width: 220)
                    }
                    SettingRow(title: "Week numbers", hint: "In the details popup's calendar") {
                        Toggle("Week numbers", isOn: Binding(get: { widget.weekNumbers }, set: {
                            editor.set(["weekNumbers": .bool($0)], for: widget.id)
                        }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                }
                iconGroup(widget)
            case let .provider(name):
                NativeWidgetSettings(editor: editor, widget: widget, provider: store.configuration!.providers[name]!)
                iconGroup(widget)
            case let .dockedApp(apps):
                dockedAppsGroup(widget, apps: apps)
            case .text:
                SettingsGroup("Text") {
                    TextDraft(text: string("text", for: widget)) { text in
                        SettingRow(title: "Text") { TextField("Text", text: text).labelsHidden().frame(width: 220) }
                    }
                }
                iconGroup(widget)
            case .workspaces:
                SettingsGroup("Workspaces") {
                    SettingRow(title: "Show empty workspaces", hint: "Also show workspaces with no windows") {
                        Toggle("Show empty workspaces", isOn: Binding(get: { widget.workspace?.showEmpty == true }, set: {
                            editor.set(["workspace": .object(["showEmpty": $0 ? .bool(true) : .null])], for: widget.id)
                        }).animation(.snappy(duration: 0.2)))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Show each window") {
                        Toggle("Show each window", isOn: Binding(get: { widget.workspace?.windows == true }, set: {
                            editor.set(["workspace": .object(["windows": .bool($0)])], for: widget.id)
                        }).animation(.snappy(duration: 0.2)))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Mark the focused window", hint: "Works with AeroSpace, OmniWM, Rift, KiwiDesk and yabai") {
                        Toggle("Mark the focused window", isOn: Binding(get: { widget.workspace?.focusedWindowStyle != nil }, set: {
                            editor.set(["workspace": .object(["focusedWindowStyle": $0 ? .object([:]) : .null])], for: widget.id)
                        }).animation(.snappy(duration: 0.2)))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Magnify on hover", hint: "Zoom app icons like the Dock and show the app’s name below the bar") {
                        Toggle("Magnify on hover", isOn: Binding(get: { widget.workspace?.magnification != nil }, set: {
                            editor.set(["workspace": .object(["magnification": $0 ? .number(1.5) : .null])], for: widget.id)
                        }).animation(.snappy(duration: 0.2)))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    if let magnification = widget.workspace?.magnification {
                        let percent = Binding(get: { magnification * 100 }, set: {
                            editor.set(["workspace": .object(["magnification": .number($0 / 100)])], for: widget.id)
                        })
                        NumberDraft(value: percent) { percent in
                            SettingRow(title: "Magnification", scrub: Scrub(value: percent, range: 110...200, step: 5)) {
                                NumberField(title: "Magnification", value: percent, range: 110...200, step: 5, unit: "%", slider: true)
                            }
                        }
                    }
                    SettingRow(title: "Preview windows on hover", hint: "Show a workspace’s windows when the pointer rests on it, and click one to focus it"
                               + (store.workspaceStore.source.capturesWindows ? ". Without Screen Recording, they show as app icons" : "")) {
                        Toggle("Preview windows on hover", isOn: Binding(get: { widget.workspace?.previews == true }, set: {
                            editor.set(["workspace": .object(["previews": $0 ? .bool(true) : .null])], for: widget.id)
                            if $0, store.workspaceStore.source.capturesWindows, !CGPreflightScreenCaptureAccess() { requestScreenRecording() }
                        }).animation(.snappy(duration: 0.2)))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Dock badges", hint: "Mark the apps whose Dock icon has a badge, such as unread messages") {
                        Picker("Dock badges", selection: Binding(get: { widget.workspace?.badges?.rawValue ?? "" }, set: {
                            editor.set(["workspace": .object(["badges": $0.isEmpty ? .null : .string($0)])], for: widget.id)
                        })) {
                            Text("Off").tag("")
                            Text("Dot").tag(DockBadgeStyle.dot.rawValue)
                            Text("Count").tag(DockBadgeStyle.count.rawValue)
                        }
                        .labelsHidden().frame(width: 180)
                    }
                    SettingRow(title: "Hide apps", hint: "Bundle IDs or app names, separated by commas") {
                        NameListField(title: "Hide apps", prompt: "com.1password.1password, Raycast", names: widget.workspace?.hideApps ?? []) {
                            editor.set(["workspace": .object(["hideApps": $0.isEmpty ? .null : .array($0.map(ConfigurationValue.string))])], for: widget.id)
                        }
                    }
                    SettingRow(title: "Hide workspaces", hint: "Names, separated by commas. The focused workspace still shows.") {
                        NameListField(title: "Hide workspaces", prompt: "S, scratch", names: widget.workspace?.hideWorkspaces ?? []) {
                            editor.set(["workspace": .object(["hideWorkspaces": $0.isEmpty ? .null : .array($0.map(ConfigurationValue.string))])],
                                       for: widget.id)
                        }
                    }
                    SettingRow(title: "Workspace order", hint: "Names in the order to show, separated by commas. Others follow in the source's order.") {
                        NameListField(title: "Workspace order", prompt: "Z, X, C, V, B, N, M", names: widget.workspace?.order ?? []) {
                            editor.set(["workspace": .object(["order": $0.isEmpty ? .null : .array($0.map(ConfigurationValue.string))])],
                                       for: widget.id)
                        }
                    }
                    if widget.workspace?.windows == true {
                        let length = Binding(get: { Double(widget.workspace?.titleLength ?? 0) }, set: {
                            editor.set(["workspace": .object(["titleLength": .number($0)])], for: widget.id)
                        })
                        NumberDraft(value: length) { length in
                            SettingRow(title: "Title length", scrub: Scrub(value: length, range: 0...200), hint: "0 shows only app icons") {
                                NumberField(title: "Title length", value: length, range: 0...200, unit: "chars")
                            }
                        }
                    }
                }
                iconGroup(widget)
            case let .appMenu(expandOnHover, displayMode):
                SettingsGroup("App menus") {
                    SettingRow(title: "App title", hint: "Show the menu-owning app’s name or icon") {
                        Picker("App title", selection: Binding(get: { displayMode }, set: {
                            editor.set(["displayMode": .string($0.rawValue)], for: widget.id)
                        })) {
                            Text("Name").tag(AppMenuDisplayMode.name)
                            Text("Icon").tag(AppMenuDisplayMode.icon)
                        }
                        .labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Expand on hover", hint: "Show only the selected app title until the pointer is over the widget") {
                        Toggle("Expand on hover", isOn: Binding(get: { expandOnHover }, set: {
                            editor.set(["expandOnHover": .bool($0)], for: widget.id)
                        }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                }
                iconGroup(widget)
            case let .menuBarItems(_, _, _, hidden, columns):
                SettingsGroup("Menu bar items") {
                    MenuBarItemsSettings(store: store, editor: editor, widget: widget, shown: widget.shownMenuBarItems, hidden: hidden)
                }
                SettingsGroup("Row") {
                    let count = Binding(get: { Double(columns ?? 0) }, set: {
                        let value = Int($0.rounded())
                        editor.set(["columns": value < 1 ? .null : .number(Double(value))], for: widget.id)
                    })
                    NumberDraft(value: count) { count in
                        SettingRow(title: "Items per line",
                                   reset: columns == nil ? nil : { editor.set(["columns": .null], for: widget.id) },
                                   scrub: Scrub(value: count, range: 0...100),
                                   hint: "Wrap the row onto a new line after this many items. 0 keeps one line.") {
                            NumberField(title: "Items per line", value: count, range: 0...100, unit: "")
                        }
                    }
                }
            case let .quickToggles(tiles):
                SettingsGroup("Tiles", reset: tiles == QuickTile.standard ? nil : { editor.set(["tiles": .null], for: widget.id) }) {
                    QuickTogglesSettings(editor: editor, widget: widget, tiles: tiles)
                }
                iconGroup(widget)
            case .appleMenu:
                iconGroup(widget)
            case .agents:
                SettingsGroup("Coding agents") {
                    AgentsSettings(editor: editor)
                }
            default:
                if widget.content.drawsOwnView {
                    SettingsCallout(systemImage: "sparkle",
                                    text: Text("\(names[widget.id] ?? widget.id) has nothing to set here. Its look is in **Style** and its clicks in **Behavior**."))
                        .padding(.top, 12)
                }
                iconGroup(widget)
            }
        }
    }

    /// The apps a docked apps widget holds, in order, with buttons to move, undock and add them, and each app's window
    /// settings.
    private func dockedAppsGroup(_ widget: WidgetConfiguration, apps: [DockedAppSettings]) -> some View {
        func set(_ apps: [DockedAppSettings], typing: Bool = false) {
            // Saved at once, as docking does, so a profile that comes on meanwhile doesn't take a pending edit's place.
            do { editor.change([try DockStationEdits.edit(apps, of: widget.id, in: store)], endingEditing: !typing) }
            catch { editor.error = errorMessage(error) }
        }
        // The apps as they are when a change lands: a draft saved as its row goes, or a reload while the app picker is
        // open, would otherwise write back the list drawn before.
        func current() -> [DockedAppSettings] {
            store.configuration?.onScreen(screen).widgets.first { $0.id == widget.id }?.dockedApps ?? apps
        }
        func move(_ app: String, by offset: Int) {
            var next = current()
            guard let index = next.firstIndex(where: { $0.app == app }), next.indices.contains(index + offset) else { return }
            next.swapAt(index, index + offset)
            set(next)
        }
        func change(_ app: String, typing: Bool = false, _ change: (inout DockedAppSettings) -> Void) {
            var next = current()
            guard let index = next.firstIndex(where: { $0.app == app }) else { return }
            change(&next[index])
            set(next, typing: typing)
        }
        return SettingsGroup("Docked apps", detail: "Drag a window onto the widget on your bar to dock its app.") {
            ForEach(Array(apps.enumerated()), id: \.element.app) { index, settings in
                let name = DockedApps.name(settings)
                let showsOptions = dockedAppOptions == settings.app
                SettingRow(title: name, hint: settings.app) {
                    Image(nsImage: DockedApps.icon(settings)).resizable().interpolation(.high).frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Button { dockedAppOptions = showsOptions ? nil : settings.app } label: {
                        Image(systemName: showsOptions ? "gearshape.fill" : "gearshape")
                    }
                    .help("\(name)’s window")
                    .accessibilityLabel("\(name)’s window settings")
                    Button { move(settings.app, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .help("Move \(name) earlier")
                        .accessibilityLabel("Move \(name) earlier")
                    Button { move(settings.app, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == apps.count - 1)
                        .help("Move \(name) later")
                        .accessibilityLabel("Move \(name) later")
                    Button { set(DockStationEdits.removing(settings.app, from: current())) } label: { Image(systemName: "minus.circle") }
                        .help("Undock \(name)")
                        .accessibilityLabel("Undock \(name)")
                }
                .buttonStyle(.borderless)
                if showsOptions {
                    SettingRow(title: "Placement") {
                        Picker("Placement", selection: Binding(get: { settings.placement }, set: { placement in
                            change(settings.app) { $0.placement = placement }
                        })) {
                            Text("Under its icon").tag(DockedAppSettings.Placement.pill)
                            Text("Centered under the bar").tag(DockedAppSettings.Placement.center)
                        }
                        .labelsHidden().frame(width: 220)
                    }
                    ForEach([("Width", \DockedAppSettings.width), ("Height", \DockedAppSettings.height)], id: \.0) { title, path in
                        let value = Binding(get: { settings[keyPath: path] ?? 0 }, set: { size in
                            change(settings.app, typing: true) { $0[keyPath: path] = size < 200 ? nil : size.rounded() }
                        })
                        NumberDraft(value: value) { value in
                            SettingRow(title: title, hint: "0 uses the default size") {
                                NumberField(title: title, value: value, range: 0...10_000, step: 50, smallest: 200)
                            }
                        }
                    }
                    SettingRow(title: "Tuck when another app comes forward") {
                        Toggle("Tuck when another app comes forward", isOn: Binding(get: { settings.autoTuck }, set: { on in
                            change(settings.app) { $0.autoTuck = on }
                        }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    SettingRow(title: "Tuck on Escape", hint: "Leave it off for apps that use Escape, such as Terminal") {
                        Toggle("Tuck on Escape", isOn: Binding(get: { settings.tuckOnEscape }, set: { on in
                            change(settings.app) { $0.tuckOnEscape = on }
                        }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                }
            }
            SettingRow(title: apps.isEmpty ? "No apps docked yet" : "Dock another app") {
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(filePath: "/Applications")
                    panel.prompt = "Dock"
                    guard panel.runModal() == .OK, let url = panel.url,
                          let next = DockStationEdits.adding(Bundle(url: url)?.bundleIdentifier ?? url.path, to: current()) else { return }
                    set(next)
                }
            }
        }
    }

    private func iconGroup(_ widget: WidgetConfiguration) -> some View {
        SettingsGroup("Icon") {
            TextDraft(text: string("icon", for: widget)) { icon in
                SettingRow(title: "Symbol", hint: "Any SF Symbol name") {
                    Image(systemName: icon.wrappedValue).foregroundStyle(.secondary).frame(width: 20)
                    TextField("Symbol", text: icon, prompt: Text("SF Symbol name")).labelsHidden().frame(width: 160)
                }
            }
        }
    }

    private func clockFormats(_ widget: WidgetConfiguration, format: String) -> some View {
        let custom = customClockFormat || !WidgetClockFormat.common.contains { $0.value == format }
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 5, alignment: .leading)], alignment: .leading, spacing: 5) {
                ForEach(WidgetClockFormat.common, id: \.value) { choice in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            customClockFormat = false
                            editor.set(["format": .string(choice.value)], for: widget.id)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(choice.title).font(.system(size: 10)).opacity(0.65)
                            Text(choice.sample(at: fixedDate ?? .now)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                        .background(!custom && format == choice.value ? Color.accentColor.opacity(0.16) : SettingsPalette.control,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).pixelBorder(!custom && format == choice.value ? Color.accentColor : .clear))
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(!custom && format == choice.value ? .isSelected : [])
                }
                chip("Custom…", selected: custom) { customClockFormat = true }
            }
            if custom {
                HStack(spacing: 8) {
                    TextDraft(text: string("format", for: widget, fallback: format)) {
                        TextField("Date pattern", text: $0).labelsHidden().frame(width: 200)
                    }
                    Text("Date pattern, such as EEE HH:mm").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2), action) } label: {
            Text(title)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(SettingsPalette.control), in: Capsule())
                .overlay(Capsule().pixelBorder(selected ? .clear : SettingsPalette.groupBorder))
                .contentShape(Capsule())
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func behaviorPanel(_ widget: WidgetConfiguration) -> some View {
        SettingsGroup("Clicks") {
            if EssentialsPopup.kind(for: widget, providerType: store.configuration?.providerType(of: widget)) != nil,
               widget.popup == nil, widget.popupName == nil {
                SettingRow(title: "Details popup", hint: "Custom click actions take precedence") {
                    Toggle("Details popup", isOn: Binding(get: { widget.details }, set: {
                        editor.set(["details": .bool($0)], for: widget.id)
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            }
            if case .essentials? = widgetPopup(widget, store: store)?.layout.content {
                SettingRow(title: "Click") { Text("Show details").foregroundStyle(.secondary) }
            } else if case .quickToggles? = widgetPopup(widget, store: store)?.layout.content {
                SettingRow(title: "Click") { Text("Show the toggles").foregroundStyle(.secondary) }
            } else {
                clickRow(widget)
            }
            if let popup = widget.popup {
                SettingRow(title: "Open its popup on hover") {
                    Toggle("Open its popup on hover", isOn: Binding(get: { popup.openOnHover }, set: {
                        editor.set(["popup": .object(["openOnHover": .bool($0)])], for: widget.id)
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            } else if case let .menuBarItems(openOnHover, _, _, _, _) = widget.content {
                SettingRow(title: "Open on hover", hint: "When off, a click opens the list") {
                    Toggle("Open on hover", isOn: Binding(get: { openOnHover }, set: {
                        editor.set(["openOnHover": .bool($0)], for: widget.id)
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            }
            if case let .menuBarItems(_, rightClickInMenuBar, _, _, _) = widget.content {
                SettingRow(title: "Right-click items as in the menu bar",
                           hint: "Experimental. Needs macOS 27 or later. When off, a right-click opens the item") {
                    Toggle("Right-click items as in the menu bar", isOn: Binding(get: { rightClickInMenuBar }, set: {
                        editor.set(["rightClickInMenuBar": .bool($0)], for: widget.id)
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            }
            SettingRow(title: "Tooltip") {
                TextDraft(text: Binding(get: { widget.tooltip ?? "" }, set: {
                    editor.set(["tooltip": $0.isEmpty ? .null : .string($0)], for: widget.id)
                })) {
                    TextField("Tooltip", text: $0, prompt: Text("The widget’s own"))
                        .labelsHidden()
                        .frame(width: 200)
                }
            }
        }
        groupSection(widget)
        SettingsGroup("Position") {
            SettingRow(title: "Bar position", hint: "Or drag it in the list") {
                SettingsSegments(selection: Binding(get: { widget.position }, set: { if $0 != widget.position { move(widget.id, to: $0) } }),
                                 options: WidgetPlacement.destinations.map { ($0, $0.title) }, stretches: false)
                    .fixedSize()
            }
        }
    }

    /// Which group the widget is in and why, with a picker to move it to another.
    @ViewBuilder private func groupSection(_ widget: WidgetConfiguration) -> some View {
        let look = store.configuration?.onScreen(screen)
        let groups = look?.groups ?? [:]
        let grouping = WidgetGrouping(store: store)
        let membership = provenance.memberships[widget.id] ?? .standalone
        let title = { (group: String) in WidgetGroupConfiguration.title(of: group, in: groups) }
        // Groups the widget can join: yours and the theme's on the shared bar, beside it or not.
        let joinable = groups.keys.filter { grouping.groups[$0] != nil && $0 != widget.group }
            .sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
        if widget.content != .spacer {
            SettingsGroup("Group") {
                SettingRow(title: "Pill", hint: groupSentence(widget, membership: membership, title: title)) {
                    Menu {
                        Button("Standalone") { editor.leaveGroup(widget.id) }
                            .disabled(widget.group == nil || !grouping.canLeave(widget.id))
                        if !joinable.isEmpty {
                            Divider()
                            ForEach(joinable, id: \.self) { group in
                                let origin = GroupOrigin(provenance.groups[group])
                                Button(origin.isTheme ? "\(title(group)) · \(origin.label)" : title(group)) {
                                    editor.joinAndPlace(widget.id, group: group, before: nil, on: screen)
                                }
                            }
                        }
                        Divider()
                        Button("New group with \(names[widget.id] ?? widget.id)…") { editor.createGroup(with: [widget.id]) }
                            .disabled(widget.group != nil)
                    } label: {
                        Text(widget.group.map(title) ?? "Standalone")
                    }
                    .fixedSize()
                    .help("Choose the pill this widget is in")
                }
                if let group = widget.group {
                    LabeledContent {
                        HStack(spacing: 8) {
                            Button(widget.ownGroup == nil ? "Break Out" : "Leave Group") { editor.leaveGroup(widget.id) }
                                .disabled(!grouping.canLeave(widget.id))
                                .help(grouping.leaveBlocker(widget.id) ?? "Take this widget out of \(title(group))")
                            Button("Open Group…") { editor.showGroup(group, on: screen) }
                        }
                        .controlSize(.small)
                    } label: {
                        Text("Its look, rules and place are the group’s").font(.caption).foregroundStyle(.secondary)
                    }
                } else if case let .brokenOut(from, _) = membership {
                    LabeledContent {
                        Button("Rejoin \(title(from))") { editor.rejoin(widget.id) }.controlSize(.small)
                    } label: {
                        Text("Let its rule take it in again").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func groupSentence(_ widget: WidgetConfiguration, membership: GroupProvenance.Membership, title: (String) -> String) -> String {
        switch membership {
        case .standalone: "Not in a group. Drop it on another widget, on the bar or in the list, to group them."
        case let .userGroup(group): "In your group \(title(group))."
        case let .themeRule(group, rule):
            "\(GroupOrigin(provenance.groups[group]).themeName ?? "The theme") puts it in \(title(group))\(rule.map { " by its rule \($0.title(names: names))" } ?? "")."
        case let .themeCatchAll(group): "In \(title(group)), which takes every widget no other group does."
        case let .themePinned(group): "Pinned to \(title(group)), a group of the theme."
        case let .brokenOut(group, _): "Kept out of \(title(group)), whose rule would take it in."
        }
    }

    @ViewBuilder private func clickRow(_ widget: WidgetConfiguration) -> some View {
        let output = store.widgetScripts.scripts[widget.id]?.output
        switch WidgetClickChoice.control(for: widget, output: output) {
        case .hidden: EmptyView()
        case .explanation(let explanation):
            SettingRow(title: "When clicked", hint: explanation) {}
        case .appleMenu(let click):
            SettingRow(title: "When clicked", hint: click == .menu ? "Needs Accessibility access" : nil) {
                Picker("When clicked", selection: Binding(get: { click }, set: {
                    editor.set(["click": .string($0.rawValue)], for: widget.id)
                })) {
                    ForEach(AppleMenuClick.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 200)
            }
        case .choices:
            let current = WidgetClickChoice.current(for: widget, output: output)
            SettingRow(title: "When clicked", hint: clickError ?? widget.open) {
                if let open = widget.open {
                    Button(current == .application ? "Choose another app…" : "Edit web page…") {
                        if current == .application { chooseApplication(widget) } else { webPage = open; editingWebPage = true }
                    }
                    .controlSize(.small)
                }
                Picker("When clicked", selection: Binding(get: { current }, set: { choice in
                    guard choice != current else { return }
                    switch choice {
                    case .nothing: setClick(.nothing, widget: widget)
                    case .application: chooseApplication(widget)
                    case .webPage:
                        webPage = current == .webPage ? widget.open ?? "" : "https://"
                        editingWebPage = true
                    case .advanced: break
                    }
                })) {
                    ForEach(WidgetClickChoice.allCases.filter { $0 != .advanced }, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 200)
            }
        }
    }

    private var webPageSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Open a web page").font(.headline)
            TextField("Web address", text: $webPage).frame(width: 360)
            if let clickError { Text(clickError).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { editingWebPage = false }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    if let widget = store.configuration?.widgets.first(where: { $0.id == editor.selectedID }) {
                        setClick(.webPage, widget: widget, value: webPage)
                    }
                    if clickError == nil { editingWebPage = false }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
    }


    private func setClick(_ choice: WidgetClickChoice, widget: WidgetConfiguration, value: String? = nil) {
        do {
            editor.set(try choice.properties(for: widget, value: value, output: store.widgetScripts.scripts[widget.id]?.output), for: widget.id)
            clickError = nil
        } catch { clickError = errorMessage(error) }
    }

    private func chooseApplication(_ widget: WidgetConfiguration) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose app"
        if panel.runModal() == .OK, let url = panel.url {
            setClick(.application, widget: widget, value: Bundle(url: url)?.bundleIdentifier)
        }
    }

    private func move(_ id: String, to position: WidgetPosition) {
        do { try WidgetSetup(store: store).move(id, to: position, on: screen) }
        catch { editor.error = errorMessage(error) }
    }

    private func typeName(_ widget: WidgetConfiguration) -> String {
        store.widgetPackageNames[widget.id] ?? WidgetDisplayName.title(for: widget.content, providers: store.configuration?.providers ?? [:])
    }

    private func string(_ key: String, for widget: WidgetConfiguration, fallback: String = "") -> Binding<String> {
        let value = if case let .string(value) = editor.properties(for: widget.id)[key] { value } else { fallback }
        return Binding(get: { value }, set: { if $0 != value { editor.set([key: .string($0)], for: widget.id) } })
    }

    private func unset(_ properties: [String: ConfigurationValue]) {
        editor.changeLook(ConfigurationEdit(action: .unset, properties: properties))
    }
}

extension ConfigurationEditor {
    func setWidget(_ widget: WidgetConfiguration, shown: Bool, on kind: ScreenKind) {
        let displays = NSScreen.screens.map(BarDisplay.init)
        let kinds = ScreenKind.allCases.filter { $0 == kind ? shown : $0.shows(widget.display, among: displays, activeID: store.appWatcher.activeDisplayID) }
        var properties: [String: ConfigurationValue] = ["display": .array(kinds.map { .string($0.selection) })]
        if shown && !widget.enabled { properties["enabled"] = .bool(true) }
        set(properties, for: widget.id)
    }
}
