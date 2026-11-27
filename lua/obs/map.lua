local project = require("obs.project")
local api = vim.api
local M = {}
local maps, buffers = {}, {}
local progress_ns = api.nvim_create_namespace("obs.progress")
local highlight_ns = api.nvim_create_namespace("obs.highlight")
local relation_markers = { calls = "c", uses = "u", references = "r", imports = "i" }

local function define_highlights()
  api.nvim_set_hl(0, "ObsComponent", { link = "Title", default = true })
  api.nvim_set_hl(0, "ObsSource", { link = "Comment", default = true })
end

define_highlights()
api.nvim_create_autocmd("ColorScheme", {
  group = api.nvim_create_augroup("ObsHighlights", { clear = true }),
  callback = define_highlights,
})

local function current()
  return buffers[api.nvim_get_current_buf()]
end

function M.current_root()
  local state = current()
  return state and state.root
end

function M.component()
  local state = current()
  local row = state and state.rows[api.nvim_win_get_cursor(0)[1]]
  return row and row.component
end

local function source_label(location)
  return location.path .. (location.line and ":" .. location.line or "")
end

local function node_name(node)
  if node.kind ~= "symbol" then
    return node.label
  end
  return node.id:match("::(%S+)$") or (node.label:gsub(" — .+$", ""))
end

local function render(root, graph, building)
  local lines, rows, by_id, by_key = {}, {}, {}, {}
  local function append(line, row)
    row = row or {}
    local lnum = #lines + 1
    lines[lnum], rows[lnum] = vim.fn.strtrans(line), row
    if row.id then
      by_id[row.id] = lnum
    end
    if row.key then
      by_key[row.key] = lnum
    end
    return row
  end

  local heading = "OBS  " .. vim.fs.basename(root)
  append(heading .. "   ? help", { progress_col = #vim.fn.strtrans(heading) })
  if not graph then
    if not building then
      append("No saved map. Run :Obs refresh to retry.")
    end
    return lines, rows, by_id, by_key
  elseif #graph.nodes == 0 then
    append("No components mapped.")
    return lines, rows, by_id, by_key
  end

  local nodes, children, outgoing = {}, {}, {}
  for _, node in ipairs(graph.nodes) do
    nodes[node.id] = node
    local parent = node.parent or ""
    children[parent] = children[parent] or {}
    table.insert(children[parent], node)
  end
  for _, edge in ipairs(graph.edges) do
    outgoing[edge.from] = outgoing[edge.from] or {}
    table.insert(outgoing[edge.from], edge)
  end
  for _, list in pairs(children) do
    table.sort(list, function(a, b)
      if a.kind ~= b.kind then
        return a.kind < b.kind
      elseif a.label ~= b.label then
        return a.label < b.label
      end
      return a.id < b.id
    end)
  end

  local function show(node, depth)
    local edges = outgoing[node.id] or {}
    local nested = children[node.id] or {}
    local indent = string.rep("  ", depth)
    local component = node.kind == "component" and node.id or node.parent
    local status = ""
    if node.kind == "component" then
      if not node.expanded then
        status = " ○"
      elseif node.details_stale then
        status = " ~"
      elseif #nested == 0 then
        status = "  [no symbols found]"
      end
    end
    local name = indent .. node_name(node)
    local heading = name .. status
    local path = node.location and source_label(node.location)
    local name_end = #vim.fn.strtrans(name)
    append(heading .. (path and ("    " .. path) or ""), {
      id = node.id, key = node.id, location = node.location, component = component, node = node,
      marker_col = name_end + 1, source_col = path and (#vim.fn.strtrans(heading) + 4),
      level = depth, fold = #edges > 0 or #nested > 0,
    })
    for _, item in ipairs(nested) do
      show(item, depth + 1)
    end

    local counts = {}
    if node.kind == "component" then
      for _, edge in ipairs(edges) do
        if edge.to then
          local key = edge.relation .. ":" .. edge.to
          counts[key] = (counts[key] or 0) + 1
        end
      end
    end
    for _, edge in ipairs(edges) do
      local count
      if node.kind == "component" and edge.to then
        local key = edge.relation .. ":" .. edge.to
        count, counts[key] = counts[key], nil
      end
      if node.kind ~= "component" or not edge.to or count then
        local target = nodes[edge.to]
        local name = (target and node_name(target)) or edge.label or "?"
        local label = name
        if target and target.kind == "symbol" then
          label = name:match("[^.:]+$") or name
        end
        local description = edge.description
        if not description and target and edge.label ~= label and edge.label ~= name and edge.label ~= target.label then
          description = edge.label
        end
        local marker = relation_markers[edge.relation] or "?"
        local detail = count and count > 1 and ("  ×" .. count) or ""
        local unresolved = not target and "  [unresolved]" or ""
        local loc = edge.location
        local key = node.id .. ":" .. edge.relation .. ":" .. (edge.to or label)
        if loc then
          key = key .. ":" .. loc.path .. ":" .. (loc.line or 0) .. ":" .. (loc.col or 0)
        end
        append(indent .. "  " .. marker .. " " .. label .. detail .. unresolved, {
          target = target and target.id, location = loc, key = key, level = depth + 1, component = component,
          relation = edge.relation, label = name, description = description, owner = target and target.owner,
        })
      end
    end
  end
  for _, node in ipairs(children[""] or {}) do
    show(node, 0)
  end
  return lines, rows, by_id, by_key
end

function M.fold(lnum)
  local state = current()
  local row = state and state.rows[lnum]
  if row and row.fold then
    return ">" .. (row.level + 1)
  end
  return row and row.level or 0
end

local function window_options()
  local opts = vim.wo[0][0]
  local expr = "v:lua.require'obs.map'.fold(v:lnum)"
  if opts.foldmethod == "expr" and opts.foldexpr == expr then
    return
  end
  opts.foldmethod = "expr"
  opts.foldexpr = expr
  opts.foldtext = ""
  opts.foldminlines = 0
  opts.foldlevel = 0
  opts.foldenable = true
  opts.foldcolumn = "1"
  opts.wrap = false
end

local function apply(state, graph)
  local views = {}
  for _, win in ipairs(vim.fn.win_findbuf(state.buf)) do
    views[win] = api.nvim_win_call(win, function()
      local view = vim.fn.winsaveview()
      local row = state.rows[view.lnum]
      local top = state.rows[view.topline]
      local opened = {}
      for lnum, item in ipairs(state.rows) do
        if item.fold and vim.fn.foldclosed(lnum) == -1 then
          opened[#opened + 1] = item.key
        end
      end
      return { view = view, row = row and row.key, top = top and top.key, opened = opened }
    end)
  end

  state.has_graph = graph ~= nil
  local lines
  lines, state.rows, state.by_id, state.by_key = render(state.root, graph, state.building)
  vim.bo[state.buf].modifiable = true
  api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  api.nvim_buf_clear_namespace(state.buf, highlight_ns, 0, -1)
  for lnum, row in ipairs(state.rows) do
    if row.node and row.node.kind == "component" then
      api.nvim_buf_set_extmark(state.buf, highlight_ns, lnum - 1, 0, {
        end_col = row.marker_col - 1,
        hl_group = "ObsComponent",
      })
    end
    if row.source_col then
      api.nvim_buf_set_extmark(state.buf, highlight_ns, lnum - 1, row.source_col, {
        end_col = #lines[lnum],
        hl_group = "ObsSource",
      })
    end
  end
  for win, saved in pairs(views) do
    api.nvim_win_call(win, function()
      window_options()
      vim.cmd("normal! zM")
      for _, key in ipairs(saved.opened) do
        local line = state.by_key[key]
        if line and vim.fn.foldclosed(line) == line then
          api.nvim_win_set_cursor(win, { line, 0 })
          vim.cmd("normal! zo")
        end
      end
      saved.view.lnum = state.by_key[saved.row] or math.min(saved.view.lnum, #lines)
      saved.view.topline = state.by_key[saved.top] or math.min(saved.view.topline, #lines)
      vim.fn.winrestview(saved.view)
    end)
  end
end

function M.spinner(root, indicator, frame)
  local state = maps[root]
  if not state then
    return
  end
  local header = frame and indicator.header
  local building = not state.has_graph and frame ~= nil and indicator.building == true
  if (state.building or false) ~= building then
    state.building = building
    apply(state, nil)
  end
  if header then
    api.nvim_buf_set_extmark(state.buf, progress_ns, 0, state.rows[1].progress_col, {
      id = 1,
      virt_text = { { "   " .. frame .. " " .. header, "DiagnosticInfo" } },
      virt_text_pos = "inline",
    })
    return
  end
  local line = frame and state.by_id[indicator.component]
  if line then
    api.nvim_buf_set_extmark(state.buf, progress_ns, line - 1, state.rows[line].marker_col, {
      id = 1,
      virt_text = { { frame, "DiagnosticInfo" } },
      virt_text_pos = "overlay",
    })
  else
    api.nvim_buf_del_extmark(state.buf, progress_ns, 1)
  end
end

local function follow()
  local state = current()
  local cursor = api.nvim_win_get_cursor(0)
  local row = state.rows[cursor[1]]
  local target = row and row.target and state.by_id[row.target]
  if target then
    vim.fn.settagstack(0, { items = { {
      tagname = row.target, from = { state.buf, cursor[1], cursor[2] + 1, 0 },
    } } }, "t")
    api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd("normal! zv")
  elseif row and row.location and not row.id then
    vim.notify("obs.nvim: No indexed target. Use gF to inspect the source.", vim.log.levels.INFO)
  end
end

local function source(with_position)
  local state = current()
  local row = state.rows[api.nvim_win_get_cursor(0)[1]]
  local loc = row and row.location
  local path = loc and project.path(state.root, loc.path)
  if path then
    vim.cmd.edit({ args = { path }, magic = { file = false, bar = false } })
    if with_position and loc.line then
      local line = math.min(loc.line, api.nvim_buf_line_count(0))
      api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd("normal! zv")
    end
  end
end

local function inspect()
  local state = current()
  local row = state.rows[api.nvim_win_get_cursor(0)[1]]
  if not row or not row.location then
    return
  end

  local where = source_label(row.location)
  local lines
  if row.relation then
    local site = row.relation == "calls" and "Call site: " or "Source: "
    lines = { row.relation .. " " .. row.label }
    if row.owner then
      lines[#lines + 1] = "Declared in " .. row.owner
    end
    if row.description then
      lines[#lines + 1] = row.description
    end
    lines[#lines + 1] = site .. where
    if not row.target then
      lines[#lines + 1] = "Target unresolved"
    end
  elseif row.node.kind == "component" then
    lines = { row.node.label, "Entry point: " .. where }
  else
    local kind = row.node.symbol_kind or "Kind not recorded"
    if row.node.owner then
      kind = kind .. " · Declared in " .. row.node.owner
    end
    lines = { node_name(row.node), kind }
    local description = row.node.description or row.node.label:match(" — (.+)$")
    if description then
      lines[#lines + 1] = description
    end
    lines[#lines + 1] = "Defined at: " .. where
  end
  vim.lsp.util.open_floating_preview(lines, "plaintext", { border = "rounded", focus = false })
end

local function show_help()
  vim.lsp.util.open_floating_preview({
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
  }, "plaintext", { border = "rounded", focus = false })
end

local function create(root)
  local buf = api.nvim_create_buf(false, true)
  local state = { root = root, buf = buf, rows = {} }
  maps[root], buffers[buf] = state, state
  api.nvim_buf_set_name(buf, "obs://" .. root)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].filetype = "obs"
  vim.keymap.set("n", "<C-]>", follow, { buffer = buf, desc = "Follow map link" })
  vim.keymap.set("n", "ge", "<Cmd>Obs expand<CR>", { buffer = buf, desc = "Map the component" })
  vim.keymap.set("n", "gf", function() source(false) end, { buffer = buf, desc = "Open source file" })
  vim.keymap.set("n", "gF", function() source(true) end, { buffer = buf, desc = "Jump to source location" })
  vim.keymap.set("n", "K", inspect, { buffer = buf, desc = "Inspect map row" })
  vim.keymap.set("n", "?", show_help, { buffer = buf, desc = "Show map help" })
  api.nvim_create_autocmd("BufWinEnter", { buffer = buf, callback = window_options })
  api.nvim_create_autocmd("BufWipeout", {
    buffer = buf, once = true,
    callback = function()
      maps[root], buffers[buf] = nil, nil
    end,
  })
  return state
end

function M.open(root, graph)
  local state = maps[root]
  if not state then
    state = create(root)
    apply(state, graph)
  end
  if api.nvim_get_current_buf() ~= state.buf then
    api.nvim_set_current_buf(state.buf)
  end
end

function M.reveal(root, graph, path, line)
  if not path then
    return false
  end
  local symbol, width, component, prefix
  for _, node in ipairs(graph.nodes) do
    local loc = node.location
    if node.kind == "symbol" and loc.path == path and line >= loc.line and line <= (loc.end_line or loc.line) then
      local span = (loc.end_line or loc.line) - loc.line
      if not width or span < width then
        symbol, width = node.id, span
      end
    elseif node.kind == "component" then
      local anchor = loc.path
      if anchor == path or anchor == "." or vim.startswith(path, anchor .. "/") then
        if not prefix or #anchor > prefix then
          component, prefix = node.id, #anchor
        end
      end
    end
  end
  if not symbol and not component then
    return false
  end
  if vim.bo.buftype == "quickfix" then
    local previous = vim.fn.win_getid(vim.fn.winnr("#"))
    if previous ~= 0 and vim.bo[api.nvim_win_get_buf(previous)].buftype ~= "quickfix" then
      api.nvim_set_current_win(previous)
    end
  end
  M.open(root, graph)
  local row = current().by_id[symbol or component]
  if not row then
    return false
  end
  api.nvim_win_set_cursor(0, { row, 0 })
  vim.cmd("normal! zv")
  return true
end

function M.update(root, graph)
  local state = maps[root]
  if state then
    apply(state, graph)
  end
end

return M
