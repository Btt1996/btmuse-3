# Btmus mods — Import settings author guide

A mod is a zip (or GitHub repo) with `manifest.json` at the root.
Users install it from Settings → Import settings, see your name,
version, changes, permissions and network hosts, and confirm first.

## Manifest
```json
{
  "btmusMod": 1,
  "id": "com.example.mymod",
  "name": "My Mod", "author": "You", "version": "1.0.0",
  "description": "What it changes.",
  "layer": "A",
  "btmus": {"min": "4.0.0", "max": null},
  "permissions": ["ui.theme"],
  "hosts": [],
  "modules": [{"type": "theme", "file": "theme.json"}],
  "scripts": []
}
```
Permissions: `network` (needs `hosts`), `library.read`, `downloads`,
`providers.add`, `ui.screens`, `ui.theme`, `storage`, `player`.
Unknown permissions refuse install. No native/executable files,
no symlinks, no path traversal, max 100MB / 2000 files.

## Layer A — declarative (major, no code)
- `theme`/`sea`: `{"pages":{"home":{"dominant":"#2A7CA5","accent":"#E0704F"}}}` — sea dominants per page, contrast-guarded.
- `provider`/`source`: a Btmus Provider Protocol manifest + `baseUrl` → new import source.
- `screen`: blocks `hero|text|row|list|button|search` composed into a Btmus screen.
- `strings`: key → text overrides. `font`: recorded for font import.

## Layer B — sandboxed scripts (major modifications)
`"layer":"AB"`, scripts with hooks (`onImport`, `onSearch`).
Scripts run in QuickJS on device (deterministic mini interpreter
elsewhere) with only `btmus.*` in scope:
`btmus.library.list/search` (metadata), `btmus.storage.get/set`
(own namespace, 256KB), `btmus.http.get` and
`btmus.downloads.enqueue` (declared hosts only, through Btmus),
`btmus.ui.registerScreen`. No filesystem, no tokens/passwords, no
other mods, no eval of remote code. 2s / step quota per call.
A crashing mod auto-disables; safe mode disables all mods.

## Honest boundary
Flutter AOT cannot load new Dart/native code at runtime, and App
Store guideline 2.5.2 bars feature-changing downloaded code in App
Store builds. Btmus ships via GitHub/sideload, where Layer B runs.
A full Btmus fork is a new app: build and install its IPA/APK.

Examples: `docs/examples/mods/` (theme, provider, scripted import).

## Charbon module (2026-12-18)
Permission `ui.charbon`, module `{"type":"charbon","file":"charbon.json"}`:
```json
{"sizeScale":1.2,"playFrequency":2,
 "weights":{"roll":5,"hang":1},
 "animations":["hang","peek","jump","stretch","scratch","pounce",
               "roll","sitTail","lookAround","shake","happyHop"]}
```
`sizeScale` clamps 0.6–1.6, `playFrequency` 0.25–4 (2 = play twice as
often), weights 0–20, unknown animation names dropped. Omitting
`animations` enables all. Disabling/removing the mod (or safe mode)
restores built-in defaults exactly. Charbon's silhouette is the brand
cat — mods tune behaviour, they do not redraw him.
