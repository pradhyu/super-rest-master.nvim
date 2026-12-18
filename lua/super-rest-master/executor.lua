local req_parser = require("super-rest-master.parser.request")
local curl_exec  = require("super-rest-master.executor.curl")
local extmarks   = require("super-rest-master.ui.extmarks")
local workbench  = require("super-rest-master.ui.workbench")
local highlight  = require("super-rest-master.ui.highlight")
local history    = require("super-rest-master.executor.history")
local test_exec  = require("super-rest-master.test.runner")
local script_mod = require("super-rest-master.script.runner")

local M = {}

---Find request by slug in buffer
---@param bufnr integer
---@param slug string
---@return RestRequest|nil
local function find_request_by_slug(bufnr, slug)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    if line:match("^###") then
      local s = line:gsub("^###%s*", ""):gsub("%s+$", "")
      if s == slug then
        local req, _ = req_parser.get_request_at_cursor(bufnr, i + 1)
        return req
      end
    end
  end
  return nil
end

---Execute dependencies defined by # @needs
---@param req RestRequest
---@param callback fun()
local function resolve_dependencies(req, callback)
  if not req.needs or #req.needs == 0 then
    callback()
    return
  end

  local buf_name = vim.api.nvim_buf_get_name(req.bufnr)
  local missing_deps = {}

  for _, dep_slug in ipairs(req.needs) do
    local latest = history.get_latest(buf_name, dep_slug)
    if not latest then
      table.insert(missing_deps, dep_slug)
    end
  end

  if #missing_deps == 0 then
    callback()
    return
  end

  local dep_idx = 1
  local function run_next_dep()
    if dep_idx > #missing_deps then
      callback()
      return
    end

    local dep_slug = missing_deps[dep_idx]
    dep_idx = dep_idx + 1

    local dep_req = find_request_by_slug(req.bufnr, dep_slug)
    if dep_req then
      vim.notify("super-rest-master: Auto-executing dependency [" .. dep_slug .. "]...", vim.log.levels.INFO)
      M.execute_pipeline(dep_req, function()
        run_next_dep()
      end)
    else
      vim.notify("super-rest-master: Warning: Dependency [" .. dep_slug .. "] not found in buffer", vim.log.levels.WARN)
      run_next_dep()
    end
  end

  run_next_dep()
end

---Execute a single parsed request with pre-script -> curl -> post-script -> assertions pipeline
---@param req RestRequest
---@param callback fun(res: RestResponse, assertion_res: table)
function M.execute_pipeline(req, callback)
  resolve_dependencies(req, function()
    -- 1. Pre-script execution
    if req.pre_script then
      local pre_ok, pre_err = script_mod.run_pre_script(req.pre_script, req)
      if not pre_ok then
        vim.notify("super-rest-master: " .. tostring(pre_err), vim.log.levels.WARN)
      end
    end

    -- 2. Async curl execution
    curl_exec.execute(req, function(res)
      -- 3. Post-script execution
      if req.post_script then
        local post_ok, post_err = script_mod.run_post_script(req.post_script, req, res)
        if not post_ok then
          vim.notify("super-rest-master: " .. tostring(post_err), vim.log.levels.WARN)
        end
      end

      -- 4. Test Assertions
      local assertion_res = { all_passed = true, results = {} }
      if req.assertions and #req.assertions > 0 then
        assertion_res = test_exec.run_all(req.bufnr, req.assertions, res)
      end

      -- 5. History saving
      pcall(history.save_run, req, res)

      callback(res, assertion_res)
    end)
  end)
end

---Run the HTTP request at current cursor position (or starts loop if @loop directive present)
function M.run_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cursor_lnum = cursor[1]

  local req, err = req_parser.get_request_at_cursor(bufnr, cursor_lnum)
  if not req then
    vim.notify("super-rest-master: " .. (err or "No request found at cursor"), vim.log.levels.WARN)
    return
  end

  -- If @loop is defined on this request, execute via loop engine
  if req.loop then
    require("super-rest-master.executor.loop").start_loop(req)
    return
  end

  local cfg = require("super-rest-master")._config or {}
  if cfg.ui and cfg.ui.flash_on_run then
    highlight.flash_block(bufnr, req.start_line, req.end_line, 250)
  end

  local mark_line = req.delimiter_line - 1
  extmarks.set_running(bufnr, mark_line, req.slug)

  M.execute_pipeline(req, function(res, assertion_res)
    if not res.ok and res.status == 0 then
      extmarks.set_error(bufnr, mark_line, req.slug, res.status, res.error or "Network Error")
    elseif not assertion_res.all_passed then
      extmarks.set_error(bufnr, mark_line, req.slug, res.status, "Assertion Failed")
    else
      extmarks.set_result(bufnr, mark_line, req.slug, res.status, res.timing.total_ms, res.size_bytes)
    end

    workbench.render(req, res, function()
      M.run_at_cursor()
    end, assertion_res)
  end)
end

---Run the request at cursor in loop mode explicitly (with optional interval / max overrides)
---@param interval_str? string e.g. "2s", "500ms"
---@param max_count? integer default 10
function M.run_loop_at_cursor(interval_str, max_count)
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cursor_lnum = cursor[1]

  local req, err = req_parser.get_request_at_cursor(bufnr, cursor_lnum)
  if not req then
    vim.notify("super-rest-master: " .. (err or "No request found at cursor"), vim.log.levels.WARN)
    return
  end

  -- Override or create loop config
  if not req.loop then
    req.loop = {
      interval_ms = 2000,
      max_count = max_count or 10,
      raw_interval = interval_str or "2s",
    }
  end

  if interval_str and interval_str ~= "" then
    local num, unit = interval_str:match("^([%d%.]+)%s*([a-zA-Z]*)$")
    local n = tonumber(num) or 2
    unit = (unit or ""):lower()
    if unit == "ms" then
      req.loop.interval_ms = math.max(math.floor(n), 10)
    elseif unit == "m" or unit == "min" then
      req.loop.interval_ms = math.max(math.floor(n * 60000), 10)
    else
      req.loop.interval_ms = math.max(math.floor(n * 1000), 10)
    end
    req.loop.raw_interval = interval_str
  end

  if max_count and max_count > 0 then
    req.loop.max_count = max_count
  end

  require("super-rest-master.executor.loop").start_loop(req)
end

---Stop any active loop running on the current buffer
function M.stop_loop()
  local bufnr = vim.api.nvim_get_current_buf()
  require("super-rest-master.executor.loop").stop_loop(bufnr)
end

---Run all requests in the buffer sequentially and display all responses in the workbench
function M.run_all()
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  -- Find all request delimiter lines
  local req_lines = {}
  for i, line in ipairs(lines) do
    if line:match("^###") or (i == 1 and not line:match("^#") and (line:match("^[A-Z]+%s+") or line:match("^https?://"))) then
      table.insert(req_lines, i)
    end
  end

  if #req_lines == 0 then
    vim.notify("super-rest-master: No requests found in buffer", vim.log.levels.WARN)
    return
  end

  local start_time = vim.uv.hrtime()
  local results = {}
  local idx = 1

  local function run_next()
    if idx > #req_lines then
      local total_duration_ms = math.floor(((vim.uv.hrtime() - start_time) / 1e6) + 0.5)
      workbench.render_all(results, total_duration_ms, function()
        M.run_all()
      end)
      vim.notify(
        string.format("super-rest-master: Completed all %d requests in %dms", #results, total_duration_ms),
        vim.log.levels.INFO
      )
      return
    end

    local lnum = req_lines[idx]
    idx = idx + 1

    local req, err = req_parser.get_request_at_cursor(bufnr, lnum)
    if not req then
      run_next()
      return
    end

    local mark_line = req.delimiter_line - 1
    extmarks.set_running(bufnr, mark_line, req.slug)

    M.execute_pipeline(req, function(res, assertion_res)
      if not res.ok and res.status == 0 then
        extmarks.set_error(bufnr, mark_line, req.slug, res.status, res.error or "Network Error")
      elseif not assertion_res.all_passed then
        extmarks.set_error(bufnr, mark_line, req.slug, res.status, "Assertion Failed")
      else
        extmarks.set_result(bufnr, mark_line, req.slug, res.status, res.timing.total_ms, res.size_bytes)
      end

      table.insert(results, {
        req = req,
        res = res,
        assertions = assertion_res,
      })

      run_next()
    end)
  end

  run_next()
end

---Run batch test suite across all .http files in a directory and populate Quickfix list on failures
---@param dir_path? string Directory path to scan (defaults to current buffer's directory or cwd)
function M.test_directory(dir_path)
  local current_buf = vim.api.nvim_get_current_buf()
  local buf_name = vim.api.nvim_buf_get_name(current_buf)

  if not dir_path or dir_path == "" then
    dir_path = buf_name ~= "" and vim.fs.dirname(buf_name) or vim.fn.getcwd()
  end

  dir_path = vim.fs.normalize(dir_path)

  local http_files = vim.fs.find(function(name)
    return (name:match("%.http$") or name:match("%.rest$")) and not name:match("^_base%.http$")
  end, {
    path = dir_path,
    type = "file",
    limit = 100,
  })

  if #http_files == 0 then
    vim.notify("super-rest-master: No .http test files found in " .. dir_path, vim.log.levels.WARN)
    return
  end

  local all_assertions = 0
  local failed_assertions = 0
  local qf_list = {}
  local start_time = vim.uv.hrtime()

  local file_idx = 1

  local function process_file()
    if file_idx > #http_files then
      local total_ms = math.floor(((vim.uv.hrtime() - start_time) / 1e6) + 0.5)

      if #qf_list > 0 then
        vim.fn.setqflist(qf_list, "r")
        vim.cmd("copen")
        vim.notify(
          string.format("super-rest-master: ✖ Batch tests finished: %d failed of %d assertions (%dms)", failed_assertions, all_assertions, total_ms),
          vim.log.levels.ERROR
        )
      else
        vim.fn.setqflist({}, "r")
        vim.cmd("cclose")
        vim.notify(
          string.format("super-rest-master: ✔ All %d assertions passed across %d test files (%dms)", all_assertions, #http_files, total_ms),
          vim.log.levels.INFO
        )
      end
      return
    end

    local file_path = http_files[file_idx]
    file_idx = file_idx + 1

    local file_buf = vim.fn.bufadd(file_path)
    vim.fn.bufload(file_buf)

    local lines = vim.api.nvim_buf_get_lines(file_buf, 0, -1, false)
    local req_delims = {}
    for i, line in ipairs(lines) do
      if line:match("^###") then
        table.insert(req_delims, i)
      end
    end

    local r_idx = 1
    local function run_file_req()
      if r_idx > #req_delims then
        process_file()
        return
      end

      local delim_line = req_delims[r_idx]
      r_idx = r_idx + 1

      local req, _ = req_parser.get_request_at_cursor(file_buf, delim_line)
      if not req then
        run_file_req()
        return
      end

      M.execute_pipeline(req, function(res, assertion_res)
        if assertion_res and assertion_res.results then
          for _, a in ipairs(assertion_res.results) do
            all_assertions = all_assertions + 1
            if not a.passed then
              failed_assertions = failed_assertions + 1
              table.insert(qf_list, {
                filename = file_path,
                lnum = a.lnum or delim_line,
                col = 1,
                text = string.format("[%s] ✖ %s — %s", req.slug, a.expr, a.message),
                type = "E",
              })
            end
          end
        end
        run_file_req()
      end)
    end

    run_file_req()
  end

  process_file()
end

return M
