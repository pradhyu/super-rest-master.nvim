local M = {}

---Render ASCII bar chart for network timing breakdown
---@param timing RestTiming
---@return string[]
function M.render_waterfall(timing)
  if not timing or timing.total_ms <= 0 then
    return {}
  end

  local total = timing.total_ms
  local bar_width = 30

  local function make_bar(val_ms)
    local ratio = math.min(1.0, val_ms / math.max(1, total))
    local filled = math.max(1, math.floor(ratio * bar_width))
    local empty = bar_width - filled
    return string.rep("█", filled) .. string.rep("░", empty)
  end

  local lines = {
    "─── Timing Waterfall ───────────────────────────────────────────────────────",
    string.format("  DNS Lookup:     %s  %4d ms", make_bar(timing.dns_ms), timing.dns_ms),
    string.format("  TCP Connect:    %s  %4d ms", make_bar(timing.connect_ms), timing.connect_ms),
    string.format("  TLS Handshake:  %s  %4d ms", make_bar(timing.tls_ms), timing.tls_ms),
    string.format("  TTFB (Server):  %s  %4d ms", make_bar(timing.ttfb_ms), timing.ttfb_ms),
    string.format("  Total Duration: %s  %4d ms", make_bar(total), total),
  }

  return lines
end

return M
