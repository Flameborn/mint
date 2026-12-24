import AppKit
import MintReader

/// Opens what a link points to. Programs write links, so only what is harmless is opened: web and
/// mail addresses, and documents. Programs, scripts and apps are shown in their folder instead,
/// because opening them would run them.
@MainActor
enum LinkOpener {
    /// Replaced by tests, which open nothing.
    static var opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    static var revealer: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    /// Each returns what to say.
    static func open(_ link: FoundLink) -> String {
        switch link.target {
        case .address(let url): open(url)
        case .file(let path, _): open(file: path)
        }
    }

    static func open(_ url: URL) -> String {
        guard ["http", "https", "mailto", "ftp"].contains(url.scheme?.lowercased() ?? "") else { return "Mint does not open \(url.scheme ?? "such") links" }
        return opener(url) ? "Opening" : "It could not be opened"
    }

    static func open(file path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if runs(path) {
            revealer(url)
            return "This would run a program, so it is shown in its folder"
        }
        return opener(url) ? "Opening" : "It could not be opened"
    }

    /// Whether opening the file starts something.
    static func runs(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        let path = (path as NSString).resolvingSymlinksInPath
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return true }
        if isFolder.boolValue { return NSWorkspace.shared.isFilePackage(atPath: path) }
        let risky = ["command", "tool", "terminal", "scpt", "applescript", "workflow", "pkg", "mpkg", "dmg", "jar", "fileloc", "inetloc", "webloc", "url",
                     "shortcut", "mobileconfig", "prefpane", "action"]
        return FileManager.default.isExecutableFile(atPath: path) || risky.contains((path as NSString).pathExtension.lowercased())
    }

    static func copyText(_ link: FoundLink) -> String {
        switch link.target {
        case .address(let url): url.absoluteString
        case .file(let path, _): path
        }
    }
}
