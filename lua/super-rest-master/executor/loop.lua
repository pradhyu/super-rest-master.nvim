local extmarks  = require("super-rest-master.ui.extmarks")
local workbench = require("super-rest-master.ui.workbench")

local M = {}

---@class RestLoopRecord
---@field iteration integer
---@field timestamp string
---@field duration_ms integer
---@field status integer
---@field status_text string
---@field size_bytes integer
---@field assertions? table
---@field res RestResponse

---@class RestLoopState
---@field req RestRequest
---@field iter integer
---@field max_count integer
---@field interval_ms integer
---@field raw_interval string
---@field records RestLoopRecord[]
---@field timer? any
---@field is_running boolean
---@field start_hrtime number
---@field stats { min_ms: integer, max_ms: integer, avg_ms: integer, total_duration_ms: integer }

---Active loops keyed by bufnr
---@type table<integer, RestLoopState>
M._active_loops = {}

---Calculate latency statistics from records
---@param records RestLoopRecord[]
---@return { min_ms: integer, max_ms: integer, avg_ms: integer, total_duration_ms: integer }
local function calculate_stats(records)
  if #records == 0 then
    return { min_ms = 0, max_ms = 0, avg_ms = 0, total_duration_ms = 0 }
  end

  local min_ms = math.huge
  local max_ms = 0
  local sum_ms = 0

  for _, r in ipairs(records) do
    local d = r.duration_ms or 0
    if d < min_ms then min_ms = d end
    if d > max_ms then max_ms = d end
    sum_ms = sum_ms + d
  end

  return {
    min_ms = min_ms == math.huge and 0 or min_ms,
    max_ms = max_ms,
    avg_ms = math.floor((sum_ms / #records) + 0.5),
    total_duration_ms = sum_ms,
  }
end

---Start or restart a loop execution for a request
---@param req RestRequest
function M.start_loop(req)
  local bufnr = req.bufnr
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    bufnr = vim.api.nvim_get_current_buf()
  end

  -- Stop any existing loop on this buffer
  M.stop_loop(bufnr)

  local loop_cfg = req.loop or { interval_ms = 2000, max_count = 10, raw_interval = "2s" }
  local max_count = loop_cfg.max_count or 10
  local interval_ms = loop_cfg.interval_ms or 2000
  local raw_interval = loop_cfg.raw_interval or (tostring(interval_ms / 1000) .. "s")

  ---@type RestLoopState
  local state = {
    req = req,
    iter = 0,
    max_count = max_count,
    interval_ms = interval_ms,
    raw_interval = raw_interval,
    records = {},
    timer = nil,
    is_running = true,
    start_hrtime = vim.uv.hrtime(),
    stats = { min_ms = 0, max_ms = 0, avg_ms = 0, total_duration_ms = 0 },
  }

  M._active_loops[bufnr] = state

  local mark_line = req.delimiter_line - 1
  local executor = require("super-rest-master.executor")

  local function step()
    if not state.is_running then return end

    state.iter = state.iter + 1
    local cur_iter = state.iter

    -- Update badge to running state
    local badge_text = string.format("⟳ Loop [%d/%d] running...", cur_iter, state.max_count)
    extmarks.set_running(bufnr, mark_line, req.slug)

    executor.execute_pipeline(req, function(res, assertion_res)
      if not state.is_running then return end

      local time_str = os.date("%H:%M:%S")
      local record = {
        iteration = cur_iter,
        timestamp = time_str,
        duration_ms = res.timing.total_ms,
        status = res.status,
        status_text = res.status_text,
        size_bytes = res.size_bytes,
        assertions = assertion_res,
        res = res,
      }

      table.insert(state.records, record)
      state.stats = calculate_stats(state.records)

      -- Check if more iterations remain
      if cur_iter < state.max_count and state.is_running then
        -- Update badge for waiting next interval
        extmarks.set_loop_progress(bufnr, mark_line, req.slug, cur_iter, state.max_count, res.status, res.timing.total_ms, state.raw_interval)

        -- Progressive render into workbench
        workbench.render_loop(state, function()
          M.stop_loop(bufnr)
        end)

        -- Schedule next run
        state.timer = vim.uv.new_timer()
        state.timer:start(state.interval_ms, 0, vim.schedule_wrap(function()
          if state.timer then
            state.timer:stop()
            state.timer:close()
            state.timer = nil
          end
          step()
        end))
      else
        -- Completed all iterations
        state.is_running = false
        if state.timer then
          state.timer:stop()
          state.timer:close()
          state.timer = nil
        end

        -- Final badge
        extmarks.set_loop_complete(bufnr, mark_line, req.slug, state.max_count, state.stats.avg_ms)

        -- Final render into workbench
        workbench.render_loop(state, function()
          M.start_loop(req)
        end)

        vim.notify(
          string.format("super-rest-master: ✔ Completed loop [%s] (%d/%d runs, avg: %dms)", req.slug, #state.records, state.max_count, state.stats.avg_ms),
          vim.log.levels.INFO
        )
      end
    end)
  end

  vim.notify(
    string.format("super-rest-master: Starting @loop [%s] (running %d times every %s)...", req.slug, max_count, raw_interval),
    vim.log.levels.INFO
  )
  step()
end

---Stop any active loop running on a buffer
---@param bufnr? integer
function M.stop_loop(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local state = M._active_loops[bufnr]

  if state then
    state.is_running = false
    if state.timer then
      pcall(function()
        state.timer:stop()
        state.timer:close()
      end)
      state.timer = nil
    end

    local mark_line = state.req.delimiter_line - 1
    extmarks.set_loop_stopped(bufnr, mark_line, state.req.slug, #state.records, state.max_count)

    workbench.render_loop(state, function()
      M.start_loop(state.req)
    end)

    M._active_loops[bufnr] = nil
    vim.notify(string.format("super-rest-master: ⏹ Stopped loop [%s] at iteration %d/%d", state.req.slug, #state.records, state.max_count), vim.log.levels.WARN)
  end
end

---Check if a loop is currently active on a buffer
---@param bufnr integer
---@return boolean
function M.is_loop_active(bufnr)
  local state = M._active_loops[bufnr]
  return state ~= nil and state.is_running
end

return M
