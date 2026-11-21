local agent = require("obs.agent")
local prompt = "--a prompt starting with a dash"
local function command(options)
  local system = vim.system
  vim.system = function(argv) return argv end
  local ok, argv = pcall(agent.run, vim.fn.getcwd(), prompt, options, function() end)
  vim.system = system
  assert(ok, argv)
  return argv
end

local defaults = command({})
assert(defaults[1] == "pi")
assert(not vim.tbl_contains(defaults, "--model"))
assert(not vim.tbl_contains(defaults, "--thinking"))
assert(defaults[#defaults - 1] == "--" and defaults[#defaults] == prompt)

local function check_flags(options, flags)
  local expected = vim.list_slice(defaults, 1, #defaults - 2)
  vim.list_extend(expected, flags)
  vim.list_extend(expected, { "--", prompt })
  assert(vim.deep_equal(command(options), expected))
end

check_flags({ model = "provider/model-id" }, { "--model", "provider/model-id" })
check_flags({ thinking = "off" }, { "--thinking", "off" })
check_flags({ model = "provider/model-id", thinking = "high" }, {
  "--model", "provider/model-id", "--thinking", "high",
})
assert(vim.deep_equal(command({}), defaults), "Options changed the default command")

local custom = { "other-agent", "--example" }
assert(vim.deep_equal(command({ command = custom, thinking = "high", model = "unused" }), {
  "other-agent", "--example", prompt,
}))
assert(#custom == 2, "Custom command was modified")
print("Agent option tests passed")
