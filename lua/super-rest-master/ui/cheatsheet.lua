local M = {}

M._buf = nil
M._win = nil
M._line_actions = {}
M._ns = vim.api.nvim_create_namespace("super_rest_master_help")
M._augroup = vim.api.nvim_create_augroup("SuperRestMasterCheatsheet", { clear = true })

local function hl_fg(name, fallback)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  return (ok and hl and hl.fg) or fallback
end

function M.setup_highlights()
  local normal_fg = hl_fg("NormalFloat", hl_fg("Normal", nil))
  local defs = {
    RestMasterHelpIcon = { fg = hl_fg("Keyword", 0xbe95ff), bold = true },
    RestMasterHelpTitle = { fg = hl_fg("Title", 0x8cb6ff), bold = true },
    RestMasterHelpRule = { fg = hl_fg("FloatBorder", hl_fg("Comment", 0x6e6f70)) },
    RestMasterHelpSec1 = { fg = hl_fg("DiagnosticInfo", 0x78a9ff), bold = true },
    RestMasterHelpSec2 = { fg = hl_fg("DiagnosticOk", 0x25be6a), bold = true },
    RestMasterHelpSec3 = { fg = hl_fg("DiagnosticWarn", 0xe0af68), bold = true },
    RestMasterHelpSec4 = { fg = hl_fg("DiagnosticHint", 0x3ddbd9), bold = true },
    RestMasterHelpKey = { fg = hl_fg("Identifier", 0x33b1ff), bold = true },
    RestMasterHelpSpecialKey = { fg = hl_fg("Constant", 0x5ae0df), bold = true },
    RestMasterHelpCmd = { fg = hl_fg("Keyword", 0xbe95ff), bold = true },
    RestMasterHelpSep = { fg = hl_fg("Comment", 0x6e6f70) },
    RestMasterHelpDesc = { fg = normal_fg },
    RestMasterHelpNote = { fg = hl_fg("Comment", 0x8890a0), italic = true },
    RestMasterHelpFooterKey = { fg = hl_fg("DiagnosticOk", 0x25be6a), bold = true },
    RestMasterHelpFooterText = { fg = hl_fg("Comment", 0x8890a0) },
  }
  for group, spec in pairs(defs) do
    pcall(vim.api.nvim_set_hl, 0, group, spec)
  end
end

vim.api.nvim_create_autocmd("ColorScheme", {
  group = M._augroup,
  callback = M.setup_highlights,
})

local function add_hl(buf, row0, cs, ce, group)
  if ce > cs then
    pcall(vim.api.nvim_buf_set_extmark, buf, M._ns, row0, cs, { end_row = row0, end_col = ce, hl_group = group })
  end
end

local function highlight_key(buf, row0, start_col, key_str)
  local ke = start_col + #key_str
  if key_str:sub(1, 1) == ":" then
    add_hl(buf, row0, start_col, ke, "RestMasterHelpCmd")
    return
  end
  add_hl(buf, row0, start_col, ke, "RestMasterHelpKey")
  local pos = 1
  while true do
    local s, e = key_str:find("<[^>]+>", pos)
    if not s then break end
    add_hl(buf, row0, start_col + s - 1, start_col + e, "RestMasterHelpSpecialKey")
    pos = e + 1
  end
  pos = 1
  while true do
    local s, e = key_str:find(" / ", pos, true)
    if not s then break end
    add_hl(buf, row0, start_col + s - 1, start_col + e, "RestMasterHelpSep")
    pos = e + 1
  end
end

local function highlight_desc(buf, row0, start_col, desc_str)
  add_hl(buf, row0, start_col, start_col + #desc_str, "RestMasterHelpDesc")
  local pos = 1
  while true do
    local s, e = desc_str:find("%b()", pos)
    if not s then break end
    add_hl(buf, row0, start_col + s - 1, start_col + e, "RestMasterHelpNote")
    pos = e + 1
  end
end

function M.close()
  if M._win and vim.api.nvim_win_is_valid(M._win) then
    pcall(vim.api.nvim_win_close, M._win, true)
  end
  M._win = nil
  if M._buf and vim.api.nvim_buf_is_valid(M._buf) then
    pcall(vim.api.nvim_buf_delete, M._buf, { force = true })
  end
  M._buf = nil
  M._line_actions = {}
end

function M.open()
  M.close()
  M.setup_highlights()

  local function cmd(name)
    return function()
      pcall(vim.cmd, name)
    end
  end

  local sections = {
    {
      title = "Request Execution & Loops (.http / .rest)",
      icon = "󰖟",
      hl = "RestMasterHelpSec1",
      items = {
        { key = "<leader>rr / :RestRun", desc = "Run REST Request Under Cursor", run = cmd("RestRun") },
        { key = "<leader>ra / :RestRunAll", desc = "Run All Requests in Current Buffer", run = cmd("RestRunAll") },
        { key = "<leader>rl / :RestLoop", desc = "Execute Request in Recurring Loop (e.g. 2s 5)", run = cmd("RestLoop") },
        { key = "<leader>rx / :RestStop", desc = "Stop Active Request Loop", run = cmd("RestStop") },
        { key = "<leader>rt / :RestTestDir", desc = "Run Batch @expect Test Suite Across Directory", run = cmd("RestTestDir") },
        { key = "]] / [[", desc = "Jump to Next / Previous ### Request Block" },
      },
    },
    {
      title = "Environments, Pickers & Files",
      icon = "󰒓",
      hl = "RestMasterHelpSec2",
      items = {
        { key = "<leader>re / :RestPickEnv", desc = "Switch Active Environment (http-client.env.json / .env)", run = cmd("RestPickEnv") },
        { key = "<leader>rf / :RestPickRequests", desc = "Fuzzy Find Request in Collection", run = cmd("RestPickRequests") },
        { key = "<leader>rh / :RestFileHistory", desc = "Browse Execution History for Active File", run = cmd("RestFileHistory") },
        { key = "<leader>rH / :RestPickHistory", desc = "Browse All Project Request History", run = cmd("RestPickHistory") },
        { key = "F / gf / <leader>rF", desc = "Open Referenced Payload/File in Floating Modal", run = cmd("RestOpenFile") },
        { key = ":RestPasteCurl", desc = "Paste cURL Command from Clipboard as .http Block", run = cmd("RestPasteCurl") },
        { key = ":RestShowInheritance", desc = "Inspect _base.http Inheritance Chain", run = cmd("RestShowInheritance") },
      },
    },
    {
      title = "Response Workbench (<leader>ro / <leader>rw)",
      icon = "󰘦",
      hl = "RestMasterHelpSec3",
      items = {
        { key = "<leader>ro / <leader>rw", desc = "Toggle Response Workbench Window", run = cmd("RestToggle") },
        { key = "<Tab> / <CR>", desc = "Toggle Fold Section (Headers / Body / Assertions)" },
        { key = "jf", desc = "Live JQ Filter Mode on Response Body" },
        { key = "d", desc = "Diff Current Response Against Previous Run" },
        { key = "yp / ye", desc = "Yank JSONPath / Yank as @var Declaration" },
        { key = "ys / o / cc", desc = "Save Body to File / Open Editable Buffer / Copy cURL" },
        { key = "H / gh / [h / ]h", desc = "Browse History / Step Older & Newer Runs" },
        { key = "x / ? / q", desc = "Stop Loop / Open Help Cheatsheet / Close Workbench" },
      },
    },
    {
      title = "Utilities & Help",
      icon = "󰋽",
      hl = "RestMasterHelpSec4",
      items = {
        { key = "<leader>r? / :RestHelp", desc = "Open This Colorful Cheatsheet Anywhere", run = function() M.open() end },
        { key = ":RestHistoryClear", desc = "Clear .rest-history/ Execution Records", run = cmd("RestHistoryClear") },
        { key = ":RestReload", desc = "Hot-Reload super-rest-master Plugin", run = cmd("RestReload") },
      },
    },
  }

  local lines = {}
  local hl_ops = {}
  local first_action_row = nil
  M._line_actions = {}

  local icon = "󰖟"
  local header = "  " .. icon .. "  SuperRestMaster Interactive Cheatsheet"
  table.insert(lines, header)
  table.insert(hl_ops, { kind = "header", row0 = #lines - 1, icon_end = 2 + #icon, len = #header })

  local rule = "  " .. string.rep("═", 76)
  table.insert(lines, rule)
  table.insert(hl_ops, { kind = "rule", row0 = #lines - 1, len = #rule })

  local key_col_w = 28
  local bullet = "•"
  local prefix = "    " .. bullet .. " "

  for _, sec in ipairs(sections) do
    table.insert(lines, "")
    local sec_line = string.format("  ▸ %s  %s", sec.icon, sec.title)
    table.insert(lines, sec_line)
    table.insert(hl_ops, { kind = "section", row0 = #lines - 1, hl = sec.hl, len = #sec_line })

    for _, item in ipairs(sec.items) do
      local pad = string.rep(" ", math.max(0, key_col_w - #item.key))
      local row_line = prefix .. item.key .. pad .. "  " .. item.desc
      table.insert(lines, row_line)
      local row1 = #lines
      if item.run then
        M._line_actions[row1] = item.run
        if not first_action_row then first_action_row = row1 end
      end
      table.insert(hl_ops, {
        kind = "item",
        row0 = row1 - 1,
        sec_hl = sec.hl,
        bullet_start = 4,
        bullet_end = 4 + #bullet,
        key_start = #prefix,
        key = item.key,
        desc_start = #prefix + #item.key + #pad + 2,
        desc = item.desc,
      })
    end
  end

  table.insert(lines, "")
  local bot_rule = "  " .. string.rep("─", 76)
  table.insert(lines, bot_rule)
  table.insert(hl_ops, { kind = "rule", row0 = #lines - 1, len = #bot_rule })

  local footer = "  <CR> Execute Selected Action  │  j/k Navigate  │  q / ? / <Esc> Close"
  table.insert(lines, footer)
  table.insert(hl_ops, { kind = "footer", row0 = #lines - 1, line = footer })

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "super_rest_master_help"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  for _, op in ipairs(hl_ops) do
    if op.kind == "header" then
      add_hl(buf, op.row0, 2, op.icon_end, "RestMasterHelpIcon")
      add_hl(buf, op.row0, op.icon_end, op.len, "RestMasterHelpTitle")
    elseif op.kind == "rule" then
      add_hl(buf, op.row0, 2, op.len, "RestMasterHelpRule")
    elseif op.kind == "section" then
      add_hl(buf, op.row0, 2, op.len, op.hl)
    elseif op.kind == "item" then
      add_hl(buf, op.row0, op.bullet_start, op.bullet_end, op.sec_hl)
      highlight_key(buf, op.row0, op.key_start, op.key)
      highlight_desc(buf, op.row0, op.desc_start, op.desc)
    elseif op.kind == "footer" then
      add_hl(buf, op.row0, 2, #op.line, "RestMasterHelpFooterText")
      for _, pat in ipairs({ "<CR>", "j/k", " q ", " ? ", "<Esc>" }) do
        local s, e = op.line:find(pat, 1, true)
        if s then
          local trim = (pat == " q " or pat == " ? ")
          add_hl(buf, op.row0, trim and s or (s - 1), trim and (e - 1) or e, "RestMasterHelpFooterKey")
        end
      end
      local pos = 1
      while true do
        local s, e = op.line:find("│", pos, true)
        if not s then break end
        add_hl(buf, op.row0, s - 1, e, "RestMasterHelpRule")
        pos = e + 1
      end
    end
  end

  vim.bo[buf].modifiable = false
  M._buf = buf

  local cols = vim.o.columns
  local rows = vim.o.lines - vim.o.cmdheight
  local width = math.min(96, math.max(82, math.floor(cols * 0.80)))
  local height = math.min(#lines + 1, math.max(18, math.floor(rows * 0.86)))

  M._win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((rows - height) / 2),
    col = math.floor((cols - width) / 2),
    style = "minimal",
    border = "rounded",
    title = " 󰖟 SuperRestMaster Help & Cheatsheet ",
    title_pos = "center",
  })
  vim.wo[M._win].cursorline = true

  if first_action_row then
    pcall(vim.api.nvim_win_set_cursor, M._win, { first_action_row, 0 })
  end

  local mopts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", M.close, mopts)
  vim.keymap.set("n", "?", M.close, mopts)
  vim.keymap.set("n", "<Esc>", M.close, mopts)
  vim.keymap.set("n", "<CR>", function()
    local row = vim.api.nvim_win_get_cursor(M._win)[1]
    local fn = M._line_actions[row]
    if fn then
      M.close()
      pcall(fn)
    end
  end, mopts)

  return M._win
end

function M.toggle()
  if M._win and vim.api.nvim_win_is_valid(M._win) then
    M.close()
    return nil
  end
  return M.open()
end

return M
