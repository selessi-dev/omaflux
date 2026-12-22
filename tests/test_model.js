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

console.log("Running System Pulse test suite...\n");

test("live process CPU uses interval delta, not lifetime average", () => {
  // Process 100 ran heavily in the past (500000 ticks) but is now completely idle (+0 ticks).
  // Process 200 has only 1000 historical ticks, but burned 200 ticks out of 1000 total system ticks (20% total CPU).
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

test("process delta protects against PID reuse via starttime", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t10000",
    "MEMTOTAL\t8388608",
    "4242\t100\t500\t1000\tshort-lived"
  ].join("\n"));

  // Same PID 4242, different starttime (999) and higher ticks — must NOT compute bogus delta against old PID.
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

test("RAM sort returns immediately on baseline snapshot while CPU sort waits for delta", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t50000",
    "MEMTOTAL\t1048576", // 1 GiB
    "10\t1\t500\t65536\tbig-mem",  // 256 MiB (25%)
    "11\t2\t900\t16384\tsmall-mem" // 64 MiB (6.25%)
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

test("process snapshot handles non-4K pageSize, spaces, and parentheses in comm", () => {
  const snap1 = Model.parseProcSnapshot([
    "TOTAL\t1000",
    "MEMTOTAL\t4194304",
    "55\t77\t10\t1024\tWeb Content (1)"
  ].join("\n"));
  const snap2 = Model.parseProcSnapshot([
    "TOTAL\t1100",
    "MEMTOTAL\t4194304",
    "55\t77\t25\t1024\tWeb Content (1)"
  ].join("\n"));

  const res = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    cpuThreads: 4,
    pageSize: 16384
  });
  assert.equal(res.processes[0].name, "Web Content (1)");
  assert.equal(res.processes[0].cpu, 15);
  assert.equal(res.processes[0].memBytes, 1024 * 16384);
});

test("parseCpuStat computes accurate delta percentage", () => {
  const s1 = Model.parseCpuStat("cpu  100 0 50 850 0 0 0 0\n", 0, 0);
  assert.equal(s1.valid, true);
  assert.equal(s1.percent, -1);
  const s2 = Model.parseCpuStat("cpu  140 0 60 900 0 0 0 0\n", s1.total, s1.idle);
  assert.equal(s2.valid, true);
  // dTotal = 100, dIdle = 50 -> 50%
  assert.equal(s2.percent, 50);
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

test("severityLevel honors configurable alertTempC", () => {
  assert.equal(Model.severityLevel(20, 69, 80), 0);
  assert.equal(Model.severityLevel(20, 70, 80), 1);
  assert.equal(Model.severityLevel(20, 80, 80), 2);
  assert.equal(Model.severityLevel(20, 80, 95), 0);
});

test("safeTooltip neutralizes HTML/XML markup and control characters", () => {
  const malicious = '<b>Alert</b> & <img src="https://example.invalid/tracker">\x07\n\t';
  const safe = Model.safeTooltip(malicious);
  assert.equal(safe.includes("<"), false);
  assert.equal(safe.includes(">"), false);
  assert.equal(safe.includes("&"), false);
  assert.equal(/[\x00-\x1f\x7f]/.test(safe), false);
});

test("parseProbe parses pageSize and defaults safely on invalid input", () => {
  const p = Model.parseProbe("cpuThreads\t20\npageSize\t16384\nhasBtop\t1\n");
  assert.equal(p.cpuThreads, 20);
  assert.equal(p.pageSize, 16384);
  assert.equal(p.hasBtop, true);

  const bad = Model.parseProbe("pageSize\t0\n");
  assert.equal(bad.pageSize, 4096);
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
  assert.ok(refs.size > 20, "expected to find translation keys");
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

test("live smoke test: probe.sh and proc-sample.sh produce valid telemetry", () => {
  const probeOut = execFileSync("bash", [path.join(ROOT, "probe.sh")], { encoding: "utf8" });
  const hw = Model.parseProbe(probeOut);
  assert.ok(hw.cpuThreads >= 1, "expected at least 1 CPU thread");
  assert.ok(hw.pageSize >= 4096, "expected valid pageSize");

  const raw1 = execFileSync("bash", [path.join(ROOT, "proc-sample.sh")], { encoding: "utf8" });
  const snap1 = Model.parseProcSnapshot(raw1);
  assert.equal(snap1.valid, true, "expected valid first proc snapshot");
  assert.ok(snap1.memTotalKb > 0, "expected MemTotal > 0");

  // Brief busy/wait gap (~150ms) to guarantee measurable /proc/stat jiffies delta
  const end = Date.now() + 150;
  while (Date.now() < end) { /* wait */ }

  const raw2 = execFileSync("bash", [path.join(ROOT, "proc-sample.sh")], { encoding: "utf8" });
  const snap2 = Model.parseProcSnapshot(raw2);
  const res = Model.computeProcessDeltas(snap1, snap2, {
    sort: "cpu",
    mode: "total",
    cpuThreads: hw.cpuThreads,
    pageSize: hw.pageSize,
    limit: 8
  });
  assert.equal(res.ready, true);
  assert.equal(res.cpuReady, true);
  assert.ok(res.processes.length > 0);
  for (const proc of res.processes) {
    assert.ok(proc.cpuTotal >= 0 && proc.cpuTotal <= 100, `cpuTotal out of range: ${proc.cpuTotal}`);
    assert.ok(proc.memPercent >= 0 && proc.memPercent <= 100, `memPercent out of range: ${proc.memPercent}`);
  }
});

console.log(`\nResults: ${passed} passed, ${failed} failed.`);
if (failed > 0) process.exit(1);
