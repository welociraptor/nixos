-- k3s bar widget: whether the on-demand cluster is running, and a way into the
-- start/stop controls.
--
-- The unit is deliberately not enabled at boot, so the widget is the usual way
-- to start it. State comes from `systemctl show` (read-only, no polkit); the
-- panel's start/stop buttons go through systemctl and are authorised by the
-- narrow polkit rule in the noctalia-plugin-k3s aspect. `runAsync` takes an
-- argv, so none of this is shell-parsed.
--
-- Presentation is imperative (`setGlyph`/`setText`) because the bar only has
-- one glyph and a short state word; the tooltip and the panel carry the detail.

local UNIT = "k3s.service"

local REFRESH_SECONDS = tonumber(noctalia.getConfig("interval")) or 5

-- LoadState separates "unit missing" from "unit stopped"; Result is only
-- meaningful while the unit is failed; ActiveEnterTimestamp is the "since" line.
local PROPERTIES = "LoadState,ActiveState,SubState,Result,ActiveEnterTimestamp"

-- `systemctl show` is a local read. Ten seconds is far beyond its normal run
-- and only exists so a wedged call cannot keep `busy` set forever.
local STALL_MS = 10000
local STATUS_TIMEOUT_MS = 10000

local VIEW = {
  active = { glyph = "server", color = "primary", text = "on" },
  inactive = { glyph = "server-off", color = "on_surface", text = "off" },
  activating = { glyph = "loader", color = "primary", text = "starting" },
  deactivating = { glyph = "loader", color = "on_surface", text = "stopping" },
  reloading = { glyph = "loader", color = "primary", text = "reloading" },
  failed = { glyph = "alert-triangle", color = "error", text = "failed" },
  ["not-installed"] = { glyph = "alert-triangle", color = "error", text = "missing" },
  unknown = { glyph = "loader", color = "on_surface", text = "?" },
}

local info = nil
local failure = nil
local busy = false
local busySince = 0

local function trim(text)
  return ((text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- `systemctl show` prints one Key=Value per line.
local function parse(stdout)
  local values = {}
  for line in (stdout or ""):gmatch("[^\r\n]+") do
    local key, value = line:match("^([^=]+)=(.*)$")
    if key then
      values[key] = value
    end
  end
  return values
end

local function stateOf(values)
  if values == nil then
    return "unknown"
  end
  if values.LoadState == "not-found" then
    return "not-installed"
  end
  local active = values.ActiveState or "unknown"
  if
    active == "active"
    or active == "activating"
    or active == "deactivating"
    or active == "reloading"
    or active == "failed"
    or active == "inactive"
  then
    return active
  end
  return "unknown"
end

local function describe(values)
  if values == nil then
    return "unknown"
  end
  if values.LoadState == "not-found" then
    return "unit not installed"
  end
  local active = values.ActiveState or "unknown"
  local sub = values.SubState or ""
  if sub ~= "" then
    return string.format("%s (%s)", active, sub)
  end
  return active
end

local function render()
  if info == nil and failure == nil then
    barWidget.setGlyph("loader")
    barWidget.setText("...")
    barWidget.setGlyphColor("on_surface")
    barWidget.setTooltip({ { "k3s", "reading unit state..." } })
    return
  end

  if failure then
    barWidget.setGlyph("alert-triangle")
    barWidget.setText("?")
    barWidget.setGlyphColor("error")
    barWidget.setTooltip({ { "k3s", "systemctl: " .. failure } })
    return
  end

  local state = stateOf(info)
  local entry = VIEW[state] or VIEW.unknown

  barWidget.setGlyph(entry.glyph)
  barWidget.setText(entry.text)
  barWidget.setGlyphColor(entry.color)

  local rows = { { "k3s", describe(info) } }
  if state == "active" and info.ActiveEnterTimestamp ~= nil and info.ActiveEnterTimestamp ~= "" then
    table.insert(rows, { "since", info.ActiveEnterTimestamp })
  end
  if state == "failed" and info.Result ~= nil and info.Result ~= "success" then
    table.insert(rows, { "result", info.Result })
  end
  table.insert(rows, { "mode", "manual start, not enabled at boot" })
  barWidget.setTooltip(rows)
end

local function refresh()
  if busy and (noctalia.nowMs() - busySince) < STALL_MS then
    return
  end
  busy = true
  busySince = noctalia.nowMs()

  local started = noctalia.runAsync(
    { "systemctl", "--no-pager", "show", UNIT, "--property=" .. PROPERTIES },
    function(result)
      busy = false
      if result.timedOut then
        info = nil
        failure = "systemctl show timed out"
      elseif result.exitCode ~= 0 then
        info = nil
        failure = trim(result.stderr)
      else
        info = parse(result.stdout)
        failure = nil
      end
      render()
    end,
    STATUS_TIMEOUT_MS
  )

  if not started then
    busy = false
    info = nil
    failure = "could not run systemctl"
    render()
  end
end

function update()
  -- Set here as well as at load: the host may attach the entry after the
  -- top-level interval was applied, the same reason pkgvuln does it twice.
  noctalia.setUpdateInterval(REFRESH_SECONDS * 1000)
  refresh()
end

function onClick()
  noctalia.togglePanel("welociraptor/k3s:details")
end

function onIpc(event)
  if event == "refresh" then
    refresh()
  end
end

-- Fill the widget immediately rather than after one interval.
noctalia.setUpdateInterval(REFRESH_SECONDS * 1000)
refresh()
render()