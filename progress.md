# Progress

Read this at the start of every session, and update it in the same commit as the work. The plan is in `ROADMAP.md`.

## State

Roadmap 0.1 to 0.3, most of 0.4 and 0.5 are built and tested, not released. What is open stands in `ROADMAP.md`. The owner's feedback from daily use comes next.

Not checked yet, because no test can hear it:

- Speech by ear: Mint's voice, its speed after a key, the suggestion sound
- VoiceOver: that it stays quiet in the terminal while Mint's voice reads, that its own mode (`VoiceOverVoice`) neither cuts lines nor leaves long pauses, and that `stop()` silences it without a spoken blank
- The numeric keypad on a real keyboard
- Full-screen programs by ear. Tests run vim and less for real; regions are tested with a made-up tmux screen. fzf 0.76, Neovim 0.13 and lazygit 0.69 were driven through real sessions on 2026-12-26 (portable builds, not installed) and what was said was checked in text; so were htop 3.5 and tmux 3.8, which are installed now. Their patterns are in `ScreenReaderTests` and `RegionTests`. Of coding agents, only Claude Code's question about trusting a folder was tried (2.1.358), and the setup of rea-agents 7.2.0, both in real sessions with the speech checked in text
- Sounds, tones and notifications on a real desktop
- `scripts/release.sh`
- The UI tests since panes were added, `testPanes` among them: macOS asked for a password to allow automation. Panes are checked by package tests with real shells
- ssh to another machine. Tests log in to an sshd on this Mac with zsh, bash and Fish as the server's shell; Linux, routers and jump hosts were not tried

To watch: on 2026-12-24 the audit in `testListsOfLinksAndCommands` reported "Parent/Child mismatch" once; five runs after it passed. The cause is not known.

Also to watch: when all tests of MintUI run together, `spinnersSayWorkingOnceAndBarsTheirSteps`, `otherTabsAndLongCommandsAreToldElsewhere` and `watchesAndHistory` fail now and then (2026-12-26: 3 of 4 runs of commit 427103c). The first gets "added 5" before "Working", the others never hear that their command ended. The first passes by itself. The cause is not known.

Tests of whole sessions run side by side, so a program that prints on a clock can be ahead of what Mint has read. Let it wait for the test instead, as `progressIsToldInSteps` does with files.

To confirm by the owner: speech sometimes stopped after much use of the review cursor, until another app was in front (2026-12-26). Found with made-up keys, not in Mint itself: `AVSpeechSynthesizer` goes silent when texts are stopped and said back to back, less than half a millisecond apart (macOS 27.3: 2 s after 5 of them, more than 12 s after 60), as when keys pile up while Mint is busy. `SystemVoice` now leaves 5 ms and says only the newest. It also numbers its texts, because macOS reports stopped ones as finished too, and replaces a synthesizer that does not start a text within 1.5 s. That is logged: `log show --last 1h --predicate 'subsystem == "com.flameborn.mint"'`. If speech stops again without a line there, the cause is elsewhere (keys, focus).

## Decisions of the owner

- The engine is libghostty-vt, vendored; everything else is native Swift and must be fast and secure.
- While VoiceOver runs, who reads the terminal can be chosen; Mint's voice is the default. A setting and a key switch.
- Review keys are on the numeric keypad and always work. A review layer that is turned on and off serves keyboards without one, and the scrollback (Page Up, Page Down and so on). "We need a good design for this. The goal is to review."
- The review layer uses arrows, Page Up, Page Down, Home and End, no letters for moving. Ctrl+Home and Ctrl+End go to the top and bottom of the review cursor's screen, Ctrl+Page Up and Ctrl+Page Down to the first and last screen. Letters that do not move (S, T, G, F, A, W, R, C, Q, P, N) stay. All other keys do nothing and say nothing.
- Edges are said short: Start, End, Top, Bottom.
- The exit status is said by itself only for failures, and only when the prompt that was read does not include it. Successful commands make no sound.
- The shell is chosen from a list of the registered shells, or Custom with a path.
- Secure keyboard entry: off, at password prompts, or always. With character echo on, keys at password prompts say star.
- Fish's suggestions: a sound, then the whole command with the suggestion. No list.
- Tab completions: a virtual list ("1 of 3"), which takes the focus by itself after a pause. Up, Down, Return and Escape belong to it, letters and Space go to the shell. (Roadmap 0.2.)
- First round: the working core. Triggers, sounds, links and the completion list come after feedback.
- Building, releasing and signing work exactly as in Basil.
- An action key in the review cursor, with Shift a menu, "so you don't need to type as much if you choose to". On a folder it goes there in the shell. On a file it opens the default app, or the editor chosen in the settings when the output names a line. The menu always has the others.
- The action key is Return in the review layer and Enter on the keypad, with Shift the menu. Back to the Cursor is Backspace and keypad Shift+0; a selection starts with R and keypad Shift+5.
- Basil shows what Mint sends in its active pane, in the current tab.
- Basil and Mint never share settings; each has its own. The one exception is servers.
- The owner has no braille display, so braille output comes last and needs a tester.
- Basil's command line runs in the background, as in Total Commander; only a key of its own runs a command in a terminal (Shift+Return in Basil).
- Basil's Start menu runs commands for a terminal in the chosen one: Mint, WezTerm, iTerm2 or Terminal.
- GitHub blocks `pull_request_target` in public repositories since 2026-12-02, so the Changelog workflow had stopped. The owner chose to do without that event instead of allowing it: `pull_request` checks the description with a token that can only read, and a push to master adds the entries of the pull requests it merged (`scripts/changelog-pr.py --push`). Basil does the same.
- When typing moves the choice in fzf and the like to another item, it is said after a pause, as with completions.
- Going to another tab with a key says the title of its terminal, if it has one.
- Cmd+Shift+Left and Right move the tab. (Cmd+Option+Left and Right stay with the search matches.)
- Spinners are not read; Mint says "Working". Progress bars are told by their position, without their symbols.
- The quick terminal's key is Ctrl+Shift+T; Ctrl+Option is VoiceOver's.
- Images are announced. A key recognises the one under the review cursor; nothing is recognised by itself.
- Mint's voice changes only between languages chosen in the settings, not among all. Every voice has its own rate, pitch and volume.
- A guide at the first launch: who speaks, reviewing, the action key, where all commands are.
- Plugins are written in Lua and see the terminal. With permission they use the network, run shell commands, and type and send commands without anyone pressing Return: "You enable it, so you know what the plugin does."
- A list in the settings says what a program gets instead of a key, for all programs or one.
- Password prompts on servers are recognised too.
- Mint can be controlled with Shortcuts and AppleScript.
- Cmd+Q asks while a command runs in any tab or pane: Quit, Don't Quit, and a checkbox "Never ask again".
- Previous and next word in the review stay in the line, as characters do.
- The review cursor keeps its column when it moves between lines, if possible, so that tables are easier to read.
- Cmd+S turns the reading of new output on and off, and says only "Speech on" or "Speech off". (Q in the review layer stays, because S is the exit status there.)
- Keys can be defined that send a command with Return.
- Cursor tracking can be turned on and off, as in TDSR. On, the review cursor goes to the line of the cursor and follows it; off, it moves freely, also while new text is printed.
- Punctuation can be turned on and off, as in TDSR. Off, symbols such as "greater" are not spoken.
- The settings are as in Basil: a sidebar of categories instead of the row of radio buttons, no group around the page, and one group for each added language, not one for each control.
- In opencode's lists, "current" is said after the item in use, which only a small square marks.

## Decided by Claude (change if wrong)

- The review layer's design: Cmd+R or keypad Clear turns it on, Escape off. All keys are in `BuiltinCommands.swift`.
- Cursor tracking is on at first, for all windows, and is kept. Its keys are Cmd+Option+R and O in the review layer. On, it follows also in the review layer, whenever the program's cursor moved, but not during a selection. Off, typing and leaving the review layer keep the place too; only Back to the Cursor goes there. Until it is first moved, the review cursor is at the cursor either way.
- The kept column: moving by line and by page keeps it. Until a move within a line (word, character, start, end, table cell, a match of the search) it is the start of the line, not the column of the program's cursor. On a line that ends before it the cursor stands behind the text, and a word or character there is blank, because the last word would belong to another column; left goes to the last character. Top, bottom, commands, errors and marks begin at the start of the line again.
- Punctuation (Cmd+Option+U, U in the review layer) is one switch for all windows and is kept. Off wins over profiles, rules for programs and code reading, which then tells only the indentation. On brings back the level chosen before, or "some" if that was "none".
- With punctuation off, and at the level "none", Mint takes the symbols out itself, because the voices of macOS say some of them (">", "="). Full stops, commas, quotes, brackets and the like still go to the voice, for its pauses. Check marks and crosses are still said, since they tell what passed. Minus and percent signs are left out too. Words of the user's own for symbols are still said.
- "<" never reaches a voice of macOS (`SystemVoice.withoutTags`): before a word it is a pause, by itself "less". Tried on macOS 27.3: WinTalker drops what follows it, up to the whole rest; Kate, Samantha, Alex, Eloquence, FlexVoice, Orpheus and Profivox do not. TDSR writes "&lt;" instead, which these other voices read aloud. macOS 26, where TDSR met this, is older than what Mint needs.
- Single characters are named also with punctuation off, and so is what a key asked for when it has nothing but symbols: "blank" would be wrong.
- Typing scrolls down, but not while the review layer is on.
- Tables: up to three lines above a table that do not name its columns (the month of `cal`, or a command line without marks) are titles: half of their words stand over several columns, or half of the columns have no word. A title is read whole, as one cell: left and right say Start and End there. This needs at least three lines below the titles, since fewer have common gaps by chance.
- Ctrl+Page Down goes to the last line, not to the first line of the last screen. On the keypad, Shift+Minus and Shift+Plus are top and bottom of the screen.
- Current line, word and character (with spelling) have no keys in the layer; they are on the keypad and can be given keys in Settings.
- A number in the prompt counts as the exit status when it was not there after the last command that succeeded; signal names count too. A right-hand prompt is not read, so a status shown only there is said.
- The login shell heads the shell list, because Homebrew's Fish is usually not in /etc/shells.
- Secure keyboard entry is off by default.
- In the completion list, Tab and Shift+Tab move too. The list opens after 0.4 s; typing on continues what was typed, not the item.
- No sound but the alert for the bell, Glass for a long command (10 s) that ended elsewhere, and Tink for a suggestion.
- Links: only web, mail and ftp addresses and documents are opened; what would run is shown in the Finder.
- The action key takes what the review cursor is on, else the only thing in its line; with several it asks with a menu. An earlier command is typed without running it, a commit runs `git show`.
- It runs commands only at an empty prompt. Without the shell's marks it types them and leaves Return to the user. Names with control characters are never typed. The output of ssh is not looked up on this Mac.
- After typing something for the user, the review layer goes off; after going to a folder it stays on.
- Cmd+Return and Cmd+Shift+Return stay as action keys outside the layer; O is free again. Cmd+B, and B in the layer, show the shell's folder in Basil. M and Shift+M go to marked lines.
- Cmd+K for servers, as in Basil. Hosts come from .ssh/config, then the SFTP connections saved in Basil, marked "from Basil" and read each time from its settings (never written; no passwords are there; its start folder is not used). Basil reads .ssh/config itself, so nothing goes the other way. (Include is followed, Match and wildcards are left out); connecting runs ssh in a new tab. Names that ssh would take as options are refused.
- ssh takes Mint's scripts along by default (a setting). Fish, zsh and bash get an `ssh` function unless the user has one. The scripts travel in the login command, so there is no second connection or password question. The greeting of the server is printed by Mint's script, because sshd leaves it out then; "Last login" is not shown.
- The action key on servers asks over ssh's own connection: `mint-ssh` makes ssh open a control socket in a private folder of the tab, or links to the one the user's configuration names. Only names in the line the cursor is on are asked for, when the key is pressed.
- A file on a server opens as a copy on this Mac, up to 100 MB, marked as downloaded so macOS checks it. Copies are in the temporary folder, which macOS empties by itself. Changes are not sent back; the menu has "Edit on the Server", with vi unless an editor in the terminal is set.
- Panes: Cmd+D and Cmd+Shift+D as in iTerm2. Moving is Cmd+Ctrl+arrows, not Cmd+[ and Cmd+], which many layouts (Hungarian too) cannot type. Cmd+F6 goes to the next pane, Cmd+Ctrl+Return shows only one, Cmd+Ctrl+Shift+arrows move the edge.
- Panes that are not active behave like background tabs: their output is not read. Reading a second pane while working in the first is not offered yet.
- While VoiceOver runs, it reads the pane's label as the focus moves, so Mint does not say it too.
- Cmd+W closes the pane first, then the tab; Cmd+Shift+W the tab with all panes. The review layer, search and quiet belong to a pane.
- In the list of commands, ssh now stands before what ran on its server, as on the screen.
- Code reading: Cmd+Option+C, D in the layer. The key holds for its tab; a program's rule turns it on by itself.
- Emoji are left to the voice by default, which knows them in its own language; names are English.
- Text gets a contrast of at least 4.5 to 1 by default, by making it lighter or darker. Text in exactly the background's colour stays hidden; lines, blocks and Powerline signs keep their colours.
- Themes: Mint, High Contrast and Solarized, each light and dark, chosen for the light and the dark appearance. The words for colours stay the same in every theme.
- Mint starts with one new window unless the setting asks for those of last time. Only folders and places are kept, nothing is run again.
- Voices: output has the main voice; typing and reviewing, prompts, and Mint's messages use it until they get their own. VoiceOver keeps its own voice and pitch.
- Pitch of coloured lines (off by default): red 1.3, yellow 1.15, other colours 0.85.
- Pronunciations match whole words unless told otherwise, and are not applied to letters while typing.
- A .command or .tool script handed over by another app is run at the first prompt of a new window, as Terminal does. If macOS marked it as downloaded, Mint asks, with Do Not Run as the default. Any other file only opens its folder.
- Triggers ask each time before they type. Notifications ask for permission when the first is due.
- In a program without a followed part, what it changes by itself stays unread, except what it prints after Return. In a followed part, lines that only scrolled are not read again.
- Option types a symbol where the layout has an ASCII symbol there and no other way to type it with the same key (Hungarian: @, [, ], \\, |, #, and so on), else it is Alt. As Alt it is never reported to the engine as consumed: the engine would then send the plain letter.
- Keypad keys with Shift that have no command do nothing.
- Command+E for the exit status; failed commands say theirs by themselves, successful ones do not.
- Any key stops speech; Control alone too. The answer to a key interrupts; output waits in line, and more than 500 waiting lines are skipped and counted.
- Defaults: character echo, "some" symbols (punctuation left to the voice), suggestion after 0.5 s, 20 ms of quiet before reading, left Option is Alt, Menlo 14, 50,000 lines.
- Full-screen programs are read when they open and in answer to keys; what they change by themselves (clocks, meters) is not read.
- When a full-screen program closes, what was printed since it opened is read, with the prompt.
- Where a program hides the cursor (lazygit), letters count as commands: the chosen item is read, or what changed when no item did. When a dialog closes, the item chosen behind it is read again.
- With the cursor in a framed box, or in a pane beside others as in tmux, only that part of the line counts. A pane needs a dividing line over the whole height; panes beside each other in only one half of the screen are not told apart yet.
- After Return in a full-screen program, what it prints at the cursor is read until the next key, so commands in tmux are read as outside it. A line still being written (a progress bar) is read when it is done. Other panes stay unread unless followed.
- The choice that typing moves in fzf is a highlight that stands by itself in another row than the cursor, so search matches and selections in editors do not count. It is said only when it changed; "No match" when none is left. It uses the pause of the completion list.
- A highlight inside the shell's command line is never the chosen item of a list, only one below it: Fish highlights there what the history was searched for. Without the shell's marks this cannot be told apart. Fish leaves out the command it suggests already, so Up starts with the one before it.
- Tildes that vim, Neovim and less put after the end of a file are left out when a page is read.
- A background that most of the screen has is the program's theme, not a highlight.
- An area with its own background that holds an item in yet another one is a panel (`Panel`), as the dialogs of opencode: its background is no highlight, and while the cursor is in it, only its items and its part of the line count. A panel needs three rows of its own, more than the item has. When a key other than typing opens one with a chosen item, or puts another in its place, what stands above the field is read, then the field and "Selected:" with the item.
- The small square (U+25AA) means "current" only before an item in a panel; elsewhere it can mean anything.
- opencode 2.5.1 was recorded in tmux on 2026-12-27 (models, integrations, command palette, slash commands; 80, 100 and 200 columns, its default dark theme) and replayed through `ScreenReader`, with the speech checked in text. Not tried: by ear in Mint itself, other themes, and dialogs over a running conversation. Known: a dialog without a list (the API key) is no panel.
- Lists that mark the chosen item with a symbol, or leave the others faint (`ChoiceList`: Claude Code, clack, Inquirer): when one appears, "Selected:" and the item follow its text, because symbols are not read. Boxes are said behind the item as "checked" or "not checked", and Space says only the new state. A pointer alone is no list, since prompts begin with the same symbols: another item must stand beside it, or the item left must still be there.
- When a program that hid the cursor removes its list and writes further up, only words that were not on the screen before are read, then the prompt.
- Known: after Ctrl+C twice, Claude Code's chosen answer and its hint are read once more before its last message, because it leaves the cursor above them.
- Cmd+1 to Cmd+8 go to a tab, Cmd+9 to the last, as in browsers. The title is said however the tab was changed, also while VoiceOver runs; a tab without a title says its place ("Tab 2 of 3").
- Moving a tab does not go around at the ends ("Start", "End"). The new place is said, not the title. In tmux the two windows are swapped, so the order stays after detaching. Not tried on screen yet.
- "Working" is said once for each command, with the words beside the spinner; later only new words, at most every 2 seconds. The Progress setting "none" turns it off too.
- A position is a percentage, sizes ("1.2/5.5 MB") or, beside a bar, counts ("3/10"). A finished line keeps its words and loses only the bar; a page of a full-screen program is read whole. Checked with npm, Homebrew, pip and curl on 2026-12-26; cargo, tqdm and wget only by their usual lines.
- The arrow before headings ("==>") is not read, except when all symbols are.
- Updates work as in Basil (its updater, its checks, Release builds only by themselves), with one difference: an automatic check opens no window, because Return typed for the shell would install the update and end the shells. It is said once, and the item in the Mint menu then reads "Update to Mint 0.2.0...". Tested with made-up releases and small test apps; a real update can be tried only once Mint has two releases.
- The quick terminal is one window with a shell that goes on while it is hidden. Its key again hides it and goes back to the app before; it does not hide by itself when another app comes to the front. It has no tabs, starts in the home folder, is not among the windows of last time, and its title begins with "Quick Terminal". The key works only while Mint runs, and can be changed or removed in Settings, Keys, "In every app". Not tried on screen yet: whether macOS lets Mint come to the front from every app.
- The guide's text gets the focus on each page, so VoiceOver reads it; without VoiceOver Mint's voice does. It names the keys as they are bound. It opens at the next normal launch when Mint was started by a folder or script from another app, and is in the Help menu as Getting Started. People who had Mint before see it once too.
- A line changes the voice only when macOS is at least 90 percent sure and it has two words and eight letters outside paths, options, numbers and code. English is always among the languages compared, so tool output is not taken for the next best one. Whole lines only; a line in two languages gets one voice.
- Prompts and Mint's own messages keep their voice, and so does everything read by VoiceOver. A new language starts with the rate, pitch and volume of the usual voice. Not heard by ear yet.
- A profile belongs to a window or tab; its panes share it. Its command runs only when the profile is opened, not in new panes or in the windows of last time. New tabs (Cmd+T) have no profile. A profile without a folder starts in the home folder; when its folder is gone, its command does not run and that is said.
- The keys for the rate change the profile's rate where it has one, else the general one; never that of another language. Roles with a voice of their own keep it. Rules for programs win over the profile.
- Each profile is a command. When one is deleted its keys go back to what had them. Settings, Profiles was not tried on screen yet.
- Plugins follow Basil's rules: off until turned on, permissions named in `plugin.json` and asked for once, no files. The question also says what every plugin can do without a permission: read the terminals and the clipboard, speak, ask. LuaJIT's FFI is not offered (it would go around every permission) and its compiler is off, because compiled loops cannot be interrupted.
- Plugins cannot type at password prompts, and `run` types only at an empty prompt that the shell marks. A plugin is not told about commands it ran itself, or it could answer itself forever.
- Reading waits for a plugin's reading rule at most 0.1 s; one that is late three times in a row is stopped, and that is said. Triggers see lines as they were printed, before reading rules.
- A plugin never takes a key that something else has, nor a plain key of the shell.
- The three plugins that come with Mint stay inside the app instead of being copied to the Plugins folder as in Basil; a copy of the user's with the same id takes the place of Mint's, so an update never overwrites changes.
- The sidebar of the settings draws the chosen category itself, dark blue in light and light blue in dark, because white on the accent colour of macOS has too little contrast. The settings open 960 by 600 points, and at Voice. The groups of Settings, Sounds were wrong in the same way as those of the languages and are repaired too. The scroll area of a page stays, with the name of the page, as in Basil.
- Not run yet since the sidebar: the UI tests of the settings (`testShellPopUp`, `testTriggerSettings`, `testSettingsPassAccessibilityAudit`), which take over the screen. They were changed for it and compile; the accessibility tree is checked by `SettingsWindowTests`.
- Not tried on screen yet: Settings, Plugins, the questions of plugins and the Plugins menu.
- The question before quitting: Return is Quit, Escape is Don't Quit. "Never ask again" counts with either button; Settings, Terminal turns the question on again. It does not count what runs in tmux, which goes on, nor jobs in the background. Closing a tab or pane still asks always.
- Keys that send a command (`SentCommands`): each is a command of Mint in the menu My Commands, with its key in the same place as all others. It is sent only at an empty prompt, so it never joins what is typed there; a switch for each command sends it to a running program too. Never at password prompts. Without the shell's marks Mint cannot see whether the prompt is empty, and sends it anyway. A key held down sends once.
- Not tried on screen yet: the question before quitting and the settings for keys that send a command.
- Programs may set the clipboard (a setting) but never read it.
- Tabs are native window tabs. The window closes when its shell ends, unless the shell failed within a second.
- Version 0.1.0, bundle ID `com.flameborn.mint`, a simple leaf-and-prompt icon.

- Images: Kitty's protocol is the engine's; iTerm2's (OSC 1337 File, also in parts) is taken out of the output in `InlineImageFilter` and given to the engine as Kitty's. Only iTerm2's has names. A Kitty image that a program wants read from a file on this Mac is refused, and so is an iTerm2 file without `inline=1`. PNG, JPEG, GIF, WebP, HEIC, BMP and TIFF, at most 100 million pixels; more than 4096 on a side is made smaller. GIF, animated PNG and WebP are given to the engine as Kitty animations, at most 64 MB of pixels (larger ones are made smaller, or show their first picture) and 1000 pictures.
- Animations play only in a window that can be seen, and not when macOS is set to reduce motion or not to play animated images. They are announced once, as "Animated image"; those of Kitty's protocol only as "Image".
- Ligatures (Settings, Look) are off at first: they show other characters than those that are read and typed. Only words of plain ASCII characters are joined.
- An image like the last one within a second is not announced (videos); more than five at once are told as a number. With reading of new output off, none are.
- Recognise Image is Cmd+Option+I, and I in the review layer. Until the review cursor is moved it takes the last image in the window, since the cursor stands below what was printed. What the image shows is said in English, because macOS has no other names.
- Not tried: images inside tmux, and animations and ligatures by eye on a real screen. A test checks that an image is drawn the right way up.

- tmux (control mode, `tmux -CC`): windows are tabs, panes are panes, and tmux decides their sizes. Mint's own commands use the session "mint", made when it is not there. Cmd+Option+T starts or attaches, Cmd+Option+Shift+T detaches; both can be changed in Settings, Keys.
- The list of tmux sessions (Cmd+Option+S) asks tmux itself in its tabs, the login shell on this Mac, or the server over the connection `mint-ssh` keeps; other servers cannot be asked. Sessions are opened and ended by their number. New names may have letters, digits, spaces, - and _, since tmux gives other characters a meaning. A change of session, also one made by a command typed in tmux, replaces the tabs. Not tried: the list on screen and with VoiceOver.
- In a tmux tab Cmd+T makes a window of tmux, Cmd+N an ordinary window of Mint. Closing a tmux tab always asks, with Detach as the default; closing a pane asks only when a program runs in it. tmux tabs are not among the windows opened again at the next launch, and do not count when Mint asks about running programs.
- When another program switches tmux's window or pane, Mint does not follow: the keys would move without the user. What Mint opened itself gets the keys.
- The terminal where tmux was started takes no keys but Escape, which detaches.
- Any program can print the sequence that starts control mode. So only numbers from it are sent back, never names, and Escape leaves within 3 seconds even if nothing answers.
- Windows and panes that Mint opens in tmux get its scripts as the command of that one pane (`TmuxShell`), never through tmux's options, and not when the user has a `default-command`. A session made within the last 10 seconds, with one plain shell, has that shell started again with them. ssh inside tmux is plain ssh. The setting for scripts on servers counts for tmux too.
- In tmux on a server, names are looked up over the connection of the ssh that tmux runs through; for `ssh -t host tmux -CC`, which "Connect with tmux" uses, `mint-ssh` adds one. Mint asks only when the host's name and the number of tmux's process are the same there, or files of a machine in between would be found. What `ssh` typed on a server prints is not looked up at all.
- Password prompts elsewhere: Mint asks the machine itself whether the echo of that terminal is off (`stty`), when the cursor stands behind a line that ends with a colon. On a server it asks over the connection `mint-ssh` keeps, in tmux through tmux (`if-shell`, since `run-shell` shows its output in the user's pane), in tmux on this Mac by looking at the terminal. Where nobody can be asked (plain ssh, ssh with a command, containers) the words decide: "password", "passphrase" and their like in some 20 languages. Not recognised: a question without a colon at its end there, and other words where nobody can be asked.
- Keys sent as something else: Mint's own commands go first, and the settings page says when a key is taken by one. A replacement for the program in front goes before one for all. What is read is what the pressed key would read, unless one known key or Return is sent. Option in a sent key is always Alt. Text knows \e, \r, \n, \t and \x with two digits. The list is on the page Keys, under "Show".
- A key for every app that is a letter released macOS's keyboard layout more than once, which could end Mint; corrected.
- Checked with the real tmux 3.8a, also over an ssh connection that was killed. Not tried: older versions, tabs on screen, dragging edges with the mouse, VoiceOver.
- Shortcuts and AppleScript are always on, without a setting: macOS asks before an app may control Mint, and shortcuts are made by the user. They send text the way plugins do (`pluginRun` and its like), so it is refused at password prompts, at a command line in use and with control characters. For plugins such a command has the runner "automation".
- `do script` opens a new window unless a terminal is given, as in Terminal; the Shortcuts action uses the terminal used last unless told otherwise. A shortcut stops when its command fails, unless that is turned off.
- AppleScript was checked with an invisible app that has Mint's dictionary and sends scripts to itself; the Shortcuts actions only as far as that macOS's tools find them in the built app. Not tried: the actions inside Shortcuts, Siri, how long macOS lets a shortcut wait.

## Open questions

- Does secure keyboard entry disturb VoiceOver or other tools? Off by default until it was tried.
