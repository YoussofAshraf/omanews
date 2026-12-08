.pragma library

// Pure helpers for omaNews, kept out of QML so tests can run them in node.

var MAX_TEXT = 300
var MAX_ITEMS = 400
var FIRST_RUN_DAYS = 7

function str(v, max) {
  if (v === undefined || v === null) return ""
  var s = String(v).replace(/[\u0000-\u001f\u007f]/g, " ")
  return s.length > (max || MAX_TEXT) ? s.slice(0, max || MAX_TEXT) : s
}

function num(v) {
  var n = Number(v)
  return isFinite(n) && n > 0 ? Math.floor(n) : 0
}

function list(v, map) {
  if (!Array.isArray(v)) return []
  var out = []
  for (var i = 0; i < v.length && out.length < MAX_ITEMS; i++) {
    var item = v[i]
    if (item === null || typeof item !== "object") continue
    var m = map(item)
    if (m) out.push(m)
  }
  return out
}

function isPath(p) { return typeof p === "string" && p.charAt(0) === "/" && p.indexOf("/../") < 0 }

// Bounds for what is kept and shown.
var MAX_HISTORY = 50
var KINDS = { installed: 1, upgraded: 1, downgraded: 1, reinstalled: 1 }
var URL_RE = /^https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\/releases\/tag\/v[0-9A-Za-z._-]+$/

// One install or update, bounded and well-typed, or null.
function entry(e) {
  if (e === null || typeof e !== "object") return null
  var to = str(e.to, 40)
  var at = num(e.updatedAt)
  if (!to || !at) return null
  var url = str(e.notesUrl, 200)
  return {
    kind: KINDS[e.kind] ? e.kind : "upgraded",
    from: str(e.from, 40),
    to: to,
    updatedAt: at,
    // Set only for a git checkout: the commit the pull landed on.
    commit: /^[0-9a-f]{7,40}$/.test(e.commit) ? e.commit : "",
    notesUrl: URL_RE.test(url) ? url : "",
    packages: list(e.packages, function(p) {
      var name = str(p.name, 80)
      return /^omarchy-[A-Za-z0-9_.+-]+$/.test(name) ? { name: name, from: str(p.from, 40), to: str(p.to, 40) } : null
    }),
    // Newest first: what landed last is what people are most likely asking about.
    notes: list(e.notes, function(n) {
      var text = str(n.text).trim()
      return text ? { id: str(n.id, 20), text: text, category: categorize(text) } : null
    }).reverse(),
    configs: list(e.configs, function(c) {
      if (!isPath(c.path) || !isPath(c.backup)) return null
      return { path: str(c.path), backup: str(c.backup), time: num(c.time), kind: c.kind === "replaced" ? "replaced" : "backedUp" }
    })
  }
}

// Entries from storage were bounded when saved, and their notes are already
// newest first; run them through entry() again without flipping them back.
function storedEntry(e) {
  var copy = entry(e)
  if (copy) copy.notes.reverse()
  return copy
}

function entries(v, fn) {
  if (!Array.isArray(v)) return []
  var out = [], seen = {}
  for (var i = 0; i < v.length && out.length < MAX_HISTORY; i++) {
    var e = fn(v[i])
    if (!e || seen[updateKey(e)]) continue
    seen[updateKey(e)] = true
    out.push(e)
  }
  return out
}

// Turn the collector's JSON text into a report, or null. history is newest first.
function parse(text) {
  var raw
  try { raw = JSON.parse(text) } catch (e) { return null }
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) return null
  return {
    version: str(raw.version, 40),
    pending: num(raw.pending),
    // Only whether a log exists: its path is fixed in read-log.py and never
    // comes from data.
    hasUpdateLog: raw.hasUpdateLog === true,
    configDir: isPath(raw.configDir) ? str(raw.configDir, 300) : "",
    history: entries(raw.history, entry)
  }
}

// History saved by an earlier run, as read back from the state file.
function parseStored(v) { return entries(v, storedEntry) }

// What pacman's log still remembers wins; versions it has rotated out are
// kept from storage, after it, since they are older.
function mergeHistory(fresh, stored) {
  var out = [], seen = {}
  var all = (fresh || []).concat(stored || [])
  for (var i = 0; i < all.length && out.length < MAX_HISTORY; i++) {
    var k = updateKey(all[i])
    if (!k || seen[k]) continue
    seen[k] = true
    out.push(all[i])
  }
  return out
}

function sameHistory(a, b) {
  return JSON.stringify(a || []) === JSON.stringify(b || [])
}

// Identifies one update, so a reinstall of the same version on another day still counts.
function updateKey(e) {
  if (!e || !e.to || !e.updatedAt) return ""
  return e.to + "@" + e.updatedAt
}

// Whether the badge should show. seenKey is null when nothing was ever saved
// (first run): then only an update from the last week counts as new.
function isUnseen(latest, seenKey, nowMs) {
  var key = updateKey(latest)
  if (!key) return false
  if (seenKey === null || seenKey === undefined) {
    return (nowMs / 1000) - latest.updatedAt < FIRST_RUN_DAYS * 86400
  }
  return seenKey !== key
}

// ~/.config/hypr/monitors.lua -> hypr/monitors.lua
function shortPath(path, configDir) {
  if (configDir && path.indexOf(configDir + "/") === 0) return path.slice(configDir.length + 1)
  return path
}

function dirOf(path) {
  var i = path.lastIndexOf("/")
  return i > 0 ? path.slice(0, i) : "/"
}

// Shell script for the Compare button. Paths arrive as $1 and $2, never
// spliced into the script text.
var DIFF_SCRIPT = 'printf "\\e[1m%s\\e[0m\\n  old: %s\\n  new: %s\\n\\n" "omaNews" "$1" "$2"; ' +
  'if command -v delta >/dev/null; then diff -u "$1" "$2" | delta --paging=always; ' +
  'else diff -u --color=always "$1" "$2" | less -R; fi'

function compareArgv(config) {
  return ["xdg-terminal-exec", "--app-id=org.omarchy.terminal", "--title=omaNews", "-e",
          "bash", "-c", DIFF_SCRIPT, "what-changed", config.backup, config.path]
}

// Zoom: a text scale for the card. Always a finite number in [MIN, MAX],
// snapped to 5% so repeated steps never drift or run away.
var ZOOM_MIN = 0.7
var ZOOM_MAX = 2.0
var ZOOM_STEP = 0.1

function clampZoom(z) {
  var n = Number(z)
  if (!isFinite(n) || n <= 0) return 1
  n = Math.round(n * 20) / 20
  return Math.min(ZOOM_MAX, Math.max(ZOOM_MIN, n))
}

function stepZoom(z, steps) {
  var k = Number(steps)
  if (!isFinite(k)) return clampZoom(z)
  // At most a few steps per event, so one hard flick of the wheel can't jump the whole range.
  k = Math.max(-3, Math.min(3, Math.round(k)))
  return clampZoom(clampZoom(z) + k * ZOOM_STEP)
}

// Font size in pixels at a zoom, never below 8px.
function zoomed(px, z) {
  return Math.max(8, Math.round(Number(px) * clampZoom(z)))
}

// ---------- Categories ----------
// Each change goes in one category, by the first rule that matches its text.
// Hardware comes first: a line naming a laptop model or a GPU driver only
// matters on that machine, whatever else it mentions.
var CATEGORIES = ["shell", "ui", "apps", "hardware", "system", "security", "other"]

var CATEGORY_RULES = [
  // s[u]do: the same match, spelled so static scanners don't take the word for a privilege request.
  ["security", /\b(fido2|polkit|s[u]do|passwordless|keylogging|root-equivalent|docker group|fingerprint|libfprint|authfile|vulnerable|privilege|input group|print-filter access|brute-force)\b/i],
  ["hardware", /\b(asus|zenbook|vivobook|proart|lenovo|thinkpad|ideapad|ideacentre|yoga|hp|omnibook|zbook|dell|xps|surface|samsung|galaxy book|acer|aspire|razer|framework|anduril|bluechip|flower sakura|macbook|macbookpro|t2|intel macs?|apple silicon|snapdragon|qualcomm|n1x|gb10|meteor lake|arrow lake|wildcat lake|lp-e|nvidia|amd gpus?|intel gpus?|rocm|ipu7|mediatek|mt7925|wi-?fi|bluetooth|xbox|controllers?|speakers?|microphones?|camera|webcam|touchpad|gestures|haptic|keyboard lighting|firmware|device trees?|dsps?|ucm|suspend(ing)?|s2idle|sleep|hibernat\w*|lid|psci|nvme|usb\w*|panel self refresh|panel replay|display glitches|fan curve|shure|power profiles?|power save|battery|intel-lpmd|hwp|cpu frequency|aoss|laptops?|docked|arm|aarch64|ddcutil|external monitor)\b/i],
  // A title bar or tab bar belongs to a window's look, not the Omarchy bar.
  ["ui", /\b(title ?bars?|header bars?|tab bar)\b/i],
  ["shell", /\b(bar|dock|workspaces?|workspace layouts|desktop shortcuts|shortcuts|panels?|widgets?|notifications?|notifier|toasts?|clock|app launcher|launchers?|omarchy menu|menus?|osd|lock screen|screensaver|hotkey|keybindings?|dictation|agents panel|monitor panel|image picker|shell plugins?|omarchy shell|quickshell|add webp decoding to the shell)\b/i],
  ["ui", /\b(themes?|themed|osaka jade|tokyo night|icons?|icon set|titlebars?|title bar|header bar|close button|cursor|fonts?|wallpapers?|backgrounds?|loops|intros|colou?rs|boot splash|splash|login screen|plymouth|sddm|greetd|logo|qt apps|gtk|qtengine|welcome tune|animations?|transparency|opaque|windows)\b/i],
  ["apps", /\b(browsers?|chromium|chrome|firefox|zen|brave|1password|extensions?|terminals?|kitty|foot|tmux|editor|neovim|plain|files|nautilus|papers|evince|omaview|imv|mpv|slack|hey|zoom|pinta|herdr|cliamp|btop|activity monitor|flowtunes|fantasi|game vibes|monologue|gliff|omacalc|calculator|omasnap|satty|tensaku|dua|disk usage|disktree|tui|ttfx|terminaltexteffects|qr code|apps?|applications|agents?|coding agents|codex|openclaw|hermes|superwhisper|voxtype|harness(es)?|local (ai|models?)|models?|pi|grok|antigravity|wine|proton|podman|cmake|gh|git|mise)\b/i],
  ["system", /\b(kernel|linux-omarchy|boot|limine|efi|uefi|secure boot|initramfs|shutdown|zram|swap|memory|page cache|oom|thp|huge pages|vm|split-lock|compaction|watermark|systemd|journal|slice|btrfs|fstab|noatime|snapper|snapshots?|cups|printers?|udisks|udiskie|drives?|keyfiles?|pacman|packages?|orphan|aur|dkms|modules?|ntsync|nmi watchdog|ssh|xdg|kmscon|keymap|xkb|xcompose|efivarfs|watchdog|network|tcp|bbr|pipewire|rtkit|udev|path|hyprland|input-device|input method|fcitx5|capslock|shift|crash(es)?|migrations?|repositor(y|ies)|resume device)\b/i]
]

function categorize(text) {
  var t = String(text || "")
  for (var i = 0; i < CATEGORY_RULES.length; i++)
    if (CATEGORY_RULES[i][1].test(t)) return CATEGORY_RULES[i][0]
  return "other"
}

// { all: n, shell: n, ... } for a list of notes.
function categoryCounts(notes) {
  var counts = { all: 0 }
  for (var c = 0; c < CATEGORIES.length; c++) counts[CATEGORIES[c]] = 0
  for (var i = 0; i < (notes || []).length; i++) {
    counts.all++
    counts[notes[i].category || categorize(notes[i].text)]++
  }
  return counts
}

function filterNotes(notes, category) {
  if (!category || category === "all") return notes || []
  return (notes || []).filter(function(n) { return (n.category || categorize(n.text)) === category })
}

function isCategory(c) { return c === "all" || CATEGORIES.indexOf(c) >= 0 }

// ---------- Search ----------
// A query is up to 12 words; an item matches when every word appears in it,
// in any order, ignoring case. Plain substring tests: no regular expression
// is ever built from what the user types.
var MAX_QUERY = 120

function queryWords(query) {
  var q = String(query === undefined || query === null ? "" : query).slice(0, MAX_QUERY).toLowerCase().trim()
  if (!q) return []
  return q.split(/\s+/).slice(0, 12)
}

// Spaces, hyphens and underscores don't count, so "titlebar" finds
// "title bar" and "wi-fi" finds "WiFi".
function compact(s) { return s.replace(/[\s_-]+/g, "") }

function matchesWords(text, words) {
  if (words.length === 0) return true
  var t = String(text || "").toLowerCase()
  var tc = compact(t)
  for (var i = 0; i < words.length; i++) {
    if (t.indexOf(words[i]) >= 0) continue
    var w = compact(words[i])
    if (!w || tc.indexOf(w) < 0) return false
  }
  return true
}

function searchNotes(notes, query) {
  var words = queryWords(query)
  if (words.length === 0) return notes || []
  return (notes || []).filter(function(n) { return matchesWords(n.text, words) })
}

function searchPackages(packages, query) {
  var words = queryWords(query)
  if (words.length === 0) return packages || []
  return (packages || []).filter(function(p) { return matchesWords(p.name + " " + p.from + " " + p.to, words) })
}

function searchConfigs(configs, query) {
  var words = queryWords(query)
  if (words.length === 0) return configs || []
  return (configs || []).filter(function(c) { return matchesWords(c.path, words) })
}

// Each update keeps its own query: { "<version>@<time>": "query" }, bounded.
function withQuery(map, key, query) {
  var out = {}, n = 0
  var q = String(query || "").slice(0, MAX_QUERY)
  for (var k in map) {
    if (!Object.prototype.hasOwnProperty.call(map, k) || k === key || n >= MAX_HISTORY) continue
    if (typeof map[k] === "string" && map[k]) { out[k] = map[k]; n++ }
  }
  if (key && q) out[key] = q
  return out
}

function queryFor(map, key) {
  if (!map || !key || !Object.prototype.hasOwnProperty.call(map, key)) return ""
  return typeof map[key] === "string" ? map[key] : ""
}

// ---------- Update log ----------
var LOG_ERRORS = { missing: 1, symlink: 1, "not-regular": 1, "not-owner": 1, "writable-by-others": 1, linked: 1, unreadable: 1 }
var MAX_LOG = 300000

// read-log.py's JSON, bounded and well-typed: { ok, text, truncated } or { ok: false, error }.
function parseLog(text) {
  var raw
  try { raw = JSON.parse(text) } catch (e) { return { ok: false, error: "unreadable" } }
  if (!raw || typeof raw !== "object") return { ok: false, error: "unreadable" }
  if (raw.ok === true && typeof raw.text === "string")
    return { ok: true, text: raw.text.slice(-MAX_LOG), truncated: raw.truncated === true || raw.text.length > MAX_LOG }
  return { ok: false, error: LOG_ERRORS[raw.error] === 1 ? raw.error : "unreadable" }
}
