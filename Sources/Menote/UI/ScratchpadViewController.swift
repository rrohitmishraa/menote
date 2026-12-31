import AppKit
import MenoteCore
import UniformTypeIdentifiers

final class LineNumberView: NSView {
    weak var textView: EditorTextView?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func updateLayer() {
        super.updateLayer()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let textView = textView else { return }
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }

        let ns = textView.string as NSString
        let totalLength = ns.length
        if totalLength > 2_000_000 { return }
        layoutManager.ensureLayout(for: container)

        let editorFont = textView.font ?? NSFont.systemFont(ofSize: 16)
        let gutterFont = NSFont.systemFont(ofSize: max(editorFont.pointSize - 4, 11), weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: gutterFont,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]

        var baselineOffset: CGFloat? = nil
        let gutterWidth = bounds.width
        let inset = textView.textContainerInset
        let enclosingScroll = textView.enclosingScrollView
        let scrollOffset: CGFloat
        if let enclosingScroll, enclosingScroll.documentView === textView {
            scrollOffset = enclosingScroll.contentView.bounds.origin.y
        } else {
            scrollOffset = 0
        }

        var lineNumber = 1
        var charOffset = 0
        var prevFragmentMaxY: CGFloat = 0
        var lastFragHeight: CGFloat = editorFont.ascender - editorFont.descender

        while charOffset <= totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: min(charOffset, totalLength), length: 0))
            let lineEnd = NSMaxRange(lineRange)

            var actualCharRange = NSRange()
            let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: min(charOffset, totalLength), length: 0), actualCharacterRange: &actualCharRange)

            var effectiveRange = NSRange()
            let lineFragmentRect: NSRect
            var lastFragmentMaxYForLogicalLine: CGFloat? = nil

            if glyphRange.location < layoutManager.numberOfGlyphs {
                lineFragmentRect = layoutManager.lineFragmentRect(
                    forGlyphAt: glyphRange.location, effectiveRange: &effectiveRange, withoutAdditionalLayout: false)
                if baselineOffset == nil {
                    baselineOffset = layoutManager.location(forGlyphAt: glyphRange.location).y
                }

                let logicalGlyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
                if logicalGlyphRange.length > 0 {
                    var gi = logicalGlyphRange.location
                    let glyphEnd = NSMaxRange(logicalGlyphRange)
                    while gi < glyphEnd {
                        var fragRange = NSRange()
                        let fragRect = layoutManager.lineFragmentRect(forGlyphAt: gi, effectiveRange: &fragRange, withoutAdditionalLayout: false)
                        if fragRect.height > 0 {
                            lastFragmentMaxYForLogicalLine = max(lastFragmentMaxYForLogicalLine ?? 0, fragRect.maxY)
                            lastFragHeight = fragRect.height
                        }
                        let next = NSMaxRange(fragRange)
                        if next <= gi { break }
                        gi = next
                    }
                }
            } else {
                let extra = layoutManager.extraLineFragmentRect
                if extra.height > 0 {
                    lineFragmentRect = extra
                } else {
                    lineFragmentRect = .zero
                }
            }

            let fragTop: CGFloat
            let fragHeight: CGFloat
            if lineFragmentRect.height > 0 {
                fragTop = lineFragmentRect.origin.y
                fragHeight = lineFragmentRect.height
                prevFragmentMaxY = max(prevFragmentMaxY, fragTop + fragHeight)
                lastFragHeight = fragHeight
            } else {
                fragTop = prevFragmentMaxY
                fragHeight = lastFragHeight
                prevFragmentMaxY = fragTop + fragHeight
            }

            let visibleTop = fragTop + inset.height - scrollOffset
            if visibleTop > bounds.height + fragHeight { break }

            if visibleTop >= -fragHeight {
                let baselineY = visibleTop + (baselineOffset ?? layoutManager.defaultBaselineOffset(for: editorFont))
                let numberString = "\(lineNumber)"
                let numberSize = numberString.size(withAttributes: attributes)
                let x = gutterWidth - numberSize.width - 6
                numberString.draw(at: NSPoint(x: x, y: baselineY - gutterFont.ascender), withAttributes: attributes)
            }

            if lineEnd <= charOffset { break }
            let endedWithNewline = lineEnd > 0
                && lineEnd <= totalLength
                && ns.substring(with: NSRange(location: lineEnd - 1, length: 1)) == "\n"
            if !endedWithNewline { break }

            if let lastMaxY = lastFragmentMaxYForLogicalLine {
                prevFragmentMaxY = max(prevFragmentMaxY, lastMaxY)
            }
            charOffset = lineEnd
            lineNumber += 1
            if charOffset > totalLength { break }
        }
    }
}

final class HoverButton: NSButton {
    private var isHovering = false
    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        NSCursor.pointingHand.set()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().alphaValue = 0.82
        }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().alphaValue = 1.0
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovering {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            path.fill()
        }
        super.draw(dirtyRect)
    }
}

final class PointerCursorButton: NSButton {
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        NSCursor.pointingHand.set()
        wantsLayer = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.allowsImplicitAnimation = true
            self.animator().alphaValue = 0.65
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.allowsImplicitAnimation = true
            self.animator().alphaValue = 1.0
        }
    }
}



final class EditorTextView: NSTextView {
    override var acceptsFirstResponder: Bool { true }

    var interceptNewline: ((NSEvent) -> Bool)?
    var onEscape: (() -> Bool)?
    var onArrowKey: ((NSEvent) -> Bool)?



    private let baseFont: NSFont = .systemFont(ofSize: 16)
    private var currentEvent: NSEvent?

    override func insertNewline(_ sender: Any?) {
        if let event = currentEvent, interceptNewline?(event) == true { return }
        super.insertNewline(sender)
    }

    override func keyDown(with event: NSEvent) {
        currentEvent = event
        if event.keyCode == 53 {
            if onEscape?() == true { return }
        }
        if event.keyCode == 125 || event.keyCode == 126 {
            if onArrowKey?(event) == true { return }
        }
        if event.keyCode == 48 { // Tab / Shift-Tab
            handleTabIndent(outdent: event.modifierFlags.contains(.shift))
            currentEvent = nil
            return
        }
        super.keyDown(with: event)
        currentEvent = nil
    }

    private func handleTabIndent(outdent: Bool) {
        let ns = string as NSString
        let selected = selectedRange()
        let lineRange = ns.lineRange(for: selected)
        guard lineRange.location != NSNotFound else { return }

        // Better multiline check: selection spans across line breaks
        let selEnd = NSMaxRange(selected)
        let startLine = ns.lineRange(for: NSRange(location: selected.location, length: 0))
        let endLine = ns.lineRange(for: NSRange(location: max(selected.location, selEnd > selected.location ? selEnd - 1 : selEnd), length: 0))
        let spansMultipleLines = startLine.location != endLine.location

        if !spansMultipleLines && !outdent {
            // Single line, no selection spanning lines: insert tab at cursor
            insertText("\t", replacementRange: selected)
            return
        }

        let blockRange = NSUnionRange(startLine, endLine)
        let block = ns.substring(with: blockRange)
        var blockLines = block.components(separatedBy: "\n")
        var trailingNewline = false
        if blockLines.count > 1 && blockLines.last == "" {
            trailingNewline = true
            blockLines.removeLast()
        }

        for i in blockLines.indices {
            if outdent {
                if blockLines[i].hasPrefix("\t") {
                    blockLines[i] = String(blockLines[i].dropFirst())
                } else if blockLines[i].hasPrefix("    ") {
                    blockLines[i] = String(blockLines[i].dropFirst(4))
                } else if blockLines[i].hasPrefix("  ") {
                    blockLines[i] = String(blockLines[i].dropFirst(2))
                }
            } else {
                blockLines[i] = "\t" + blockLines[i]
            }
        }

        var replacement = blockLines.joined(separator: "\n")
        if trailingNewline { replacement += "\n" }

        if shouldChangeText(in: blockRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: blockRange, with: replacement)
            didChangeText()
        }

        // Keep selection covering modified block
        let newEnd = blockRange.location + (replacement as NSString).length
        let newSelLen = max(0, newEnd - blockRange.location - (trailingNewline ? 1 : 0))
        setSelectedRange(NSRange(location: blockRange.location, length: newSelLen))
    }


    func toggleTrait(_ trait: NSFontTraitMask) {
        let manager = NSFontManager.shared
        let selected = selectedRange()
        if selected.length > 0 {
            guard let attrStr = textStorage?.attributedSubstring(from: selected).mutableCopy() as? NSMutableAttributedString else { return }
            attrStr.enumerateAttribute(.font, in: NSRange(location: 0, length: attrStr.length)) { value, range, _ in
                let font = (value as? NSFont) ?? self.baseFont
                let has = manager.traits(of: font).contains(trait)
                let newFont = has
                    ? manager.convert(font, toNotHaveTrait: trait)
                    : manager.convert(font, toHaveTrait: trait)
                attrStr.addAttribute(.font, value: newFont, range: range)
            }
            insertText(attrStr, replacementRange: selected)
            setSelectedRange(selected) // Restore the selection
        } else {
            var attrs = typingAttributes
            let font = (attrs[.font] as? NSFont) ?? baseFont
            let has = manager.traits(of: font).contains(trait)
            let newFont = has
                ? manager.convert(font, toNotHaveTrait: trait)
                : manager.convert(font, toHaveTrait: trait)
            attrs[.font] = newFont
            typingAttributes = attrs
        }
        needsDisplay = true
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let text = pb.string(forType: .string) {
            let selected = selectedRange()
            let attrStr = NSAttributedString(string: text, attributes: [.font: baseFont])
            insertText(attrStr, replacementRange: selected)
            let newLocation = selected.location + (text as NSString).length
            setSelectedRange(NSRange(location: newLocation, length: 0))
        } else {
            super.paste(sender)
        }
    }

    override func deleteWordBackward(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length == 0, sel.location > 0, let storage = textStorage, storage.length > 0 else {
            super.deleteWordBackward(sender)
            return
        }
        let ns = string as NSString
        let charBefore = ns.character(at: sel.location - 1)
        if charBefore == UInt16(UnicodeScalar("\n").value) {
            insertText(NSAttributedString(), replacementRange: NSRange(location: sel.location - 1, length: 1))
            setSelectedRange(NSRange(location: sel.location - 1, length: 0))
        } else {
            super.deleteWordBackward(sender)
        }
    }




    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),
           let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "b": toggleTrait(.boldFontMask); return true
            case "i": toggleTrait(.italicFontMask); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private class CommandRow: NSView {
    var commandIndex: Int = 0
}

final class SlashCommandPopup: NSObject {
    private var panel: NSPanel?
    private var listView: NSStackView?
    private(set) var selectedIndex = 0
    private(set) var items: [(command: String, description: String)] = []
    private var onExecute: ((String) -> Void)?

    private let commands: [(command: String, description: String)] = [
        ("/line", "Separator"),
        ("/list", "Bullet list"),
        ("/number", "Numbered list")
    ]

    func show(for text: String, at rect: NSRect, in clipView: NSClipView, onExecute: @escaping (String) -> Void) {
        self.onExecute = onExecute
        let query = text.lowercased()
        items = commands.filter { $0.command.hasPrefix(query) }
        guard !items.isEmpty else { hide(); return }
        selectedIndex = 0
        buildPanel(at: rect, in: clipView)
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        listView = nil
    }

    var isShown: Bool { panel?.isVisible ?? false }

    func selectNext() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % items.count
        highlightSelection()
    }

    func selectPrevious() {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex - 1 + items.count) % items.count
        highlightSelection()
    }

    func executeSelected() {
        guard items.indices.contains(selectedIndex) else { return }
        let cmd = items[selectedIndex].command
        hide()
        onExecute?(cmd)
    }

    private func buildPanel(at cursorRect: NSRect, in clipView: NSClipView) {
        panel?.orderOut(nil)

        let panelWidth: CGFloat = 180
        let rowHeight: CGFloat = 24
        let panelHeight = CGFloat(items.count) * rowHeight + 8

        let globalPoint = clipView.window?.contentView?.convert(cursorRect.origin, from: clipView) ?? .zero
        var panelOrigin = clipView.window?.convertToScreen(NSRect(origin: globalPoint, size: .zero)).origin ?? .zero
        panelOrigin.y -= panelHeight + 4

        let panel = NSPanel(
            contentRect: NSRect(origin: panelOrigin, size: NSSize(width: panelWidth, height: panelHeight)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true

        let container = NSView(frame: panel.contentView!.bounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.white.cgColor
        container.layer?.cornerRadius = 8
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (i, item) in items.enumerated() {
            let row = CommandRow()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(equalToConstant: rowHeight).isActive = true
            row.widthAnchor.constraint(equalToConstant: panelWidth - 8).isActive = true

            let cmdLabel = NSTextField(labelWithString: item.command)
            cmdLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
            cmdLabel.textColor = .labelColor
            cmdLabel.translatesAutoresizingMaskIntoConstraints = false

            let descLabel = NSTextField(labelWithString: item.description)
            descLabel.font = NSFont.systemFont(ofSize: 11)
            descLabel.textColor = .tertiaryLabelColor
            descLabel.translatesAutoresizingMaskIntoConstraints = false

            row.addSubview(cmdLabel)
            row.addSubview(descLabel)

            NSLayoutConstraint.activate([
                cmdLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
                cmdLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                descLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -8),
                descLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])

            let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(rowClicked(_:)))
            row.addGestureRecognizer(clickGesture)
            row.commandIndex = i

            stack.addArrangedSubview(row)
        }

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])

        panel.contentView = container
        self.panel = panel
        self.listView = stack
        highlightSelection()
        panel.orderFront(nil)
    }

    private func highlightSelection() {
        guard let stack = listView else { return }
        for (i, subview) in stack.arrangedSubviews.enumerated() {
            subview.wantsLayer = true
            if i == selectedIndex {
                subview.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
            } else {
                subview.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    @objc private func rowClicked(_ sender: NSGestureRecognizer) {
        guard let row = sender.view as? CommandRow else { return }
        selectedIndex = row.commandIndex
        executeSelected()
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class CardBlockView: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    let noteID: UUID
    let textView: EditorTextView
    let lineNumberView: LineNumberView
    private let container: NSView
    private let headerBackground: NSView
    let numberLabel: NSTextField
    let headerLabel: NSTextField
    private let wordCountLabel: NSTextField
    private let headerSeparator: NSView
    private let colorStack: NSStackView
    private let copyButton: NSButton
    private let deleteButton: NSButton
    private let moveUpButton: NSButton
    private let moveDownButton: NSButton
    private let addCardButton: NSButton
    private let minHeightConstraint: NSLayoutConstraint
    private var textHeightConstraint: NSLayoutConstraint?
    private var headerTopConstraint: NSLayoutConstraint?
    private var bodyTopConstraints: [NSLayoutConstraint] = []
    private var cardNumber: Int = 1
    private var trackingArea: NSTrackingArea?

    var onTextChange: ((UUID, String, Data?) -> Void)?
    var onFocus: ((UUID, EditorTextView) -> Void)?
    var onAddBelow: ((UUID) -> Void)?
    var onDelete: ((UUID) -> Void)?
    var onMoveUp: ((UUID) -> Void)?
    var onMoveDown: ((UUID) -> Void)?
    var onColorChange: ((UUID, String?) -> Void)?
    var onTitleChange: ((UUID, String) -> Void)?
    var interceptNewline: ((NSEvent, EditorTextView) -> Bool)?
    var onEscapeKey: ((EditorTextView) -> Bool)?
    var onArrowKeyEvent: ((NSEvent, EditorTextView) -> Bool)?

    private let colorOptions: [(name: String?, color: NSColor, label: String)] = [
        (nil, NSColor.windowBackgroundColor, "Default"),
        ("yellow", NSColor.systemYellow.withAlphaComponent(0.18), "Yellow"),
        ("green", NSColor.systemGreen.withAlphaComponent(0.16), "Green"),
        ("blue", NSColor.systemBlue.withAlphaComponent(0.14), "Blue"),
        ("pink", NSColor.systemPink.withAlphaComponent(0.14), "Pink"),
        ("purple", NSColor.systemPurple.withAlphaComponent(0.14), "Purple"),
    ]

    override var isFlipped: Bool { true }

    init(noteID: UUID) {
        self.noteID = noteID

        container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        headerBackground = NSView()
        headerBackground.translatesAutoresizingMaskIntoConstraints = false
        headerBackground.wantsLayer = true
        headerBackground.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        headerLabel = NSTextField(string: "Card")
        headerLabel.font = .systemFont(ofSize: 12, weight: .bold)
        headerLabel.textColor = .labelColor
        headerLabel.isBordered = false
        headerLabel.drawsBackground = false
        headerLabel.focusRingType = .none
        headerLabel.isEditable = true
        headerLabel.isSelectable = true
        headerLabel.lineBreakMode = .byClipping
        headerLabel.placeholderString = "Card name"
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        headerLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerLabel.toolTip = "Click to edit card name"

        numberLabel = NSTextField(labelWithString: "1")
        numberLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        numberLabel.textColor = .secondaryLabelColor
        numberLabel.alignment = .left
        numberLabel.drawsBackground = false
        numberLabel.isBezeled = false
        numberLabel.isBordered = false
        numberLabel.isEditable = false
        numberLabel.isSelectable = false
        numberLabel.translatesAutoresizingMaskIntoConstraints = false
        numberLabel.setContentHuggingPriority(.required, for: .horizontal)
        numberLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        wordCountLabel = NSTextField(labelWithString: "0 words")
        wordCountLabel.font = .systemFont(ofSize: 10)
        wordCountLabel.textColor = .tertiaryLabelColor
        wordCountLabel.alignment = .right
        wordCountLabel.translatesAutoresizingMaskIntoConstraints = false
        wordCountLabel.setContentHuggingPriority(.required, for: .horizontal)
        wordCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerSeparator = NSView()
        headerSeparator.wantsLayer = true
        headerSeparator.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        headerSeparator.translatesAutoresizingMaskIntoConstraints = false

        colorStack = NSStackView()
        colorStack.orientation = .horizontal
        colorStack.spacing = 4
        colorStack.alignment = .centerY
        colorStack.translatesAutoresizingMaskIntoConstraints = false

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        textContainer.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.addTextContainer(textContainer)

        textView = EditorTextView(frame: .zero, textContainer: textContainer)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.isRichText = true
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = true
        textView.isAutomaticTextReplacementEnabled = true
        textView.isAutomaticSpellingCorrectionEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.allowsUndo = true
        textView.undoManager?.levelsOfUndo = 500
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.typingAttributes = [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 16)]
        textView.linkTextAttributes = [.foregroundColor: NSColor.controlAccentColor, .underlineStyle: NSUnderlineStyle.single.rawValue]

        lineNumberView = LineNumberView()
        lineNumberView.textView = textView
        lineNumberView.translatesAutoresizingMaskIntoConstraints = false
        lineNumberView.wantsLayer = true
        lineNumberView.layer?.masksToBounds = true

        copyButton = PointerCursorButton(image: FeatherIcon.copy.image(size: 14), target: nil, action: nil)
        copyButton.isBordered = false
        copyButton.controlSize = .small
        copyButton.contentTintColor = .secondaryLabelColor
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        copyButton.toolTip = "Copy card"

        deleteButton = PointerCursorButton(image: FeatherIcon.trash.image(size: 14), target: nil, action: nil)
        deleteButton.isBordered = false
        deleteButton.controlSize = .small
        deleteButton.contentTintColor = .secondaryLabelColor
        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.toolTip = "Delete card"

        moveUpButton = PointerCursorButton(image: FeatherIcon.moveUp.image(size: 14), target: nil, action: nil)
        moveUpButton.isBordered = false
        moveUpButton.controlSize = .small
        moveUpButton.contentTintColor = .secondaryLabelColor
        moveUpButton.translatesAutoresizingMaskIntoConstraints = false
        moveUpButton.toolTip = "Move card up"
        moveUpButton.isHidden = true

        moveDownButton = PointerCursorButton(image: FeatherIcon.moveDown.image(size: 14), target: nil, action: nil)
        moveDownButton.isBordered = false
        moveDownButton.controlSize = .small
        moveDownButton.contentTintColor = .secondaryLabelColor
        moveDownButton.translatesAutoresizingMaskIntoConstraints = false
        moveDownButton.toolTip = "Move card down"
        moveDownButton.isHidden = true

        addCardButton = PointerCursorButton(title: "+ Add card", target: nil, action: nil)
        addCardButton.isBordered = false
        addCardButton.controlSize = .small
        addCardButton.font = .systemFont(ofSize: 11, weight: .medium)
        addCardButton.contentTintColor = .secondaryLabelColor
        addCardButton.translatesAutoresizingMaskIntoConstraints = false
        addCardButton.toolTip = "Add a new card below"


        minHeightConstraint = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 70)

        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(container)
        container.addSubview(lineNumberView)
        container.addSubview(textView)
        container.addSubview(addCardButton)
        container.addSubview(headerBackground)
        container.addSubview(numberLabel)
        container.addSubview(headerLabel)
        container.addSubview(wordCountLabel)
        container.addSubview(colorStack)
        container.addSubview(moveUpButton)
        container.addSubview(moveDownButton)
        container.addSubview(copyButton)
        container.addSubview(deleteButton)
        container.addSubview(headerSeparator)

        textView.delegate = self
        headerLabel.delegate = self
        copyButton.target = self
        copyButton.action = #selector(copyCardTapped)
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)
        moveUpButton.target = self
        moveUpButton.action = #selector(moveUpTapped)
        moveDownButton.target = self
        moveDownButton.action = #selector(moveDownTapped)
        addCardButton.target = self
        addCardButton.action = #selector(addBelowTapped)

        textView.interceptNewline = { [weak self] event in
            guard let self else { return false }
            return self.interceptNewline?(event, self.textView) ?? false
        }
        textView.onEscape = { [weak self] in
            guard let self else { return false }
            return self.onEscapeKey?(self.textView) ?? false
        }
        textView.onArrowKey = { [weak self] event in
            guard let self else { return false }
            return self.onArrowKeyEvent?(event, self.textView) ?? false
        }

        for option in colorOptions {
            let btn = PointerCursorButton(title: "", target: self, action: #selector(colorTapped(_:)))
            btn.isBordered = false
            btn.bezelStyle = .regularSquare
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 6
            btn.layer?.backgroundColor = option.color.cgColor
            btn.layer?.borderWidth = 1
            btn.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.widthAnchor.constraint(equalToConstant: 12).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 12).isActive = true
            btn.toolTip = option.label
            btn.identifier = NSUserInterfaceItemIdentifier(option.name ?? "default")
            colorStack.addArrangedSubview(btn)
        }

        minHeightConstraint.isActive = true
        let headerTop = headerLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 8)
        headerTopConstraint = headerTop
        let lineBodyTop = lineNumberView.topAnchor.constraint(equalTo: container.topAnchor, constant: 38)
        let textBodyTop = textView.topAnchor.constraint(equalTo: container.topAnchor, constant: 38)
        bodyTopConstraints = [lineBodyTop, textBodyTop]

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.topAnchor.constraint(equalTo: topAnchor),

            numberLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            numberLabel.firstBaselineAnchor.constraint(equalTo: headerLabel.firstBaselineAnchor),
            numberLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),

            headerLabel.leadingAnchor.constraint(equalTo: numberLabel.trailingAnchor, constant: 8),
            headerTop,
            headerLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            headerLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 220),

            wordCountLabel.leadingAnchor.constraint(equalTo: headerLabel.trailingAnchor, constant: 8),
            wordCountLabel.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),

            deleteButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            deleteButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 16),
            deleteButton.heightAnchor.constraint(equalToConstant: 16),

            copyButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -6),
            copyButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 16),
            copyButton.heightAnchor.constraint(equalToConstant: 16),

            moveDownButton.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -6),
            moveDownButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            moveDownButton.widthAnchor.constraint(equalToConstant: 0),
            moveDownButton.heightAnchor.constraint(equalToConstant: 16),

            moveUpButton.trailingAnchor.constraint(equalTo: moveDownButton.leadingAnchor, constant: 0),
            moveUpButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            moveUpButton.widthAnchor.constraint(equalToConstant: 0),
            moveUpButton.heightAnchor.constraint(equalToConstant: 16),

            colorStack.trailingAnchor.constraint(equalTo: moveUpButton.leadingAnchor, constant: -8),
            colorStack.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            colorStack.leadingAnchor.constraint(greaterThanOrEqualTo: wordCountLabel.trailingAnchor, constant: 8),

            headerSeparator.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            headerSeparator.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            headerSeparator.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 6),
            headerSeparator.heightAnchor.constraint(equalToConstant: 1),

            headerBackground.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerBackground.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            headerBackground.topAnchor.constraint(equalTo: headerLabel.topAnchor, constant: -8),
            headerBackground.bottomAnchor.constraint(equalTo: headerSeparator.bottomAnchor, constant: 4),

            lineNumberView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            lineBodyTop,
            lineNumberView.bottomAnchor.constraint(equalTo: addCardButton.topAnchor, constant: -4),
            lineNumberView.widthAnchor.constraint(equalToConstant: 36),

            textView.leadingAnchor.constraint(equalTo: lineNumberView.trailingAnchor),
            textView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            textBodyTop,
            textView.bottomAnchor.constraint(equalTo: addCardButton.topAnchor, constant: -4),

            addCardButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 42),
            addCardButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),

            container.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(number: Int, note: Note) {
        cardNumber = number
        numberLabel.stringValue = "\(number)"
        let display = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "CARD \(number)" : note.title.uppercased()
        let isEditing = headerLabel.currentEditor() != nil && window?.firstResponder == headerLabel.currentEditor()
        if !isEditing {
            headerLabel.stringValue = display
        }
        applyBackground(colorName: note.cardColor)

        // set text only if changed to avoid cursor jumps
        let current = textView.string
        let target = note.plainText
        if current != target {
            if let rtf = note.richText, let attr = NSAttributedString(rtf: rtf, documentAttributes: nil) {
                textView.textStorage?.setAttributedString(attr)
            } else {
                textView.string = target
                textView.font = .systemFont(ofSize: 16)
                textView.textColor = .labelColor
            }
        }
        refreshLineNumbers()
        updateWordCount()
    }

    func applyBackground(colorName: String?) {
        let resolved = colorOptions.first(where: { $0.name == colorName })?.color ?? colorOptions[0].color
        container.layer?.backgroundColor = resolved.cgColor
        // Header: darker tint of same accent as body, opaque.
        let base = NSColor.windowBackgroundColor
        let tint = tintForHeader(from: resolved)
        let tinted = blendedOpaque(base: base, tint: tint)
        headerBackground.layer?.backgroundColor = tinted.cgColor
        headerSeparator.isHidden = true
    }


    private func tintForHeader(from bodyColor: NSColor) -> NSColor {
        let c = bodyColor.usingColorSpace(.sRGB) ?? bodyColor
        // If default (essentially window background), make slightly darker gray.
        if c.alphaComponent >= 0.99 {
            return NSColor.labelColor.withAlphaComponent(0.06)
        }
        // Same hue/accent, stronger alpha for a darker header.
        return NSColor(srgbRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: min(0.30, c.alphaComponent * 1.8 + 0.06))
    }

    private func blendedOpaque(base: NSColor, tint: NSColor) -> NSColor {
        let b = base.usingColorSpace(.sRGB) ?? base
        let t = tint.usingColorSpace(.sRGB) ?? tint
        let a = t.alphaComponent
        let r = t.redComponent * a + b.redComponent * (1 - a)
        let g = t.greenComponent * a + b.greenComponent * (1 - a)
        let bl = t.blueComponent * a + b.blueComponent * (1 - a)
        return NSColor(srgbRed: r, green: g, blue: bl, alpha: 1.0)
    }

    func headerLabelSetNumber(_ number: Int) {
        cardNumber = number
        numberLabel.stringValue = "\(number)"
        // Keep custom names; only refresh default names when not editing.
        let isEditing = headerLabel.currentEditor() != nil && window?.firstResponder == headerLabel.currentEditor()
        if !isEditing {
            let trimmed = headerLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = trimmed.uppercased()
            if trimmed.isEmpty || upper.hasPrefix("CARD ") {
                if trimmed.isEmpty || upper.range(of: "^CARD \\d+$", options: .regularExpression) != nil {
                    headerLabel.stringValue = "CARD \(number)"
                }
            }
        }
    }

    override func layout() {
        super.layout()
        // Keep text container width in sync with actual content width (excluding text insets).
        let available = textView.bounds.width - textView.textContainerInset.width * 2
        if available > 20, let tc = textView.textContainer {
            if abs(tc.containerSize.width - available) > 0.5 {
                tc.containerSize = NSSize(width: available, height: CGFloat.greatestFiniteMagnitude)
            }
        }
        updateHeight()
        syncHeaderBodyLayout()
        lineNumberView.needsDisplay = true
    }

    private func syncHeaderBodyLayout() {
        let minTop: CGFloat = 8
        // Use current header frame. If not laid out yet, fall back to label-based estimate.
        let measured = headerBackground.frame.height
        let estimated = 8 + ceil(headerLabel.font?.boundingRectForFont.height ?? 15) + 6 + 1 + 4 // top pad + label + gap + sep + bottom pad
        let headerBlockHeight = max(30, measured > 1 ? measured : estimated)
        let naturalBodyTop = headerBlockHeight
        for c in bodyTopConstraints where abs(c.constant - naturalBodyTop) > 0.5 {
            c.constant = naturalBodyTop
        }
        // Keep sticky offset clamped to new size.
        if let current = headerTopConstraint?.constant {
            let maxTop = max(minTop, frame.height - headerBlockHeight - 8)
            let clamped = min(current, maxTop)
            if abs(clamped - current) > 0.5 {
                headerTopConstraint?.constant = clamped
            }
        }
    }

    func resetStickyHeaderToNatural() {
        let minTop: CGFloat = 8
        if abs((headerTopConstraint?.constant ?? minTop) - minTop) > 0.5 {
            headerTopConstraint?.constant = minTop
        }
        // keep body aligned to header
        let measured = headerBackground.frame.height
        if measured > 1 {
            let naturalBodyTop = max(30, measured)
            for c in bodyTopConstraints where abs(c.constant - naturalBodyTop) > 0.5 {
                c.constant = naturalBodyTop
            }
        }
    }

    func updateStickyHeader(visibleMinY: CGFloat, visibleMaxY: CGFloat, frameInDoc: NSRect? = nil) {
        let minTop: CGFloat = 8
        if frame.height <= 1 || frame.width <= 1 {
            superview?.layoutSubtreeIfNeeded()
            container.layoutSubtreeIfNeeded()
        }
        if headerBackground.frame.height <= 1 || headerLabel.frame.height <= 1 {
            container.layoutSubtreeIfNeeded()
        }

        let cardFrame = frameInDoc ?? self.frame
        guard cardFrame.height > 1 else { return }

        let headerBlockHeight = max(30, headerBackground.frame.height)
        let naturalBodyTop = max(30, headerBlockHeight)
        for c in bodyTopConstraints where abs(c.constant - naturalBodyTop) > 0.5 {
            c.constant = naturalBodyTop
        }

        let cardTop = cardFrame.minY
        let cardBottom = cardFrame.maxY

        // Only cards that have entered/passed the top need sticky offset.
        // Cards completely below the viewport stay natural.
        guard cardBottom > visibleMinY else {
            // fully above viewport: clamp to bottom of card
            let maxTop = max(minTop, cardFrame.height - headerBlockHeight - 8)
            if abs((headerTopConstraint?.constant ?? minTop) - maxTop) > 0.5 {
                headerTopConstraint?.constant = maxTop
            }
            return
        }
        guard cardTop < visibleMaxY else {
            if abs((headerTopConstraint?.constant ?? minTop) - minTop) > 0.5 {
                headerTopConstraint?.constant = minTop
            }
            return
        }

        let offset = visibleMinY - cardTop
        let desired = minTop + max(0, offset)
        let maxTop = max(minTop, cardFrame.height - headerBlockHeight - 8)
        let targetTop = min(desired, maxTop)

        if abs((headerTopConstraint?.constant ?? minTop) - targetTop) > 0.5 {
            headerTopConstraint?.constant = targetTop
        }
    }

    func refreshLineNumbers() {
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            let available = textView.bounds.width - textView.textContainerInset.width * 2
            if available > 20 {
                if abs(tc.containerSize.width - available) > 0.5 {
                    tc.containerSize = NSSize(width: available, height: CGFloat.greatestFiniteMagnitude)
                }
                lm.ensureLayout(for: tc)
            }
        }
        updateHeight()
        lineNumberView.needsDisplay = true
        needsLayout = true
        // Force immediate layout so a newly inserted line doesn't get clipped until next edit.
        superview?.layoutSubtreeIfNeeded()
    }

    func updateWordCount() {
        let ns = textView.string as NSString
        let length = ns.length
        if length == 0 {
            wordCountLabel.stringValue = "0 words"
            return
        }
        if length > 500_000 {
            // Avoid expensive full scans on very large documents.
            wordCountLabel.stringValue = "Large text"
            return
        }
        let text = textView.string
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            wordCountLabel.stringValue = "0 words"
            return
        }
        var count = 0
        (trimmed as NSString).enumerateSubstrings(
            in: NSRange(location: 0, length: (trimmed as NSString).length),
            options: [.byWords]
        ) { _, _, _, _ in
            count += 1
        }
        wordCountLabel.stringValue = "\(count) word\(count == 1 ? "" : "s")"
    }

    func updateHeight() {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        // Use actual content width (text view width minus horizontal insets) so wrapping
        // measurement matches on-screen layout. Skip when not laid out yet to avoid bogus huge heights.
        let available = textView.bounds.width - textView.textContainerInset.width * 2
        guard available > 20 else {
            // View not laid out yet (e.g. just rebuilt during reorder). Use a provisional
            // logical-line estimate so cards don't collapse; real layout will correct it.
            let font = textView.font ?? .systemFont(ofSize: 16)
            let lineHeight = lm.defaultLineHeight(for: font)
            let logicalLines = max(1, textView.string.components(separatedBy: "\n").count)
            let provisional = ceil(CGFloat(logicalLines) * lineHeight + textView.textContainerInset.height * 2 + lineHeight * 0.75)
            let h = max(70, provisional)
            if let c = textHeightConstraint {
                if abs(c.constant - h) > 0.5 { c.constant = h }
            } else {
                let c = textView.heightAnchor.constraint(equalToConstant: h)
                c.priority = .init(999)
                c.isActive = true
                textHeightConstraint = c
            }
            needsLayout = true
            return
        }
        if abs(tc.containerSize.width - available) > 0.5 {
            tc.containerSize = NSSize(width: available, height: CGFloat.greatestFiniteMagnitude)
        }
        lm.ensureLayout(for: tc)
        let glyphRange = lm.glyphRange(for: tc)
        var usedHeight = lm.boundingRect(forGlyphRange: glyphRange, in: tc).height
        // Include extra line fragment (empty trailing line / end-of-text cursor line).
        let extra = lm.extraLineFragmentRect
        if extra.height > 0 {
            usedHeight = max(usedHeight, extra.maxY)
        }
        // Safety buffer prevents last line(s) from clipping during fast edits/layout timing.
        let lineHeight = lm.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: 16))
        let used = usedHeight + textView.textContainerInset.height * 2 + lineHeight * 0.75
        let h = max(70, ceil(used))
        if let c = textHeightConstraint {
            if abs(c.constant - h) > 0.5 {
                c.constant = h
            }
        } else {
            let c = textView.heightAnchor.constraint(equalToConstant: h)
            c.priority = .init(999)
            c.isActive = true
            textHeightConstraint = c
        }
    }

    @objc private func addBelowTapped() {
        onAddBelow?(noteID)
    }

    private func showCopiedFeedback(on button: NSButton, normalImage: NSImage, restoreTooltip: String) {
        let check = FeatherIcon.check.image(size: normalImage.size.width)
        button.image = check
        button.contentTintColor = .systemGreen
        button.toolTip = "Copied!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak button] in
            button?.image = normalImage
            button?.contentTintColor = .secondaryLabelColor
            button?.toolTip = restoreTooltip
        }
    }

    @objc private func copyCardTapped() {
        let text = textView.string
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showCopiedFeedback(on: copyButton, normalImage: FeatherIcon.copy.image(size: 14), restoreTooltip: "Copy card")
    }

    @objc private func deleteTapped() {
        onDelete?(noteID)
    }

    @objc private func moveUpTapped() {
        onMoveUp?(noteID)
    }

    @objc private func moveDownTapped() {
        onMoveDown?(noteID)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let newItem = NSMenuItem(title: "New Card Below", action: #selector(addBelowTapped), keyEquivalent: "")
        newItem.target = self
        menu.addItem(newItem)

        let deleteItem = NSMenuItem(title: "Delete Card", action: #selector(deleteTapped), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)
        return menu
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    @objc private func colorTapped(_ sender: NSButton) {
        let name = sender.identifier?.rawValue
        let value = (name == "default") ? nil : name
        applyBackground(colorName: value)
        onColorChange?(noteID, value)
    }

    func textDidChange(_ notification: Notification) {
        let str = textView.string
        let rtf = str.utf16.count <= 200_000 ? currentRichTextData() : nil
        onTextChange?(noteID, str, rtf)
        refreshLineNumbers()
        updateWordCount()
    }

    func textDidBeginEditing(_ notification: Notification) {
        onFocus?(noteID, textView)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        onFocus?(noteID, textView)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field == headerLabel else { return }
        var value = field.stringValue.uppercased()
        if value.count > 25 {
            value = String(value.prefix(25))
        }
        if field.stringValue != value {
            field.stringValue = value
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field == headerLabel else { return }
        var value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.count > 25 { value = String(value.prefix(25)) }
        if value.isEmpty {
            headerLabel.stringValue = "CARD \(cardNumber)"
            onTitleChange?(noteID, "")
        } else {
            headerLabel.stringValue = value
            onTitleChange?(noteID, value)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control == headerLabel else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            // Commit rename, then move cursor to end of card text.
            window?.makeFirstResponder(self.textView)
            let len = (self.textView.string as NSString).length
            self.textView.setSelectedRange(NSRange(location: len, length: 0))
            self.textView.scrollRangeToVisible(NSRange(location: len, length: 0))
            return true
        }
        return false
    }

    private func currentRichTextData() -> Data? {
        guard let storage = textView.textStorage, storage.length > 0 else { return nil }
        let fullRange = NSRange(location: 0, length: storage.length)
        let documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: NSAttributedString.DocumentType.rtf]
        return try? storage.rtf(from: fullRange, documentAttributes: documentAttributes)
    }
}

protocol ScratchpadActions: AnyObject {
    func openPreferences()
    func quitApp()
}

final class ZoomableScrollView: NSScrollView {
    var onMagnificationChanged: (() -> Void)?
    private(set) var lastMagnifyTime: TimeInterval = 0

    func zoomMagnification(to newMag: CGFloat, anchorInWindow: NSPoint) {
        let clip = contentView
        let point = clip.convert(anchorInWindow, from: nil)
        let clamped = min(maxMagnification, max(minMagnification, newMag))
        guard abs(clamped - magnification) > 0.001 else { return }
        setMagnification(clamped, centeredAt: point)
        reflectScrolledClipView(clip)
        lastMagnifyTime = ProcessInfo.processInfo.systemUptime
        onMagnificationChanged?()
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { super.scrollWheel(with: event); return }
            let factor: CGFloat = delta > 0 ? 1.05 : 1 / 1.05
            zoomMagnification(to: magnification * factor, anchorInWindow: event.locationInWindow)
            return
        }
        // Disable scrolling while pinch-zooming.
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastMagnifyTime < 0.20 { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        // Do not use default AppKit magnify behavior (can anchor unpredictably).
        guard allowsMagnification else { super.magnify(with: event); return }
        zoomMagnification(to: magnification * (1.0 + event.magnification), anchorInWindow: event.locationInWindow)
    }
}

final class ScratchpadViewController: NSViewController {
    enum Focus { case editor }

    private let store: NoteStore
    private let actions: ScratchpadActions

    private var isLoadingContent = false

    private var editorScroll: NSScrollView!
    private(set) var textView: EditorTextView!
    private var lineNumberView: LineNumberView!
    private var cardsScrollView: NSScrollView!
    private var cardsStack: NSStackView!
    private var cardViews: [UUID: CardBlockView] = [:]
    private var activeCardID: UUID?
    private var headerView: NSView!
    private var footerView: NSView!
    private var statusLabel: NSTextField!
    private var wordCountLabel: NSTextField!

    private var statusTimer: Timer?
    private var linkDetectionWork: DispatchWorkItem?

    // Slash commands
    private let slashPopup = SlashCommandPopup()

    // Color palette
    private var colorStrip: NSStackView!
    private let defaultTextColor: NSColor = .labelColor
    private let colorValues: [NSColor?] = [nil, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]

    // Find bar state
    private var findControls: NSStackView!
    private var findIconButton: NSButton!
    private var findField: NSSearchField!
    private var findCount: NSTextField!
    private var isFindOpen = false
    private var matchRanges: [NSRange] = []
    private var currentMatchIndex = 0
    private let findHighlightColor = NSColor(srgbRed: 1.0, green: 0.95, blue: 0.45, alpha: 0.35)
    private let findCurrentColor = NSColor(srgbRed: 1.0, green: 0.84, blue: 0.0, alpha: 0.6)

    // Context navigator
    private let contextNavigator = ContextNavigatorViewController()
    private lazy var contextPopover: NSPopover = contextNavigator.makePopover()
    private var contextsButton: NSButton?

    // Pin
    /// The popover hosting this view controller, used to keep the window above
    /// normal windows when pinned. Set during setup by MenuBarManager.
    weak var hostingPopover: NSPopover?
    private var pinButton: NSButton?
    private var isPinned = false
    private var prePinWindowLevel: NSWindow.Level?
    private var prePinBehavior: NSPopover.Behavior?
    private var magnifyEventMonitor: Any?
    private var zoomResetButton: NSButton?

    private var editorFontSize: CGFloat = 16
    private let minEditorFontSize: CGFloat = 10
    private let maxEditorFontSize: CGFloat = 36

    init(store: NoteStore, actions: ScratchpadActions) {
        self.store = store
        self.actions = actions
        super.init(nibName: nil, bundle: nil)
        self.preferredContentSize = NSSize(width: 480, height: 420)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        root.layer?.cornerRadius = 10
        root.layer?.masksToBounds = true
        root.layer?.cornerCurve = .continuous
        view = root

        _ = contextNavigator.view
        buildHeader()
        buildFooter()
        buildEditor()
        updateColorStripButtons()

        store.currentNoteChanged = { [weak self] in self?.reloadCards(force: true) }
        store.notesChanged = { [weak self] in self?.syncCardsIfNeeded() }
        store.statusChanged = { [weak self] in self?.updateFooter() }

        contextNavigator.onSelectCard = { [weak self] cardID in
            guard let self else { return }
            if self.contextPopover.isShown {
                self.contextPopover.close()
            }
            self.scrollToCard(cardID)
        }
        contextNavigator.onNewCard = { [weak self] in
            guard let self else { return }
            if self.contextPopover.isShown {
                self.contextPopover.close()
            }
            self.addCardAtEnd()
        }
        contextNavigator.onNewCardAtTop = { [weak self] in
            guard let self else { return }
            if self.contextPopover.isShown {
                self.contextPopover.close()
            }
            self.addCardAtTop()
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(storageAvailabilityChanged),
            name: StorageManager.availabilityDidChange, object: nil)

        updateFooter()
        startStatusTimer()
        reloadFromStore()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        applyFocus(.editor)
        resizeEditorToContent()
        updateStickyHeaders()

        if magnifyEventMonitor == nil {
            magnifyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify]) { [weak self] event in
                guard let self, let scroll = self.cardsScrollView else { return event }
                guard let window = self.view.window, window.isVisible else { return event }

                // For menu-bar popover windows, magnify events can report a different window object.
                // Handle when event is inside our window frame / same window level.
                if let eventWindow = event.window, eventWindow !== window {
                    // allow if same window number/level context; otherwise ignore
                    if eventWindow.windowNumber != window.windowNumber { return event }
                }

                let newMag = min(scroll.maxMagnification, max(scroll.minMagnification, scroll.magnification * (1.0 + event.magnification)))
                let anchor: NSPoint
                if event.window != nil {
                    anchor = event.locationInWindow
                } else if let window = scroll.window {
                    let screenRect = NSRect(origin: NSEvent.mouseLocation, size: .zero)
                    anchor = window.convertFromScreen(screenRect).origin
                } else {
                    anchor = NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
                }
                if let zoomScroll = scroll as? ZoomableScrollView {
                    zoomScroll.zoomMagnification(to: newMag, anchorInWindow: anchor)
                } else {
                    let location = scroll.contentView.convert(anchor, from: nil)
                    scroll.setMagnification(newMag, centeredAt: location)
                    self.updateZoomResetVisibility()
                }
                return nil
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        if let magnifyEventMonitor {
            NSEvent.removeMonitor(magnifyEventMonitor)
            self.magnifyEventMonitor = nil
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateStickyHeaders()
    }

    private func buildEditor() {
        cardsScrollView = ZoomableScrollView()
        (cardsScrollView as? ZoomableScrollView)?.onMagnificationChanged = { [weak self] in
            self?.updateZoomResetVisibility()
        }
        cardsScrollView.hasVerticalScroller = true
        cardsScrollView.hasHorizontalScroller = false
        cardsScrollView.autohidesScrollers = true
        cardsScrollView.borderType = .noBorder
        cardsScrollView.drawsBackground = false
        cardsScrollView.translatesAutoresizingMaskIntoConstraints = false
        cardsScrollView.allowsMagnification = true
        cardsScrollView.minMagnification = 1.0
        cardsScrollView.maxMagnification = 3.0
        cardsScrollView.magnification = 1.0
        view.addSubview(cardsScrollView)


        let doc = FlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        cardsScrollView.documentView = doc

        cardsStack = NSStackView()
        cardsStack.orientation = .vertical
        cardsStack.alignment = .leading
        cardsStack.spacing = 8
        cardsStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 110, right: 10)
        cardsStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(cardsStack)

        NSLayoutConstraint.activate([
            cardsScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cardsScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cardsScrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            cardsScrollView.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            cardsStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            cardsStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            cardsStack.topAnchor.constraint(equalTo: doc.topAnchor),
            cardsStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: cardsScrollView.contentView.widthAnchor),
        ])

        // Keep a hidden dummy editor so legacy single-editor references remain safe until fully migrated.
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)
        textView = EditorTextView(frame: .zero, textContainer: textContainer)
        lineNumberView = LineNumberView()
        lineNumberView.textView = textView
        editorScroll = cardsScrollView

        let fab = PointerCursorButton(title: "+", target: self, action: #selector(addCardAtEnd))
        fab.bezelStyle = .regularSquare
        fab.isBordered = false
        fab.wantsLayer = true
        fab.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        fab.layer?.cornerRadius = 18
        fab.font = .systemFont(ofSize: 22, weight: .regular)
        fab.contentTintColor = .white
        fab.translatesAutoresizingMaskIntoConstraints = false
        fab.toolTip = "New card at bottom"
        view.addSubview(fab)

        let toTopButton = PointerCursorButton(image: FeatherIcon.toTop.image(size: 12), target: self, action: #selector(scrollToTop))
        toTopButton.isBordered = false
        toTopButton.wantsLayer = true
        toTopButton.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        toTopButton.layer?.cornerRadius = 12
        toTopButton.layer?.borderWidth = 1
        toTopButton.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        toTopButton.contentTintColor = .secondaryLabelColor
        toTopButton.translatesAutoresizingMaskIntoConstraints = false
        toTopButton.toolTip = "Go to top"
        view.addSubview(toTopButton)

        let toBottomButton = PointerCursorButton(image: FeatherIcon.toBottom.image(size: 12), target: self, action: #selector(scrollToBottom))
        toBottomButton.isBordered = false
        toBottomButton.wantsLayer = true
        toBottomButton.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        toBottomButton.layer?.cornerRadius = 12
        toBottomButton.layer?.borderWidth = 1
        toBottomButton.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        toBottomButton.contentTintColor = .secondaryLabelColor
        toBottomButton.translatesAutoresizingMaskIntoConstraints = false
        toBottomButton.toolTip = "Go to bottom"
        view.addSubview(toBottomButton)

        let zoomResetButton = PointerCursorButton(title: "100%", target: self, action: #selector(zoomActualSize))
        zoomResetButton.isBordered = false
        zoomResetButton.wantsLayer = true
        zoomResetButton.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        zoomResetButton.layer?.cornerRadius = 12
        zoomResetButton.layer?.borderWidth = 1
        zoomResetButton.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        zoomResetButton.contentTintColor = .secondaryLabelColor
        zoomResetButton.font = .systemFont(ofSize: 9, weight: .semibold)
        zoomResetButton.translatesAutoresizingMaskIntoConstraints = false
        zoomResetButton.toolTip = "Reset zoom"
        zoomResetButton.isHidden = true
        view.addSubview(zoomResetButton)
        self.zoomResetButton = zoomResetButton

        NSLayoutConstraint.activate([
            fab.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            fab.bottomAnchor.constraint(equalTo: footerView.topAnchor, constant: -12),
            fab.widthAnchor.constraint(equalToConstant: 36),
            fab.heightAnchor.constraint(equalToConstant: 36),

            toBottomButton.trailingAnchor.constraint(equalTo: fab.trailingAnchor),
            toBottomButton.bottomAnchor.constraint(equalTo: fab.topAnchor, constant: -12),
            toBottomButton.widthAnchor.constraint(equalToConstant: 24),
            toBottomButton.heightAnchor.constraint(equalToConstant: 24),

            toTopButton.trailingAnchor.constraint(equalTo: toBottomButton.leadingAnchor, constant: -8),
            toTopButton.centerYAnchor.constraint(equalTo: toBottomButton.centerYAnchor),
            toTopButton.widthAnchor.constraint(equalToConstant: 24),
            toTopButton.heightAnchor.constraint(equalToConstant: 24),

            zoomResetButton.trailingAnchor.constraint(equalTo: toTopButton.leadingAnchor, constant: -8),
            zoomResetButton.centerYAnchor.constraint(equalTo: toBottomButton.centerYAnchor),
            zoomResetButton.widthAnchor.constraint(equalToConstant: 38),
            zoomResetButton.heightAnchor.constraint(equalToConstant: 24),
        ])

        cardsScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(cardsDidScroll(_:)),
            name: NSView.boundsDidChangeNotification,
            object: cardsScrollView.contentView
        )

        reloadCards()
        DispatchQueue.main.async { [weak self] in self?.updateStickyHeaders() }
    }

    private func makeToolbarButton(title: String? = nil, image: NSImage? = nil, target: AnyObject, action: Selector, tooltip: String) -> NSButton {
        let button: HoverButton
        if let image {
            button = HoverButton(image: image, target: target, action: action)
            button.imagePosition = .imageOnly
        } else {
            button = HoverButton(title: title ?? "", target: target, action: action)
        }
        button.bezelStyle = .texturedRounded
        button.controlSize = .small
        button.isBordered = false
        button.refusesFirstResponder = true
        button.toolTip = tooltip
        return button
    }

    private func buildHeader() {
        headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)

        let openButton = makeToolbarButton(
            image: FeatherIcon.folder.image(),
            target: self, action: #selector(openMenote), tooltip: "Open .menote (⌘O)")

        let exportButton = makeToolbarButton(
            image: FeatherIcon.export.image(),
            target: self, action: #selector(saveCopy), tooltip: "Save a Copy (⌘E)")

        let boldButton = makeToolbarButton(
            title: "B", target: self, action: #selector(toggleBold), tooltip: "Bold (⌘B)")
        boldButton.font = NSFont.boldSystemFont(ofSize: 13)

        let italicButton = makeToolbarButton(
            title: "I", target: self, action: #selector(toggleItalic), tooltip: "Italic (⌘I)")
        italicButton.font = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 13), toHaveTrait: .italicFontMask)

        let numberedListButton = makeToolbarButton(
            image: FeatherIcon.numberedList.image(),
            target: self, action: #selector(toggleNumberedList), tooltip: "Toggle numbered list")

        colorStrip = NSStackView()
        colorStrip.orientation = .horizontal
        colorStrip.spacing = 4
        colorStrip.alignment = .centerY
        colorStrip.translatesAutoresizingMaskIntoConstraints = false

        let colorLabels = ["Default color", "Red", "Orange", "Yellow", "Green", "Blue", "Purple"]
        for (i, color) in colorValues.enumerated() {
            let btn = PointerCursorButton(image: Self.circleImage(color: color ?? defaultTextColor, selected: false), target: self, action: #selector(colorStripButtonClicked(_:)))
            btn.isBordered = false
            btn.tag = i
            btn.toolTip = colorLabels.indices.contains(i) ? colorLabels[i] : "Color"
            colorStrip.addArrangedSubview(btn)
        }

        let leftStack = NSStackView(views: [openButton, exportButton, boldButton, italicButton, numberedListButton, colorStrip])
        leftStack.orientation = .horizontal
        leftStack.spacing = 4
        leftStack.alignment = .centerY
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(leftStack)

        findField = NSSearchField()
        findField.translatesAutoresizingMaskIntoConstraints = false
        findField.delegate = self
        findField.font = .systemFont(ofSize: 12)
        findField.placeholderString = "Find"
        findField.maximumRecents = 0
        findField.sendsSearchStringImmediately = true
        findField.widthAnchor.constraint(equalToConstant: 160).isActive = true

        findCount = NSTextField(labelWithString: "")
        findCount.font = .systemFont(ofSize: 11)
        findCount.textColor = .tertiaryLabelColor

        let findControls = NSStackView(views: [findCount, findField])
        findControls.orientation = .horizontal
        findControls.spacing = 6
        findControls.alignment = .centerY
        findControls.isHidden = true
        self.findControls = findControls

        findIconButton = makeToolbarButton(
            image: FeatherIcon.search.image(),
            target: self, action: #selector(toggleFind), tooltip: "Find (⌘F)")

        let contextsButton = makeToolbarButton(
            image: FeatherIcon.contexts.image(),
            target: self, action: #selector(toggleContextNavigator), tooltip: "Contexts")
        self.contextsButton = contextsButton

        let pinButton = makeToolbarButton(
            image: FeatherIcon.pin.image(),
            target: self, action: #selector(togglePin), tooltip: "Pin Menote")
        pinButton.state = .off
        self.pinButton = pinButton

        let rightStack = NSStackView(views: [findControls, findIconButton, contextsButton, pinButton])
        rightStack.orientation = .horizontal
        rightStack.spacing = 6
        rightStack.alignment = .centerY
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(rightStack)

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(separator)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8),
            leftStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            rightStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: view.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    private func buildFooter() {
        footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerView)

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .tertiaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        wordCountLabel = NSTextField(labelWithString: "")
        wordCountLabel.font = .systemFont(ofSize: 11)
        wordCountLabel.textColor = .tertiaryLabelColor
        wordCountLabel.isHidden = true

        let aboutButton = PointerCursorButton(title: "About", target: self, action: #selector(showAbout))
        aboutButton.font = .systemFont(ofSize: 11, weight: .medium)
        aboutButton.bezelStyle = .inline
        aboutButton.isBordered = false
        aboutButton.contentTintColor = .controlAccentColor
        aboutButton.toolTip = "About Menote"

        let quitButton = PointerCursorButton(title: "Quit", target: self, action: #selector(quitAppFromFooter))
        quitButton.font = .systemFont(ofSize: 11, weight: .medium)
        quitButton.bezelStyle = .inline
        quitButton.isBordered = false
        quitButton.contentTintColor = .secondaryLabelColor
        quitButton.toolTip = "Quit Menote" 

        let leftStack = NSStackView(views: [statusLabel])
        leftStack.orientation = .horizontal
        leftStack.spacing = 8
        leftStack.alignment = .centerY
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(leftStack)

        let rightStack = NSStackView(views: [aboutButton, quitButton])
        rightStack.orientation = .horizontal
        rightStack.spacing = 8
        rightStack.alignment = .centerY
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(rightStack)

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(separator)

        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            separator.topAnchor.constraint(equalTo: footerView.topAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            leftStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 16),
            leftStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor, constant: 1),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8),

            rightStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -16),
            rightStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor, constant: 1),

            footerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func reorderCardViewsWithoutReload(followCardID: UUID? = nil) {
        guard cardsStack != nil else { return }
        let cards = store.cards
        let previousScrollOrigin = cardsScrollView?.contentView.bounds.origin

        for (index, card) in cards.enumerated() {
            guard let v = cardViews[card.id] else {
                // fallback: if view missing, rebuild
                reloadCards(force: true)
                return
            }
            cardsStack.addArrangedSubview(v)
            v.configure(number: index + 1, note: card)
        }

        let valid = Set(cards.map(\.id))
        for (id, v) in cardViews where !valid.contains(id) {
            cardsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
            cardViews.removeValue(forKey: id)
        }

        if let followCardID {
            // Keep the moved card in view and keep cursor/focus on it.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusCard(followCardID)
                self.scrollToCard(followCardID)
            }
        } else if let previousScrollOrigin, let clip = cardsScrollView?.contentView {
            clip.scroll(to: previousScrollOrigin)
            cardsScrollView?.reflectScrolledClipView(clip)
        }
        updateContexts()
        updateWordCount()
    }

    private func reloadCards(force: Bool = false) {
        guard cardsStack != nil else { return }
        let cards = store.cards
        let ids = cards.map(\.id)
        let existingIDs = cardsStack.arrangedSubviews.compactMap { ($0 as? CardBlockView)?.noteID }
        if !force && ids == existingIDs {
            // update labels/colors/content if needed
            for (index, card) in cards.enumerated() {
                if let view = cardViews[card.id] {
                    view.configure(number: index + 1, note: card)
                }
            }
            updateWordCount()
            updateContexts()
            return
        }

        let previousScrollOrigin = cardsScrollView?.contentView.bounds.origin

        cardViews.removeAll()
        while let view = cardsStack.arrangedSubviews.first {
            cardsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, card) in cards.enumerated() {
            let cardView = CardBlockView(noteID: card.id)
            cardView.configure(number: index + 1, note: card)
            cardView.onTextChange = { [weak self] id, text, rtf in
                guard let self, !self.isLoadingContent else { return }
                self.store.updateCardText(id: id, text: text, richText: rtf)
                self.updateWordCount()
                self.updateContexts()
            }
            cardView.onFocus = { [weak self] id, editor in
                self?.activeCardID = id
                self?.textView = editor
                self?.updateColorStripButtons()
            }
            cardView.onAddBelow = { [weak self] id in
                guard let self else { return }
                self.store.addCard(after: id, selectIt: true)
                self.reloadCards(force: true)
                self.focusCard(self.store.currentNoteID)
            }
            cardView.onColorChange = { [weak self] id, color in
                self?.store.setCardColor(id: id, color: color)
            }
            cardView.onTitleChange = { [weak self] id, title in
                self?.store.setCardTitle(id: id, title: title)
            }
            cardView.onDelete = { [weak self] id in
                self?.deleteCard(id)
            }
            cardView.onMoveUp = { [weak self] id in
                guard let self else { return }
                self.store.moveCard(id, direction: -1)
                self.reorderCardViewsWithoutReload(followCardID: id)
            }
            cardView.onMoveDown = { [weak self] id in
                guard let self else { return }
                self.store.moveCard(id, direction: 1)
                self.reorderCardViewsWithoutReload(followCardID: id)
            }
            cardView.interceptNewline = { [weak self] event, editor in
                guard let self else { return false }
                self.activeCardID = card.id
                self.textView = editor
                return self.handleNewline(event: event)
            }
            cardView.onEscapeKey = { [weak self] editor in
                guard let self else { return false }
                self.activeCardID = card.id
                self.textView = editor
                guard self.slashPopup.isShown else { return false }
                self.slashPopup.hide()
                return true
            }
            cardView.onArrowKeyEvent = { [weak self] event, editor in
                guard let self else { return false }
                self.activeCardID = card.id
                self.textView = editor
                guard self.slashPopup.isShown else { return false }
                if event.keyCode == 125 { self.slashPopup.selectNext() }
                else if event.keyCode == 126 { self.slashPopup.selectPrevious() }
                return true
            }
            cardViews[card.id] = cardView
            cardsStack.addArrangedSubview(cardView)
            cardView.widthAnchor.constraint(equalTo: cardsStack.widthAnchor, constant: -20).isActive = true
        }

        if let current = store.currentNoteID, ids.contains(current) {
            activeCardID = current
        } else if activeCardID == nil || !ids.contains(activeCardID!) {
            activeCardID = ids.first
        }
        if let activeCardID, let view = cardViews[activeCardID] {
            textView = view.textView
        } else if let first = cards.first, let view = cardViews[first.id] {
            activeCardID = first.id
            textView = view.textView
        }
        cardsStack.layoutSubtreeIfNeeded()
        if let previousScrollOrigin, let clip = cardsScrollView?.contentView {
            let docHeight = cardsScrollView?.documentView?.bounds.height ?? 0
            let maxY = max(0, docHeight - clip.bounds.height)
            let restored = NSPoint(x: previousScrollOrigin.x, y: min(previousScrollOrigin.y, maxY))
            clip.scroll(to: restored)
            cardsScrollView?.reflectScrolledClipView(clip)
        }
        updateWordCount()
        updateContexts()
    }

    private func syncCardsIfNeeded() {
        guard cardsStack != nil else { return }
        let cards = store.cards
        let ids = cards.map(\.id)
        let existingIDs = cardsStack.arrangedSubviews.compactMap { ($0 as? CardBlockView)?.noteID }
        if ids != existingIDs {
            reloadCards(force: true)
            return
        }
        // Update colors/numbers without disturbing text editing.
        for (index, card) in cards.enumerated() {
            if let view = cardViews[card.id] {
                view.headerLabelSetNumber(index + 1)
                view.applyBackground(colorName: card.cardColor)
            }
        }
        updateWordCount()
        updateContexts()
    }

    private func focusCard(_ id: UUID?) {
        guard let id, let cardView = cardViews[id] else { return }
        activeCardID = id
        textView = cardView.textView
        cardView.window?.makeFirstResponder(cardView.textView)
        DispatchQueue.main.async { [weak self] in
            guard let self, let doc = self.cardsScrollView?.documentView else { return }
            let rectInDoc = cardView.convert(cardView.bounds, to: doc)
            doc.scrollToVisible(rectInDoc)
        }
    }

    @objc private func scrollToTop() {
        guard let scroll = cardsScrollView else { return }
        let clip = scroll.contentView
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: 0))
        }
        scroll.reflectScrolledClipView(clip)
    }

    @objc private func scrollToBottom() {
        guard let scroll = cardsScrollView, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        let maxY = max(0, doc.bounds.height - clip.bounds.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: maxY))
        }
        scroll.reflectScrolledClipView(clip)
    }

    @objc private func cardsDidScroll(_ note: Notification) {
        updateStickyHeaders()
    }

    private func updateStickyHeaders() {
        guard let scroll = cardsScrollView, let doc = scroll.documentView else { return }
        // Disable sticky headers while zoomed.
        if abs(scroll.magnification - 1.0) > 0.01 {
            resetStickyHeadersToNatural()
            return
        }
        if let z = cardsScrollView as? ZoomableScrollView {
            let now = ProcessInfo.processInfo.systemUptime
            if now - z.lastMagnifyTime < 0.25 { return }
        }
        let visibleRect = scroll.contentView.documentVisibleRect
        let visibleMinY = visibleRect.minY
        let visibleMaxY = visibleRect.maxY
        for (_, cardView) in cardViews {
            let frameInDoc = cardView.convert(cardView.bounds, to: doc)
            cardView.updateStickyHeader(visibleMinY: visibleMinY, visibleMaxY: visibleMaxY, frameInDoc: frameInDoc)
        }
    }

    private func resetStickyHeadersToNatural() {
        for (_, cardView) in cardViews {
            cardView.resetStickyHeaderToNatural()
        }
    }

    @objc private func addCardAtEnd() {
        let lastID = store.cards.last?.id
        store.addCard(after: lastID, selectIt: true)
        reloadCards(force: true)
        focusCard(store.currentNoteID)
    }

    @objc private func addCardAtTop() {
        store.addCardAtTop(selectIt: true)
        reloadCards(force: true)
        focusCard(store.currentNoteID)
        if let firstID = store.cards.first?.id {
            scrollToCard(firstID)
        }
    }

    private func deleteCard(_ id: UUID) {
        let cards = store.cards
        guard cards.contains(where: { $0.id == id }) else { return }

        let isBlank = (store.note(withID: id)?.plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isBlank {
            let alert = NSAlert()
            alert.messageText = "Delete this card?"
            alert.informativeText = "This card has text. This action cannot be undone."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            let response = alert.runModal()
            if response != .alertFirstButtonReturn { return }
        }

        if cards.count <= 1 {
            let replacement = store.addCard(after: nil, selectIt: true)
            if replacement.id != id {
                store.deleteNote(id)
            }
            reloadCards(force: true)
            focusCard(store.currentNoteID)
            return
        }

        let sorted = cards
        if store.currentNoteID == id, let idx = sorted.firstIndex(where: { $0.id == id }) {
            let neighbor = idx > 0 ? sorted[idx - 1] : sorted[idx + 1]
            store.selectNote(neighbor.id)
        }

        store.deleteNote(id)
        if store.currentNoteID == nil {
            store.selectNote(store.cards.first?.id ?? id)
        }
        reloadCards(force: true)
        focusCard(store.currentNoteID)
    }

    func reloadFromStore() {
        reloadCards(force: true)
    }

    private func normalizeAttributedString(_ attr: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let manager = NSFontManager.shared
        var index = 0
        while index < attr.length {
            var effective = NSRange()
            let attributes = attr.attributes(at: index, effectiveRange: &effective)
            var next = attributes
            if let font = attributes[.font] as? NSFont {
                let traits = manager.traits(of: font)
                var normalized = NSFont.systemFont(ofSize: 16)
                if traits.contains(.boldFontMask) {
                    normalized = manager.convert(normalized, toHaveTrait: .boldFontMask)
                }
                if traits.contains(.italicFontMask) {
                    normalized = manager.convert(normalized, toHaveTrait: .italicFontMask)
                }
                next[.font] = normalized
            } else {
                next[.font] = NSFont.systemFont(ofSize: 16)
            }
            let substring = attr.attributedSubstring(from: effective).string
            result.append(NSAttributedString(string: substring, attributes: next))
            index = NSMaxRange(effective)
        }
        return result
    }

    private func currentRichTextData() -> Data? {
        guard let storage = textView.textStorage, storage.length > 0 else { return nil }
        let fullRange = NSRange(location: 0, length: storage.length)
        let documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] = [
            .documentType: NSAttributedString.DocumentType.rtf
        ]
        return try? storage.rtf(from: fullRange, documentAttributes: documentAttributes)
    }

    private func resizeEditorToContent() {
        // Cards auto-size; nothing to do.
    }

    private func updatePlaceholder() {
        textView.needsDisplay = true
    }

    private func statsText() -> String {
        let cards = store.cards
        let cardCount = cards.count
        let totalLength = cards.reduce(0) { $0 + $1.plainText.utf16.count }

        var totalWords = 0
        var totalLines = 0

        if totalLength <= 1_000_000 {
            for note in cards {
                let plain = note.plainText
                if plain.isEmpty {
                    totalLines += 1
                } else {
                    totalLines += plain.reduce(0) { $0 + ($1 == "\n" ? 1 : 0) } + 1
                }

                let trimmed = plain.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                (trimmed as NSString).enumerateSubstrings(
                    in: NSRange(location: 0, length: (trimmed as NSString).length),
                    options: [.byWords]
                ) { _, _, _, _ in
                    totalWords += 1
                }
            }
        } else {
            totalWords = -1
            for note in cards {
                let plain = note.plainText
                totalLines += plain.isEmpty ? 1 : (plain.reduce(0) { $0 + ($1 == "\n" ? 1 : 0) } + 1)
            }
        }

        let wordsText = totalWords >= 0 ? "\(totalWords) word\(totalWords == 1 ? "" : "s")" : "words: large"
        let cardsText = "\(cardCount) card\(cardCount == 1 ? "" : "s")"
        let linesText = "\(totalLines) line\(totalLines == 1 ? "" : "s")"
        return "\(wordsText) · \(cardsText) · \(linesText)"
    }

    private func updateFooter() {
        let stats = statsText()
        wordCountLabel.stringValue = stats
        switch store.saveStatus {
        case .idle:
            statusLabel.textColor = .tertiaryLabelColor
            statusLabel.stringValue = "Ready · \(stats)"
            statusLabel.toolTip = statusLabel.stringValue
        case .saving:
            statusLabel.textColor = .tertiaryLabelColor
            statusLabel.stringValue = "Saving… · \(stats)"
            statusLabel.toolTip = statusLabel.stringValue
        case .saved(let date):
            statusLabel.textColor = .tertiaryLabelColor
            statusLabel.stringValue = "Saved \(Theme.formatSavedDate(date)) · \(stats)"
            statusLabel.toolTip = statusLabel.stringValue
        case .failed(let msg):
            statusLabel.textColor = .systemRed
            statusLabel.stringValue = "⚠ \(msg) · \(stats)"
            statusLabel.toolTip = msg
        }
    }

    private func updateWordCount() {
        updateFooter()
    }

    private func startStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.updateFooter()
        }
        RunLoop.current.add(statusTimer!, forMode: .common)
    }

    @objc private func storageAvailabilityChanged() {
        updateFooter()
        if case .failed = store.saveStatus {
            store.scheduleSave()
        }
    }

    // MARK: - Context Navigator

    @objc private func toggleContextNavigator() {
        let popover = contextPopover
        if popover.isShown {
            popover.close()
            return
        }
        guard let button = contextsButton else { return }
        updateContexts()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    // MARK: - Pin / Unpin

    /// Toggles whether the Menote window stays above normal application windows.
    @objc func zoomIn() {
        guard let scroll = cardsScrollView else { return }
        scroll.setMagnification(min(scroll.maxMagnification, scroll.magnification * 1.1), centeredAt: centeredZoomPoint())
        updateZoomResetVisibility()
    }

    @objc func zoomOut() {
        guard let scroll = cardsScrollView else { return }
        scroll.setMagnification(max(scroll.minMagnification, scroll.magnification / 1.1), centeredAt: centeredZoomPoint())
        updateZoomResetVisibility()
    }

    @objc func zoomActualSize() {
        guard let scroll = cardsScrollView else { return }
        scroll.setMagnification(1.0, centeredAt: centeredZoomPoint())
        updateZoomResetVisibility()
    }

    private func centeredZoomPoint() -> NSPoint {
        guard let scroll = cardsScrollView else { return .zero }
        let centerInClip = NSPoint(x: scroll.contentView.bounds.midX, y: scroll.contentView.bounds.midY)
        return scroll.contentView.convert(centerInClip, to: nil)
    }

    private func updateZoomResetVisibility() {
        let mag = cardsScrollView?.magnification ?? 1.0
        let zoomed = mag > 1.01
        zoomResetButton?.title = "\(Int(round(mag * 100)))%"
        zoomResetButton?.isHidden = !zoomed
        updateStickyHeaders()
    }


    @objc private func togglePin() {
        isPinned.toggle()
        if isPinned {
            pin()
        } else {
            unpin()
        }
    }

    private func pin() {
        guard let window = view.window else { return }

        // Remember the original state so Unpin can fully restore it.
        if prePinWindowLevel == nil {
            prePinWindowLevel = window.level
        }
        if prePinBehavior == nil {
            prePinBehavior = hostingPopover?.behavior
        }

        // Float above normal application windows.
        window.level = .floating
        window.hidesOnDeactivate = false

        // Keep the popover open when the user switches to another app.
        if let hostingPopover {
            hostingPopover.behavior = .semitransient
        }

        updatePinButton()
    }

    private func unpin() {
        guard let window = view.window else { return }

        if let level = prePinWindowLevel {
            window.level = level
        }
        window.hidesOnDeactivate = true

        if let hostingPopover, let behavior = prePinBehavior {
            hostingPopover.behavior = behavior
        }

        updatePinButton()
    }

    private func updatePinButton() {
        guard let pinButton else { return }
        pinButton.image = FeatherIcon.pin.image()
        pinButton.toolTip = isPinned ? "Unpin Menote" : "Pin Menote"
        pinButton.contentTintColor = isPinned ? .controlAccentColor : nil
    }

    func updateContexts() {
        let cards = store.cards.enumerated().map { index, note in
            let name = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = name.isEmpty ? "Card \(index + 1)" : name
            return (id: note.id, title: "\(index + 1). \(base)")
        }
        contextNavigator.updateCards(cards)
    }

    private func scrollToCard(_ cardID: UUID) {
        guard let cardView = cardViews[cardID], let doc = cardsScrollView?.documentView else { return }
        let rectInDoc = cardView.convert(cardView.bounds, to: doc)
        doc.scrollToVisible(rectInDoc.insetBy(dx: 0, dy: -20))
        focusCard(cardID)
    }

    func selectCardFromMenu(_ id: UUID) {
        scrollToCard(id)
    }

    func cardMenuItems() -> [(id: UUID, title: String)] {
        store.cards.enumerated().map { index, note in
            let name = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = name.isEmpty ? "Card \(index + 1)" : name
            return (id: note.id, title: "\(index + 1). \(base)")
        }
    }

    func newNote() {
        let lastID = store.cards.last?.id
        store.addCard(after: lastID, selectIt: true)
        reloadCards(force: true)
        focusCard(store.currentNoteID)
    }

    func applyFocus(_ focus: Focus) {
        view.window?.makeKeyAndOrderFront(nil)
        switch focus {
        case .editor:
            view.window?.makeFirstResponder(textView)
        }
    }

    func flushBeforeCollapse() {
        store.flushSync()
    }

    // MARK: - Slash Commands

    private func currentLineRange() -> NSRange {
        let ns = textView.string as NSString
        let cursor = textView.selectedRange().location
        let lineStart = ns.lineRange(for: NSRange(location: cursor, length: 0)).location
        let lineEnd: Int
        if cursor < ns.length {
            lineEnd = ns.lineRange(for: NSRange(location: cursor, length: 0)).upperBound
        } else {
            lineEnd = ns.length
        }
        return NSRange(location: lineStart, length: lineEnd - lineStart)
    }

    private func currentLineText() -> String {
        let ns = textView.string as NSString
        let range = currentLineRange()
        return ns.substring(with: range).trimmingCharacters(in: .newlines)
    }

    private func handleNewline(event: NSEvent) -> Bool {
        if slashPopup.isShown {
            slashPopup.executeSelected()
            return true
        }

        let line = currentLineText()

        if let cmd = slashCommand(in: line) {
            executeSlashCommand(cmd)
            return true
        }

        let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let lineWithoutIndent = String(line.dropFirst(indent.count))
        if let nextPrefix = listNextPrefix(for: lineWithoutIndent) {
            let parts = lineWithoutIndent.split(separator: " ", maxSplits: 1)
            if parts.count == 1 {
                // Empty list item: exit list marker but keep behavior predictable.
                // For indented lists, remove marker and keep indent.
                if !indent.isEmpty {
                    let lineRange = currentLineRange()
                    let lineStr = (textView.string as NSString).substring(with: lineRange)
                    let hasTrailingNewline = lineStr.hasSuffix("\n")
                    let replacement = hasTrailingNewline ? indent + "\n" : indent
                    textView.insertText(replacement, replacementRange: lineRange)
                    notifyTextChange()
                    return true
                }
                return false
            }
            if event.modifierFlags.contains(.shift) {
                return false
            }
            continueList(with: indent + nextPrefix)
            return true
        }

        // Preserve indentation; break out when pressing Enter on an empty indented line.
        if !indent.isEmpty {
            let contentAfterIndent = String(line.dropFirst(indent.count))
            let isEmptyIndentedLine = contentAfterIndent.trimmingCharacters(in: .newlines).isEmpty
            if isEmptyIndentedLine {
                // Second enter on indented empty line: remove indentation.
                let lineRange = currentLineRange()
                let lineStr = (textView.string as NSString).substring(with: lineRange)
                let hasTrailingNewline = lineStr.hasSuffix("\n")
                let replacement = hasTrailingNewline ? "\n" : ""
                textView.insertText(replacement, replacementRange: lineRange)
                notifyTextChange()
                return true
            }
            // Continue same indentation on next line.
            if !event.modifierFlags.contains(.shift) {
                textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
                notifyTextChange()
                return true
            }
        }

        return false
    }

    private func listNextPrefix(for line: String) -> String? {
        let parts = line.split(separator: " ", maxSplits: 1)
        guard let firstPart = parts.first else { return nil }
        let prefix = String(firstPart)

        if prefix.hasSuffix("."), let num = Int(prefix.dropLast()) {
            return "\(num + 1). "
        }

        if prefix.count == 2, prefix.hasSuffix("."),
           let letter = prefix.first, letter.isLetter, letter.isLowercase {
            let next: Character = letter == "z" ? "a" : Character(UnicodeScalar(letter.unicodeScalars.first!.value + 1)!)
            return "\(next). "
        }

        if prefix.count == 2, prefix.hasSuffix("."),
           let letter = prefix.first, letter.isLetter, letter.isUppercase {
            let next: Character = letter == "Z" ? "A" : Character(UnicodeScalar(letter.unicodeScalars.first!.value + 1)!)
            return "\(next). "
        }

        if prefix == "-" { return "- " }
        if prefix == "*" { return "* " }

        return nil
    }

    private func slashCommand(in line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let known = ["/line", "/list", "/number"]
        if known.contains(trimmed) { return trimmed }
        return nil
    }

    private func executeSlashCommand(_ command: String) {
        let lineRange = currentLineRange()
        let lineStr = (textView.string as NSString).substring(with: lineRange)
        let hasTrailingNewline = lineStr.hasSuffix("\n")
        textView.undoManager?.beginUndoGrouping()

        switch command {
        case "/line":
            let separator = String(repeating: "=", count: 30)
            let replacement = hasTrailingNewline ? separator + "\n" : separator
            textView.replaceCharacters(in: lineRange, with: replacement)

        case "/list":
            let bullet = "- "
            let replacement = hasTrailingNewline ? bullet + "\n" : bullet
            textView.replaceCharacters(in: lineRange, with: replacement)
            let cursor = lineRange.location + (bullet as NSString).length
            textView.setSelectedRange(NSRange(location: cursor, length: 0))

        case "/number":
            let numbered = "1. "
            let replacement = hasTrailingNewline ? numbered + "\n" : numbered
            textView.replaceCharacters(in: lineRange, with: replacement)
            let cursor = lineRange.location + (numbered as NSString).length
            textView.setSelectedRange(NSRange(location: cursor, length: 0))

        default:
            break
        }

        textView.undoManager?.endUndoGrouping()
        slashPopup.hide()
        resizeEditorToContent()
        lineNumberView?.needsDisplay = true
        notifyTextChange()
    }

    private func continueList(with nextPrefix: String) {
        let cursor = textView.selectedRange().location
        let insertText = "\n" + nextPrefix

        textView.undoManager?.beginUndoGrouping()
        textView.replaceCharacters(in: NSRange(location: cursor, length: 0), with: insertText)
        textView.undoManager?.endUndoGrouping()

        let newCursor = cursor + (insertText as NSString).length
        textView.setSelectedRange(NSRange(location: newCursor, length: 0))
        resizeEditorToContent()
        lineNumberView?.needsDisplay = true
        notifyTextChange()
    }

    private func notifyTextChange() {
        guard !isLoadingContent else { return }
        let str = textView.string
        let rtf = str.utf16.count <= 200_000 ? currentRichTextData() : nil
        if let activeCardID {
            store.updateCardText(id: activeCardID, text: str, richText: rtf)
        } else {
            store.updateCurrentText(str, richText: rtf)
        }
        if let activeCardID, let cardView = cardViews[activeCardID] {
            cardView.refreshLineNumbers()
            cardView.updateWordCount()
        }
    }

    func showSlashAutocomplete() {
        let ns = textView.string as NSString
        let cursor = textView.selectedRange().location
        let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        let lineText = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
        let relativeCursor = cursor - lineRange.location
        let typedSoFar = String(lineText.prefix(relativeCursor))

        guard typedSoFar.hasPrefix("/") else { slashPopup.hide(); return }

        guard let lm = textView.layoutManager, let tc = textView.textContainer,
              let clipView = textView.enclosingScrollView?.contentView else { return }

        let glyphRange = lm.glyphRange(forCharacterRange: NSRange(location: cursor, length: 0), actualCharacterRange: nil)
        let glyphRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
        let inset = textView.textContainerInset

        let popupRect = NSRect(
            x: glyphRect.origin.x + inset.width,
            y: glyphRect.origin.y + inset.height,
            width: max(glyphRect.width, 40),
            height: glyphRect.height
        )
        let clipRect = textView.convert(popupRect, to: clipView)

        slashPopup.show(for: typedSoFar, at: clipRect, in: clipView) { [weak self] command in
            self?.executeSlashCommand(command)
        }
    }

    // MARK: - Text Color

    @objc private func colorStripButtonClicked(_ sender: NSButton) {
        let color = sender.tag == 0 ? nil : colorValues[sender.tag]
        applyColor(color)
    }

    private func applyColor(_ color: NSColor?) {
        guard let editor = activeEditor() else { return }
        let resolvedColor = color ?? defaultTextColor
        let selectedRange = editor.selectedRange()

        if selectedRange.length > 0 {
            if let attrStr = editor.textStorage?.attributedSubstring(from: selectedRange).mutableCopy() as? NSMutableAttributedString {
                attrStr.addAttribute(.foregroundColor, value: resolvedColor, range: NSRange(location: 0, length: attrStr.length))
                editor.insertText(attrStr, replacementRange: selectedRange)
                editor.setSelectedRange(selectedRange) // Restore the selection
            }
        } else {
            editor.typingAttributes[.foregroundColor] = resolvedColor
        }

        textView = editor
        updateColorStripButtons()
        applyFocus(.editor)
    }

    private func updateColorStripButtons() {
        let editor = activeEditor()
        let currentColor = editor?.typingAttributes[.foregroundColor] as? NSColor
        for (i, btn) in colorStrip.arrangedSubviews.enumerated() {
            guard let btn = btn as? NSButton else { continue }
            let isSelected = (i == 0 && currentColor == nil) || (i > 0 && currentColor == colorValues[i])
            btn.image = Self.circleImage(color: colorValues[i] ?? defaultTextColor, selected: isSelected)
        }
    }

    private static func circleImage(color: NSColor, selected: Bool) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            color.setFill()
            circle.fill()
            if selected {
                NSColor.white.setStroke()
                circle.lineWidth = 2
                circle.stroke()
            }
            return true
        }
        return image
    }

    // MARK: - Save a Copy

    @objc func saveCopy() {
        let text = textView.string
        guard !text.isEmpty else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "menote", conformingTo: .data) ?? .data]
        panel.nameFieldStringValue = "note.menote"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = "Save a copy of your note as a .menote file."

        panel.begin { [weak self] result in
            guard result == .OK, var url = panel.url else { return }

            let ext = url.pathExtension.lowercased()
            if ext != "menote" {
                url = url.deletingPathExtension().appendingPathExtension("menote")
            }

            do {
                try self?.store.saveCopyTo(url)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Save Failed"
                alert.informativeText = "Could not save copy: \(error.localizedDescription)"
                alert.alertStyle = .critical
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }

    @objc func openMenote() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "menote", conformingTo: .data) ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.isExtensionHidden = false
        panel.message = "Select a .menote file to open."

        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.openFile(url)
        }
    }

    private func openFile(_ url: URL) {
        guard url.pathExtension.lowercased() == "menote" else {
            let alert = NSAlert()
            alert.messageText = "Unsupported File"
            alert.informativeText = "Only .menote files can be opened."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }

        guard textView.string.isEmpty || store.currentNoteID == nil else {
            let alert = NSAlert()
            alert.messageText = "Open this file?"
            alert.informativeText = "Your current note will be replaced."
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            alert.alertStyle = .warning

            if alert.runModal() == .alertFirstButtonReturn {
                loadMenoteFile(from: url)
            }
            return
        }
        loadMenoteFile(from: url)
    }

    private func loadMenoteFile(from url: URL) {
        do {
            try store.openFile(url)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could Not Open File"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .critical
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    private func showImportError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Import Error"
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func lineNumberRedraw(_ notification: Notification?) {
        lineNumberView?.needsDisplay = true
    }

    @objc private func scrollViewDidScroll(_ notification: Notification) {
        lineNumberView?.needsDisplay = true
    }
}

extension ScratchpadViewController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        resizeEditorToContent()
        updateWordCount()
        scheduleLinkDetection()
        guard !isLoadingContent else { return }
        let rtf = currentRichTextData()
        store.updateCurrentText(textView.string, richText: rtf)
        lineNumberRedraw(nil)
        refreshMatches()
        updateContexts()

        let ns = textView.string as NSString
        let cursor = textView.selectedRange().location
        let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        let lineText = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)

        if lineText.hasPrefix("/") && !lineText.contains(" ") {
            showSlashAutocomplete()
        } else {
            slashPopup.hide()
        }
    }

    private func activeEditor() -> EditorTextView? {
        if let tv = textView, tv.window != nil { return tv }
        if let id = activeCardID, let v = cardViews[id] { return v.textView }
        if let current = store.currentNoteID, let v = cardViews[current] { return v.textView }
        return cardViews.values.first?.textView
    }

    @objc func toggleBold() {
        guard let editor = activeEditor() else { return }
        editor.toggleTrait(.boldFontMask)
        applyFocus(.editor)
    }

    @objc func toggleItalic() {
        guard let editor = activeEditor() else { return }
        editor.toggleTrait(.italicFontMask)
        applyFocus(.editor)
    }

    @objc private func toggleNumberedList() {
        guard let editor = activeEditor() else { return }
        let ns = editor.string as NSString
        let selected = editor.selectedRange()
        let lineRange = ns.lineRange(for: selected)
        guard lineRange.location != NSNotFound else { return }
        let block = ns.substring(with: lineRange)
        var lines = block.components(separatedBy: "\n")
        var trailingNewline = false
        if lines.count > 1 && lines.last == "" {
            trailingNewline = true
            lines.removeLast()
        }

        let numberedPattern = try? NSRegularExpression(pattern: "^(\\s*)(\\d+)\\.\\s+")
        let bulletPattern = try? NSRegularExpression(pattern: "^(\\s*)[-*]\\s+")
        let nonEmptyIndexes = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard let numberedPattern else { return }

        if nonEmptyIndexes.isEmpty {
            // Preserve indentation on empty/current line
            let currentLine = ns.substring(with: ns.lineRange(for: selected))
            let indent = String(currentLine.prefix(while: { $0 == " " || $0 == "\t" }))
            let insertion = indent.isEmpty ? "1. " : (currentLine.trimmingCharacters(in: .newlines).isEmpty ? "1. " : "1. ")
            // If cursor is on an indented empty line, keep indent and insert number after it
            if currentLine.trimmingCharacters(in: .newlines).isEmpty && !indent.isEmpty {
                editor.insertText("1. ", replacementRange: selected)
                editor.setSelectedRange(NSRange(location: selected.location + 3, length: 0))
            } else {
                editor.insertText(insertion, replacementRange: NSRange(location: selected.location, length: 0))
                editor.setSelectedRange(NSRange(location: selected.location + (insertion as NSString).length, length: 0))
            }
            notifyTextChange()
            return
        }

        let allNumbered = nonEmptyIndexes.allSatisfy { idx in
            let line = lines[idx]
            let range = NSRange(location: 0, length: (line as NSString).length)
            return numberedPattern.firstMatch(in: line, range: range) != nil
        }

        if allNumbered {
            for idx in nonEmptyIndexes {
                let line = lines[idx]
                let range = NSRange(location: 0, length: (line as NSString).length)
                if let m = numberedPattern.firstMatch(in: line, range: range) {
                    let indentRange = m.range(at: 1)
                    let indent = (line as NSString).substring(with: indentRange)
                    let contentStart = m.range.location + m.range.length
                    let content = (line as NSString).substring(from: contentStart)
                    lines[idx] = indent + content
                }
            }
        } else {
            var n = 1
            for idx in nonEmptyIndexes {
                let line = lines[idx]
                let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                var content = String(line.dropFirst(indent.count))
                let contentRange = NSRange(location: 0, length: (content as NSString).length)
                if let m = try? NSRegularExpression(pattern: "^\\d+\\.\\s+").firstMatch(in: content, range: contentRange) {
                    content = (content as NSString).replacingCharacters(in: m.range, with: "")
                } else if let m = try? NSRegularExpression(pattern: "^[-*]\\s+").firstMatch(in: content, range: contentRange) {
                    content = (content as NSString).replacingCharacters(in: m.range, with: "")
                }
                lines[idx] = "\(indent)\(n). \(content)"
                n += 1
            }
        }

        var replacement = lines.joined(separator: "\n")
        if trailingNewline { replacement += "\n" }
        editor.insertText(replacement, replacementRange: lineRange)
        editor.setSelectedRange(NSRange(location: lineRange.location, length: (replacement as NSString).length))
        notifyTextChange()
        applyFocus(.editor)
    }

    @objc private func showAbout() {
        AboutWindowController.shared.showAbout()
    }

    @objc private func quitAppFromFooter() {
        actions.quitApp()
    }

    // MARK: - Link detection

    private func scheduleLinkDetection() {
        linkDetectionWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.textView.checkTextInDocument(nil)
        }
        linkDetectionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL {
            NSWorkspace.shared.open(url)
            return true
        }
        if let str = link as? String, let url = URL(string: str) {
            NSWorkspace.shared.open(url)
            return true
        }
        return false
    }
}

extension ScratchpadViewController: NSSearchFieldDelegate {
    // MARK: - Find (menu / shortcuts)

    @objc func findOpen(_ sender: Any?) {
        isFindOpen = true
        findControls.isHidden = false
        setFindIcon(close: true)
        view.window?.makeFirstResponder(findField)
        runSearch()
    }

    @objc private func toggleFind(_ sender: Any?) {
        if isFindOpen {
            closeFind()
        } else {
            findOpen(sender)
        }
    }

    private func setFindIcon(close: Bool) {
        let label = close ? "Close Find (Esc)" : "Find (⌘F)"
        findIconButton.image = close ? FeatherIcon.close.image() : FeatherIcon.search.image()
        findIconButton.toolTip = label
    }

    @objc func findNext(_ sender: Any?) {
        if !isFindOpen { findOpen(sender); return }
        goToNextMatch()
    }

    @objc func findPrevious(_ sender: Any?) {
        if !isFindOpen { findOpen(sender); return }
        goToPreviousMatch()
    }

    // MARK: - Find bar behavior

    private func runSearch() {
        guard isFindOpen else { return }
        let query = findField.stringValue
        if query.isEmpty {
            matchRanges.removeAll()
            currentMatchIndex = 0
            updateCountLabel()
            clearHighlights()
            return
        }
        let editor = activeEditor() ?? textView
        guard let editor else { return }
        textView = editor
        matchRanges = findRanges(query: query, in: editor.string)
        currentMatchIndex = 0
        if let _ = matchRanges.first {
            selectCurrentMatch()
        } else {
            updateCountLabel()
            clearHighlights()
        }
    }

    private func refreshMatches() {
        guard isFindOpen else { return }
        let query = findField.stringValue
        guard !query.isEmpty else { return }
        matchRanges = findRanges(query: query, in: textView.string)
        if matchRanges.isEmpty {
            currentMatchIndex = 0
        } else {
            currentMatchIndex = min(currentMatchIndex, matchRanges.count - 1)
        }
        applyHighlights()
        updateCountLabel()
    }

    private func goToNextMatch() {
        guard !matchRanges.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + 1) % matchRanges.count
        selectCurrentMatch()
    }

    private func goToPreviousMatch() {
        guard !matchRanges.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex - 1 + matchRanges.count) % matchRanges.count
        selectCurrentMatch()
    }

    private func selectCurrentMatch() {
        guard matchRanges.indices.contains(currentMatchIndex) else { return }
        applyHighlights()
        selectRange(matchRanges[currentMatchIndex])
        updateCountLabel()
    }

    private func applyHighlights() {
        guard let lm = textView.layoutManager, let storage = textView.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        for (i, range) in matchRanges.enumerated() {
            let color = (i == currentMatchIndex) ? findCurrentColor : findHighlightColor
            lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
        }
    }

    private func clearHighlights() {
        guard let lm = textView.layoutManager, let storage = textView.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
    }

    private func selectRange(_ range: NSRange) {
        // Native selection highlight; does NOT create an undo op and does NOT save.
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    @objc private func closeFind() {
        isFindOpen = false
        findControls.isHidden = true
        setFindIcon(close: false)
        matchRanges.removeAll()
        currentMatchIndex = 0
        clearHighlights()
        view.window?.makeFirstResponder(textView)
    }

    private func updateCountLabel() {
        let query = findField.stringValue
        if query.isEmpty {
            findCount.stringValue = ""
        } else if matchRanges.isEmpty {
            findCount.stringValue = "No matches"
        } else {
            findCount.stringValue = "\(currentMatchIndex + 1) of \(matchRanges.count)"
        }
    }

    private func findRanges(query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        var ranges: [NSRange] = []
        let ns = text as NSString
        var searchRange = NSRange(location: 0, length: ns.length)
        while searchRange.location < ns.length {
            let found = ns.range(of: query, options: .caseInsensitive, range: searchRange)
            if found.location == NSNotFound { break }
            ranges.append(found)
            let next = NSMaxRange(found)
            if next >= ns.length { break }
            searchRange = NSRange(location: next, length: ns.length - next)
        }
        return ranges
    }

    // Live search as the user types.
    func controlTextDidChange(_ obj: Notification) {
        runSearch()
    }

    // Enter -> next match, Shift+Enter -> previous match, Escape -> close.
    func control(_ control: NSControl, textView fieldEditor: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            if shift {
                goToPreviousMatch()
            } else {
                goToNextMatch()
            }
            return true
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closeFind()
            return true
        }
        return false
    }
}
