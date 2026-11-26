import LinkPresentation
import SwiftUI
import UIKit

/// A play image ready to share (identifiable so it can drive `.sheet(item:)`).
struct ShareItem: Identifiable {
    let id = UUID()
    let image: UIImage
    let title: String
}

/// The system share sheet (Messages, AirDrop, Save Image, Files…). Shares the image itself, so Save Image and
/// Messages work, with a preview and the play's name in the header.
struct ShareSheet: UIViewControllerRepresentable {
    let item: ShareItem

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [PlayImageSource(item: item)], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class PlayImageSource: NSObject, UIActivityItemSource {
    let item: ShareItem
    init(item: ShareItem) { self.item = item }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { item.image }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { item.image }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String { item.title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = item.title
        metadata.imageProvider = NSItemProvider(object: item.image)
        metadata.iconProvider = NSItemProvider(object: item.image)
        return metadata
    }
}
