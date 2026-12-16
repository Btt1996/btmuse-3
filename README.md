# Btmus by Taboubi Ahmed

<img src="flutter_app/assets/images/app_logo.png" alt="Btmus logo" width="120">

**Btmus** is a free offline music player for iPhone and Android. No account,
no login, no subscription. Your music stays on your phone.
Bundle/package: `com.ahmed.btmu`.

**Support Btmus:** Btmus is free. If it is useful to you, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).

> Newer releases exist: [Btmus 3.2 — Noir Salon](https://github.com/Btt1996/btmuse-3/releases/tag/v3.2.0) and [Btmus 3.1](https://github.com/Btt1996/btmuse-3/releases/tag/v3.1.0).

## Btmus 3.0.5

**Download:** https://github.com/Btt1996/btmuse-3/releases/tag/v3.0.5

- Offline library with playlists, Up Next queue, search and a storage dashboard.
- Import from local files and Telegram, plus the experimental Import Center
  of that version.
- Smart Remix crossfade, synced lyrics, and Sharbon the cat as the progress cursor.
- Audio engine: 100–300% volume Boost, soft-knee peak limiter, normalization and EQ.
- Three themes (Signature, Mono, Aurora), custom font import, Siri commands on iOS.
- SHA-256 deduplication and backup/restore of library metadata and playlists.

## Downloads

- **iOS:** unsigned IPA 3.0.5 build 31, for sideloading.
- **Android:** APK 3.0.5+32 with the white-screen startup fix, verified on an
  Android 11 emulator and a real Galaxy A30.

## Honest limits

The Android APK is debug-signed, so Android may ask you to uninstall a
differently signed older Btmus first. Some experimental import providers in
this version were unreliable and were removed in 3.2. Playback and importing
were not fully device-tested in this release.

## Development

The canonical app is `flutter_app/` (Flutter, Riverpod, `just_audio` +
`audio_service`, SQLite). Older React/Capacitor code in this repo is a
reference implementation, not a second app to ship.

```bash
cd flutter_app
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

No credentials belong in the repo.

## Support

Btmus is free, with no account and no subscription in the app. If you would
like to help keep it being built, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).
