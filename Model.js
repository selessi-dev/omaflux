.pragma library

var MAX_HISTORY = 36
var MAX_DISKS = 10
var MAX_PROCS = 8
var MAX_CORES = 128

function clamp(value, lo, hi) {
  var n = Number(value)
  if (!isFinite(n)) return lo
  return Math.max(lo, Math.min(hi, n))
}

function clampPct(value) {
  return Math.round(clamp(value, 0, 100))
}

function cleanText(raw, maxLen) {
  var s = String(raw === undefined || raw === null ? "" : raw)
  s = s.replace(/[\x00-\x1f\x7f]/g, " ").replace(/\s+/g, " ").trim()
  if (maxLen && s.length > maxLen) s = s.slice(0, maxLen - 1) + "…"
  return s
}

// Neutralize markup characters before sending dynamic strings to any shared
// Omarchy tooltip or notification component whose Text.textFormat is AutoText.
function safeTooltip(raw) {
  return cleanText(raw, 240)
    .replace(/&/g, " ")
    .replace(/</g, "(")
    .replace(/>/g, ")")
}

function isSafeUserPid(pid) {
  var n = Number(pid)
  return isFinite(n) && Math.floor(n) === n && n >= 2 && n <= 4194304
}

function parseProbe(raw) {
  var out = {
    cpuModel: "",
    cpuThreads: 0,
    pageSize: 4096,
    cpuTempPath: "",
    gpuVendor: "none",
    gpuModel: "",
    gpuBusyPath: "",
    gpuVramUsedPath: "",
    gpuVramTotalPath: "",
    gpuTempPath: "",
    gpuHotspotPath: "",
    gpuPowerPath: "",
    gpuFanPath: "",
    hasNvidiaSmi: false,
    hasBtop: false,
    hasWlCopy: false,
    hasPsi: false
  }
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (!line) continue
    var tab = line.indexOf("\t")
    if (tab < 0) continue
    var key = line.slice(0, tab)
    var val = line.slice(tab + 1).trim()
    if (key === "cpuThreads") out.cpuThreads = Math.max(0, parseInt(val, 10) || 0)
    else if (key === "pageSize") {
      var ps = parseInt(val, 10)
      out.pageSize = (isFinite(ps) && ps >= 512 && ps <= 1048576) ? ps : 4096
    } else if (key === "hasNvidiaSmi") out.hasNvidiaSmi = val === "1"
    else if (key === "hasBtop") out.hasBtop = val === "1"
    else if (key === "hasWlCopy") out.hasWlCopy = val === "1"
    else if (key === "hasPsi") out.hasPsi = val === "1"
    else if (key in out) out[key] = cleanText(val, 160)
  }
  return out
}

function _parseCpuLine(parts) {
  var user = Number(parts[1]) || 0
  var nice = Number(parts[2]) || 0
  var sys = Number(parts[3]) || 0
  var idle = Number(parts[4]) || 0
  var iowait = Number(parts[5]) || 0
  var irq = Number(parts[6]) || 0
  var softirq = Number(parts[7]) || 0
  var steal = Number(parts[8]) || 0
  var total = user + nice + sys + idle + iowait + irq + softirq + steal
  return { total: total, idle: idle + iowait }
}

function parseCpuStat(raw, prevTotal, prevIdle) {
  var text = String(raw || "")
  var nl = text.indexOf("\n")
  var first = (nl >= 0 ? text.slice(0, nl) : text).trim()
  if (first.indexOf("cpu") !== 0) return { valid: false, total: prevTotal, idle: prevIdle, percent: -1 }
  var parts = first.split(/\s+/)
  if (parts.length < 5) return { valid: false, total: prevTotal, idle: prevIdle, percent: -1 }

  var cur = _parseCpuLine(parts)
  var pct = -1
  if (prevTotal > 0 && cur.total > prevTotal) {
    var dTotal = cur.total - prevTotal
    var dIdle = Math.max(0, cur.idle - prevIdle)
    pct = clampPct(100 * (1 - dIdle / dTotal))
  }
  return { valid: true, total: cur.total, idle: cur.idle, percent: pct }
}

// Parse per-core cpu0..cpuN deltas from the exact same /proc/stat buffer (zero extra I/O).
function parseCpuCores(raw, prevCores) {
  var lines = String(raw || "").split("\n")
  var prev = Array.isArray(prevCores) ? prevCores : []
  var nextState = []
  var percents = []

  for (var i = 1; i < lines.length && nextState.length < MAX_CORES; i++) {
    var line = lines[i].trim()
    if (!line) continue
    if (!/^cpu\d+\s/.test(line)) {
      if (line.indexOf("cpu") !== 0) break
      continue
    }
    var parts = line.split(/\s+/)
    if (parts.length < 5) continue
    var idx = nextState.length
    var cur = _parseCpuLine(parts)
    nextState.push(cur)

    var pct = 0
    if (idx < prev.length && prev[idx] && cur.total > prev[idx].total) {
      var dTotal = cur.total - prev[idx].total
      var dIdle = Math.max(0, cur.idle - prev[idx].idle)
      pct = clampPct(100 * (1 - dIdle / dTotal))
    }
    percents.push(pct)
  }

  return {
    valid: nextState.length > 0,
    state: nextState,
    percents: percents
  }
}

// Parse Linux PSI (/proc/pressure/{cpu,memory,io}) lines:
//   some avg10=1.25 avg60=0.40 avg300=0.10 total=12345
//   full avg10=0.00 avg60=0.00 avg300=0.00 total=0
function parsePsi(raw) {
  var lines = String(raw || "").split("\n")
  var some10 = 0
  var full10 = 0
  var valid = false

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    var m = line.match(/^(some|full)\s+avg10=([\d.]+)/)
    if (!m) continue
    valid = true
    var val = Number(m[2])
    if (!isFinite(val) || val < 0) val = 0
    if (m[1] === "some") some10 = Math.round(val * 10) / 10
    else if (m[1] === "full") full10 = Math.round(val * 10) / 10
  }

  var level = 0
  if (some10 >= 20 || full10 >= 5) level = 2
  else if (some10 >= 5 || full10 >= 2) level = 1

  return {
    valid: valid,
    someAvg10: some10,
    fullAvg10: full10,
    level: level
  }
}

function parseMemInfo(raw) {
  var totalKb = 0
  var availKb = -1
  var freeKb = 0
  var buffersKb = 0
  var cachedKb = 0
  var swapTotalKb = 0
  var swapFreeKb = 0
  var lines = String(raw || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (!line) continue
    var m = line.match(/^([A-Za-z0-9_()]+):\s+(\d+)/)
    if (!m) continue
    var k = m[1]
    var v = Number(m[2])
    if (k === "MemTotal") totalKb = v
    else if (k === "MemAvailable") availKb = v
    else if (k === "MemFree") freeKb = v
    else if (k === "Buffers") buffersKb = v
    else if (k === "Cached") cachedKb = v
    else if (k === "SwapTotal") swapTotalKb = v
    else if (k === "SwapFree") swapFreeKb = v
  }
  if (totalKb <= 0) {
    return {
      valid: false, percent: 0, usedBytes: 0, totalBytes: 0, totalKb: 0,
      swapPercent: 0, swapUsedBytes: 0, swapTotalBytes: 0
    }
  }
  var effectiveAvail = availKb >= 0 ? availKb : Math.min(totalKb, freeKb + buffersKb + cachedKb)
  var usedKb = Math.max(0, totalKb - effectiveAvail)
  var swapUsedKb = Math.max(0, swapTotalKb - swapFreeKb)
  return {
    valid: true,
    percent: clampPct((usedKb * 100) / totalKb),
    usedBytes: usedKb * 1024,
    totalBytes: totalKb * 1024,
    totalKb: totalKb,
    swapPercent: swapTotalKb > 0 ? clampPct((swapUsedKb * 100) / swapTotalKb) : 0,
    swapUsedBytes: swapUsedKb * 1024,
    swapTotalBytes: swapTotalKb * 1024
  }
}

function parseLoadAvg(raw) {
  var parts = String(raw || "").trim().split(/\s+/)
  if (parts.length < 4) return { valid: false, load1: 0, load5: 0, load15: 0, running: 0, total: 0 }
  var taskParts = parts[3].split("/")
  return {
    valid: true,
    load1: Number(parts[0]) || 0,
    load5: Number(parts[1]) || 0,
    load15: Number(parts[2]) || 0,
    running: parseInt(taskParts[0], 10) || 0,
    total: parseInt(taskParts[1], 10) || 0
  }
}

function parseUptime(raw) {
  var first = String(raw || "").trim().split(/\s+/)[0]
  var sec = Number(first)
  return isFinite(sec) && sec >= 0 ? Math.floor(sec) : 0
}

function isVirtualIface(name) {
  return name === "lo"
    || name.indexOf("docker") === 0
    || name.indexOf("br-") === 0
    || name.indexOf("veth") === 0
    || name.indexOf("virbr") === 0
    || name.indexOf("podman") === 0
    || name.indexOf("cni-") === 0
    || name.indexOf("tun") === 0
    || name.indexOf("wg") === 0
    || name.indexOf("tailscale") === 0
    || name.indexOf("lxc") === 0
    || name.indexOf("lxd") === 0
    || name.indexOf("incus") === 0
    || name.indexOf("waydroid") === 0
    || name.indexOf("zt") === 0
    || name.indexOf("dummy") === 0
    || name.indexOf("sit") === 0
}

function parseNetDev(raw, prevRx, prevTx, prevTs, nowTs) {
  var lines = String(raw || "").split("\n")
  var rxTotal = 0
  var txTotal = 0
  var bestIface = ""
  var bestBytes = -1
  var fallbackRx = 0
  var fallbackTx = 0
  var fallbackIface = ""
  var fallbackBytes = -1

  for (var i = 2; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    var colon = line.indexOf(":")
    if (colon < 0) continue
    var iface = line.slice(0, colon).trim()
    if (!iface || iface === "lo") continue
    var cols = line.slice(colon + 1).trim().split(/\s+/)
    if (cols.length < 10) continue
    var rx = Number(cols[0]) || 0
    var tx = Number(cols[8]) || 0
    var sum = rx + tx

    if (!isVirtualIface(iface)) {
      rxTotal += rx
      txTotal += tx
      if (sum > bestBytes) {
        bestBytes = sum
        bestIface = iface
      }
    } else {
      fallbackRx += rx
      fallbackTx += tx
      if (sum > fallbackBytes) {
        fallbackBytes = sum
        fallbackIface = iface
      }
    }
  }

  // If no physical interface was found (e.g. container/VPN-only host), use virtual counters.
  var effectiveRx = bestBytes >= 0 ? rxTotal : fallbackRx
  var effectiveTx = bestBytes >= 0 ? txTotal : fallbackTx

  var dt = (prevTs > 0 && nowTs > prevTs) ? (nowTs - prevTs) / 1000.0 : 0
  var rxRate = 0
  var txRate = 0
  var hasRate = false
  if (dt >= 0.15 && prevRx >= 0 && prevTx >= 0 && effectiveRx >= prevRx && effectiveTx >= prevTx) {
    rxRate = (effectiveRx - prevRx) / dt
    txRate = (effectiveTx - prevTx) / dt
    hasRate = true
  }

  return {
    rxBytes: effectiveRx,
    txBytes: effectiveTx,
    rxRate: rxRate,
    txRate: txRate,
    hasRate: hasRate,
    iface: cleanText(bestIface || fallbackIface, 24),
    ts: nowTs
  }
}

function isWholePhysicalDisk(devName) {
  return /^(nvme\d+n\d+|sd[a-z]+|vd[a-z]+|hd[a-z]+|xvd[a-z]+|mmcblk\d+)$/.test(devName)
}

// Parse /proc/diskstats for aggregate physical whole-disk read/write throughput (zero forks).
function parseDiskStats(raw, prevReadSec, prevWriteSec, prevTs, nowTs) {
  var lines = String(raw || "").split("\n")
  var readSec = 0
  var writeSec = 0
  var found = false

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    var cols = line.split(/\s+/)
    if (cols.length < 10) continue
    var dev = cols[2]
    if (!isWholePhysicalDisk(dev)) continue
    found = true
    readSec += Number(cols[5]) || 0
    writeSec += Number(cols[9]) || 0
  }

  var dt = (prevTs > 0 && nowTs > prevTs) ? (nowTs - prevTs) / 1000.0 : 0
  var readRate = 0
  var writeRate = 0
  var hasRate = false
  if (found && dt >= 0.15 && prevReadSec >= 0 && prevWriteSec >= 0 && readSec >= prevReadSec && writeSec >= prevWriteSec) {
    // Linux kernel diskstats sector size is always 512 bytes.
    readRate = ((readSec - prevReadSec) * 512) / dt
    writeRate = ((writeSec - prevWriteSec) * 512) / dt
    hasRate = true
  }

  return {
    valid: found,
    readSectors: readSec,
    writeSectors: writeSec,
    readRate: readRate,
    writeRate: writeRate,
    hasRate: hasRate,
    ts: nowTs
  }
}

function parseMilliC(raw) {
  var n = Number(String(raw || "").trim())
  if (!isFinite(n) || n <= 0 || n >= 150000) return -1
  return Math.round(n / 1000)
}

function parseMicroW(raw) {
  var n = Number(String(raw || "").trim())
  if (!isFinite(n) || n < 0) return -1
  return Math.round(n / 1000000)
}

function parseIntSafe(raw, fallback) {
  var n = Number(String(raw || "").trim())
  return isFinite(n) ? Math.round(n) : fallback
}

function parseNvidiaSmi(raw) {
  // Format: utilization.gpu, temperature.gpu, memory.used (MiB), memory.total (MiB), power.draw (W)
  var line = String(raw || "").trim().split("\n")[0] || ""
  var parts = line.split(",")
  if (parts.length < 4) return null
  var util = parseIntSafe(parts[0], -1)
  var temp = parseIntSafe(parts[1], -1)
  var memUsed = Number(String(parts[2] || "").trim())
  var memTotal = Number(String(parts[3] || "").trim())
  var power = parts.length > 4 ? Number(String(parts[4] || "").trim()) : -1
  return {
    usage: util,
    temp: temp,
    vramUsedBytes: isFinite(memUsed) && memUsed >= 0 ? memUsed * 1024 * 1024 : -1,
    vramTotalBytes: isFinite(memTotal) && memTotal > 0 ? memTotal * 1024 * 1024 : -1,
    powerW: isFinite(power) && power >= 0 ? Math.round(power) : -1
  }
}

function parseDisks(raw) {
  var lines = String(raw || "").trim().split("\n")
  var seenSources = Object.create(null)
  var mounts = []
  for (var i = 1; i < lines.length; i++) {
    var line = lines[i].trim()
    if (!line) continue
    // df -B1 --output=source,size,used,avail,pcent,target
    var m = line.match(/^(\S+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)%\s+(.+)$/)
    if (!m) continue
    var source = m[1]
    var size = Number(m[2]) || 0
    var used = Number(m[3]) || 0
    var avail = Number(m[4]) || 0
    var pct = clampPct(m[5])
    var target = cleanText(m[6], 64)

    if (size < 64 * 1024 * 1024) continue
    if (target.indexOf("/var/lib/omarchy/boot") === 0 || target.indexOf("/run/omarchy-boot") === 0) continue

    // Deduplicate btrfs/bind subvolumes sharing the same block device; prefer "/" if present.
    if (seenSources[source]) {
      if (target === "/") seenSources[source].mount = "/"
      continue
    }
    var item = {
      source: cleanText(source, 48),
      mount: target,
      sizeBytes: size,
      usedBytes: used,
      availBytes: avail,
      percent: pct
    }
    seenSources[source] = item
    mounts.push(item)
  }

  mounts.sort(function(a, b) {
    if (a.mount === "/") return -1
    if (b.mount === "/") return 1
    if (a.mount === "/boot") return 1
    if (b.mount === "/boot") return -1
    return b.sizeBytes - a.sizeBytes
  })
  return mounts.slice(0, MAX_DISKS)
}

// Parse TSV output from proc-sample.sh:
//   TOTAL\t<totalCpuJiffies>
//   MEMTOTAL\t<memTotalKb>
//   <pid>\t<starttime>\t<utime+stime>\t<rssPages>\t<comm>
function parseProcSnapshot(raw) {
  var lines = String(raw || "").split("\n")
  var totalTicks = 0
  var memTotalKb = 0
  var byKey = Object.create(null)
  var list = []

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (!line) continue
    var parts = line.split("\t")
    if (parts[0] === "TOTAL" && parts.length >= 2) {
      totalTicks = Number(parts[1]) || 0
      continue
    }
    if (parts[0] === "MEMTOTAL" && parts.length >= 2) {
      memTotalKb = Number(parts[1]) || 0
      continue
    }
    if (parts.length < 5) continue
    var pid = parseInt(parts[0], 10) || 0
    if (pid <= 0) continue
    var start = parts[1]
    var ticks = Number(parts[2])
    var rssPages = Number(parts[3])
    if (!isFinite(ticks) || ticks < 0) ticks = 0
    if (!isFinite(rssPages) || rssPages < 0) rssPages = 0
    var name = cleanText(parts.slice(4).join(" "), 28)
    if (!name) continue
    // Composite key (pid:starttime) prevents false spikes when the kernel reuses a PID.
    var key = pid + ":" + start
    var entry = {
      key: key,
      pid: pid,
      start: start,
      ticks: ticks,
      rssPages: rssPages,
      name: name
    }
    byKey[key] = entry
    list.push(entry)
  }

  return {
    valid: totalTicks > 0 && list.length > 0,
    totalTicks: totalTicks,
    memTotalKb: memTotalKb,
    byKey: byKey,
    list: list
  }
}

// Compute live interval CPU % (using exact /proc/stat jiffies delta) and RSS memory %
// from two consecutive proc-sample.sh snapshots, with optional app grouping and live filter.
function computeProcessDeltas(prevSnap, currSnap, opts) {
  var options = opts || {}
  var sort = options.sort === "mem" ? "mem" : "cpu"
  var mode = options.mode === "per-core" ? "per-core" : "total"
  var groupByName = !!options.groupByName
  var query = cleanText(options.filter || "", 64).toLowerCase()
  var threads = Math.max(1, Number(options.cpuThreads) || 1)
  var pageSize = Math.max(512, Number(options.pageSize) || 4096)
  var limit = Math.max(1, Number(options.limit) || MAX_PROCS)

  if (!currSnap || !currSnap.valid) {
    return { ready: false, cpuReady: false, processes: [] }
  }

  var dTotal = (prevSnap && prevSnap.valid && currSnap.totalTicks > prevSnap.totalTicks)
    ? (currSnap.totalTicks - prevSnap.totalTicks)
    : 0
  var hasCpuDelta = dTotal > 0

  if (sort === "cpu" && !hasCpuDelta) {
    return { ready: false, cpuReady: false, processes: [] }
  }

  var memTotalKb = currSnap.memTotalKb > 0
    ? currSnap.memTotalKb
    : Math.max(0, Number(options.fallbackMemTotalKb) || 0)
  var memTotalBytes = memTotalKb * 1024

  var rawItems = []
  for (var i = 0; i < currSnap.list.length; i++) {
    var cur = currSnap.list[i]
    var prev = hasCpuDelta ? prevSnap.byKey[cur.key] : null
    var dProc = prev ? Math.max(0, cur.ticks - prev.ticks) : 0
    var memBytes = cur.rssPages * pageSize

    // Skip zero-RSS kernel threads that did no CPU work during the interval.
    if (memBytes <= 0 && dProc <= 0) continue

    if (query) {
      var nameMatch = cur.name.toLowerCase().indexOf(query) >= 0
      var pidMatch = String(cur.pid).indexOf(query) >= 0
      if (!nameMatch && !pidMatch) continue
    }

    rawItems.push({
      key: cur.key,
      pid: cur.pid,
      name: cur.name,
      dProc: dProc,
      memBytes: memBytes
    })
  }

  var rows = []
  if (groupByName) {
    var groups = Object.create(null)
    for (var g = 0; g < rawItems.length; g++) {
      var it = rawItems[g]
      var existing = groups[it.name]
      if (!existing) {
        existing = {
          rowId: it.key,
          pid: it.pid,
          pids: [it.pid],
          count: 1,
          grouped: true,
          name: it.name,
          dProc: it.dProc,
          memBytes: it.memBytes
        }
        groups[it.name] = existing
        rows.push(existing)
      } else {
        existing.rowId = "grp:" + it.name
        existing.count += 1
        existing.pids.push(it.pid)
        existing.dProc += it.dProc
        existing.memBytes += it.memBytes
      }
    }
    for (var r = 0; r < rows.length; r++) {
      var gr = rows[r]
      var gCpuTotal = hasCpuDelta ? clamp((gr.dProc / dTotal) * 100, 0, 100) : -1
      var gCpuCore = hasCpuDelta ? clamp(gCpuTotal * threads, 0, 100 * threads) : -1
      var gDisplayCpu = hasCpuDelta ? (mode === "per-core" ? gCpuCore : gCpuTotal) : -1
      var gMemPct = memTotalBytes > 0 ? clamp((gr.memBytes * 100) / memTotalBytes, 0, 100) : 0
      gr.cpu = gDisplayCpu >= 0 ? Math.round(gDisplayCpu * 10) / 10 : -1
      gr.cpuTotal = gCpuTotal >= 0 ? Math.round(gCpuTotal * 10) / 10 : -1
      gr.cpuPerCore = gCpuCore >= 0 ? Math.round(gCpuCore * 10) / 10 : -1
      gr._cpuExact = gCpuTotal
      gr.memPercent = Math.round(gMemPct * 10) / 10
      delete gr.dProc
    }
  } else {
    for (var k = 0; k < rawItems.length; k++) {
      var p = rawItems[k]
      var cpuTotalRaw = hasCpuDelta ? clamp((p.dProc / dTotal) * 100, 0, 100) : -1
      var cpuCoreRaw = hasCpuDelta ? clamp(cpuTotalRaw * threads, 0, 100 * threads) : -1
      var displayCpuRaw = hasCpuDelta ? (mode === "per-core" ? cpuCoreRaw : cpuTotalRaw) : -1
      var memPctRaw = memTotalBytes > 0 ? clamp((p.memBytes * 100) / memTotalBytes, 0, 100) : 0

      rows.push({
        rowId: p.key,
        pid: p.pid,
        pids: [p.pid],
        count: 1,
        grouped: false,
        name: p.name,
        cpu: displayCpuRaw >= 0 ? Math.round(displayCpuRaw * 10) / 10 : -1,
        cpuTotal: cpuTotalRaw >= 0 ? Math.round(cpuTotalRaw * 10) / 10 : -1,
        cpuPerCore: cpuCoreRaw >= 0 ? Math.round(cpuCoreRaw * 10) / 10 : -1,
        _cpuExact: cpuTotalRaw,
        memBytes: p.memBytes,
        memPercent: Math.round(memPctRaw * 10) / 10
      })
    }
  }

  rows.sort(function(a, b) {
    if (sort === "mem") {
      if (b.memBytes !== a.memBytes) return b.memBytes - a.memBytes
      if (b._cpuExact !== a._cpuExact) return b._cpuExact - a._cpuExact
      return a.pid - b.pid
    }
    if (b._cpuExact !== a._cpuExact) return b._cpuExact - a._cpuExact
    if (b.memBytes !== a.memBytes) return b.memBytes - a.memBytes
    return a.pid - b.pid
  })

  var sliced = rows.slice(0, limit)
  for (var j = 0; j < sliced.length; j++) {
    delete sliced[j]._cpuExact
  }

  return {
    ready: true,
    cpuReady: hasCpuDelta,
    processes: sliced
  }
}

function appendHistory(history, value, maxPoints) {
  var cap = maxPoints || MAX_HISTORY
  var next = (history || []).slice(0)
  var sample = Number(value)
  if (!isFinite(sample)) sample = 0
  if (next.length === 0) next.push(sample)
  next.push(sample)
  while (next.length > cap) next.shift()
  return next
}

function formatBytes(bytes, formatNumber) {
  var b = Number(bytes)
  if (!isFinite(b) || b < 0) return "—"
  var fmt = formatNumber || function(n, d) { return d > 0 ? n.toFixed(d) : String(Math.round(n)) }
  var gib = 1024 * 1024 * 1024
  var tib = gib * 1024
  var mib = 1024 * 1024
  if (b >= tib) return fmt(b / tib, 1) + " TB"
  if (b >= gib * 100) return fmt(Math.round(b / gib), 0) + " GB"
  if (b >= gib) return fmt(b / gib, 1) + " GB"
  if (b >= mib) return fmt(Math.round(b / mib), 0) + " MB"
  return fmt(Math.round(b / 1024), 0) + " KB"
}

function formatRate(bytesPerSec, formatNumber) {
  var b = Number(bytesPerSec)
  if (!isFinite(b) || b < 0) return "—"
  var fmt = formatNumber || function(n, d) { return d > 0 ? n.toFixed(d) : String(Math.round(n)) }
  var gib = 1024 * 1024 * 1024
  var mib = 1024 * 1024
  if (b >= gib) return fmt(b / gib, 1) + " GB/s"
  if (b >= mib * 100) return fmt(Math.round(b / mib), 0) + " MB/s"
  if (b >= mib) return fmt(b / mib, 1) + " MB/s"
  if (b >= 1024) return fmt(Math.round(b / 1024), 0) + " KB/s"
  return fmt(Math.round(b), 0) + " B/s"
}

function formatCompactRate(bytesPerSec, formatNumber) {
  var b = Number(bytesPerSec)
  if (!isFinite(b) || b < 0) return "—"
  var fmt = formatNumber || function(n, d) { return d > 0 ? n.toFixed(d) : String(Math.round(n)) }
  var gib = 1024 * 1024 * 1024
  var mib = 1024 * 1024
  if (b >= gib) return fmt(b / gib, 1) + "G"
  if (b >= mib * 10) return fmt(Math.round(b / mib), 0) + "M"
  if (b >= mib) return fmt(b / mib, 1) + "M"
  if (b >= 1024) return fmt(Math.round(b / 1024), 0) + "K"
  return fmt(Math.round(b), 0) + "B"
}

function formatTemp(celsius, unit, formatNumber) {
  var c = Number(celsius)
  if (!isFinite(c) || c < 0) return "—"
  var fmt = formatNumber || function(n) { return String(Math.round(n)) }
  if (String(unit || "C").toUpperCase() === "F") {
    return fmt(Math.round(c * 9 / 5 + 32)) + "°F"
  }
  return fmt(Math.round(c)) + "°C"
}

function formatUptime(seconds, t, formatNumber) {
  var s = Math.max(0, Math.floor(Number(seconds) || 0))
  var fmt = formatNumber || function(n) { return String(Math.round(n)) }
  var days = Math.floor(s / 86400)
  var hours = Math.floor((s % 86400) / 3600)
  var mins = Math.floor((s % 3600) / 60)
  if (days > 0) return t("uptime.daysHours").arg(fmt(days)).arg(fmt(hours))
  if (hours > 0) return t("uptime.hoursMins").arg(fmt(hours)).arg(fmt(mins))
  return t("uptime.mins").arg(fmt(Math.max(1, mins)))
}

function tempSeverityLevel(tempC, alertTempC, offsetC) {
  var t = Number(tempC)
  if (!isFinite(t) || t < 0) return 0
  var baseAlert = (alertTempC !== undefined && isFinite(Number(alertTempC))) ? Number(alertTempC) : 85
  var alert = baseAlert + (isFinite(Number(offsetC)) ? Number(offsetC) : 0)
  var warn = Math.max(40, alert - 10)
  if (t >= alert) return 2
  if (t >= warn) return 1
  return 0
}

function vramSeverityLevel(percent) {
  var p = Number(percent)
  if (!isFinite(p) || p < 0) return 0
  if (p >= 97) return 2
  if (p >= 90) return 1
  return 0
}

function severityLevel(percent, tempC, alertTempC) {
  var tLvl = tempSeverityLevel(tempC, alertTempC, 0)
  var pLvl = percent >= 90 ? 2 : (percent >= 75 ? 1 : 0)
  return Math.max(pLvl, tLvl)
}

// Build a compact, paste-ready system telemetry snapshot for bug reports or AI chats.
function formatTelemetrySnapshot(state) {
  var s = state || {}
  var lines = ["OmaFlux Telemetry Snapshot"]
  var load = (Number(s.load1) || 0).toFixed(2) + " "
    + (Number(s.load5) || 0).toFixed(2) + " "
    + (Number(s.load15) || 0).toFixed(2)
  lines.push("Load: " + load + (s.uptimeText ? "  |  Uptime: " + s.uptimeText : ""))

  var cpuLine = "CPU: " + (s.cpuReady ? (s.cpuUsage + "%") : "—")
  if (s.cpuTemp >= 0) cpuLine += " · " + formatTemp(s.cpuTemp, s.tempUnit)
  if (s.cpuModel) cpuLine += " (" + cleanText(s.cpuModel, 64) + (s.cpuThreads > 0 ? ", " + s.cpuThreads + "T" : "") + ")"
  if (s.psiCpu && s.psiCpu.level > 0) cpuLine += " [PSI " + s.psiCpu.someAvg10 + "%]"
  lines.push(cpuLine)

  if (s.hasGpu) {
    var gpuLine = "GPU: " + (s.gpuUsage >= 0 ? (s.gpuUsage + "%") : "—")
    if (s.gpuTemp >= 0) gpuLine += " · " + formatTemp(s.gpuTemp, s.tempUnit)
    if (s.gpuVramTotalBytes > 0) gpuLine += " · VRAM " + formatBytes(s.gpuVramUsedBytes) + " / " + formatBytes(s.gpuVramTotalBytes)
    if (s.gpuPowerW >= 0) gpuLine += " · " + s.gpuPowerW + " W"
    if (s.gpuModel) gpuLine += " (" + cleanText(s.gpuModel, 64) + ")"
    lines.push(gpuLine)
  }

  if (s.memTotalBytes > 0) {
    var ramLine = "RAM: " + s.memoryUsage + "% (" + formatBytes(s.memUsedBytes) + " / " + formatBytes(s.memTotalBytes) + ")"
    if (s.swapTotalBytes > 0) ramLine += " · Swap " + formatBytes(s.swapUsedBytes) + " / " + formatBytes(s.swapTotalBytes)
    if (s.psiMem && s.psiMem.level > 0) ramLine += " [PSI " + s.psiMem.someAvg10 + "%]"
    lines.push(ramLine)
  }

  if (s.netIface) {
    lines.push("NET (" + cleanText(s.netIface, 24) + "): down " + formatRate(s.netRxRate) + " · up " + formatRate(s.netTxRate))
  }

  if (s.rootDisk) {
    var dLine = "Disk (" + cleanText(s.rootDisk.mount, 32) + "): " + s.rootDisk.percent + "% ("
      + formatBytes(s.rootDisk.usedBytes) + " / " + formatBytes(s.rootDisk.sizeBytes) + ", "
      + formatBytes(s.rootDisk.availBytes) + " free)"
    if (s.diskIoReady) dLine += " · I/O R " + formatRate(s.diskReadRate) + " / W " + formatRate(s.diskWriteRate)
    if (s.psiIo && s.psiIo.level > 0) dLine += " [PSI " + s.psiIo.someAvg10 + "%]"
    lines.push(dLine)
  }

  if (Array.isArray(s.processes) && s.processes.length > 0) {
    lines.push("Top Processes:")
    var cap = Math.min(5, s.processes.length)
    for (var i = 0; i < cap; i++) {
      var p = s.processes[i]
      var tag = p.count > 1 ? (" (×" + p.count + ")") : (" (PID " + p.pid + ")")
      var cpuTxt = p.cpuTotal >= 0 ? (p.cpuTotal.toFixed(1) + "% CPU") : "— CPU"
      lines.push("  - " + cleanText(p.name, 28) + tag + ": " + cpuTxt + " · " + formatBytes(p.memBytes) + " (" + p.memPercent.toFixed(1) + "%)")
    }
  }

  return lines.join("\n")
}
