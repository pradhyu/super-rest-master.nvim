local M = {}

M._watcher      = nil
M._reload_timer = nil

local COMMANDS = {
  "RestRun", "RestRunAll", "RestReload",
  "RestShowInheritance", "RestPickRequests",
  "RestPickHistory", "RestPickEnv",
}

---Unload all rest-master modules, re-register everything, report timing.
---@param verbose boolean Show each module as it clears
function M.reload(verbose)
  local start = vim.uv.hrtime()

  -- 1. Collect loaded modules
  local modules = {}
  for name in pairs(package.loaded) do
    if name:match("^rest%-master") then
      table.insert(modules, name)
    end
  end

  -- 2. Clear from require() cache
  for _, name in ipairs(modules) do
    package.loaded[name] = nil
    if verbose then
      vim.notify("  rest-master: cleared " .. name, vim.log.levels.DEBUG)
    end
  end

  -- 3. Delete own augroup only
  pcall(vim.api.nvim_del_augroup_by_name, "RestMaster")

  -- 4. Delete registered commands
  for _, cmd in ipairs(COMMANDS) do
    pcall(vim.api.nvim_del_user_command, cmd)
  end

  -- 5. Clear extmarks & delete orphan response buffers
  local ns_map = vim.api.nvim_get_namespaces()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local ft = vim.bo[buf].filetype
      local name = vim.api.nvim_buf_get_name(buf)
      if ft == "http" then
        for ns_name, ns_id in pairs(ns_map) do
          if ns_name:match("^rest%-master") then
            vim.api.nvim_buf_clear_namespace(buf, ns_id, 0, -1)
          end
        end
      elseif ft == "rest_master_response" and not name:match("%[REST Response%]$") then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
  end

  -- 6. Re-require with stored config
  local cfg = _RestMasterLastConfig or {}
  local ok, err = pcall(require("rest-master").setup, cfg)
  if not ok then
    vim.notify("rest-master: reload FAILED — " .. tostring(err), vim.log.levels.ERROR)
    return
  end

  -- 7. Reload syntax in all open http buffers
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "http" then
      pcall(vim.api.nvim_buf_call, buf, function()
        vim.b.current_syntax = nil
        vim.cmd("syntax clear")
        vim.cmd("runtime! syntax/http.vim")
      end)
    end
  end

  local elapsed_ms = (vim.uv.hrtime() - start) / 1e6
  vim.notify(
    string.format("rest-master: reloaded %d modules in %.0fms", #modules, elapsed_ms),
    vim.log.levels.INFO
  )
end

---Start watching the plugin lua/ directory for changes and auto-reload on save.
---@param plugin_dir string Absolute path to the plugin root (where lua/ lives)
function M.start_watcher(plugin_dir)
  if M._watcher then
    M.stop_watcher()
  end

  local watch_path = plugin_dir .. "/lua"
  local handle = vim.uv.new_fs_event()
  if not handle then
    vim.notify("rest-master: could not create fs_event handle", vim.log.levels.WARN)
    return
  end

  local started, err = handle:start(watch_path, { recursive = true }, function(fs_err, filename, _events)
    if fs_err or not filename or not filename:match("%.lua$") then return end

    -- Debounce: cancel any pending reload, restart the 150ms timer
    if M._reload_timer then
      M._reload_timer:stop()
      M._reload_timer = nil
    end
    M._reload_timer = vim.defer_fn(function()
      vim.schedule(function()
        -- Require fresh copy of dev module since we just wiped package.loaded
        local dev_ok, dev = pcall(require, "rest-master.dev")
        if dev_ok then
          dev.reload(false)
        end
      end)
    end, 150)
  end)

  if not started then
    vim.notify("rest-master: watcher failed to start — " .. tostring(err), vim.log.levels.WARN)
    handle:close()
    return
  end

  M._watcher = handle
end

---Stop the file watcher and any pending reload timer.
function M.stop_watcher()
  if M._reload_timer then
    M._reload_timer:stop()
    M._reload_timer = nil
  end
  if M._watcher then
    M._watcher:stop()
    M._watcher:close()
    M._watcher = nil
  end
end

return M
