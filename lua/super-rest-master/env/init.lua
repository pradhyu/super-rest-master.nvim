local M = {}

---Load key-value pairs from a .env or .env.local file
---@param path string
---@return table<string, string>
function M.load_env_file(path)
  local vars = {}
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return vars end

  for _, line in ipairs(lines) do
    line = line:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^#") then
      local key, val = line:match("^([%w_]+)%s*=%s*(.*)$")
      if key and val then
        -- Strip quotes if present
        val = val:gsub('^["\']', ""):gsub('["\']$', "")
        vars[key] = val
      end
    end
  end
  return vars
end

---Load environment variables from http-client.env.json
---@param path string
---@param env_name string
---@return table<string, string>
function M.load_env_json(path, env_name)
  local vars = {}
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return vars end

  local raw = table.concat(lines, "\n")
  local decode_ok, decoded = pcall(vim.json.decode, raw)
  if decode_ok and type(decoded) == "table" then
    local env_data = decoded[env_name] or decoded["development"] or {}
    for k, v in pairs(env_data) do
      vars[k] = tostring(v)
    end
  end
  return vars
end

---Get merged environment variables for a given buffer
---Cascade: OS environment -> http-client.env.json -> .env -> .env.local -> in-buffer @vars
---@param bufnr integer
---@param in_buffer_vars? table<string, string>
---@return table<string, string>
function M.get_all_vars(bufnr, in_buffer_vars)
  local cfg = require("super-rest-master")._config or {}
  local pickers = require("super-rest-master.pickers")
  local active_env = pickers._active_env or (cfg.env and cfg.env.default) or "development"

  local vars = {}

  -- 1. System environment variables
  for k, v in pairs(vim.fn.environ()) do
    vars[k] = v
  end

  -- Search upward for config files
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local dir = bufname ~= "" and vim.fs.dirname(bufname) or vim.fn.getcwd()

  -- 2. http-client.env.json
  local env_json_path = vim.fs.find("http-client.env.json", { upward = true, path = dir })[1]
  if env_json_path then
    local json_vars = M.load_env_json(env_json_path, active_env)
    for k, v in pairs(json_vars) do
      vars[k] = v
    end
  end

  -- 3. .env
  local env_path = vim.fs.find(".env", { upward = true, path = dir })[1]
  if env_path then
    local dotenv_vars = M.load_env_file(env_path)
    for k, v in pairs(dotenv_vars) do
      vars[k] = v
    end
  end

  -- 4. .env.local (takes precedence over .env)
  local env_local_path = vim.fs.find(".env.local", { upward = true, path = dir })[1]
  if env_local_path then
    local local_vars = M.load_env_file(env_local_path)
    for k, v in pairs(local_vars) do
      vars[k] = v
    end
  end

  -- 5. In-buffer variables (@var = value or @var = ${ENV_VAR:-default})
  if in_buffer_vars then
    for k, v in pairs(in_buffer_vars) do
      -- Interpolate in-buffer var value with already loaded env vars
      local interpolated_v = v:gsub("%${%s*([%w_%-%.]+)%s*(:%-[^}]*)%s*}", function(env_k, def_part)
        local def_val = def_part:match("^:%-(.*)$")
        if vars[env_k] and vars[env_k] ~= "" then
          return vars[env_k]
        elseif os.getenv(env_k) and os.getenv(env_k) ~= "" then
          return os.getenv(env_k)
        elseif def_val then
          return def_val
        end
        return "${" .. env_k .. def_part .. "}"
      end):gsub("%${%s*([%w_%-%.]+)%s*}", function(env_k)
        return vars[env_k] or os.getenv(env_k) or ("${" .. env_k .. "}")
      end):gsub("{{%s*([%w_%-%.]+)%s*}}", function(env_k)
        return vars[env_k] or os.getenv(env_k) or ("{{" .. env_k .. "}}")
      end)

      vars[k] = interpolated_v
    end
  end

  return vars
end

return M
