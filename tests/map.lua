local api = vim.api
local tmp = vim.fn.tempname()
local root = tmp .. "/repo"
local obs = require("obs")
local fake = vim.fs.normalize(vim.fn.getcwd() .. "/tests/fake-agent.lua")

local function run()
  vim.env.XDG_CACHE_HOME = tmp .. "/cache"
  vim.fn.mkdir(root .. "/src", "p")
  vim.fn.writefile({ "fn helper() void {}", "fn start() void {", "    helper();", "}" }, root .. "/src/main.zig")
  vim.fn.writefile({ "{ enable = true; }" }, root .. "/config.nix")
  vim.fn.writefile({ "1", "2", "3" }, tmp .. "/outside.txt")
  vim.opt.runtimepath:prepend(vim.fn.getcwd())
  vim.cmd.cd(root)
  vim.cmd.runtime("plugin/obs.lua")
  local command = { vim.v.progpath, "--headless", "-u", "NONE", "-l", fake }
  obs.setup({ command = command })

  local errors = {}
  vim.notify = function(message, level)
    if level == vim.log.levels.ERROR then
      errors[#errors + 1] = message
    end
  end

  local spinner_ns = assert(api.nvim_get_namespaces()["obs.progress"])
  local function spinner_text(buf, row)
    local mark = api.nvim_buf_get_extmark_by_id(buf, spinner_ns, 1, { details = true })
    if #mark > 0 then
      assert(mark[1] == row - 1, "spinner is on the wrong row")
      return mark[3].virt_text[1][1]
    end
  end

  vim.fn.writefile({ "" }, root .. "/.repair-overview")
  vim.cmd.ObsMap()
  local buf = api.nvim_get_current_buf()
  local initial = assert(spinner_text(buf, 1), "build spinner did not start")
  assert(initial:find("Building map…", 1, true))
  assert(vim.wait(5000, function()
    local text = spinner_text(buf, 1)
    return text and text ~= initial
  end), "build spinner did not animate during retry")
  assert(vim.wait(5000, function() return api.nvim_buf_line_count(buf) > 2 or #errors > 0 end), "map did not load")
  assert(not spinner_text(buf, 1), "build spinner remained after success")
  assert(#errors == 0, errors[1])
  assert(vim.deep_equal(vim.fn.readfile(root .. "/.overview-attempts"), { "initial", "repair" }))
  vim.fn.delete(root .. "/.repair-overview")
  vim.fn.delete(root .. "/.overview-attempts")
  local function line(fragment)
    for i, s in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if s:find(fragment, 1, true) then
        return i
      end
    end
  end
  local function goto_line(lnum)
    api.nvim_win_set_cursor(0, { assert(lnum), 0 })
  end
  local function key(keys)
    api.nvim_feedkeys(vim.keycode(keys), "xt", false)
  end

  local function check_hover(expected)
    key("K")
    assert(api.nvim_get_current_buf() == buf, "hover took focus")
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_get_config(win).relative ~= "" then
        local lines = api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false)
        assert(vim.deep_equal(lines, expected), vim.inspect(lines))
        api.nvim_win_close(win, true)
        return
      end
    end
    error("hover did not open")
  end

  local app = assert(line("Application ○"))
  local config = assert(line("Configuration ○"))
  assert(api.nvim_buf_get_lines(buf, app - 1, app, false)[1] == "Application ○    src")
  local highlight_ns = assert(api.nvim_get_namespaces()["obs.highlight"])
  local function highlights(lnum)
    local text = api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
    local result = {}
    for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, highlight_ns, { lnum - 1, 0 }, { lnum - 1, -1 }, { details = true })) do
      result[mark[4].hl_group] = text:sub(mark[3] + 1, mark[4].end_col)
    end
    return result
  end
  assert(vim.deep_equal(highlights(app), { ObsComponent = "Application", ObsSource = "src" }))
  local relationship = assert(line("u Configuration"))
  assert(vim.deep_equal(highlights(relationship), {}))
  assert(api.nvim_buf_get_lines(buf, relationship - 1, relationship, false)[1] == "  u Configuration")
  assert(vim.fn.foldclosed(relationship) == app)
  goto_line(app)
  key("zo")
  goto_line(relationship)
  check_hover({ "uses Configuration", "Loads configuration for the application", "Source: src/main.zig:3" })
  key("<C-]>")
  assert(api.nvim_win_get_cursor(0)[1] == config)
  key("<C-t>")
  assert(api.nvim_win_get_cursor(0)[1] == relationship)

  local function spinner()
    return spinner_text(buf, app)
  end

  goto_line(app)
  vim.fn.writefile({ "" }, root .. "/.slow-details")
  key("ge")
  local frame = assert(spinner(), "spinner did not start")
  assert(vim.wait(5000, function() return spinner() ~= frame end), "spinner did not animate")
  vim.cmd.ObsCancel()
  assert(not spinner() and line("Application ○"), "cancellation did not restore the marker")

  obs.setup({ command = command, timeout_ms = 400 })
  key("ge")
  assert(vim.wait(5000, function() return #errors > 0 end), "expected a timeout")
  assert(errors[1]:find("timed out after 0.4 seconds", 1, true), errors[1])
  assert(not spinner() and line("Application ○"), "timeout did not restore the marker")
  errors = {}
  vim.fn.delete(root .. "/.slow-details")

  obs.setup({ command = command })
  vim.fn.writefile({ "" }, root .. "/.retry-details")
  key("ge")
  assert(vim.wait(5000, function() return vim.uv.fs_stat(root .. "/.retry-running") ~= nil end), "details retry did not start")
  assert(spinner(), "spinner did not stay active during the retry")
  assert(vim.wait(5000, function() return line("c helper") or #errors > 0 end), "component did not expand")
  assert(#errors == 0, errors[1])
  assert(not spinner() and not line("Application ○"), "mapped component still has a marker")
  local caller, call, target = line("start    "), assert(line("c helper")), assert(line("  helper    "))
  assert(api.nvim_buf_get_lines(buf, call - 1, call, false)[1] == "    c helper")
  assert(line("c callback()  [unresolved]"))
  assert(vim.fn.foldclosed(caller) == caller, "open component fold was not restored")
  assert(vim.deep_equal(highlights(caller), { ObsSource = "src/main.zig:2" }))
  goto_line(caller)
  check_hover({ "start", "function", "Starts processing", "Defined at: src/main.zig:2" })
  key("zo")
  goto_line(call)
  check_hover({ "calls helper", "Runs the helper", "Call site: src/main.zig:3" })
  key("<C-]>")
  assert(api.nvim_win_get_cursor(0)[1] == target, "tag jump failed")
  check_hover({ "helper", "Kind not recorded", "Returns a value", "Defined at: src/main.zig:1" })
  key("<C-t>")
  assert(api.nvim_win_get_cursor(0)[1] == call, "tag return failed")
  key("gF")
  assert(api.nvim_buf_get_name(0) == root .. "/src/main.zig", "source jump failed")
  assert(api.nvim_win_get_cursor(0)[1] == 3, "source line failed")

  vim.cmd("ObsSearch where is the helper called?")
  assert(vim.wait(5000, function() return vim.bo.buftype == "quickfix" or #errors > 0 end), "search did not open")
  assert(#errors == 0, errors[1])
  local items = vim.fn.getqflist()
  assert(#items == 1 and items[1].lnum == 3)
  key("gm")
  assert(api.nvim_get_current_buf() == buf and api.nvim_win_get_cursor(0)[1] == caller, "reveal failed")

  local qf_id = vim.fn.getqflist({ id = 0 }).id
  vim.cmd("ObsSearch outside")
  assert(vim.wait(5000, function() return #errors == 1 end), "bad source was not rejected")
  assert(errors[1]:find("source path", 1, true))
  vim.cmd("ObsSearch malformed")
  assert(vim.wait(5000, function() return #errors == 2 end), "bad JSON was not rejected")
  assert(errors[2]:find("JSON", 1, true))
  assert(vim.fn.getqflist({ id = 0 }).id == qf_id, "search failure changed quickfix")

  vim.cmd("ObsSearch cancel me")
  assert(vim.wait(5000, function() return vim.uv.fs_stat(root .. "/.agent-running") ~= nil end), "agent not started")
  vim.cmd.ObsCancel()
  assert(vim.fn.getqflist({ id = 0 }).id == qf_id)

  vim.fn.writefile({ "" }, root .. "/.invalid-overview")
  vim.cmd.ObsMapRefresh()
  assert(assert(spinner_text(buf, 1)):find("Refreshing map…", 1, true))
  assert(line("c helper"), "refresh hid the old map")
  assert(vim.wait(5000, function() return #errors == 3 end), "bad overview was not rejected")
  assert(not spinner_text(buf, 1), "refresh spinner remained after failure")
  assert(line("c helper"), "failed refresh lost the expanded map")
  assert(vim.deep_equal(vim.fn.readfile(root .. "/.overview-attempts"), { "initial", "retry" }))
  vim.fn.delete(root .. "/.invalid-overview")

  vim.cmd.ObsMapRefresh()
  assert(spinner_text(buf, 1), "refresh spinner did not start")
  vim.cmd.ObsCancel()
  assert(not spinner_text(buf, 1) and line("c helper"), "cancelled refresh changed the map")

  vim.cmd.ObsMapRefresh()
  assert(vim.wait(5000, function() return line("Application ○") ~= nil end), "refresh did not load")
  assert(not spinner_text(buf, 1), "refresh spinner remained after success")

  vim.cmd.bwipeout({ args = { tostring(buf) } })
  obs.setup({ command = { "no-agent-required-to-open-cache" } })
  vim.cmd.ObsMap()
  assert(api.nvim_buf_line_count(0) > 2, "cached map did not load")
  assert(not spinner_text(api.nvim_get_current_buf(), 1), "cached map has a spinner")
  assert(#errors == 3, errors[4])
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(tmp, "rf")
assert(ok, err)
print("Map and search smoke test passed")
