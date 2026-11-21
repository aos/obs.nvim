local M = {}

local text_pattern = "^[^\\u0000-\\u001f\\u007f]*[^\\u0000-\\u0020\\u007f][^\\u0000-\\u001f\\u007f]*$"

local function text(max)
  return { type = "string", maxLength = max, pattern = text_pattern }
end

local function array(items, max)
  return { type = "array", items = items, maxItems = max }
end

local function object(properties, required)
  return { type = "object", properties = properties, required = required, additionalProperties = false }
end

local line = { type = "integer", minimum = 1 }
local function location(require_line)
  return object({ path = text(4096), line = line, end_line = line },
    require_line and { "path", "line" } or { "path" })
end

local function edge(require_target)
  return object({
    from = text(300),
    to = text(300),
    relation = { type = "string", enum = { "calls", "imports", "uses", "references" } },
    label = text(200),
    description = text(300),
    location = location(true),
  }, require_target and { "from", "to", "relation", "location" } or { "from", "relation", "location" })
end

M.overview = object({
  nodes = array(object({
    id = text(300), label = text(200), location = location(false),
  }, { "id", "label", "location" }), 12),
  edges = array(edge(true), 48),
}, { "nodes", "edges" })

M.details = object({
  nodes = array(object({
    id = text(300), label = text(200), parent = text(300), location = location(true),
    symbol_kind = { type = "string", enum = {
      "function", "method", "type", "field", "variant", "constant", "variable", "module",
    } },
    owner = text(200),
    description = text(300),
  }, { "id", "label", "parent", "location" }), 60),
  edges = array(edge(false), 180),
}, { "nodes", "edges" })

M.search = object({
  results = array(object({
    location = location(true), note = text(600),
  }, { "location", "note" }), 15),
}, { "results" })

-- Validate only the JSON Schema keywords used above.
function M.validate(schema, value, path)
  path = path or "$"
  local function check(ok, message)
    if not ok then
      error(path .. ": " .. message, 0)
    end
  end

  if schema.type == "object" then
    check(type(value) == "table" and not vim.islist(value), "expected an object")
    for _, key in ipairs(schema.required) do
      check(value[key] ~= nil, "missing required property " .. key)
    end
    for key in pairs(value) do
      check(schema.properties[key] ~= nil, "unexpected property " .. vim.inspect(key:sub(1, 80)))
    end
    for key, field in pairs(schema.properties) do
      if value[key] ~= nil then
        M.validate(field, value[key], path .. "." .. key)
      end
    end
  elseif schema.type == "array" then
    check(type(value) == "table" and vim.islist(value), "expected an array")
    check(#value <= schema.maxItems, "expected at most " .. schema.maxItems .. " items")
    for i, item in ipairs(value) do
      M.validate(schema.items, item, path .. "[" .. i .. "]")
    end
  elseif schema.type == "string" then
    check(type(value) == "string", "expected a string")
    if schema.enum then
      check(vim.tbl_contains(schema.enum, value), "expected one of: " .. table.concat(schema.enum, ", "))
    elseif schema.pattern == text_pattern then
      check(vim.fn.strchars(value) <= schema.maxLength, "expected at most " .. schema.maxLength .. " characters")
      check(not value:find("[%z\1-\31\127]") and value:find("[^ ]"), "expected nonblank text without control characters")
    end
  elseif schema.type == "integer" then
    check(type(value) == "number" and value % 1 == 0 and value >= schema.minimum,
      "expected an integer of at least " .. schema.minimum)
  end
end

return M
