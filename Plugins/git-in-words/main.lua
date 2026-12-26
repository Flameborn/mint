local function part(parts, count, words)
  if count > 0 then parts[#parts + 1] = count .. " " .. words end
end

mint.command {
  id = "status",
  title = "Git Status in Words",
  keys = { "Ctrl+Shift+G" },
  run = function(ctx)
    local info = ctx.terminal:info()
    if info.server or not info.folder then return mint.say("The folder is not on this Mac", { interrupt = true }) end
    -- Runs in the background, in the terminal's folder.
    local result = mint.shell("git status --porcelain=v2 --branch", { folder = info.folder })
    if result.status ~= 0 then return mint.say("This is not a git repository", { interrupt = true }) end

    local branch, ahead, behind = "no branch", 0, 0
    local staged, changed, new, conflicts = 0, 0, 0, 0
    for line in result.output:gmatch("[^\n]+") do
      branch = line:match("^# branch.head (.+)") or branch
      local a, b = line:match("^# branch.ab %+(%d+) %-(%d+)")
      if a then ahead, behind = tonumber(a), tonumber(b) end
      local index, folder = line:match("^[12] (.)(.)")
      if index then
        if index ~= "." then staged = staged + 1 end
        if folder ~= "." then changed = changed + 1 end
      end
      if line:match("^%? ") then new = new + 1 end
      if line:match("^u ") then conflicts = conflicts + 1 end
    end

    local parts = { branch }
    part(parts, conflicts, "with conflicts")
    part(parts, staged, "staged")
    part(parts, changed, "changed")
    part(parts, new, "new")
    if #parts == 1 then parts[2] = "nothing changed" end
    part(parts, ahead, "to push")
    part(parts, behind, "to pull")
    mint.say(table.concat(parts, ", "), { interrupt = true })
  end,
}
