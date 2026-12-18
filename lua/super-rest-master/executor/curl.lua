local M = {}

---@class RestTiming
---@field total_ms number
---@field dns_ms number
---@field connect_ms number
---@field tls_ms number
---@field ttfb_ms number
---@field size_download integer

---@class RestResponse
---@field ok boolean True if HTTP request succeeded (even with 4xx/5xx status)
---@field status integer HTTP status code
---@field status_text string Status message (OK, Not Found, etc.)
---@field http_version string HTTP version (HTTP/1.1, HTTP/2, etc.)
---@field headers table<string, string> Normalized response headers
---@field raw_headers string[] Raw header lines
---@field body string Response body
---@field pretty_body string Prettified JSON body (or raw if not JSON)
---@field is_json boolean True if body is JSON
---@field timing RestTiming Timing metrics
---@field size_bytes integer Body size in bytes
---@field curl_cmd string[] The exact curl command run
---@field error? string Error message if network/curl execution failed

---Format a JSON string with indentation
---@param raw string
---@return string pretty, boolean is_json
function M.prettify_json(raw)
  if not raw or raw == "" then return "", false end
  local ok, decoded = pcall(vim.json.decode, raw)
  if ok and decoded ~= nil then
    local encode_ok, pretty = pcall(vim.json.encode, decoded)
    if encode_ok then
      -- Use jq or lua formatting for indentation
      -- In Neovim, we can format lua table to indented JSON or use standard formatting
      local function indent_json(val, indent)
        indent = indent or 0
        local prefix = string.rep("  ", indent)
        local next_prefix = string.rep("  ", indent + 1)
        local t = type(val)
        if t == "table" then
          local is_array = vim.islist(val) or (#val > 0)
          if is_array then
            if #val == 0 then return "[]" end
            local parts = {}
            for _, v in ipairs(val) do
              table.insert(parts, next_prefix .. indent_json(v, indent + 1))
            end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. prefix .. "]"
          else
            local parts = {}
            local keys = {}
            for k in pairs(val) do table.insert(keys, k) end
            table.sort(keys)
            if #keys == 0 then return "{}" end
            for _, k in ipairs(keys) do
              local formatted_k = vim.json.encode(tostring(k))
              table.insert(parts, next_prefix .. formatted_k .. ": " .. indent_json(val[k], indent + 1))
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. prefix .. "}"
          end
        else
          return vim.json.encode(val)
        end
      end

      local formatted = indent_json(decoded, 0)
      return formatted, true
    end
  end
  return raw, false
end

---Parse raw curl output (-i + --write-out)
---@param stdout string
---@param cmd string[]
---@return RestResponse
function M.parse_curl_output(stdout, cmd)
  local TIMING_DELIMITER = "\n---SUPER_REST_MASTER_TIMING---\n"
  local parts = vim.split(stdout, TIMING_DELIMITER, { plain = true })
  local http_output = parts[1] or ""
  local timing_raw = parts[2] or ""

  -- Parse timing
  local timing = {
    total_ms = 0,
    dns_ms = 0,
    connect_ms = 0,
    tls_ms = 0,
    ttfb_ms = 0,
    size_download = 0,
  }

  if timing_raw ~= "" then
    local ok, t_json = pcall(vim.json.decode, timing_raw:gsub("^%s+", ""):gsub("%s+$", ""))
    if ok and type(t_json) == "table" then
      timing.total_ms = math.floor(((t_json.time_total or 0) * 1000) + 0.5)
      timing.dns_ms = math.floor(((t_json.time_namelookup or 0) * 1000) + 0.5)
      timing.connect_ms = math.floor(((t_json.time_connect or 0) * 1000) + 0.5)
      timing.tls_ms = math.floor(((t_json.time_appconnect or 0) * 1000) + 0.5)
      timing.ttfb_ms = math.floor(((t_json.time_starttransfer or 0) * 1000) + 0.5)
      timing.size_download = t_json.size_download or 0
    end
  end

  -- Separate headers and body
  -- Note: there might be multiple header blocks if redirects happened
  local header_body_split = vim.split(http_output, "\r?\n\r?\n")
  local header_blocks = {}
  local body_start_idx = 1

  for i, block in ipairs(header_body_split) do
    if block:match("^HTTP/%d") then
      table.insert(header_blocks, block)
      body_start_idx = i + 1
    else
      break
    end
  end

  local last_headers_block = header_blocks[#header_blocks] or ""
  local body_parts = {}
  for i = body_start_idx, #header_body_split do
    table.insert(body_parts, header_body_split[i])
  end
  local raw_body = table.concat(body_parts, "\n\n")

  -- Parse status line
  local raw_header_lines = vim.split(last_headers_block, "\r?\n")
  local status_line = raw_header_lines[1] or "HTTP/1.1 200 OK"
  local http_version, status_code_str, status_text = status_line:match("^(HTTP/[%d%.]+)%s+(%d+)%s*(.*)$")
  local status = tonumber(status_code_str) or 200
  status_text = status_text ~= "" and status_text or "OK"
  http_version = http_version or "HTTP/1.1"

  -- Parse headers map
  local headers = {}
  for i = 2, #raw_header_lines do
    local hline = raw_header_lines[i]
    local hk, hv = hline:match("^([%w%-]+)%s*:%s*(.*)$")
    if hk and hv then
      headers[hk:lower()] = hv
    end
  end

  local pretty_body, is_json = M.prettify_json(raw_body)
  local size_bytes = #raw_body

  return {
    ok = true,
    status = status,
    status_text = status_text,
    http_version = http_version,
    headers = headers,
    raw_headers = raw_header_lines,
    body = raw_body,
    pretty_body = pretty_body,
    is_json = is_json,
    timing = timing,
    size_bytes = size_bytes,
    curl_cmd = cmd,
  }
end

---Execute an HTTP request asynchronously using curl
---@param req RestRequest
---@param callback fun(res: RestResponse)
function M.execute(req, callback)
  local cfg = require("super-rest-master")._config or {}
  local req_cfg = cfg.request or {}

  local cmd = {
    "curl",
    "-s",
    "-S",
    "-i",
    "-X", req.method,
    "--write-out", "\n---SUPER_REST_MASTER_TIMING---\n%{json}",
  }

  if req_cfg.follow_redirects ~= false then
    table.insert(cmd, "-L")
  end

  if req_cfg.insecure then
    table.insert(cmd, "-k")
  end

  if req_cfg.timeout then
    table.insert(cmd, "--max-time")
    table.insert(cmd, tostring(math.floor(req_cfg.timeout / 1000)))
  end

  -- Add headers
  local has_content_type = false
  for k, v in pairs(req.headers) do
    if k:lower() == "content-type" then
      has_content_type = true
    end
    table.insert(cmd, "-H")
    table.insert(cmd, string.format("%s: %s", k, v))
  end

  -- Add body
  if req.body and req.body ~= "" then
    if not has_content_type and (req.method == "POST" or req.method == "PUT" or req.method == "PATCH") then
      table.insert(cmd, "-H")
      table.insert(cmd, "Content-Type: application/json")
    end
    table.insert(cmd, "--data-raw")
    table.insert(cmd, req.body)
  end

  -- Add URL
  table.insert(cmd, req.url)

  -- Run async with vim.system
  vim.system(cmd, { text = true }, function(obj)
    vim.schedule(function()
      if obj.code ~= 0 and (obj.stdout == nil or obj.stdout == "") then
        local err_msg = (obj.stderr and obj.stderr ~= "") and obj.stderr or ("curl exited with code " .. obj.code)
        callback({
          ok = false,
          status = 0,
          status_text = "Error",
          http_version = "",
          headers = {},
          raw_headers = {},
          body = err_msg,
          pretty_body = err_msg,
          is_json = false,
          timing = { total_ms = 0, dns_ms = 0, connect_ms = 0, tls_ms = 0, ttfb_ms = 0, size_download = 0 },
          size_bytes = 0,
          curl_cmd = cmd,
          error = err_msg,
        })
      else
        local res = M.parse_curl_output(obj.stdout or "", cmd)
        callback(res)
      end
    end)
  end)
end

return M
