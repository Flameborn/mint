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

    /// The window moves it on by itself, and it is told once.
    @Test func animationsPlay() async throws {
        try await LiveSession.run { live in
            let data = NSMutableData(), target = try #require(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 2, nil))
            CGImageDestinationSetProperties(target, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for ground in [NSColor.red, .blue] {
                CGImageDestinationAddImage(target, Self.picture("", ground: ground), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
            }
            #expect(CGImageDestinationFinalize(target))
            try Data("\u{1b}]1337;File=inline=1:\((data as Data).base64EncodedString())\u{7}\n".utf8).write(to: live.home.appendingPathComponent("film"))
            var isBlue: Bool? {
                guard let image = live.session.engine.images.first, let picture = live.session.engine.picture(image.id) else { return nil }
                return NSBitmapImageRep(cgImage: picture).colorAt(x: 5, y: 5).map { $0.blueComponent > $0.redComponent }
            }
            #expect(live.session.run("cat film; echo after") == nil)
            try await live.wait("the image") { live.said.contains("after") }
            // Nobody sees this window.
            try await Task.sleep(for: .milliseconds(200))
            #expect(isBlue == false)
            TerminalView.playsUnseen = true
            defer { TerminalView.playsUnseen = false }
            live.window.terminal.redrawAll()
            for color in [true, false, true] { try await live.wait("the next picture") { isBlue == color } }
            #expect(live.said.filter { $0 == "Animated image, 600 by 120" }.count == 1, "\(live.said)")
        }
    }

    /// Characters that the font joins stay in their cells, whatever the width of the font's own.
    @Test func ligatures() {
        let times = CTFontCreateWithName("Hoefler Text" as CFString, 20, nil), menlo = CTFontCreateWithName("Menlo" as CFString, 13, nil), shaper = TextShaper()
        #expect(shaper.glyphs(of: "fi", times).count == 1)
        let plain = shaper.glyphs(of: "a->b", menlo)
        #expect(plain.map(\.cell) == [0, 1, 2, 3] && plain.allSatisfy { abs($0.shift.x) < 0.01 && $0.shift.y == 0 })
        #expect(shaper.glyphs(of: "a->b", menlo) == plain)
    }

    /// With and without ligatures a font without any looks the same.
    @Test func ligaturesDrawTheSame() async throws {
        try await LiveSession.run { live in
            #expect(live.session.run("clear; printf 'plain a->b != c \\e[1mbold\\e[0m caf\u{e9} \u{4f60}x\\n'") == nil)
            try await live.wait("the text") { live.said.contains { $0.contains("bold") } }
            let view = live.window.terminal
            @MainActor func shot() throws -> Data {
                view.redrawAll()
                let shot = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: shot)
                return try #require(shot.tiffRepresentation)
            }
            let before = try shot()
            var s = MintSettings()
            s.usesLigatures = true
            view.apply(s)
            #expect(try shot() == before)
        }
    }

    /// The foot of an L is at the bottom of its own cell, also behind a letter that is drawn in another way.
    @Test func lettersStandInTheirCells() async throws {
        try await LiveSession.run { live in
            #expect(live.session.run("PS1=; clear; printf '\\n\\n\u{e9} L\\n'") == nil)
            try await live.wait("the text") { live.session.engine.snapshot().rows[2].trimmedText == "\u{e9} L" }
            for joined in [false, true] {
                var s = MintSettings()
                s.usesLigatures = joined
                let view = live.window.terminal
                view.apply(s)
                view.redrawAll()
                let shot = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: shot)
                let scale = CGFloat(shot.pixelsWide) / view.bounds.width, ground = try #require(shot.colorAt(x: shot.pixelsWide - 3, y: shot.pixelsHigh - 3)?.usingColorSpace(.sRGB))
                var marked: [CGPoint] = []
                for y in 0..<Int(view.cell.height * 4 * scale) {
                    for x in Int((4 + view.cell.width * 1.5) * scale)..<Int((4 + view.cell.width * 8) * scale) {
                        guard let color = shot.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), abs(color.brightnessComponent - ground.brightnessComponent) > 0.4 else { continue }
                        marked.append(CGPoint(x: (CGFloat(x) / scale - 4) / view.cell.width, y: (CGFloat(y) / scale - 4) / view.cell.height))
                    }
                }
                // Column 2, row 2.
                #expect(!marked.isEmpty && marked.allSatisfy { (1.95...3.05).contains($0.x) && (2...3).contains($0.y) })
                let middle = ((marked.map(\.y).min() ?? 0) + (marked.map(\.y).max() ?? 0)) / 2
                #expect(marked.count { $0.y > middle } > marked.count { $0.y < middle })
            }
        }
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
