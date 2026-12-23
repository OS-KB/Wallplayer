#!/bin/bash
# Sample an existing macOS process and its descendants. No launch, sudo or files.
set -euo pipefail
export LC_ALL=C

usage() {
  printf 'Usage: %s PID [seconds=30] [label=sample]\n' "$0"
  printf 'Example: %s "$(pgrep -x Wallplayer | head -1)" 30 "video 4K"\n' "$0"
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
pid=${1:-}
seconds=${2:-30}
label=${3:-sample}
if (( $# > 3 )) || [[ ! $pid =~ ^[1-9][0-9]*$ || ! $seconds =~ ^[1-9][0-9]*$ ]]; then
  usage >&2
  exit 2
fi

# Read only numeric columns. Rediscover children each time, excluding this probe.
snapshot() {
  /bin/ps -Ao pid=,ppid=,%cpu=,rss= | /usr/bin/awk -v root="$pid" -v probe="$$" '
    function visit(p, child) {
      if (p == probe || seen[p]++) return
      ids = ids " " p
      cpuTotal += cpu[p]
      rssTotal += rss[p]
      for (child = first[p]; child; child = sibling[child]) visit(child)
    }
    {
      cpu[$1] = $3; rss[$1] = $4
      sibling[$1] = first[$2]; first[$2] = $1
    }
    END {
      if (!(root in rss)) exit 1
      visit(root)
      print cpu[root], rss[root], cpuTotal, rssTotal, ids
    }'
}

# Accept a tree footprint only if every sampled process returned a numeric value.
physical() {
  local args=() id
  for id in "$@"; do args+=(-p "$id"); done
  /usr/bin/footprint --noCategories -f bytes "${args[@]}" 2>/dev/null |
    /usr/bin/awk -v root="$pid" -v expected="$#" '
      /Footprint:/ { isRoot = index($0, "[" root "]:") > 0 }
      $1 == "phys_footprint:" && $2 ~ /^[0-9]+$/ && $3 == "B" {
        if (isRoot) app = $2
        tree += $2; count++
      }
      END {
        if (app == "" || count != expected) exit 1
        printf "%.0f %.0f\n", app, tree
      }'
}

printf 'Wallplayer · %s · PID %s · %s samples at ~1 s intervals\n' "$label" "$pid" "$seconds"
{
  for ((i = 0; i < seconds; i++)); do
    /bin/sleep 1
    if ! row=$(snapshot); then
      printf 'PID %s exited or ps is unavailable. Stopped after %d samples.\n' "$pid" "$i" >&2
      exit 1
    fi
    read -r appCPU appRSS treeCPU treeRSS ids <<< "$row"
    read -ra targets <<< "$ids"
    sizes=$(physical "${targets[@]}") || sizes='- -'
    printf '%s %s %s %s %s %d\n' "$appCPU" "$treeCPU" "$appRSS" "$treeRSS" "$sizes" "${#targets[@]}"
  done
} | /usr/bin/awk '
  {
    if ($7 > processes) processes = $7
    for (i = 1; i <= 6; i++) {
      if ($i == "-") continue
      v = $i / (i <= 2 ? 1 : (i <= 4 ? 1024 : 1048576))
      sum[i] += v; n[i]++
      if (v > peak[i]) peak[i] = v
    }
  }
  END {
    if (!NR) exit 1
    printf "Samples %d · max processes %d · footprint samples %d\n", NR, processes, n[5]
    printf "%-21s %10s %10s %10s %10s\n", "Metric", "App avg", "App peak", "Tree avg", "Tree peak"
    split("CPU(%) RSS(MiB) phys_footprint(MiB)", names)
    for (i = 1; i <= 6; i += 2) {
      printf "%-21s", names[(i+1)/2]
      for (j = i; j <= i+1; j++) {
        if (n[j]) printf " %10.2f %10.2f", sum[j] / n[j], peak[j]
        else printf " %10s %10s", "n/a", "n/a"
      }
      print ""
    }
  }'
printf '%s\n' \
  'Tree includes the app. Separately launched services such as WebKit XPC may be absent.' \
  'RSS can double-count shared pages. Footprint sums per PID only when accessible.' \
  'ps CPU is smoothed (100% per core). Peaks are sampled, not lifetime maxima.'
