local client_mod = require("super-rest-master.script.client")

local M = {}

---Run a Lua pre-script chunk before request execution
---@param script_code string
---@param req RestRequest
---@return boolean ok, string|nil error
function M.run_pre_script(script_code, req)
  if not script_code or script_code:gsub("%s+", "") == "" then
    return true, nil
  end

  local client = client_mod.create_client(req, nil)
  local env = setmetatable({
    request = {
      method = req.method,
      url = req.url,
      headers = req.headers,
      body = req.body,
      slug = req.slug,
    },
    client = client,
    vim = vim,
    os = os,
    string = string,
    table = table,
    math = math,
    tostring = tostring,
    tonumber = tonumber,
    type = type,
    pairs = pairs,
    ipairs = ipairs,
    print = print,
  }, { __index = _G })

  local fn, load_err = loadstring(script_code)
  if not fn then
    return false, "Pre-script compile error: " .. tostring(load_err)
  end

  setfenv(fn, env)
  local ok, run_err = pcall(fn)
  if not ok then
    return false, "Pre-script runtime error: " .. tostring(run_err)
  end

  -- Apply mutated request fields back
  if env.request then
    req.method = env.request.method or req.method
    req.url = env.request.url or req.url
    req.headers = env.request.headers or req.headers
    req.body = env.request.body or req.body
  end

  return true, nil
end

---Run a Lua post-script chunk after response arrives
---@param script_code string
---@param req RestRequest
---@param res RestResponse
---@return boolean ok, string|nil error
function M.run_post_script(script_code, req, res)
  if not script_code or script_code:gsub("%s+", "") == "" then
    return true, nil
  end

  local client = client_mod.create_client(req, res)

  -- Decode response body if JSON for convenient property access (response.body.token)
  local body_obj = res.body
  if res.is_json then
    pcall(function() body_obj = vim.json.decode(res.body) end)
  end

  local env = setmetatable({
    request = {
      method = req.method,
      url = req.url,
      headers = req.headers,
      body = req.body,
      slug = req.slug,
    },
    response = {
      status = res.status,
      status_text = res.status_text,
      http_version = res.http_version,
      headers = res.headers,
      body = body_obj,
      raw_body = res.body,
      timing = res.timing,
    },
    client = client,
    vim = vim,
    os = os,
    string = string,
    table = table,
    math = math,
    tostring = tostring,
    tonumber = tonumber,
    type = type,
    pairs = pairs,
    ipairs = ipairs,
    print = print,
  }, { __index = _G })

  local fn, load_err = loadstring(script_code)
  if not fn then
    return false, "Post-script compile error: " .. tostring(load_err)
  end

  setfenv(fn, env)
  local ok, run_err = pcall(fn)
  if not ok then
    return false, "Post-script runtime error: " .. tostring(run_err)
  end

  return true, nil
end

return M
