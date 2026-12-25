import 'dart:io';
import 'package:btmu/app/widgets/scroll_linked_item.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/addons/addons_screen.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/import_center/my_own_video_screen.dart';
import 'package:btmu/features/import_center/youtube_import_screen.dart';
import 'package:btmu/features/import_center/playlist_match_screen.dart';
import 'package:btmu/features/playlist_import/playlist_import_screen.dart';
import 'package:btmu/features/telegram/telegram_screen.dart';

/// Import (design v2, 07-import): eyebrow IMPORT, "Music flows in",
/// staggered glass cards with liquid island discs.
///
/// All five real import actions stay, mapped onto the v2 cards
/// honestly: "Music provider" is the Phase 4 provider extension,
/// Telegram keeps its own card (pill CONNECTED only when a bot token
/// is actually stored), "Playlist file or link" is
/// Playlist match (M3U/M3U8/link, matched to songs already owned —
/// nothing is downloaded), then Files, My own video and Phone
/// transfer. Everything that used to crowd this screen (X1, X2,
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
  bool _providerConnected = false;

  @override
  void initState() {
    super.initState();
    _loadProviderState();
  }

  /// The provider pill is a fact, not mockup copy: CONNECTED only
  /// when a Telegram bot token is stored on this phone.
  Future<void> _loadProviderState() async {
    try {
      final token = await ref.read(credentialsStoreProvider).getTelegramToken();
      if (mounted) {
        setState(() => _providerConnected = token != null && token.isNotEmpty);
      }
    } catch (_) {
      // Secure storage unavailable (tests): pill stays CONNECT.
    }
  }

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
          : 'Imported $imported of ${files.length} ${files.length == 1 ? 'audio file' : 'audio files'}${failures.isNotEmpty ? ' · ${failures.length} skipped' : ''}.';
      // Inline status only — a SnackBar used to overlay the player.
      setState(
        () => _lastStatus =
            failures.isEmpty ? summary : '$summary\n${failures.first}',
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
    Navigator.of(context)
        .push(BttPageRoute<void>(builder: (_) => screen))
        .then((_) => _loadProviderState());
  }

  @override
  Widget build(BuildContext context) {
    final copy = PlatformCopy.current;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // No AppBar: transparent bar added 56px dead top field (U1/U2).
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        // Always scrollable: the cards fit most screens, and a swipe
        // must still register for the folding bar.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 176),
        children: [
          const V2Head(
            eyebrow: 'Import',
            headline: 'Music flows in',
            sub: 'Connect a provider once.\n'
                'It stays, like a stream into your sea.',
          ),
          if (_busyLocal && _batchTotal > 0) ...[
            const SizedBox(height: 16),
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
          const SizedBox(height: 26),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.blue,
            icon: Icons.extension_rounded,
            title: 'Addons',
            subtitle: 'Each addon is a mini-app — its own form, its own '
                'output list or file. Add or import more in Settings.',
            chevron: true,
            onTap: () => _push(const AddonsScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.blue,
            icon: Icons.send_rounded,
            title: 'Telegram',
            subtitle: 'Your Telegram bot — connect once, '
                'it stays as an extension',
            trailing: V2Pill(_providerConnected ? 'CONNECTED' : 'CONNECT'),
            indent: 0,
            onTap: () => _push(const TelegramScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.terra,
            icon: Icons.smart_display_rounded,
            title: 'YouTube',
            subtitle: 'Put a song, get it — many provider options',
            chevron: true,
            indent: 0,
            onTap: () => _push(const YoutubeImportScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.terra,
            icon: Icons.waves_rounded,
            title: 'Playlist file or link',
            subtitle: 'M3U / M3U8 auto-detected · play, download if not live',
            chevron: true,
            indent: 0,
            onTap: () => _push(const PlaylistImportScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.ivory,
            icon: Icons.playlist_add_check_rounded,
            title: 'Playlist match',
            subtitle: 'Match a playlist to songs you already own',
            chevron: true,
            onTap: () => _push(const PlaylistMatchScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.ivory,
            icon: Icons.folder_open_rounded,
            title: 'Files',
            subtitle: copy.filesRowSubtitle,
            chevron: true,
            onTap: _busyLocal ? null : _chooseFiles,
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.night,
            icon: Icons.smart_display_outlined,
            title: 'My own video',
            subtitle: 'The file from your own channel, kept on this phone',
            chevron: true,
            indent: 0,
            onTap: () => _push(const MyOwnVideoScreen()),
          )),
          const SizedBox(height: 13),
          ScrollLinkedItem(
              child: V2Card(
            island: V2Island.blue,
            icon: Icons.swap_horiz_rounded,
            title: 'Phone transfer',
            subtitle: 'Music from your other phone, over your own Wi-Fi',
            chevron: true,
            onTap: () => _push(const ConnectScreen()),
          )),
        ],
      ),
    );
  }
}

// ─── Design v2 shared pieces (lane-local copies; bt_sea_widgets is
// another lane's file). Values from screens.html: glass gradient
// white .11→.035, 1 px white .16 border, radius 28 cards, island
// cover discs 56 px with the liquid blob radius, pills 10.5 px
// letterspaced. ──────────────────────────────────────────────────────

/// v2 `.glass` card decoration.
BoxDecoration v2Glass({double radius = 28}) => BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x1CFAF9F5), Color(0x09FAF9F5)],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x29FAF9F5)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x73000000),
          blurRadius: 44,
          offset: Offset(0, 20),
        ),
      ],
    );

/// v2 eyebrow + headline + sub block (`.head`).
class V2Head extends StatelessWidget {
  final String eyebrow;
  final String headline;
  final String sub;
  const V2Head({
    super.key,
    required this.eyebrow,
    required this.headline,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          style: const TextStyle(
            color: Color(0x9EFAF9F5),
            fontSize: 10.5,
            letterSpacing: 2.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          headline,
          style: const TextStyle(
            color: Color(0xFFFAF9F5),
            fontSize: 40,
            height: 0.98,
            letterSpacing: -0.4,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          sub,
          style: const TextStyle(
            color: Color(0xA8FAF9F5),
            fontSize: 14,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

enum V2Island { blue, terra, ivory, night }

/// v2 liquid island disc (`.cover`): blob radius, white glyph, gloss.
///
/// Colour proportions (Ahmed, 2026-12-17): 52% dominant liquid /
/// 25% fixed ivory-neutral-grey-brown / 18% other palette colour /
/// 5% crimson (#8B192E) #8B192E as a liquid current in the pour. Dark base
/// stays dark — the ivory band is a muted neutral, never bright
/// paper. Radial stops carry the proportions across the disc.
class V2IslandDisc extends StatelessWidget {
  final V2Island kind;
  final IconData icon;
  final double size;
  const V2IslandDisc({
    super.key,
    required this.kind,
    required this.icon,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    final (dominant, accent) = switch (kind) {
      V2Island.blue => (const Color(0xFF6D2797), const Color(0xFFC04D36)),
      V2Island.terra => (const Color(0xFFC04D36), const Color(0xFF6D2797)),
      V2Island.ivory => (const Color(0xFFB8AE9C), const Color(0xFF6D2797)),
      V2Island.night => (const Color(0xFF06384D), const Color(0xFFC04D36)),
    };
    // Fixed 25% neutral: ivory -> grey-brown, same on every disc.
    const neutralLight = Color(0xFFCFC8B8);
    const neutralDark = Color(0xFF8A8172);
    // Blob radius 34% 66% 58% 42% / 44% 38% 62% 56% of the disc.
    final r = BorderRadius.only(
      topLeft: Radius.elliptical(size * 0.34, size * 0.44),
      topRight: Radius.elliptical(size * 0.66, size * 0.38),
      bottomRight: Radius.elliptical(size * 0.58, size * 0.62),
      bottomLeft: Radius.elliptical(size * 0.42, size * 0.56),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.3,
          // 55 dominant / 25 neutral / 18 accent / 2 red rim.
          colors: [
            Color.lerp(dominant, Colors.white, 0.18)!,
            dominant,
            neutralLight,
            neutralDark,
            accent,
            const Color(0xFF8B192E),
          ],
          stops: const [0, 0.52, 0.68, 0.77, 0.95, 1.0],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(
          children: [
            // Gloss.
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.45, -0.65),
                    radius: 0.9,
                    colors: [
                      Colors.white.withValues(alpha: 0.34),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: Icon(
                icon,
                size: size * 0.42,
                color: kind == V2Island.ivory
                    ? const Color(0xFF06384D)
                    : Colors.white,
              ),
            ),
            // The 2%: one tiny crimson (#8B192E) dot, nothing more.
          ],
        ),
      ),
    );
  }
}

/// v2 `.pill` (blue) / `.pill.terra`.
class V2Pill extends StatelessWidget {
  final String label;
  final bool terra;
  const V2Pill(this.label, {super.key, this.terra = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: terra
            ? const Color(0xFFC04D36).withValues(alpha: 0.32)
            : const Color(0xFF9B2D86).withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: terra
              ? const Color(0xFFD51240).withValues(alpha: 0.5)
              : const Color(0xFFFF9BB0).withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: terra ? const Color(0xFFFFD9CC) : const Color(0xFFBFE9F7),
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
        ),
      ),
    );
  }
}

/// v2 list card: island disc, title, sub, then pill or chevron.
/// [indent] is the v2 stagger (alternate cards pushed 24 px right).
class V2Card extends StatelessWidget {
  final V2Island island;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final bool chevron;
  final double indent;
  final VoidCallback? onTap;

  const V2Card({
    super.key,
    required this.island,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.chevron = false,
    this.indent = 0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: v2Glass(),
            child: Row(
              children: [
                V2IslandDisc(kind: island, icon: icon),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Color(0xFFFAF9F5),
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Color(0x9EFAF9F5),
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ] else if (chevron) ...[
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Color(0x8CFAF9F5),
                    size: 20,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
