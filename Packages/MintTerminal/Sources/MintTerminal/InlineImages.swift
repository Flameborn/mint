import CGhosttyVT
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures from programs. The engine keeps those of the Kitty graphics protocol; iTerm2's (OSC 1337
/// File=, which imgcat sends) are taken out of the output here and handed to the engine as Kitty's.
/// The bytes are untrusted: sizes are limited, and only common formats are decoded, by macOS.
struct InlineImageFilter {
    enum Piece {
        case bytes(Data)
        case image(InlineImage)
    }

    private static let start = Array("\u{1b}]1337;".utf8)
    private static let mostBytes = 100_000_000
    /// How much of `start` was seen.
    private var matched = 0
    /// After `start`: what stands up to the end of the sequence, or nil outside of one.
    private var content: Data?
    private var isTooLong = false
    private var sawEscape = false
    /// iTerm2's way for long files: MultipartFile=, FilePart= many times, FileEnd.
    private var parts: (arguments: String, data: Data)?

    /// What came, in its order. Without pictures the bytes come back in one piece, which is not a copy
    /// and must not outlive `bytes`.
    mutating func split(_ bytes: UnsafeRawBufferPointer) -> [Piece] {
        if matched == 0, content == nil, memmem(bytes.baseAddress!, bytes.count, Self.start, Self.start.count) == nil,
           !(1..<Self.start.count).contains(where: { bytes.count >= $0 && bytes[(bytes.count - $0)...].elementsEqual(Self.start[..<$0]) }) {
            return [.bytes(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress!), count: bytes.count, deallocator: .none))]
        }
        var pieces: [Piece] = [], plain = Data(), index = 0
        func add(_ image: InlineImage?) {
            guard let image else { return }
            if !plain.isEmpty { pieces.append(.bytes(plain)) }
            plain = Data()
            pieces.append(.image(image))
        }
        while index < bytes.count {
            let byte = bytes[index]
            if content != nil {
                if sawEscape {
                    sawEscape = false
                    if byte == 0x5c {
                        index += 1
                        let image = finish(&plain, end: [0x1b, 0x5c])
                        add(image)
                    } else {
                        // Broken off by another sequence, which begins with this escape.
                        abandon(&plain)
                        matched = 1
                    }
                    continue
                }
                // Up to the next byte that could end it at once: pictures are long.
                var end = index
                while end < bytes.count, bytes[end] != 0x07, bytes[end] != 0x1b, bytes[end] != 0x18, bytes[end] != 0x1a { end += 1 }
                if end > index {
                    if content!.count + end - index > Self.mostBytes { isTooLong = true }
                    if !isTooLong { content!.append(contentsOf: bytes[index..<end]) }
                    index = end
                    continue
                }
                index += 1
                switch byte {
                case 0x07:
                    let image = finish(&plain, end: [0x07])
                    add(image)
                case 0x1b: sawEscape = true
                default:
                    abandon(&plain)
                    plain.append(byte)
                }
            } else if byte == Self.start[matched] {
                matched += 1
                index += 1
                if matched == Self.start.count {
                    matched = 0
                    content = Data()
                }
            } else if matched > 0 {
                plain.append(contentsOf: Self.start[..<matched])
                matched = 0
            } else {
                // To the next escape at once.
                var end = index + 1
                while end < bytes.count, bytes[end] != 0x1b { end += 1 }
                plain.append(contentsOf: bytes[index..<end])
                index = end
            }
        }
        if !plain.isEmpty { pieces.append(.bytes(plain)) }
        return pieces
    }

    private mutating func abandon(_ plain: inout Data) {
        if let content, !isTooLong, !Self.isFile(content) { plain.append(contentsOf: Self.start + content) }
        content = nil
        isTooLong = false
    }

    private static func isFile(_ content: Data) -> Bool {
        ["File=", "MultipartFile=", "FilePart=", "FileEnd"].contains { content.starts(with: $0.utf8) }
    }

    private mutating func finish(_ plain: inout Data, end: [UInt8]) -> InlineImage? {
        let content = content ?? Data(), wasTooLong = isTooLong
        self.content = nil
        isTooLong = false
        // Marks, user variables and the rest of 1337 are the engine's.
        guard Self.isFile(content) else {
            if !wasTooLong { plain.append(contentsOf: Self.start + content + end) }
            return nil
        }
        var image: InlineImage?
        if wasTooLong {
            parts = nil
        } else if content.starts(with: "MultipartFile=".utf8) {
            parts = (String(decoding: content.dropFirst(14), as: UTF8.self), Data())
        } else if content.starts(with: "FilePart=".utf8) {
            if let count = parts?.data.count, count + content.count <= Self.mostBytes { parts!.data.append(content.dropFirst(9)) } else { parts = nil }
        } else if content.starts(with: "FileEnd".utf8) {
            if let parts { image = InlineImage(arguments: parts.arguments, base64: parts.data) }
            parts = nil
        } else if let colon = content.firstIndex(of: 0x3a) {
            image = InlineImage(arguments: String(decoding: content[content.startIndex + 5..<colon], as: UTF8.self), base64: content[(colon + 1)...])
        }
        return image
    }
}

struct InlineImage {
    var name: String?
    var png: Data
    /// Of the file, also when the picture was made smaller.
    var width: Int
    var height: Int
    /// "auto", "40" cells, "300px" or "50%".
    private var columns: String
    private var rows: String
    private var keepsShape: Bool

    init?(arguments: String, base64: Data) {
        var values: [String: String] = [:]
        for part in arguments.split(separator: ";") {
            guard let sign = part.firstIndex(of: "=") else { continue }
            values[String(part[..<sign])] = String(part[part.index(after: sign)...])
        }
        // Without inline=1 the file is meant to be saved, which no program may do by itself.
        guard values["inline"] == "1", let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let picture = PictureDecoder.png(data) else { return nil }
        png = picture.png
        width = picture.width
        height = picture.height
        name = values["name"].flatMap { Data(base64Encoded: $0) }.map { String(decoding: $0, as: UTF8.self) }.flatMap(Self.clean)
        columns = values["width"] ?? "auto"
        rows = values["height"] ?? "auto"
        keepsShape = values["preserveAspectRatio"] != "0"
    }

    /// Names are untrusted and are spoken.
    static func clean(_ name: String) -> String? {
        let text = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format }.prefix(200)))
        let last = (text as NSString).lastPathComponent.trimmingCharacters(in: .whitespaces)
        return last.isEmpty ? nil : last
    }

    /// As the engine takes it.
    func kitty(id: UInt32, screen: (columns: Int, rows: Int), cell: (width: Int, height: Int)) -> Data {
        func cells(_ text: String, _ size: Int, of all: Int) -> Int? {
            if text.hasSuffix("px") { return Int(text.dropLast(2)).map { max(1, ($0.clamped(1, 100_000) + size - 1) / size) } }
            if text.hasSuffix("%") { return Int(text.dropLast()).map { max(1, all * $0.clamped(1, 100) / 100) } }
            return Int(text).map { $0.clamped(1, 10_000) }
        }
        let cellWidth = max(1, cell.width), cellHeight = max(1, cell.height)
        var c = cells(columns, cellWidth, of: screen.columns), r = cells(rows, cellHeight, of: screen.rows)
        if let wide = c, let high = r, keepsShape {
            // The engine keeps the shape when it gets one side only: the one that is the limit.
            if wide * cellWidth * height <= high * cellHeight * width { r = nil } else { c = nil }
        }
        if c == nil, r == nil, width > screen.columns * cellWidth { c = screen.columns }
        c = c.map { min($0, screen.columns) }
        var control = "a=T,f=100,q=2,i=\(id)"
        if let c { control += ",c=\(c)" }
        if let r { control += ",r=\(r)" }
        let text = Data(png.base64EncodedData())
        var result = Data(), index = 0
        while index < text.count {
            let end = min(index + 4096, text.count)
            result.append(contentsOf: "\u{1b}_G\(index == 0 ? control + "," : "")m=\(end < text.count ? 1 : 0);".utf8)
            result.append(text[index..<end])
            result.append(contentsOf: "\u{1b}\\".utf8)
            index = end
        }
        return result
    }
}

private extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), high) }
}

enum PictureDecoder {
    private static let types = [UTType.png, .jpeg, .gif, .webP, .heic, .bmp, .tiff].map(\.identifier)
    /// Larger pictures are made smaller; that is enough to draw them and to read text in them.
    private static let mostPixels = 4096
    private static let mostArea = 100_000_000

    private static func open(_ data: Data, types: [String]) -> (source: CGImageSource, type: String, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?, types.contains(type),
              let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = values[kCGImagePropertyPixelWidth] as? Int, let height = values[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 50_000, height <= 50_000, width * height <= mostArea else { return nil }
        // Photos may be stored lying on their side.
        let isTurned = (values[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return (source, type, isTurned ? height : width, isTurned ? width : height)
    }

    /// Any of the known formats, as a PNG that is not too large.
    static func png(_ data: Data) -> (png: Data, width: Int, height: Int)? {
        guard let (source, type, width, height) = open(data, types: types) else { return nil }
        if type == UTType.png.identifier, max(width, height) <= mostPixels { return (data, width, height) }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(mostPixels, max(width, height))]
        let result = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let target = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target) ? (result as Data, width, height) : nil
    }

    /// The engine leaves PNG to its app. Set once, before the first engine is made.
    static let install: Void = {
        let decode: GhosttySysDecodePngFn = { _, allocator, bytes, count, out in
            guard let bytes, let out, let (source, _, _, _) = PictureDecoder.open(Data(bytes: bytes, count: count), types: [UTType.png.identifier]),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
            let width = image.width, height = image.height, size = width * height * 4
            guard let pixels = ghostty_alloc(allocator, size) else { return false }
            memset(pixels, 0, size)
            guard let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: PictureDecoder.space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                ghostty_free(allocator, pixels, size)
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // CoreGraphics multiplies the colours by the alpha; Kitty's pixels are not.
            for i in stride(from: 0, to: size, by: 4) where pixels[i + 3] != 0 && pixels[i + 3] != 255 {
                let alpha = Int(pixels[i + 3])
                for j in i..<i + 3 { pixels[j] = UInt8(min(255, Int(pixels[j]) * 255 / alpha)) }
            }
            out.pointee.width = UInt32(width)
            out.pointee.height = UInt32(height)
            out.pointee.data = pixels
            out.pointee.data_len = size
            return true
        }
        _ = ghostty_sys_set(GHOSTTY_SYS_OPT_DECODE_PNG, unsafeBitCast(decode, to: UnsafeRawPointer.self))
    }()

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
}
