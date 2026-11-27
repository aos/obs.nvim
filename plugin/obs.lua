local completions = { "cancel", "expand", "history", "refresh", "search" }

vim.api.nvim_create_user_command("Obs", function(opts)
  local name, args = opts.args:match("^%s*(%S+)%s*(.-)%s*$")
  if not name then
    require("obs").open()
    return
  end
  if not vim.tbl_contains(completions, name) then
    error("Obs: unknown subcommand: " .. name, 0)
  end
  if name == "search" then
    require("obs").search(args)
  elseif name == "history" then
    if args ~= "" and args ~= "clear" then
      error("Usage: Obs history [clear]", 0)
    end
    require("obs").history(args)
  elseif args == "" then
    require("obs")[name]()
  else
    error("Obs: " .. name .. " takes no arguments", 0)
  end
end, {
  nargs = "*",
  desc = "Open, refresh, or search the project map",
  complete = function(lead, line, cursor)
    local prefix = line:sub(1, cursor)
    if prefix:match("%f[%w]Obs%s+history%s+%S*$") then
      return vim.startswith("clear", lead) and { "clear" } or {}
    end
    if not prefix:match("%f[%w]Obs%s+%S*$") then
      return {}
    end
    return vim.tbl_filter(function(name)
      return vim.startswith(name, lead)
    end, completions)
  end,
})
