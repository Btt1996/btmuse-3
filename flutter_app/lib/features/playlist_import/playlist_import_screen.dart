import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/video_repository.dart';
import 'package:btmu/features/import_center/import_center_screen.dart'
    show V2Head, v2Glass;
import 'package:btmu/features/playlist_import/m3u_parser.dart';
import 'package:btmu/features/playlist_import/playlist_service.dart';
import 'package:btmu/features/playlist_import/remote_video_player_screen.dart';
import 'package:btmu/features/playlist_import/stream_audio_player_screen.dart';
import 'package:btmu/features/videos/video_providers.dart';

/// Phase 3 intake: paste a playlist link or browse for a playlist
/// file. M3U/M3U8 are detected by content, never by name.
class PlaylistImportScreen extends ConsumerStatefulWidget {
  const PlaylistImportScreen({super.key});

  @override
  ConsumerState<PlaylistImportScreen> createState() =>
      _PlaylistImportScreenState();
}

class _PlaylistImportScreenState extends ConsumerState<PlaylistImportScreen> {
  final _link = TextEditingController();
  final _service = PlaylistService();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _open(ParsedPlaylist playlist, String label) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      BttPageRoute<void>(
        builder: (_) =>
            PlaylistBrowseScreen(playlist: playlist, sourceLabel: label),
      ),
    );
  }

  Future<void> _loadLink() async {
    final raw = _link.text.trim();
    if (raw.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final url = SafeUrl.parseAndValidate(raw);
      final playlist = await _service.loadFromUrl(url);
      await _open(playlist, url.host);
    } catch (e) {
      if (mounted) setState(() => _error = _plain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _browseFile() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['m3u', 'm3u8', 'txt'],
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final playlist = await _service.loadFromFile(File(path));
      await _open(playlist, p.basename(path));
    } catch (e) {
      if (mounted) setState(() => _error = _plain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _plain(Object e) => switch (e) {
        PlaylistServiceException(:final message) => message,
        SafeUrlException(:final message) => message,
        _ => 'Could not open that playlist: $e',
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Color(0xFFFAF9F5)),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 176),
        children: [
          const V2Head(
            eyebrow: 'Playlist',
            headline: 'A sea of channels',
            sub: 'Paste an M3U / M3U8 link or browse for a playlist '
                'file. Play anything; download what is not live.',
          ),
          const SizedBox(height: 26),
          Container(
            decoration: v2Glass(),
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _link,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  style: const TextStyle(color: Color(0xFFFAF9F5)),
                  decoration: const InputDecoration(
                    labelText: 'Playlist link',
                    labelStyle: TextStyle(color: Color(0xA8FAF9F5)),
                    hintText: 'https://…/playlist.m3u8',
                    hintStyle: TextStyle(color: Color(0x66FAF9F5)),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Color(0x40FAF9F5)),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Color(0xFFFAF9F5)),
                    ),
                  ),
                  onSubmitted: (_) => _loadLink(),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _loadLink,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFAF9F5),
                    foregroundColor: const Color(0xFF141413),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  child: Text(_busy ? 'Opening…' : 'Open playlist'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _browseFile,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Browse playlist file'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFAF9F5),
                    side: const BorderSide(color: Color(0x40FAF9F5)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: const TextStyle(
                color: Color(0xFFFFD9CC),
                fontSize: 14,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Browse one parsed playlist: catalog entries grouped/searchable,
/// or a single HLS stream card. Play every entry; download only
/// what is not live (live shows LIVE and no download button once
/// known, and the service refuses live downloads regardless).
class PlaylistBrowseScreen extends ConsumerStatefulWidget {
  final ParsedPlaylist playlist;
  final String sourceLabel;

  const PlaylistBrowseScreen({
    super.key,
    required this.playlist,
    required this.sourceLabel,
  });

  @override
  ConsumerState<PlaylistBrowseScreen> createState() =>
      _PlaylistBrowseScreenState();
}

class _PlaylistBrowseScreenState extends ConsumerState<PlaylistBrowseScreen> {
  final _service = PlaylistService();
  final _search = TextEditingController();
  String? _group;
  String? _status;
  final Set<String> _liveUrls = {};
  final Set<String> _drmUrls = {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<PlaylistEntry> get _visible {
    final q = _search.text.trim().toLowerCase();
    return widget.playlist.entries.where((e) {
      if (_group != null && e.group != _group) return false;
      if (q.isEmpty) return true;
      return e.title.toLowerCase().contains(q) ||
          (e.group ?? '').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _play(PlaylistEntry entry) async {
    try {
      SafeUrl.validate(entry.url);
    } on SafeUrlException catch (e) {
      setState(() => _status = e.message);
      return;
    }
    switch (entry.kind) {
      case PlaylistEntryKind.audioFile:
        await Navigator.of(context).push(BttPageRoute<void>(
          builder: (_) => StreamAudioPlayerScreen(
            url: entry.url,
            title: entry.title,
            group: entry.group,
            logoUrl: _safeLogo(entry),
          ),
        ));
      case PlaylistEntryKind.videoFile:
      case PlaylistEntryKind.unknown:
        await Navigator.of(context).push(BttPageRoute<void>(
          builder: (_) => RemoteVideoPlayerScreen(
            url: entry.url,
            title: entry.title,
            group: entry.group,
          ),
        ));
      case PlaylistEntryKind.hlsStream:
      case PlaylistEntryKind.nestedPlaylist:
        setState(() => _status = 'Opening "${entry.title}"…');
        try {
          final probe = await _service.probeEntry(entry);
          if (!mounted) return;
          if (probe.isLive) _liveUrls.add(entry.url.toString());
          if (probe.isDrmProtected) _drmUrls.add(entry.url.toString());
          final resolved = probe.resolved;
          if (resolved != null &&
              resolved.kind == PlaylistKind.catalog) {
            setState(() => _status = null);
            await Navigator.of(context).push(BttPageRoute<void>(
              builder: (_) => PlaylistBrowseScreen(
                playlist: resolved,
                sourceLabel: entry.title,
              ),
            ));
            return;
          }
          setState(() => _status = null);
          // HLS in a catalog is a channel: video player, live or VOD.
          await Navigator.of(context).push(BttPageRoute<void>(
            builder: (_) => RemoteVideoPlayerScreen(
              url: entry.url,
              title: entry.title,
              group: entry.group,
              isLive: probe.isLive,
            ),
          ));
        } catch (e) {
          if (mounted) {
            setState(() => _status = 'Could not open: $e');
          }
        }
    }
  }

  Uri? _safeLogo(PlaylistEntry entry) {
    final logo = entry.logoUrl;
    if (logo == null) return null;
    try {
      return SafeUrl.validate(logo);
    } catch (_) {
      return null; // Blocked logo host: island placeholder instead.
    }
  }

  Future<void> _download(PlaylistEntry entry) async {
    final cancel = SafeCancelToken();
    var progressText = 'Downloading "${entry.title}"…';
    void Function(void Function())? dialogSetState;
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          dialogSetState = setDialogState;
          return AlertDialog(
            backgroundColor: const Color(0xFF1A1A18),
            title: const Text(
              'Downloading',
              style: TextStyle(color: Color(0xFFFAF9F5)),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LinearProgressIndicator(
                  color: Color(0xFFFAF9F5),
                  backgroundColor: Color(0x33FAF9F5),
                ),
                const SizedBox(height: 12),
                Text(
                  progressText,
                  style: const TextStyle(color: Color(0xA8FAF9F5)),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cancel.cancel();
                  Navigator.of(dialogContext).pop();
                },
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    ));
    try {
      final downloaded = await _service.downloadEntry(
        entry,
        cancelToken: cancel,
        onProgress: (received, total) {
          progressText = total != null && total > 0
              ? '"${entry.title}" — $received / $total'
              : '"${entry.title}" — $received bytes';
          dialogSetState?.call(() {});
        },
      );
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      await _importDownloaded(entry, downloaded);
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      setState(() => _status = switch (e) {
            PlaylistServiceException(:final message) => message,
            SafeUrlException(:final message) => message,
            _ => 'Download failed: $e',
          });
    }
  }

  Future<void> _importDownloaded(
    PlaylistEntry entry,
    DownloadedEntry downloaded,
  ) async {
    try {
      if (downloaded.isVideo) {
        if (downloaded.assembledHls) {
          // Concatenated TS is not a remuxed MP4 and iOS AVPlayer
          // may refuse it; Videos only offers mp4/mov/m4v (+mkv/
          // webm Android). Say so plainly instead of fake-importing.
          setState(() => _status =
              '"${entry.title}" downloaded as assembled .ts segments. '
              'Btmus does not remux yet, and this phone\'s video '
              'player may not play .ts — it was not added to Videos.');
          return;
        }
        final result = await ref.read(videoRepositoryProvider).importFile(
              sourceFile: downloaded.file,
              originalFileName: '${entry.title}.${downloaded.extension}',
            );
        ref.invalidate(videosProvider);
        if (!mounted) return;
        setState(() => _status = switch (result) {
              VideoImported(:final video) =>
                '"${video.title}" is in Videos.',
              VideoDuplicate(:final existingVideo) =>
                '"${existingVideo.title}" was already in Videos.',
            });
      } else {
        try {
          final track =
              await ref.read(libraryRepositoryProvider).importFileIntoLibrary(
                    sourceFile: downloaded.file,
                    rawTitle: entry.title,
                    sourceProvider: 'playlist',
                  );
          ref.invalidate(libraryTracksProvider);
          ref.invalidate(storageStatsProvider);
          if (mounted) {
            setState(() => _status = '"${track.title}" is in your Library.');
          }
        } on DuplicateTrackFailure catch (e) {
          if (mounted) setState(() => _status = e.message);
        }
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Import failed: $e');
    } finally {
      try {
        if (await downloaded.file.exists()) await downloaded.file.delete();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlist = widget.playlist;
    final isStream = playlist.kind == PlaylistKind.hlsMaster ||
        playlist.kind == PlaylistKind.hlsMedia;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Color(0xFFFAF9F5)),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 176),
        children: [
          V2Head(
            eyebrow: 'Playlist · ${widget.sourceLabel}',
            headline: isStream
                ? (playlist.isLive ? 'Live stream' : 'Stream')
                : '${playlist.entries.length} entries',
            sub: isStream
                ? (playlist.isLive
                    ? 'Live: play only, no download.'
                    : 'Finished stream: play or download.')
                : 'Tap to play. Download what is not live.',
          ),
          if (_status != null) ...[
            const SizedBox(height: 14),
            Text(
              _status!,
              style: const TextStyle(
                color: Color(0xFFFFD9CC),
                fontSize: 14,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 22),
          if (isStream) _streamCard(playlist),
          if (!isStream) ...[
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Color(0xFFFAF9F5)),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded,
                    color: Color(0xA8FAF9F5)),
                hintText: 'Search entries',
                hintStyle: TextStyle(color: Color(0x66FAF9F5)),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0x40FAF9F5)),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0xFFFAF9F5)),
                ),
              ),
            ),
            if (playlist.groups.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _groupChip('All', _group == null,
                      () => setState(() => _group = null)),
                  for (final g in playlist.groups.take(24))
                    _groupChip(g, _group == g,
                        () => setState(() => _group = g)),
                ],
              ),
            ],
            const SizedBox(height: 16),
            for (final entry in _visible.take(300)) _entryCard(entry),
            if (_visible.length > 300)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Showing first 300 — search or pick a group.',
                  style: TextStyle(color: Color(0xA8FAF9F5)),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _groupChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      labelStyle: TextStyle(
        color: selected
            ? const Color(0xFF141413)
            : const Color(0xFFFAF9F5),
        fontWeight: FontWeight.w700,
      ),
      backgroundColor: const Color(0x1CFAF9F5),
      selectedColor: const Color(0xFFFAF9F5),
      side: const BorderSide(color: Color(0x40FAF9F5)),
      showCheckmark: false,
    );
  }

  Widget _streamCard(ParsedPlaylist playlist) {
    final url = playlist.baseUrl;
    return Container(
      decoration: v2Glass(),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                playlist.isLive
                    ? Icons.sensors_rounded
                    : Icons.play_circle_rounded,
                color: const Color(0xFFFAF9F5),
              ),
              const SizedBox(width: 10),
              Text(
                playlist.isLive ? 'LIVE' : 'VOD',
                style: const TextStyle(
                  color: Color(0xFFFAF9F5),
                  letterSpacing: 2.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (playlist.isDrmProtected) ...[
                const SizedBox(width: 10),
                const Text(
                  'DRM — download never promised',
                  style: TextStyle(color: Color(0xFFFFD9CC), fontSize: 12),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: url == null
                ? null
                : () => Navigator.of(context).push(BttPageRoute<void>(
                      builder: (_) => RemoteVideoPlayerScreen(
                        url: url,
                        title: widget.sourceLabel,
                        isLive: playlist.isLive,
                      ),
                    )),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Play'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFAF9F5),
              foregroundColor: const Color(0xFF141413),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          if (!playlist.isLive && !playlist.isDrmProtected && url != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _download(PlaylistEntry(
                title: widget.sourceLabel,
                url: url,
                kind: PlaylistEntryKind.hlsStream,
              )),
              icon: const Icon(Icons.download_rounded),
              label: const Text('Download (assembled .ts)'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFAF9F5),
                side: const BorderSide(color: Color(0x40FAF9F5)),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _entryCard(PlaylistEntry entry) {
    final key = entry.url.toString();
    final knownLive = _liveUrls.contains(key);
    final knownDrm = _drmUrls.contains(key);
    final logo = _safeLogo(entry);
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Container(
        decoration: v2Glass(radius: 24),
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: 52,
              height: 52,
              child: logo == null
                  ? const ColoredBox(
                      color: Color(0xFF06384D),
                      child: Icon(Icons.waves_rounded,
                          color: Color(0xFFFAF9F5)),
                    )
                  : Image.network(
                      logo.toString(),
                      cacheWidth: 104,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const ColoredBox(
                        color: Color(0xFF06384D),
                        child: Icon(Icons.waves_rounded,
                            color: Color(0xFFFAF9F5)),
                      ),
                    ),
            ),
          ),
          title: Text(
            entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFFAF9F5),
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            [
              if (entry.group != null) entry.group!,
              if (knownLive) 'LIVE · play only',
              if (knownDrm) 'DRM',
              if (!knownLive && !knownDrm)
                entry.kind == PlaylistEntryKind.hlsStream
                    ? 'Stream'
                    : entry.isVideo
                        ? 'Video'
                        : 'Audio',
            ].join(' · '),
            style: const TextStyle(color: Color(0xA8FAF9F5)),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.play_arrow_rounded,
                    color: Color(0xFFFAF9F5)),
                tooltip: 'Play',
                onPressed: () => _play(entry),
              ),
              if (!knownLive && !knownDrm)
                IconButton(
                  icon: const Icon(Icons.download_rounded,
                      color: Color(0xFFFAF9F5)),
                  tooltip: 'Download if not live',
                  onPressed: () => _download(entry),
                ),
            ],
          ),
          onTap: () => _play(entry),
        ),
      ),
    );
  }
}
