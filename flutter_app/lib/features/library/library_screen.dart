// Btmus 4.0 Library — design v2 (06-library.png / screens.html), real
// data only.
//
// Composition, top to bottom, exactly as approved: the shell's BT lockup
// and Sharbon overlay are global (not redrawn here), then the eyebrow
// "LIBRARY · N SONGS OFFLINE" with the true count, the big btsansfont
// headline "Floating islands", the sub "Every song its own liquid
// island. Yours, on your phone, forever.", and glass rows — island
// thumb, title, artist · duration, chevron — at the v2 staggered
// indents (flush, +30 left, +22 right, +16 left, repeating). The old
// private-collection header, feature banner and one-card dense list are
// gone.
//
// Wiring kept: search and the All / Favourites / Artists / Albums /
// Playlists segments live compactly in glass below the headline (v2
// shows none, so they stay quiet); local-file import and Settings keep
// their buttons beside search; tapping a row plays it in the filtered
// order, long-press opens the track menu (favourite, edit metadata, add
// to playlist, delete offline file); a favourite wears a small
// terracotta heart and the loaded track wears blue eq bars instead of
// the chevron. Empty states stay honest, with an import door when the
// library is truly empty.
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/features/scan_data/scan_data_sheet.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/app/widgets/staggered_entrance.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/library/metadata_editor_sheet.dart';
import 'package:btmu/features/playlists/playlists_screen.dart';
import 'package:btmu/features/settings/settings_screen.dart';

// v2 liquid palette (screens.html).
const _terra = Color(0xFFE0704F);
const _terraDeep = Color(0xFFC04D36);
const _eqLight = Color(0xFF7FD0EE);
const _eqDeep = Color(0xFF006491);

/// v2 glass: translucent ivory gradient (11% to 3.5%), hairline ivory
/// border, deep soft shadow. No blur — the living sea shows through, and
/// list rows cost no BackdropFilter.
BoxDecoration _v2Glass({double radius = 28, bool shadow = true}) {
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        BttColors.textPrimary.withValues(alpha: 0.11),
        BttColors.textPrimary.withValues(alpha: 0.035),
      ],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: BttColors.textPrimary.withValues(alpha: 0.16),
    ),
    boxShadow: shadow
        ? const [
            BoxShadow(
              color: Color(0x73000000),
              blurRadius: 50,
              offset: Offset(0, 24),
            ),
          ]
        : null,
  );
}

/// v2 eyebrow: 10.5 px, letterspaced, ivory at 62%.
class _Eyebrow extends StatelessWidget {
  final String text;

  const _Eyebrow(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: BttColors.textPrimary.withValues(alpha: 0.82),
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 2.7,
            height: 1.2,
          ),
    );
  }
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  bool _importing = false;
  // v3.0.5, item 11: import feedback is an inline line, never a
  // SnackBar overlaying the player.
  String? _status;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importLocalFiles() async {
    setState(() {
      _importing = true;
      _status = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg'],
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;

      final repo = ref.read(libraryRepositoryProvider);
      var importedCount = 0;
      final skipped = <String>[];
      for (final file in result.files) {
        final path = file.path;
        if (path == null) continue;
        final rawTitle = p.basenameWithoutExtension(file.name);
        // Per-file catch: since b690ae1 a duplicate throws
        // DuplicateTrackFailure instead of silently "succeeding", so one
        // duplicate must not abort the rest of the batch (same pattern as
        // the Import Center). Skips are reported in the summary line.
        try {
          await repo.importFileIntoLibrary(
            sourceFile: File(path),
            rawTitle: rawTitle,
            sourceProvider: 'local_file',
          );
          importedCount++;
        } catch (e) {
          skipped.add('${file.name}: $e');
        }
      }

      ref.invalidate(libraryTracksProvider);
      ref.invalidate(storageStatsProvider);

      if (mounted) {
        final summary = skipped.isEmpty
            ? 'Imported $importedCount audio file(s) into library.'
            : 'Imported $importedCount of ${result.files.length} audio file(s) · ${skipped.length} skipped — ${skipped.first}';
        setState(() => _status = summary);
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _showTrackOptions(Track track) {
    final playlistsAsync = ref.read(playlistsProvider);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: BttColors.bgElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                track.isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: _terra,
              ),
              title: Text(
                  track.isFavorite ? 'Remove from Favourites' : 'Favourite'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await ref
                    .read(libraryRepositoryProvider)
                    .toggleFavorite(track.id, !track.isFavorite);
                ref.invalidate(libraryTracksProvider);
              },
            ),
            ListTile(
              leading: Icon(Icons.gps_fixed_rounded,
                  color: BttColors.textPrimary.withValues(alpha: 0.85)),
              title: const Text('Scan data of song'),
              subtitle: const Text('Find its real cover, stick it in the file'),
              onTap: () {
                Navigator.of(ctx).pop();
                showScanDataSheet(context, ref, track);
              },
            ),
            ListTile(
              leading: Icon(Icons.edit_rounded,
                  color: BttColors.textPrimary.withValues(alpha: 0.85)),
              title: const Text('Edit Metadata'),
              onTap: () {
                Navigator.of(ctx).pop();
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: BttColors.bgElevated,
                  builder: (_) => MetadataEditorSheet(
                    track: track,
                    onSave: (updated) async {
                      await ref
                          .read(libraryRepositoryProvider)
                          .updateTrackMetadata(updated);
                      ref.invalidate(libraryTracksProvider);
                    },
                  ),
                );
              },
            ),
            ListTile(
              leading: Icon(Icons.playlist_add_rounded,
                  color: BttColors.textPrimary.withValues(alpha: 0.85)),
              title: const Text('Add to Playlist'),
              onTap: () {
                Navigator.of(ctx).pop();
                final playlists = playlistsAsync.valueOrNull ?? [];
                if (playlists.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Create a playlist in the Playlists section of your Library first.',
                      ),
                    ),
                  );
                  return;
                }
                showModalBottomSheet<void>(
                  context: context,
                  backgroundColor: BttColors.bgElevated,
                  shape: const RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  builder: (pCtx) => SafeArea(
                    child: ListView(
                      shrinkWrap: true,
                      children: playlists
                          .map(
                            (pl) => ListTile(
                              title: Text(pl.name),
                              subtitle: Text('${pl.trackIds.length} tracks'),
                              onTap: () async {
                                await ref
                                    .read(playlistRepositoryProvider)
                                    .addTrackToPlaylist(pl.id, track.id);
                                ref.invalidate(playlistsProvider);
                                if (pCtx.mounted) Navigator.of(pCtx).pop();
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading:
                  Icon(Icons.delete_outline_rounded, color: BttColors.danger),
              title: Text('Delete Offline File',
                  style: TextStyle(color: BttColors.danger)),
              onTap: () async {
                Navigator.of(ctx).pop();
                await ref.read(libraryRepositoryProvider).deleteTrack(track);
                ref.invalidate(libraryTracksProvider);
                ref.invalidate(storageStatsProvider);
              },
            ),
          ],
        ),
      ),
    );
  }

  static const _segments = <(String, String)>[
    ('Tracks', 'All'),
    ('Favorites', 'Favourites'),
    ('Artists', 'Artists'),
    ('Albums', 'Albums'),
    ('Playlists', 'Playlists'),
  ];

  @override
  Widget build(BuildContext context) {
    final segment = ref.watch(librarySegmentProvider);
    final tracksAsync = ref.watch(libraryTracksProvider);
    final stats = ref.watch(storageStatsProvider).valueOrNull;
    final handler = ref.watch(audioHandlerProvider);
    final all = tracksAsync.valueOrNull;

    final header = _header(
      context,
      segment: segment,
      trackCount: all?.length,
      duplicates: stats?.duplicateGroupsCount ?? 0,
    );

    if (segment == 'Playlists') {
      // Playlists keeps its own list and actions inside Library.
      return SeaBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
                child: header,
              ),
              const Expanded(child: PlaylistsBody(bottomPadding: 196)),
            ],
          ),
        ),
      );
    }

    // The loaded track wears eq bars; rebuild rows when it changes.
    return StreamBuilder<Track?>(
      stream: handler.currentTrackStream,
      initialData: handler.currentTrack,
      builder: (context, snap) {
        return SeaBackground(
          child: SafeArea(
            bottom: false,
            child: CustomScrollView(
              // A swipe always registers, even on a short or empty library.
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                  sliver: SliverToBoxAdapter(child: header),
                ),
                ...tracksAsync.when(
                  loading: () => const [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ),
                  ],
                  error: (err, _) => [
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      sliver: SliverToBoxAdapter(
                        child: Container(
                          decoration: _v2Glass(radius: 28),
                          padding: const EdgeInsets.all(24),
                          child: Text('Failed to load library: $err'),
                        ),
                      ),
                    ),
                  ],
                  data: (allTracks) => _content(
                    context,
                    segment,
                    allTracks,
                    handler,
                    currentId: snap.data?.id,
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 196)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(
    BuildContext context, {
    required String segment,
    required int? trackCount,
    required int duplicates,
  }) {
    final theme = Theme.of(context).textTheme;
    final eyebrow = trackCount == null
        ? 'Library'
        : 'Library · ${seaCount(trackCount)} '
            '${trackCount == 1 ? 'song' : 'songs'} offline';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Eyebrow(eyebrow),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Floating islands',
              style: theme.displayLarge?.copyWith(
                fontSize: 44,
                height: 0.98,
                letterSpacing: -0.4,
                color: BttColors.textPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Every song its own liquid island.\n'
          'Yours, on your phone, forever.',
          style: theme.bodyMedium?.copyWith(
            fontSize: 14,
            height: 1.45,
            color: BttColors.textPrimary.withValues(alpha: 0.66),
          ),
        ),
        const SizedBox(height: 18),
        // Search + import + Settings, compact glass below the headline.
        Row(
          children: [
            if (segment != 'Playlists')
              Expanded(
                child: Container(
                  height: 46,
                  decoration: _v2Glass(radius: 23, shadow: false),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: theme.bodyLarge?.copyWith(
                      fontSize: 14,
                      color: BttColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Search your library',
                      hintStyle: TextStyle(
                        color: BttColors.textPrimary.withValues(alpha: 0.5),
                        fontSize: 14,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: BttColors.textPrimary.withValues(alpha: 0.65),
                        size: 19,
                      ),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                color: BttColors.textPrimary
                                    .withValues(alpha: 0.65),
                                size: 17,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 13),
                    ),
                  ),
                ),
              )
            else
              const Spacer(),
            const SizedBox(width: 10),
            _GlassCircleButton(
              icon: _importing
                  ? Icons.hourglass_top_rounded
                  : Icons.file_upload_outlined,
              tooltip: 'Import local audio',
              onPressed: _importing ? null : _importLocalFiles,
            ),
            const SizedBox(width: 10),
            _GlassCircleButton(
              icon: Icons.tune_rounded,
              tooltip: 'Settings',
              onPressed: () => Navigator.of(context).push(
                BttPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (value, label) in _segments) ...[
                _chip(context, label, selected: segment == value, onTap: () {
                  ref.read(librarySegmentProvider.notifier).state = value;
                }),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        if (duplicates > 0) ...[
          const SizedBox(height: 10),
          Text(
            '$duplicates duplicate alert(s)',
            style: theme.labelSmall?.copyWith(color: BttColors.warning),
          ),
        ],
        // Import feedback as an inline line, never a SnackBar over the player.
        if (_status != null) ...[
          const SizedBox(height: 10),
          Text(
            _status!,
            style: theme.bodyMedium?.copyWith(color: _eqLight, fontSize: 12),
          ),
        ],
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _chip(BuildContext context, String label,
      {required bool selected, required VoidCallback onTap}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
          decoration: selected
              ? BoxDecoration(
                  color: BttColors.textPrimary,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: BttColors.textPrimary.withValues(alpha: 0.25),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                )
              : _v2Glass(radius: 999, shadow: false),
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: selected
                      ? const Color(0xFF141413)
                      : BttColors.textPrimary.withValues(alpha: 0.75),
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    String segment,
    List<Track> allTracks,
    BttAudioHandler handler, {
    required String? currentId,
  }) {
    final filtered = allTracks.where((t) {
      if (segment == 'Favorites' && !t.isFavorite) return false;
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return t.title.toLowerCase().contains(q) ||
          t.artist.toLowerCase().contains(q) ||
          t.album.toLowerCase().contains(q);
    }).toList();

    if (filtered.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          sliver: SliverToBoxAdapter(
            child: _EmptyLibrary(
              trulyEmpty: allTracks.isEmpty,
              favourites: segment == 'Favorites' && allTracks.isNotEmpty,
              onImport: _importLocalFiles,
            ),
          ),
        ),
      ];
    }

    if (segment == 'Artists' || segment == 'Albums') {
      final grouped = <String, List<Track>>{};
      for (final t in filtered) {
        grouped
            .putIfAbsent(segment == 'Artists' ? t.artist : t.album, () => [])
            .add(t);
      }
      final keys = grouped.keys.toList()..sort();
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          sliver: SliverList.builder(
            itemCount: keys.length,
            itemBuilder: (context, idx) {
              final name = keys[idx];
              final group = grouped[name]!;
              return _IslandRow(
                index: idx,
                artworkPath: group.first.artworkPath,
                artworkUrl: group.first.artworkUrl,
                seed: group.first.id,
                title: name.trim().isEmpty
                    ? (segment == 'Artists'
                        ? 'Unknown artist'
                        : 'Unknown album')
                    : name,
                subtitle:
                    group.length == 1 ? '1 track' : '${group.length} tracks',
                trailing: const _Chevron(),
                onTap: () => handler.setTrackQueueAndPlay(group),
              );
            },
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        sliver: SliverList.builder(
          itemCount: filtered.length,
          itemBuilder: (context, idx) {
            final t = filtered[idx];
            final duration = seaDuration(t.durationSeconds);
            final artist =
                t.artist.trim().isEmpty ? 'Unknown artist' : t.artist;
            final isCurrent = currentId == t.id;
            return StaggeredEntrance(
              index: idx,
              key: ValueKey(t.id),
              child: _IslandRow(
                index: idx,
                artworkPath: t.artworkPath,
                artworkUrl: t.artworkUrl,
                seed: t.id,
                title: t.title,
                subtitle: duration.isEmpty ? artist : '$artist · $duration',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (t.isFavorite) ...[
                      const Icon(Icons.favorite_rounded,
                          color: _terra, size: 15),
                      const SizedBox(width: 8),
                    ],
                    if (isCurrent) const _EqMark() else const _Chevron(),
                  ],
                ),
                onTap: () =>
                    handler.setTrackQueueAndPlay(filtered, initialIndex: idx),
                onLongPress: () => _showTrackOptions(t),
              ),
            );
          },
        ),
      ),
    ];
  }
}

/// One floating glass row (v2 .card: radius 28, padding 16/18, 56 px
/// island thumb, chevron) at its staggered indent. The indent cycle is
/// the mockup's own: flush, +30 left, +22 right, +16 left.
class _IslandRow extends StatelessWidget {
  final int index;
  final String? artworkPath;
  final String? artworkUrl;
  final String seed;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _IslandRow({
    required this.index,
    required this.artworkPath,
    required this.artworkUrl,
    required this.seed,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.onLongPress,
  });

  static const _indents = <(double, double)>[
    (0, 0),
    (30, 0),
    (0, 22),
    (16, 0),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final (left, right) = _indents[index % _indents.length];
    return Padding(
      padding: EdgeInsets.fromLTRB(left, 0, right, 13),
      child: BttPressScale(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(28),
            child: Container(
              decoration: _v2Glass(radius: 28),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Row(
                children: [
                  BttArtwork(
                    artworkPath: artworkPath,
                    artworkUrl: artworkUrl,
                    seed: seed,
                    size: 56,
                    radius: 21,
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleMedium?.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: BttColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.bodyMedium?.copyWith(
                            fontSize: 12.5,
                            color:
                                BttColors.textPrimary.withValues(alpha: 0.82),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) {
    return Icon(
      Icons.chevron_right_rounded,
      color: BttColors.textPrimary.withValues(alpha: 0.55),
      size: 20,
    );
  }
}

/// Four still blue bars — "this one is loaded", no animation cost in a
/// list (the animated eq lives on Home's Continue card).
class _EqMark extends StatelessWidget {
  const _EqMark();

  static const _heights = [6.0, 13.0, 9.0, 15.0];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 15,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < _heights.length; i++) ...[
            if (i > 0) const SizedBox(width: 2.5),
            Container(
              width: 3,
              height: _heights[i],
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [_eqLight, _eqDeep],
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Small glass circle beside search (import / Settings).
class _GlassCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const _GlassCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  BttColors.textPrimary.withValues(alpha: 0.11),
                  BttColors.textPrimary.withValues(alpha: 0.035),
                ],
              ),
              border: Border.all(
                color: BttColors.textPrimary.withValues(alpha: 0.16),
              ),
            ),
            child: Icon(
              icon,
              size: 19,
              color: BttColors.textPrimary
                  .withValues(alpha: onPressed == null ? 0.4 : 0.9),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  final bool trulyEmpty;
  final bool favourites;
  final VoidCallback onImport;

  const _EmptyLibrary({
    required this.trulyEmpty,
    required this.favourites,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Container(
      decoration: _v2Glass(radius: 28),
      padding: const EdgeInsets.all(26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            favourites
                ? Icons.favorite_border_rounded
                : Icons.music_note_rounded,
            color: BttColors.textPrimary.withValues(alpha: 0.85),
            size: 30,
          ),
          const SizedBox(height: 14),
          Text(
            trulyEmpty
                ? 'No islands yet'
                : favourites
                    ? 'No favourites yet'
                    : 'No matching tracks',
            style: theme.displayMedium?.copyWith(
              fontSize: 24,
              color: BttColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            trulyEmpty
                ? 'Bring your music in once, and it lives here — offline, yours.'
                : favourites
                    ? 'Long-press any track and tap Favourite, and it will wait for you here.'
                    : 'Nothing in the collection matches that search.',
            style: theme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.45,
              color: BttColors.textPrimary.withValues(alpha: 0.66),
            ),
          ),
          if (trulyEmpty) ...[
            const SizedBox(height: 20),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onImport,
                borderRadius: BorderRadius.circular(26),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [_terra, _terraDeep],
                    ),
                    borderRadius: BorderRadius.circular(26),
                    boxShadow: [
                      BoxShadow(
                        color: _terraDeep.withValues(alpha: 0.5),
                        blurRadius: 36,
                        offset: const Offset(0, 16),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.folder_open_rounded,
                          size: 19, color: BttColors.textPrimary),
                      const SizedBox(width: 9),
                      Text(
                        PlatformCopy.current.libraryImportFromFiles,
                        style: TextStyle(
                          color: BttColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
