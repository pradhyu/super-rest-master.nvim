local M = {}

local NS_DIAGNOSTICS = vim.api.nvim_create_namespace("super-rest-master-assertions")

---Deep equality comparison between two values (tables, primitives)
---@param a any
---@param b any
---@return boolean
local function deep_equal(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end

  for k, v in pairs(a) do
    if not deep_equal(v, b[k]) then return false end
  end
  for k, v in pairs(b) do
    if not deep_equal(v, a[k]) then return false end
  end
  return true
end

---Get a nested value from a table via dot/bracket path
---Supports:
---  - "users[0].name" (0-based indexing)
---  - "tags[1]" (1-based or 0-based indexing)
---  - "users.length" or "users.count" (array size)
---@param tbl any
---@param path string
---@return any
function M.get_path_value(tbl, path)
  if type(tbl) ~= "table" or not path or path == "" then return nil end

  -- Check if checking array length: body.users.length or body.users.count
  local target_path = path
  local check_length = false
  if target_path:match("%.length$") then
    target_path = target_path:gsub("%.length$", "")
    check_length = true
  elseif target_path:match("%.count$") then
    target_path = target_path:gsub("%.count$", "")
    check_length = true
  end

  -- Normalize bracket syntax: items[0] -> items.1 (0-based to 1-based index)
  local normalized = target_path:gsub("%[(%d+)%]", function(idx)
    return "." .. tostring(tonumber(idx) + 1)
  end)

  local parts = vim.split(normalized, "%.", { plain = false })
  local current = tbl

  for _, part in ipairs(parts) do
    if type(current) ~= "table" then return nil end
    local num = tonumber(part)
    if num ~= nil and current[num] ~= nil then
      current = current[num]
    else
      current = current[part]
    end
    if current == nil then return nil end
  end

  if check_length then
    if type(current) == "table" then
      return #current
    elseif type(current) == "string" then
      return #current
    else
      return nil
    end
  end

  return current
end

---Evaluate a single assertion against a response
---@param ast RestAssertion
---@param res RestResponse
---@return { passed: boolean, expr: string, actual: any, expected: any, line_num: integer, message: string }
function M.evaluate(ast, res)
  local actual = nil
  local passed = false

  if ast.type == "status" then
    actual = res.status
    if ast.op == "==" then
      passed = (actual == ast.expected)
    elseif ast.op == "!=" then
      passed = (actual ~= ast.expected)
    end

  elseif ast.type == "time" then
    actual = res.timing.total_ms
    local exp = ast.expected
    if ast.op == "<"  then passed = (actual < exp)
    elseif ast.op == "<=" then passed = (actual <= exp)
    elseif ast.op == ">"  then passed = (actual > exp)
    elseif ast.op == ">=" then passed = (actual >= exp)
    elseif ast.op == "==" then passed = (actual == exp)
    end

  elseif ast.type == "header" then
    actual = res.headers[ast.target:lower()]
    local exp = tostring(ast.expected)
    if ast.op == "contains" then
      passed = (actual ~= nil and tostring(actual):find(exp, 1, true) ~= nil)
    elseif ast.op == "==" then
      passed = (actual ~= nil and tostring(actual) == exp)
    elseif ast.op == "!=" then
      passed = (actual ~= exp)
    elseif ast.op == "exists" then
      passed = (actual ~= nil)
    end

  elseif ast.type == "body" then
    local decoded_body = nil
    if res.is_json then
      pcall(function() decoded_body = vim.json.decode(res.body) end)
    end

    actual = M.get_path_value(decoded_body, ast.target)
    local exp = ast.expected

    if ast.op == "==" then
      if type(actual) == "table" and type(exp) == "table" then
        passed = deep_equal(actual, exp)
      else
        passed = (actual == exp)
      end
    elseif ast.op == "!=" then
      if type(actual) == "table" and type(exp) == "table" then
        passed = not deep_equal(actual, exp)
      else
        passed = (actual ~= exp)
      end
    elseif ast.op == "<" and type(actual) == "number" and type(exp) == "number" then
      passed = (actual < exp)
    elseif ast.op == "<=" and type(actual) == "number" and type(exp) == "number" then
      passed = (actual <= exp)
    elseif ast.op == ">" and type(actual) == "number" and type(exp) == "number" then
      passed = (actual > exp)
    elseif ast.op == ">=" and type(actual) == "number" and type(exp) == "number" then
      passed = (actual >= exp)
    elseif ast.op == "contains" then
      if type(actual) == "table" then
        for _, item in ipairs(actual) do
          if deep_equal(item, exp) or (type(item) == "string" and type(exp) == "string" and item:find(exp, 1, true)) then
            passed = true
            break
          end
        end
      elseif type(actual) == "string" and type(exp) == "string" then
        passed = (actual:find(exp, 1, true) ~= nil)
      end
    elseif ast.op == "exists" then
      passed = (actual ~= nil)
    elseif ast.op == "empty" then
      passed = (actual == nil or actual == "" or (type(actual) == "table" and #actual == 0))
    elseif ast.op == "not_empty" then
      passed = (actual ~= nil and actual ~= "" and (type(actual) ~= "table" or #actual > 0))
    end
  end

  local msg = ""
  if not passed then
    local actual_str = (actual == nil and "nil" or vim.inspect(actual):gsub("\n", " "))
    if #actual_str > 60 then actual_str = actual_str:sub(1, 57) .. "..." end
    local exp_str = (ast.expected == nil and "nil" or vim.inspect(ast.expected):gsub("\n", " "))
    msg = string.format("Expected %s %s %s, got: %s", ast.target, ast.op, exp_str, actual_str)
  end

  return {
    passed = passed,
    expr = ast.raw,
    actual = actual,
    expected = ast.expected,
    line_num = ast.line_num,
    message = msg,
  }
end

---Run all assertions for a request and update buffer diagnostics
---@param bufnr integer
---@param assertions RestAssertion[]
---@param res RestResponse
---@return { all_passed: boolean, results: table[] }
function M.run_all(bufnr, assertions, res)
  local results = {}
  local all_passed = true
  local diagnostics = {}

  for _, ast in ipairs(assertions) do
    local eval_res = M.evaluate(ast, res)
    table.insert(results, eval_res)
    if not eval_res.passed then
      all_passed = false
      if vim.api.nvim_buf_is_valid(bufnr) and ast.line_num > 0 then
        table.insert(diagnostics, {
          bufnr = bufnr,
          lnum = ast.line_num - 1,
          col = 0,
          severity = vim.diagnostic.severity.ERROR,
          source = "super-rest-master",
          message = "✖ @expect failed: " .. eval_res.message,
        })
      end
    end
  end

  -- Update Neovim diagnostic list for this buffer
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.set(NS_DIAGNOSTICS, bufnr, diagnostics)
  end

  return {
    all_passed = all_passed,
    results = results,
  }
end

return M
