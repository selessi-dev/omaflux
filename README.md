# System Pulse

A lightweight, native Omarchy bar widget and keyboard-driven telemetry panel for live CPU, GPU, memory, network, storage, and top process monitoring.

![System Pulse Preview](preview.png)

## Highlights

- **Low-Overhead Telemetry:** One-time hardware and sensor discovery (`probe.sh`), followed by in-process `FileView` reads of `/proc` and `/sys/class/hwmon` with zero idle wakeups when closed in icon-only mode.
- **GPU-Accelerated Vector Sparklines:** Smooth `QtQuick.Shapes` (`CurveRenderer`) sparklines with hover scrubbing across CPU, GPU, RAM, and dual-series network RX/TX history.
- **Accurate Live Process Sampling:** Computes true interval CPU deltas from `/proc/stat` and `/proc/<pid>/stat` (keyed by `pid:starttime` to guard against PID reuse), avoiding `ps`'s stale lifetime-average `%CPU`. Toggle between **Total** (0–100% of total CPU, aligned with Overview) and **Core** (per-core `top`/`htop` scale) anytime.
- **Multi-Vendor GPU Support:** Automatic sysfs/hwmon detection for AMD and Intel GPUs (utilization, VRAM bar, edge & hotspot temperature, power draw, fan RPM), with automatic `nvidia-smi` support for NVIDIA and hybrid-GPU laptops.
- **Live Bar Readouts & Thermal Alerts:** Right-click the bar icon to cycle between icon-only, CPU, CPU + RAM, and CPU + GPU bar readouts, with configurable thermal alert highlighting.
- **Native Omarchy Integration:** Adapts live to Omarchy themes, typography, animations/reduced motion, RTL layouts, and translations (`i18n/en.json`), with full keyboard navigation and `btop` quick-launch.

## Installation

Install and enable directly from GitHub via the Omarchy plugin CLI:

```sh
omarchy plugin add https://github.com/selessi-dev/system-pulse --enable
```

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
