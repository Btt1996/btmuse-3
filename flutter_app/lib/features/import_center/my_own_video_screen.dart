import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/video_repository.dart';
import 'package:btmu/features/import_center/my_own_video.dart';
import 'package:btmu/features/player/mini_player.dart';
import 'package:btmu/features/videos/video_formats.dart';
import 'package:btmu/features/videos/video_providers.dart';

/// My own video (3.2): import a file downloaded officially from your
/// own channel — YouTube Studio's download, Google Takeout, or the
/// original export — after saying plainly that it is yours.
///
/// No link field, no downloader, no bridge server: a pasted URL
/// cannot prove ownership, so this screen does not accept one. A
/// video file lands in Videos, an audio file in the Library, each
/// through the same repository (hashing, dedup, validation) as every
/// other import.
class MyOwnVideoScreen extends ConsumerStatefulWidget {
  const MyOwnVideoScreen({super.key});

  @override
  ConsumerState<MyOwnVideoScreen> createState() => _MyOwnVideoScreenState();
}

class _MyOwnVideoScreenState extends ConsumerState<MyOwnVideoScreen> {
  bool _confirmedOwn = false;
  bool _busy = false;
  String? _status;
  String? _error;

  Future<void> _pickAndImport() async {
    if (!_confirmedOwn || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final platform = currentVideoPlatform;
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ownVideoPickerExtensions(platform),
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      if (picked.path == null) {
        setState(() => _error = 'That file could not be read — pick it again.');
        return;
      }
      final file = File(picked.path!);
      switch (ownVideoDestination(picked.name, platform)) {
        case OwnVideoDestination.videos:
          final imported = await ref
              .read(videoRepositoryProvider)
              .importFile(
                sourceFile: file,
                originalFileName: picked.name,
                platform: platform,
              );
          ref.invalidate(videosProvider);
          if (!mounted) return;
          setState(
            () => _status = switch (imported) {
              VideoImported(:final video) => '"${video.title}" is in Videos.',
              VideoDuplicate(:final existingVideo) =>
                '"${existingVideo.title}" was already in Videos — '
                    'nothing was copied twice.',
            },
          );
        case OwnVideoDestination.library:
          try {
            final track = await ref
                .read(libraryRepositoryProvider)
                .importFileIntoLibrary(
                  sourceFile: file,
                  rawTitle: p.basenameWithoutExtension(picked.name),
                  sourceProvider: 'local_file',
                );
            ref.invalidate(libraryTracksProvider);
            ref.invalidate(storageStatsProvider);
            if (mounted) {
              setState(() => _status = '"${track.title}" is in your Library.');
            }
          } on DuplicateTrackFailure catch (e) {
            if (mounted) setState(() => _status = e.message);
          }
        case OwnVideoDestination.unsupported:
          setState(
            () => _error =
                '"${picked.name}" is not a video or audio file Btmus can '
                'offer on this phone. ${videoFormatNote(platform)}',
          );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('My own video')),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: BttColors.bgCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BttColors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your channel, your file', style: text.titleMedium),
                const SizedBox(height: 6),
                Text(
                  'Download the video officially first — YouTube Studio '
                  '(Content → ⋮ → Download), Google Takeout, or your '
                  'original export — then bring the file here. Btmus '
                  'takes no links and downloads nothing itself: a link '
                  'cannot prove a video is yours, the file from your '
                  'own channel can. A video goes to Videos, an audio '
                  'file to your Library.',
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _confirmedOwn,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _confirmedOwn = v ?? false),
                  title: const Text(
                    'This is my own video, or I have the right to keep '
                    'this copy.',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: (_confirmedOwn && !_busy) ? _pickAndImport : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.folder_open_rounded),
                  label: Text(_busy ? 'Importing…' : 'Choose the file'),
                ),
                if (!_confirmedOwn) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Confirm the sentence above first.',
                    style: text.labelSmall,
                  ),
                ],
              ],
            ),
          ),
          if (_status != null) ...[
            const SizedBox(height: 14),
            Text(
              _status!,
              style: text.bodyMedium?.copyWith(color: BttColors.success),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: TextStyle(color: BttColors.danger)),
          ],
        ],
      ),
    );
  }
}
