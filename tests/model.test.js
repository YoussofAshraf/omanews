// Run: node tests/model.test.js
const fs = require("fs")
const src = fs.readFileSync(__dirname + "/../Model.js", "utf8").replace(".pragma library", "")
const M = {}
new Function("exports", src + "\nObject.assign(exports,{parse,parseStored,mergeHistory,sameHistory,updateKey,isUnseen,shortPath,dirOf,compareArgv,DIFF_SCRIPT,clampZoom,stepZoom,zoomed,ZOOM_MIN,ZOOM_MAX,categorize,categoryCounts,filterNotes,isCategory,CATEGORIES,queryWords,searchNotes,searchPackages,searchConfigs,withQuery,queryFor,MAX_QUERY,parseLog})")(M)

const ev = {
  kind: "upgraded", from: "4.5.0", to: "4.6.0", updatedAt: 1796549455,
  notesUrl: "https://github.com/omacom/omarchy/releases/tag/v4.6.0",
  packages: [{ name: "omarchy-settings", from: "4.5.0", to: "4.6.0" }, { name: "evil; rm -rf ~", from: "1", to: "2" }],
  notes: [{ id: "1", text: "First" }, { id: "2", text: "Second" }, { id: "3", text: "  " }],
  configs: [
    { path: "/home/u/.config/hypr/monitors.lua", backup: "/home/u/.config/hypr/monitors.lua.bak.1796549638", time: 1796549638, kind: "replaced" },
    { path: "relative/path", backup: "/x", kind: "replaced" }
  ]
}
const older = { kind: "upgraded", from: "4.0.2", to: "4.5.0", updatedAt: 1795400000, notes: [{ id: "0", text: "Older" }] }
const install = { kind: "installed", from: "", to: "4.0.2", updatedAt: 1795410000 }
const doc = (h, extra) => JSON.stringify(Object.assign({ version: "4.6.0", pending: 0, hasUpdateLog: false, configDir: "/home/u/.config", history: h }, extra || {}))
const rep = M.parse(doc([ev, older, install]))
const r = rep.history[0]
const one = (e) => M.parse(doc([Object.assign({}, ev, e)])).history[0]
const markup = one({ notes: [{ id: "9", text: '<img src="https://example.invalid/t">' }] })
const long = one({ notes: Array.from({ length: 1000 }, (_, i) => ({ id: String(i), text: "x".repeat(1000) })) })
const argv = M.compareArgv({ path: "/h/.config/a$(id)", backup: "/h/.config/a$(id).bak.1" })
const day = 86400 * 1000
const now = 1796549455 * 1000

if (one({ commit: "1ec1e87" }).commit !== "1ec1e87" || one({ commit: "<b>x" }).commit !== "") throw new Error("commit is not validated")

// History round trip through the state file keeps order and content.
const saved = JSON.parse(JSON.stringify(rep.history))
const restored = M.parseStored(saved)
// The log rotated: only 4.6.0 is left; 4.5.0 and the install come from storage.
const merged = M.mergeHistory(M.parse(doc([ev])).history, restored)
const dupes = M.parse(doc([ev, ev, older]))
const many = M.parseStored(Array.from({ length: 80 }, (_, i) => Object.assign({}, older, { updatedAt: 1795000000 + i })))

const cases = [
  ["garbage -> null", M.parse("not json") === null],
  ["array -> null", M.parse("[]") === null],
  ["history in order", rep.history.map(e => e.to).join() === "4.6.0,4.5.0,4.0.2"],
  ["kinds kept", rep.history[2].kind === "installed"],
  ["unknown kind -> upgraded", one({ kind: "<b>x</b>" }).kind === "upgraded"],
  ["entry without version dropped", M.parse(doc([{ updatedAt: 5 }, ev])).history.length === 1],
  ["duplicate versions dropped", dupes.history.length === 2],
  ["notes newest first, blanks dropped", r.notes.length === 2 && r.notes[0].text === "Second"],
  ["non-omarchy package names dropped", r.packages.length === 1],
  ["relative config paths dropped", r.configs.length === 1],
  ["markup kept as literal text", markup.notes[0].text === '<img src="https://example.invalid/t">'],
  ["non-https url dropped", one({ notesUrl: "javascript:alert(1)" }).notesUrl === ""],
  ["non-github url dropped", one({ notesUrl: "https://evil.example/releases/tag/v1" }).notesUrl === ""],
  ["list and text lengths bounded", long.notes.length === 400 && long.notes[0].text.length === 300],
  ["history length bounded", many.length === 50],
  ["control chars stripped", one({ to: "4.6\n0" }).to === "4.6 0"],
  ["stored history round-trips", M.sameHistory(restored, rep.history)],
  ["merge keeps rotated-out versions", merged.map(e => e.to).join() === "4.6.0,4.5.0,4.0.2"],
  ["merge keeps stored notes order", merged[0].notes[0].text === "Second"],
  ["merge prefers fresh entry", M.mergeHistory([Object.assign({}, r, { notes: [] })], restored)[0].notes.length === 0],
  ["stored garbage ignored", M.parseStored("nope").length === 0 && M.parseStored([null, 3, "x"]).length === 0],
  ["update key", M.updateKey(r) === "4.6.0@1796549455"],
  ["no update -> no key", M.updateKey(null) === ""],
  ["first run, recent update -> unseen", M.isUnseen(r, null, now + day) === true],
  ["first run, old update -> seen", M.isUnseen(r, null, now + 30 * day) === false],
  ["seen key matches -> seen", M.isUnseen(r, "4.6.0@1796549455", now) === false],
  ["older seen key -> unseen", M.isUnseen(r, "4.5.0@1790000000", now) === true],
  ["no update never badges", M.isUnseen(null, null, now) === false],
  ["shortPath", M.shortPath("/home/u/.config/hypr/x.lua", "/home/u/.config") === "hypr/x.lua"],
  ["shortPath outside", M.shortPath("/etc/x", "/home/u/.config") === "/etc/x"],
  ["dirOf", M.dirOf("/a/b/c.bak.1") === "/a/b"],
  ["zoom default for garbage", [undefined, null, "x", NaN, Infinity, -1, 0].every(v => M.clampZoom(v) === 1)],
  ["zoom clamped", M.clampZoom(99) === M.ZOOM_MAX && M.clampZoom(0.01) === M.ZOOM_MIN],
  ["zoom snaps to 5%", M.clampZoom(1.234) === 1.25],
  ["zoom steps", M.stepZoom(1, 1) === 1.1 && M.stepZoom(1, -1) === 0.9],
  ["zoom never passes bounds", M.stepZoom(M.ZOOM_MAX, 1) === M.ZOOM_MAX && M.stepZoom(M.ZOOM_MIN, -1) === M.ZOOM_MIN],
  ["huge step is capped", M.stepZoom(1, 1000) === 1.3 && M.stepZoom(1, NaN) === 1],
  ["100 steps in and out stay exact", (() => { let z = 1; for (let i = 0; i < 100; i++) z = M.stepZoom(z, 1); for (let i = 0; i < 100; i++) z = M.stepZoom(z, -1); return z === M.ZOOM_MIN })()],
  ["zoomed font", M.zoomed(12, 1.5) === 18 && M.zoomed(10, "x") === 10 && M.zoomed(4, 0.7) === 8],
  ["cat: shell", ["Move the dock to the right when the bar is at the bottom", "Add the keyboard layout widget to the bar", "Add Terminal and Browser to the app launcher"].every(t => M.categorize(t) === "shell")],
  ["cat: title bar is look, not the bar", M.categorize("Start Chromium browsers that have no profile yet on the system title bar") === "ui"],
  ["cat: ui", ["Draw Omarchy's own app icons in the current theme's colors", "Replace Plymouth with the Omarchy boot splash, and SDDM with greetd's login screen"].every(t => M.categorize(t) === "ui")],
  ["cat: apps", ["Replace Nautilus with Files as the file manager", "Replace imv and mpv with Omaview"].every(t => M.categorize(t) === "apps")],
  ["cat: hardware wins over app words", M.categorize("Enable Apple Silicon GPU support in btop") === "hardware" && M.categorize("Give the ASUS Zenbook A16 (UX3607OA) working speakers") === "hardware"],
  ["cat: system", ["Switch Btrfs fstab mounts to noatime and compress=zstd:1", "Tune zram and reclaim for 8 GiB machines"].every(t => M.categorize(t) === "system")],
  ["cat: security", M.categorize("Remove legacy temporary passwordless sudo grants") === "security"],
  ["cat: PipeWire plugins are not shell", M.categorize("Install PipeWire's JACK and GStreamer plugins on ARM") !== "shell"],
  ["cat: unknown -> other", M.categorize("Frobnicate the quux") === "other" && M.categorize(null) === "other"],
  ["parse tags notes", r.notes.every(n => M.isCategory(n.category))],
  ["counts add up", (() => { const c = M.categoryCounts(r.notes.concat([{ text: "Move the dock" }])); return c.all === 3 && M.CATEGORIES.reduce((a, k) => a + c[k], 0) === 3 && c.shell === 1 })()],
  ["filter", M.filterNotes([{ text: "Move the dock" }, { text: "Tune zram" }], "shell").length === 1 && M.filterNotes([{ text: "x" }], "all").length === 1 && M.filterNotes(null, "ui").length === 0],
  ["isCategory rejects junk", M.isCategory("shell") && M.isCategory("all") && !M.isCategory("__proto__") && !M.isCategory("toString")],
  ["search: empty query keeps all", M.searchNotes(r.notes, "").length === 2 && M.searchNotes(r.notes, "   ").length === 2 && M.searchNotes(r.notes, null).length === 2],
  ["search: case-insensitive", M.searchNotes([{ text: "Move the Dock" }], "dock").length === 1],
  ["search: every word, any order", M.searchNotes([{ text: "Move the dock to the right" }, { text: "Move the bar" }], "right move").length === 1],
  ["search: spelling of spaces and hyphens", M.searchNotes([{ text: "Use the system title bar" }], "titlebar").length === 1 && M.searchNotes([{ text: "Enable WiFi power save" }], "wi-fi").length === 1 && M.searchNotes([{ text: "x" }], "-").length === 0],
  ["search: no match", M.searchNotes([{ text: "Move the dock" }], "zram").length === 0],
  ["search: regex characters are literal", M.searchNotes([{ text: "Tune zram (8 GiB)" }, { text: "a.b" }], "(8").length === 1 && M.searchNotes([{ text: "axb" }], "a.b").length === 0 && M.searchNotes([{ text: "x" }], "[").length === 0],
  ["search: markup is just text", M.searchNotes([{ text: '<b>bold</b>' }], "<b>").length === 1],
  ["search: query bounded", M.queryWords("x".repeat(5000))[0].length === M.MAX_QUERY && M.queryWords(Array(50).fill("a").join(" ")).length === 12],
  ["search: packages and configs", M.searchPackages(r.packages, "settings").length === 1 && M.searchPackages(r.packages, "4.6").length === 1 && M.searchConfigs(r.configs, "monitors").length === 1 && M.searchConfigs(r.configs, "kitty").length === 0],
  ["queries per update", (() => { let m = M.withQuery({}, "a@1", "dock"); m = M.withQuery(m, "b@2", "zram"); return M.queryFor(m, "a@1") === "dock" && M.queryFor(m, "b@2") === "zram" })()],
  ["clearing a query drops it", !("a@1" in M.withQuery({ "a@1": "dock" }, "a@1", ""))],
  ["queries ignore proto keys", M.queryFor({}, "__proto__") === "" && M.queryFor({}, "toString") === "" && M.queryFor(M.withQuery({}, "__proto__", "x"), "constructor") === ""],
  ["queries bounded", Object.keys(Array.from({ length: 80 }).reduce((m, _, i) => M.withQuery(m, "k" + i, "q"), {})).length <= 51],
  ["log flag only from a real true", M.parse(doc([], { hasUpdateLog: "yes" })).hasUpdateLog === false && M.parse(doc([], { hasUpdateLog: true })).hasUpdateLog === true],
  ["no log path accepted from data", !("updateLog" in M.parse(doc([], { updateLog: "/tmp/evil" })))],
  ["parseLog ok", (() => { const l = M.parseLog('{"ok":true,"text":"hi","truncated":false}'); return l.ok && l.text === "hi" && !l.truncated })()],
  ["parseLog errors whitelisted", M.parseLog('{"ok":false,"error":"symlink"}').error === "symlink" && M.parseLog('{"ok":false,"error":"<b>x</b>"}').error === "unreadable"],
  ["parseLog garbage", M.parseLog("nope").ok === false && M.parseLog("null").ok === false && M.parseLog('{"ok":true,"text":5}').ok === false],
  ["parseLog bounded", M.parseLog(JSON.stringify({ ok: true, text: "x".repeat(400000) })).text.length === 300000],
  ["compare passes paths as args, not script", argv.slice(-2).join("|") === "/h/.config/a$(id).bak.1|/h/.config/a$(id)" && !M.DIFF_SCRIPT.includes("$(id)")],
]
let failed = 0
for (const [name, ok] of cases) { if (!ok) failed++; console.log((ok ? "ok   " : "FAIL ") + name) }
process.exit(failed ? 1 : 0)
