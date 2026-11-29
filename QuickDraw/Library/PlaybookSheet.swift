import QuickDrawCore
import SwiftData
import SwiftUI

/// The playbook: every saved play as a card, newest first. Tap to open; long-press for rename, duplicate and
/// delete. Searchable by name.
struct PlaybookSheet: View {
    /// Opens a play (the caller confirms discarding unsaved changes).
    let onOpen: (Play) -> Void
    /// Starts a clean board.
    let onNewDrawing: () -> Void
    let activePlayID: UUID?
    /// Shares a play as an image.
    let onShare: (Play) -> Void
    let onDeleted: (UUID) -> Void
    let onRenamed: (UUID, String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Play.modifiedAt, order: .reverse) private var plays: [Play]
    @State private var search = ""
    @State private var pendingDelete: Play?
    @State private var renaming: Play?
    @State private var newName = ""
    @State private var duplicated = 0
    @State private var deleted = 0

    private var theme: BoardTheme { BoardTheme(colorScheme) }

    private var shown: [Play] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? plays : plays.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            content
                .background(QD.background.ignoresSafeArea())
                .navigationTitle("Playbook")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { onNewDrawing() } label: { Label("New Drawing", systemImage: "square.and.pencil") }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
                .confirmationDialog("Delete “\(pendingDelete?.name ?? "")”?", isPresented: deleteBinding,
                                    titleVisibility: .visible) {
                    Button("Delete Play", role: .destructive) { confirmDelete() }
                } message: {
                    Text("This can’t be undone.")
                }
                .alert("Rename Play", isPresented: renameBinding) {
                    TextField("Name", text: $newName)
                    Button("Cancel", role: .cancel) { renaming = nil }
                    Button("Rename") { commitRename() }
                }
                .sensoryFeedback(.success, trigger: duplicated)
                .sensoryFeedback(.impact(weight: .medium), trigger: deleted)
        }
        .presentationSizing(.page)
    }

    @ViewBuilder private var content: some View {
        if plays.isEmpty {
            ContentUnavailableView {
                Label("No Plays Yet", systemImage: "rectangle.on.rectangle.angled")
            } description: {
                Text("Draw a play and tap Save. It’ll be here, ready for the next timeout.")
            } actions: {
                Button("Draw a Play") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ScrollView {
                if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                        .padding(.top, 40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 260), spacing: 16)], spacing: 20) {
                    ForEach(shown) { play in
                        PlayCard(play: play, image: PlayThumbnail.cached(for: play, theme: theme),
                                 isOnBoard: play.id == activePlayID) {
                            onOpen(play)
                        }
                        .contextMenu {
                            Button { onOpen(play) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                            Button { startRename(play) } label: { Label("Rename", systemImage: "pencil") }
                            Button { duplicate(play) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button { onShare(play) } label: { Label("Share Image", systemImage: "square.and.arrow.up") }
                            Divider()
                            Button(role: .destructive) { pendingDelete = play } label: { Label("Delete", systemImage: "trash") }
                        } preview: {
                            Image(uiImage: PlayThumbnail.cached(for: play, theme: theme))
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 360)
                        }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .animation(QD.Motion.spring(QD.Motion.toolbar, reduceMotion: reduceMotion), value: shown.map(\.id))
            }
            .searchable(text: $search, prompt: "Search plays")
        }
    }

    // MARK: - Actions

    private func startRename(_ play: Play) {
        newName = play.name
        renaming = play
    }

    private func commitRename() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let play = renaming, !name.isEmpty, name != play.name {
            play.name = name
            play.modifiedAt = Date()
            try? context.save()
            onRenamed(play.id, name)
        }
        renaming = nil
    }

    private func duplicate(_ play: Play) {
        let copy = Play(name: PlayNaming.duplicateName(of: play.name), courtType: play.courtType,
                        steps: play.steps, thumbnailPNG: play.thumbnailPNG)
        context.insert(copy)
        try? context.save()
        duplicated += 1
    }

    private func confirmDelete() {
        if let play = pendingDelete {
            let id = play.id
            context.delete(play)
            try? context.save()
            onDeleted(id)
            deleted += 1
        }
        pendingDelete = nil
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
}

/// One play in the playbook: the court picture with its name and when it was last changed.
struct PlayCard: View {
    let play: Play
    let image: UIImage
    let isOnBoard: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(image.size, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isOnBoard ? QD.accent : QD.hairline, lineWidth: isOnBoard ? 2 : 0.75))
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                    .overlay(alignment: .bottomTrailing) {
                        let steps = play.stepCount
                        if steps > 1 {
                            Label("\(steps) steps", systemImage: "square.stack")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(QD.textPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(QD.elevated))
                                .overlay(Capsule().strokeBorder(QD.hairline, lineWidth: 0.5))
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if isOnBoard {
                            Text("On Board")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(QD.accent))
                                .padding(8)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(play.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(QD.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(play.modifiedAt, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(QD.textSecondary)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(play.name + (play.stepCount > 1 ? ", \(play.stepCount) steps" : "") + (isOnBoard ? ", on board" : ""))
        .accessibilityHint("Opens this play. Touch and hold for more options.")
    }
}
