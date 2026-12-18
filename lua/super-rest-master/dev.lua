local M = {}

M._watcher      = nil
M._reload_timer = nil

local COMMANDS = {
  "RestRun",
  "RestRunAll",
  "RestReload",
  "RestShowInheritance",
  "RestPickRequests",
  "RestPickHistory",
  "RestFileHistory",
  "RestPickEnv",
  "RestPasteCurl",
  "RestTestDir",
  "RestHistoryClear",
  "RestToggle",
  "RestLoop",
  "RestStop",
  "RestOpenFile",
}

local function get_plugin_dir()
  local source = debug.getinfo(1, "S").source
  if source:sub(1, 1) == "@" then
    source = source:sub(2)
  end
  local dev_dir = vim.fs.dirname(source)
  local lua_dir = vim.fs.dirname(dev_dir)
  return vim.fs.dirname(lua_dir)
end

---Unload all super-rest-master modules, re-register everything, report timing.
---@param verbose? boolean Show each module as it clears
function M.reload(verbose)
  local start = vim.uv.hrtime()

  -- 1. Collect loaded modules
  local modules = {}
  for name in pairs(package.loaded) do
    if name:match("^super%-rest%-master") then
      table.insert(modules, name)
    end
  end

  -- 2. Clear from require() cache
  for _, name in ipairs(modules) do
    package.loaded[name] = nil
    if verbose then
      vim.notify("  super-rest-master: cleared " .. name, vim.log.levels.DEBUG)
    end
  end

  -- 3. Delete own augroup only
  pcall(vim.api.nvim_del_augroup_by_name, "SuperRestMaster")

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
          if ns_name:match("^super%-rest%-master") then
            vim.api.nvim_buf_clear_namespace(buf, ns_id, 0, -1)
          end
        end
      elseif ft == "super_rest_master_response" and not name:match("%[REST Response%]$") then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
  end

  -- 6. Re-require with stored config
  local cfg = _SuperRestMasterLastConfig or {}
  local ok, super_rest_master = pcall(require, "super-rest-master")
  if not ok then
    vim.notify("super-rest-master: reload FAILED — " .. tostring(super_rest_master), vim.log.levels.ERROR)
    return
  end
  local setup_ok, setup_err = pcall(super_rest_master.setup, cfg)
  if not setup_ok then
    vim.notify("super-rest-master: reload setup FAILED — " .. tostring(setup_err), vim.log.levels.ERROR)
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
  local notify = true
  if cfg.dev and cfg.dev.notify_on_reload == false then
    notify = false
  end
  if notify then
    vim.notify(
      string.format("super-rest-master: reloaded %d modules in %.0fms", #modules, elapsed_ms),
      vim.log.levels.INFO
    )
  end
end

---Start watching the plugin lua/ directory for changes and auto-reload on save.
---@param plugin_dir? string Absolute path to the plugin root (where lua/ lives)
function M.start_watcher(plugin_dir)
  if _SuperRestMasterWatcher or M._watcher then
    M.stop_watcher()
  end

  plugin_dir = plugin_dir or get_plugin_dir()
  if not plugin_dir or plugin_dir == "" or plugin_dir == "." then
    return
  end

  local watch_path = plugin_dir .. "/lua"
  local handle = vim.uv.new_fs_event()
  if not handle then
    vim.notify("super-rest-master: could not create fs_event handle", vim.log.levels.WARN)
    return
  end

  local started, err = handle:start(watch_path, { recursive = true }, function(fs_err, filename, _events)
    if fs_err or not filename or not filename:match("%.lua$") then return end

    -- Debounce: cancel any pending reload, restart the 150ms timer
    if _SuperRestMasterReloadTimer then
      _SuperRestMasterReloadTimer:stop()
      _SuperRestMasterReloadTimer:close()
      _SuperRestMasterReloadTimer = nil
    end
    if M._reload_timer then
      M._reload_timer:stop()
      M._reload_timer = nil
    end
    M._reload_timer = vim.defer_fn(function()
      vim.schedule(function()
        -- Require fresh copy of dev module since we just wiped package.loaded
        local dev_ok, dev = pcall(require, "super-rest-master.dev")
        if dev_ok then
          dev.reload(false)
        end
      end)
    end, 150)
    _SuperRestMasterReloadTimer = M._reload_timer
  end)

  if not started then
    vim.notify("super-rest-master: watcher failed to start — " .. tostring(err), vim.log.levels.WARN)
    handle:close()
    return
  end

  M._watcher = handle
  _SuperRestMasterWatcher = handle
end

---Alias for start_watcher (called by setup() when dev.watch = true)
---@param plugin_dir? string
function M.watch(plugin_dir)
  return M.start_watcher(plugin_dir)
end

---Stop the file watcher and any pending reload timer.
function M.stop_watcher()
  if _SuperRestMasterReloadTimer then
    pcall(function()
      _SuperRestMasterReloadTimer:stop()
      _SuperRestMasterReloadTimer:close()
    end)
    _SuperRestMasterReloadTimer = nil
  end
  if M._reload_timer then
    pcall(function()
      M._reload_timer:stop()
    end)
    M._reload_timer = nil
  end
  if _SuperRestMasterWatcher then
    pcall(function()
      _SuperRestMasterWatcher:stop()
      _SuperRestMasterWatcher:close()
    end)
    _SuperRestMasterWatcher = nil
  end
  if M._watcher then
    pcall(function()
      M._watcher:stop()
      M._watcher:close()
    end)
    M._watcher = nil
  end
end

return M
