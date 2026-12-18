local M = {}

---@class RestAssertion
---@field raw string Full original assertion line
---@field type 'status'|'time'|'header'|'body'
---@field target string Field or path to inspect
---@field op string Operator: ==, !=, <, >, <=, >=, contains, matches, exists, empty, not_empty
---@field expected any Expected value
---@field line_num integer 1-based line number in .http file

---Parse a single @expect directive line
---@param line string
---@param line_num integer
---@return RestAssertion|nil
function M.parse_expect_line(line, line_num)
  local expr = line:match("^#%s*@expect%s+(.+)$")
  if not expr then return nil end
  expr = expr:gsub("^%s+", ""):gsub("%s+$", "")

  -- 1. Shorthand status code: @expect 200 or @expect 201
  if expr:match("^%d+$") then
    return {
      raw = expr,
      type = "status",
      target = "status",
      op = "==",
      expected = tonumber(expr),
      line_num = line_num,
    }
  end

  -- 2. Time assertions: @expect time < 200ms or @expect time <= 500
  if expr:match("^time%s*([<>]=?)%s*(%d+)m?s?$") then
    local op, val_str = expr:match("^time%s*([<>]=?)%s*(%d+)m?s?$")
    return {
      raw = expr,
      type = "time",
      target = "time",
      op = op,
      expected = tonumber(val_str),
      line_num = line_num,
    }
  end

  -- 3. Header assertions: @expect header["Content-Type"] contains "application/json"
  if expr:match("^header%[[\"']([%w%-_]+)[\"']%]%s*(%S+)%s*(.*)$") then
    local hdr, op, exp_raw = expr:match("^header%[[\"']([%w%-_]+)[\"']%]%s*(%S+)%s*(.*)$")
    exp_raw = exp_raw:gsub('^["\']', ""):gsub('["\']$', "")
    return {
      raw = expr,
      type = "header",
      target = hdr,
      op = op,
      expected = exp_raw,
      line_num = line_num,
    }
  end

  -- 4. Body existence / emptiness: @expect body.items empty or @expect body.users not empty
  if expr:match("^body%.([%w_%-%.%[%]]+)%s+not%s+empty$") then
    local path = expr:match("^body%.([%w_%-%.%[%]]+)%s+not%s+empty$")
    return {
      raw = expr,
      type = "body",
      target = path,
      op = "not_empty",
      expected = true,
      line_num = line_num,
    }
  elseif expr:match("^body%.([%w_%-%.%[%]]+)%s+empty$") then
    local path = expr:match("^body%.([%w_%-%.%[%]]+)%s+empty$")
    return {
      raw = expr,
      type = "body",
      target = path,
      op = "empty",
      expected = true,
      line_num = line_num,
    }
  elseif expr:match("^body%.([%w_%-%.%[%]]+)%s+exists$") then
    local path = expr:match("^body%.([%w_%-%.%[%]]+)%s+exists$")
    return {
      raw = expr,
      type = "body",
      target = path,
      op = "exists",
      expected = true,
      line_num = line_num,
    }
  end

  -- 5. General body assertions: @expect body.user.id != nil or @expect body.tags contains "a" or @expect body.tags == ["a", "b"]
  if expr:match("^body%.([%w_%-%.%[%]]+)%s*(%S+)%s*(.*)$") then
    local path, op, val_raw = expr:match("^body%.([%w_%-%.%[%]]+)%s*(%S+)%s*(.*)$")
    local val = val_raw
    val = val:gsub("^%s+", ""):gsub("%s+$", "")

    -- Parse JSON array / object literals: ["a", "b"] or {"id": 1}
    if (val:match("^%[.*%]$") or val:match("^{.*}$")) then
      local ok_json, json_obj = pcall(vim.json.decode, val)
      if ok_json then
        val = json_obj
      end
    elseif val:match('^["\'].*["\']$') then
      val = val:sub(2, -2)
    elseif val == "nil" or val == "null" then
      val = nil
    elseif tonumber(val) then
      val = tonumber(val)
    elseif val == "true" then
      val = true
    elseif val == "false" then
      val = false
    end

    return {
      raw = expr,
      type = "body",
      target = path,
      op = op,
      expected = val,
      line_num = line_num,
    }
  end

  return nil
end

return M
