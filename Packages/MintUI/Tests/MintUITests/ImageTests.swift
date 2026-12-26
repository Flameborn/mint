import AppKit
import MintCore
@testable import MintUI
import Testing

@MainActor @Suite(.serialized)
struct ImageTests {
    /// A picture with a line of text, on a clear ground if there is no colour for it.
    static func picture(_ text: String, color: NSColor = .black, ground: NSColor? = .white) -> CGImage {
        let context = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        if let ground { ground.setFill(); NSRect(x: 0, y: 0, width: 600, height: 120).fill() }
        (text as NSString).draw(at: NSPoint(x: 20, y: 35), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: color])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private func write(_ picture: CGImage, to folder: URL) throws {
        let png = try #require(NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]))
        let name = Data("sign.png".utf8).base64EncodedString()
        try Data("\u{1b}]1337;File=name=\(name);inline=1:\(png.base64EncodedString())\u{7}\n".utf8).write(to: folder.appendingPathComponent("sign"))
    }

    @Test func toldInTheirPlaceAndRecognised() async throws {
        try await LiveSession.run { live in
            try write(Self.picture("Platform nine closed"), to: live.home)
            live.session.recognizeImage()
            #expect(live.said.last == "No image here")
            #expect(live.session.run("echo before; cat sign; echo after") == nil)
            try await live.wait("the image") { live.said.contains("after") }
            let title = "Image, sign.png, 600 by 120"
            let order = live.said.filter { ["before", title, "after"].contains($0) }
            #expect(order == ["before", title, "after"], "\(live.said)")

            // Behind the output, without moving there first.
            live.session.recognizeImage()
            try await live.wait("the text", seconds: 40) { live.said.contains("Platform nine closed") }
            let from = try #require(live.said.lastIndex(of: "Recognising"))
            #expect(live.said[from + 1] == title && live.said.contains("Text:"))

            // Up to it, line by line.
            _ = live.session.review.moveToTop()
            var lines = [live.session.review.line()]
            while let line = Optional(live.session.review.moveLine(1)), !line.hasPrefix("Bottom") { lines.append(line) }
            let place = try #require(lines.firstIndex(of: title), "\(lines)")
            #expect(lines[place + 1].hasPrefix("image, line 2 of ") && lines.contains("after"))
            _ = live.session.review.moveToTop()
            #expect(live.session.imageAtReview == nil && live.session.review.linesToEnd().filter { $0 == title }.count == 1)
            for _ in 0...place { _ = live.session.review.moveLine(1) }
            #expect(live.session.imageAtReview?.name == "sign.png")
        }
    }

    @Test func notToldWhenOutputIsNotRead() async throws {
        var s = MintSettings()
        s.speaksOutput = false
        let live = try LiveSession(s)
        defer { live.close() }
        try write(Self.picture("Quiet"), to: live.home)
        try await Task.sleep(for: .seconds(1))
        #expect(live.session.run("cat sign") == nil)
        try await live.wait("the image") { live.session.imageAtReview != nil }
        try await Task.sleep(for: .milliseconds(500))
        #expect(!live.said.contains { $0.hasPrefix("Image") })
    }

    /// Black or white letters without a ground.
    @Test func clearGrounds() async throws {
        for color in [NSColor.black, .white] {
            #expect(try await PictureReader.read(Self.picture("Wet paint", color: color, ground: nil)).lines == ["Wet paint"])
        }
        #expect(try await PictureReader.read(Self.picture("")).lines.isEmpty)
    }

    /// The window really shows it, the right way up.
    @Test func drawn() async throws {
        try await LiveSession.run { live in
            let picture = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            picture.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            picture.fill(CGRect(x: 0, y: 100, width: 200, height: 100))
            picture.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            picture.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
            try write(picture.makeImage()!, to: live.home)
            #expect(live.session.run("clear; cat sign") == nil)
            try await live.wait("the image") { live.said.contains("Image, sign.png, 200 by 200") }
            let view = live.window.terminal
            view.redrawAll()
            let shot = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: shot)
            let scale = CGFloat(shot.pixelsWide) / view.bounds.width
            var rows: [String] = []
            for y in stride(from: 0, to: shot.pixelsHigh, by: 2) {
                guard let color = shot.colorAt(x: Int(12 * scale), y: y)?.usingColorSpace(.sRGB) else { continue }
                let name = color.redComponent > 0.8 && color.blueComponent < 0.3 ? "red" : color.blueComponent > 0.8 && color.redComponent < 0.3 ? "blue" : ""
                if !name.isEmpty, rows.last != name { rows.append(name) }
            }
            #expect(rows == ["red", "blue"])
        }
    }
}
