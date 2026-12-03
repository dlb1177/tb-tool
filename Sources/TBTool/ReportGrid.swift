import AppKit
import SwiftUI
import TBCore

struct GridSort: Equatable {
    var column: Int
    var ascending: Bool
}

/// A sort named by its column's heading, so it can be handed from one grid to another.
struct NamedSort: Equatable {
    var title: String
    var ascending: Bool
}

/// One switch for the whole app: every trial balance and report screen hides or shows rows whose
/// amounts are all zero together, and the workbook export follows it.
struct HideZeroToggle: View {
    @AppStorage(HideZeroToggle.key) private var hideZero = true
    static let key = "view.hideZero"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    var body: some View {
        Toggle("Hide zero rows", isOn: $hideZero)
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help("Hide rows whose amounts are all zero. One switch for every trial balance and report (View ▸ Hide Zero Balance Rows, ⇧⌘0).")
    }
}

/// Where a grid's rows are, for the notes left on them: the screen (so a note's link can come
/// back), and the trial balance the lines belong to, if they belong to one.
struct NotePlace: Equatable {
    var place: String
    var entity: String? = nil
    /// The rows are binder files (their ids are paths in the binder).
    var files = false

    func target(for row: ReportRow) -> NoteTarget {
        if files { return .file(row.id) }
        if let id = row.entryID { return .entry(id) }
        if let id = row.accountID { return .account(id, entity: row.entityID ?? entity) }
        if let id = row.groupingID { return .grouping(id, entity: entity) }
        return .line(row.id, entity: entity)
    }
}

/// A report on screen: a filter box and row count over a native table with resizable,
/// reorderable, sortable columns, the first ones kept in view on the left, and the totals pinned
/// under it. Column widths, order and hidden columns are remembered per `key`.
struct GridPanel: View {
    @EnvironmentObject private var model: AppModel
    let table: ReportTable
    let key: String
    var onActivate: ((ReportRow) -> Void)? = nil
    /// The sort the grid opens with, if the table has that column.
    var initialSort: NamedSort? = nil
    /// Told whenever the person sorts by a column, or goes back to the table's own order.
    var onSort: ((NamedSort?) -> Void)? = nil
    /// Set where notes can be left on the rows.
    var notes: NotePlace? = nil

    @State private var query = ""
    @State private var filters = FilterSet()
    @State private var sort: GridSort?
    @State private var layoutToken = 0

    private var shown: ReportTable {
        var t = table.filtered(query, filters: filters)
        if let sort, sort.column < t.columns.count { t = t.sorted(by: sort.column, ascending: sort.ascending) }
        return t
    }

    private var filterColumns: [FilterColumn] {
        var out = table.columns.map { FilterColumn(title: $0.title, isAmount: $0.kind == .money) }
        // Any table of accounts can be filtered by account type, shown as a column or not.
        if table.rows.contains(where: { $0.accountType != nil }) && !out.contains(where: { $0.title == FilterCondition.accountTypeColumn }) {
            out.append(.accountType)
        }
        return out
    }

    var body: some View {
        let t = shown
        let total = table.rows.filter { $0.style == .normal }.count
        let visible = t.rows.filter { $0.style == .normal }.count
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchBox(prompt: "Filter rows — account, name, grouping, amount…", text: $query, icon: "line.3.horizontal.decrease.circle")
                    .frame(maxWidth: 320)
                FilterButton(filter: $filters, columns: filterColumns, storageKey: key)
                ColumnsButton(columns: table.columns, key: key, defaultFrozen: table.frozenCount, token: $layoutToken)
                if let sort, sort.column < table.columns.count {
                    Button {
                        self.sort = nil
                    } label: {
                        Label("Sorted by \(table.columns[sort.column].title) \(sort.ascending ? "↑" : "↓")", systemImage: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Back to chart order")
                }
                Spacer()
                Text(query.isEmpty && !filters.isActive ? "\(total) rows" : "\(visible) of \(total) rows")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text("Click a heading to sort · drag to reorder or resize · right-click a row for notes")
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            DataGrid(table: t, key: key, sort: $sort, onActivate: onActivate, layoutToken: layoutToken,
                     notes: notes, notesVersion: model.notesVersion, focus: model.gridFocus)
        }
        .onChange(of: table.columns) { _, new in
            if let s = sort, s.column >= new.count { sort = nil }
        }
        .onChange(of: sort) { _, new in
            onSort?(new.flatMap { s in s.column < table.columns.count ? NamedSort(title: table.columns[s.column].title, ascending: s.ascending) : nil })
        }
        .onAppear {
            if sort == nil, let initialSort, let i = table.columns.firstIndex(where: { $0.title == initialSort.title }) {
                sort = GridSort(column: i, ascending: initialSort.ascending)
            }
        }
    }
}

// MARK: - Remembered column layout

/// What a person did to a grid's columns: the order they dragged them into, the widths they set,
/// the ones they hid, and how many stay in view on the left. Kept per grid in the app's
/// preferences, so it is still there after switching screens or quitting. Columns never touched
/// stay automatic (sized to their content).
struct GridLayout: Codable, Equatable {
    var order: [String] = []
    var widths: [String: Double] = [:]
    var hidden: [String] = []
    /// How many columns are kept in view on the left. Nil is the table's own choice.
    var frozen: Int? = nil

    static func load(_ key: String) -> GridLayout {
        guard let data = UserDefaults.standard.data(forKey: "TBGridLayout.\(key)"),
              let layout = try? JSONDecoder().decode(GridLayout.self, from: data) else { return GridLayout() }
        return layout
    }

    func save(_ key: String) {
        if self == GridLayout() {
            UserDefaults.standard.removeObject(forKey: "TBGridLayout.\(key)")
        } else if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "TBGridLayout.\(key)")
        }
    }

    /// What each column is known by in a saved layout: its title, told apart when two share one.
    static func identifiers(for columns: [ReportColumn]) -> [String] {
        var used = Set<String>()
        return columns.enumerated().map { i, c in
            var ident = c.title.isEmpty ? "col\(i)" : c.title
            while used.contains(ident) { ident += "·" }
            used.insert(ident)
            return ident
        }
    }

    /// The columns in the order they are shown: the saved order, with columns it has never seen beside their neighbours.
    func ordered(_ identifiers: [String]) -> [String] {
        let here = Set(identifiers)
        return GridLayout.merge(order.filter { here.contains($0) }, identifiers)
    }

    /// `primary` in its own order, with each item of `secondary` it lacks slotted in after the
    /// item that precedes it in `secondary`. Used both ways: to place columns the saved order has
    /// never seen, and to keep the saved place of columns that aren't on screen right now.
    static func merge(_ primary: [String], _ secondary: [String]) -> [String] {
        var out = primary
        var have = Set(primary)
        for (i, item) in secondary.enumerated() where !have.contains(item) {
            if let before = secondary[..<i].last(where: { have.contains($0) }), let at = out.firstIndex(of: before) {
                out.insert(item, at: at + 1)
            } else {
                out.insert(item, at: 0)
            }
            have.insert(item)
        }
        return out
    }
}

/// The Columns button over a grid: a checklist of every column to show or hide, and how many
/// columns stay in view on the left.
struct ColumnsButton: View {
    /// Opens the list without a click, for the pictures in the manual.
    static let show = Notification.Name("TBToolShowColumns")

    let columns: [ReportColumn]
    let key: String
    let defaultFrozen: Int
    @Binding var token: Int
    @State private var open = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            Label("Columns", systemImage: "checklist")
        }
        .buttonStyle(.borderless)
        .help("Choose which columns to show, and how many stay in view on the left")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ColumnChooser(columns: columns, key: key, defaultFrozen: defaultFrozen, token: $token)
        }
        .onReceive(NotificationCenter.default.publisher(for: ColumnsButton.show)) { _ in open = true }
    }
}

struct ColumnChooser: View {
    let columns: [ReportColumn]
    let key: String
    let defaultFrozen: Int
    @Binding var token: Int
    @State private var layout = GridLayout()

    private var identifiers: [String] { GridLayout.identifiers(for: columns) }

    private func title(_ ident: String) -> String {
        guard let i = identifiers.firstIndex(of: ident) else { return ident }
        return columns[i].title.isEmpty ? "(untitled)" : columns[i].title
    }

    private func change(_ body: (inout GridLayout) -> Void) {
        body(&layout)
        layout.save(key)
        token += 1
    }

    var body: some View {
        let idents = layout.ordered(identifiers)
        let here = Set(identifiers)
        let shown = idents.filter { !layout.hidden.contains($0) }
        let frozen = min(layout.frozen ?? defaultFrozen, max(0, idents.count - 1))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Columns").font(.headline)
                Spacer()
                Text("\(shown.count) of \(idents.count) shown").foregroundStyle(.secondary).font(.callout)
            }
            HStack(spacing: 8) {
                Button("Show All") { change { l in l.hidden.removeAll { here.contains($0) } } }
                    .disabled(shown.count == idents.count)
                Button("Hide All Amounts") {
                    change { l in
                        let amounts = identifiers.enumerated().filter { columns[$0.offset].kind == .money }.map(\.element)
                        l.hidden = l.hidden.filter { !amounts.contains($0) } + amounts
                    }
                }
                .disabled(!columns.contains { $0.kind == .money } || !columns.contains { $0.kind == .text })
                .help("Untick every amount column, then tick the ones you want")
            }
            .controlSize(.small)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(idents.enumerated()), id: \.element) { n, ident in
                        Toggle(isOn: Binding(get: { !layout.hidden.contains(ident) }, set: { on in
                            // The last column showing stays.
                            if !on && shown.count <= 1 { return }
                            change { l in
                                l.hidden.removeAll { $0 == ident }
                                if !on { l.hidden.append(ident) }
                            }
                        })) {
                            HStack(spacing: 5) {
                                Text(title(ident))
                                if n < frozen {
                                    Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.tertiary)
                                        .help("Stays in view on the left")
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 340)
            Divider()
            Stepper(value: Binding(get: { frozen }, set: { n in change { $0.frozen = n == defaultFrozen ? nil : n } }),
                    in: 0...max(0, min(6, idents.count - 1))) {
                Text(frozen == 0 ? "No columns kept in view on the left" : "Keep the first \(frozen == 1 ? "column" : "\(frozen) columns") in view")
            }
            .help("The columns on the left that stay put while the rest scroll sideways, like frozen panes in Excel")
            HStack(spacing: 8) {
                Button("Fit Widths to Content") { change { l in for i in identifiers { l.widths[i] = nil } } }
                Button("Reset Order") { change { $0.order = [] } }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 290)
        .onAppear { layout = GridLayout.load(key) }
    }
}

// MARK: - Native table

/// Asks a grid to select and show one row: where a note's link leads.
struct GridFocus: Equatable {
    var place: String
    var target: NoteTarget
    var token: Int
}

struct DataGrid: NSViewRepresentable {
    var table: ReportTable
    var key: String
    @Binding var sort: GridSort?
    var onActivate: ((ReportRow) -> Void)?
    /// For a grid whose rows are things to act on (the binder's files): the rows that should be
    /// selected, what to tell when the selection changes, and the menu for a right-click.
    var selected: Set<String>? = nil
    var onSelect: ((Set<String>) -> Void)? = nil
    var menu: ((Set<String>) -> NSMenu?)? = nil
    /// The file a row stands for, if rows can be dragged out to Finder or another app.
    var dragURL: ((String) -> URL?)? = nil
    /// Goes up when the column layout was changed from outside the grid (the Columns checklist).
    var layoutToken = 0
    /// Where the rows are, when notes can be left on them; and a number that changes with the notes.
    var notes: NotePlace? = nil
    var notesVersion = 0
    var focus: GridFocus? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private func makeTable(_ coordinator: Coordinator) -> GridTableView {
        let tv = GridTableView()
        tv.style = .fullWidth
        tv.usesAlternatingRowBackgroundColors = true
        tv.allowsMultipleSelection = true
        tv.allowsColumnReordering = true
        tv.allowsColumnResizing = true
        tv.allowsColumnSelection = false
        tv.columnAutoresizingStyle = .noColumnAutoresizing
        tv.autosaveTableColumns = false
        tv.rowHeight = GridMetrics.rowHeight
        tv.intercellSpacing = NSSize(width: 0, height: 0)
        tv.gridStyleMask = [.solidVerticalGridLineMask]
        tv.gridColor = GridMetrics.gridColor
        tv.delegate = coordinator
        tv.dataSource = coordinator
        tv.target = coordinator
        tv.doubleAction = #selector(Coordinator.doubleClicked(_:))
        tv.copyHandler = { [weak coordinator] in coordinator?.copySelection() }
        tv.menuProvider = { [weak coordinator, weak tv] row in tv.flatMap { coordinator?.rowMenu(row, in: $0) } }
        tv.hoverHandler = { [weak coordinator] point in coordinator?.hover(point) }
        // Rows that stand for files can be dragged out, several at once; what receives them gets copies.
        tv.setDraggingSourceOperationMask(.copy, forLocal: false)
        tv.setDraggingSourceOperationMask([], forLocal: true)
        return tv
    }

    private func makeScroll(_ tv: NSTableView, scrollers: Bool) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = scrollers
        scroll.hasHorizontalScroller = scrollers
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        // The two halves of a grid scroll as one, which a bounce at the ends would pull apart.
        scroll.verticalScrollElasticity = .none
        scroll.documentView = tv
        scroll.contentView.postsBoundsChangedNotifications = true
        return scroll
    }

    func makeNSView(context: Context) -> GridContainerView {
        let coordinator = context.coordinator
        let tv = makeTable(coordinator)
        let pinnedTable = makeTable(coordinator)
        tv.partner = pinnedTable
        pinnedTable.partner = tv

        let headerMenu = NSMenu()
        headerMenu.delegate = coordinator
        tv.headerView?.menu = headerMenu
        pinnedTable.headerView?.menu = headerMenu

        let scroll = makeScroll(tv, scrollers: true)
        let side = makeScroll(pinnedTable, scrollers: false)
        side.horizontalScrollElasticity = .none

        let footer = GridFooterView()
        footer.tableView = tv
        footer.clipView = scroll.contentView
        footer.frozenTable = pinnedTable
        footer.onActivate = { [weak coordinator] row in coordinator?.parent.onActivate?(row) }
        footer.menuProvider = { [weak coordinator] row in coordinator?.footerMenu(row) }
        footer.markProvider = { [weak coordinator] row in coordinator?.mark(row) }

        let container = GridContainerView(scroll: scroll, side: side, footer: footer)
        coordinator.tableView = tv
        coordinator.frozen = pinnedTable
        coordinator.footer = footer
        coordinator.container = container
        for clip in [scroll.contentView, side.contentView] {
            NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.scrolled(_:)),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
        }
        // A scroll bar appearing under the main table changes how tall the columns beside it may be.
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.clipResized(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        coordinator.apply()
        return container
    }

    func updateNSView(_ container: GridContainerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: DataGrid
        /// The table that scrolls sideways, and the one beside it holding the columns kept in view.
        weak var tableView: GridTableView?
        weak var frozen: GridTableView?
        weak var footer: GridFooterView?
        weak var container: GridContainerView?
        /// The rows that scroll, and the total lines pinned under them.
        private var rows: [ReportRow] = []
        private var pinned: [ReportRow] = []
        private var columns: [ReportColumn] = []
        private var identifiers: [String] = []
        private var shownTable: ReportTable?
        private var appliedKey = ""
        private var appliedLayout = 0
        private var appliedNotes = -1
        private var appliedFocus = -1
        private var syncingSort = false
        private var layout = GridLayout()
        /// Widths this grid set itself, by column. A column whose width differs was resized by hand.
        private var autoWidths: [String: CGFloat] = [:]
        private var building = false
        private var syncingSelection = false
        private var mirroring = false
        private var syncingScroll = false

        init(_ parent: DataGrid) { self.parent = parent }

        private var tables: [GridTableView] { [frozen, tableView].compactMap { $0 } }
        /// Every column, the ones kept in view first.
        private var allColumns: [NSTableColumn] { tables.flatMap(\.tableColumns) }

        private func selectedIDs(_ tv: NSTableView) -> Set<String> {
            Set(tv.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].id : nil })
        }

        // MARK: Right-click

        private func label(_ row: ReportRow) -> String {
            let words = row.cells.compactMap { cell -> String? in
                if case .text(let s) = cell, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s.trimmingCharacters(in: .whitespaces) }
                return nil
            }
            let line = words.prefix(2).joined(separator: " ")
            let title = parent.table.title
            return title.isEmpty ? line : (line.isEmpty ? title : "\(title) · \(line)")
        }

        /// The marker a row carries when it has notes.
        func mark(_ row: ReportRow) -> NoteMark? {
            guard let place = parent.notes else { return nil }
            return AppModel.shared.noteMark(on: place.target(for: row), place: place.place)
        }

        private func noteItems(_ row: ReportRow) -> [NSMenuItem] {
            guard let place = parent.notes else { return [] }
            let target = place.target(for: row)
            let model = AppModel.shared
            let name = target.kind == .line ? label(row) : (model.engagement?.label(for: target) ?? label(row))
            return model.noteMenuItems(on: target, place: place.place, label: name.isEmpty ? label(row) : name)
        }

        func rowMenu(_ row: Int, in tv: GridTableView) -> NSMenu? {
            if let make = parent.menu { return make(selectedIDs(tv)) }
            let menu = NSMenu()
            let copy = NSMenuItem(title: "Copy", action: #selector(GridTableView.copy(_:)), keyEquivalent: "c")
            copy.target = tv
            menu.addItem(copy)
            let all = NSMenuItem(title: "Select All", action: #selector(NSTableView.selectAll(_:)), keyEquivalent: "a")
            all.target = tv
            menu.addItem(all)
            if row >= 0, row < rows.count {
                let items = noteItems(rows[row])
                if !items.isEmpty {
                    menu.addItem(.separator())
                    items.forEach(menu.addItem)
                }
            }
            return menu
        }

        func footerMenu(_ row: ReportRow) -> NSMenu? {
            let items = noteItems(row)
            guard !items.isEmpty else { return nil }
            let menu = NSMenu()
            items.forEach(menu.addItem)
            return menu
        }

        // MARK: The total of the selected rows, shown while the pointer rests on them

        private let totals = SelectionTotals()

        /// What the selected rows add up to, column by column. Accounts are added if any are
        /// selected; otherwise the grouping lines that are, leaving out a subgroup whose grouping
        /// is selected too (its amounts are already inside it).
        func selectionTotals() -> (count: Int, lines: [(String, Money)])? {
            guard let tv = tableView, tv.selectedRowIndexes.count >= 2 else { return nil }
            let picked = tv.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0] }
            let ids = Set(picked.map(\.id))
            var counted = picked.filter { $0.style == .normal && ($0.parentRowID.map { !ids.contains($0) } ?? true) }
            if counted.isEmpty {
                counted = picked.filter { ($0.style == .subtotal || $0.style == .total) && ($0.parentRowID.map { !ids.contains($0) } ?? true) }
            }
            guard counted.count >= 2 else { return nil }
            var lines: [(String, Money)] = []
            for col in allColumns where !col.isHidden {
                guard let i = identifiers.firstIndex(of: col.identifier.rawValue), columns[i].kind == .money else { continue }
                var sum = Money.zero
                for row in counted where i < row.cells.count {
                    if case .money(let m) = row.cells[i] { sum += m }
                }
                lines.append((columns[i].title, sum))
            }
            return lines.isEmpty ? nil : (counted.count, lines)
        }

        /// The pointer moved over the grid (`point`, in the window), or left it (nil).
        func hover(_ point: NSPoint?) {
            guard let tv = tableView, let point, let window = tv.window else {
                totals.hide()
                return
            }
            // Either half of the grid: only how far down the pointer is matters.
            let row = tv.row(at: NSPoint(x: tv.visibleRect.minX + 1, y: tv.convert(point, from: nil).y))
            guard row >= 0, tv.selectedRowIndexes.contains(row), let sums = selectionTotals() else {
                totals.hide()
                return
            }
            totals.show(count: sums.count, lines: sums.lines, at: window.convertPoint(toScreen: point), in: window)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !mirroring, let changed = notification.object as? NSTableView else { return }
            // The two halves show one selection.
            if let other = tables.first(where: { $0 !== changed }), other.selectedRowIndexes != changed.selectedRowIndexes {
                mirroring = true
                other.selectRowIndexes(changed.selectedRowIndexes, byExtendingSelection: false)
                mirroring = false
            }
            if changed.selectedRowIndexes.count < 2 { totals.hide() }
            guard !syncingSelection, let onSelect = parent.onSelect else { return }
            let ids = selectedIDs(changed)
            DispatchQueue.main.async { onSelect(ids) }
        }

        private func select(_ indexes: IndexSet) {
            mirroring = true
            for tv in tables { tv.selectRowIndexes(indexes, byExtendingSelection: false) }
            mirroring = false
        }

        /// Makes the table's selection the one asked for, without reporting it back.
        private func syncSelection() {
            guard let tv = tableView, let want = parent.selected, selectedIDs(tv) != want else { return }
            syncingSelection = true
            select(IndexSet(rows.indices.filter { want.contains(rows[$0].id) }))
            syncingSelection = false
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            totals.hide()
        }

        func apply() {
            guard let tv = tableView else { return }
            let t = parent.table
            var changed = shownTable != t
            let old = shownTable.map { GridMetrics.split($0.rows).body } ?? []
            let selectedIDs = Set(tv.selectedRowIndexes.compactMap { $0 < old.count ? old[$0].id : nil })
            if changed { (rows, pinned) = GridMetrics.split(t.rows) }
            if t.columns.map(\.title) != columns.map(\.title) || t.columns.map(\.kind) != columns.map(\.kind) || parent.key != appliedKey
                || parent.layoutToken != appliedLayout {
                rebuildColumns(t.columns)
                changed = true
            } else if changed {
                growAutomaticColumns()
            }
            if parent.notesVersion != appliedNotes {
                appliedNotes = parent.notesVersion
                if parent.notes != nil { changed = true }
            }
            let desired = parent.sort.flatMap { s in s.column < identifiers.count ? [NSSortDescriptor(key: identifiers[s.column], ascending: s.ascending)] : nil } ?? []
            for table in tables where table.sortDescriptors != desired {
                syncingSort = true
                table.sortDescriptors = desired
                syncingSort = false
            }
            if changed {
                shownTable = t
                syncingSelection = parent.selected != nil
                mirroring = true
                for table in tables { table.reloadData() }
                mirroring = false
                select(IndexSet(rows.indices.filter { (parent.selected ?? selectedIDs).contains(rows[$0].id) }))
                syncingSelection = false
                footer?.show(rows: pinned, columns: columns, identifiers: identifiers)
                container?.needsLayout = true
            } else {
                syncSelection()
            }
            showFocus()
        }

        /// Selects and scrolls to the row a note's link points at, once.
        private func showFocus() {
            guard let focus = parent.focus, focus.token != appliedFocus, let place = parent.notes, place.place == focus.place,
                  let tv = tableView else { return }
            appliedFocus = focus.token
            func matches(_ row: ReportRow) -> Bool {
                let t = place.target(for: row)
                guard t.kind == focus.target.kind, t.key == focus.target.key else { return false }
                return t.entity == nil || focus.target.entity == nil || t.entity == focus.target.entity
            }
            if let i = rows.firstIndex(where: matches) {
                syncingSelection = parent.selected != nil
                select([i])
                syncingSelection = false
                DispatchQueue.main.async { [weak self] in
                    for table in self?.tables ?? [] { table.scrollRowToVisible(i) }
                    tv.window?.makeFirstResponder(tv)
                }
            } else if !pinned.contains(where: matches) {
                DispatchQueue.main.async { AppModel.shared.status = "That line isn't showing here just now. It may be hidden as a zero row, or filtered out." }
            }
        }

        // MARK: Columns

        private func rebuildColumns(_ cols: [ReportColumn]) {
            guard let tv = tableView, let fz = frozen else { return }
            building = true
            defer { building = false }
            for table in [tv, fz] {
                for c in table.tableColumns { table.removeTableColumn(c) }
            }
            columns = cols
            identifiers = GridLayout.identifiers(for: cols)
            appliedKey = parent.key
            appliedLayout = parent.layoutToken
            layout = GridLayout.load(parent.key)
            autoWidths = [:]
            var made: [String: NSTableColumn] = [:]
            for (i, c) in cols.enumerated() {
                let ident = identifiers[i]
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(ident))
                col.title = c.title
                col.minWidth = 36
                col.maxWidth = 2400
                col.resizingMask = .userResizingMask
                col.headerCell.alignment = c.kind == .money ? .right : .left
                col.headerToolTip = c.title
                col.sortDescriptorPrototype = NSSortDescriptor(key: ident, ascending: c.kind == .text)
                // A width set by hand wins; otherwise the narrowest width that shows everything in the column.
                if let saved = layout.widths[ident] {
                    col.width = CGFloat(saved)
                } else {
                    let fit = fitWidth(i, title: col)
                    autoWidths[ident] = fit
                    col.width = fit
                }
                col.isHidden = layout.hidden.contains(ident)
                made[ident] = col
            }
            // The order they were last dragged into; columns that order has never seen fall in beside their neighbours.
            // The first few stay in view on the left, in a table of their own beside the one that scrolls.
            let ordered = layout.ordered(identifiers)
            let keep = max(0, min(layout.frozen ?? parent.table.frozenCount, ordered.count - 1))
            for (n, ident) in ordered.enumerated() {
                if let col = made[ident] { (n < keep ? fz : tv).addTableColumn(col) }
            }
            container?.needsLayout = true
        }

        /// The narrowest width that shows the heading and every value in the column without cutting any off.
        private func fitWidth(_ index: Int, title column: NSTableColumn) -> CGFloat {
            let heading = ceil(column.headerCell.cellSize.width) + 14  // room for the sort arrow
            let content = GridMetrics.contentWidth(column: index, kind: columns[index].kind, rows: rows, pinned: pinned)
            return min(max(heading, content, 44), columns[index].kind == .money ? 400 : 560)
        }

        /// When the figures change (an import, an entry being typed), automatic columns widen to keep
        /// everything visible. They don't shrink again until the grid is rebuilt, so nothing jumps about.
        private func growAutomaticColumns() {
            building = true
            defer { building = false }
            for col in allColumns {
                let ident = col.identifier.rawValue
                guard let auto = autoWidths[ident], abs(col.width - auto) < 0.5, let i = identifiers.firstIndex(of: ident) else { continue }
                let fit = fitWidth(i, title: col)
                if fit > col.width + 0.5 {
                    autoWidths[ident] = fit
                    col.width = fit
                }
            }
            container?.needsLayout = true
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            footer?.needsDisplay = true
            container?.needsLayout = true
            guard !building, let col = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
            let ident = col.identifier.rawValue
            if let auto = autoWidths[ident], abs(col.width - auto) < 0.5 { return }
            autoWidths[ident] = nil
            layout.widths[ident] = Double(col.width)
            layout.save(parent.key)
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            footer?.needsDisplay = true
            guard !building else { return }
            layout.order = GridLayout.merge(allColumns.map(\.identifier.rawValue), layout.order)
            layout.save(parent.key)
            // The note marker sits in whichever column is first.
            for table in tables { table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns)) }
        }

        /// Double-clicking a column's edge fits it to its content.
        func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
            guard column >= 0, column < tableView.tableColumns.count else { return 100 }
            let col = tableView.tableColumns[column]
            guard let i = identifiers.firstIndex(of: col.identifier.rawValue) else { return col.width }
            return fitWidth(i, title: col)
        }

        @objc func clipResized(_ notification: Notification) {
            container?.needsLayout = true
        }

        /// Either half scrolled: the other follows up and down, and the totals follow sideways.
        @objc func scrolled(_ notification: Notification) {
            footer?.needsDisplay = true
            totals.hide()
            guard !syncingScroll, let moved = notification.object as? NSClipView,
                  let other = tables.compactMap({ $0.enclosingScrollView?.contentView }).first(where: { $0 !== moved }),
                  abs(other.bounds.origin.y - moved.bounds.origin.y) > 0.01 else { return }
            syncingScroll = true
            other.scroll(to: NSPoint(x: other.bounds.origin.x, y: moved.bounds.origin.y))
            other.enclosingScrollView?.reflectScrolledClipView(other)
            syncingScroll = false
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row < rows.count, let url = parent.dragURL?(rows[row].id) else { return nil }
            return url as NSURL
        }

        /// The first column showing, where a row's note marker goes.
        private var leadColumn: NSTableColumn? { allColumns.first { !$0.isHidden } }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let ci = identifiers.firstIndex(of: tableColumn.identifier.rawValue), row < rows.count else { return nil }
            let r = rows[row]
            let isMoney = columns[ci].kind == .money
            let reuse = NSUserInterfaceItemIdentifier(isMoney ? "money" : "text")
            let cell = (tableView.makeView(withIdentifier: reuse, owner: nil) as? GridCell) ?? GridCell(identifier: reuse, money: isMoney)
            let content: ReportCell = ci < r.cells.count ? r.cells[ci] : .empty
            cell.configure(content, emphasized: r.style != .normal)
            cell.setMark(tableColumn === leadColumn ? mark(r) : nil)
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let v = GridRowView()
            v.style = row < rows.count ? rows[row].style : .normal
            v.band = row < rows.count ? ReportBand(rows[row]) : .none
            return v
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !syncingSort else { return }
            var next: GridSort? = nil
            if let d = tableView.sortDescriptors.first, let key = d.key, let i = identifiers.firstIndex(of: key) {
                // A third click on the same heading returns to chart order.
                let first = columns[i].kind == .text
                if let old = oldDescriptors.first, old.key == key, old.ascending != first, d.ascending == first {
                    next = nil
                } else {
                    next = GridSort(column: i, ascending: d.ascending)
                }
            }
            DispatchQueue.main.async { self.parent.sort = next }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let r = sender.clickedRow
            guard r >= 0, r < rows.count else { return }
            parent.onActivate?(rows[r])
        }

        /// Selected rows (or every row, totals included) as tab-separated text with the visible column headings.
        func copySelection() {
            guard let tv = tableView else { return }
            let all = tv.selectedRowIndexes.isEmpty
            let picked = all ? rows + pinned : tv.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0] }
            let order = allColumns.filter { !$0.isHidden }.compactMap { identifiers.firstIndex(of: $0.identifier.rawValue) }
            var lines = [order.map { columns[$0].title }.joined(separator: "\t")]
            for row in picked {
                lines.append(order.map { c -> String in
                    guard c < row.cells.count else { return "" }
                    switch row.cells[c] {
                    case .empty: return ""
                    case .text(let s): return s.replacingOccurrences(of: "\t", with: " ")
                    case .money(let m): return m.plain
                    }
                }.joined(separator: "\t"))
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n") + "\n", forType: .string)
        }

        // MARK: Column visibility (header right-click)

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            for col in allColumns {
                let item = NSMenuItem(title: col.title.isEmpty ? "(untitled)" : col.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = col
                item.state = col.isHidden ? .off : .on
                menu.addItem(item)
            }
            menu.addItem(.separator())
            for (title, action) in [("Show All Columns", #selector(showAll)), ("Fit Column Widths to Content", #selector(resetWidths)),
                                    ("Reset Column Order", #selector(resetOrder))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }

        @objc private func toggleColumn(_ sender: NSMenuItem) {
            guard let col = sender.representedObject as? NSTableColumn else { return }
            let visible = allColumns.filter { !$0.isHidden }.count
            if !col.isHidden && visible <= 1 { return }
            col.isHidden.toggle()
            rememberHidden()
        }

        @objc private func showAll() {
            allColumns.forEach { $0.isHidden = false }
            rememberHidden()
        }

        private func rememberHidden() {
            let here = Set(identifiers)
            // Keep what was hidden on columns that aren't on screen right now.
            layout.hidden = layout.hidden.filter { !here.contains($0) } + allColumns.filter(\.isHidden).map(\.identifier.rawValue)
            layout.save(parent.key)
            refresh()
        }

        /// Forgets hand-set widths, so every column goes back to fitting its content.
        @objc private func resetWidths() {
            for ident in identifiers { layout.widths[ident] = nil }
            layout.save(parent.key)
            refresh()
        }

        @objc private func resetOrder() {
            layout.order = []
            layout.save(parent.key)
            refresh()
        }

        private func refresh() {
            columns = []
            shownTable = nil
            apply()
        }
    }
}

enum GridMetrics {
    static let rowHeight: CGFloat = 22
    static var gridColor: NSColor { NSColor.separatorColor.withAlphaComponent(0.35) }
    /// Space left of the text, right of text, and right of a debit (so it lines up with a credit's closing bracket).
    static let leading: CGFloat = 8, trailing: CGFloat = 8, debitTrailing: CGFloat = 12.5

    static func font(money: Bool, emphasized: Bool) -> NSFont {
        money ? .monospacedDigitSystemFont(ofSize: 12, weight: emphasized ? .semibold : .regular)
              : .systemFont(ofSize: 12, weight: emphasized ? .semibold : .regular)
    }

    /// The total lines that end a table — a total row and any subtotals after it (net income, tax
    /// basis). They are pinned under the grid so they stay in view while the rows scroll.
    static func split(_ rows: [ReportRow]) -> (body: [ReportRow], pinned: [ReportRow]) {
        var start = rows.count
        while start > 0, rows.count - start < 4, rows[start - 1].style == .total || rows[start - 1].style == .subtotal { start -= 1 }
        guard let first = rows[start...].firstIndex(where: { $0.style == .total }) else { return (rows, []) }
        return (Array(rows[..<first]), Array(rows[first...]))
    }

    /// Width needed to show every value of a column in full, padding included.
    static func contentWidth(column: Int, kind: ReportColumn.Kind, rows: [ReportRow], pinned: [ReportRow]) -> CGFloat {
        var widest: CGFloat = 0
        func measure(_ s: String, emphasized: Bool, padding: CGFloat) {
            let w = (s as NSString).size(withAttributes: [.font: font(money: kind == .money, emphasized: emphasized)]).width
            widest = max(widest, ceil(w) + padding)
        }
        for emphasized in [false, true] {
            let group = (rows + pinned).filter { ($0.style != .normal) == emphasized }
            if kind == .money {
                // The widest figures are the largest debit and the largest credit.
                var debit: Money?, credit: Money?
                var text: [String] = []
                for r in group where column < r.cells.count {
                    switch r.cells[column] {
                    case .money(let m):
                        if m.cents >= 0 { if debit.map({ m.cents > $0.cents }) ?? true { debit = m } } else if credit.map({ m.cents < $0.cents }) ?? true { credit = m }
                    case .text(let s): text.append(s)
                    case .empty: break
                    }
                }
                if let debit { measure(debit.isZero ? "–" : debit.formatted, emphasized: emphasized, padding: leading + debitTrailing + 3) }
                if let credit { measure(credit.formatted, emphasized: emphasized, padding: leading + trailing + 3) }
                for s in text.sorted(by: { $0.count > $1.count }).prefix(3) { measure(s, emphasized: emphasized, padding: leading + trailing + 3) }
            } else {
                var longest: [String] = []
                for r in group where column < r.cells.count {
                    if case .text(let s) = r.cells[column], !s.isEmpty { longest.append(s) }
                }
                // Character count is close enough to pick the candidates; the few longest are measured for real.
                for s in longest.sorted(by: { $0.count > $1.count }).prefix(4) { measure(s, emphasized: emphasized, padding: leading + trailing + 3) }
            }
        }
        return widest
    }
}

/// The scrolling table, the columns kept in view on its left, and the total lines fixed underneath.
final class GridContainerView: NSView {
    let scroll: NSScrollView
    let side: NSScrollView
    let footer: GridFooterView
    private let divider = GridDivider()

    init(scroll: NSScrollView, side: NSScrollView, footer: GridFooterView) {
        self.scroll = scroll
        self.side = side
        self.footer = footer
        super.init(frame: .zero)
        addSubview(scroll)
        addSubview(side)
        addSubview(divider)
        addSubview(footer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// How wide the columns kept in view are, held to a share of the grid so the rest can still be reached.
    var sideWidth: CGFloat {
        guard let table = side.documentView as? NSTableView else { return 0 }
        let wanted = table.tableColumns.filter { !$0.isHidden }.reduce(CGFloat(0)) { $0 + $1.width }
        return wanted <= 0 ? 0 : min(wanted, max(60, floor(bounds.width * 0.6)))
    }

    override func layout() {
        super.layout()
        let h = min(footer.height, max(0, bounds.height - 60))
        let w = sideWidth
        let line: CGFloat = w > 0 ? 1 : 0
        footer.sideWidth = w + line
        footer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        scroll.frame = NSRect(x: w + line, y: h, width: max(0, bounds.width - w - line), height: bounds.height - h)
        // A scroll bar that is always showing takes room under the main table only; keep the two the same height.
        var under: CGFloat = 0
        if scroll.scrollerStyle == .legacy, let bar = scroll.horizontalScroller, !bar.isHidden { under = bar.frame.height }
        side.isHidden = w <= 0
        side.frame = NSRect(x: 0, y: h + under, width: w, height: max(0, bounds.height - h - under))
        divider.isHidden = w <= 0
        divider.frame = NSRect(x: w, y: h, width: line, height: bounds.height - h)
        footer.needsDisplay = true
    }
}

/// The line between the columns kept in view and the ones that scroll.
final class GridDivider: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.28).setFill()
        bounds.fill()
    }
}

/// Draws the pinned total lines in step with the table above: same column positions, widths,
/// order and horizontal scroll, so each total sits under its column.
final class GridFooterView: NSView {
    weak var tableView: NSTableView?
    weak var clipView: NSClipView?
    /// The columns kept in view on the left, and how much room they take.
    weak var frozenTable: NSTableView?
    var sideWidth: CGFloat = 0
    var onActivate: ((ReportRow) -> Void)?
    var menuProvider: ((ReportRow) -> NSMenu?)?
    var markProvider: ((ReportRow) -> NoteMark?)?
    private var rows: [ReportRow] = []
    private var columns: [ReportColumn] = []
    private var identifiers: [String] = []

    override var isFlipped: Bool { true }

    var height: CGFloat { rows.isEmpty ? 0 : CGFloat(rows.count) * GridMetrics.rowHeight + 1 }

    func show(rows: [ReportRow], columns: [ReportColumn], identifiers: [String]) {
        self.rows = rows
        self.columns = columns
        self.identifiers = identifiers
        isHidden = rows.isEmpty
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let tv = tableView, !rows.isEmpty else { return }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        bounds.fill()
        for (n, row) in rows.enumerated() {
            let y = 1 + CGFloat(n) * GridMetrics.rowHeight
            NSColor.labelColor.withAlphaComponent(n == 0 ? 0.45 : 0.2).setFill()
            NSRect(x: 0, y: y - 1, width: bounds.width, height: 1).fill()
        }
        var marked = false
        // The columns kept in view sit still; the rest move with the table's sideways scroll, behind them.
        let frozenWidth = (frozenTable?.tableColumns.contains { !$0.isHidden } ?? false) ? sideWidth : 0
        if let fz = frozenTable, frozenWidth > 0 {
            draw(columnsOf: fz, from: 0, width: frozenWidth - 1, shift: fz.enclosingScrollView?.contentView.bounds.minX ?? 0, marked: &marked)
            NSColor.labelColor.withAlphaComponent(0.28).setFill()
            NSRect(x: frozenWidth - 1, y: 0, width: 1, height: bounds.height).fill()
        }
        draw(columnsOf: tv, from: frozenWidth, width: bounds.width - frozenWidth, shift: clipView?.bounds.minX ?? 0, marked: &marked)
    }

    private func draw(columnsOf tv: NSTableView, from left: CGFloat, width: CGFloat, shift: CGFloat, marked: inout Bool) {
        guard width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSRect(x: left, y: 0, width: width, height: bounds.height).clip()
        let lead = !marked
        var first = true
        for (ci, col) in tv.tableColumns.enumerated() where !col.isHidden {
            guard let i = identifiers.firstIndex(of: col.identifier.rawValue), i < columns.count else { continue }
            for (n, row) in rows.enumerated() {
                var cell = tv.rect(ofColumn: ci)
                cell.origin.x += left - shift
                cell.origin.y = 1 + CGFloat(n) * GridMetrics.rowHeight
                cell.size.height = GridMetrics.rowHeight
                guard cell.maxX > left, cell.minX < left + width else { continue }
                GridMetrics.gridColor.setFill()
                NSRect(x: cell.maxX - 1, y: cell.minY, width: 1, height: GridMetrics.rowHeight).fill()
                draw(i < row.cells.count ? row.cells[i] : .empty, money: columns[i].kind == .money, in: cell)
                if lead, first, let mark = markProvider?(row) { NoteMark.draw(mark, in: cell, flipped: true) }
            }
            if first { marked = true }
            first = false
        }
    }

    private func draw(_ content: ReportCell, money: Bool, in cell: NSRect) {
        var text = "", color = NSColor.labelColor, trailing = GridMetrics.trailing
        switch content {
        case .empty: return
        case .text(let s): text = s
        case .money(let m):
            text = m.isZero ? "–" : m.formatted
            if m.isZero { color = .secondaryLabelColor }
            if m.cents >= 0 { trailing = GridMetrics.debitTrailing }
        }
        let style = NSMutableParagraphStyle()
        style.alignment = money ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        let font = GridMetrics.font(money: money, emphasized: true)
        let line = ceil(font.ascender - font.descender + font.leading)
        let rect = NSRect(x: cell.minX + GridMetrics.leading, y: cell.minY + (cell.height - line) / 2 - 0.5,
                          width: max(0, cell.width - GridMetrics.leading - trailing), height: line)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func row(at event: NSEvent) -> ReportRow? {
        let y = convert(event.locationInWindow, from: nil).y
        let n = Int((y - 1) / GridMetrics.rowHeight)
        return n >= 0 && n < rows.count ? rows[n] : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else { return super.mouseDown(with: event) }
        if let row = row(at: event) { onActivate?(row) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        row(at: event).flatMap { menuProvider?($0) } ?? super.menu(for: event)
    }
}

final class GridTableView: NSTableView {
    var copyHandler: (() -> Void)?
    /// The menu for a right-click on a row.
    var menuProvider: ((Int) -> NSMenu?)?
    /// Told where the pointer is as it moves over the table, and nil when it leaves.
    var hoverHandler: ((NSPoint?) -> Void)?
    /// The other half of the grid: the columns kept in view, or the ones that scroll.
    weak var partner: GridTableView?
    private var tracking: NSTrackingArea?
    private var keyObservers: [NSObjectProtocol] = []

    /// True while either half of the grid has the keyboard, so both show the selection the same way.
    var pairHasFocus: Bool {
        guard let window, window.isKeyWindow, let first = window.firstResponder else { return false }
        return first === self || first === partner
    }

    private func refreshSelectionLook() {
        enumerateAvailableRowViews { view, _ in
            view.isEmphasized = false  // the row view turns this back on while the pair has the keyboard
            view.needsDisplay = true
        }
    }

    private func focusMoved() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshSelectionLook()
            self?.partner?.refreshSelectionLook()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        focusMoved()
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        focusMoved()
        return ok
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        keyObservers = []
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.focusMoved()
            })
        }
    }

    deinit { keyObservers.forEach(NotificationCenter.default.removeObserver) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        hoverHandler?(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverHandler?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        hoverHandler?(nil)
        super.mouseDown(with: event)
        // The click may have finished a selection: show its total without waiting for the pointer to move.
        if let window, window.isKeyWindow { hoverHandler?(window.mouseLocationOutsideOfEventStream) }
    }

    @objc func copy(_ sender: Any?) { copyHandler?() }

    /// A right-click on a row that isn't selected selects it first, as Finder does.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 {
            if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
            if let custom = menuProvider?(row) { return custom }
        }
        return super.menu(for: event)
    }
}

/// The small panel that follows the pointer over a selection of rows and shows what they add
/// up to in each column.
final class SelectionTotals {
    private var panel: NSPanel?
    private let view = TotalsView()

    func show(count: Int, lines: [(String, Money)], at screenPoint: NSPoint, in parent: NSWindow) {
        view.set(title: "\(count) rows selected", lines: lines)
        let size = view.fittingSize
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isFloatingPanel = true
            p.level = .popUpMenu
            p.hasShadow = true
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = true
            p.contentView = view
            self.panel = p
            return p
        }()
        // Below and to the right of the pointer, kept on the screen.
        var origin = NSPoint(x: screenPoint.x + 16, y: screenPoint.y - size.height - 14)
        if let visible = (parent.screen ?? NSScreen.main)?.visibleFrame {
            if origin.x + size.width > visible.maxX - 6 { origin.x = screenPoint.x - size.width - 12 }
            if origin.y < visible.minY + 6 { origin.y = screenPoint.y + 16 }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if !panel.isVisible { panel.orderFront(nil) }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private final class TotalsView: NSView {
        private var title = ""
        private var lines: [(String, Money)] = []
        private let titleFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        private let labelFont = NSFont.systemFont(ofSize: 12)
        private let amountFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        private let rowHeight: CGFloat = 18, pad: CGFloat = 10, gap: CGFloat = 18

        override var isFlipped: Bool { true }

        func set(title: String, lines: [(String, Money)]) {
            self.title = title
            self.lines = lines
            needsDisplay = true
        }

        private func text(_ m: Money) -> String { m.isZero ? "–" : m.formatted }

        private var widths: (label: CGFloat, amount: CGFloat) {
            let label = lines.map { ($0.0 as NSString).size(withAttributes: [.font: labelFont]).width }.max() ?? 0
            let amount = lines.map { (text($0.1) as NSString).size(withAttributes: [.font: amountFont]).width }.max() ?? 0
            return (ceil(label), ceil(amount) + 6)
        }

        override var fittingSize: NSSize {
            let w = widths
            let titleWidth = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
            return NSSize(width: max(w.label + gap + w.amount, titleWidth) + 2 * pad, height: 2 * pad + 18 + CGFloat(lines.count) * rowHeight)
        }

        override func draw(_ dirtyRect: NSRect) {
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            NSColor.windowBackgroundColor.setFill()
            box.fill()
            NSColor.separatorColor.setStroke()
            box.stroke()
            (title as NSString).draw(at: NSPoint(x: pad, y: pad - 1), withAttributes: [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor])
            let w = widths
            for (n, line) in lines.enumerated() {
                let y = pad + 18 + CGFloat(n) * rowHeight
                (line.0 as NSString).draw(at: NSPoint(x: pad, y: y), withAttributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
                let amount = text(line.1)
                let size = (amount as NSString).size(withAttributes: [.font: amountFont])
                // Debits sit a little in from the edge so their last digit lines up with a credit's, inside its bracket.
                let x = bounds.width - pad - size.width - (line.1.cents >= 0 ? 4.5 : 0)
                (amount as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: amountFont, .foregroundColor: line.1.isZero ? NSColor.secondaryLabelColor : NSColor.labelColor])
            }
            _ = w
        }
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

/// The corner marker on a line that has notes: orange while any is open, grey once all are cleared.
enum NoteMark: Equatable {
    case open, cleared

    var color: NSColor { self == .open ? .systemOrange : NSColor.tertiaryLabelColor }

    /// A small triangle in the cell's top right corner, as a spreadsheet marks a comment.
    static func draw(_ mark: NoteMark, in cell: NSRect, flipped: Bool) {
        let size: CGFloat = 7
        let top = flipped ? cell.minY : cell.maxY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: cell.maxX - 1 - size, y: top))
        path.line(to: NSPoint(x: cell.maxX - 1, y: top))
        path.line(to: NSPoint(x: cell.maxX - 1, y: flipped ? top + size : top - size))
        path.close()
        mark.color.setFill()
        path.fill()
    }
}

final class GridRowView: NSTableRowView {
    var style: ReportRow.Style = .normal
    /// The shaded band the row sits on, the same as in the Excel and PDF exports: a section, a
    /// grouping that heads its accounts, a subgroup. The colours follow light and dark mode.
    var band = ReportBand.none

    /// A grid is two tables side by side. Whichever has the keyboard, both show the selection as active.
    override var isEmphasized: Bool {
        get { super.isEmphasized }
        set { super.isEmphasized = newValue || ((superview as? GridTableView)?.pairHasFocus ?? false) }
    }

    static func color(_ band: ReportBand) -> NSColor? {
        switch band {
        case .section: return NSColor.systemBlue.withAlphaComponent(0.24)
        case .group: return NSColor.systemBlue.withAlphaComponent(0.12)
        case .subgroup: return NSColor.systemBlue.withAlphaComponent(0.055)
        case .entry: return NSColor.labelColor.withAlphaComponent(0.07)
        case .total: return NSColor.labelColor.withAlphaComponent(0.10)
        case .none, .columns: return nil
        }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if let color = GridRowView.color(band) {
            // Over the window's own colour, so the tint is the same on striped and plain rows.
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
            color.setFill()
            bounds.fill(using: .sourceOver)
            if band == .total {
                NSColor.labelColor.withAlphaComponent(0.45).setFill()
                NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            }
            return
        }
        guard style == .total || style == .subtotal else { return }
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        bounds.fill()
        NSColor.labelColor.withAlphaComponent(style == .total ? 0.45 : 0.2).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// The corner triangle on a cell whose row has notes.
private final class NoteCorner: NSView {
    var mark = NoteMark.open { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { NoteMark.draw(mark, in: bounds, flipped: true) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class GridCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private var trailing: NSLayoutConstraint!
    private var corner: NoteCorner?

    init(identifier: NSUserInterfaceItemIdentifier, money: Bool) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.alignment = money ? .right : .left
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        textField = label
        trailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            trailing,
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows or hides the note marker in the cell's corner.
    func setMark(_ mark: NoteMark?) {
        guard let mark else {
            corner?.isHidden = true
            return
        }
        if corner == nil {
            let c = NoteCorner()
            c.translatesAutoresizingMaskIntoConstraints = false
            addSubview(c)
            NSLayoutConstraint.activate([
                c.topAnchor.constraint(equalTo: topAnchor), c.trailingAnchor.constraint(equalTo: trailingAnchor),
                c.widthAnchor.constraint(equalToConstant: 9), c.heightAnchor.constraint(equalToConstant: 9),
            ])
            corner = c
        }
        corner?.mark = mark
        corner?.isHidden = false
    }

    func configure(_ content: ReportCell, emphasized: Bool) {
        switch content {
        case .empty:
            label.stringValue = ""
            label.toolTip = nil
        case .text(let s):
            label.stringValue = s
            label.font = .systemFont(ofSize: 12, weight: emphasized ? .semibold : .regular)
            label.textColor = .labelColor
            label.toolTip = s.count > 24 ? s : nil
            trailing.constant = -8
        case .money(let m):
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: emphasized ? .semibold : .regular)
            label.toolTip = nil
            if m.isZero {
                label.stringValue = "–"
                label.textColor = emphasized ? .secondaryLabelColor : .tertiaryLabelColor
                trailing.constant = -12.5
            } else {
                label.stringValue = m.formatted
                label.textColor = .labelColor
                // Keep the last digit of debits and credits in one column.
                trailing.constant = m.cents < 0 ? -8 : -12.5
            }
        }
    }
}

/// A small green / orange pill used for "in balance" style checks.
struct CheckBadge: View {
    let ok: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(ok ? Color.green : Color.orange)
            .labelStyle(.titleAndIcon)
    }
}
