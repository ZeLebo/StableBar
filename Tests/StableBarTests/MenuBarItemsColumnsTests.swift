import AppKit
import ApplicationServices
import Foundation
import SwiftUI
import Testing
@testable import StableBar

private func sampleMenuBarItems(count: Int) -> [MenuBarItem] {
    let icon = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!
    icon.isTemplate = true
    return (0..<count).map { index in
        MenuBarItem(entry: AppMenuEntry(title: "Item \(index)", element: AXUIElementCreateSystemWide(), isEnabled: true,
                                        isChecked: false, hasSubmenu: false, icon: icon),
                    bundleID: "com.example.item\(index)", appName: "App \(index)", identifier: "item.\(index)")
    }
}

private func columns(of json: String) throws -> Int? {
    let url = FileManager.default.temporaryDirectory.appending(path: "menu-bar-items-columns-\(UUID().uuidString).json")
    var loader = ConfigurationLoader()
    let configuration = try loader.load(url, data: Data(json.utf8))
    guard case let .menuBarItems(_, _, _, _, columns) = configuration.widgets.first?.content else {
        Issue.record("Expected a menuBarItems widget.")
        return nil
    }
    return columns
}

@Test func menuBarItemsColumnsDecodesValidValuesAndTokenReferences() throws {
    #expect(try columns(of: #"{"widgets":[{"id":"items","type":"menuBarItems","position":"right"}]}"#) == nil)
    #expect(try columns(of: #"{"widgets":[{"id":"items","type":"menuBarItems","position":"right","columns":null}]}"#) == nil)
    #expect(try columns(of: #"{"widgets":[{"id":"items","type":"menuBarItems","position":"right","columns":1}]}"#) == 1)
    #expect(try columns(of: #"{"widgets":[{"id":"items","type":"menuBarItems","position":"right","columns":6}]}"#) == 6)
    #expect(try columns(of: #"{"tokens":{"rowColumns":4},"widgets":[{"id":"items","type":"menuBarItems","position":"right","columns":"@token.rowColumns"}]}"#) == 4)
}

@Test(arguments: ["0", "-3", "2.5"])
func menuBarItemsColumnsRejectsInvalidValues(value: String) {
    #expect(throws: (any Error).self) {
        try columns(of: #"{"widgets":[{"id":"items","type":"menuBarItems","position":"right","columns":\#(value)}]}"#)
    }
}

@Test @MainActor func menuBarItemsRowLinesWrapInMenuBarOrder() {
    #expect(MenuBarItemsRow.lines(for: [Int](), columns: nil).isEmpty)
    #expect(MenuBarItemsRow.lines(for: [Int](), columns: 4).isEmpty)
    let items = Array(0..<10)
    #expect(MenuBarItemsRow.lines(for: items, columns: nil) == [items])
    #expect(MenuBarItemsRow.lines(for: Array(0..<8), columns: 4) == [[0, 1, 2, 3], [4, 5, 6, 7]])
    let partial = MenuBarItemsRow.lines(for: items, columns: 4)
    #expect(partial == [[0, 1, 2, 3], [4, 5, 6, 7], [8, 9]])
    #expect(partial.flatMap { $0 } == items)
    #expect(MenuBarItemsRow.lines(for: [10, 20, 30], columns: 1) == [[10], [20], [30]])
    #expect(MenuBarItemsRow.lines(for: [10, 20, 30], columns: 6) == [[10, 20, 30]])
}

@Test @MainActor func menuBarItemsPopupWidthAndContentRespectColumns() {
    #expect(MenuBarItemsRow.popupWidth(itemCount: 10, columns: nil) == 290)
    #expect(MenuBarItemsRow.popupWidth(itemCount: 13, columns: 5) == 150)
    #expect(MenuBarItemsRow.popupWidth(itemCount: 3, columns: 6) == 94)
    #expect(MenuBarItemsRow.popupWidth(itemCount: 0, columns: 6) == 10)
    #expect(MenuBarItemsRow.popupWidth(itemCount: 5, columns: 0) == 150)
    #expect(MenuBarItemsRow.lines(for: Array(0..<5), columns: 0) == [Array(0..<5)])

    let items = sampleMenuBarItems(count: 13)
    let popup = AppMenu.menuBarItemsPopup(items, columns: 5)
    #expect(popup.style.width == 150)
    guard case let .menuBarItems(popupItems, columns) = popup.layout.content else {
        Issue.record("Expected menuBarItems popup content.")
        return
    }
    #expect(popupItems.map(\.key) == items.map(\.key))
    #expect(columns == 5)
}

@Test @MainActor func menuBarItemsRowHostingSizeMatchesWrappedAndSingleLineLayouts() {
    let items = sampleMenuBarItems(count: 10)
    let appearance = WidgetAppearance(WidgetStyle(), defaults: WidgetStyle())

    let wrapped = NSHostingView(rootView: MenuBarItemsRow(
        items: items, columns: 4, appearance: appearance, openAnchor: nil,
        open: { _, _ in }, hover: { _, _, _ in }, press: { _ in }, place: { _, _ in }))
    #expect(wrapped.fittingSize == NSSize(width: 4 * 28, height: 3 * 28))

    let singleLine = NSHostingView(rootView: MenuBarItemsRow(
        items: items, columns: nil, appearance: appearance, openAnchor: nil,
        open: { _, _ in }, hover: { _, _, _ in }, press: { _ in }, place: { _, _ in }))
    #expect(singleLine.fittingSize == NSSize(width: 10 * 28, height: 28))
}

@Test func barLinkCarriesMenuBarItemsColumns() {
    let carried = BarLink.carried([
        "id": .string("items"),
        "type": .string("menuBarItems"),
        "position": .string("right"),
        "columns": .number(5),
    ])
    #expect(carried?["columns"] == .number(5))
}

@Test @MainActor func configurationEditorSetsClearsAndResetsMenuBarItemsColumns() throws {
    let fixture = try ThemeGalleryFixture(#"{"widgets":[{"id":"items","type":"menuBarItems","position":"right"}]}"#)
    defer { fixture.close() }
    let store = try fixture.store()
    defer { store.stop() }
    let editor = ConfigurationEditor(store: store)

    editor.set(["columns": .number(6)], for: "items")
    #expect(editor.properties(for: "items")["columns"] == .number(6))
    #expect(store.configuration?.widgets.first?.content == .menuBarItems(openOnHover: true, rightClickInMenuBar: false, shown: [], hidden: [], columns: 6))
    #expect(editor.error == nil)

    editor.set(["columns": .null], for: "items")
    #expect(editor.properties(for: "items")["columns"] == .null)
    #expect(store.configuration?.widgets.first?.content == .menuBarItems(openOnHover: true, rightClickInMenuBar: false, shown: [], hidden: [], columns: nil))
    #expect(editor.error == nil)

    editor.set(["columns": .number(6)], for: "items")
    let widget = try #require(store.configuration?.widgets.first)
    editor.reset(widget)
    #expect(editor.properties(for: "items") == ["id": .string("items"), "type": .string("menuBarItems"), "position": .string("right")])
    #expect(editor.error == nil)
}
