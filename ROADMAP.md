# Roadmap

Where Mint is going. The order is the plan, not a promise; feedback from daily use changes it. Details and decisions are in `progress.md`, what changed for users in `docs/changelog.md`.

The goal: everything a sighted person gets from a modern terminal at a glance, available by ear and by keyboard, as fast as they get it.

## 0.1: a working core (built, waiting for feedback from daily use)

- The terminal: libghostty-vt engine, Kitty keyboard protocol, true colour, 50,000 lines of scrollback, windows and tabs
- Fish, zsh and bash with prompt, command, exit status and folder reporting, without changes to the user's files
- Reading of output, typing, cursor movement, prompts and progress lines
- Highlight tracking by colour in menus, pickers and completion lists
- Fish suggestions: a sound, then the whole command
- Review by line, word, character, page and command: numeric keypad and review layer
- Mint's voice or VoiceOver, with language, voice, rate, pitch and volume
- Settings for voice, reading, terminal and keys

## 0.2: completions, links and sounds

- **Completion list.** Tab completions as a virtual list: "1 of 3", Up and Down move, each item is read with the command typed so far, Return accepts, Escape dismisses. It takes the keys after a pause by itself; letters and Space keep going to the shell. History search (Ctrl+R) the same way.
- **Links.** A list of the links, file paths and `file:line` places on the screen, in a command's output or in the scrollback. Open, copy, or go to one. Following the link under the review cursor. Paths open in Basil or the editor of your choice.
- **Sounds.** For the bell, success, failure, a long command that ended, new output in another tab, the edge of the scrollback, and per colour if wanted. Each with its own sound or none, spoken text or none, like in Basil.
- **Search** in the scrollback, with matches read in their lines and counted.
- **Per-program settings.** For example no key echo in vim, all symbols in Python.

## 0.3: triggers and watching

- **Triggers.** A pattern in the output (text or regular expression, optionally only of one program, or only in one colour) plays a sound, says something, sends a notification, silences or rewrites the line, puts a mark there, or types text after asking.
- **Watching.** "Tell me when this command ends", "when it prints something", "when it has been quiet for 10 seconds", also while another app is in front.
- **Long output.** A summary first: how many lines, how many of them red or yellow, and keys to go from one error to the next.
- **Progress.** Bars and percentages as rising tones or every so many percent, instead of repeated lines. The progress reports programs send (OSC 9;4) read directly.
- **Command history of a tab** as a list: command, status, duration, folder; go to, copy or read each output, run it again.

## 0.4: programs that fill the screen

- **Tables.** Columns recognised in output such as `ls -l`, `docker ps` or `kubectl get`: move by cell and hear the column's title.
- **Regions.** Split screens (tmux, vim windows, htop) by their borders; review and follow one region alone, silence another such as a clock.
- **Watched places.** Mark a line or an area and hear it with one key or whenever it changes.
- **Diffs and colours in words.** Added and removed lines, errors and warnings named or given a different voice or pitch while reading.
- Checked profiles for vim and Neovim, less and man, htop, fzf, lazygit, tmux, and coding agents that redraw their screen.

## 0.5: together with Basil

- Open a terminal in Basil's folder, and Basil at the shell's folder with a file selected
- Drop, paste and send file names between them, quoted correctly
- Shared look, sounds, voice settings and key names
- Mint as Basil's terminal for its command line, by a documented interface that other apps can use too

## Later

- **Terminal**: split panes, profiles, colour themes, saved window arrangements, find and replace of keys sent, inline images (Kitty and iTerm2) with their descriptions, drawing with Metal if CoreText is ever too slow, ligatures
- **Speech**: different voices for output, typing and prompts; a pronunciation dictionary; emoji and code reading modes; language detection; braille display output that follows the review cursor
- **Servers**: shell integration over SSH, tmux control mode, an SSH host list shared with Basil
- **Scripting**: Lua plugins like Basil's for triggers, commands and reading rules; AppleScript or Shortcuts
- **Comfort**: command palette, update check inside the app, quick terminal on a global key, a first-launch guide

## Quality, in every version

- Every feature works by keyboard alone and is checked with VoiceOver
- Accessibility audits run in the UI tests; reading logic is tested against real shells
- Speed: parsing off the main thread, only changed lines are drawn, a key's answer is heard at once
- Security: output is untrusted. It cannot read the clipboard, open links or run anything by itself; pasting asks before it runs commands
