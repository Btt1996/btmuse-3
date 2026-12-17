import 'dart:io' show Platform;

/// The one place user-visible wording that differs between iOS and
/// Android lives (3.2, Lane A). Screens read [PlatformCopy.current];
/// they never scatter `Platform.isIOS` ternaries of their own.
///
/// Rules, enforced by `test/platform_copy_test.dart`:
/// * Android copy contains zero mentions of iOS, iPhone, Siri, iCloud,
///   Keychain, CloudKit, IPA or sideloading.
/// * iOS copy is the wording the iOS build already shipped, preserved
///   verbatim for every string that still exists. (Strings that only
///   existed on the deleted X1/X2/backend screens are gone with them,
///   on both platforms.)
/// * Anything neither iOS nor Android (tests, desktop) gets the
///   neutral Android-side wording, which names no platform wrongly.
///
/// The platform is a constructor parameter so both wordings are
/// unit-testable without a device.
enum CopyPlatform { ios, android, other }

class PlatformCopy {
  final CopyPlatform platform;

  const PlatformCopy(this.platform);

  static PlatformCopy get current => PlatformCopy(
        Platform.isIOS
            ? CopyPlatform.ios
            : Platform.isAndroid
                ? CopyPlatform.android
                : CopyPlatform.other,
      );

  bool get _ios => platform == CopyPlatform.ios;

  /// App version named in network User-Agents. Kept in step with
  /// `UpdateService.currentVersion` and pubspec (4.0.0).
  static const String appVersion = '4.0.0';

  /// Platform-derived User-Agent, e.g. `BttMusic/3.2.0 (Android;
  /// Flutter)`. Never claims a platform the build is not running on.
  String get userAgent {
    final name = switch (platform) {
      CopyPlatform.ios => 'iOS',
      CopyPlatform.android => 'Android',
      CopyPlatform.other => 'Flutter',
    };
    return name == 'Flutter'
        ? 'BttMusic/$appVersion (Flutter)'
        : 'BttMusic/$appVersion ($name; Flutter)';
  }

  // --- Library / Home (screens owned by the design lane; the getters
  // live here so those screens only have to read them) ---

  String get libraryImportFromFiles =>
      _ios ? 'Import From iOS Files' : 'Import From Files';

  /// Home empty-library hint. The old sentence also pointed at X2
  /// Discovery, which no longer exists on either platform, so both
  /// wordings name only the import paths 3.2 actually has.
  String get homeEmptyImportHint => _ios
      ? 'Import MP3/M4A/FLAC/WAV files from iOS Files, scan '
          'Telegram bot chats, or match a playlist against your library.'
      : 'Import MP3/M4A/FLAC/WAV files from your files, scan '
          'Telegram bot chats, or match a playlist against your library.';

  // --- Import ---

  String get filesRowSubtitle => _ios
      ? 'Audio already on this iPhone, one file or many at once.'
      : 'Audio already on this phone, one file or many at once.';

  String get localStorageEyebrow =>
      _ios ? 'LOCAL IPHONE STORAGE' : 'LOCAL STORAGE';

  String get importFromFilesTitle =>
      _ios ? 'Import from iPhone Files' : 'Import from Files';

  String get telegramRowSubtitle => _ios
      ? 'Your own bot, its token in the iOS Keychain, audio it can see.'
      : 'Your own bot, its token stored securely, audio it can see.';

  // --- Telegram ---

  String get botTokenTitle => _ios
      ? 'Bot Token (Stored in iOS Keychain)'
      : 'Bot Token (stored securely on this phone)';

  String get downloadBotTokenTitle => _ios
      ? 'Download Bot Token (Stored in iOS Keychain)'
      : 'Download Bot Token (stored securely on this phone)';

  /// Warning when the secure store refuses a write. The scan still
  /// runs with the token as typed; only remembering it failed.
  String get tokenNotSavedWarning => _ios
      ? 'The token works, but the iOS Keychain refused to save it, so '
          'you may have to paste it again next time.'
      : 'The token works, but secure storage on this phone refused to '
          'save it, so you may have to paste it again next time.';

  String get savedTokenUnreadableWarning => _ios
      ? 'A saved token could not be read from the iOS Keychain. '
          'Paste the bot token again.'
      : 'A saved token could not be read from secure storage on this '
          'phone. Paste the bot token again.';

  // --- Backup / library file ---

  String get libraryFileTileTitle =>
      _ios ? 'Library File for iCloud Drive' : 'Library File (export / import)';

  String get exportLibraryFileTitle =>
      _ios ? 'Export library file to iCloud Drive' : 'Export library file';

  /// 4.0 Phase 2: the one .btmu file now carries the songs themselves
  /// (audio + artwork + playlists + settings), so restoring it brings
  /// every song back — nothing re-downloads. It is still a file the
  /// user saves and opens by hand: iOS picks iCloud Drive in Files,
  /// Android picks Google Drive in the system picker. No automatic
  /// sync is claimed on either platform.
  String get exportLibraryFileBody => _ios
      ? 'One .btmu file with ALL your songs inside it — audio, artwork, '
          'playlists and settings. Save it to iCloud Drive, then open '
          'it on another device and every song comes back. This is a '
          'manual file you save and open yourself: there is no '
          'automatic sync and no CloudKit in this app.'
      : 'One .btmu file with ALL your songs inside it — audio, artwork, '
          'playlists and settings. Save it to Google Drive (or wherever '
          'you keep files), then open it on another device and every '
          'song comes back. This is a manual file you save and open '
          'yourself: there is no automatic sync in this app.';

  String get exportLibraryFileSubtitle => _ios
      ? 'Save the whole library as one .btmu file — put it in iCloud Drive'
      : 'Save the whole library as one .btmu file';

  /// Backup screen headline — same promise on both platforms.
  String get backupHeadline => 'All your songs, one file';

  /// The save button names the place the user picks in the system
  /// file picker. It never claims the app syncs there by itself.
  String get backupSaveButtonTitle =>
      _ios ? 'Save to iCloud Drive' : 'Save to Google Drive';

  String get backupSaveHint => _ios
      ? 'You choose iCloud Drive in Files when you save.'
      : 'You choose Google Drive in the picker when you save.';

  String get backupRestoreButtonTitle => 'Restore from a .btmu file';

  String get backupRestoreHint => _ios
      ? 'Pick your .btmu backup from Files — iCloud Drive included. '
          'Older library files still restore too.'
      : 'Pick your .btmu backup — from Google Drive or your files. '
          'Older library files still restore too.';

  /// Settings backup card (title + subtitle lines).
  String get backupSettingsTitle =>
      _ios ? 'Backup to iCloud Drive' : 'Backup to Google Drive';

  String get backupSettingsSubtitle =>
      'One .btmu file, all your songs & playlists';

  // --- Settings / storage / audio ---

  String get updateInstallNote => _ios
      ? 'iOS cannot self-update — there is no in-app install. '
          'Sideload the new unsigned IPA from the release page, '
          'the same way this build was installed.'
      : 'Download the new APK from the release page and install it '
          'over this build. From 3.2 on, releases carry the same '
          'permanent signature, so installing over keeps your library.';

  String get freeSpaceNote => _ios
      ? 'Free space: not available in-app (no disk-space plugin). '
          'Check iOS Settings > General > iPhone Storage.'
      : 'Free space: not available in-app (no disk-space plugin). '
          'Check Settings > Storage.';

  String get hearingSafetyNote => _ios
      ? 'Prolonged high-SPL listening over headphones can cause hearing '
          'fatigue. iOS hardware & Headphone Safety limits still govern '
          'final speaker/DAC voltage.'
      : 'Prolonged high-SPL listening over headphones can cause hearing '
          'fatigue. Your phone\'s hardware and volume limits still govern '
          'final speaker/DAC voltage.';

  /// Earphone-button behaviour, documented in Settings. Android gets
  /// the 3.2 press counter; iOS keeps the operating system's own
  /// gestures, so the two sentences honestly differ.
  String get earphoneControlsNote => _ios
      ? 'Earphone button: one press plays or pauses, two presses go '
          'to the next song, three go back — iOS reads the presses '
          'itself.'
      : 'Earphone button: one press plays or pauses, two presses go '
          'to the next song, three presses jump 30 seconds forward in '
          'the song. A single press waits about half a second, in case '
          'a second press is coming. Next and previous buttons on the '
          'earphones still act at once.';

  // --- Connect (screen owned by the Connect lane; wording here) ---

  /// "phone" is correct on both platforms — the peer may be either —
  /// so these are unconditional, per the 3.2 audit.
  String get connectPeerUnreachableNote =>
      'A paused-for-long or closed phone cannot answer — open Btmus '
      'or press play on that phone.';

  String get connectRemoteUnreachableNote =>
      'A paused-for-long or closed phone cannot answer, and nothing '
      'here can wake it.';

  /// Every user-visible string above, for the Android-clean test.
  /// [userAgent] is included: it must not claim the wrong platform
  /// either.
  List<String> get allStrings => [
        userAgent,
        libraryImportFromFiles,
        homeEmptyImportHint,
        filesRowSubtitle,
        localStorageEyebrow,
        importFromFilesTitle,
        telegramRowSubtitle,
        botTokenTitle,
        downloadBotTokenTitle,
        tokenNotSavedWarning,
        savedTokenUnreadableWarning,
        libraryFileTileTitle,
        exportLibraryFileTitle,
        exportLibraryFileBody,
        exportLibraryFileSubtitle,
        backupHeadline,
        backupSaveButtonTitle,
        backupSaveHint,
        backupRestoreButtonTitle,
        backupRestoreHint,
        backupSettingsTitle,
        backupSettingsSubtitle,
        updateInstallNote,
        freeSpaceNote,
        hearingSafetyNote,
        earphoneControlsNote,
        connectPeerUnreachableNote,
        connectRemoteUnreachableNote,
      ];
}
