import 'package:btmu/data/models/track.dart';

/// Pure library-matching helper for playlist match (3.2). Moved here
/// from the deleted X2 providers and adapted:
///
/// * Hash wins: a candidate whose SHA-256 matches a stored track is
///   the same audio, whatever the tags say.
/// * Then normalized title + artist. Normalization is Unicode-aware —
///   the pre-3.2 key kept only `[a-z0-9]`, which erased Arabic titles
///   entirely and made different Arabic songs collide. Letters and
///   digits of every script survive here; case, spaces and
///   punctuation do not.
/// * A playlist artist like "A, B" also tries the primary artist "A",
///   because libraries usually tag the first name only.
/// * With no artist at all, a title matches only when exactly one
///   library track carries it. Ambiguity is reported as missing,
///   never guessed.
///
/// Matching is only ever against tracks already in the library
/// (Telegram imports included — they are library tracks). Nothing
/// here fetches audio.
class LibraryMatcher {
  LibraryMatcher._();

  static final RegExp _notLetterOrDigit = RegExp(
    r'[^\p{L}\p{N}]',
    unicode: true,
  );

  static String normalize(String value) =>
      value.toLowerCase().replaceAll(_notLetterOrDigit, '');

  static String key(String title, String artist) =>
      '${normalize(artist)}::${normalize(title)}';

  static Track? findInLibrary(
    List<Track> libraryTracks, {
    required String title,
    required String artist,
    String? sha256,
  }) =>
      LibraryMatcherIndex(libraryTracks)
          .find(title: title, artist: artist, sha256: sha256);

  /// The full artist string first, then the primary name before a
  /// comma, ampersand or featuring marker, when that differs.
  static List<String> _artistCandidates(String artist) {
    final full = artist.trim();
    final primary = full
        .split(RegExp(r',|&|\bfeat\.?\b|\bft\.?\b', caseSensitive: false))
        .first
        .trim();
    return [
      full,
      if (primary.isNotEmpty && normalize(primary) != normalize(full)) primary,
    ];
  }
}


/// Precomputed indexes so matching a large playlist against a large
/// library is O(entries + library), not O(entries x library) with
/// regex normalization per pair (Phase 7 hardening).
class LibraryMatcherIndex {
  LibraryMatcherIndex(List<Track> tracks) {
    for (final t in tracks) {
      if (t.sha256.isNotEmpty) _byHash.putIfAbsent(t.sha256, () => t);
      _byKey.putIfAbsent(
          LibraryMatcher.key(t.title, t.artist), () => t);
      _byTitle
          .putIfAbsent(LibraryMatcher.normalize(t.title), () => [])
          .add(t);
    }
  }
  final _byHash = <String, Track>{};
  final _byKey = <String, Track>{};
  final _byTitle = <String, List<Track>>{};

  Track? find({required String title, required String artist, String? sha256}) {
    if (sha256 != null && sha256.isNotEmpty) {
      final hit = _byHash[sha256];
      if (hit != null) return hit;
    }
    if (LibraryMatcher.normalize(title).isEmpty) return null;
    if (LibraryMatcher.normalize(artist).isNotEmpty) {
      for (final candidate in LibraryMatcher._artistCandidates(artist)) {
        final hit = _byKey[LibraryMatcher.key(title, candidate)];
        if (hit != null) return hit;
      }
      return null;
    }
    final byTitle = _byTitle[LibraryMatcher.normalize(title)] ?? const [];
    return byTitle.length == 1 ? byTitle.single : null;
  }
}
