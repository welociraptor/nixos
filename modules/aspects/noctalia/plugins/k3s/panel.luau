-- k3s panel: the unit state behind the bar widget's glyph, plus the start,
-- stop and restart controls.
--
-- The service direction is `systemctl show` for state and `systemctl
-- start|stop|restart` for actions. The latter is authorised by the narrow
-- polkit rule in the k3s aspect, so no password dialog is needed. Node
-- readiness is a follow-up read through `k3s kubectl`; it only runs while the
-- unit is active, and a failure there is shown as "API not ready yet" rather
-- than treated as a unit failure.
--
-- The panel polls on its own interval because the cluster can also be started
-- or stopped from a terminal. The bar widget polls independently.

local UNIT = "k3s.service"
local REFRESH_SECONDS = tonumber(noctalia.getConfig("interval")) or 5
local KUBECONFIG = "/etc/rancher/k3s/k3s.yaml"
local PROPERTIES = "LoadState,ActiveState,SubState,Result,ActiveEnterTimestamp,ActiveEnterTimestampMonotonic"

local STATUS_STALL_MS = 10000
local STATUS_TIMEOUT_MS = 10000
local NODES_STALL_MS = 10000
-- `k3s kubectl` can wait for the API right after a start.
local NODES_TIMEOUT_MS = 30000

-- A cold start can legitimately take a while. This only frees the buttons if
-- runAsync never calls back; it cannot cancel the queued systemd job.
local ACTION_STALL_MS = 180000
-- Noctalia's runAsync defaults to a 5s capture timeout. The k3s start job took
-- about 8s on this host, so the default killed the systemctl client and
-- reported failure while systemd went on to start the unit. 60s is the
-- maximum runAsync accepts, and it is still a client-side bound: a slower job
-- keeps running and the status poll reports its real outcome.
local ACTION_TIMEOUT_MS = 60000

local GLYPH = {
  active = "server",
  inactive = "server-off",
  activating = "loader",
  deactivating = "loader",
  reloading = "loader",
  failed = "alert-triangle",
  ["not-installed"] = "alert-triangle",
  unknown = "loader",
}

local COLOR = {
  active = "primary",
  activating = "primary",
  reloading = "primary",
  failed = "error",
  ["not-installed"] = "error",
}

local STATE_TEXT = {
  active = "active",
  inactive = "inactive",
  activating = "starting",
  deactivating = "stopping",
  reloading = "reloading",
  failed = "failed",
  ["not-installed"] = "not installed",
  unknown = "unknown",
}

local ACTION_TEXT = {
  start = "Starting k3s...",
  stop = "Stopping k3s...",
  restart = "Restarting k3s...",
}

local info = nil
local failure = nil
local statusBusy = false
local statusSince = 0

local nodes = nil
local nodesFailure = nil
local nodesBusy = false
local nodesSince = 0

local action = nil
local actionSince = 0
local actionFailure = nil

-- Forward declaration: the status readers below call draw(), but the tree is
-- built further down. A `local function draw` there would not be visible to
-- them and would resolve to a nil global instead.
local draw

local function trim(text)
  return ((text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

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

local function formatUptime(seconds)
  if seconds < 60 then
    return string.format("%ds", seconds)
  end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    return string.format("%dm", minutes)
  end
  local hours = math.floor(minutes / 60)
  if hours < 48 then
    return string.format("%dh %02dm", hours, minutes % 60)
  end
  local days = math.floor(hours / 24)
  return string.format("%dd %02dh", days, hours % 24)
end

-- ActiveEnterTimestampMonotonic is microseconds since boot; /proc/uptime is
-- seconds, so the difference is the active duration without parsing a wall
-- clock timestamp.
local function uptimeOf(values)
  if values == nil then
    return nil
  end
  local monotonic = tonumber(values.ActiveEnterTimestampMonotonic or "0") or 0
  if monotonic <= 0 then
    return nil
  end
  local raw = noctalia.readFile("/proc/uptime")
  if raw == nil then
    return nil
  end
  local now = tonumber(raw:match("^(%d+%.?%d*)"))
  if now == nil then
    return nil
  end
  local seconds = math.floor(now - monotonic / 1000000)
  if seconds < 0 then
    return nil
  end
  return seconds
end

local function nodeLine(state)
  if state ~= "active" then
    return nil
  end
  if nodesFailure then
    return "API not ready: " .. nodesFailure
  end
  if nodes == nil then
    return "reading..."
  end
  if nodes.total == 0 then
    return "no nodes registered yet"
  end
  return string.format("%d/%d node ready", nodes.ready, nodes.total)
end

local function readNodes()
  if nodesBusy and (noctalia.nowMs() - nodesSince) < NODES_STALL_MS then
    return
  end
  nodesBusy = true
  nodesSince = noctalia.nowMs()

  local started = noctalia.runAsync(
    { "env", "KUBECONFIG=" .. KUBECONFIG, "k3s", "kubectl", "get", "nodes", "-o", "json" },
    function(result)
      nodesBusy = false
      if result.timedOut then
        nodes = nil
        nodesFailure = "kubectl timed out"
      elseif result.exitCode ~= 0 then
        nodes = nil
        nodesFailure = trim(result.stderr)
      else
        local decoded, err = noctalia.json.decode(result.stdout)
        if type(decoded) ~= "table" then
          nodes = nil
          nodesFailure = "could not parse kubectl output: " .. tostring(err or "not an object")
        else
          local items = type(decoded.items) == "table" and decoded.items or {}
          local total = 0
          local ready = 0
          for _, node in ipairs(items) do
            total = total + 1
            local conditions = type(node.status) == "table"
                and type(node.status.conditions) == "table"
                and node.status.conditions
              or {}
            for _, condition in ipairs(conditions) do
              if condition.type == "Ready" and condition.status == "True" then
                ready = ready + 1
              end
            end
          end
          nodes = { total = total, ready = ready }
          nodesFailure = nil
        end
      end
      draw()
    end,
    NODES_TIMEOUT_MS
  )

  if not started then
    nodesBusy = false
    nodesFailure = "could not run k3s kubectl"
    draw()
  end
end

local function readStatus()
  if statusBusy and (noctalia.nowMs() - statusSince) < STATUS_STALL_MS then
    return
  end
  statusBusy = true
  statusSince = noctalia.nowMs()

  local started = noctalia.runAsync(
    { "systemctl", "--no-pager", "show", UNIT, "--property=" .. PROPERTIES },
    function(result)
      statusBusy = false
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

      local state = stateOf(info)
      if state == "active" then
        readNodes()
      else
        nodes = nil
        nodesFailure = nil
      end
      draw()
    end,
    STATUS_TIMEOUT_MS
  )

  if not started then
    statusBusy = false
    info = nil
    failure = "could not run systemctl"
    draw()
  end
end

local function refresh()
  readStatus()
end

local function detailRow(key, value)
  return ui.row({ gap = 8, paddingH = 8, paddingV = 2, align = "start" }, {
    ui.label({
      text = key,
      width = 96,
      fontSize = 11,
      color = "on_surface_variant",
    }),
    ui.label({
      text = value,
      fontSize = 11,
      flexGrow = 1,
      maxLines = 2,
    }),
  })
end

local function buildTree()
  local state = stateOf(info)
  local glyph = GLYPH[state] or GLYPH.unknown
  local color = COLOR[state]

  local statusText
  if failure then
    statusText = "status error: " .. failure
  elseif info == nil then
    statusText = "reading..."
  else
    statusText = describe(info)
    local uptime = uptimeOf(info)
    if uptime then
      statusText = statusText .. " · up " .. formatUptime(uptime)
    end
  end

  local children = {
    ui.row({ gap = 10, align = "center", paddingH = 8 }, {
      ui.glyph({ name = glyph, size = 22, color = color }),
      ui.column({ gap = 1, flexGrow = 1 }, {
        ui.label({ text = "k3s cluster", fontWeight = "bold" }),
        ui.label({
          text = statusText,
          fontSize = 11,
          color = "on_surface_variant",
          maxLines = 2,
        }),
      }),
    }),
    ui.separator({ spacing = 6 }),
  }

  if info then
    table.insert(children, detailRow("state", describe(info)))
    if info.ActiveEnterTimestamp ~= nil and info.ActiveEnterTimestamp ~= "" then
      table.insert(children, detailRow("since", info.ActiveEnterTimestamp))
    end
    if state == "failed" and info.Result ~= nil and info.Result ~= "success" then
      table.insert(children, detailRow("result", info.Result))
    end
  end

  local nodesText = nodeLine(state)
  if nodesText then
    table.insert(children, detailRow("nodes", nodesText))
  end
  table.insert(children, detailRow("mode", "manual start, not enabled at boot"))

  if actionFailure then
    table.insert(children, ui.label({
      text = actionFailure,
      fontSize = 11,
      color = "error",
      paddingH = 8,
      paddingV = 4,
      maxLines = 3,
    }))
  end

  if action then
    table.insert(children, ui.label({
      text = ACTION_TEXT[action] or ("Running " .. action .. "..."),
      fontSize = 11,
      color = "primary",
      paddingH = 8,
      paddingV = 4,
    }))
  end

  -- Push the controls to the bottom; the detail block above keeps its natural
  -- height, and without this the fixed panel height would leave them mid-card.
  table.insert(children, ui.spacer({ flexGrow = 1 }))
  table.insert(children, ui.separator({ spacing = 6 }))

  local working = action ~= nil and (noctalia.nowMs() - actionSince) < ACTION_STALL_MS
  local canStart = state == "inactive" or state == "failed"
  local canStop = state == "active" or state == "activating" or state == "reloading"
  local canRestart = state == "active"

  table.insert(children, ui.row({ gap = 8, paddingH = 8, justify = "end" }, {
    ui.button({
      text = "Start",
      glyph = "player-play",
      variant = "primary",
      controlSize = "sm",
      enabled = canStart and not working,
      tooltip = "Start the k3s unit",
      onClick = "onStart",
    }),
    ui.button({
      text = "Stop",
      glyph = "player-stop",
      variant = "secondary",
      controlSize = "sm",
      enabled = canStop and not working,
      tooltip = "Stop the k3s unit",
      onClick = "onStop",
    }),
    ui.button({
      text = "Restart",
      glyph = "reload",
      variant = "ghost",
      controlSize = "sm",
      enabled = canRestart and not working,
      tooltip = "Restart the k3s unit",
      onClick = "onRestart",
    }),
    ui.button({
      text = "Refresh",
      glyph = "refresh",
      variant = "ghost",
      controlSize = "sm",
      -- refresh() has its own stall guard, so a wedged read must not leave the
      -- only control that can retry it disabled.
      enabled = true,
      tooltip = "Read the unit state again",
      onClick = "onReload",
    }),
  }))

  -- The panel host gives the rendered tree its own flex item; without flexGrow
  -- here the column shrinks to its content, leaving the spacer nothing to push
  -- against.
  return ui.column({ gap = 4, padding = 10, fill = "surface_container/0.4", flexGrow = 1 }, children)
end

draw = function()
  panel.render(buildTree())
end

local function runAction(verb)
  local now = noctalia.nowMs()
  if action ~= nil and (now - actionSince) < ACTION_STALL_MS then
    return
  end

  action = verb
  actionSince = now
  actionFailure = nil
  draw()

  local started = noctalia.runAsync({ "systemctl", verb, UNIT }, function(result)
    action = nil
    if result.timedOut then
      actionFailure = string.format(
        "systemctl %s did not finish within 60s; the status below will show the result",
        verb
      )
    elseif result.exitCode ~= 0 then
      actionFailure = string.format("systemctl %s failed: %s", verb, trim(result.stderr))
      noctalia.notifyError("k3s: systemctl " .. verb .. " failed", actionFailure)
    end
    refresh()
    draw()
  end, ACTION_TIMEOUT_MS)

  if not started then
    action = nil
    actionFailure = "could not run systemctl"
    draw()
  end
end

function update()
  noctalia.setUpdateInterval(REFRESH_SECONDS * 1000)

  -- If a systemctl invocation never calls back, free the controls rather than
  -- leaving them disabled for the rest of the panel's life. The queued systemd
  -- job is unaffected; the status polls are what show its real outcome.
  if action ~= nil and (noctalia.nowMs() - actionSince) >= ACTION_STALL_MS then
    action = nil
    actionFailure = "systemctl did not report completion"
  end

  refresh()
end

function onOpen()
  draw()
  refresh()
end

function onStart()
  runAction("start")
end

function onStop()
  runAction("stop")
end

function onRestart()
  runAction("restart")
end

function onReload()
  refresh()
end

function onIpc(event)
  if event == "refresh" then
    refresh()
  end
end

noctalia.setUpdateInterval(REFRESH_SECONDS * 1000)