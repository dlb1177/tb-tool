import AppKit
import TBCore

/// Development aid: `TBTool --tb-open file.json --tb-snapshot outDir` walks the main screens and
/// every window the app can open, writes a PNG of each, and quits. Used to check the interface
/// without clicking through it.
enum Snapshotter {
    static func run(into dir: URL) {
        let model = AppModel.shared
        model.quiet = true
        // --tb-light: take the pictures in the light appearance whatever the system is set to.
        if CommandLine.arguments.contains("--tb-light") { NSApp.appearance = NSAppearance(named: .aqua) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let args = CommandLine.arguments
        func files(_ flag: String) -> [URL] {
            args.indices.filter { args[$0] == flag && $0 + 1 < args.count }.map { URL(fileURLWithPath: args[$0 + 1]) }
        }

        var steps: [(String, () -> Void)] = [
            ("consolidated", { model.selection = .consolidated }),
        ]
        let first = model.engagement?.entities.first
        if let first {
            steps.append(("entity", { model.selection = .entity(first.id) }))
            steps.append(("entity-grouped", { UserDefaults.standard.set(true, forKey: "entity.byGrouping") }))
            // Select a few rows and rest the pointer on them: the panel with their total in each column.
            steps.append(("selection-total", {
                UserDefaults.standard.set(false, forKey: "entity.byGrouping")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let table = find(GridTableView.self, in: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }?.contentView) else { return }
                    table.selectRowIndexes(IndexSet(3...7), byExtendingSelection: false)
                    let rect = table.rect(ofRow: 5)
                    table.hoverHandler?(table.convert(NSPoint(x: rect.minX + 420, y: rect.midY), to: nil))
                }
            }))
            steps.append(("selection-cleared", {
                find(GridTableView.self, in: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }?.contentView)?.deselectAll(nil)
            }))
            // Click a heading while laid out by grouping: the list goes plain, sorted, and the button with it.
            steps.append(("entity-grouped-sorted", {
                guard let table = find(GridTableView.self, in: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }?.contentView),
                      let column = table.tableColumns.first(where: { $0.title == "Unadjusted" }), let proto = column.sortDescriptorPrototype else { return }
                table.sortDescriptors = [proto]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    FileHandle.standardError.write(Data("by grouping after sorting: \(UserDefaults.standard.bool(forKey: "entity.byGrouping"))\n".utf8))
                }
            }))
            steps.append(("entity-plain", { UserDefaults.standard.set(false, forKey: "entity.byGrouping") }))
        }
        steps.append(("journal", { model.selection = .journal }))
        steps.append(("accounts", { model.selection = .accounts }))
        steps.append(("groupings", { model.selection = .groupings }))
        steps.append(("reports", {
            UserDefaults.standard.set(ReportKind.consolidating.rawValue, forKey: "reports.kind")
            model.selection = .reports
        }))
        steps.append(("reports-journal", {
            UserDefaults.standard.set(ReportKind.journal.rawValue, forKey: "reports.kind")
            model.selection = .reports
        }))
        // The exports themselves, written beside the pictures so they can be looked at.
        steps.append(("exports", {
            UserDefaults.standard.set(ReportKind.consolidating.rawValue, forKey: "reports.kind")
            guard let ledger = model.ledger else { return }
            let reports = Reports(ledger: ledger)
            try? PDFReport.data([reports.journalReport()]).write(to: dir.appendingPathComponent("journal.pdf"))
            try? PDFReport.data([reports.consolidating(basis: .book, hideZero: true, prior: 1)]).write(to: dir.appendingPathComponent("consolidating.pdf"))
            try? PDFReport.data([reports.groupingSummary(basis: .book, detail: true, prior: 0, hideZero: true)]).write(to: dir.appendingPathComponent("grouping-detail.pdf"))
            try? PDFReport.data(reports.workbook(prior: 1, hideZero: true).filter { !$0.flat && $0.sheetName != "Accounts" }).write(to: dir.appendingPathComponent("all.pdf"))
            try? Exporter.xlsx(reports.workbook(prior: 1, hideZero: true)).write(to: dir.appendingPathComponent("workbook.xlsx"))
            try? Data(Exporter.csv(reports.journalReport(), heading: true).utf8).write(to: dir.appendingPathComponent("journal.csv"))
        }))
        steps.append(("binder", { model.selection = .binder }))
        steps.append(("change-log", { model.selection = .changeLog }))
        if let tree = model.binder, let target = tree.unindexed.first(where: { !$0.isFolder }) ?? tree.files.first(where: { !$0.parentPath.isEmpty }) {
            steps.append(("binder-index", { model.showSetIndex(for: target.path) }))
        }
        if let first {
            steps.append(("entity-details", {
                Windows.shared.closeAll()
                model.showEntityDetails(first.id)
            }))
        }
        if let entry = model.engagement?.journalEntries.first {
            steps.append(("editor", { model.editEntry(entry.id) }))
            // Type into the reference picker: every indexed file in the binder, narrowed as you type.
            steps.append(("reference-search", {
                guard let window = NSApp.windows.first(where: { $0.title.hasPrefix("Journal Entry") }),
                      let field = findAll(SearchTextField.self, in: window.contentView).first(where: { ($0.placeholderString ?? "").hasPrefix("Add a reference") }) else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.string = "state"
                field.textDidChange(Notification(name: NSText.didChangeNotification, object: field.currentEditor()))
            }))
            steps.append(("activity", {
                Windows.shared.closeAll()
                model.showActivity(accountID: entry.lines.first?.account ?? "", entityID: nil)
            }))
        }
        if let first, first.balances.count >= 2 {
            // A new entry window: type into the account search, then show the unposted entry on the trial balance.
            steps.append(("editor-new", {
                Windows.shared.closeAll()
                model.selection = .entity(first.id)
                model.newEntry(.adjusting, entityID: first.id)
            }))
            steps.append(("account-search", {
                guard let window = NSApp.windows.first(where: { $0.title == "New Journal Entry" }),
                      let field = find(SearchTextField.self, in: window.contentView) else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.string = "tax"
                field.textDidChange(Notification(name: NSText.didChangeNotification, object: field.currentEditor()))
            }))
            let draft = JournalEntry(number: "AJE-DRAFT", type: .adjusting, date: model.engagement?.periodEnd ?? "", description: "Being typed",
                                     lines: [JELine(entity: first.id, account: first.balances[0].account, amount: Money(cents: 250_000)),
                                             JELine(entity: first.id, account: first.balances[1].account, amount: Money(cents: -250_000))])
            steps.append(("live-preview", {
                Windows.shared.closeAll()
                model.setDraft(draft, id: draft.id)
                model.showActivity(accountID: first.balances[0].account, entityID: first.id)
            }))
            steps.append(("live-preview-cleared", { model.setDraft(nil, id: draft.id) }))
            steps.append(("balances", {
                Windows.shared.closeAll()
                model.showBalanceEditor(entityID: first.id, priorYear: nil)
            }))
        }
        // Grouping screens: the list with its subgroups, the editor, and the accounts behind a grouping.
        if let e = model.engagement {
            let used = Set(e.accounts.compactMap(\.grouping))
            let sub = e.groupings.first { $0.parent != nil }
            let pick = sub.flatMap { e.parentGrouping(of: $0) } ?? e.groupings.first { used.contains($0.id) }
            if let pick {
                steps.append(("group-detail", {
                    Windows.shared.closeAll()
                    model.selection = .groupings
                    model.showGroupDetail(groupingID: pick.id, basis: .book)
                }))
                steps.append(("grouping-editor", {
                    Windows.shared.closeAll()
                    model.showGroupingEditor(GroupingDraft(pick), sections: e.groupingSections)
                }))
            }
        }
        steps.append(("new-account", {
            Windows.shared.closeAll()
            model.showNewAccount()
        }))
        steps.append(("settings", {
            Windows.shared.closeAll()
            model.showSettings()
        }))
        steps.append(("app-settings", {
            Windows.shared.closeAll()
            model.showAppSettings()
        }))
        steps.append(("app-settings-binder", {
            Windows.shared.closeAll()
            UserDefaults.standard.set("binder", forKey: "settings.tab")
            model.showAppSettings()
        }))
        steps.append(("app-settings-reset", {
            Windows.shared.closeAll()
            UserDefaults.standard.set("groupings", forKey: "settings.tab")
        }))
        steps.append(("rollforward", {
            Windows.shared.closeAll()
            model.showRollForward()
        }))
        steps.append(("links", {
            Windows.shared.closeAll()
            model.showFixLinks()
        }))
        steps.append(("grouping-import", {
            Windows.shared.closeAll()
            var list = GroupingList.standard
            list.name = "Sample list"
            list.groupings.removeLast(3)
            list.groupings.append(Grouping(id: "S19", code: "S19", name: "OTHER DEDUCTIONS", section: "Page 1 Accounts"))
            model.showGroupingImport(GroupingImportRequest(sourceName: "Sample", list: list))
        }))
        steps.append(("filters", {
            Windows.shared.closeAll()
            let sample = FilterSet(matchAll: true, conditions: [
                FilterCondition(column: "Consolidated", op: .atLeast, value: "10,000"),
                FilterCondition(column: "Grp", op: .isEmpty),
                FilterCondition(column: "Consolidated", op: .between, value: "1", value2: "500"),
                FilterCondition(column: "", op: .contains, value: "rent"),
                FilterCondition(column: FilterCondition.accountTypeColumn, op: .notEquals, value: "Expense"),
            ])
            Windows.shared.show("filters-demo", title: "Filters", size: NSSize(width: 660, height: 360), minSize: NSSize(width: 660, height: 300)) {
                FilterEditor(filter: .constant(sample), columns: [FilterColumn(title: "Account", isAmount: false), FilterColumn(title: "Grp", isAmount: false),
                                                                  FilterColumn(title: "Consolidated", isAmount: true), .accountType], storageKey: "demo")
            }
        }))
        steps.append(("setup", {
            Windows.shared.closeAll()
            model.newFilePanel()
        }))
        steps.append(("windows-closed", { Windows.shared.closeAll() }))

        // --tb-import <file> (repeatable): show the import confirmation for each file.
        let importFiles = files("--tb-import")
        for (n, url) in importFiles.enumerated() {
            steps.append(("import-\(n + 1)", {
                model.cancelAllImports()
                model.queueImports([url])
            }))
        }
        if !importFiles.isEmpty { steps.append(("import-closed", { model.cancelAllImports() })) }
        // --tb-conflict <file>: import it over the first trial balance and show the account-name review.
        if let url = files("--tb-conflict").first, let first {
            steps.append(("name-review", {
                model.cancelAllImports()
                model.queueImports([url], replacing: first.id)
                if !model.importQueue.isEmpty { model.importQueue[0].reviewNames = true }
            }))
            steps.append(("name-review-closed", { model.cancelAllImports() }))
        }
        // --tb-chart <file>: show the chart of accounts import for it.
        if let url = files("--tb-chart").first {
            steps.append(("chart-import", {
                if let chart = try? ChartTransfer.read(url: url) {
                    model.showChartImport(ChartImportRequest(sourceName: url.lastPathComponent, chart: chart))
                }
            }))
            steps.append(("chart-closed", { Windows.shared.closeAll() }))
        }

        // --tb-views: walk the screens that depend on view preferences (grouping layouts, the reports
        // while an entry is being typed, zero rows shown, a column resized and moved and then come
        // back to). It changes this binary's preferences, so it is kept out of the plain run.
        if args.contains("--tb-views"), let first, first.balances.count >= 2 {
            let defaults = UserDefaults.standard
            let draft = JournalEntry(number: "AJE-LIVE", type: .adjusting, date: model.engagement?.periodEnd ?? "", description: "Being typed",
                                     lines: [JELine(entity: first.id, account: first.balances[0].account, amount: Money(cents: 99_999_00)),
                                             JELine(entity: first.id, account: first.balances[1].account, amount: Money(cents: -99_999_00))])
            steps.append(("view-groupings", {
                defaults.set("groupings", forKey: "consolidated.layout")
                model.selection = .consolidated
            }))
            steps.append(("view-detail", { defaults.set("detail", forKey: "consolidated.layout") }))
            steps.append(("view-reports-live", {
                defaults.set(ReportKind.groupingSummary.rawValue, forKey: "reports.kind")
                model.setDraft(draft, id: draft.id)
                model.selection = .reports
                if let g = model.engagement?.account(first.balances[0].account)?.grouping { model.showGroupDetail(groupingID: g, basis: .book) }
            }))
            steps.append(("view-accounts-live", { model.selection = .accounts }))
            steps.append(("view-zero-shown", {
                Windows.shared.closeAll()
                model.setDraft(nil, id: draft.id)
                defaults.set(false, forKey: HideZeroToggle.key)
                defaults.set("accounts", forKey: "consolidated.layout")
                model.selection = .consolidated
            }))
            steps.append(("view-zero-hidden", { defaults.set(true, forKey: HideZeroToggle.key) }))
            // Resize one column and drag another, as a person would; leave the screen and come back.
            steps.append(("view-columns-changed", {
                model.selection = .entity(first.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let table = find(GridTableView.self, in: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }?.contentView
                                           ?? NSApp.windows.first?.contentView) else { return }
                    if let name = table.tableColumns.first(where: { $0.title == "Name" }) { name.width = 150 }
                    let from = table.column(withIdentifier: NSUserInterfaceItemIdentifier("Tax Basis"))
                    if from >= 0 { table.moveColumn(from, toColumn: 3) }
                    if let rje = table.tableColumns.first(where: { $0.title == "RJE" }) {
                        // Hidden through the same path the header menu uses.
                        table.headerView?.menu?.delegate?.menuNeedsUpdate?(table.headerView!.menu!)
                        if let item = table.headerView?.menu?.items.first(where: { ($0.representedObject as? NSTableColumn) === rje }) {
                            _ = item.target?.perform(item.action, with: item)
                        }
                    }
                }
            }))
            steps.append(("view-columns-away", { model.selection = .journal }))
            steps.append(("view-columns-back", {
                model.selection = .entity(first.id)
                FileHandle.standardError.write(Data("saved layout: \(GridLayout.load("entity"))\n".utf8))
            }))
            steps.append(("view-columns-reset", {
                GridLayout().save("entity")
                model.selection = .consolidated
            }))
        }

        // With --tb-exercise the run also changes the file (use a scratch copy): it posts entries,
        // undoes one, edits a balance, brings in a prior year, exports, and rolls forward — so saving,
        // backups, undo, and export are exercised for real.
        if args.contains("--tb-exercise"), let e = model.engagement, let entity = first, entity.balances.count >= 2 {
            let a = entity.balances[0].account, b = entity.balances[1].account
            func entry(_ type: JEType, _ cents: Int64) -> JournalEntry {
                JournalEntry(number: e.nextEntryNumber(for: type), type: type, date: e.periodEnd, description: "Exercise \(type.label)",
                             lines: [JELine(entity: entity.id, account: a, amount: Money(cents: cents)),
                                     JELine(entity: entity.id, account: b, amount: Money(cents: -cents))])
            }
            steps.append(("posted", {
                var je = entry(.adjusting, 123_456)
                je.rollForward = .withAmounts
                je.references = [FileReference(path: "Workpapers/Moved away.xlsx")]
                model.mutate("Post AJE") { try $0.post(je) }
                model.selection = .entity(entity.id)
            }))
            // A separate step, so it lands in its own undo group (undo groups by run-loop event).
            steps.append(("posted-2", { model.mutate("Post RJE") { try $0.post(entry(.reclassifying, 5_000)) } }))
            steps.append(("undone", { model.undoManager?.undo() }))
            steps.append(("posted-reversing", {
                var je = entry(.adjusting, 77_700)
                je.number = model.engagement?.nextEntryNumber(for: .adjusting) ?? je.number
                je.description = "Exercise accrual to reverse"
                je.lines[0].memo = "Accrued at year end"
                je.rollForward = .reversal
                model.mutate("Post AJE") { try $0.post(je) }
            }))
            steps.append(("rejected", {
                // Must be refused: a non-eliminating entry across two trial balances.
                var bad = entry(.taxOnly, 100)
                if e.entities.count > 1 { bad.lines[1].entity = e.entities[1].id }
                let accepted = model.mutate("Post TJE") { try $0.post(bad) }
                model.alert = nil
                model.status = accepted ? "EXERCISE FAILED: cross-entity entry accepted" : "Cross-entity tax-only entry correctly refused"
            }))
            steps.append(("balance-edited", {
                // Move 10.00 between the first two accounts by hand; the trial balance stays in balance.
                var balances = model.engagement!.editableBalances(entity: entity.id)
                balances[0].amount += Money(cents: 1_000)
                balances[1].amount -= Money(cents: 1_000)
                model.mutate("Edit Balances") { try $0.setBalances(balances, for: entity.id) }
            }))
            // --tb-prior <file>: bring a file in as the first trial balance's prior year.
            for url in files("--tb-prior") {
                steps.append(("prior-import", {
                    let year = (model.engagement?.currentYear ?? 2026) - 1
                    model.queueImports([url], replacing: entity.id, priorYear: year)
                }))
                steps.append(("prior-committed", {
                    guard let request = model.importQueue.first, let e = model.engagement, let year = request.priorYear else { return }
                    let guess = TBImporter.bestGuess(sheets: request.sheets, profiles: model.importProfiles, knownTypes: e.accountTypes)
                    let p = TBImporter.evaluate(request.sheets[guess.sheetIndex], guess.mapping, sourceName: request.sourceName, knownTypes: e.accountTypes)
                    model.commitImport(request, tb: p.tb, mapping: guess.mapping, header: nil, target: entity.id, newName: "", rememberLayout: false, priorYear: year)
                    model.alert = nil
                }))
            }
            steps.append(("links-broken", {
                model.selection = .journal
                model.showFixLinks()
            }))
            steps.append(("exported", {
                Windows.shared.closeAll()
                model.quickExport()
                model.selection = .journal
            }))
            // Commit each --tb-import file through the same path the Import button uses.
            for (n, url) in importFiles.enumerated() {
                steps.append(("committed-\(n + 1)", {
                    model.queueImports([url])
                    guard let request = model.importQueue.first, let e = model.engagement else { return }
                    let guess = TBImporter.bestGuess(sheets: request.sheets, profiles: model.importProfiles, knownTypes: e.accountTypes)
                    let p = TBImporter.evaluate(request.sheets[guess.sheetIndex], guess.mapping, sourceName: request.sourceName, knownTypes: e.accountTypes)
                    model.commitImport(request, tb: p.tb, mapping: guess.mapping, header: guess.mapping.headerRow.map { request.sheets[guess.sheetIndex].rows[$0] },
                                       target: nil, newName: "Imported \(n + 1) " + request.suggestedName, rememberLayout: false)
                    model.alert = nil
                }))
            }
            steps.append(("rolled-forward", {
                guard let folder = model.folder, let year = model.engagement?.currentYear else { return }
                // The binder goes too: next year's folder beside this one, every file by its default.
                let next = BinderRoller.defaultDestination(for: folder, fromYear: year, toYear: year + 1)
                let dest = next.appendingPathComponent(Engagement.rolledFileName(model.fileURL?.lastPathComponent ?? "TB.json", from: year, to: year + 1))
                var choices = model.binder.map(BinderRoller.defaultChoices) ?? [:]
                // One of each: the first file a placeholder, the last left behind.
                if let files = model.binder?.files, files.count >= 2 {
                    choices[files[0].path] = .placeholder
                    choices[files[files.count - 1].path] = .skip
                }
                if model.rollForward(RollForwardOptions(), to: dest, binderChoices: model.binder == nil ? nil : choices) { model.open(dest) }
                model.alert = nil
                model.selection = .binder
            }))
            steps.append(("rolled-journal", { model.selection = .journal }))
        }

        // With --tb-binder-demo the run works in the binder (use a scratch copy): it signs files
        // off, changes one afterwards, closes a folder, and opens the windows that confirm a drag
        // and a drop from Finder.
        if args.contains("--tb-binder-demo"), let tree = model.binder {
            let files = tree.indexedFiles.filter { !$0.isPlaceholder }
            steps.append(("binder-marks", {
                Windows.shared.closeAll()
                model.selection = .binder
                for (n, file) in files.prefix(6).enumerated() {
                    model.toggleSignOff(.prepared, on: file.path)
                    if n < 4 { model.toggleSignOff(.reviewed, on: file.path) }
                    if n < 2 { model.toggleSignOff(.secondReviewed, on: file.path) }
                }
                // One workpaper is changed after it was signed off.
                if files.count > 3, let handle = try? FileHandle(forWritingTo: tree.url(files[3])) {
                    handle.seekToEndOfFile()
                    handle.write(Data(" ".utf8))
                    try? handle.close()
                }
                if let folder = tree.folders.last(where: { !$0.children.isEmpty && $0.depth == 0 }) { model.collapsedFolders = [folder.path] }
                model.refreshBinder()
            }))
            let support = tree.folders.first { $0.children.filter { !$0.isFolder && $0.index != nil }.count >= 2 && $0.name.contains("Financials") } ?? tree.folders.first { $0.children.filter { !$0.isFolder && $0.index != nil }.count >= 2 }
            if let support {
                let inside = support.children.filter { !$0.isFolder && $0.index != nil }
                steps.append(("binder-move", { model.showBinderMove(inside[0].path, .after(inside[min(3, inside.count - 1)].path)) }))
            }
            if let placeholder = tree.files.first(where: { $0.isPlaceholder && $0.index != nil }), let arriving = tree.unindexed.first(where: { !$0.isFolder }) ?? tree.unfiled.first {
                steps.append(("binder-replace", {
                    Windows.shared.closeAll()
                    model.showBinderMove(arriving.path, .onto(placeholder.path))
                }))
            }
            steps.append(("binder-add", {
                Windows.shared.closeAll()
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let incoming = ["Bank statement - Brighton.pdf", "Bank statement - Clayton.pdf"].map { dir.appendingPathComponent($0) }
                incoming.forEach { try? Data("x".utf8).write(to: $0) }
                let target = tree.folders.first { $0.name.contains("Support") } ?? tree.folders[0]
                model.showAddToBinder(incoming, folderPath: target.path)
            }))
            steps.append(("binder-flat", {
                Windows.shared.closeAll()
                UserDefaults.standard.set(true, forKey: "binder.flat")
                model.selection = .binder
            }))
            steps.append(("binder-nested", { UserDefaults.standard.set(false, forKey: "binder.flat") }))
            if let placeholder = tree.files.first(where: { $0.isPlaceholder && $0.index != nil }) {
                steps.append(("binder-arrive", {
                    Windows.shared.closeAll()
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let url = dir.appendingPathComponent("Lender statement - December.pdf")
                    try? Data("x".utf8).write(to: url)
                    model.showReplacePlaceholder(.outside(url), placeholder: placeholder.path)
                }))
            }
            steps.append(("binder-log", {
                Windows.shared.closeAll()
                model.selection = .changeLog
            }))
            // The same changes carried out, then undone, with the folder listed after each.
            func listing(_ what: String) {
                let names = (model.binder?.files ?? []).filter { !$0.parentPath.hasPrefix("5000") }.map(\.path).joined(separator: "\n    ")
                FileHandle.standardError.write(Data("\(what):\n    \(names)\n  references: \(model.engagement?.journalEntries.flatMap { $0.references.map(\.path) } ?? [])\n  signed: \(Set(model.engagement?.signOffs.map(\.path) ?? []).sorted())\n".utf8))
            }
            if let support {
                let inside = support.children.filter { !$0.isFolder && $0.index != nil }
                steps.append(("binder-moved", {
                    model.selection = .binder
                    listing("before")
                    model.applyBinderMove(BinderIndexer.move(inside[0].path, .after(inside[min(3, inside.count - 1)].path), in: model.binder!))
                    listing("after dragging \(inside[0].name) below \(inside[min(3, inside.count - 1)].name)")
                }))
            }
            steps.append(("binder-added", {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let incoming = ["Bank statement - Brighton.pdf", "Bank statement - Clayton.pdf"].map { dir.appendingPathComponent($0) }
                incoming.forEach { try? Data("x".utf8).write(to: $0) }
                guard let tree = model.binder, let target = tree.folders.first(where: { $0.name.contains("Support") }) else { return }
                // At a number that is taken, so the files there have to make room.
                model.addToBinder(incoming, folderPath: target.path, start: BinderIndex(typed: "\(target.index!.prefix).02", isFolder: false), copy: false)
                listing("after adding two files at .02 (originals still in the drop folder: \((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []))")
                model.alert = nil
            }))
            steps.append(("binder-undo-add", {
                model.undoManager?.undo()
                listing("after undoing the add")
            }))
            steps.append(("binder-undo-move", {
                model.undoManager?.undo()
                listing("after undoing the drag")
            }))
            // Folders, placeholders, several files at once, indexing a selection, a free number, the Trash.
            steps.append(("binder-ops", {
                model.trashFolder = dir.appendingPathComponent("trash", isDirectory: true)
                guard let t0 = model.binder else { return }
                model.makeBinderFolder(named: "Correspondence", number: BinderIndexer.newFolderIndex(in: "", tree: t0)?.text ?? "", in: "")
                if let perm = t0.folders.first(where: { $0.name.contains("Permanent") }) {
                    model.makeBinderFolder(named: "Loan Documents", number: BinderIndexer.newFolderIndex(in: perm.path, tree: t0)?.text ?? "", in: perm.path)
                }
                guard let support = t0.folders.first(where: { $0.name.contains("Support") }) else { return }
                model.makePlaceholder(named: "K-1 - Lakeside.pdf", index: BinderIndexer.nextFileIndex(in: support.path, tree: model.binder!)?.text ?? "", in: support.path)
                listing("after a new folder, a new subfolder and a new placeholder (folders: \(model.binder!.folders.map(\.name)))")
                // Several files from outside come in unindexed; then the selection is indexed.
                let drop = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                try? FileManager.default.createDirectory(at: drop, withIntermediateDirectories: true)
                let incoming = ["Invoice A.pdf", "Invoice B.pdf", "Invoice C.pdf"].map { drop.appendingPathComponent($0) }
                incoming.forEach { try? Data("x".utf8).write(to: $0) }
                model.addToBinder(incoming, folderPath: support.path, start: nil, copy: false)
                listing("after dropping three files at once")
                model.applyBinderRenames(BinderIndexer.index(Set(incoming.map { support.path + "/" + $0.lastPathComponent }), in: model.binder!), actionName: "Index Files")
                listing("after indexing the three selected")
                model.alert = nil
            }))
            steps.append(("binder-trash", {
                guard let tree = model.binder, let support = tree.folders.first(where: { $0.name.contains("Support") }),
                      let second = support.children.first(where: { $0.index?.suffix == 2 }), let loose = support.children.first(where: { !$0.isFolder && $0.index == nil }) else { return }
                model.trashBinderItems([second.path])
                listing("after moving \(second.name) to the Trash")
                // Now a number is free between 01 and 03: a file let go there takes it, and nothing else moves.
                let first = model.binder!.item(support.path)!.children.first { $0.index?.suffix == 1 }!
                let renames = BinderIndexer.move(loose.path, .after(first.path), in: model.binder!)
                FileHandle.standardError.write(Data("  drag \(loose.name) below \(first.name): \(renames.map { "\($0.from) > \($0.to)" })\n".utf8))
                if renames.count == 1 { model.applyBinderMove(renames) }
                listing("after the drag onto the free number")
            }))
            steps.append(("binder-untrash", {
                model.undoManager?.undo()
                listing("after undoing the drag")
                model.undoManager?.undo()
                listing("after undoing the Trash")
            }))
            steps.append(("binder-arrived", {
                guard let tree = model.binder, let placeholder = tree.files.first(where: { $0.isPlaceholder && $0.index?.suffix == 3 }) else { return }
                let drop = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                try? FileManager.default.createDirectory(at: drop, withIntermediateDirectories: true)
                let url = drop.appendingPathComponent("Lender statement - December.pdf")
                try? Data("x".utf8).write(to: url)
                model.arrive(.outside(url), at: placeholder.path, replace: true)
                model.alert = nil
                listing("after a document from outside replaced \(placeholder.name) (in the test trash: \((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("trash").path)) ?? []))")
            }))
            // A real click on a row, then Return: the name becomes a field to type in, as in Finder.
            func mainWindow() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } }
            func post(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = []) {
                guard let window = mainWindow(), let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                NSApp.postEvent(e, atStart: false)
            }
            func key(_ code: UInt16, _ characters: String) {
                guard let window = mainWindow(), let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                         windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                                                         isARepeat: false, keyCode: code) else { return }
                NSApp.postEvent(e, atStart: false)
            }
            func rowPoint(_ suffix: String) -> NSPoint? {
                guard let screen = BinderScreen.current, let content = mainWindow()?.contentView,
                      let frame = screen.rowFrames.first(where: { $0.key.hasSuffix(suffix) })?.value else { return nil }
                var p = NSPoint(x: frame.minX + 260, y: frame.midY)
                if !content.isFlipped { p.y = content.bounds.height - p.y }
                return content.convert(p, to: nil)
            }
            steps.append(("binder-click", {
                Windows.shared.closeAll()
                UserDefaults.standard.set(false, forKey: "binder.flat")
                model.collapsedFolders = []
                model.selection = .binder
                mainWindow()?.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let a = rowPoint("Organizer.pdf"), let b = rowPoint("Bank statement - Ashford.pdf") else {
                        FileHandle.standardError.write(Data("  no row frames: \(BinderScreen.current?.rowFrames.count ?? -1)\n".utf8))
                        return
                    }
                    post(.leftMouseDown, at: a)
                    post(.leftMouseUp, at: a)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        // ⌘-click a second row: both are selected, and the press is matched to its row.
                        post(.leftMouseDown, at: b, flags: .command)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            FileHandle.standardError.write(Data("  press matched to: \(BinderScreen.current?.pressed?.path ?? "nothing")\n".utf8))
                            post(.leftMouseUp, at: b, flags: .command)
                        }
                    }
                }
            }))
            steps.append(("binder-rename", {
                FileHandle.standardError.write(Data("  selected after a click and a ⌘-click: \((BinderScreen.current?.selection ?? []).sorted())\n".utf8))
                guard let b = rowPoint("Bank statement - Ashford.pdf") else { return }
                post(.leftMouseDown, at: b)
                post(.leftMouseUp, at: b)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { key(36, "\r") }
            }))
            steps.append(("binder-renamed", {
                FileHandle.standardError.write(Data("  renaming: \(BinderScreen.current?.renaming ?? "nothing") — field holds “\(BinderScreen.current?.renameText ?? "")”\n".utf8))
                BinderScreen.current?.renameText = "Bank statement - Ashford (December)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    key(36, "\r")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { listing("after typing a new name and pressing Return") }
                }
            }))
            // A new version let go on a file; a file turned into a placeholder; several files moved at once.
            steps.append(("binder-onfile", {
                Windows.shared.closeAll()
                model.trashFolder = dir.appendingPathComponent("trash", isDirectory: true)
                guard let tree = model.binder, let target = tree.files.first(where: { $0.index?.text == "4000.01" }) else { return }
                let drop = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-drop-\(UUID().uuidString.prefix(6))", isDirectory: true)
                try? FileManager.default.createDirectory(at: drop, withIntermediateDirectories: true)
                let url = drop.appendingPathComponent("Organizer - signed copy.pdf")
                try? Data("the new version".utf8).write(to: url)
                model.toggleSignOff(.prepared, on: target.path)
                model.showDropOnFile(.outside(url), target: target.path)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    model.replaceVersion(.outside(url), of: target.path)
                    let now = (try? String(contentsOf: tree.url(target), encoding: .utf8)) ?? "?"
                    listing("after a new version replaced \(target.name) (it now reads “\(now)”; changed since sign-off: \(!model.staleSignOffs.isEmpty))")
                    model.alert = nil
                }
            }))
            steps.append(("binder-version-undone", {
                Windows.shared.closeAll()
                model.undoManager?.undo()
                if let tree = model.binder, let target = tree.files.first(where: { $0.index?.text == "4000.01" }) {
                    listing("after undoing the new version (it reads “\(((try? String(contentsOf: tree.url(target), encoding: .utf8)) ?? "?").trimmingCharacters(in: .whitespacesAndNewlines))” again)")
                }
            }))
            steps.append(("binder-to-placeholder", {
                guard let tree = model.binder, let target = tree.files.first(where: { $0.index?.text == "4000.01" }) else { return }
                model.turnIntoPlaceholder(target.path)
                listing("after turning \(target.name) into a placeholder")
                // Two files from one folder into another, as one move.
                let pair = Set(model.binder!.files.filter { $0.index?.prefix == "2000" }.prefix(2).map(\.path))
                if let other = model.binder!.folders.first(where: { $0.name.contains("Additional") }) {
                    model.applyBinderRenames(BinderIndexer.file(pair, into: other.path, in: model.binder!), actionName: "Move in Binder")
                    FileHandle.standardError.write(Data("  two files moved together: \(model.binder!.item(other.path)!.children.map(\.name))\n".utf8))
                }
            }))
            steps.append(("binder-log-2", { model.selection = .changeLog }))
        }

        // With --tb-keys-demo (use a scratch copy): leaving a search box with Esc and with a click,
        // Return on the button the keyboard is on, adding a file to a trial balance, and
        // renumbering an account.
        if args.contains("--tb-keys-demo"), let first, first.balances.count >= 2 {
            func main() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } }
            func click(_ point: NSPoint, in window: NSWindow) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                }
            }
            func press(_ code: UInt16, _ characters: String, in window: NSWindow) {
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
            }
            func say(_ text: String) { FileHandle.standardError.write(Data("  \(text)\n".utf8)) }
            func typing(_ window: NSWindow?) -> String { window?.firstResponder is NSText ? "a text field" : "the window (not a text field)" }
            func searchField() -> NSTextField? {
                findAll(NSTextField.self, in: main()?.contentView).first { ($0.placeholderString ?? "").hasPrefix("Search files") }
            }
            steps.append(("search-typing", {
                Windows.shared.closeAll()
                UserDefaults.standard.set(false, forKey: "binder.flat")
                model.selection = .binder
                main()?.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let window = main(), let field = searchField() else { return say("no search field found") }
                    click(field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil), in: window)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        say("after clicking the search box, the keyboard is in: \(typing(window))")
                        BinderScreen.current?.query = "trial"
                    }
                }
            }))
            steps.append(("search-escaped", {
                guard let window = main() else { return }
                press(53, "\u{1B}", in: window)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    say("after Esc, the keyboard is in: \(typing(window)); the search still reads “\(BinderScreen.current?.query ?? "")”")
                }
            }))
            steps.append(("search-clicked-off", {
                guard let window = main(), let field = searchField() else { return }
                click(field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil), in: window)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    let was = typing(window)
                    guard let screen = BinderScreen.current, let content = window.contentView, let frame = screen.rowFrames.first(where: { $0.key.hasSuffix("Trial Balance.csv") })?.value else { return say("no row to click") }
                    var p = NSPoint(x: frame.minX + 260, y: frame.midY)
                    if !content.isFlipped { p.y = content.bounds.height - p.y }
                    click(content.convert(p, to: nil), in: window)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        say("clicked the search box (keyboard in \(was)), then a row: keyboard in \(typing(window)); selected \(screen.selection.map { ($0 as NSString).lastPathComponent }); search still “\(screen.query)”")
                    }
                }
            }))
            steps.append(("return-on-button", {
                BinderScreen.current?.query = ""
                Windows.shared.closeAll()
                model.selection = .entity(first.id)
                model.newEntry(.adjusting, entityID: first.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard let window = NSApp.windows.first(where: { $0.title == "New Journal Entry" }) else { return say("no entry window") }
                    func accountFields() -> [SearchTextField] { findAll(SearchTextField.self, in: window.contentView).filter { ($0.placeholderString ?? "").hasPrefix("Type an account") } }
                    let before = accountFields().count
                    if args.contains("--tb-probe") {
                        // What the keyboard lands on as Tab is pressed through the window.
                        say("full keyboard access: \(NSApp.isFullKeyboardAccessEnabled)")
                        window.makeKeyAndOrderFront(nil)
                        if let memo = findAll(NSTextField.self, in: window.contentView).last(where: { $0.isEditable }) { window.makeFirstResponder(memo) }
                        var last = ""
                        func hop(_ n: Int) {
                            guard n < 30 else { return }
                            press(48, "\t", in: window)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                let r = window.firstResponder
                                let view = r as? NSView
                                let field = ((r as? NSTextView)?.delegate as? NSTextField)?.placeholderString ?? ""
                                let what = "\(r.map { String(describing: type(of: $0)) } ?? "nil") \(field) \((r as? NSButton)?.title ?? "") super \(view?.superview.map { String(describing: type(of: $0)) } ?? "")"
                                if what != last || !(r is NSTextView) { say("tab \(n): \(what)") }
                                last = what
                                hop(n + 1)
                            }
                        }
                        hop(0)
                        return
                    }
                    // Tab from the last line's memo lands on Add Line; Return then presses it.
                    window.makeKeyAndOrderFront(nil)
                    guard let memo = findAll(NSTextField.self, in: window.contentView).last(where: { $0.isEditable && !($0 is SearchTextField) }) else { return say("no memo field") }
                    window.makeFirstResponder(memo)
                    press(48, "\t", in: window)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        say("after Tab the keyboard is on: \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing")")
                        press(36, "\r", in: window)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            let fields = accountFields()
                            let editing = (window.firstResponder as? NSTextView)?.delegate as? NSTextField
                            say("Return: \(before) lines before, \(fields.count) after; the cursor is in the new line's account field: \(editing != nil && editing === fields.last)")
                        }
                    }
                }
            }))
            if let url = files("--tb-import").first {
                steps.append(("import-add", {
                    Windows.shared.closeAll()
                    model.queueImports([url], replacing: first.id, appending: true)
                }))
                steps.append(("import-added", {
                    guard let request = model.importQueue.first, let e = model.engagement else { return }
                    let guess = TBImporter.bestGuess(sheets: request.sheets, profiles: model.importProfiles, knownTypes: e.accountTypes)
                    let p = TBImporter.evaluate(request.sheets[guess.sheetIndex], guess.mapping, sourceName: request.sourceName, knownTypes: e.accountTypes)
                    let had = e.entity(first.id)?.balances.count ?? 0
                    model.commitImport(request, tb: p.tb, mapping: guess.mapping, header: nil, target: first.id, newName: "", rememberLayout: false, mode: .append(.add))
                    model.alert = nil
                    say("added \(url.lastPathComponent) to \(first.name): \(had) balances before, \(model.engagement?.entity(first.id)?.balances.count ?? 0) after — \(model.status)")
                    model.undoManager?.undo()
                    say("after undo: \(model.engagement?.entity(first.id)?.balances.count ?? 0) balances")
                }))
            }
            let account = first.balances[0].account
            steps.append(("edit-account", {
                model.cancelAllImports()
                Windows.shared.closeAll()
                model.selection = .accounts
                model.showEditAccount(account)
            }))
            steps.append(("account-changed", {
                Windows.shared.closeAll()
                let before = model.ledger?.value(.book, entity: first.id, account: account)
                model.changeAccount(account, number: "10900", name: "Ashford Operating Account")
                let after = model.ledger?.value(.book, entity: first.id, account: "10900")
                say("account \(account) renumbered 10900: balance \(before?.formatted ?? "?") → \(after?.formatted ?? "?"); old number still there: \(model.engagement?.account(account) != nil); data check: \(model.issues.count) issues; log: \(model.engagement?.auditLog.last?.details ?? [])")
                model.selection = .entity(first.id)
            }))
        }

        // With --tb-nine-demo (use a scratch copy): selecting and reordering journal entries,
        // deleting an account that is in use, importing names whole, and the AI grouping windows.
        // --tb-ai-endpoint <url> sends the AI request to a stand-in on this Mac.
        if args.contains("--tb-nine-demo"), let first {
            func main() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } }
            func say(_ text: String) { FileHandle.standardError.write(Data("  \(text)\n".utf8)) }
            func click(_ point: NSPoint, in window: NSWindow, flags: NSEvent.ModifierFlags = []) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                }
            }
            func button(_ title: String) -> NSButton? {
                for window in NSApp.windows where window.isVisible {
                    if let hit = findAll(NSButton.self, in: window.contentView).first(where: { $0.title == title }) { return hit }
                }
                return nil
            }
            // A dialog that waits for an answer is started from a timer, so the steps carry on while it is up.
            func later(_ body: @escaping () -> Void) {
                let timer = Timer(timeInterval: 0.1, repeats: false) { _ in body() }
                RunLoop.main.add(timer, forMode: .common)
            }
            func numbers() -> String {
                guard let e = model.engagement else { return "" }
                return Reports(e).sortedEntries().filter { $0.type == .adjusting }.map { "\($0.number) “\($0.description)”" }.joined(separator: ", ")
            }
            func adjusting() -> [JournalEntry] {
                guard let e = model.engagement else { return [] }
                return Reports(e).sortedEntries().filter { $0.type == .adjusting }
            }

            steps.append(("cards", {
                Windows.shared.closeAll()
                model.selection = .journal
                main()?.makeKeyAndOrderFront(nil)
            }))
            steps.append(("cards-selected", {
                guard let window = main(), let scroll = findAll(NSScrollView.self, in: window.contentView).max(by: { $0.bounds.width < $1.bounds.width }) else { return say("no journal list found") }
                func at(_ y: CGFloat) -> NSPoint { scroll.convert(NSPoint(x: 420, y: scroll.isFlipped ? y : scroll.bounds.height - y), to: nil) }
                click(at(100), in: window)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { click(at(270), in: window, flags: .command) }
            }))
            steps.append(("reordered", {
                let list = adjusting()
                guard list.count >= 2 else { return say("not enough adjusting entries") }
                say("before: \(numbers())")
                let ok = model.reorderEntries(moving: [list[1].id], target: list[0].id, after: false)
                say("moved \(list[1].number) above \(list[0].number) (\(ok)): \(numbers())")
                say("log: \(model.engagement?.auditLog.last?.details ?? [])")
            }))
            steps.append(("reorder-undone", {
                model.undoManager?.undo()
                say("after undo: \(numbers())")
            }))
            steps.append(("reorder-ask", {
                let list = adjusting()
                guard list.count >= 2 else { return }
                model.mutate("Renumber Entry") { e in
                    if let i = e.journalEntries.firstIndex(where: { $0.id == list[1].id }) { e.journalEntries[i].number = "AJE-5" }
                }
                say("with a gap: \(numbers())")
                model.quiet = false
                later {
                    let ok = model.reorderEntries(moving: [list[1].id], target: list[0].id, after: false)
                    say("after answering the dialog (\(ok)): \(numbers())")
                }
            }))
            steps.append(("reorder-answered", {
                guard let b = button("Number AJE-1 to AJE-2") else { return say("the renumbering dialog isn't up; buttons: \(NSApp.windows.filter(\.isVisible).flatMap { findAll(NSButton.self, in: $0.contentView).map(\.title) }.filter { !$0.isEmpty })") }
                say("dialog buttons: \(findAll(NSButton.self, in: b.window?.contentView).map(\.title).filter { !$0.isEmpty })")
                b.performClick(nil)
                model.quiet = true
            }))
            let victim = "51100"
            steps.append(("delete-ask", {
                model.selection = .accounts
                say("uses of \(victim): \(model.engagement?.accountUses(victim) ?? [])")
                model.quiet = false
                later {
                    let ok = model.deleteAccounts([victim])
                    say("delete returned \(ok); account still there: \(model.engagement?.account(victim) != nil)")
                }
            }))
            steps.append(("delete-anyway", {
                guard let b = button("Delete Anyway") else { return say("the in-use dialog isn't up") }
                say("dialog buttons: \(findAll(NSButton.self, in: b.window?.contentView).map(\.title).filter { !$0.isEmpty })")
                say("dialog says: \(findAll(NSTextField.self, in: b.window?.contentView).map { $0.stringValue.replacingOccurrences(of: "\n", with: " | ") }.filter { !$0.isEmpty })")
                // What it says afterwards is read from the model here: a second alert would hold these steps up.
                model.quiet = true
                b.performClick(nil)
            }))
            steps.append(("delete-told", {
                say("told: \(model.alert?.title ?? "(nothing)") — \(model.alert?.message.replacingOccurrences(of: "\n", with: " | ") ?? "")")
                say("account gone: \(model.engagement?.account(victim) == nil)")
                say("data check: \(model.issues.prefix(4))")
            }))
            steps.append(("delete-undone", {
                model.alert = nil
                model.undoManager?.undo()
                say("after undo: account back \(model.engagement?.account(victim) != nil); uses \(model.engagement?.accountUses(victim).count ?? 0); data check \(model.issues.count) issues")
            }))
            if let url = files("--tb-import").first {
                steps.append(("import-split", {
                    model.cancelAllImports()
                    model.queueImports([url])
                }))
                steps.append(("import-whole", {
                    // The checkbox beside the header row menu. SwiftUI draws its label apart from the button, so find it by where it is.
                    let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("import") ?? false }
                    let all = findAll(NSButton.self, in: window?.contentView)
                    func frame(_ b: NSButton) -> NSRect { b.convert(b.bounds, to: nil) }
                    guard let header = all.first(where: { $0.title.hasPrefix("Row ") }),
                          let box = all.filter({ $0.title.isEmpty && abs(frame($0).midY - frame(header).midY) < 12 && frame($0).minX > frame(header).maxX }).min(by: { frame($0).minX < frame($1).minX })
                    else { return say("no split checkbox found") }
                    say("split checkbox is \(box.state == .on ? "on" : "off") to start with")
                    box.performClick(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { say("after a click it is \(box.state == .on ? "on" : "off")") }
                }))
                steps.append(("import-whole-closed", { model.cancelAllImports() }))
            }

            // The AI grouping. The key is held in memory here, never in the Keychain.
            if let i = args.firstIndex(of: "--tb-ai-endpoint"), i + 1 < args.count, let url = URL(string: args[i + 1]) { AIClient.endpoint = url }
            let loose: Set<String> = ["10003", "51000", "51080", "51130", "51140", "51190", "51225", "51260", "51280", "51290"]
            steps.append(("ai-settings", {
                Windows.shared.closeAll()
                try? AIKey.save("demo-key")
                model.showAppSettings(tab: "ai")
            }))
            steps.append(("ai-choose", {
                Windows.shared.closeAll()
                UserDefaults.standard.set("groupings", forKey: "settings.tab")
                model.mutate("Clear Grouping") { $0.setGrouping(nil, forAccounts: loose) }
                model.selection = .accounts
                model.showAIGrouping()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    guard let run = AIGroupingRun.current, let tree = model.binder else { return say("no AI window or no binder") }
                    let files = AIGroupingRun.candidates(tree)
                    say("workbooks offered: \(files.map(\.name))")
                    run.pick(files.filter { $0.name.contains("QuickBooks") || $0.name.contains("Depreciation") }, in: tree)
                }
            }))
            steps.append(("ai-sent", {
                guard let run = AIGroupingRun.current, let e = model.engagement else { return }
                say("ticked: \(run.picked.sorted()); sizes: \(run.sizes.values.sorted()); estimate \(run.estimate(e)) tokens; unreadable: \(run.unreadable)")
                run.start(model)
            }))
            steps.append(("ai-review", {
                guard let run = AIGroupingRun.current, let e = model.engagement else { return }
                say("stage \(run.stage); failure \(run.failure ?? "none"); warning \(run.warning ?? "none"); served by \(run.servedBy)")
                for p in run.proposals {
                    say("  \(p.account) → \(p.grouping.map { e.groupingLabel($0) } ?? "no fit") [\(p.confidence)] \(run.accepted.contains(p.account) ? "ticked" : "unticked") — \(p.reason)")
                }
            }))
            steps.append(("ai-applied", {
                guard let run = AIGroupingRun.current else { return }
                let ok = run.apply(model)
                Windows.shared.close("ai-grouping")
                say("applied (\(ok)): \(model.status); still ungrouped: \(model.engagement?.ungroupedAccounts.map(\.number) ?? [])")
                for entry in model.engagement?.auditLog.suffix(2) ?? [] { say("log: \(entry.action) — \(entry.details.prefix(4))") }
            }))
            steps.append(("ai-undone", {
                model.undoManager?.undo()
                say("after undo, ungrouped: \(model.engagement?.ungroupedAccounts.count ?? 0)")
            }))
            steps.append(("ai-bad-key", {
                try? AIKey.save("bad-key")
                model.showAIGrouping()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { AIGroupingRun.current?.start(model) }
            }))
            steps.append(("ai-bad-key-told", {
                say("with a key the service rejects: stage \(AIGroupingRun.current?.stage ?? .choose); \(AIGroupingRun.current?.failure ?? "no message")")
                Windows.shared.closeAll()
            }))
            _ = first
        }

        // With --tb-two-demo (use a scratch copy): frozen columns, the Columns checklist, notes from
        // a right-click to the Notes screen and back along their links, the Tools screen, tying the
        // books to the prior-year return against a stand-in service, and clicking while zoomed.
        if args.contains("--tb-two-demo"), let first, let e0 = model.engagement {
            if let i = args.firstIndex(of: "--tb-ai-endpoint"), i + 1 < args.count, let url = URL(string: args[i + 1]) { AIClient.endpoint = url }
            func mainWindow() -> NSWindow? { AppModel.mainWindow }
            func say(_ text: String) { FileHandle.standardError.write(Data("  \(text)\n".utf8)) }
            func tables(_ window: NSWindow?) -> [GridTableView] { findAll(GridTableView.self, in: window?.contentView) }
            func click(_ view: NSView, at point: NSPoint) {
                guard let window = view.window else { return }
                let at = view.convert(point, to: nil)
                func event(_ type: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                }
                // The table waits for the button to come up, so that is queued before the press is sent.
                if let up = event(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
                if let down = event(.leftMouseDown) { window.sendEvent(down) }
            }
            let cash = e0.sortedAccounts.first?.id ?? ""
            let depreciation = e0.accounts.first { $0.name.lowercased().contains("accumulated depreciation") }?.id ?? cash
            var made: [String: String] = [:]

            steps.append(("two-frozen", {
                Windows.shared.closeAll()
                model.selection = .consolidated
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let all = tables(mainWindow())
                    say("grids on Consolidated: \(all.map { "\($0.tableColumns.filter { !$0.isHidden }.count) columns" }); first titles \(all.map { $0.tableColumns.prefix(2).map(\.title) })")
                }
            }))
            steps.append(("two-frozen-scrolled", {
                // The amounts scrolled to the far right: the account number and name stay where they are.
                guard let table = tables(mainWindow()).max(by: { $0.tableColumns.count < $1.tableColumns.count }),
                      let clip = table.enclosingScrollView?.contentView else { return say("no grid") }
                let far = max(0, table.frame.width - clip.bounds.width)
                table.scrollColumnToVisible(table.numberOfColumns - 1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    let header = table.headerView?.superview as? NSClipView
                    say("scrolled the amounts to the right: \(Int(clip.bounds.minX)) of \(Int(far)) points; headings at \(Int(header?.bounds.minX ?? -1))")
                }
            }))
            steps.append(("two-frozen-back", {
                guard let table = tables(mainWindow()).max(by: { $0.tableColumns.count < $1.tableColumns.count }),
                      let clip = table.enclosingScrollView?.contentView else { return }
                _ = clip
                table.scrollColumnToVisible(0)
            }))
            steps.append(("two-menu", {
                guard let table = tables(mainWindow()).first else { return say("no grid") }
                let menu = table.menuProvider?(3)
                say("right-click on row 3: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
                let side = tables(mainWindow()).first { $0 !== table }
                say("right-click on the frozen half: \(side?.menuProvider?(3)?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
            }))
            steps.append(("two-note-new", {
                model.showNewNote(on: .account(cash), place: "consolidated", label: "")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("note:new") ?? false }
                    guard let text = find(NSTextView.self, in: window?.contentView) else { return say("no text box in the note window") }
                    text.insertText("## Bank reconciliation\nAgree each account to its **December statement**.\n\n- [x] Ashford checking\n- [ ] Clayton checking\n- [ ] West Clayton: *statement not in yet*\n\n> Riley has the lender confirmations.\n",
                                    replacementRange: text.selectedRange())
                }
            }))
            steps.append(("two-note-saved", {
                let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("note:new") ?? false }
                window?.makeKeyAndOrderFront(nil)
                if let window, let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                    say("⌘Return in the note window was taken: \(window.performKeyEquivalent(with: key))")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    let notes = model.engagement?.notes ?? []
                    say("notes after Save: \(notes.count) — on \(notes.first.map { model.whereText($0) } ?? "?"), place \(notes.first?.place ?? "?"); note window open: \(NSApp.windows.contains { $0.isVisible && ($0.identifier?.rawValue.hasPrefix("note") ?? false) })")
                    say("log: \(model.engagement?.auditLog.last.map { "\($0.action) — \($0.details)" } ?? "")")
                }
            }))
            steps.append(("two-notes-more", {
                guard let e = model.engagement else { return }
                func add(_ key: String, _ target: NoteTarget, _ place: String, _ label: String, _ text: String, roll: Bool = false) {
                    made[key] = model.saveNote(NoteRequest(noteID: nil, target: target, place: place, label: label), text: text, rollForward: roll)
                }
                add("depr", .account(depreciation, entity: first.id), "entity:\(first.id)", "", "Roll the depreciation schedule forward before posting. Ties to `3000.02`.", roll: true)
                if let entry = Reports(e).sortedEntries().first {
                    add("entry", .entry(entry.id), "journal", "", "Lender statement shows **1,918.76** accrued. Agreed.")
                }
                if let file = model.binder?.files.first(where: { $0.name.contains("Depreciation") }) {
                    add("file", .file(file.path), "binder", "", "Client to send the 2026 additions.\n\n1. Invoice for the new containers\n2. Placed-in-service dates", roll: true)
                }
                if let g = e.groupings.first(where: { $0.code == "L17" }) {
                    add("group", .grouping(g.id), "consolidated", "", "Customer deposits: compare to the rent roll at year end.")
                }
                add("general", .general, "", "General", "Engagement letter signed 11/20. Extension **not** needed this year.")
                if let id = made["entry"] { model.setNotesCleared([id], true) }
                say("notes now: \(model.engagement?.notes.count ?? 0); open \(model.engagement?.notes.filter { !$0.cleared }.count ?? 0); rolling \(model.engagement?.notes.filter(\.rollForward).count ?? 0)")
                model.selection = .entity(first.id)
            }))
            steps.append(("two-notes-screen", {
                UserDefaults.standard.set(true, forKey: "notes.wrap")
                model.selection = .notes
            }))
            steps.append(("two-notes-one-line", { UserDefaults.standard.set(false, forKey: "notes.wrap") }))
            steps.append(("two-note-open", {
                UserDefaults.standard.set(true, forKey: "notes.wrap")
                if let id = model.engagement?.notes.first?.id { model.showNote(id) }
            }))
            steps.append(("two-follow-account", {
                Windows.shared.closeAll()
                guard let note = made["depr"].flatMap({ model.engagement?.note($0) }) else { return say("no note to follow") }
                model.goTo(note)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    let table = tables(mainWindow()).first
                    say("followed to \(model.selection.map { "\($0)" } ?? "nil"); selected rows \(table.map { Array($0.selectedRowIndexes) } ?? []); status: \(model.status)")
                }
            }))
            steps.append(("two-follow-entry", {
                guard let note = made["entry"].flatMap({ model.engagement?.note($0) }) else { return say("no note to follow") }
                model.goTo(note)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { say("followed to \(model.selection.map { "\($0)" } ?? "nil")") }
            }))
            steps.append(("two-follow-file", {
                guard let note = made["file"].flatMap({ model.engagement?.note($0) }) else { return say("no note to follow") }
                model.goTo(note)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { say("followed to \(model.selection.map { "\($0)" } ?? "nil")") }
            }))
            steps.append(("two-columns", {
                model.selection = .consolidated
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NotificationCenter.default.post(name: ColumnsButton.show, object: nil) }
            }))
            steps.append(("two-columns-changed", {
                let popover = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
                let boxes = findAll(NSButton.self, in: popover?.contentView)
                say("the Columns list has \(boxes.count) controls: \(boxes.prefix(12).map(\.title))")
                // Untick the fourth column with a real click.
                if boxes.count > 5 {
                    popover?.makeKey()
                    click(boxes[5], at: NSPoint(x: 8, y: boxes[5].bounds.midY))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let all = tables(mainWindow())
                    say("after unticking one: \(all.map { "\($0.tableColumns.filter { !$0.isHidden }.count) shown of \($0.tableColumns.count)" }); main titles \(all.first?.tableColumns.map(\.title) ?? [])")
                    for (k, v) in UserDefaults.standard.dictionaryRepresentation() where k.hasPrefix("TBGridLayout.") {
                        say("  saved layout \(k): \((v as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(v)")")
                    }
                }
            }))
            steps.append(("two-columns-back", {
                let popover = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
                let boxes = findAll(NSButton.self, in: popover?.contentView)
                if boxes.count > 5 { click(boxes[5], at: NSPoint(x: 8, y: boxes[5].bounds.midY)) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    popover?.close()
                    say("ticked again: \(tables(mainWindow()).map { "\($0.tableColumns.filter { !$0.isHidden }.count) shown" })")
                }
            }))
            steps.append(("two-tools", { model.selection = .tools }))
            steps.append(("two-tieout-choose", {
                try? AIKey.save("demo-key")
                model.showTieOut()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    guard let run = TieOutRun.current, let tree = model.binder else { return say("no tie-out window or no binder") }
                    say("returns offered: \(TieOutRun.candidates(tree, for: .priorReturn).filter { TieOutRun.looksLike($0.name, .priorReturn) }.map(\.name))")
                    if let item = tree.files.first(where: { $0.name.contains("Form 1065") }) { run.choose(tree.url(item), as: .priorReturn, binderPath: item.path) }
                    if let item = tree.files.first(where: { $0.name.contains("General Ledger") }) { run.choose(tree.url(item), as: .generalLedger, binderPath: item.path) }
                    if let item = tree.files.first(where: { $0.name.contains("Depreciation") }) { run.choose(tree.url(item), as: .other, binderPath: item.path) }
                }
            }))
            steps.append(("two-tieout-sent", {
                guard let run = TieOutRun.current, let e = model.engagement else { return }
                say("chosen: \(run.all.map { "\($0.name) [\($0.pages.map { "\($0) pages" } ?? "\($0.tokens ?? -1) tokens")]\($0.problem.map { " PROBLEM \($0)" } ?? "")" }); estimate \(run.estimate(e)) tokens; pages \("1-4, 6") → \(TieOutRun.pages("1-4, 6", of: 6) ?? []); bad range → \(String(describing: TieOutRun.pages("5-9", of: 6)))")
                run.start(model)
            }))
            steps.append(("two-tieout-review", {
                guard let run = TieOutRun.current else { return }
                say("stage \(run.stage); failure \(run.failure ?? "none"); warnings \(run.result.warnings); served by \(run.servedBy); books: \(run.result.booksSource)")
                for r in run.result.rows {
                    say("  \(r.line)\t\(r.label)\treturn \(r.perReturn.plain)\tbooks \(r.perBooks?.plain ?? "—")\tdiff \(r.difference?.plain ?? "—")\tleft \(ReturnTieOut.remaining(r, after: run.chosenEntries)?.plain ?? "—")")
                }
                for p in run.result.entries {
                    say("  entry [\(p.confidence)] \(run.accepted.contains(p.id) ? "ticked" : "unticked") \(p.description) in \(p.entity): \(p.lines.map { "\($0.account) \($0.amount.plain)" }) \(p.problems)")
                }
                let cap = ReturnTieOut.capital(run.result, after: run.chosenEntries)
                say("capital: return \(cap.perReturn.plain) books \(cap.perBooks?.plain ?? "—") left \(cap.remaining?.plain ?? "—")")
            }))
            steps.append(("two-tieout-ticked", {
                guard let run = TieOutRun.current else { return }
                run.accepted = Set(run.result.entries.filter(\.canPost).map(\.id))
            }))
            steps.append(("two-tieout-posted", {
                guard let run = TieOutRun.current else { return }
                let ok = run.post(model)
                run.keepNote(model)
                say("posted (\(ok)): \(run.posted); \(model.status); entries left \(run.result.entries.count)")
                if let entry = model.engagement?.journalEntries.last {
                    say("last entry: \(entry.number) \(entry.type) \(entry.date) “\(entry.description)” \(entry.lines.map { "\($0.entity) \($0.account) \($0.amount.plain)" }) refs \(entry.references.map(\.path))")
                }
                for entry in model.engagement?.auditLog.suffix(3) ?? [] { say("log: \(entry.action) — \(entry.details.prefix(6))") }
                say("data check: \(model.issues)")
            }))
            steps.append(("two-tieout-note", {
                Windows.shared.closeAll()
                if let note = model.engagement?.notes.last { model.showNote(note.id) }
            }))
            steps.append(("two-tieout-undone", {
                Windows.shared.closeAll()
                let before = model.engagement?.journalEntries.count ?? 0
                model.undoManager?.undo()
                model.undoManager?.undo()
                say("after two undos: entries \(before) → \(model.engagement?.journalEntries.count ?? 0); notes \(model.engagement?.notes.count ?? 0)")
                model.selection = .journal
            }))
            steps.append(("two-rollforward", {
                model.showRollForward()
            }))
            /// A press and a release, queued as the system would deliver them.
            func tap(_ view: NSView, at point: NSPoint) {
                guard let window = view.window else { return }
                let at = view.convert(point, to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                }
            }
            func tapRow(_ row: Int, label: String) {
                guard let table = tables(mainWindow()).first else { return say("no grid") }
                let rect = table.rect(ofRow: row)
                let point = NSPoint(x: min(rect.midX, table.visibleRect.midX), y: rect.midY)
                let inWindow = table.convert(point, to: nil)
                let hit = table.window?.contentView?.hitTest(table.window!.contentView!.convert(inWindow, from: nil))
                tap(table, at: point)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    say("\(label): row \(row) is at \(inWindow) in the window, where the click lands on \(hit.map { String(describing: type(of: $0)) } ?? "nothing"); selected rows \(Array(table.selectedRowIndexes)); frozen half \(tables(mainWindow()).last.map { Array($0.selectedRowIndexes) } ?? [])")
                }
            }
            steps.append(("two-hit", {
                Windows.shared.closeAll()
                model.selection = .consolidated
                func probe(_ zoom: Double, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        guard let window = mainWindow(), let content = window.contentView else { return next() }
                        if let zoomHost = find(ZoomHost.self, in: content), let outer = find(NSScrollView.self, in: zoomHost) {
                            func r(_ rect: NSRect) -> String { "(\(Int(rect.minX)), \(Int(rect.minY)), \(Int(rect.width))×\(Int(rect.height)))" }
                            say("zoom \(ZoomSetting.shared.percent): zoomed area \(r(zoomHost.convert(zoomHost.bounds, to: nil))) in the window; its scroll area \(r(outer.convert(outer.bounds, to: nil))); page \(r(outer.documentView?.frame ?? .zero)) seen through \(r(outer.contentView.bounds))")
                        }
                        if let zoomHost = find(ZoomHost.self, in: content) {
                            // Controls outside the grids: each should be what is under the pointer at its own middle.
                            var good = 0, bad: [String] = []
                            for control in findAll(NSControl.self, in: zoomHost) where !(control is NSTableView) && !control.isHidden && control.enclosingScrollView?.documentView.map({ !($0 is NSTableView) }) ?? true {
                                let shown = control.convert(control.bounds, to: nil).intersection(zoomHost.convert(zoomHost.bounds, to: nil))
                                guard shown.width > 6, shown.height > 6 else { continue }
                                let at = NSPoint(x: shown.midX, y: shown.midY)
                                let hit = content.superview?.hitTest(at) ?? content.hitTest(content.convert(at, from: nil))
                                if let hit, hit === control || hit.isDescendant(of: control) || control.isDescendant(of: hit) && hit is NSControl { good += 1 }
                                else { bad.append("\(type(of: control)) at (\(Int(at.x)), \(Int(at.y))) → \(hit.map { String(describing: type(of: $0)) } ?? "nothing")") }
                            }
                            say("zoom \(ZoomSetting.shared.percent): \(good) controls are under the pointer where they are drawn, \(bad.count) are not \(bad.prefix(4))")
                            if args.contains("--tb-debug"), let missed = findAll(NSControl.self, in: zoomHost).first(where: { String(describing: type(of: $0)).contains("Switch") }), ZoomSetting.shared.factor > 1 {
                                // Which view on the way down to the control turns the pointer away?
                                let box = missed.convert(missed.bounds, to: nil)
                                let at = NSPoint(x: box.midX, y: box.midY)
                                var chain: [NSView] = []
                                var v: NSView? = missed
                                while let x = v, x !== zoomHost { chain.insert(x, at: 0); v = x.superview }
                                for view in chain {
                                    guard let parent = view.superview else { continue }
                                    let answer = view.hitTest(parent.convert(at, from: nil))
                                    say("    \(type(of: view)) frame \(view.frame) bounds \(view.bounds) → \(answer.map { String(describing: type(of: $0)) } ?? "nil")")
                                }
                            }
                        }
                        for table in tables(window) {
                            var good = 0, bad: [String] = []
                            let rows = table.rows(in: table.visibleRect)
                            for row in rows.location..<(rows.location + rows.length) {
                                let rect = table.rect(ofRow: row).intersection(table.visibleRect)
                                guard rect.height > 4 else { continue }
                                let at = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
                                let hit = content.superview?.hitTest(at) ?? content.hitTest(content.convert(at, from: nil))
                                // The view under the pointer should be the table or something in it, on that row.
                                if let hit, hit === table || hit.isDescendant(of: table), table.row(at: table.convert(at, from: nil)) == row { good += 1 }
                                else { bad.append("row \(row) at \(at) → \(hit.map { String(describing: type(of: $0)) } ?? "nothing")") }
                            }
                            say("zoom \(ZoomSetting.shared.percent), grid with \(table.tableColumns.count) columns: \(good) rows hit where they are drawn, \(bad.count) not \(bad.prefix(3))")
                        }
                        next()
                    }
                }
                probe(1.0) { probe(1.5) { probe(0.7) { ZoomSetting.shared.set(1.0, remember: false) } } }
            }))
            steps.append(("two-real", {
                // Real clicks, through the window server, at what AppKit says is where things are.
                Windows.shared.closeAll()
                model.selection = .consolidated
                NSApp.activate(ignoringOtherApps: true)
                // On top of everything for the length of the test, so the clicks can only reach it.
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                func real(_ windowPoint: NSPoint, in window: NSWindow) -> Bool {
                    let screen = window.convertPoint(toScreen: windowPoint)
                    // Only ever click this app's own window.
                    guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { return false }
                    let top = NSScreen.screens[0].frame.maxY
                    let p = CGPoint(x: screen.x, y: top - screen.y)
                    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                        usleep(60_000)
                    }
                    return true
                }
                func popovers() -> Int { NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.count }
                func probe(_ zoom: Double, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content),
                              let table = tables(window).first else { say("real: nothing to click"); return next() }
                        table.deselectAll(nil)
                        let rows = table.rows(in: table.visibleRect)
                        let row = rows.location + min(4, max(0, rows.length - 2))
                        let rect = table.rect(ofRow: row).intersection(table.visibleRect)
                        let at = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
                        let sent = real(at, in: window)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            say("real \(ZoomSetting.shared.percent): click on grid row \(row)\(sent ? "" : " NOT SENT") → selected \(Array(table.selectedRowIndexes))")
                            guard let field = findAll(NSTextField.self, in: zoomHost).first(where: { $0.isEditable }) else { return next() }
                            window.makeFirstResponder(nil)
                            let box = field.convert(field.bounds, to: nil)
                            let sent2 = real(NSPoint(x: box.midX, y: box.midY), in: window)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                let editing = (window.firstResponder as? NSTextView)?.delegate as? NSTextField === field
                                say("real \(ZoomSetting.shared.percent): click on the filter field\(sent2 ? "" : " NOT SENT") → \(editing ? "typing in it" : "not in it (first responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"))")")
                                window.makeFirstResponder(nil)
                                let before = popovers()
                                let shown = NSPoint(x: box.maxX + 131 * zoom, y: box.midY)
                                let sent3 = real(shown, in: window)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                    say("real \(ZoomSetting.shared.percent): click on Columns\(sent3 ? "" : " NOT SENT") → \(popovers() > before ? "opens the list" : "nothing")")
                                    NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.forEach { $0.close() }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                                }
                            }
                        }
                    }
                }
                probe(1.0) { probe(1.5) { probe(0.7) { probe(1.25) { ZoomSetting.shared.set(1.0, remember: false); mainWindow()?.level = .normal } } } }
            }))
            steps.append(("two-real-screens", {
                // A real click on a row of every list and grid on every screen, at several zooms.
                Windows.shared.closeAll()
                NSApp.activate(ignoringOtherApps: true)
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                func real(_ windowPoint: NSPoint, in window: NSWindow) -> Bool {
                    let screen = window.convertPoint(toScreen: windowPoint)
                    guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { return false }
                    let p = CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)
                    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                        usleep(60_000)
                    }
                    return true
                }
                let screens: [(String, SidebarItem)] = [("Journal", .journal), ("Accounts", .accounts), ("Groupings", .groupings), ("Reports", .reports),
                                                         ("Binder", .binder), ("Notes", .notes), ("Change Log", .changeLog), ("Ashford", .entity(model.engagement?.entities.first?.id ?? ""))]
                var queue: [(String, SidebarItem, Double)] = []
                for z in [1.0, 1.5, 0.8] { for s in screens { queue.append((s.0, s.1, z)) } }
                func next() {
                    guard !queue.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); mainWindow()?.level = .normal; say("real screens: done"); return }
                    let (name, item, zoom) = queue.removeFirst()
                    model.selection = item
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let grids = findAll(NSTableView.self, in: zoomHost).filter { !$0.isHidden && $0.numberOfRows > 2 && $0.visibleRect.height > 40 }
                        guard let table = grids.first else { say("real \(name) \(ZoomSetting.shared.percent): no list"); return next() }
                        table.deselectAll(nil)
                        let rows = table.rows(in: table.visibleRect)
                        let row = rows.location + min(2, rows.length - 1)
                        let rect = table.rect(ofRow: row).intersection(table.visibleRect)
                        let at = table.convert(NSPoint(x: rect.minX + min(60, rect.width / 2), y: rect.midY), to: nil)
                        let hit = content.superview?.hitTest(at)
                        let sent = real(at, in: window)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            let selected = Array(table.selectedRowIndexes)
                            say("real \(name) \(ZoomSetting.shared.percent): \(type(of: table)) row \(row)\(sent ? "" : " NOT SENT") → selected \(selected)\(selected == [row] ? "" : "   <<< WRONG") (hit \(hit.map { String(describing: type(of: $0)) } ?? "-"))")
                            next()
                        }
                    }
                }
                next()
            }))
            steps.append(("two-real-look", {
                // A real click in the middle of each SwiftUI screen, then the real screen with a cross where it went.
                Windows.shared.closeAll()
                NSApp.activate(ignoringOtherApps: true)
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                var screens: [(String, SidebarItem)] = [("binder", .binder), ("notes", .notes), ("changelog", .changeLog), ("journal", .journal), ("tools", .tools)]
                if ProcessInfo.processInfo.environment["TB_LOOK_GRIDS"] != nil {
                    screens = [("consolidated", .consolidated), ("ashford", .entity(model.engagement?.entities.first?.id ?? "")), ("reports", .reports), ("accounts", .accounts), ("groupings", .groupings)]
                }
                var queue: [(String, SidebarItem, Double)] = []
                for z in [1.0, 1.5, 0.8] { for s in screens { queue.append((s.0, s.1, z)) } }
                func next() {
                    guard !queue.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); mainWindow()?.level = .normal; say("look: done"); return }
                    let (name, item, zoom) = queue.removeFirst()
                    model.selection = item
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let area = zoomHost.convert(zoomHost.bounds, to: nil)
                        let at = NSPoint(x: area.minX + area.width * 0.25, y: area.maxY - min(area.height * 0.4, 330))
                        let screen = window.convertPoint(toScreen: at)
                        guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { say("look \(name): not sent"); return next() }
                        let p = CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)
                        for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                            CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                            usleep(60_000)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                            if let image = screenImage(of: window) {
                                let rep = NSBitmapImageRep(cgImage: image)
                                let scale = CGFloat(image.width) / window.frame.width
                                NSGraphicsContext.saveGraphicsState()
                                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                                NSColor.red.setStroke()
                                let x = at.x * scale, y = at.y * scale
                                let cross = NSBezierPath(); cross.lineWidth = 3
                                cross.move(to: NSPoint(x: x - 30, y: y)); cross.line(to: NSPoint(x: x + 30, y: y))
                                cross.move(to: NSPoint(x: x, y: y - 30)); cross.line(to: NSPoint(x: x, y: y + 30)); cross.stroke()
                                NSGraphicsContext.restoreGraphicsState()
                                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("look-\(name)-\(Int(zoom * 100)).png"))
                            }
                            say("look \(name) \(ZoomSetting.shared.percent): binder selection \(BinderScreen.current?.selection.map { ($0 as NSString).lastPathComponent } ?? [])")
                            next()
                        }
                    }
                }
                next()
            }))
            steps.append(("two-real-binder", {
                // Real clicks down the binder's rows at 150%, at the heights the rows are drawn.
                Windows.shared.closeAll()
                NSApp.activate(ignoringOtherApps: true)
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                model.selection = .binder
                ZoomSetting.shared.set(1.5, remember: false)
                // Measured from the screen: 2000.01 … 2000.06, from the top of the window.
                var heights: [CGFloat] = [288, 326, 363, 400, 438, 475]
                func next() {
                    guard let window = mainWindow(), !heights.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); mainWindow()?.level = .normal; return }
                    let y = heights.removeFirst()
                    let at = NSPoint(x: 533, y: window.frame.height - y)
                    let screen = window.convertPoint(toScreen: at)
                    guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { say("binder: not sent"); return }
                    let p = CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)
                    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                        usleep(60_000)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        say("binder 150%: click \(Int(y)) down → \(BinderScreen.current?.selection.map { ($0 as NSString).lastPathComponent } ?? [])")
                        next()
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { next() }
            }))
            steps.append(("two-real-more", {
                // Double-clicks, right-clicks, the ? button and a second window, with real events, zoomed.
                Windows.shared.closeAll()
                NSApp.activate(ignoringOtherApps: true)
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                enum Kind { case click, double, right }
                var traced = false
                NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
                    guard !traced else { return }; traced = true
                    say("menu stack:\n" + Thread.callStackSymbols.prefix(30).joined(separator: "\n"))
                }
                // Points measured on the captures, in points from the window's top left.
                let plan: [(String, SidebarItem?, Double, NSPoint, Kind)] = [
                    ("journal-card", .journal, 1.5, NSPoint(x: 643, y: 590), .click),
                    ("journal-deselect", .journal, 1.5, NSPoint(x: 479, y: 207), .click),
                    ("journal-right", .journal, 1.5, NSPoint(x: 643, y: 590), .right),
                    ("binder-right", .binder, 1.5, NSPoint(x: 573, y: 438), .right),
                    ("binder-help", .binder, 1.5, NSPoint(x: 362, y: 82), .click),
                    ("journal-double", .journal, 1.5, NSPoint(x: 643, y: 590), .double),
                    ("journal80-card", .journal, 0.8, NSPoint(x: 444, y: 497), .click),
                    ("journal80-right", .journal, 0.8, NSPoint(x: 444, y: 497), .right),
                    ("journal80-help", .journal, 0.8, NSPoint(x: 356, y: 68), .click),
                    ("journal80-double", .journal, 0.8, NSPoint(x: 444, y: 497), .double),
                    ("binder-check", .binder, 1.5, NSPoint(x: 1136, y: 163), .click),
                    ("binder-check-again", .binder, 1.5, NSPoint(x: 1136, y: 163), .click),
                    ("notes80-check", .notes, 0.8, NSPoint(x: 915, y: 113), .click),
                    ("notes80-check-again", .notes, 0.8, NSPoint(x: 915, y: 113), .click),
                ]
                var queue = ProcessInfo.processInfo.environment["TB_MORE_ONLY"].map { only in plan.filter { $0.0.hasPrefix(only) || $0.0.contains("-check") } } ?? plan
                func send(_ p: CGPoint, _ kind: Kind) {
                    let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = kind == .right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
                    for n in 1...(kind == .double ? 2 : 1) {
                        for t in [down, up] {
                            let event = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: button)
                            event?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                            event?.post(tap: .cghidEventTap)
                            usleep(40_000)
                        }
                    }
                }
                func titles() -> [String] { NSApp.windows.filter { $0.isVisible && !$0.title.isEmpty && $0.identifier?.rawValue.hasPrefix("main") != true }.map(\.title) }
                func shoot(_ window: NSWindow, _ at: NSPoint, _ name: String, menus: Bool) {
                    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                    var image = screenImage(of: window)
                    if menus, let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") {
                        // Everything on screen over the window, so an open menu shows. (The window floats on top.)
                        let f = window.frame
                        let rect = CGRect(x: f.minX, y: NSScreen.screens[0].frame.maxY - f.maxY, width: f.width, height: f.height)
                        image = unsafeBitCast(symbol, to: Capture.self)(rect, 1, 0, 0)?.takeRetainedValue() ?? image
                    }
                    guard let image else { return }
                    let rep = NSBitmapImageRep(cgImage: image)
                    let scale = CGFloat(image.width) / window.frame.width
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    NSColor.red.setStroke()
                    let x = at.x * scale, y = at.y * scale
                    let cross = NSBezierPath(); cross.lineWidth = 3
                    cross.move(to: NSPoint(x: x - 30, y: y)); cross.line(to: NSPoint(x: x + 30, y: y))
                    cross.move(to: NSPoint(x: x, y: y - 30)); cross.line(to: NSPoint(x: x, y: y + 30)); cross.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("more-\(name).png"))
                }
                func next() {
                    guard !queue.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); mainWindow()?.level = .normal; say("more: done"); return }
                    let (name, item, zoom, top, kind) = queue.removeFirst()
                    Windows.shared.closeAll()
                    NSApp.windows.filter { $0.isVisible && $0.title.contains("Help") }.forEach { $0.close() }
                    if let item { model.selection = item }
                    ZoomSetting.shared.set(zoom, remember: false)
                    mainWindow()?.makeKeyAndOrderFront(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        guard let window = mainWindow() else { return next() }
                        let at = NSPoint(x: top.x, y: window.frame.height - top.y)
                        let screen = window.convertPoint(toScreen: at)
                        guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { say("more \(name): not sent"); return next() }
                        let before = titles()
                        send(CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y), kind)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                            shoot(window, at, name, menus: kind == .right)
                            let opened = titles().filter { !before.contains($0) }
                            say("more \(name) \(ZoomSetting.shared.percent): new windows \(opened)  key \(NSApp.keyWindow?.title ?? "-")")
                            if kind == .right {
                                // Close the menu.
                                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap) }
                            }
                            if kind == .double, let editor = NSApp.windows.first(where: { $0.isVisible && opened.contains($0.title) }),
                               let host = find(ZoomHost.self, in: editor.contentView) {
                                // A click in the entry window: on its first text field, then a capture of it.
                                mainWindow()?.level = .normal; editor.level = .floating; editor.makeKeyAndOrderFront(nil)
                                let fields = findAll(NSTextField.self, in: host).filter { $0.isEditable && !$0.isHidden }
                                guard let field = fields.first else { say("more \(name): no fields in \(editor.title)"); return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() } }
                                let box = field.convert(field.bounds, to: nil)
                                let p = NSPoint(x: box.midX, y: box.midY)
                                let s = editor.convertPoint(toScreen: p)
                                guard NSWindow.windowNumber(at: s, belowWindowWithWindowNumber: 0) == editor.windowNumber else { say("more \(name): editor covered at \(s) editor \(editor.frame) screen \(NSScreen.screens[0].frame) top window \(NSWindow.windowNumber(at: s, belowWindowWithWindowNumber: 0)) titled \(NSApp.windows.first { $0.windowNumber == NSWindow.windowNumber(at: s, belowWindowWithWindowNumber: 0) }?.title ?? "not ours") field \(field.placeholderString ?? field.stringValue)"); return next() }
                                send(CGPoint(x: s.x, y: NSScreen.screens[0].frame.maxY - s.y), .click)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                    let editing = (editor.firstResponder as? NSTextView)?.delegate as? NSTextField === field
                                    say("more \(name): click in the entry window's first field → \(editing ? "typing in it" : "not in it")")
                                    shoot(editor, NSPoint(x: p.x, y: editor.frame.height - (editor.frame.height - p.y)), name + "-editor", menus: false)
                                    editor.level = .normal
                                    mainWindow()?.level = .floating
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                                }
                                return
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() }
                        }
                    }
                }
                next()
            }))
            steps.append(("two-real-focus", {
                // At 150%: the binder knows which row the mouse went down on, and the search box
                // lets go of the keyboard when the click is somewhere else.
                Windows.shared.closeAll()
                NSApp.activate(ignoringOtherApps: true)
                mainWindow()?.level = .floating
                mainWindow()?.makeKeyAndOrderFront(nil)
                model.selection = .binder
                ZoomSetting.shared.set(1.5, remember: false)
                func post(_ types: [CGEventType], _ top: NSPoint) -> Bool {
                    guard let window = mainWindow() else { return false }
                    let screen = window.convertPoint(toScreen: NSPoint(x: top.x, y: window.frame.height - top.y))
                    guard NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { return false }
                    for t in types {
                        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y), mouseButton: .left)?.post(tap: .cghidEventTap)
                        usleep(50_000)
                    }
                    return true
                }
                func typing() -> String {
                    guard let window = mainWindow(), let editor = window.firstResponder as? NSTextView, editor.delegate is NSTextField else { return "not typing (\(mainWindow()?.firstResponder.map { String(describing: type(of: $0)) } ?? "-"), hit \(mainWindow().flatMap { w in w.contentView?.superview?.hitTest(NSPoint(x: 801, y: w.frame.height - 164)) }.map { String(describing: type(of: $0)) } ?? "-"))" }
                    return "typing (search box sees it: \(SearchFocus.active.map { SearchFocus.window(typingIn: $0.frame) != nil } ?? false))"
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    // Row 2000.05, pressed and held.
                    let sent = post([.leftMouseDown], NSPoint(x: 573, y: 438))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        say("focus: mouse down on 2000.05\(sent ? "" : " NOT SENT") → pressed \(BinderScreen.current?.pressed.map { ($0.path as NSString).lastPathComponent } ?? "nothing")")
                        _ = post([.leftMouseUp], NSPoint(x: 573, y: 438))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            _ = post([.leftMouseDown, .leftMouseUp], NSPoint(x: 801, y: 164))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                say("focus: click in the search box → \(typing())")
                                _ = post([.leftMouseDown, .leftMouseUp], NSPoint(x: 508, y: 82))
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                    say("focus: click on the header beside it → \(typing())")
                                    ZoomSetting.shared.set(1.0, remember: false)
                                    mainWindow()?.level = .normal
                                }
                            }
                        }
                    }
                }
            }))
            steps.append(("two-hit-controls", {
                // Every AppKit control on every screen, at several zooms: does a click at its
                // middle go to it?
                Windows.shared.closeAll()
                let screens: [(String, SidebarItem)] = [("Consolidated", .consolidated), ("Ashford", .entity(model.engagement?.entities.first?.id ?? "")),
                                                         ("Journal", .journal), ("Accounts", .accounts), ("Groupings", .groupings), ("Reports", .reports),
                                                         ("Binder", .binder), ("Notes", .notes), ("Tools", .tools), ("Change Log", .changeLog)]
                var queue: [(String, SidebarItem, Double)] = []
                for z in [1.0, 1.5, 0.8, 1.25, 2.0] { for s in screens { queue.append((s.0, s.1, z)) } }
                var total = 0, wrong = 0
                func next() {
                    guard !queue.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); say("controls: \(total - wrong) of \(total) right"); return }
                    let (name, item, zoom) = queue.removeFirst()
                    model.selection = item
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let window = mainWindow(), let content = window.contentView, let frame = content.superview,
                              let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let area = zoomHost.convert(zoomHost.bounds, to: nil)
                        var misses: [String] = []
                        for control in findAll(NSControl.self, in: zoomHost) where !control.isHiddenOrHasHiddenAncestor && control.isEnabled {
                            if control.superview is NSControl || control is NSTableView || control is NSScroller { continue }
                            if control.enclosingScrollView.map({ $0.documentView is NSTableView }) ?? false { continue }
                            let box = control.convert(control.bounds, to: nil)
                            guard box.width > 4, box.height > 4, area.contains(NSPoint(x: box.midX, y: box.midY)) else { continue }
                            total += 1
                            let hit = frame.hitTest(frame.convert(NSPoint(x: box.midX, y: box.midY), from: nil))
                            if !(hit.map { $0 === control || $0.isDescendant(of: control) } ?? false) {
                                wrong += 1
                                misses.append("\(type(of: control)) '\((control as? NSButton)?.title ?? control.stringValue)' at \(box.integral) → \(hit.map { "\(type(of: $0)) \($0.convert($0.bounds, to: nil).integral)" } ?? "nothing")")
                            }
                        }
                        if !misses.isEmpty { say("controls \(name) \(ZoomSetting.shared.percent): \(misses)") }
                        next()
                    }
                }
                next()
            }))
            // The real clicks take a while: give them time before the walkthrough ends.
            steps.append(("two-tab", {
                // Tab through a journal entry after adding lines: every line's fields should be reached.
                Windows.shared.closeAll()
                guard let id = model.engagement?.journalEntries.first?.id else { return say("tab: no entries") }
                func run(_ zoom: Double, then next: @escaping () -> Void) {
                    Windows.shared.closeAll()
                    ZoomSetting.shared.set(zoom, remember: false)
                    model.editEntry(id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        guard let editor = NSApp.windows.first(where: { $0.isVisible && $0.title.hasPrefix("Journal Entry") }),
                              let add = findAll(NSButton.self, in: editor.contentView).first(where: { $0.keyEquivalent == "l" }) else { say("tab: no editor"); return next() }
                        add.performClick(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            add.performClick(nil)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                let fields = findAll(NSTextField.self, in: editor.contentView).filter { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }
                                    .sorted { a, b in
                                        let fa = a.convert(a.bounds, to: nil), fb = b.convert(b.bounds, to: nil)
                                        return abs(fa.midY - fb.midY) > 4 ? fa.midY > fb.midY : fa.minX < fb.minX
                                    }
                                func name(_ r: NSResponder?) -> String {
                                    guard let r else { return "-" }
                                    let view = ((r as? NSTextView)?.delegate as? NSView) ?? (r as? NSView)
                                    if let v = view as? NSTextField, let i = fields.firstIndex(where: { $0 === v }) { return "f\(i)" }
                                    if let b = view as? NSButton { let f = b.convert(b.bounds, to: nil); return "[\(b.title)\(b.keyEquivalent)@\(Int(f.minX)),\(Int(f.minY))]" }
                                    return String(describing: type(of: r))
                                }
                                // Tab from line 2's memo, as a Tab key in a field does it.
                                if fields.count > 9 {
                                    editor.makeFirstResponder(fields[9])
                                    var steps: [String] = [name(editor.firstResponder)]
                                    for _ in 0..<12 {
                                        let current = ((editor.firstResponder as? NSTextView)?.delegate as? NSView) ?? (editor.firstResponder as? NSView)
                                        if let current { editor.selectKeyView(following: current) }
                                        steps.append(name(editor.firstResponder))
                                    }
                                    say("tab from line 2 memo \(ZoomSetting.shared.percent): " + steps.joined(separator: " → "))
                                }
                                say("tab \(ZoomSetting.shared.percent): \(fields.count) fields: " + fields.enumerated().map { "f\($0.offset)@\(Int($0.element.convert($0.element.bounds, to: nil).minX)),\(Int($0.element.convert($0.element.bounds, to: nil).minY))" }.joined(separator: " "))
                                Windows.shared.closeAll(); next()
                            }
                        }
                    }
                }
                run(1.0) { run(1.5) { ZoomSetting.shared.set(1.0, remember: false) } }
            }))
            for _ in 0..<30 { steps.append(("two-real-wait", {})) }
            steps.append(("two-zoom-button", {
                // Does a button made by SwiftUI answer a click where it is drawn, at each zoom?
                Windows.shared.closeAll()
                model.selection = .consolidated
                func popovers() -> Int { NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.count }
                func attempt(_ zoom: Double, drawn: Bool, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content),
                              let field = findAll(NSTextField.self, in: zoomHost).first(where: { $0.isEditable }) else { say("no filter field"); return next() }
                        let box = field.convert(field.bounds, to: nil)
                        let area = zoomHost.convert(zoomHost.bounds, to: nil)
                        // The Columns button sits about 131 points right of the filter field's end.
                        let shown = NSPoint(x: box.maxX + 131 * zoom, y: box.midY)
                        // Where it would be if the click were read without the zoom.
                        let unzoomed = NSPoint(x: area.minX + (shown.x - area.minX) / zoom, y: area.maxY - (area.maxY - shown.y) / zoom)
                        say("zoom \(ZoomSetting.shared.percent): Columns is drawn \(Int(shown.x - area.minX)) across, \(Int(area.maxY - shown.y)) down; the unzoomed page is \(Int(area.width / zoom)) × \(Int(area.height / zoom))")
                        let before = popovers()
                        click(content, at: content.convert(drawn ? shown : unzoomed, from: nil))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                            say("zoom \(ZoomSetting.shared.percent): a click \(drawn ? "where Columns is drawn" : "where Columns would be without the zoom") \(popovers() > before ? "opens the list" : "does nothing")")
                            NSApp.windows.filter { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }.forEach { $0.close() }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                        }
                    }
                }
                attempt(2.0, drawn: true) { attempt(1.5, drawn: true) { attempt(1.5, drawn: false) { attempt(0.7, drawn: true) { attempt(0.7, drawn: false) {
                    ZoomSetting.shared.set(1.0, remember: false)
                } } } } }
            }))
            steps.append(("two-classes", {
                // Which kinds of view sit directly inside SwiftUI's containers, screen by screen.
                var seen: [String: Set<String>] = [:]
                func walk(_ v: NSView, parent: String, screen: String) {
                    let name = NSStringFromClass(type(of: v))
                    let container = name.contains("SwiftUI") && !(v is NSControl) && !(v is NSText)
                    if !container { seen["\(name.prefix(70)) in \(parent.prefix(60))\(v is NSControl ? " (control)" : "")", default: []].insert(screen); return }
                    for c in v.subviews { walk(c, parent: name, screen: screen) }
                }
                func look(_ screen: String) {
                    for w in NSApp.windows where w.isVisible { for host in findAll(ZoomHost.self, in: w.contentView) { host.subviews.forEach { walk($0, parent: "ZoomHost", screen: screen) } } }
                }
                var todo: [(String, () -> Void)] = [
                    ("consolidated", { model.selection = .consolidated }), ("journal", { model.selection = .journal }),
                    ("accounts", { model.selection = .accounts }), ("groupings", { model.selection = .groupings }),
                    ("reports", { model.selection = .reports }), ("binder", { model.selection = .binder }),
                    ("notes", { model.selection = .notes }), ("tools", { model.selection = .tools }), ("changeLog", { model.selection = .changeLog }),
                    ("windows", { model.showTieOut(); model.showAppSettings(tab: "ai"); model.showNewNote(on: .general, place: "", label: "") }),
                ]
                func nextOne() {
                    guard !todo.isEmpty else {
                        say(seen.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.sorted().joined(separator: ","))" }.joined(separator: "\n  "))
                        Windows.shared.closeAll()
                        return
                    }
                    let (name, go) = todo.removeFirst()
                    go()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { look(name); nextOne() }
                }
                nextOne()
            }))
            steps.append(("two-connect", {
                // Tools ▸ Claude, working on the whole client, in the made-up home folder: the Claude
                // app has been opened there and already has another server in its settings.
                Windows.shared.closeAll()
                let home = ClaudeConnect.home
                let folder = ClaudeSetup.desktopFolder(home: home)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data(#"{"mcpServers": {"files": {"command": "npx", "args": ["-y", "files"]}}}"#.utf8).write(to: ClaudeSetup.desktopConfig(home: home))
                UserDefaults.standard.set("/Users/jordan/Clients", forKey: "claude.root")
                ClaudeConnect.serverShown = URL(fileURLWithPath: "/Applications/TB Tool.app/Contents/Helpers/tbmcp")
                model.selection = .consolidated
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.selection = .tools }
            }))
            steps.append(("two-connected", {
                guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return }
                func everyView(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(everyView) }
                let buttons = everyView(zoomHost).filter { NSStringFromClass(type(of: $0)).contains("AppKitButton") && !NSStringFromClass(type(of: $0.superview ?? $0)).contains("AppKitButton") && $0 is NSControl }
                    .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
                say("buttons on Tools, top to bottom: \(buttons.count)")
                // Change…, Any Folder, Connect, Copy Command, Install for Claude Code, Save as ZIP…: the fifth and eighth from the top.
                func press(_ i: Int) {
                    guard i < buttons.count else { return }
                    let box = buttons[i].convert(buttons[i].bounds, to: nil)
                    click(content, at: content.convert(NSPoint(x: box.midX, y: box.midY), from: nil))
                }
                press(5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    press(7)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        let home = ClaudeConnect.home
                        let config = (try? String(contentsOf: ClaudeSetup.desktopConfig(home: home), encoding: .utf8)) ?? "none"
                        say("Claude's settings now: \(config.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: home.path, with: "~"))")
                        say("skill installed: \(FileManager.default.fileExists(atPath: ClaudeSetup.skillFile(home: home).path)); backup kept: \(FileManager.default.fileExists(atPath: ClaudeSetup.desktopFolder(home: home).appendingPathComponent("claude_desktop_config before TB Tool.json").path))")
                    }
                }
            }))
            steps.append(("two-connect-done", {
                UserDefaults.standard.removeObject(forKey: "claude.root")
                ClaudeConnect.serverShown = nil
            }))
            steps.append(("two-zoom-all", {
                // On every screen, at each zoom: is each control, and each list row, what is under the pointer where it is drawn?
                Windows.shared.closeAll()
                func everyView(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(everyView) }
                func check(_ screen: String) {
                    guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return }
                    let area = zoomHost.convert(zoomHost.bounds, to: nil)
                    var good = 0, rows = 0, bad: [String] = []
                    for view in everyView(zoomHost) where view !== zoomHost && !view.isHiddenOrHasHiddenAncestor {
                        let isRow = view is NSTableRowView && !(view.superview is GridTableView)
                        let isControl = view is NSControl && !(view is NSTableView) && !(view is NSScroller)
                        guard isRow || isControl else { continue }
                        if isControl, let table = sequence(first: view, next: { $0.superview }).first(where: { $0 is GridTableView }), table !== view { continue }
                        var shown = view.convert(view.bounds, to: nil).intersection(area)
                        var up: NSView? = view.superview
                        while let u = up, u !== zoomHost { if u is NSClipView { shown = shown.intersection(u.convert(u.bounds, to: nil)) }; up = u.superview }
                        guard shown.width > 8, shown.height > 8 else { continue }
                        let at = NSPoint(x: shown.midX, y: shown.midY)
                        let hit = content.superview?.hitTest(at) ?? content.hitTest(content.convert(at, from: nil))
                        if let hit, hit === view || hit.isDescendant(of: view) || (isControl && view.isDescendant(of: hit) && hit is NSControl && !(hit is NSTableView)) {
                            if isRow { rows += 1 } else { good += 1 }
                        } else {
                            bad.append("\(NSStringFromClass(type(of: view)).suffix(28)) at (\(Int(at.x - area.minX)), \(Int(area.maxY - at.y))) → \(hit.map { String(NSStringFromClass(type(of: $0)).suffix(28)) } ?? "nothing")")
                        }
                    }
                    say("zoom \(ZoomSetting.shared.percent) \(screen): \(good) controls and \(rows) list rows right, \(bad.count) wrong \(bad.prefix(5))")
                }
                var todo: [(Double, String, SidebarItem)] = []
                for zoom in [1.0, 1.5, 2.0, 0.7] {
                    todo += [(zoom, "consolidated", .consolidated), (zoom, "journal", .journal), (zoom, "accounts", .accounts), (zoom, "groupings", .groupings),
                             (zoom, "reports", .reports), (zoom, "binder", .binder), (zoom, "notes", .notes), (zoom, "tools", .tools), (zoom, "change log", .changeLog)]
                }
                func nextOne() {
                    guard !todo.isEmpty else { ZoomSetting.shared.set(1.0, remember: false); return }
                    let (zoom, name, screen) = todo.removeFirst()
                    ZoomSetting.shared.set(zoom, remember: false)
                    model.selection = screen
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { check(name); nextOne() }
                }
                nextOne()
            }))
            steps.append(("two-zoom-check", {
                // A real click on a checkbox (Notes ▸ Wrap notes) at each zoom: does the setting change?
                Windows.shared.closeAll()
                model.selection = .notes
                func wrap() -> String { UserDefaults.standard.object(forKey: "notes.wrap").map { "\($0)" } ?? "unset" }
                func run(_ zoom: Double, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(zoom, remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let boxes = findAll(NSButton.self, in: zoomHost).filter { NSStringFromClass(type(of: $0)).contains("FocusRing") }
                        guard let box = boxes.last else { say("no checkbox"); return next() }
                        func wrap() -> String { findAll(NSButton.self, in: zoomHost).last { NSStringFromClass(type(of: $0)).contains("FocusRing") }.map { $0.state == .on ? "ticked" : "not ticked" } ?? "gone" }
                        let was = wrap()
                        let at = box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil)
                        click(content, at: content.convert(at, from: nil))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            let now = wrap()
                            say("zoom \(ZoomSetting.shared.percent): clicked the checkbox “\(box.title)” (\(boxes.count) on the screen): the setting went from \(was) to \(now)")
                            // Where the checkbox would be if the page were not zoomed.
                            let area = zoomHost.convert(zoomHost.bounds, to: nil)
                            let plain = NSPoint(x: area.minX + (at.x - area.minX) / zoom, y: area.maxY - (area.maxY - at.y) / zoom)
                            let hit = content.superview?.hitTest(at)
                            click(content, at: content.convert(plain, from: nil))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                say("    under the pointer: \(hit.map { String(NSStringFromClass(type(of: $0)).suffix(30)) } ?? "nothing"); a click at its unzoomed place leaves it \(wrap())")
                                if wrap() == "ticked" { click(content, at: content.convert(plain, from: nil)) }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                            }
                        }
                    }
                }
                run(1.0) { run(1.5) { run(0.7) { run(2.0) { ZoomSetting.shared.set(1.0, remember: false) } } } }
            }))
            steps.append(("two-zoom-plain", {
                // A control SwiftUI draws and works entirely itself: the cleared circle on a note's row.
                Windows.shared.closeAll()
                model.selection = .notes
                func cleared() -> Int { model.engagement?.notes.filter(\.cleared).count ?? -1 }
                func run(_ zoom: CGFloat, drawn: Bool, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(Double(zoom), remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let area = zoomHost.convert(zoomHost.bounds, to: nil)
                        let before = cleared()
                        let scale = drawn ? zoom : 1
                        let what = drawn ? "where the circle is drawn" : "where the circle would be without the zoom"
                        func attempt(_ y: CGFloat) {
                            guard y <= 260 else { say("zoom \(ZoomSetting.shared.percent): no click \(what) cleared a note"); return next() }
                            let at = NSPoint(x: area.minX + 17 * scale, y: area.maxY - y * scale)
                            click(content, at: content.convert(at, from: nil))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                if cleared() != before {
                                    say("zoom \(ZoomSetting.shared.percent): a click \(what), \(Int(17 * scale)) across and \(Int(y * scale)) down, changed a note's cleared mark")
                                    click(content, at: content.convert(at, from: nil))
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                                } else { attempt(y + 6) }
                            }
                        }
                        attempt(96)
                    }
                }
                run(1.0, drawn: true) { run(1.5, drawn: true) { run(1.5, drawn: false) { run(0.7, drawn: true) { run(0.7, drawn: false) { ZoomSetting.shared.set(1.0, remember: false) } } } } }
            }))
            steps.append(("two-zoom-far-button", {
                // A SwiftUI button far to the right: Tools ▸ Tie Out…, at 100% and then at 150%.
                Windows.shared.closeAll()
                model.selection = .tools
                func run(_ zoom: CGFloat, then next: @escaping () -> Void) {
                    ZoomSetting.shared.set(Double(zoom), remember: false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard let window = mainWindow(), let content = window.contentView, let zoomHost = find(ZoomHost.self, in: content) else { return next() }
                        let area = zoomHost.convert(zoomHost.bounds, to: nil)
                        let x = min(area.width / zoom, 936) - 18 - 12 - 50
                        func others() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0 !== window && $0.title.contains("Tie") } }
                        for (label, px, py) in [("empty space", x, CGFloat(20))] {
                            let at = NSPoint(x: area.minX + px * zoom, y: area.maxY - py * zoom)
                            var hit = content.superview?.hitTest(at) ?? content.hitTest(content.convert(at, from: nil))
                            var names: [String] = []
                            while let h = hit, h !== zoomHost, names.count < 12 { names.append(String(describing: type(of: h)).prefix(40).description); hit = h.superview }
                            say("zoom \(ZoomSetting.shared.percent): under the pointer at \(label): \(names.joined(separator: " < "))")
                        }
                        func everyView(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(everyView) }
                        let appKitButtons = everyView(zoomHost).filter { String(describing: type(of: $0)).contains("AppKitButton") }
                        say("zoom \(ZoomSetting.shared.percent): \(appKitButtons.count) buttons")
                        if appKitButtons.count > 1, let button = Optional(appKitButtons[1]) {
                            let box = button.convert(button.bounds, to: nil)
                            let at = NSPoint(x: box.midX, y: box.midY)
                            say("zoom \(ZoomSetting.shared.percent): the button is drawn \(Int(at.x - area.minX)) across, \(Int(area.maxY - at.y)) down")
                            var chain: [NSView] = []
                            var v: NSView? = button
                            while let x = v, x !== zoomHost { chain.insert(x, at: 0); v = x.superview }
                            for view in chain {
                                guard let parent = view.superview else { continue }
                                let answer = view.hitTest(parent.convert(at, from: nil))
                                say("    \(String(describing: type(of: view)).prefix(36)) frame \(view.frame) → \(answer.map { String(describing: type(of: $0)) } ?? "nil")")
                            }
                        }
                        func attempt(_ y: CGFloat) {
                            guard y <= 420 else { say("zoom \(ZoomSetting.shared.percent): no click down the right side of Tools opened the tie-out"); return next() }
                            let at = NSPoint(x: area.minX + x * zoom, y: area.maxY - y * zoom)
                            click(content, at: content.convert(at, from: nil))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                if !others().isEmpty {
                                    say("zoom \(ZoomSetting.shared.percent): a click \(Int(at.x - area.minX)) across and \(Int(area.maxY - at.y)) down from the zoomed area's corner (\(Int(x)) × \(Int(y)) in the page) opened \(others().map(\.title))")
                                    Windows.shared.closeAll()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next() }
                                } else { attempt(y + 10) }
                            }
                        }
                        attempt(150)
                    }
                }
                run(1.0) { run(1.5) { run(2.0) { run(0.7) { ZoomSetting.shared.set(1.0, remember: false) } } } }
            }))
            for n in 1...40 { steps.append(("two-wait-\(n)", {})) }
            steps.append(("two-click", {
                Windows.shared.closeAll()
                model.selection = .consolidated
                mainWindow()?.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tapRow(2, label: "at 100%") }
            }))
            steps.append(("two-zoom-click", {
                ZoomSetting.shared.set(1.5, remember: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tapRow(6, label: "at 150%") }
            }))
            steps.append(("two-zoom-out-click", {
                ZoomSetting.shared.set(0.7, remember: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tapRow(9, label: "at 70%") }
            }))
            steps.append(("two-zoom-note", {
                ZoomSetting.shared.set(1.5, remember: false)
                let id = model.saveNote(NoteRequest(noteID: nil, target: .general, place: "", label: "General"), text: "First line\nSecond line\nThird line of the note", rollForward: false)
                if let id { model.showNote(id) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let window = NSApp.windows.first { $0.isVisible && ($0.identifier?.rawValue.hasPrefix("note") ?? false) }
                    guard let text = find(NSTextView.self, in: window?.contentView) else { return say("no text box") }
                    window?.makeKeyAndOrderFront(nil)
                    window?.makeFirstResponder(nil)
                    text.setSelectedRange(NSRange(location: 0, length: 0))
                    // The middle of the second line, worked out from the text's own layout.
                    let glyphs = text.layoutManager!.glyphRange(forCharacterRange: NSRange(location: 15, length: 1), actualCharacterRange: nil)
                    var spot = text.layoutManager!.boundingRect(forGlyphRange: glyphs, in: text.textContainer!)
                    spot.origin.x += text.textContainerOrigin.x
                    spot.origin.y += text.textContainerOrigin.y
                    tap(text, at: NSPoint(x: spot.midX, y: spot.midY))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        say("clicking the 16th character of a note at 150%: the text has the keyboard \(window?.firstResponder === text); cursor at \(text.selectedRange().location) (15 or 16 is right)")
                    }
                }
            }))
            // Help: the ? on a screen, the ? in a window's title bar, searching the manual, the Help menu.
            func helpWindow() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == "help" && $0.isVisible } }
            steps.append(("two-help-screen", {
                Windows.shared.closeAll()
                model.selection = .binder
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let helps = findAll(NSButton.self, in: mainWindow()?.contentView).filter { $0.bezelStyle == .helpButton }
                    say("? buttons on the Binder screen: \(helps.count)")
                    if let b = helps.first { click(b, at: NSPoint(x: b.bounds.midX, y: b.bounds.midY)) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        say("a click on it opens help: \(helpWindow() != nil), at “\(HelpCenter.shared.request?.slug ?? "nothing")”")
                    }
                }
            }))
            steps.append(("two-help-link", {
                // Following a link inside the manual: the Contents page's link to chapter 18.
                HelpCenter.shared.open(.contents)
            }))
            steps.append(("two-help-search", {
                // Typing into the help window's search field the way a person would.
                guard let w = helpWindow(), let field = findAll(NSTextField.self, in: w.contentView).first(where: { $0.isEditable }) else { return say("no search field") }
                w.makeKeyAndOrderFront(nil)
                w.makeFirstResponder(field)
                (w.fieldEditor(true, for: field) as? NSTextView)?.insertText("relative", replacementRange: NSRange(location: 0, length: 0))
                say("searched the manual for “relative”: \(HelpCenter.shared.manual?.search("relative").map { Manual.plainInline($0.heading.title) } ?? [])")
            }))
            steps.append(("two-help-result", {
                // Return in the search field goes to the first section found.
                guard let w = helpWindow(), let editor = w.firstResponder as? NSTextView else { return say("the search field doesn't have the keyboard") }
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            }))
            steps.append(("two-help-window", {
                // A window's own ? in its title bar.
                Windows.shared.close("help")
                model.newEntry(.adjusting)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("entry:") ?? false }) else { return say("no entry window") }
                    let buttons = w.titlebarAccessoryViewControllers.flatMap { findAll(NSButton.self, in: $0.view) }
                    say("the entry window's title bar has \(buttons.count) ? button")
                    let windows = NSApp.windows.filter { $0.isVisible && $0.identifier != nil && !($0.identifier!.rawValue.hasPrefix("main")) }
                    say("every open window with a ?: \(windows.map { "\($0.identifier!.rawValue.split(separator: ":")[0]) \($0.titlebarAccessoryViewControllers.count)" })")
                    buttons.first?.performClick(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { say("pressing it opens help at “\(HelpCenter.shared.request?.slug ?? "nothing")”") }
                }
            }))
            steps.append(("two-help-menu", {
                let menu = NSApp.mainMenu?.items.first { $0.title == "Help" }?.submenu
                say("Help menu: \(menu?.items.map { $0.isSeparatorItem ? "—" : $0.title } ?? [])")
                say("Help ▸ The Manual: \(menu?.items.first { $0.title == "The Manual" }?.submenu?.items.count ?? 0) chapters")
                let search = ManualSearch.shared
                search.searchForItems(withSearch: "move binder", resultLimit: 5) { items in
                    say("Help menu search “move binder”: \(items.compactMap { search.localizedTitles(forItem: $0).first })")
                }
                Windows.shared.closeAll()
            }))
            steps.append(("two-zoom-reset", {
                Windows.shared.closeAll()
                ZoomSetting.shared.set(1.0, remember: false)
            }))
        }

        // --tb-only a,b,c: just these steps, by name.
        if let only = files("--tb-only").first?.lastPathComponent.split(separator: ",").map(String.init) {
            steps = steps.filter { only.contains($0.0) }
        }

        func capture(_ name: String) {
            for window in NSApp.windows where window.isVisible {
                guard let view = window.contentView?.superview ?? window.contentView, view.bounds.width > (window is NSPanel ? 40 : 200),
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let key = window.identifier?.rawValue ?? ""
                var tag = key.hasPrefix("main") || window.title == "TB Tool" || key.isEmpty ? "main" : String(key.split(separator: ":")[0])
                if window is NSPanel { tag = "list" }
                if String(describing: type(of: window)).contains("Popover") { tag = "popover" }
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("\(name)-\(tag).png"))
                }
                // --tb-screen: also the window as the window server shows it, to compare with what AppKit draws.
                if args.contains("--tb-screen"), let image = screenImage(of: window),
                   let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("\(name)-\(tag)-screen.png"))
                }
            }
        }

        func step(_ i: Int) {
            guard i < steps.count else {
                exit(0)
            }
            steps[i].1()
            // Undo groups close at the end of a user event. Nothing here is a click or a key, so send
            // an empty event after each step; otherwise every change would land in one undo group.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            if args.contains("--tb-debug") {
                FileHandle.standardError.write(Data("step \(steps[i].0): undo level \(model.undoManager?.groupingLevel ?? -1) canUndo \(model.undoManager?.canUndo ?? false)\n".utf8))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                capture(String(format: "%02d-%@", i + 1, steps[i].0))
                step(i + 1)
            }
        }

        // Claude's settings and skills are looked for in a made-up home folder, never the real one.
        // --tb-claude-home <folder> names it; otherwise it is an empty temporary folder.
        ClaudeConnect.home = files("--tb-claude-home").first
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("tb-claude-home-\(UUID().uuidString)", isDirectory: true)
        // --tb-zoom 1.25: take the pictures zoomed (not remembered). --tb-size 800x500: the main window's size.
        if let zoom = files("--tb-zoom").first.flatMap({ Double($0.lastPathComponent) }) { ZoomSetting.shared.set(zoom, remember: false) }
        var size = NSSize(width: 1440, height: 880)
        if let parts = files("--tb-size").first?.lastPathComponent.split(separator: "x").compactMap({ Double($0) }), parts.count == 2 {
            size = NSSize(width: parts[0], height: parts[1])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            NSApp.windows.first?.setFrame(NSRect(x: 60, y: 60, width: size.width, height: size.height), display: true)
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { step(0) }
        }
    }

    /// The window as it is on screen. (CGWindowListCreateImage is looked up by name: newer SDKs
    /// hide it, but it still captures an app's own windows.)
    private static func screenImage(of window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return nil }
        // 8: just this window; 1: without its shadow.
        return unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue()
    }

    private static func findAll<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { findAll(type, in: $0) }
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let hit = view as? T { return hit }
        for sub in view.subviews {
            if let hit = find(type, in: sub) { return hit }
        }
        return nil
    }
}
