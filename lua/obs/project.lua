local M = {}
local uv = vim.uv

function M.root()
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  local start = vim.bo[buf].buftype == "" and uv.fs_stat(name) and vim.fs.dirname(name) or vim.fn.getcwd()
  local root = vim.fs.root(start, ".git") or vim.fn.getcwd()
  return uv.fs_realpath(root) or root
end

function M.path(root, relative)
  if type(relative) ~= "string" or relative == "" or relative:sub(1, 1) == "/"
      or relative:find("[%c]") then
    return
  end
  local absolute = uv.fs_realpath(root .. "/" .. relative)
  local prefix = root == "/" and root or root .. "/"
  if absolute and (vim.startswith(absolute, prefix) or (relative == "." and absolute == root)) then
    return absolute
  end
end

return M
