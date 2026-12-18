local M = {}

---Parse a _base.http file to extract variables and headers
---@param path string
---@return { vars: table<string, string>, headers: table<string, string> }
function M.parse_base_file(path)
  local result = { vars = {}, headers = {} }
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return result end

  for _, line in ipairs(lines) do
    local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed ~= "" and not trimmed:match("^#") and not trimmed:match("^//") then
      -- Variable declaration: @var = value
      if trimmed:match("^@[%w_]+%s*=") then
        local k, v = trimmed:match("^@([%w_]+)%s*=%s*(.*)$")
        if k and v then
          result.vars[k] = v
        end
      -- Header: Header-Name: value
      elseif trimmed:match("^[%w%-]+%s*:") then
        local hk, hv = trimmed:match("^([%w%-]+)%s*:%s*(.*)$")
        if hk and hv then
          result.headers[hk] = hv
        end
      end
    end
  end
  return result
end

---Find all _base.http files from file directory up to project root
---@param file_path string
---@return string[]
function M.find_base_files(file_path)
  if not file_path or file_path == "" then return {} end
  local dir = vim.fs.dirname(file_path)
  local git_dir = vim.fs.find(".git", { upward = true, path = dir })[1]
  local root = git_dir and vim.fs.dirname(git_dir) or vim.fn.getcwd()

  local bases = {}
  local current = dir

  while true do
    local base_candidate = vim.fs.normalize(current .. "/_base.http")
    if vim.fn.filereadable(base_candidate) == 1 then
      table.insert(bases, 1, base_candidate) -- insert at beginning for top-down order
    end

    if current == root or current == "/" or current == "." or current:match("^%a:[/\\]?$") then
      break
    end

    local parent = vim.fs.dirname(current)
    if parent == current then break end
    current = parent
  end

  return bases
end

---Get merged base headers and variables for a given .http file
---@param file_path string
---@return { vars: table<string, string>, headers: table<string, string>, chain: string[] }
function M.get_merged_base(file_path)
  local result = { vars = {}, headers = {}, chain = {} }
  if not file_path or file_path == "" then return result end

  -- Check for # @no-inherit directive in the file
  local ok, lines = pcall(vim.fn.readfile, file_path)
  if ok and lines then
    for i = 1, math.min(10, #lines) do
      if lines[i]:match("^#%s*@no%-inherit") then
        return result
      end
    end
  end

  local base_files = M.find_base_files(file_path)
  result.chain = base_files

  for _, base_path in ipairs(base_files) do
    local parsed = M.parse_base_file(base_path)
    for k, v in pairs(parsed.vars) do
      result.vars[k] = v
    end
    for k, v in pairs(parsed.headers) do
      result.headers[k] = v
    end
  end

  return result
end

---Show the inheritance chain for current buffer in a nice floating window
function M.show_chain()
  local bufnr = vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(bufnr)
  if file_path == "" then
    vim.notify("super-rest-master: Current buffer has no file path", vim.log.levels.WARN)
    return
  end

  local base_info = M.get_merged_base(file_path)
  local lines = {}
  table.insert(lines, "╔════════════════════════════════════════════════════════════════╗")
  table.insert(lines, "║   super-rest-master.nvim — _base.http Inheritance Chain        ║")
  table.insert(lines, "╚════════════════════════════════════════════════════════════════╝")
  table.insert(lines, "")
  table.insert(lines, "Active Buffer: " .. vim.fn.fnamemodify(file_path, ":."))
  table.insert(lines, "")

  if #base_info.chain == 0 then
    table.insert(lines, "No _base.http files found in directory hierarchy.")
    table.insert(lines, "(Place a _base.http in any parent folder to share headers/vars)")
  else
    table.insert(lines, "Hierarchy (Top-Down Priority):")
    for i, p in ipairs(base_info.chain) do
      table.insert(lines, string.format("  [%d] %s", i, vim.fn.fnamemodify(p, ":.")))
    end

    table.insert(lines, "")
    table.insert(lines, "── Inherited Variables ─────────────────────────────────────────")
    local var_count = 0
    for k, v in pairs(base_info.vars) do
      table.insert(lines, string.format("  @%-18s = %s", k, v))
      var_count = var_count + 1
    end
    if var_count == 0 then table.insert(lines, "  (none)") end

    table.insert(lines, "")
    table.insert(lines, "── Inherited Default Headers ───────────────────────────────────")
    local hdr_count = 0
    for k, v in pairs(base_info.headers) do
      table.insert(lines, string.format("  %-20s: %s", k, v))
      hdr_count = hdr_count + 1
    end
    if hdr_count == 0 then table.insert(lines, "  (none)") end
  end

  -- Display in floating window
  local width = 68
  local height = math.min(#lines + 2, 25)
  local float_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = float_buf })

  local win_opts = {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    style = "minimal",
    border = "rounded",
    title = " Inheritance Tree ",
    title_pos = "center",
  }

  local float_win = vim.api.nvim_open_win(float_buf, true, win_opts)
  local close_fn = function()
    if vim.api.nvim_win_is_valid(float_win) then
      vim.api.nvim_win_close(float_win, true)
    end
  end
  vim.keymap.set("n", "q", close_fn, { buffer = float_buf, silent = true })
  vim.keymap.set("n", "<Esc>", close_fn, { buffer = float_buf, silent = true })
end

return M
