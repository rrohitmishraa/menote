import Foundation

/// Manages reading and writing a single Markdown file as the persistent source of truth.
/// Converts between the editor's content (plain text with optional RTF) and Markdown format.
public final class MarkdownPersistence {
    private let fileManager = FileManager.default
    
    public init() {}
    
    // MARK: - Loading
    
    /// Loads content from a Markdown file at the specified URL.
    /// Returns the text content that should be displayed in the editor.
    public func loadContent(from url: URL) throws -> String {
        // Read the markdown file
        guard fileManager.fileExists(atPath: url.path) else {
            throw MarkdownError.fileNotFound
        }
        
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let content = String(data: data, encoding: .utf8) else {
            throw MarkdownError.invalidEncoding
        }
        
        return content
    }

    /// Loads a Menote document from a readable Markdown file. Rich text is
    /// stored as a Markdown comment only when it still matches the visible
    /// document text, so external Markdown edits always take precedence.
    public func loadNote(from url: URL) throws -> Note? {
        let content = try loadContent(from: url)
        guard !content.isEmpty else { return nil }

        let marker = "\n<!-- menote-rtf:"
        guard let markerRange = content.range(of: marker, options: .backwards),
              let commentEnd = content[markerRange.upperBound...].range(of: " -->") else {
            return Note(blocks: [.text(content)])
        }

        let body = String(content[..<markerRange.lowerBound])
        let payload = String(content[markerRange.upperBound..<commentEnd.lowerBound])
        let parts = payload.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let storedTextData = Data(base64Encoded: parts[0]),
              let storedText = String(data: storedTextData, encoding: .utf8),
              storedText == body,
              let rtf = Data(base64Encoded: parts[1]) else {
            return Note(blocks: body.isEmpty ? [] : [.text(body)])
        }

        return Note(blocks: body.isEmpty ? [] : [.text(body)], richText: rtf)
    }
    
    // MARK: - Saving
    
    /// Saves content to a Markdown file at the specified URL.
    /// Uses atomic writing to prevent corruption.
    public func saveContent(_ content: String, to url: URL) throws {
        guard let data = content.data(using: .utf8) else {
            throw MarkdownError.encodingFailed
        }
        
        // Create backup if file exists
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).bak")
        
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: backupURL)
            try? fileManager.copyItem(at: url, to: backupURL)
        }
        
        // Write atomically
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw MarkdownError.writeFailed(underlying: error)
        }
    }

    /// Writes visible Markdown text plus optional Menote formatting metadata.
    /// The visible text stays a valid, editable Markdown document.
    public func saveNote(_ note: Note?, draftText: String, to url: URL) throws {
        let text = note?.plainText ?? draftText
        guard let rtf = note?.richText,
              !text.isEmpty,
              let textData = text.data(using: .utf8) else {
            try saveContent(text, to: url)
            return
        }

        let metadata = "<!-- menote-rtf:\(textData.base64EncodedString()).\(rtf.base64EncodedString()) -->"
        try saveContent(text + "\n" + metadata + "\n", to: url)
    }

    // MARK: - Multi-card (.menote) format

    private struct MenoteFileEnvelope: Codable {
        let version: Int
        let cards: [Note]
    }

    private struct CardMeta: Codable {
        let id: UUID
        let title: String
        let cardColor: String?
        let createdAt: Date
        let modifiedAt: Date
        let isPinned: Bool
        let isArchived: Bool
        let rtfBase64: String?
    }

    private var cardsEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private var cardsDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static let cardSeparator = "========== MENOTE CARD =========="

    /// Saves all cards into a single .menote file with clear per-card separators.
    public func saveCards(_ notes: [Note], to url: URL) throws {
        let fm = FileManager.default
        let tmpURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        fm.createFile(atPath: tmpURL.path, contents: nil)
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: tmpURL)
        } catch {
            throw MarkdownError.writeFailed(underlying: error)
        }

        func write(_ string: String) throws {
            guard let data = string.data(using: .utf8) else { throw MarkdownError.encodingFailed }
            try handle.write(contentsOf: data)
        }

        do {
            try write("<!-- MENOTE_V2_CARDS -->\n")
            let compactEncoder = JSONEncoder()
            compactEncoder.dateEncodingStrategy = .iso8601
            for (index, note) in notes.enumerated() {
                try write(Self.cardSeparator + "\n")
                let meta = CardMeta(
                    id: note.id,
                    title: note.title,
                    cardColor: note.cardColor,
                    createdAt: note.createdAt,
                    modifiedAt: note.modifiedAt,
                    isPinned: note.isPinned,
                    isArchived: note.isArchived,
                    rtfBase64: note.richText?.base64EncodedString()
                )
                let metaData = try compactEncoder.encode(meta)
                let metaString = String(data: metaData, encoding: .utf8) ?? "{}"
                try write("META: \(metaString)\n")
                try write("TEXT:\n")
                try write(note.plainText)
                if !note.plainText.hasSuffix("\n") { try write("\n") }
                if index < notes.count - 1 { try write("\n") }
            }
            try handle.close()
        } catch {
            try? handle.close()
            try? fm.removeItem(at: tmpURL)
            throw MarkdownError.writeFailed(underlying: error)
        }

        let backupURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).bak")
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: url, to: backupURL)
        }
        do {
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: url)
            }
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw MarkdownError.writeFailed(underlying: error)
        }
    }

    /// Loads cards from a .menote file. Supports:
    /// - v2 separated card format (human-readable, auto-divides cards)
    /// - v1 JSON envelope (multi-card)
    /// - legacy JSON array of Note (notes.json style)
    /// - legacy markdown single-note format
    public func loadCards(from url: URL) throws -> [Note] {
        let content = try loadContent(from: url)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // v2 separated format
        if trimmed.contains(Self.cardSeparator) {
            let parsed = parseSeparatedCards(from: content)
            if !parsed.isEmpty { return parsed }
        }

        if let data = trimmed.data(using: .utf8) {
            if let envelope = try? cardsDecoder.decode(MenoteFileEnvelope.self, from: data), envelope.version >= 1 {
                return envelope.cards
            }
            if let notes = try? cardsDecoder.decode([Note].self, from: data) {
                return notes
            }
        }

        // Fallback: files damaged by smart-quote substitution.
        if let repaired = Self.repairSmartQuotedJSON(trimmed),
           let data = repaired.data(using: .utf8) {
            if let envelope = try? cardsDecoder.decode(MenoteFileEnvelope.self, from: data), envelope.version >= 1 {
                return envelope.cards
            }
            if let notes = try? cardsDecoder.decode([Note].self, from: data) {
                return notes
            }
        }

        // If it looks like JSON but couldn't be decoded, attempt aggressive repair.
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let aggressive = Self.aggressiveJSONRepair(trimmed),
               let data = aggressive.data(using: .utf8) {
                if let envelope = try? cardsDecoder.decode(MenoteFileEnvelope.self, from: data), !envelope.cards.isEmpty {
                    return envelope.cards
                }
                if let notes = try? cardsDecoder.decode([Note].self, from: data), !notes.isEmpty {
                    return notes
                }
            }
            // Don't dump raw JSON into a note; return empty so caller can show an error.
            return []
        }

        // Legacy markdown single-note fallback
        if let note = try loadNoteFromContent(content) {
            return [note]
        }
        return []
    }

    private func parseSeparatedCards(from content: String) -> [Note] {
        let parts = content.components(separatedBy: Self.cardSeparator)
        var notes: [Note] = []
        for part in parts {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "<!-- MENOTE_V2_CARDS -->" { continue }
            guard let metaLineRange = trimmed.range(of: "META: "),
                  let textLineRange = trimmed.range(of: "\nTEXT:\n") else {
                continue
            }
            let metaJSON = String(trimmed[metaLineRange.upperBound..<textLineRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let body = String(trimmed[textLineRange.upperBound...])
            guard let metaData = metaJSON.data(using: .utf8),
                  let meta = try? cardsDecoder.decode(CardMeta.self, from: metaData) else {
                continue
            }
            let rtf = meta.rtfBase64.flatMap { Data(base64Encoded: $0) }
            let cleanedBody = body.hasSuffix("\n") ? String(body.dropLast()) : body
            let note = Note(
                id: meta.id,
                title: meta.title,
                blocks: cleanedBody.isEmpty ? [] : [.text(cleanedBody)],
                richText: rtf,
                tags: [],
                isPinned: meta.isPinned,
                isArchived: meta.isArchived,
                cardColor: meta.cardColor,
                createdAt: meta.createdAt,
                modifiedAt: meta.modifiedAt
            )
            notes.append(note)
        }
        return notes
    }

    private static func repairSmartQuotedJSON(_ input: String) -> String? {
        guard input.contains("\u{201C}") || input.contains("\u{201D}") || input.contains("\u{2018}") || input.contains("\u{2019}") else {
            return nil
        }
        var s = input
        let placeholder = "<<<__MENOTE_DQ__>>>"
        s = s.replacingOccurrences(of: "\"", with: placeholder)
        s = s
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
        s = s.replacingOccurrences(of: placeholder, with: "\\\"")

        for _ in 0..<400 {
            guard let data = s.data(using: .utf8) else { return nil }
            do {
                _ = try JSONSerialization.jsonObject(with: data)
                return s
            } catch {
                if let fixed = escapeNextBrokenQuote(in: s) {
                    s = fixed
                    continue
                }
                return nil
            }
        }
        return nil
    }

    private static func aggressiveJSONRepair(_ input: String) -> String? {
        // Normalize common quote damage then try structural quote repair.
        if let repaired = repairSmartQuotedJSON(input) { return repaired }
        var s = input
        // Remove BOM/control chars that can break decoding.
        s = s.replacingOccurrences(of: "\u{FEFF}", with: "")
        guard let data = s.data(using: .utf8) else { return nil }
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return s
        }
        return nil
    }

    private static func escapeNextBrokenQuote(in s: String) -> String? {
        let bytes = Array(s.utf8)
        var i = 0
        var inString = false
        var escape = false
        func isWS(_ b: UInt8) -> Bool { b == 9 || b == 10 || b == 13 || b == 32 }
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                if escape {
                    escape = false
                    i += 1
                    continue
                }
                if b == 92 { escape = true; i += 1; continue }
                if b == 34 {
                    var j = i + 1
                    while j < bytes.count && isWS(bytes[j]) { j += 1 }
                    let next = j < bytes.count ? bytes[j] : 0
                    let validEnd: Set<UInt8> = Set([44, 58, 93, 125, 0])
                    if validEnd.contains(next) {
                        inString = false
                        i += 1
                        continue
                    }
                    let prefix = String(decoding: bytes[0..<i], as: UTF8.self)
                    let suffix = String(decoding: bytes[i..<bytes.count], as: UTF8.self)
                    return prefix + "\\\"" + String(suffix.dropFirst())
                }
                i += 1
                continue
            } else {
                if b == 34 { inString = true; i += 1; continue }
                i += 1
            }
        }
        return nil
    }

    /// Loads a Menote document from already-read content.
    private func loadNoteFromContent(_ content: String) throws -> Note? {
        guard !content.isEmpty else { return nil }

        let marker = "\n<!-- menote-rtf:"
        guard let markerRange = content.range(of: marker, options: .backwards),
              let commentEnd = content[markerRange.upperBound...].range(of: " -->") else {
            return Note(blocks: [.text(content)])
        }

        let body = String(content[..<markerRange.lowerBound])
        let payload = String(content[markerRange.upperBound..<commentEnd.lowerBound])
        let parts = payload.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let storedTextData = Data(base64Encoded: parts[0]),
              let storedText = String(data: storedTextData, encoding: .utf8),
              storedText == body,
              let rtf = Data(base64Encoded: parts[1]) else {
            return Note(blocks: body.isEmpty ? [] : [.text(body)])
        }

        return Note(blocks: body.isEmpty ? [] : [.text(body)], richText: rtf)
    }
    
    /// Creates a new Markdown file at the specified location with initial content.
    public func createFile(at url: URL, initialContent: String = "") throws {
        // Ensure parent directory exists
        let parentDir = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDir.path) {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        
        // Check if file already exists
        if fileManager.fileExists(atPath: url.path) {
            throw MarkdownError.fileAlreadyExists
        }
        
        // Create the file
        try saveContent(initialContent, to: url)
    }
    
    // MARK: - Verification
    
    /// Verifies that a file at the given URL is readable.
    public func verifyReadable(at url: URL) -> Bool {
        guard fileManager.fileExists(atPath: url.path) else { return false }
        guard fileManager.isReadableFile(atPath: url.path) else { return false }
        
        // Try to read it
        do {
            _ = try loadContent(from: url)
            return true
        } catch {
            return false
        }
    }
    
    /// Verifies that a file at the given URL is writable.
    public func verifyWritable(at url: URL) -> Bool {
        guard fileManager.fileExists(atPath: url.path) else {
            // Check if parent directory is writable
            let parentDir = url.deletingLastPathComponent()
            return fileManager.isWritableFile(atPath: parentDir.path)
        }
        return fileManager.isWritableFile(atPath: url.path)
    }
}

// MARK: - Errors

public enum MarkdownError: LocalizedError {
    case fileNotFound
    case fileAlreadyExists
    case invalidEncoding
    case encodingFailed
    case writeFailed(underlying: Error)
    case readFailed(underlying: Error)
    
    public var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "Markdown file not found"
        case .fileAlreadyExists:
            return "File already exists at this location"
        case .invalidEncoding:
            return "File is not valid UTF-8 text"
        case .encodingFailed:
            return "Failed to encode content as UTF-8"
        case .writeFailed(let error):
            return "Failed to write file: \(error.localizedDescription)"
        case .readFailed(let error):
            return "Failed to read file: \(error.localizedDescription)"
        }
    }
}
