# Shortcuts and AppleScript

Other apps can open terminals in Mint, run commands there and get what they printed. Shortcuts needs no code; AppleScript can do the same and look at every open terminal.

Both are held to the same rules:

- A command runs only at an empty prompt. If something is typed there or a program runs, you get an error, and nothing is typed.
- Nothing is typed at a password prompt.
- A command is one line. Join several with `&&` or `;`.
- To wait for a command, Mint has to know where the prompt is. zsh, bash and Fish 4 tell it.

## Shortcuts

Search for Mint in the list of actions:

| Action | What it does |
|---|---|
| Run Command | runs a command in the terminal used last, a new window or a new tab, waits for its end and gives back what it printed. If the command fails, the shortcut stops, unless you turn that off |
| Open Terminal | opens a window or tab, in a folder or with a profile |
| Get from Terminal | gives back the last output, last command, exit status, text on the screen, folder, program or title |
| Type Text in Terminal | types text, with Return if you want to answer a program |
| Do Mint Command | does any of Mint's own commands, as Cmd+Shift+P lists them |

A shortcut can have a key of its own, or run from Spotlight, the menu bar or Siri. "Open a terminal in Mint" and "Get the last output from Mint" are there without making a shortcut.

If Mint does not run, it is started, with its first window. For long commands turn off "Wait Until It Ends": macOS may stop a shortcut that waits long.

## AppleScript

Script Editor shows all words under File, Open Dictionary, Mint. The first time an app controls Mint, macOS asks you whether it may; System Settings, Privacy & Security, Automation changes that.

Run a command in a new window:

```applescript
tell application "Mint" to do script "top"
```

Run one where you are, and use what it prints:

```applescript
tell application "Mint"
    set changes to do script "git status --short" in current terminal with waiting
    if last exit status of current terminal is 0 then display dialog changes
end tell
```

A script waits two minutes at most, unless it says otherwise:

```applescript
with timeout of 3600 seconds
    tell application "Mint" to do script "make" in current terminal with waiting
end timeout
```

Look for a terminal that is free:

```applescript
tell application "Mint"
    repeat with one in terminals
        if not busy of one then return folder of one
    end repeat
    create tab at "~/Documents" profile "Work"
end tell
```

Answer a program, and do one of Mint's own commands:

```applescript
tell application "Mint"
    type text "yes" in current terminal with submitting
    perform "review.line"
end tell
```

A terminal has these properties: `id`, `name`, `folder`, `program`, `busy`, `screen text`, `last command`, `last output` and `last exit status`. Terminals are in the order they were opened; panes count too. A new terminal knows its folder once its prompt is there.
