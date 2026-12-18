local M = {}

---Get the project history root directory (under nearest .git or cwd)
---@param buf_path string
---@return string
function M.get_history_dir(buf_path)
  local full_buf_path = (buf_path and buf_path ~= "") and vim.fs.normalize(vim.fn.fnamemodify(buf_path, ":p")) or vim.fn.getcwd()
  local base_dir = vim.fs.dirname(full_buf_path)
  local git_dir = vim.fs.find(".git", { upward = true, path = base_dir })[1]
  local root = git_dir and vim.fs.dirname(git_dir) or vim.fn.getcwd()
  local hist_dir = vim.fs.normalize(root .. "/.rest-history")

  -- Ensure directory and .gitignore exist
  if vim.fn.isdirectory(hist_dir) == 0 then
    vim.fn.mkdir(hist_dir, "p")
    local gitignore_path = hist_dir .. "/.gitignore"
    if vim.fn.filereadable(gitignore_path) == 0 then
      pcall(vim.fn.writefile, { "*" }, gitignore_path)
    end
  end

  return hist_dir
end

---Save a request & response run to history
---@param req RestRequest
---@param res RestResponse
function M.save_run(req, res)
  local buf_name = vim.api.nvim_buf_get_name(req.bufnr)
  local hist_root = M.get_history_dir(buf_name)

  local file_stem = buf_name ~= "" and vim.fn.fnamemodify(buf_name, ":t:r") or "default"
  local slug_safe = req.slug:gsub("[^%w_%-]", "_")
  local dir = string.format("%s/%s/%s", hist_root, file_stem, slug_safe)

  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end

  local timestamp = os.date("!%Y-%m-%dT%H-%M-%SZ")
  local record = {
    timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    request = {
      method = req.method,
      url = req.url,
      headers = req.headers,
      body = req.body,
      slug = req.slug,
    },
    response = {
      status = res.status,
      status_text = res.status_text,
      http_version = res.http_version,
      headers = res.headers,
      body = res.body,
      timing = res.timing,
      size_bytes = res.size_bytes,
      ok = res.ok,
    },
  }

  local ok, encoded = pcall(vim.json.encode, record)
  if ok and encoded then
    -- 1. Write timestamped history run
    local time_path = string.format("%s/%s.json", dir, timestamp)
    pcall(vim.fn.writefile, { encoded }, time_path)

    -- 2. Write/update latest.json for fast badge reload & chaining
    local latest_path = string.format("%s/latest.json", dir)
    pcall(vim.fn.writefile, { encoded }, latest_path)

    -- 3. Write companion .response.json body file for direct inspection
    local companion_path = string.format("%s/response.json", dir)
    local body_to_write = res.pretty_body ~= "" and res.pretty_body or res.body
    if body_to_write and body_to_write ~= "" then
      local lines = vim.split(body_to_write, "\n", { plain = true })
      pcall(vim.fn.writefile, lines, companion_path)
    end
  end
end

---List all historical runs for a given buffer and slug sorted chronologically (oldest to newest)
---@param buf_name string
---@param slug? string
---@return table[]
function M.list_runs(buf_name, slug)
  local hist_root = M.get_history_dir(buf_name)
  local file_stem = buf_name ~= "" and vim.fn.fnamemodify(buf_name, ":t:r") or "default"
  local dir
  if slug and slug ~= "" then
    local slug_safe = slug:gsub("[^%w_%-]", "_")
    dir = string.format("%s/%s/%s", hist_root, file_stem, slug_safe)
  else
    dir = string.format("%s/%s", hist_root, file_stem)
  end

  if vim.fn.isdirectory(dir) == 0 then return {} end

  local files = vim.fs.find(function(name)
    return name:match("%.json$") and name ~= "latest.json" and name ~= "response.json"
  end, { path = dir, limit = 100, type = "file" })

  local runs = {}
  for _, path in ipairs(files) do
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok and lines and #lines > 0 then
      local raw = table.concat(lines, "\n")
      local dec_ok, decoded = pcall(vim.json.decode, raw)
      if dec_ok and type(decoded) == "table" and decoded.request and decoded.response then
        table.insert(runs, decoded)
      end
    end
  end

  table.sort(runs, function(a, b)
    return (a.timestamp or "") < (b.timestamp or "")
  end)

  return runs
end

---Get latest run for a given buffer and slug
---@param buf_name string
---@param slug string
---@return table|nil
function M.get_latest(buf_name, slug)
  local hist_root = M.get_history_dir(buf_name)
  local file_stem = buf_name ~= "" and vim.fn.fnamemodify(buf_name, ":t:r") or "default"
  local slug_safe = slug:gsub("[^%w_%-]", "_")
  local latest_path = string.format("%s/%s/%s/latest.json", hist_root, file_stem, slug_safe)

  if vim.fn.filereadable(latest_path) == 1 then
    local ok, lines = pcall(vim.fn.readfile, latest_path)
    if ok and lines and #lines > 0 then
      local raw = table.concat(lines, "\n")
      local dec_ok, decoded = pcall(vim.json.decode, raw)
      if dec_ok and type(decoded) == "table" then
        return decoded
      end
    end
  end
  return nil
end

---Clear history for the current project / buffer
---@param buf_name? string
function M.clear_history(buf_name)
  local hist_root = M.get_history_dir(buf_name or "")
  if vim.fn.isdirectory(hist_root) == 1 then
    vim.fn.delete(hist_root, "rf")
    vim.fn.mkdir(hist_root, "p")
    pcall(vim.fn.writefile, { "*" }, hist_root .. "/.gitignore")
    vim.notify("super-rest-master: Cleared execution history (.rest-history/)", vim.log.levels.INFO)
  end
end

---Save current response body to a user-specified file path
---@param res RestResponse
---@param default_name? string
function M.save_response_prompt(res, default_name)
  default_name = default_name or "response.json"
  vim.ui.input({
    prompt = "Save response body to file: ",
    default = default_name,
    completion = "file",
  }, function(filepath)
    if not filepath or filepath == "" then return end

    local body_content = res.pretty_body ~= "" and res.pretty_body or res.body
    local lines = vim.split(body_content, "\n", { plain = true })
    local ok, err = pcall(vim.fn.writefile, lines, filepath)
    if ok then
      vim.notify("Saved response to: " .. filepath, vim.log.levels.INFO)
    else
      vim.notify("Failed to save response: " .. tostring(err), vim.log.levels.ERROR)
    end
  end)
end

---Open response body in a new editable scratch buffer with JSON formatting
---@param res RestResponse
function M.open_in_scratch_buffer(res)
  local new_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_option_value("filetype", res.is_json and "json" or "text", { buf = new_buf })
  local body_content = res.pretty_body ~= "" and res.pretty_body or res.body
  local lines = vim.split(body_content, "\n", { plain = true })
  vim.api.nvim_buf_set_lines(new_buf, 0, -1, false, lines)

  -- Open in split or current window
  vim.cmd("split")
  vim.api.nvim_win_set_buf(0, new_buf)
  vim.notify("Opened response body in editable buffer", vim.log.levels.INFO)
end

return M
