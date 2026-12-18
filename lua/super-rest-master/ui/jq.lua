local M = {}

M._history = {}

---Filter JSON body using jq and update workbench display
---@param bufnr integer
---@param raw_json string
---@param callback fun(filtered_text: string)
function M.prompt_filter(bufnr, raw_json, callback)
  if not raw_json or raw_json == "" then
    vim.notify("super-rest-master: Response body is empty", vim.log.levels.WARN)
    return
  end

  vim.ui.input({
    prompt = "Filter (jq expression) › ",
    default = M._history[#M._history] or ".",
  }, function(expr)
    if not expr or expr == "" or expr == "." then
      callback(raw_json)
      return
    end

    table.insert(M._history, expr)

    -- Run jq asynchronously
    vim.system({ "jq", expr }, { stdin = raw_json, text = true }, function(obj)
      vim.schedule(function()
        if obj.code == 0 and obj.stdout and obj.stdout ~= "" then
          callback(obj.stdout)
          vim.notify("Applied filter: " .. expr, vim.log.levels.INFO)
        else
          local err_msg = obj.stderr and obj.stderr:gsub("\n", " ") or ("jq failed with code " .. obj.code)
          vim.notify("jq filter error: " .. err_msg, vim.log.levels.ERROR)
        end
      end)
    end)
  end)
end

return M
