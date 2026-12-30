#!/usr/bin/env bash
set -uo pipefail

# One-time hardware & sysfs sensor discovery for OmaFlux.
# Runs once per session so live overview sampling uses in-process FileView reads.

trim() {
  local s=$1
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# --- CPU model, thread count & OS page size ---
cpu_model=""
cpu_threads=$(nproc 2>/dev/null || true)
if [[ -z "$cpu_threads" || "$cpu_threads" -le 0 ]] 2>/dev/null && [[ -r /proc/cpuinfo ]]; then
  cpu_threads=$(awk '/^processor[ \t]*:/ { c++ } END { print c + 0 }' /proc/cpuinfo 2>/dev/null || echo 1)
fi
[[ -z "$cpu_threads" || "$cpu_threads" -le 0 ]] 2>/dev/null && cpu_threads=1

page_size=$(getconf PAGESIZE 2>/dev/null || getconf PAGE_SIZE 2>/dev/null || echo 4096)
if [[ -r /proc/cpuinfo ]]; then
  while IFS=':' read -r k v; do
    case "$k" in
      "model name"*|"Model"*|"Hardware"*)
        cand=$(trim "$v")
        if [[ -n "$cand" ]]; then
          cpu_model="$cand"
          break
        fi
        ;;
    esac
  done < /proc/cpuinfo
fi
if [[ -z "$cpu_model" && -r /proc/device-tree/model ]]; then
  cpu_model=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null || true)
  cpu_model=$(trim "$cpu_model")
fi
if [[ -z "$cpu_model" ]] && command -v lscpu >/dev/null 2>&1; then
  cpu_model=$(LC_ALL=C lscpu 2>/dev/null | awk -F':' '/^Model name:/ { sub(/^[ \t]+/, "", $2); print $2; exit }' || true)
  cpu_model=$(trim "$cpu_model")
fi
# Shorten verbose marketing noise while keeping model recognizable.
cpu_model="${cpu_model//(R)/}"
cpu_model="${cpu_model//(TM)/}"
cpu_model="${cpu_model//CPU /}"
cpu_model="${cpu_model//11th Gen /}"
cpu_model="${cpu_model//12th Gen /}"
cpu_model="${cpu_model//13th Gen /}"
cpu_model="${cpu_model//14th Gen /}"
cpu_model="${cpu_model//Processor/}"
cpu_model=$(printf '%s' "$cpu_model" | tr -s ' ')
cpu_model=$(trim "$cpu_model")

# --- CPU temperature sensor path ---
cpu_temp_path=""
find_hwmon_temp() {
  local want_driver=$1 want_label=${2:-} path name label_file label base
  for path in /sys/class/hwmon/hwmon*; do
    [[ -r "$path/name" ]] || continue
    read -r name < "$path/name" || continue
    [[ "$name" == "$want_driver" ]] || continue
    if [[ -n "$want_label" ]]; then
      for label_file in "$path"/temp*_label; do
        [[ -r "$label_file" ]] || continue
        read -r label < "$label_file" || continue
        if [[ "$label" == *"$want_label"* ]]; then
          base="${label_file%_label}"
          if [[ -r "${base}_input" ]]; then
            printf '%s' "${base}_input"
            return 0
          fi
        fi
      done
    fi
    if [[ -z "$want_label" ]]; then
      if [[ -r "$path/temp1_input" ]]; then
        printf '%s' "$path/temp1_input"
        return 0
      fi
      local tf
      for tf in "$path"/temp*_input; do
        if [[ -r "$tf" ]]; then
          printf '%s' "$tf"
          return 0
        fi
      done
    fi
  done
  return 1
}

for spec in \
  "coretemp:Package" \
  "k10temp:Tctl" \
  "k10temp:Tdie" \
  "k10temp:Tccd1" \
  "zenpower:Tdie" \
  "zenpower:Tctl" \
  "k10temp:" \
  "coretemp:" \
  "cpu_thermal:" \
  "dell_smm:CPU" \
  "asus-ec-sensors:CPU" \
  "nct6775:CPUTIN" \
  "thinkpad:" \
  "x86_pkg_temp:" \
  "acpitz:"; do
  driver="${spec%%:*}"
  label="${spec#*:}"
  if cpu_temp_path=$(find_hwmon_temp "$driver" "$label"); then
    [[ -n "$cpu_temp_path" ]] && break
  fi
done

if [[ -z "$cpu_temp_path" ]]; then
  for tz in /sys/class/thermal/thermal_zone*; do
    [[ -r "$tz/type" && -r "$tz/temp" ]] || continue
    read -r tz_type < "$tz/type" || continue
    case "$tz_type" in
      x86_pkg_temp|cpu-thermal|cpu_thermal|soc-thermal|soc_thermal|bcm2835_thermal|TCPU|acpitz)
        cpu_temp_path="$tz/temp"
        break
        ;;
    esac
  done
fi

# --- GPU discovery (DRM + hwmon, AMD / Intel / NVIDIA) ---
gpu_vendor="none"
gpu_model=""
gpu_busy_path=""
gpu_vram_used_path=""
gpu_vram_total_path=""
gpu_temp_path=""
gpu_hotspot_path=""
gpu_power_path=""
gpu_fan_path=""
has_nvidia_smi=0
nv_model=""
if command -v nvidia-smi >/dev/null 2>&1; then
  if nv_out=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null); then
    nv_model="${nv_out%%$'\n'*}"
    nv_model=$(trim "$nv_model")
    [[ -n "$nv_model" ]] && has_nvidia_smi=1
  fi
fi

for card_dir in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
  dev="$card_dir/device"
  [[ -d "$dev" ]] || continue
  vendor_hex=""
  [[ -r "$dev/vendor" ]] && read -r vendor_hex < "$dev/vendor" || true

  # Prefer discrete / measurable GPU (has gpu_busy_percent or amdgpu hwmon).
  cand_busy=""
  [[ -r "$dev/gpu_busy_percent" ]] && cand_busy="$dev/gpu_busy_percent"

  cand_temp=""
  cand_hotspot=""
  cand_power=""
  cand_fan=""
  for hw in "$dev"/hwmon/hwmon*; do
    [[ -d "$hw" ]] || continue
    for lf in "$hw"/temp*_label; do
      [[ -r "$lf" ]] || continue
      read -r lbl < "$lf" || continue
      base="${lf%_label}"
      [[ -r "${base}_input" ]] || continue
      case "$lbl" in
        edge) cand_temp="${base}_input" ;;
        junction|hotspot) cand_hotspot="${base}_input" ;;
      esac
    done
    [[ -z "$cand_temp" && -r "$hw/temp1_input" ]] && cand_temp="$hw/temp1_input"
    if [[ -r "$hw/power1_average" ]]; then
      cand_power="$hw/power1_average"
    elif [[ -r "$hw/power1_input" ]]; then
      cand_power="$hw/power1_input"
    fi
    [[ -r "$hw/fan1_input" ]] && cand_fan="$hw/fan1_input"
    break
  done

  if [[ -n "$cand_busy" || -n "$cand_temp" ]]; then
    case "$vendor_hex" in
      0x1002) gpu_vendor="amd" ;;
      0x10de) gpu_vendor="nvidia" ;;
      0x8086) gpu_vendor="intel" ;;
      *) gpu_vendor="gpu" ;;
    esac
    gpu_busy_path="$cand_busy"
    gpu_vram_used_path=""
    gpu_vram_total_path=""
    [[ -r "$dev/mem_info_vram_used" ]] && gpu_vram_used_path="$dev/mem_info_vram_used"
    [[ -r "$dev/mem_info_vram_total" ]] && gpu_vram_total_path="$dev/mem_info_vram_total"
    gpu_temp_path="$cand_temp"
    gpu_hotspot_path="$cand_hotspot"
    gpu_power_path="$cand_power"
    gpu_fan_path="$cand_fan"
    gpu_model=""

    if [[ -r "$dev/product_name" ]]; then
      read -r gpu_model < "$dev/product_name" || true
      gpu_model=$(trim "$gpu_model")
    fi
    if [[ -z "$gpu_model" ]] && command -v lspci >/dev/null 2>&1; then
      pci_slot=$(basename "$(readlink -f "$dev" 2>/dev/null)" 2>/dev/null || true)
      if [[ -n "$pci_slot" ]]; then
        raw_pci=$(lspci -s "$pci_slot" 2>/dev/null || true)
        # Extract bracketed marketing name like [Radeon RX 7700 XT / 7800 XT]
        stripped="${raw_pci%% (rev*}"
        if [[ "$stripped" =~ .*\[([^]]+)\] ]]; then
          gpu_model="${BASH_REMATCH[1]}"
        fi
      fi
    fi
    # Prefer a discrete GPU exposing busy% over an integrated GPU without busy%.
    [[ -n "$gpu_busy_path" ]] && break
  fi
done

# On hybrid Intel/AMD iGPU + NVIDIA dGPU systems, sysfs may only expose an iGPU
# temperature sensor while nvidia-smi provides full utilization, VRAM, and power.
if [[ -z "$gpu_busy_path" && "$has_nvidia_smi" -eq 1 && -n "$nv_model" ]]; then
  gpu_vendor="nvidia"
  gpu_model="$nv_model"
  gpu_busy_path=""
  gpu_vram_used_path=""
  gpu_vram_total_path=""
  gpu_temp_path=""
  gpu_hotspot_path=""
  gpu_power_path=""
  gpu_fan_path=""
fi

has_btop=0
command -v btop >/dev/null 2>&1 && has_btop=1
has_wl_copy=0
command -v wl-copy >/dev/null 2>&1 && has_wl_copy=1
has_psi=0
[[ -r /proc/pressure/cpu || -r /proc/pressure/memory || -r /proc/pressure/io ]] && has_psi=1

printf 'cpuModel\t%s\n' "$cpu_model"
printf 'cpuThreads\t%s\n' "$cpu_threads"
printf 'pageSize\t%s\n' "$page_size"
printf 'cpuTempPath\t%s\n' "$cpu_temp_path"
printf 'gpuVendor\t%s\n' "$gpu_vendor"
printf 'gpuModel\t%s\n' "$gpu_model"
printf 'gpuBusyPath\t%s\n' "$gpu_busy_path"
printf 'gpuVramUsedPath\t%s\n' "$gpu_vram_used_path"
printf 'gpuVramTotalPath\t%s\n' "$gpu_vram_total_path"
printf 'gpuTempPath\t%s\n' "$gpu_temp_path"
printf 'gpuHotspotPath\t%s\n' "$gpu_hotspot_path"
printf 'gpuPowerPath\t%s\n' "$gpu_power_path"
printf 'gpuFanPath\t%s\n' "$gpu_fan_path"
printf 'hasNvidiaSmi\t%s\n' "$has_nvidia_smi"
printf 'hasBtop\t%s\n' "$has_btop"
printf 'hasWlCopy\t%s\n' "$has_wl_copy"
printf 'hasPsi\t%s\n' "$has_psi"
