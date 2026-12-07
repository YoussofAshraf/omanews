#!/bin/bash
# Run: bash tests/read-log.test.sh
# read-log.py must show only a regular file of ours, and only as clean text.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
failed=0
run() { WC_UPDATE_LOG="$1" python3 -I "$here/read-log.py"; }
check() { if jq -e "$3" >/dev/null <<<"$2"; then echo "ok   $1"; else echo "FAIL $1: $2"; failed=1; fi; }

printf 'line one\n\e[32mgreen\e[0m done\n\e]0;title\atitled\nprogress 10%%\rprogress 100%%\nbell\a and <b>tags</b>\n' > "$t/log"; chmod 644 "$t/log"
out=$(run "$t/log")
check "reads our own log"              "$out" '.ok == true'
check "strips color codes"             "$out" '.text | contains("green done") and (contains("\u001b") | not)'
check "strips title escapes"           "$out" '.text | contains("titled") and (contains("title\u0007") | not)'
check "keeps the last progress state"  "$out" '.text | contains("progress 100%") and (contains("progress 10%\r") | not)'
check "drops control characters"       "$out" '.text | contains("\u0007") | not'
check "markup stays literal text"      "$out" '.text | contains("<b>tags</b>")'

check "missing file"                   "$(run "$t/none")" '.ok == false and .error == "missing"'

echo secret > "$t/target"; chmod 600 "$t/target"; ln -s "$t/target" "$t/link"
check "refuses a symlink"              "$(run "$t/link")" '.ok == false and .error == "symlink"'
ln -s "$t/none" "$t/dangling"
check "refuses a dangling symlink"     "$(run "$t/dangling")" '.ok == false and .error == "symlink"'

mkfifo "$t/fifo"
check "refuses a FIFO without blocking" "$(timeout 5 bash -c "WC_UPDATE_LOG='$t/fifo' python3 -I '$here/read-log.py'")" '.ok == false and .error == "not-regular"'
mkdir "$t/dir"
check "refuses a directory"            "$(run "$t/dir")" '.ok == false'

echo x > "$t/shared"; chmod 666 "$t/shared"
check "refuses a world-writable file"  "$(run "$t/shared")" '.ok == false and .error == "writable-by-others"'
echo x > "$t/group"; chmod 664 "$t/group"
check "refuses a group-writable file"  "$(run "$t/group")" '.ok == false and .error == "writable-by-others"'

echo x > "$t/orig"; chmod 644 "$t/orig"; ln "$t/orig" "$t/hard"
check "refuses a hard-linked file"     "$(run "$t/hard")" '.ok == false and .error == "linked"'

# A root-owned file stands in for another user's.
if [[ -r /etc/hostname && ! -L /etc/hostname && $(id -u) != 0 ]]; then
  check "refuses a file of another user" "$(run /etc/hostname)" '.ok == false and .error == "not-owner"'
fi

head -c 3000000 /dev/zero | tr '\0' 'a' | fold -w 100 > "$t/big"; chmod 644 "$t/big"
check "reads only the end of a big log" "$(run "$t/big")" '.ok == true and .truncated == true and (.text | length) <= 262144'
exit $failed
