import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:btmu/core/networking/api_client.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/import_center/library_matcher.dart';

/// Playlist match (3.2): a track list in, a playlist of the songs
/// already owned plus a clear missing list out.
///
/// Sources: an M3U/M3U8, CSV or JSON file, a pasted track list, or the
/// public metadata of a public Spotify playlist link. Matching is
/// only ever against the library (Telegram imports included). No
/// audio is downloaded from Spotify or anywhere else here, no DRM is
/// touched, and a song the library does not have stays missing —
/// that is the feature, stated in the UI as plainly as here.

class PlaylistMatchEntry {
  final String title;
  final String artist;
  final String sha256;

  const PlaylistMatchEntry({
    required this.title,
    this.artist = '',
    this.sha256 = '',
  });

  String get label => artist.trim().isEmpty ? title : '$title — $artist';
}

class PlaylistMatchDocument {
  final String name;
  final List<PlaylistMatchEntry> entries;

  /// Honest caveat about this source (e.g. the Spotify embed page
  /// only carries the first ~100 tracks), or null.
  final String? note;

  const PlaylistMatchDocument({
    required this.name,
    required this.entries,
    this.note,
  });
}

class PlaylistMatchException implements Exception {
  final String message;
  const PlaylistMatchException(this.message);

  @override
  String toString() => message;
}

/// The outcome of matching one document against the library. Every
/// entry is accounted for: matched once, a duplicate of an earlier
/// matched entry, skipped (empty title), or missing.
class PlaylistMatchResult {
  final List<Track> matched;
  final List<PlaylistMatchEntry> missing;
  final int duplicates;
  final int skipped;

  const PlaylistMatchResult({
    required this.matched,
    required this.missing,
    required this.duplicates,
    required this.skipped,
  });
}

PlaylistMatchResult matchPlaylistEntries(
  List<PlaylistMatchEntry> entries,
  List<Track> libraryTracks,
) {
  final matched = <Track>[];
  final matchedIds = <String>{};
  final missing = <PlaylistMatchEntry>[];
  var duplicates = 0;
  var skipped = 0;
  final index = LibraryMatcherIndex(libraryTracks);
  for (final entry in entries) {
    if (entry.title.trim().isEmpty) {
      skipped++;
      continue;
    }
    final track = index.find(
      title: entry.title,
      artist: entry.artist,
      sha256: entry.sha256.isEmpty ? null : entry.sha256,
    );
    if (track == null) {
      missing.add(entry);
    } else if (!matchedIds.add(track.id)) {
      duplicates++;
    } else {
      matched.add(track);
    }
  }
  return PlaylistMatchResult(
    matched: matched,
    missing: missing,
    duplicates: duplicates,
    skipped: skipped,
  );
}

/// Parses a picked playlist file by extension, falling back to the
/// content's own shape when the extension says nothing useful.
PlaylistMatchDocument parsePlaylistFile(String content, String fileName) {
  final base = fileName.split('/').last.split(r'\').last;
  final dot = base.lastIndexOf('.');
  final ext = dot > 0 ? base.substring(dot + 1).toLowerCase() : '';
  final fallbackName = (dot > 0 ? base.substring(0, dot) : base).trim().isEmpty
      ? 'Matched playlist'
      : (dot > 0 ? base.substring(0, dot) : base).trim();
  switch (ext) {
    case 'm3u':
    case 'm3u8':
      return _fromExportDocument(
        PlaylistExportDocument.parseM3u(content, fallbackName: fallbackName),
      );
    case 'csv':
      return parsePlaylistCsv(content, fallbackName: fallbackName);
    case 'json':
      return parsePlaylistJson(content, fallbackName: fallbackName);
    default:
      final trimmed = content.trimLeft();
      if (trimmed.startsWith('#EXTM3U') || trimmed.startsWith('#EXTINF')) {
        return _fromExportDocument(
          PlaylistExportDocument.parseM3u(content, fallbackName: fallbackName),
        );
      }
      if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
        return parsePlaylistJson(content, fallbackName: fallbackName);
      }
      throw const PlaylistMatchException(
        'That file is not an M3U, CSV or JSON playlist.',
      );
  }
}

PlaylistMatchDocument _fromExportDocument(PlaylistExportDocument doc) {
  return PlaylistMatchDocument(
    name: doc.name.trim().isEmpty ? 'Matched playlist' : doc.name,
    entries: [
      for (final t in doc.tracks)
        PlaylistMatchEntry(title: t.title, artist: t.artist, sha256: t.sha256),
    ],
  );
}

/// CSV with a heading row. A title column (`Title`, `Track Name`,
/// `Name`, `Song`) is required; an artist column (`Artist`,
/// `Artist Name(s)`, `Artists`, `Performer`) is used when present.
/// Headings are required on purpose: without them, which column is
/// the artist is a guess, and a wrong guess matches nothing while
/// looking like it worked. Quoted fields, embedded commas and
/// doubled quotes follow the usual CSV rules.
PlaylistMatchDocument parsePlaylistCsv(
  String content, {
  String fallbackName = 'Matched playlist',
}) {
  final rows = _parseCsvRows(content)
      .where((r) => r.any((c) => c.trim().isNotEmpty))
      .toList();
  if (rows.isEmpty) {
    throw const PlaylistMatchException('That CSV file is empty.');
  }
  String norm(String s) => s.trim().toLowerCase();
  final header = rows.first.map(norm).toList();
  int column(List<String> names) {
    for (final name in names) {
      final i = header.indexOf(name);
      if (i >= 0) return i;
    }
    return -1;
  }

  final titleCol = column([
    'title',
    'track name',
    'track',
    'name',
    'song',
    'song name',
  ]);
  if (titleCol < 0) {
    throw const PlaylistMatchException(
      'That CSV has no Title (or Track Name) heading, so Btmus cannot '
      'tell which column is the song. Export it with headings, or '
      'paste the track list instead.',
    );
  }
  final artistCol = column([
    'artist',
    'artist name(s)',
    'artist names',
    'artist name',
    'artists',
    'performer',
  ]);
  final entries = <PlaylistMatchEntry>[];
  for (final row in rows.skip(1)) {
    String cell(int i) => i >= 0 && i < row.length ? row[i].trim() : '';
    final title = cell(titleCol);
    if (title.isEmpty) continue;
    entries.add(PlaylistMatchEntry(title: title, artist: cell(artistCol)));
  }
  if (entries.isEmpty) {
    throw const PlaylistMatchException(
      'That CSV has headings but no songs under them.',
    );
  }
  return PlaylistMatchDocument(name: fallbackName, entries: entries);
}

List<List<String>> _parseCsvRows(String content) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  final text = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      row.add(field.toString());
      field.clear();
    } else if (c == '\n') {
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
    } else {
      field.write(c);
    }
  }
  row.add(field.toString());
  rows.add(row);
  return rows;
}

/// JSON: a Btmus playlist export (validated by the repository's own
/// parser), a plain list of track objects, or an object carrying
/// `tracks` / `items`. Track objects may use `title` or `name`, an
/// `artist` string, an `artists` list of strings or `{name}` objects,
/// or nest the track under `track` (the shape several exporters use).
PlaylistMatchDocument parsePlaylistJson(
  String content, {
  String fallbackName = 'Matched playlist',
}) {
  Object? decoded;
  try {
    decoded = jsonDecode(content);
  } on FormatException catch (e) {
    throw PlaylistMatchException('That file is not valid JSON: ${e.message}');
  }
  if (decoded is Map && decoded['app'] == 'btmu') {
    try {
      return _fromExportDocument(PlaylistExportDocument.parseJson(content));
    } on PlaylistFormatException catch (e) {
      throw PlaylistMatchException(e.message);
    }
  }

  var name = fallbackName;
  List<dynamic>? rawTracks;
  if (decoded is List) {
    rawTracks = decoded;
  } else if (decoded is Map) {
    final rawName = decoded['name'] ?? decoded['title'];
    if (rawName is String && rawName.trim().isNotEmpty) name = rawName.trim();
    final playlist = decoded['playlist'];
    if (playlist is Map && playlist['name'] is String) {
      name = (playlist['name'] as String).trim().isEmpty
          ? name
          : (playlist['name'] as String).trim();
    }
    for (final key in ['tracks', 'items', 'songs']) {
      final value = decoded[key];
      if (value is List) {
        rawTracks = value;
        break;
      }
      if (value is Map && value['items'] is List) {
        rawTracks = value['items'] as List;
        break;
      }
    }
  }
  if (rawTracks == null) {
    throw const PlaylistMatchException(
      'That JSON has no track list Btmus recognises (a list of tracks, '
      'or an object with "tracks").',
    );
  }
  final entries = <PlaylistMatchEntry>[];
  for (final raw in rawTracks) {
    final entry = _entryFromJsonValue(raw);
    if (entry != null) entries.add(entry);
  }
  if (entries.isEmpty) {
    throw const PlaylistMatchException('That JSON track list is empty.');
  }
  return PlaylistMatchDocument(name: name, entries: entries);
}

PlaylistMatchEntry? _entryFromJsonValue(Object? raw) {
  if (raw is String) {
    final parsed = parseTracklistText(raw);
    return parsed.isEmpty ? null : parsed.first;
  }
  if (raw is! Map) return null;
  final nested = raw['track'];
  final map = nested is Map ? nested : raw;
  final title =
      (map['title'] ?? map['name'] ?? map['song'])?.toString().trim() ?? '';
  if (title.isEmpty) return null;
  var artist =
      (map['artist'] ?? map['performer'] ?? map['subtitle'])
          ?.toString()
          .trim() ??
      '';
  if (artist.isEmpty && map['artists'] is List) {
    artist = (map['artists'] as List)
        .map((a) => a is Map ? (a['name']?.toString() ?? '') : a.toString())
        .where((a) => a.trim().isNotEmpty)
        .join(', ');
  }
  final sha = map['sha256']?.toString().trim() ?? '';
  return PlaylistMatchEntry(title: title, artist: artist, sha256: sha);
}

/// A pasted track list, one song per line: `Artist - Title` (hyphen,
/// en dash or em dash), or a bare title. Leading numbers (`1.`,
/// `02)`) are stripped. Bare titles match only when unique in the
/// library — see [LibraryMatcher].
List<PlaylistMatchEntry> parseTracklistText(String text) {
  final entries = <PlaylistMatchEntry>[];
  for (final rawLine in text.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    line = line.replaceFirst(RegExp(r'^\d{1,3}\s*[.)]\s*'), '');
    if (line.isEmpty) continue;
    final sep = RegExp(r'\s+[-–—]\s+').firstMatch(line);
    if (sep != null) {
      final artist = line.substring(0, sep.start).trim();
      final title = line.substring(sep.end).trim();
      if (title.isNotEmpty) {
        entries.add(PlaylistMatchEntry(title: title, artist: artist));
        continue;
      }
    }
    entries.add(PlaylistMatchEntry(title: line));
  }
  return entries;
}

// --- Public Spotify playlist metadata (unofficial, fragile) ---

/// The playlist id inside a public Spotify playlist link, or null.
/// Only `open.spotify.com` playlist links are accepted — albums,
/// tracks, short links and every other host are refused before any
/// request is made.
String? spotifyPlaylistIdFromUrl(String raw) {
  final trimmed = raw.trim();
  if (!ApiClient.isSafeExternalUrl(trimmed)) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https') return null;
  if (uri.host.toLowerCase() != 'open.spotify.com') return null;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  // /playlist/<id>, optionally behind a locale segment (/intl-fr/...).
  final i = segments.indexOf('playlist');
  if (i < 0 || i + 1 >= segments.length) return null;
  final id = segments[i + 1];
  return RegExp(r'^[A-Za-z0-9]{10,40}$').hasMatch(id) ? id : null;
}

/// Reads the track list out of a Spotify embed page.
///
/// The embed page is a public page meant for embedding a playlist in
/// a website; it carries its data as JSON in a `__NEXT_DATA__`
/// script. That shape is **unofficial and undocumented** — Spotify
/// can change it any day, it carries only the first ~100 tracks, and
/// private playlists are not on it at all. When the shape is not
/// found this throws a clear sentence and the file / pasted-list
/// routes still work. Metadata only: titles and artists, never audio.
PlaylistMatchDocument parseSpotifyEmbedHtml(String html) {
  final script = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (script == null) {
    throw const PlaylistMatchException(
      'Spotify did not return a readable playlist page. The playlist '
      'may be private, or Spotify changed the page. A playlist file '
      'or a pasted track list still works.',
    );
  }
  Object? decoded;
  try {
    decoded = jsonDecode(script.group(1)!);
  } on FormatException {
    throw const PlaylistMatchException(
      'Spotify returned a playlist page Btmus could not read. A '
      'playlist file or a pasted track list still works.',
    );
  }
  final entity = _findTrackListHolder(decoded);
  if (entity == null) {
    throw const PlaylistMatchException(
      'No track list was found on that Spotify page. The playlist '
      'may be private or empty, or Spotify changed the page.',
    );
  }
  final entries = <PlaylistMatchEntry>[];
  for (final raw in entity['trackList'] as List) {
    if (raw is! Map) continue;
    final title = (raw['title'] ?? raw['name'])?.toString().trim() ?? '';
    if (title.isEmpty) continue;
    final artist = (raw['subtitle'] ?? raw['artist'])?.toString().trim() ?? '';
    entries.add(PlaylistMatchEntry(title: title, artist: artist));
  }
  if (entries.isEmpty) {
    throw const PlaylistMatchException('That Spotify playlist lists no songs.');
  }
  final name = (entity['name'] ?? entity['title'])?.toString().trim() ?? '';
  return PlaylistMatchDocument(
    name: name.isEmpty ? 'Spotify playlist' : name,
    entries: entries,
    note:
        'Read from Spotify\'s public embed page: first ${entries.length} '
        'songs it lists (about 100 at most), titles and artists only.',
  );
}

Map<dynamic, dynamic>? _findTrackListHolder(Object? node) {
  if (node is Map) {
    if (node['trackList'] is List && (node['trackList'] as List).isNotEmpty) {
      return node;
    }
    for (final value in node.values) {
      final found = _findTrackListHolder(value);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final value in node) {
      final found = _findTrackListHolder(value);
      if (found != null) return found;
    }
  }
  return null;
}

/// Fetches and parses the public embed page for [rawUrl]. One GET to
/// `open.spotify.com`, no key, no account, no audio.
Future<PlaylistMatchDocument> fetchSpotifyPlaylistMatch(
  String rawUrl, {
  required Dio dio,
}) async {
  final id = spotifyPlaylistIdFromUrl(rawUrl);
  if (id == null) {
    throw const PlaylistMatchException(
      'That is not a public Spotify playlist link '
      '(open.spotify.com/playlist/…).',
    );
  }
  final Response<String> res;
  try {
    res = await dio.get<String>(
      'https://open.spotify.com/embed/playlist/$id',
      options: Options(
        responseType: ResponseType.plain,
        headers: {'Accept': 'text/html'},
      ),
    );
  } on DioException catch (e) {
    final status = e.response?.statusCode;
    throw PlaylistMatchException(
      status == 404
          ? 'Spotify says that playlist does not exist or is private.'
          : 'Could not reach Spotify (${status ?? 'network error'}). '
                'Check the connection, or use a playlist file.',
    );
  }
  return parseSpotifyEmbedHtml(res.data ?? '');
}
