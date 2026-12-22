#!/usr/bin/env bash
set -uo pipefail

# Fast, race-safe live /proc process snapshot for System Pulse.
# Reads /proc/stat total CPU jiffies, /proc/meminfo MemTotal, and every
# /proc/<pid>/stat in a single awk invocation (~6-10ms) so QML computes exact
# live interval CPU deltas instead of ps's misleading lifetime-average %CPU.

shopt -s nullglob

exec awk -v self="$$" '
BEGIN {
  if ((getline line < "/proc/stat") > 0) {
    split(line, s, /[[:space:]]+/)
    printf "TOTAL\t%.0f\n", s[2] + s[3] + s[4] + s[5] + s[6] + s[7] + s[8] + s[9]
  }
  close("/proc/stat")

  while ((getline line < "/proc/meminfo") > 0) {
    if (line ~ /^MemTotal:/) {
      split(line, m, /[[:space:]]+/)
      printf "MEMTOTAL\t%s\n", m[2]
      break
    }
  }
  close("/proc/meminfo")

  for (i = 1; i < ARGC; i++) {
    f = ARGV[i]
    if ((getline line < f) > 0) {
      l = index(line, "(")
      if (l > 0) {
        r = 0
        rest = line
        pos = 0
        while ((idx = index(rest, ")")) > 0) {
          pos += idx
          r = pos
          rest = substr(rest, idx + 1)
        }
        if (r > l) {
          pid = substr(line, 1, l - 2)
          if (pid != self) {
            comm = substr(line, l + 1, r - l - 1)
            gsub(/[\t\r\n]/, " ", comm)
            n = split(substr(line, r + 2), a, " ")
            if (n >= 22) {
              ticks = a[12] + a[13]
              start = a[20]
              rss = a[22]
              if (ticks > 0 || rss > 0) {
                printf "%s\t%s\t%.0f\t%s\t%s\n", pid, start, ticks, rss, comm
              }
            }
          }
        }
      }
    }
    close(f)
  }
  exit 0
}
' /proc/[0-9]*/stat
