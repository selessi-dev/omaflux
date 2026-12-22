# System Pulse

**Live system telemetry right in your Omarchy bar — fast, quiet, and theme-native.**

System Pulse is a native Omarchy 4.6+ bar widget and keyboard-driven telemetry panel for live CPU, GPU, memory, network, storage, and top process monitoring. It adapts automatically to your active Omarchy theme, font, motion preferences, and language, with zero idle wakeups when closed in icon-only mode.

![System Pulse Preview](preview.png)

## Screenshots

| Overview (Sparklines & Hardware Telemetry) | Top Processes (Live Interval CPU Deltas) |
| :---: | :---: |
| ![Overview Tab](docs/overview.png) | ![Processes Tab](docs/processes.png) |

| Storage & Hardware Summary | Status Bar Readout Modes & Thermal Alerts |
| :---: | :---: |
| ![Storage & Hardware Tab](docs/storage.png) | ![Bar Readout Modes](docs/bar-modes.png) |

## Highlights

- **Low-Overhead Telemetry:** One-time hardware and sensor discovery (`probe.sh`), followed by in-process `FileView` reads of `/proc` and `/sys/class/hwmon`. When closed in icon-only mode, zero timers run and zero processes spawn.
- **GPU-Accelerated Vector Sparklines:** Smooth `QtQuick.Shapes` (`CurveRenderer`) sparklines with hover scrubbing across CPU, GPU, RAM, and dual-series network RX/TX throughput.
- **Accurate Live Process Sampling:** Computes true interval CPU deltas from `/proc/stat` and `/proc/<pid>/stat` (keyed by `pid:starttime` to guard against PID reuse), avoiding `ps`'s stale lifetime-average `%CPU`. Toggle anytime between **Total** (0–100% of total CPU, aligned with Overview) and **Core** (per-core `top`/`htop` scale).
- **Multi-Vendor GPU Telemetry:** Automatic sysfs/hwmon detection for AMD and Intel GPUs (utilization, VRAM progress bar, edge & hotspot temperatures, power draw, fan RPM), with automatic `nvidia-smi` fallback for NVIDIA and hybrid-GPU laptops.
- **Live Bar Readouts & Thermal Alerts:** Right-click the bar icon to cycle between `icon`, `cpu`, `cpu-mem`, and `cpu-gpu` bar readouts, with configurable thermal alert highlighting.
- **Native Omarchy Experience:** Full keyboard navigation (`1`/`2`/`3`, `←`/`→`, `Space`, `R`, `C`, `M`, `P`, `B`, `Esc`, `Tab`), one-click `btop` launch, RTL layout support, markup-safe tooltips, and `i18n` translations.

## Installation

Install and enable directly from GitHub via the Omarchy plugin CLI:

```sh
omarchy plugin add https://github.com/selessi-dev/system-pulse --enable
```

Click the pulse icon in your bar to open the panel, or right-click it to cycle live bar readouts.

## Update & Removal

```sh
# Update to the latest version
omarchy plugin update selessi.system-pulse

# Remove the plugin
omarchy plugin remove selessi.system-pulse
```

## Dependencies & Permissions

- **Runtime:** Omarchy 4.6+ (`omarchy` CLI + Quickshell) and standard Linux utilities (`bash`, `awk`, `df`, `getconf`, `nproc`).
- **Optional:**
  - `lspci` (`pciutils`) for friendly GPU marketing names when sysfs `product_name` is absent.
  - `nvidia-smi` for NVIDIA GPUs without DRM `gpu_busy_percent` sysfs nodes.
  - `btop` for one-click / hotkey (`B` or middle-click) launch of the full terminal monitor.
- **Permissions & network:** Runs entirely as your regular user with read-only access to `/proc` and `/sys`. Makes zero network requests and writes no files outside your Omarchy inline widget settings.

## Controls & Shortcuts

| Where | Action | Result |
| --- | --- | --- |
| **Bar widget** | Left-click | Open / close System Pulse |
| **Bar widget** | Right-click | Cycle bar readout (`icon` → `cpu` → `cpu-mem` → `cpu-gpu`) |
| **Bar widget** | Middle-click | Launch `btop` (when installed) |
| **Overview** | Click CPU / RAM card | Jump to Processes sorted by CPU or RAM |
| **Overview** | Click Disk card | Jump to Storage & Hardware tab |
| **Overview** | Hover any sparkline | Scrub historical sample values |
| **Panel** | `1` / `2` / `3` or `←` / `→` (`h` / `l`) | Switch tabs (Overview, Processes, Storage) |
| **Panel** | `Space` | Pause / resume live sampling |
| **Panel** | `R` | Force immediate refresh |
| **Panel** | `B` | Launch `btop` (when installed) |
| **Processes** | `C` / `M` | Sort by live CPU or RAM |
| **Processes** | `P` | Toggle process CPU scale (`Total` ↔ `Core`) |
| **Panel** | `Esc` / `Tab` | Close panel / switch adjacent bar panel |

## Settings

Configure System Pulse from the Omarchy bar settings UI or inline in `~/.config/omarchy/shell.json`:

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `barDisplay` | `icon` \| `cpu` \| `cpu-mem` \| `cpu-gpu` | `icon` | Status bar readout mode |
| `refreshIntervalSec` | integer (`1`–`10`) | `2` | Sampling interval in seconds while open |
| `processCpuMode` | `total` \| `per-core` | `total` | Process CPU % relative to total CPU or per logical core |
| `tempUnit` | `C` \| `F` | `C` | Temperature display unit |
| `alertTempC` | integer (`60`–`105`) | `85` | Temperature threshold (°C) for urgent highlighting |

## IPC

Control System Pulse from Hyprland keybindings or scripts via `omarchy-shell`:

```sh
omarchy-shell selessi.system-pulse toggle
omarchy-shell selessi.system-pulse open
omarchy-shell selessi.system-pulse close
omarchy-shell selessi.system-pulse cycleBarDisplay
omarchy-shell selessi.system-pulse toggleProcessCpuMode
```

## Architecture

- `manifest.json`: Omarchy plugin manifest (`selessi.system-pulse`) and inline settings schema.
- `Panel.qml`: Bar button (`BarIconButton`), lazy `KeyboardPanel`, `FileView` telemetry readers, and Overview / Processes / Storage tabs.
- `Sparkline.qml`: GPU-accelerated `QtQuick.Shapes` (`CurveRenderer`) sparkline with hover scrubbing.
- `PlainText.qml`: `Text.PlainText` wrapper preventing rich-text interpretation of untrusted system strings.
- `Model.js`: Pure telemetry parsers, live `/proc` process delta calculation, unit formatters, and markup-safe tooltip sanitization.
- `probe.sh`: One-time CPU, thermal hwmon, page size, and AMD/Intel/NVIDIA GPU sensor discovery.
- `proc-sample.sh`: Single-invocation `awk` snapshot of `/proc/stat`, `/proc/meminfo`, and `/proc/<pid>/stat` (~8ms).
- `i18n/en.json`: Localizable strings catalog loaded via `Commons.Translations`.
- `tests/test_model.js`: Automated unit, UI-safety, i18n, and live telemetry smoke test suite.

## Local Development & Testing

```sh
git clone https://github.com/selessi-dev/system-pulse.git
cd system-pulse

# Run unit, UI-safety, and live telemetry smoke tests
node tests/test_model.js

# Validate plugin manifest and layout
omarchy plugin validate .

# Preview the bar widget with Omarchy's current theme
omarchy agent look plugin .
```

## License

[MIT](LICENSE)
