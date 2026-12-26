# Mint

Mint is a native macOS terminal, written in Swift, that is made to be used fully with a screen reader and the keyboard. It speaks what programs print, what you type, where the cursor goes, which item of a coloured menu is highlighted, and what your shell suggests. It is the companion of [Basil](https://github.com/Flameborn/basil), an accessible file manager.

Mint is a personal project in an early stage. It is not sandboxed, notarized or sold. What is planned, and in which order, is in the [roadmap](ROADMAP.md).

## What works now

- **Speech of its own.** Mint reads with any voice installed in macOS; language, voice, rate, pitch and volume are settings. While VoiceOver runs you choose who reads the terminal, Mint's voice or VoiceOver, and can switch with Cmd+Option+V. Menus, dialogs and settings are always VoiceOver's. Lines in other languages you choose get a voice of their own language.
- **Colour tracking.** Many programs show the chosen item of a menu only by its colour. Mint compares colours before and after a key and reads the item that got the highlight.
- **Fish.** Suggestions are announced with a sound and then the whole command, and are never confused with what you typed. Moving through the completions reads each one. zsh and bash work as well, with their integration loaded by Mint itself; your own configuration files are not changed.
- **Exit status.** Failed commands say their status by themselves, unless your prompt already shows it. Cmd+E reads the last command, its status and how long it took.
- **An action key.** Point the review cursor at something in the output and press Return in the review layer, or Cmd+Return. A folder: the shell goes there. A file: it opens, at its line in your editor if the output names one. An address opens, an earlier command is typed again, a commit is shown. With Shift a menu has everything else, such as Show in Basil, a new tab there, or typing or copying the path. It knows the names that `ls`, Git, grep and compilers print, also from a folder you have left since.
- **Completions as a list.** After Tab, Up and Down go through the completions ("git status, Show the working tree status, 2 of 3"), Return takes one, Escape closes the list. Any letter goes back to the shell.
- **Links, search, history.** Lists of the links and files on the screen and of the tab's commands, each filtered by typing; search in the scrollback.
- **Sounds, triggers and watching.** A sound or words for events such as the bell or a long command that ended. Triggers do things when a line matches. Or ask once: tell me when it ends, when it prints this, when it is quiet.
- **Full-screen programs.** Read, follow or silence one part of a split screen, go through tables by cell, and mark places that are read when they change.
- **Passwords.** Where a program hides what you type, each key says star, also on servers and in tmux. Secure keyboard entry, off by default, keeps other apps from seeing your keys, at password prompts or always.
- **Profiles.** Kinds of tabs with a name: a folder, a command, a shell, a voice, colours. A server can have a voice of its own, so you hear where you are. Cmd+Option+P lists them.
- **Plugins.** Small Lua programs add commands, change how lines are read and react to output; with your permission they also run commands. Three come with Mint, all off until you turn them on in Settings, Plugins. [How to write one](Plugins/README.md).
- **Shortcuts and AppleScript.** Other apps can open terminals, run commands and use what they print. [How to use them](docs/automation.md).
- **Review.** Read the screen and the whole scrollback by line, word, character, page or command without moving the cursor, with the numeric keypad or with a review layer for keyboards without one. Ask for the colours and style of a character, copy a part or the whole output of a command.
- **A modern terminal.** The engine is libghostty-vt, the core of Ghostty: true colour, the Kitty keyboard protocol, wide characters, emoji, images (Kitty's and iTerm2's), bracketed paste, notifications and links. Tabs are macOS window tabs.

## Requirements

- macOS 27 or later, Apple Silicon
- Xcode 27 (Swift 6)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [Zig](https://ziglang.org) 0.17: `brew install xcodegen zig`

## Setup

```sh
git clone https://github.com/Flameborn/mint.git
cd mint
scripts/bootstrap.sh    # builds the vendored terminal engine and LuaJIT (run once, before anything else)
xcodegen generate       # creates Mint.xcodeproj (not committed; run again after editing project.yml)
```

All third-party code is in `Vendor/`; building downloads nothing.

### Code signing

Mint must be signed with a stable identity, not ad hoc: an ad-hoc signature changes on every build and macOS then forgets the permissions given to Mint and the programs in it. By default the project signs with an identity named `dev`. Either create a self-signed code-signing certificate called `dev` in Keychain Access (Certificate Assistant > Create a Certificate, type Code Signing), or point the build at your own identity in `Config/Signing.local.xcconfig` (gitignored):

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = YOURTEAMID
```

## Build, test, release

```sh
xcodebuild -project Mint.xcodeproj -scheme Mint -derivedDataPath build/DerivedData build
swift test --package-path Packages/MintReader          # one package's tests
xcodebuild -project Mint.xcodeproj -scheme Mint -derivedDataPath build/DerivedData test    # UI tests
scripts/build-dmg.sh                                   # build/dist/Mint-<version>.dmg
scripts/release.sh minor --dry-run                     # see the script's head for releases
```

## Keys

Every key can be changed in Settings, Keys. These are the defaults.

Programs can also get something else than the key you press: choose "Keys sent to programs as something else" on the same page, record the key, and add the keys or the text to send. Option+Left can send Escape and then B, for example, everywhere or only in one program. Keys that Mint uses itself have to be taken from their command first.

The numeric keypad always reviews; Shift stands for the bigger step.

| Numeric keypad | Reads |
|---|---|
| 7, 8, 9 | previous, current, next line |
| 4, 5, 6 | previous, current, next word (5 twice spells it) |
| 1, 2, 3 | previous, current, next character (2 twice says it phonetically) |
| Shift+7, Shift+9 | top of the scrollback, bottom |
| Shift+1, Shift+3 | start, end of the line |
| Minus, Plus | page up, page down |
| Shift+Minus, Shift+Plus | top, bottom of the screen |
| Slash, Star | previous, next command |
| 0, Dot | colours and style, position |
| Equals | read on from here |
| Enter, Shift+Enter | open or go to what is here, a menu of all actions |
| Shift+0, Shift+5 | back to the cursor, start selecting |
| Clear | review layer on or off |

Moving by line or page keeps the column: go to a word in a table, then down, and the current word is the one below it.

Without a keypad, Cmd+R turns the review layer on and Escape turns it off. While it is on, these keys review; no other key does anything, so nothing gets into the shell by accident:

| Review layer | Reads |
|---|---|
| Up, Down | previous, next line |
| Left, Right | previous, next character |
| Option+Left, Option+Right | previous, next word |
| Home, End | start, end of the line |
| Ctrl+Home, Ctrl+End | top, bottom of the screen the review cursor is on |
| Page Up, Page Down | previous, next screen |
| Ctrl+Page Up, Ctrl+Page Down | first, last screen: the top and the bottom of everything |
| Shift+arrows | cells of a table |
| Comma, Dot | earlier, later match of the search |
| E, Shift+E | previous, next error or warning |
| P, N | previous, next command |
| Return, Shift+Return | open or go to what is here, a menu of all actions |
| Backspace | back to the cursor |
| O | the review cursor follows the cursor, or stays where you put it |
| M, Shift+M | previous, next line that a trigger marked |
| B | show the shell's folder in Basil |
| L, H | links, commands of this pane |
| V, Shift+V, X | read, follow, silence this part of a split screen |
| 1 to 9, Shift+1 to 9 | read a marked place (twice: read it when it changes), mark the line |
| A, W | colours and style, position |
| S, Y, T, G, F | exit status, summary of the output, output of the command, suggestion, read on |
| R, C | start selecting, copy |
| U | punctuation and symbols on or off |
| D | code reading on or off: all symbols, and indentation when it changes |
| Q, Space | reading of new output on or off, stop speaking |

Anywhere:

| Key | Does |
|---|---|
| Control | stops speaking |
| Cmd+E | exit status |
| Cmd+G | the command with the shell's suggestion |
| Cmd+Shift+O, Cmd+Shift+C | read, copy the output of the command |
| Cmd+Up, Cmd+Down | previous, next command |
| Shift+Page Up, Shift+Page Down, Shift+Home, Shift+End | review by page, top, bottom |
| Cmd+F, Cmd+Option+Left, Cmd+Option+Right | search, earlier, later match |
| Cmd+Shift+Up, Cmd+Shift+Down | previous, next error or warning |
| Cmd+Return, Cmd+Shift+Return | open or go to what is at the review cursor, a menu of all actions |
| Cmd+K | connect to a server from .ssh/config or Basil, or another (see [Servers](#servers)) |
| Cmd+Option+P | open a profile |
| keys of your own | send a command with Return (Settings, Keys, "Keys that send a command of yours") |
| Cmd+Option+T, Cmd+Option+Shift+T | start or attach tmux here, detach from it (see [tmux](#tmux)) |
| Cmd+Option+S | the tmux sessions here: open one, make one, end one |
| Cmd+Option+R | the review cursor follows the cursor, or stays where you put it |
| Cmd+Option+U | punctuation and symbols on or off |
| Cmd+Option+C | code reading on or off |
| Cmd+B | show the shell's folder in Basil |
| Cmd+Shift+L | links |
| Cmd+Option+I, I in the review layer | read the text in the image at the review cursor |
| Cmd+Shift+H, Cmd+Shift+P | commands of this pane, everything Mint can do |
| Cmd+Shift+E, Cmd+Shift+F, Cmd+Shift+I | tell me when it ends, when it prints a text, when it is quiet |
| Cmd+Shift+R, Cmd+Shift+Y | read this part of the screen, summary of the output |
| Cmd+Option+1 to 9 | read a marked place |
| Cmd+L | repeat what was said last |
| Cmd+Option+Up, Cmd+Option+Down | faster, slower |
| Cmd+Option+V | switch between Mint's voice and VoiceOver |
| Cmd+S | speech on or off: whether new output is read |
| Cmd+N, Cmd+T | new window, new tab |
| Ctrl+Shift+T, in every app | the quick terminal, and back to where you were (while Mint runs) |
| Cmd+1 to Cmd+8, Cmd+9 | go to that tab, to the last one; the tab's title is said |
| Cmd+Shift+Left, Cmd+Shift+Right | move the tab to the left, to the right; its new place is said |
| Cmd+W, Cmd+Shift+W | close the pane or tab, close the tab with all its panes |
| Cmd+D, Cmd+Shift+D | new pane on the right, below (see [Panes](#panes)) |

## Panes

A tab can be split into several panes, each with its own shell. A new pane starts in the folder of the one it came from. When you move to a pane, Mint says its place and what runs in it: "Pane 2 of 3, vim".

| Key | Does |
|---|---|
| Cmd+D, Cmd+Shift+D | new pane on the right, below |
| Cmd+Ctrl+arrows | go to the pane on that side |
| Cmd+F6, Cmd+Shift+F6 | next, previous pane |
| Cmd+Ctrl+P | list of panes |
| Cmd+Ctrl+Return | show only this pane, or all again |
| Cmd+Ctrl+Shift+arrows | move the edge between panes |
| Cmd+W | close the pane |

Mint reads the pane you are in. The others behave like tabs in the background: triggers, "Tell me when" and long commands still speak up.

## Servers

Cmd+K lists the hosts in .ssh/config and the SFTP connections you saved in Basil. Mint only reads Basil's list and never changes it; ssh asks for passwords itself.

When you log in with ssh in Fish, zsh or bash, Mint sends its shell scripts along, so prompts, commands, exit statuses and "read the output" work on the server as they do on your Mac. This works with zsh, bash and Fish 4 on the server; other shells start as usual. The scripts are temporary files that are deleted as the shell starts, and nothing is installed. ssh with a command, forwarding only or without a terminal stays as you typed it.

The action key works there too. Mint asks the server what a name in the output is, over the connection you already have, so there is no second login. A folder is gone to in the shell. A file is copied to this Mac and the copy is opened; changes to it do not go back to the server. The menu can also edit the file on the server, copy it to Downloads, or type its path.

Devices that have no real shell, such as routers, may refuse the login. Type `command ssh name` for those, or turn it off in Settings, Terminal. If you have made an ssh function or alias yourself, Mint leaves it alone.

## tmux

tmux keeps programs running when the connection is lost or Mint is closed. Mint shows a tmux session with its own means: each window of tmux is a tab, each pane a pane, and everything reads as in any other terminal. The keys for tabs and panes work on tmux: Cmd+T, Cmd+D and Cmd+Shift+D open new ones there, and tmux's own prefix key is not needed.

- "Connect with tmux" in the list of servers (Cmd+K) logs in and opens the session "mint" there, or makes it. "Start or Attach tmux Here" (Cmd+Option+T) does the same at the prompt you are at.
- "tmux Sessions..." (Cmd+Option+S) lists the sessions on this Mac or, at a server's prompt, on that server. Return opens one; the other buttons make a new one or end one, after asking. In tmux's own tabs the same list changes to another session, whose tabs take the place of these.
- You can also type `tmux -CC attach -t name`. It is the -CC that makes tmux work this way; without it tmux draws its own screen as before.
- "Detach from tmux" (Cmd+Option+Shift+T) closes the tabs, and everything goes on in tmux. So does Escape in the terminal where tmux was started. Closing a tab asks whether to detach or to end what runs in it. Quitting Mint detaches.

Prompts, commands and exit statuses are told in the tabs and panes that Mint opens, in zsh, bash and Fish 4. Mint starts those shells with its scripts, as it does on servers; tmux's settings stay as they are. Shells that were started in tmux elsewhere, or by a `default-command` of your own, go without. On a server the action key finds files and folders in tmux's tabs too, as at the server's prompt, unless tmux runs on yet another machine behind it.

tmux 3.0 or newer is needed on the machine where it runs.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Mint is released under the [MIT License](LICENSE); vendored code keeps its own licences.
