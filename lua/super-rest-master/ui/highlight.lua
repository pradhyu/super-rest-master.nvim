local req_parser = require("super-rest-master.parser.request")

local M = {}

local NS_ACTIVE_BLOCK      = vim.api.nvim_create_namespace("super-rest-master-active-block")
local NS_RESP_ACTIVE_BLOCK = vim.api.nvim_create_namespace("super-rest-master-resp-active-block")
local NS_FLASH_BLOCK       = vim.api.nvim_create_namespace("super-rest-master-flash-block")

M._last_block = {}
M._last_resp_range = {}

---Setup default highlight groups
function M.setup_highlights()
  -- Default active block highlight: subtle background (links to CursorLine or ColorColumn)
  vim.api.nvim_set_hl(0, "SuperRestMasterActiveBlock", {
    default = true,
    link = "CursorLine",
  })

  -- Default execution flash highlight (instant visual feedback when request is fired)
  vim.api.nvim_set_hl(0, "SuperRestMasterExecutionFlash", {
    default = true,
    link = "Visual",
  })
end

---Clear active block highlighting for a request buffer
---@param bufnr integer
function M.clear_active_block(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, NS_ACTIVE_BLOCK, 0, -1)
  end
  M._last_block[bufnr] = nil
end

---Clear active block highlighting for the response workbench buffer
---@param bufnr? integer
function M.clear_active_response_block(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, NS_RESP_ACTIVE_BLOCK, 0, -1)
  else
    local ok, workbench = pcall(require, "super-rest-master.ui.workbench")
    if ok and workbench._bufnr and vim.api.nvim_buf_is_valid(workbench._bufnr) then
      vim.api.nvim_buf_clear_namespace(workbench._bufnr, NS_RESP_ACTIVE_BLOCK, 0, -1)
    end
  end
  M._last_resp_range = {}
end

---Highlight response block corresponding to slug in the response workbench
---@param bufnr integer Response workbench bufnr
---@param slug string Request slug
---@param force? boolean
function M.update_active_response_block(bufnr, slug, force)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end
  if not slug or slug == "" then return end

  local super_rest_master = require("super-rest-master")
  if not super_rest_master.is_highlight_enabled("response") then
    vim.api.nvim_buf_clear_namespace(bufnr, NS_RESP_ACTIVE_BLOCK, 0, -1)
    return
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #lines == 0 then return end

  local start_line = nil
  local end_line = nil

  -- Check if multi-response view (line 1 starts with ╔═)
  if lines[1] and lines[1]:match("^╔═") then
    local esc_slug = (slug:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
    local slug_pattern = "%(###%s*" .. esc_slug .. "%)$"
    local simple_pattern = "###%s*" .. esc_slug

    for i, line in ipairs(lines) do
      if line:match(slug_pattern) or line:match(simple_pattern) then
        start_line = i
        break
      end
    end

    if start_line then
      end_line = #lines
      for i = start_line + 1, #lines do
        if lines[i]:match("^═+$") or lines[i]:match("^── Actions") or lines[i]:match("^%[%d+/%d+%]") then
          end_line = i - 1
          break
        end
      end
    end
  else
    -- Single response view: highlight from status banner down to actions footer
    start_line = 1
    end_line = #lines
    for i = 1, #lines do
      if lines[i]:match("^── Actions") then
        end_line = i - 1
        break
      end
    end
  end

  if not start_line or not end_line then return end

  -- Skip if already highlighted this exact range
  if not force and M._last_resp_range.start_line == start_line and M._last_resp_range.end_line == end_line and M._last_resp_range.slug == slug then
    return
  end

  M._last_resp_range = {
    start_line = start_line,
    end_line = end_line,
    slug = slug,
  }

  vim.api.nvim_buf_clear_namespace(bufnr, NS_RESP_ACTIVE_BLOCK, 0, -1)

  for l = start_line - 1, end_line - 1 do
    pcall(vim.api.nvim_buf_set_extmark, bufnr, NS_RESP_ACTIVE_BLOCK, l, 0, {
      line_hl_group = "SuperRestMasterActiveBlock",
      priority = 45,
    })
  end
end

---Highlight the request block around the current cursor and synchronize response window scroll + highlight
---@param bufnr integer
---@param cursor_lnum integer 1-based line number
---@param force? boolean
function M.update_active_block(bufnr, cursor_lnum, force)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  -- Check if cursor is still within previously calculated block
  local last = M._last_block[bufnr]
  if not force and last and cursor_lnum >= last.start_line and cursor_lnum <= last.end_line then
    return
  end

  local req, _ = req_parser.get_request_at_cursor(bufnr, cursor_lnum)
  if not req then
    M.clear_active_block(bufnr)
    return
  end

  M._last_block[bufnr] = {
    start_line = req.start_line,
    end_line = req.end_line,
    slug = req.slug,
  }

  local super_rest_master = require("super-rest-master")

  -- Direction A: Highlight request block in .http buffer
  vim.api.nvim_buf_clear_namespace(bufnr, NS_ACTIVE_BLOCK, 0, -1)
  if super_rest_master.is_highlight_enabled("request") then
    for l = req.start_line - 1, req.end_line - 1 do
      pcall(vim.api.nvim_buf_set_extmark, bufnr, NS_ACTIVE_BLOCK, l, 0, {
        line_hl_group = "SuperRestMasterActiveBlock",
        priority = 50,
      })
    end
  end

  -- Auto-scroll response workbench to match current request block
  if super_rest_master.is_sync_scroll_enabled("request_to_response") then
    pcall(function()
      require("super-rest-master.ui.workbench").scroll_to_slug(req.slug)
    end)
  end

  -- Highlight response block in response workbench
  if super_rest_master.is_highlight_enabled("response") then
    pcall(function()
      local wb = require("super-rest-master.ui.workbench")
      if wb._bufnr and vim.api.nvim_buf_is_valid(wb._bufnr) then
        M.update_active_response_block(wb._bufnr, req.slug, false)
      end
    end)
  end
end

---Flash the request block on execution (similar to vim.highlight.on_yank)
---@param bufnr integer
---@param start_line integer 1-based start line
---@param end_line integer 1-based end line
---@param duration_ms? integer Flash duration in ms (default 250ms)
function M.flash_block(bufnr, start_line, end_line, duration_ms)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  duration_ms = duration_ms or 250

  vim.api.nvim_buf_clear_namespace(bufnr, NS_FLASH_BLOCK, 0, -1)

  for l = start_line - 1, end_line - 1 do
    pcall(vim.api.nvim_buf_set_extmark, bufnr, NS_FLASH_BLOCK, l, 0, {
      line_hl_group = "SuperRestMasterExecutionFlash",
      priority = 100,
    })
  end

  vim.defer_fn(function()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_clear_namespace(bufnr, NS_FLASH_BLOCK, 0, -1)
    end
  end, duration_ms)
end

return M
