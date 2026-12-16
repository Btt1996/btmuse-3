// Btmus 3.2 Library — Noir Salon, mockup 04, real data only: private
// collection header with the true count and size, glass search, gold
// filter chips, a feature banner drawn from the library's own habits,
// and dense jewel rows in one glass card. Segments, search, playlists,
// local import and track options are the shipped behaviour, restyled.
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/app/widgets/noir_salon.dart';
import 'package:btmu/app/widgets/staggered_entrance.dart';
import 'package:btmu/app/widgets/track_tile.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/library/metadata_editor_sheet.dart';
import 'package:btmu/features/playlists/playlists_screen.dart';
import 'package:btmu/features/settings/settings_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  String _searchQuery = '';
  bool _importing = false;
  // v3.0.5, item 11: import feedback is an inline line, never a
  // SnackBar overlaying the player.
  String? _status;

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
        // the Import Center). Skips are reported in the summary snackbar.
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
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.edit_rounded, color: BttColors.gold),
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
              leading: Icon(Icons.playlist_add_rounded, color: BttColors.gold),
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
      totalBytes: stats?.totalBytes,
      duplicates: stats?.duplicateGroupsCount ?? 0,
    );

    if (segment == 'Playlists') {
      // Playlists keeps its own list and actions inside Library.
      return NoirBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 6),
                child: header,
              ),
              const Expanded(child: PlaylistsBody(bottomPadding: 196)),
            ],
          ),
        ),
      );
    }

    return NoirBackground(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          // A swipe always registers, even on a short or empty library.
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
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
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Text('Failed to load library: $err'),
                  ),
                ),
              ],
              data: (allTracks) =>
                  _content(context, segment, allTracks, handler),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 196)),
          ],
        ),
      ),
    );
  }

  Widget _header(
    BuildContext context, {
    required String segment,
    required int? trackCount,
    required int? totalBytes,
    required int duplicates,
  }) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SalonHeader(actions: [
          NoirIconButton(
            icon: _importing
                ? Icons.hourglass_top_rounded
                : Icons.file_upload_outlined,
            tooltip: 'Import local audio',
            onPressed: _importing ? null : _importLocalFiles,
          ),
          NoirIconButton(
            icon: Icons.tune_rounded,
            tooltip: 'Settings',
            gold: true,
            onPressed: () => Navigator.of(context).push(
              BttPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ]),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const NoirEyebrow('Private collection'),
                  const SizedBox(height: 6),
                  Text('Library',
                      style: theme.displayLarge?.copyWith(fontSize: 40)),
                ],
              ),
            ),
            if (trackCount != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4, left: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(noirCount(trackCount),
                        style: theme.headlineMedium?.copyWith(fontSize: 26)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        trackCount == 1 ? 'TRACK' : 'TRACKS',
                        if (totalBytes != null && totalBytes > 0)
                          _size(totalBytes),
                      ].join(' · '),
                      style: theme.bodyMedium?.copyWith(
                        fontSize: 8.5,
                        letterSpacing: 1.8,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (segment != 'Playlists') ...[
          const SizedBox(height: 16),
          Container(
            decoration: noirGlassDecoration(radius: 18, shadow: false),
            child: TextField(
              onChanged: (v) => setState(() => _searchQuery = v),
              style: theme.bodyLarge?.copyWith(fontSize: 14.5),
              decoration: InputDecoration(
                hintText: 'Search your music...',
                hintStyle: TextStyle(color: BttColors.textMuted),
                prefixIcon: Icon(Icons.search_rounded,
                    color: BttColors.textSecondary, size: 20),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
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
            style:
                theme.bodyMedium?.copyWith(color: BttColors.gold, fontSize: 12),
          ),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _chip(BuildContext context, String label,
      {required bool selected, required VoidCallback onTap}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(colors: [
                    BttColors.goldBright,
                    BttColors.gold,
                    BttColors.goldDeep,
                  ])
                : null,
            color: selected ? null : BttColors.glassSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? Colors.transparent : BttColors.borderSubtle,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: BttColors.goldDeep.withValues(alpha: 0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: selected
                      ? const Color(0xFF2A1608)
                      : BttColors.textSecondary,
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
    BttAudioHandler handler,
  ) {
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
          padding: const EdgeInsets.symmetric(horizontal: 22),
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
        _listCard(
          itemCount: keys.length,
          itemBuilder: (context, idx) {
            final name = keys[idx];
            final group = grouped[name]!;
            return _row(
              context,
              first: idx == 0,
              child: InkWell(
                onTap: () => handler.setTrackQueueAndPlay(group),
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                  child: Row(
                    children: [
                      BttArtwork(
                        artworkPath: group.first.artworkPath,
                        artworkUrl: group.first.artworkUrl,
                        seed: group.first.id,
                        size: 54,
                        radius: 15,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontSize: 15.5),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              group.length == 1
                                  ? '1 track'
                                  : '${group.length} tracks',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.play_arrow_rounded,
                          color: BttColors.gold, size: 22),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ];
    }

    final banner = segment == 'Tracks' && _searchQuery.trim().isEmpty
        ? _FeatureBanner.forLibrary(allTracks, handler)
        : null;
    return [
      if (banner != null)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
          sliver: SliverToBoxAdapter(child: banner),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
        sliver: SliverToBoxAdapter(
          child: NoirSectionHeading(
            segment == 'Favorites' ? 'Favourites' : 'All tracks',
            trailing: const NoirEyebrow('Recently added'),
          ),
        ),
      ),
      _listCard(
        itemCount: filtered.length,
        itemBuilder: (context, idx) {
          final t = filtered[idx];
          return _row(
            context,
            first: idx == 0,
            child: StaggeredEntrance(
              index: idx,
              key: ValueKey(t.id),
              child: BttPressScale(
                child: TrackTile(
                  track: t,
                  isCurrent: handler.currentTrack?.id == t.id,
                  onTap: () =>
                      handler.setTrackQueueAndPlay(filtered, initialIndex: idx),
                  onFavoriteToggle: () async {
                    await ref
                        .read(libraryRepositoryProvider)
                        .toggleFavorite(t.id, !t.isFavorite);
                    ref.invalidate(libraryTracksProvider);
                  },
                  onMorePressed: () => _showTrackOptions(t),
                ),
              ),
            ),
          );
        },
      ),
    ];
  }

  /// One glass card around a lazy sliver list (no per-row blur or shadow).
  Widget _listCard({
    required int itemCount,
    required Widget Function(BuildContext, int) itemBuilder,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      sliver: DecoratedSliver(
        decoration: noirGlassDecoration(radius: 26),
        sliver: SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          sliver: SliverList.builder(
            itemCount: itemCount,
            itemBuilder: itemBuilder,
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context,
      {required bool first, required Widget child}) {
    if (first) return child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
            height: 1, color: BttColors.borderSubtle.withValues(alpha: 0.7)),
        child,
      ],
    );
  }

  String _size(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(gb >= 10 ? 0 : 1)} GB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
}

/// The mockup's feature banner, earned by the library itself: the most
/// played artist when anything has been played, else the largest artist
/// collection. Real name, real count, real hours; the disc plays it.
class _FeatureBanner extends StatelessWidget {
  final String eyebrow;
  final String artist;
  final List<Track> tracks;
  final BttAudioHandler handler;

  const _FeatureBanner({
    required this.eyebrow,
    required this.artist,
    required this.tracks,
    required this.handler,
  });

  static _FeatureBanner? forLibrary(List<Track> all, BttAudioHandler handler) {
    if (all.length < 3) return null;
    final byArtist = <String, List<Track>>{};
    for (final t in all) {
      if (t.artist.trim().isEmpty) continue;
      byArtist.putIfAbsent(t.artist, () => []).add(t);
    }
    if (byArtist.isEmpty) return null;
    final anyPlayed = all.any((t) => t.playCount > 0);
    final entries = byArtist.entries.toList()
      ..sort((a, b) {
        if (anyPlayed) {
          final pa = a.value.fold(0, (s, t) => s + t.playCount);
          final pb = b.value.fold(0, (s, t) => s + t.playCount);
          if (pa != pb) return pb.compareTo(pa);
        }
        return b.value.length.compareTo(a.value.length);
      });
    final best = entries.first;
    if (best.value.length < 2) return null;
    return _FeatureBanner(
      eyebrow:
          anyPlayed ? 'Most played in your salon' : 'Your largest collection',
      artist: best.key,
      tracks: best.value,
      handler: handler,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final seconds = tracks.fold(0, (s, t) => s + t.durationSeconds);
    final length = seconds >= 3600
        ? '${(seconds / 3600).toStringAsFixed(seconds >= 36000 ? 0 : 1)} hours'
        : seconds > 0
            ? '${(seconds / 60).round()} minutes'
            : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Stack(
            children: [
              BttArtwork(
                seed: tracks.first.id,
                width: constraints.maxWidth,
                height: 158,
                radius: 28,
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        BttColors.bgObsidian.withValues(alpha: 0.82),
                        BttColors.bgObsidian.withValues(alpha: 0.25),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 18,
                top: 18,
                bottom: 18,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          NoirEyebrow(eyebrow, color: BttColors.goldBright),
                          const SizedBox(height: 6),
                          Text(
                            artist,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.displayMedium?.copyWith(fontSize: 29),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            [
                              '${tracks.length} tracks',
                              if (length != null) length,
                            ].join('  ·  '),
                            style: theme.bodyMedium?.copyWith(
                              color:
                                  BttColors.textPrimary.withValues(alpha: 0.82),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    GoldDisc(
                      size: 54,
                      icon: Icons.play_arrow_rounded,
                      tooltip: 'Play $artist',
                      onTap: () => handler.setTrackQueueAndPlay(tracks),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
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
      decoration: noirGlassDecoration(radius: 28),
      padding: const EdgeInsets.all(26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            favourites ? Icons.favorite_border_rounded : Icons.album_outlined,
            color: BttColors.gold,
            size: 30,
          ),
          const SizedBox(height: 14),
          Text(
            trulyEmpty
                ? 'No offline tracks yet'
                : favourites
                    ? 'No favourites yet'
                    : 'No matching tracks',
            style: theme.headlineMedium?.copyWith(fontSize: 24),
          ),
          const SizedBox(height: 8),
          Text(
            trulyEmpty
                ? 'Bring your music in once, and it lives here — offline, yours.'
                : favourites
                    ? 'Tap the heart on any track and it will wait for you here.'
                    : 'Nothing in the collection matches that search.',
            style: theme.bodyMedium?.copyWith(height: 1.4),
          ),
          if (trulyEmpty) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onImport,
              style: FilledButton.styleFrom(
                backgroundColor: BttColors.gold,
                foregroundColor: const Color(0xFF2A1608),
              ),
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(PlatformCopy.current.libraryImportFromFiles),
            ),
          ],
        ],
      ),
    );
  }
}
