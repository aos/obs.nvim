local completions = { "cancel", "expand", "refresh", "search" }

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
    require("obs")[name](args)
  elseif args == "" then
    require("obs")[name]()
  else
    error("Obs: " .. name .. " takes no arguments", 0)
  end
end, {
  nargs = "*",
  desc = "Open, refresh, or search the project map",
  complete = function(lead, line, cursor)
    if not line:sub(1, cursor):match("%f[%w]Obs%s+%S*$") then
      return {}
    end
    return vim.tbl_filter(function(name)
      return vim.startswith(name, lead)
    end, completions)
  end,
})
