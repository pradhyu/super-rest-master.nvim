local env_mod     = require("super-rest-master.env")
local inherit_mod = require("super-rest-master.parser.inherit")
local test_parser = require("super-rest-master.test.parser")

local M = {}

---@class RestLoopConfig
---@field interval_ms integer Interval in milliseconds between requests
---@field max_count integer Maximum number of iterations (default 10)
---@field raw_interval string Original interval string (e.g. "2s", "500ms")

---@class RestRequest
---@field slug string Request identifier or name
---@field method string HTTP method (GET, POST, etc.)
---@field url string Resolved full URL
---@field raw_url string URL before variable substitution
---@field headers table<string, string> Key-value headers
---@field body? string Request body string
---@field start_line integer 1-based start line of block
---@field end_line integer 1-based end line of block
---@field delimiter_line integer 1-based line of ### delimiter
---@field bufnr integer Buffer number
---@field assertions RestAssertion[] Parsed @expect assertions
---@field pre_script? string Lua code to execute before request
---@field post_script? string Lua code to execute after response
---@field needs? string[] Names of requests this request depends on
---@field loop? RestLoopConfig Loop configuration if defined

---Parse an interval string like '500ms', '2s', '1.5s', '1m', '1h' into milliseconds
---@param str string
---@return integer, string
local function parse_interval_ms(str)
  str = (str or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local num, unit = str:match("^([%d%.]+)%s*([a-zA-Z]*)$")
  local n = tonumber(num) or 2
  unit = (unit or ""):lower()

  if unit == "ms" then
    return math.max(math.floor(n), 10), str
  elseif unit == "m" or unit == "min" or unit == "mins" or unit == "minute" or unit == "minutes" then
    return math.max(math.floor(n * 60 * 1000), 10), str
  elseif unit == "h" or unit == "hr" or unit == "hrs" or unit == "hour" or unit == "hours" then
    return math.max(math.floor(n * 3600 * 1000), 10), str
  else
    -- Default to seconds (e.g. '2s' or '2')
    return math.max(math.floor(n * 1000), 10), (unit ~= "" and str or (tostring(n) .. "s"))
  end
end

---Parse loop parameters from directive line
---@param line string
---@return RestLoopConfig|nil
local function parse_loop_directive(line)
  local content = line:match("^#%s*@loop%s+(.+)$")
  if not content then return nil end
  content = content:gsub("%s+$", "")

  local interval_str = nil
  local max_count = 10 -- default to 10 if not defined

  -- Check max=N or count=N
  local explicit_max = content:match("max%s*=%s*(%d+)") or content:match("count%s*=%s*(%d+)")
  if explicit_max then
    max_count = tonumber(explicit_max) or 10
    content = content:gsub("max%s*=%s*%d+", ""):gsub("count%s*=%s*%d+", ""):gsub("^%s+", ""):gsub("%s+$", "")
  end

  -- Check trailing number (e.g. '2s 5')
  local part1, part2 = content:match("^(%S+)%s+(%d+)$")
  if part1 and part2 then
    interval_str = part1
    max_count = tonumber(part2) or 10
  else
    interval_str = content
  end

  local interval_ms, raw_int = parse_interval_ms(interval_str)
  return {
    interval_ms = interval_ms,
    max_count = max_count,
    raw_interval = raw_int,
  }
end

---Interpolate variables in a string
---Replaces ${VAR}, ${VAR:-default}, {{VAR}}, {{slug.body.path}}, {{slug.headers.key}}, and @var with their values
---@param text string
---@param vars table<string, string>
---@param buf_name? string
---@return string
function M.interpolate(text, vars, buf_name)
  if not text or text == "" then return text end

  local history_mod = require("super-rest-master.executor.history")
  local test_runner = require("super-rest-master.test.runner")

  -- 1. Replace ${VAR:-default} with fallback expansion
  local result = text:gsub("%${%s*([%w_%-%.]+)%s*(:%-[^}]*)%s*}", function(key, def_part)
    local def_val = def_part:match("^:%-(.*)$")
    if vars and vars[key] and vars[key] ~= "" then
      return vars[key]
    elseif os.getenv(key) and os.getenv(key) ~= "" then
      return os.getenv(key)
    elseif vim.env[key] and vim.env[key] ~= "" then
      return vim.env[key]
    elseif def_val then
      return def_val
    end
    return "${" .. key .. def_part .. "}"
  end)

  -- 2. Replace ${VAR}, ${process.env.VAR}, ${env.VAR}
  result = result:gsub("%${%s*([%w_%-%.%[%]]+)%s*}", function(key)
    if vars and vars[key] then return vars[key] end
    if os.getenv(key) then return os.getenv(key) end
    if vim.env[key] then return vim.env[key] end

    -- Check process.env.VAR or env.VAR
    local env_k = key:match("^process%.env%.([%w_]+)$") or key:match("^env%.([%w_]+)$")
    if env_k then
      local v = (vars and vars[env_k]) or os.getenv(env_k) or vim.env[env_k]
      if v then return v end
    end

    return "${" .. key .. "}"
  end)

  -- 3. Replace {{VAR}} and chained {{slug.body.path}}
  result = result:gsub("{{%s*([%w_%-%.%[%]]+)%s*}}", function(key)
    -- Direct variable or OS env
    if vars and vars[key] then return vars[key] end
    if os.getenv(key) then return os.getenv(key) end
    if vim.env[key] then return vim.env[key] end

    -- Chained response reference: slug.body.path or slug.headers.name
    if key:match("^[%w_%-]+%.body%.") or key:match("^[%w_%-]+%.headers?%.") then
      local slug, source, path = key:match("^([%w_%-]+)%.([%w_]+)%.(.*)$")
      if slug and source and path and buf_name then
        local latest = history_mod.get_latest(buf_name, slug)
        if latest and latest.response then
          if source == "body" then
            local decoded = nil
            if type(latest.response.body) == "string" then
              pcall(function() decoded = vim.json.decode(latest.response.body) end)
            elseif type(latest.response.body) == "table" then
              decoded = latest.response.body
            end
            local val = test_runner.get_path_value(decoded, path)
            if val ~= nil then return tostring(val) end
          elseif source:match("^header") then
            local val = latest.response.headers and latest.response.headers[path:lower()]
            if val ~= nil then return tostring(val) end
          end
        end
      end
    end

    return "{{" .. key .. "}}"
  end)

  -- 4. Replace @var references (word boundaries or path segments)
  result = result:gsub("@([%w_]+)", function(key)
    if vars and vars[key] then
      return vars[key]
    end
    if os.getenv(key) then
      return os.getenv(key)
    end
    return "@" .. key
  end)

  return result
end

---Parse in-buffer variables (@var = val) from all lines of the buffer
---@param lines string[]
---@return table<string, string>
function M.parse_buffer_vars(lines)
  local vars = {}
  for _, line in ipairs(lines) do
    local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed:match("^@[%w_]+%s*=") then
      local k, v = trimmed:match("^@([%w_]+)%s*=%s*(.*)$")
      if k and v then
        vars[k] = v
      end
    end
  end
  return vars
end

---Find the request block around a given line number in a buffer
---@param bufnr integer
---@param cursor_lnum integer 1-based line number
---@return RestRequest|nil, string|nil Error message if not found
function M.get_request_at_cursor(bufnr, cursor_lnum)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #lines == 0 then
    return nil, "Buffer is empty"
  end

  local buf_name = vim.api.nvim_buf_get_name(bufnr)
  local base_info = inherit_mod.get_merged_base(buf_name)
  local in_buf_vars = M.parse_buffer_vars(lines)

  -- Cascade variables: _base.http vars -> in-buffer vars -> env vars
  local merged_in_buf = vim.tbl_extend("force", base_info.vars or {}, in_buf_vars)
  local all_vars = env_mod.get_all_vars(bufnr, merged_in_buf)

  -- Find request boundaries around cursor_lnum
  local req_start = 1
  local delimiter_line = 1
  local slug = "request"

  -- Scan backwards from cursor to find `###`
  for i = cursor_lnum, 1, -1 do
    local line = lines[i]
    if line:match("^###") then
      req_start = i
      delimiter_line = i
      slug = line:gsub("^###%s*", ""):gsub("%s+$", "")
      if slug == "" then slug = "request_" .. i end
      break
    end
  end

  -- If cursor is before the first ###, check if lines form a valid request
  if req_start == 1 and not lines[1]:match("^###") then
    delimiter_line = 1
    slug = "request_1"
  end

  -- Scan forward from req_start + 1 to find next `###` or end of buffer
  local req_end = #lines
  for i = (req_start == delimiter_line and delimiter_line + 1 or req_start), #lines do
    if lines[i]:match("^###") then
      req_end = i - 1
      break
    end
  end

  -- Extract content lines within the block
  local block_lines = {}
  for i = req_start, req_end do
    table.insert(block_lines, { lnum = i, text = lines[i] })
  end

  -- Base headers from _base.http
  local headers = vim.deepcopy(base_info.headers or {})
  local method = nil
  local url = nil
  local body_lines = {}
  local in_body = false
  local found_request_line = false
  local assertions = {}
  local needs = {}
  local loop_cfg = nil

  local pre_script_lines = {}
  local in_pre_script = false
  local post_script_lines = {}
  local in_post_script = false

  for _, entry in ipairs(block_lines) do
    local raw_line = entry.text
    local lnum = entry.lnum
    local line = raw_line:gsub("^%s+", ""):gsub("%s+$", "")

    -- Script block detection
    if line:match("^#%s*@pre%-script") or line:match("^%-%-%s*@pre%-script") then
      in_pre_script = true
    elseif line:match("^#%s*@end%-pre%-script") or line:match("^%-%-%s*@end%-pre%-script") then
      in_pre_script = false
    elseif in_pre_script then
      table.insert(pre_script_lines, raw_line)

    elseif line:match("^#%s*@post%-script") or line:match("^%-%-%s*@post%-script") then
      in_post_script = true
    elseif line:match("^#%s*@end%-post%-script") or line:match("^%-%-%s*@end%-post%-script") then
      in_post_script = false
    elseif in_post_script then
      table.insert(post_script_lines, raw_line)

    elseif not in_body then
      if line:match("^###") then
        -- Delimiter line
      elseif line:match("^#%s*@name%s+") then
        slug = line:match("^#%s*@name%s+(.+)$"):gsub("%s+$", "")
      elseif line:match("^#%s*@needs%s+") then
        local dep = line:match("^#%s*@needs%s+(.+)$"):gsub("%s+$", "")
        table.insert(needs, dep)
      elseif line:match("^#%s*@loop%s+") then
        loop_cfg = parse_loop_directive(line)
      elseif line:match("^#%s*@loop%-max%s+(%d+)") or line:match("^#%s*@loop%-count%s+(%d+)") then
        local c = tonumber(line:match("(%d+)"))
        if c then
          if loop_cfg then
            loop_cfg.max_count = c
          else
            loop_cfg = { interval_ms = 2000, max_count = c, raw_interval = "2s" }
          end
        end
      elseif line:match("^#%s*@expect%s+") then
        local ast = test_parser.parse_expect_line(line, lnum)
        if ast then table.insert(assertions, ast) end
      elseif line:match("^#") or line:match("^//") then
        -- Comment line
      elseif line:match("^@[%w_]+%s*=") then
        -- In-buffer variable definition
      elseif not found_request_line and (line:match("^[A-Z]+%s+") or line:match("^https?://") or line:match("^@[%w_]+")) then
        -- Request line (e.g. GET https://... or POST /path)
        local m, u = line:match("^([A-Z]+)%s+(.+)$")
        if m and u then
          method = m
          url = u
        else
          method = "GET"
          url = line
        end
        found_request_line = true
      elseif found_request_line and line == "" then
        -- Empty line after request line/headers signals start of body
        in_body = true
      elseif found_request_line and line:match("^[%w%-]+%s*:") then
        -- Header line
        local hk, hv = line:match("^([%w%-]+)%s*:%s*(.*)$")
        if hk and hv then
          headers[hk] = hv
        end
      end
    else
      -- Inside body block
      table.insert(body_lines, raw_line)
    end
  end

  if not method or not url then
    return nil, "No valid HTTP request found at cursor (needs METHOD and URL)"
  end

  -- Variable resolution with chaining support
  local resolved_url = M.interpolate(url, all_vars, buf_name)
  local resolved_headers = {}
  for k, v in pairs(headers) do
    resolved_headers[k] = M.interpolate(v, all_vars, buf_name)
  end

  local body = nil
  if #body_lines > 0 then
    local raw_body = table.concat(body_lines, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    if raw_body ~= "" then
      -- Check if body references an external file: `< ./file.json`
      local file_ref = raw_body:match("^<%s*(.+)$")
      if file_ref then
        file_ref = file_ref:gsub("^%s+", ""):gsub("%s+$", "")
        local base_dir = buf_name ~= "" and vim.fs.dirname(buf_name) or vim.fn.getcwd()
        local full_path = vim.fs.normalize(base_dir .. "/" .. file_ref)
        local ok, file_lines = pcall(vim.fn.readfile, full_path)
        if ok and file_lines then
          body = M.interpolate(table.concat(file_lines, "\n"), all_vars, buf_name)
        else
          return nil, "Failed to read external body file: " .. file_ref
        end
      else
        body = M.interpolate(raw_body, all_vars, buf_name)
      end
    end
  end

  return {
    slug = slug,
    method = method:upper(),
    url = resolved_url,
    raw_url = url,
    headers = resolved_headers,
    body = body,
    start_line = req_start,
    end_line = req_end,
    delimiter_line = delimiter_line,
    bufnr = bufnr,
    assertions = assertions,
    pre_script = #pre_script_lines > 0 and table.concat(pre_script_lines, "\n") or nil,
    post_script = #post_script_lines > 0 and table.concat(post_script_lines, "\n") or nil,
    needs = #needs > 0 and needs or nil,
    loop = loop_cfg,
  }, nil
end

return M
