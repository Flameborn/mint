import AppKit
import MintCore

/// Plays the sounds of events and triggers.
@MainActor
public final class SoundPlayer {
    private var playing: [NSSound] = []
    private var lastPlayed: [String: TimeInterval] = [:]
    /// For tests: gets every sound instead of the loudspeaker.
    public var recorder: ((String) -> Void)?

    public init() {}

    public func play(_ name: String, volume: Double = 1) {
        guard !name.isEmpty else { return }
        // A flood of matching lines or bells is one sound, not a roar.
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPlayed[name], now - last < 0.1 { return }
        lastPlayed[name] = now
        if let recorder { return recorder(name) }
        if name == Feedback.alert { return NSSound.beep() }
        let sound = name.hasPrefix("/") ? NSSound(contentsOfFile: name, byReference: true) : NSSound(named: name)?.copy() as? NSSound
        guard let sound else { return }
        playing.removeAll { !$0.isPlaying }
        playing.append(sound)
        sound.volume = Float(volume)
        sound.play()
    }

    /// The alert sounds of macOS and the user's own in Library/Sounds.
    public static func names() -> [String] {
        let folders = ["/System/Library/Sounds", "/Library/Sounds", NSHomeDirectory() + "/Library/Sounds"]
        let files = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        return Set(files.filter { ["aiff", "aif", "caf", "wav", "m4a", "mp3"].contains(($0 as NSString).pathExtension.lowercased()) }
            .map { ($0 as NSString).deletingPathExtension }).sorted()
    }
}
