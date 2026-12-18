local M = {}

---Fold expression for the response workbench
---@return string
function M.foldexpr()
  local lnum = vim.v.lnum
  local line = vim.fn.getline(lnum)

  -- Top global summary header stays open at level 0
  if line:match("^[╔║╚]") or lnum <= 4 then
    return "0"
  end

  -- Major request separator in Run All view
  if line:match("^═+$") then
    return "1"
  end

  -- Request block header in Run All view ([1/10] ✔ ...)
  if line:match("^%[%d+/%d+%]") then
    return ">1"
  end

  -- Section headers in Single-view or Multi-view (Request Payload, Response Body, Headers, Timing)
  if line:match("^───%s*Request Payload") or
     line:match("^───%s*Response Body") or
     line:match("^───%s*Headers") or
     line:match("^───%s*Timing") or
     line:match("^── Headers ──") or
     line:match("^── Timing ──") then
    return ">2"
  end

  -- If line is just a divider directly below a title
  if line:match("^─+$") and lnum > 1 then
    local prev = vim.fn.getline(lnum - 1)
    if prev:match("^%[%d+/%d+%]") or prev:match("^HTTP/") then
      return "1"
    end
  end

  return "="
end

---Fold text formatting for collapsed workbench sections
---@return string
function M.foldtext()
  local foldstart = vim.v.foldstart
  local foldend   = vim.v.foldend
  local count     = foldend - foldstart + 1
  local first     = vim.fn.getline(foldstart)

  -- 1. Full request item fold: [1/10] ✔ 200 OK ...
  if first:match("^%[%d+/%d+%]") then
    local title = first:gsub("%s+$", "")
    return string.format("▶ %s  [%d lines]", title, count)
  end

  -- 2. Single-view HTTP status line fold: HTTP/1.1 200 OK ...
  if first:match("^HTTP/") then
    local title = first:gsub("%s+$", "")
    return string.format("▶ %s  [%d lines]", title, count)
  end

  -- 3. Section sub-folds: Request Payload, Response Body, Headers, Timing
  if first:match("Request Payload") then
    return string.format("  ▶ ─── Request Payload ─── [%d lines]", count)
  elseif first:match("Response Body") then
    return string.format("  ▶ ─── Response Body ─── [%d lines]", count)
  elseif first:match("Headers") then
    return string.format("  ▶ ─── Headers ─── [%d lines]", count)
  elseif first:match("Timing") then
    return string.format("  ▶ ─── Timing Metrics ─── [%d lines]", count)
  end

  return string.format("▶ %s  [%d lines]", first:gsub("%s+$", ""), count)
end

return M
