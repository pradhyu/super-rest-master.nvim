local M = {}

---Diff current response against a previous response body
---@param current_body string
---@param previous_body string
---@param req_slug string
function M.show_diff(current_body, previous_body, req_slug)
  if not previous_body or previous_body == "" then
    vim.notify("super-rest-master diff: No previous history run found to diff against", vim.log.levels.WARN)
    return
  end

  local diff_result = vim.diff(previous_body, current_body, {
    result_type = "unified",
    algorithm = "histogram",
    ignore_whitespace = false,
  })

  if not diff_result or diff_result == "" then
    vim.notify("super-rest-master diff: Current response is IDENTICAL to previous run", vim.log.levels.INFO)
    return
  end

  -- Open diff in a floating window or split
  local lines = vim.split(diff_result, "\n", { plain = true })
  local diff_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(diff_buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = diff_buf })
  vim.api.nvim_set_option_value("filetype", "diff", { buf = diff_buf })

  local width = math.floor(vim.o.columns * 0.7)
  local height = math.floor(vim.o.lines * 0.7)
  local win = vim.api.nvim_open_win(diff_buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    style = "minimal",
    border = "rounded",
    title = string.format(" Response Diff: %s (Prev vs Current) ", req_slug or "request"),
    title_pos = "center",
  })

  local close_fn = function()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  vim.keymap.set("n", "q", close_fn, { buffer = diff_buf, silent = true })
  vim.keymap.set("n", "<Esc>", close_fn, { buffer = diff_buf, silent = true })
end

return M
