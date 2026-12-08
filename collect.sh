#!/bin/bash
# omaNews collector: prints one JSON object describing every Omarchy install
# or update it can find (newest first), each with what it changed.
#
# Read-only, no network. It reads only Omarchy's own files:
#   - pacman's log: when the omarchy package moved, and which omarchy-*
#     packages moved with it;
#   - the git reflog of $OMARCHY_PATH, when Omarchy runs from a checkout: when
#     each pull moved it. This replaces the package's versions and dates;
#   - $OMARCHY_PATH/migrations: the line each migration prints says what it
#     does; the markers in ~/.local/state/omarchy/migrations say when it ran,
#     which ties it to the update it ran after;
#   - ~/.config/**/<file>.bak.<unix time>: the copies Omarchy keeps of a config
#     it replaced or moved aside.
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
# Omarchy's update log lives in /tmp, which every user can write to. Here it
# only decides whether to offer the Update log button; read-log.py checks the
# file again, on the descriptor it reads, and the path is never passed on.
update_log=${WC_UPDATE_LOG:-/tmp/omarchy-update.log}

max_events=30
max_items=400
max_len=300

clip() { local s=${1//[$'\t\r\n']/ }; printf '%s' "${s:0:max_len}"; }
strip_rel() { local v=${1#*:}; printf '%s' "${v%-*}"; }

# Installed version and project URL (the edge channel installs omarchy-dev).
version=${WC_PKG_VERSION-}
url=${WC_PKG_URL-}
if [[ -z ${WC_PKG_VERSION+x} ]]; then
  for pkg in omarchy-dev omarchy; do
    version=$(pacman -Q "$pkg" 2>/dev/null | awk '{print $2}')
    if [[ -n $version ]]; then
      url=$(pacman -Qi "$pkg" 2>/dev/null | awk -F': ' '/^URL/{print $2; exit}')
      break
    fi
  done
fi
[[ $url =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || url="https://github.com/basecamp/omarchy"

# ---- pacman's log: Omarchy's own package lines, with one date call for all.
log_lines=() log_times=()
if [[ -r $pacman_log ]]; then
  mapfile -t log_lines < <(tail -n 300000 "$pacman_log" | grep -E '\[ALPM\] (installed|upgraded|downgraded|reinstalled) omarchy' | tail -n 5000)
  mapfile -t log_times < <(for l in "${log_lines[@]+"${log_lines[@]}"}"; do
    [[ $l =~ ^\[([^]]+)\] ]] && printf '%s\n' "${BASH_REMATCH[1]}" || echo "1970-01-01"
  done | date -f - +%s 2>/dev/null)
fi

re_main='^\[[^]]+\] \[ALPM\] (installed|upgraded|downgraded|reinstalled) omarchy(-dev)? \(([^ )]+)( -> ([^ )]+))?\)'
re_pkg='^\[[^]]+\] \[ALPM\] (upgraded|downgraded|installed) (omarchy-[A-Za-z0-9_.+-]+) \(([^ )]+)( -> ([^ )]+))?\)'

# A git checkout updates by pulling, which pacman never sees. Omarchy treats
# any OMARCHY_PATH but the package's as one (omarchy-update-dev). Never let git
# fetch: a blobless clone would otherwise go to the network for a missing file.
git_dir=${OMARCHY_PATH%/}
repo_git() {
  GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -C "$git_dir" --no-pager \
    -c log.showSignature=false "$@" 2>/dev/null
}

# The version a commit shipped, or its short hash if it can't be read.
version_at() {
  local v
  v=$(repo_git show "$1:version" | head -n 1)
  [[ $v =~ ^[0-9A-Za-z._-]{1,40}$ ]] || v=${1:0:7}
  printf '%s' "$v"
}

# Reflog entries that moved the checkout, oldest first. A clone is the install.
# A checkout or reset is "moved": shown only if migrations or backups followed.
git_kind=() git_old=() git_new=() git_epoch=()
if [[ $git_dir != /usr/share/omarchy && -e $git_dir/.git ]]; then
  before=""
  while IFS=$'\t' read -r sha selector subject; do
    [[ $selector =~ @\{([0-9]+) ]] || continue
    when=${BASH_REMATCH[1]}
    case $subject in
      clone:*) kind=installed ;;
      pull*"(start)"* | pull*"(pick)"*) continue ;; # a rebasing pull ends in "(finish)"
      pull* | merge\ *) kind=upgraded ;;
      checkout:* | reset:*) kind=moved ;;
      *) before=$sha; continue ;;
    esac
    if [[ $kind == installed || $sha != "$before" ]]; then
      git_kind+=("$kind"); git_old+=("$before"); git_new+=("$sha"); git_epoch+=("$when")
    fi
    before=$sha
  done < <(repo_git log -g -n 2000 --date=unix --format='%H%x09%gd%x09%gs' HEAD -- | tac)
fi

# Events in log order (the log's order, not the clock's: an install from the
# live ISO can be stamped in another time zone than the update after it).
ev_kind=() ev_from=() ev_to=() ev_epoch=() ev_commit=()
for i in "${!log_lines[@]}"; do
  [[ ${log_lines[$i]} =~ $re_main ]] || continue
  ev_kind+=("${BASH_REMATCH[1]}")
  if [[ -n ${BASH_REMATCH[5]} ]]; then
    ev_from+=("$(strip_rel "${BASH_REMATCH[3]}")"); ev_to+=("$(strip_rel "${BASH_REMATCH[5]}")")
  else
    ev_from+=(""); ev_to+=("$(strip_rel "${BASH_REMATCH[3]}")")
  fi
  ev_epoch+=("${log_times[$i]:-0}")
done

# The checkout's own history wins over the package's: it is the code that runs.
if (( ${#git_kind[@]} )); then
  ev_kind=("${git_kind[@]}") ev_epoch=("${git_epoch[@]}") ev_from=() ev_to=()
  start=$(( ${#git_kind[@]} > max_events ? ${#git_kind[@]} - max_events : 0 ))
  for (( i = start; i < ${#git_kind[@]}; i++ )); do
    [[ -n ${git_old[i]} ]] && ev_from[i]=$(version_at "${git_old[i]}") || ev_from[i]=""
    ev_to[i]=$(version_at "${git_new[i]}")
    ev_commit[i]=${git_new[i]:0:7}
  done
  version=$(version_at HEAD)
fi
n=${#ev_kind[@]}
first=$(( n > max_events ? n - max_events : 0 ))

# The window of time that belongs to event i: from just before it until just
# before the next one. Migrations run minutes after the package lands.
ev_start=() ev_end=()
for (( i = 0; i < n; i++ )); do
  s=$(( ev_epoch[i] - 120 ))
  if (( i + 1 < n )); then e=$(( ev_epoch[i + 1] - 120 )); else e=9999999999; fi
  (( e > s )) || e=$(( s + 86400 ))
  ev_start+=("$s"); ev_end+=("$e")
done

# Sets hit to the event a timestamp falls in; fails for none or an install.
# (No subshell: this runs once per migration marker.)
event_for() {
  local t=$1 k
  for (( k = n - 1; k >= first; k-- )); do
    if (( t >= ev_start[k] && t < ev_end[k] )); then
      [[ ${ev_kind[k]} == installed ]] && return 1
      hit=$k; return 0
    fi
  done
  return 1
}

out=()
for (( i = first; i < n; i++ )); do
  out+=("E"$'\t'"$i"$'\t'"${ev_kind[i]}"$'\t'"$(clip "${ev_from[i]}")"$'\t'"$(clip "${ev_to[i]}")"$'\t'"${ev_epoch[i]}"$'\t'"${ev_commit[i]-}")
done

# Other omarchy-* packages that moved in the same run (within 15 minutes).
if (( n > 0 )); then
  for j in "${!log_lines[@]}"; do
    [[ ${log_lines[$j]} =~ $re_pkg ]] || continue
    name=${BASH_REMATCH[2]}
    [[ $name == omarchy-dev ]] && continue
    t=${log_times[$j]:-0}
    if [[ -n ${BASH_REMATCH[5]} ]]; then pf=$(strip_rel "${BASH_REMATCH[3]}"); pt=$(strip_rel "${BASH_REMATCH[5]}"); else pf=""; pt=$(strip_rel "${BASH_REMATCH[3]}"); fi
    for (( i = n - 1; i >= first; i-- )); do
      if (( t >= ev_epoch[i] - 900 && t <= ev_epoch[i] + 900 )); then
        out+=("P"$'\t'"$i"$'\t'"$(clip "$name")"$'\t'"$(clip "$pf")"$'\t'"$(clip "$pt")")
        break
      fi
    done
  done
fi

# Migrations, by the time their marker was written. Each one opens with an
# echo line saying what it does; that line is the news. One awk reads them all.
if (( n > 0 )) && [[ -d $migration_state ]]; then
  declare -A mig_event=()
  mig_files=()
  while read -r m name; do
    [[ $name =~ ^[0-9]+\.sh$ ]] || continue
    event_for "$m" || continue
    [[ -r $migrations_dir/$name ]] || continue
    mig_event[${name%.sh}]=$hit
    mig_files+=("$migrations_dir/$name")
  done < <(find "$migration_state" -maxdepth 1 -type f -name '*.sh' -printf '%T@ %f\n' 2>/dev/null | sed -E 's/^([0-9]+)[.0-9]* /\1 /' | sort -k2 -n)

  if (( ${#mig_files[@]} )); then
    while IFS=$'\t' read -r id text; do
      [[ -n $text && -n ${mig_event[$id]-} ]] || continue
      out+=("N"$'\t'"${mig_event[$id]}"$'\t'"$id"$'\t'"$(clip "$text")")
    done < <(awk 'FNR == 1 { seen = 0 }
      !seen && /^[[:space:]]*echo[[:space:]]/ {
        f = FILENAME; sub(/.*\//, "", f); sub(/\.sh$/, "", f)
        print f "\t" $0; seen = 1
      }' "${mig_files[@]}" |
      sed -E 's/\t[[:space:]]*echo[[:space:]]+(-e[[:space:]]+)?/\t/; s/\t"(.*)"[[:space:]]*$/\t\1/; s/\t'"'"'(.*)'"'"'[[:space:]]*$/\t\1/; s/\\(["$`\\])/\1/g')
  fi
fi

# Configs Omarchy replaced or set aside, within an hour of the update.
if (( n > 0 )) && [[ -d $config_dir ]]; then
  while IFS= read -r -d '' bak; do
    [[ $bak =~ ^(.+)\.bak\.([0-9]{9,11})$ ]] || continue
    orig=${BASH_REMATCH[1]}; when=${BASH_REMATCH[2]}
    event_for "$when" || continue; i=$hit
    (( when <= ev_epoch[i] + 3600 )) || continue
    if [[ -e $orig ]]; then kind=replaced; else kind=backedUp; fi
    out+=("C"$'\t'"$i"$'\t'"$(clip "$orig")"$'\t'"$(clip "$bak")"$'\t'"$when"$'\t'"$kind")
  done < <(find "$config_dir" -maxdepth 5 -name '*.bak.*' -type f -print0 2>/dev/null | sort -z)
fi

# Migrations shipped but not run yet.
pending=0
if [[ -d $migrations_dir ]]; then
  for f in "$migrations_dir"/*.sh; do
    [[ -f $f ]] || continue
    [[ -f $migration_state/${f##*/} ]] || pending=$((pending + 1))
  done
fi

has_log=false
[[ -f $update_log && ! -L $update_log && -O $update_log && -r $update_log ]] && has_log=true

printf '%s\n' "${out[@]+"${out[@]}"}" | jq -R -s -c \
  --arg version "$(clip "$(strip_rel "$version")")" \
  --arg repo "$url" \
  --argjson pending "$pending" \
  --argjson hasLog "$has_log" \
  --arg configDir "$config_dir" \
  --argjson maxItems "$max_items" '
  split("\n") | map(select(length > 0) | split("\t")) as $rows
  | ($rows | map(select(.[0] == "E"))) as $events
  | {
      version: $version,
      pending: $pending,
      hasUpdateLog: $hasLog,
      configDir: $configDir,
      history: [ $events | reverse[] | . as $e | ($e[6] // "") as $commit | {
        kind: $e[2], from: $e[3], to: $e[4], updatedAt: ($e[5] | tonumber), commit: $commit,
        # A pull that kept the version number has no release of its own.
        notesUrl: (if $commit == "" or ($e[3] != $e[4] and ($e[4] | test("^[0-9]+([.][0-9]+)+$")))
                   then $repo + "/releases/tag/v" + $e[4] else "" end),
        notes: [ $rows[] | select(.[0] == "N" and .[1] == $e[1]) | {id: .[2], text: .[3]} ][:$maxItems],
        packages: [ $rows[] | select(.[0] == "P" and .[1] == $e[1]) | {name: .[2], from: .[3], to: .[4]} ][:$maxItems],
        configs: [ $rows[] | select(.[0] == "C" and .[1] == $e[1]) | {path: .[2], backup: .[3], time: (.[4] | tonumber), kind: .[5]} ][:$maxItems]
      } | if .kind != "moved" then .
          elif (.notes + .configs) == [] then empty
          else .kind = "upgraded" end ]
    }'
