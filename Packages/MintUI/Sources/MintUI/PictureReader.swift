import CoreGraphics
import Vision

/// What is in a picture, found on this Mac by macOS: its text, and in a few words what it shows.
struct PictureContent: Sendable, Equatable {
    var lines: [String] = []
    /// "document, cat", in English: macOS knows no other names for them.
    var subjects: [String] = []
}

enum PictureReader {
    @concurrent static func read(_ picture: CGImage) async throws -> PictureContent {
        // Letters on a transparent ground are black or white; one of the two grounds shows them.
        var last: (any Error)?, isRead = false
        var result = PictureContent()
        for white in picture.alphaInfo == .none ? [true] : [true, false] {
            guard let image = onGround(picture, white: white) else { continue }
            do {
                var request = RecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                result.lines = try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }
                isRead = true
            } catch { last = error }
            if result.subjects.isEmpty, let found = try? await ClassifyImageRequest().perform(on: image) {
                result.subjects = found.filter { $0.hasMinimumPrecision(0.8, forRecall: 0.1) }.sorted { $0.confidence > $1.confidence }.prefix(4)
                    .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
            }
            if !result.lines.isEmpty { break }
        }
        if !isRead, let last { throw last }
        return result
    }

    private static func onGround(_ picture: CGImage, white: Bool) -> CGImage? {
        // Text in very small pictures is found only when they are larger.
        let scale = max(1, min(4, 200 / max(1, min(picture.width, picture.height))))
        let area = CGRect(x: 0, y: 0, width: picture.width * scale, height: picture.height * scale)
        guard area.width * area.height < 200_000_000,
              let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(gray: white ? 1 : 0, alpha: 1)
        context.fill(area)
        context.interpolationQuality = .high
        context.draw(picture, in: area)
        return context.makeImage()
    }
}
