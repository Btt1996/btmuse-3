// Btmus Connect 3.2 library/transfer models + the local host seam.
//
// Wire rule, enforced by construction: [ConnectRemoteTrack] is the only
// track shape that crosses the channel and it has no file path, artwork
// path/URL, Telegram id, play history or source fields to leak. The
// local path lives only on [ConnectLocalTrack], which is never encoded.
// No Flutter, no database here — the service adapts the real
// repositories/handler to [ConnectLibraryHost], tests use an in-memory
// library with temp files.
import 'dart:io';
import 'dart:math';

const String connectCapLibrary = 'library1';
const String connectCapTransfer = 'xfer1';

const int connectLibraryPageSize = 50;
const int connectSnapshotMaxTracks = 10000;
const int connectIndexMaxPlaylists = 200;
const int connectChunkBytes = 24 * 1024;
const int connectAckWindowChunks = 8;
const int connectMaxTransferBytes = 1024 * 1024 * 1024; // 1 GiB hard cap
const int connectLargeTransferBytes = 100 * 1024 * 1024; // confirm above
const int connectMinTransferBytes = 1024;

final RegExp connectSha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Strips control characters and truncates peer/local text for the wire
/// and for DB-bound metadata. Counts runes, so Arabic titles are cut on
/// character boundaries, never inside one.
String connectCleanText(Object? value, int maxChars) {
  if (value is! String) return '';
  final runes =
      value.runes.where((r) => r >= 0x20 && r != 0x7F).toList(growable: false);
  final kept = runes.length <= maxChars ? runes : runes.sublist(0, maxChars);
  return String.fromCharCodes(kept).trim();
}

bool connectValidWireId(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= 128 &&
    !value.runes.any((r) => r < 0x20 || r == 0x7F);

/// A track as the other phone may see it: metadata only.
class ConnectRemoteTrack {
  const ConnectRemoteTrack({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSeconds = 0,
    this.format = '',
    this.fileSizeBytes = 0,
    this.sha256 = '',
    this.hasArt = false,
    this.isFavorite = false,
  });

  /// The OWNER's track id — opaque to the requester, the only address
  /// play/transfer accept (never a path, never the SHA: hashes can be
  /// empty or duplicated).
  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationSeconds;

  /// Display only. Received files are typed by magic bytes at import.
  final String format;
  final int fileSizeBytes;

  /// Dedup key / "already on this phone" badge. May be empty for legacy
  /// rows; the owner hashes on demand before any transfer.
  final String sha256;
  final bool hasArt;
  final bool isFavorite;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'durationSeconds': durationSeconds,
        'format': format,
        'fileSizeBytes': fileSizeBytes,
        'sha256': sha256,
        'hasArt': hasArt,
        'isFavorite': isFavorite,
      };

  /// Null for a malformed entry; everything else is clamped/cleaned, so a
  /// buggy or hostile paired peer cannot push unbounded strings or sizes
  /// into the UI or the database.
  static ConnectRemoteTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, Object?>();
    if (!connectValidWireId(j['id'])) return null;
    int asInt(Object? v, int max) => v is num ? v.toInt().clamp(0, max) : 0;
    final sha = j['sha256'];
    final title = connectCleanText(j['title'], 300);
    return ConnectRemoteTrack(
      id: j['id'] as String,
      title: title.isEmpty ? 'Untitled' : title,
      artist: connectCleanText(j['artist'], 300),
      album: connectCleanText(j['album'], 300),
      durationSeconds: asInt(j['durationSeconds'], 24 * 3600),
      format: connectCleanText(j['format'], 16),
      fileSizeBytes: asInt(j['fileSizeBytes'], 1 << 40),
      sha256: sha is String && connectSha256Pattern.hasMatch(sha) ? sha : '',
      hasArt: j['hasArt'] == true,
      isFavorite: j['isFavorite'] == true,
    );
  }

  ConnectRemoteTrack copyWith({int? fileSizeBytes, String? sha256}) =>
      ConnectRemoteTrack(
        id: id,
        title: title,
        artist: artist,
        album: album,
        durationSeconds: durationSeconds,
        format: format,
        fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
        sha256: sha256 ?? this.sha256,
        hasArt: hasArt,
        isFavorite: isFavorite,
      );

  ConnectRemoteTrack truncated(int textChars) => ConnectRemoteTrack(
        id: id,
        title: connectCleanText(title, textChars),
        artist: connectCleanText(artist, textChars),
        album: connectCleanText(album, textChars),
        durationSeconds: durationSeconds,
        format: format,
        fileSizeBytes: fileSizeBytes,
        sha256: sha256,
        hasArt: hasArt,
        isFavorite: isFavorite,
      );
}

/// A local track. [localFilePath] stays on this phone, always.
class ConnectLocalTrack {
  const ConnectLocalTrack({
    required this.id,
    required this.title,
    required this.localFilePath,
    this.artist = '',
    this.album = '',
    this.durationSeconds = 0,
    this.format = '',
    this.fileSizeBytes = 0,
    this.sha256 = '',
    this.hasArt = false,
    this.isFavorite = false,
  });

  final String id;
  final String title;
  final String localFilePath;
  final String artist;
  final String album;
  final int durationSeconds;
  final String format;
  final int fileSizeBytes;
  final String sha256;
  final bool hasArt;
  final bool isFavorite;

  ConnectRemoteTrack toRemote() => ConnectRemoteTrack(
        id: id,
        title: connectCleanText(title, 200),
        artist: connectCleanText(artist, 200),
        album: connectCleanText(album, 200),
        durationSeconds: durationSeconds.clamp(0, 24 * 3600),
        format: connectCleanText(format, 16),
        fileSizeBytes: max(0, fileSizeBytes),
        sha256: connectSha256Pattern.hasMatch(sha256) ? sha256 : '',
        hasArt: hasArt,
        isFavorite: isFavorite,
      );
}

class ConnectLocalPlaylist {
  const ConnectLocalPlaylist({
    required this.id,
    required this.name,
    this.trackIds = const [],
  });
  final String id;
  final String name;
  final List<String> trackIds;
}

class ConnectPlaylistSummary {
  const ConnectPlaylistSummary({
    required this.id,
    required this.name,
    required this.count,
  });
  final String id;
  final String name;
  final int count;
}

class ConnectLibraryIndex {
  const ConnectLibraryIndex({
    required this.total,
    required this.favorites,
    required this.playlists,
    required this.queueLength,
    this.queueLabel,
  });
  final int total;
  final int favorites;
  final List<ConnectPlaylistSummary> playlists;
  final int queueLength;
  final String? queueLabel;
}

class ConnectLibraryPage {
  const ConnectLibraryPage({
    required this.snapshot,
    required this.page,
    required this.pages,
    required this.total,
    required this.tracks,
  });
  final String snapshot;
  final int page;
  final int pages;
  final int total;
  final List<ConnectRemoteTrack> tracks;
  bool get hasMore => page + 1 < pages;
}

/// A browse/play/transfer request that could not run. [code] is stable
/// (`update_peer`, `not_shared`, `gone`, `missing_file`, `busy`,
/// `rate_limited`, `snapshot_expired`, `timeout`, `unreachable`, …);
/// [message] is safe to show.
class ConnectFeatureException implements Exception {
  const ConnectFeatureException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

enum ConnectTransferDirection { sending, receiving }

/// Live transfer state for the UI. One active transfer per peer.
class ConnectTransferInfo {
  const ConnectTransferInfo({
    required this.peerId,
    required this.peerName,
    required this.xferId,
    required this.title,
    required this.direction,
    required this.bytesDone,
    required this.totalBytes,
    this.batchIndex,
    this.batchTotal,
  });
  final String peerId;
  final String peerName;
  final String xferId;
  final String title;
  final ConnectTransferDirection direction;
  final int bytesDone;
  final int totalBytes;
  final int? batchIndex;
  final int? batchTotal;
  double get fraction =>
      totalBytes <= 0 ? 0 : (bytesDone / totalBytes).clamp(0.0, 1.0);
}

/// A push waiting for this phone's explicit consent.
class ConnectPendingOffer {
  const ConnectPendingOffer({
    required this.peerId,
    required this.peerName,
    required this.xferId,
    required this.track,
    required this.sizeBytes,
    required this.sha256,
    required this.expiresAt,
  });
  final String peerId;
  final String peerName;
  final String xferId;
  final ConnectRemoteTrack track;
  final int sizeBytes;
  final String sha256;
  final DateTime expiresAt;
}

/// How a transfer ended. Codes: `imported`, `duplicate`, `declined`,
/// `cancelled`, `disconnected`, `hash_mismatch`, `invalid_audio`,
/// `too_large`, `needs_confirmation`, `busy`, `gone`, `missing_file`,
/// `timeout`, `error`.
class ConnectTransferOutcome {
  const ConnectTransferOutcome(this.code, this.message, {this.title = ''});
  final String code;
  final String message;
  final String title;
  bool get ok => code == 'imported' || code == 'duplicate';
  @override
  String toString() => '$code: $message';
}

/// Everything the engine needs from this phone. Production is the
/// service's adapter over LibraryRepository / PlaylistRepository / the
/// audio handler; tests are in-memory.
abstract interface class ConnectLibraryHost {
  /// Library order (newest first). [query] search runs HERE, owner-side —
  /// the browsing phone never downloads the whole library to filter it.
  Future<List<ConnectLocalTrack>> tracks({
    String? query,
    bool favoritesOnly = false,
  });
  Future<List<ConnectLocalPlaylist>> playlists();
  Future<ConnectLocalTrack?> trackById(String id);

  /// True only when a row with [sha256] exists AND its file is on disk.
  Future<bool> hasSha256(String sha256);

  List<ConnectLocalTrack> queueTracks();
  String? get queueLabel;

  Future<void> playQueue(
    List<ConnectLocalTrack> tracks,
    int initialIndex,
    String sourceLabel,
  );
  Future<void> queueTrack(ConnectLocalTrack track, {required bool next});

  /// Imports a SHA-verified staged file through the app's canonical
  /// import (magic bytes, re-hash, dedup, UUID destination). Returns
  /// `imported` or `duplicate`; throws for invalid audio. The staged
  /// file is consumed either way in production.
  Future<String> importReceived(File staged, ConnectRemoteTrack track);
}
