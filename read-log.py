#!/usr/bin/env python3
"""Read Omarchy's update log safely and print it as plain text in JSON.

omarchy-update writes its log to /tmp/omarchy-update.log, a directory every
user can write to, so the path alone proves nothing: another user could put
a symlink or a file of their own there. This reader:

  - opens the path with O_NOFOLLOW, so a symlink is refused rather than followed;
  - checks the file it actually opened (fstat on the descriptor, not the path,
    so nothing can be swapped in between the check and the read): it must be a
    regular file, owned by the current user, writable by no one else, and have
    a single link;
  - reads at most the last 256 KiB, decodes it as UTF-8 with replacement,
    strips terminal escape sequences and control characters, and keeps the
    last 4000 lines.

Output is one JSON object on stdout:
  {"ok": true,  "text": "...", "truncated": bool, "size": n}
  {"ok": false, "error": "missing|symlink|not-regular|not-owner|writable-by-others|linked|unreadable"}

The path is fixed. WC_UPDATE_LOG overrides it for tests only. Nothing here
opens, executes or passes the file on to another program.
"""

import errno
import json
import os
import re
import stat
import sys

PATH = os.environ.get("WC_UPDATE_LOG", "/tmp/omarchy-update.log")
MAX_BYTES = 256 * 1024
MAX_LINES = 4000

# CSI (colors, cursor moves), OSC (titles, links) and other two-byte escapes.
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]")
CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f  ‪-‮⁦-⁩]")


def fail(code):
    print(json.dumps({"ok": False, "error": code}))
    sys.exit(0)


def clean(raw):
    text = raw.decode("utf-8", errors="replace")
    text = ANSI.sub("", text)
    lines = []
    for line in text.split("\n"):
        # A progress bar rewrites its line with \r; keep what was left on screen.
        if "\r" in line:
            parts = [p for p in line.split("\r") if p]
            line = parts[-1] if parts else ""
        lines.append(CONTROL.sub("", line).replace("\t", "    "))
    return lines


def main():
    flags = os.O_RDONLY | os.O_NOFOLLOW | getattr(os, "O_NOCTTY", 0) | getattr(os, "O_NONBLOCK", 0) | getattr(os, "O_CLOEXEC", 0)
    try:
        fd = os.open(PATH, flags)
    except OSError as e:
        if e.errno == errno.ENOENT:
            fail("missing")
        if e.errno == errno.ELOOP:
            fail("symlink")
        fail("unreadable")

    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            fail("not-regular")
        if st.st_uid != os.getuid():
            fail("not-owner")
        if st.st_mode & (stat.S_IWGRP | stat.S_IWOTH):
            fail("writable-by-others")
        if st.st_nlink != 1:
            fail("linked")

        size = st.st_size
        start = max(0, size - MAX_BYTES)
        os.lseek(fd, start, os.SEEK_SET)
        chunks, remaining = [], MAX_BYTES
        while remaining > 0:
            chunk = os.read(fd, min(65536, remaining))
            if not chunk:
                break
            chunks.append(chunk)
            remaining -= len(chunk)
    except OSError:
        fail("unreadable")
    finally:
        os.close(fd)

    lines = clean(b"".join(chunks))
    truncated = start > 0
    if truncated and lines:
        lines = lines[1:]  # the first line was cut mid-way
    if len(lines) > MAX_LINES:
        lines = lines[-MAX_LINES:]
        truncated = True
    print(json.dumps({"ok": True, "text": "\n".join(lines).strip("\n"), "truncated": truncated, "size": size}))


if __name__ == "__main__":
    main()
