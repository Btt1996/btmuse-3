import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/import_center/playlist_match.dart';
import 'package:btmu/features/player/mini_player.dart';

/// Playlist match (3.2): bring a track list — an M3U, CSV or JSON
/// file, a pasted list, or a public Spotify playlist link — and Btmus
/// builds a playlist from the songs already in the library, then
/// names the ones that are missing.
///
/// Said plainly in the UI, because it is the whole design: this finds
/// only music already owned. It downloads no audio from Spotify or
/// anywhere else.
class PlaylistMatchScreen extends ConsumerStatefulWidget {
  const PlaylistMatchScreen({super.key});

  @override
  ConsumerState<PlaylistMatchScreen> createState() =>
      _PlaylistMatchScreenState();
}

class _PlaylistMatchScreenState extends ConsumerState<PlaylistMatchScreen> {
  final TextEditingController _spotifyCtrl = TextEditingController();
  final TextEditingController _pasteCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  bool _busy = false;
  String? _error;
  PlaylistMatchDocument? _document;
  PlaylistMatchResult? _result;
  String? _createdName;

  @override
  void dispose() {
    _spotifyCtrl.dispose();
    _pasteCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<PlaylistMatchDocument> Function() load) async {
    setState(() {
      _busy = true;
      _error = null;
      _createdName = null;
    });
    try {
      final document = await load();
      final library = await ref.read(libraryRepositoryProvider).getAllTracks();
      final result = matchPlaylistEntries(document.entries, library);
      if (!mounted) return;
      setState(() {
        _document = document;
        _result = result;
        _nameCtrl.text = document.name;
      });
    } on PlaylistMatchException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'That track list could not be read: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFile() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['m3u', 'm3u8', 'csv', 'json', 'txt'],
      withData: false,
    );
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.single;
    // Phase 7: a playlist is text; refuse huge files before reading
    // them into memory (OOM guard).
    if (file.size > 4 * 1024 * 1024) {
      if (mounted) {
        setState(() => _error =
            'That file is too large to be a playlist (over 4 MB).');
      }
      return;
    }
    await _run(() async {
      final bytes =
          file.bytes ??
          (file.path != null ? await File(file.path!).readAsBytes() : null);
      if (bytes == null) {
        throw const PlaylistMatchException(
          'That file could not be read — pick it again.',
        );
      }
      // Playlist files in the wild are not always clean UTF-8; a bad
      // byte should cost one character, not the whole playlist.
      final content = utf8.decode(bytes, allowMalformed: true);
      if (file.name.toLowerCase().endsWith('.txt')) {
        final entries = parseTracklistText(content);
        if (entries.isEmpty) {
          throw const PlaylistMatchException('That text file lists no songs.');
        }
        return PlaylistMatchDocument(
          name: file.name.replaceAll(
            RegExp(r'\.txt$', caseSensitive: false),
            '',
          ),
          entries: entries,
        );
      }
      return parsePlaylistFile(content, file.name);
    });
  }

  Future<void> _matchPasted() async {
    await _run(() async {
      final entries = parseTracklistText(_pasteCtrl.text);
      if (entries.isEmpty) {
        throw const PlaylistMatchException(
          'Paste at least one song, one per line: Artist - Title.',
        );
      }
      return PlaylistMatchDocument(name: 'Matched playlist', entries: entries);
    });
  }

  Future<void> _matchSpotify() async {
    await _run(
      () => fetchSpotifyPlaylistMatch(
        _spotifyCtrl.text,
        dio: ref.read(apiClientProvider).dio,
      ),
    );
  }

  Future<void> _createPlaylist() async {
    final result = _result;
    if (result == null || result.matched.isEmpty || _busy) return;
    final name = _nameCtrl.text.trim().isEmpty
        ? 'Matched playlist'
        : _nameCtrl.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await ref
          .read(playlistRepositoryProvider)
          .createPlaylistWithTracks(
            name: name,
            description:
                'Matched against the library in Btmus 4.0. '
                '${result.missing.length} song(s) from the list are '
                'not in the library.',
            trackIds: [for (final t in result.matched) t.id],
          );
      ref.invalidate(playlistsProvider);
      if (mounted) setState(() => _createdName = created.name);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'The playlist could not be created: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Playlist match')),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          Text(
            'Bring a track list. Btmus builds a playlist from the songs '
            'already in your library — Telegram imports included — and '
            'names the ones you do not have. It downloads no audio: a '
            'song that is not already yours stays missing.',
            style: text.bodyMedium,
          ),
          const SizedBox(height: 18),
          _card(
            context,
            title: 'Playlist file',
            body:
                'M3U or M3U8, CSV with Title and Artist headings, '
                'JSON, or a plain text list.',
            child: FilledButton.icon(
              onPressed: _busy ? null : _pickFile,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.folder_open_rounded),
              label: const Text('Choose a playlist file'),
            ),
          ),
          const SizedBox(height: 12),
          _card(
            context,
            title: 'Public Spotify playlist',
            body:
                'Titles and artists are read from Spotify\'s public '
                'embed page — no account, no key, no audio. That page '
                'is unofficial: it lists about the first 100 songs, '
                'private playlists are not on it, and Spotify can '
                'change it any day. If it stops working, the file and '
                'pasted list above and below still do.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _spotifyCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    hintText: 'https://open.spotify.com/playlist/…',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busy ? null : _matchSpotify,
                  child: const Text('Read the track list'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card(
            context,
            title: 'Pasted track list',
            body:
                'One song per line: Artist - Title. A bare title '
                'matches only when one library song carries it.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _pasteCtrl,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: 'Artist - Title\nArtist - Title',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _busy ? null : _matchPasted,
                  child: const Text('Match this list'),
                ),
              ],
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!, style: TextStyle(color: BttColors.danger)),
          ],
          if (result != null) ...[
            const SizedBox(height: 22),
            Text(
              '${result.matched.length} of ${_document!.entries.length} '
              'songs are already yours',
              style: text.titleMedium,
            ),
            if (_document!.note != null) ...[
              const SizedBox(height: 4),
              Text(_document!.note!, style: text.labelSmall),
            ],
            if (result.duplicates > 0 || result.skipped > 0) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (result.duplicates > 0)
                    '${result.duplicates} listed twice (added once)',
                  if (result.skipped > 0)
                    '${result.skipped} empty entr${result.skipped == 1 ? 'y' : 'ies'} skipped',
                ].join(' · '),
                style: text.labelSmall,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Playlist name'),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed:
                  (_busy || result.matched.isEmpty || _createdName != null)
                  ? null
                  : _createPlaylist,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.playlist_add_check_rounded),
              label: Text(
                result.matched.isEmpty
                    ? 'Nothing owned to put in a playlist'
                    : 'Create playlist from ${result.matched.length} owned song(s)',
              ),
            ),
            if (_createdName != null) ...[
              const SizedBox(height: 10),
              Text(
                '"$_createdName" is in your playlists.',
                style: text.bodyMedium?.copyWith(color: BttColors.success),
              ),
            ],
            if (result.matched.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('ALREADY YOURS', style: text.labelSmall),
              const SizedBox(height: 6),
              for (final track in result.matched)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: BttColors.success,
                  ),
                  title: Text(track.title),
                  subtitle: Text(track.artist),
                ),
            ],
            if (result.missing.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                'NOT IN YOUR LIBRARY (${result.missing.length})',
                style: text.labelSmall,
              ),
              const SizedBox(height: 4),
              Text(
                'Import these from files or Telegram first, then match '
                'the list again. Btmus does not fetch them.',
                style: text.bodyMedium?.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              for (final entry in result.missing)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.remove_circle_outline_rounded,
                    size: 18,
                    color: BttColors.textMuted,
                  ),
                  title: Text(entry.title),
                  subtitle: entry.artist.isEmpty ? null : Text(entry.artist),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context, {
    required String title,
    required String body,
    required Widget child,
  }) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BttColors.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BttColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: text.titleMedium),
          const SizedBox(height: 6),
          Text(body, style: text.bodyMedium?.copyWith(fontSize: 12.5)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}
