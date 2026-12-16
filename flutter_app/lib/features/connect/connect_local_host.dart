// Production [ConnectLibraryHost]: the real repositories and audio
// handler, nothing reimplemented. Received files go through the
// canonical LibraryRepository.importFile (magic bytes, re-hash, dedup,
// UUID destination from content, iOS embedded artwork) with
// sourceProvider 'connect', so the other phone's edited title/artist/
// album are preserved. Honest limit: Android extracts no embedded
// artwork today, so a track received on Android shows generated art
// until the deferred artwork phase — stated, not faked.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/services/btt_audio_handler.dart';
import '../../data/models/track.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/playlist_repository.dart';
import 'connect_library.dart';

Future<Directory> connectStagingDirectory() async => Directory(p.join(
    (await getApplicationDocumentsDirectory()).path, 'connect_incoming'));

class ConnectLocalHost implements ConnectLibraryHost {
  ConnectLocalHost(this._handler, this._library, this._playlists);

  final BttAudioHandler _handler;
  final LibraryRepository _library;
  final PlaylistRepository _playlists;

  static ConnectLocalTrack _local(Track t) => ConnectLocalTrack(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: t.album,
        durationSeconds: t.durationSeconds,
        localFilePath: t.localFilePath,
        format: t.format,
        fileSizeBytes: t.fileSizeBytes,
        sha256: t.sha256,
        hasArt: (t.artworkPath?.isNotEmpty ?? false),
        isFavorite: t.isFavorite,
      );

  @override
  Future<List<ConnectLocalTrack>> tracks(
          {String? query, bool favoritesOnly = false}) async =>
      [
        for (final t in await _library.getAllTracks(
            query: (query == null || query.trim().isEmpty) ? null : query,
            favoritesOnly: favoritesOnly))
          _local(t)
      ];

  @override
  Future<List<ConnectLocalPlaylist>> playlists() async => [
        for (final pl in await _playlists.getAllPlaylists())
          ConnectLocalPlaylist(id: pl.id, name: pl.name, trackIds: pl.trackIds),
      ];

  @override
  Future<ConnectLocalTrack?> trackById(String id) async {
    final track = await _library.findById(id);
    return track == null ? null : _local(track);
  }

  @override
  Future<bool> hasSha256(String sha256) async {
    final track = await _library.findBySha256(sha256);
    return track != null && await File(track.localFilePath).exists();
  }

  @override
  List<ConnectLocalTrack> queueTracks() =>
      [for (final t in _handler.currentTracks) _local(t)];

  @override
  String? get queueLabel => _handler.queueSourceLabel;

  /// Resolves ids back to real rows, preserving order and repeats.
  Future<List<Track>> _resolve(List<ConnectLocalTrack> tracks) async {
    final byId = {for (final t in await _library.getAllTracks()) t.id: t};
    return [
      for (final t in tracks)
        if (byId[t.id] != null) byId[t.id]!,
    ];
  }

  @override
  Future<void> playQueue(List<ConnectLocalTrack> tracks, int initialIndex,
      String sourceLabel) async {
    final wantedId = tracks[initialIndex].id;
    final resolved = await _resolve(tracks);
    var index = resolved.indexWhere((t) => t.id == wantedId);
    // A repeated queue entry: keep the tapped position when resolution
    // did not shift it.
    if (initialIndex < resolved.length &&
        resolved[initialIndex].id == wantedId) {
      index = initialIndex;
    }
    if (index < 0) throw StateError('track gone');
    await _handler.setTrackQueueAndPlay(resolved,
        initialIndex: index, sourceLabel: sourceLabel);
  }

  @override
  Future<void> queueTrack(ConnectLocalTrack track, {required bool next}) async {
    final resolved = await _library.findById(track.id);
    if (resolved == null) throw StateError('track gone');
    if (next) {
      await _handler.addToQueueNext(resolved);
    } else {
      await _handler.addToQueue(resolved);
    }
  }

  @override
  Future<String> importReceived(File staged, ConnectRemoteTrack track) async {
    final result = await _library.importFile(
      sourceFile: staged,
      rawTitle: track.title,
      rawArtist: track.artist.isEmpty ? null : track.artist,
      rawAlbum: track.album.isEmpty ? null : track.album,
      durationSeconds: track.durationSeconds,
      sourceProvider: 'connect',
      deleteSourceAfterCopy: true,
      // No artworkUrl: a receiver must never fetch peer-supplied URLs.
    );
    return switch (result) {
      Imported() => 'imported',
      Duplicate() => 'duplicate',
    };
  }
}
