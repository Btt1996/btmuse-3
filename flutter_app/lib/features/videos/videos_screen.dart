import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/core/errors/app_failure.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/data/repositories/library_repository.dart'
    show formatBytes;
import 'package:btmu/data/repositories/video_repository.dart';
import 'package:btmu/features/videos/video_formats.dart';
import 'package:btmu/features/videos/video_placeholder_art.dart';
import 'package:btmu/features/videos/video_player_screen.dart';
import 'package:btmu/features/videos/video_providers.dart';

/// The video room (Btmus 3.1, mockup 06): editorial header, the most
/// recent video large, the rest as hairline rows, placeholder night
/// art instead of thumbnails, and the format truth in plain words.
///
/// Videos are a separate room on purpose — own table, own folder,
/// never the music queue, X1, backup or Telegram. The footer says
/// the backup part out loud, because a silent exclusion would only
/// be discovered after a restore.
class VideosScreen extends ConsumerWidget {
  const VideosScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const _VideosScreenBody();
  }
}

class _VideosScreenBody extends ConsumerStatefulWidget {
  const _VideosScreenBody();

  @override
  ConsumerState<_VideosScreenBody> createState() => _VideosScreenBodyState();
}

class _VideosScreenBodyState extends ConsumerState<_VideosScreenBody> {
  bool _importing = false;
  String? _importingName;

  /// Copy progress of the file being imported, 0.0–1.0, or null while
  /// hashing / between files (no honest number exists then).
  double? _copyProgress;

  // Inline status line, never a SnackBar overlaying the player —
  // the same rule the Library screen follows.
  String? _status;

  Future<void> _importVideos() async {
    if (_importing) return;
    final platform = currentVideoPlatform;
    setState(() {
      _importing = true;
      _status = null;
      _importingName = null;
      _copyProgress = null;
    });
    try {
      // Same picker pattern as the Library / Import Center, with the
      // video containers this platform can honestly offer. How iOS
      // maps these extensions to UTIs is a device test, not a claim
      // made here; a cancelled picker is simply nothing happening.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: videoExtensionsFor(platform),
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;

      final repo = ref.read(videoRepositoryProvider);
      var imported = 0;
      final notes = <String>[];
      for (final file in result.files) {
        final path = file.path;
        if (path == null) {
          notes.add('${file.name}: no readable file was handed back.');
          continue;
        }
        if (mounted) {
          setState(() {
            _importingName = file.name;
            _copyProgress = null;
          });
        }
        // Per-file catch, like the audio import: one duplicate or one
        // unreadable file must not abort the rest of the batch.
        try {
          final outcome = await repo.importFile(
            sourceFile: File(path),
            originalFileName: file.name,
            platform: platform,
            onCopyProgress: (progress) {
              if (mounted) setState(() => _copyProgress = progress);
            },
          );
          switch (outcome) {
            case VideoImported():
              imported++;
            case VideoDuplicate(:final existingVideo):
              notes.add(
                '${file.name}: already here as "${existingVideo.title}".',
              );
          }
        } catch (e) {
          notes.add(e is AppFailure ? e.message : '${file.name}: $e');
        }
      }

      ref.invalidate(videosProvider);
      if (mounted) {
        setState(() {
          _status = notes.isEmpty
              ? 'Imported $imported video(s).'
              : 'Imported $imported of ${result.files.length} video(s). '
                  '${notes.join(' ')}';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Import failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _importing = false;
          _importingName = null;
          _copyProgress = null;
        });
      }
    }
  }

  Future<void> _confirmDelete(VideoItem video) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BttColors.bgElevated,
        title: const Text('Delete this video?'),
        content: Text(
          '"${video.title}" will be removed from Btmus and the copy '
          'Btmus made (${formatBytes(video.fileSizeBytes)}) deleted '
          'from this phone. The original file you picked is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Delete', style: TextStyle(color: BttColors.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(videoRepositoryProvider).deleteVideo(video);
      ref.invalidate(videosProvider);
      if (mounted) setState(() => _status = 'Deleted "${video.title}".');
    } catch (e) {
      if (mounted) setState(() => _status = 'Delete failed: $e');
    }
  }

  void _openVideo(VideoItem video) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerScreen(video: video),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final videosAsync = ref.watch(videosProvider);
    final videos = videosAsync.valueOrNull;

    return Scaffold(
      backgroundColor: BttColors.bgObsidian,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            BttSpacing.s24,
            BttSpacing.s16,
            BttSpacing.s24,
            BttSpacing.s32,
          ),
          children: [
            Row(
              children: [
                _CircleButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  label: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const Spacer(),
                _CircleButton(
                  icon: Icons.add_rounded,
                  label: 'Import video',
                  onPressed: _importing ? null : _importVideos,
                ),
              ],
            ),
            const SizedBox(height: BttSpacing.s32),
            Container(
              width: 48,
              height: 3,
              decoration: BoxDecoration(
                gradient: BttColors.accentGradient,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: BttSpacing.s16),
            Text(
              'Videos',
              style: theme.textTheme.displayLarge?.copyWith(
                fontSize: 48,
                letterSpacing: -1.2,
                height: 1.05,
              ),
            ),
            const SizedBox(height: BttSpacing.s12),
            Text(
              'A separate room for film. Music pauses when a video opens.',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: BttColors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: BttSpacing.s24),
            _ImportButton(
              importing: _importing,
              importingName: _importingName,
              copyProgress: _copyProgress,
              onPressed: _importVideos,
            ),
            if (_status != null) ...[
              const SizedBox(height: BttSpacing.s12),
              Text(
                _status!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: BttColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: BttSpacing.s32),
            if (videos == null && videosAsync.hasError)
              _LoadError(
                error: videosAsync.error!,
                onRetry: () => ref.invalidate(videosProvider),
              )
            else if (videos == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: BttSpacing.s32),
                child: Center(
                  child: CircularProgressIndicator(
                    color: BttColors.accentPink,
                  ),
                ),
              )
            else if (videos.isEmpty)
              const _EmptyVideos()
            else ...[
              _FeaturedVideo(
                video: videos.first,
                onOpen: () => _openVideo(videos.first),
                onDelete: () => _confirmDelete(videos.first),
              ),
              if (videos.length > 1) ...[
                const SizedBox(height: BttSpacing.s32),
                Row(
                  children: [
                    Text(
                      'ON THIS PHONE',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 2.4,
                        color: BttColors.textMuted,
                      ),
                    ),
                    const SizedBox(width: BttSpacing.s16),
                    Expanded(child: Divider(color: BttColors.borderSubtle)),
                  ],
                ),
                for (final video in videos.skip(1))
                  _VideoRow(
                    video: video,
                    onOpen: () => _openVideo(video),
                    onDelete: () => _confirmDelete(video),
                  ),
              ],
            ],
            const SizedBox(height: BttSpacing.s32),
            Text(
              '${videoFormatNote(currentVideoPlatform)} A file can '
              'still hold a codec this phone cannot decode; the player '
              'says so when it happens.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BttColors.textMuted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: BttSpacing.s8),
            Text(
              'Videos stay on this phone: they are not included in '
              'Btmus backup, and they never enter the music queue.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BttColors.textMuted,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `MP4 · 18:24 · 240.0 MB`, with the duration left out while it is
/// genuinely unknown and the Android-only containers labelled.
String _videoMeta(VideoItem video) {
  final parts = <String>[video.format];
  final durationMs = video.durationMs;
  if (durationMs != null && durationMs > 0) {
    parts.add(formatVideoDuration(Duration(milliseconds: durationMs)));
  }
  parts.add(formatBytes(video.fileSizeBytes));
  if (isDeviceDependentVideoExtension(video.format)) {
    parts.add('device-dependent');
  }
  return parts.join('  ·  ');
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _CircleButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        shape: CircleBorder(side: BorderSide(color: BttColors.borderStrong)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              icon,
              size: 20,
              color: onPressed == null
                  ? BttColors.textMuted
                  : BttColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ImportButton extends StatelessWidget {
  final bool importing;
  final String? importingName;
  final double? copyProgress;
  final VoidCallback onPressed;

  const _ImportButton({
    required this.importing,
    required this.importingName,
    required this.copyProgress,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (importing) {
      final progress = copyProgress;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            importingName == null
                ? 'Opening the picker…'
                : progress == null
                    ? 'Checking $importingName…'
                    : 'Copying $importingName · ${(progress * 100).round()}%',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: BttColors.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: BttSpacing.s8),
          LinearProgressIndicator(
            value: progress,
            minHeight: 3,
            color: BttColors.accentPink,
            backgroundColor: BttColors.borderStrong,
          ),
        ],
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: BttColors.textPrimary,
          foregroundColor: BttColors.bgObsidian,
          padding: const EdgeInsets.symmetric(
            horizontal: BttSpacing.s24,
            vertical: BttSpacing.s12,
          ),
          shape: const StadiumBorder(),
        ),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('Import video'),
      ),
    );
  }
}

class _EmptyVideos extends StatelessWidget {
  const _EmptyVideos();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AspectRatio(
          aspectRatio: 16 / 9,
          child: VideoPlaceholderArt(
            seed: 'btmus-videos-empty',
            showPlayGlyph: false,
            borderRadius: 20,
          ),
        ),
        const SizedBox(height: BttSpacing.s24),
        Text('No videos yet', style: theme.textTheme.headlineMedium),
        const SizedBox(height: BttSpacing.s8),
        Text(
          'Import a video from this phone and it will live here, '
          'apart from the music. Sharbon is already waiting on the hill.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: BttColors.textSecondary,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

class _LoadError extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;

  const _LoadError({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Videos could not be loaded', style: theme.textTheme.titleLarge),
        const SizedBox(height: BttSpacing.s8),
        Text(
          '$error',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: BttColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: BttSpacing.s16),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}

class _FeaturedVideo extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  const _FeaturedVideo({
    required this.video,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BttPressScale(
          child: Semantics(
            button: true,
            label: 'Play ${video.title}',
            child: GestureDetector(
              onTap: onOpen,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: VideoPlaceholderArt(
                  seed: video.id,
                  borderRadius: 20,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: BttSpacing.s24),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    style: theme.textTheme.headlineMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: BttSpacing.s8),
                  Text(_videoMeta(video), style: theme.textTheme.labelSmall),
                ],
              ),
            ),
            _VideoMenu(onDelete: onDelete),
          ],
        ),
      ],
    );
  }
}

class _VideoRow extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  const _VideoRow({
    required this.video,
    required this.onOpen,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: BttColors.borderSubtle)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: BttSpacing.s16),
        child: Row(
          children: [
            Expanded(
              child: BttPressScale(
                child: Semantics(
                  button: true,
                  label: 'Play ${video.title}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpen,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 112,
                          height: 70,
                          child: VideoPlaceholderArt(seed: video.id),
                        ),
                        const SizedBox(width: BttSpacing.s16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                video.title,
                                style: theme.textTheme.titleMedium,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: BttSpacing.s8),
                              Text(
                                _videoMeta(video),
                                style: theme.textTheme.labelSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: BttColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _VideoMenu(onDelete: onDelete),
          ],
        ),
      ),
    );
  }
}

class _VideoMenu extends StatelessWidget {
  final VoidCallback onDelete;

  const _VideoMenu({required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Video options',
      color: BttColors.bgElevated,
      icon: Icon(Icons.more_horiz_rounded, color: BttColors.textMuted),
      onSelected: (value) {
        if (value == 'delete') onDelete();
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          value: 'delete',
          child: Text(
            'Delete video',
            style: TextStyle(color: BttColors.danger),
          ),
        ),
      ],
    );
  }
}
