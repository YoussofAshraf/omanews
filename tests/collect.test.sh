#!/bin/bash
# Run: bash tests/collect.test.sh
# Builds a fake Omarchy tree with three events (install, two updates) and
# checks how collect.sh ties migrations, packages and configs to each.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/mig" "$t/state" "$t/cfg/hypr" "$t/cfg/kitty"

ins=$(date -d '2026-11-22T20:43:54+0000' +%s)
u1=$(date -d '2026-11-22T21:51:51+0000' +%s)
u2=$(date -d '2026-12-06T11:30:55+0200' +%s)
cat > "$t/pacman.log" <<LOG
[2026-11-22T20:43:50+0000] [ALPM] installed omarchy-settings (4.0.2-1)
[2026-11-22T20:43:54+0000] [ALPM] installed omarchy (4.0.2-1)
[2026-11-22T21:51:51+0000] [ALPM] upgraded omarchy (4.0.2-1 -> 4.5.0-3)
[2026-11-22T21:51:52+0000] [ALPM] upgraded omarchy-nvim (1-1 -> 2-1)
[2026-12-06T11:30:50+0200] [ALPM] upgraded omarchy-settings (4.5.0-1 -> 4.6.0-1)
[2026-12-06T11:30:52+0200] [ALPM] installed omarchy-boot (1-1)
[2026-12-06T11:30:55+0200] [ALPM] upgraded omarchy (4.5.0-3 -> 4.6.0-1)
[2026-12-06T11:30:58+0200] [ALPM] upgraded firefox (1-1 -> 2-1)
LOG

echo 'echo "Marked at install"' > "$t/mig/050.sh";      touch -d @$((ins + 30)) "$t/state/050.sh"
echo 'echo "Old change"' > "$t/mig/100.sh";             touch -d @$((u1 + 60)) "$t/state/100.sh"
echo 'echo "Replace Evince with Papers"' > "$t/mig/200.sh"; touch -d @$((u2 + 60)) "$t/state/200.sh"
printf '%s\n' '# comment first' 'echo "Set up the 15\" model <b>now</b>"' > "$t/mig/300.sh"; touch -d @$((u2 + 61)) "$t/state/300.sh"
echo 'echo "Not run yet"' > "$t/mig/400.sh"

echo new > "$t/cfg/hypr/monitors.lua"; echo old > "$t/cfg/hypr/monitors.lua.bak.$((u2 + 120))"
echo old > "$t/cfg/kitty/gone.conf.bak.$((u2 + 130))"
echo old > "$t/cfg/kitty/kitty.conf.bak.$((u1 + 100))"
echo old > "$t/cfg/kitty/kitty.conf.bak.NdNLd1"
echo old > "$t/cfg/kitty/later.conf.bak.$((u2 + 7200))"

json=$(WC_PACMAN_LOG="$t/pacman.log" WC_MIGRATIONS="$t/mig" WC_MIGRATION_STATE="$t/state" \
  WC_CONFIG_DIR="$t/cfg" WC_UPDATE_LOG="$t/none.log" WC_PKG_VERSION="4.6.0-1" \
  WC_PKG_URL="https://github.com/omacom/omarchy" bash "$here/collect.sh")

failed=0
check() { if jq -e "$2" >/dev/null <<<"$json"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "three events, newest first"  '[.history[].to] == ["4.6.0","4.5.0","4.0.2"]'
check "kinds"                      '[.history[].kind] == ["upgraded","upgraded","installed"]'
check "from/to"                    '.history[0].from == "4.5.0" and .history[1].from == "4.0.2"'
check "release url"                '.history[0].notesUrl == "https://github.com/omacom/omarchy/releases/tag/v4.6.0"'
check "latest update's notes"      '[.history[0].notes[].id] == ["200","300"]'
check "earlier update's notes"     '[.history[1].notes[].id] == ["100"]'
check "install lists no notes"     '.history[2].notes == []'
check "escaped quote unescaped"    '.history[0].notes[1].text == "Set up the 15\" model <b>now</b>"'
check "pending migrations"         '.pending == 1'
check "packages per run"           '[.history[0].packages[].name] == ["omarchy-settings","omarchy-boot"] and [.history[1].packages[].name] == ["omarchy-nvim"]'
check "new package has no from"    '.history[0].packages[1].from == ""'
check "configs per update"         '[.history[0].configs[] | .path | split("/")[-1]] == ["monitors.lua","gone.conf"] and [.history[1].configs[] | .path | split("/")[-1]] == ["kitty.conf"]'
check "replaced vs moved aside"    '[.history[0].configs[].kind] == ["replaced","backedUp"]'
check "no log -> no button"        '.hasUpdateLog == false'
check "path never in output"       '(tostring | contains("none.log")) | not'

# The button shows only for a regular log of ours, never for a symlink to one.
log_case() { WC_PACMAN_LOG="$t/pacman.log" WC_MIGRATIONS="$t/mig" WC_MIGRATION_STATE="$t/state" WC_CONFIG_DIR="$t/cfg" WC_UPDATE_LOG="$1" WC_PKG_VERSION="4.6.0-1" WC_PKG_URL="" bash "$here/collect.sh" | jq -r .hasUpdateLog; }
echo log > "$t/update.log"; ln -s "$t/update.log" "$t/link.log"
if [[ $(log_case "$t/update.log") == true && $(log_case "$t/link.log") == false ]]; then echo "ok   log button: file yes, symlink no"; else echo "FAIL log button"; failed=1; fi

empty=$(WC_PACMAN_LOG=/nonexistent WC_MIGRATIONS="$t/mig" WC_MIGRATION_STATE="$t/state" WC_CONFIG_DIR="$t/cfg" WC_PKG_VERSION="" WC_PKG_URL="" bash "$here/collect.sh" 2>/dev/null)
if jq -e '.history == []' >/dev/null <<<"$empty"; then echo "ok   no pacman log -> empty history"; else echo "FAIL no pacman log"; failed=1; fi
exit $failed
