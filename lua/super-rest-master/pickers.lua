local history_mod = require("super-rest-master.executor.history")

local M = {}

---Navigate to a file and line number, reusing existing windows if open
---@param file string
---@param lnum integer
local function navigate_to_file_and_line(file, lnum)
  local full_path = vim.fs.normalize(file)
  local target_buf = vim.fn.bufnr(full_path)

  if target_buf ~= -1 and vim.api.nvim_buf_is_valid(target_buf) then
    local target_win = vim.fn.bufwinid(target_buf)
    if target_win ~= -1 and vim.api.nvim_win_is_valid(target_win) then
      vim.api.nvim_set_current_win(target_win)
      pcall(vim.api.nvim_win_set_cursor, target_win, { lnum, 0 })
      return
    end
  end

  -- Check if any window is already displaying this file
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) then
      local b = vim.api.nvim_win_get_buf(win)
      if vim.api.nvim_buf_is_valid(b) and vim.fs.normalize(vim.api.nvim_buf_get_name(b)) == full_path then
        vim.api.nvim_set_current_win(win)
        pcall(vim.api.nvim_win_set_cursor, win, { lnum, 0 })
        return
      end
    end
  end

  -- Open file in current window
  vim.cmd("edit " .. vim.fn.fnameescape(full_path))
  pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
end

---Find the active .http buffer name from current window or tabpage
---@return string, string|nil
local function find_active_http_buf()
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_bufname = vim.api.nvim_buf_get_name(cur_buf)

  if cur_bufname ~= "" and (cur_bufname:match("%.http$") or cur_bufname:match("%.rest$")) then
    local stem = vim.fn.fnamemodify(cur_bufname, ":t:r")
    return cur_bufname, stem
  end

  -- Check workbench _last_req
  local ok, wb = pcall(require, "super-rest-master.ui.workbench")
  if ok and wb._last_req and wb._last_req.buf_name and wb._last_req.buf_name ~= "" then
    local stem = vim.fn.fnamemodify(wb._last_req.buf_name, ":t:r")
    return wb._last_req.buf_name, stem
  end

  -- Search tabpage windows
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) then
      local b = vim.api.nvim_win_get_buf(win)
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and (name:match("%.http$") or name:match("%.rest$")) then
        local stem = vim.fn.fnamemodify(name, ":t:r")
        return name, stem
      end
    end
  end

  return cur_bufname, (cur_bufname ~= "" and vim.fn.fnamemodify(cur_bufname, ":t:r") or nil)
end

---Collect all requests across all .http and .rest files in the current workspace
---@return table[]
function M.collect_all_requests()
  local hist_root = history_mod.get_history_dir("")
  local project_root = vim.fs.dirname(hist_root)

  local files = vim.fs.find(function(name)
    return (name:match("%.http$") or name:match("%.rest$")) and not name:match("^_base%.http$")
  end, {
    path = project_root,
    limit = 100,
    type = "file",
  })

  local items = {}

  for _, file in ipairs(files) do
    local rel_file = vim.fn.fnamemodify(file, ":.")
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok and lines then
      for i, line in ipairs(lines) do
        if line:match("^###") then
          local slug = line:gsub("^###%s*", ""):gsub("%s+$", "")
          if slug == "" then slug = "request" end

          local method = "GET"
          local url = ""
          for j = i + 1, math.min(i + 8, #lines) do
            local next_l = lines[j]:gsub("^%s+", ""):gsub("%s+$", "")
            if next_l:match("^[A-Z]+%s+") or next_l:match("^https?://") or next_l:match("^@[%w_]+%S*") then
              local m, u = next_l:match("^([A-Z]+)%s+(.+)$")
              if m and u then
                method = m
                url = u
              else
                url = next_l
              end
              break
            elseif next_l:match("^###") then
              break
            end
          end

          table.insert(items, {
            slug = slug,
            method = method,
            url = url,
            file = file,
            rel_file = rel_file,
            lnum = i,
          })
        end
      end
    end
  end

  return items
end

---Pick requests in collection (Telescope or vim.ui.select)
function M.pick_requests()
  local items = M.collect_all_requests()
  if #items == 0 then
    vim.notify("super-rest-master: No requests found in current project", vim.log.levels.WARN)
    return
  end

  local ok, telescope = pcall(require, "telescope.builtin")
  local pickers_ok, pickers = pcall(require, "telescope.pickers")
  local finders_ok, finders = pcall(require, "telescope.finders")
  local conf_ok, conf       = pcall(require, "telescope.config")

  if ok and pickers_ok and finders_ok and conf_ok then
    pickers.new({}, {
      prompt_title = "REST Requests",
      finder = finders.new_table({
        results = items,
        entry_maker = function(entry)
          local display = string.format("%-6s %-30s %s:%d", entry.method, entry.slug, entry.rel_file, entry.lnum)
          return {
            value = entry,
            display = display,
            ordinal = string.format("%s %s %s %s", entry.slug, entry.method, entry.url, entry.rel_file),
            path = entry.file,
            lnum = entry.lnum,
          }
        end,
      }),
      sorter = conf.values.generic_sorter({}),
      previewer = conf.values.qflist_previewer({}),
      attach_mappings = function(prompt_bufnr, map)
        local actions = require("telescope.actions")
        local action_state = require("telescope.actions.state")
        actions.select_default:replace(function()
          actions.close(prompt_bufnr)
          local selection = action_state.get_selected_entry()
          if selection and selection.value then
            navigate_to_file_and_line(selection.value.file, selection.value.lnum)
          end
        end)
        return true
      end,
    }):find()
  else
    -- Fallback to vim.ui.select
    vim.ui.select(items, {
      prompt = "Select REST Request › ",
      format_item = function(item)
        return string.format("%-6s %-25s (%s:%d)", item.method, item.slug, item.rel_file, item.lnum)
      end,
    }, function(choice)
      if choice then
        navigate_to_file_and_line(choice.file, choice.lnum)
      end
    end)
  end
end

---Pick past runs specifically for a slug or file
---@param buf_name string
---@param slug? string
function M.pick_slug_history(buf_name, slug)
  local runs = history_mod.list_runs(buf_name, slug)
  if #runs == 0 then
    -- Fallback to whole file history
    M.pick_history(true)
    return
  end

  local records = {}
  for _, dec in ipairs(runs) do
    if dec.request and dec.response then
      table.insert(records, {
        timestamp = dec.timestamp or "run",
        slug = dec.request.slug or (slug or "request"),
        method = dec.request.method or "GET",
        url = dec.request.url or "",
        status = dec.response.status or 0,
        status_text = dec.response.status_text or "",
        timing = dec.response.timing and dec.response.timing.total_ms or 0,
        data = dec,
      })
    end
  end

  table.sort(records, function(a, b) return a.timestamp > b.timestamp end)

  local prompt_title = string.format("Run History [%s] › ", slug or "request")

  vim.ui.select(records, {
    prompt = prompt_title,
    format_item = function(item)
      local icon = item.status >= 200 and item.status < 400 and "✔" or "✖"
      return string.format("%s %d %-5s %-18s • %dms • %s", icon, item.status, item.method, item.slug, item.timing, item.timestamp)
    end,
  }, function(choice)
    if choice and choice.data then
      local workbench = require("super-rest-master.ui.workbench")
      local req = choice.data.request
      local res = choice.data.response
      local assertions = choice.data.assertions
      workbench.render(req, res, function()
        require("super-rest-master.executor").run_at_cursor()
      end, assertions)
      vim.notify(string.format("Loaded run: %s %s [%s]", choice.method, choice.slug, choice.timestamp), vim.log.levels.INFO)
    end
  end)
end

---Step to previous (-1) or next (+1) run in history for current slug
---@param step integer -1 for older run, +1 for newer run
function M.step_history(step)
  local wb = require("super-rest-master.ui.workbench")
  local slug = wb.get_slug_at_workbench_cursor()
  local buf_name = wb._last_req and wb._last_req.buf_name or ""
  local runs = history_mod.list_runs(buf_name, slug)
  if #runs <= 1 then
    vim.notify("super-rest-master: No other historical runs recorded for " .. (slug or "request"), vim.log.levels.INFO)
    return
  end

  local cur_ts = wb._last_res and wb._last_res.timestamp or (wb._last_req and wb._last_req.timestamp)
  local cur_idx = #runs
  for i, r in ipairs(runs) do
    if r.timestamp == cur_ts then
      cur_idx = i
      break
    end
  end

  local next_idx = cur_idx + step
  if next_idx < 1 then
    vim.notify("super-rest-master: Already at oldest recorded run (" .. runs[1].timestamp .. ")", vim.log.levels.INFO)
    return
  elseif next_idx > #runs then
    vim.notify("super-rest-master: Already at newest recorded run (" .. runs[#runs].timestamp .. ")", vim.log.levels.INFO)
    return
  end

  local chosen = runs[next_idx]
  wb.render(chosen.request, chosen.response, function()
    require("super-rest-master.executor").run_at_cursor()
  end, chosen.assertions)
  vim.notify(string.format("Showing history run [%d/%d]: %s", next_idx, #runs, chosen.timestamp), vim.log.levels.INFO)
end

---Pick past runs from request history (.rest-history/)
---@param file_only? boolean When true, only show history for the active buffer's file
function M.pick_history(file_only)
  local active_bufname, active_stem = find_active_http_buf()
  local hist_root = history_mod.get_history_dir(active_bufname)

  if vim.fn.isdirectory(hist_root) == 0 then
    vim.notify("super-rest-master: No history directory found at " .. hist_root, vim.log.levels.WARN)
    return
  end

  local target_dir = hist_root
  if file_only and active_stem and active_stem ~= "" then
    local stem_dir = hist_root .. "/" .. active_stem
    if vim.fn.isdirectory(stem_dir) == 1 then
      target_dir = stem_dir
    end
  end

  local history_files = vim.fs.find(function(name)
    return name:match("%.json$") and name ~= "latest.json" and name ~= "response.json"
  end, { path = target_dir, limit = 150, type = "file" })

  -- If file-specific search found nothing, fallback to project-wide history
  if #history_files == 0 and file_only then
    target_dir = hist_root
    history_files = vim.fs.find(function(name)
      return name:match("%.json$") and name ~= "latest.json" and name ~= "response.json"
    end, { path = target_dir, limit = 150, type = "file" })
  end

  if #history_files == 0 then
    vim.notify("super-rest-master: No history records found in " .. hist_root, vim.log.levels.WARN)
    return
  end

  local records = {}
  for _, path in ipairs(history_files) do
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok and lines and #lines > 0 then
      local raw = table.concat(lines, "\n")
      local dec_ok, dec = pcall(vim.json.decode, raw)
      if dec_ok and type(dec) == "table" and dec.request and dec.response then
        local rel_path = vim.fn.fnamemodify(path, ":.")
        local stem = rel_path:match("%.rest%-history/([^/]+)/") or ""

        table.insert(records, {
          path = path,
          timestamp = dec.timestamp or vim.fn.fnamemodify(path, ":t:r"),
          slug = dec.request.slug or "req",
          method = dec.request.method or "GET",
          url = dec.request.url or "",
          status = dec.response.status or 0,
          status_text = dec.response.status_text or "",
          timing = dec.response.timing and dec.response.timing.total_ms or 0,
          stem = stem,
          data = dec,
        })
      end
    end
  end

  table.sort(records, function(a, b) return a.timestamp > b.timestamp end)

  local prompt_title = (file_only and active_stem and active_stem ~= "")
    and string.format("REST History (%s.http) › ", active_stem)
    or "REST Project History › "

  vim.ui.select(records, {
    prompt = prompt_title,
    format_item = function(item)
      local icon = item.status >= 200 and item.status < 400 and "✔" or "✖"
      local stem_tag = item.stem ~= "" and (" [" .. item.stem .. "]") or ""
      return string.format("%s %-3d %-5s %-20s %-8s %s (%s)", icon, item.status, item.method, item.slug, tostring(item.timing) .. "ms", stem_tag, item.timestamp)
    end,
  }, function(choice)
    if choice and choice.data then
      local workbench = require("super-rest-master.ui.workbench")
      local req = choice.data.request
      local res = choice.data.response
      local assertions = choice.data.assertions
      workbench.render(req, res, function()
        require("super-rest-master.executor").run_at_cursor()
      end, assertions)
      vim.notify(string.format("super-rest-master: Loaded run [%s] from %s", choice.slug, choice.timestamp), vim.log.levels.INFO)
    end
  end)
end

---Pick active environment from http-client.env.json
function M.pick_env()
  local cfg = require("super-rest-master")._config or {}
  local envs = {}

  for _, fname in ipairs(cfg.env and cfg.env.files or { "http-client.env.json" }) do
    if fname:match("env%.json$") then
      local path = vim.fs.find(fname, { upward = true, path = vim.fn.getcwd() })[1]
      if path then
        local ok, lines = pcall(vim.fn.readfile, path)
        if ok and lines then
          local raw = table.concat(lines, "\n")
          local decoded_ok, decoded = pcall(vim.json.decode, raw)
          if decoded_ok and type(decoded) == "table" then
            for name in pairs(decoded) do
              table.insert(envs, name)
            end
            table.sort(envs)
          end
        end
        break
      end
    end
  end

  if #envs == 0 then
    envs = { (cfg.env and cfg.env.default) or "development" }
  end

  vim.ui.select(envs, {
    prompt = "Select REST Environment › ",
    format_item = function(item)
      return item == (cfg.env and cfg.env.default) and (item .. " (current)") or item
    end,
  }, function(choice)
    if choice then
      require("super-rest-master.env").set_active_env(choice)
      vim.notify("REST Environment switched to: " .. choice, vim.log.levels.INFO)
    end
  end)
end

return M
