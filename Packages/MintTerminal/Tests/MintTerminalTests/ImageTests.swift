import CoreGraphics
import Foundation
import ImageIO
@testable import MintTerminal
import Testing
import UniformTypeIdentifiers

struct ImageTests {
    private func engine() -> TerminalEngine {
        let e = TerminalEngine(columns: 40, rows: 10, scrollbackLines: 1000, version: "Mint test")
        _ = e.resize(columns: 40, rows: 10, cellWidth: 10, cellHeight: 20)
        return e
    }

    /// Red on the left, blue on the right.
    static func picture(_ width: Int, _ height: Int, _ type: UTType = .png) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let data = NSMutableData(), target = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        CGImageDestinationFinalize(target)
        return data as Data
    }

    private func iterm(_ data: Data, name: String = "photo.png", _ more: String = "") -> String {
        "\u{1b}]1337;File=name=\(Data(name.utf8).base64EncodedString());inline=1\(more):\(data.base64EncodedString())\u{7}"
    }

    private func images(_ events: [TerminalEvent]) -> [TerminalImage] { events.compactMap { if case .image(let image) = $0 { image } else { nil } } }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return bytes
    }

    @Test func itermPicturesHaveNamesAndPlaces() throws {
        let e = engine()
        let events = e.process("one\r\n" + iterm(Self.picture(100, 60), name: "dir/ph\u{1b}oto.png") + "\r\ntwo").events
        let image = try #require(images(events).first)
        #expect(images(events).count == 1 && image.title == "Image, photo.png, 100 by 60" && image.rows == 1..<4 && image.columns == 0..<10)
        #expect(e.snapshot().rows[4].trimmedText == "two" && e.snapshot().rows[0].trimmedText == "one")
        #expect(e.image(row: 2) == image && e.image(row: 2, column: 5) == image && e.image(row: 2, column: 12) == nil && e.image(row: 0) == nil)
        let picture = try #require(e.picture(image.id))
        #expect(picture.width == 100 && pixel(picture, 10, 30) == [255, 0, 0, 255] && pixel(picture, 90, 30) == [0, 0, 255, 255])
        // Nothing new, nothing told. It moves with the text.
        #expect(images(e.process(String(repeating: "\r\nx", count: 30)).events).isEmpty)
        #expect(e.image(row: 1)?.name == "photo.png" && e.images.count == 1)
    }

    /// Red, green and blue, each for some time.
    static func movie(_ type: UTType, side: Int = 20, times: [Double] = [0.05, 0.1, 0.2], loops: Int = 0) -> Data {
        let data = NSMutableData(), target = CGImageDestinationCreateWithData(data, type.identifier as CFString, times.count, nil)!
        let isGIF = type == .gif, kind = isGIF ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary
        CGImageDestinationSetProperties(target, [kind: [isGIF ? kCGImagePropertyGIFLoopCount : kCGImagePropertyAPNGLoopCount: loops]] as CFDictionary)
        for (index, time) in times.enumerated() {
            let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(red: index % 3 == 0 ? 1 : 0, green: index % 3 == 1 ? 1 : 0, blue: index % 3 == 2 ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            CGImageDestinationAddImage(target, context.makeImage()!, [kind: [isGIF ? kCGImagePropertyGIFDelayTime : kCGImagePropertyAPNGDelayTime: time]] as CFDictionary)
        }
        CGImageDestinationFinalize(target)
        return data as Data
    }

    @Test(arguments: [UTType.gif, .png]) func moving(_ type: UTType) throws {
        let e = engine(), told = images(e.process(iterm(Self.movie(type), name: "cat")).events), image = try #require(told.first)
        #expect(told.count == 1 && image.title == "Animated image, cat, 20 by 20" && e.images == [image])
        func color() throws -> [UInt8] { pixel(try #require(e.picture(image.id)), 5, 5).map { $0 > 200 ? 1 : $0 < 60 ? 0 : 9 } }
        _ = e.nextFrame(all: true)
        #expect(e.playAnimations(milliseconds: 1000) == 1050)
        #expect(try color() == [1, 0, 0, 1])
        #expect(e.playAnimations(milliseconds: 1050) == 1150)
        #expect(try color() == [0, 1, 0, 1] && e.nextFrame()?.images?.count == 1)
        #expect(e.playAnimations(milliseconds: 1100) == 1150 && e.nextFrame()?.images == nil)
        #expect(e.playAnimations(milliseconds: 1150) == 1350)
        #expect(try color() == [0, 0, 1, 1])
        #expect(e.playAnimations(milliseconds: 1350) == 1400)
        #expect(try color() == [1, 0, 0, 1])
        // Other pixels are no other image.
        #expect(images(e.process("more").events).isEmpty)
        // Another terminal's still picture does not play.
        #expect(engine().playAnimations(milliseconds: 0) == nil)
    }

    @Test func movingOnceAndTooLarge() throws {
        let e = engine()
        _ = e.process(iterm(Self.movie(.gif, loops: 1)))
        var now: UInt64 = 0, steps = 0
        while let next = e.playAnimations(milliseconds: now), steps < 50 { (now, steps) = (next, steps + 1) }
        #expect(steps == 3 && now == 350, "\(steps), \(now)")
        // Smaller, but as large on the screen: 40 pictures of 1000 by 1000 would be 160 MB.
        let large = try #require(PictureDecoder.movement(Self.movie(.gif, side: 1000, times: Array(repeating: 0, count: 40))))
        #expect(large.frames.count == 40 && (600..<700).contains(large.width) && large.frames[0].milliseconds == 100)
        #expect(PictureDecoder.movement(Self.picture(10, 10)) == nil)
    }

    /// However the bytes are cut into pieces, and with everything else in between unharmed.
    @Test func piecesAndOtherSequences() {
        let text = "a\u{1b}[1mb\u{1b}]1337;SetMark\u{7}c\u{1b}]1337;SetUserVar=x=eA==\u{1b}\\" + iterm(Self.picture(20, 20)) + "d\u{1b}]0;title\u{7}e\u{1b}]13"
        for size in [1, 2, 3, 7, 100, 4096] {
            let e = engine(), bytes = Array(text.utf8)
            var events: [TerminalEvent] = []
            for start in stride(from: 0, to: bytes.count, by: size) { Array(bytes[start..<min(start + size, bytes.count)]).withUnsafeBytes { events += e.process($0).events } }
            #expect(images(events).count == 1 && events.contains(.titleChanged("title")), "\(size)")
            #expect(e.snapshot().rows[0].trimmedText.hasPrefix("abc") && e.snapshot().rows[0].trimmedText.hasSuffix("de"), "\(size)")
        }
    }

    @Test func longFilesInParts() {
        let e = engine(), data = Self.picture(30, 30, .jpeg).base64EncodedString(), half = data.index(data.startIndex, offsetBy: 200)
        let events = e.process("\u{1b}]1337;MultipartFile=inline=1;width=50%\u{7}\u{1b}]1337;FilePart=\(data[..<half])\u{7}\u{1b}]1337;FilePart=\(data[half...])\u{7}\u{1b}]1337;FileEnd\u{7}").events
        #expect(images(events).first?.title == "Image, 30 by 30" && images(events).first?.columns == 0..<20)
    }

    @Test func whatIsNoPictureIsDropped() {
        let e = engine()
        // Not to be shown, no picture, broken off, not base64.
        let events = e.process("\u{1b}]1337;File=name=eA==:\(Self.picture(9, 9).base64EncodedString())\u{7}\u{1b}]1337;File=inline=1:\(Data("<svg/>".utf8).base64EncodedString())\u{7}"
            + "\u{1b}]1337;File=inline=1:AAAA\u{1b}[31mred\u{1b}]1337;File=inline=1:%%%\u{7} ok").events
        #expect(images(events).isEmpty && e.snapshot().rows[0].trimmedText == "red ok")
        #expect(e.snapshot().rows[0].cells[0].style.text == .palette(1))
    }

    @Test func sizes() {
        func cells(_ more: String, _ width: Int = 100, _ height: Int = 60) -> [Int] {
            let image = images(engine().process(iterm(Self.picture(width, height), more)).events).first
            return [image?.columns?.count ?? 0, image?.rows?.count ?? 0]
        }
        #expect(cells("") == [10, 3])
        #expect(cells("", 800, 80) == [40, 2])
        #expect(cells(";width=20") == [20, 6])
        #expect(cells(";width=200px") == [20, 6])
        #expect(cells(";width=30;height=3") == [10, 3])
        #expect(cells(";width=30;height=3;preserveAspectRatio=0") == [30, 3])
    }

    @Test func kittyPicturesAndPlaceholders() throws {
        let e = engine()
        // Pixels as they are, RGB, two by one.
        let first = e.process("\u{1b}_Ga=T,f=24,s=2,v=1,i=7;\(Data([255, 0, 0, 0, 255, 0]).base64EncodedString())\u{1b}\\")
        #expect(images(first.events).map(\.title) == ["Image, 2 by 1"] && String(decoding: first.reply, as: UTF8.self).contains("i=7;OK"))
        let picture = try #require(e.picture(7))
        #expect(pixel(picture, 0, 0) == [255, 0, 0, 255] && pixel(picture, 1, 0) == [0, 255, 0, 255])
        // As tmux and file managers do it: characters stand for the picture.
        let png = Self.picture(40, 40).base64EncodedString()
        let events = e.process("\r\n\u{1b}_Ga=T,U=1,f=100,i=66051,c=4,r=1,q=2;\(png)\u{1b}\\\u{1b}[38;2;1;2;3m\u{10EEEE}\u{305}\u{305}\u{10EEEE}\u{10EEEE}\u{1b}[m text").events
        #expect(images(events).map(\.id) == [66051] && images(events)[0].rows == nil)
        #expect(e.snapshot().rows[1].trimmedText == "    text" && e.image(row: 1, column: 0)?.id == 66051 && e.image(row: 1)?.id == 66051 && e.image(row: 1, column: 6) == nil)
        // The other screen has its own; coming back tells nothing again.
        #expect(images(e.process("\u{1b}[?1049h").events).isEmpty && e.images.isEmpty)
        #expect(images(e.process("\u{1b}[?1049l").events).isEmpty && e.images.count == 2)
        // Files of this Mac are not read for programs.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mint-image-\(UUID()).png")
        try Self.picture(5, 5).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(images(e.process("\u{1b}_Ga=T,f=100,t=f,i=9;\(Data(file.path.utf8).base64EncodedString())\u{1b}\\").events).isEmpty)
    }

    @Test func framesHavePictures() throws {
        let e = engine()
        #expect(e.nextFrame()?.images == nil)
        e.process("x\r\n" + iterm(Self.picture(100, 60)))
        let images = try #require(e.nextFrame()?.images)
        #expect(images.count == 1 && images[0].row == 1 && images[0].column == 0 && images[0].area == CGRect(x: 0, y: 0, width: 100, height: 60) && images[0].layer == .aboveText)
        #expect(e.nextFrame()?.images == nil)
        e.process(String(repeating: "\r\nx", count: 30))
        #expect(e.nextFrame()?.images?.isEmpty == true)
    }

    @Test func largePicturesBecomeSmaller() throws {
        let e = engine(), image = try #require(images(e.process(iterm(Self.picture(6000, 300))).events).first)
        #expect(image.title == "Image, photo.png, 6000 by 300" && e.picture(image.id)?.width == 4096)
    }
}
