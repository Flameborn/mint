import Foundation

extension TerminalEngine.RGB {
    public init(_ value: UInt32) { self.init(UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)) }

    /// WCAG relative luminance.
    public var luminance: Double {
        func linear(_ part: UInt8) -> Double {
            let c = Double(part) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast, 1 to 21.
    public func contrast(to other: Self) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public func mixed(with other: Self, _ share: Double) -> Self {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * (1 - share) + Double(b) * share).rounded()) }
        return Self(mix(red, other.red), mix(green, other.green), mix(blue, other.blue))
    }

    /// This colour, or the nearest step towards white or black that can be read on `background`.
    /// The same colour as the background stays: programs hide text that way.
    public func readable(on background: Self, minimum: Double) -> Self {
        guard minimum > 1, self != background, contrast(to: background) < minimum else { return self }
        let white = Self(255, 255, 255), black = Self(0, 0, 0)
        let target = white.contrast(to: background) > black.contrast(to: background) ? white : black
        for step in 1...20 {
            let color = mixed(with: target, Double(step) / 20)
            if color.contrast(to: background) >= minimum { return color }
        }
        return target
    }
}
