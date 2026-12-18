local curl_mod      = require("super-rest-master.executor.curl")
local history_mod   = require("super-rest-master.executor.history")
local waterfall_mod = require("super-rest-master.ui.waterfall")
local diff_mod      = require("super-rest-master.ui.diff")
local jq_mod        = require("super-rest-master.ui.jq")

local M = {}

M._bufnr = nil
M._winid = nil
M._last_req = nil
M._last_res = nil
M._last_assertions = nil

local MAX_DISPLAY_LINES = 150

---Escape pattern characters safely
---@param s string
---@return string
local function escape_pattern(s)
  return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

---Format bytes to human readable size
---@param bytes integer
---@return string
local function format_size(bytes)
  if bytes < 1024 then
    return string.format("%dB", bytes)
  elseif bytes < 1024 * 1024 then
    return string.format("%.1fKB", bytes / 1024)
  else
    return string.format("%.1fMB", bytes / (1024 * 1024))
  end
end

---Append lines with smart truncation if too large
---@param target_lines string[]
---@param content string
---@param max_lines? integer
local function append_content_with_truncation(target_lines, content, max_lines)
  max_lines = max_lines or MAX_DISPLAY_LINES
  if not content or content == "" then
    table.insert(target_lines, "(empty)")
    return
  end

  local lines = vim.split(content, "\n", { plain = true })
  if #lines <= max_lines then
    for _, l in ipairs(lines) do
      table.insert(target_lines, l)
    end
  else
    for i = 1, max_lines do
      table.insert(target_lines, lines[i])
    end
    table.insert(target_lines, string.format("... (%d more lines truncated — view in source buffer for full payload)", #lines - max_lines))
  end
end

---Extract full JSONPath at cursor position by walking up parent indentation
---@return string|nil
local function get_full_jsonpath_at_cursor()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_lnum = cursor[1]
  local cur_line = vim.api.nvim_get_current_line()

  local cur_key = cur_line:match('^%s*"([%w_%-%.]+)"%s*:')
  if not cur_key then
    cur_key = cur_line:match('^%s*([%w_%-]+)%s*:')
  end

  if not cur_key then
    return nil
  end

  local cur_indent = #(cur_line:match("^(%s*)") or "")
  local path_segments = { cur_key }

  local last_indent = cur_indent
  for l = cur_lnum - 1, 1, -1 do
    local line = vim.fn.getline(l)
    if line:match("^───") or line:match("^HTTP/") or line:match("^═+$") then
      break
    end

    local indent = #(line:match("^(%s*)") or "")
    if indent < last_indent and line:match("%S") then
      local parent_key = line:match('^%s*"([%w_%-%.]+)"%s*:')
      if parent_key then
        table.insert(path_segments, 1, parent_key)
        last_indent = indent
      end
    end
  end

  return "." .. table.concat(path_segments, ".")
end

---Yank JSON key under cursor as JSONPath or env declaration
---@param as_env_var boolean
local function yank_json_cursor(as_env_var)
  local line = vim.api.nvim_get_current_line()
  local key, val = line:match('^%s*"([%w_%-%.]+)"%s*:%s*(.*)$')
  if not key then
    key, val = line:match("^%s*([%w_%-]+)%s*:%s*(.*)$")
  end

  if not key then
    vim.notify("super-rest-master: Cursor is not on a valid JSON property line", vim.log.levels.WARN)
    return
  end

  -- Clean value (remove trailing comma, quotes)
  val = (val or ""):gsub(",%s*$", ""):gsub("^%s+", ""):gsub("%s+$", "")

  if as_env_var then
    local env_decl = string.format("@%s = %s", key, val)
    vim.fn.setreg("+", env_decl)
    vim.fn.setreg('"', env_decl)
    vim.notify("Yanked env declaration: " .. env_decl, vim.log.levels.INFO)
  else
    local json_path = get_full_jsonpath_at_cursor() or ("." .. key)
    vim.fn.setreg("+", json_path)
    vim.fn.setreg('"', json_path)
    vim.notify("Yanked JSONPath: " .. json_path, vim.log.levels.INFO)
  end
end

---Find or create the single singleton response workbench buffer
---@return integer bufnr
local function get_or_create_workbench_buf()
  if M._bufnr and vim.api.nvim_buf_is_valid(M._bufnr) then
    return M._bufnr
  end

  -- Search for existing [REST Response] buffer in current Neovim session
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name:match("%[REST Response%]$") or vim.bo[b].filetype == "super_rest_master_response" then
        M._bufnr = b
        return M._bufnr
      end
    end
  end

  -- Create unlisted scratch buffer (never clutters buffer list or tabline)
  M._bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = M._bufnr })
  vim.api.nvim_set_option_value("buflisted", false, { buf = M._bufnr })
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = M._bufnr })
  vim.api.nvim_set_option_value("swapfile", false, { buf = M._bufnr })
  pcall(vim.api.nvim_buf_set_name, M._bufnr, "[REST Response]")

  return M._bufnr
end

---Get or create the response workbench window & buffer
---@return integer bufnr, integer winid
function M.get_or_create_window()
  local bufnr = get_or_create_workbench_buf()

  local cfg = require("super-rest-master")._config or {}
  local resp_cfg = cfg.response or {}
  local view = resp_cfg.view or "split_right"
  local width_ratio = resp_cfg.width or 0.45

  -- Check if workbench is already visible in any window
  local existing_win = bufnr and vim.fn.bufwinid(bufnr) or -1
  if existing_win ~= -1 and vim.api.nvim_win_is_valid(existing_win) then
    M._winid = existing_win
    return bufnr, M._winid
  end

  -- Check if stored window is still valid
  if M._winid and vim.api.nvim_win_is_valid(M._winid) then
    vim.api.nvim_win_set_buf(M._winid, bufnr)
    return bufnr, M._winid
  end

  -- Split a new window and return focus to original request window
  local current_win = vim.api.nvim_get_current_win()
  if view == "split_below" then
    vim.cmd("botright split")
    local height = math.floor(vim.o.lines * 0.4)
    vim.api.nvim_win_set_height(0, math.max(height, 10))
  else
    -- split_right
    vim.cmd("botright vsplit")
    local width = math.floor(vim.o.columns * width_ratio)
    vim.api.nvim_win_set_width(0, math.max(width, 30))
  end

  M._winid = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M._winid, bufnr)
  pcall(vim.api.nvim_set_current_win, current_win)

  -- Configure window options (folding, numbers, wrap)
  pcall(vim.api.nvim_set_option_value, "foldmethod", "expr", { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "foldexpr", "v:lua.require'super-rest-master.ui.workbench_fold'.foldexpr()", { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "foldtext", "v:lua.require'super-rest-master.ui.workbench_fold'.foldtext()", { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "foldlevel", 99, { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "foldenable", true, { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "wrap", false, { win = M._winid })
  pcall(vim.api.nvim_set_option_value, "number", true, { win = M._winid })

  -- Setup buffer-local keymaps
  local o = { buffer = bufnr, silent = true, noremap = true }

  vim.keymap.set("n", "?", function()
    require("super-rest-master.ui.cheatsheet").open()
  end, vim.tbl_extend("force", o, { desc = "Open SuperRestMaster Help Cheatsheet" }))

  vim.keymap.set("n", "q", function()
    if M._winid and vim.api.nvim_win_is_valid(M._winid) then
      vim.api.nvim_win_close(M._winid, true)
      M._winid = nil
    end
  end, vim.tbl_extend("force", o, { desc = "Close REST Response workbench" }))

  -- Tab / Enter toggles fold under cursor
  vim.keymap.set("n", "<Tab>", "za", vim.tbl_extend("force", o, { desc = "Toggle fold section" }))
  vim.keymap.set("n", "<CR>", "za", vim.tbl_extend("force", o, { desc = "Toggle fold section" }))

  -- Stop active loop execution (x)
  vim.keymap.set("n", "x", function()
    local loop_mod = require("super-rest-master.executor.loop")
    local req_buf = M._last_req and M._last_req.bufnr
    loop_mod.stop_loop(req_buf)
  end, vim.tbl_extend("force", o, { desc = "Stop active loop execution" }))

  -- Browse execution history for current request (H / gh)
  vim.keymap.set("n", "H", function()
    local slug = M.get_slug_at_workbench_cursor()
    local buf_name = M._last_req and M._last_req.buf_name or ""
    require("super-rest-master.pickers").pick_slug_history(buf_name, slug)
  end, vim.tbl_extend("force", o, { desc = "Browse execution history for this request" }))

  vim.keymap.set("n", "gh", function()
    local slug = M.get_slug_at_workbench_cursor()
    local buf_name = M._last_req and M._last_req.buf_name or ""
    require("super-rest-master.pickers").pick_slug_history(buf_name, slug)
  end, vim.tbl_extend("force", o, { desc = "Browse execution history for this request" }))

  -- Step backward / forward in history ([h / ]h)
  vim.keymap.set("n", "[h", function()
    require("super-rest-master.pickers").step_history(-1)
  end, vim.tbl_extend("force", o, { desc = "Step to older run in history" }))

  vim.keymap.set("n", "]h", function()
    require("super-rest-master.pickers").step_history(1)
  end, vim.tbl_extend("force", o, { desc = "Step to newer run in history" }))

  -- Save response body to file
  vim.keymap.set("n", "ys", function()
    if M._last_res then
      history_mod.save_response_prompt(M._last_res, "response.json")
    else
      vim.notify("No response to save", vim.log.levels.WARN)
    end
  end, vim.tbl_extend("force", o, { desc = "Save response body to file" }))

  -- Open response body in editable scratch buffer
  vim.keymap.set("n", "o", function()
    if M._last_res then
      history_mod.open_in_scratch_buffer(M._last_res)
    else
      vim.notify("No response to open", vim.log.levels.WARN)
    end
  end, vim.tbl_extend("force", o, { desc = "Open response body in editable buffer" }))

  -- Live JQ filter mode (jf)
  vim.keymap.set("n", "jf", function()
    if M._last_res and M._last_res.body then
      jq_mod.prompt_filter(bufnr, M._last_res.body, function(filtered)
        if M._last_req and M._last_res then
          local cloned_res = vim.deepcopy(M._last_res)
          cloned_res.pretty_body = filtered
          cloned_res.body = filtered
          local original_req = M._last_req.req or M._last_req
          M.render(original_req, cloned_res, M._last_req.re_run, M._last_assertions)
        end
      end)
    end
  end, vim.tbl_extend("force", o, { desc = "Live JQ filter mode" }))

  -- Response Diff against previous run (d)
  vim.keymap.set("n", "d", function()
    if M._last_res and M._last_req then
      local slug = M._last_req.slug or "request"
      local buf_name = M._last_req.buf_name or ""
      local latest = history_mod.get_latest(buf_name, slug)
      local prev_body = latest and latest.response and (latest.response.body or "") or ""
      diff_mod.show_diff(M._last_res.body, prev_body, slug)
    end
  end, vim.tbl_extend("force", o, { desc = "Diff against previous response" }))

  -- Yank JSONPath under cursor (yp)
  vim.keymap.set("n", "yp", function()
    yank_json_cursor(false)
  end, vim.tbl_extend("force", o, { desc = "Yank JSONPath under cursor" }))

  -- Yank as environment variable declaration (ye)
  vim.keymap.set("n", "ye", function()
    yank_json_cursor(true)
  end, vim.tbl_extend("force", o, { desc = "Yank as @var declaration" }))

  vim.keymap.set("n", "cc", function()
    if M._last_req and M._last_req.curl_cmd then
      local cmd_str = table.concat(M._last_req.curl_cmd, " ")
      vim.fn.setreg("+", cmd_str)
      vim.fn.setreg('"', cmd_str)
      vim.notify("Copied cURL command to clipboard", vim.log.levels.INFO)
    end
  end, vim.tbl_extend("force", o, { desc = "Copy cURL command" }))

  vim.keymap.set("n", "gr", function()
    if M._last_req and M._last_req.re_run then
      M._last_req.re_run()
    end
  end, vim.tbl_extend("force", o, { desc = "Re-run request(s)" }))

  return bufnr, M._winid
end

---Toggle the response workbench window (open if closed, close if open)
---If opening with no active session result, automatically loads the latest response from history!
function M.toggle()
  local active_win = vim.api.nvim_get_current_win()
  local active_buf = vim.api.nvim_win_get_buf(active_win)
  local active_buf_name = vim.api.nvim_buf_get_name(active_buf)
  local active_cursor = vim.api.nvim_win_get_cursor(active_win)

  local bufnr = get_or_create_workbench_buf()
  local existing_win = bufnr and vim.fn.bufwinid(bufnr) or -1

  if existing_win ~= -1 and vim.api.nvim_win_is_valid(existing_win) then
    vim.api.nvim_win_close(existing_win, true)
    M._winid = nil
    return
  end

  -- If closed, open window
  M.get_or_create_window()

  if not M._last_res then
    -- Check if we can automatically load latest run from history for the current .http buffer
    local req_parser = require("super-rest-master.parser.request")
    local loaded_from_history = false

    local http_buf = active_buf
    local http_buf_name = active_buf_name
    local http_cursor = active_cursor

    if not (http_buf_name:match("%.http$") or http_buf_name:match("%.rest$")) then
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local b = vim.api.nvim_win_get_buf(win)
        local bn = vim.api.nvim_buf_get_name(b)
        if bn:match("%.http$") or bn:match("%.rest$") then
          http_buf = b
          http_buf_name = bn
          http_cursor = vim.api.nvim_win_get_cursor(win)
          break
        end
      end
    end

    if http_buf_name ~= "" and (http_buf_name:match("%.http$") or http_buf_name:match("%.rest$")) then
      local req, _ = req_parser.get_request_at_cursor(http_buf, http_cursor[1])
      if req then
        local latest = history_mod.get_latest(http_buf_name, req.slug)
        if latest and latest.response then
          M.render(req, latest.response, function()
            require("super-rest-master.executor").run_at_cursor()
          end, latest.assertions)
          loaded_from_history = true
          vim.notify(string.format("super-rest-master: Restored latest response for [%s] from history", req.slug), vim.log.levels.INFO)
        end
      end

      if not loaded_from_history then
        local runs = history_mod.list_runs(http_buf_name)
        if #runs > 0 then
          local latest = runs[#runs]
          M.render(latest.request, latest.response, function()
            require("super-rest-master.executor").run_at_cursor()
          end, latest.assertions)
          loaded_from_history = true
          vim.notify(string.format("super-rest-master: Restored latest run [%s] from history", latest.request.slug), vim.log.levels.INFO)
        end
      end
    end

    if not loaded_from_history then
      -- Show helpful placeholder
      local lines = {
        "╔════════════════════════════════════════════════════════════════════════════╗",
        "║   super-rest-master.nvim — Response Workbench                              ║",
        "╚════════════════════════════════════════════════════════════════════════════╝",
        "",
        "  No request executed yet.",
        "  Place cursor inside a request in any .http buffer and press <leader>rr to run.",
        "",
        "  ── Shortcuts ─────────────────────────────────────────────────────────────",
        "   <leader>rr  Run request at cursor",
        "   <leader>ra  Run all requests in buffer",
        "   <leader>rh  Browse request history",
        "   <leader>ro  Toggle this response workbench",
        "   q           Close window",
      }
      vim.api.nvim_set_option_value("modifiable", true, { buf = bufnr })
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
      vim.api.nvim_set_option_value("modifiable", false, { buf = bufnr })
      vim.api.nvim_set_option_value("filetype", "super_rest_master_response", { buf = bufnr })
    end
  end
end

---Extract the request slug corresponding to the cursor line in the response workbench
---@return string|nil
function M.get_slug_at_workbench_cursor()
  local bufnr = get_or_create_workbench_buf()
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end

  local wb_win = vim.fn.bufwinid(bufnr)
  local cur_lnum = 1
  if wb_win ~= -1 and vim.api.nvim_win_is_valid(wb_win) then
    cur_lnum = vim.api.nvim_win_get_cursor(wb_win)[1]
  end

  local all_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #all_lines == 0 then return nil end

  -- 1. Check if single response mode
  if M._last_req and M._last_req.slug then
    local first_line = all_lines[1] or ""
    if not first_line:match("^╔═") then
      return M._last_req.slug
    end
  end

  -- 2. Multi-run view: scan upwards from cursor line to find `(### <slug>)`
  cur_lnum = math.min(cur_lnum, #all_lines)
  for l = cur_lnum, 1, -1 do
    local line = all_lines[l] or ""
    local slug = line:match("%(###%s*([^%)]+)%)")
    if slug then
      return slug:gsub("^%s+", ""):gsub("%s+$", "")
    end
  end

  -- Fallback: scan forward if cursor is on title header
  for l = cur_lnum, math.min(cur_lnum + 5, #all_lines) do
    local line = all_lines[l] or ""
    local slug = line:match("%(###%s*([^%)]+)%)")
    if slug then
      return slug:gsub("^%s+", ""):gsub("%s+$", "")
    end
  end

  return M._last_req and M._last_req.slug or nil
end

---Find the window and buffer for the corresponding .http request
---@return integer|nil win_id, integer|nil buf_id
local function find_request_window_and_buf()
  -- 1. Check stored _last_req buffer
  if M._last_req and M._last_req.bufnr and type(M._last_req.bufnr) == "number" and vim.api.nvim_buf_is_valid(M._last_req.bufnr) then
    local win = vim.fn.bufwinid(M._last_req.bufnr)
    if win ~= -1 and vim.api.nvim_win_is_valid(win) then
      return win, M._last_req.bufnr
    end
  end

  -- 2. Check stored _last_req buf_name
  if M._last_req and M._last_req.buf_name and M._last_req.buf_name ~= "" then
    local b = vim.fn.bufnr(M._last_req.buf_name)
    if b ~= -1 and vim.api.nvim_buf_is_valid(b) then
      local win = vim.fn.bufwinid(b)
      if win ~= -1 and vim.api.nvim_win_is_valid(win) then
        return win, b
      end
    end
  end

  -- 3. Search all open windows in current tab for any buffer with ft == 'http'
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "http" then
        return win, buf
      end
    end
  end

  return nil, nil
end

---Scroll the corresponding .http request buffer when clicking or moving cursor in the response workbench
function M.sync_request_from_cursor()
  local slug = M.get_slug_at_workbench_cursor()
  if not slug then return end

  -- 1. Always highlight the active response block in the response workbench
  local bufnr = get_or_create_workbench_buf()
  local highlight_mod = require("super-rest-master.ui.highlight")
  highlight_mod.update_active_response_block(bufnr, slug, false)

  -- 2. Check if reverse scroll sync is enabled
  local super_rest_master = require("super-rest-master")
  if not super_rest_master.is_sync_scroll_enabled("response_to_request") then
    return
  end

  -- 3. Find the request window & buffer
  local req_win, req_buf = find_request_window_and_buf()
  if not req_win or not req_buf then
    return
  end

  -- 4. Locate delimiter line for this slug in the request buffer
  local lines = vim.api.nvim_buf_get_lines(req_buf, 0, -1, false)
  local target_l = nil
  local escaped_slug = escape_pattern(slug)

  for i, line in ipairs(lines) do
    if line:match("^###") then
      local s = line:gsub("^###%s*", ""):gsub("%s+$", "")
      if s == slug or line:match("###%s*" .. escaped_slug) then
        target_l = i
        break
      end
    end
  end

  -- 5. Scroll request window and highlight active block in request buffer
  if target_l then
    pcall(vim.api.nvim_win_set_cursor, req_win, { target_l, 0 })
    pcall(vim.api.nvim_win_call, req_win, function()
      vim.cmd("normal! zt")
    end)
    pcall(function()
      highlight_mod.update_active_block(req_buf, target_l, true)
    end)
  end
end

---Scroll the response workbench window to the response block matching slug
---@param slug string
function M.scroll_to_slug(slug)
  if not slug or slug == "" then return end
  local bufnr = get_or_create_workbench_buf()
  local wb_win = bufnr and vim.fn.bufwinid(bufnr) or -1
  if wb_win == -1 or not vim.api.nvim_win_is_valid(wb_win) then return end

  -- Avoid scrolling if focus is currently inside workbench
  if vim.api.nvim_get_current_win() == wb_win then return end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local target_lnum = nil

  -- Look for (### <slug>) in multi-view or status line
  local slug_pattern = "%(###%s*" .. escape_pattern(slug) .. "%)$"
  local simple_pattern = "###%s*" .. escape_pattern(slug)
  for i, line in ipairs(lines) do
    if line:match(slug_pattern) or line:match(simple_pattern) then
      target_lnum = i
      break
    end
  end

  if target_lnum then
    pcall(vim.api.nvim_win_set_cursor, wb_win, { target_lnum, 0 })
    pcall(vim.api.nvim_win_call, wb_win, function()
      vim.cmd("normal! zt")
    end)
  end
end

---Render @loop run results dashboard into the workbench
---@param state RestLoopState
---@param action_fn fun()
function M.render_loop(state, action_fn)
  local bufnr, _ = M.get_or_create_window()
  local req = state.req
  local records = state.records
  local latest_record = #records > 0 and records[#records] or nil
  local latest_res = latest_record and latest_record.res or nil

  M._last_req = {
    req = req,
    slug = req.slug or "request",
    bufnr = req.bufnr,
    buf_name = req.bufnr and vim.api.nvim_buf_is_valid(req.bufnr) and vim.api.nvim_buf_get_name(req.bufnr) or "",
    curl_cmd = latest_res and latest_res.curl_cmd or nil,
    re_run = function()
      require("super-rest-master.executor.loop").start_loop(req)
    end,
  }
  M._last_res = latest_res
  M._last_assertions = latest_record and latest_record.assertions or nil

  local lines = {}

  -- 1. Loop Status Banner
  table.insert(lines, "╔════════════════════════════════════════════════════════════════════════════╗")
  local status_str = state.is_running and string.format("RUNNING (every %s)", state.raw_interval) or (#records >= state.max_count and "COMPLETED" or "STOPPED")
  table.insert(lines, string.format(
    "║  LOOP [%s]: %d/%d Iterations • %s",
    req.slug,
    #records,
    state.max_count,
    status_str
  ))
  table.insert(lines, string.format(
    "║  Avg: %dms  •  Min: %dms  •  Max: %dms  •  Total Request Time: %dms",
    state.stats.avg_ms,
    state.stats.min_ms,
    state.stats.max_ms,
    state.stats.total_duration_ms
  ))
  table.insert(lines, "╚════════════════════════════════════════════════════════════════════════════╝")
  table.insert(lines, "")

  -- 2. Iteration Records Table
  table.insert(lines, "─── Iteration History & Latency Breakdown ──────────────────────────────────")
  table.insert(lines, "   Iter   Status       Duration   Size    Timestamp   Latency")
  table.insert(lines, "  ──────────────────────────────────────────────────────────────────────────")

  local max_dur = math.max(state.stats.max_ms, 1)
  for _, r in ipairs(records) do
    local icon = (r.status >= 200 and r.status < 400) and "✔" or "✖"
    local bar_len = math.max(1, math.min(math.floor((r.duration_ms / max_dur) * 16), 24))
    local bar = string.rep("█", bar_len)
    table.insert(lines, string.format(
      "   #%-4d  %s %-3d %-6s  %-6s    %-6s  %-9s   %s",
      r.iteration,
      icon,
      r.status,
      r.status_text,
      tostring(r.duration_ms) .. "ms",
      format_size(r.size_bytes),
      r.timestamp,
      bar
    ))
  end

  -- 3. Assertions Breakdown for latest iteration (if any)
  if latest_record and latest_record.assertions and latest_record.assertions.results and #latest_record.assertions.results > 0 then
    table.insert(lines, "")
    table.insert(lines, string.format("─── Assertions (Iteration #%d) ───────────────────────────────────────────", latest_record.iteration))
    for _, a in ipairs(latest_record.assertions.results) do
      local icon = a.passed and "  ✔ " or "  ✖ "
      local line_text = icon .. a.expr
      if not a.passed then
        line_text = line_text .. " (" .. a.message .. ")"
      end
      table.insert(lines, line_text)
    end
  end

  -- 4. Latest Response Body
  if latest_res then
    table.insert(lines, "")
    table.insert(lines, string.format("─── Latest Response Body (Iteration #%d) ───────────────────────────────────", latest_record.iteration))
    local resp_content = latest_res.pretty_body ~= "" and latest_res.pretty_body or (latest_res.body ~= "" and latest_res.body or "(empty body)")
    append_content_with_truncation(lines, resp_content)

    -- 5. Response Headers
    table.insert(lines, "")
    table.insert(lines, "─── Headers ────────────────────────────────────────────────────────────────")
    if #latest_res.raw_headers > 1 then
      for i = 2, #latest_res.raw_headers do
        if latest_res.raw_headers[i] ~= "" then
          table.insert(lines, latest_res.raw_headers[i])
        end
      end
    else
      for k, v in pairs(latest_res.headers) do
        table.insert(lines, string.format("%s: %s", k, v))
      end
    end
  end

  -- 6. Interactive actions
  table.insert(lines, "")
  table.insert(lines, "── Actions ─────────────────────────────────────────────────────────────────")
  local action_hint = state.is_running and "[x] stop loop • " or "[gr] re-run loop • "
  table.insert(lines, " " .. action_hint .. "[H] history • [d] diff • [ys] save • [jf] jq • [yp] jsonpath • [q] close")

  -- Write to buffer
  vim.api.nvim_set_option_value("modifiable", true, { buf = bufnr })
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = bufnr })

  -- Set filetype for syntax highlighting & folding
  vim.api.nvim_set_option_value("filetype", "super_rest_master_response", { buf = bufnr })
  vim.b[bufnr].current_syntax = nil
  pcall(vim.cmd, "runtime! syntax/super_rest_master_response.vim")
end

---Render a single request response into the workbench
---@param req RestRequest
---@param res RestResponse
---@param re_run_fn fun()
---@param assertions_result? table
function M.render(req, res, re_run_fn, assertions_result)
  local bufnr, _ = M.get_or_create_window()
  local req_bufnr = (req and req.bufnr and type(req.bufnr) == "number") and req.bufnr or (M._last_req and M._last_req.bufnr) or 0
  local buf_name = (req_bufnr > 0 and vim.api.nvim_buf_is_valid(req_bufnr)) and vim.api.nvim_buf_get_name(req_bufnr) or ""

  M._last_req = {
    req = req,
    slug = req.slug or "request",
    bufnr = req_bufnr,
    buf_name = buf_name,
    curl_cmd = res.curl_cmd,
    re_run = re_run_fn,
  }
  M._last_res = res
  M._last_assertions = assertions_result

  local lines = {}

  -- 1. Status Banner
  local status_line = string.format(
    "%s %d %s  •  %s %s  •  %dms  •  %s",
    (res.http_version and res.http_version ~= "") and res.http_version or "HTTP",
    res.status or 0,
    res.status_text or "",
    req.method or "GET",
    req.url or "",
    res.timing and res.timing.total_ms or 0,
    format_size(res.size_bytes or 0)
  )
  table.insert(lines, status_line)
  table.insert(lines, string.rep("─", math.min(#status_line + 4, 80)))

  -- 2. Test Assertions Breakdown (if any)
  if assertions_result and assertions_result.results and #assertions_result.results > 0 then
    table.insert(lines, "")
    table.insert(lines, "─── Assertions ─────────────────────────────────────────────────────────────")
    for _, a in ipairs(assertions_result.results) do
      local icon = a.passed and "  ✔ " or "  ✖ "
      local line_text = icon .. a.expr
      if not a.passed then
        line_text = line_text .. " (" .. a.message .. ")"
      end
      table.insert(lines, line_text)
    end
  end

  -- 3. Request Payload (if present, e.g. for POST, PUT, PATCH)
  if req.body and req.body ~= "" then
    table.insert(lines, "")
    table.insert(lines, "─── Request Payload ────────────────────────────────────────────────────────")
    local pretty_req_body, _ = curl_mod.prettify_json(req.body)
    append_content_with_truncation(lines, pretty_req_body)
  end

  -- 4. Response Body
  table.insert(lines, "")
  table.insert(lines, "─── Response Body ──────────────────────────────────────────────────────────")
  local resp_content = res.pretty_body ~= "" and res.pretty_body or (res.body ~= "" and res.body or "(empty body)")
  append_content_with_truncation(lines, resp_content)

  -- 5. Response Headers Section
  table.insert(lines, "")
  table.insert(lines, "─── Headers ────────────────────────────────────────────────────────────────")
  if res.raw_headers and #res.raw_headers > 1 then
    for i = 2, #res.raw_headers do
      if res.raw_headers[i] ~= "" then
        table.insert(lines, res.raw_headers[i])
      end
    end
  elseif res.headers then
    for k, v in pairs(res.headers) do
      table.insert(lines, string.format("%s: %s", k, v))
    end
  end

  -- 6. Timing Waterfall section
  if res.timing and res.timing.total_ms and res.timing.total_ms > 0 then
    table.insert(lines, "")
    local waterfall_lines = waterfall_mod.render_waterfall(res.timing)
    for _, wl in ipairs(waterfall_lines) do
      table.insert(lines, wl)
    end
  end

  -- 7. Interactive footer actions
  table.insert(lines, "")
  table.insert(lines, "── Actions ─────────────────────────────────────────────────────────────────")
  table.insert(lines, " [H] history • [d] diff • [ys] save • [o] buffer • [jf] jq • [yp] jsonpath • [ye] @var • [cc] curl • [q] close")

  -- Write to buffer
  vim.api.nvim_set_option_value("modifiable", true, { buf = bufnr })
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = bufnr })

  -- Set filetype for syntax highlighting & folding
  vim.api.nvim_set_option_value("filetype", "super_rest_master_response", { buf = bufnr })
  vim.b[bufnr].current_syntax = nil
  pcall(vim.cmd, "runtime! syntax/super_rest_master_response.vim")
end

---Render ALL responses from a multi-request run (Run All) into the workbench
---@param results { req: RestRequest, res: RestResponse, assertions?: table }[]
---@param total_duration_ms number
---@param re_run_all_fn fun()
function M.render_all(results, total_duration_ms, re_run_all_fn)
  local bufnr, _ = M.get_or_create_window()
  M._last_req = {
    re_run = re_run_all_fn,
  }
  if #results > 0 then
    M._last_res = results[#results].res
    local r_bufnr = (results[1].req and results[1].req.bufnr and type(results[1].req.bufnr) == "number") and results[1].req.bufnr or 0
    M._last_req.bufnr = r_bufnr
    M._last_req.buf_name = (r_bufnr > 0 and vim.api.nvim_buf_is_valid(r_bufnr)) and vim.api.nvim_buf_get_name(r_bufnr) or ""
  end

  local success_count = 0
  local fail_count = 0
  local total_size = 0

  for _, item in ipairs(results) do
    if item.res.status >= 200 and item.res.status < 400 then
      success_count = success_count + 1
    else
      fail_count = fail_count + 1
    end
    total_size = total_size + (item.res.size_bytes or 0)
  end

  local lines = {}

  -- Top Summary Header
  table.insert(lines, "╔════════════════════════════════════════════════════════════════════════════╗")
  table.insert(lines, string.format(
    "║  REST RUN ALL RESULTS: %d/%d Succeeded (%d Failed) • %dms • %s",
    success_count,
    #results,
    fail_count,
    total_duration_ms,
    format_size(total_size)
  ))
  table.insert(lines, "╚════════════════════════════════════════════════════════════════════════════╝")
  table.insert(lines, "")

  -- Render each request block
  for i, item in ipairs(results) do
    local req = item.req
    local res = item.res

    local icon = (res.status >= 200 and res.status < 400) and "✔" or "✖"
    local req_header = string.format(
      "[%d/%d] %s %d %s  •  %s %s  •  %dms  •  %s  (### %s)",
      i,
      #results,
      icon,
      res.status,
      res.status_text,
      req.method,
      req.url,
      res.timing.total_ms,
      format_size(res.size_bytes),
      req.slug
    )

    table.insert(lines, req_header)
    table.insert(lines, string.rep("─", math.min(#req_header + 2, 80)))

    -- Assertions
    if item.assertions and item.assertions.results and #item.assertions.results > 0 then
      table.insert(lines, "─── Assertions ─────────────────────────────────────────────────────────────")
      for _, a in ipairs(item.assertions.results) do
        local a_icon = a.passed and "  ✔ " or "  ✖ "
        table.insert(lines, a_icon .. a.expr .. (a.passed and "" or " (" .. a.message .. ")"))
      end
    end

    -- Request payload (if present)
    if req.body and req.body ~= "" then
      table.insert(lines, "─── Request Payload ────────────────────────────────────────────────────────")
      local pretty_req_body, _ = curl_mod.prettify_json(req.body)
      append_content_with_truncation(lines, pretty_req_body)
    end

    -- Response Body
    table.insert(lines, "─── Response Body ──────────────────────────────────────────────────────────")
    local body_content = res.pretty_body ~= "" and res.pretty_body or (res.body ~= "" and res.body or "(empty body)")
    append_content_with_truncation(lines, body_content)

    -- Response Headers
    table.insert(lines, "─── Headers ────────────────────────────────────────────────────────────────")
    if #res.raw_headers > 1 then
      for h_idx = 2, #res.raw_headers do
        if res.raw_headers[h_idx] ~= "" then
          table.insert(lines, res.raw_headers[h_idx])
        end
      end
    else
      for k, v in pairs(res.headers) do
        table.insert(lines, string.format("%s: %s", k, v))
      end
    end

    if i < #results then
      table.insert(lines, "")
      table.insert(lines, string.rep("═", 80))
      table.insert(lines, "")
    end
  end

  table.insert(lines, "")
  table.insert(lines, "── Actions ─────────────────────────────────────────────────────────────────")
  table.insert(lines, " [H] history • [d] diff • [ys] save • [o] buffer • [jf] jq • [yp] jsonpath • [ye] @var • [cc] curl • [gr] re-run • [q] close")

  -- Write to buffer
  vim.api.nvim_set_option_value("modifiable", true, { buf = bufnr })
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = bufnr })

  -- Set filetype for syntax highlighting & folding
  vim.api.nvim_set_option_value("filetype", "super_rest_master_response", { buf = bufnr })
  vim.b[bufnr].current_syntax = nil
  pcall(vim.cmd, "runtime! syntax/super_rest_master_response.vim")
end

return M
