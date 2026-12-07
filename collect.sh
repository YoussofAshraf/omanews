#!/bin/bash
# What Changed — collects facts about the most recent Omarchy update and prints
# them as one JSON object on stdout. Read-only: it touches nothing, runs no
# network requests, and only reads Omarchy's own files:
#   pacman's log (when the omarchy package moved, and which omarchy-* packages
#   moved with it), the migrations Omarchy shipped and the markers it leaves
#   after running them, and the *.bak.<epoch> copies omarchy-refresh-config
#   leaves next to a config it replaced.
#
# Paths can be overridden for tests: WC_PACMAN_LOG, WC_MIGRATIONS,
# WC_MIGRATION_STATE, WC_CONFIG_DIR, WC_UPDATE_LOG, WC_PKG_VERSION, WC_PKG_URL.

set -uo pipefail
export LC_ALL=C

OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}
pacman_log=${WC_PACMAN_LOG:-/var/log/pacman.log}
migrations_dir=${WC_MIGRATIONS:-$OMARCHY_PATH/migrations}
migration_state=${WC_MIGRATION_STATE:-$HOME/.local/state/omarchy/migrations}
config_dir=${WC_CONFIG_DIR:-$HOME/.config}
update_log=${WC_UPDATE_LOG:-/tmp/omarchy-update.log}

max_items=400
max_len=300

clip() { local s=${1//[$'\t\r\n']/ }; printf '%s' "${s:0:max_len}"; }

# Installed version and project URL, from the package (edge installs omarchy-dev).
version=${WC_PKG_VERSION:-}
url=${WC_PKG_URL:-}
if [[ -z $version ]]; then
  for pkg in omarchy-dev omarchy; do
    version=$(pacman -Q "$pkg" 2>/dev/null | awk '{print $2}')
    if [[ -n $version ]]; then
      [[ -n $url ]] || url=$(pacman -Qi "$pkg" 2>/dev/null | awk -F': ' '/^URL/{print $2; exit}')
      break
    fi
  done
fi
[[ $url =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || url="https://github.com/basecamp/omarchy"

# The last time pacman moved the omarchy package.
from="" to="" stamp="" epoch=0
if [[ -r $pacman_log ]]; then
  line=$(tail -n 200000 "$pacman_log" | grep -E '\[ALPM\] (upgraded|downgraded|reinstalled) omarchy(-dev)? \(' | tail -n 1)
  re_main='^\[([^]]+)\] \[ALPM\] ([a-z]+) omarchy(-dev)? \(([^ ]+)( -> ([^ )]+))?\)'
  if [[ $line =~ $re_main ]]; then
    stamp=${BASH_REMATCH[1]}
    if [[ -n ${BASH_REMATCH[6]} ]]; then from=${BASH_REMATCH[4]}; to=${BASH_REMATCH[6]}; else to=${BASH_REMATCH[4]}; fi
    epoch=$(date -d "$stamp" +%s 2>/dev/null || echo 0)
  fi
fi
[[ -n $version ]] || version=$to

strip_rel() { local v=${1#*:}; printf '%s' "${v%-*}"; }

# Omarchy's own packages that moved in the same update (within 15 minutes).
packages=()
re_pkg='^\[([^]]+)\] \[ALPM\] (upgraded|downgraded) (omarchy-[A-Za-z0-9_.+-]+) \(([^ ]+) -> ([^ )]+)\)'
if (( epoch > 0 )); then
  mapfile -t pkg_lines < <(tail -n 200000 "$pacman_log" | grep -E '\[ALPM\] (upgraded|downgraded) omarchy-' | tail -n 2000)
  # One date call for every timestamp, not one per line.
  mapfile -t pkg_times < <(for l in "${pkg_lines[@]}"; do [[ $l =~ ^\[([^]]+)\] ]] && printf '%s\n' "${BASH_REMATCH[1]}" || echo "1970-01-01"; done | date -f - +%s 2>/dev/null)
  for i in "${!pkg_lines[@]}"; do
    l=${pkg_lines[$i]}; t=${pkg_times[$i]:-0}
    (( t >= epoch - 900 && t <= epoch + 900 )) || continue
    [[ $l =~ $re_pkg ]] || continue
    [[ ${BASH_REMATCH[3]} == omarchy-dev ]] && continue
    packages+=("$(clip "${BASH_REMATCH[3]}")"$'\t'"$(clip "$(strip_rel "${BASH_REMATCH[4]}")")"$'\t'"$(clip "$(strip_rel "${BASH_REMATCH[5]}")")")
    (( ${#packages[@]} >= max_items )) && break
  done
fi

# Migrations that ran with (or after) this update. Each one opens with an echo
# line saying what it does; that line is the release note.
notes=()
if (( epoch > 0 )) && [[ -d $migration_state ]]; then
  # One stat for every marker; names are <unix time>.sh, so a numeric sort is
  # the order they shipped in.
  while read -r m name; do
    name=${name##*/}
    [[ $name =~ ^[0-9]+\.sh$ ]] || continue
    (( m >= epoch - 120 )) || continue
    text=""
    if [[ -r $migrations_dir/$name ]]; then
      text=$(grep -m1 -E '^[[:space:]]*echo[[:space:]]' "$migrations_dir/$name" | sed -E 's/^[[:space:]]*echo[[:space:]]+(-e[[:space:]]+)?//; s/^"(.*)"[[:space:]]*$/\1/; s/^'"'"'(.*)'"'"'[[:space:]]*$/\1/; s/\\(["$`\\])/\1/g')
    fi
    [[ -n $text ]] || continue
    notes+=("${name%.sh}"$'\t'"$(clip "$text")")
    (( ${#notes[@]} >= max_items )) && break
  done < <(find "$migration_state" -maxdepth 1 -type f -name '*.sh' -printf '%T@ %f\n' 2>/dev/null | sed -E 's/^([0-9]+)[.0-9]* /\1 /' | sort -k2 -n)
fi

# Migrations shipped but not run yet.
pending=0
if [[ -d $migrations_dir ]]; then
  for f in "$migrations_dir"/*.sh; do
    [[ -f $f ]] || continue
    [[ -f $migration_state/${f##*/} ]] || pending=$((pending + 1))
  done
fi

# Configs Omarchy replaced or set aside: <file>.bak.<unix time>, made during
# or after this update.
configs=()
if (( epoch > 0 )) && [[ -d $config_dir ]]; then
  while IFS= read -r -d '' bak; do
    [[ $bak =~ ^(.+)\.bak\.([0-9]{9,11})$ ]] || continue
    orig=${BASH_REMATCH[1]}
    when=${BASH_REMATCH[2]}
    # Omarchy replaces configs while it migrates, within minutes of the
    # package; a backup made hours later was made by something else.
    (( when >= epoch - 300 && when <= epoch + 3600 )) || continue
    if [[ -e $orig ]]; then kind=replaced; else kind=backedUp; fi
    configs+=("$(clip "$orig")"$'\t'"$(clip "$bak")"$'\t'"$when"$'\t'"$kind")
    (( ${#configs[@]} >= max_items )) && break
  done < <(find "$config_dir" -maxdepth 5 -name '*.bak.*' -type f -print0 2>/dev/null | sort -z)
fi

has_log=false
[[ -f $update_log && -r $update_log ]] && has_log=true

tag=$(strip_rel "$version")

{
  printf '%s\n' "${packages[@]+"${packages[@]}"}" | jq -R -s 'split("\n") | map(select(length>0) | split("\t") | {name:.[0], from:.[1], to:.[2]})'
  printf '%s\n' "${notes[@]+"${notes[@]}"}" | jq -R -s 'split("\n") | map(select(length>0) | split("\t") | {id:.[0], text:.[1]})'
  printf '%s\n' "${configs[@]+"${configs[@]}"}" | jq -R -s 'split("\n") | map(select(length>0) | split("\t") | {path:.[0], backup:.[1], time:(.[2]|tonumber), kind:.[3]})'
} | jq -s -c \
  --arg version "$(clip "$version")" \
  --arg tag "$(clip "$tag")" \
  --arg from "$(clip "$(strip_rel "$from")")" \
  --arg to "$(clip "$(strip_rel "$to")")" \
  --argjson epoch "${epoch:-0}" \
  --arg url "$url/releases/tag/v$tag" \
  --argjson pending "$pending" \
  --argjson hasLog "$has_log" \
  --arg log "$update_log" \
  --arg configDir "$config_dir" \
  '{version:$version, from:$from, to:$to, updatedAt:$epoch, notesUrl:$url,
    packages:.[0], notes:.[1], configs:.[2], pending:$pending,
    updateLog:(if $hasLog then $log else "" end), configDir:$configDir}'
