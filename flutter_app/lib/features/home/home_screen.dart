import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/btt_logo_mark.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/app/widgets/staggered_entrance.dart';
import 'package:btmu/app/widgets/track_tile.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/downloads/download_history_screen.dart';
import 'package:btmu/features/history/playback_history_screen.dart';
import 'package:btmu/features/search/search_screen.dart';
import 'package:btmu/features/settings/settings_screen.dart';
import 'package:btmu/features/smart_remix/smart_remix_screen.dart';
import 'package:btmu/features/telegram/telegram_screen.dart';
import 'package:btmu/features/videos/videos_screen.dart';
import 'package:btmu/features/x1/x1_screen.dart';
import 'package:btmu/features/x2/x2_screen.dart';

/// Btmus 3.1 Home — the approved editorial mockups, same identity.
///
/// Expensive by restraint: huge wordmark, letter-spaced caps, 24 px
/// margins, hairline rows, matte surfaces, thin ivory icons. The BT
/// gradient is jewelry only (the mark, one thin rule, the appearance
/// rules). Every colour is a [BttColors] token, so Mono and Aurora keep
/// working. Nothing was dropped: search, downloads (with badge),
/// settings, X1/X2, Telegram, Smart Remix, Import, Extreme Volume,
/// recently played, history, recent additions and Play All are all
/// here; Videos and Btmus Connect joined the hairline rows.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = ref.watch(libraryTracksProvider);
    final downloads = ref.watch(downloadManagerProvider);
    final activeDownloads = downloads.where((d) => d.isActive).length;
    final audioHandler = ref.watch(audioHandlerProvider);

    void push(Widget screen) =>
        Navigator.of(context).push(BttPageRoute<void>(builder: (_) => screen));

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          backgroundColor: BttColors.bgObsidian,
          toolbarHeight: 64,
          titleSpacing: 24,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BttLogoMark(size: 40, rounded: true),
              const SizedBox(width: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: BttColors.borderStrong),
                ),
                child: Text(
                  '3.1',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: BttColors.textSecondary,
                        letterSpacing: 2,
                      ),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Universal Search',
              onPressed: () => push(const SearchScreen()),
              icon: Icon(Icons.search_rounded, color: BttColors.textPrimary),
            ),
            IconButton(
              tooltip: 'Downloads',
              onPressed: () => push(const DownloadHistoryScreen()),
              icon: Badge(
                isLabelVisible: activeDownloads > 0,
                label: Text('$activeDownloads'),
                child: Icon(
                  Icons.downloading_rounded,
                  color: BttColors.textPrimary,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: () => push(const SettingsScreen()),
              icon: Icon(Icons.tune_rounded, color: BttColors.textPrimary),
            ),
            const SizedBox(width: 12),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 176),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              // Editorial header: one thin gradient rule, then the name
              // set huge and confident. Ahmed's name stays prominent.
              Semantics(
                label: 'Btmus by Taboubi Ahmed',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 3,
                      decoration: BoxDecoration(
                        gradient: BttColors.accentGradient,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Btmus',
                      style: Theme.of(context).textTheme.displayLarge?.copyWith(
                            fontSize: 63,
                            height: 1.0,
                            letterSpacing: -2,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'BY TABOUBI AHMED',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: BttColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 3.2,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),
              const _SectionLabel('Listen'),
              const SizedBox(height: 16),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _EnginePanel(
                        number: '01',
                        title: 'X1 Recognize',
                        subtitle: 'Identify playing audio',
                        icon: Icons.mic_none_rounded,
                        onTap: () => push(const X1Screen()),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _EnginePanel(
                        number: '02',
                        title: 'X2 Discover',
                        subtitle: 'Sources & URL search',
                        icon: Icons.explore_outlined,
                        onTap: () => push(const X2Screen()),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _HairlineRow(
                icon: Icons.send_outlined,
                title: 'Telegram Sync',
                subtitle: 'Import bot audio',
                onTap: () => push(const TelegramScreen()),
              ),
              _HairlineRow(
                icon: Icons.auto_awesome_outlined,
                title: 'Smart Remix',
                subtitle: 'Equal-power DJ flow',
                onTap: () => push(const SmartRemixScreen()),
              ),
              _HairlineRow(
                icon: Icons.add_circle_outline_rounded,
                title: 'Import Center',
                subtitle: 'Files, batch, Telegram and links',
                onTap: () => ref.read(currentTabIndexProvider.notifier).state =
                    BttTab.importCenter,
              ),
              _HairlineRow(
                icon: Icons.graphic_eq_rounded,
                title: 'Extreme Volume & Limiter',
                subtitle: '100–300% soft-knee, peak-limited boost',
                onTap: () => push(const AudioSettingsScreen()),
              ),
              _HairlineRow(
                icon: Icons.smart_display_outlined,
                title: 'Videos',
                subtitle: 'MP4, MOV and M4V, kept apart from music',
                onTap: () => push(const VideosScreen()),
              ),
              _HairlineRow(
                icon: Icons.link_rounded,
                title: 'Btmus Connect',
                subtitle: 'Control your other phone',
                onTap: () => push(const ConnectScreen()),
              ),
              const SizedBox(height: 24),
              tracksAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (err, _) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Error loading tracks: $err'),
                ),
                data: (tracks) {
                  final statement = _OfflineStatement(
                    empty: tracks.isEmpty,
                    onImport: () => ref
                        .read(currentTabIndexProvider.notifier)
                        .state = BttTab.importCenter,
                    onExploreX2: () => push(const X2Screen()),
                  );
                  if (tracks.isEmpty) return statement;

                  final recentlyPlayed = tracks
                      .where((t) => t.lastPlayedAtMs != null)
                      .toList()
                    ..sort((a, b) => (b.lastPlayedAtMs ?? 0)
                        .compareTo(a.lastPlayedAtMs ?? 0));

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      statement,
                      const SizedBox(height: 32),
                      if (recentlyPlayed.isNotEmpty) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Recently Played',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            TextButton(
                              onPressed: () =>
                                  push(const PlaybackHistoryScreen()),
                              style: TextButton.styleFrom(
                                foregroundColor: BttColors.textSecondary,
                              ),
                              child: const Text('See all'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 158,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: recentlyPlayed.take(8).length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 12),
                            itemBuilder: (context, idx) {
                              final t = recentlyPlayed[idx];
                              return StaggeredEntrance(
                                index: idx,
                                key: ValueKey(t.id),
                                child: BttPressScale(
                                  child: GestureDetector(
                                    onTap: () =>
                                        audioHandler.setTrackQueueAndPlay(
                                      recentlyPlayed,
                                      initialIndex: idx,
                                    ),
                                    child: SizedBox(
                                      width: 112,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          BttArtwork(
                                            artworkPath: t.artworkPath,
                                            artworkUrl: t.artworkUrl,
                                            size: 112,
                                            radius: 16,
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            t.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(fontSize: 13.5),
                                          ),
                                          Text(
                                            t.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(fontSize: 12),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Recent Additions (${tracks.length})',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          TextButton(
                            onPressed: () =>
                                audioHandler.setTrackQueueAndPlay(tracks),
                            style: TextButton.styleFrom(
                              foregroundColor: BttColors.textSecondary,
                            ),
                            child: const Text('Play All'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ...tracks.take(10).toList().asMap().entries.map((entry) {
                        final idx = entry.key;
                        final track = entry.value;
                        return StaggeredEntrance(
                          index: idx,
                          key: ValueKey(track.id),
                          child: BttPressScale(
                            child: TrackTile(
                              track: track,
                              isCurrent:
                                  audioHandler.currentTrack?.id == track.id,
                              onTap: () => audioHandler.setTrackQueueAndPlay(
                                tracks,
                                initialIndex: idx,
                              ),
                              onFavoriteToggle: () async {
                                await ref
                                    .read(libraryRepositoryProvider)
                                    .toggleFavorite(
                                        track.id, !track.isFavorite);
                                ref.invalidate(libraryTracksProvider);
                              },
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                },
              ),
              const SizedBox(height: 32),
              const _SectionLabel('Appearance'),
              const SizedBox(height: 16),
              const _AppearanceRow(),
            ]),
          ),
        ),
      ],
    );
  }
}

/// Letter-spaced caps label with a hairline running out of it.
class _SectionLabel extends StatelessWidget {
  final String label;

  const _SectionLabel(this.label);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label.toUpperCase(),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: BttColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 3,
              ),
        ),
        const SizedBox(width: 16),
        Expanded(child: Divider(color: BttColors.borderSubtle, height: 1)),
      ],
    );
  }
}

/// X1 / X2: two quiet numbered panels. No accent colour, no glow — the
/// number, a thin ivory glyph, and the name.
class _EnginePanel extends StatelessWidget {
  final String number;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  const _EnginePanel({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(BttColors.tokens.cardRadius + 6);
    return Material(
      color: BttColors.bgElevated,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          constraints: const BoxConstraints(minHeight: 168),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: BttColors.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                number,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: BttColors.textMuted,
                      letterSpacing: 2,
                    ),
              ),
              const SizedBox(height: 16),
              Icon(icon, color: BttColors.textPrimary, size: 28),
              const Spacer(),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One hairline row: circled thin icon, name, quiet subtitle, chevron.
class _HairlineRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HairlineRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: BttColors.borderSubtle)),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: BttColors.bgElevated,
                border: Border.all(color: BttColors.borderSubtle),
              ),
              child: Icon(icon, color: BttColors.textPrimary, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: BttColors.textMuted),
          ],
        ),
      ),
    );
  }
}

/// The offline library statement from the mockup. When the library is
/// empty it also carries the old empty state's two actions, so the
/// first-run path is unchanged.
class _OfflineStatement extends StatelessWidget {
  final bool empty;
  final VoidCallback onImport;
  final VoidCallback onExploreX2;

  const _OfflineStatement({
    required this.empty,
    required this.onImport,
    required this.onExploreX2,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: BttColors.bgElevated,
        borderRadius: BorderRadius.circular(BttColors.tokens.cardRadius + 8),
        border: Border.all(color: BttColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'OFFLINE LIBRARY',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: BttColors.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 3,
                ),
          ),
          const SizedBox(height: 16),
          Text(
            'Your music,\nkept on this phone.',
            style: Theme.of(context).textTheme.displayMedium?.copyWith(
                  fontSize: 30,
                  height: 1.15,
                  letterSpacing: -0.8,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 12),
          Text(
            empty
                ? 'Import MP3/M4A/FLAC/WAV files from iOS Files, scan '
                    'Telegram bot chats, or search creative commons audio '
                    'in X2 Discovery.'
                : 'No account between you and the recording. '
                    'Import once, listen anywhere.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          if (empty)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: onImport,
                  style: FilledButton.styleFrom(
                    backgroundColor: BttColors.textPrimary,
                    foregroundColor: BttColors.bgObsidian,
                  ),
                  icon: const Icon(Icons.add_circle_rounded),
                  label: const Text('Import Center'),
                ),
                OutlinedButton.icon(
                  onPressed: onExploreX2,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BttColors.textPrimary,
                    side: BorderSide(color: BttColors.borderStrong),
                  ),
                  icon: const Icon(Icons.search_rounded),
                  label: const Text('Explore X2'),
                ),
              ],
            )
          else
            Row(
              children: [
                for (final format in const ['MP3', 'M4A', 'FLAC', 'WAV']) ...[
                  Text(
                    format,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: BttColors.textMuted,
                          letterSpacing: 2,
                        ),
                  ),
                  const SizedBox(width: 24),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

/// Signature / Mono / Aurora, as in the mockup. The same provider and
/// persistence as the Settings theme section — one state, two doors.
class _AppearanceRow extends ConsumerWidget {
  const _AppearanceRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(themeVariantProvider);
    return Row(
      children: [
        for (final (index, variant) in BttThemeVariant.values.indexed) ...[
          if (index > 0) const SizedBox(width: 12),
          Expanded(
            child: _AppearanceCard(
              variant: variant,
              selected: active == variant,
              onTap: () async {
                ref.read(themeVariantProvider.notifier).state = variant;
                await ref
                    .read(credentialsStoreProvider)
                    .setThemeVariant(variant);
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _AppearanceCard extends StatelessWidget {
  final BttThemeVariant variant;
  final bool selected;
  final VoidCallback onTap;

  const _AppearanceCard({
    required this.variant,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(BttColors.tokens.cardRadius);
    return Semantics(
      button: true,
      selected: selected,
      label: '${variant.displayName} theme',
      child: Material(
        color: BttColors.bgElevated,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color:
                    selected ? BttColors.borderStrong : BttColors.borderSubtle,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 3,
                  decoration: BoxDecoration(
                    gradient: tokensFor(variant).accentGradient,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  variant.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: selected
                            ? BttColors.textPrimary
                            : BttColors.textSecondary,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
