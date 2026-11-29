import LinkPresentation
import SwiftUI
import UIKit

/// Play images ready to share, one per step (identifiable so it can drive `.sheet(item:)`).
struct ShareItem: Identifiable {
    let id = UUID()
    var images: [UIImage] = []
    /// A play video (shared instead of images when set).
    var videoURL: URL? = nil
    let title: String
}

/// The system share sheet (Messages, AirDrop, Save Image, Files…). Shares the image itself, so Save Image and
/// Messages work, with a preview and the play's name in the header.
struct ShareSheet: UIViewControllerRepresentable {
    let item: ShareItem

    func makeUIViewController(context: Context) -> UIActivityViewController {
        if let url = item.videoURL {
            return UIActivityViewController(activityItems: [url], applicationActivities: nil)
        }
        return UIActivityViewController(activityItems: item.images.map { PlayImageSource(image: $0, title: item.title) },
                                        applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class PlayImageSource: NSObject, UIActivityItemSource {
    let image: UIImage
    let title: String
    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { image }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { image }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String { title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        metadata.iconProvider = NSItemProvider(object: image)
        return metadata
    }
}
