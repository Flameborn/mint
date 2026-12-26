extension LuaRuntime {
    /// Runs first in every plugin's state with the raw Mint functions as its argument. Raw
    /// functions answer (true, results...) or (false, message); the wrappers raise the message
    /// as a Lua error at the plugin's line. The raw table stays a local of this chunk, out of
    /// the plugin's reach (there is no debug library).
    static let prelude = #"""
    local raw = ...
    local unpack, select, type, error, pcall, tostring, ipairs = unpack, select, type, error, pcall, tostring, ipairs

    local function pack(...) return { n = select("#", ...), ... } end

    local function call(name, ...)
      local res = pack(raw[name](...))
      if not res[1] then error(res[2], 3) end
      return unpack(res, 2, res.n)
    end

    local function wrap(name)
      return function(...) return call(name, ...) end
    end

    mint = {}
    for _, name in ipairs({ "say", "sound", "ask", "confirm", "choose", "clipboard", "copy", "notify", "sleep", "shell", "http" }) do
      mint[name] = wrap(name)
    end
    mint.plugin = call("info")
    mint.store = { get = wrap("storeGet"), set = wrap("storeSet") }
    mint.json = { encode = wrap("jsonEncode"), decode = wrap("jsonDecode") }

    -- Terminals: mint.terminal() is the one in front, ctx.terminal the one something happened in.
    local Terminal = {}
    Terminal.__index = Terminal
    for _, name in ipairs({ "info", "screen", "output", "line", "input", "history", "type", "run", "answer" }) do
      Terminal[name] = function(self, ...)
        if getmetatable(self) ~= Terminal then error("call it with a colon: terminal:" .. name .. "()", 2) end
        return call("terminal", self.id, name, ...)
      end
    end
    local function terminal(id) return setmetatable({ id = id }, Terminal) end
    function mint.terminal() return terminal(call("front")) end

    function mint.command(spec)
      if type(spec) ~= "table" or type(spec.run) ~= "function" then error("mint.command needs a table with run, a function", 2) end
      local copy, run = {}, spec.run
      for key, value in pairs(spec) do copy[key] = value end
      copy.run = function(id) return run({ terminal = terminal(id) }) end
      return call("command", copy)
    end

    local readers, handlers = {}, { line = {}, start = {}, finish = {} }
    function mint.reader(reader)
      if type(reader) ~= "function" then error("mint.reader needs a function", 2) end
      readers[#readers + 1] = reader
      call("listen", "reader")
    end
    function mint.on(event, handler)
      if not handlers[event] then error("there is no event \"" .. tostring(event) .. "\", only line, start and finish", 2) end
      if type(handler) ~= "function" then error("mint.on needs a function", 2) end
      table.insert(handlers[event], handler)
      call("listen", event)
    end

    -- All lines at once. Answers what each becomes (text, or false for silence; true: as it is) and
    -- the first error.
    function __mint_read(lines)
      local results, problem = {}, nil
      for i, line in ipairs(lines) do
        local text, info = line.text, { kind = line.kind, command = line.command, program = line.program }
        for _, reader in ipairs(readers) do
          local ok, answer = pcall(reader, text, info)
          if not ok then
            problem = problem or tostring(answer)
          elseif answer == false then
            text = false
            break
          elseif type(answer) == "string" then
            text = answer
          end
        end
        if text == line.text then results[i] = true else results[i] = text end
      end
      return results, problem
    end

    -- One handler after the other; what one waits for holds up only those after it.
    function __mint_event(event, id, items)
      local problem
      for _, handler in ipairs(handlers[event]) do
        for _, item in ipairs(items) do
          item.terminal = terminal(id)
          -- pcall lets the functions that wait suspend the code in it.
          local ok, message = pcall(handler, item)
          if not ok then problem = problem or tostring(message) end
        end
      end
      if problem then error(problem, 0) end
    end

    local function log(...)
      local parts = {}
      for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
      raw.log(table.concat(parts, "\t"))
    end
    print = log
    mint.log = log

    -- No files, no binary chunks.
    dofile, loadfile = nil, nil
    local loadstring_ = loadstring
    loadstring = function(s, name)
      if type(s) == "string" and s:byte(1) == 27 then return nil, "binary chunks are not allowed" end
      return loadstring_(s, name)
    end
    load = function(source, name)
      if type(source) == "function" then
        local parts = {}
        while true do
          local piece = source()
          if piece == nil or piece == "" then break end
          parts[#parts + 1] = piece
        end
        source = table.concat(parts)
      end
      return loadstring(source, name)
    end
    local os_ = os
    os = { time = os_.time, clock = os_.clock, date = os_.date, difftime = os_.difftime }

    -- require: the plugin's own .lua files (a.b is a/b.lua), and bit.
    local loaded = { bit = bit, string = string, table = table, math = math, os = os, coroutine = coroutine }
    function require(name)
      if loaded[name] ~= nil then return loaded[name] end
      local source, chunkname = call("module", name)
      local chunk, err = loadstring(source, chunkname)
      if not chunk then error(err, 2) end
      local result = chunk(name)
      if result == nil then result = true end
      loaded[name] = result
      return result
    end
    """#
}
