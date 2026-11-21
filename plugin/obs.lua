local commands = {
  ObsMap = { "open", "Open the project map" },
  ObsMapRefresh = { "refresh", "Regenerate the overview" },
  ObsExpand = { "expand", "Map or refresh the selected component" },
  ObsCancel = { "cancel", "Cancel the active agent request" },
}
for name, command in pairs(commands) do
  vim.api.nvim_create_user_command(name, function()
    require("obs")[command[1]]()
  end, { desc = command[2] })
end

vim.api.nvim_create_user_command("ObsSearch", function(args)
  require("obs").search(args.args)
end, { nargs = "*", desc = "Search the repository with an agent" })
