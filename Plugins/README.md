# Plugins for Mint

A plugin is a folder with a `plugin.json` and Lua code. Put it in `~/Library/Application Support/Mint/Plugins` (Settings, Plugins has a button that opens it), choose "Look for Plugins" and turn it on. A plugin is off until you turn it on; Mint then says what it may do. After changing its files, choose "Reload".

Mint comes with three plugins, which are also examples: Short Log Lines changes how lines are read, Git in Words adds a command with a key, Test Summary reacts to what commands print. To change one, copy its folder ("Show in Finder") into the Plugins folder. Your copy then takes the place of Mint's.

## A first plugin

`hello/plugin.json`:

```json
{
  "id": "com.example.hello",
  "name": "Hello",
  "version": "1.0",
  "description": "Says where you are.",
  "permissions": []
}
```

`hello/main.lua`:

```lua
mint.command {
  id = "where",
  title = "Say the Folder",
  keys = { "Ctrl+Shift+H" },
  run = function(ctx)
    mint.say(ctx.terminal:info().folder or "Not on this Mac", { interrupt = true })
  end,
}
```

`id`, `name` and `version` are needed. `main` names another file than `main.lua`. `author` is optional.

## Permissions

Every plugin can read what the terminals show and the clipboard, speak, and ask you things. For more it has to name permissions in `plugin.json`:

| Permission | Allows |
|---|---|
| `type` | `terminal:type`, `terminal:run`, `terminal:answer`: typing and running commands in your terminals, without asking |
| `shell` | `mint.shell`: commands in the background |
| `network` | `mint.http`: requests to any web address |

When a new version of a plugin asks for more, it does not get it until you turn the plugin off and on again.

## The terminal

`ctx.terminal` is the terminal something happened in, `mint.terminal()` the one you are in. Mind the colon.

| Function | Gives or does |
|---|---|
| `terminal:info()` | `folder` (nil on servers), `title`, `program`, `command` (nil when none runs), `server` (true or false) |
| `terminal:screen()` | the lines the window shows |
| `terminal:output()` | the lines the last command printed, or the running one so far (at most 5000) |
| `terminal:line()` | the line the review cursor is on |
| `terminal:input()` | what is typed at the prompt |
| `terminal:history()` | the commands of this window, oldest first: `command`, `status`, `seconds`, `folder` |
| `terminal:run(command)` | runs a command at the prompt |
| `terminal:run(command, { wait = true })` | the same, waits for its end and gives `command`, `status`, `seconds`, `folder`, `output` |
| `terminal:type(text)` | puts text at the cursor without Return |
| `terminal:answer(text)` | types text and Return for the program that runs |

`run`, `type` and `answer` give `true`, or `nil` and what stood in the way: something runs or is typed already, the text has control characters, a password is asked for, or the shell did not start the command (a mistake in it, for example, which takes 5 seconds to notice). They work on servers too.

```lua
local result, problem = ctx.terminal:run("make", { wait = true })
if not result then mint.say(problem) elseif result.status == 0 then ctx.terminal:run("make install") end
```

## Reading

```lua
mint.reader(function(line, info)
  if line:match("^DEBUG") then return false end   -- not read
  return line:gsub("https?://%S+", "link")        -- read like this
end)
```

The function gets every line before it is read. It returns the text to read, `false` for silence, or nothing to leave it. `info` has `kind` ("output" or "prompt"), `command` (the one that runs or ran last) and `program`. The screen does not change.

Speech waits for this function, so it has to be quick: all lines together have a tenth of a second. If it takes longer, the lines are read as they are, and after three times in a row Mint stops the plugin. Functions that wait do not work in it.

## Events

```lua
mint.on("line", function(line) end)       -- line.text, line.terminal
mint.on("start", function(command) end)   -- command.command, .folder, .terminal
mint.on("finish", function(command) end)  -- also .status, .seconds, .output (a list of lines)
```

`status` is missing when the shell did not tell it, and `output` when the next command ran already. A plugin is not told about commands it ran itself, or it could answer itself forever; `plugin` is the id of another plugin that ran the command. `start` and `finish` need shell integration, which Fish, zsh and bash have in Mint.

## Commands

`mint.command` takes `id`, `title`, `run`, and if you like `keys` and `review` (keys of the review layer). The command is in the menu Plugins and in the list of all commands, and its keys can be changed in Settings, Keys. A key that is used already is not taken away; the log then says so. Keys without Cmd, Ctrl or Option belong to the shell, except function keys and the keypad. Leave out Ctrl+Option, which is VoiceOver's.

## Everything else

| Function | Does |
|---|---|
| `mint.say(text, { interrupt = true })` | speaks; without `interrupt` after what is being read |
| `mint.sound(name)` | plays a sound of macOS, such as "Glass" |
| `mint.notify(text)` | shows a notification |
| `mint.ask(question, text)` | asks for text; nil when cancelled |
| `mint.confirm(question, button)` | true or false |
| `mint.choose(title, { "One", "Two" })` | the number of the choice, or nil |
| `mint.clipboard()`, `mint.copy(text)` | reads and sets the clipboard |
| `mint.sleep(seconds)` | waits; the terminal goes on |
| `mint.store.get(name)`, `mint.store.set(name, value)` | keeps values for the next time: text, numbers, true and false, tables |
| `mint.json.encode(value)`, `mint.json.decode(text)` | JSON |
| `mint.shell(command, { folder = , input = })` | runs `/bin/sh -c`, by default in the terminal's folder; gives `status` and `output` |
| `mint.http { url = , method = , headers = , body = , timeout = }` | gives `status`, `headers` (names in small letters) and `body` |
| `mint.log(...)`, `print(...)` | writes to the log in Settings, Plugins |
| `mint.plugin` | `id`, `name` and `version` |

Ask questions only from commands. A question that appears while you type would get your keys.

Text in the terminal comes from programs and servers. Do not put it into a command for `mint.shell` or `terminal:run` as it is: it could hold a command of its own.

## Lua

The language is Lua 5.1 with `string`, `table`, `math`, `coroutine`, `bit`, and `os` with `time`, `clock`, `date` and `difftime`. There are no files, no `io` and no `debug`. `require("parts.words")` loads `parts/words.lua` from the plugin's folder. Functions of Mint raise an error when they are used wrongly; the error is said and written to the log. The files of a plugin are text in UTF-8, and `#text` counts bytes.
