pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "selessi.omaflux"
  ipcTarget: "selessi.omaflux"
  manageIpc: false

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // --- Safe theme & typography tokens (never crash if bar is null) ---------
  readonly property color fg: Commons.Color.popups.text
  readonly property color dimFg: Qt.rgba(fg.r, fg.g, fg.b, 0.56)
  readonly property color subtleBg: Qt.rgba(fg.r, fg.g, fg.b, 0.055)
  readonly property color cardBorder: Qt.rgba(fg.r, fg.g, fg.b, 0.10)
  readonly property color hoverBg: Qt.rgba(fg.r, fg.g, fg.b, 0.11)
  readonly property color accentColor: Commons.Color.accent
  readonly property color warnColor: Commons.Color.warning
  readonly property color urgentColor: Commons.Color.urgent
  readonly property string monoFont: (root.bar && root.bar.fontFamily) ? root.bar.fontFamily : Style.font.family

  // --- Settings (from shell.json inline entry, with live local override) ---
  readonly property string barDisplay: {
    const v = String(setting("barDisplay", "icon"))
    return (v === "cpu" || v === "cpu-mem" || v === "cpu-gpu" || v === "cpu-temp" || v === "net") ? v : "icon"
  }
  readonly property int configuredIntervalSec: Math.max(1, Math.min(10, Number(setting("refreshIntervalSec", 2)) || 2))
  property int sessionIntervalSec: 0
  readonly property int refreshIntervalSec: sessionIntervalSec > 0 ? sessionIntervalSec : configuredIntervalSec
  readonly property string tempUnit: String(setting("tempUnit", "C")).toUpperCase() === "F" ? "F" : "C"
  readonly property int alertTempC: Math.max(60, Math.min(105, Number(setting("alertTempC", 85)) || 85))
  readonly property string processCpuMode: String(setting("processCpuMode", "total")) === "per-core" ? "per-core" : "total"
  readonly property bool configuredGroupByName: Boolean(setting("processGroupByName", true))
  property int sessionGroupOverride: -1 // -1 = use setting, 0 = PID, 1 = Grp
  readonly property bool processGroupByName: sessionGroupOverride >= 0 ? (sessionGroupOverride === 1) : configuredGroupByName
  readonly property bool showPerCore: Boolean(setting("showPerCore", false))

  readonly property bool barActive: barDisplay !== "icon"
    && !(root.bar && (root.bar.barHidden || root.bar.sessionLocked))

  readonly property real openPanelIndicatorWidth: barDisplay !== "icon" && !button.vertical
    ? button.paintedContentWidth : 0

  // --- Panel UI state ------------------------------------------------------
  property int activeTab: 0          // 0 = Overview, 1 = Processes, 2 = Storage
  property string procSort: "cpu"    // "cpu" | "mem"
  property bool procFilterOpen: false
  property string procFilterText: ""
  property string selectedProcId: ""
  property string confirmSignalId: ""
  property string confirmSignalKind: "" // "TERM" | "KILL"
  property bool paused: false
  property bool probed: false
  property bool snapshotCopied: false
  property string copiedRowId: ""
  property string signalErrorRowId: ""
  property bool _returnPressed: false
  property double lastClosedAt: 0

  // --- Hardware discovery cache (populated once by probe.sh) ---------------
  property var hw: ({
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
  })
  readonly property bool hasGpu: hw.gpuVendor !== "none"
    && (hw.gpuBusyPath !== "" || hw.gpuTempPath !== "" || hw.hasNvidiaSmi)
  readonly property bool useNvidiaSmi: hw.gpuVendor === "nvidia" && hw.gpuBusyPath === "" && hw.hasNvidiaSmi
  readonly property bool hasGpuUsage: hw.gpuBusyPath !== "" || useNvidiaSmi

  // --- Live metric state ---------------------------------------------------
  property int cpuUsage: 0
  property bool cpuReady: false
  property int cpuTemp: -1
  property double prevCpuTotal: 0
  property double prevCpuIdle: 0
  property var prevCpuCores: []
  property var cpuCores: []

  property int gpuUsage: -1
  property int gpuTemp: -1
  property int gpuHotspot: -1
  property double gpuVramUsedBytes: -1
  property double gpuVramTotalBytes: -1
  property int gpuPowerW: -1
  property int gpuFanRpm: -1

  property int memoryUsage: 0
  property double memUsedBytes: 0
  property double memTotalBytes: 0
  property double memTotalKb: 0
  property int swapUsage: 0
  property double swapUsedBytes: 0
  property double swapTotalBytes: 0

  property real load1: 0
  property real load5: 0
  property real load15: 0
  property int runningTasks: 0
  property int totalTasks: 0
  property int uptimeSec: 0

  property double prevNetRx: -1
  property double prevNetTx: -1
  property double prevNetTs: 0
  property real netRxRate: 0
  property real netTxRate: 0
  property string netIface: ""

  property double prevDiskReadSec: -1
  property double prevDiskWriteSec: -1
  property double prevDiskTs: 0
  property real diskReadRate: 0
  property real diskWriteRate: 0
  property bool diskIoReady: false

  // Linux PSI (Pressure Stall Information) — silent when healthy (level === 0)
  property var psiCpu: ({ valid: false, someAvg10: 0, fullAvg10: 0, level: 0 })
  property var psiMem: ({ valid: false, someAvg10: 0, fullAvg10: 0, level: 0 })
  property var psiIo: ({ valid: false, someAvg10: 0, fullAvg10: 0, level: 0 })

  property var disks: []
  property var processes: []
  property bool procCpuReady: false
  property var prevProcSnap: null
  property var currProcSnap: null
  property double lastProcSnapTs: 0

  // --- Sparkline histories (capped at 36 points) ---------------------------
  property var cpuHistory: []
  property var gpuHistory: []
  property var memoryHistory: []
  property var netRxHistory: []
  property var netTxHistory: []
  property var diskReadHistory: []
  property var diskWriteHistory: []

  readonly property var rootDisk: disks.length > 0 ? disks[0] : null
  readonly property int gpuVramPercent: (gpuVramUsedBytes >= 0 && gpuVramTotalBytes > 0)
    ? Model.clampPct((gpuVramUsedBytes * 100) / gpuVramTotalBytes) : -1

  readonly property bool isAlerting: {
    if (root.opened) {
      return (cpuTemp >= alertTempC)
        || (gpuTemp >= alertTempC)
        || (cpuReady && cpuUsage >= 95)
        || (memTotalBytes > 0 && memoryUsage >= 95)
        || (psiMem.level === 2)
    }
    if (!root.barActive) return false
    const cpuAlert = barDisplay !== "net" && cpuReady && cpuUsage >= 95
    const memAlert = barDisplay === "cpu-mem" && memTotalBytes > 0 && memoryUsage >= 95
    const cpuTempAlert = hw.cpuTempPath !== "" && cpuTemp >= alertTempC
    const gpuTempAlert = (hw.gpuTempPath !== "" || (barDisplay === "cpu-gpu" && useNvidiaSmi)) && gpuTemp >= alertTempC
    return cpuAlert || memAlert || cpuTempAlert || gpuTempAlert
  }

  readonly property string barLabel: {
    if (barDisplay === "icon" || button.vertical) return ""
    const cpuStr = cpuReady ? Commons.I18n.formatNumber(cpuUsage) + "%" : "—"
    if (barDisplay === "cpu") return strings.t("bar.cpuPrefix").arg(cpuStr)
    if (barDisplay === "cpu-mem") {
      const memStr = memTotalBytes > 0 ? Commons.I18n.formatNumber(memoryUsage) + "%" : "—"
      return strings.t("bar.cpuMem").arg(cpuStr).arg(memStr)
    }
    if (barDisplay === "cpu-gpu") {
      const gpuStr = gpuUsage >= 0 ? Commons.I18n.formatNumber(gpuUsage) + "%" : "—"
      return strings.t("bar.cpuGpu").arg(cpuStr).arg(gpuStr)
    }
    if (barDisplay === "cpu-temp") {
      const tempStr = cpuTemp >= 0 ? Model.formatTemp(cpuTemp, tempUnit, Commons.I18n.formatNumber) : "—"
      return strings.t("bar.cpuTemp").arg(cpuStr).arg(tempStr)
    }
    if (barDisplay === "net") {
      return strings.t("bar.net")
        .arg(Model.formatCompactRate(netRxRate, Commons.I18n.formatNumber))
        .arg(Model.formatCompactRate(netTxRate, Commons.I18n.formatNumber))
    }
    return ""
  }

  readonly property string barTooltip: {
    if (!cpuReady && memTotalBytes <= 0) return Model.safeTooltip(strings.t("tooltip.idle"))
    const c = Commons.I18n.formatNumber(cpuUsage)
    const m = Commons.I18n.formatNumber(memoryUsage)
    if (hasGpu && gpuUsage >= 0) {
      return Model.safeTooltip(strings.t("tooltip.liveGpu").arg(c).arg(Commons.I18n.formatNumber(gpuUsage)).arg(m))
    }
    return Model.safeTooltip(strings.t("tooltip.live").arg(c).arg(m))
  }

  readonly property string probePath: decodeURIComponent(Qt.resolvedUrl("probe.sh").toString().replace(/^file:\/\//, ""))
  readonly property string procSamplePath: decodeURIComponent(Qt.resolvedUrl("proc-sample.sh").toString().replace(/^file:\/\//, ""))
  readonly property string signalPath: decodeURIComponent(Qt.resolvedUrl("signal-process.py").toString().replace(/^file:\/\//, ""))

  // --- Helpers -------------------------------------------------------------
  function severityStroke(percent, tempC) {
    const lvl = Model.severityLevel(percent, tempC !== undefined ? tempC : -1, root.alertTempC)
    if (lvl === 2) return urgentColor
    if (lvl === 1) return warnColor
    return accentColor
  }

  function severityText(percent, tempC) {
    const lvl = Model.severityLevel(percent, tempC !== undefined ? tempC : -1, root.alertTempC)
    if (lvl === 2) return urgentColor
    if (lvl === 1) return warnColor
    return fg
  }

  function psiColor(level) {
    if (level >= 2) return urgentColor
    if (level === 1) return warnColor
    return dimFg
  }

  function tempColor(tempC, offsetC, normalColor) {
    const lvl = Model.tempSeverityLevel(tempC, root.alertTempC, offsetC !== undefined ? offsetC : 0)
    if (lvl === 2) return urgentColor
    if (lvl === 1) return warnColor
    return normalColor !== undefined ? normalColor : fg
  }

  function vramColor(percent) {
    const lvl = Model.vramSeverityLevel(percent)
    if (lvl === 2) return urgentColor
    if (lvl === 1) return warnColor
    return accentColor
  }

  function persistSetting(patch) {
    root.settings = Object.assign({}, root.settings, patch)
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, root.settings)
    }
  }

  function cycleBarDisplay() {
    const modes = ["icon", "cpu", "cpu-mem"]
    if (hasGpuUsage) modes.push("cpu-gpu")
    if (hw.cpuTempPath !== "") modes.push("cpu-temp")
    modes.push("net")
    const idx = modes.indexOf(barDisplay)
    const next = modes[(idx + 1) % modes.length]
    persistSetting({ barDisplay: next })
    if (next !== "icon") {
      ensureProbed()
      sampleBarMetrics()
      if ((next === "net" && prevNetTs <= 0) || prevCpuTotal <= 0) primeTimer.restart()
    }
  }

  function cycleRefreshRate() {
    const rates = [1, 2, 5, 10]
    const idx = rates.indexOf(refreshIntervalSec)
    const next = rates[(idx + 1) % rates.length]
    sessionIntervalSec = next
    persistSetting({ refreshIntervalSec: next })
  }

  function toggleProcessCpuMode() {
    const next = processCpuMode === "per-core" ? "total" : "per-core"
    persistSetting({ processCpuMode: next })
    recomputeProcesses()
  }

  function toggleProcessGrouping() {
    selectedProcId = ""
    clearSignalConfirm()
    const next = !processGroupByName
    sessionGroupOverride = -1
    persistSetting({ processGroupByName: next })
    recomputeProcesses()
  }

  function togglePerCore() {
    const next = !showPerCore
    if (next) prevCpuCores = []
    persistSetting({ showPerCore: next })
    if (next && opened) statFile.reload()
  }

  function clearSignalConfirm() {
    confirmSignalId = ""
    confirmSignalKind = ""
    signalConfirmTimer.stop()
  }

  function armSignalConfirm(row, kind) {
    if (row.count !== 1 || !Model.isSafeUserPid(row.pid) || row.rowId !== selectedProcId) return
    if (kind !== "TERM" && kind !== "KILL") return
    if (confirmSignalId === row.rowId && confirmSignalKind === kind) {
      clearSignalConfirm()
      if (signalProc.running) return
      signalProc.targetId = row.rowId
      signalProc.command = ["/usr/bin/python3", "-I", signalPath, row.rowId, kind]
      signalProc.running = true
      return
    }
    confirmSignalId = row.rowId
    confirmSignalKind = kind
    signalConfirmTimer.restart()
  }

  function copyTextToClipboard(text, rowId) {
    if (!hw.hasWlCopy || !text) return
    if (clipProc.running) clipProc.running = false
    clipProc.command = ["wl-copy", "--", String(text)]
    clipProc.running = true
    if (rowId) {
      copiedRowId = rowId
      rowCopiedTimer.restart()
    } else {
      snapshotCopied = true
      copiedTimer.restart()
    }
  }

  function copySnapshot() {
    if (!hw.hasWlCopy) return
    const snap = Model.formatTelemetrySnapshot({
      load1: load1,
      load5: load5,
      load15: load15,
      uptimeText: Model.formatUptime(uptimeSec, strings.t, Commons.I18n.formatNumber),
      cpuReady: cpuReady,
      cpuUsage: cpuUsage,
      cpuTemp: cpuTemp,
      cpuModel: hw.cpuModel,
      cpuThreads: hw.cpuThreads,
      tempUnit: tempUnit,
      hasGpu: hasGpu,
      gpuUsage: gpuUsage,
      gpuTemp: gpuTemp,
      gpuVramUsedBytes: gpuVramUsedBytes,
      gpuVramTotalBytes: gpuVramTotalBytes,
      gpuPowerW: gpuPowerW,
      gpuModel: hw.gpuModel,
      memTotalBytes: memTotalBytes,
      memUsedBytes: memUsedBytes,
      memoryUsage: memoryUsage,
      swapTotalBytes: swapTotalBytes,
      swapUsedBytes: swapUsedBytes,
      netIface: netIface,
      netRxRate: netRxRate,
      netTxRate: netTxRate,
      rootDisk: rootDisk,
      diskIoReady: diskIoReady,
      diskReadRate: diskReadRate,
      diskWriteRate: diskWriteRate,
      psiCpu: psiCpu,
      psiMem: psiMem,
      psiIo: psiIo,
      processes: processes
    })
    copyTextToClipboard(snap, "")
  }

  function inspectGroupPids(appName) {
    selectedProcId = ""
    clearSignalConfirm()
    // Session-local drill-down: do not overwrite the user's saved processGroupByName setting.
    sessionGroupOverride = 0
    procFilterOpen = true
    procFilterText = appName
    recomputeProcesses()
  }

  function launchBtop() {
    if (!hw.hasBtop) return
    root.close()
    if (root.bar && typeof root.bar.run === "function") {
      root.bar.run("omarchy-launch-tui btop")
    }
  }

  function openProcessesSorted(mode) {
    procSort = mode
    activeTab = 1
    recomputeProcesses()
    refreshProcesses()
  }

  function recomputeProcesses() {
    if (!currProcSnap) return
    const res = Model.computeProcessDeltas(prevProcSnap, currProcSnap, {
      sort: procSort,
      mode: processCpuMode,
      groupByName: processGroupByName,
      filter: procFilterText,
      cpuThreads: hw.cpuThreads,
      pageSize: hw.pageSize,
      fallbackMemTotalKb: memTotalKb,
      limit: Model.MAX_PROCS
    })
    procCpuReady = res.cpuReady
    if (res.ready) processes = res.processes
  }

  // --- Sampling orchestration (in-process FileView + fast /proc delta) -----
  function ensureProbed() {
    if (!probed && !probeProc.running) probeProc.running = true
  }

  function sampleBarMetrics() {
    if (barDisplay !== "net") statFile.reload()
    if (barDisplay === "cpu-mem") memFile.reload()
    if (barDisplay === "net") netFile.reload()
    if (barDisplay === "cpu-gpu") {
      if (hw.gpuBusyPath !== "") gpuBusyFile.reload()
      else if (useNvidiaSmi && !nvidiaProc.running) nvidiaProc.running = true
    }
    if (hw.cpuTempPath !== "") cpuTempFile.reload()
    if (hw.gpuTempPath !== "") gpuTempFile.reload()
  }

  function sampleOverview() {
    statFile.reload()
    memFile.reload()
    loadFile.reload()
    uptimeFile.reload()
    netFile.reload()
    if (hw.hasPsi) {
      psiCpuFile.reload()
      psiMemFile.reload()
      psiIoFile.reload()
    }
    if (hw.cpuTempPath !== "") cpuTempFile.reload()
    if (hw.gpuBusyPath !== "") gpuBusyFile.reload()
    if (hw.gpuVramUsedPath !== "") gpuVramUsedFile.reload()
    if (hw.gpuVramTotalPath !== "" && gpuVramTotalBytes <= 0) gpuVramTotalFile.reload()
    if (hw.gpuTempPath !== "") gpuTempFile.reload()
    if (hw.gpuHotspotPath !== "") gpuHotspotFile.reload()
    if (hw.gpuPowerPath !== "") gpuPowerFile.reload()
    if (hw.gpuFanPath !== "") gpuFanFile.reload()
    if (useNvidiaSmi && !nvidiaProc.running) nvidiaProc.running = true
  }

  function refreshDisks() {
    if (!diskProc.running) diskProc.running = true
  }

  function refreshProcesses() {
    if (!procProc.running) procProc.running = true
  }

  function sampleActiveView() {
    if (activeTab === 0) {
      sampleOverview()
    } else if (activeTab === 1) {
      statFile.reload()
      memFile.reload()
      loadFile.reload()
      uptimeFile.reload()
      refreshProcesses()
    } else {
      loadFile.reload()
      uptimeFile.reload()
      memFile.reload()
      diskStatsFile.reload()
      if (hw.hasPsi) psiIoFile.reload()
    }
  }

  function manualRefresh() {
    ensureProbed()
    sampleActiveView()
    if (activeTab === 2 || disks.length === 0) refreshDisks()
  }

  // --- Lifecycle -----------------------------------------------------------
  onOpenedChanged: {
    if (opened) {
      const now = Date.now()
      // Drop stale graphs and baselines after >15s closed so old samples
      // never splice into fresh telemetry.
      if (lastClosedAt > 0 && (now - lastClosedAt) > 15000) {
        cpuHistory = []
        gpuHistory = []
        memoryHistory = []
        netRxHistory = []
        netTxHistory = []
        diskReadHistory = []
        diskWriteHistory = []
        prevCpuTotal = 0
        prevCpuCores = []
        prevNetTs = 0
        prevDiskTs = 0
        diskIoReady = false
        prevProcSnap = null
        currProcSnap = null
        procCpuReady = false
        processes = []
        procFilterOpen = false
        procFilterText = ""
      }
      ensureProbed()
      sampleActiveView()
      refreshDisks()
      // Fast 220ms follow-up in-process read so CPU %, Net rate, and Disk I/O appear immediately.
      if (prevCpuTotal <= 0 || prevNetTs <= 0 || (activeTab === 2 && prevDiskTs <= 0)) primeTimer.restart()
    } else {
      lastClosedAt = Date.now()
      selectedProcId = ""
      clearSignalConfirm()
      primeTimer.stop()
      procPrimeTimer.stop()
    }
  }

  onActiveTabChanged: {
    clearSignalConfirm()
    if (!opened) return
    if (activeTab === 1) {
      const stale = lastProcSnapTs <= 0 || (Date.now() - lastProcSnapTs) > 10000
      if (stale) {
        prevProcSnap = null
        currProcSnap = null
        procCpuReady = false
        if (procSort === "cpu") processes = []
      }
      refreshProcesses()
    } else if (activeTab === 2) {
      diskStatsFile.reload()
      psiIoFile.reload()
      if (prevDiskTs <= 0) primeTimer.restart()
      if (disks.length === 0) refreshDisks()
    }
  }

  onBarActiveChanged: {
    if (barActive) {
      ensureProbed()
      sampleBarMetrics()
      if (prevCpuTotal <= 0 || (barDisplay === "net" && prevNetTs <= 0)) primeTimer.restart()
    }
  }

  Component.onCompleted: {
    if (barActive) {
      ensureProbed()
      sampleBarMetrics()
      primeTimer.restart()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // --- Deduplicated ShellIpc (zero multi-monitor warnings) -----------------
  Commons.ShellIpc {
    target: "selessi.omaflux"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function cycleBarDisplay(): void { root.cycleBarDisplay() }
    function toggleProcessCpuMode(): void { root.toggleProcessCpuMode() }
    function toggleProcessGrouping(): void { root.toggleProcessGrouping() }
    function togglePerCore(): void { root.togglePerCore() }
    function copySnapshot(): void { root.copySnapshot() }
  }

  // --- Subprocess helpers (probe, df, fast /proc snapshot, wl-copy, kill) --
  Process {
    id: probeProc
    command: ["bash", root.probePath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.hw = Model.parseProbe(text)
        root.probed = true
        if (root.hw.gpuVramTotalPath !== "" && root.opened) gpuVramTotalFile.reload()
        if (root.opened) root.sampleActiveView()
        else if (root.barActive) root.sampleBarMetrics()
      }
    }
  }

  Process {
    id: diskProc
    command: [
      "df", "-l", "-B1",
      "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs",
      "-x", "overlay", "-x", "efivarfs", "-x", "proc", "-x", "sysfs",
      "-x", "ramfs", "-x", "nsfs", "-x", "autofs",
      "-x", "fuse.portal", "-x", "fuse.gvfsd-fuse",
      "--output=source,size,used,avail,pcent,target"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        const parsed = Model.parseDisks(text)
        if (parsed.length > 0) root.disks = parsed
      }
    }
  }

  Process {
    id: procProc
    command: ["bash", root.procSamplePath]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        const snap = Model.parseProcSnapshot(text)
        if (!snap.valid) return
        const hadBaseline = root.currProcSnap !== null && root.currProcSnap.valid
        root.prevProcSnap = root.currProcSnap
        root.currProcSnap = snap
        root.lastProcSnapTs = Date.now()
        root.recomputeProcesses()
        // If this was the first baseline snapshot, take a fast 350ms follow-up
        // sample so live interval CPU % populates immediately.
        if (!hadBaseline && root.opened && root.activeTab === 1 && !root.paused) {
          procPrimeTimer.restart()
        }
      }
    }
  }

  Process {
    id: nvidiaProc
    command: [
      "nvidia-smi",
      "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw",
      "--format=csv,noheader,nounits"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        const nv = Model.parseNvidiaSmi(text)
        if (!nv) return
        root.gpuUsage = nv.usage
        root.gpuTemp = nv.temp
        root.gpuVramUsedBytes = nv.vramUsedBytes
        root.gpuVramTotalBytes = nv.vramTotalBytes
        root.gpuPowerW = nv.powerW
        if (nv.usage >= 0 && root.opened) {
          root.gpuHistory = Model.appendHistory(root.gpuHistory, nv.usage)
        }
      }
    }
  }

  Process {
    id: clipProc
  }

  Process {
    id: signalProc
    property string targetId: ""
    onExited: function(exitCode) {
      if (root.selectedProcId !== targetId) return
      if (exitCode !== 0) {
        root.signalErrorRowId = root.selectedProcId
        signalErrorTimer.restart()
      } else {
        root.selectedProcId = ""
        if (root.opened && root.activeTab === 1) procPrimeTimer.restart()
      }
    }
  }

  // --- Zero-fork native FileView kernel telemetry readers ------------------
  // Paths stay empty while closed + icon-only (0 startup reads, 0 idle I/O),
  // then activate on demand and reload asynchronously off the UI thread.
  FileView {
    id: statFile
    path: (root.opened || (root.barActive && root.barDisplay !== "net")) ? "/proc/stat" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const raw = text()
      const r = Model.parseCpuStat(raw, root.prevCpuTotal, root.prevCpuIdle)
      if (!r.valid) return
      root.prevCpuTotal = r.total
      root.prevCpuIdle = r.idle
      if (r.percent >= 0) {
        root.cpuUsage = r.percent
        root.cpuReady = true
        if (root.opened) root.cpuHistory = Model.appendHistory(root.cpuHistory, r.percent)
      }
      if (root.opened && root.showPerCore) {
        const c = Model.parseCpuCores(raw, root.prevCpuCores)
        if (c.valid) {
          root.prevCpuCores = c.state
          root.cpuCores = c.percents
        }
      }
    }
  }

  FileView {
    id: memFile
    path: (root.opened || (root.barActive && root.barDisplay === "cpu-mem")) ? "/proc/meminfo" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const m = Model.parseMemInfo(text())
      if (!m.valid) return
      root.memoryUsage = m.percent
      root.memUsedBytes = m.usedBytes
      root.memTotalBytes = m.totalBytes
      root.memTotalKb = m.totalKb
      root.swapUsage = m.swapPercent
      root.swapUsedBytes = m.swapUsedBytes
      root.swapTotalBytes = m.swapTotalBytes
      if (root.opened) root.memoryHistory = Model.appendHistory(root.memoryHistory, m.percent)
    }
  }

  FileView {
    id: loadFile
    path: root.opened ? "/proc/loadavg" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const l = Model.parseLoadAvg(text())
      if (!l.valid) return
      root.load1 = l.load1
      root.load5 = l.load5
      root.load15 = l.load15
      root.runningTasks = l.running
      root.totalTasks = l.total
    }
  }

  FileView {
    id: uptimeFile
    path: root.opened ? "/proc/uptime" : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.uptimeSec = Model.parseUptime(text())
  }

  FileView {
    id: netFile
    path: (root.opened || (root.barActive && root.barDisplay === "net")) ? "/proc/net/dev" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const n = Model.parseNetDev(text(), root.prevNetRx, root.prevNetTx, root.prevNetTs, Date.now())
      root.prevNetRx = n.rxBytes
      root.prevNetTx = n.txBytes
      root.prevNetTs = n.ts
      if (n.iface) root.netIface = n.iface
      if (n.hasRate) {
        root.netRxRate = n.rxRate
        root.netTxRate = n.txRate
        if (root.opened) {
          root.netRxHistory = Model.appendHistory(root.netRxHistory, n.rxRate)
          root.netTxHistory = Model.appendHistory(root.netTxHistory, n.txRate)
        }
      }
    }
  }

  FileView {
    id: diskStatsFile
    path: (root.opened && root.activeTab === 2) ? "/proc/diskstats" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const d = Model.parseDiskStats(text(), root.prevDiskReadSec, root.prevDiskWriteSec, root.prevDiskTs, Date.now())
      if (!d.valid) return
      root.prevDiskReadSec = d.readSectors
      root.prevDiskWriteSec = d.writeSectors
      root.prevDiskTs = d.ts
      if (d.hasRate) {
        root.diskReadRate = d.readRate
        root.diskWriteRate = d.writeRate
        root.diskIoReady = true
        root.diskReadHistory = Model.appendHistory(root.diskReadHistory, d.readRate)
        root.diskWriteHistory = Model.appendHistory(root.diskWriteHistory, d.writeRate)
      }
    }
  }

  FileView {
    id: psiCpuFile
    path: (root.opened && root.hw.hasPsi) ? "/proc/pressure/cpu" : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.psiCpu = Model.parsePsi(text())
  }

  FileView {
    id: psiMemFile
    path: (root.opened && root.hw.hasPsi) ? "/proc/pressure/memory" : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.psiMem = Model.parsePsi(text())
  }

  FileView {
    id: psiIoFile
    path: (root.opened && root.hw.hasPsi) ? "/proc/pressure/io" : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.psiIo = Model.parsePsi(text())
  }

  FileView {
    id: cpuTempFile
    path: (root.opened || root.barActive) ? root.hw.cpuTempPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.cpuTemp = Model.parseMilliC(text())
  }

  FileView {
    id: gpuBusyFile
    path: (root.opened || (root.barActive && root.barDisplay === "cpu-gpu")) ? root.hw.gpuBusyPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const u = Model.parseIntSafe(text(), -1)
      if (u >= 0) {
        root.gpuUsage = Model.clampPct(u)
        if (root.opened) root.gpuHistory = Model.appendHistory(root.gpuHistory, root.gpuUsage)
      }
    }
  }

  FileView {
    id: gpuVramUsedFile
    path: root.opened ? root.hw.gpuVramUsedPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const b = Number(String(text() || "").trim())
      if (isFinite(b) && b >= 0) root.gpuVramUsedBytes = b
    }
  }

  FileView {
    id: gpuVramTotalFile
    path: root.opened ? root.hw.gpuVramTotalPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const b = Number(String(text() || "").trim())
      if (isFinite(b) && b > 0) root.gpuVramTotalBytes = b
    }
  }

  FileView {
    id: gpuTempFile
    path: (root.opened || root.barActive) ? root.hw.gpuTempPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.gpuTemp = Model.parseMilliC(text())
  }

  FileView {
    id: gpuHotspotFile
    path: root.opened ? root.hw.gpuHotspotPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.gpuHotspot = Model.parseMilliC(text())
  }

  FileView {
    id: gpuPowerFile
    path: root.opened ? root.hw.gpuPowerPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.gpuPowerW = Model.parseMicroW(text())
  }

  FileView {
    id: gpuFanFile
    path: root.opened ? root.hw.gpuFanPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.gpuFanRpm = Model.parseIntSafe(text(), -1)
  }

  // --- Timers (strictly gated; zero idle wakeups when closed + icon-only) --
  Timer {
    id: primeTimer
    interval: 220
    repeat: false
    onTriggered: {
      if (root.opened) root.sampleActiveView()
      else if (root.barActive) root.sampleBarMetrics()
    }
  }

  Timer {
    id: procPrimeTimer
    interval: 350
    repeat: false
    onTriggered: {
      if (root.opened && root.activeTab === 1 && !root.paused) {
        root.refreshProcesses()
      }
    }
  }

  Timer {
    id: copiedTimer
    interval: 1500
    repeat: false
    onTriggered: root.snapshotCopied = false
  }

  Timer {
    id: rowCopiedTimer
    interval: 1400
    repeat: false
    onTriggered: root.copiedRowId = ""
  }

  Timer {
    id: signalConfirmTimer
    interval: 4000
    repeat: false
    onTriggered: root.clearSignalConfirm()
  }

  Timer {
    id: signalErrorTimer
    interval: 2500
    repeat: false
    onTriggered: root.signalErrorRowId = ""
  }

  Timer {
    id: panelTimer
    interval: root.refreshIntervalSec * 1000
    running: root.opened && !root.paused
    repeat: true
    onTriggered: root.sampleActiveView()
  }

  Timer {
    id: diskTimer
    interval: 30000
    running: root.opened && !root.paused
    repeat: true
    onTriggered: root.refreshDisks()
  }

  Timer {
    id: barTimer
    interval: Math.max(2000, root.refreshIntervalSec * 1000)
    running: !root.opened && root.barActive
    repeat: true
    onTriggered: root.sampleBarMetrics()
  }

  // --- Status bar icon button ----------------------------------------------
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰐰"
    labelText: root.barLabel
    active: root.isAlerting
    tooltipText: root.barTooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.cycleBarDisplay()
      else if (mouseButton === Qt.MiddleButton) root.launchBtop()
      else root.toggle()
    }
  }

  // --- Lazy KeyboardPanel (0 panel items created until first open!) --------
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: mainColumn.implicitHeight
      blocked: procFilterInput.activeFocus

      onCloseRequested: {
        if (root.activeTab === 1 && (root.procFilterOpen || root.procFilterText !== "")) {
          root.procFilterText = ""
          root.procFilterOpen = false
          root.recomputeProcesses()
        } else if (root.selectedProcId !== "") {
          root.selectedProcId = ""
          root.clearSignalConfirm()
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) root.activeTab = (root.activeTab + (dx > 0 ? 1 : 2)) % 3
      }
      onReturnRequested: root._returnPressed = true
      onActivateRequested: {
        if (root._returnPressed) {
          root._returnPressed = false
          return
        }
        root.paused = !root.paused
      }
      onTextKey: function(keyText) {
        const k = String(keyText || "").toLowerCase()
        if (k === "1") root.activeTab = 0
        else if (k === "2") root.activeTab = 1
        else if (k === "3") root.activeTab = 2
        else if (k === "r") root.manualRefresh()
        else if (k === "y" && root.hw.hasWlCopy) root.copySnapshot()
        else if (k === "b" && root.hw.hasBtop) root.launchBtop()
        else if (k === "e" && root.activeTab === 0) root.togglePerCore()
        else if (k === "/" && root.activeTab === 1) {
          root.procFilterOpen = true
          Qt.callLater(function() { procFilterInput.forceActiveFocus() })
        } else if (k === "c" && root.activeTab === 1) {
          root.procSort = "cpu"
          root.recomputeProcesses()
          if (!root.procCpuReady) root.refreshProcesses()
        } else if (k === "m" && root.activeTab === 1) {
          root.procSort = "mem"
          root.recomputeProcesses()
        } else if (k === "p" && root.activeTab === 1) {
          root.toggleProcessCpuMode()
        } else if (k === "g" && root.activeTab === 1) {
          root.toggleProcessGrouping()
        }
      }

      Column {
        id: mainColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)

        // ---------- Header: Pulse icon · Title / Uptime · Quick actions ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, headerLabels.implicitHeight, headerActions.implicitHeight)

          PlainText {
            id: heroIcon
            text: "󰐰"
            color: root.isAlerting ? root.urgentColor : root.accentColor
            font.family: root.monoFont
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter

            Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          }

          Column {
            id: headerLabels
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(10)
            anchors.right: headerActions.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            PlainText {
              text: strings.t("title")
              color: root.fg
              font.family: root.monoFont
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            PlainText {
              text: {
                const upStr = Model.formatUptime(root.uptimeSec, strings.t, Commons.I18n.formatNumber)
                if (root.paused) return strings.t("subtitle.paused").arg(upStr)
                return strings.t("subtitle.live")
                  .arg(upStr)
                  .arg(Commons.I18n.formatNumber(root.load1, 2))
              }
              color: root.paused ? root.warnColor : root.dimFg
              font.family: root.monoFont
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 0.9
              elide: Text.ElideRight
              width: parent.width
            }
          }

          Row {
            id: headerActions
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            // Refresh rate badge pill (1s / 2s / 5s)
            BorderSurface {
              id: ratePill
              implicitWidth: rateLabel.implicitWidth + Style.space(10)
              implicitHeight: Style.space(22)
              anchors.verticalCenter: parent.verticalCenter
              radius: Style.cornerRadius
              color: rateMouse.containsMouse ? root.hoverBg : root.subtleBg
              borderSpec: Border.controlSpec(rateMouse.containsMouse ? "hover-cursor" : "normal", root.fg, root.accentColor)

              Behavior on color { ColorAnimation { duration: Style.duration(80) } }

              PlainText {
                id: rateLabel
                anchors.centerIn: parent
                text: Commons.I18n.formatNumber(root.refreshIntervalSec) + "s"
                color: rateMouse.containsMouse ? root.fg : root.dimFg
                font.family: root.monoFont
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              MouseArea {
                id: rateMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.cycleRefreshRate()
              }

              PanelToolTip {
                visible: rateMouse.containsMouse
                text: strings.t("action.rate").arg(Commons.I18n.formatNumber(root.refreshIntervalSec))
                fontFamily: root.monoFont
              }
            }

            PanelActionButton {
              visible: root.hw.hasWlCopy
              iconText: root.snapshotCopied ? "󰄬" : "󰆏"
              tooltipText: root.snapshotCopied ? strings.t("action.copied") : strings.t("action.copy")
              foreground: root.snapshotCopied ? root.accentColor : root.fg
              fontFamily: root.monoFont
              onClicked: root.copySnapshot()
            }

            PanelActionButton {
              iconText: root.paused ? "󰐊" : "󰏤"
              tooltipText: root.paused ? strings.t("action.resume") : strings.t("action.pause")
              foreground: root.paused ? root.warnColor : root.fg
              fontFamily: root.monoFont
              onClicked: root.paused = !root.paused
            }

            PanelActionButton {
              visible: root.hw.hasBtop
              iconText: "󰆍"
              tooltipText: strings.t("action.btop")
              foreground: root.fg
              fontFamily: root.monoFont
              onClicked: root.launchBtop()
            }
          }
        }

        // ---------- Segmented Tab Bar (Overview · Processes · Storage) ----------
        Rectangle {
          width: parent.width
          height: Style.space(28)
          radius: Style.cornerRadius
          color: root.subtleBg
          border.width: 1
          border.color: root.cardBorder

          Row {
            anchors.fill: parent
            anchors.margins: Style.space(2)
            spacing: Style.space(2)

            Repeater {
              model: [
                { key: "tab.overview", idx: 0 },
                { key: "tab.processes", idx: 1 },
                { key: "tab.storage", idx: 2 }
              ]

              delegate: Rectangle {
                id: tabBtn
                required property var modelData
                readonly property bool selected: root.activeTab === modelData.idx

                width: (parent.width - Style.space(4)) / 3
                height: parent.height
                radius: Math.max(0, Style.cornerRadius - 1)
                color: selected
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.18)
                  : (tabMouse.containsMouse ? root.hoverBg : "transparent")
                border.width: selected ? 1 : 0
                border.color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.42)

                Behavior on color { ColorAnimation { duration: Style.duration(120) } }

                PlainText {
                  anchors.centerIn: parent
                  text: strings.t(tabBtn.modelData.key)
                  color: tabBtn.selected ? root.fg : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  id: tabMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.activeTab = tabBtn.modelData.idx
                }
              }
            }
          }
        }

        // ==================== TAB 0: OVERVIEW ====================
        Column {
          visible: root.activeTab === 0
          width: parent.width
          spacing: Style.space(8)

          // --- CPU Card (with expandable per-core heatstrip + silent PSI badge) ---
          Rectangle {
            width: parent.width
            implicitHeight: cpuCol.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: cpuCardMouse.containsMouse ? root.hoverBg : root.subtleBg
            border.width: 1
            border.color: root.cardBorder

            Behavior on color { ColorAnimation { duration: Style.duration(80) } }

            MouseArea {
              id: cpuCardMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openProcessesSorted("cpu")
            }

            Column {
              id: cpuCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(cpuLeftRow.implicitHeight, cpuRightRow.implicitHeight)

                Row {
                  id: cpuLeftRow
                  anchors.left: parent.left
                  anchors.right: cpuRightRow.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    text: "󰻠"
                    color: root.severityStroke(root.cpuUsage, root.cpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.body
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    text: strings.t("metric.cpu")
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 0.9
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  // Clickable thread count pill -> toggles per-core heatstrip (E)
                  Rectangle {
                    id: coreChip
                    visible: root.hw.cpuThreads > 1
                    width: coreChipLbl.implicitWidth + Style.space(8)
                    height: Style.space(16)
                    radius: Math.max(2, Style.cornerRadius - 1)
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.showPerCore
                      ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20)
                      : (coreChipMouse.containsMouse ? root.hoverBg : "transparent")
                    border.width: 1
                    border.color: root.showPerCore
                      ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.45)
                      : root.cardBorder

                    PlainText {
                      id: coreChipLbl
                      anchors.centerIn: parent
                      text: strings.t("cpu.threadsChip").arg(Commons.I18n.formatNumber(root.hw.cpuThreads))
                      color: root.showPerCore ? root.fg : root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: root.showPerCore
                    }

                    MouseArea {
                      id: coreChipMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.togglePerCore()
                    }

                    PanelToolTip {
                      visible: coreChipMouse.containsMouse
                      text: strings.t("cpu.threadsChipTip")
                      fontFamily: root.monoFont
                    }
                  }

                  PlainText {
                    visible: root.psiCpu.level === 0
                    text: Commons.I18n.formatNumber(root.load1, 2) + " "
                      + Commons.I18n.formatNumber(root.load5, 2) + " "
                      + Commons.I18n.formatNumber(root.load15, 2)
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    width: Math.max(0, cpuLeftRow.width - (coreChip.visible ? coreChip.width + Style.space(52) : Style.space(46)))
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PsiBadge {
                    visible: root.psiCpu.level > 0
                    psi: root.psiCpu
                    resourceLabel: strings.t("metric.cpu")
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                Row {
                  id: cpuRightRow
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    text: cpuSpark.hovering
                      ? Commons.I18n.formatNumber(Math.round(cpuSpark.hoveredValue)) + "%"
                      : (root.cpuReady ? Commons.I18n.formatNumber(root.cpuUsage) + "%" : "—")
                    color: cpuSpark.hovering ? root.accentColor : root.severityText(root.cpuUsage, root.cpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    visible: root.cpuTemp >= 0
                    text: Model.formatTemp(root.cpuTemp, root.tempUnit, Commons.I18n.formatNumber)
                    color: root.severityText(0, root.cpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }

              Sparkline {
                id: cpuSpark
                width: parent.width
                height: Style.space(26)
                history: root.cpuHistory
                lineColor: root.severityStroke(root.cpuUsage, root.cpuTemp)
                guideColor: root.fg
              }

              // Expandable Per-Core CPU Heatstrip (0 extra I/O — parsed from /proc/stat)
              Item {
                visible: root.showPerCore && root.cpuCores.length > 0
                width: parent.width
                height: Style.space(20)

                Row {
                  id: coreStrip
                  anchors.fill: parent
                  spacing: root.cpuCores.length > 24 ? 1 : 2

                  Repeater {
                    model: root.cpuCores.length

                    delegate: Item {
                      id: coreBar
                      required property int index
                      readonly property int pct: (index >= 0 && index < root.cpuCores.length)
                        ? Math.max(0, Math.min(100, Number(root.cpuCores[index]) || 0)) : 0

                      width: Math.max(2, (coreStrip.width - coreStrip.spacing * Math.max(0, root.cpuCores.length - 1)) / Math.max(1, root.cpuCores.length))
                      height: parent.height

                      Rectangle {
                        anchors.fill: parent
                        radius: 1.5
                        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.10)

                        Rectangle {
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.bottom: parent.bottom
                          radius: parent.radius
                          height: coreBar.pct > 0 ? Math.max(2, Math.round(parent.height * coreBar.pct / 100)) : 0
                          color: root.severityStroke(coreBar.pct, -1)

                          Behavior on height { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                        }
                      }

                      MouseArea {
                        id: coreHover
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                      }

                      PanelToolTip {
                        visible: coreHover.containsMouse
                        text: strings.t("cpu.coreTooltip")
                          .arg(Commons.I18n.formatNumber(coreBar.index))
                          .arg(Commons.I18n.formatNumber(coreBar.pct))
                        fontFamily: root.monoFont
                      }
                    }
                  }
                }
              }
            }
          }

          // --- GPU Card (decoupled load vs thermal colors + dedicated labeled VRAM row) ---
          Rectangle {
            visible: root.hasGpu
            width: parent.width
            implicitHeight: gpuCol.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: root.subtleBg
            border.width: 1
            border.color: root.cardBorder

            Column {
              id: gpuCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(gpuLeft.implicitHeight, gpuRight.implicitHeight)

                Row {
                  id: gpuLeft
                  anchors.left: parent.left
                  anchors.right: gpuRight.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    id: gpuIconLbl
                    text: "󰢮"
                    color: Model.tempSeverityLevel(root.gpuTemp, root.alertTempC, 0) > 0
                      ? root.tempColor(root.gpuTemp, 0)
                      : root.accentColor
                    font.family: root.monoFont
                    font.pixelSize: Style.font.body
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    id: gpuTitleLbl
                    text: strings.t("metric.gpu")
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 0.9
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    visible: root.gpuVramTotalBytes > 0
                    text: strings.t("gpu.meta")
                      .arg(Model.formatBytes(root.gpuVramUsedBytes, Commons.I18n.formatNumber))
                      .arg(Model.formatBytes(root.gpuVramTotalBytes, Commons.I18n.formatNumber))
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    width: Math.max(0, gpuLeft.width - gpuIconLbl.implicitWidth - gpuTitleLbl.implicitWidth - Style.space(12))
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                Row {
                  id: gpuRight
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    text: gpuSpark.hovering
                      ? Commons.I18n.formatNumber(Math.round(gpuSpark.hoveredValue)) + "%"
                      : (root.gpuUsage >= 0 ? Commons.I18n.formatNumber(root.gpuUsage) + "%" : "—")
                    color: gpuSpark.hovering ? root.accentColor : root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    visible: root.gpuTemp >= 0
                    text: Model.formatTemp(root.gpuTemp, root.tempUnit, Commons.I18n.formatNumber)
                    color: root.tempColor(root.gpuTemp, 0)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }

              Sparkline {
                id: gpuSpark
                visible: root.gpuUsage >= 0 || root.gpuHistory.length >= 2
                width: parent.width
                height: Style.space(26)
                history: root.gpuHistory
                lineColor: root.accentColor
                guideColor: root.fg
              }

              // Dedicated, clearly labeled VRAM progress bar (never visually confused with temperature)
              Item {
                visible: root.gpuVramPercent >= 0
                width: parent.width
                implicitHeight: Math.max(vramTitleLbl.implicitHeight, vramPctLbl.implicitHeight, Style.space(10))

                PlainText {
                  id: vramTitleLbl
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("gpu.vramLabel")
                  color: root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  font.letterSpacing: 0.6
                }

                Item {
                  id: vramBarWrap
                  anchors.left: vramTitleLbl.right
                  anchors.leftMargin: Style.space(6)
                  anchors.right: vramPctLbl.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  height: Style.space(4)

                  Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)

                    Rectangle {
                      height: parent.height
                      radius: parent.radius
                      width: root.gpuVramPercent > 0
                        ? Math.max(height, parent.width * root.gpuVramPercent / 100)
                        : 0
                      color: root.vramColor(root.gpuVramPercent)
                      Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                    }
                  }
                }

                PlainText {
                  id: vramPctLbl
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  text: Commons.I18n.formatNumber(root.gpuVramPercent) + "%"
                  color: Model.vramSeverityLevel(root.gpuVramPercent) > 0
                    ? root.vramColor(root.gpuVramPercent)
                    : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: Model.vramSeverityLevel(root.gpuVramPercent) > 0
                }

                MouseArea {
                  id: vramHover
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.NoButton
                }

                PanelToolTip {
                  visible: vramHover.containsMouse && root.gpuVramTotalBytes > 0
                  text: strings.t("gpu.vramTip")
                    .arg(Model.formatBytes(root.gpuVramUsedBytes, Commons.I18n.formatNumber))
                    .arg(Model.formatBytes(root.gpuVramTotalBytes, Commons.I18n.formatNumber))
                    .arg(Commons.I18n.formatNumber(root.gpuVramPercent))
                  fontFamily: root.monoFont
                }
              }

              // Separate thermal / power / fan metadata strip
              Item {
                visible: root.gpuPowerW >= 0 || root.gpuFanRpm >= 0 || root.gpuHotspot >= 0
                width: parent.width
                implicitHeight: gpuExtras.implicitHeight

                Row {
                  id: gpuExtras
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  PlainText {
                    visible: root.gpuHotspot >= 0
                    text: strings.t("gpu.hotspot").arg(Model.formatTemp(root.gpuHotspot, root.tempUnit, Commons.I18n.formatNumber))
                    color: root.tempColor(root.gpuHotspot, 15, root.dimFg)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: Model.tempSeverityLevel(root.gpuHotspot, root.alertTempC, 15) > 0
                  }

                  PlainText {
                    visible: root.gpuPowerW >= 0
                    text: "󰉁 " + strings.t("gpu.power").arg(Commons.I18n.formatNumber(root.gpuPowerW))
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                  }

                  PlainText {
                    visible: root.gpuFanRpm >= 0
                    text: "󰈐 " + strings.t("gpu.fan").arg(Commons.I18n.formatNumber(root.gpuFanRpm))
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          // --- Memory Card (with silent-when-healthy PSI memory stall pill) ---
          TelemetryCard {
            iconGlyph: "󰍛"
            title: strings.t("metric.ram")
            subtitle: {
              if (root.memTotalBytes <= 0) return ""
              const usedStr = Model.formatBytes(root.memUsedBytes, Commons.I18n.formatNumber)
              const totalStr = Model.formatBytes(root.memTotalBytes, Commons.I18n.formatNumber)
              if (root.swapUsedBytes > 64 * 1024 * 1024) {
                return strings.t("ram.detailSwap")
                  .arg(usedStr)
                  .arg(totalStr)
                  .arg(Model.formatBytes(root.swapUsedBytes, Commons.I18n.formatNumber))
              }
              return strings.t("ram.detail").arg(usedStr).arg(totalStr)
            }
            valueText: root.memTotalBytes > 0 ? Commons.I18n.formatNumber(root.memoryUsage) + "%" : "—"
            badgeText: root.psiMem.level > 0
              ? strings.t("psi.stall").arg(Commons.I18n.formatNumber(root.psiMem.someAvg10, 0))
              : ""
            badgeColor: root.psiColor(root.psiMem.level)
            valueColor: root.severityText(root.memoryUsage, -1)
            sparkColor: root.psiMem.level >= 2 ? root.urgentColor : root.severityStroke(root.memoryUsage, -1)
            history: root.memoryHistory
            clickable: true
            onClicked: root.openProcessesSorted("mem")
          }

          // --- Bottom Split: Network I/O + Root Storage Quick Bar ---
          Row {
            id: bottomSplitRow
            width: parent.width
            spacing: Style.space(8)
            readonly property real splitHeight: Math.max(netMiniCol.implicitHeight, diskMiniCol.implicitHeight) + Style.space(16)

            // Network mini-card
            Rectangle {
              width: (parent.width - parent.spacing) * 0.56
              implicitHeight: bottomSplitRow.splitHeight
              radius: Style.cornerRadius
              color: root.subtleBg
              border.width: 1
              border.color: root.cardBorder

              Column {
                id: netMiniCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(4)

                Item {
                  width: parent.width
                  implicitHeight: netTitle.implicitHeight

                  Row {
                    id: netTitle
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(4)

                    PlainText {
                      id: netIconLbl
                      text: "󰓢"
                      color: root.accentColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }
                    PlainText {
                      id: netMetricLbl
                      text: strings.t("metric.net")
                      color: root.fg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      font.letterSpacing: 0.8
                    }
                    PlainText {
                      visible: root.netIface !== ""
                      text: root.netIface
                      color: root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                      width: Math.max(0, netTitle.width - netIconLbl.implicitWidth - netMetricLbl.implicitWidth - Style.space(8))
                    }
                  }
                }

                Sparkline {
                  id: netSpark
                  width: parent.width
                  height: Style.space(18)
                  history: root.netRxHistory
                  secondaryHistory: root.netTxHistory
                  autoScale: true
                  autoScaleFloor: 32768
                  lineColor: root.accentColor
                  secondaryColor: root.fg
                  guideColor: root.fg
                }

                Item {
                  width: parent.width
                  implicitHeight: netDownLbl.implicitHeight

                  PlainText {
                    id: netDownLbl
                    anchors.left: parent.left
                    text: strings.t("net.down").arg(Model.formatRate(
                      netSpark.hovering ? netSpark.hoveredValue : root.netRxRate,
                      Commons.I18n.formatNumber
                    ))
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  PlainText {
                    anchors.right: parent.right
                    text: strings.t("net.up").arg(Model.formatRate(
                      netSpark.hovering && netSpark.hoveredSecondaryValue >= 0 ? netSpark.hoveredSecondaryValue : root.netTxRate,
                      Commons.I18n.formatNumber
                    ))
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }

            // Root disk quick card (click opens Storage tab; shows PSI I/O stall if active)
            Rectangle {
              width: (parent.width - parent.spacing) * 0.44
              implicitHeight: bottomSplitRow.splitHeight
              radius: Style.cornerRadius
              color: diskQuickMouse.containsMouse ? root.hoverBg : root.subtleBg
              border.width: 1
              border.color: root.psiIo.level > 0
                ? Qt.rgba(root.psiColor(root.psiIo.level).r, root.psiColor(root.psiIo.level).g, root.psiColor(root.psiIo.level).b, 0.5)
                : root.cardBorder

              Behavior on color { ColorAnimation { duration: Style.duration(80) } }

              Column {
                id: diskMiniCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(6)

                Item {
                  width: parent.width
                  implicitHeight: diskHdrRow.implicitHeight

                  Row {
                    id: diskHdrRow
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(4)

                    PlainText {
                      text: "󰋊"
                      color: root.psiIo.level > 0
                        ? root.psiColor(root.psiIo.level)
                        : (root.rootDisk ? root.severityStroke(root.rootDisk.percent, -1) : root.accentColor)
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }
                    PlainText {
                      text: root.rootDisk ? root.rootDisk.mount : "/"
                      color: root.fg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  PlainText {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.rootDisk ? Commons.I18n.formatNumber(root.rootDisk.percent) + "%" : "—"
                    color: root.rootDisk ? root.severityText(root.rootDisk.percent, -1) : root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                }

                Rectangle {
                  width: parent.width
                  height: Style.space(6)
                  radius: height / 2
                  color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)

                  Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: (root.rootDisk && root.rootDisk.percent > 0)
                      ? Math.max(height, parent.width * root.rootDisk.percent / 100)
                      : 0
                    color: root.rootDisk ? root.severityStroke(root.rootDisk.percent, -1) : root.accentColor
                    Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                  }
                }

                PlainText {
                  width: parent.width
                  text: root.psiIo.level > 0
                    ? strings.t("psi.stall").arg(Commons.I18n.formatNumber(root.psiIo.someAvg10, 0))
                    : (root.rootDisk
                        ? strings.t("storage.free").arg(Model.formatBytes(root.rootDisk.availBytes, Commons.I18n.formatNumber))
                        : "—")
                  color: root.psiIo.level > 0 ? root.psiColor(root.psiIo.level) : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: root.psiIo.level > 0
                  elide: Text.ElideRight
                }
              }

              MouseArea {
                id: diskQuickMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.activeTab = 2
              }
            }
          }
        }

        // ==================== TAB 1: TOP PROCESSES ====================
        Column {
          visible: root.activeTab === 1
          width: parent.width
          spacing: Style.space(6)

          Item {
            width: parent.width
            implicitHeight: Style.space(22)

            PanelSectionHeader {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("processes.header").toUpperCase()
              foreground: root.fg
              fontFamily: root.monoFont
            }

            Row {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(4)

              // Search filter toggle (/)
              Rectangle {
                id: filterTogglePill
                width: Style.space(22)
                height: Style.space(20)
                radius: Style.cornerRadius
                readonly property bool lit: root.procFilterOpen || root.procFilterText !== ""
                color: lit
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20)
                  : (filterToggleMouse.containsMouse ? root.hoverBg : root.subtleBg)
                border.width: 1
                border.color: lit
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.45)
                  : root.cardBorder

                PlainText {
                  anchors.centerIn: parent
                  text: "󰍉"
                  color: filterTogglePill.lit ? root.fg : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                }

                MouseArea {
                  id: filterToggleMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.procFilterOpen && root.procFilterText === "") {
                      root.procFilterOpen = false
                    } else {
                      root.procFilterOpen = true
                      Qt.callLater(function() { procFilterInput.forceActiveFocus() })
                    }
                  }
                }

                PanelToolTip {
                  visible: filterToggleMouse.containsMouse
                  text: strings.t("processes.filterTip")
                  fontFamily: root.monoFont
                }
              }

              // App grouping toggle (Grp vs PID, hotkey G)
              Rectangle {
                id: groupPill
                width: groupLbl.implicitWidth + Style.space(10)
                height: Style.space(20)
                radius: Style.cornerRadius
                color: root.processGroupByName
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.14)
                  : (groupMouse.containsMouse ? root.hoverBg : root.subtleBg)
                border.width: 1
                border.color: root.processGroupByName
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.36)
                  : root.cardBorder

                PlainText {
                  id: groupLbl
                  anchors.centerIn: parent
                  text: root.processGroupByName
                    ? strings.t("processes.groupOn")
                    : strings.t("processes.groupOff")
                  color: (root.processGroupByName || groupMouse.containsMouse) ? root.fg : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  id: groupMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleProcessGrouping()
                }

                PanelToolTip {
                  visible: groupMouse.containsMouse
                  text: root.processGroupByName
                    ? strings.t("processes.groupOnTip")
                    : strings.t("processes.groupOffTip")
                  fontFamily: root.monoFont
                }
              }

              // CPU scale mode toggle (Tot vs Core, hotkey P)
              Rectangle {
                id: cpuModePill
                width: cpuModeLbl.implicitWidth + Style.space(10)
                height: Style.space(20)
                radius: Style.cornerRadius
                color: cpuModeMouse.containsMouse ? root.hoverBg : root.subtleBg
                border.width: 1
                border.color: root.cardBorder

                PlainText {
                  id: cpuModeLbl
                  anchors.centerIn: parent
                  text: root.processCpuMode === "per-core"
                    ? strings.t("processes.modePerCore")
                    : strings.t("processes.modeTotal")
                  color: cpuModeMouse.containsMouse ? root.fg : root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  id: cpuModeMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleProcessCpuMode()
                }

                PanelToolTip {
                  visible: cpuModeMouse.containsMouse
                  text: root.processCpuMode === "per-core"
                    ? strings.t("processes.modePerCoreTip")
                    : strings.t("processes.modeTotalTip")
                  fontFamily: root.monoFont
                }
              }

              Repeater {
                model: [
                  { id: "cpu", key: "processes.sortCpu" },
                  { id: "mem", key: "processes.sortMem" }
                ]

                delegate: Rectangle {
                  id: sortPill
                  required property var modelData
                  readonly property bool active: root.procSort === modelData.id

                  width: sortLbl.implicitWidth + Style.space(10)
                  height: Style.space(20)
                  radius: Style.cornerRadius
                  color: active
                    ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.20)
                    : (sortMouse.containsMouse ? root.hoverBg : root.subtleBg)
                  border.width: 1
                  border.color: active
                    ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.45)
                    : root.cardBorder

                  PlainText {
                    id: sortLbl
                    anchors.centerIn: parent
                    text: strings.t(sortPill.modelData.key)
                    color: sortPill.active ? root.fg : root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    id: sortMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      root.procSort = sortPill.modelData.id
                      root.recomputeProcesses()
                      if (root.procSort === "cpu" && !root.procCpuReady) root.refreshProcesses()
                    }
                  }
                }
              }
            }
          }

          // Collapsible inline '/' process filter bar (hidden when not filtering)
          Item {
            visible: root.procFilterOpen
            width: parent.width
            height: Style.space(26)

            TextField {
              id: procFilterInput
              anchors.fill: parent
              foreground: root.fg
              accent: root.accentColor
              font.family: root.monoFont
              font.pixelSize: Style.font.caption
              verticalPadding: Style.space(3)
              trailingPadding: Style.space(24)
              placeholderText: strings.t("processes.filterPlaceholder")
              text: root.procFilterText
              onTextEdited: {
                root.procFilterText = text
                root.recomputeProcesses()
              }
              Keys.onEscapePressed: {
                root.procFilterText = ""
                root.procFilterOpen = false
                root.recomputeProcesses()
                keyCatcher.forceActiveFocus()
              }
              Keys.onReturnPressed: keyCatcher.forceActiveFocus()

              Connections {
                target: root
                function onProcFilterTextChanged() {
                  if (procFilterInput.text !== root.procFilterText) {
                    procFilterInput.text = root.procFilterText
                  }
                }
              }
            }

            PlainText {
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: "󰅖"
              color: clearFilterMouse.containsMouse ? root.fg : root.dimFg
              font.family: root.monoFont
              font.pixelSize: Style.font.caption

              MouseArea {
                id: clearFilterMouse
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.procFilterText = ""
                  root.procFilterOpen = false
                  root.recomputeProcesses()
                  keyCatcher.forceActiveFocus()
                }
              }
            }
          }

          // Column headers aligned with process rows
          Item {
            visible: root.processes.length > 0
            width: parent.width
            implicitHeight: colProcHdr.implicitHeight

            PlainText {
              id: colProcHdr
              anchors.left: parent.left
              anchors.leftMargin: Style.space(8)
              text: strings.t("processes.colProcess")
              color: root.dimFg
              font.family: root.monoFont
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 0.7
            }

            Row {
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(8)

              PlainText {
                text: strings.t("processes.colCpu")
                color: root.procSort === "cpu" ? root.fg : root.dimFg
                font.family: root.monoFont
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.7
                horizontalAlignment: Text.AlignRight
                width: Style.space(52)
              }

              PlainText {
                text: strings.t("processes.colRam")
                color: root.procSort === "mem" ? root.fg : root.dimFg
                font.family: root.monoFont
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.7
                horizontalAlignment: Text.AlignRight
                width: Style.space(98)
              }
            }
          }

          PlainText {
            visible: root.processes.length === 0
            text: root.procFilterText !== ""
              ? strings.t("processes.noMatches").arg(root.procFilterText)
              : strings.t("processes.empty")
            color: root.dimFg
            font.family: root.monoFont
            font.pixelSize: Style.font.bodySmall
          }

          Column {
            visible: root.processes.length > 0
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.processes.length

              delegate: Rectangle {
                id: procRow
                required property int index
                readonly property var procData: (index >= 0 && index < root.processes.length)
                  ? root.processes[index]
                  : ({ rowId: "", pid: 0, pids: [], count: 0, grouped: false, name: "", cpu: -1, cpuTotal: -1, cpuPerCore: -1, memBytes: 0, memPercent: 0 })
                readonly property bool expanded: procData.rowId !== "" && root.selectedProcId === procData.rowId
                readonly property bool multiProc: procData.count > 1
                readonly property bool confirmingThis: !multiProc && procData.rowId !== "" && root.confirmSignalId === procData.rowId && root.confirmSignalKind !== ""
                readonly property real shareFrac: root.procSort === "mem"
                  ? Math.max(0, Math.min(1, procData.memPercent / 100))
                  : Math.max(0, Math.min(1, Math.max(0, procData.cpuTotal) / 100))

                width: parent.width
                implicitHeight: procRowCol.implicitHeight
                radius: Style.cornerRadius
                color: expanded
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.08)
                  : (procHeaderMouse.containsMouse ? root.hoverBg : root.subtleBg)
                border.width: 1
                border.color: expanded
                  ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.40)
                  : root.cardBorder
                clip: true

                Behavior on color { ColorAnimation { duration: Style.duration(80) } }

                Column {
                  id: procRowCol
                  width: parent.width

                  // Main clickable metric row
                  Item {
                    width: parent.width
                    height: Style.space(28)

                    // Proportional intensity fill (honest 0–100% of total CPU or system RAM)
                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      width: Math.round(parent.width * procRow.shareFrac)
                      color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.14)

                      Behavior on width { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
                    }

                    Item {
                      anchors.fill: parent
                      anchors.leftMargin: Style.space(8)
                      anchors.rightMargin: Style.space(8)

                      Row {
                        anchors.left: parent.left
                        anchors.right: procStats.left
                        anchors.rightMargin: Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(5)

                        PlainText {
                          text: procRow.procData.name
                          color: root.fg
                          font.family: root.monoFont
                          font.pixelSize: Style.font.bodySmall
                          font.bold: true
                          elide: Text.ElideRight
                          width: Math.min(implicitWidth, Math.max(24, parent.width - (countPill.visible ? countPill.width + Style.space(6) : 0)))
                          anchors.verticalCenter: parent.verticalCenter
                        }

                        PlainText {
                          id: countPill
                          visible: procRow.multiProc
                          text: strings.t("processes.countBadge").arg(Commons.I18n.formatNumber(procRow.procData.count))
                          color: root.dimFg
                          font.family: root.monoFont
                          font.pixelSize: Style.font.caption
                          anchors.verticalCenter: parent.verticalCenter
                        }
                      }

                      Row {
                        id: procStats
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(8)

                        PlainText {
                          text: procRow.procData.cpu >= 0
                            ? Commons.I18n.formatNumber(procRow.procData.cpu, 1) + "%"
                            : "—"
                          color: (root.procSort === "cpu" && procRow.procData.cpuTotal >= 0)
                            ? root.severityText(procRow.procData.cpuTotal, -1)
                            : root.dimFg
                          font.family: root.monoFont
                          font.pixelSize: Style.font.caption
                          font.bold: root.procSort === "cpu"
                          horizontalAlignment: Text.AlignRight
                          width: Style.space(52)
                        }

                        PlainText {
                          text: Model.formatBytes(procRow.procData.memBytes, Commons.I18n.formatNumber)
                          color: root.procSort === "mem" ? root.fg : root.dimFg
                          font.family: root.monoFont
                          font.pixelSize: Style.font.caption
                          font.bold: root.procSort === "mem"
                          horizontalAlignment: Text.AlignRight
                          width: Style.space(52)
                        }

                        PlainText {
                          text: Commons.I18n.formatNumber(procRow.procData.memPercent, 1) + "%"
                          color: root.procSort === "mem" ? root.severityText(procRow.procData.memPercent, -1) : root.dimFg
                          font.family: root.monoFont
                          font.pixelSize: Style.font.caption
                          font.bold: root.procSort === "mem"
                          horizontalAlignment: Text.AlignRight
                          width: Style.space(38)
                        }
                      }
                    }

                    MouseArea {
                      id: procHeaderMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        root.clearSignalConfirm()
                        root.selectedProcId = procRow.expanded ? "" : procRow.procData.rowId
                      }
                    }

                    PanelToolTip {
                      visible: procHeaderMouse.containsMouse && !procRow.expanded
                      fontFamily: root.monoFont
                      text: {
                        const m = procRow.procData
                        const memB = Model.formatBytes(m.memBytes, Commons.I18n.formatNumber)
                        const memP = Commons.I18n.formatNumber(m.memPercent, 1)
                        if (m.count > 1) {
                          if (m.cpuTotal >= 0) {
                            return strings.t("processes.tooltipGroup")
                              .arg(m.name)
                              .arg(Commons.I18n.formatNumber(m.count))
                              .arg(Commons.I18n.formatNumber(m.cpuTotal, 1))
                              .arg(Commons.I18n.formatNumber(m.cpuPerCore, 1))
                              .arg(memB)
                              .arg(memP)
                          }
                          return strings.t("processes.tooltipGroupNoCpu")
                            .arg(m.name)
                            .arg(Commons.I18n.formatNumber(m.count))
                            .arg(memB)
                            .arg(memP)
                        }
                        if (m.cpuTotal >= 0) {
                          return strings.t("processes.tooltip")
                            .arg(m.name)
                            .arg(String(m.pid))
                            .arg(Commons.I18n.formatNumber(m.cpuTotal, 1))
                            .arg(Commons.I18n.formatNumber(m.cpuPerCore, 1))
                            .arg(memB)
                            .arg(memP)
                        }
                        return strings.t("processes.tooltipNoCpu")
                          .arg(m.name)
                          .arg(String(m.pid))
                          .arg(memB)
                          .arg(memP)
                      }
                    }
                  }

                  // Progressive-disclosure inline action drawer (only when row is clicked)
                  Item {
                    visible: procRow.expanded
                    width: parent.width
                    height: Style.space(26)

                    Rectangle {
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.top: parent.top
                      height: 1
                      color: root.cardBorder
                    }

                    PlainText {
                      anchors.left: parent.left
                      anchors.leftMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      text: root.signalErrorRowId === procRow.procData.rowId
                        ? strings.t("processes.actionDenied")
                        : (procRow.multiProc
                            ? strings.t("processes.actionGroupCount").arg(Commons.I18n.formatNumber(procRow.procData.count))
                            : strings.t("processes.actionPid").arg(String(procRow.procData.pid)))
                      color: root.signalErrorRowId === procRow.procData.rowId ? root.urgentColor : root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }

                    Row {
                      anchors.right: parent.right
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(4)

                      // Group mode: Inspect individual PIDs
                      InlineActionChip {
                        visible: procRow.multiProc
                        label: strings.t("processes.actionInspect")
                        accent: root.accentColor
                        onClicked: root.inspectGroupPids(procRow.procData.name)
                      }

                      // Copy PID(s)
                      InlineActionChip {
                        visible: root.hw.hasWlCopy && !procRow.confirmingThis
                        label: root.copiedRowId === procRow.procData.rowId
                          ? strings.t("processes.actionCopied")
                          : (procRow.multiProc ? strings.t("processes.actionCopyPids") : strings.t("processes.actionCopyPid"))
                        accent: root.copiedRowId === procRow.procData.rowId ? root.accentColor : root.dimFg
                        onClicked: root.copyTextToClipboard(procRow.procData.pids.join(" "), procRow.procData.rowId)
                      }

                      // Single PID: Safe 2-step TERM & KILL
                      InlineActionChip {
                        visible: !procRow.multiProc && !procRow.confirmingThis && Model.isSafeUserPid(procRow.procData.pid)
                        label: strings.t("processes.actionTerm")
                        accent: root.warnColor
                        onClicked: root.armSignalConfirm(procRow.procData, "TERM")
                      }

                      InlineActionChip {
                        visible: !procRow.multiProc && !procRow.confirmingThis && Model.isSafeUserPid(procRow.procData.pid)
                        label: strings.t("processes.actionKill")
                        accent: root.urgentColor
                        onClicked: root.armSignalConfirm(procRow.procData, "KILL")
                      }

                      // 2-step confirmation state
                      InlineActionChip {
                        visible: procRow.confirmingThis
                        label: root.confirmSignalKind === "KILL"
                          ? strings.t("processes.actionConfirmKill")
                          : strings.t("processes.actionConfirmTerm")
                        accent: root.urgentColor
                        strong: true
                        onClicked: root.armSignalConfirm(procRow.procData, root.confirmSignalKind)
                      }

                      InlineActionChip {
                        visible: procRow.confirmingThis
                        label: strings.t("processes.actionCancel")
                        accent: root.dimFg
                        onClicked: root.clearSignalConfirm()
                      }
                    }
                  }
                }
              }
            }
          }

          // Footer quick launch for btop
          Rectangle {
            visible: root.hw.hasBtop
            width: parent.width
            height: Style.space(30)
            radius: Style.cornerRadius
            color: btopFooterMouse.containsMouse ? root.hoverBg : root.subtleBg
            border.width: 1
            border.color: btopFooterMouse.containsMouse
              ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.4)
              : root.cardBorder

            Behavior on color { ColorAnimation { duration: Style.duration(80) } }

            Row {
              anchors.centerIn: parent
              spacing: Style.space(6)

              PlainText {
                text: "󰆍"
                color: root.accentColor
                font.family: root.monoFont
                font.pixelSize: Style.font.body
                anchors.verticalCenter: parent.verticalCenter
              }

              PlainText {
                text: strings.t("processes.openBtop")
                color: root.fg
                font.family: root.monoFont
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            MouseArea {
              id: btopFooterMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.launchBtop()
            }
          }
        }

        // ==================== TAB 2: STORAGE & HARDWARE ====================
        Column {
          visible: root.activeTab === 2
          width: parent.width
          spacing: Style.space(8)

          // Live Disk I/O throughput card (from /proc/diskstats — zero forks!)
          Rectangle {
            visible: root.diskIoReady || root.diskReadHistory.length > 0
            width: parent.width
            implicitHeight: diskIoCol.implicitHeight + Style.space(14)
            radius: Style.cornerRadius
            color: root.subtleBg
            border.width: 1
            border.color: root.cardBorder

            Column {
              id: diskIoCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(7)
              spacing: Style.space(4)

              Item {
                width: parent.width
                implicitHeight: Math.max(diskIoLeft.implicitHeight, diskIoRight.implicitHeight)

                Row {
                  id: diskIoLeft
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(5)

                  PlainText {
                    text: "󰋊"
                    color: root.psiIo.level > 0 ? root.psiColor(root.psiIo.level) : root.accentColor
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    text: strings.t("metric.diskIo")
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 0.8
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PsiBadge {
                    visible: root.psiIo.level > 0
                    psi: root.psiIo
                    resourceLabel: strings.t("metric.diskIo")
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                Row {
                  id: diskIoRight
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(10)

                  PlainText {
                    text: strings.t("diskIo.read").arg(Model.formatRate(
                      diskIoSpark.hovering ? diskIoSpark.hoveredValue : root.diskReadRate,
                      Commons.I18n.formatNumber
                    ))
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  PlainText {
                    text: strings.t("diskIo.write").arg(Model.formatRate(
                      diskIoSpark.hovering && diskIoSpark.hoveredSecondaryValue >= 0
                        ? diskIoSpark.hoveredSecondaryValue : root.diskWriteRate,
                      Commons.I18n.formatNumber
                    ))
                    color: root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                  }
                }
              }

              Sparkline {
                id: diskIoSpark
                width: parent.width
                height: Style.space(18)
                history: root.diskReadHistory
                secondaryHistory: root.diskWriteHistory
                autoScale: true
                autoScaleFloor: 65536
                lineColor: root.psiIo.level >= 2 ? root.urgentColor : root.accentColor
                secondaryColor: root.fg
                guideColor: root.fg
              }
            }
          }

          Item {
            width: parent.width
            implicitHeight: Style.space(22)

            PanelSectionHeader {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("storage.header").toUpperCase()
              foreground: root.fg
              fontFamily: root.monoFont
            }

            PanelActionButton {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰑐"
              tooltipText: strings.t("action.refresh")
              foreground: root.fg
              fontFamily: root.monoFont
              onClicked: root.refreshDisks()
            }
          }

          PlainText {
            visible: root.disks.length === 0
            text: strings.t("storage.empty")
            color: root.dimFg
            font.family: root.monoFont
            font.pixelSize: Style.font.bodySmall
          }

          Column {
            visible: root.disks.length > 0
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: root.disks

              delegate: Rectangle {
                id: diskRow
                required property var modelData
                readonly property color barColor: modelData.percent >= 90
                  ? root.urgentColor
                  : (modelData.percent >= 80 ? root.warnColor : root.accentColor)

                width: parent.width
                implicitHeight: diskInner.implicitHeight + Style.space(14)
                radius: Style.cornerRadius
                color: root.subtleBg
                border.width: 1
                border.color: root.cardBorder

                Column {
                  id: diskInner
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(7)
                  spacing: Style.space(5)

                  Item {
                    width: parent.width
                    implicitHeight: Math.max(mountLbl.implicitHeight, pctLbl.implicitHeight)

                    PlainText {
                      id: mountLbl
                      anchors.left: parent.left
                      anchors.right: pctLbl.left
                      anchors.rightMargin: Style.space(8)
                      text: diskRow.modelData.mount
                      color: root.fg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                      elide: Text.ElideMiddle
                    }

                    PlainText {
                      id: pctLbl
                      anchors.right: parent.right
                      text: Commons.I18n.formatNumber(diskRow.modelData.percent) + "%"
                      color: diskRow.modelData.percent >= 80 ? diskRow.barColor : root.fg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }
                  }

                  Rectangle {
                    width: parent.width
                    height: Style.space(5)
                    radius: height / 2
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)

                    Rectangle {
                      height: parent.height
                      radius: parent.radius
                      width: diskRow.modelData.percent > 0
                        ? Math.max(height, parent.width * diskRow.modelData.percent / 100)
                        : 0
                      color: diskRow.barColor
                      Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                    }
                  }

                  Item {
                    width: parent.width
                    implicitHeight: usedLbl.implicitHeight

                    PlainText {
                      id: usedLbl
                      anchors.left: parent.left
                      text: strings.t("storage.usedOf")
                        .arg(Model.formatBytes(diskRow.modelData.usedBytes, Commons.I18n.formatNumber))
                        .arg(Model.formatBytes(diskRow.modelData.sizeBytes, Commons.I18n.formatNumber))
                      color: root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }

                    PlainText {
                      anchors.right: parent.right
                      text: strings.t("storage.free")
                        .arg(Model.formatBytes(diskRow.modelData.availBytes, Commons.I18n.formatNumber))
                      color: root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }
                  }
                }
              }
            }
          }

          PanelSeparator {
            visible: root.hw.cpuModel !== "" || root.hw.gpuModel !== "" || root.memTotalBytes > 0
            foreground: root.fg
          }

          Column {
            visible: root.hw.cpuModel !== "" || root.hw.gpuModel !== "" || root.memTotalBytes > 0
            width: parent.width
            spacing: Style.space(3)

            PanelSectionHeader {
              text: strings.t("storage.hardware").toUpperCase()
              foreground: root.fg
              fontFamily: root.monoFont
            }

            HardwareLine {
              visible: root.hw.cpuModel !== ""
              label: strings.t("metric.cpu")
              value: root.hw.cpuModel
            }
            HardwareLine {
              visible: root.hw.gpuModel !== ""
              label: strings.t("metric.gpu")
              value: root.hw.gpuModel
            }
            HardwareLine {
              visible: root.memTotalBytes > 0
              label: strings.t("metric.ram")
              value: root.swapTotalBytes > 0
                ? strings.t("hardware.ramSwap")
                    .arg(Model.formatBytes(root.memTotalBytes, Commons.I18n.formatNumber))
                    .arg(Model.formatBytes(root.swapTotalBytes, Commons.I18n.formatNumber))
                : Model.formatBytes(root.memTotalBytes, Commons.I18n.formatNumber)
            }
          }
        }
      }
    }
  }

  // --- Reusable inline components ------------------------------------------
  component PsiBadge: Rectangle {
    id: badge
    required property var psi
    required property string resourceLabel
    readonly property color tint: root.psiColor(psi.level)

    width: badgeLbl.implicitWidth + Style.space(8)
    height: Style.space(16)
    radius: Math.max(2, Style.cornerRadius - 1)
    color: Qt.rgba(tint.r, tint.g, tint.b, 0.16)
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, 0.45)

    PlainText {
      id: badgeLbl
      anchors.centerIn: parent
      text: strings.t("psi.stall").arg(Commons.I18n.formatNumber(badge.psi.someAvg10, 0))
      color: badge.tint
      font.family: root.monoFont
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea {
      id: badgeHover
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.NoButton
    }

    PanelToolTip {
      visible: badgeHover.containsMouse
      text: strings.t("psi.stallTip")
        .arg(Commons.I18n.formatNumber(badge.psi.someAvg10, 1))
        .arg(badge.resourceLabel)
      fontFamily: root.monoFont
    }
  }

  component InlineActionChip: Rectangle {
    id: chip
    required property string label
    property color accent: root.dimFg
    property bool strong: false
    signal clicked()

    width: chipLbl.implicitWidth + Style.space(10)
    height: Style.space(18)
    radius: Math.max(2, Style.cornerRadius - 1)
    color: strong
      ? Qt.rgba(accent.r, accent.g, accent.b, 0.24)
      : (chipMouse.containsMouse ? Qt.rgba(accent.r, accent.g, accent.b, 0.18) : root.subtleBg)
    border.width: 1
    border.color: (strong || chipMouse.containsMouse)
      ? Qt.rgba(accent.r, accent.g, accent.b, 0.55)
      : root.cardBorder

    PlainText {
      id: chipLbl
      anchors.centerIn: parent
      text: chip.label
      color: (chip.strong || chipMouse.containsMouse) ? chip.accent : root.fg
      font.family: root.monoFont
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.clicked()
    }
  }

  component TelemetryCard: Rectangle {
    id: card
    required property string iconGlyph
    required property string title
    property string subtitle: ""
    required property string valueText
    property string badgeText: ""
    property color badgeColor: root.dimFg
    property color valueColor: root.fg
    property color sparkColor: root.accentColor
    required property var history
    property bool clickable: false

    signal clicked()

    width: parent.width
    implicitHeight: cardCol.implicitHeight + Style.space(16)
    radius: Style.cornerRadius
    color: (clickable && cardMouse.containsMouse) ? root.hoverBg : root.subtleBg
    border.width: 1
    border.color: root.cardBorder

    Behavior on color { ColorAnimation { duration: Style.duration(80) } }

    MouseArea {
      id: cardMouse
      anchors.fill: parent
      enabled: card.clickable
      hoverEnabled: card.clickable
      cursorShape: card.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: card.clicked()
    }

    Column {
      id: cardCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(8)
      spacing: Style.space(6)

      Item {
        width: parent.width
        implicitHeight: Math.max(leftRow.implicitHeight, rightRow.implicitHeight)

        Row {
          id: leftRow
          anchors.left: parent.left
          anchors.right: rightRow.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)

          PlainText {
            id: cardIconLbl
            text: card.iconGlyph
            color: card.sparkColor
            font.family: root.monoFont
            font.pixelSize: Style.font.body
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            id: cardTitleLbl
            text: card.title
            color: root.fg
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.9
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            visible: card.subtitle !== ""
            text: card.subtitle
            color: root.dimFg
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            width: Math.max(0, leftRow.width - cardIconLbl.implicitWidth - cardTitleLbl.implicitWidth - Style.space(12))
            anchors.verticalCenter: parent.verticalCenter
          }
        }

        Row {
          id: rightRow
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)

          PlainText {
            text: spark.hovering
              ? Commons.I18n.formatNumber(Math.round(spark.hoveredValue)) + "%"
              : card.valueText
            color: spark.hovering ? root.accentColor : card.valueColor
            font.family: root.monoFont
            font.pixelSize: Style.font.subtitle
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            visible: card.badgeText !== ""
            text: card.badgeText
            color: card.badgeColor
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }

      Sparkline {
        id: spark
        width: parent.width
        height: Style.space(26)
        history: card.history
        lineColor: card.sparkColor
        guideColor: root.fg
      }
    }
  }

  component HardwareLine: Item {
    id: hwLine
    required property string label
    required property string value

    width: parent.width
    implicitHeight: Math.max(hwKey.implicitHeight, hwVal.implicitHeight)

    PlainText {
      id: hwKey
      anchors.left: parent.left
      width: Style.space(40)
      text: hwLine.label
      color: root.dimFg
      font.family: root.monoFont
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    PlainText {
      id: hwVal
      anchors.left: hwKey.right
      anchors.right: parent.right
      text: hwLine.value
      color: root.fg
      font.family: root.monoFont
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
    }
  }
}
