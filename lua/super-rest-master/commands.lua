local M = {}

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
  "RestHelp",
}

local function safe_call(fn, ...)
  local args = { ... }
  local ok, err = pcall(fn, unpack(args))
  if not ok then
    vim.notify("super-rest-master error: " .. tostring(err), vim.log.levels.ERROR)
  end
end

---Parse a cURL command string into .http lines
---@param curl_str string
---@return string[]
local function parse_curl_to_http(curl_str)
  local method = "GET"
  local url = ""
  local headers = {}
  local body = nil

  -- Method
  local m = curl_str:match("%-X%s+([A-Z]+)") or curl_str:match("%-%-request%s+([A-Z]+)")
  if m then method = m end

  -- URL (look for http:// or https://)
  local u = curl_str:match("[\"'](https?://[^\"']+)[\"']") or curl_str:match("%s(https?://%S+)")
  if u then url = u end

  -- Headers (-H "Key: Value")
  for h in curl_str:gmatch("%-H%s+[\"']([^\"']+)[\"']") do
    local k, v = h:match("^([%w%-_]+)%s*:%s*(.*)$")
    if k and v then
      table.insert(headers, string.format("%s: %s", k, v))
    end
  end

  -- Data (-d '...' or --data-raw '...')
  local d = curl_str:match("%-d%s+[\"'](.-)[\"']") or curl_str:match("%-%-data%-raw%s+[\"'](.-)[\"']") or curl_str:match("%-%-data%s+[\"'](.-)[\"']")
  if d then
    body = d
    if method == "GET" then method = "POST" end
  end

  local lines = {
    "### imported-request",
    string.format("%s %s", method, url ~= "" and url or "https://api.example.com"),
  }

  for _, hline in ipairs(headers) do
    table.insert(lines, hline)
  end

  if body and body ~= "" then
    table.insert(lines, "")
    -- Prettify if JSON
    local ok_json, pretty_json = pcall(function()
      local decoded = vim.json.decode(body)
      return require("super-rest-master.executor.curl").prettify_json(body)
    end)
    if ok_json and pretty_json ~= "" then
      for _, bl in ipairs(vim.split(pretty_json, "\n", { plain = true })) do
        table.insert(lines, bl)
      end
    else
      table.insert(lines, body)
    end
  end

  table.insert(lines, "")
  return lines
end

function M.setup()
  -- Clean slate on every setup() call (handles hot-reload correctly)
  for _, cmd in ipairs(COMMANDS) do
    pcall(vim.api.nvim_del_user_command, cmd)
  end

  vim.api.nvim_create_user_command("RestRun", function()
    safe_call(require("super-rest-master.executor").run_at_cursor)
  end, { desc = "Run REST request at cursor" })

  vim.api.nvim_create_user_command("RestRunAll", function()
    safe_call(require("super-rest-master.executor").run_all)
  end, { desc = "Run all REST requests in buffer" })

  vim.api.nvim_create_user_command("RestToggle", function()
    safe_call(require("super-rest-master.ui.workbench").toggle)
  end, { desc = "Toggle REST response workbench window" })

  vim.api.nvim_create_user_command("RestReload", function(opts)
    safe_call(require("super-rest-master.dev").reload, opts.bang)
  end, { bang = true, desc = "Hot-reload super-rest-master (! for verbose output)" })

  vim.api.nvim_create_user_command("RestShowInheritance", function()
    safe_call(require("super-rest-master.parser.inherit").show_chain)
  end, { desc = "Show _base.http inheritance chain for current buffer" })

  vim.api.nvim_create_user_command("RestPickRequests", function()
    safe_call(require("super-rest-master.pickers").pick_requests)
  end, { desc = "Fuzzy find a request in the collection" })

  vim.api.nvim_create_user_command("RestPickHistory", function()
    safe_call(require("super-rest-master.pickers").pick_history, false)
  end, { desc = "Browse all project request run history" })

  vim.api.nvim_create_user_command("RestFileHistory", function()
    safe_call(require("super-rest-master.pickers").pick_history, true)
  end, { desc = "Browse request run history for the active file" })

  vim.api.nvim_create_user_command("RestPickEnv", function()
    safe_call(require("super-rest-master.pickers").pick_env)
  end, { desc = "Switch active REST environment" })

  vim.api.nvim_create_user_command("RestPasteCurl", function(opts)
    local curl_input = opts.args
    if not curl_input or curl_input == "" then
      curl_input = vim.fn.getreg("+")
      if not curl_input or curl_input == "" then
        curl_input = vim.fn.getreg('"')
      end
    end

    if not curl_input or not curl_input:match("curl") then
      vim.notify("super-rest-master: Clipboard does not contain a valid curl command", vim.log.levels.WARN)
      return
    end

    local http_lines = parse_curl_to_http(curl_input)
    local cursor = vim.api.nvim_win_get_cursor(0)
    local lnum = cursor[1]
    vim.api.nvim_buf_set_lines(0, lnum, lnum, false, http_lines)
    vim.notify("Pasted cURL command as .http request block", vim.log.levels.INFO)
  end, { nargs = "?", desc = "Paste cURL command from clipboard or args as .http request" })

  vim.api.nvim_create_user_command("RestTestDir", function(opts)
    local dir = opts.args ~= "" and opts.args or vim.fn.getcwd()
    safe_call(require("super-rest-master.executor").test_directory, dir)
  end, { nargs = "?", complete = "dir", desc = "Run all @expect tests in directory with quickfix integration" })

  vim.api.nvim_create_user_command("RestLoop", function(opts)
    local args = vim.split(opts.args or "", "%s+", { trimempty = true })
    local interval = args[1]
    local max_count = args[2] and tonumber(args[2]) or nil
    safe_call(require("super-rest-master.executor").run_loop_at_cursor, interval, max_count)
  end, { nargs = "*", desc = "Execute request at cursor in a recurring loop (e.g. :RestLoop 2s 5)" })

  vim.api.nvim_create_user_command("RestStop", function()
    safe_call(require("super-rest-master.executor").stop_loop)
  end, { desc = "Stop active request loop execution" })

  vim.api.nvim_create_user_command("RestOpenFile", function()
    safe_call(require("super-rest-master.autocmds").open_file_modal)
  end, { desc = "Open file referenced under cursor in a floating modal (supports < ./file.json, .env, etc.)" })

  vim.api.nvim_create_user_command("RestHistoryClear", function()
    safe_call(require("super-rest-master.executor.history").clear_history)
  end, { desc = "Clear .rest-history/ execution records" })

  vim.api.nvim_create_user_command("RestHelp", function()
    safe_call(require("super-rest-master.ui.cheatsheet").toggle)
  end, { desc = "Open colorful SuperRestMaster interactive cheatsheet" })
end

return M
