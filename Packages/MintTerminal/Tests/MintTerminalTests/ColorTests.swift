import MintCore
import MintTerminal
import Testing

struct ColorTests {
    typealias RGB = TerminalEngine.RGB

    @Test func contrastIsReachedOnEveryBackground() {
        #expect(abs(RGB(0, 0, 0).contrast(to: RGB(255, 255, 255)) - 21) < 0.01)
        for background in [RGB(255, 255, 255), RGB(0, 0, 0), RGB(0, 43, 54), RGB(119, 119, 119), RGB(253, 246, 227)] {
            for text in [RGB(255, 255, 0), RGB(0, 0, 200), RGB(120, 120, 120), RGB(255, 0, 0)] {
                #expect(text.readable(on: background, minimum: 4.5).contrast(to: background) >= 4.5, "\(text) on \(background)")
            }
        }
        // Enough already, switched off, or hidden on purpose: left alone.
        #expect(RGB(0, 0, 0).readable(on: RGB(255, 255, 255), minimum: 7) == RGB(0, 0, 0))
        #expect(RGB(250, 250, 250).readable(on: RGB(255, 255, 255), minimum: 1) == RGB(250, 250, 250))
        #expect(RGB(9, 9, 9).readable(on: RGB(9, 9, 9), minimum: 7) == RGB(9, 9, 9))
    }

    @Test func themeColoursReachTheScreenAndCanBeTakenBack() throws {
        let e = TerminalEngine(columns: 10, rows: 2, scrollbackLines: 10, version: "t")
        let palette = (0..<16).map { RGB(UInt8($0), 1, 2) }
        e.setColors(text: RGB(1, 2, 3), background: RGB(200, 201, 202), palette: palette)
        e.process("\u{1B}[31mr\u{1B}[38;5;196mx\u{1B}[0mp")
        var row = try #require(e.nextFrame(all: true)?.rows[0])
        #expect(row[0].color == RGB(1, 1, 2) && row[1].color == RGB(255, 0, 0) && row[2].color == RGB(1, 2, 3))
        e.setColors(text: RGB(1, 2, 3), background: RGB(200, 201, 202))
        row = try #require(e.nextFrame(all: true)?.rows[0])
        #expect(row[0].color != RGB(1, 1, 2) && row[0].color.red > 100)
    }
}
