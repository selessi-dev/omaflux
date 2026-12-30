#!/usr/bin/env node
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { execFileSync } = require("node:child_process");

const ROOT = path.resolve(__dirname, "..");

function loadModel() {
  const raw = fs.readFileSync(path.join(ROOT, "Model.js"), "utf8");
  const stripped = raw.replace(/^\s*\.pragma\s+library\s*\n/, "");
  const sandbox = { Math, Number, String, Array, Object, isFinite, parseInt };
  vm.createContext(sandbox);
  vm.runInContext(stripped, sandbox, { filename: "Model.js" });
  return sandbox;
}

const Model = loadModel();
let passed = 0;
let failed = 0;

function test(name, fn) {
  try {
    fn();
    passed++;
    console.log(`  PASS  ${name}`);
  } catch (err) {
    failed++;
    console.error(`  FAIL  ${name}`);
    console.error(`        ${err.stack || err.message}`);
  }
}

console.log("Running OmaFlux test suite...\n");

test("live process CPU uses interval delta, not lifetime average", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t100000",
    "MEMTOTAL\t16777216",
    "100\t10\t500000\t50000\told-java",
    "200\t20\t1000\t25000\tactive-worker"
  ].join("\n"));

  const snap2 = Model.parseProcSnapshot([
    "TOTAL\t101000",
    "MEMTOTAL\t16777216",
    "100\t10\t500000\t50000\told-java",
    "200\t20\t1200\t25000\tactive-worker"
  ].join("\n"));

  const totalMode = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    cpuThreads: 8,
    pageSize: 4096,
    limit: 8
  });

  assert.equal(totalMode.ready, true);
  assert.equal(totalMode.cpuReady, true);
  assert.equal(totalMode.processes[0].name, "active-worker");
  assert.equal(totalMode.processes[0].cpu, 20);
  assert.equal(totalMode.processes[0].cpuTotal, 20);
  assert.equal(totalMode.processes[0].cpuPerCore, 160);
  assert.equal(totalMode.processes[1].name, "old-java");
  assert.equal(totalMode.processes[1].cpu, 0);

  const perCoreMode = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "per-core",
    cpuThreads: 8,
    pageSize: 4096,
    limit: 8
  });
  assert.equal(perCoreMode.processes[0].cpu, 160);
  assert.equal(perCoreMode.processes[0].cpuTotal, 20);
});

test("process app grouping combines CPU, RSS, and PIDs by app name", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t100000",
    "MEMTOTAL\t16777216",
    "101\t10\t1000\t100000\tbrave",
    "102\t11\t2000\t150000\tbrave",
    "103\t12\t500\t50000\tbrave",
    "200\t20\t1000\t80000\trustc"
  ].join("\n"));

  const snap2 = Model.parseProcSnapshot([
    "TOTAL\t101000",
    "MEMTOTAL\t16777216",
    "101\t10\t1050\t100000\tbrave",
    "102\t11\t2080\t150000\tbrave",
    "103\t12\t520\t50000\tbrave",
    "200\t20\t1100\t80000\trustc"
  ].join("\n"));

  const grouped = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    groupByName: true,
    cpuThreads: 8,
    pageSize: 4096
  });

  assert.equal(grouped.processes.length, 2);
  // brave: (50+80+20)/1000 = 15%, rss = 300000 * 4096
  assert.equal(grouped.processes[0].name, "brave");
  assert.equal(grouped.processes[0].count, 3);
  assert.deepEqual(Array.from(grouped.processes[0].pids), [101, 102, 103]);
  assert.equal(grouped.processes[0].cpuTotal, 15);
  assert.equal(grouped.processes[0].memBytes, 300000 * 4096);
  // rustc: 100/1000 = 10%
  assert.equal(grouped.processes[1].name, "rustc");
  assert.equal(grouped.processes[1].count, 1);
  assert.equal(grouped.processes[1].cpuTotal, 10);
});

test("process live filter matches name (case-insensitive) and PID", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t10000",
    "MEMTOTAL\t8388608",
    "1056\t10\t100\t10000\tOmelody",
    "2677\t10\t100\t10000\tHyprland"
  ].join("\n"));
  const snap2 = Model.parseProcSnapshot([
    "TOTAL\t10100",
    "MEMTOTAL\t8388608",
    "1056\t10\t110\t10000\tOmelody",
    "2677\t10\t120\t10000\tHyprland"
  ].join("\n"));

  const byName = Model.computeProcessDeltas(snap1, snap2, { filter: "melod" });
  assert.equal(byName.processes.length, 1);
  assert.equal(byName.processes[0].name, "Omelody");

  const byPid = Model.computeProcessDeltas(snap1, snap2, { filter: "2677" });
  assert.equal(byPid.processes.length, 1);
  assert.equal(byPid.processes[0].pid, 2677);
});

test("process delta protects against PID reuse via starttime", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t10000",
    "MEMTOTAL\t8388608",
    "4242\t100\t500\t1000\tshort-lived"
  ].join("\n"));

  const snap2 = Model.parseProcSnapshot([
    "TOTAL\t10100",
    "MEMTOTAL\t8388608",
    "4242\t999\t900\t1000\treused-pid"
  ].join("\n"));

  const res = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    cpuThreads: 4,
    pageSize: 4096
  });
  assert.equal(res.processes[0].name, "reused-pid");
  assert.equal(res.processes[0].cpu, 0);
});

test("a reused PID cannot inherit selection or confirmation, even under the same app name", () => {
  const snapshot = start => Model.parseProcSnapshot("TOTAL\t10000\n4242\t" + start + "\t10\t100\tapp");
  for (const groupByName of [false, true]) {
    const row = start => Model.computeProcessDeltas(null, snapshot(start), {
      sort: "mem", groupByName
    }).processes[0];
    assert.equal(row("100").rowId, "4242:100");
    assert.notEqual(row("100").rowId, row("999").rowId);
  }
});

test("RAM sort returns immediately on baseline snapshot while CPU sort waits for delta", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t50000",
    "MEMTOTAL\t1048576",
    "10\t1\t500\t65536\tbig-mem",
    "11\t2\t900\t16384\tsmall-mem"
  ].join("\n"));

  const cpuFirst = Model.computeProcessDeltas(null, snap1, { sort: "cpu", pageSize: 4096 });
  assert.equal(cpuFirst.ready, false);
  assert.equal(cpuFirst.processes.length, 0);

  const memFirst = Model.computeProcessDeltas(null, snap1, { sort: "mem", pageSize: 4096 });
  assert.equal(memFirst.ready, true);
  assert.equal(memFirst.cpuReady, false);
  assert.equal(memFirst.processes[0].name, "big-mem");
  assert.equal(memFirst.processes[0].cpu, -1);
  assert.equal(memFirst.processes[0].memBytes, 65536 * 4096);
  assert.equal(memFirst.processes[0].memPercent, 25);
});

test("parseCpuStat and parseCpuCores compute aggregate and per-core utilization", () => {
  const raw1 = [
    "cpu  100 0 50 850 0 0 0 0",
    "cpu0 50 0 25 425 0 0 0 0",
    "cpu1 50 0 25 425 0 0 0 0",
    "intr 999"
  ].join("\n");
  const raw2 = [
    "cpu  160 0 90 950 0 0 0 0",
    "cpu0 110 0 65 425 0 0 0 0", // +100 busy / +100 total -> 100%
    "cpu1 50 0 25 525 0 0 0 0",  // +0 busy / +100 total -> 0%
    "intr 1000"
  ].join("\n");

  const s1 = Model.parseCpuStat(raw1, 0, 0);
  const s2 = Model.parseCpuStat(raw2, s1.total, s1.idle);
  assert.equal(s2.percent, 50);

  const c1 = Model.parseCpuCores(raw1, []);
  const c2 = Model.parseCpuCores(raw2, c1.state);
  assert.equal(c2.valid, true);
  assert.deepEqual(Array.from(c2.percents), [100, 0]);
});

test("parsePsi classifies normal, warning, and urgent Linux PSI stalls", () => {
  const calm = Model.parsePsi("some avg10=0.40 avg60=0.10 avg300=0.05 total=100\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n");
  assert.equal(calm.valid, true);
  assert.equal(calm.level, 0);

  const warn = Model.parsePsi("some avg10=8.25 avg60=2.10 avg300=0.50 total=1000\nfull avg10=0.50 avg60=0.10 avg300=0.00 total=50\n");
  assert.equal(warn.level, 1);
  assert.equal(warn.someAvg10, 8.3);

  const urgent = Model.parsePsi("some avg10=24.50 avg60=10.00 avg300=3.00 total=9000\nfull avg10=6.20 avg60=2.00 avg300=0.50 total=3000\n");
  assert.equal(urgent.level, 2);
});

test("parseDiskStats sums only whole physical disks and avoids partition/dm double-counting", () => {
  const raw1 = [
    " 259 0 nvme0n1 100 0 1000 10 100 0 2000 10 0 10 10",
    " 259 1 nvme0n1p1 100 0 1000 10 100 0 2000 10 0 10 10",
    " 253 0 dm-0 100 0 1000 10 100 0 2000 10 0 10 10",
    " 252 0 zram0 100 0 1000 10 100 0 2000 10 0 10 10"
  ].join("\n");
  const raw2 = [
    " 259 0 nvme0n1 200 0 3048 20 200 0 6096 20 0 20 20",
    " 259 1 nvme0n1p1 200 0 3048 20 200 0 6096 20 0 20 20",
    " 253 0 dm-0 200 0 3048 20 200 0 6096 20 0 20 20",
    " 252 0 zram0 200 0 3048 20 200 0 6096 20 0 20 20"
  ].join("\n");

  const d1 = Model.parseDiskStats(raw1, -1, -1, 0, 1000);
  const d2 = Model.parseDiskStats(raw2, d1.readSectors, d1.writeSectors, d1.ts, 2000);
  assert.equal(d2.valid, true);
  assert.equal(d2.hasRate, true);
  // 2048 sectors * 512 B = 1 MiB/s read; 4096 sectors * 512 B = 2 MiB/s write
  assert.equal(d2.readRate, 1024 * 1024);
  assert.equal(d2.writeRate, 2 * 1024 * 1024);
});

test("isSafeUserPid rejects PID 1, negatives, floats, and non-numeric input", () => {
  assert.equal(Model.isSafeUserPid(1), false);
  assert.equal(Model.isSafeUserPid(0), false);
  assert.equal(Model.isSafeUserPid(-5), false);
  assert.equal(Model.isSafeUserPid(12.5), false);
  assert.equal(Model.isSafeUserPid("42; rm -rf /"), false);
  assert.equal(Model.isSafeUserPid(4120), true);
});

test("formatCompactRate and formatTelemetrySnapshot produce clean output", () => {
  assert.equal(Model.formatCompactRate(0), "0B");
  assert.equal(Model.formatCompactRate(420 * 1024), "420K");
  assert.equal(Model.formatCompactRate(4.8 * 1024 * 1024), "4.8M");
  assert.equal(Model.formatCompactRate(42 * 1024 * 1024), "42M");

  const snap = Model.formatTelemetrySnapshot({
    load1: 1.2, load5: 0.9, load15: 0.7, uptimeText: "2d 4h",
    cpuReady: true, cpuUsage: 24, cpuTemp: 54, cpuModel: "Intel Core i7-12700K", cpuThreads: 20, tempUnit: "C",
    hasGpu: true, gpuUsage: 38, gpuTemp: 51, gpuVramUsedBytes: 5e9, gpuVramTotalBytes: 16e9, gpuPowerW: 74, gpuModel: "Radeon RX 7800 XT",
    memTotalBytes: 32 * 1073741824, memUsedBytes: 16 * 1073741824, memoryUsage: 50,
    netIface: "enp4s0", netRxRate: 1048576, netTxRate: 65536,
    processes: [{ name: "brave", pid: 100, count: 14, cpuTotal: 4.2, memBytes: 3 * 1073741824, memPercent: 9.4 }]
  });
  assert.ok(snap.includes("OmaFlux Telemetry Snapshot"));
  assert.ok(snap.includes("CPU: 24% · 54°C"));
  assert.ok(snap.includes("brave (×14): 4.2% CPU"));
});

test("parseMemInfo computes used RAM and swap", () => {
  const m = Model.parseMemInfo([
    "MemTotal:       16000000 kB",
    "MemFree:         2000000 kB",
    "MemAvailable:    4000000 kB",
    "SwapTotal:       4000000 kB",
    "SwapFree:        3000000 kB"
  ].join("\n"));
  assert.equal(m.valid, true);
  assert.equal(m.percent, 75);
  assert.equal(m.swapPercent, 25);
});

test("parseNetDev prefers physical NICs and falls back to virtual NICs when none exist", () => {
  const physRaw = [
    "Inter-|   Receive |  Transmit",
    " face |bytes packets errs drop fifo frame compressed multicast|bytes packets",
    "    lo: 999999 0 0 0 0 0 0 0 999999 0",
    "   wg0: 500000 0 0 0 0 0 0 0 500000 0",
    "enp4s0: 100000 0 0 0 0 0 0 0  20000 0"
  ].join("\n");
  const n1 = Model.parseNetDev(physRaw, -1, -1, 0, 1000);
  assert.equal(n1.iface, "enp4s0");
  assert.equal(n1.rxBytes, 100000);

  const virtOnly = [
    "Inter-|   Receive |  Transmit",
    " face |bytes packets errs drop fifo frame compressed multicast|bytes packets",
    "    lo: 999999 0 0 0 0 0 0 0 999999 0",
    "   wg0: 500000 0 0 0 0 0 0 0 100000 0"
  ].join("\n");
  const v1 = Model.parseNetDev(virtOnly, -1, -1, 0, 1000);
  const v2 = Model.parseNetDev(
    virtOnly.replace("500000", "600000").replace("100000", "150000"),
    v1.rxBytes, v1.txBytes, v1.ts, 2000
  );
  assert.equal(v2.iface, "wg0");
  assert.equal(v2.hasRate, true);
  assert.equal(v2.rxRate, 100000);
  assert.equal(v2.txRate, 50000);
});

test("parseDisks deduplicates btrfs subvolumes and prefers /", () => {
  const dfRaw = [
    "Filesystem     1B-blocks      Used     Avail Use% Mounted on",
    "/dev/nvme0n1p2 500000000000 200000000000 300000000000 40% /home",
    "/dev/nvme0n1p2 500000000000 200000000000 300000000000 40% /",
    "/dev/nvme0n1p1 1073741824 200000000 873741824 19% /boot"
  ].join("\n");
  const disks = Model.parseDisks(dfRaw);
  assert.equal(disks.length, 2);
  assert.equal(disks[0].mount, "/");
  assert.equal(disks[1].mount, "/boot");
});

test("severityLevel, tempSeverityLevel, and vramSeverityLevel decouple thermal vs VRAM thresholds", () => {
  assert.equal(Model.severityLevel(20, 69, 80), 0);
  assert.equal(Model.severityLevel(20, 70, 80), 1);
  assert.equal(Model.severityLevel(20, 80, 80), 2);
  assert.equal(Model.severityLevel(20, 80, 95), 0);

  // Pure thermal severity with hotspot offset
  assert.equal(Model.tempSeverityLevel(39, 85, 15), 0);
  assert.equal(Model.tempSeverityLevel(90, 85, 15), 1);
  assert.equal(Model.tempSeverityLevel(100, 85, 15), 2);

  // VRAM severity: warn >= 90%, urgent >= 97%
  assert.equal(Model.vramSeverityLevel(85), 0);
  assert.equal(Model.vramSeverityLevel(92), 1);
  assert.equal(Model.vramSeverityLevel(98), 2);
});

test("legacy fallbacks: parseMilliC rejects bogus >=150C, parseMemInfo uses Buffers+Cached, GB/s rates", () => {
  assert.equal(Model.parseMilliC("54000"), 54);
  assert.equal(Model.parseMilliC("255000"), -1);
  assert.equal(Model.parseMilliC("150000"), -1);

  const oldKernelMem = Model.parseMemInfo([
    "MemTotal:        4000000 kB",
    "MemFree:          500000 kB",
    "Buffers:          500000 kB",
    "Cached:          1000000 kB"
  ].join("\n"));
  assert.equal(oldKernelMem.valid, true);
  assert.equal(oldKernelMem.percent, 50);

  assert.equal(Model.formatRate(2.5 * 1024 * 1024 * 1024), "2.5 GB/s");
  assert.equal(Model.formatCompactRate(2.5 * 1024 * 1024 * 1024), "2.5G");
  assert.equal(Model.isVirtualIface("waydroid0"), true);
  assert.equal(Model.isVirtualIface("lxdbr0"), true);
  assert.equal(Model.parseProbe("hasPsi\t1\n").hasPsi, true);
  assert.equal(Model.parseProbe("hasPsi\t0\n").hasPsi, false);
});

test("safeTooltip neutralizes HTML/XML markup and control characters", () => {
  const malicious = '<b>Alert</b> & <img src="https://example.invalid/tracker">\x07\n\t';
  const safe = Model.safeTooltip(malicious);
  assert.equal(safe.includes("<"), false);
  assert.equal(safe.includes(">"), false);
  assert.equal(safe.includes("&"), false);
  assert.equal(/[\x00-\x1f\x7f]/.test(safe), false);
});

test("i18n/en.json contains every key referenced in Panel.qml", () => {
  const qml = fs.readFileSync(path.join(ROOT, "Panel.qml"), "utf8");
  const i18n = JSON.parse(fs.readFileSync(path.join(ROOT, "i18n/en.json"), "utf8"));
  const refs = new Set();
  for (const m of qml.matchAll(/strings\.t\(\s*"([^"]+)"\s*\)/g)) {
    refs.add(m[1]);
  }
  for (const m of qml.matchAll(/key:\s*"([^"]+)"/g)) {
    refs.add(m[1]);
  }
  assert.ok(refs.size > 35, "expected to find translation keys");
  for (const key of refs) {
    assert.ok(Object.prototype.hasOwnProperty.call(i18n, key), `missing i18n key: ${key}`);
  }
});

test("UI safety: no raw QML Text elements bypass PlainText in plugin QML", () => {
  for (const file of ["Panel.qml", "Sparkline.qml"]) {
    const src = fs.readFileSync(path.join(ROOT, file), "utf8");
    assert.equal(/\bText\s*\{/.test(src), false, `${file} should use PlainText instead of raw Text`);
  }
  const plain = fs.readFileSync(path.join(ROOT, "PlainText.qml"), "utf8");
  assert.ok(plain.includes("textFormat: Text.PlainText"));
});

test("live smoke test: probe.sh, proc-sample.sh, /proc/stat cores, diskstats, and PSI", () => {
  const probeOut = execFileSync("bash", [path.join(ROOT, "probe.sh")], { encoding: "utf8" });
  const hw = Model.parseProbe(probeOut);
  assert.ok(hw.cpuThreads >= 1, "expected at least 1 CPU thread");
  assert.ok(hw.pageSize >= 4096, "expected valid pageSize");

  const statRaw = fs.readFileSync("/proc/stat", "utf8");
  const cores = Model.parseCpuCores(statRaw, []);
  assert.equal(cores.valid, true);
  assert.equal(cores.percents.length, hw.cpuThreads);

  const diskRaw = fs.readFileSync("/proc/diskstats", "utf8");
  const disk = Model.parseDiskStats(diskRaw, -1, -1, 0, Date.now());
  assert.equal(disk.valid, true);

  if (fs.existsSync("/proc/pressure/cpu")) {
    const psi = Model.parsePsi(fs.readFileSync("/proc/pressure/cpu", "utf8"));
    assert.equal(psi.valid, true);
  }

  const raw1 = execFileSync("bash", [path.join(ROOT, "proc-sample.sh")], { encoding: "utf8" });
  const snap1 = Model.parseProcSnapshot(raw1);
  assert.equal(snap1.valid, true);

  const end = Date.now() + 150;
  while (Date.now() < end) { /* wait */ }

  const raw2 = execFileSync("bash", [path.join(ROOT, "proc-sample.sh")], { encoding: "utf8" });
  const snap2 = Model.parseProcSnapshot(raw2);
  const res = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    groupByName: true,
    cpuThreads: hw.cpuThreads,
    pageSize: hw.pageSize,
    limit: 8
  });
  assert.equal(res.ready, true);
  assert.equal(res.cpuReady, true);
  assert.ok(res.processes.length > 0);
  for (const proc of res.processes) {
    assert.ok(proc.cpuTotal >= 0 && proc.cpuTotal <= 100);
    assert.ok(proc.memPercent >= 0 && proc.memPercent <= 100);
  }
});

console.log(`\nResults: ${passed} passed, ${failed} failed.`);
if (failed > 0) process.exit(1);
