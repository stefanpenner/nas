#!/usr/bin/env bash
set -euo pipefail

# DSM 7.3: whitelist installed NVMe drives for SSD cache by patching disk-compat DBs.
# Requires: nvme, jq. Run as root.

export PATH=/usr/sbin:/usr/bin:/sbin:/bin

# Note: disk_compatbility_info appears to be a typo in DSM's schema (missing 'i' in compatibility)
# but we must use it as-is to match the actual database structure.

check_requirements() {
  [[ $(id -u) -eq 0 ]] || { echo "Error: Run as root: sudo $0" >&2; exit 1; }
  command -v nvme >/dev/null || { echo "Error: Missing nvme command" >&2; exit 1; }
  command -v jq   >/dev/null || { echo "Error: Missing jq command" >&2; exit 1; }
}

size_gb_sysfs() {
  local base blocks
  base="$(basename "$1")"
  [[ -r "/sys/block/$base/size" ]] || return 1
  blocks="$(cat "/sys/block/$base/size")"     # 512-byte sectors
  echo $(( blocks * 512 / 1024 / 1024 / 1024 ))
}

get_mn_fr() {
  local dev="$1"
  local id mn fr
  
  id="$(nvme id-ctrl "$dev" 2>/dev/null || true)"
  [[ -z "$id" ]] && return 1

  mn="$(echo "$id" | sed -n 's/^[[:space:]]*mn[[:space:]]*:[[:space:]]*//p' | head -n1 | xargs || true)"
  fr="$(echo "$id" | sed -n 's/^[[:space:]]*fr[[:space:]]*:[[:space:]]*//p' | head -n1 | xargs || true)"
  
  if [[ -z "$mn" || -z "$fr" ]]; then
    return 1
  fi
  
  echo "$mn|$fr"
}

already_patched() {
  local db="$1" mn="$2" fr="$3"
  jq -e --arg mn "$mn" --arg fr "$fr" '.disk_compatbility_info[$mn][$fr] != null' "$db" >/dev/null 2>&1
}

patch_db() {
  local db="$1" mn="$2" fr="$3" size="$4"

  [[ -f "$db" ]] || return 0

  # Skip if already present to reduce churn (useful for scheduled runs).
  if already_patched "$db" "$mn" "$fr"; then
    return 0
  fi

  [[ -f "${db}.bak" ]] || cp -p "$db" "${db}.bak"

  if ! jq --arg mn "$mn" --arg fr "$fr" --argjson s "$size" '
    .disk_compatbility_info |= (. // {}) |
    .disk_compatbility_info[$mn] |= (. // {}) |
    .disk_compatbility_info[$mn][$fr] = {
      "compatibility_interval": [{
        "compatibility":"support",
        "not_yet_rolling_status":"support",
        "fw_dsm_update_status_notify":false,
        "barebone_installable":true,
        "barebone_installable_v2":"auto",
        "smart_test_ignore":false,
        "smart_attr_ignore":false
      }]
    } |
    .disk_compatbility_info["default"] |= (. // {}) |
    .disk_compatbility_info["default"]["default"] = {
      "size_gb": $s,
      "compatibility_interval": [{
        "compatibility":"support",
        "not_yet_rolling_status":"support",
        "fw_dsm_update_status_notify":false,
        "barebone_installable":true,
        "barebone_installable_v2":"auto",
        "smart_test_ignore":false,
        "smart_test_ignore_v2":"auto",
        "smart_attr_ignore":false
      }]
    }
  ' "$db" > "${db}.tmp"; then
    echo "Warning: Failed to patch $db" >&2
    rm -f "${db}.tmp"
    return 1
  fi
  
  mv "${db}.tmp" "$db" && chmod 644 "$db"
}

main() {
  local dbdir="/var/lib/disk-compatibility"
  local model dbs dbnews devs dev mn_fr_pair mn fr size

  check_requirements

  model="$(tr '[:upper:]' '[:lower:]' < /proc/sys/kernel/syno_hw_version)"
  [[ -n "$model" ]] || { echo "Error: Could not determine model from syno_hw_version" >&2; exit 1; }

  mapfile -t dbs < <(ls -1 "$dbdir/${model}"_host*.db 2>/dev/null | grep -v '\.new$' || true)
  mapfile -t dbnews < <(ls -1 "$dbdir/${model}"_host*.db.new 2>/dev/null || true)
  ((${#dbs[@]})) || { echo "Error: No host db files found for model $model" >&2; exit 1; }

  mapfile -t devs < <(nvme list 2>/dev/null | awk '/\/dev\/nvme[0-9]+n[0-9]+/ {print $1}' | sort -u)
  ((${#devs[@]})) || { echo "Error: No NVMe devices found" >&2; exit 1; }

  echo "Model: $model"
  echo "DBs:"
  printf "  %s\n" "${dbs[@]}"
  if ((${#dbnews[@]})); then
    echo "DB.new:"
    printf "  %s\n" "${dbnews[@]}"
  fi
  echo ""

  for dev in "${devs[@]}"; do
    mn_fr_pair="$(get_mn_fr "$dev" || true)"
    if [[ -z "$mn_fr_pair" ]]; then
      echo "Skip $dev (missing mn/fr)" >&2
      continue
    fi

    IFS='|' read -r mn fr <<< "$mn_fr_pair"

    size="$(size_gb_sysfs "$dev" || true)"
    [[ "${size:-0}" -gt 0 ]] || size=500

    echo "Whitelisting NVMe: $dev | $mn | $fr | ${size}GB"

    for db in "${dbs[@]}"; do
      patch_db "$db" "$mn" "$fr" "$size" || true
    done
    for db in "${dbnews[@]}"; do
      patch_db "$db" "$mn" "$fr" "$size" || true
    done
  done

  echo ""
  echo "Rechecking compatibility..."
  if [[ -x /usr/syno/sbin/synostgdisk ]]; then
    /usr/syno/sbin/synostgdisk --check-all-disks-compatibility || true
  else
    echo "synostgdisk not found; reboot may be required."
  fi

  echo "Done. If Storage Manager still shows Unrecognized, reboot."
}

# Only run main if script is executed directly, not when sourced
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi