.pragma library

// Pure helpers for What Changed, kept out of QML so tests can run them in node.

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

// Turn the collector's JSON text into a bounded, well-typed report, or null.
function parse(text) {
  var raw
  try { raw = JSON.parse(text) } catch (e) { return null }
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) return null
  var url = str(raw.notesUrl, 200)
  if (!/^https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\/releases\/tag\/v[0-9A-Za-z._-]+$/.test(url)) url = ""
  return {
    version: str(raw.version, 40),
    from: str(raw.from, 40),
    to: str(raw.to, 40),
    updatedAt: num(raw.updatedAt),
    notesUrl: url,
    pending: num(raw.pending),
    updateLog: isPath(raw.updateLog) ? str(raw.updateLog, 300) : "",
    configDir: isPath(raw.configDir) ? str(raw.configDir, 300) : "",
    packages: list(raw.packages, function(p) {
      var name = str(p.name, 80)
      return /^omarchy-[A-Za-z0-9_.+-]+$/.test(name) ? { name: name, from: str(p.from, 40), to: str(p.to, 40) } : null
    }),
    // Newest first: what landed last is what people are most likely asking about.
    notes: list(raw.notes, function(n) {
      var text = str(n.text).trim()
      return text ? { id: str(n.id, 20), text: text } : null
    }).reverse(),
    configs: list(raw.configs, function(c) {
      if (!isPath(c.path) || !isPath(c.backup)) return null
      return { path: str(c.path), backup: str(c.backup), time: num(c.time), kind: c.kind === "replaced" ? "replaced" : "backedUp" }
    })
  }
}

// Identifies one update, so a reinstall of the same version on another day still counts.
function updateKey(report) {
  if (!report || !report.to || !report.updatedAt) return ""
  return report.to + "@" + report.updatedAt
}

// Whether the badge should show. seenKey is null when nothing was ever saved
// (first run): then only an update from the last week counts as new.
function isUnseen(report, seenKey, nowMs) {
  var key = updateKey(report)
  if (!key) return false
  if (seenKey === null || seenKey === undefined) {
    return (nowMs / 1000) - report.updatedAt < FIRST_RUN_DAYS * 86400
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
var DIFF_SCRIPT = 'printf "\\e[1m%s\\e[0m\\n  old: %s\\n  new: %s\\n\\n" "What Changed" "$1" "$2"; ' +
  'if command -v delta >/dev/null; then diff -u "$1" "$2" | delta --paging=always; ' +
  'else diff -u --color=always "$1" "$2" | less -R; fi'

function compareArgv(config) {
  return ["xdg-terminal-exec", "--app-id=org.omarchy.terminal", "--title=What Changed", "-e",
          "bash", "-c", DIFF_SCRIPT, "what-changed", config.backup, config.path]
}
