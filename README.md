# Btmus by Taboubi Ahmed

<img src="flutter_app/assets/images/app_logo.png" alt="Btmus logo" width="120">

**Btmus** is a free offline music player for iPhone and Android. No account,
no login, no subscription. Bundle/package: `com.ahmed.btmu`.

**Support Btmus:** Btmus is free. If it is useful to you, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).

> A newer release exists: [Btmus 3.2 — Noir Salon](https://github.com/Btt1996/btmuse-3/releases/tag/v3.2.0).

## Btmus 3.1 (3.1.0+33)

**Download:** https://github.com/Btt1996/btmuse-3/releases/tag/v3.1.0

- A redesigned premium dark look in the same Btmus identity, with Sharbon
  the cat and the BT gradient.
- A lower navigation bar that appears while scrolling, folds into one circle
  when scrolling stops, and returns with a tap.
- **Btmus Connect:** enter the same permanent ID on two phones and, on the
  same Wi-Fi, they find each other directly with no server. Control the other
  phone's playback: play, pause, next, previous, seek, shuffle, repeat and Boost.
- Video playback for MP4, MOV and M4V, kept apart from the music library.
- Everything from 3.0.5: offline library, Telegram and file import, Smart
  Remix, lyrics, 100–300% Boost with limiter, themes and deduplication.

## Downloads

- **iOS:** unsigned IPA 3.1.0 build 33, for sideloading.
- **Android:** APK 3.1.0+33, CI emulator launch and render verified.

## Honest limits

Internet Connect was designed but is not in this build; Connect is same
Wi-Fi only. The Android APK is debug-signed and may not install over a
differently signed Btmus. Real two-phone and iPhone locked-playing tests were
still pending, and 3.2 later fixed the bar timing, dead imports and Android
Telegram.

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

420/420 tests passed for 3.1. CI builds the unsigned IPA and the Android APK
with an emulator render check. No credentials belong in the repo.

## Support

Btmus is free, with no account and no subscription in the app. If you would
like to help keep it being built, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).
