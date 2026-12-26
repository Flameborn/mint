-- Changes only what is read, never what is on the screen.

local longest = 300

-- What a log line may start with. Lua patterns: %d is a digit, %a a letter, ? "maybe".
local times = {
  "^%[?%d%d%d%d[-/]%d%d[-/]%d%d[T ]%d%d:%d%d:%d%d[%d.,]*Z?%]?%s+",               -- 2026-12-26 10:15:00.123
  "^%[?%d%d%d%d[-/]%d%d[-/]%d%d[T ]%d%d:%d%d:%d%d[%d.,]*[+-]%d%d:?%d%d%]?%s+",   -- 2026-12-26T10:15:00+01:00
  "^%a%a%a%s+%d%d? %d%d:%d%d:%d%d%s+",                                           -- Dec 26 10:15:00
  "^%[?%d%d:%d%d:%d%d[%d.,]*%]?%s+",                                             -- 10:15:00
}

mint.reader(function(line, info)
  if info.kind ~= "output" then return end
  for _, time in ipairs(times) do
    local rest, count = line:gsub(time, "", 1)
    if count > 0 and rest ~= "" then
      line = rest
      break
    end
  end
  if #line > longest then
    local start = line:sub(1, longest)
    -- Not in the middle of a character of several bytes.
    while start ~= "" and (line:byte(#start + 1) or 0) >= 128 and (line:byte(#start + 1) or 0) < 192 do start = start:sub(1, -2) end
    line = start .. ", and " .. (#line - #start) .. " more characters"
  end
  return line
end)
