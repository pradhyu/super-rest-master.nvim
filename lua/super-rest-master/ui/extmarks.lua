local M = {}

local NS_NAME = "super-rest-master-badges"
local ns_id = vim.api.nvim_create_namespace(NS_NAME)

M._timers = {}

local SPINNER_FRAMES = { "⣾", "⣽", "⣻", "⢿", "⡿", "⣟", "⣯", "⣷" }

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

---Clear spinner timer for a given buffer and line
---@param bufnr integer
---@param line integer
local function stop_spinner(bufnr, line)
  local key = string.format("%d:%d", bufnr, line)
  if M._timers[key] then
    M._timers[key]:stop()
    M._timers[key]:close()
    M._timers[key] = nil
  end
end

---Set running spinner extmark on the delimiter line
---@param bufnr integer
---@param line integer 0-indexed line
---@param slug string
function M.set_running(bufnr, line, slug)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local frame = 1
  local timer = vim.uv.new_timer()
  local key = string.format("%d:%d", bufnr, line)
  M._timers[key] = timer

  local function render_frame()
    if not vim.api.nvim_buf_is_valid(bufnr) then
      stop_spinner(bufnr, line)
      return
    end

    local symbol = SPINNER_FRAMES[frame]
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
      id = line + 1,
      virt_text = {
        { "  " .. symbol .. " running...", "Comment" },
      },
      virt_text_pos = "eol",
      hl_mode = "combine",
    })
    frame = (frame % #SPINNER_FRAMES) + 1
  end

  render_frame()
  timer:start(80, 80, function()
    vim.schedule(render_frame)
  end)
end

---Set result badge on delimiter line
---@param bufnr integer
---@param line integer 0-indexed line
---@param slug string
---@param status integer
---@param time_ms number
---@param size_bytes integer
function M.set_result(bufnr, line, slug, status, time_ms, size_bytes)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local icon = "✔"
  local hl_group = "DiagnosticOk"

  if status >= 400 and status < 500 then
    icon = "✖"
    hl_group = "DiagnosticWarn"
  elseif status >= 500 or status == 0 then
    icon = "✖"
    hl_group = "DiagnosticError"
  elseif status >= 300 and status < 400 then
    icon = "➜"
    hl_group = "DiagnosticInfo"
  end

  local badge_text = string.format("  %s %d  %dms  %s", icon, status, time_ms, format_size(size_bytes))

  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
    id = line + 1,
    virt_text = {
      { badge_text, hl_group },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
  })
end

---Set active loop progress badge on delimiter line
---@param bufnr integer
---@param line integer
---@param slug string
---@param iter integer
---@param max_count integer
---@param status integer
---@param time_ms number
---@param interval_str string
function M.set_loop_progress(bufnr, line, slug, iter, max_count, status, time_ms, interval_str)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local badge_text = string.format("  ⟳ [%d/%d] %d OK • %dms (next in %s)", iter, max_count, status, time_ms, interval_str)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
    id = line + 1,
    virt_text = {
      { badge_text, "DiagnosticInfo" },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
  })
end

---Set loop completed badge on delimiter line
---@param bufnr integer
---@param line integer
---@param slug string
---@param max_count integer
---@param avg_ms number
function M.set_loop_complete(bufnr, line, slug, max_count, avg_ms)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local badge_text = string.format("  ✔ [%d/%d] Loop Complete • Avg: %dms", max_count, max_count, avg_ms)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
    id = line + 1,
    virt_text = {
      { badge_text, "DiagnosticOk" },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
  })
end

---Set loop stopped badge on delimiter line
---@param bufnr integer
---@param line integer
---@param slug string
---@param iter integer
---@param max_count integer
function M.set_loop_stopped(bufnr, line, slug, iter, max_count)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local badge_text = string.format("  ⏹ [%d/%d] Loop Stopped", iter, max_count)
  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
    id = line + 1,
    virt_text = {
      { badge_text, "DiagnosticWarn" },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
  })
end

---Set error badge on delimiter line
---@param bufnr integer
---@param line integer 0-indexed line
---@param slug string
---@param status integer
---@param error_msg string
function M.set_error(bufnr, line, slug, status, error_msg)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  stop_spinner(bufnr, line)

  local badge_text = string.format("  ✖ %d %s", status, error_msg or "Failed")

  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line, 0, {
    id = line + 1,
    virt_text = {
      { badge_text, "DiagnosticError" },
    },
    virt_text_pos = "eol",
    hl_mode = "combine",
  })
end

---Load cached badges from .rest-history/ on buffer open
---@param bufnr integer
function M.load_history_badges(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  if buf_name == "" then return end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local history_mod = require("super-rest-master.executor.history")

  for i, line in ipairs(lines) do
    if line:match("^###") then
      local slug = line:gsub("^###%s*", ""):gsub("%s+$", "")
      if slug ~= "" then
        local latest = history_mod.get_latest(buf_name, slug)
        if latest and latest.response then
          local res = latest.response
          M.set_result(bufnr, i - 1, slug, res.status, res.timing and res.timing.total_ms or 0, res.size_bytes or 0)
        end
      end
    end
  end
end

return M
