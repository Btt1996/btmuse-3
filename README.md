# Btmus by Taboubi Ahmed

![Btmus 3.0.5 — Your music. Offline. Totally free.](docs/images/btmus-hero.jpg)

Btmus (btmu) is an offline-first music player for iPhone and Android, by
Ahmed Taboubi. Bundle/package: `com.ahmed.btmu`. No account, no login.

## Current release: Btmus 3.1 (3.1.0+33)

- **Download 3.1:** https://github.com/Btt1996/btmuse-3/releases/tag/v3.1.0
- **Previous release, 3.0.5:** https://github.com/Btt1996/btmuse-3/releases/tag/v3.0.5

3.1 is a small update:

- Expensive redesign in the same identity. Sharbon the cat stays.
- The lower bar appears while you scroll and folds into one circle when
  scrolling stops. Tap the circle to bring the bar back.
- **Btmus Connect:** a permanent ID in Settings. Phones with the same ID on
  the same Wi-Fi find each other directly, phone to phone, with no server,
  and one can control playback on the other (play/pause, skip, seek, Boost).
- Video playback: MP4, MOV and M4V.

Verification: 420/420 Flutter tests, CI iOS build, and CI Android build with
an API 30 emulator launch-and-render test.

### Honest limits

- Btmus Connect is **same Wi-Fi only in this build**. Internet control is
  designed (a tiny finder to introduce the phones, commands still direct,
  no relay) but is **not included** in 3.1.
- Real two-phone and iPhone locked-playing tests are still pending.
- The iOS IPA is unsigned (sideload it); the Android APK is debug-signed.
- 3.1 code lives on the `v3.1` branch. This `main` branch holds the project
  boards below.

## What it looks like (3.0.5 boards)

![Btmus 3.0.5 features grid](docs/images/btmus-features-grid.jpg)

*Offline, X1 Recognize, X2 Discover, Telegram sync, import, Smart Remix, 300% boost and more.*

![Btmus 3.0.5 poster](docs/images/btmus-poster.jpg)

*100% offline storage, everything free.*

![Music Library, Now Playing and Settings](docs/images/btmus-screens.jpg)

*Music Library, Now Playing and Settings with the Signature / Mono / Aurora themes.*
