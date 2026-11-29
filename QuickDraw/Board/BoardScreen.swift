import PencilKit
import QuickDrawCore
import SwiftData
import SwiftUI
import TipKit

/// The Quick Draw screen. The whole screen is the whiteboard: the court is drawn straight onto it, as large as
/// it will go, and compact controls float in the space the court leaves over (including the strip under a
/// Duo's status indicators).
struct BoardScreen: View {
    @Bindable var session: BoardSession
    let placement: ToolLayout
    @Binding var simulateFold: Bool
    @AppStorage(AppearanceSetting.storageKey) private var appearance: AppearanceSetting = .system
    @AppStorage(CourtStyle.storageKey) private var courtStyle: CourtStyle = .classic
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The court area measured for each arrangement. Kept per arrangement because a layout that is animating
    /// out still reports its geometry for a moment, and must not overwrite the incoming one.
    @State private var fitRects: [Arrangement: CGRect] = [:]
    @Environment(\.modelContext) private var modelContext
    @State private var undoTaps = 0
    @State private var saveTaps = 0
    /// Name prompt for a first save (or Save as New).
    @State private var namingSave: NamingSave?
    @State private var draftName = ""
    @State private var savedToast: String?
    @State private var showingPlays = false
    @State private var sharing: ShareItem?
    /// Folded Duo: the glass menu swiped off the edge (remembered). A small handle brings it back.
    @AppStorage("stripMenuTucked") private var menuTucked = false
    @State private var menuDrag: CGFloat = 0
    @State private var menuRect: CGRect = .zero
    private let playersTip = PlayersTip()
    private let saveTip = SaveTip()
    private let tuckTip = TuckMenuTip()
    /// One tip at a time, in this order.
    @State private var tips = TipGroup(.ordered) {
        PlayersTip()
        GesturesTip()
        SaveTip()
        StepsTip()
        TuckMenuTip()
    }
    /// An action waiting on "discard unsaved changes?".
    @State private var pendingDiscard: DiscardAction?

    private enum NamingSave { case first, asNew }
    private enum DiscardAction { case newDrawing, open(Play), sample }
    @State private var clearTaps = 0
    @State private var stepTaps = 0
    @AppStorage("formationDefense") private var formationDefense = false
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @State private var showingWelcome = false
    /// Large screens: the marker whose thickness picker is open (tap the selected marker again).
    @State private var thicknessFor: InkColor?
    /// Rendering a play video: progress 0…1 (nil when not exporting).
    @State private var videoProgress: Double?
    @State private var videoTask: Task<Void, Never>?
    @State private var flash: Flash?
    private struct Flash: Equatable {
        let id = UUID()
        let text: String
        let symbol: String
    }
    private let stepsTip = StepsTip()

    private var theme: BoardTheme { BoardTheme(colorScheme) }
    /// The selected marker's ink as it appears on this board (grey while the eraser is in hand).
    private var inkPreview: Color { session.erasing ? QD.textSecondary : Color(theme.color(for: session.color)) }

    private enum Arrangement: Hashable {
        /// iPhone portrait: court switch + history on top, tray at the bottom, basket-up half court.
        case phonePortrait
        /// Folded Duo: every control in the top-left corner beside the status indicators, so the basket-left
        /// half court spans the full width beneath them.
        case foldedPortrait
        /// iPhone landscape / folded Duo on its side: court switch leading; history + tray trailing.
        case phoneLandscape
        /// iPad or unfolded Duo held sideways: one dock below the court.
        case large
        /// iPad or unfolded Duo held upright: the court stands up and height is what limits it, so the dock
        /// becomes a rail down the side and the court gets the full height.
        case largeTall
    }

    /// The screen is taller than wide.
    @State private var isTall = false

    private var arrangement: Arrangement {
        switch placement {
        case .compact: session.isFoldable ? .foldedPortrait : .phonePortrait
        case .sideRails: .phoneLandscape
        case .expanded: isTall ? .largeTall : .large
        }
    }

    private var isLarge: Bool { arrangement == .large || arrangement == .largeTall }

    var body: some View {
        ZStack {
            BoardRepresentable(session: session, theme: theme, style: courtStyle, fitRect: fitRects[arrangement] ?? .zero,
                               floatingMenuRect: arrangement == .foldedPortrait && !menuTucked ? menuRect : .zero)
                .ignoresSafeArea()
            GeometryReader { geo in
                chrome(insets: geo.safeAreaInsets)
                    .ignoresSafeArea()
            }
            .opacity(session.playback == nil ? 1 : 0)
            .allowsHitTesting(session.playback == nil)
            playbackOverlay
        }
        .animation(QD.Motion.spring(QD.Motion.toolbar, reduceMotion: reduceMotion), value: arrangement)
        .sensoryFeedback(.selection, trigger: session.color)
        .sensoryFeedback(.selection, trigger: session.erasing)
        .sensoryFeedback(.selection, trigger: session.penWidth)
        .onChange(of: session.penWidth) { session.erasing = false }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: session.courtMode)
        .sensoryFeedback(.success, trigger: saveTaps)
        .overlay(alignment: .top) { savedBadge }
        .overlay { historyFlashBadge }
        .overlay { videoProgressBadge }
        .onChange(of: session.historyFlash.count) {
            GesturesTip().invalidate(reason: .actionPerformed)
            undoTaps += 1
            let text = session.historyFlash.text
            showFlash(text, symbol: text.hasPrefix("Redo") ? "arrow.uturn.forward" : "arrow.uturn.backward")
        }
        .overlay(alignment: .bottom) { if session.playback == nil, !showingWelcome { tipCards } }
        .overlay { emptyBoardCard }
        .sheet(isPresented: $showingWelcome, onDismiss: { hasSeenWelcome = true }) {
            WelcomeView(onSample: {
                showingWelcome = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { request(.sample) }
            }, onStart: { showingWelcome = false })
            .presentationDetents([.large])
        }
        .onAppear { if !hasSeenWelcome { showingWelcome = true } }
        .alert(namingSave == .asNew ? "Save as New Play" : "Save Play", isPresented: namingBinding) {
            TextField("Name", text: $draftName)
            Button("Cancel", role: .cancel) { namingSave = nil }
            Button("Save") { commitSave(name: draftName, asNew: namingSave == .asNew) }
        } message: {
            Text("Name this play so you can find it later.")
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: discardBinding, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) {
                if let action = pendingDiscard { perform(action) }
                pendingDiscard = nil
            }
        } message: {
            Text(session.activePlayName.map { "Your edits to “\($0)” haven’t been saved." } ?? "This drawing hasn’t been saved.")
        }
        .sheet(item: $sharing) { item in
            ShareSheet(item: item)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingPlays) {
            PlaybookSheet(onOpen: { play in
                showingPlays = false
                request(.open(play))
            }, onNewDrawing: {
                showingPlays = false
                request(.newDrawing)
            }, activePlayID: session.activePlayID,
               onShare: { play in
                share(play.steps, mode: play.courtType, name: play.name) // waits for the playbook to close
                showingPlays = false
            },
               onDeleted: { session.playWasDeleted(id: $0) },
               onRenamed: { session.playWasRenamed(id: $0, to: $1) })
        }
        .sensoryFeedback(.impact(weight: .light), trigger: undoTaps)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: menuTucked)
        .sensoryFeedback(.selection, trigger: session.halfBasketLeft)
        .sensoryFeedback(.impact(weight: .medium), trigger: clearTaps)
        .sensoryFeedback(.selection, trigger: stepTaps)
        .onChange(of: placement, initial: true) { session.isLandscape = placement == .sideRails }
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { isTall = $0 }
    }

    /// The space the court is fitted into, measured and handed to the board. Everything around it is still
    /// drawable floor.
    private func fitArea(_ owner: Arrangement) -> some View {
        Color.clear
            .allowsHitTesting(false)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { fitRects[owner] = $0 }
            .overlay(alignment: .top) { offscreenBadge.padding(.top, 8) }
    }

    /// Controls laid out over the full screen (edge to edge); `insets` are the system safe-area insets.
    @ViewBuilder private func chrome(insets: EdgeInsets) -> some View {
        switch arrangement {
        case .phonePortrait:
            VStack(spacing: 0) {
                topBar
                    .padding(.top, insets.top)
                fitArea(.phonePortrait)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .overlay(alignment: .bottom) { stepPill.padding(.bottom, 4) }
                tray(.horizontal)
                    .padding(.top, 8)
                    .padding(.bottom, max(insets.bottom - 8, 8))
            }
        case .foldedPortrait:
            // Folded Duo: this screen is one panel of the open Duo, so it shows that same half court, full width,
            // inset a little from the top edge. The menu floats over the court as a Liquid Glass column in the
            // strip under the status indicators; only the marker tray sits below.
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    // The court is centered in here, so this keeps the floor above it equal to the gap above the tray.
                    // Nudged left: the hinge-side edge reads tighter on the device than it measures.
                    fitArea(.foldedPortrait)
                        .padding(.leading, 1)
                        .padding(.trailing, 7)
                        .padding(.top, insets.top + 7)
                    // Tray in the middle, steps on the left, undo/redo on the right (in thumb reach). The pills are overlays so it can never change how
                    // wide the court gets (in the stack it narrowed the court by the status strip's width).
                    tray(.horizontal)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) { stepPill.padding(.leading, 4) }
                        .overlay(alignment: .trailing) { undoPill.padding(.trailing, 4) }
                        .padding(.top, 6)
                    .padding(.bottom, max(insets.bottom - 20, 6))
                }
                let menuTop = max(insets.trailing * 1.95, insets.top + 12)
                tuckableStripMenu
                    // Below the camera, time and Wi-Fi; centered in the strip.
                    .padding(.top, menuTop)
                    .padding(.trailing, max((insets.trailing - 58) / 2, 8))
                if menuTucked {
                    menuHandle
                        .padding(.top, menuTop + 120)
                        .transition(.opacity)
                }
            }
        case .phoneLandscape:
            HStack(spacing: 0) {
                // One slim column per side so the court gets the width: every button on the leading side
                // (bottom-aligned, clear of a Duo's camera), only the marker tray on the trailing side.
                VStack(spacing: 2) {
                    Spacer(minLength: 0)
                    saveButton
                    moreMenu
                    playbookButton
                    historyButtons(includeClear: false)
                    rotateButton
                    CourtSwitch(selection: courtBinding, axis: .vertical)
                }
                .padding(.leading, insets.leading + 6)
                .padding(.vertical, 8)
                .padding(.bottom, insets.bottom / 2)
                fitArea(.phoneLandscape)
                    .overlay(alignment: .bottomTrailing) { stepPill.padding(4) }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .padding(.bottom, insets.bottom / 2)
                VStack {
                    Spacer(minLength: 0)
                    tray(.vertical)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .padding(.trailing, insets.trailing + 6)
            }
        case .large:
            // iPad / unfolded Duo: the court runs edge to edge (baseline to baseline across the whole width, the
            // half-court line on the hinge); the status indicators sit over it. One dock below holds every tool.
            // No court switch: large screens always show the full court.
            // Same gap above the court (clear of the rounded corners) as between the court and the dock.
            let gap = max(insets.top, 16)
            VStack(spacing: 0) {
                fitArea(.large)
                    .padding(.top, gap)
                // Thickness lives inside the selected marker; undo/redo also answer two- and three-finger taps.
                ToolPill(axis: .horizontal) {
                    markerSlots(.horizontal)
                    PillDivider(axis: .horizontal)
                    historyButtons(includeClear: false, size: QD.Metrics.compactControl)
                    PillDivider(axis: .horizontal)
                    HStack(spacing: 0) { stepButtons(size: QD.Metrics.compactControl) }
                        .contextMenu { stepMenu }
                    PillDivider(axis: .horizontal)
                    playbookButton
                    moreMenu
                    saveButton
                }
                .padding(.top, gap)
                .padding(.bottom, max(insets.bottom - 20, 6))
            }
        case .largeTall:
            // Grouped by how often each is used. The markers sit at the bottom, where the hand holding the
            // device can reach them; undo and steps in the middle; save and the menu up in the corner.
            HStack(spacing: 0) {
                fitArea(.largeTall)
                    .padding(.top, max(insets.top, 16))
                    .padding(.bottom, max(insets.bottom, 16))
                    .padding(.leading, max(insets.leading, 8))
                // Thickness lives inside the selected marker; undo/redo also answer two- and three-finger taps.
                // The markers sit in the lower third, where the thumb of the hand holding the device rests (not down in the corner).
                VStack(spacing: 12) {
                    ToolPill(axis: .vertical) {
                        saveButton
                        playbookButton
                        moreMenu
                    }
                    Spacer(minLength: 12)
                    ToolPill(axis: .vertical) { VStack(spacing: 0) { stepButtons(size: QD.Metrics.compactControl, axis: .vertical) } }
                        .contextMenu { stepMenu }
                    ToolPill(axis: .vertical) { historyButtons(includeClear: false) }
                    ToolPill(axis: .vertical) { markerSlots(.vertical, bottomUp: true) }
                    Spacer(minLength: 12).frame(maxHeight: 150)
                }
                .padding(.top, max(insets.top, 16))
                .padding(.bottom, max(insets.bottom, 16))
                .padding(.leading, 8)
                .padding(.trailing, max(insets.trailing, 10))
            }
        }
    }

    /// The glass menu, swipeable off the right edge. It also fades away while ink passes near it, so the coach
    /// can draw straight through that strip of court.
    private var tuckableStripMenu: some View {
        let faded = session.penNearFloatingMenu
        return stripMenu
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menuRect = $0 }
            .offset(x: menuTucked ? 140 : max(0, menuDrag))
            .opacity(menuTucked ? 0 : faded ? 0.12 : 1)
            .allowsHitTesting(!menuTucked && !faded)
            .animation(faded ? .easeOut(duration: 0.15) : .easeInOut(duration: 0.3).delay(0.35), value: faded)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { g in
                menuDrag = g.translation.width
            }.onEnded { g in
                let tuck = g.translation.width > 44 || g.predictedEndTranslation.width > 140
                setMenuTucked(tuck)
            })
            .accessibilityAction(named: "Hide menu") { setMenuTucked(true) }
    }

    /// A grabber at the screen edge: tap it or pull it left to bring the menu back.
    private var menuHandle: some View {
        Capsule()
            .fill(QD.textSecondary.opacity(0.6))
            .frame(width: 5, height: 46)
            .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 0.5))
            .frame(width: 32, height: 88, alignment: .trailing)
            .padding(.trailing, 4)
            .contentShape(Rectangle())
            .onTapGesture { setMenuTucked(false) }
            .gesture(DragGesture(minimumDistance: 8).onEnded { g in
                if g.translation.width < -16 { setMenuTucked(false) }
            })
            .accessibilityElement()
            .accessibilityLabel("Show menu")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { setMenuTucked(false) }
    }

    private func setMenuTucked(_ tucked: Bool) {
        if tucked { tuckTip.invalidate(reason: .actionPerformed) }
        withAnimation(QD.Motion.spring(QD.Motion.toolbar, reduceMotion: reduceMotion)) {
            menuTucked = tucked
            menuDrag = 0
        }
        if tucked { UIAccessibility.post(notification: .announcement, argument: "Menu hidden. Use the handle at the edge to show it.") }
    }

    /// First-run tips as small floating cards just above the tray. Unlike popovers they never block the court:
    /// a popover swallows the next touch to dismiss itself, which ate the first line of a coach's X.
    private var tipCards: some View {
        VStack(spacing: 8) {
            // On an empty board the "Draw a play" card already says this; the players tip waits for the first line.
            if let tip = tips.currentTip, arrangement == .foldedPortrait || !(tip is TuckMenuTip),
               !(tip is PlayersTip && session.drawing.strokes.isEmpty) {
                TipView(tip)
            }
        }
        .tipBackground(QD.elevated)
        .frame(maxWidth: 380)
        .padding(.horizontal, 16)
        .padding(.bottom, arrangement == .phoneLandscape ? 12 : arrangement == .largeTall ? 28 : 118)
    }

    /// Folded Duo: the menu as one floating glass column over the court's edge.
    private var stripMenu: some View {
        GlassEffectContainer {
            VStack(spacing: 4) {
                CourtSwitch(selection: courtBinding, axis: .vertical)
                rotateButton
                playButton
                playbookButton
                moreMenu
                saveButton
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 7)
            .glassEffect(.regular, in: Capsule())
        }
        .animation(QD.Motion.spring(QD.Motion.toolbar, reduceMotion: reduceMotion), value: session.courtMode)
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            CourtSwitch(selection: courtBinding)
            rotateButton
            Spacer(minLength: 8)
            playbookButton
            // On its own pill so it reads on any court style (white, wood, slate).
            HStack(spacing: 0) { historyButtons(includeClear: false) }
                .background(Capsule().fill(QD.elevated))
                .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
                .padding(.trailing, 4)
            moreMenu
            saveButton
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
    }

    /// Turns the half court a quarter turn (basket top ↔ basket left). Only shown with the half court.
    @ViewBuilder private var rotateButton: some View {
        if session.courtMode == .half {
            ToolIconButton(systemName: session.halfBasketLeft ? "rotate.right" : "rotate.left",
                           label: session.halfBasketLeft ? "Put basket at top" : "Put basket on left",
                           size: QD.Metrics.compactControl) {
                session.rotateHalfCourt()
            }
            .transition(.scale.combined(with: .opacity))
        }
    }

    private var courtBinding: Binding<CourtMode> {
        Binding(get: { session.courtMode }, set: { session.chooseCourt($0) })
    }

    // MARK: - Tools

    /// The marker tray: three markers and the eraser in molded slots, then the thickness switch.
    private func tray(_ axis: Axis) -> some View {
        ToolPill(axis: axis) { trayContents(axis) }
    }

    /// Markers, eraser and thickness switch, for any tray.
    /// Markers and eraser for the phone trays. Like everywhere else, tapping the marker already in hand opens its
    /// thickness (no separate switch).
    @ViewBuilder private func trayContents(_ axis: Axis) -> some View {
        markerSlots(axis)
    }

    /// Markers and eraser. Tapping the marker already in hand opens its thickness.
    /// `bottomUp` puts the first (most used) marker lowest, for a side rail.
    @ViewBuilder private func markerSlots(_ axis: Axis, bottomUp: Bool = false) -> some View {
        let inks = bottomUp ? Array(InkColor.allCases.reversed()) : InkColor.allCases
        let eraser = InstrumentSlot(kind: .eraser(dark: theme == .dark), label: "Eraser", selected: session.erasing,
                                    axis: axis) { session.erasing.toggle() }
        if bottomUp { eraser }
        ForEach(inks) { ink in
            let selected = !session.erasing && session.color == ink
            InstrumentSlot(kind: .marker(theme.color(for: ink)), label: "\(ink.accessibilityName) marker",
                           selected: selected, axis: axis) {
                if selected { thicknessFor = ink } else { session.selectColor(ink) }
            }
            .accessibilityValue(selected ? session.penWidth.label : "")
            .accessibilityHint(selected ? "Double-tap to change thickness." : "")
            .popover(isPresented: Binding(get: { thicknessFor == ink }, set: { if !$0 { thicknessFor = nil } }),
                     arrowEdge: axis == .vertical ? .trailing : .bottom) {
                ThicknessSwitch(width: $session.penWidth, axis: .horizontal, color: inkPreview)
                    .padding(10)
                    .presentationCompactAdaptation(.popover)
            }
        }
        if !bottomUp { eraser }
    }

    @ViewBuilder private func historyButtons(includeClear: Bool, size: CGFloat? = nil) -> some View {
        let size = size ?? QD.Metrics.compactControl
        ToolIconButton(systemName: "arrow.uturn.backward", label: "Undo", isEnabled: session.canUndo, size: size) {
            session.undo()
            undoTaps += 1
        }
        ToolIconButton(systemName: "arrow.uturn.forward", label: "Redo", isEnabled: session.canRedo, size: size) {
            session.redo()
            undoTaps += 1
        }
        if includeClear {
            ToolIconButton(systemName: "trash", label: "Clear board", isEnabled: !session.drawing.strokes.isEmpty, size: size) {
                session.clear()
                clearTaps += 1
            }
        }
    }

    // MARK: - First run

    /// A blank board says what to do, with two quick starts. Gone with the first stroke.
    @ViewBuilder private var emptyBoardCard: some View {
        if session.drawing.strokes.isEmpty, session.stepCount == 1, session.playback == nil, !showingWelcome {
            VStack(spacing: 10) {
                Text("Draw a play")
                    .font(.headline)
                    .foregroundStyle(QD.textPrimary)
                Text("Sloppy is fine: O’s, X’s and arrows snap clean.")
                    .font(.footnote)
                    .foregroundStyle(QD.textSecondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Menu {
                        ForEach(Formation.allCases) { f in
                            Button(f.name) { session.placeFormation(f, defense: formationDefense) }
                        }
                        Toggle(isOn: $formationDefense) { Label("Include Defense", systemImage: "xmark") }
                    } label: {
                        Label("Formation", systemImage: "person.3")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    Button { request(.sample) } label: {
                        Label("Sample Play", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
                .tint(QD.accent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: 320)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private var playbookButton: some View {
        ToolIconButton(systemName: "books.vertical", label: "Playbook", size: QD.Metrics.compactControl) {
            showingPlays = true
        }
    }

    // MARK: - Steps

    private func stepButtons(size: CGFloat, axis: Axis = .horizontal) -> some View {
        StepButtons(index: session.currentStep, count: session.stepCount, size: size, axis: axis,
                    onPrevious: { goToStep(session.currentStep - 1) },
                    onNext: { goToStep(session.currentStep + 1) },
                    onAdd: { addStep() },
                    onGo: { goToStep($0) },
                    onPlay: { play() })
    }

    /// Renders the play (every step, animated) to an MP4 and opens the share sheet.
    private func shareVideo() {
        guard videoTask == nil else { return }
        let steps = session.allSteps, mode = session.courtMode, left = session.halfBasketLeft
        let name = session.activePlayName
        videoProgress = 0
        videoTask = Task {
            defer { videoTask = nil; videoProgress = nil }
            do {
                let url = try await PlayVideoExporter.export(steps: steps, mode: mode, halfBasketLeft: left, name: name) { p in
                    videoProgress = p
                }
                sharing = ShareItem(videoURL: url, title: name ?? "Quick Draw play")
            } catch is CancellationError {
            } catch {
                showFlash("Couldn’t make the video", symbol: "exclamationmark.triangle")
            }
        }
    }

    @ViewBuilder private var videoProgressBadge: some View {
        if let p = videoProgress {
            HStack(spacing: 12) {
                ProgressView(value: p).frame(width: 120).tint(QD.accent)
                Text("Making video…")
                    .font(QD.Typeface.badge)
                    .foregroundStyle(QD.textPrimary)
                Button("Cancel") { videoTask?.cancel() }
                    .font(QD.Typeface.badge)
                    .tint(QD.accent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Capsule().fill(.regularMaterial))
            .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    private func play() {
        thicknessFor = nil
        withAnimation(.easeInOut(duration: 0.25)) { session.play() }
    }

    private func stopPlaying() {
        withAnimation(.easeInOut(duration: 0.25)) { session.stopPlayback() }
    }

    /// ▶ for layouts whose step pill has no room for it (the folded Duo's glass menu).
    @ViewBuilder private var playButton: some View {
        if session.stepCount > 1 {
            ToolIconButton(systemName: "play.fill", label: "Play the play", size: QD.Metrics.compactControl) { play() }
                .foregroundStyle(QD.accent)
        }
    }

    /// While the play runs: tap the board to pause or resume; a bar to scrub, see the step, and close.
    @ViewBuilder private var playbackOverlay: some View {
        if let pb = session.playback {
            ZStack(alignment: .bottom) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { session.togglePlaybackPaused() }
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    ToolIconButton(systemName: "xmark", label: "Close", size: QD.Metrics.compactControl) { stopPlaying() }
                    ToolIconButton(systemName: pb.paused ? (pb.time >= pb.duration ? "arrow.counterclockwise" : "play.fill")
                                                         : "pause.fill",
                                   label: pb.paused ? "Play" : "Pause", size: QD.Metrics.compactControl) {
                        session.togglePlaybackPaused()
                    }
                    Slider(value: Binding(get: { pb.time }, set: { session.seekPlayback(to: $0) }),
                           in: 0...max(pb.duration, 0.01))
                        .tint(QD.accent)
                        .frame(minWidth: 120)
                        .accessibilityLabel("Play position")
                    Text("Step \(pb.step + 1) of \(session.stepCount)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(QD.textPrimary)
                        .fixedSize()
                    Button { session.togglePlaybackSpeed() } label: {
                        Text(session.playbackSlow ? "½×" : "1×")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(session.playbackSlow ? QD.accent : QD.textPrimary)
                            .frame(width: QD.Metrics.compactControl, height: QD.Metrics.compactControl)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(session.playbackSlow ? "Half speed" : "Normal speed")
                    .accessibilityHint("Switches between normal and half speed.")
                    ToolIconButton(systemName: "square.and.arrow.up", label: "Share as video",
                                   isEnabled: videoTask == nil, size: QD.Metrics.compactControl) { shareVideo() }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
                .frame(maxWidth: 560)
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
            .transition(.opacity)
        }
    }

    /// Press and hold any step control: manage steps in one place.
    @ViewBuilder private var stepMenu: some View {
        if session.stepCount > 1 {
            Button { play() } label: { Label("Play", systemImage: "play.fill") }
            Button { shareVideo() } label: { Label("Share as Video", systemImage: "play.rectangle") }
        }
        Button { addStep() } label: { Label("Next Step", systemImage: "plus") }
        Button { changeStep { session.duplicateCurrentStep() } } label: {
            Label("Duplicate This Step", systemImage: "plus.square.on.square")
        }
        if session.stepCount > 1 {
            Menu {
                ForEach(0..<session.stepCount, id: \.self) { i in
                    Button { goToStep(i) } label: {
                        if i == session.currentStep { Label("Step \(i + 1)", systemImage: "checkmark") } else { Text("Step \(i + 1)") }
                    }
                }
            } label: { Label("Go to Step", systemImage: "list.number") }
            Button(role: .destructive) { changeStep { session.deleteCurrentStep() } } label: {
                Label("Delete This Step", systemImage: "trash")
            }
        }
    }

    /// Undo and redo on their own small pill, for the folded Duo's bottom row.
    private var undoPill: some View {
        HStack(spacing: 0) { historyButtons(includeClear: false) }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(Capsule().fill(QD.elevated))
            .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }

    private var stepPill: some View {
        // The folded Duo's row is tight: its ▶ lives in the glass menu instead.
        StepPill(index: session.currentStep, count: session.stepCount,
                 onPrevious: { goToStep(session.currentStep - 1) },
                 onNext: { goToStep(session.currentStep + 1) },
                 onAdd: { addStep() },
                 onGo: { goToStep($0) },
                 onPlay: arrangement == .foldedPortrait ? nil : { play() })
            .contextMenu { stepMenu }
    }

    private func goToStep(_ i: Int) {
        changeStep { session.goToStep(i) }
    }

    /// Every step change says where you are: "Step 2 of 4" flashes on the board (and is announced).
    private func changeStep(_ body: () -> Void) {
        withAnimation(.snappy(duration: 0.2)) { body() }
        stepTaps += 1
        let text = "Step \(session.currentStep + 1) of \(session.stepCount)"
        showFlash(text, symbol: "square.stack")
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func showFlash(_ text: String, symbol: String) {
        withAnimation(.snappy(duration: 0.15)) { flash = Flash(text: text, symbol: symbol) }
        let shown = flash
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if flash == shown { withAnimation(.easeOut(duration: 0.25)) { flash = nil } }
        }
    }

    private func addStep() {
        stepsTip.invalidate(reason: .actionPerformed)
        changeStep { session.addStep() }
    }

    // MARK: - Saving

    /// Save: updates the play on the board, or asks for a name the first time. Shows a check once saved.
    private var saveButton: some View {
        let saved = session.activePlayID != nil && !session.isDirty
        return Button(action: saveTapped) {
            Image(systemName: saved ? "checkmark" : "square.and.arrow.down")
                .font(.system(size: 16, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(QD.accent))
                .shadow(color: QD.accent.opacity(0.35), radius: 6, y: 2)
                .frame(width: QD.Metrics.compactControl, height: QD.Metrics.compactControl)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(saved ? "Saved" : "Save play")
        .accessibilityValue(session.activePlayName ?? "")
    }

    private func saveTapped() {
        saveTip.invalidate(reason: .actionPerformed)
        if session.activePlayID != nil {
            commitSave(name: nil, asNew: false)
        } else {
            draftName = PlayNaming.defaultName(for: Date())
            namingSave = .first
        }
    }

    private func commitSave(name: String?, asNew: Bool) {
        namingSave = nil
        guard let play = try? session.save(in: modelContext, name: name, asNew: asNew) else { return }
        saveTaps += 1
        UIAccessibility.post(notification: .announcement, argument: "Saved \(play.name)")
        withAnimation(QD.Motion.spring(QD.Motion.toolbar, reduceMotion: reduceMotion)) { savedToast = "Saved “\(play.name)”" }
        let shown = savedToast
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if savedToast == shown { withAnimation(.easeOut(duration: 0.25)) { savedToast = nil } }
        }
    }

    /// "Undo" / "Redo" flashed in the middle of the board after a finger-tap gesture.
    @ViewBuilder private var historyFlashBadge: some View {
        if let flash {
            Label(flash.text, systemImage: flash.symbol)
                .id(flash.id)
                .font(QD.Typeface.badge)
                .foregroundStyle(QD.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(.regularMaterial))
                .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var savedBadge: some View {
        if let text = savedToast {
            Label(text, systemImage: "checkmark.circle.fill")
                .font(QD.Typeface.badge)
                .foregroundStyle(QD.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(QD.elevated))
                .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                .padding(.top, 60)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

        /// Exports a play as PNGs, one per step (what the board shows, light palette), and opens the share sheet.
    private func share(_ steps: [PKDrawing], mode: CourtMode, name: String?) {
        let title = name ?? "Quick Draw play"
        let images = steps.enumerated().map { i, drawing in
            PlayExporter.image(canonical: drawing, mode: mode, halfBasketLeft: session.halfBasketLeft,
                               name: steps.count > 1 ? "\(title) · Step \(i + 1) of \(steps.count)" : name)
        }
        let item = ShareItem(images: images, title: title)
        // Let a closing sheet finish before presenting the next one.
        DispatchQueue.main.asyncAfter(deadline: .now() + (showingPlays ? 0.45 : 0)) { sharing = item }
    }

    /// Runs an action that replaces the board, confirming first if there are unsaved changes.
    private func request(_ action: DiscardAction) {
        if session.isDirty { pendingDiscard = action } else { perform(action) }
    }

    private func perform(_ action: DiscardAction) {
        switch action {
        case .newDrawing:
            session.newDrawing()
            UIAccessibility.post(notification: .announcement, argument: "New drawing")
        case .open(let play): session.open(play)
        case .sample:
            session.loadSample()
            UIAccessibility.post(notification: .announcement, argument: "Sample play. Tap play to watch it.")
        }
    }

    private var namingBinding: Binding<Bool> {
        Binding(get: { namingSave != nil }, set: { if !$0 { namingSave = nil } })
    }

    private var discardBinding: Binding<Bool> {
        Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } })
    }

    // MARK: - Secondary actions

    private var moreMenu: some View {
        Menu {
            Section(session.activePlayName ?? "Unsaved Drawing") {
                Button { showingPlays = true } label: { Label("Playbook", systemImage: "rectangle.on.rectangle.angled") }
                Button { request(.newDrawing) } label: { Label("New Drawing", systemImage: "square.and.pencil") }
                Button {
                    share(session.allSteps, mode: session.courtMode, name: session.activePlayName)
                } label: { Label(session.stepCount > 1 ? "Share Images" : "Share Image", systemImage: "square.and.arrow.up") }
                .disabled(session.allSteps.allSatisfy { $0.strokes.isEmpty })
                Button { shareVideo() } label: { Label("Share as Video", systemImage: "play.rectangle") }
                    .disabled(session.allSteps.allSatisfy { $0.strokes.isEmpty } || videoTask != nil)
                if session.activePlayID != nil {
                    Button {
                        draftName = PlayNaming.duplicateName(of: session.activePlayName ?? "Play")
                        namingSave = .asNew
                    } label: { Label("Save as New Play", systemImage: "plus.square.on.square") }
                }
            }
            if session.stepCount > 1 {
                Button(role: .destructive) {
                    changeStep { session.deleteCurrentStep() }
                } label: {
                    Label("Delete Step \(session.currentStep + 1)", systemImage: "minus.square")
                }
            }
            Section {
                Menu {
                    ForEach(Formation.allCases) { f in
                        Button(f.name) { session.placeFormation(f, defense: formationDefense) }
                    }
                    Toggle(isOn: $formationDefense) { Label("Include Defense", systemImage: "xmark") }
                } label: { Label("Start From a Formation", systemImage: "person.3") }
                Button { session.mirrorPlay() } label: { Label("Mirror Play", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                    .disabled(session.allSteps.allSatisfy { $0.strokes.isEmpty })
                Button { session.clearLines() } label: { Label("Clear Lines, Keep Players", systemImage: "scribble") }
                    .disabled(session.drawing.strokes.isEmpty)
                Button(role: .destructive) {
                    session.clear()
                    clearTaps += 1
                } label: {
                    Label("Clear Board", systemImage: "trash")
                }
                .disabled(session.drawing.strokes.isEmpty)
            }
            Picker(selection: $courtStyle) {
                ForEach(CourtStyle.allCases) { Label($0.label, systemImage: $0.systemImage).tag($0) }
            } label: {
                Label("Court Style", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)
            if courtStyle == .classic {
                // Hardwood and Chalkboard pick their own light/dark.
                Picker(selection: $appearance) {
                    ForEach(AppearanceSetting.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .pickerStyle(.menu)
            }
            Button { showingWelcome = true } label: { Label("Welcome & Tips", systemImage: "questionmark.circle") }
            Toggle(isOn: $session.autoClean) {
                Label("Clean Up Shapes", systemImage: "wand.and.stars")
            }
            #if DEBUG
            Section("Debug") {
                Toggle("Simulate Folded Phone", isOn: $simulateFold)
            }
            #endif
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(QD.textPrimary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(QD.elevated))
                .overlay(Circle().strokeBorder(QD.hairline, lineWidth: 0.5))
                .frame(width: QD.Metrics.compactControl, height: QD.Metrics.compactControl)
                .contentShape(Circle())
        }
        .accessibilityLabel("More")
    }

    @ViewBuilder private var offscreenBadge: some View {
        if session.courtMode == .half, session.hiddenMarks > 0 {
            Button { session.chooseCourt(.full) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                    Text("\(session.hiddenMarks) more on full court")
                }
                .font(QD.Typeface.badge)
                .foregroundStyle(QD.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(QD.elevated))
                .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            }
            .buttonStyle(PressableStyle())
            .transition(.opacity)
        }
    }
}
