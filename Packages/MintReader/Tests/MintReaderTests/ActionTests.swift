import Foundation
import MintCore
@testable import MintReader
import MintTerminal
import Testing

@MainActor
struct ActionTests {
    private let prompt = "\u{1b}]133;D\u{7}\u{1b}]133;A\u{7}> \u{1b}]133;B\u{7}"
    /// Folders end in a slash.
    private let disk: Set<String> = ["/p/", "/p/.git/", "/p/src/", "/p/src/main.c", "/p/src/deep/", "/p/src/deep/x.py", "/p/My Notes.txt", "/p/My", "/p/Documents/",
                                     "/p/Makefile", "/p/run", "/p/caf\u{E9}.txt", "/etc/", "/etc/hosts"]
    private func isFolder(_ path: String) -> Bool? { disk.contains(path + "/") ? true : disk.contains(path) ? false : nil }

    /// What is found in one line of the output of `command`.
    private func find(_ line: String, _ command: String = "ls", in folder: String = "/p", headers: [String] = [], at column: Int = 0) -> (here: FoundAction?, all: [FoundAction]) {
        let e = TerminalEngine(columns: 90, rows: 12, scrollbackLines: 100, version: "t")
        e.process(prompt + command + "\r\n\u{1b}]133;C\u{7}" + line + "\r\n" + prompt)
        let r = ReviewCursor(engine: e)
        _ = r.moveLine(-1)
        for _ in 0..<column { _ = r.moveCharacter(1) }
        return r.actions(ActionFinder(command: command, folder: folder, headers: headers, isFolder: isFolder), command: nil)
    }

    @Test func namesOfLs() {
        let row = "Documents    My Notes.txt    run*    src/    caf\u{E9}.txt    nothing"
        #expect(find(row).all.map(\.target) == [.folder("/p/Documents"), .file(path: "/p/My Notes.txt", line: nil), .file(path: "/p/run", line: nil),
                                                .folder("/p/src"), .file(path: "/p/caf\u{E9}.txt", line: nil)])
        #expect(find(row).here?.target == .folder("/p/Documents"))
        // On the second word of a name with a space, and between names.
        #expect(find(row, at: 17).here?.target == .file(path: "/p/My Notes.txt", line: nil))
        #expect(find(row, at: 11).here == nil)
        let long = "-rw-r--r--  1 me  staff  120 24 Dec 14:36 My Notes.txt"
        #expect(find(long).here == nil && find(long).all.map(\.text) == ["My Notes.txt"])
    }

    @Test func namesStartWhereTheCommandLooked() {
        #expect(find("main.c", "ls -l src").here?.target == .file(path: "/p/src/main.c", line: nil))
        #expect(find("x.py", "ls 'src/deep'").here?.target == .file(path: "/p/src/deep/x.py", line: nil))
        #expect(find("main.c", "ls -R", headers: ["total 3:", "./src:"]).here?.target == .file(path: "/p/src/main.c", line: nil))
        #expect(find("main.c").here == nil)
        // Git names files from the top of the repository.
        #expect(find("+++ b/src/main.c", "git diff", in: "/p/src/deep").all.map(\.target) == [.file(path: "/p/src/main.c", line: nil)])
        // Names of another computer mean nothing here.
        #expect(find("Documents /etc/hosts http://x.org", "ssh box ls").all.map(\.target) == [.address(URL(string: "http://x.org")!)])
    }

    @Test func pathsOfAServerAreNotThisMacs() {
        let line = Array("~/x ../b ./src /private/tmp 1a2b3c4"), places = line.indices.map { ScreenPosition(row: 0, column: $0) }
        let there: Set<String> = ["/home/me/x", "/srv/b", "/srv/a/src", "/private/tmp", "/srv/a/.git"]
        let finder = ActionFinder(command: "ls", folder: "/srv/a", headers: [], serverHome: "/home/me") { there.contains($0) ? $0.hasSuffix("src") : nil }
        #expect(finder.all(line, places, links: []).map(\.target) == [.serverFile(path: "/home/me/x", line: nil), .serverFile(path: "/srv/b", line: nil), .serverFolder("/srv/a/src"),
                                                                      .serverFile(path: "/private/tmp", line: nil), .commit("1a2b3c4")])
    }

    @Test func linesInFiles() {
        #expect(find("src/main.c:12:5: error: bad", "make").all.map(\.target) == [.file(path: "/p/src/main.c", line: 12)])
        #expect(find("src/main.c(7,2): warning", "tsc").all.map(\.target) == [.file(path: "/p/src/main.c", line: 7)])
        #expect(find("  File \"src/deep/x.py\", line 31, in f", "python3 x").all.map(\.target) == [.file(path: "/p/src/deep/x.py", line: 31)])
        #expect(find("src/main.c:int main() {", "grep -r main").all.map(\.target) == [.file(path: "/p/src/main.c", line: nil)])
        #expect(find("(see /etc/hosts).", "x").all.map(\.target) == [.file(path: "/etc/hosts", line: nil)])
    }

    @Test func commitsAndCommands() {
        #expect(find("1a2b3c4 Fix", "git log --oneline").here?.target == .commit("1a2b3c4"))
        #expect(find("1a2b3c4 Fix", "x", in: "/etc").here == nil)
        #expect(find("deadbeef 1234567", "git log").all.isEmpty)
        let e = TerminalEngine(columns: 40, rows: 12, scrollbackLines: 100, version: "t")
        // The second line was typed and given up with Control+C.
        for c in ["ls", "cd x", "ls", "make all"] { e.process(prompt + c + "\r\n\u{1b}]133;C\u{7}out\r\n") }
        e.process(prompt)
        let r = ReviewCursor(engine: e), run = ["ls", "ls", "make all"]
        #expect(r.actions(ActionFinder(folders: []), command: nil).all.isEmpty)
        #expect(r.moveCommand(-1) == "make all")
        #expect(r.actions(ActionFinder(folders: []), command: nil).here?.target == .command("make all"))
        #expect(r.indexOfCommand(in: run) == 2)
        _ = r.moveCommand(-1)
        #expect(r.indexOfCommand(in: run) == 1)
        _ = r.moveCommand(-1)
        #expect(r.indexOfCommand(in: run) == nil)
        _ = r.moveCommand(-1)
        #expect(r.indexOfCommand(in: run) == 0)
    }

    @Test func manyWordsStayFast() {
        let words = Array(String(repeating: "aaaa:bbb(( ", count: 9000))
        let places = words.indices.map { ScreenPosition(row: 0, column: $0) }
        let start = Date()
        #expect(ActionFinder(folders: ["/p", "/q"], isFolder: { _ in nil }).all(words, places, links: []).isEmpty)
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
