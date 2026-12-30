# OmaFlux

**Live system telemetry & process control right in your Omarchy bar — fast, calm, and theme-native.**

OmaFlux is a native Omarchy 4.6+ bar widget and keyboard-driven telemetry panel for live CPU (with an expandable per-core heatstrip), GPU, memory, network, disk I/O, Linux PSI pressure stalls, and interactive process management. It adapts automatically to your active Omarchy theme, font, motion preferences, and language — with zero idle wakeups when closed in icon-only mode.

![OmaFlux Preview](preview.png)

## Screenshots

| Overview (Sparklines & Per-Core Heatstrip) | Processes (App Grouping, Filter & Inline Control) |
| :---: | :---: |
| ![Overview Tab](docs/overview.png) | ![Processes Tab](docs/processes.png) |

| Storage, Live Disk I/O & Hardware | Bar Readout Modes & Thermal Alerts |
| :---: | :---: |
| ![Storage & Disk I/O Tab](docs/storage.png) | ![Bar Readout Modes](docs/bar-modes.png) |

## Standout Features

- **Expandable Per-Core CPU Heatstrip:** Click the thread badge (`20T`) or press `E` to unfurl live per-core utilization bars directly inside the CPU card — parsed from the exact same `/proc/stat` read with zero extra I/O. Collapsed by default so the panel stays calm at rest.
- **Interactive Process Control Without Clutter:**
  - **True Live Interval CPU Deltas:** Computes real-time CPU usage from `/proc/stat` and `/proc/<pid>/stat` (keyed by `pid:starttime` to guard against PID reuse), avoiding `ps`'s stale lifetime-average `%CPU`. Toggle anytime between **Tot** (0–100% of total CPU, aligned with Overview) and **Core** (`top`/`htop` per-core scale).
  - **App Grouping (`G`):** Automatically rolls up multi-process apps (`brave ×14`, `node ×5`, `pipewire ×2`) into one clean row with combined CPU and RAM — click **Inspect PIDs** on any group to drill straight into its filtered individual PIDs.
  - **Live `/` Filter & Safe 2-Step Actions:** Press `/` to filter live processes by name or PID. Click any single-PID row to reveal inline **Copy PID**, **TERM**, and **KILL** actions protected by a 2-step confirmation (user-owned processes only).
- **Live Disk I/O & Linux PSI Pressure Alerts:** Reads `/proc/diskstats` (physical whole disks only — no partition or device-mapper double-counting) for live dual-series Read/Write sparklines on the Storage tab, and reads `/proc/pressure/{cpu,memory,io}` in-process to surface subtle **STALL** alerts only when the kernel actually experiences contention.
- **One-Click Telemetry Snapshot (`Y`):** Press `Y` or click the header copy button to copy a clean plaintext hardware + telemetry + top-processes summary straight to your Wayland clipboard (`wl-copy`) for bug reports or AI troubleshooting.
- **Multi-Vendor GPU Telemetry:** Automatic sysfs/hwmon detection for AMD and Intel GPUs (utilization, VRAM progress bar, edge & hotspot temperature, power draw, fan RPM), with automatic `nvidia-smi` support for NVIDIA and hybrid-GPU laptops.
- **6 Live Bar Readout Modes:** Right-click the bar icon to cycle between `icon`, `cpu`, `cpu-mem`, `cpu-gpu`, `cpu-temp`, and compact `net` (`↓4.8M ↑420K`), with configurable thermal alert highlighting.

## Installation

Install and enable directly from GitHub via the Omarchy plugin CLI:

```sh
omarchy plugin add https://github.com/selessi-dev/omaflux --enable
```

Click the OmaFlux icon in your bar to open the panel, or right-click it to cycle live bar readouts.

## Update & Removal

```sh
# Update to the latest version
omarchy plugin update selessi.omaflux

# Remove the plugin
omarchy plugin remove selessi.omaflux
```

## Dependencies & Permissions

- **Runtime:** Omarchy 4.6+ (`omarchy` CLI + Quickshell) and standard Linux utilities (`bash`, `awk`, `df`, `getconf`, `nproc`).
- **TERM and KILL:** Python 3.9+ at `/usr/bin/python3` with Linux 5.3+ `pidfd` support.
- **Optional:**
  - `wl-copy` (`wl-clipboard`) for one-click telemetry snapshot and PID copy actions.
  - `lspci` (`pciutils`) for friendly GPU marketing names when sysfs `product_name` is absent.
  - `nvidia-smi` for NVIDIA GPUs without DRM `gpu_busy_percent` sysfs nodes.
  - `btop` for one-click / hotkey (`B` or middle-click) launch of the full terminal monitor.
- **Permissions & network:** Runs entirely as your regular user with read-only access to `/proc` and `/sys`. Makes zero network requests and writes no files outside your Omarchy inline widget settings. Process `TERM`/`KILL` actions run strictly as your user after an explicit two-step confirmation.

## Controls & Shortcuts

| Where | Action | Result |
| --- | --- | --- |
| **Bar widget** | Left-click | Open / close OmaFlux |
| **Bar widget** | Right-click | Cycle bar readout (`icon` → `cpu` → `cpu-mem` → `cpu-gpu` → `cpu-temp` → `net`) |
| **Bar widget** | Middle-click | Launch `btop` (when installed) |
| **Overview** | Click `20T` badge / `E` | Expand / collapse per-core CPU heatstrip |
| **Overview** | Click CPU / RAM card | Jump to Processes sorted by CPU or RAM |
| **Overview** | Click Disk card | Jump to Storage & Disk I/O tab |
| **Overview / Storage** | Hover any sparkline | Scrub historical sample values |
| **Panel** | `1` / `2` / `3` or `←` / `→` (`h` / `l`) | Switch tabs (Overview, Processes, Storage) |
| **Panel** | `Space` | Pause / resume live sampling |
| **Panel** | `Y` | Copy system telemetry snapshot to clipboard |
| **Panel** | `R` | Force immediate refresh |
| **Panel** | `B` | Launch `btop` (when installed) |
| **Processes** | `/` | Open live process filter (name or PID; `Esc` clears) |
| **Processes** | `G` | Toggle app grouping (`Grp` ↔ `PID`) |
| **Processes** | `P` | Toggle process CPU scale (`Tot` ↔ `Core`) |
| **Processes** | `C` / `M` | Sort by live CPU or RAM |
| **Processes** | Click any row | Expand inline actions (`Inspect PIDs`, `Copy PID`, 2-step `TERM` / `KILL`) |
| **Panel** | `Esc` / `Tab` | Clear filter / close panel / switch adjacent bar panel |

## Settings

Configure OmaFlux from the Omarchy bar settings UI or inline in `~/.config/omarchy/shell.json`:

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `barDisplay` | `icon` \| `cpu` \| `cpu-mem` \| `cpu-gpu` \| `cpu-temp` \| `net` | `icon` | Status bar readout mode |
| `refreshIntervalSec` | integer (`1`–`10`) | `2` | Sampling interval in seconds while open |
| `showPerCore` | boolean | `false` | Expand per-core CPU heatstrip by default |
| `processGroupByName` | boolean | `true` | Group multi-process apps by name |
| `processCpuMode` | `total` \| `per-core` | `total` | Process CPU % relative to total CPU or per logical core |
| `tempUnit` | `C` \| `F` | `C` | Temperature display unit |
| `alertTempC` | integer (`60`–`105`) | `85` | Temperature threshold (°C) for urgent highlighting |

## IPC

Control OmaFlux from Hyprland keybindings or scripts via `omarchy-shell`:

```sh
omarchy-shell selessi.omaflux toggle
omarchy-shell selessi.omaflux open
omarchy-shell selessi.omaflux close
omarchy-shell selessi.omaflux cycleBarDisplay
omarchy-shell selessi.omaflux togglePerCore
omarchy-shell selessi.omaflux toggleProcessGrouping
omarchy-shell selessi.omaflux toggleProcessCpuMode
omarchy-shell selessi.omaflux copySnapshot
```

## Architecture

- `manifest.json`: Omarchy plugin manifest (`selessi.omaflux`) and inline settings schema.
- `Panel.qml`: Bar button (`BarIconButton`), lazy `KeyboardPanel`, `FileView` kernel telemetry readers (`/proc/stat`, `/proc/meminfo`, `/proc/loadavg`, `/proc/uptime`, `/proc/net/dev`, `/proc/diskstats`, `/proc/pressure/*`, `/sys/class/hwmon`), and Overview / Processes / Storage tabs.
- `Sparkline.qml`: Anti-aliased `QtQuick.Shapes` (`CurveRenderer` with automatic fallback on legacy/software backends) vector sparkline with hover scrubbing.
- `PlainText.qml`: `Text.PlainText` wrapper preventing rich-text interpretation of untrusted system strings.
- `Model.js`: Pure telemetry parsers, per-core & live process delta engines, PSI stall classification, whole-disk I/O rate calculation, snapshot formatting, and markup-safe tooltip sanitization.
- `probe.sh`: One-time CPU, thermal hwmon, page size, clipboard, and AMD/Intel/NVIDIA GPU sensor discovery.
- `proc-sample.sh`: Single-invocation race-safe `awk` snapshot of `/proc/stat`, `/proc/meminfo`, and `/proc/<pid>/stat` (~8ms).
- `signal-process.py` checks the sampled start time and process owner after opening a pidfd. It sends TERM or KILL only through that descriptor.
- `i18n/en.json`: Localizable strings catalog loaded via `Commons.Translations`.
- `tests/test_model.js`: Automated unit, UI-safety, i18n, and live kernel telemetry smoke test suite.

## Local Development & Testing

```sh
git clone https://github.com/selessi-dev/omaflux.git
cd omaflux

# Run unit, UI-safety, and live telemetry smoke tests
node tests/test_model.js
/usr/bin/python3 tests/test_signal.py

# Validate plugin manifest and layout
omarchy plugin validate .

# Preview the bar widget with Omarchy's current theme
omarchy agent look plugin .
```

## License

[MIT](LICENSE)
