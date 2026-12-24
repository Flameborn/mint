import Foundation
import MintTerminal

/// Launched by UI tests (`-MintUITest`, Debug builds only): settings of their own, emptied at every
/// launch, a home folder that holds nothing of the user's, and speech that is recorded, not spoken.
struct UITestFixture {
    let defaults: UserDefaults
    let home: URL
    let shell: String

    static func requested() -> UITestFixture? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-MintUITest"), arguments.indices.contains(index + 1) else { return nil }
        let suite = "com.flameborn.mint.uitests"
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        defaults.removePersistentDomain(forName: suite)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-uitest-home")
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return UITestFixture(defaults: defaults, home: home, shell: arguments[index + 1])
        #else
        return nil
        #endif
    }

    func launch(folder: String?, version: String) -> ShellLaunch {
        ShellLaunch(shell: shell, folder: folder ?? home.path, version: version,
                    base: ["HOME": home.path, "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "USER": "tester"])
    }
}
