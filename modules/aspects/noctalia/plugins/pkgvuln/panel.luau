-- pkgvuln panel: the findings behind the bar widget's number.
--
-- Rows come straight from `pkgvuln report --json`, so the priority, the KEV
-- flag and the CVSS score are the report's own verdicts; this script only
-- decides how to draw them. Clicking a row copies the advisory id, which is the
-- thing you paste into an issue tracker or a whitelist entry.

local REPORT_COMMAND = noctalia.getConfig("command") or "pkgvuln-report"

local GLYPH = { exploited = "flame", high = "alert-triangle", normal = "shield-half" }
local COLOR = { exploited = "error", high = "primary" }

local report = nil
local failure = nil
local busy = false
local busySince = 0
local scanning = false

-- See widget.luau: a run that never calls back must not wedge the panel.
local STALL_MS = 10000

local RANK = { exploited = 1, high = 2, normal = 3 }

-- The report is name-sorted; the panel should lead with the exploited ones.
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

local function countExploited(data)
  local exploited = 0
  for _, package in ipairs(data.current or {}) do
    for _, advisory in ipairs(package.advisories or {}) do
      if advisory.kev then
        exploited = exploited + 1
      end
    end
  end
  return exploited
end

local function advisoryLine(advisory)
  if advisory == nil then
    return "advisory data missing"
  end
  local bits = { advisory.id }
  if advisory.cvss_v3 then
    table.insert(bits, string.format("CVSS %.1f", advisory.cvss_v3))
  elseif advisory.severity then
    table.insert(bits, advisory.severity)
  end
  if advisory.kev then
    table.insert(bits, "CISA KEV")
  elseif advisory.epss and advisory.epss >= 0.001 then
    table.insert(bits, string.format("EPSS %.3f", advisory.epss))
  end
  return table.concat(bits, "  ")
end

local function buildRow(package)
  local priority = package.worst or "normal"
  local advisory = (package.advisories or {})[1]
  local children = {
    ui.glyph({ name = GLYPH[priority] or GLYPH.normal, size = 16, color = COLOR[priority] }),
    ui.column({ gap = 1, flexGrow = 1 }, {
      ui.label({
        text = package.name .. " " .. (package.version or ""),
        fontWeight = "bold",
        maxLines = 1,
      }),
      ui.label({
        text = advisoryLine(advisory),
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 1,
      }),
    }),
  }

  local extra = #(package.advisories or {}) - 1
  if extra > 0 then
    table.insert(
      children,
      ui.label({ text = string.format("+%d", extra), fontSize = 11, color = "on_surface_variant" })
    )
  end

  return ui.row({
    key = package.store_path,
    gap = 10,
    align = "center",
    paddingV = 6,
    paddingH = 8,
    radius = 8,
    onClick = function()
      if advisory then
        noctalia.copyToClipboard(advisory.id, "text/plain")
        noctalia.notify("pkgvuln", advisory.id .. " copied to the clipboard")
      end
    end,
  }, children)
end

local function buildOutdatedRow(package)
  -- Same shape as a finding row, different sentence: this one is "older than
  -- what nixpkgs builds", which is not a vulnerability and must not look like
  -- an exploited one.
  local note = string.format(
    "%s -> %s",
    package.version or "?",
    package.nixpkgs_version or "?"
  )
  if package.attr and package.attr ~= "" then
    note = note .. "  " .. package.attr
  end
  if package.confidence == "unsure" then
    note = note .. "  unverified"
  elseif package.in_pin == false then
    note = note .. "  not built by this pin"
  end

  return ui.row({
    key = "outdated:" .. (package.store_path or package.name),
    gap = 10,
    align = "center",
    paddingV = 5,
    paddingH = 8,
    radius = 8,
    onClick = function()
      local target = package.attr and ("nixpkgs." .. package.attr) or package.name
      noctalia.copyToClipboard(target, "text/plain")
      noctalia.notify("pkgvuln", target .. " copied to the clipboard")
    end,
  }, {
    ui.glyph({ name = "shield-check", size = 14, color = "on_surface_variant" }),
    ui.column({ gap = 1, flexGrow = 1 }, {
      ui.label({
        text = package.name .. " " .. (package.version or ""),
        maxLines = 1,
      }),
      ui.label({
        text = note,
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 1,
      }),
    }),
  })
end

local function buildTree()
  local header = ui.row({ gap = 8, align = "center", paddingH = 8 }, {
    ui.glyph({ name = "shield-check", size = 18, color = "primary" }),
    ui.column({ gap = 1, flexGrow = 1 }, {
      ui.label({ text = "Vulnerable packages", fontWeight = "bold" }),
      ui.label({
        text = report and string.format(
          "snapshot %d · %s",
          report.snapshot.id,
          report.snapshot.taken_at
        ) or (failure and ("error: " .. failure) or "reading…"),
        fontSize = 11,
        color = "on_surface_variant",
        maxLines = 2,
      }),
    }),
  })

  local children = { header }

  if report then
    local total = #(report.current or {})
    local exploited = countExploited(report)
    local masked = #(report.masked or {})
    -- Recorded by `pkgvuln run`; nil until the version check has run for this
    -- snapshot, which is not the same as "nothing is outdated".
    local drift = report.outdated
    local outdated = (drift and drift.counts and drift.counts.outdated) or 0
    local summary = { string.format("%d packages", total) }
    if exploited > 0 then
      table.insert(summary, string.format("%d actively exploited", exploited))
    end
    if masked > 0 then
      table.insert(summary, string.format("%d whitelisted", masked))
    end
    if outdated > 0 then
      table.insert(summary, string.format("%d newer in nixpkgs", outdated))
    end
    table.insert(children, ui.label({
      text = table.concat(summary, " · "),
      fontSize = 12,
      color = exploited > 0 and "error" or "on_surface_variant",
      paddingH = 8,
    }))
    table.insert(children, ui.separator({ spacing = 6 }))

    local rows = {}
    if total == 0 then
      table.insert(children, ui.label({
        text = "No un-whitelisted findings in the last snapshot.",
        paddingH = 8,
        color = "on_surface_variant",
      }))
    else
      for _, package in ipairs(worstFirst(report.current)) do
        table.insert(rows, buildRow(package))
      end
    end

    if outdated > 0 then
      table.insert(rows, ui.label({
        text = string.format("%d package(s) with a newer version in nixpkgs", outdated),
        fontSize = 11,
        fontWeight = "bold",
        color = "on_surface_variant",
        paddingH = 8,
        paddingV = 6,
      }))
      for _, package in ipairs(drift.outdated or {}) do
        table.insert(rows, buildOutdatedRow(package))
      end
    end

    if #rows > 0 then
      table.insert(children, ui.scroll({ flexGrow = 1, gap = 2 }, rows))
    end
  else
    table.insert(children, ui.spacer({ flexGrow = 1 }))
  end

  table.insert(children, ui.separator({ spacing = 6 }))
  table.insert(children, ui.row({ gap = 8, paddingH = 8, justify = "end" }, {
    ui.button({
      text = scanning and "Scanning…" or "Rescan",
      glyph = "refresh",
      variant = "secondary",
      controlSize = "sm",
      enabled = not scanning,
      tooltip = "Run `pkgvuln scan` now, then re-read the report",
      onClick = "onRescan",
    }),
    ui.button({
      text = "Reload",
      glyph = "reload",
      variant = "ghost",
      controlSize = "sm",
      enabled = not busy,
      onClick = "onReload",
    }),
  }))

  -- The panel host gives the rendered tree its own flex item; without flexGrow
  -- here the column shrinks to its content, leaving the scroll with no bounded
  -- height to scroll inside.
  return ui.column({ gap = 4, padding = 10, fill = "surface_container/0.4", flexGrow = 1 }, children)
end

local function draw()
  panel.render(buildTree())
end

local function readReport()
  if busy and (noctalia.nowMs() - busySince) < STALL_MS then
    return
  end
  busy = true
  busySince = noctalia.nowMs()
  local started = noctalia.runAsync({ REPORT_COMMAND }, function(result)
    busy = false
    if result.exitCode ~= 0 then
      failure = string.format(
        "%s exited %d: %s",
        REPORT_COMMAND,
        result.exitCode,
        ((result.stderr or ""):gsub("%s+$", ""))
      )
    else
      local decoded, err = noctalia.json.decode(result.stdout)
      if decoded == nil then
        failure = "could not parse the report: " .. tostring(err)
      else
        report = decoded
        failure = nil
      end
    end
    draw()
  end)
  if not started then
    busy = false
    failure = REPORT_COMMAND .. " could not be started"
    draw()
  end
end

function onRescan()
  if scanning then
    return
  end
  scanning = true
  draw()
  noctalia.runAsync({ "pkgvuln", "scan" }, function(result)
    scanning = false
    -- scan exits 0 whether or not it finds something; a non-zero exit is worth
    -- surfacing rather than hiding behind a stale report.
    if result.exitCode ~= 0 then
      noctalia.notifyError("pkgvuln scan failed", ((result.stderr or ""):gsub("%s+$", "")))
    end
    readReport()
  end)
end

function onReload()
  readReport()
end

function onOpen()
  readReport()
  draw()
end

function onIpc(event)
  if event == "refresh" then
    readReport()
  end
end