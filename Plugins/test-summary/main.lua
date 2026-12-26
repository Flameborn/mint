-- The names of failed tests, as the tools print them.
local failures = {
  "^FAILED (%S+)",              -- pytest
  "^test (.+) %.%.%. FAILED",   -- cargo
  "^%s*%-%-%- FAIL: (%S+)",     -- go
  "Test (.+) failed after",     -- Swift
}

local function summary(lines)
  local passed, failed, found, first = 0, 0, false, nil
  local swiftFailed = 0
  for _, line in ipairs(lines) do
    -- cargo prints one such line for each part of a project, so they are added up.
    if line:match("^test result:") or line:match("^=+ .*%d+ %a+.* in [%d.]+s") or line:match("^%s*Tests:?%s+%d") then
      found = true
      passed = passed + tonumber(line:match("(%d+) passed") or 0)
      failed = failed + tonumber(line:match("(%d+) failed") or 0)
    end
    -- Swift tells at the end how many tests ran, and only on their own lines which of them failed.
    local count = line:match("Test run with (%d+) tests?.- %a+ after")
    if count then
      found = true
      failed = failed + swiftFailed
      passed = passed + tonumber(count) - swiftFailed
      swiftFailed = 0
    elseif line:match("Test .+ failed after") then
      swiftFailed = swiftFailed + 1
    end
    if line:match("^%-%-%- PASS: ") then found, passed = true, passed + 1 end
    if line:match("^%-%-%- FAIL: ") then found, failed = true, failed + 1 end
    if not first then
      for _, pattern in ipairs(failures) do
        local name = line:match(pattern)
        if name and not name:match("^run with ") then
          first = name
          break
        end
      end
    end
  end
  if not found then return nil end
  if failed == 0 then return "All " .. passed .. " tests passed" end
  local text = "Tests failed: " .. failed
  if passed > 0 then text = text .. ", passed: " .. passed end
  if first then text = text .. ". The first is " .. first end
  return text
end

mint.on("finish", function(command)
  local text = summary(command.output or {})
  if text then mint.say(text) end
end)
