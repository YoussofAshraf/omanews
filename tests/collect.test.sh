#!/bin/bash
# Run: bash tests/collect.test.sh
# Builds a fake Omarchy tree with three events (install, two updates) and
# checks how collect.sh ties migrations, packages and configs to each.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export OMARCHY_PATH=/usr/share/omarchy # package install unless a case says otherwise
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

# A git checkout: no omarchy lines in pacman's log, so the reflog is the record.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
at() { local when=$1; shift; GIT_COMMITTER_DATE="@$when +0000" git "$@" >/dev/null 2>&1; }
up="$t/up" co="$t/checkout"
git init -q -b master "$up"; mkdir "$up/migrations" "$t/gstate"
release() { echo "$1" > "$up/version"; echo "echo \"$3\"" > "$up/migrations/$2.sh"; git -C "$up" add -A; git -C "$up" commit -qm "$2"; }
release 3.0.0 10 "Shipped with the clone"
at 1790000000 clone "file://$up" "$co"
release 3.1.0 20 "First pull"
at 1791000000 -C "$co" pull --ff-only
release 3.1.0 30 "Second pull"
at 1792000000 -C "$co" pull --autostash
at 1792500000 -C "$co" pull --ff-only          # already up to date: no event
at 1793000000 -C "$co" checkout -b mine        # same commit: no event
at 1793500000 -C "$co" reset --hard HEAD~1     # moved, nothing ran: no event
touch -d @1790000030 "$t/gstate/10.sh"; touch -d @1791000060 "$t/gstate/20.sh"; touch -d @1792000060 "$t/gstate/30.sh"
json=$(OMARCHY_PATH="$co" WC_PACMAN_LOG=/dev/null WC_MIGRATIONS="$up/migrations" WC_MIGRATION_STATE="$t/gstate" \
  WC_CONFIG_DIR="$t/none" WC_UPDATE_LOG="$t/none.log" WC_PKG_VERSION="" WC_PKG_URL="" bash "$here/collect.sh")
check "git: one event per pull"       '[.history[].kind] == ["upgraded","upgraded","installed"]'
check "git: times from the reflog"    '[.history[].updatedAt] == [1792000000,1791000000,1790000000]'
check "git: versions at each commit"  '[.history[] | [.from, .to]] == [["3.1.0","3.1.0"],["3.0.0","3.1.0"],["","3.0.0"]]'
check "git: notes follow the pulls"   '[.history[] | [.notes[].id]] == [["30"],["20"],[]]'
check "git: commit on every entry"    'all(.history[]; .commit | test("^[0-9a-f]{7}$"))'
check "git: release link on a bump only" '.history[0].notesUrl == "" and (.history[1].notesUrl | endswith("/v3.1.0"))'
check "git: current version"          '.version == "3.1.0"'
exit $failed
