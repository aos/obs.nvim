local M = {}

local pi = {
  "pi", "--no-session", "--no-extensions", "--no-mcp", "--no-skills",
  "--no-context-files", "--no-prompt-templates", "--no-approve",
  "--tools", "read,grep,find,ls", "-p",
}

function M.run(root, prompt, options, callback)
  local command = vim.list_extend({}, options.command or pi)
  if not options.command then
    if options.model then
      vim.list_extend(command, { "--model", options.model })
    end
    if options.thinking then
      vim.list_extend(command, { "--thinking", options.thinking })
    end
    command[#command + 1] = "--"
  end
  command[#command + 1] = prompt
  local timeout = options.timeout_ms or 300000
  return vim.system(command, { cwd = root, text = true, timeout = timeout },
    vim.schedule_wrap(function(result)
      if result.code == 124 then
        callback(nil, ("Agent timed out after %g seconds. Increase timeout_ms in obs.setup() for large components."):format(timeout / 1000))
        return
      elseif result.signal == 15 or result.code == 143 then
        callback(nil, "Agent was terminated (SIGTERM)")
        return
      elseif result.code ~= 0 then
        callback(nil, ("Agent failed (exit %d)"):format(result.code))
        return
      end
      local output = vim.trim(result.stdout or "")
      output = output:match("^```json%s+(.-)%s*```$") or output
      local ok, value = pcall(vim.json.decode, output)
      if not ok then
        callback(nil, "Agent did not return valid JSON", true)
      else
        callback(value)
      end
    end))
end

return M
