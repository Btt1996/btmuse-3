<p align="center"><img src="https://raw.githubusercontent.com/Btt1996/bt-design/main/assets/icons/btmus-deep-sea.svg" alt="Btmus icon" width="128" /></p>

# Btmus by Taboubi Ahmed

**Btmus** is a free offline music player for iPhone and Android. No account,
no login, no subscription. Your music stays on your phone.
Bundle/package: `com.ahmed.btmu`.

**Support Btmus:** Btmus is free. If it is useful to you, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).

## Current release: Btmus 3.2 — Noir Salon (3.2.0+34)

- **Noir Salon design:** obsidian, plum and gold, serif typography, real
  artwork and glass surfaces, with Sharbon the cat and four tabs: Home,
  Library, Connect, Import.
- **Predictable bar:** it expands when you scroll and folds exactly 500 ms
  after scrolling stops. No random timers.
- **Import, cleaned:** five honest options — Files, Telegram, Playlist match,
  My own video, and Phone transfer. Playlist match finds tracks you already
  own and lists what is missing; it does not rip streaming catalogs.
- **Btmus Connect:** with the same permanent ID on the same Wi-Fi, browse and
  search the other phone's library, play a song on the other phone, and
  transfer music directly phone to phone with consent, deduplication and resume.
- **Android fixes:** Telegram import bridge, no iOS wording in the Android
  app, and earphone controls: 1 press play/pause, 2 presses next,
  3 presses +30 seconds.
- Video, Smart Remix, lyrics, 100–300% Boost with limiter, themes and the
  offline library remain.

Verification: 387/387 Flutter tests, CI iOS build, and CI Android build with
emulator launch, Noir Salon render and over-install checks.

### Honest limits

Connect is same Wi-Fi only in 3.2; internet Connect is not included. The iOS
IPA is unsigned, for sideloading. The Android APK is debug-signed with a
throwaway CI key because the permanent signing key is not set yet, so it may
refuse to install over an older Btmus, and uninstalling first deletes that
app's library. Real iPhone-to-Android Connect, Wi-Fi drop during transfer,
earphones and real Android Telegram still need device testing.

## Releases

- **[Btmus 3.2 — Noir Salon](https://github.com/Btt1996/btmuse-3/releases/tag/v3.2.0) — Latest.** Noir Salon, cleaned imports, Connect library and phone-to-phone transfer.
- **[Btmus 3.1](https://github.com/Btt1996/btmuse-3/releases/tag/v3.1.0).** Redesign, folding bar, same-Wi-Fi Connect playback control and video.
- **[Btmus 3.0.5](https://github.com/Btt1996/btmuse-3/releases/tag/v3.0.5).** Offline player with the Android white-screen startup fix, verified on a real Galaxy A30.

Code lives on the version branches (`v3.2`, `v3.1`, `android/v3.0.5-apk`);
the canonical app is `flutter_app/` there. This `main` branch is the project
front page.

## Earlier look (3.0.5)

![Btmus 3.0.5 Music Library, Now Playing and Settings](docs/images/btmus-screens.jpg)

*3.0.5 screens, kept for history. 3.2 uses the Noir Salon design above.*

## Support

Btmus is free, with no account and no subscription in the app. If you would
like to help keep it being built, [support Taboubi Ahmed on Patreon](https://www.patreon.com/c/AhmedTaboubi).
