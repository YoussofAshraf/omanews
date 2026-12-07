#!/bin/bash
# Run: bash tests/collect.test.sh
# Builds a fake Omarchy tree and checks what collect.sh reports from it.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/mig" "$t/state" "$t/cfg/hypr" "$t/cfg/kitty"

up=$(date -d '2026-12-06T11:30:55+0200' +%s)
cat > "$t/pacman.log" <<LOG
[2026-11-01T10:00:00+0200] [ALPM] upgraded omarchy (4.4.0-1 -> 4.5.0-3)
[2026-11-01T10:00:01+0200] [ALPM] upgraded omarchy-nvim (1-1 -> 2-1)
[2026-12-06T11:30:50+0200] [ALPM] upgraded omarchy-settings (4.5.0-1 -> 4.6.0-1)
[2026-12-06T11:30:55+0200] [ALPM] upgraded omarchy (4.5.0-3 -> 4.6.0-1)
[2026-12-06T11:30:58+0200] [ALPM] upgraded firefox (1-1 -> 2-1)
LOG

echo 'echo "Old change"' > "$t/mig/100.sh";        touch -d @$((up - 86400)) "$t/state/100.sh"
echo 'echo "Replace Evince with Papers"' > "$t/mig/200.sh"; touch -d @$((up + 60)) "$t/state/200.sh"
printf '%s\n' 'echo "Set up the 15\" model <b>now</b>"' > "$t/mig/300.sh"; touch -d @$((up + 61)) "$t/state/300.sh"
echo 'echo "Not run yet"' > "$t/mig/400.sh"

echo new > "$t/cfg/hypr/monitors.lua"; echo old > "$t/cfg/hypr/monitors.lua.bak.$((up + 120))"
echo old > "$t/cfg/kitty/gone.conf.bak.$((up + 130))"
echo old > "$t/cfg/kitty/kitty.conf.bak.$((up - 86400))"
echo old > "$t/cfg/kitty/kitty.conf.bak.NdNLd1"
echo old > "$t/cfg/kitty/later.conf.bak.$((up + 7200))"

json=$(WC_PACMAN_LOG="$t/pacman.log" WC_MIGRATIONS="$t/mig" WC_MIGRATION_STATE="$t/state" \
  WC_CONFIG_DIR="$t/cfg" WC_UPDATE_LOG="$t/none.log" WC_PKG_VERSION="4.6.0-1" \
  WC_PKG_URL="https://github.com/omacom/omarchy" bash "$here/collect.sh")

failed=0
check() { if jq -e "$2" >/dev/null <<<"$json"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "from/to"                 '.from == "4.5.0" and .to == "4.6.0"'
check "release url"             '.notesUrl == "https://github.com/omacom/omarchy/releases/tag/v4.6.0"'
check "only this update's notes" '[.notes[].id] == ["200","300"]'
check "escaped quote unescaped"  '.notes[1].text == "Set up the 15\" model <b>now</b>"'
check "pending migrations"       '.pending == 1'
check "same-update packages only" '[.packages[].name] == ["omarchy-settings"]'
check "configs in window"        '[.configs[] | .path | split("/")[-1]] == ["monitors.lua","gone.conf"]'
check "replaced vs moved aside"  '[.configs[].kind] == ["replaced","backedUp"]'
check "no log -> empty"          '.updateLog == ""'

empty=$(WC_PACMAN_LOG=/nonexistent WC_MIGRATIONS="$t/mig" WC_MIGRATION_STATE="$t/state" WC_CONFIG_DIR="$t/cfg" WC_PKG_VERSION="" WC_PKG_URL="" bash "$here/collect.sh" 2>/dev/null)
if jq -e '.updatedAt == 0 and (.notes|length) == 0' >/dev/null <<<"$empty"; then echo "ok   no pacman log -> empty report"; else echo "FAIL no pacman log"; failed=1; fi
exit $failed
