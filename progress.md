# Progress

Read this at the start of every session, and update it in the same commit as the work. The plan is in `ROADMAP.md`.

## State

First round, "working core" (roadmap 0.1): built, tests pass, not released. The owner's feedback from daily use comes next, before 0.2.

Not checked yet, because no test can hear it:

- Speech by ear: Mint's voice, its speed after a key, the suggestion sound
- VoiceOver: that it stays quiet in the terminal while Mint's voice reads, that its own mode (`VoiceOverVoice`) neither cuts lines nor leaves long pauses, and that `stop()` silences it without a spoken blank
- The numeric keypad on a real keyboard
- Vim, less, htop, fzf and tmux by ear; highlight tracking is tested with made-up menus and Fish's completions only
- `scripts/release.sh`

## Decisions of the owner

- The engine is libghostty-vt, vendored; everything else is native Swift and must be fast and secure.
- While VoiceOver runs, who reads the terminal can be chosen; Mint's voice is the default. A setting and a key switch.
- Review keys are on the numeric keypad and always work. A review layer that is turned on and off serves keyboards without one, and the scrollback (Page Up, Page Down and so on). "We need a good design for this. The goal is to review."
- Fish's suggestions: a sound, then the whole command with the suggestion. No list.
- Tab completions: a virtual list ("1 of 3"), which takes the focus by itself after a pause. Up, Down, Return and Escape belong to it, letters and Space go to the shell. (Roadmap 0.2.)
- First round: the working core. Triggers, sounds, links and the completion list come after feedback.
- Building, releasing and signing work exactly as in Basil. Interoperability with Basil comes later.

## Decided by Claude (change if wrong)

- The review layer's design: Cmd+R or keypad Clear turns it on, Escape off. Its letters are tdsr's without Option, plus arrows, Page Up, Page Down, Home and End. All keys in `BuiltinCommands.swift`.
- Typing puts the review cursor back to the program's cursor and scrolls down.
- Command+E for the exit status; failed commands say theirs by themselves, successful ones do not.
- Any key stops speech; Control alone too. The answer to a key interrupts; output waits in line, and more than 500 waiting lines are skipped and counted.
- Defaults: character echo, "some" symbols (punctuation left to the voice), suggestion after 0.5 s, 20 ms of quiet before reading, left Option is Alt, Menlo 14, 50,000 lines.
- Full-screen programs are read when they open and in answer to keys; what they change by themselves (clocks, meters) is not read.
- Programs may set the clipboard (a setting) but never read it.
- Tabs are native window tabs. The window closes when its shell ends, unless the shell failed within a second.
- Version 0.1.0, bundle ID `com.flameborn.mint`, a simple leaf-and-prompt icon.

## Open questions

- Secure keyboard entry (keeps other apps from seeing keys, but may disturb VoiceOver and other tools): offer it?
- Should successful commands make a sound or say something?
- Should the review layer let unknown keys through to the shell instead of saying "No review command"?
