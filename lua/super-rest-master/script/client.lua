local M = {}

---Create a sandboxed `client` object for a request/response context
---@param req RestRequest
---@param res? RestResponse
---@return table
function M.create_client(req, res)
  local client = {
    env = {},
  }

  -- client.env.set(key, val)
  function client.env.set(key, val)
    local env_mod = require("super-rest-master.env")
    -- In-memory session env update
    local pickers = require("super-rest-master.pickers")
    pickers._session_env = pickers._session_env or {}
    pickers._session_env[key] = tostring(val)
  end

  -- client.env.get(key)
  function client.env.get(key)
    local pickers = require("super-rest-master.pickers")
    if pickers._session_env and pickers._session_env[key] ~= nil then
      return pickers._session_env[key]
    end
    local all = require("super-rest-master.env").get_all_vars(req.bufnr)
    return all[key]
  end

  -- client.env.clear(key)
  function client.env.clear(key)
    local pickers = require("super-rest-master.pickers")
    if pickers._session_env then
      pickers._session_env[key] = nil
    end
  end

  -- client.notify(msg)
  function client.notify(msg)
    vim.notify("super-rest-master script: " .. tostring(msg), vim.log.levels.INFO)
  end

  -- client.error(msg)
  function client.error(msg)
    vim.notify("super-rest-master script error: " .. tostring(msg), vim.log.levels.ERROR)
  end

  -- client.log(msg)
  function client.log(msg)
    print("super-rest-master script: " .. tostring(msg))
  end

  return client
end

return M
