import SwiftUI
import TipKit

/// First-run hints for the features a coach can't discover by looking: player cleanup, saving, and tucking the
/// folded Duo's menu. Each shows once and goes away for good when dismissed or when the coach does the thing.
enum QDTips {
    /// Donated on every edit the coach makes to the board.
    static let drew = Tips.Event(id: "drewOnBoard")

    static func configure() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    static func didDraw() {
        Task { await drew.donate() }
    }
}

struct PlayersTip: Tip {
    var title: Text { Text("Draw your players") }
    var message: Text? { Text("Draw a small O or X and it snaps to a clean marker. Tap inside an O to number it, just outside to give it the ball.") }
    var image: Image? { Image(systemName: "person.2") }
}

struct SaveTip: Tip {
    var title: Text { Text("Keep this play") }
    var message: Text? { Text("Tap Save to name it and add it to your playbook. The board also keeps itself as you draw.") }
    var image: Image? { Image(systemName: "square.and.arrow.down") }
    var rules: [Rule] {
        #Rule(QDTips.drew) { $0.donations.count >= 6 }
    }
}

struct TuckMenuTip: Tip {
    var title: Text { Text("More court") }
    var message: Text? { Text("Swipe this menu to the right to tuck it away. Tap the handle at the edge to bring it back.") }
    var image: Image? { Image(systemName: "arrow.right.to.line") }
    var rules: [Rule] {
        #Rule(QDTips.drew) { $0.donations.count >= 2 }
    }
}

struct StepsTip: Tip {
    var title: Text { Text("Run the play") }
    var message: Text? { Text("Tap Next step to start the next action. Players move to the end of their lines and the lines clear. Press and hold it to duplicate or delete a step.") }
    var image: Image? { Image(systemName: "square.stack") }
    var rules: [Rule] {
        #Rule(QDTips.drew) { $0.donations.count >= 10 }
    }
}

struct GesturesTip: Tip {
    var title: Text { Text("Undo with two fingers") }
    var message: Text? { Text("Tap the board with two fingers to undo, three to redo. Tap your marker again to change its thickness.") }
    var image: Image? { Image(systemName: "hand.tap") }
    var rules: [Rule] {
        #Rule(QDTips.drew) { $0.donations.count >= 3 }
    }
}
