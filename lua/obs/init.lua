local agent = require("obs.agent")
local data = require("obs.data")
local map = require("obs.map")
local project = require("obs.project")
local prompts = require("obs.prompts")
local M = {}
local pending, options = {}, {}
local frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

function M.setup(opts)
  options = opts or {}
end

local function root()
  return map.current_root() or project.root()
end

local function cache_path(directory)
  local parent = vim.fs.basename(vim.fs.dirname(directory) or "")
  local name = parent .. "-" .. vim.fs.basename(directory)
  name = name:gsub("[^%w._-]+", "-"):gsub("^[-._]+", ""):sub(1, 96)
  if name == "" then
    name = "repo"
  end
  local hash = vim.fn.sha256(directory):sub(1, 12)
  return vim.fn.stdpath("cache") .. "/obs/" .. name .. "-" .. hash .. ".json"
end

local function read_json(path)
  local file = io.open(path, "rb")
  if not file then
    return
  end
  local raw = file:read("*a")
  file:close()
  local ok, value = pcall(vim.json.decode, raw)
  if ok and type(value) == "table" then
    return value
  end
end

local function read_graph(directory)
  local graph = read_json(cache_path(directory))
  if graph and graph.version == data.version
      and type(graph.nodes) == "table" and type(graph.edges) == "table" then
    return graph
  end
end

local function write_json(path, value)
  local encoded = vim.json.encode(value)
  local parent = vim.fs.dirname(path)
  vim.fn.mkdir(parent, "p", 448)
  local fd, tmp = vim.uv.fs_mkstemp(parent .. "/index-XXXXXX")
  if not fd then
    return false
  end
  local bytes = vim.uv.fs_write(fd, encoded, 0)
  local closed = vim.uv.fs_close(fd)
  if bytes ~= #encoded or not closed or not vim.uv.fs_rename(tmp, path) then
    vim.uv.fs_unlink(tmp)
    return false
  end
  return true
end

local function save_graph(directory, graph)
  if not write_json(cache_path(directory), graph) then
    error("Could not save the map", 0)
  end
  map.update(directory, graph)
end

local function notify(message, level)
  vim.notify("obs.nvim: " .. message, level)
end

local function clear_request(directory)
  local job = pending[directory]
  pending[directory] = nil
  if job.timer then
    job.timer:stop()
    job.timer:close()
    map.spinner(directory)
  end
end

local function request(directory, mode, prompt, progress, validate, finish, indicator)
  if pending[directory] then
    notify("A request is already running. Use :Obs cancel to stop it.", vim.log.levels.WARN)
    return
  end
  local override = options[mode] or {}
  local request_options = vim.tbl_extend("force", options, {
    model = override.model,
    thinking = override.thinking,
  })
  local job = {}
  pending[directory] = job
  local function launch(retry_reason)
    local input = retry_reason and prompts.retry(prompt, retry_reason) or prompt
    local ok, process = pcall(agent.run, directory, input, request_options, function(value, err, invalid)
      if pending[directory] ~= job then
        return
      end
      if not err then
        local valid, result = pcall(validate, value)
        if valid then
          clear_request(directory)
          local finished, message = pcall(finish, result)
          if not finished then
            notify(message, vim.log.levels.ERROR)
          end
          return
        end
        err, invalid = result, true
      end
      if invalid and not retry_reason then
        notify("Invalid response; retrying once. " .. err)
        launch(err)
      else
        clear_request(directory)
        notify(err, vim.log.levels.ERROR)
      end
    end)
    if not ok then
      clear_request(directory)
      notify("Could not start the agent. Check that Pi is installed and on PATH.", vim.log.levels.ERROR)
      return
    end
    job.process = process
  end
  if indicator then
    local frame = 1
    map.spinner(directory, indicator, frames[frame])
    job.timer = assert(vim.uv.new_timer())
    job.timer:start(100, 100, vim.schedule_wrap(function()
      if pending[directory] == job then
        frame = frame % #frames + 1
        map.spinner(directory, indicator, frames[frame])
      end
    end))
  end
  notify(progress)
  launch()
end

function M.cancel()
  local directory = root()
  local job = pending[directory]
  if job then
    clear_request(directory)
    job.process:kill("sigterm")
    notify("Request cancelled")
  end
end

local function refresh(directory, previous)
  local status = previous and "Refreshing map…" or "Building map…"
  request(directory, "map", prompts.overview(data.components(previous)), status,
    function(value) return data.map(directory, value, previous) end,
    function(graph)
      save_graph(directory, graph)
      notify("Map ready")
    end, { header = status, building = not previous })
end

function M.refresh()
  local directory = root()
  refresh(directory, read_graph(directory))
end

function M.open()
  local directory = root()
  local graph = read_graph(directory)
  map.open(directory, graph)
  if not graph and not pending[directory] then
    refresh(directory)
  end
end

function M.expand()
  local directory, id = map.current_root(), map.component()
  local graph = directory and read_graph(directory)
  if not graph or not id then
    notify("Put the cursor on a component in the Obs map.", vim.log.levels.WARN)
    return
  end
  local components = data.components(graph)
  for _, component in ipairs(components) do
    if component.id == id then
      request(directory, "map", prompts.details(component, components), "Mapping " .. component.label .. "…",
        function(value) return data.map(directory, value, graph, id) end,
        function(expanded)
          save_graph(directory, expanded)
          notify(component.label .. " ready")
        end, { component = id })
      return
    end
  end
end

local function reveal_location(directory, absolute, line)
  local graph = read_graph(directory)
  local path = vim.fs.relpath(directory, absolute)
  return graph ~= nil and map.reveal(directory, graph, path, line)
end

local function reveal()
  local qf = vim.fn.getqflist({ items = 0, context = 0 })
  local context = qf.context
  local item = qf.items[vim.api.nvim_win_get_cursor(0)[1]]
  if type(context) ~= "table" or not context.obs_root or not item then
    return
  end
  local absolute = vim.api.nvim_buf_get_name(item.bufnr)
  if not reveal_location(context.obs_root, absolute, item.lnum) then
    notify("No mapped symbol or component for this result", vim.log.levels.INFO)
  end
end

-- Snacks picker when installed, quickfix otherwise.
local function show_results(directory, items, query)
  local title = "Obs search: " .. query
  if #items == 0 then
    notify("No search results")
    return
  end
  local ok, snacks = pcall(require, "snacks")
  if not ok or type(snacks.picker) ~= "table" then
    vim.fn.setqflist({}, " ", { title = title, items = items, context = { obs_root = directory } })
    vim.cmd.copen()
    vim.keymap.set("n", "gm", reveal, { buffer = true, desc = "Reveal Obs search hit in map" })
    return
  end
  local hits = {}
  for _, item in ipairs(items) do
    hits[#hits + 1] = {
      file = item.filename,
      pos = { item.lnum, item.col - 1 },
      text = item.text,
    }
  end
  snacks.picker.pick({
    title = title,
    finder = function() return hits end,
    format = "file",
    focus = "list",
    win = {
      list = { keys = {
        K = { "obs_note", desc = "Show result note" },
        gm = { "obs_reveal", desc = "Reveal in map" },
      } },
    },
    actions = {
      obs_note = function(_, item)
        if item then
          vim.lsp.util.open_floating_preview({ item.text }, "plaintext", {
            border = "rounded",
            focusable = false,
            wrap = true,
            max_width = math.min(72, vim.api.nvim_win_get_width(0)),
          })
        end
      end,
      obs_reveal = function(picker, item)
        if not item then
          return
        end
        picker:close()
        if not reveal_location(directory, item.file, item.pos[1]) then
          notify("No mapped symbol or component for this result", vim.log.levels.INFO)
        end
      end,
    },
  })
end

local function history_path(directory)
  return (cache_path(directory):gsub("%.json$", "-history.json"))
end

local function read_history(path)
  local entries = read_json(path)
  if not entries or not vim.islist(entries) then
    return {}
  end
  return vim.tbl_filter(function(entry)
    return type(entry) == "table" and type(entry.query) == "string"
      and type(entry.results) == "table" and vim.islist(entry.results)
  end, entries)
end

local function save_search(directory, query, items)
  local path = history_path(directory)
  local entries = read_history(path)
  local results = {}
  for _, item in ipairs(items) do
    results[#results + 1] = {
      location = { path = vim.fs.relpath(directory, item.filename), line = item.lnum },
      note = item.text,
    }
  end
  table.insert(entries, 1, { query = query, results = results })
  for i = #entries, 21, -1 do
    entries[i] = nil
  end
  return write_json(path, entries)
end

function M.history(action)
  local directory = root()
  local path = history_path(directory)
  if action == "clear" then
    local ok, _, code = vim.uv.fs_unlink(path)
    if not ok and code ~= "ENOENT" then
      notify("Could not clear search history", vim.log.levels.ERROR)
    else
      notify("Search history cleared")
    end
    return
  end

  local entries = read_history(path)
  if #entries == 0 then
    notify("No search history for this repo")
    return
  end
  vim.ui.select(entries, {
    prompt = "Obs search history",
    format_item = function(entry)
      return ("%s (%d hits)"):format(vim.fn.strtrans(entry.query), #entry.results)
    end,
  }, function(entry)
    if not entry then
      return
    end
    local items = {}
    for _, result in ipairs(entry.results) do
      local valid, hits = pcall(data.results, directory, { results = { result } })
      if valid then
        items[#items + 1] = hits[1]
      end
    end
    if #items < #entry.results then
      notify(("Skipped %d unavailable saved hits"):format(#entry.results - #items), vim.log.levels.WARN)
    end
    show_results(directory, items, entry.query)
  end)
end

function M.search(question)
  local directory, id = root(), map.component()
  local function start(input)
    if not input or vim.trim(input) == "" then
      return
    end
    local components = data.components(read_graph(directory))
    request(directory, "search", prompts.search(input, components, id), "Searching " .. vim.fs.basename(directory) .. "…",
      function(value) return data.results(directory, value) end,
      function(items)
        local ok, saved = pcall(save_search, directory, input, items)
        if not ok or not saved then
          notify("Could not save search history", vim.log.levels.WARN)
        end
        show_results(directory, items, input)
      end)
  end
  if question and question ~= "" then
    start(question)
  else
    vim.ui.input({ prompt = "Obs search: " }, start)
  end
end

return M
