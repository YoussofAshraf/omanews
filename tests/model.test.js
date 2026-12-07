// Run: node tests/model.test.js
const fs = require("fs")
const src = fs.readFileSync(__dirname + "/../Model.js", "utf8").replace(".pragma library", "")
const M = {}
new Function("exports", src + "\nObject.assign(exports,{parse,updateKey,isUnseen,shortPath,dirOf,compareArgv,DIFF_SCRIPT})")(M)

const base = {
  version: "4.6.0-1", from: "4.5.0", to: "4.6.0", updatedAt: 1796549455,
  notesUrl: "https://github.com/omacom/omarchy/releases/tag/v4.6.0",
  pending: 0, updateLog: "", configDir: "/home/u/.config",
  packages: [{ name: "omarchy-settings", from: "4.5.0", to: "4.6.0" }, { name: "evil; rm -rf ~", from: "1", to: "2" }],
  notes: [{ id: "1", text: "First" }, { id: "2", text: "Second" }, { id: "3", text: "  " }],
  configs: [
    { path: "/home/u/.config/hypr/monitors.lua", backup: "/home/u/.config/hypr/monitors.lua.bak.1796549638", time: 1796549638, kind: "replaced" },
    { path: "relative/path", backup: "/x", kind: "replaced" }
  ]
}
const r = M.parse(JSON.stringify(base))
const markup = M.parse(JSON.stringify(Object.assign({}, base, { notes: [{ id: "9", text: '<img src="https://example.invalid/t">' }] })))
const badUrl = M.parse(JSON.stringify(Object.assign({}, base, { notesUrl: "javascript:alert(1)" })))
const evilUrl = M.parse(JSON.stringify(Object.assign({}, base, { notesUrl: "https://evil.example/releases/tag/v1" })))
const long = M.parse(JSON.stringify(Object.assign({}, base, { notes: Array.from({ length: 1000 }, (_, i) => ({ id: String(i), text: "x".repeat(1000) })) })))
const argv = M.compareArgv({ path: "/h/.config/a$(id)", backup: "/h/.config/a$(id).bak.1" })
const day = 86400 * 1000
const now = 1796549455 * 1000

const cases = [
  ["garbage -> null", M.parse("not json") === null],
  ["array -> null", M.parse("[]") === null],
  ["parses version", r.to === "4.6.0" && r.from === "4.5.0"],
  ["notes newest first, blanks dropped", r.notes.length === 2 && r.notes[0].text === "Second"],
  ["non-omarchy package names dropped", r.packages.length === 1],
  ["relative config paths dropped", r.configs.length === 1],
  ["markup kept as literal text", markup.notes[0].text === '<img src="https://example.invalid/t">'],
  ["non-https url dropped", badUrl.notesUrl === ""],
  ["non-github url dropped", evilUrl.notesUrl === ""],
  ["list and text lengths bounded", long.notes.length === 400 && long.notes[0].text.length === 300],
  ["control chars stripped", M.parse(JSON.stringify(Object.assign({}, base, { to: "4.6\n0" }))).to === "4.6 0"],
  ["update key", M.updateKey(r) === "4.6.0@1796549455"],
  ["no update -> no key", M.updateKey(M.parse("{}")) === ""],
  ["first run, recent update -> unseen", M.isUnseen(r, null, now + day) === true],
  ["first run, old update -> seen", M.isUnseen(r, null, now + 30 * day) === false],
  ["seen key matches -> seen", M.isUnseen(r, "4.6.0@1796549455", now) === false],
  ["older seen key -> unseen", M.isUnseen(r, "4.5.0@1790000000", now) === true],
  ["no update never badges", M.isUnseen(M.parse("{}"), null, now) === false],
  ["shortPath", M.shortPath("/home/u/.config/hypr/x.lua", "/home/u/.config") === "hypr/x.lua"],
  ["shortPath outside", M.shortPath("/etc/x", "/home/u/.config") === "/etc/x"],
  ["dirOf", M.dirOf("/a/b/c.bak.1") === "/a/b"],
  ["compare passes paths as args, not script", argv.slice(-2).join("|") === "/h/.config/a$(id).bak.1|/h/.config/a$(id)" && !M.DIFF_SCRIPT.includes("$(id)")],
]
let failed = 0
for (const [name, ok] of cases) { if (!ok) failed++; console.log((ok ? "ok   " : "FAIL ") + name) }
process.exit(failed ? 1 : 0)
