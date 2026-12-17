# Btmus Provider Protocol v1

A music provider is any HTTPS service a user connects by pasting its
link into Btmus → Import → Music provider. Once connected it stays
in Btmus as an extension. No account with Btmus, no API key from us.

## Manifest (recommended)

Serve this at `GET {your-base}/btmus/provider.json`:

```json
{
  "btmusProvider": 1,
  "id": "example-provider",
  "name": "Example",
  "mode": "search",
  "search":  { "path": "/search?q={query}&page={page}" },
  "files":   { "path": "/files" },
  "resolve": { "path": "/resolve", "method": "POST",
               "body": { "url": "{url}" } },
  "auth":    { "type": "none", "label": "Your token" },
  "hosts":   ["cdn.example.com"]
}
```

Modes (user never picks; Btmus detects):

1. `"search"` — Btmus shows a search bar, calls `search.path`
   (`{query}`, `{page}` substituted, URL-encoded).
2. `"files"` — Btmus calls `files.path` and shows the file list
   directly.
3. `"link"` — Btmus asks the user for a second link (for example a
   playlist), then calls `resolve` (POST JSON body with `{url}`
   substituted, or GET if `method` is `GET` / path contains
   `{url}`). Optional `"linkPrompt"` customises the ask.

`auth.type`: `none`, `token` (sent as `Authorization: Bearer …`) or
`basic` (credential is `user:password`). The user enters it once;
Btmus stores it in secure storage on the phone and sends it **only**
to your base host and hosts you declare in `hosts`.

`hosts`: extra hosts your download URLs may use. A download from an
undeclared host asks the user for permission first.

## Item list response

`search`, `files` and `resolve` all return:

```json
{
  "items": [
    {
      "id": "song-1",
      "title": "Midnight Sea",
      "artist": "Charbon",
      "album": "Sea Songs",
      "durationSeconds": 213,
      "format": "mp3",
      "downloadUrl": "https://cdn.example.com/midnight.mp3",
      "artworkUrl": "https://cdn.example.com/midnight.jpg",
      "sizeBytes": 5242880
    }
  ],
  "nextPage": null
}
```

Only `title` and `downloadUrl` are required. Relative URLs resolve
against the response URL. Max 500 items per response; use
`nextPage` for more. Private/local (LAN) URLs are rejected.

## No manifest? Still works

If `{base}/btmus/provider.json` is absent, Btmus inspects the link
itself (bounded, by content — never by name):

- JSON item list (`{ "items": [...] }` or a bare array) → file list.
- An M3U/M3U8 body → file list from its entries.
- An HTML index page → audio links (`mp3/m4a/aac/flac/wav/ogg/opus`)
  become the file list.
- `{ "needsUrl": true, "prompt": "…" }` → Btmus asks for a second
  link and POSTs `{ "url": "…" }` back to the same link.
- Anything else → Btmus shows what it found and asks the user which
  mode to use, with default endpoints (`/search?q=…`, the link
  itself, `/resolve`).

Downloads go through Btmus's library import with SHA-256
deduplication: downloading the same song twice says "already in
library" instead of duplicating it.
