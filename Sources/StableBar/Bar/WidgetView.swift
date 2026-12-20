import SwiftUI

@MainActor
func widgetPopup(_ widget: WidgetConfiguration, store: BarStore) -> PopupConfiguration? {
    if widget.id == AppUpdate.widgetID { return AppUpdate.popup }
    if let popup = widget.popup { return popup }
    if let name = widget.popupName { return store.configuration?.popups[name] }
    if let menu = store.widgetScripts.scripts[widget.id]?.chrome.menu ?? widget.menu, !menu.isEmpty {
        return PopupConfiguration(
            style: WidgetStyle(fontSize: 12, spacing: 4),
            layout: PopupBlock(content: .menu)
        )
    }
    if widget.content == .agents, widget.onClick == nil, widget.open == nil {
        var popup = PopupConfiguration(style: WidgetStyle(fontSize: 13, width: 380), layout: PopupBlock(content: .agentSessions))
        // Sessions and approvals come and go while it's open, and the popup grows and shrinks with them.
        popup.animation = WidgetAnimation()
        return popup
    }
    if case let .quickToggles(tiles) = widget.content, widget.onClick == nil, widget.open == nil {
        var popup = PopupConfiguration(style: WidgetStyle(fontSize: 13, width: 360), layout: PopupBlock(content: .quickToggles(tiles)))
        // Wi-Fi, Bluetooth and Keep awake open their details in place, and the popup grows and shrinks with them.
        popup.animation = WidgetAnimation()
        return popup
    }
    if widget.details, widget.onClick == nil, widget.open == nil, store.widgetScripts.scripts[widget.id]?.chrome.onClick == nil,
       let kind = EssentialsPopup.kind(for: widget, providerType: store.configuration?.providerType(of: widget)) {
        return kind.popup(timeZone: widget.timeZone, weekNumbers: widget.weekNumbers)
    }
    return nil
}

/// A clock's refresh schedule: each second when its format shows seconds, otherwise each minute.
private func clockSchedule(_ format: String) -> PeriodicTimelineSchedule {
    .periodic(from: Calendar.current.startOfDay(for: .now), by: format.contains("s") ? 1 : 60)
}

struct WidgetView: View {
    let widget: WidgetConfiguration
    let defaults: WidgetStyle
    let popupDefaults: WidgetStyle
    let store: BarStore
    let monitor: Int
    let defaultAnimation: WidgetAnimation
    let defaultTransition: WidgetTransition
    @State private var hovered = false
    @State private var hold = HoverHold()
    @State private var popupAnchor = NSView()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.measuringBarWidths) private var measuring
    @Environment(\.barUnitID) private var unitID
    @Environment(\.insideGlassGroup) private var insideGlassGroup
    @Environment(\.screenKind) private var screenKind
    @Environment(\.moreWidgetsAnchor) private var moreWidgetsAnchor
    @Environment(\.barExpansion) private var barExpansion
    @Environment(\.fixedDate) private var fixedDate
    @Environment(\.barFocus) private var barFocus
    @Environment(\.focusesWidgets) private var focusesWidgets
    @Environment(\.macOSVersion) private var macOSVersion
    @Environment(\.sampleAppMenus) private var sampleAppMenus

    private var resolution: ResolvedWidgetStyle {
        store.barPresentation.presentations[widget.id]?.style(on: screenKind) ?? ResolvedWidgetStyle(base: resolveStyle([defaults, widget.barStyle]))
    }

    private var clickAnchor: NSView { moreWidgetsAnchor ?? popupAnchor }

    /// Whether the widget's own command, link, popup or menu takes its click, before a built-in click such as the Apple logo's.
    /// A menu counts even when empty, as in Settings.
    private var hasOwnClick: Bool {
        let chrome = store.widgetScripts.scripts[widget.id]?.chrome
        return widgetPopup(widget, store: store) != nil || (chrome?.onClick ?? widget.onClick) != nil || widget.open != nil
            || (chrome?.menu ?? widget.menu) != nil
    }

    private var inlineHoverControls: Bool { store.configuration?.bar.inlineHoverControls == true }

    private var isSound: Bool { widget.layout == nil && store.configuration?.providerType(of: widget) == DataSourceType.audio.name }

    /// `tile` as a button for its click action, popup or link, or as it is while the bar is being
    /// edited, when it takes no clicks. `isOpen` tells whether the popup it opens is open.
    @ViewBuilder private func clickable(_ tile: some View, chrome: WidgetChrome?, isOpen: Bool) -> some View {
        if store.barEditing.isActive {
            tile
        } else if widget.id == PackageLibrary.updateWidgetID {
            let buttons = HStack(spacing: 0) {
                Button(action: store.packageLibrary.openUpdates) { tile }
                    .accessibilityLabel("Open package updates")
                Button(action: store.packageLibrary.dismissUpdates) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        .padding(6)
                }
                .accessibilityLabel("Dismiss package update notification")
                .help("Dismiss package update notification")
            }
            .buttonStyle(.plain)
            pressable(buttons, click: store.packageLibrary.openUpdates)
        } else if widget.hoverLayout != nil, let command = chrome?.onClick ?? widget.onClick {
            let click = { runAction(.command(command), sender: "mouse.clicked", button: "left") }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click)
        } else if let popup = widgetPopup(widget, store: store) {
            let click = {
                guard store.barEditing.allowsWidgetActions else { return }
                store.popup.toggle(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: clickAnchor)
            }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click, popupOpen: isOpen)
        } else if let command = chrome?.onClick ?? widget.onClick {
            let click = { runAction(.command(command), sender: "mouse.clicked", button: "left") }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click)
        } else if let open = widget.open {
            let click = { if store.barEditing.allowsWidgetActions { OpenTarget(open)!.open() } }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click)
        } else if store.configuration?.providerType(of: widget) == DataSourceType.inputSource.name, !hasOwnClick {
            let click = { if store.barEditing.allowsWidgetActions { store.widgetScripts.selectInputSource(nil, widget: widget) } }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click)
        } else if case let .appleMenu(appleClick) = widget.content, widget.layout != nil, !hasOwnClick {
            let click = { clickAppleLogo(appleClick, anchor: clickAnchor) }
            let button = Button(action: click) { tile }
                .buttonStyle(.plain)
                .onHover { if $0, appleClick == .menu { store.appMenu.refresh() } }
            pressable(button, click: click, popupOpen: appleClick == .menu ? isOpen : nil)
        } else if widget.content == .dropShelf, !hasOwnClick {
            let click = { if store.barEditing.allowsWidgetActions { DropZone.shared.toggleShelf(anchor: clickAnchor) } }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click, popupOpen: isOpen)
        } else if widget.content == .controlCenter {
            let click = { if store.barEditing.allowsWidgetActions { store.appMenu.toggleControlCenter() } }
            pressable(Button(action: click) { tile }.buttonStyle(MouseDownButtonStyle()), click: click)
        } else if widget.content == .stableBar, !hasOwnClick {
            let click = { if store.barEditing.allowsWidgetActions { store.onWindowRequest?(.customize) } }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click)
        } else if case let .menuBarItems(_, _, _, hidden, columns) = widget.content, !widget.drawsMenuBarItems {
            let click = { toggleMenuBarItems(leavingOut: hidden.references, columns: columns, anchor: clickAnchor) }
            pressable(Button(action: click) { tile }.buttonStyle(.plain), click: click, popupOpen: isOpen)
        } else {
            pressable(tile)
        }
    }

    /// `view`, the widget's tile or button, as the keyboard and VoiceOver press it. While the bar has keyboard focus, the
    /// arrow keys reach it and Return or Space does `click`. A click that opens a popup reads as a button that expands,
    /// with `popupOpen` as its state, which SwiftUI can't report.
    @ViewBuilder private func pressable(_ view: some View, click: (() -> Void)? = nil, popupOpen: Bool? = nil) -> some View {
        let element = Group {
            if let click, let popupOpen {
                view.accessibilityRepresentation {
                    PopupButtonAccessibility(label: accessibilityName, value: { accessibilityValue(date: .now) },
                                             expanded: popupOpen, press: click)
                }
            } else {
                view
            }
        }
        if let barFocus {
            element
                .focusable(focusesWidgets)
                .focused(barFocus, equals: widget.id)
                .onKeyPress(keys: [.return, .space]) { _ in
                    guard let click else { return .ignored }
                    click()
                    return .handled
                }
        } else {
            element
        }
    }

    /// What VoiceOver calls the widget: its name in Settings, or the offer of the update widget.
    private var accessibilityName: String {
        widget.id == AppUpdate.widgetID ? widget.tooltip!
            : WidgetDisplayName.name(for: widget, packageName: store.widgetPackageNames[widget.id], providers: store.configuration?.providers ?? [:])
    }

    /// What VoiceOver reads after the widget's name: the text it shows at `date`, or the latest value of a graph shown
    /// without text.
    private func accessibilityValue(date: Date) -> String {
        switch widget.content {
        case .script, .provider:
            let temporary = store.barPresentation.presentations[widget.id]?.temporaryFields
            let script = store.widgetScripts.scripts[widget.id]
            let text = temporary?["text"] ?? script?.text ?? "…"
            guard text.isEmpty else { return text }
            return script?.valuePercent ?? ""
        default:
            return store.label(for: widget, date: date).overlaid(by: store.barPresentation.presentations[widget.id]?.temporaryFields).text
        }
    }

    /// Opens the widget's hover popup, hover controls or tooltip when the pointer enters it, closes
    /// them when it leaves, and runs the widget's mouse actions.
    private func hoverChanged(_ inside: Bool, tooltip: String?) {
        guard store.barEditing.allowsWidgetActions else { return }
        hovered = inside
        if inside { hold.entered() } else { hold.exited(zone: expansionZone) }
        if !inside {
            store.popup.hover(false, store: store, anchor: popupAnchor) {}
        } else if let popup = widgetPopup(widget, store: store), popup.openOnHover {
            store.popup.hover(inside, store: store, anchor: popupAnchor) {
                store.popup.open(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults),
                                 store: store, anchor: popupAnchor, onHover: true)
            }
        } else if case let .menuBarItems(openOnHover: true, _, _, hidden, columns) = widget.content, !widget.drawsMenuBarItems,
                  widgetPopup(widget, store: store) == nil, widget.onClick == nil, widget.open == nil {
            hoverMenuBarItems(inside, leavingOut: hidden.references, columns: columns, anchor: popupAnchor)
        } else if !inlineHoverControls, widget.hoverLayout != nil || (isSound && store.widgetScripts.scripts[widget.id]?.value("volume") != nil) {
            store.popup.hover(inside, store: store, anchor: popupAnchor) {
                store.popup.showControls(widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store,
                                         anchor: popupAnchor) { style in hoverControls(style) }
            }
        } else if widget.hoverLayout == nil, let tooltip, !tooltip.isEmpty {
            store.popup.hover(inside, store: store, anchor: popupAnchor) {
                store.popup.showTooltip(tooltip, widget: widget, defaults: popupDefaults.popupStyle(over: defaults),
                                        store: store, anchor: popupAnchor)
            }
        }
        if let command = inside ? widget.actions?.mouseEntered : widget.actions?.mouseExited {
            runAction(.command(command), sender: inside ? "mouse.entered" : "mouse.exited")
        }
    }

    /// Where the pointer keeps the widget expanded once it leaves it, in screen coordinates; nil while it isn't expanded.
    private var expansionZone: CGRect? {
        // The bar grants room per group, so a widget beside an expanded one also reads as expanded; only the widget that
        // asked for the room holds it.
        guard expanded, requestsExpansion, let window = popupAnchor.window else { return nil }
        let frame = window.convertToScreen(popupAnchor.convert(popupAnchor.bounds, to: nil))
        return HoverHoldState.zone(widget: frame, bar: window.frame)
    }

    private var expanded: Bool {
        barExpansion.map({ $0 == .granted }) ?? requestsExpansion
    }

    private var requestsExpansion: Bool {
        store.barPresentation.presentations[widget.id]?.expandedDisplays.contains(monitor) == true
    }

    /// How the widget's text, field and symbol blocks show changes.
    private var motion: BlockMotion {
        BlockMotion(transition: widget.transition ?? defaultTransition,
                    animation: store.widgetScripts.scripts[widget.id]?.chrome.animation ?? widget.animation ?? defaultAnimation)
    }

    var body: some View {
        let script = store.widgetScripts.scripts[widget.id]
        let chrome = script?.chrome
        let tooltip = script?.error ?? widget.tooltip ?? chrome?.tooltip
        let resolution = self.resolution
        let isOpen = store.barPresentation.presentations[widget.id]?.popupAnchor == ObjectIdentifier(popupAnchor)
            || widget.content == .dropShelf && DropZone.shared.isShelfOpen
        let isStation = widget.dockedApps != nil && widget.layout == nil
        let style = stationStyle(resolution.style(hovered: hovered || barFocus?.wrappedValue == widget.id, open: isOpen))
        let appearance = WidgetAppearance(style, defaults: WidgetStyle())
        let animation = chrome?.animation ?? widget.animation ?? defaultAnimation
        let sidePadding: Double = isStation ? 0 : appearance.paddingHorizontal
        let leading = style.paddingLeading ?? sidePadding
        let trailing = style.paddingTrailing ?? sidePadding
        // The Apple logo's button takes the side padding too, so the whole tile takes its click.
        let isAppleLogo = if case .appleMenu = widget.content { widget.layout == nil } else { false }
        let padding = EdgeInsets(top: style.paddingTop ?? appearance.paddingVertical, leading: isAppleLogo ? leading : 0,
                                 bottom: style.paddingBottom ?? appearance.paddingVertical, trailing: isAppleLogo ? trailing : 0)
        // Workspace and menu buttons include vertical padding so their selection fills the tile.
        let hasCells = switch widget.content {
        case .workspaces, .appMenu, .appleMenu: widget.layout == nil
        case .menuBarItems: widget.drawsMenuBarItems
        case .contextualHUD, .dropShelf, .dockedApp, .agents: widget.layout == nil
        default: false
        }
        let tile = Group {
            if let layout = widget.hoverLayout, inlineHoverControls {
                HoverLayoutView(widget: widget, layout: layout, store: store, monitor: monitor,
                                style: resolution.layoutStyle(configured: true, hovered: hovered, open: isOpen),
                                hovered: hold.held, motion: motion, runAction: blockAction) {
                    content(resolution, open: isOpen, padding: padding)
                }
            } else {
                content(resolution, open: isOpen, padding: padding)
            }
        }
            .overlay(alignment: .topTrailing) {
                if widget.id == AppUpdate.widgetID {
                    Circle()
                        .fill(appearance.accent)
                        .frame(width: appearance.iconSize / 2, height: appearance.iconSize / 2)
                        .overlay { Circle().pixelBorder(appearance.background, width: 1.5) }
                        .offset(x: 2, y: -2)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, isAppleLogo ? 0 : leading)
            .padding(.trailing, isAppleLogo ? 0 : trailing)
            .padding(.top, hasCells ? 0 : padding.top)
            .padding(.bottom, hasCells ? 0 : padding.bottom)
            .frame(width: appearance.width, height: style.height.map { CGFloat($0) })
            .frame(minWidth: style.minWidth.map { CGFloat($0) }, maxWidth: style.maxWidth.map { CGFloat($0) })
            .contentShape(Rectangle())
        let glass = (store.configuration?.bar(on: screenKind).glass ?? GlassSettings()).forWidget(insideGlassGroup: insideGlassGroup)
        clickable(tile, chrome: chrome, isOpen: isOpen)
        .font(appearance.font)
        .foregroundStyle(appearance.foreground)
        .styledSymbolVariant(style.symbolVariant)
        // Without a text color, a widget draws in `.primary`.
        .modifier(FollowsBackground(fill: glass.painted(style.background, on: \.widgets, reduceTransparency: reduceTransparency),
                                    text: style.foreground ?? HexColor(light: 0x000000d9, dark: 0xffffffd9)))
        .modifier(GlassBackground(fill: style.background, glass: glass, surface: \.widgets,
                                  shape: RoundedRectangle(cornerRadius: appearance.cornerRadius),
                                  shadow: appearance.shadowFrom == .shape ? appearance : nil))
        .overlay {
            if contrast == .increased && style.background != nil {
                // SwiftUI draws a RoundedRectangle's border as a layer border, which drawing offscreen, as the scenes do, gives
                // stray marks at the ends of a pill.
                let radius = appearance.cornerRadius
                UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: radius)
                    .pixelBorder(appearance.foreground, width: max(appearance.borderWidth, 1))
            } else {
                RoundedRectangle(cornerRadius: appearance.cornerRadius)
                    .pixelBorder(appearance.borderColor, width: appearance.borderWidth)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let error = store.widgetScripts.scripts[widget.id]?.error ?? store.widgetScripts.actionErrors[widget.id] {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.system(size: 8)).help(error)
            }
        }
        .styledShadow(appearance.shadowFrom == .content ? appearance : nil)
        .overlay(alignment: .bottom) {
            if let overlay = widget.overlay {
                timed { date in
                    WidgetBlocks(widget: widget, store: store, style: resolution.layoutStyle(configured: true, hovered: hovered, open: isOpen),
                                 block: overlay, date: date, fillsWidth: true, motion: motion, runAction: blockAction)
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if store.barEditing.allowsWidgetActions, let actions = widget.actions {
                WidgetActionCapture(actions: actions, display: monitor) { command, context in
                    store.widgetScripts.runAction(command, widget: widget,
                                                  event: ScriptEvent(sender: context.sender, environment: context.environment))
                }
            }
        }
        .background {
            if !measuring && store.barEditing.allowsWidgetActions { PopupAnchor(view: popupAnchor, popup: store.popup, id: widget.id) }
        }
        .transformAnchorPreference(key: BarAnchorPreference.self, value: .bounds) { anchors, bounds in
            if !measuring { anchors.widgets[widget.id] = BarWidgetAnchor(bounds: bounds, unit: unitID) }
        }
        .offset(x: style.offsetX ?? 0, y: style.offsetY ?? 0)
        .opacity(style.opacity ?? 1)
        .onHover { hoverChanged($0, tooltip: tooltip) }
        .animation(measuring ? nil : hoverAnimation(hovered, reduceMotion: reduceMotion), value: hovered)
        .animation(reduceMotion || measuring ? nil : animation.value, value: style)
        .modifier(ActiveAppAnimation(enabled: widget.content == .activeApp && !reduceMotion && !measuring,
                                     animation: animation, app: widget.content == .activeApp ? store.appWatcher.activeApp : nil))
        .accessibilityHint(tooltip ?? "")
        .accessibilityIdentifier(widget.id)
        .contextMenu { WidgetContextMenu(widget: widget, store: store, display: monitor) }
        // The Sound details list the apps as soon as they open.
        .onAppear {
            if isSound, widget.details { AudioMixer.shared.start() }
            // So the command line and the palette can open the shelf under its pill.
            if widget.content == .dropShelf, !measuring, store.barEditing.allowsWidgetActions {
                DropZone.shared.register(shelfAnchor: popupAnchor)
            }
        }
        .onChange(of: expanded) { _, expanded in if !expanded { hold.expansionRevoked() } }
        .onDisappear { hold.reset() }
    }

    private func showMenuRow(appearance: WidgetAppearance, padding: EdgeInsets) {
        // The tile's own side padding, so the row's titles line up with the widget's.
        let style = resolution.style(hovered: true, open: false)
        let side = style.paddingLeading ?? WidgetAppearance(style, defaults: WidgetStyle()).paddingHorizontal
        store.popup.hover(true, store: store, anchor: popupAnchor) {
            store.popup.showRow(widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: popupAnchor,
                                sidePadding: side) {
                AppMenuRow(widget: widget, store: store, defaults: popupDefaults.popupStyle(over: defaults), appearance: appearance, padding: padding)
            }
        }
    }

    private func toggleMenuBarItems(leavingOut references: [MenuBarItemReference], columns: Int?, anchor: NSView) {
        guard store.barEditing.allowsWidgetActions, !store.popup.toggleIfOpen(widget.id, anchor: anchor) else { return }
        Task {
            guard let popup = await store.appMenu.menuBarItemsPopup(leavingOut: references, columns: columns) else { return }
            store.popup.toggle(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: anchor)
        }
    }

    private func hoverMenuBarItems(_ inside: Bool, leavingOut references: [MenuBarItemReference], columns: Int?, anchor: NSView) {
        store.popup.hover(inside, store: store, anchor: anchor) {
            guard let popup = await store.appMenu.menuBarItemsPopup(leavingOut: references, columns: columns, requestingAccess: false), !Task.isCancelled else { return }
            store.popup.open(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults),
                             store: store, anchor: anchor, onHover: true)
        }
    }

    /// The menus that don't fit beside the notch, each opening its own menu.
    private func openAppMenus(_ items: [AppMenuItem], anchor: NSView) {
        guard store.barEditing.allowsWidgetActions, let popup = store.appMenu.overflowPopup(for: items) else { return }
        store.popup.toggle(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: moreWidgetsAnchor ?? anchor)
    }

    private func openAppMenu(_ item: AppMenuItem, anchor: NSView) {
        guard let popup = store.appMenu.popup(for: item) else { return }
        store.popup.toggle(popup, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: moreWidgetsAnchor ?? anchor)
    }

    /// Runs the Apple logo's click. Without Accessibility access, a menu click asks for it; with access but no menu read
    /// yet, such as just after access was allowed, it reads the menus so the next click opens it.
    private func clickAppleLogo(_ click: AppleMenuClick, anchor: NSView) {
        guard store.barEditing.allowsWidgetActions else { return }
        switch click {
        case .menu:
            if !AXIsProcessTrusted() { store.windowClearance.requestAccess() }
            else if store.appMenu.isTrusted, let item = store.appMenu.appleMenu { openAppMenu(item, anchor: anchor) }
            else { store.appMenu.refresh() }
        case .systemSettings: OpenTarget("com.apple.systempreferences")!.open()
        case .lockScreen:
            let error = lockScreen()
            if store.widgetScripts.actionErrors[widget.id] != error { store.widgetScripts.actionErrors[widget.id] = error }
        }
    }

    private func runAction(_ action: BlockAction, sender: String, button: String? = nil) {
        let context = WidgetActionContext(sender: sender, button: button, modifiers: NSEvent.modifierFlags, display: monitor)
        store.widgetScripts.runAction(action, widget: widget, event: ScriptEvent(sender: sender, environment: context.environment))
    }

    /// `style`, without the theme's pill for docked apps, which draw their own station set into the bar.
    private func stationStyle(_ style: WidgetStyle) -> WidgetStyle {
        guard widget.dockedApps != nil, widget.layout == nil, widget.background == nil, widget.style.background == nil else { return style }
        var style = style
        style.background = nil
        style.borderWidth = 0
        style.shadowColor = nil
        return style
    }

    @ViewBuilder
    private func content(_ resolution: ResolvedWidgetStyle, open: Bool, padding: EdgeInsets) -> some View {
        switch widget.content {
        case .workspaces where widget.layout == nil:
            let appearance = WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle())
            let bar = store.configuration!.bar(on: screenKind)
            WorkspaceView(workspaceStore: store.workspaceStore, monitor: monitor, appearance: appearance,
                          padding: padding, configuration: widget.workspace, animation: widget.animation ?? defaultAnimation,
                          agentColors: AgentStatusColors(popupStateAccents(resolution.base, mode: resolution.mode)),
                          defaults: resolution.base,
                          modeAliases: store.configuration?.look(on: screenKind).modeAliases ?? [:], widgetID: widget.id,
                          allowsWindowDragging: store.barEditing.allowsWidgetActions,
                          previewLook: WorkspacePreviewLook(
                              style: tooltipStyle(defaults: popupDefaults.popupStyle(over: defaults), widget: widget.tooltipStyle,
                                                  states: StyleStates(mode: store.barPresentation.modePresentation(on: screenKind))),
                              glass: bar.glass, gap: bar.popupGap(inPopup: false), position: bar.position, accent: appearance.accent,
                              delay: .milliseconds(bar.hoverDelay), opens: {
                                  guard !store.popup.pinned, store.barEditing.allowsWidgetActions else { return false }
                                  store.popup.close()
                                  return true
                              })) { inside, name, anchor in
                store.popup.hover(inside, store: store, anchor: anchor) {
                    store.popup.showTooltip(name, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: anchor)
                }
            }
        case let .appMenu(expandOnHover, displayMode) where widget.layout == nil:
            let expands = expandOnHover && moreWidgetsAnchor == nil
            let appearance = WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle())
            let items = store.appMenu.items.isEmpty ? sampleAppMenus.map { AppMenuItem(title: $0, element: AXUIElementCreateSystemWide()) }
                : store.appMenu.items
            AppMenuView(appMenu: store.appMenu, items: items, expandOnHover: expands, hovering: hold.held,
                        expanded: expanded,
                        displayMode: displayMode, appIcon: store.appMenu.menuOwnerIcon,
                        appearance: appearance, padding: padding,
                        openAnchor: store.barPresentation.presentations[widget.id]?.popupAnchor, open: openAppMenu,
                        requestAccess: store.windowClearance.requestAccess, expansionChanged: { expanded in
                if !measuring && expands {
                    store.barPresentation.presentations[widget.id]?.setExpanded(expanded, on: monitor, animation: reduceMotion ? nil : motion.animation)
                }
            }, openOverflow: openAppMenus)
            .onChange(of: barExpansion == .cramped && hovered) { _, cramped in
                if cramped { showMenuRow(appearance: appearance, padding: padding) }
            }
        case let .appleMenu(click) where widget.layout == nil:
            let appearance = WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle())
            let logo = widget.icon.flatMap { $0.isEmpty ? nil : $0 } ?? "apple.logo"
            if hasOwnClick {
                Image(systemName: logo).accessibilityLabel("Apple")
                    .foregroundStyle(appearance.foreground)
                    .padding(padding)
            } else if click == .menu, store.appMenu.isTrusted, let appleMenu = store.appMenu.appleMenu {
                AppMenuView(appMenu: store.appMenu, items: [appleMenu], isAppleMenu: true, appleLogo: logo,
                            appearance: appearance, padding: padding, openAnchor: store.barPresentation.presentations[widget.id]?.popupAnchor,
                            open: openAppMenu, requestAccess: store.windowClearance.requestAccess)
            } else {
                AppleLogoButton(logo: logo, appearance: appearance, padding: padding, label: click.title,
                                help: click == .menu && !store.appMenu.isTrusted ? "Allow StableBar in Privacy & Security → \(macOSVersion.accessibilityName) to open the Apple menu. Click to open System Settings and drag StableBar into the list." : nil) {
                    clickAppleLogo(click, anchor: clickAnchor)
                } hover: {
                    if click == .menu { store.appMenu.refresh() }
                }
            }
        case .stableBar where widget.layout == nil:
            if let image = NSImage(named: "StatusBarIconTemplate") {
                let appearance = WidgetAppearance(resolution.style(hovered: hovered || barFocus?.wrappedValue == widget.id, open: open),
                                                  defaults: WidgetStyle())
                ZStack {
                    Text(" ").hidden()
                    Image(nsImage: image).resizable().scaledToFit().frame(height: appearance.iconSize)
                        .accessibilityLabel(accessibilityName)
                        .foregroundStyle(appearance.foreground)
                }
            }
        case let .menuBarItems(openOnHover, rightClickInMenuBar, _, hidden, columns) where widget.drawsMenuBarItems:
            let leftOut = widget.shownMenuBarItems.references + hidden.references
            MenuBarItemsView(widget: widget, store: store, display: monitor, defaults: popupDefaults.popupStyle(over: defaults),
                             rightClickInMenuBar: rightClickInMenuBar,
                             appearance: WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle()),
                             padding: padding, symbol: store.label(for: widget).icon!) { anchor in
                toggleMenuBarItems(leavingOut: leftOut, columns: columns, anchor: anchor)
            } hoverRow: { inside, anchor in
                if openOnHover { hoverMenuBarItems(inside, leavingOut: leftOut, columns: columns, anchor: anchor) }
            }
        case .provider where isSound && inlineHoverControls:
            SoundWidgetView(widget: widget, store: store, monitor: monitor,
                            style: resolution.layoutStyle(configured: false, hovered: hovered, open: open),
                            sliderStates: resolution.blockStates(open: open),
                            hovered: hold.held, motion: motion, runAction: blockAction)
        case .spacer where widget.layout == nil:
            Spacer(minLength: resolution.base.minWidth ?? 0)
        case .dropShelf where widget.layout == nil:
            DropShelfPillView(appearance: WidgetAppearance(resolution.style(hovered: hovered, open: open), defaults: WidgetStyle()),
                              padding: EdgeInsets(top: padding.top, leading: 0, bottom: padding.bottom, trailing: 0))
        case let .dockedApp(apps) where widget.layout == nil:
            DockStationView(widget: widget, apps: apps, appearance: WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle()),
                            barHeight: store.configuration?.bar(on: screenKind).height ?? 34, display: monitor, store: store) { inside, name, anchor in
                store.popup.hover(inside, store: store, anchor: anchor) {
                    store.popup.showTooltip(name, widget: widget, defaults: popupDefaults.popupStyle(over: defaults), store: store, anchor: anchor)
                }
            }
        case .agents where widget.layout == nil:
            AgentsPillView(appearance: WidgetAppearance(resolution.style(hovered: hovered, open: open), defaults: WidgetStyle()),
                           colors: AgentStatusColors(popupStateAccents(resolution.base, mode: resolution.mode)),
                           padding: EdgeInsets(top: padding.top, leading: 0, bottom: padding.bottom, trailing: 0))
        case .contextualHUD where widget.layout == nil:
            ContextualHUDStripView(widget: widget, appearance: WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle()),
                                   padding: padding)
        default:
            if store.widgetScripts.scripts[widget.id]?.error != nil && !store.barEditing.hasContent(widget) {
                Image(systemName: store.label(for: widget).icon ?? "exclamationmark.triangle")
                    .font(.system(size: WidgetAppearance(resolution.style(hovered: false, open: open), defaults: WidgetStyle()).iconSize))
            } else {
                timed { date in blocks(resolution, open: open, date: date) }
            }
        }
    }

    /// `content` drawn for the time the widget shows: the render's fixed date when it has one, a clock's
    /// redrawn on its schedule, otherwise now.
    @ViewBuilder
    private func timed<Content: View>(@ViewBuilder _ content: @escaping (Date) -> Content) -> some View {
        if let fixedDate {
            content(fixedDate)
        } else if case let .clock(format) = widget.content {
            TimelineView(clockSchedule(format)) { context in content(context.date) }
        } else if case .quickToggles = widget.content, case .on(.minutes, _) = QuickToggles.shared.keepAwake.state.mode {
            // The time Keep awake has left, in minutes.
            TimelineView(.periodic(from: .now, by: 30)) { context in content(context.date) }
        } else {
            content(.distantPast)
        }
    }

    private func hoverControls(_ style: WidgetStyle) -> some View {
        HoverControls(widget: widget, store: store,
                      style: LayoutStyle(inherited: style, states: resolution.blockStates(open: false), tracksHover: true),
                      motion: motion, runAction: blockAction)
    }

    private func blocks(_ resolution: ResolvedWidgetStyle, open: Bool, date: Date) -> some View {
        WidgetBlocks(widget: widget, store: store,
                     style: resolution.layoutStyle(configured: widget.layout != nil, hovered: hovered, open: open),
                     date: date, motion: motion, accessibilityName: measuring ? nil : accessibilityName, runAction: blockAction)
    }

    private func blockAction(_ action: BlockAction, _ environment: [String: String]) {
        if environment.isEmpty {
            runAction(action, sender: "mouse.clicked", button: "left")
        } else {
            store.widgetScripts.runAction(action, widget: widget,
                                          event: ScriptEvent(sender: "control.changed", environment: environment.merging(["SID": String(monitor)]) { first, _ in first }))
        }
    }
}

/// A widget's hover controls in their tooltip: its `hoverLayout`, or else Sound's volume slider.
struct HoverControls: View {
    let widget: WidgetConfiguration
    let store: BarStore
    /// The tooltip's style, with the widget's block states.
    let style: LayoutStyle
    var motion = BlockMotion()
    let runAction: (BlockAction, [String: String]) -> Void

    var body: some View {
        Group {
            if let layout = widget.hoverLayout {
                WidgetBlocks(widget: widget, store: store, style: style, block: layout, inline: false, motion: motion, runAction: runAction)
            } else {
                VolumeSlider(widget: widget, store: store, style: style, width: 120)
            }
        }
        .controlSize(.small)
        .controlLabelsHidden()
    }
}

/// One of a widget's block trees drawn with its data: `block` when given, such as its overlay,
/// otherwise its `layout`, otherwise the default layout of its type.
struct WidgetBlocks: View {
    let widget: WidgetConfiguration
    let store: BarStore
    let style: LayoutStyle
    var block: PopupBlock?
    /// On the bar; otherwise in a hover tooltip under the widget.
    var inline = true
    /// The time a clock or Keep awake shows; without one, the time the blocks are drawn. Script output ignores it.
    var date: Date?
    var fillsWidth = false
    var motion = BlockMotion()
    var accessibilityName: String? = nil
    let runAction: (BlockAction, [String: String]) -> Void
    @Environment(\.screenKind) private var screenKind

    var body: some View {
        let script = store.widgetScripts.scripts[widget.id]
        let temporaryFields = store.barPresentation.presentations[widget.id]?.temporaryFields
        let providerType = store.configuration?.providerType(of: widget)
        if let script, widget.isScriptOrProvider {
            let layout = block ?? widget.layout ?? widget.defaultLayout(script: script, providerType: providerType, temporaryFields: temporaryFields)
            if let layout {
                let needs = layout.dataNeeds(liveLeaves: true)
                let fields = narrowFields(for: script, needs: needs, temporaryFields: temporaryFields)
                let lists: [String: [[String: String]]] = needs.readsAll ? (script.output.lists ?? [:])
                    : Dictionary(uniqueKeysWithValues: needs.lists.compactMap { key in script.list(key).map { (key, $0) } })
                let values: [String: Double] = needs.readsAll ? (script.output.values ?? [:])
                    : Dictionary(uniqueKeysWithValues: needs.values.compactMap { key in script.value(key).map { (key, $0) } })
                let targets: [String: Double] = needs.readsAll ? (script.output.targets ?? [:])
                    : Dictionary(uniqueKeysWithValues: needs.targets.compactMap { key in script.target(key).map { (key, $0) } })
                let series: [String: [Double]] = needs.readsAll ? (script.output.series ?? [:])
                    : Dictionary(uniqueKeysWithValues: needs.series.compactMap { key in script.series(key).map { (key, $0) } })
                let samples = (needs.readsAll || needs.readsSamples) ? script.samples : []
                let styles = needs.readsAll ? (script.output.styles ?? [:]) : (needs.readsStyles ? script.outputStyles : [:])
                let menu = (needs.readsAll || needs.readsMenu) ? (script.chrome.menu ?? widget.menu ?? []) : []
                let blockView = PopupBlockView(block: layout, inheritedStyle: style.inherited, fields: fields,
                                               context: BlockContext(lists: lists, samples: samples, menu: menu, values: values, targets: targets,
                                                                     styles: styles, series: series,
                                                                     roles: store.configuration?.look(on: screenKind).roles ?? [:],
                                                                     inlineControlHeight: inline ? style.inherited.inlineControlHeight : nil,
                                                                     tooltipLineHeight: inline ? nil : style.inherited.lineHeight,
                                                                     fillsWidth: fillsWidth,
                                                                     open: { if store.barEditing.allowsWidgetActions { $0.open() } },
                                                                     quit: { if store.barEditing.allowsWidgetActions { confirmQuit($0) } },
                                                                     pressMenuBarItem: { if store.barEditing.allowsWidgetActions { store.appMenu.press($0) } },
                                                                     selectInputSource: { if store.barEditing.allowsWidgetActions { store.widgetScripts.selectInputSource($0, widget: widget) } },
                                                                     selectAudioDevice: { if store.barEditing.allowsWidgetActions { store.widgetScripts.selectAudioDevice($0, input: $1, widget: widget) } },
                                                                     states: style.states, tracksHover: style.tracksHover, appIcon: nil,
                                                                     motion: motion, liveScript: script, defaultIcon: widget.icon,
                                                                     temporaryFields: temporaryFields,
                                                                     runAction: runAction))
                if let accessibilityName {
                    blockView
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(accessibilityName)
                        .modifier(WidgetScriptAccessibilityValue(script: script, temporaryText: temporaryFields?["text"]))
                } else {
                    blockView
                }
            }
        } else {
            let label = store.label(for: widget, date: date ?? .now).overlaid(by: temporaryFields)
            let appIcon = widget.content == .activeApp ? store.appWatcher.activeApp?.icon : nil
            if let layout = block ?? widget.layout ?? widget.defaultLayout(label, output: script?.output, appIcon: appIcon != nil, providerType: providerType) {
                let blockView = PopupBlockView(block: layout, inheritedStyle: style.inherited, fields: label.fields,
                                               context: BlockContext(lists: script?.output.lists ?? [:], samples: script?.samples ?? [],
                                                                     menu: script?.chrome.menu ?? widget.menu ?? [],
                                                                     values: script?.output.values ?? [:],
                                                                     targets: script?.output.targets ?? [:],
                                                                     styles: script?.output.styles ?? [:],
                                                                     series: script?.output.series ?? [:],
                                                                     roles: store.configuration?.look(on: screenKind).roles ?? [:],
                                                                     inlineControlHeight: inline ? style.inherited.inlineControlHeight : nil,
                                                                     tooltipLineHeight: inline ? nil : style.inherited.lineHeight,
                                                                     fillsWidth: fillsWidth,
                                                                     open: { if store.barEditing.allowsWidgetActions { $0.open() } },
                                                                     quit: { if store.barEditing.allowsWidgetActions { confirmQuit($0) } },
                                                                     pressMenuBarItem: { if store.barEditing.allowsWidgetActions { store.appMenu.press($0) } },
                                                                     selectInputSource: { if store.barEditing.allowsWidgetActions { store.widgetScripts.selectInputSource($0, widget: widget) } },
                                                                     selectAudioDevice: { if store.barEditing.allowsWidgetActions { store.widgetScripts.selectAudioDevice($0, input: $1, widget: widget) } },
                                                                     states: style.states, tracksHover: style.tracksHover, appIcon: appIcon,
                                                                     motion: motion, runAction: runAction))
                if let accessibilityName {
                    blockView
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(accessibilityName)
                        .accessibilityValue(label.text)
                } else {
                    blockView
                }
            }
        }
    }

    private func narrowFields(for script: ScriptWidget, needs: BlockDataNeeds, temporaryFields: [String: String]?) -> [String: String] {
        if needs.readsAll {
            var fields = script.output.fields ?? [:]
            fields["text"] = script.output.text
            fields["icon"] = (script.output.icon ?? widget.icon) ?? ""
            if let temporaryFields { fields.merge(temporaryFields) { $1 } }
            return fields
        }
        var fields: [String: String] = [:]
        fields.reserveCapacity(needs.fields.count)
        for key in needs.fields {
            if let override = temporaryFields?[key] {
                fields[key] = override
            } else if key == "text" {
                fields["text"] = script.text
            } else if key == "icon" {
                fields["icon"] = (script.icon ?? widget.icon) ?? ""
            } else if let value = script.field(key) {
                fields[key] = value
            }
        }
        return fields
    }
}

private extension WidgetConfiguration {
    var isScriptOrProvider: Bool {
        switch content {
        case .script, .provider: true
        default: false
        }
    }
}

private struct WidgetScriptAccessibilityValue: ViewModifier {
    let script: ScriptWidget
    let temporaryText: String?

    func body(content: Content) -> some View {
        let text = temporaryText ?? script.text
        content.accessibilityValue(text.isEmpty ? script.valuePercent : text)
    }
}

private struct ActiveAppAnimation: ViewModifier {
    let enabled: Bool
    let animation: WidgetAnimation
    let app: NSRunningApplication?

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.animation(animation.value, value: app)
        } else {
            content
        }
    }
}

struct Sparkline: Shape {
    let samples: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, value) in samples.enumerated() {
            let point = CGPoint(x: rect.width * Double(60 - samples.count + index) / 59,
                                y: rect.height * (1 - min(max(value, 0), 1)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

private struct AppMenuRow: View {
    let widget: WidgetConfiguration
    let store: BarStore
    let defaults: WidgetStyle
    let appearance: WidgetAppearance
    let padding: EdgeInsets

    var body: some View {
        AppMenuView(appMenu: store.appMenu, items: store.appMenu.items,
                    displayMode: widget.appMenuDisplayMode, appIcon: store.appMenu.menuOwnerIcon,
                    appearance: appearance, padding: padding,
                    openAnchor: store.barPresentation.presentations[widget.id]?.innerPopupAnchor, open: { item, anchor in
            guard let popup = store.appMenu.popup(for: item) else { return }
            store.innerPopup.toggle(popup, widget: widget, defaults: defaults, store: store, anchor: anchor)
        }, requestAccess: store.windowClearance.requestAccess)
    }
}

/// The Apple logo as a button, drawn like the Apple menu's logo, for clicks that don't open the menu and until the menu is read.
private struct AppleLogoButton: View {
    let logo: String
    let appearance: WidgetAppearance
    let padding: EdgeInsets
    let label: String
    let help: String?
    let action: () -> Void
    let hover: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: logo).accessibilityLabel(label)
                .foregroundStyle(appearance.foreground)
                .padding(padding)
                .background {
                    if hovered { RoundedRectangle(cornerRadius: max(appearance.cornerRadius - 4, 0)).fill(appearance.hoverBackground) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? "")
        .animation(hoverAnimation(hovered, reduceMotion: reduceMotion), value: hovered)
        .onHover { inside in
            hovered = inside
            if inside { hover() }
        }
    }
}
