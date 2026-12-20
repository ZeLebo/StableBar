import SwiftUI

struct MenuBarItemsRow: View {
    static let itemSize: Double = 28
    static let padding: Double = 5

    let items: [MenuBarItem]
    let columns: Int?
    let appearance: WidgetAppearance
    let openAnchor: ObjectIdentifier?
    let open: (AXUIElement?, NSView) -> Void
    let hover: (String, NSView, Bool) -> Void
    let press: (AppMenuEntry) -> Void
    let place: (MenuBarItem, MenuBarItemPlacement) -> Void

    /// Splits `items` into lines of at most `columns` items in order, or one line when `columns` is nil or `<= 0`.
    static func lines<T>(for items: [T], columns: Int?) -> [[T]] {
        guard !items.isEmpty else { return [] }
        guard let columns, columns > 0 else { return [items] }
        return stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }

    /// Popup width in points for `itemCount` items wrapped at `columns`, including horizontal padding on both sides.
    static func popupWidth(itemCount: Int, columns: Int?) -> Double {
        let perLine = columns.flatMap { $0 > 0 ? min(itemCount, $0) : nil } ?? itemCount
        return Double(perLine) * itemSize + padding * 2
    }

    var body: some View {
        // Stacks rather than a Grid keep each line aligned to its leading edge once items can differ in width.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.lines(for: items, columns: columns).enumerated()), id: \.offset) { _, line in
                HStack(spacing: 0) {
                    ForEach(Array(line.enumerated()), id: \.offset) { _, item in
                        let entry = item.entry
                        MenuBarItemButton(entry: entry, appearance: appearance, openAnchor: openAnchor) { anchor in
                            if entry.hasSubmenu { open(entry.element, anchor) } else { press(entry) }
                        } hover: { anchor, inside in
                            if inside, openAnchor != nil, openAnchor != ObjectIdentifier(anchor) {
                                open(entry.hasSubmenu ? entry.element : nil, anchor)
                            }
                            hover(entry.title, anchor, inside)
                        }
                        .contextMenu {
                            MenuBarItemCommands(source: .item(item), shownCount: 0, isSymbol: false) { placement, _ in place(item, placement) }
                        }
                    }
                }
            }
        }
    }
}

private struct MenuBarItemButton: View {
    let entry: AppMenuEntry
    let appearance: WidgetAppearance
    let openAnchor: ObjectIdentifier?
    let click: (NSView) -> Void
    let hover: (NSView, Bool) -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool
    @State private var anchor = NSView()

    var body: some View {
        Button { click(anchor) } label: {
            Image(nsImage: entry.icon!).resizable().scaledToFit().frame(width: 18, height: 18)
                .styledAppIcon(entry.icon!.isTemplate ? .color : appearance.appIcons, color: appearance.foreground)
                .padding(5)
                .background(hovered || openAnchor == ObjectIdentifier(anchor) ? appearance.hoverBackground : AnyShapeStyle(Color.clear),
                            in: RoundedRectangle(cornerRadius: max(appearance.cornerRadius - 4, 0)))
                .overlay { if focused { FocusRingShape(shape: RoundedRectangle(cornerRadius: max(appearance.cornerRadius - 4, 0)), outset: 0) } }
                .background(MenuAnchor(view: anchor))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .accessibilityLabel(entry.title)
        .onHover { inside in
            hovered = inside
            hover(anchor, inside)
        }
    }
}
