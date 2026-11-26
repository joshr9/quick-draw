import Foundation
import Testing
@testable import QuickDrawCore

@Suite struct ScratchpadStoreTests {
    private func makeStore() -> ScratchpadStore {
        ScratchpadStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("scratchpad-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func emptyUntilSomethingIsSaved() {
        #expect(makeStore().load() == nil)
    }

    @Test func roundTripsDrawingBytesAndState() throws {
        let store = makeStore()
        let data = Data((0..<4096).map { UInt8($0 % 251) })
        let state = ScratchpadState(activePlayID: UUID(), activePlayName: "Horns", isDirty: true)
        try store.save(state: state, drawingData: data)
        let loaded = try #require(store.load())
        #expect(loaded.drawingData == data)
        #expect(loaded.state == state)
    }

    @Test func survivesAKillBetweenTheTwoWrites() throws {
        // Simulate: the drawing was written, the app died before state.json was.
        let store = makeStore()
        let first = ScratchpadState(activePlayID: UUID(), activePlayName: "Box", isDirty: false)
        try store.save(state: first, drawingData: Data([1, 2, 3]))
        try Data([4, 5, 6, 7]).write(to: store.directory.appendingPathComponent("drawing.pkdrawing"), options: .atomic)
        let loaded = try #require(store.load())
        #expect(loaded.drawingData == Data([4, 5, 6, 7]))
        #expect(loaded.state == first)
    }

    @Test func missingOrCorruptStateStillRecoversTheDrawing() throws {
        let store = makeStore()
        try store.save(state: ScratchpadState(), drawingData: Data([9, 9]))
        try Data("not json".utf8).write(to: store.directory.appendingPathComponent("state.json"))
        let loaded = try #require(store.load())
        #expect(loaded.drawingData == Data([9, 9]))
        #expect(loaded.state.activePlayID == nil)
        #expect(loaded.state.isDirty)
    }

    @Test func clearForgetsTheBoard() throws {
        let store = makeStore()
        try store.save(state: ScratchpadState(), drawingData: Data([1]))
        store.clear()
        #expect(store.load() == nil)
    }

    @Test func defaultPlayName() {
        let date = ISO8601DateFormatter().date(from: "2026-11-25T15:42:00Z")!
        let name = PlayNaming.defaultName(for: date, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(name == "Play – Nov 25, 3:42 PM")
        #expect(PlayNaming.duplicateName(of: "Horns") == "Horns copy")
    }
}
