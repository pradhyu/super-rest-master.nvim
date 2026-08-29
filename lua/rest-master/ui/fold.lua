local M = {}

---Fold expression: every `###` line starts a new fold at level 1.
---@return string foldexpr value
function M.foldexpr()
  local line = vim.fn.getline(vim.v.lnum)
  if line:match("^###") then
    return ">1"
  end
  return "1"
end

---Fold text: show slug + line count in the folded summary.
---@return string display text for the folded region
function M.foldtext()
  local first = vim.fn.getline(vim.v.foldstart)
  local slug  = first:gsub("^###%s*", "")
  local count = vim.v.foldend - vim.v.foldstart
  return string.format("  ▶ %s  [%d lines]", slug, count)
end

return M
