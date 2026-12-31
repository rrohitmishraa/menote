import AppKit

struct ContextItem {
    let id: UUID
    let title: String
}

final class ContextNavigatorViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private var items: [ContextItem] = []
    private var scrollView: NSScrollView!
    private var tableView: NSTableView!
    private var emptyLabel: NSTextField!

    var onSelectCard: ((UUID) -> Void)?
    var onNewCard: (() -> Void)?
    var onNewCardAtTop: (() -> Void)?

    override func loadView() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 300))
        content.wantsLayer = true

        emptyLabel = NSTextField(wrappingLabelWithString: "No cards yet")
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(emptyLabel)

        tableView = NSTableView()
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        tableView.style = .sourceList
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.backgroundColor = .clear
        tableView.setAccessibilityIdentifier("context-table")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)

        let newCardTopButton = PointerCursorButton(title: "+ New Card (Top)", target: self, action: #selector(newCardTopClicked))
        newCardTopButton.isBordered = false
        newCardTopButton.controlSize = .small
        newCardTopButton.font = .systemFont(ofSize: 12, weight: .medium)
        newCardTopButton.contentTintColor = .controlAccentColor
        newCardTopButton.translatesAutoresizingMaskIntoConstraints = false
        newCardTopButton.toolTip = "Create a new card at the top"

        let newCardButton = PointerCursorButton(title: "+ New Card", target: self, action: #selector(newCardClicked))
        newCardButton.isBordered = false
        newCardButton.controlSize = .small
        newCardButton.font = .systemFont(ofSize: 12, weight: .medium)
        newCardButton.contentTintColor = .controlAccentColor
        newCardButton.translatesAutoresizingMaskIntoConstraints = false
        newCardButton.toolTip = "Create a new card at the bottom"

        let buttons = NSStackView(views: [newCardTopButton, newCardButton])
        buttons.orientation = .vertical
        buttons.alignment = .leading
        buttons.spacing = 2
        buttons.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(buttons)

        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),

            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: content.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -4),

            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
        ])

        view = content
    }

    func makePopover() -> NSPopover {
        let popover = NSPopover()
        popover.contentViewController = self
        popover.contentSize = NSSize(width: 220, height: 300)
        popover.behavior = .transient
        popover.animates = true
        return popover
    }

    func updateCards(_ cards: [(id: UUID, title: String)]) {
        items = cards.map { ContextItem(id: $0.id, title: $0.title) }
        guard isViewLoaded else { return }
        let hasItems = !items.isEmpty
        emptyLabel.isHidden = hasItems
        scrollView.isHidden = !hasItems
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < items.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("ContextCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView
            ?? NSTableCellView()
        if cell.textField == nil {
            let tf = NSTextField(labelWithString: "")
            tf.font = .systemFont(ofSize: 13)
            tf.textColor = .labelColor
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        cell.identifier = id
        cell.textField?.stringValue = items[row].title
        cell.toolTip = "Jump to \(items[row].title)"
        cell.textField?.toolTip = "Jump to \(items[row].title)"
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HoverContextRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        let cardID = items[row].id
        onSelectCard?(cardID)
        DispatchQueue.main.async { [weak self] in
            self?.tableView.deselectRow(row)
        }
    }

    @objc private func newCardClicked() {
        onNewCard?()
    }

    @objc private func newCardTopClicked() {
        onNewCardAtTop?()
    }
}

final class HoverContextRowView: NSTableRowView {
    private var trackingArea: NSTrackingArea?
    private var hovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hovered = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().alphaValue = 0.75
        }
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hovered = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().alphaValue = 1.0
        }
        layer?.backgroundColor = NSColor.clear.cgColor
        needsDisplay = true
    }

    override func drawSelection(in dirtyRect: NSRect) {
        // Keep selection subtle; click navigates immediately.
    }
}
