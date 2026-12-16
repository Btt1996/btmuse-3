import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/import_center/my_own_video_screen.dart';
import 'package:btmu/features/import_center/playlist_match_screen.dart';
import 'package:btmu/features/telegram/telegram_screen.dart';

/// Import (3.2): five rows, nothing to configure.
///
/// Files, Telegram, Playlist match, My own video, Phone transfer —
/// the Noir Salon mockup 06 shape: a gold medallion, a name, one plain
/// sentence. Everything that used to crowd this screen (X1, X2,
/// SoundCloud, VK, Shazam, Piped/Invidious/Jamendo, custom providers,
/// backend and bridge URLs, key fields) was an honest stub behind a
/// setting nobody could fill in, and it is deleted, not hidden.
class ImportCenterScreen extends ConsumerStatefulWidget {
  const ImportCenterScreen({super.key});

  @override
  ConsumerState<ImportCenterScreen> createState() => _ImportCenterScreenState();
}

class _ImportCenterScreenState extends ConsumerState<ImportCenterScreen> {
  bool _busyLocal = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String? _lastStatus;

  Future<void> _importLocal({required bool allowMultiple}) async {
    setState(() {
      _busyLocal = true;
      _batchDone = 0;
      _batchTotal = 0;
      _lastStatus = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg'],
        allowMultiple: allowMultiple,
      );
      if (result == null || result.files.isEmpty) return;

      final repo = ref.read(libraryRepositoryProvider);
      final files = result.files.where((f) => f.path != null).toList();
      if (mounted) setState(() => _batchTotal = files.length);

      var imported = 0;
      final failures = <String>[];
      var lastTitle = '';
      var lastDuration = 0;
      var hasArtwork = false;

      for (final pf in files) {
        try {
          final track = await repo.importFileIntoLibrary(
            sourceFile: File(pf.path!),
            rawTitle: p.basenameWithoutExtension(pf.name),
            sourceProvider: 'local_file',
          );
          imported++;
          lastTitle = track.title;
          lastDuration = track.durationSeconds;
          hasArtwork = track.artworkPath != null;
        } catch (e) {
          failures.add('${pf.name}: $e');
        }
        if (mounted) setState(() => _batchDone++);
      }

      ref.invalidate(libraryTracksProvider);
      ref.invalidate(storageStatsProvider);

      if (!mounted) return;
      final summary = imported == 1 && !allowMultiple
          ? 'Imported "$lastTitle" (${lastDuration}s${hasArtwork ? ' · cover embedded' : ''}).'
          : 'Imported $imported of ${files.length} audio file(s)${failures.isNotEmpty ? ' · ${failures.length} skipped' : ''}.';
      // Inline status only — a SnackBar used to overlay the player.
      setState(
        () => _lastStatus = failures.isEmpty
            ? summary
            : '$summary\n${failures.first}',
      );
    } catch (e) {
      if (mounted) setState(() => _lastStatus = 'File import failed: $e');
    } finally {
      if (mounted) setState(() => _busyLocal = false);
    }
  }

  /// Files is one row; one file or many is asked here, not with a
  /// second row on the screen.
  Future<void> _chooseFiles() async {
    final copy = PlatformCopy.current;
    final multiple = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: BttColors.bgElevated,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.folder_open_rounded, color: BttColors.gold),
              title: Text(copy.importFromFilesTitle),
              subtitle: const Text(
                'One MP3, M4A, AAC, FLAC, WAV or OGG, with its tags and cover.',
              ),
              onTap: () => Navigator.of(sheetContext).pop(false),
            ),
            ListTile(
              leading: Icon(Icons.library_add_rounded, color: BttColors.gold),
              title: const Text('Import many at once'),
              subtitle: const Text(
                'An album or a folder\'s worth, with progress.',
              ),
              onTap: () => Navigator.of(sheetContext).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (multiple != null && mounted) {
      await _importLocal(allowMultiple: multiple);
    }
  }

  void _push(Widget screen) {
    Navigator.of(context).push(BttPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final copy = PlatformCopy.current;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Import')),
      body: ListView(
        // Always scrollable: five rows fit most screens, and a swipe
        // must still register for the folding bar.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 176),
        children: [
          Text(
            'BRING MUSIC IN',
            style: text.labelSmall?.copyWith(
              color: BttColors.gold,
              letterSpacing: 2.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Five ways in. Nothing to configure, no keys, no servers.',
            style: text.bodyMedium,
          ),
          if (_busyLocal && _batchTotal > 0) ...[
            const SizedBox(height: 14),
            LinearProgressIndicator(value: _batchDone / _batchTotal),
            const SizedBox(height: 4),
            Text(
              'Importing & extracting metadata: $_batchDone / $_batchTotal',
              style: text.labelSmall,
            ),
          ],
          if (_lastStatus != null) ...[
            const SizedBox(height: 12),
            Text(
              _lastStatus!,
              style: text.labelSmall?.copyWith(color: BttColors.goldBright),
            ),
          ],
          const SizedBox(height: 20),
          _ImportRow(
            icon: Icons.folder_open_rounded,
            title: 'Files',
            subtitle: copy.filesRowSubtitle,
            onTap: _busyLocal ? null : _chooseFiles,
          ),
          const SizedBox(height: 10),
          _ImportRow(
            icon: Icons.send_rounded,
            title: 'Telegram',
            subtitle: copy.telegramRowSubtitle,
            onTap: () => _push(const TelegramScreen()),
          ),
          const SizedBox(height: 10),
          _ImportRow(
            icon: Icons.playlist_add_check_rounded,
            title: 'Playlist match',
            subtitle:
                'A track list, matched against the music you already own.',
            onTap: () => _push(const PlaylistMatchScreen()),
          ),
          const SizedBox(height: 10),
          _ImportRow(
            icon: Icons.smart_display_outlined,
            title: 'My own video',
            subtitle: 'The file from your own channel, kept on this phone.',
            onTap: () => _push(const MyOwnVideoScreen()),
          ),
          const SizedBox(height: 10),
          _ImportRow(
            icon: Icons.swap_horiz_rounded,
            title: 'Phone transfer',
            subtitle: 'Music from your other phone, over your own Wi-Fi.',
            onTap: () => _push(const ConnectScreen()),
          ),
        ],
      ),
    );
  }
}

/// One Noir Salon import row: glass card, gold medallion, name, one
/// sentence. Colours come from the theme tokens, so the design lane's
/// palette carries this screen without edits here.
class _ImportRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _ImportRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: BttColors.bgCard,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BttColors.borderSubtle),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: BttColors.plum,
                  border: Border.all(color: BttColors.goldDeep),
                ),
                child: Icon(icon, color: BttColors.gold, size: 22),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: text.bodyMedium?.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: BttColors.textMuted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
