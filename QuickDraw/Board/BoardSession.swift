import PencilKit
import QuickDrawCore
import SwiftData
import SwiftUI

/// State for one board. Lives above the view hierarchy so layout changes (rotation, unfolding,
/// split view) never touch the drawing.
@Observable
final class BoardSession {
    private enum Keys {
        static let court = "lastCourtMode"
        static let autoClean = "autoCleanShapes"
        static let halfBasketLeft = "halfBasketLeft"
    }

    /// The coach's pick for compact screens (iPhone, folded Duo). Use `chooseCourt(_:)`.
    private(set) var compactCourt: CourtMode
    /// True on large screens (iPad, unfolded Duo).
    private(set) var isExpanded = false
    /// True on a phone with a hinge (iPhone Duo), reported by UIKit. Folded, its half court has the basket on the
    /// left so unfolding reveals the other half.
    var isFoldable = false
    /// The coach's own pick of half-court orientation (rotate button), remembered. Nil = the device default.
    private var halfBasketLeftChoice: Bool?
    /// Half court with the basket on the left (true) or at the top. Defaults to left on a foldable phone,
    /// so unfolding continues the court to the right; the coach can rotate it either way.
    var halfBasketLeft: Bool { halfBasketLeftChoice ?? isFoldable }
    /// What the board shows: large screens always show the full court; compact screens show the coach's pick.
    var courtMode: CourtMode { CourtSpace.court(expanded: isExpanded, compactChoice: compactCourt) }
    /// One drawing in full-court space, canonical (light) palette. Half court is a view of its left end.
    /// This is the step on the board; `steps` holds the others.
    var drawing = PKDrawing()
    /// The play step by step. The entry at `currentStep` is refreshed from `drawing` whenever it's needed.
    private(set) var steps: [PKDrawing] = [PKDrawing()]
    private(set) var currentStep = 0
    var stepCount: Int { steps.count }
    /// Every step, with the board's current state in its place.
    var allSteps: [PKDrawing] {
        var s = steps
        s[currentStep] = drawing
        return s
    }
    var color: InkColor = .orange
    var penWidth: PenWidth = .medium
    var erasing = false
    var autoClean: Bool { didSet { UserDefaults.standard.set(autoClean, forKey: Keys.autoClean) } }
    var canUndo = false
    var canRedo = false
    /// A stroke is passing near the folded Duo's floating menu (it fades out of the way).
    var penNearFloatingMenu = false
    /// Marks drawn on the far half, hidden while viewing the half court.
    var hiddenMarks = 0

    // MARK: Saving

    /// The saved play on the board, or nil for an unsaved drawing.
    private(set) var activePlayID: UUID?
    private(set) var activePlayName: String?
    /// The board has changes the active play doesn't (or, unsaved, any strokes at all). Updated with each autosave.
    private(set) var isDirty = false

    @ObservationIgnored weak var host: CanvasHostView?
    @ObservationIgnored private let scratchpad: ScratchpadStore
    /// The coach has edited the board since it was last saved or opened.
    @ObservationIgnored private var editedSinceSave = false
    @ObservationIgnored private var autosave: DispatchWorkItem?

    init(scratchpad: ScratchpadStore = .standard) {
        self.scratchpad = scratchpad
        let defaults = UserDefaults.standard
        compactCourt = CourtMode(rawValue: defaults.string(forKey: Keys.court) ?? "") ?? .half
        autoClean = defaults.object(forKey: Keys.autoClean) as? Bool ?? true
        halfBasketLeftChoice = defaults.object(forKey: Keys.halfBasketLeft) as? Bool
        // Recovery: the board comes back exactly as it was, before the first frame.
        if let snapshot = scratchpad.load(), let restored = try? PKDrawing(data: snapshot.drawingData) {
            drawing = restored
            if let saved = snapshot.steps, saved.count > 1 {
                steps = saved.map { (try? PKDrawing(data: $0)) ?? PKDrawing() }
                currentStep = min(max(snapshot.state.stepIndex ?? 0, 0), steps.count - 1)
            }
            steps[currentStep] = restored
            activePlayID = snapshot.state.activePlayID
            activePlayName = snapshot.state.activePlayName
            isDirty = snapshot.state.isDirty
            editedSinceSave = snapshot.state.isDirty
        }
    }

    /// Every drawing change from the board (canonical palette). Autosaves the scratchpad 0.5 s after the last one.
    func drawingDidChange(_ canonical: PKDrawing, isEdit: Bool) {
        drawing = canonical
        if isEdit {
            editedSinceSave = true
            QDTips.didDraw()
        }
        refreshUndoState()
        autosave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeScratchpad() }
        autosave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Writes the scratchpad now (app going inactive / background).
    func flushScratchpad() {
        autosave?.cancel()
        writeScratchpad()
    }

    private func writeScratchpad() {
        autosave = nil
        let data = drawing.dataRepresentation()
        let dirty = activePlayID == nil ? (steps.count > 1 || !drawing.strokes.isEmpty) : editedSinceSave
        if dirty != isDirty { isDirty = dirty }
        let state = ScratchpadState(activePlayID: activePlayID, activePlayName: activePlayName, isDirty: dirty,
                                    stepIndex: currentStep)
        let all = allSteps
        try? scratchpad.save(state: state, drawingData: data, steps: all.count > 1 ? all.map { $0.dataRepresentation() } : nil)
    }

    /// Saves the board: updates the active play in place, or creates a new one named `name`.
    /// `asNew` forces a new play even when one is active ("Save as New Play").
    @discardableResult
    func save(in context: ModelContext, name: String? = nil, asNew: Bool = false) throws -> Play {
        let all = allSteps
        let thumbnail = PlayThumbnail.png(for: all[0])
        let play: Play
        if !asNew, let existing = activePlay(in: context) {
            existing.setSteps(all)
            existing.thumbnailPNG = thumbnail
            existing.courtTypeRaw = courtMode.rawValue
            existing.modifiedAt = Date()
            play = existing
        } else {
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            play = Play(name: trimmed.isEmpty ? PlayNaming.defaultName(for: Date()) : trimmed,
                        courtType: courtMode, steps: all, thumbnailPNG: thumbnail)
            context.insert(play)
        }
        try context.save()
        activePlayID = play.id
        activePlayName = play.name
        editedSinceSave = false
        flushScratchpad()
        return play
    }

    /// Puts a saved play on the board. Unsaved changes on the board are replaced (the UI confirms first).
    func open(_ play: Play) {
        activePlayID = play.id
        activePlayName = play.name
        editedSinceSave = false
        if !isExpanded { chooseCourt(play.courtType) }
        steps = play.steps
        currentStep = 0
        host?.load(canonical: steps[0])
        drawing = steps[0]
        flushScratchpad()
    }

    /// A clean board. Saved plays are never touched.
    func newDrawing() {
        activePlayID = nil
        activePlayName = nil
        editedSinceSave = false
        scratchpad.clear()
        steps = [PKDrawing()]
        currentStep = 0
        host?.load(canonical: PKDrawing())
        drawing = PKDrawing()
        flushScratchpad()
    }

    // MARK: Steps

    /// Shows another step of the play.
    func goToStep(_ index: Int) {
        guard index != currentStep, steps.indices.contains(index) else { return }
        steps[currentStep] = drawing
        currentStep = index
        drawing = steps[index]
        host?.load(canonical: drawing, animated: true)
        flushScratchpad()
    }

    /// Adds the next step after this one: same players, numbers and ball, each player moved to where their line
    /// ended, and the lines cleared for the next action.
    func addStep() {
        steps[currentStep] = drawing
        let next = PlayMarks.nextStep(after: drawing)
        steps.insert(next, at: currentStep + 1)
        currentStep += 1
        drawing = next
        editedSinceSave = true
        host?.load(canonical: next, animated: true)
        flushScratchpad()
    }

    /// Removes the step on the board (never the last one left).
    func deleteCurrentStep() {
        guard steps.count > 1 else { return }
        steps.remove(at: currentStep)
        currentStep = min(currentStep, steps.count - 1)
        drawing = steps[currentStep]
        editedSinceSave = true
        host?.load(canonical: drawing, animated: true)
        flushScratchpad()
    }

    /// Call after deleting a play: if it was on the board, the board becomes an unsaved drawing.
    func playWasDeleted(id: UUID) {
        guard id == activePlayID else { return }
        activePlayID = nil
        activePlayName = nil
        editedSinceSave = true
        flushScratchpad()
    }

    /// Call after renaming a play.
    func playWasRenamed(id: UUID, to name: String) {
        guard id == activePlayID else { return }
        activePlayName = name
        flushScratchpad()
    }

    private func activePlay(in context: ModelContext) -> Play? {
        guard let id = activePlayID else { return nil }
        var fetch = FetchDescriptor<Play>(predicate: #Predicate { $0.id == id })
        fetch.fetchLimit = 1
        return try? context.fetch(fetch).first
    }

    func tool(for theme: BoardTheme) -> PKTool {
        erasing
            ? PKEraserTool(.vector)
            // Monoline: an even, marker-like line with no pressure swell.
            : PKInkingTool(.monoline, color: theme.color(for: color), width: penWidth.rawValue)
    }

    /// The court picked by the coach for compact screens. Remembered across launches.
    func chooseCourt(_ mode: CourtMode) {
        compactCourt = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Keys.court)
    }

    /// Turns the half court a quarter turn (basket top ↔ basket left) and remembers it.
    func rotateHalfCourt() {
        let next = !halfBasketLeft
        halfBasketLeftChoice = next
        UserDefaults.standard.set(next, forKey: Keys.halfBasketLeft)
    }

    /// Called with the container size class on appear and on every change (unfold, fold, split view).
    func setExpanded(_ expanded: Bool) {
        if isExpanded != expanded { isExpanded = expanded }
    }

    func selectColor(_ c: InkColor) {
        color = c
        erasing = false
    }

    func undo() { host?.undo() }
    func redo() { host?.redo() }
    func clear() { host?.clear() }

    func refreshUndoState() {
        canUndo = host?.canvas.undoManager?.canUndo ?? false
        canRedo = host?.canvas.undoManager?.canRedo ?? false
    }
}
