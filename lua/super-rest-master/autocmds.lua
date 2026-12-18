local highlight = require("super-rest-master.ui.highlight")

local M = {}

---Jump cursor to next or previous request delimiter (###)
---@param forward boolean
local function jump_request(forward)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_lnum = cursor[1]
  local total_lines = vim.api.nvim_buf_line_count(0)

  if forward then
    for l = cur_lnum + 1, total_lines do
      local line = vim.fn.getline(l)
      if line:match("^###") then
        vim.api.nvim_win_set_cursor(0, { l, 0 })
        return
      end
    end
  else
    for l = cur_lnum - 1, 1, -1 do
      local line = vim.fn.getline(l)
      if line:match("^###") then
        vim.api.nvim_win_set_cursor(0, { l, 0 })
        return
      end
    end
  end
end

---Smartly open file referenced under cursor in a centered floating modal window
---Allows editing, viewing, and pressing `q` or `Esc` to close and seamlessly return to the exact cursor position
---@param path_override? string
function M.open_file_modal(path_override)
  local origin_win = vim.api.nvim_get_current_win()
  local origin_cursor = vim.api.nvim_win_get_cursor(origin_win)
  local origin_buf = vim.api.nvim_win_get_buf(origin_win)
  local line = vim.api.nvim_get_current_line()
  local cur_buf_name = vim.api.nvim_buf_get_name(origin_buf)
  local base_dir = cur_buf_name ~= "" and vim.fs.dirname(cur_buf_name) or vim.fn.getcwd()

  local path_candidate = path_override

  if not path_candidate then
    -- 1. Check if line is body import `< ./filename.ext` or `< /path/to/file`
    local import_path = line:match("^%s*<%s*(%S+)")
    if import_path then
      path_candidate = import_path
    end

    -- 2. Check quoted strings on current line: "path/to/file.json" or 'path/to/file.json'
    if not path_candidate then
      for q_path in line:gmatch("[\"']([^\"']+)[\"']") do
        if q_path:match("%.%w+$") or q_path:match("/.+") or q_path:match("^%.%./") or q_path:match("^%./") then
          path_candidate = q_path
          break
        end
      end
    end

    -- 3. Fallback to standard Vim <cfile>
    if not path_candidate or path_candidate == "" then
      path_candidate = vim.fn.expand("<cfile>")
    end
  end

  if not path_candidate or path_candidate == "" then
    vim.notify("super-rest-master: No file path found under cursor", vim.log.levels.WARN)
    return
  end

  -- Clean path
  path_candidate = path_candidate:gsub("^<", ""):gsub("^%s+", ""):gsub("%s+$", "")

  -- Resolve relative path against current .http file directory
  local full_path
  if path_candidate:match("^/") or path_candidate:match("^~") then
    full_path = vim.fs.normalize(path_candidate)
  else
    full_path = vim.fs.normalize(base_dir .. "/" .. path_candidate)
  end

  -- If file doesn't exist relative to base_dir, try relative to cwd
  if vim.fn.filereadable(full_path) == 0 and vim.fn.filereadable(vim.fs.normalize(vim.fn.getcwd() .. "/" .. path_candidate)) == 1 then
    full_path = vim.fs.normalize(vim.fn.getcwd() .. "/" .. path_candidate)
  end

  local function open_floating_editor(target_path)
    -- Load or create real file buffer for target_path
    local target_buf = vim.fn.bufadd(target_path)
    vim.fn.bufload(target_buf)
    vim.bo[target_buf].buflisted = false

    -- Calculate window geometry (centered modal)
    local width = math.min(120, math.floor(vim.o.columns * 0.85))
    local height = math.min(35, math.floor(vim.o.lines * 0.80))
    local row = math.floor((vim.o.lines - height) / 2) - 1
    local col = math.floor((vim.o.columns - width) / 2)

    local win_opts = {
      relative = "editor",
      width = width,
      height = height,
      row = math.max(row, 1),
      col = math.max(col, 1),
      style = "minimal",
      border = "rounded",
      title = string.format(" 📄 %s ", path_candidate),
      title_pos = "center",
      footer = " :w save • :q / :wq close ",
      footer_pos = "right",
    }

    local float_win = vim.api.nvim_open_win(target_buf, true, win_opts)
    vim.api.nvim_set_option_value("number", true, { win = float_win })
    vim.api.nvim_set_option_value("wrap", false, { win = float_win })
    vim.api.nvim_set_option_value("cursorline", true, { win = float_win })

    -- Filetype detection for proper syntax highlighting
    pcall(vim.api.nvim_buf_call, target_buf, function()
      vim.cmd("filetype detect")
    end)

    -- Native Vim commands (:q, :wq, :w, ZZ, ZQ) work 100% naturally.
    -- Auto-restore origin window & exact cursor position whenever window closes
    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(float_win),
      once = true,
      callback = function()
        if vim.api.nvim_win_is_valid(origin_win) then
          pcall(vim.api.nvim_set_current_win, origin_win)
          pcall(vim.api.nvim_win_set_cursor, origin_win, origin_cursor)
        end
      end,
    })
  end

  if vim.fn.filereadable(full_path) == 1 then
    open_floating_editor(full_path)
  else
    vim.ui.select({ "Yes, create and open file", "Cancel" }, {
      prompt = string.format("File '%s' does not exist. Create it?", path_candidate),
    }, function(choice)
      if choice == "Yes, create and open file" then
        local parent_dir = vim.fs.dirname(full_path)
        if vim.fn.isdirectory(parent_dir) == 0 then
          vim.fn.mkdir(parent_dir, "p")
        end
        pcall(vim.fn.writefile, { "{\n  \n}" }, full_path)
        open_floating_editor(full_path)
      end
    end)
  end
end

local function set_http_keymaps(bufnr)
  local o = { buffer = bufnr, silent = true }
  local map = function(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, vim.tbl_extend("force", o, { desc = desc }))
  end

  map("<leader>rr", "<cmd>RestRun<CR>",          "REST: Run request at cursor")
  map("<leader>rl", "<cmd>RestLoop<CR>",         "REST: Run request in loop")
  map("<leader>rx", "<cmd>RestStop<CR>",         "REST: Stop active loop")
  map("<leader>ra", "<cmd>RestRunAll<CR>",        "REST: Run all requests in buffer")
  map("<leader>ro", "<cmd>RestToggle<CR>",        "REST: Toggle response workbench window")
  map("<leader>rw", "<cmd>RestToggle<CR>",        "REST: Toggle response workbench window")
  map("<leader>rt", "<cmd>RestTestDir<CR>",       "REST: Run batch test suite across directory")
  map("<leader>rf", "<cmd>RestPickRequests<CR>",  "REST: Find request in collection")
  map("<leader>rh", "<cmd>RestFileHistory<CR>",   "REST: Browse execution history for this file")
  map("<leader>rH", "<cmd>RestPickHistory<CR>",   "REST: Browse all project request history")
  map("<leader>re", "<cmd>RestPickEnv<CR>",       "REST: Switch environment")
  map("<leader>r?", "<cmd>RestHelp<CR>",          "REST: Interactive Help Cheatsheet")

  -- Open referenced file in floating modal (F, gf, <leader>rF)
  map("F",          M.open_file_modal,           "REST: Open file under cursor in floating modal")
  map("gf",         M.open_file_modal,           "REST: Open file under cursor in floating modal")
  map("<leader>rF", M.open_file_modal,           "REST: Open file under cursor in floating modal")

  -- Structural request motions
  map("]]", function() jump_request(true) end,   "REST: Jump to next request")
  map("[[", function() jump_request(false) end,  "REST: Jump to previous request")
end

function M.setup()
  local group = vim.api.nvim_create_augroup("SuperRestMaster", { clear = true })

  -- When entering an HTTP file buffer
  vim.api.nvim_create_autocmd({ "BufEnter", "BufRead" }, {
    group   = group,
    pattern = { "*.http", "*.rest" },
    callback = function(ev)
      local buf = ev.buf
      if vim.bo[buf].filetype ~= "http" then
        vim.bo[buf].filetype = "http"
      end
      vim.wo.foldmethod  = "expr"
      vim.wo.foldexpr    = "v:lua.require'super-rest-master.ui.fold'.foldexpr()"
      vim.wo.foldlevel   = 99   -- start unfolded; user can fold with zM
      vim.wo.foldenable  = true
      pcall(require("super-rest-master.ui.extmarks").load_history_badges, buf)
      set_http_keymaps(buf)

      local cfg = require("super-rest-master")._config or {}
      if cfg.ui and cfg.ui.highlight_active_block then
        local cursor = vim.api.nvim_win_get_cursor(0)
        highlight.update_active_block(buf, cursor[1], true)
      end
    end,
    desc = "super-rest-master: configure http buffer options, keymaps, and active block",
  })

  -- CursorMoved in .http buffer: highlight active request block and sync response workbench
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group   = group,
    pattern = { "*.http", "*.rest" },
    callback = function(ev)
      local cfg = require("super-rest-master")._config or {}
      if cfg.ui and cfg.ui.highlight_active_block then
        local cursor = vim.api.nvim_win_get_cursor(0)
        highlight.update_active_block(ev.buf, cursor[1], false)
      end
    end,
    desc = "super-rest-master: update active request block highlight and sync scroll",
  })

  -- Click / CursorMoved in Response Workbench: sync and highlight to request file
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufEnter", "WinEnter" }, {
    group = group,
    pattern = { "*" },
    callback = function(ev)
      if vim.bo[ev.buf].filetype == "super_rest_master_response" then
        require("super-rest-master.ui.workbench").sync_request_from_cursor()
      end
    end,
    desc = "super-rest-master: sync request file scroll and highlight on response click/move",
  })

  -- BufLeave: clear active block highlight
  vim.api.nvim_create_autocmd({ "BufLeave", "BufWinLeave" }, {
    group   = group,
    pattern = { "*.http", "*.rest" },
    callback = function(ev)
      highlight.clear_active_block(ev.buf)
    end,
    desc = "super-rest-master: clear active request block highlight on leave",
  })
end

return M
