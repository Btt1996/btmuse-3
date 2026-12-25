import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:btmu/core/networking/safe_url.dart';

/// Keyless cover-art lookup for tracks with missing artwork.
///
/// Chain (live-tested 2026-12-25, 5 songs incl. Arabic): iTunes
/// Search primary (5/5 with covers), then Deezer (403 from test
/// network), then MusicBrainz/Cover Art Archive (flaky 503, often
/// no releases). No API keys. Custom sources still run first.
/// Every request goes through [SafeFetcher] (SSRF-guarded) unless a
/// [CoverFetcher] is injected (tests). MusicBrainz requests are
/// serialized through a queue at <= 1 request/second, per their
/// rate-limit policy, and carry a descriptive User-Agent.

/// Descriptive UA required by MusicBrainz; sent to every source.
const String coverUserAgent = 'Btmus/4.0 (by Taboubi Ahmed)';

/// Hard cap for a downloaded cover image.
const int coverMaxBytes = 500 * 1024;

/// Hard cap for either cover dimension, in pixels.
const int coverMaxDimension = 1200;

/// Injectable fetch seam. The default wraps [SafeFetcher.fetch];
/// tests inject a fake so no live network is touched.
typedef CoverFetcher = Future<SafeFetchResult> Function(
  Uri uri, {
  Map<String, String> headers,
  int maxBytes,
});

CoverFetcher _resolveFetch(SafeFetcher? fetcher, CoverFetcher? fetch) {
  if (fetch != null) return fetch;
  final safe = fetcher ?? SafeFetcher();
  return (uri, {headers = const {}, maxBytes = 1024 * 1024}) =>
      safe.fetch(uri, headers: headers, maxBytes: maxBytes);
}

/// Public alias so the custom cover source (4.2, item 7) can reuse the
/// same fetch seam without duplicating the SafeFetcher default.
CoverFetcher resolveCoverFetch({SafeFetcher? fetcher, CoverFetcher? fetch}) =>
    _resolveFetch(fetcher, fetch);

/// What we know about a track that needs a cover.
class CoverQuery {
  const CoverQuery({
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSeconds,
  });

  final String title;
  final String artist;
  final String album;
  final int? durationSeconds;
}

/// One possible cover. [score] is 0 until [CoverSearchService]
/// scores it against a [CoverQuery] (0-100, higher is better).
class CoverCandidate {
  const CoverCandidate({
    required this.title,
    required this.artist,
    required this.album,
    this.genre = '',
    this.durationSeconds,
    required this.coverUrl,
    required this.source,
    this.score = 0,
  });

  final String title;
  final String artist;
  final String album;

  /// Genre when the source provides one (iTunes primaryGenreName,
  /// MusicBrainz recording tags); '' when unknown.
  final String genre;
  final int? durationSeconds;
  final String coverUrl;

  /// 'musicbrainz' or 'deezer'.
  final String source;
  final int score;

  CoverCandidate copyWith({int? score}) => CoverCandidate(
        title: title,
        artist: artist,
        album: album,
        genre: genre,
        durationSeconds: durationSeconds,
        coverUrl: coverUrl,
        source: source,
        score: score ?? this.score,
      );

  @override
  String toString() =>
      'CoverCandidate($source, score=$score, "$title" by "$artist", '
      'album="$album", $coverUrl)';
}

/// A keyless cover provider.
abstract class CoverSource {
  String get name;
  Future<List<CoverCandidate>> search(CoverQuery query);
}

class CoverSearchResult {
  const CoverSearchResult(this.candidates, {this.failedSources = const []});
  final List<CoverCandidate> candidates;
  final List<String> failedSources;
}

/// Loose variants first; unknown artist dropped; 'Artist - Title'
/// packed into title split. Strict quoted queries returned zero
/// live for Arabic/transliterated titles (2026-12-18).
List<({String title, String artist})> coverQueryVariants(CoverQuery q) {
  var artist = CoverSearchService.cleanForSearch(q.artist);
  var rawTitle = q.title;
  if (artist.isEmpty && rawTitle.contains(' - ')) {
    final parts = rawTitle.split(' - ');
    if (parts.length == 2) {
      artist = CoverSearchService.cleanForSearch(parts[0]);
      rawTitle = parts[1];
    }
  }
  final title = CoverSearchService.cleanForSearch(rawTitle);
  final seen = <String>{};
  final out = <({String title, String artist})>[];
  void add(String t, String a) {
    if (t.isNotEmpty && seen.add('$a|$t')) out.add((title: t, artist: a));
  }

  add(title, artist);
  add(title, '');
  return out;
}

// ---------------------------------------------------------------------------
// MusicBrainz + Cover Art Archive
// ---------------------------------------------------------------------------

/// MusicBrainz recording search; cover URL is the Cover Art Archive
/// `front-500` thumbnail for each release of the recording.
///
/// Requests are queued and throttled to at most one per second
/// (MusicBrainz policy). [sleeper] and [clock] are injectable so
/// tests can verify the throttle without real waiting.
class MusicBrainzCoverSource implements CoverSource {
  @override
  String get name => 'MusicBrainz';
  MusicBrainzCoverSource({
    SafeFetcher? fetcher,
    CoverFetcher? fetch,
    Future<void> Function(Duration)? sleeper,
    DateTime Function()? clock,
  })  : _fetch = _resolveFetch(fetcher, fetch),
        _sleeper = sleeper ?? Future.delayed,
        _clock = clock ?? DateTime.now;

  final CoverFetcher _fetch;
  final Future<void> Function(Duration) _sleeper;
  final DateTime Function() _clock;

  static const Duration minInterval = Duration(seconds: 1);

  Future<void> _queue = Future.value();
  DateTime? _nextAllowedStart;

  @override
  Future<List<CoverCandidate>> search(CoverQuery query) async {
    Object? lastError;
    for (final v in coverQueryVariants(query)) {
      final lucene = StringBuffer('recording:(${_escapeLucene(v.title)})');
      if (v.artist.isNotEmpty) {
        lucene.write(' AND artist:(${_escapeLucene(v.artist)})');
      }
      final uri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
        'query': lucene.toString(),
        'fmt': 'json',
        'limit': '10',
      });
      final task = _queue.then((_) => _throttledFetch(uri));
      _queue = task.then((_) {}, onError: (_) {});
      try {
        final r = await task;
        if (r.isNotEmpty) return r;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return const [];
  }

  Future<List<CoverCandidate>> _throttledFetch(Uri uri) async {
    final now = _clock();
    final next = _nextAllowedStart;
    final start = (next != null && next.isAfter(now)) ? next : now;
    if (start.isAfter(now)) {
      await _sleeper(start.difference(now));
    }
    _nextAllowedStart = start.add(minInterval);
    final result = await _fetch(
      uri,
      headers: const {
        'User-Agent': coverUserAgent,
        'Accept': 'application/json',
      },
      maxBytes: 1024 * 1024,
    );
    return parseMusicBrainz(utf8.decode(result.bytes));
  }

  static String _escapeLucene(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}

/// Parses a MusicBrainz recording-search JSON body into unscored
/// candidates (score 0). One candidate per release (max 3 per
/// recording) so album scoring can pick the right release; the
/// cover URL is the Cover Art Archive `front-500` for that release.
/// Malformed input yields an empty list, never a throw.
List<CoverCandidate> parseMusicBrainz(String jsonString) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonString);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final recordings = decoded['recordings'];
  if (recordings is! List) return const [];

  final candidates = <CoverCandidate>[];
  for (final recording in recordings) {
    if (recording is! Map) continue;
    final title = _asString(recording['title']);
    if (title.isEmpty) continue;
    final artist = _musicBrainzArtist(recording['artist-credit']);
    final genre = _musicBrainzGenre(recording['tags']);
    final lengthMs = recording['length'];
    final durationSeconds =
        lengthMs is num && lengthMs > 0 ? (lengthMs / 1000).round() : null;
    final releases = recording['releases'];
    if (releases is! List) continue;

    // Official releases first, then the rest, capped at 3.
    final usable = releases
        .whereType<Map<dynamic, dynamic>>()
        .where((r) => _asString(r['id']).isNotEmpty)
        .toList()
      ..sort((a, b) {
        final aOfficial = _asString(a['status']) == 'Official' ? 0 : 1;
        final bOfficial = _asString(b['status']) == 'Official' ? 0 : 1;
        return aOfficial.compareTo(bOfficial);
      });
    for (final release in usable.take(3)) {
      candidates.add(CoverCandidate(
        title: title,
        artist: artist,
        album: _asString(release['title']),
        genre: genre,
        durationSeconds: durationSeconds,
        coverUrl:
            'https://coverartarchive.org/release/${release['id']}/front-500',
        source: 'musicbrainz',
      ));
    }
  }
  return candidates;
}

String _musicBrainzGenre(Object? tags) {
  if (tags is! List) return '';
  var best = '';
  var bestCount = -1;
  for (final tag in tags) {
    if (tag is! Map) continue;
    final name = _asString(tag['name']);
    final count = tag['count'] is num ? (tag['count'] as num).toInt() : 0;
    if (name.isNotEmpty && count > bestCount) {
      best = name;
      bestCount = count;
    }
  }
  // MusicBrainz tags are lowercase folksonomy; present capitalized.
  return best.isEmpty ? '' : best[0].toUpperCase() + best.substring(1);
}

String _musicBrainzArtist(Object? credit) {
  if (credit is! List) return '';
  final buffer = StringBuffer();
  for (final entry in credit) {
    if (entry is! Map) continue;
    var name = _asString(entry['name']);
    if (name.isEmpty && entry['artist'] is Map) {
      name = _asString((entry['artist'] as Map)['name']);
    }
    buffer.write(name);
    // Joinphrase carries its own spacing (" feat. ") — do not trim.
    final joinphrase = entry['joinphrase'];
    if (joinphrase is String) buffer.write(joinphrase);
  }
  return buffer.toString().trim();
}

// ---------------------------------------------------------------------------
// Deezer
// ---------------------------------------------------------------------------

/// Deezer public search (no key). Prefers the 500x500 `cover_big`,
/// matching the Cover Art Archive front-500 size.
class DeezerCoverSource implements CoverSource {
  @override
  String get name => 'Deezer';
  DeezerCoverSource({SafeFetcher? fetcher, CoverFetcher? fetch})
      : _fetch = _resolveFetch(fetcher, fetch);

  final CoverFetcher _fetch;

  @override
  Future<List<CoverCandidate>> search(CoverQuery query) async {
    Object? lastError;
    final queries = <String>{
      for (final v in coverQueryVariants(query))
        v.artist.isEmpty ? v.title : '${v.artist} ${v.title}',
    };
    for (final q in queries) {
      final uri = Uri.https('api.deezer.com', '/search', {
        'q': q,
        'limit': '10',
      });
      try {
        final result = await _fetch(
          uri,
          headers: const {
            'User-Agent': coverUserAgent,
            'Accept': 'application/json',
          },
          maxBytes: 1024 * 1024,
        );
        final r = parseDeezer(utf8.decode(result.bytes));
        if (r.isNotEmpty) return r;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return const [];
  }
}

/// iTunes Search keyless primary (live-tested 2026-12-25: 5/5).
class ItunesCoverSource implements CoverSource {
  @override
  String get name => 'iTunes';
  ItunesCoverSource({SafeFetcher? fetcher, CoverFetcher? fetch})
      : _fetch = _resolveFetch(fetcher, fetch);
  final CoverFetcher _fetch;

  @override
  Future<List<CoverCandidate>> search(CoverQuery query) async {
    Object? lastError;
    final terms = <String>{
      for (final v in coverQueryVariants(query))
        v.artist.isEmpty ? v.title : '${v.artist} ${v.title}',
    };
    for (final term in terms) {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': term,
        'media': 'music',
        'entity': 'song',
        'limit': '10',
      });
      try {
        final result = await _fetch(
          uri,
          headers: const {
            'User-Agent': coverUserAgent,
            'Accept': 'application/json',
          },
          maxBytes: 1024 * 1024,
        );
        final r = parseItunes(utf8.decode(result.bytes));
        if (r.isNotEmpty) return r;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    return const [];
  }
}

List<CoverCandidate> parseItunes(String jsonString) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonString);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final results = decoded['results'];
  if (results is! List) return const [];
  final out = <CoverCandidate>[];
  for (final e in results) {
    if (e is! Map) continue;
    final title = _asString(e['trackName']);
    var art = _asString(e['artworkUrl100']);
    if (title.isEmpty || art.isEmpty) continue;
    art = art.replaceAll('100x100', '600x600');
    final ms = e['trackTimeMillis'];
    out.add(CoverCandidate(
      title: title,
      artist: _asString(e['artistName']),
      album: _asString(e['collectionName']),
      genre: _asString(e['primaryGenreName']),
      durationSeconds: ms is num && ms > 0 ? (ms / 1000).round() : null,
      coverUrl: art,
      source: 'itunes',
    ));
  }
  return out;
}

/// Parses a Deezer search JSON body into unscored candidates
/// (score 0). Entries without any cover URL are skipped.
/// Malformed input yields an empty list, never a throw.
List<CoverCandidate> parseDeezer(String jsonString) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonString);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final data = decoded['data'];
  if (data is! List) return const [];

  final candidates = <CoverCandidate>[];
  for (final entry in data) {
    if (entry is! Map) continue;
    final title = _asString(entry['title']);
    if (title.isEmpty) continue;
    final album = entry['album'] is Map ? entry['album'] as Map : const {};
    final coverUrl = [
      album['cover_big'],
      album['cover_medium'],
      album['cover_xl'],
      album['cover'],
    ].map(_asString).firstWhere((url) => url.isNotEmpty, orElse: () => '');
    if (coverUrl.isEmpty) continue;
    final artistMap =
        entry['artist'] is Map ? entry['artist'] as Map : const {};
    final duration = entry['duration'];
    candidates.add(CoverCandidate(
      title: title,
      artist: _asString(artistMap['name']),
      album: _asString(album['title']),
      durationSeconds:
          duration is num && duration > 0 ? duration.round() : null,
      coverUrl: coverUrl,
      source: 'deezer',
    ));
  }
  return candidates;
}

String _asString(Object? value) => value is String ? value.trim() : '';

// ---------------------------------------------------------------------------
// Search service: merge, score, sort, dedup, download
// ---------------------------------------------------------------------------

class CoverSearchService {
  CoverSearchService({
    List<CoverSource>? sources,
    SafeFetcher? fetcher,
    CoverFetcher? fetch,
    List<CoverSource> customSources = const [],
  })  : _fetch = _resolveFetch(fetcher, fetch),
        _sources = sources ??
            sourcesWithCustom(customSources, fetcher: fetcher, fetch: fetch);

  final CoverFetcher _fetch;
  final List<CoverSource> _sources;

  /// Queries every source, scores candidates against [query],
  /// dedups by cover URL (keeping the best score) and sorts by
  /// score descending. A failing source is skipped, not fatal;
  /// if every source fails the result is empty. Candidates are
  /// returned unfiltered — the caller decides the accept threshold.
  Future<List<CoverCandidate>> search(CoverQuery query) async =>
      (await searchDetailed(query)).candidates;

  Future<CoverSearchResult> searchDetailed(CoverQuery query) async {
    final failed = <String>[];
    final results = await Future.wait([
      for (final source in _sources)
        source.search(query).then(
          (candidates) => candidates,
          onError: (_) {
            failed.add(source.name);
            return const <CoverCandidate>[];
          },
        ),
    ]);

    final byUrl = <String, CoverCandidate>{};
    for (final candidate in results.expand((list) => list)) {
      final scored = candidate.copyWith(
        score: scoreCandidate(
          query,
          title: candidate.title,
          artist: candidate.artist,
          album: candidate.album,
          duration: candidate.durationSeconds,
        ),
      );
      final key = scored.coverUrl.trim();
      final existing = byUrl[key];
      if (existing == null || scored.score > existing.score) {
        byUrl[key] = scored;
      }
    }

    final merged = byUrl.values.toList()
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        // MusicBrainz/Cover Art Archive wins ties over Deezer.
        final bySource = _sourceRank(a.source).compareTo(_sourceRank(b.source));
        if (bySource != 0) return bySource;
        return a.title.compareTo(b.title);
      });
    return CoverSearchResult(merged, failedSources: failed);
  }

  static int _sourceRank(String source) =>
      switch (source) { 'itunes' => 0, 'deezer' => 1, _ => 2 };

  /// Downloads [candidate]'s cover through the safe fetcher,
  /// capped at [coverMaxBytes]. The bytes must really be JPEG or
  /// PNG (magic bytes, not the server's claim) with both dimensions
  /// in 1..[coverMaxDimension], parsed from the image header.
  /// Anything else throws [FormatException].
  Future<({Uint8List bytes, String mimeType})> downloadCover(
    CoverCandidate candidate,
  ) async {
    final uri = Uri.tryParse(candidate.coverUrl);
    if (uri == null || !uri.hasScheme) {
      throw FormatException('Invalid cover URL: ${candidate.coverUrl}');
    }
    final result = await _fetch(
      uri,
      headers: const {
        'User-Agent': coverUserAgent,
        'Accept': 'image/jpeg,image/png',
      },
      maxBytes: coverMaxBytes,
    );
    final bytes = Uint8List.fromList(result.bytes);
    if (bytes.length > coverMaxBytes) {
      throw FormatException(
        'Cover is ${bytes.length} bytes, over the $coverMaxBytes cap.',
      );
    }
    final mimeType = _validateImage(bytes);
    return (bytes: bytes, mimeType: mimeType);
  }

  /// Returns the MIME type from magic bytes after validating the
  /// header dimensions; throws [FormatException] on anything else.
  static String _validateImage(Uint8List bytes) {
    if (_isPng(bytes)) {
      final (width, height) = _pngDimensions(bytes);
      _checkDimensions(width, height);
      return 'image/png';
    }
    if (_isJpeg(bytes)) {
      final (width, height) = _jpegDimensions(bytes);
      _checkDimensions(width, height);
      return 'image/jpeg';
    }
    throw const FormatException('Cover is not a JPEG or PNG image.');
  }

  /// 4.2 (item 7): public image check for the custom cover source. Same
  /// magic-byte + dimension validation; returns the MIME or null.
  static String? validateImageBytes(Uint8List bytes) {
    try {
      return _validateImage(bytes);
    } on FormatException {
      return null;
    }
  }

  /// 4.2 (item 7): builds the source list including the user's custom
  /// sources (set in Settings → Cover check custom source). Pure helper
  /// so the wiring is unit-testable.
  static List<CoverSource> sourcesWithCustom(
    List<CoverSource> custom, {
    SafeFetcher? fetcher,
    CoverFetcher? fetch,
    String preferred = 'itunes',
  }) {
    final all = <String, CoverSource>{
      'itunes': ItunesCoverSource(fetcher: fetcher, fetch: fetch),
      'deezer': DeezerCoverSource(fetcher: fetcher, fetch: fetch),
      'musicbrainz': MusicBrainzCoverSource(fetcher: fetcher, fetch: fetch),
    };
    final first = all.remove(preferred) ?? all.remove('itunes')!;
    return [for (final c in custom) c, first, ...all.values];
  }

  static void _checkDimensions(int width, int height) {
    if (width <= 0 ||
        height <= 0 ||
        width > coverMaxDimension ||
        height > coverMaxDimension) {
      throw FormatException(
        'Cover dimensions ${width}x$height exceed '
        '${coverMaxDimension}x$coverMaxDimension.',
      );
    }
  }

  static bool _isPng(Uint8List b) =>
      b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 && // P
      b[2] == 0x4E && // N
      b[3] == 0x47 && // G
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A;

  static (int, int) _pngDimensions(Uint8List b) {
    // 8-byte signature, then IHDR: length(4) 'IHDR'(4) width(4) height(4).
    if (b.length < 24 ||
        b[12] != 0x49 || // I
        b[13] != 0x48 || // H
        b[14] != 0x44 || // D
        b[15] != 0x52) {
      // R
      throw const FormatException('Truncated or invalid PNG header.');
    }
    final view = ByteData.sublistView(b);
    return (view.getUint32(16), view.getUint32(20));
  }

  static bool _isJpeg(Uint8List b) =>
      b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

  static (int, int) _jpegDimensions(Uint8List b) {
    var offset = 2; // past SOI
    while (offset + 1 < b.length) {
      if (b[offset] != 0xFF) {
        throw const FormatException('Invalid JPEG segment structure.');
      }
      // Skip padding 0xFF bytes; the marker is the first non-FF byte.
      var markerAt = offset + 1;
      while (markerAt < b.length && b[markerAt] == 0xFF) {
        markerAt++;
      }
      if (markerAt >= b.length) break;
      final marker = b[markerAt];
      offset = markerAt + 1;
      // Standalone markers carry no length: SOI, EOI, RSTn, TEM.
      if (marker == 0xD8 ||
          marker == 0xD9 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        if (marker == 0xD9) break;
        continue;
      }
      if (marker == 0xDA) break; // SOS: scan data, no SOF seen.
      if (offset + 1 >= b.length) break;
      final segmentLength = (b[offset] << 8) | b[offset + 1];
      if (segmentLength < 2) {
        throw const FormatException('Invalid JPEG segment length.');
      }
      if (_isSofMarker(marker)) {
        // length(2) precision(1) height(2) width(2)
        if (offset + 6 >= b.length) break;
        final height = (b[offset + 3] << 8) | b[offset + 4];
        final width = (b[offset + 5] << 8) | b[offset + 6];
        return (width, height);
      }
      offset += segmentLength;
    }
    throw const FormatException('No JPEG frame header (SOF) found.');
  }

  /// Start-of-frame markers, excluding DHT (C4), JPG (C8), DAC (CC).
  static bool _isSofMarker(int marker) =>
      marker >= 0xC0 &&
      marker <= 0xCF &&
      marker != 0xC4 &&
      marker != 0xC8 &&
      marker != 0xCC;

  // -------------------------------------------------------------------------
  // Scoring
  // -------------------------------------------------------------------------

  /// Scores a candidate against [query], 0-100:
  /// title 40, artist 30, album 15, duration 15. Text similarity is
  /// normalized (case/diacritics/punctuation/junk-insensitive) token
  /// Dice blended with edit-distance similarity. Duration scores
  /// full within ±3s, then tapers linearly to 0 at ±30s. An empty
  /// query field or unknown candidate duration scores 0 for that
  /// component (weights are fixed, never redistributed).
  static int scoreCandidate(
    CoverQuery query, {
    required String title,
    required String artist,
    String album = '',
    int? duration,
  }) {
    // Renormalize over evidence present: fixed weights capped exact
    // matches at 40-55 when artist/album/duration missing, below
    // the choice threshold forever.
    final variants = coverQueryVariants(query);
    final qTitle = variants.isEmpty ? query.title : variants.first.title;
    final qArtist = variants.isEmpty ? '' : variants.first.artist;
    var earned = 0.0, available = 0.0;
    void add(double weight, double sim) {
      earned += weight * sim;
      available += weight;
    }

    add(40, _similarity(qTitle, title));
    if (qArtist.isNotEmpty) add(30, _similarity(qArtist, artist));
    if (query.album.trim().isNotEmpty) {
      add(15, _similarity(query.album, album));
    }
    if (query.durationSeconds != null &&
        query.durationSeconds! > 0 &&
        duration != null &&
        duration > 0) {
      add(15, _durationScore(query.durationSeconds, duration) / 15);
    }
    if (available == 0) return 0;
    return (100 * earned / available).round().clamp(0, 100);
  }

  static double _durationScore(int? querySeconds, int? candidateSeconds) {
    if (querySeconds == null ||
        querySeconds <= 0 ||
        candidateSeconds == null ||
        candidateSeconds <= 0) {
      return 0;
    }
    final diff = (querySeconds - candidateSeconds).abs();
    if (diff <= 3) return 15;
    if (diff >= 30) return 0;
    return 15 * (1 - (diff - 3) / 27);
  }

  /// 0..1 similarity of two metadata strings after cleaning and
  /// normalization. Empty on either side is 0 (no evidence).
  static double _similarity(String a, String b) {
    final na = _normalize(cleanForSearch(a));
    final nb = _normalize(cleanForSearch(b));
    if (na.isEmpty || nb.isEmpty) return 0;
    if (na == nb) return 1;
    final tokensA = na.split(' ').toSet();
    final tokensB = nb.split(' ').toSet();
    final shared = tokensA.intersection(tokensB).length;
    final dice = 2 * shared / (tokensA.length + tokensB.length);
    final edit = _editSimilarity(na, nb);
    // Token Dice rewards shared words; edit similarity rescues
    // single-word typos where no token matches exactly.
    return math.max(dice, edit);
  }

  static double _editSimilarity(String a, String b) {
    final maxLength = math.max(a.length, b.length);
    if (maxLength == 0) return 1;
    return 1 - _levenshtein(a, b) / maxLength;
  }

  static int _levenshtein(String a, String b) {
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
        current[j] = math.min(
          substitution,
          math.min(previous[j] + 1, current[j - 1] + 1),
        );
      }
      previous = current;
    }
    return previous[b.length];
  }

  static const Map<String, String> _diacritics = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'æ': 'ae',
    'ç': 'c',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ß': 'ss',
    'œ': 'oe',
    'š': 's',
    'ž': 'z',
    'č': 'c',
    'ć': 'c',
    'ł': 'l',
    'đ': 'd',
    'ğ': 'g',
    'ş': 's',
    'ı': 'i',
    'ŕ': 'r',
    'ĺ': 'l',
  };

  /// Lowercase, fold diacritics, drop punctuation, collapse spaces.
  static String _normalize(String value) {
    final foldedArabic = value
        .replaceAll(RegExp(r'[\u064B-\u0652\u0640]'), '')
        .replaceAll(RegExp(r'[إأآ]'), 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي');
    final buffer = StringBuffer();
    for (final char in foldedArabic.toLowerCase().split('')) {
      final folded = _diacritics[char] ?? char;
      for (final c in folded.split('')) {
        final code = c.codeUnitAt(0);
        final keep = (code >= 0x61 && code <= 0x7A) || // a-z
            (code >= 0x30 && code <= 0x39) || // 0-9
            code > 0x7F; // keep non-Latin scripts (Arabic, CJK, …)
        buffer.write(keep ? c : ' ');
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // -------------------------------------------------------------------------
  // Cleaning
  // -------------------------------------------------------------------------

  static final RegExp _extension = RegExp(
    r'\.(mp3|flac|m4a|aac|wav|ogg|opus|wma|alac|aiff?|ape|wv|mp4|mkv)$',
    caseSensitive: false,
  );
  static final RegExp _bracketed = RegExp(r'\[[^\]]*\]|\([^)]*\)|\{[^}]*\}');
  static final RegExp _featuring = RegExp(
    r'\b(feat\.?|ft\.?|featuring)\b.*$',
    caseSensitive: false,
  );
  static final RegExp _junkPhrases = RegExp(
    r'\b(official\s+(music\s+)?(video|audio|lyric\s+video|visualizer)|'
    r'music\s+video|lyric\s+video|lyrics\s+video|official\s+lyrics|'
    r'remaster(ed)?(\s+\d{4})?|radio\s+edit|full\s+album)\b',
    caseSensitive: false,
  );
  static final RegExp _junkWords = RegExp(
    r'\b(official|visualizer|lyrics?|remaster(ed)?|explicit|'
    r'hd|hq|4k|1080p|720p|480p|mv)\b',
    caseSensitive: false,
  );
  static final RegExp _leadingTrackNumber = RegExp(
    r'^\s*(cd\s*\d+\s*)?(track\s*)?\d{1,3}\s*[-._)]\s*',
    caseSensitive: false,
  );
  // Bare leading number only in zero-padded form ("01 Voyager");
  // a plain digit may be part of the title ("7 Years").
  static final RegExp _leadingBareNumber = RegExp(r'^\s*0\d\s+(?=\D)');

  /// Strips filename/metadata junk so a raw title can be searched:
  /// file extension, underscores, bracketed segments, featuring
  /// credits, remaster/official-video/lyrics/HD junk, and leading
  /// track numbers. Case and the remaining words are preserved.
  ///
  /// `01 - Daft Punk - Voyager (Official Audio) [4K].mp3`
  /// becomes `Daft Punk Voyager`.
  static String cleanForSearch(String raw) {
    var value = raw.trim();
    value = value.replaceAll(_extension, '');
    value = value.replaceAll('_', ' ');
    value = value.replaceAll(_bracketed, ' ');
    value = value.replaceAll(_featuring, ' ');
    value = value.replaceAll(_junkPhrases, ' ');
    value = value.replaceAll(_junkWords, ' ');
    value = value.replaceAll(_leadingTrackNumber, '');
    value = value.replaceAll(_leadingBareNumber, '');
    // Separators left behind by junk removal ("Artist - - Title").
    value = value.replaceAll(RegExp(r'\s+-\s+'), ' ');
    value = value.replaceAll(RegExp(r'^[\s\-–—|·:;,.]+|[\s\-–—|·:;,.]+$'), '');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.toLowerCase() == 'unknown artist' ||
        value.toLowerCase() == 'unknown') {
      return '';
    }
    return value;
  }
}
