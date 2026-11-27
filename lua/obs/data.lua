local project = require("obs.project")
local schema = require("obs.schema")
local M = { version = 2 }

local function check(test, message)
  if not test then
    error(message, 0)
  end
end

local function locations(root)
  local sizes = {}
  return function(value, optional_line)
    local absolute = project.path(root, value.path)
    check(absolute ~= nil, "Invalid or missing repository source path")
    local path = vim.fs.relpath(root, absolute)
    local stat = vim.uv.fs_stat(absolute)
    if optional_line and value.line == nil then
      check(stat and (stat.type == "directory" or stat.type == "file"), "Invalid component source")
      return { path = path }
    end
    check(stat and stat.type == "file", "Source location must point to a file")
    if not sizes[path] then
      local size = 0
      for _ in io.lines(absolute) do
        size = size + 1
      end
      sizes[path] = size
    end
    check(value.line <= sizes[path], "Source line is out of range")
    local loc = { path = path, line = value.line }
    if value.end_line ~= nil then
      check(value.end_line <= sizes[path] and value.end_line >= value.line, "Invalid source range")
      loc.end_line = value.end_line
    end
    return loc, absolute
  end
end

function M.components(graph)
  local components = {}
  for _, node in ipairs(graph and graph.nodes or {}) do
    if node.kind == "component" then
      components[#components + 1] = { id = node.id, label = node.label, location = node.location }
    end
  end
  return components
end

local function retain_details(graph, previous, nodes)
  local matching, retained = {}, {}
  for _, old in ipairs(previous.nodes) do
    local component = nodes[old.id]
    if old.kind == "component" and component and component.location.path == old.location.path then
      matching[old.id] = true
      if old.expanded then
        component.expanded = true
        component.details_stale = true
      end
    end
  end
  for _, node in ipairs(previous.nodes) do
    if node.kind == "symbol" and matching[node.parent] and not nodes[node.id] then
      retained[node.id] = true
      graph.nodes[#graph.nodes + 1] = node
    end
  end
  for _, edge in ipairs(previous.edges) do
    if retained[edge.from] and (not edge.to or retained[edge.to]) then
      graph.edges[#graph.edges + 1] = edge
    end
  end
end

function M.map(root, value, previous, selected)
  schema.validate(selected and schema.details or schema.overview, value)
  local location = locations(root)
  local next_graph = { version = M.version, nodes = {}, edges = {} }
  local nodes, known, selected_symbols = {}, {}, {}
  if selected then
    for _, node in ipairs(previous.nodes) do
      if node.kind == "symbol" and node.parent == selected then
        selected_symbols[node.id] = node
      else
        known[node.id] = node
      end
    end
  end

  for _, item in ipairs(value.nodes) do
    local id = item.id
    check(not nodes[id], "Duplicate node ID")
    local node = {
      id = id, label = item.label,
      kind = selected and "symbol" or "component", location = location(item.location, not selected),
    }
    if selected then
      local parent = known[item.parent]
      check(parent and parent.kind == "component", "Unknown parent component")
      node.parent = parent.id
      node.symbol_kind = item.symbol_kind
      node.owner = item.owner
      node.description = item.description
      local old = known[id] or selected_symbols[id]
      check(not old or (old.kind == "symbol" and old.parent == node.parent
        and old.location.path == node.location.path), "Conflicting symbol ID")
    end
    nodes[id] = node
    next_graph.nodes[#next_graph.nodes + 1] = node
  end

  local referenced = {}
  for i, item in ipairs(value.edges) do
    local path = "$.edges[" .. i .. "]"
    local from = nodes[item.from]
    check(from and (not selected or from.parent == selected), path .. ".from: unknown edge origin")
    local to = nodes[item.to] or known[item.to]
    check(item.to == nil or (to and to.kind == from.kind), path .. ".to: unknown edge target")
    check(to or item.label ~= nil, path .. ".label: required when to is omitted")
    next_graph.edges[#next_graph.edges + 1] = {
      from = from.id, to = to and to.id or nil, location = location(item.location),
      relation = item.relation, label = item.label, description = item.description,
    }
    if to then
      referenced[to.id] = true
    end
  end

  if selected then
    for _, edge in ipairs(previous.edges) do
      if not selected_symbols[edge.from] then
        next_graph.edges[#next_graph.edges + 1] = edge
        if edge.to then
          referenced[edge.to] = true
        end
      end
    end
    for _, node in ipairs(previous.nodes) do
      if not nodes[node.id] and (not selected_symbols[node.id] or referenced[node.id]) then
        if node.id == selected then
          node = vim.tbl_extend("force", node, { expanded = true })
          node.details_stale = nil
        end
        next_graph.nodes[#next_graph.nodes + 1] = node
      end
    end
  end
  if not selected and previous then
    retain_details(next_graph, previous, nodes)
  end
  return next_graph
end

function M.results(root, value)
  schema.validate(schema.search, value)
  local items, location = {}, locations(root)
  for _, item in ipairs(value.results) do
    local loc, absolute = location(item.location)
    items[#items + 1] = {
      filename = absolute, lnum = loc.line, col = 1, text = item.note,
    }
  end
  return items
end

return M
