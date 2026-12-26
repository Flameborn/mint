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

## 0.2: completions, links and sounds (built, waiting for feedback)

- Tab completions as a list: "2 of 3", with the command typed so far; Fish, zsh and bash. Matches of Fish's history search (Ctrl+R) are read
- List of links, files and `file:line` places; open, copy, go to
- Sounds and words for the bell, success, failure, long commands, other tabs, edges, suggestions and completions
- Search in the scrollback, with counted matches
- Settings per program
- The action key with its menu: folders, files (at their line in an editor), addresses, commands and commits

## 0.3: triggers and watching (built, waiting for feedback)

- Triggers by text or regular expression, program and colour: sound, words, silence, notification, typing after asking, marking the line for the review cursor
- "Tell me when" a command ends, prints a text, or is quiet for 10 seconds, also from elsewhere
- Summary of output with its errors and warnings, and keys from one to the next
- Progress by each ten percent, tones or lines, also from programs' own reports (OSC 9;4)
- List of the tab's commands: go to, read, copy output, run again

## 0.4: programs that fill the screen (first part built)

- Table cells with their column titles
- Parts of split screens: read, follow or silence one
- Nine marked places, read by key or when they change
- Colours of lines in words, or by another pitch
- Checked in tests with vim and less, and in trial sessions with Neovim, fzf, lazygit, htop and tmux
- Still open: checks with coding agents

## 0.5: together with Basil (built)

- Mint opens a window in a folder it is handed, which is how Basil starts terminals. Basil lists it among its terminals
- Files dropped or pasted from Basil or the Finder become quoted names
- Show in Basil, in the menu of the action key
- Cmd+B shows the shell's folder in Basil
- Mint runs scripts that other apps hand it (`docs/other-apps.md`)
- Basil's Start menu runs its terminal commands in Mint, when that is the chosen terminal
- Shift+Return in Basil's command line runs the command in Mint, when that is the chosen terminal; Return stays in Basil, in the background
- Each app keeps its own settings; only the list of servers is shared

## Later

- **Terminal** (built: colour themes with a minimum contrast; the windows of last time; split panes; profiles; inline images, announced and recognised on request; keys sent as other keys or text; animated images; ligatures). Drawing with Metal is not needed: a window of 200 by 60 cells is drawn in 2 ms, and in 15 ms with another colour in every cell
- **Speech** (built: voices for typing, prompts and messages; a pronunciation dictionary; emoji and code reading; language detection): braille display output that follows the review cursor (last: it needs someone with a display to test it)
- **Servers** (built: a list of the hosts in .ssh/config and of Basil's connections; commands and exit statuses over SSH; tmux in Mint's tabs and panes, with a list of its sessions, and the files there)
- **Scripting** (built: Lua plugins for commands, reading rules and events, with permissions for typing, the shell and the network; Shortcuts and AppleScript)
- **Comfort** (built): updates inside the app, quick terminal on a global key, a guide at the first launch

## Quality, in every version

- Every feature works by keyboard alone and is checked with VoiceOver
- Accessibility audits run in the UI tests; reading logic is tested against real shells
- Speed: parsing off the main thread, only changed lines are drawn, a key's answer is heard at once
- Security: output is untrusted. It cannot read the clipboard, open links or run anything by itself; pasting asks before it runs commands
