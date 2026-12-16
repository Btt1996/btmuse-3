import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/platform_copy.dart';

// 3.2 Lane A: one platform_copy.dart, Android with zero iOS wording,
// iOS wording preserved. The banned list is the audit's: iOS, iPhone,
// Siri, iCloud, Keychain, CloudKit, IPA, sideload.
void main() {
  const banned = [
    'ios',
    'iphone',
    'siri',
    'icloud',
    'keychain',
    'cloudkit',
    'ipa',
    'sideload',
    'airpods',
    'app store',
  ];

  test('Android copy mentions no Apple platform anywhere', () {
    const copy = PlatformCopy(CopyPlatform.android);
    for (final s in copy.allStrings) {
      for (final word in banned) {
        expect(
          RegExp(r'\b' + word + r'\b', caseSensitive: false).hasMatch(s),
          isFalse,
          reason: 'Android string contains "$word": $s',
        );
      }
    }
  });

  test('other platforms get the neutral wording too', () {
    const copy = PlatformCopy(CopyPlatform.other);
    for (final s in copy.allStrings) {
      expect(s.toLowerCase(), isNot(contains('iphone')));
      expect(s.toLowerCase(), isNot(contains('keychain')));
    }
  });

  test('iOS copy is the shipped wording, preserved', () {
    const copy = PlatformCopy(CopyPlatform.ios);
    expect(copy.libraryImportFromFiles, 'Import From iOS Files');
    expect(copy.localStorageEyebrow, 'LOCAL IPHONE STORAGE');
    expect(copy.importFromFilesTitle, 'Import from iPhone Files');
    expect(copy.botTokenTitle, 'Bot Token (Stored in iOS Keychain)');
    expect(
      copy.downloadBotTokenTitle,
      'Download Bot Token (Stored in iOS Keychain)',
    );
    expect(copy.libraryFileTileTitle, 'Library File for iCloud Drive');
    expect(copy.exportLibraryFileTitle, 'Export library file to iCloud Drive');
    expect(
      copy.exportLibraryFileSubtitle,
      'Save the whole library as one .btmu file — put it in iCloud Drive',
    );
    expect(copy.exportLibraryFileBody, contains('no CloudKit in this app'));
    expect(
      copy.updateInstallNote,
      'iOS cannot self-update — there is no in-app install. '
      'Sideload the new unsigned IPA from the release page, '
      'the same way this build was installed.',
    );
    expect(
      copy.freeSpaceNote,
      'Free space: not available in-app (no disk-space plugin). '
      'Check iOS Settings > General > iPhone Storage.',
    );
    expect(copy.hearingSafetyNote, contains('iOS hardware & Headphone Safety'));
  });

  test('Android wording names the real places', () {
    const copy = PlatformCopy(CopyPlatform.android);
    expect(copy.libraryImportFromFiles, 'Import From Files');
    expect(copy.localStorageEyebrow, 'LOCAL STORAGE');
    expect(copy.botTokenTitle, 'Bot Token (stored securely on this phone)');
    expect(copy.freeSpaceNote, contains('Settings > Storage'));
    expect(copy.updateInstallNote, contains('APK'));
    expect(copy.exportLibraryFileBody, contains('Google Drive'));
  });

  test('User-Agent is platform-derived and current', () {
    expect(
      const PlatformCopy(CopyPlatform.android).userAgent,
      'BttMusic/3.2.0 (Android; Flutter)',
    );
    expect(
      const PlatformCopy(CopyPlatform.ios).userAgent,
      'BttMusic/3.2.0 (iOS; Flutter)',
    );
    expect(
      const PlatformCopy(CopyPlatform.other).userAgent,
      'BttMusic/3.2.0 (Flutter)',
    );
  });

  test('earphone note documents the real mapping per platform', () {
    final android = const PlatformCopy(CopyPlatform.android)
        .earphoneControlsNote;
    expect(android, contains('two presses'));
    expect(android, contains('30 seconds forward'));
    expect(
      const PlatformCopy(CopyPlatform.ios).earphoneControlsNote,
      contains('iOS reads the presses itself'),
    );
  });

  test('Connect unreachable notes say phone on both platforms', () {
    for (final p in CopyPlatform.values) {
      final copy = PlatformCopy(p);
      expect(copy.connectPeerUnreachableNote, contains('closed phone'));
      expect(copy.connectRemoteUnreachableNote, contains('closed phone'));
    }
  });
}
