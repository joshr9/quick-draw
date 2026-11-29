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
        static let halfBasketLeftLandscape = "halfBasketLeftLandscape"
    }

    /// The coach's pick for compact screens (iPhone, folded Duo). Use `chooseCourt(_:)`.
    private(set) var compactCourt: CourtMode
    /// True on large screens (iPad, unfolded Duo).
    private(set) var isExpanded = false
    /// True on a phone with a hinge (iPhone Duo), reported by UIKit. Folded, its half court has the basket on the
    /// left so unfolding reveals the other half.
    var isFoldable = false
    /// A compact screen held sideways (phone landscape). The half court's orientation is chosen per posture.
    var isLandscape = false
    /// The coach's own picks of half-court orientation (rotate button), remembered for portrait and landscape.
    /// Nil = the default.
    private var halfBasketLeftChoice: Bool?
    private var halfBasketLeftLandscapeChoice: Bool?
    /// Half court with the basket on the left (true) or at the top. Defaults: held upright, left on a foldable
    /// phone (fills its tall screen, and unfolding continues the court to the right) and top elsewhere; held
    /// sideways, top, so the court runs the long way across the screen. The coach can rotate it either way.
    var halfBasketLeft: Bool {
        isLandscape ? (halfBasketLeftLandscapeChoice ?? false) : (halfBasketLeftChoice ?? isFoldable)
    }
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
    /// The sample play is on the board and the coach hasn't changed it: nothing to lose, so no discard prompt.
    @ObservationIgnored private var showingSample = false
    @ObservationIgnored private var autosave: DispatchWorkItem?

    init(scratchpad: ScratchpadStore = .standard) {
        self.scratchpad = scratchpad
        let defaults = UserDefaults.standard
        compactCourt = CourtMode(rawValue: defaults.string(forKey: Keys.court) ?? "") ?? .half
        autoClean = defaults.object(forKey: Keys.autoClean) as? Bool ?? true
        halfBasketLeftChoice = defaults.object(forKey: Keys.halfBasketLeft) as? Bool
        halfBasketLeftLandscapeChoice = defaults.object(forKey: Keys.halfBasketLeftLandscape) as? Bool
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
        let untouchedSample = showingSample && !editedSinceSave
        let dirty = activePlayID == nil ? !untouchedSample && (steps.count > 1 || !drawing.strokes.isEmpty) : editedSinceSave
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

    /// Puts the sample play on the board (an unsaved drawing; the UI confirms first if the board has changes).
    func loadSample() {
        let u = host?.unitsPerPoint ?? 1.2
        let turned = host?.boardTurned ?? false
        steps = SamplePlay.steps(unitsPerPoint: u, ink: PKInk(.monoline, color: BoardTheme.light.color(for: .orange)),
                                 turned: turned)
        currentStep = 0
        activePlayID = nil
        activePlayName = nil
        editedSinceSave = false
        showingSample = true
        if !isExpanded { chooseCourt(.half) }
        drawing = steps[0]
        host?.load(canonical: drawing, animated: true)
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

    /// Adds an exact copy of this step right after it (to try a variation) and shows it.
    func duplicateCurrentStep() {
        steps[currentStep] = drawing
        steps.insert(drawing, at: currentStep + 1)
        currentStep += 1
        editedSinceSave = true
        host?.load(canonical: drawing, animated: true)
        flushScratchpad()
    }

    // MARK: Play tools

    /// Flips the whole play (every step) sideline to sideline: the same set run to the other side.
    func mirrorPlay() {
        let turned = host?.boardTurned ?? false
        steps = allSteps.map { PlayMarks.mirrored($0, turned: turned) }
        drawing = steps[currentStep]
        editedSinceSave = true
        host?.load(canonical: drawing, animated: true)
        flushScratchpad()
    }

    /// Wipes this step's lines, keeping players, numbers and the ball (undoable).
    func clearLines() {
        host?.applyEdit(canonical: PlayMarks.markersOnly(drawing), actionName: "Clear Lines")
    }

    /// Places a formation on this step (undoable): orange offense 1–5 with the ball, black defense if asked.
    func placeFormation(_ formation: Formation, defense: Bool) {
        guard let host else { return }
        let light = BoardTheme.light
        let strokes = formation.strokes(defense: defense, unitsPerPoint: host.unitsPerPoint, penWidth: penWidth.rawValue,
                                        offenseInk: PKInk(.monoline, color: light.color(for: .orange)),
                                        defenseInk: PKInk(.monoline, color: light.color(for: .black)),
                                        turned: host.boardTurned)
        var d = drawing
        d.strokes += strokes
        host.applyEdit(canonical: d, actionName: "Formation")
        if !isExpanded, courtMode != .half { chooseCourt(.half) }
    }

    // MARK: Playback

    struct Playback: Equatable {
        var time: TimeInterval = 0
        var duration: TimeInterval = 0
        var step = 0
        var paused = false
    }

    /// Non-nil while the play is running on the board (tools hidden, drawing off).
    private(set) var playback: Playback?

    func play() {
        guard stepCount > 1 || !drawing.strokes.isEmpty else { return }
        playback = Playback()
        host?.startPlayback(allSteps)
    }

    /// Half speed for walking a team through it slowly.
    private(set) var playbackSlow = false

    func togglePlaybackSpeed() {
        playbackSlow.toggle()
        host?.playbackRate = playbackSlow ? 0.5 : 1
    }

    func togglePlaybackPaused() {
        guard let playback else { return }
        host?.setPlaybackPaused(!playback.paused)
    }

    func seekPlayback(to time: TimeInterval) { host?.seekPlayback(to: time) }

    func stopPlayback() {
        host?.stopPlayback()
        playback = nil
    }

    /// From the board, every frame.
    func playbackDidUpdate(time: TimeInterval, duration: TimeInterval, step: Int, paused: Bool) {
        guard playback != nil else { return }
        playback = Playback(time: time, duration: duration, step: step, paused: paused)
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
        if isLandscape {
            halfBasketLeftLandscapeChoice = next
            UserDefaults.standard.set(next, forKey: Keys.halfBasketLeftLandscape)
        } else {
            halfBasketLeftChoice = next
            UserDefaults.standard.set(next, forKey: Keys.halfBasketLeft)
        }
    }

    /// Called with the container size class on appear and on every change (unfold, fold, split view).
    func setExpanded(_ expanded: Bool) {
        if isExpanded != expanded { isExpanded = expanded }
    }

    func selectColor(_ c: InkColor) {
        color = c
        erasing = false
    }

    /// A gesture undid or redid something: the board flashes which. (`count` changes on every gesture.)
    private(set) var historyFlash: (text: String, count: Int) = ("", 0)

    func historyGestureDidFire(redo: Bool, did: Bool) {
        let text = redo ? "Redo" : "Undo"
        historyFlash = (did ? text : "Nothing to \(text.lowercased())", historyFlash.count + 1)
        refreshUndoState()
    }

    /// Apple Pencil palette action: the next marker color.
    func nextColor() {
        let all = InkColor.allCases
        let i = all.firstIndex(of: color) ?? 0
        selectColor(all[(i + 1) % all.count])
    }

    func undo() { host?.undo() }
    func redo() { host?.redo() }
    func clear() { host?.clear() }

    func refreshUndoState() {
        canUndo = host?.canvas.undoManager?.canUndo ?? false
        canRedo = host?.canvas.undoManager?.canRedo ?? false
    }
}
