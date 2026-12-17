# Btmus by Taboubi Ahmed

<img src="flutter_app/assets/images/app_logo.png" alt="Btmus logo" width="120">

**Btmus** is a free offline music player for iPhone and Android. No account,
no login, no subscription. Your music stays on your phone.
Bundle/package: `com.ahmed.btmu`.

**Support Btmus:** Btmus is free. If it is useful to you, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).

## Btmus 4.0 — BT rebrand (4.0.0+35, branch v4.0)

Full official BT identity: btbg55 living sea, btsansfont, opening glide
lockup, Charbon free in the app, 12 changeable icons (6 dark, 6 bright)
with a system dark/bright default. New: music provider extension,
playlist file/link (M3U/M3U8, live play, download if not live), scan
data of song (real cover embedded in the file), import settings
(major modifications from a GitHub repo or zip, sandboxed), and one
`.btmu` backup file with all your songs for iCloud Drive / Google Drive.
No Noir Salon, no Spotify, no SoundCloud.

## Previous release: Btmus 3.2 — Noir Salon (3.2.0+34)

**Download:** https://github.com/Btt1996/btmuse-3/releases/tag/v3.2.0

- **Noir Salon design:** obsidian, plum and gold, serif typography, real
  artwork and glass surfaces, with Sharbon the cat and four tabs: Home,
  Library, Connect, Import.
- **Predictable bar:** it expands when you scroll and folds exactly 500 ms
  after scrolling stops. No random timers.
- **Import, cleaned:** five honest options — Files, Telegram, Playlist match,
  My own video, and Phone transfer. Dead X1/X2, SoundCloud, VK, Shazam,
  provider, key and API options are gone. Playlist match finds tracks you
  already own and lists what is missing; it does not rip streaming catalogs.
- **Connect library and transfer:** with the same permanent ID on the same
  Wi-Fi, browse and search the other phone's library, play a song on the
  other phone, and transfer music directly phone to phone with consent,
  deduplication and resume.
- **Android fixes:** Telegram import bridge built for Android, no iOS wording
  in the Android app, and earphone controls: 1 press play/pause, 2 presses
  next, 3 presses +30 seconds.
- Video, Smart Remix, lyrics, 100–300% Boost with limiter, themes and the
  offline library remain.

## Downloads

- **iOS:** unsigned IPA 3.2.0 build 34, for sideloading. CI analyzer and tests green.
- **Android:** APK 3.2.0+34. CI tests, emulator launch, Noir Salon render and over-install verified.

## Honest limits

Connect is same Wi-Fi only in this build; internet Connect is not included.
The Android APK is debug-signed with a throwaway CI key because the permanent
signing key is not set yet, so it may refuse to install over an older Btmus
and uninstalling first deletes that app's library. Real iPhone-to-Android
Connect, Wi-Fi drop during transfer, earphones and real Android Telegram
still need device testing.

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

387/387 tests passed for 3.2. CI builds the unsigned IPA and the Android APK
with an emulator render check. No credentials belong in the repo.

## Support

Btmus is free, with no account and no subscription in the app. If you would
like to help keep it being built, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).
