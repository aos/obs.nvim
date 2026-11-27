local api = vim.api
local tmp = vim.fn.tempname()
local root = tmp .. "/Work Space/My Repo"
local obs = require("obs")
local fake = vim.fs.normalize(vim.fn.getcwd() .. "/tests/fake-agent.lua")

local function run()
  vim.env.XDG_CACHE_HOME = tmp .. "/cache"
  vim.fn.mkdir(root .. "/src", "p")
  vim.fn.writefile({ "fn helper() void {}", "fn start() void {", "    helper();", "}" }, root .. "/src/main.zig")
  vim.fn.writefile({ "{ enable = true; }" }, root .. "/config.nix")
  vim.fn.writefile({ "1", "2", "3" }, vim.fs.dirname(root) .. "/outside.txt")
  vim.opt.runtimepath:prepend(vim.fn.getcwd())
  vim.cmd.cd(root)
  vim.cmd.runtime("plugin/obs.lua")
  assert(vim.deep_equal(vim.fn.getcompletion("Obs ", "cmdline"), { "cancel", "expand", "history", "refresh", "search" }))
  assert(vim.deep_equal(vim.fn.getcompletion("Obs history cl", "cmdline"), { "clear" }))
  assert(vim.deep_equal(vim.fn.getcompletion("Obs re", "cmdline"), { "refresh" }))
  assert(#vim.fn.getcompletion("Obs search ", "cmdline") == 0)
  assert(not pcall(vim.cmd.Obs, "unknown"))
  assert(not pcall(vim.cmd.Obs, "refresh extra"))
  local command = { vim.v.progpath, "--headless", "-u", "NONE", "-l", fake }
  local agent = require("obs.agent")
  local run_agent = agent.run
  local requests = {}
  agent.run = function(directory, prompt, opts, callback)
    requests[#requests + 1] = { model = opts.model, thinking = opts.thinking }
    return run_agent(directory, prompt, opts, callback)
  end
  obs.setup({ command = command })
  local config = {
    command = command,
    model = "provider/default-model",
    thinking = "medium",
    map = { model = "provider/map-model", thinking = "high" },
    search = { thinking = "off" },
  }
  local map_options = { model = "provider/map-model", thinking = "high" }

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

  local cache_dir = vim.fn.stdpath("cache") .. "/obs"
  local hash = vim.fn.sha256(vim.uv.fs_realpath(root))
  local legacy = cache_dir .. "/" .. hash .. ".json"
  local legacy_lines = { '{"version":2,"nodes":[],"edges":[]}' }
  vim.fn.mkdir(cache_dir, "p")
  vim.fn.writefile(legacy_lines, legacy)

  vim.cmd.Obs()
  assert(vim.deep_equal(requests[#requests], {}), "unexpected model defaults")
  local buf = api.nvim_get_current_buf()
  local heading = "OBS  My Repo"
  assert(api.nvim_buf_get_lines(buf, 0, 1, false)[1] == heading .. "   ? help")
  local mark = api.nvim_buf_get_extmark_by_id(buf, spinner_ns, 1, { details = true })
  assert(mark[2] == #heading and mark[3].virt_text_pos == "inline")
  local function check_retry_hint()
    assert(not spinner_text(buf, 1), "build spinner remained")
    local hint = api.nvim_buf_get_lines(buf, 1, 2, false)[1]
    assert(hint and hint:find(":Obs refresh to retry", 1, true), "retry hint is missing")
  end

  assert(api.nvim_buf_line_count(buf) == 1, "retry hint is visible while building")
  vim.cmd.Obs("cancel")
  check_retry_hint()

  obs.setup({ command = { root .. "/missing-agent" } })
  vim.cmd.Obs("refresh")
  assert(#errors == 1, "agent start failure was not reported")
  check_retry_hint()
  errors = {}

  obs.setup(config)
  vim.fn.writefile({ "" }, root .. "/.repair-overview")
  vim.cmd.Obs()
  assert(api.nvim_buf_line_count(buf) == 1, "retry hint is visible after restarting the build")
  local initial = assert(spinner_text(buf, 1), "build spinner did not start")
  assert(initial:find("Building map…", 1, true))
  assert(vim.wait(5000, function()
    local text = spinner_text(buf, 1)
    return text and text ~= initial
  end), "build spinner did not animate during retry")
  assert(api.nvim_buf_line_count(buf) == 1, "retry hint is visible during the retry")
  assert(vim.wait(5000, function() return api.nvim_buf_line_count(buf) > 2 or #errors > 0 end), "map did not load")
  assert(not spinner_text(buf, 1), "build spinner remained after success")
  local cache = cache_dir .. "/Work-Space-My-Repo-" .. hash:sub(1, 12) .. ".json"
  assert(vim.uv.fs_stat(cache), "named cache was not written")
  assert(vim.deep_equal(vim.fn.readfile(legacy), legacy_lines), "legacy cache was changed")
  assert(#errors == 0, errors[1])
  assert(vim.deep_equal(vim.fn.readfile(root .. "/.overview-attempts"), { "initial", "repair" }))
  assert(vim.deep_equal(requests[#requests - 1], map_options), "build did not use map options")
  assert(vim.deep_equal(requests[#requests], map_options), "retry did not use map options")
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

  local function check_hover(expected, open)
    if open then
      open()
    else
      key("K")
    end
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

  check_hover({
    "Obs map",
    "",
    "ge          Map component details",
    "zo / zc     Open / close fold",
    "K           Inspect row",
    "Ctrl-] / Ctrl-T  Follow link / go back",
    "gf / gF     Open file / jump to line",
    "",
    "○ unmapped  ·  c calls  ·  u uses",
    "r references  ·  i imports",
    "~ details may be stale; ge to update",
    "",
    ":Obs search  Ask about the repo",
    ":Obs history Reopen saved searches",
    ":Obs refresh Rebuild the overview",
    ":Obs cancel  Stop the current request",
  }, function() key("?") end)

  local app = assert(line("Application ○"))
  local config_row = assert(line("Configuration ○"))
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
  assert(api.nvim_win_get_cursor(0)[1] == config_row)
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
  vim.cmd.Obs("cancel")
  assert(not spinner() and line("Application ○"), "cancellation did not restore the marker")

  obs.setup({ command = command, timeout_ms = 400 })
  key("ge")
  assert(vim.wait(5000, function() return #errors > 0 end), "expected a timeout")
  assert(errors[1]:find("timed out after 0.4 seconds", 1, true), errors[1])
  assert(not spinner() and line("Application ○"), "timeout did not restore the marker")
  errors = {}
  vim.fn.delete(root .. "/.slow-details")

  obs.setup(config)
  vim.fn.writefile({ "" }, root .. "/.retry-details")
  key("ge")
  assert(vim.deep_equal(requests[#requests], map_options), "expansion did not use map options")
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

  local question = "where is the helper called?"
  local search = "Obs search " .. question
  local uncached_prompt = require("obs.prompts").search(question, {})
  assert(not uncached_prompt:find("Cached map hints:", 1, true))
  local function search_hints()
    return vim.json.decode(vim.fn.readfile(root .. "/.search-hints")[1])
  end
  local hints = { { name = "Application", path = "src" }, { name = "Configuration", path = "config.nix" } }
  local original_snacks = package.loaded.snacks
  package.loaded.snacks = {}
  vim.cmd(search)
  assert(vim.deep_equal(requests[#requests], { model = config.model, thinking = "off" }),
    "search did not override thinking and inherit the model")
  assert(vim.wait(5000, function() return vim.bo.buftype == "quickfix" or #errors > 0 end), "search did not open")
  assert(#errors == 0, errors[1])
  local items = vim.fn.getqflist()
  assert(#items == 1 and items[1].lnum == 3 and items[1].text == "The helper call")
  assert(vim.deep_equal(search_hints(), hints), "search from source did not get compact map hints")
  key("gm")
  assert(api.nvim_get_current_buf() == buf and api.nvim_win_get_cursor(0)[1] == caller, "reveal failed")

  local picker
  package.loaded.snacks = { picker = { pick = function(opts) picker = opts end } }
  obs.setup(vim.tbl_extend("force", config, { search = { model = "provider/search-model" } }))
  vim.cmd("Obs search where is the helper defined?")
  assert(vim.deep_equal(requests[#requests], { model = "provider/search-model", thinking = config.thinking }),
    "search did not override the model and inherit thinking")
  assert(vim.wait(5000, function() return picker or #errors > 0 end), "picker did not open")
  package.loaded.snacks = original_snacks
  assert(#errors == 0, errors[1])
  hints[1].selected = true
  assert(vim.deep_equal(search_hints(), hints), "search from map did not mark the current component")
  local hits = picker.finder()
  assert(picker.format == "file" and picker.focus == "list" and #hits == 1)
  assert(hits[1].file == root .. "/src/main.zig" and vim.deep_equal(hits[1].pos, { 3, 0 }))
  assert(hits[1].text == "The helper call" and hits[1].comment == nil)
  local note_action = picker.win.list.keys.K[1]
  check_hover({ "The helper call" }, function() picker.actions[note_action](nil, hits[1]) end)

  local qf_id = vim.fn.getqflist({ id = 0 }).id
  vim.cmd("Obs search outside")
  assert(vim.wait(5000, function() return #errors == 1 end), "bad source was not rejected")
  assert(errors[1]:find("source path", 1, true))
  vim.cmd("Obs search malformed")
  assert(vim.wait(5000, function() return #errors == 2 end), "bad JSON was not rejected")
  assert(errors[2]:find("JSON", 1, true))
  assert(vim.fn.getqflist({ id = 0 }).id == qf_id, "search failure changed quickfix")

  vim.cmd("Obs search cancel me")
  assert(vim.wait(5000, function() return vim.uv.fs_stat(root .. "/.agent-running") ~= nil end), "agent not started")
  vim.cmd.Obs("cancel")
  assert(vim.fn.getqflist({ id = 0 }).id == qf_id)

  local history_path = cache:gsub("%.json$", "-history.json")
  local saved = vim.json.decode(table.concat(vim.fn.readfile(history_path), "\n"))
  assert(#saved == 2, "failed or cancelled searches were saved")
  assert(saved[1].query == "where is the helper defined?" and saved[2].query == question)
  assert(saved[2].results[1].location.path == "src/main.zig")

  local select = vim.ui.select
  local before_history = #requests
  local history_picker
  package.loaded.snacks = { picker = { pick = function(opts) history_picker = opts end } }
  vim.ui.select = function(entries, opts, on_choice)
    assert(vim.deep_equal(entries, saved))
    assert(opts.format_item(entries[2]) == question .. " (1 hits)")
    on_choice(entries[2])
  end
  vim.cmd.Obs("history")
  vim.ui.select = select
  package.loaded.snacks = original_snacks
  assert(#requests == before_history, "history called the agent")
  assert(history_picker.title == "Obs search: " .. question)
  assert(vim.deep_equal(history_picker.finder(), hits), "saved results did not reopen")
  vim.cmd.Obs("history clear")
  assert(not vim.uv.fs_stat(history_path) and vim.uv.fs_stat(cache), "clear did not preserve the map")

  vim.fn.writefile({ "" }, root .. "/.invalid-overview")
  vim.cmd.Obs("refresh")
  assert(assert(spinner_text(buf, 1)):find("Refreshing map…", 1, true))
  assert(line("c helper"), "refresh hid the old map")
  assert(vim.wait(5000, function() return #errors == 3 end), "bad overview was not rejected")
  assert(not spinner_text(buf, 1), "refresh spinner remained after failure")
  assert(line("c helper"), "failed refresh lost the expanded map")
  assert(vim.deep_equal(vim.fn.readfile(root .. "/.overview-attempts"), { "initial", "retry" }))
  vim.fn.delete(root .. "/.invalid-overview")

  vim.cmd.Obs("refresh")
  assert(vim.deep_equal(requests[#requests], map_options), "refresh did not use map options")
  assert(spinner_text(buf, 1), "refresh spinner did not start")
  vim.cmd.Obs("cancel")
  assert(not spinner_text(buf, 1) and line("c helper"), "cancelled refresh changed the map")

  goto_line(assert(line("c helper")))
  vim.cmd.Obs("refresh")
  assert(vim.wait(5000, function() return line("Application ~") ~= nil end), "refresh did not retain expansion")
  assert(not spinner_text(buf, 1), "refresh spinner remained after success")
  local retained_call = assert(line("c helper"))
  assert(vim.fn.foldclosed(retained_call) == -1, "refresh closed the call fold")
  assert(api.nvim_win_get_cursor(0)[1] == retained_call, "refresh moved the cursor")

  key("ge")
  assert(vim.wait(5000, function() return not line("Application ~") end), "expansion did not clear stale marker")
  assert(line("c helper"), "expansion lost the call")

  vim.cmd.bwipeout({ args = { tostring(buf) } })
  obs.setup({ command = { "no-agent-required-to-open-cache" } })
  vim.cmd.Obs()
  assert(api.nvim_buf_line_count(0) > 2, "cached map did not load")
  assert(not spinner_text(api.nvim_get_current_buf(), 1), "cached map has a spinner")
  assert(#errors == 3, errors[4])
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(tmp, "rf")
assert(ok, err)
print("Map and search smoke test passed")
