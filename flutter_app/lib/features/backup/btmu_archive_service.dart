import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/backup/backup_service.dart';

/// Btmus 4.0 backup: ONE `.btmu` file containing ALL songs.
///
/// Format v2-archive (architecture §8): a ZIP64-capable zip whose first
/// entry is `manifest.json` (deflated), followed by `audio/<id>.<ext>`
/// and `artwork/<id>.<ext>` entries stored without compression (audio
/// and artwork are already compressed; nothing is re-encoded). The old
/// JSON `.btmu` (metadata only, [BackupService]) still imports through
/// the old path; [BtmuArchiveService.isArchiveBackup] tells them apart.
///
/// Safety properties:
/// * Export streams file -> archive (never loads a song or the whole
///   archive into memory), fails before writing if any audio file is
///   missing, writes to a `.partial` sibling and renames on success,
///   and deletes the partial on cancel/failure. Originals are never
///   touched.
/// * Restore validates EVERY entry (paths, duplicates, symlinks,
///   methods, sizes, ratio, manifest schema, manifest/entry
///   cross-checks) before writing anything, stages extraction to a
///   unique `restore_staging-*` directory beside the audio directory,
///   verifies size + SHA-256 per song while streaming, dedups by
///   SHA-256, then commits. Any failure rolls back inserted rows,
///   created playlists and moved files; the library is otherwise
///   untouched.
///
/// Known limit: the `archive` package encoder/decoder is synchronous
/// per file, so cancellation and progress are observed between files
/// (and between 1 MB chunks when extracting stored entries), not in
/// the middle of encoding one very large song.
typedef BtmuBackupProgress = void Function(double fraction, String label);

/// Cooperative cancellation for export/restore.
class BtmuCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}

/// Thrown when the user cancels an export or restore. The partial
/// archive / staging area has already been cleaned up.
class BtmuBackupCancelled extends BackupError {
  const BtmuBackupCancelled(super.message);
}

/// What an export would contain, for the pre-export UI.
class BtmuBackupEstimate {
  final int trackCount;

  /// Audio + artwork bytes the archive will hold (for missing audio
  /// files, the size recorded in the library is used, so the number
  /// still reflects the intended backup size).
  final int totalBytes;

  /// Tracks whose audio file is not on disk. Export refuses to run
  /// while this is non-zero; the UI should warn first.
  final int missingFileCount;

  const BtmuBackupEstimate({
    required this.trackCount,
    required this.totalBytes,
    required this.missingFileCount,
  });
}

/// Read-only preview of an archive backup, from the manifest and the
/// zip central directory only (nothing is extracted).
class BtmuArchivePreview {
  final DateTime? createdAt;
  final String? appVersion;
  final int trackCount;
  final int playlistCount;

  /// Audio + artwork bytes recorded in the manifest.
  final int totalBytes;

  /// Tracks whose SHA-256 is not in the current library.
  final int newTrackCount;

  /// Tracks already in the library by SHA-256 (including duplicate
  /// hashes inside the archive itself).
  final int alreadyInLibraryCount;

  const BtmuArchivePreview({
    required this.createdAt,
    required this.appVersion,
    required this.trackCount,
    required this.playlistCount,
    required this.totalBytes,
    required this.newTrackCount,
    required this.alreadyInLibraryCount,
  });
}

/// Outcome of a successful restore.
class BtmuArchiveRestoreReport {
  final int addedTracks;
  final int alreadyInLibrary;
  final int playlistsCreated;
  final int playlistsSkipped;

  /// Non-secret settings carried by the backup, secret-looking keys
  /// already stripped. The UI decides which keys to apply (allowlist).
  final Map<String, Object?> restoredSettings;

  const BtmuArchiveRestoreReport({
    required this.addedTracks,
    required this.alreadyInLibrary,
    required this.playlistsCreated,
    required this.playlistsSkipped,
    this.restoredSettings = const {},
  });

  String get summary {
    String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    final lines = <String>[
      '${plural(addedTracks, 'song')} restored with audio',
      '${plural(alreadyInLibrary, 'song')} already in your library '
          '(untouched)',
      '${plural(playlistsCreated, 'playlist')} created, '
          '$playlistsSkipped skipped (name exists)',
    ];
    return lines.join('\n');
  }
}

class BtmuArchiveService {
  /// Hard cap on total decompressed audio+artwork+manifest bytes.
  static const int maxDecompressedBytes = 20 * 1024 * 1024 * 1024;

  /// Hard cap on the manifest entry's decompressed size.
  static const int maxManifestBytes = 8 * 1024 * 1024;

  /// Hard cap on zip entry count (2 per track + manifest, so this is
  /// roughly a 100k-song library).
  static const int maxEntries = 200000;

  /// Free-space headroom required on top of the archive size at export.
  static const int exportFreeSpaceHeadroomBytes = 200 * 1024 * 1024;

  static const int _chunkBytes = 1024 * 1024;
  static const _uuid = Uuid();
  static final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
  static final _secretKeyPattern = RegExp(
    r'token|password|secret|key|credential|auth|bearer|cookie|session|private',
    caseSensitive: false,
  );

  final LibraryRepository library;
  final PlaylistRepository playlists;

  /// Directory restored audio files are committed into.
  final Directory audioDirectory;

  /// Directory restored artwork is committed into. Defaults to an
  /// `artwork` directory beside [audioDirectory].
  final Directory? artworkDirectory;

  /// Supplies current settings for export. Secret-looking keys (any key
  /// containing token/password/secret/key/credential, case-insensitive,
  /// at any nesting level) are stripped before writing.
  final Map<String, Object?> Function()? settingsProvider;

  /// Reports free bytes on the destination volume, or null when
  /// unknown. Export requires totalBytes + 200 MB when this returns a
  /// value; restore requires room for the new songs being staged.
  final Future<int?> Function()? freeSpaceBytesProvider;

  final String appVersion;

  BtmuArchiveService({
    required this.library,
    required this.playlists,
    required this.audioDirectory,
    this.artworkDirectory,
    this.settingsProvider,
    this.freeSpaceBytesProvider,
    this.appVersion = '4.0.0',
  });

  Directory get _artworkDirectory =>
      artworkDirectory ??
      Directory(p.join(audioDirectory.parent.path, 'artwork'));

  // MARK: - Format detection

  /// True when [file] starts with the zip local-file magic
  /// `PK\x03\x04` (the new archive backup), false for the old JSON
  /// `.btmu`, a missing file, or anything else.
  static Future<bool> isArchiveBackup(File file) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open();
      final head = await raf.read(4);
      return head.length == 4 &&
          head[0] == 0x50 && // P
          head[1] == 0x4B && // K
          head[2] == 0x03 &&
          head[3] == 0x04;
    } on FileSystemException {
      return false;
    } finally {
      await raf?.close();
    }
  }

  // MARK: - Estimate

  Future<BtmuBackupEstimate> estimate() async {
    final tracks = await library.getAllTracks();
    var totalBytes = 0;
    var missing = 0;
    for (final track in tracks) {
      final audio = await _resolveAudioFile(track);
      if (audio == null) {
        missing++;
        totalBytes += track.fileSizeBytes;
      } else {
        totalBytes += await audio.length();
      }
      final artwork = await _resolveArtworkFile(track);
      if (artwork != null) totalBytes += await artwork.length();
    }
    return BtmuBackupEstimate(
      trackCount: tracks.length,
      totalBytes: totalBytes,
      missingFileCount: missing,
    );
  }

  // MARK: - Export

  /// Writes the whole library (songs included) to [destination] as one
  /// `.btmu` archive. Streams throughout; on cancel/failure the partial
  /// file is deleted and [destination] is left as it was.
  Future<File> exportToFile(
    File destination, {
    BtmuBackupProgress? onProgress,
    BtmuCancelToken? cancelToken,
  }) async {
    final tracks = await library.getAllTracks();
    final allPlaylists = await playlists.getAllPlaylists();

    // Resolve every file and hash BEFORE writing anything, so a backup
    // is never silently incomplete.
    final prepared = <_PreparedTrack>[];
    final missingTitles = <String>[];
    final usedStems = <String>{};
    var totalBytes = 0;
    for (final track in tracks) {
      _throwIfCancelled(cancelToken, 'Backup cancelled.');
      final audio = await _resolveAudioFile(track);
      if (audio == null) {
        missingTitles.add(track.title);
        continue;
      }
      final audioLength = await audio.length();
      final sha = await _hashForExport(track, audio, audioLength);
      final artwork = await _resolveArtworkFile(track);
      final artworkLength = artwork == null ? 0 : await artwork.length();
      final stem = _uniqueStem(track.id, usedStems);
      final audioExt = _extensionFor(audio.path, track.format);
      final artworkExt =
          artwork == null ? null : _extensionFor(artwork.path, 'jpg');
      prepared.add(
        _PreparedTrack(
          track: track,
          audioFile: audio,
          audioLength: audioLength,
          sha256: sha,
          artworkFile: artwork,
          artworkLength: artworkLength,
          audioEntryPath: 'audio/$stem.$audioExt',
          artworkEntryPath:
              artwork == null ? null : 'artwork/$stem.$artworkExt',
        ),
      );
      totalBytes += audioLength + artworkLength;
    }
    if (missingTitles.isNotEmpty) {
      final shown = missingTitles.take(3).join(', ');
      final more = missingTitles.length > 3
          ? ' and ${missingTitles.length - 3} more'
          : '';
      throw BackupError(
        'Cannot back up: ${missingTitles.length} '
        'song${missingTitles.length == 1 ? '' : 's'} '
        '${missingTitles.length == 1 ? 'is' : 'are'} missing from this '
        'device ($shown$more). A backup with missing songs would be '
        'incomplete, so nothing was written.',
      );
    }

    if (freeSpaceBytesProvider != null) {
      final free = await freeSpaceBytesProvider!();
      if (free != null && free < totalBytes + exportFreeSpaceHeadroomBytes) {
        throw BackupError(
          'Not enough free space for the backup: it needs about '
          '${_formatBytes(totalBytes + exportFreeSpaceHeadroomBytes)} '
          'free, but only ${_formatBytes(free)} is available.',
        );
      }
    }

    final manifest = <String, Object?>{
      'btmusBackup': 2,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'appVersion': appVersion,
      'counts': {
        'tracks': prepared.length,
        'playlists': allPlaylists.length,
      },
      'totalBytes': totalBytes,
      'tracks': [
        for (final item in prepared)
          <String, Object?>{
            'id': item.track.id,
            'title': item.track.title,
            'artist': item.track.artist,
            'album': item.track.album,
            'genre': item.track.genre,
            'durationSeconds': item.track.durationSeconds,
            'format': item.track.format,
            'originalFileName': p.basename(item.track.localFilePath),
            'fileSizeBytes': item.audioLength,
            'sha256': item.sha256,
            'path': item.audioEntryPath,
            'artworkPath': item.artworkEntryPath,
            'isFavorite': item.track.isFavorite,
            'playCount': item.track.playCount,
            'lastPlayedAtMs': item.track.lastPlayedAtMs,
            'addedAtMs': item.track.addedAtMs,
            'sourceProvider': item.track.sourceProvider,
            'bpm': item.track.bpm,
            'energyScore': item.track.energyScore,
          },
      ],
      'playlists': [
        for (final playlist in allPlaylists)
          <String, Object?>{
            'name': playlist.name,
            'description': playlist.description,
            'trackIds': playlist.trackIds,
          },
      ],
      'settings': _sanitizeSettings(settingsProvider?.call() ?? const {}),
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));

    await destination.parent.create(recursive: true);
    final partial = File(
      '${destination.path}.partial-${_uniqueSuffix()}',
    );

    ZipFileEncoder? encoder;
    try {
      encoder = ZipFileEncoder()..create(partial.path);
      // Manifest FIRST, deflated (ArchiveFile defaults to compress).
      encoder.addArchiveFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
      );
      onProgress?.call(0, 'Writing backup…');

      var doneBytes = 0;
      void report(String label) {
        final fraction =
            totalBytes == 0 ? 1.0 : (doneBytes / totalBytes).clamp(0.0, 1.0);
        onProgress?.call(fraction, label);
      }

      for (final item in prepared) {
        _throwIfCancelled(cancelToken, 'Backup cancelled.');
        // Let the UI breathe / a cancel land between files; the
        // encoder itself is synchronous per file.
        await Future<void>.delayed(Duration.zero);
        _throwIfCancelled(cancelToken, 'Backup cancelled.');
        final audioEntry = ArchiveFile.stream(
          item.audioEntryPath,
          item.audioLength,
          InputFileStream(item.audioFile.path),
        )..compress = false; // STORE: already compressed, no re-encode.
        encoder.addArchiveFile(audioEntry);
        doneBytes += item.audioLength;
        report('Backing up ${item.track.title}');

        final artwork = item.artworkFile;
        if (artwork != null && item.artworkEntryPath != null) {
          _throwIfCancelled(cancelToken, 'Backup cancelled.');
          final artworkEntry = ArchiveFile.stream(
            item.artworkEntryPath!,
            item.artworkLength,
            InputFileStream(artwork.path),
          )..compress = false;
          encoder.addArchiveFile(artworkEntry);
          doneBytes += item.artworkLength;
          report('Backing up ${item.track.title}');
        }
      }
      _throwIfCancelled(cancelToken, 'Backup cancelled.');
      await encoder.close();
      encoder = null;

      if (!await partial.exists() || await partial.length() == 0) {
        throw const BackupError('Backup failed: no archive was written.');
      }
      // Replace the destination only now that the archive is complete.
      if (await destination.exists()) {
        await destination.delete();
      }
      await partial.rename(destination.path);
      onProgress?.call(1, 'Backup complete');
      return destination;
    } catch (e) {
      try {
        await encoder?.close();
      } catch (_) {
        // Best effort; the partial file is deleted below either way.
      }
      await _deleteQuietly(partial);
      if (e is BackupError) rethrow;
      throw BackupError('Backup failed: $e');
    }
  }

  // MARK: - Inspect

  /// Validates the archive and previews a restore without extracting
  /// any audio or writing anything.
  Future<BtmuArchivePreview> inspect(File file) async {
    final opened = await _openAndValidate(file);
    try {
      final existing = await library.getAllTracks();
      final counts = _countNewVsAlready(opened.manifest, existing);
      return BtmuArchivePreview(
        createdAt: opened.manifest.createdAt,
        appVersion: opened.manifest.appVersion,
        trackCount: opened.manifest.tracks.length,
        playlistCount: opened.manifest.playlists.length,
        totalBytes: opened.manifest.totalBytes,
        newTrackCount: counts.newCount,
        alreadyInLibraryCount: counts.alreadyCount,
      );
    } finally {
      opened.close();
    }
  }

  // MARK: - Restore

  /// Restores an archive backup transactionally. Nothing is written
  /// unless [confirm] is true (show [inspect] first). Existing songs
  /// (by SHA-256) and playlists (by name) are never overwritten.
  Future<BtmuArchiveRestoreReport> restore(
    File file, {
    bool confirm = false,
    BtmuBackupProgress? onProgress,
    BtmuCancelToken? cancelToken,
  }) async {
    if (!confirm) {
      throw const BackupError(
        'Restore requires explicit confirmation. Show a backup preview '
        'first and call restore with confirm: true.',
      );
    }
    final opened = await _openAndValidate(file);
    final manifest = opened.manifest;

    Directory? staging;
    final insertedTracks = <Track>[];
    final createdPlaylistIds = <String>[];
    final movedFiles = <File>[];
    try {
      final existingTracks = await library.getAllTracks();
      final existingPlaylists = await playlists.getAllPlaylists();
      final existingBySha = <String, Track>{
        for (final t in existingTracks)
          if (t.sha256.isNotEmpty) t.sha256.toLowerCase(): t,
      };
      final existingIds = {for (final t in existingTracks) t.id};

      // Decide new vs already-have before extracting anything.
      final resolvedIdByManifestId = <String, String>{};
      final newTracks = <_ManifestTrack>[];
      final seenSha = <String>{};
      var alreadyCount = 0;
      for (final entry in manifest.tracks) {
        final existing = existingBySha[entry.sha256];
        if (existing != null) {
          resolvedIdByManifestId[entry.id] = existing.id;
          alreadyCount++;
        } else if (!seenSha.add(entry.sha256)) {
          // Same song twice in the archive: the first copy wins, this
          // one resolves to it once inserted (filled in below).
          alreadyCount++;
        } else {
          newTracks.add(entry);
        }
      }
      final newBytes = newTracks.fold<int>(
        0,
        (sum, t) => sum + t.fileSizeBytes + t.artworkSizeBytes,
      );

      if (freeSpaceBytesProvider != null && newBytes > 0) {
        final free = await freeSpaceBytesProvider!();
        if (free != null && free < newBytes) {
          throw BackupError(
            'Not enough free space to restore: the new songs need '
            '${_formatBytes(newBytes)}, but only '
            '${_formatBytes(free)} is available.',
          );
        }
      }

      // Stage: extract + verify new songs only. Already-have songs are
      // not copied at all.
      await audioDirectory.create(recursive: true);
      staging = Directory(
        p.join(
          audioDirectory.parent.path,
          'restore_staging-${_uniqueSuffix()}',
        ),
      );
      await staging.create(recursive: true);

      final stagedAudio = <String, File>{}; // manifest track id -> file
      final stagedArtwork = <String, File>{};
      var extractedBytes = 0;
      void reportExtract(String label) {
        final fraction =
            newBytes == 0 ? 1.0 : (extractedBytes / newBytes).clamp(0.0, 1.0);
        onProgress?.call(fraction, label);
      }

      for (final entry in newTracks) {
        _throwIfCancelled(cancelToken, 'Restore cancelled.');
        final audioDest = File(
          p.join(staging.path, 'audio', p.basename(entry.path)),
        );
        await audioDest.parent.create(recursive: true);
        await _extractEntry(
          opened.entries[entry.path]!,
          audioDest,
          expectedSize: entry.fileSizeBytes,
          expectedSha256: entry.sha256,
          label: entry.title,
          cancelToken: cancelToken,
          onChunk: (bytes) {
            extractedBytes += bytes;
            reportExtract('Restoring ${entry.title}');
          },
        );
        stagedAudio[entry.id] = audioDest;

        final artworkPath = entry.artworkPath;
        if (artworkPath != null) {
          _throwIfCancelled(cancelToken, 'Restore cancelled.');
          final artworkDest = File(
            p.join(staging.path, 'artwork', p.basename(artworkPath)),
          );
          await artworkDest.parent.create(recursive: true);
          await _extractEntry(
            opened.entries[artworkPath]!,
            artworkDest,
            expectedSize: entry.artworkSizeBytes,
            expectedSha256: null,
            label: entry.title,
            cancelToken: cancelToken,
            onChunk: (bytes) {
              extractedBytes += bytes;
              reportExtract('Restoring ${entry.title}');
            },
          );
          stagedArtwork[entry.id] = artworkDest;
        }
      }

      // Commit: move files in (collision-safe, never overwrite), then
      // insert rows. Everything is tracked for rollback.
      await _artworkDirectory.create(recursive: true);
      final newIdBySha = <String, String>{};
      for (final entry in newTracks) {
        _throwIfCancelled(cancelToken, 'Restore cancelled.');
        var newId = _uuid.v4();
        while (existingIds.contains(newId)) {
          newId = _uuid.v4();
        }
        existingIds.add(newId);

        final audioExt = _extensionFor(entry.path, entry.format);
        final audioDest = await _collisionSafeFile(
          audioDirectory,
          '$newId.$audioExt',
        );
        movedFiles.add(audioDest);
        await _moveFile(stagedAudio[entry.id]!, audioDest);

        String? artworkDestPath;
        final stagedArt = stagedArtwork[entry.id];
        if (stagedArt != null && entry.artworkPath != null) {
          final artworkExt = _extensionFor(entry.artworkPath!, 'jpg');
          final artworkDest = await _collisionSafeFile(
            _artworkDirectory,
            '$newId.$artworkExt',
          );
          movedFiles.add(artworkDest);
          await _moveFile(stagedArt, artworkDest);
          artworkDestPath = artworkDest.path;
        }

        final track = Track(
          id: newId,
          title: entry.title,
          artist: entry.artist,
          album: entry.album,
          genre: entry.genre,
          durationSeconds: entry.durationSeconds,
          localFilePath: audioDest.path,
          artworkPath: artworkDestPath,
          format: entry.format,
          fileSizeBytes: entry.fileSizeBytes,
          sha256: entry.sha256,
          sourceProvider: entry.sourceProvider,
          isFavorite: entry.isFavorite,
          playCount: entry.playCount,
          lastPlayedAtMs: entry.lastPlayedAtMs,
          addedAtMs: entry.addedAtMs > 0
              ? entry.addedAtMs
              : DateTime.now().millisecondsSinceEpoch,
          bpm: entry.bpm,
          energyScore: entry.energyScore,
        );
        await library.insertTrack(track);
        insertedTracks.add(track);
        resolvedIdByManifestId[entry.id] = newId;
        newIdBySha[entry.sha256] = newId;
        onProgress?.call(1, 'Adding ${entry.title} to your library');
      }
      // Duplicate-hash entries inside the archive resolve to the copy
      // that was inserted (or the pre-existing track).
      for (final entry in manifest.tracks) {
        resolvedIdByManifestId.putIfAbsent(
          entry.id,
          () =>
              newIdBySha[entry.sha256] ??
              existingBySha[entry.sha256]?.id ??
              entry.id,
        );
      }

      // Playlists: skip existing names, create the rest with resolved
      // track ids (deduped, order preserved, unknown ids ignored).
      final existingNames = {
        for (final pl in existingPlaylists) pl.name.trim().toLowerCase(),
      };
      var playlistsCreated = 0;
      var playlistsSkipped = 0;
      for (final entry in manifest.playlists) {
        _throwIfCancelled(cancelToken, 'Restore cancelled.');
        final key = entry.name.trim().toLowerCase();
        if (key.isEmpty || existingNames.contains(key)) {
          playlistsSkipped++;
          continue;
        }
        final created = await playlists.createPlaylist(
          name: entry.name,
          description: entry.description,
        );
        createdPlaylistIds.add(created.id);
        existingNames.add(key);
        final added = <String>{};
        for (final manifestTrackId in entry.trackIds) {
          final resolved = resolvedIdByManifestId[manifestTrackId];
          if (resolved != null && added.add(resolved)) {
            await playlists.addTrackToPlaylist(created.id, resolved);
          }
        }
        playlistsCreated++;
      }

      onProgress?.call(1, 'Restore complete');
      return BtmuArchiveRestoreReport(
        addedTracks: insertedTracks.length,
        alreadyInLibrary: alreadyCount,
        playlistsCreated: playlistsCreated,
        playlistsSkipped: playlistsSkipped,
        restoredSettings: manifest.settings,
      );
    } catch (e) {
      // Roll back in reverse dependency order, best effort each step:
      // playlists, then track rows (the real deleteTrack also removes
      // the audio file), then any moved files still present.
      for (final playlistId in createdPlaylistIds.reversed) {
        try {
          await playlists.deletePlaylist(playlistId);
        } catch (_) {}
      }
      for (final track in insertedTracks.reversed) {
        try {
          await library.deleteTrack(track);
        } catch (_) {}
      }
      for (final moved in movedFiles.reversed) {
        await _deleteQuietly(moved);
      }
      if (e is BackupError) rethrow;
      throw BackupError(
        'Restore failed: $e Your library was left unchanged.',
      );
    } finally {
      if (staging != null) {
        try {
          if (await staging.exists()) {
            await staging.delete(recursive: true);
          }
        } catch (_) {}
      }
      opened.close();
    }
  }

  // MARK: - Archive opening + validation

  /// Reads the central directory, validates every entry, parses and
  /// strictly validates the manifest, and cross-checks manifest
  /// against entries. Writes nothing.
  Future<_OpenedArchive> _openAndValidate(File file) async {
    if (!await file.exists()) {
      throw const BackupError('Backup file not found.');
    }
    if (!await isArchiveBackup(file)) {
      throw const BackupFormatException(
        'Not a Btmus archive backup (no zip header). Old JSON .btmu '
        'backups restore through the old backup path.',
      );
    }
    await _precheckCentralDirectory(file);

    final input = InputFileStream(file.path);
    ZipDecoder decoder;
    Archive archive;
    try {
      decoder = ZipDecoder();
      archive = decoder.decodeBuffer(input);
    } catch (e) {
      input.closeSync();
      throw BackupFormatException('Corrupt backup archive: $e');
    }

    try {
      final headers = decoder.directory.fileHeaders;
      if (headers.length > maxEntries) {
        throw BackupFormatException(
          'Backup has too many entries (${headers.length}); '
          'the limit is $maxEntries.',
        );
      }

      final seenNames = <String>{};
      var totalDecompressed = 0;
      for (final header in headers) {
        final name = header.filename;
        _validateEntryName(name);
        if (!seenNames.add(name.toLowerCase())) {
          throw BackupFormatException(
            'Backup contains a duplicate entry: "$name".',
          );
        }
        final mode = (header.externalFileAttributes ?? 0) >> 16;
        if ((mode & 0xF000) == 0xA000) {
          throw BackupFormatException(
            'Backup contains a symbolic link entry: "$name".',
          );
        }
        if ((header.generalPurposeBitFlag & 0x1) != 0) {
          throw BackupFormatException(
            'Backup entry "$name" is encrypted; encrypted backups are '
            'not supported.',
          );
        }
        if (header.compressionMethod != ArchiveFile.STORE &&
            header.compressionMethod != ArchiveFile.DEFLATE) {
          throw BackupFormatException(
            'Backup entry "$name" uses unsupported compression '
            'method ${header.compressionMethod}.',
          );
        }
        final uncompressed = header.uncompressedSize ?? -1;
        final compressed = header.compressedSize ?? -1;
        if (uncompressed < 0 || compressed < 0) {
          throw BackupFormatException(
            'Backup entry "$name" has an invalid size.',
          );
        }
        if (name == 'manifest.json' && uncompressed > maxManifestBytes) {
          throw const BackupFormatException(
            'Backup manifest is too large.',
          );
        }
        // Zip-bomb ratio guard: stored audio/artwork is ~1:1 and a
        // deflated manifest is far below this.
        if (compressed > 0 &&
            uncompressed > 1024 * 1024 &&
            uncompressed / compressed > 100) {
          throw BackupFormatException(
            'Backup entry "$name" expands suspiciously '
            '($uncompressed bytes from $compressed); refusing it.',
          );
        }
        totalDecompressed += uncompressed;
        if (totalDecompressed > maxDecompressedBytes) {
          throw const BackupFormatException(
            'Backup expands beyond the 20 GB safety limit.',
          );
        }
      }

      final entries = <String, ArchiveFile>{};
      for (final entry in archive.files) {
        if (entry.isSymbolicLink) {
          throw BackupFormatException(
            'Backup contains a symbolic link entry: "${entry.name}".',
          );
        }
        entries[entry.name] = entry;
      }
      // Directory entries for audio/ and artwork/ are tolerated (some
      // zip tools add them when re-zipping) and ignored; every other
      // entry must be manifest/audio/artwork (checked by name above).
      entries.removeWhere(
        (name, entry) => name.endsWith('/') && entry.size == 0,
      );

      final manifestEntry = entries['manifest.json'];
      if (manifestEntry == null) {
        throw const BackupFormatException(
          'Not a Btmus backup: manifest.json is missing.',
        );
      }
      final manifestBytes = _readEntryBytesCapped(
        manifestEntry,
        maxManifestBytes,
      );
      final manifest = _Manifest.parse(manifestBytes);

      // Cross-check manifest <-> entries: every referenced file must
      // exist with the recorded size, and every audio/artwork entry
      // must be referenced exactly once (no smuggled extras).
      final referenced = <String>{'manifest.json'};
      var audioArtworkBytes = 0;
      for (final track in manifest.tracks) {
        final audioEntry = entries[track.path];
        if (audioEntry == null) {
          throw BackupFormatException(
            'Backup is incomplete: "${track.title}" '
            '(${track.path}) is missing from the archive.',
          );
        }
        if (audioEntry.size != track.fileSizeBytes) {
          throw BackupFormatException(
            'Backup entry ${track.path} is ${audioEntry.size} bytes '
            'but the manifest records ${track.fileSizeBytes}.',
          );
        }
        if (!referenced.add(track.path)) {
          throw BackupFormatException(
            'Backup manifest references ${track.path} twice.',
          );
        }
        audioArtworkBytes += audioEntry.size;
        final artworkPath = track.artworkPath;
        if (artworkPath != null) {
          final artworkEntry = entries[artworkPath];
          if (artworkEntry == null) {
            throw BackupFormatException(
              'Backup is incomplete: artwork $artworkPath is missing '
              'from the archive.',
            );
          }
          if (!referenced.add(artworkPath)) {
            throw BackupFormatException(
              'Backup manifest references $artworkPath twice.',
            );
          }
          track.artworkSizeBytes = artworkEntry.size;
          audioArtworkBytes += artworkEntry.size;
        }
      }
      for (final name in entries.keys) {
        if (!referenced.contains(name)) {
          throw BackupFormatException(
            'Backup contains an entry the manifest does not '
            'reference: "$name".',
          );
        }
      }
      const slackBytes = 1024 * 1024;
      if (audioArtworkBytes > manifest.totalBytes + slackBytes ||
          totalDecompressed >
              manifest.totalBytes + manifestEntry.size + slackBytes) {
        throw const BackupFormatException(
          'Backup contents are larger than the manifest declares; '
          'refusing it.',
        );
      }
      if (audioArtworkBytes != manifest.totalBytes) {
        throw BackupFormatException(
          'Backup contents ($audioArtworkBytes bytes) do not match '
          'the manifest total (${manifest.totalBytes} bytes).',
        );
      }

      return _OpenedArchive(
        input: input,
        entries: entries,
        manifest: manifest,
      );
    } catch (_) {
      input.closeSync();
      rethrow;
    }
  }

  /// Rejects anything that is not `manifest.json`, `audio/<file>` or
  /// `artwork/<file>` (plus the two tolerated directory entries),
  /// including absolute paths and `..`/backslash traversal.
  void _validateEntryName(String name) {
    BackupFormatException reject(String why) =>
        BackupFormatException('Unsafe backup entry "$name": $why.');

    if (name.isEmpty) throw reject('empty name');
    if (name.contains('\\')) {
      throw reject('backslash path separators are not allowed');
    }
    if (name.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(name)) {
      throw reject('absolute paths are not allowed');
    }
    for (final unit in name.codeUnits) {
      if (unit < 0x20 || unit == 0x7F) {
        throw reject('control characters are not allowed');
      }
    }
    final segments = name.split('/');
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment == '..' || segment == '.') {
        throw reject('path traversal is not allowed');
      }
      if (segment.isEmpty && i != segments.length - 1) {
        throw reject('empty path segment');
      }
    }
    if (name == 'manifest.json' || name == 'audio/' || name == 'artwork/') {
      return;
    }
    final isAudio = RegExp(r'^audio/[^/]+$').hasMatch(name);
    final isArtwork = RegExp(r'^artwork/[^/]+$').hasMatch(name);
    if (!isAudio && !isArtwork) {
      throw reject(
        'only manifest.json, audio/<file> and artwork/<file> '
        'entries belong in a Btmus backup',
      );
    }
  }

  /// Cheap guard before the decoder loads the central directory into
  /// memory: parse the End Of Central Directory record from the tail
  /// of the file and refuse absurd entry counts / directory sizes.
  /// Zip64 sentinels defer to the post-decode header checks.
  Future<void> _precheckCentralDirectory(File file) async {
    final length = await file.length();
    if (length < 22) {
      throw const BackupFormatException('Backup archive is truncated.');
    }
    final tailLength = min(length, 22 + 65535);
    final raf = await file.open();
    try {
      await raf.setPosition(length - tailLength);
      final tail = await raf.read(tailLength);
      // Scan backwards for the EOCD signature PK\x05\x06 whose comment
      // length exactly reaches the end of file.
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tail[i] != 0x50 ||
            tail[i + 1] != 0x4B ||
            tail[i + 2] != 0x05 ||
            tail[i + 3] != 0x06) {
          continue;
        }
        final commentLength = tail[i + 20] | (tail[i + 21] << 8);
        if (i + 22 + commentLength != tail.length) continue;
        final entries = tail[i + 10] | (tail[i + 11] << 8);
        final centralSize = tail[i + 12] |
            (tail[i + 13] << 8) |
            (tail[i + 14] << 16) |
            (tail[i + 15] << 24);
        if (entries != 0xFFFF && entries > maxEntries) {
          throw BackupFormatException(
            'Backup has too many entries ($entries); '
            'the limit is $maxEntries.',
          );
        }
        if (centralSize != 0xFFFFFFFF && centralSize > 128 * 1024 * 1024) {
          throw const BackupFormatException(
            'Backup central directory is implausibly large.',
          );
        }
        return;
      }
      throw const BackupFormatException(
        'Corrupt backup archive: no end-of-central-directory record.',
      );
    } finally {
      await raf.close();
    }
  }

  // MARK: - Entry extraction (streaming, verified)

  /// Streams [entry] to [destination], counting and hashing as it
  /// goes. Throws if the decompressed size exceeds the declared size
  /// (lying-header bomb guard), or if final size/hash mismatch.
  Future<void> _extractEntry(
    ArchiveFile entry,
    File destination, {
    required int expectedSize,
    required String? expectedSha256,
    required String label,
    BtmuCancelToken? cancelToken,
    void Function(int bytes)? onChunk,
  }) async {
    final output = OutputFileStream(destination.path);
    final sink = _GuardedSink(
      output,
      maxBytes: expectedSize,
      hash: expectedSha256 != null,
      onBytes: onChunk,
    );
    try {
      final raw = entry.rawContent;
      if (raw == null) {
        throw BackupFormatException(
          'Backup entry ${entry.name} has no readable content.',
        );
      }
      raw.reset();
      if (entry.compressionType == ArchiveFile.DEFLATE) {
        // Synchronous inflate into the guarded sink; the sink throws
        // the moment output exceeds the declared size.
        Inflate.stream(raw, sink);
      } else {
        while (raw.length > 0) {
          _throwIfCancelled(cancelToken, 'Restore cancelled.');
          final count = min(_chunkBytes, raw.length);
          sink.writeBytes(raw.readBytes(count).toUint8List());
          await Future<void>.delayed(Duration.zero);
        }
      }
    } on BackupError {
      await output.close();
      rethrow;
    } catch (e) {
      await output.close();
      throw BackupFormatException(
        'Could not extract "$label" from the backup: $e',
      );
    }
    await output.close();

    if (sink.count != expectedSize) {
      throw BackupFormatException(
        'Backup entry ${entry.name} extracted to ${sink.count} bytes, '
        'expected $expectedSize. The backup is corrupt; your library '
        'was left unchanged.',
      );
    }
    if (expectedSha256 != null && sink.digestHex != expectedSha256) {
      throw BackupFormatException(
        '"$label" failed its integrity check (SHA-256 mismatch). '
        'The backup is corrupt; your library was left unchanged.',
      );
    }
  }

  /// Reads a small entry (the manifest) into memory with a hard cap on
  /// decompressed bytes, whatever the header claims.
  Uint8List _readEntryBytesCapped(ArchiveFile entry, int cap) {
    final inner = OutputStream(size: min(entry.size, cap));
    final sink = _GuardedSink(inner, maxBytes: cap, hash: false);
    final raw = entry.rawContent;
    if (raw == null) {
      throw BackupFormatException(
        'Backup entry ${entry.name} has no readable content.',
      );
    }
    raw.reset();
    try {
      if (entry.compressionType == ArchiveFile.DEFLATE) {
        Inflate.stream(raw, sink);
      } else {
        while (raw.length > 0) {
          final count = min(_chunkBytes, raw.length);
          sink.writeBytes(raw.readBytes(count).toUint8List());
        }
      }
    } on BackupError {
      rethrow;
    } catch (e) {
      throw BackupFormatException(
        'Could not read ${entry.name} from the backup: $e',
      );
    }
    if (sink.count != entry.size) {
      throw BackupFormatException(
        'Backup entry ${entry.name} is ${sink.count} bytes, '
        'expected ${entry.size}.',
      );
    }
    return Uint8List.fromList(inner.getBytes());
  }

  // MARK: - Helpers

  ({int newCount, int alreadyCount}) _countNewVsAlready(
    _Manifest manifest,
    List<Track> existing,
  ) {
    final existingSha = {
      for (final t in existing)
        if (t.sha256.isNotEmpty) t.sha256.toLowerCase(),
    };
    final seen = <String>{};
    var newCount = 0;
    var alreadyCount = 0;
    for (final track in manifest.tracks) {
      if (existingSha.contains(track.sha256) || !seen.add(track.sha256)) {
        alreadyCount++;
      } else {
        newCount++;
      }
    }
    return (newCount: newCount, alreadyCount: alreadyCount);
  }

  /// The track's audio file if it exists on disk: its recorded path,
  /// else a same-named file inside [audioDirectory] (paths recorded on
  /// another device/install).
  Future<File?> _resolveAudioFile(Track track) async {
    if (track.localFilePath.isNotEmpty) {
      final recorded = File(track.localFilePath);
      if (await recorded.exists()) return recorded;
      final local = File(
        p.join(audioDirectory.path, p.basename(track.localFilePath)),
      );
      if (await local.exists()) return local;
    }
    return null;
  }

  Future<File?> _resolveArtworkFile(Track track) async {
    final artworkPath = track.artworkPath;
    if (artworkPath == null || artworkPath.isEmpty) return null;
    final recorded = File(artworkPath);
    if (await recorded.exists()) return recorded;
    final local = File(
      p.join(_artworkDirectory.path, p.basename(artworkPath)),
    );
    if (await local.exists()) return local;
    return null; // Artwork is a cache; missing artwork never blocks backup.
  }

  /// Stored hash when it is well-formed and the recorded size still
  /// matches the file; otherwise a fresh streaming hash of the file
  /// (the file on disk is the truth the backup must describe).
  Future<String> _hashForExport(
    Track track,
    File audio,
    int audioLength,
  ) async {
    final stored = track.sha256.toLowerCase();
    if (_sha256Pattern.hasMatch(stored) && track.fileSizeBytes == audioLength) {
      return stored;
    }
    final digest = await sha256.bind(audio.openRead()).first;
    return digest.toString();
  }

  String _uniqueStem(String id, Set<String> used) {
    var stem = id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (stem.isEmpty || stem == '.' || stem == '..') {
      stem = 'track';
    }
    var candidate = stem;
    var suffix = 2;
    while (!used.add(candidate.toLowerCase())) {
      candidate = '$stem-${suffix++}';
    }
    return candidate;
  }

  String _extensionFor(String path, String fallback) {
    String clean(String value) =>
        value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final fromPath = clean(p.extension(path).replaceFirst('.', ''));
    if (fromPath.isNotEmpty && fromPath.length <= 10) return fromPath;
    final fromFallback = clean(fallback);
    if (fromFallback.isNotEmpty && fromFallback.length <= 10) {
      return fromFallback;
    }
    return 'bin';
  }

  Future<File> _collisionSafeFile(Directory dir, String fileName) async {
    final ext = p.extension(fileName);
    final stem = ext.isEmpty
        ? fileName
        : fileName.substring(0, fileName.length - ext.length);
    var candidate = File(p.join(dir.path, fileName));
    var suffix = 2;
    while (await candidate.exists()) {
      candidate = File(p.join(dir.path, '$stem-${suffix++}$ext'));
    }
    return candidate;
  }

  Future<void> _moveFile(File from, File to) async {
    try {
      await from.rename(to.path);
    } on FileSystemException {
      // Different volume: copy (streamed by the OS) then remove staged.
      await from.copy(to.path);
      await _deleteQuietly(from);
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  void _throwIfCancelled(BtmuCancelToken? token, String message) {
    if (token?.isCancelled ?? false) {
      throw BtmuBackupCancelled(message);
    }
  }

  String _uniqueSuffix() => '${DateTime.now().microsecondsSinceEpoch}-'
      '${Random.secure().nextInt(1 << 32).toRadixString(16)}';

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Strips secret-looking keys at any depth and drops values that are
  /// not JSON-safe, so settings can never smuggle credentials or crash
  /// the manifest encoder.
  static Map<String, Object?> _sanitizeSettings(
    Map<String, Object?> settings,
  ) {
    final result = <String, Object?>{};
    for (final entry in settings.entries) {
      if (_secretKeyPattern.hasMatch(entry.key)) continue;
      final value = _sanitizeValue(entry.value);
      if (!identical(value, _drop)) result[entry.key] = value;
    }
    return result;
  }

  static const Object _drop = Object();

  static Object? _sanitizeValue(Object? value) {
    if (value == null || value is bool || value is String) return value;
    if (value is num) return value.isFinite ? value : _drop;
    if (value is List) {
      final list = <Object?>[];
      for (final item in value) {
        final sanitized = _sanitizeValue(item);
        if (!identical(sanitized, _drop)) list.add(sanitized);
      }
      return list;
    }
    if (value is Map) {
      final map = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String || _secretKeyPattern.hasMatch(key)) continue;
        final sanitized = _sanitizeValue(entry.value);
        if (!identical(sanitized, _drop)) map[key] = sanitized;
      }
      return map;
    }
    return _drop;
  }
}

// MARK: - Internal types

class _PreparedTrack {
  final Track track;
  final File audioFile;
  final int audioLength;
  final String sha256;
  final File? artworkFile;
  final int artworkLength;
  final String audioEntryPath;
  final String? artworkEntryPath;

  const _PreparedTrack({
    required this.track,
    required this.audioFile,
    required this.audioLength,
    required this.sha256,
    required this.artworkFile,
    required this.artworkLength,
    required this.audioEntryPath,
    required this.artworkEntryPath,
  });
}

class _OpenedArchive {
  final InputFileStream input;
  final Map<String, ArchiveFile> entries;
  final _Manifest manifest;

  _OpenedArchive({
    required this.input,
    required this.entries,
    required this.manifest,
  });

  void close() => input.closeSync();
}

/// Counting/hashing output sink with a hard byte cap. Used for both
/// manifest reads and song extraction so a lying zip header can never
/// expand past its declared size on disk or in memory.
class _GuardedSink extends OutputStreamBase {
  final OutputStreamBase _inner;
  final int maxBytes;
  final void Function(int bytes)? onBytes;
  final _DigestSink? _digestSink;
  int count = 0;

  _GuardedSink(
    this._inner, {
    required this.maxBytes,
    required bool hash,
    this.onBytes,
  }) : _digestSink = hash ? _DigestSink() : null {
    // Wired in the body because the hash input needs the digest sink.
    if (hash) {
      _hashInputHolder = sha256.startChunkedConversion(_digestSink!);
    }
  }

  Sink<List<int>>? _hashInputHolder;

  String? get digestHex {
    _hashInputHolder?.close();
    _hashInputHolder = null;
    return _digestSink?.digest?.toString();
  }

  @override
  int get length => count;

  void _account(List<int> bytes, int len) {
    count += len;
    if (count > maxBytes) {
      throw BackupFormatException(
        'Backup entry expands beyond its declared size '
        '($maxBytes bytes); refusing it.',
      );
    }
    _hashInputHolder?.add(
      len == bytes.length ? bytes : bytes.sublist(0, len),
    );
    onBytes?.call(len);
  }

  @override
  void flush() => _inner.flush();

  /// Inflate reads back up to a 32 KB window for LZ77 matches via
  /// `output.subset(-distance, ...)`, so the sink must expose the
  /// bytes written so far. Both inner stream types support it
  /// (the file stream flushes its buffer first).
  List<int> subset(int start, [int? end]) {
    final inner = _inner;
    if (inner is OutputFileStream) return inner.subset(start, end);
    if (inner is OutputStream) return inner.subset(start, end);
    throw StateError('Guarded sink inner stream has no subset().');
  }

  @override
  void writeByte(int value) {
    _account([value & 0xFF], 1);
    _inner.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, [int? len]) {
    final effective = len ?? bytes.length;
    _account(bytes, effective);
    _inner.writeBytes(bytes, effective);
  }

  @override
  void writeInputStream(InputStreamBase stream) {
    while (stream.length > 0) {
      final count = min(BtmuArchiveService._chunkBytes, stream.length);
      writeBytes(stream.readBytes(count).toUint8List());
    }
  }

  @override
  void writeUint16(int value) =>
      writeBytes([value & 0xFF, (value >> 8) & 0xFF]);

  @override
  void writeUint32(int value) => writeBytes([
        value & 0xFF,
        (value >> 8) & 0xFF,
        (value >> 16) & 0xFF,
        (value >> 24) & 0xFF,
      ]);

  @override
  void writeUint64(int value) => writeBytes([
        for (var i = 0; i < 8; i++) (value >> (8 * i)) & 0xFF,
      ]);
}

class _DigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}

// MARK: - Manifest model + strict parsing

class _Manifest {
  final DateTime? createdAt;
  final String? appVersion;
  final int totalBytes;
  final List<_ManifestTrack> tracks;
  final List<_ManifestPlaylist> playlists;
  final Map<String, Object?> settings;

  const _Manifest({
    required this.createdAt,
    required this.appVersion,
    required this.totalBytes,
    required this.tracks,
    required this.playlists,
    required this.settings,
  });

  static _Manifest parse(Uint8List bytes) {
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (e) {
      throw BackupFormatException(
        'Backup manifest is not valid JSON: ${e.message}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupFormatException(
        'Backup manifest must be a JSON object.',
      );
    }
    final json = decoded;

    if (json['btmusBackup'] != 2) {
      throw BackupFormatException(
        'Unsupported backup format version: ${json['btmusBackup']} '
        '(expected 2).',
      );
    }

    DateTime? createdAt;
    final createdRaw = json['createdAt'];
    if (createdRaw != null) {
      if (createdRaw is! String ||
          (createdAt = DateTime.tryParse(createdRaw)) == null) {
        throw const BackupFormatException(
          'Backup manifest "createdAt" must be an ISO 8601 string.',
        );
      }
    }
    final appVersion = json['appVersion'];
    if (appVersion != null && appVersion is! String) {
      throw const BackupFormatException(
        'Backup manifest "appVersion" must be a string.',
      );
    }
    final totalBytes = json['totalBytes'];
    if (totalBytes is! int || totalBytes < 0) {
      throw const BackupFormatException(
        'Backup manifest "totalBytes" must be a non-negative integer.',
      );
    }

    final tracksRaw = json['tracks'];
    if (tracksRaw is! List) {
      throw const BackupFormatException(
        'Backup manifest "tracks" must be a list.',
      );
    }
    final playlistsRaw = json['playlists'];
    if (playlistsRaw is! List) {
      throw const BackupFormatException(
        'Backup manifest "playlists" must be a list.',
      );
    }
    final counts = json['counts'];
    if (counts is! Map<String, dynamic> ||
        counts['tracks'] != tracksRaw.length ||
        counts['playlists'] != playlistsRaw.length) {
      throw const BackupFormatException(
        'Backup manifest "counts" does not match its track/playlist '
        'lists.',
      );
    }

    final tracks = <_ManifestTrack>[];
    final seenIds = <String>{};
    for (var i = 0; i < tracksRaw.length; i++) {
      final raw = tracksRaw[i];
      if (raw is! Map<String, dynamic>) {
        throw BackupFormatException(
          'Backup manifest track #$i must be a JSON object.',
        );
      }
      final track = _ManifestTrack.parse(raw, i);
      if (!seenIds.add(track.id)) {
        throw BackupFormatException(
          'Backup manifest has a duplicate track id: "${track.id}".',
        );
      }
      tracks.add(track);
    }

    final playlists = <_ManifestPlaylist>[];
    for (var i = 0; i < playlistsRaw.length; i++) {
      final raw = playlistsRaw[i];
      if (raw is! Map<String, dynamic>) {
        throw BackupFormatException(
          'Backup manifest playlist #$i must be a JSON object.',
        );
      }
      playlists.add(_ManifestPlaylist.parse(raw, i));
    }

    final settingsRaw = json['settings'];
    var settings = <String, Object?>{};
    if (settingsRaw != null) {
      if (settingsRaw is! Map<String, dynamic>) {
        throw const BackupFormatException(
          'Backup manifest "settings" must be a JSON object.',
        );
      }
      // Strip secret-looking keys again on the way in: a hand-made
      // backup must not smuggle credentials into restored settings.
      settings = BtmuArchiveService._sanitizeSettings(
        settingsRaw.cast<String, Object?>(),
      );
    }

    return _Manifest(
      createdAt: createdAt,
      appVersion: appVersion as String?,
      totalBytes: totalBytes,
      tracks: tracks,
      playlists: playlists,
      settings: settings,
    );
  }
}

class _ManifestTrack {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String? genre;
  final int durationSeconds;
  final String format;
  final String originalFileName;
  final int fileSizeBytes;
  final String sha256;
  final String path;
  final String? artworkPath;
  final bool isFavorite;
  final int playCount;
  final int? lastPlayedAtMs;
  final int addedAtMs;
  final String sourceProvider;
  final double? bpm;
  final double? energyScore;

  /// Filled in from the archive entry during cross-checks.
  int artworkSizeBytes = 0;

  _ManifestTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.durationSeconds,
    required this.format,
    required this.originalFileName,
    required this.fileSizeBytes,
    required this.sha256,
    required this.path,
    required this.artworkPath,
    required this.isFavorite,
    required this.playCount,
    required this.lastPlayedAtMs,
    required this.addedAtMs,
    required this.sourceProvider,
    required this.bpm,
    required this.energyScore,
  });

  static _ManifestTrack parse(Map<String, dynamic> json, int index) {
    String reqString(String key, {String? fallback}) {
      final value = json[key];
      if (value == null && fallback != null) return fallback;
      if (value is! String) {
        throw BackupFormatException(
          'Backup manifest track #$index: "$key" must be a string.',
        );
      }
      return value;
    }

    String? optString(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String) {
        throw BackupFormatException(
          'Backup manifest track #$index: "$key" must be a string.',
        );
      }
      return value;
    }

    int reqInt(String key, {int fallback = 0}) {
      final value = json[key];
      if (value == null) return fallback;
      if (value is int) return value;
      throw BackupFormatException(
        'Backup manifest track #$index: "$key" must be an integer.',
      );
    }

    int? optInt(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is int) return value;
      throw BackupFormatException(
        'Backup manifest track #$index: "$key" must be an integer.',
      );
    }

    double? optDouble(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is num) return value.toDouble();
      throw BackupFormatException(
        'Backup manifest track #$index: "$key" must be a number.',
      );
    }

    final id = reqString('id');
    if (id.isEmpty) {
      throw BackupFormatException(
        'Backup manifest track #$index: "id" must not be empty.',
      );
    }
    final path = reqString('path');
    if (!RegExp(r'^audio/[^/\\]+$').hasMatch(path) ||
        path.split('/').last == '..' ||
        path.split('/').last == '.') {
      throw BackupFormatException(
        'Backup manifest track #$index: "path" must be '
        '"audio/<file>", got "$path".',
      );
    }
    final artworkPath = optString('artworkPath');
    if (artworkPath != null &&
        (!RegExp(r'^artwork/[^/\\]+$').hasMatch(artworkPath) ||
            artworkPath.split('/').last == '..' ||
            artworkPath.split('/').last == '.')) {
      throw BackupFormatException(
        'Backup manifest track #$index: "artworkPath" must be '
        '"artwork/<file>" or null, got "$artworkPath".',
      );
    }
    final sha = reqString('sha256').toLowerCase();
    if (!BtmuArchiveService._sha256Pattern.hasMatch(sha)) {
      throw BackupFormatException(
        'Backup manifest track #$index: "sha256" must be 64 hex '
        'characters.',
      );
    }
    final fileSizeBytes = reqInt('fileSizeBytes', fallback: -1);
    if (fileSizeBytes < 0) {
      throw BackupFormatException(
        'Backup manifest track #$index: "fileSizeBytes" must be a '
        'non-negative integer.',
      );
    }
    final isFavorite = json['isFavorite'];
    if (isFavorite != null && isFavorite is! bool) {
      throw BackupFormatException(
        'Backup manifest track #$index: "isFavorite" must be a '
        'boolean.',
      );
    }

    return _ManifestTrack(
      id: id,
      title: reqString('title', fallback: ''),
      artist: reqString('artist', fallback: ''),
      album: reqString('album', fallback: 'Single'),
      genre: optString('genre'),
      durationSeconds: reqInt('durationSeconds'),
      format: reqString('format', fallback: 'mp3'),
      originalFileName: reqString('originalFileName', fallback: ''),
      fileSizeBytes: fileSizeBytes,
      sha256: sha,
      path: path,
      artworkPath: artworkPath,
      isFavorite: isFavorite as bool? ?? false,
      playCount: reqInt('playCount'),
      lastPlayedAtMs: optInt('lastPlayedAtMs'),
      addedAtMs: reqInt('addedAtMs'),
      sourceProvider: reqString('sourceProvider', fallback: 'local'),
      bpm: optDouble('bpm'),
      energyScore: optDouble('energyScore'),
    );
  }
}

class _ManifestPlaylist {
  final String name;
  final String description;
  final List<String> trackIds;

  const _ManifestPlaylist({
    required this.name,
    required this.description,
    required this.trackIds,
  });

  static _ManifestPlaylist parse(Map<String, dynamic> json, int index) {
    final name = json['name'];
    if (name is! String) {
      throw BackupFormatException(
        'Backup manifest playlist #$index: "name" must be a string.',
      );
    }
    final description = json['description'];
    if (description != null && description is! String) {
      throw BackupFormatException(
        'Backup manifest playlist #$index: "description" must be a '
        'string.',
      );
    }
    final trackIdsRaw = json['trackIds'];
    if (trackIdsRaw is! List) {
      throw BackupFormatException(
        'Backup manifest playlist #$index: "trackIds" must be a list.',
      );
    }
    final trackIds = <String>[];
    for (final id in trackIdsRaw) {
      if (id is! String) {
        throw BackupFormatException(
          'Backup manifest playlist #$index: every "trackIds" entry '
          'must be a string.',
        );
      }
      trackIds.add(id);
    }
    return _ManifestPlaylist(
      name: name,
      description: description as String? ?? '',
      trackIds: trackIds,
    );
  }
}
