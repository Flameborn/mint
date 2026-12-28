# Changelog

Write new entries under "Unreleased" as you go. `scripts/release.sh` turns that section into the next version's notes.

Entries for merged pull requests are added by the Changelog workflow from the pull request's description, with a link and the contributor's name (see CONTRIBUTING.md).

## Unreleased

## 0.1.0 - 2026-12-28

- The first version of Mint: a terminal that speaks. It reads output, typing, cursor movement, prompts, exit statuses (unless your prompt shows them), and the highlighted item of menus and completion lists.
- Fish, zsh and bash work without changes to your configuration. Fish's suggestions are announced with a sound and then the whole command.
- Review the screen and the scrollback with the numeric keypad, or with the review layer (Cmd+R) on keyboards without one.
- Mint's own voice, with language, voice, rate, pitch and volume, or VoiceOver. Cmd+Option+V switches.
- At password prompts each key says star. Secure keyboard entry (Settings, Terminal) can keep other apps from seeing what you type, at password prompts or always.
- Choose the shell from the ones registered on your Mac, or enter the path of another.
- Tab completions are a list: Up and Down read each with its command and place ("2 of 3"), Return takes it, Escape closes.
- The action key (Return in the review layer, Enter on the numeric keypad, or Cmd+Return) opens or goes to what the review cursor is on: folders and files that ls, Git, grep and others print, addresses, earlier commands and commits. With Shift it opens a menu of everything that can be done there, also with the word and the line. Files open at their line in the editor you choose in Settings, Editor.
- Show in Basil goes to a folder or file in Basil, and Cmd+B to the folder the shell is in (needs a version of Basil newer than 1.2.0).
- Typing and reviewing, prompts and Mint's own messages can each have a voice of their own (Settings, Voice).
- Settings, Words: say how words and symbols are spoken, or that they are not.
- Coloured lines can be read in another pitch: red highest, yellow a little higher (Settings, Reading).
- Triggers can mark lines; M and Shift+M in the review layer go from one to the next.
- Other apps can hand Mint a script (.command or .tool) to run in a new window. Downloaded scripts ask first.
- Split a tab into panes with Cmd+D (right) and Cmd+Shift+D (below), and move between them with Cmd+Ctrl and the arrows. Mint says which pane you are in and what runs there. Cmd+W now closes the pane first; Cmd+Shift+W closes the whole tab.
- The action key works on servers: it goes to folders there, opens a copy of files, and its menu can edit a file on the server or copy it to Downloads.
- On servers you log in to with ssh, prompts, commands and exit statuses are told apart too, with zsh, bash and Fish 4. Nothing is installed there. It can be turned off in Settings, Terminal.
- Commands that Mint types for you no longer say "blank" first.
- Cmd+K lists the servers in your .ssh/config and connects in a new tab or right here.
- Code reading (Cmd+Option+C, or D in the review layer) says all symbols, and how far lines are indented when that changes. It can be on for single programs, such as an editor.
- Emoji can be read by name with repeated ones counted, or left out. Check marks, crosses and arrows are named, and the stars of spinners are not read.
- Colours: themes for light and dark, among them two with high contrast, and colour files of iTerm2 (Settings, Look). Text that would be hard to see is drawn with a contrast of at least 4.5 to 1; you can choose more or none.
- Mint can start with the windows, tabs and panes of last time, in their folders (Settings, Terminal).
- Lists of links and files (Cmd+Shift+L), of the pane's commands (Cmd+Shift+H) and of everything Mint can do (Cmd+Shift+P). Files that would run a program are shown in their folder, not opened.
- Search in the scrollback (Cmd+F), and keys to the previous and next error or warning.
- Sounds and words for events, triggers for lines that match, and settings for single programs, all in Settings.
- "Tell me when" a command ends, prints a text or is quiet, in the Watch menu. Progress is told every ten percent, or by rising tones.
- In full-screen programs, read, follow or silence one part of the screen. Tables can be read cell by cell, also those with a title above them, such as the month in `cal`, and up to nine places marked and read when they change.
- Folders open in Mint (`open -a Mint folder`), and files dropped or pasted become quoted names.
- Symbols that a keyboard layout has on Option, such as @ on Option+V, are typed even where Option is Alt.
- Cursor tracking (Cmd+Option+R, O in the review layer, or Settings, Reading): on, the review cursor goes to the cursor whenever that moves, as when you type or a program prints. Off, it stays where you put it.
- Cmd+Option+U, or U in the review layer, turns punctuation and symbols such as "greater" on and off (also in Settings, Reading). Off, they are left out of everything that is read; single characters are still named as you type and review.
- Voices that take "<" for the start of a tag, such as WinTalker, no longer leave out the rest of the text.
- Many review keys in quick succession no longer silence Mint's voice for seconds. If macOS does not start to speak a text for another reason, Mint notices after 1.5 seconds and says it again with a fresh voice.
- All keys can be changed in Settings, Keys.
- The categories of the settings are a list at the side: Up and Down change the page at once. VoiceOver finds the page right beside it, without a group to enter first, and each language added under Voice is one group.
- Keys of your own can send a command with Return: Settings, Keys, "Keys that send a command of yours". The commands are also in the menu My Commands.
- Quitting while a command runs can be allowed for good: the question has a checkbox "Never ask again", and Settings, Terminal turns it on again. Loops and functions of the shell now count as running too, also when a tab or pane is closed. Escape is Don't Quit.
- Cmd+S turns the reading of new output on and off and says "Speech on" or "Speech off". It was Cmd+Option+Q.
- Previous and next word in the review stay in the line and say "Start" or "End" at its edges.
- The review cursor keeps its column when you move by line or page, so you can go down one column of a table and read its word in each line. Where a line has nothing in that column, the word is blank.
- Fixed: with part of a command typed, Up and Down in Fish read only that part instead of the whole command found in the history.
- Fixed: with Option as Alt, Option with a letter (such as Option+E, Option+B or Option+F) typed the plain letter instead of doing what the shell binds to it. ([#1](https://github.com/Flameborn/mint/pull/1), thanks to [@johanntan](https://github.com/johanntan))
- What you choose in fzf is read when it closes, and so is anything else that was printed while a full-screen program was open, with the prompt.
- Neovim: the arrow keys read the line or character you move to, not the status line, and the tildes after the end of a file are not read.
- Programs that hide the cursor, such as lazygit, read the chosen item after every key. Text fields in boxes read only what you type.
- Programs with a background colour of their own no longer count as highlighted all over.
- Dialogs with a background of their own, such as the lists of models and providers in opencode, are read item by item as you move, without what is behind them. When one opens, Mint says its title and the selected item. The model in use is read with "current" after its name.
- When typing in fzf moves the choice to another item, that item is read after a short pause, or "No match" when nothing is left.
- Commands in tmux are read like outside it: their output, also when it comes later or scrolls, and only from the pane you are in. Typing beside another pane no longer repeats the whole line.
- htop reads the chosen item when its menus open, instead of the whole list of processes.
- Cmd+1 to Cmd+8 go to a tab, Cmd+9 to the last one. Changing tabs says the title of the terminal, or its place when it has none.
- Spinners of npm, Homebrew and others are not read: Mint says "Working" once, with what is being done when the program tells.
- Progress bars are told every ten percent without their symbols, also those of curl, pip, Homebrew and others that show sizes instead of percentages.
- Lines with a percentage are read whole in full-screen programs, no longer only the number.
- Mint finds new versions on GitHub at launch and once a day, and says so; Check for Updates in the Mint menu shows what is new and installs it. Settings, Terminal turns the automatic check off.
- Quick terminal: Ctrl+Shift+T brings up one terminal from any app while Mint runs, and the same key goes back to where you were. What runs in it goes on. Settings, Keys, "In every app" changes the key.
- A guide of four short pages opens at the first launch: who speaks, reading the screen, the action key and finding everything else. It is read aloud with or without VoiceOver, and stays in the Help menu as Getting Started.
- Cmd+K also lists the SFTP connections saved in Basil, with their user, port and key file.
- Plugins in Lua, in Settings, Plugins: they add commands with keys, change how lines are read and react to what commands print. With your permission they type and run commands in your terminals, run commands in the background and use the network. All are off until you turn them on. Three come with Mint: Short Log Lines leaves out dates and times, Git in Words says what changed (Ctrl+Shift+G), Test Summary says how many tests failed. How to Write Plugins in the same place explains how to make your own.
- Profiles, in Settings: kinds of tabs with a name, each with its folder, a command to run, a shell, a voice with its rate, pitch and volume, reading, colours and text size of its own. What a profile does not set is as everywhere. Cmd+Option+P lists them, the Profiles menu opens each, and each can have a key. The name stands in the title and is said when you change to the tab.
- Lines in other languages can be read by a voice for that language. Choose the languages in Settings, Voice, Other languages; without any, nothing changes. Each has its own voice, rate, pitch and volume. Short lines, and lines Mint is not sure of, keep the usual voice.
- Images that programs show in the terminal, as imgcat does, are drawn and announced with their size, and with their name when the program tells it. The review cursor finds them line by line. Cmd+Option+I, or I in the review layer, reads the text in the image at the review cursor and says what it probably shows. macOS does this on your Mac, and only when you press the key.
- tmux with Mint's own tabs and panes: "Connect with tmux" in the list of servers, "Start or Attach tmux Here" (Cmd+Option+T), or `tmux -CC` typed by you. Each window of tmux is a tab and each pane a pane, with the usual keys and reading features; commands and exit statuses are told in what Mint opens there. When you detach (Cmd+Option+Shift+T), quit or lose the connection, everything goes on in tmux and is there when you come back; what was on the screen before is not read again.
- Keys can be sent to programs as other keys or as text: Settings, Keys, "Keys sent to programs as something else". Each replacement counts everywhere or in one program only.
- Password prompts are recognised on servers and in tmux too: each key says star there, and secure keyboard entry works.
- A key for every app that contains a letter could make Mint quit unexpectedly. This is fixed.
- Shortcuts and AppleScript can control Mint: open terminals, run commands and use what they print, type text, and do any of Mint's own commands. In Shortcuts, search for Mint. How it works, with examples, is in docs/automation.md.
- Cmd+Option+S lists the tmux sessions on this Mac, or on the server you are on: open one, make a new one or end one. In tmux's tabs it changes to another session.
- In tmux's tabs on a server the action key finds files and folders too.
- Animated images (GIF, PNG and WebP) move, and are announced once as "Animated image". They stand still when macOS is set to reduce motion.
- Fonts with ligatures can join characters, such as an arrow for "->": Settings, Look. Off at first.
- Text in many colours is drawn faster.
- Cmd+Shift+Left and Cmd+Shift+Right move the tab, and Mint says its new place. In tmux the window moves too.
- Questions with a list, such as Claude Code asking whether you trust a folder, are read with all their answers and the selected one, and the arrow keys read the answer you move to.
- Installers with lists to choose from, such as the setup of REA, read only the item you move to, also when the list scrolls, and whether it is checked. Space says "checked" or "not checked".
- When such a list is cancelled with Ctrl+C, the program's last message and the prompt are read, no longer "blank".
