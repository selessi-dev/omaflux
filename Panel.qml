pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "selessi.system-pulse"
  ipcTarget: "selessi.system-pulse"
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
    return (v === "cpu" || v === "cpu-mem" || v === "cpu-gpu") ? v : "icon"
  }
  readonly property int configuredIntervalSec: Math.max(1, Math.min(10, Number(setting("refreshIntervalSec", 2)) || 2))
  property int sessionIntervalSec: 0
  readonly property int refreshIntervalSec: sessionIntervalSec > 0 ? sessionIntervalSec : configuredIntervalSec
  readonly property string tempUnit: String(setting("tempUnit", "C")).toUpperCase() === "F" ? "F" : "C"
  readonly property int alertTempC: Math.max(60, Math.min(105, Number(setting("alertTempC", 85)) || 85))
  readonly property string processCpuMode: String(setting("processCpuMode", "total")) === "per-core" ? "per-core" : "total"

  readonly property bool barActive: barDisplay !== "icon"
    && !(root.bar && (root.bar.barHidden || root.bar.sessionLocked))

  readonly property real openPanelIndicatorWidth: barDisplay !== "icon" && !button.vertical
    ? button.paintedContentWidth : 0

  // --- Panel UI state ------------------------------------------------------
  property int activeTab: 0          // 0 = Overview, 1 = Processes, 2 = Storage
  property string procSort: "cpu"    // "cpu" | "mem"
  property bool paused: false
  property bool probed: false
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
    hasBtop: false
  })
  readonly property bool hasGpu: hw.gpuVendor !== "none"
    && (hw.gpuBusyPath !== "" || hw.gpuTempPath !== "" || hw.hasNvidiaSmi)
  readonly property bool useNvidiaSmi: hw.gpuVendor === "nvidia" && hw.gpuBusyPath === "" && hw.hasNvidiaSmi

  // --- Live metric state ---------------------------------------------------
  property int cpuUsage: 0
  property bool cpuReady: false
  property int cpuTemp: -1
  property double prevCpuTotal: 0
  property double prevCpuIdle: 0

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

  readonly property var rootDisk: disks.length > 0 ? disks[0] : null
  readonly property int gpuVramPercent: (gpuVramUsedBytes >= 0 && gpuVramTotalBytes > 0)
    ? Model.clampPct((gpuVramUsedBytes * 100) / gpuVramTotalBytes) : -1

  readonly property bool isAlerting:
    (cpuTemp >= alertTempC)
    || (gpuTemp >= alertTempC)
    || (cpuReady && cpuUsage >= 95)
    || (memTotalBytes > 0 && memoryUsage >= 95)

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

  function persistSetting(patch) {
    root.settings = Object.assign({}, root.settings, patch)
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, root.settings)
    }
  }

  function cycleBarDisplay() {
    const modes = hasGpu ? ["icon", "cpu", "cpu-mem", "cpu-gpu"] : ["icon", "cpu", "cpu-mem"]
    const idx = modes.indexOf(barDisplay)
    const next = modes[(idx + 1) % modes.length]
    persistSetting({ barDisplay: next })
    if (next !== "icon") {
      ensureProbed()
      sampleBarMetrics()
    }
  }

  function cycleRefreshRate() {
    const rates = [1, 2, 5]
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
    statFile.reload()
    if (barDisplay === "cpu-mem") memFile.reload()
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
      // Drop stale graphs and process baselines after >15s closed so old
      // samples never splice into fresh telemetry.
      if (lastClosedAt > 0 && (now - lastClosedAt) > 15000) {
        cpuHistory = []
        gpuHistory = []
        memoryHistory = []
        netRxHistory = []
        netTxHistory = []
        prevCpuTotal = 0
        prevNetTs = 0
        prevProcSnap = null
        currProcSnap = null
        procCpuReady = false
        processes = []
      }
      ensureProbed()
      sampleActiveView()
      refreshDisks()
      // Fast 220ms follow-up in-process read so CPU % and Net rate appear immediately.
      if (prevCpuTotal <= 0 || prevNetTs <= 0) primeTimer.restart()
    } else {
      lastClosedAt = Date.now()
      primeTimer.stop()
      procPrimeTimer.stop()
    }
  }

  onActiveTabChanged: {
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
    } else if (activeTab === 2 && disks.length === 0) {
      refreshDisks()
    }
  }

  onBarActiveChanged: {
    if (barActive) {
      ensureProbed()
      sampleBarMetrics()
      if (prevCpuTotal <= 0) primeTimer.restart()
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
    target: "selessi.system-pulse"
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function cycleBarDisplay(): void { root.cycleBarDisplay() }
    function toggleProcessCpuMode(): void { root.toggleProcessCpuMode() }
  }

  // --- One-time hardware probe + infrequent disk/process helpers -----------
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
      "df", "-B1",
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

  // --- Zero-fork native FileView kernel telemetry readers ------------------
  // Paths stay empty while closed + icon-only (0 startup reads, 0 idle I/O),
  // then activate on demand and reload asynchronously off the UI thread.
  FileView {
    id: statFile
    path: (root.opened || root.barActive) ? "/proc/stat" : ""
    watchChanges: false
    printErrors: false
    onLoaded: {
      const r = Model.parseCpuStat(text(), root.prevCpuTotal, root.prevCpuIdle)
      if (!r.valid) return
      root.prevCpuTotal = r.total
      root.prevCpuIdle = r.idle
      if (r.percent >= 0) {
        root.cpuUsage = r.percent
        root.cpuReady = true
        if (root.opened) root.cpuHistory = Model.appendHistory(root.cpuHistory, r.percent)
      }
    }
  }

  FileView {
    id: memFile
    path: (root.opened || root.barDisplay === "cpu-mem") ? "/proc/meminfo" : ""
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
    path: root.opened ? "/proc/net/dev" : ""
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
    id: cpuTempFile
    path: (root.opened || root.barActive) ? root.hw.cpuTempPath : ""
    watchChanges: false
    printErrors: false
    onLoaded: root.cpuTemp = Model.parseMilliC(text())
  }

  FileView {
    id: gpuBusyFile
    path: (root.opened || root.barDisplay === "cpu-gpu") ? root.hw.gpuBusyPath : ""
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

      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) root.activeTab = (root.activeTab + (dx > 0 ? 1 : 2)) % 3
      }
      onActivateRequested: root.paused = !root.paused
      onTextKey: function(keyText) {
        const k = String(keyText || "").toLowerCase()
        if (k === "1") root.activeTab = 0
        else if (k === "2") root.activeTab = 1
        else if (k === "3") root.activeTab = 2
        else if (k === "r") root.manualRefresh()
        else if (k === "b" && root.hw.hasBtop) root.launchBtop()
        else if (k === "c" && root.activeTab === 1) {
          root.procSort = "cpu"
          root.recomputeProcesses()
          if (!root.procCpuReady) root.refreshProcesses()
        } else if (k === "m" && root.activeTab === 1) {
          root.procSort = "mem"
          root.recomputeProcesses()
        } else if (k === "p" && root.activeTab === 1) {
          root.toggleProcessCpuMode()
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

          // --- CPU Card ---
          TelemetryCard {
            iconGlyph: "󰻠"
            title: strings.t("metric.cpu")
            subtitle: root.hw.cpuThreads > 0
              ? strings.t("cpu.threadsLoad")
                  .arg(Commons.I18n.formatNumber(root.hw.cpuThreads))
                  .arg(Commons.I18n.formatNumber(root.load1, 2))
                  .arg(Commons.I18n.formatNumber(root.load5, 2))
                  .arg(Commons.I18n.formatNumber(root.load15, 2))
              : ""
            valueText: root.cpuReady ? Commons.I18n.formatNumber(root.cpuUsage) + "%" : "—"
            badgeText: root.cpuTemp >= 0 ? Model.formatTemp(root.cpuTemp, root.tempUnit, Commons.I18n.formatNumber) : ""
            badgeColor: root.severityText(0, root.cpuTemp)
            valueColor: root.severityText(root.cpuUsage, root.cpuTemp)
            sparkColor: root.severityStroke(root.cpuUsage, root.cpuTemp)
            history: root.cpuHistory
            clickable: true
            onClicked: root.openProcessesSorted("cpu")
          }

          // --- GPU Card (with VRAM bar + Power/Fan telemetry) ---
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
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    text: "󰢮"
                    color: root.severityStroke(Math.max(0, root.gpuUsage), root.gpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.body
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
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
                    color: gpuSpark.hovering ? root.accentColor : root.severityText(Math.max(0, root.gpuUsage), root.gpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  PlainText {
                    visible: root.gpuTemp >= 0
                    text: Model.formatTemp(root.gpuTemp, root.tempUnit, Commons.I18n.formatNumber)
                    color: root.severityText(0, root.gpuTemp)
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }

              Sparkline {
                id: gpuSpark
                width: parent.width
                height: Style.space(26)
                history: root.gpuHistory
                lineColor: root.severityStroke(Math.max(0, root.gpuUsage), root.gpuTemp)
                guideColor: root.fg
              }

              // VRAM progress bar + Hotspot / Power / Fan strip
              Item {
                visible: root.gpuVramPercent >= 0 || root.gpuPowerW >= 0 || root.gpuFanRpm >= 0 || root.gpuHotspot >= 0
                width: parent.width
                implicitHeight: Math.max(vramBarWrap.height, gpuExtras.implicitHeight)

                Item {
                  id: vramBarWrap
                  visible: root.gpuVramPercent >= 0
                  anchors.left: parent.left
                  anchors.right: gpuExtras.visible ? gpuExtras.left : parent.right
                  anchors.rightMargin: gpuExtras.visible ? Style.space(8) : 0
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
                      color: root.severityStroke(root.gpuVramPercent, -1)
                      Behavior on width { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                    }
                  }
                }

                Row {
                  id: gpuExtras
                  visible: root.gpuPowerW >= 0 || root.gpuFanRpm >= 0 || root.gpuHotspot >= 0
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  PlainText {
                    visible: root.gpuHotspot >= 0
                    text: strings.t("gpu.hotspot").arg(Model.formatTemp(root.gpuHotspot, root.tempUnit, Commons.I18n.formatNumber))
                    color: root.gpuHotspot >= root.alertTempC + 7 ? root.warnColor : root.dimFg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.caption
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

          // --- Memory Card ---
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
            badgeText: ""
            badgeColor: root.dimFg
            valueColor: root.severityText(root.memoryUsage, -1)
            sparkColor: root.severityStroke(root.memoryUsage, -1)
            history: root.memoryHistory
            clickable: true
            onClicked: root.openProcessesSorted("mem")
          }

          // --- Bottom Split: Network I/O + Root Storage Quick Bar ---
          Row {
            width: parent.width
            spacing: Style.space(8)

            // Network mini-card
            Rectangle {
              width: (parent.width - parent.spacing) * 0.56
              implicitHeight: Style.space(64)
              radius: Style.cornerRadius
              color: root.subtleBg
              border.width: 1
              border.color: root.cardBorder

              Column {
                anchors.fill: parent
                anchors.margins: Style.space(8)
                spacing: Style.space(4)

                Item {
                  width: parent.width
                  implicitHeight: netTitle.implicitHeight

                  Row {
                    id: netTitle
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(4)

                    PlainText {
                      text: "󰓢"
                      color: root.accentColor
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                    }
                    PlainText {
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

            // Root disk quick card (click opens Storage tab)
            Rectangle {
              width: (parent.width - parent.spacing) * 0.44
              implicitHeight: Style.space(64)
              radius: Style.cornerRadius
              color: diskQuickMouse.containsMouse ? root.hoverBg : root.subtleBg
              border.width: 1
              border.color: root.cardBorder

              Behavior on color { ColorAnimation { duration: Style.duration(80) } }

              Column {
                anchors.fill: parent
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
                      color: root.rootDisk ? root.severityStroke(root.rootDisk.percent, -1) : root.accentColor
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
                  text: root.rootDisk
                    ? strings.t("storage.free").arg(Model.formatBytes(root.rootDisk.availBytes, Commons.I18n.formatNumber))
                    : "—"
                  color: root.dimFg
                  font.family: root.monoFont
                  font.pixelSize: Style.font.caption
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

              // CPU scale mode toggle (Total vs Per-Core)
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

                  width: sortLbl.implicitWidth + Style.space(12)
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
            text: strings.t("processes.empty")
            color: root.dimFg
            font.family: root.monoFont
            font.pixelSize: Style.font.bodySmall
          }

          Column {
            visible: root.processes.length > 0
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.processes

              delegate: Rectangle {
                id: procRow
                required property var modelData
                readonly property real shareFrac: root.procSort === "mem"
                  ? Math.max(0, Math.min(1, modelData.memPercent / 100))
                  : Math.max(0, Math.min(1, Math.max(0, modelData.cpuTotal) / 100))

                width: parent.width
                height: Style.space(28)
                radius: Style.cornerRadius
                color: procHover.containsMouse ? root.hoverBg : root.subtleBg
                border.width: 1
                border.color: root.cardBorder
                clip: true

                Behavior on color { ColorAnimation { duration: Style.duration(80) } }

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

                  PlainText {
                    id: procName
                    anchors.left: parent.left
                    anchors.right: procStats.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    text: procRow.modelData.name
                    color: root.fg
                    font.family: root.monoFont
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideRight
                  }

                  Row {
                    id: procStats
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(8)

                    PlainText {
                      text: procRow.modelData.cpu >= 0
                        ? Commons.I18n.formatNumber(procRow.modelData.cpu, 1) + "%"
                        : "—"
                      color: (root.procSort === "cpu" && procRow.modelData.cpuTotal >= 0)
                        ? root.severityText(procRow.modelData.cpuTotal, -1)
                        : root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: root.procSort === "cpu"
                      horizontalAlignment: Text.AlignRight
                      width: Style.space(52)
                    }

                    PlainText {
                      text: Model.formatBytes(procRow.modelData.memBytes, Commons.I18n.formatNumber)
                      color: root.procSort === "mem" ? root.fg : root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: root.procSort === "mem"
                      horizontalAlignment: Text.AlignRight
                      width: Style.space(52)
                    }

                    PlainText {
                      text: Commons.I18n.formatNumber(procRow.modelData.memPercent, 1) + "%"
                      color: root.procSort === "mem" ? root.severityText(procRow.modelData.memPercent, -1) : root.dimFg
                      font.family: root.monoFont
                      font.pixelSize: Style.font.caption
                      font.bold: root.procSort === "mem"
                      horizontalAlignment: Text.AlignRight
                      width: Style.space(38)
                    }
                  }
                }

                MouseArea {
                  id: procHover
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.NoButton
                }

                PanelToolTip {
                  visible: procHover.containsMouse
                  fontFamily: root.monoFont
                  text: {
                    const m = procRow.modelData
                    const memB = Model.formatBytes(m.memBytes, Commons.I18n.formatNumber)
                    const memP = Commons.I18n.formatNumber(m.memPercent, 1)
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
            text: card.iconGlyph
            color: card.sparkColor
            font.family: root.monoFont
            font.pixelSize: Style.font.body
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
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
            width: Math.max(0, leftRow.width - Style.space(58))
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
