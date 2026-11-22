local prompt = assert(arg[1])
local schema_json = assert(prompt:match("Response JSON Schema:\n([^\n]+)"), "missing response schema")
local schema = vim.json.decode(schema_json)
assert(schema.type == "object" and schema.additionalProperties == false, "invalid response schema")
assert(vim.uv.fs_stat("src/main.zig"), "wrong agent working directory")
local function loc(path, line, last)
  return { path = path, line = line, end_line = last }
end

local result
if prompt:find("Task: overview", 1, true) then
  if vim.uv.fs_stat(".invalid-overview") then
    vim.fn.writefile({ prompt:find("Validation error:", 1, true) and "retry" or "initial" }, ".overview-attempts", "a")
    io.write("not json")
    return
  end
  result = { nodes = {
    { id = "app", label = "Application", location = loc("src") },
    { id = "config", label = "Configuration", location = loc("config.nix") },
  }, edges = {
    { from = "app", to = "config", relation = "uses", label = "Loads configuration for the application",
      location = loc("src/main.zig", 3) },
  } }
  if vim.uv.fs_stat(".repair-overview") then
    if prompt:find("Validation error:", 1, true) then
      assert(prompt:find("$.edges[1].relation: expected one of:", 1, true), "missing precise validation error")
      vim.fn.writefile({ "repair" }, ".overview-attempts", "a")
      vim.wait(350, function() return false end)
    else
      result.edges[1].relation = "manages communication between the two components"
      vim.fn.writefile({ "initial" }, ".overview-attempts", "a")
    end
  end
elseif prompt:find("Task: details", 1, true) then
  assert(prompt:find('"id":"app"', 1, true), "component missing")
  if vim.uv.fs_stat(".slow-details") then
    vim.wait(5000, function() return false end)
  elseif vim.uv.fs_stat(".retry-details") then
    if not prompt:find("Validation error:", 1, true) then
      io.write("not json")
      return
    end
    vim.fn.writefile({ "ready" }, ".retry-running")
    vim.wait(300, function() return false end)
  end
  result = { nodes = {
    { id = "src/main.zig::start", label = "start", parent = "app",
      symbol_kind = "function", description = "Starts processing", location = loc("src/main.zig", 2, 4) },
    { id = "src/main.zig::helper", label = "Input Module.helper — Returns a value",
      parent = "app", location = loc("src/main.zig", 1) },
  }, edges = {
    { from = "src/main.zig::start", to = "src/main.zig::helper", relation = "calls",
      description = "Runs the helper", location = loc("src/main.zig", 3) },
    { from = "src/main.zig::start", relation = "calls", label = "callback()", location = loc("src/main.zig", 4) },
  } }
else
  local question = vim.json.decode(assert(prompt:match("\nQuestion: ([^\n]+)")))
  if question:find("cancel me", 1, true) then
    vim.fn.writefile({ "ready" }, ".agent-running")
    vim.wait(5000, function() return false end)
  elseif question:find("malformed", 1, true) then
    io.write("not json")
    return
  end
  assert(prompt:find("Task: search", 1, true), "unknown task")
  vim.fn.writefile({ prompt:match("Cached map hints: ([^\n]+)") or "" }, ".search-hints")
  local path = question:find("outside", 1, true) and "../outside.txt" or "src/main.zig"
  result = { results = { { location = loc(path, 3), note = "The helper call" } } }
end

io.write(vim.json.encode(result))
