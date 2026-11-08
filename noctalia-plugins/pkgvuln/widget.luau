-- pkgvuln bar widget: how many installed packages carry a known advisory.
--
-- The data comes from `pkgvuln-report`, installed by the NixOS configuration
-- next to `pkgvuln`. That wrapper runs `pkgvuln report --json` against the same
-- whitelist the systemd unit uses, so the widget and the unit can never
-- disagree about what counts as a finding, and the Luau side never has to know
-- where the database or the whitelist live.
--
-- Presentation is imperative (`setGlyph`/`setText`) rather than a `ui.*` tree:
-- the bar only has one glyph and one number to show, so the tooltip and the
-- panel carry the detail instead.

local REFRESH_SECONDS = tonumber(noctalia.getConfig("interval")) or 60
local REPORT_COMMAND = noctalia.getConfig("command") or "pkgvuln-report"

local GLYPH = {
  clean = "shield-check",
  normal = "shield-half",
  high = "shield-exclamation",
  exploited = "shield-x",
}

-- Lower is worse; used to pick the glyph and colour for the whole widget.
local RANK = { exploited = 1, high = 2, normal = 3 }

local report = nil
local failure = nil
local busy = false
local busySince = 0

-- A run that never calls back would otherwise wedge the widget forever: `busy`
-- would stay set and every later tick would return early. Ten seconds is far
-- beyond the 0.3 s the report takes.
local STALL_MS = 10000

local function summarise(data)
  local packages = data.current or {}
  local exploited = 0

  for _, package in ipairs(packages) do
    for _, advisory in ipairs(package.advisories or {}) do
      if advisory.kev then
        exploited = exploited + 1
      end
    end
  end

  local worst = nil
  for _, package in ipairs(packages) do
    local priority = package.worst or "normal"
    if worst == nil or (RANK[priority] or 3) < (RANK[worst] or 3) then
      worst = priority
    end
  end

  -- `outdated` is the last nixpkgs comparison, recorded by `pkgvuln run`. It is
  -- absent until the version check has run for this snapshot, and must not be
  -- confused with "no drift".
  local drift = data.outdated
  local counts = drift and drift.counts or {}
  return #packages, exploited, worst, counts.outdated or 0, drift
end

-- The report is name-sorted; the tooltip should lead with what is dangerous.
local function worstFirst(packages)
  local ordered = {}
  for _, package in ipairs(packages) do
    table.insert(ordered, package)
  end
  table.sort(ordered, function(left, right)
    return (RANK[left.worst] or 3) < (RANK[right.worst] or 3)
  end)
  return ordered
end

local function render()
  if report == nil then
    barWidget.setGlyph("shield-question")
    barWidget.setText("")
    if failure then
      barWidget.setGlyphColor("error")
      barWidget.setTooltip("pkgvuln: " .. failure)
    else
      barWidget.setGlyphColor("on_surface")
      barWidget.setTooltip("pkgvuln: reading the report…")
    end
    return
  end

  local total, exploited, worst, outdated, drift = summarise(report)

  if total == 0 then
    barWidget.setGlyph(GLYPH.clean)
  else
    barWidget.setGlyph(GLYPH[worst] or GLYPH.normal)
  end

  -- The badge carries the advisory count. When there is none, it carries the
  -- outdated count instead, so drift is visible without hovering; the tooltip
  -- always spells out which number this is.
  if total > 0 then
    barWidget.setText(tostring(total))
  elseif outdated > 0 then
    barWidget.setText(tostring(outdated))
  else
    barWidget.setText("")
  end

  if exploited > 0 then
    barWidget.setGlyphColor("error")
  elseif worst == "high" then
    barWidget.setGlyphColor("primary")
  else
    -- "on_surface" with the default mode means "keep the configured colour",
    -- which is what a clean widget should do rather than pin a fixed one.
    barWidget.setGlyphColor("on_surface")
  end

  if total == 0 and outdated == 0 then
    barWidget.setTooltip("pkgvuln: no findings")
    return
  end

  local rows = {
    {
      "pkgvuln",
      string.format("%d packages, %d actively exploited", total, exploited),
    },
  }
  if drift then
    table.insert(rows, {
      "versions",
      outdated > 0
          and string.format("%d with a newer version in nixpkgs", outdated)
        or (drift.verified and "all at the pinned versions" or "no newer versions found"),
    })
  end
  for index, package in ipairs(worstFirst(report.current)) do
    if index > 6 then
      break
    end
    -- Tooltip rows are key/value: the package is the key, so the value carries
    -- its version and the advisory that put it there.
    local advisory = (package.advisories or {})[1]
    local value = package.version or ""
    if advisory then
      value = value .. "  " .. advisory.id
      if advisory.cvss_v3 then
        value = value .. string.format("  %.1f", advisory.cvss_v3)
      end
      if advisory.kev then
        value = value .. "  KEV"
      end
    end
    table.insert(rows, { package.name, value })
  end
  if total > 6 then
    table.insert(rows, { "…", string.format("%d more, click for the list", total - 6) })
  end
  barWidget.setTooltip(rows)
end

local function refresh()
  if busy and (noctalia.nowMs() - busySince) < STALL_MS then
    return
  end
  busy = true
  busySince = noctalia.nowMs()

  -- Argument array, not a shell string: the command comes from a setting.
  local started = noctalia.runAsync({ REPORT_COMMAND }, function(result)
    busy = false
    if result.exitCode ~= 0 then
      failure = string.format(
        "%s exited %d: %s",
        REPORT_COMMAND,
        result.exitCode,
        ((result.stderr or ""):gsub("%s+$", ""))
      )
      return
    end

    local decoded, err = noctalia.json.decode(result.stdout)
    if decoded == nil then
      failure = "could not parse the report: " .. tostring(err)
      return
    end

    report = decoded
    failure = nil
    render()
  end)

  if not started then
    busy = false
    failure = REPORT_COMMAND .. " could not be started"
    render()
  end
end

function update()
  -- Also set here, not only at load: the docs' widget example does the same,
  -- and a top-level call can be overwritten when the host attaches the entry.
  noctalia.setUpdateInterval(REFRESH_SECONDS * 1000)
  refresh()
end

function onClick()
  noctalia.togglePanel("welociraptor/pkgvuln:details")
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