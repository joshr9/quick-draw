import AVFoundation
import PencilKit
import QuickDrawCore
import UIKit

/// The play as an MP4: the same animation as ▶ Play, framed like a shared image (light court, the play's name and
/// step in the caption bar). 30 fps, about 1280 px on the court's long edge.
enum PlayVideoExporter {
    enum ExportError: Error { case cannotWrite }

    static let fps: Int32 = 30
    static let longEdge: CGFloat = 1280

    /// Writes the video to a temporary file and returns its URL. `progress` is called on the main actor (0…1).
    static func export(steps: [PKDrawing], mode: CourtMode, halfBasketLeft: Bool, name: String?,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let animation = PlayAnimation(steps: steps)
        let title = name?.isEmpty == false ? name! : "Quick Draw play"
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).mp4")
        try? FileManager.default.removeItem(at: url)

        func caption(_ step: Int) -> String {
            steps.count > 1 ? "\(title) · Step \(step + 1) of \(steps.count)" : title
        }
        let first = PlayExporter.image(canonical: animation.frame(at: 0).drawing, mode: mode, halfBasketLeft: halfBasketLeft,
                                       name: caption(0), longEdge: longEdge)
        let size = first.size

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw ExportError.cannotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ExportError.cannotWrite }
        writer.startSession(atSourceTime: .zero)

        let frameCount = Int((animation.duration * Double(fps)).rounded(.up)) + 1
        for i in 0..<frameCount {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            let t = Double(i) / Double(fps)
            let frame = animation.frame(at: t)
            let image = PlayExporter.image(canonical: frame.drawing, mode: mode, halfBasketLeft: halfBasketLeft,
                                           name: caption(frame.step), longEdge: longEdge)
            guard let buffer = pixelBuffer(from: image, pool: adaptor.pixelBufferPool, size: size) else {
                throw ExportError.cannotWrite
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
            if i % 6 == 0 { await progress(Double(i) / Double(frameCount)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ExportError.cannotWrite }
        await progress(1)
        return url
    }

    private static func pixelBuffer(from image: UIImage, pool: CVPixelBufferPool?, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        if buffer == nil {
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &buffer)
        }
        guard let buffer, let cg = image.cgImage else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        return buffer
    }
}
