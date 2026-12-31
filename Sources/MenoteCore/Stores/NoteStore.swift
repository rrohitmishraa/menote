import Foundation

public enum SaveStatus: Equatable {
    case idle
    case saving
    case saved(Date)
    case failed(String)
}

public final class NoteStore {
    private let queue = DispatchQueue(label: "app.notchpad.store", qos: .userInitiated)
    private let persistence: JSONPersistence
    private let storageManager: StorageManager
    private let markdownPersistence: MarkdownPersistence?
    private let fileLocationManager: FileLocationManager?

    public private(set) var notes: [Note] = []
    public private(set) var currentNoteID: UUID?
    public private(set) var loadHadError: Bool = false
    public private(set) var saveStatus: SaveStatus = .idle

    /// Draft text used when no note has been materialized yet (instant capture).
    public var draftText: String = ""

    public var notesChanged: (() -> Void)?
    public var statusChanged: (() -> Void)?
    public var currentNoteChanged: (() -> Void)?

    private var pendingAutosave: DispatchWorkItem?

    public init(
        persistence: JSONPersistence,
        storageManager: StorageManager,
        markdownPersistence: MarkdownPersistence? = nil,
        fileLocationManager: FileLocationManager? = nil
    ) {
        self.persistence = persistence
        self.storageManager = storageManager
        self.markdownPersistence = markdownPersistence
        self.fileLocationManager = fileLocationManager
    }
    
    public var isStorageAvailable: Bool {
        storageManager.checkAvailability() == .available
    }

    public var activeFileURL: URL? {
        try? fileLocationManager?.getSavedFileLocation()
    }

    // MARK: - Loading

    public func loadFromDisk() {
        var loadedNotes: [Note] = []
        var hadError = false
        queue.sync {
            do {
                let result = try persistence.loadNotes()
                loadedNotes = result.notes
                hadError = result.hadError
            } catch {
                hadError = true
            }
        }

        let menoteURL = (try? fileLocationManager?.getSavedFileLocation()) ?? nil
        let menoteCards: [Note] = {
            guard let markdownPersistence, let menoteURL else { return [] }
            return (try? markdownPersistence.loadCards(from: menoteURL)) ?? []
        }()
        let menoteIsEnvelope: Bool = {
            guard let menoteURL,
                  let data = try? Data(contentsOf: menoteURL),
                  let text = String(data: data, encoding: .utf8) else { return false }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
        }()

        let chosen: [Note]
        if menoteIsEnvelope, !menoteCards.isEmpty {
            chosen = menoteCards
        } else if !loadedNotes.isEmpty {
            chosen = loadedNotes
        } else if !menoteCards.isEmpty {
            chosen = menoteCards
        } else if menoteIsEnvelope {
            chosen = []
        } else {
            // markdown configured but unreadable/empty handled below
            chosen = []
        }

        if !chosen.isEmpty {
            loadHadError = hadError && !menoteIsEnvelope && loadedNotes.isEmpty
            notes = sortForDisplay(chosen)
            if currentNoteID == nil || !notes.contains(where: { $0.id == currentNoteID }) {
                currentNoteID = notes.first(where: { !$0.isArchived })?.id ?? notes.first?.id
            }
            draftText = ""
            saveStatus = loadHadError ? .failed("Could not read notes.json — data NOT overwritten.") : .idle
            // Migrate to envelope .menote format / keep stores in sync.
            scheduleSave()
            notesChanged?()
            currentNoteChanged?()
            statusChanged?()
            return
        }

        // If a markdown file exists but couldn't be parsed as cards and wasn't an envelope, try legacy path.
        if let markdownPersistence, let menoteURL, !menoteIsEnvelope {
            loadFromMarkdown(markdownPersistence, fileURL: menoteURL)
            return
        }

        loadHadError = hadError && loadedNotes.isEmpty
        let colors = ["yellow", "green", "blue", "pink", "purple"]
        notes = [Note(cardColor: colors.randomElement())]
        currentNoteID = notes.first?.id
        draftText = ""
        saveStatus = loadHadError ? .failed("Could not read notes.json — data NOT overwritten.") : .idle
        notesChanged?()
        currentNoteChanged?()
        statusChanged?()
    }

    private func loadFromMarkdown(_ markdownPersistence: MarkdownPersistence, fileURL: URL) {
        do {
            let note = try markdownPersistence.loadNote(from: fileURL)
            if let note {
                notes = [note]
                currentNoteID = note.id
            } else {
                let colors = ["yellow", "green", "blue", "pink", "purple"]
                let fresh = Note(cardColor: colors.randomElement())
                notes = [fresh]
                currentNoteID = fresh.id
            }
            draftText = ""
            loadHadError = false
            saveStatus = .idle
            scheduleSave()
        } catch {
            // Never replace an unreadable document with an empty one.
            loadHadError = true
            saveStatus = .failed("Could not read Menote.md — data NOT overwritten.")
        }
        notesChanged?()
        currentNoteChanged?()
        statusChanged?()
    }

    public func reloadAfterStorageChange() {
        pendingAutosave?.cancel()
        pendingAutosave = nil
        flushSync()
        loadFromDisk()
    }

    // MARK: - Open File

    public enum OpenFileError: LocalizedError {
        case invalidExtension
        case fileLocationUnavailable
        case loadFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidExtension:
                return "Only .menote files can be opened."
            case .fileLocationUnavailable:
                return "Could not save file location."
            case .loadFailed(let reason):
                return "Failed to load file: \(reason)"
            }
        }
    }

    @discardableResult
    public func openFile(_ url: URL) throws -> Note {
        guard url.pathExtension.lowercased() == "menote" else {
            throw OpenFileError.invalidExtension
        }

        guard let fileLocationManager else {
            throw OpenFileError.fileLocationUnavailable
        }

        guard let markdownPersistence else {
            throw OpenFileError.loadFailed("Persistence layer unavailable.")
        }

        Logger.shared.log("[DEBUG] NoteStore.openFile: saving location for \(url.path)")
        do {
            try fileLocationManager.saveFileLocation(url)
        } catch {
            throw OpenFileError.fileLocationUnavailable
        }

        Logger.shared.log("[DEBUG] NoteStore.openFile: saved active file URL = \(activeFileURL?.path ?? "nil")")

        let openedNote: Note
        do {
            let loaded = try markdownPersistence.loadCards(from: url)
            if loaded.isEmpty {
                let fresh = Note(cardColor: ["yellow","green","blue","pink","purple"].randomElement())
                notes = [fresh]
                currentNoteID = fresh.id
                openedNote = fresh
            } else {
                notes = sortForDisplay(loaded)
                currentNoteID = notes.first(where: { !$0.isArchived })?.id ?? notes.first?.id
                openedNote = notes.first(where: { $0.id == currentNoteID }) ?? notes[0]
            }
            draftText = ""
            loadHadError = false
            saveStatus = .idle
            scheduleSave()
        } catch {
            loadHadError = true
            saveStatus = .failed("Could not read file: \(error.localizedDescription)")
            notesChanged?()
            currentNoteChanged?()
            statusChanged?()
            throw OpenFileError.loadFailed(error.localizedDescription)
        }

        notesChanged?()
        currentNoteChanged?()
        statusChanged?()
        return openedNote
    }

    // MARK: - Ordering / queries

    private func sortForDisplay(_ input: [Note]) -> [Note] {
        input.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }

    public var activeNotes: [Note] {
        notes.filter { !$0.isArchived }
    }

    public var cards: [Note] {
        notes.filter { !$0.isArchived }.sorted { a, b in
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }

    @discardableResult
    public func addCard(after id: UUID? = nil, selectIt: Bool = true) -> Note {
        let ordered = cards
        let createdAt: Date
        if let id, let idx = ordered.firstIndex(where: { $0.id == id }) {
            let lower = ordered[idx].createdAt
            if idx + 1 < ordered.count {
                let upper = ordered[idx + 1].createdAt
                let interval = upper.timeIntervalSince(lower)
                if interval > 0.002 {
                    createdAt = lower.addingTimeInterval(interval / 2)
                } else {
                    createdAt = lower.addingTimeInterval(0.001)
                }
            } else {
                createdAt = lower.addingTimeInterval(1)
            }
        } else {
            createdAt = (ordered.last?.createdAt.addingTimeInterval(1)) ?? Date()
        }

        let colors = ["yellow", "green", "blue", "pink", "purple"]
        let randomColor = colors.randomElement()
        let note = Note(cardColor: randomColor, createdAt: createdAt, modifiedAt: createdAt)
        notes.append(note)
        notes = sortForDisplay(notes)
        if selectIt {
            currentNoteID = note.id
            draftText = ""
        }
        scheduleSave()
        notesChanged?()
        if selectIt { currentNoteChanged?() }
        return note
    }

    @discardableResult
    public func addCardAtTop(selectIt: Bool = true) -> Note {
        let ordered = cards
        let createdAt: Date
        if let first = ordered.first {
            createdAt = first.createdAt.addingTimeInterval(-1)
        } else {
            createdAt = Date()
        }
        let colors = ["yellow", "green", "blue", "pink", "purple"]
        let randomColor = colors.randomElement()
        let note = Note(cardColor: randomColor, createdAt: createdAt, modifiedAt: createdAt)
        notes.append(note)
        notes = sortForDisplay(notes)
        if selectIt {
            currentNoteID = note.id
            draftText = ""
        }
        scheduleSave()
        notesChanged?()
        if selectIt { currentNoteChanged?() }
        return note
    }

    public func moveCard(_ id: UUID, direction: Int) {
        // direction: -1 = up, +1 = down
        let ordered = cards
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard target >= 0, target < ordered.count else { return }
        var a = ordered[idx]
        var b = ordered[target]

        // Swap createdAt to preserve ordering model.
        let tmp = a.createdAt
        a.createdAt = b.createdAt
        b.createdAt = tmp

        // If timestamps collide (rare), nudge.
        if a.createdAt == b.createdAt {
            if direction < 0 {
                a.createdAt = b.createdAt.addingTimeInterval(-0.001)
            } else {
                a.createdAt = b.createdAt.addingTimeInterval(0.001)
            }
        }

        if let ai = notes.firstIndex(where: { $0.id == a.id }) { notes[ai] = a }
        if let bi = notes.firstIndex(where: { $0.id == b.id }) { notes[bi] = b }

        // Ensure uniqueness/stability across full list
        var seen = Set<TimeInterval>()
        var adjusted = false
        let sorted = cards
        for n in sorted {
            var t = n.createdAt.timeIntervalSinceReferenceDate
            while seen.contains(t) {
                t += 0.001
                adjusted = true
            }
            seen.insert(t)
            if adjusted, let ni = notes.firstIndex(where: { $0.id == n.id }) {
                notes[ni].createdAt = Date(timeIntervalSinceReferenceDate: t)
            }
            adjusted = false
        }

        notes = sortForDisplay(notes)
        scheduleSave()
        notesChanged?()
    }

    public func updateCardText(id: UUID, text: String, richText: Data? = nil) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].plainText = text
        notes[index].richText = richText
        notes[index].modifiedAt = Date()
        // Do not resort by modifiedAt; cards are ordered by createdAt.
        scheduleSave()
        notesChanged?()
    }

    public func setCardColor(id: UUID, color: String?) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].cardColor = color
        notes[index].modifiedAt = Date()
        scheduleSave()
        notesChanged?()
    }

    public func setCardTitle(id: UUID, title: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(25)).uppercased()
        if notes[index].title == trimmed { return }
        notes[index].title = trimmed
        notes[index].modifiedAt = Date()
        scheduleSave()
        notesChanged?()
    }

    public var archivedNotes: [Note] {
        notes.filter(\.isArchived)
    }

    public func search(_ query: String, includeArchived: Bool = false) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = includeArchived ? notes : activeNotes
        guard !trimmed.isEmpty else { return pool }
        let needle = trimmed.lowercased()
        return pool.filter { $0.searchText.contains(needle) }
    }

    public func note(withID id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    public var currentNote: Note? {
        guard let id = currentNoteID else { return nil }
        return note(withID: id)
    }

    public func selectNote(_ id: UUID) {
        currentNoteID = id
        draftText = ""
        currentNoteChanged?()
        notesChanged?()
    }

    // MARK: - Capture & editing

    @discardableResult
    public func beginDraft() -> UUID? {
        currentNoteID = nil
        draftText = ""
        currentNoteChanged?()
        notesChanged?()
        return nil
    }

    @discardableResult
    public func createNote(text: String = "", richText: Data? = nil, selectIt: Bool = true) -> Note {
        var note = Note(blocks: text.isEmpty ? [] : [.text(text)])
        note.richText = richText
        if !text.isEmpty {
            note.title = deriveTitle(from: text)
        }
        notes.insert(note, at: 0)
        notes = sortForDisplay(notes)
        if selectIt {
            currentNoteID = note.id
            draftText = ""
        }
        scheduleSave()
        notesChanged?()
        if selectIt { currentNoteChanged?() }
        return note
    }

    private func deriveTitle(from text: String) -> String {
        let firstLine = text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard firstLine.count > 60 else { return firstLine }
        return String(firstLine.prefix(60)) + "…"
    }

    public func updateText(for id: UUID?, text: String) {
        if let id, note(withID: id) != nil {
            updateNote(id) { $0.plainText = text }
        } else {
            draftText = text
            if !text.isEmpty {
                createNote(text: text)
            }
        }
    }

    public func updateNote(_ id: UUID, _ mutate: (inout Note) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        mutate(&notes[index])
        notes[index].modifiedAt = Date()
        notes = sortForDisplay(notes)
        scheduleSave()
        notesChanged?()
    }

    public func updateCurrentText(_ text: String, richText: Data? = nil) {
        if let id = currentNoteID, note(withID: id) != nil {
            updateNote(id) { note in
                note.plainText = text
                note.richText = richText
            }
        } else {
            draftText = text
            if !text.isEmpty {
                createNote(text: text, richText: richText)
            }
        }
    }

    public func setTitle(_ title: String, for id: UUID) {
        updateNote(id) { $0.title = title }
    }

    public func togglePin(_ id: UUID) {
        updateNote(id) { $0.isPinned.toggle() }
    }

    public func toggleArchive(_ id: UUID) {
        updateNote(id) { $0.isArchived.toggle() }
    }

    public func deleteNote(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes.remove(at: index)
        if currentNoteID == id {
            currentNoteID = nil
            draftText = ""
            currentNoteChanged?()
        }
        scheduleSave()
        notesChanged?()
    }

    // MARK: - Save a Copy

    public func saveCopyTo(_ url: URL) throws {
        guard let markdownPersistence else {
            throw CopyError.persistenceUnavailable
        }
        try markdownPersistence.saveCards(notes, to: url)
    }

    public enum CopyError: LocalizedError {
        case persistenceUnavailable

        public var errorDescription: String? {
            switch self {
            case .persistenceUnavailable:
                return "Menote persistence layer is not available."
            }
        }
    }

    // MARK: - Autosave

    public func scheduleSave() {
        pendingAutosave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushSync() }
        pendingAutosave = work
        let totalChars = notes.reduce(0) { $0 + $1.plainText.utf16.count }
        let delay: TimeInterval
        if totalChars > 1_000_000 {
            delay = 8.0
        } else if totalChars > 200_000 {
            delay = 3.0
        } else {
            delay = 0.4
        }
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func flushSync() {
        pendingAutosave?.cancel()
        pendingAutosave = nil

        guard !loadHadError else { return }

        let availability = storageManager.checkAvailability()
        setStatus(.saving)

        var jsonError: Error?
        switch availability {
        case .available:
            do {
                try persistence.saveNotes(notes)
            } catch {
                jsonError = error
            }
        case .unavailable(let reason):
            jsonError = NSError(domain: "MenoteStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
        }

        var markdownError: Error?
        if let markdownPersistence,
           let fileURL = (try? fileLocationManager?.getSavedFileLocation()) ?? nil {
            do {
                try markdownPersistence.saveCards(notes, to: fileURL)
            } catch {
                markdownError = error
            }
        }

        if let jsonError {
            setStatus(.failed(jsonError.localizedDescription))
        } else if let markdownError {
            setStatus(.failed(markdownError.localizedDescription))
        } else {
            setStatus(.saved(Date()))
        }
    }

    private func setStatus(_ status: SaveStatus) {
        saveStatus = status
        statusChanged?()
    }
}
