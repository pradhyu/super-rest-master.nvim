---@class SuperRestMasterConfig
---@field response SuperRestMasterResponseConfig
---@field env SuperRestMasterEnvConfig
---@field request SuperRestMasterRequestConfig
---@field history SuperRestMasterHistoryConfig
---@field ui SuperRestMasterUIConfig
---@field dev SuperRestMasterDevConfig

---@class SuperRestMasterResponseConfig
---@field view 'split_right'|'split_below'
---@field width number

---@class SuperRestMasterEnvConfig
---@field default string
---@field files string[]

---@class SuperRestMasterRequestConfig
---@field timeout number
---@field follow_redirects boolean
---@field insecure boolean

---@class SuperRestMasterHistoryConfig
---@field max_per_request number

---@class SuperRestMasterUIConfig
---@field highlight_active_block boolean|{ request: boolean, response: boolean } Highlight background of active block in request/response
---@field flash_on_run boolean Flash request block when executed
---@field sync_scroll boolean|{ request_to_response: boolean, response_to_request: boolean }

---@class SuperRestMasterDevConfig
---@field enabled boolean
---@field watch boolean
---@field notify_on_reload boolean
---@field verbose boolean

local M = {}

---@type SuperRestMasterConfig
M._config = {}

---@type SuperRestMasterConfig
local defaults = {
  response = {
    view = "split_right",
    width = 0.45,
  },
  env = {
    default = "development",
    files = { "http-client.env.json", ".env", ".env.local" },
  },
  request = {
    timeout = 30000,
    follow_redirects = true,
    insecure = false,
  },
  history = {
    max_per_request = 50,
  },
  ui = {
    highlight_active_block = {
      request = true,
      response = true,
    },
    flash_on_run = true,
    sync_scroll = {
      request_to_response = true,
      response_to_request = true,
    },
  },
  dev = {
    enabled = false,
    watch = false,
    notify_on_reload = true,
    verbose = false,
  },
}

---Check if active block highlight is enabled for a target ('request' or 'response')
---@param target 'request'|'response'
---@return boolean
function M.is_highlight_enabled(target)
  local cfg = M._config or {}
  local ui = cfg.ui or {}
  if ui.highlight_active_block == false then
    return false
  end
  if ui.highlight_active_block == true or ui.highlight_active_block == nil then
    return true
  end
  if type(ui.highlight_active_block) == "table" then
    return ui.highlight_active_block[target] ~= false
  end
  return true
end

---Check if sync_scroll is enabled for a given direction
---@param direction 'request_to_response'|'response_to_request'
---@return boolean
function M.is_sync_scroll_enabled(direction)
  local cfg = M._config or {}
  local ui = cfg.ui or {}
  if ui.sync_scroll == false then
    return false
  end
  if ui.sync_scroll == true or ui.sync_scroll == nil then
    return true
  end
  if type(ui.sync_scroll) == "table" then
    return ui.sync_scroll[direction] ~= false
  end
  return true
end

---@param opts? SuperRestMasterConfig
function M.setup(opts)
  M._config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

  -- Store globally for hot-reload to re-use the same config
  _SuperRestMasterLastConfig = M._config

  -- Setup subsystems
  require("super-rest-master.commands").setup()
  require("super-rest-master.autocmds").setup()
  require("super-rest-master.ui.highlight").setup_highlights()

  -- Dev mode file watcher
  if M._config.dev and M._config.dev.watch then
    require("super-rest-master.dev").watch()
  end
end

return M
