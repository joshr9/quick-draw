import Foundation

/// What the board was doing when the app last ran, besides the strokes themselves.
public struct ScratchpadState: Codable, Equatable, Sendable {
    /// The saved play being edited, or nil for an unsaved drawing.
    public var activePlayID: UUID?
    /// The active play's name (shown and reused on save), if any.
    public var activePlayName: String?
    /// True when the board has edits the active play doesn't have (or any strokes, for an unsaved drawing).
    public var isDirty: Bool
    public var version: Int

    public static let currentVersion = 1

    public init(activePlayID: UUID? = nil, activePlayName: String? = nil, isDirty: Bool = false) {
        self.activePlayID = activePlayID
        self.activePlayName = activePlayName
        self.isDirty = isDirty
        self.version = Self.currentVersion
    }
}

/// The scratchpad: the board as it is right now, kept in two small plain files so it survives the app being
/// killed at any moment and loads synchronously before the first frame.
///
///     <directory>/drawing.pkdrawing   PKDrawing.dataRepresentation(), full-court space, light palette
///     <directory>/state.json          ScratchpadState
///
/// Each file is written atomically (temp file + rename), drawing first. A kill between the two writes leaves the
/// new drawing with the previous state, which is still a consistent board.
public struct ScratchpadStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `Application Support/Scratchpad`.
    public static var standard: ScratchpadStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ScratchpadStore(directory: base.appendingPathComponent("Scratchpad", isDirectory: true))
    }

    private var drawingURL: URL { directory.appendingPathComponent("drawing.pkdrawing") }
    private var stateURL: URL { directory.appendingPathComponent("state.json") }

    public struct Snapshot: Equatable, Sendable {
        public var state: ScratchpadState
        public var drawingData: Data
    }

    /// The last saved board, or nil if there is none (first launch, after "New Drawing", or unreadable files).
    public func load() -> Snapshot? {
        guard let drawingData = try? Data(contentsOf: drawingURL) else { return nil }
        let state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(ScratchpadState.self, from: $0) }
            ?? ScratchpadState(isDirty: !drawingData.isEmpty)
        return Snapshot(state: state, drawingData: drawingData)
    }

    public func save(state: ScratchpadState, drawingData: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try drawingData.write(to: drawingURL, options: .atomic)
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }

    /// Forgets the board (New Drawing). Saved plays live elsewhere and are never touched.
    public func clear() {
        try? FileManager.default.removeItem(at: drawingURL)
        try? FileManager.default.removeItem(at: stateURL)
    }
}

public enum PlayNaming {
    /// "Play – Nov 25, 3:42 PM"
    public static func defaultName(for date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        func format(_ template: String) -> String {
            let f = DateFormatter()
            f.locale = locale
            f.timeZone = timeZone
            f.setLocalizedDateFormatFromTemplate(template)
            // Plain spaces: newer locales put a narrow no-break space before AM/PM.
            return f.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        return "Play – \(format("MMMd")), \(format("jmm"))"
    }

    /// "<name> copy"
    public static func duplicateName(of name: String) -> String { name + " copy" }
}
