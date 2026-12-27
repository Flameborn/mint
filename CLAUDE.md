# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Mint** (bundle ID `com.flameborn.mint`) is a native macOS terminal in Swift, made to be used fully with a screen reader. Accessibility is a hard requirement, not a polish item; the app must also be fast, secure and look good. It is the sister project of Basil (github.com/Flameborn/basil), whose conventions apply here too.

Read `progress.md` (state, decisions, open questions) at the start of every session. `ROADMAP.md` is the plan.

## Working rules (from the project owner)

- **Never guess. If something is unclear, ask.** Write every decision in `progress.md`; what you had to decide yourself goes under "Decided by Claude (change if wrong)".
- Everything is modular: commands, and later triggers, sounds and plugins, go through registries, not directly into the UI.
- **No emojis, symbol glyphs or decorative Unicode anywhere**: UI text, spoken text, docs, comments. Plain words ("Cmd+Shift+F6", "Up", "->"). In code that must handle such characters, write `\u{...}`.
- Nothing is conveyed only by colour, icon or sound.
- **Commit when a feature is done** (no need to ask), with `progress.md` updated in the same commit, and an entry for users under "Unreleased" in `docs/changelog.md`. Pull requests do not edit the changelog (see `CONTRIBUTING.md`).
- Tests never touch real user settings: inject `UserDefaults`.
- Do not copy code from tdsr (GPL); Mint is MIT.

## Commands

```sh
scripts/bootstrap.sh                                      # once after cloning: builds libghostty-vt (needs Zig 0.17) and LuaJIT
xcodegen generate                                         # after cloning and after editing project.yml or adding app files
xcodebuild -project Mint.xcodeproj -scheme Mint -configuration Debug -derivedDataPath build/DerivedData build
swift test --package-path Packages/MintReader             # one package; add --filter TypingTests or --filter FishTests/...
xcodebuild -project Mint.xcodeproj -scheme Mint -derivedDataPath build/DerivedData test \
    -only-testing:MintUITests/MintUITests/testReviewLayer # UI tests take over the screen and keyboard
scripts/build-dmg.sh                                      # Release build and DMG
scripts/release.sh patch|minor|major|x.y.z [--dry-run]    # version, changelog, tag, GitHub release
```

Signing uses the identity `dev` (`Config/Base.xcconfig`), overridden in `Config/Signing.local.xcconfig`. The packages do not need signing.

## Architecture

One SwiftPM package per module, each depending only on those above it:

| Package | Holds |
|---|---|
| `Vendor/ghostty` | libghostty-vt, built by `build.sh` into an xcframework (`CGhosttyVT`). `VERSION` says how to update it |
| `MintCore` | Value types all share: `ScreenSnapshot`, `KeyChord`, `CommandRegistry`, `TerminalTheme`, `SSHHosts`, `MintSettings`, `SettingsStore` |
| `MintTerminal` | `TerminalEngine` (the only code that calls the C engine), `PseudoTerminal`, `TmuxControl`, `ShellLaunch` and the zsh and bash integration scripts |
| `MintReader` | What to say, without saying it: `ScreenReader`, `InputLine`, `HighlightTracker`, `Panel` (dialogs with their own background), `ChoiceList` (items marked with a symbol), `CompletionList`, `ReviewCursor`, `ScreenRegion`, `TextTable`, `LinkFinder`, `LineMeter` (spinners and progress bars), `ActionFinder`, `TriggerSet`, `SpokenText`, `Indentation`, `StyleNames` |
| `MintSpeech` | `Speaker`, `SpeechQueue`, `SoundPlayer`, the two voices, `Announcement` (from Basil) |
| `MintUpdates` | `UpdateFeed`, `UpdateInstaller` (from Basil): the newest GitHub release, its checks and its installation |
| `Vendor/luajit` | LuaJIT, built by `build.sh` into an xcframework (`CLuaJIT`); used by `MintPlugins` alone |
| `MintPlugins` | Lua plugins: `PluginManager`, `Plugin` (every `mint` function), `LuaRuntime`, `Prelude`. It knows terminals only as the protocols in `PluginHost` |
| `MintUI` | `TerminalSession`, `TerminalView`, windows, `BuiltinCommands`, `ListPanel` (every list window), menus, settings |
| `App/` | `AppDelegate` and the UI test fixture |

### From the shell to speech

1. `PseudoTerminal` reads on its own thread and calls `TerminalEngine.process`, which is protected by a lock. Drawing and reading take copies (`nextFrame`, `snapshot`, `rows`), so the main thread never holds up a program for long.
2. `TerminalSession` collects events and waits until the screen has been quiet for `cursorDelay` (at most 0.1 s), then calls `ScreenReader.update`.
3. `ScreenReader` compares the screen with the one it saw last. It never speaks a key itself, only its result: Fish may expand, complete or ignore it, and passwords show nothing. A tracked mark in the engine holds the place read up to, so scrolled output is neither lost nor read twice.
4. Results are `Spoken` with a kind. A `.reply` answers a key and interrupts; `.output` and `.prompt` wait in the queue.

### Images

`InlineImageFilter` takes iTerm2's images out of the bytes before the engine sees them; Kitty's are the engine's, which asks `PictureDecoder` for PNG. New placements become the event `.image`, put between the spoken lines by their row in `TerminalSession.tellImages`. An image covers rows without text; placeholder characters (U+10EEEE) are read as empty cells. Animations are the engine's: `TerminalView.play` keeps the time and asks `playAnimations` for the next picture. `PictureReader` (Vision) runs only from the command `review.image`.

### Shell integration

Prompts, input and output are told apart cell by cell (`ScreenContent`) from the OSC 133 marks that shells send. Fish sends them itself; Mint loads its scripts for zsh (`ZDOTDIR`) and bash (`--rcfile`), then the user's own files. Every feature must also work without marks (`InputLine` then uses the whole line).

- A Fish suggestion is `.input` text behind the cursor in the suggestion's colour. Moving left keeps it, so it is told apart by its style, not its place. `ScreenReader` learns unusual colours from what appears behind the cursor after typing.
- Fish marks a right-hand prompt as `.input` too; `InputLine` cuts it off at the unwritten cells before it.
- Fish's completion list is `.input` too, below the command line; the chosen item is inverse.
- `mint_spawn` in C starts the shell: `posix_spawn` alone gives it no controlling terminal, and Fish then refuses to start.

### Servers

`mint-ssh` is what the shells' `ssh` function runs: for a login it passes `.zshenv`, `mint.bash` and `remote.sh` as base64 in the command for the server, otherwise it is plain ssh. `remote.sh` says which shell starts with a made-up command mark ("mint-remote-shell zsh /dev/pts/3"). In `TerminalSession`, `connection` is the ssh that runs, `running` then a command on the server; ssh in the foreground tells the two apart. `ServerChannel` asks the server over the control socket that `mint-ssh` made in `MINT_CONTROL`, named by the number of the ssh process; `actionsAtReview` therefore answers through a closure. Panes of a remote tmux use the connection of the terminal tmux was started in (`TmuxSession.channel`), once `checkChannel` knows it leads to the same machine. `ServerTests` use an sshd of their own with an empty home folder.

### Password prompts

`TerminalConnection.inputMode` says how the terminal takes input (nil or `.keys`: not known here). Then `TerminalSession.watchForPassword` takes the line of the cursor (`PasswordPrompt`), goes by its words, and asks the other side: `ServerChannel.inputMode` or `TmuxPane.askInputMode`. `remote.sh` tells the server's terminal in its made-up mark.

### Keys sent as something else

`KeyReplacement` in MintCore; `TerminalView.keyDown` calls `TerminalSession.sendReplacement` after Mint's commands and the completion list.

### tmux

`TmuxStream` stands between a pseudo-terminal and its engine and notices control mode (`tmux -CC`); from then on `TmuxControl` reads the lines and sends commands, whose replies come in order. Each `TmuxPane` is a `TerminalConnection` like `PseudoTerminal`, so a `TerminalSession` does not care which it has. Output, resizing and the first filling of a pane happen on the reading thread, in tmux's order; only `TmuxControl.Event`s go to the main thread, to `TmuxSession` in MintUI. It never changes the panes itself: it sends a command, and the layout that tmux answers with is shown (`TerminalWindowController.show`). `TmuxRoom` converts between cells and points. Never send a name that came from tmux back in a command: sessions, windows and panes have numbers. `TmuxPlace` asks for the sessions, wherever tmux is; `TmuxSession.showOther` replaces the tabs when tmux tells of another session. `TmuxShell` packs the same scripts as `mint-ssh` into the start command of a pane.

### Completions

The list in `TerminalSession` belongs to Mint until the first move; nothing is sent, so typing on continues what was typed. In Fish a move sends Tab, Fish's own selection is read back from the screen, Return takes the item without running it, Escape restores the command. zsh and bash only print a list; Mint types what is missing (`insert`).

### The action key

`ActionFinder` says what a line of output names, starting from the folder its command ran in (`TerminalSession.LastCommand.folder`; `ReviewCursor.indexOfCommand` matches the screen with the history from the end). What can be done with it is the list `TargetActions`: the first that fits is the key's, all that fit are the menu. Text goes to the shell only through `TerminalSession.run` and `insertText`, which refuse control characters and a prompt that is not empty.

### Panes

A window has several `TerminalPane`s; `session` and `terminal` of `TerminalWindowController` are those of the active one, so commands need not know of panes. The layout is a value, `PaneTree` in MintCore, drawn by `PaneContainer`. Whatever answers later (a list, a menu, a server) goes through `inThisPane`, or it would act on the pane that is active by then.

### Profiles

A window has a `profile` (an ID). Its settings are `MintSettings.applying`, then the rules for programs (`effective(for:)`) in the session. The speaker is one for all, so the window that becomes key applies its voice. `ProfileCommands` keeps the registry in step, as `SentCommands` does for the commands users send with a key (both through `OwnCommands`).

### Handed over by other apps

`AppDelegate.open` takes folders and scripts (`docs/other-apps.md`). A script runs through `TerminalSession.firstCommand`, typed at the first prompt mark, or after 3 s in shells without marks.

### Shortcuts and AppleScript

`Automation` in MintUI does everything, through the same functions as plugins. `App/Sources/Intents.swift` has the Shortcuts actions, in the app target because macOS looks for them there. `App/Resources/Mint.sdef` names the classes and keys in `AppleScript.swift`: change both together, and `docs/automation.md`. Script commands answer at once; only waiting for a command suspends the script (`later`). What may show a dialog runs from the run loop, not from a task.

### Speech roles

Everything said is a `SpeechItem` with a `SpeechRole` (output, keys, prompt, message), which picks the voice, and a pitch. `Speaker.say` defaults to `.message`: pass `.keys` for answers to keys. `Speaker.itemRecorder` records both in tests. `SystemVoice.voice(for:)` chooses the voice as a text is said, by its role and, for output and keys, by its language (`LanguageDetector`).

### VoiceOver

- `TerminalView` is a text area that VoiceOver can explore, but posts no change notifications: Mint decides what is said, and VoiceOver would read over it.
- No announcement priority interrupts VoiceOver's reading of a focused element. `Announcement.postImmediately` moves the accessibility focus to an element that has the message as its label (`ImmediateSpeechHost`), which does. Medium announcements cut each other off, so `VoiceOverVoice` spaces them by an estimated reading time.
- Commands are run from `performKeyEquivalent` before the menu sees the key, because VoiceOver reads a menu item's title when its key is pressed.
- The settings are built as in Basil: `SettingsSidebar` is an AppKit table, which VoiceOver gives the keyboard focus, and neither the split view nor `UngroupedHostingView` is a group, so the page's scroll area is right in the window. Forms use `settingsForm()`, which names it. Never put `.accessibilityElement(children: .contain)` on a `Section`: every row becomes a group. `SettingsWindowTests` read the tree that VoiceOver gets.
- In settings use `ControlLabel` with an `accessibilityLabel` on the control, so VoiceOver stops once. Use steppers, not sliders (sliders fail the audit).

### Keys in every app

`GlobalKeys` registers the layer `everywhere` with macOS (Carbon hot keys, no permission needed); only commands with `worksEverywhere` can have such keys, and they run through `AppDelegate.runInApp`, since no terminal may be in front. The key codes come from the keyboard layout in use. `QuickTerminal` shows and hides its window and gives the keys back to the app before.

### Updates

`UpdateCoordinator` in MintUI. An automatic check (Release builds only) never opens a window, because a key typed for the shell would answer it: it speaks and renames the menu item. Modal windows opened from a task go through `outsideTheQueue`, or they would hold up the main queue and with it every terminal.

### Plugins

`Plugins/README.md` is the guide for users and the list of functions: change it with the API. `PluginCenter` in MintUI is the host; `TerminalSession` tells events and asks reading rules in `read()`.

- Each plugin has a Lua state on its own queue. A function that needs the main actor answers `.wait`, which suspends the Lua coroutine, so the queue is never held.
- The only call the main thread waits for is `PluginManager.read` (0.1 s at most). Work of the main actor from there would be a deadlock until the time is over.
- `LuaRuntime.close` interrupts running code through a hook (`CLuaInterrupt`), which works only while the JIT compiler is off.
- `finish` events go out in `read()`, not when the shell reports the end, because only then the screen has the whole output.

### Security

Secure event input counts per process and affects the whole Mac: only `SecureInput` may switch it. Output is untrusted. The engine is built with ReleaseSafe checks; reading the clipboard (OSC 52) is never answered; patterns run over output must be linear (no nested repeats); `LinkOpener` never opens what would run; unsafe pastes ask first; shells get a cleaned environment and no inherited file descriptors.

### UI tests

`-MintUITest <shell>` (Debug only) gives the app its own settings and home folder, and records speech instead of speaking it. Tests read the record from the terminal's placeholder value. The runner types digits, "=", "/", "." and "-" as keypad keys, which review: leave them out of typed text. `SessionTests` in MintUI run whole sessions with a real zsh without the screen; prefer them. The runner switches keyboard layouts, and with a layout that is not from Apple macOS may ask "Allow testmanagerd to enable ...", which takes the keys away: a test that then "never said" something shows it in its screen recording. Leave that dialog to the user.
