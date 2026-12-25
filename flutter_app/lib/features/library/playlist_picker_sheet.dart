// Playlist picker sheet (Ahmed, 2026-12-25): tap a song's plus — or
// select many songs and tap "Add N to playlist" — and this sheet adds
// the song(s) to an existing playlist or a brand-new one, in one go.
//
// Shape from the BT Flow UI Kit (organic pills, tucked corners, press
// morph), colours from the official V2 tokens with day/dark system
// resolution (bt_flow_tokens.dart). The crimson red lives here as the
// create affordance and the confirm action — visible, not dominant.
// Fonts stay Btmus: Instrument Serif title, Inter body.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';
import 'package:btmu/app/widgets/bt_flow_controls.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';

/// Shows the picker for [tracks] (one song from its plus, or many from
/// multi-select). Resolves with what actually happened, or null when
/// dismissed without adding.
Future<PlaylistAddResult?> showPlaylistPickerSheet(
  BuildContext context, {
  required List<Track> tracks,
}) {
  assert(tracks.isNotEmpty);
  return showModalBottomSheet<PlaylistAddResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PlaylistPickerSheet(tracks: tracks),
  );
}

class _PlaylistPickerSheet extends ConsumerStatefulWidget {
  final List<Track> tracks;

  const _PlaylistPickerSheet({required this.tracks});

  @override
  ConsumerState<_PlaylistPickerSheet> createState() =>
      _PlaylistPickerSheetState();
}

class _PlaylistPickerSheetState extends ConsumerState<_PlaylistPickerSheet> {
  final _nameController = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  List<String> get _trackIds => widget.tracks.map((t) => t.id).toList();

  Future<void> _addTo(Playlist playlist) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(playlistRepositoryProvider)
          .addTracksToPlaylist(
            playlist.id,
            _trackIds,
            playlistName: playlist.name,
          );
      ref.invalidate(playlistsProvider);
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not add: $e';
        });
      }
    }
  }

  Future<void> _createAndAdd() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Dedup the request itself so the reported count is honest.
      final uniqueIds = PlaylistRepository.planBulkAdd(
        existingTrackIds: const [],
        requestedTrackIds: _trackIds,
      ).toAdd;
      final created = await ref
          .read(playlistRepositoryProvider)
          .createPlaylistWithTracks(name: name, trackIds: uniqueIds);
      ref.invalidate(playlistsProvider);
      if (mounted) {
        Navigator.of(context).pop(
          PlaylistAddResult(
            playlistId: created.id,
            playlistName: created.name,
            added: uniqueIds.length,
            alreadyPresent: _trackIds.length - uniqueIds.length,
            createdPlaylist: true,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not create playlist: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    final playlistsAsync = ref.watch(playlistsProvider);
    final count = widget.tracks.length;
    final subtitle = count == 1
        ? widget.tracks.first.title
        : '$count songs selected';
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        decoration: BoxDecoration(
          color: palette.canvas,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(34),
            topRight: Radius.circular(22),
          ),
          border: Border(top: BorderSide(color: palette.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: palette.ink.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Add to playlist',
                  style: TextStyle(
                    fontFamily: 'InstrumentSerif',
                    fontSize: 30,
                    height: 1.05,
                    color: palette.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13.5,
                    color: palette.inkSoft,
                  ),
                ),
                const SizedBox(height: 18),
                if (_creating) ...[
                  TextField(
                    controller: _nameController,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _createAndAdd(),
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      color: palette.ink,
                    ),
                    decoration: InputDecoration(
                      hintText: 'New playlist name',
                      hintStyle: TextStyle(
                        fontFamily: 'Inter',
                        color: palette.inkSoft.withValues(alpha: 0.7),
                      ),
                      filled: true,
                      fillColor: palette.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(color: palette.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(color: palette.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide(color: palette.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: BtFlowPillButton(
                          label: count == 1
                              ? 'Create & add song'
                              : 'Create & add $count songs',
                          icon: Icons.playlist_add_rounded,
                          filled: true,
                          onPressed: _busy ? null : _createAndAdd,
                        ),
                      ),
                      const SizedBox(width: 10),
                      BtFlowPillButton(
                        label: 'Back',
                        onPressed: _busy
                            ? null
                            : () => setState(() => _creating = false),
                      ),
                    ],
                  ),
                ] else ...[
                  _PickerRow(
                    palette: palette,
                    leading: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: palette.accentGradient,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(21),
                          topRight: Radius.circular(21),
                          bottomRight: Radius.circular(21),
                          bottomLeft: Radius.circular(13),
                        ),
                      ),
                      child: const Icon(Icons.add_rounded,
                          color: BtFlowColors.ivory, size: 22),
                    ),
                    title: 'New playlist',
                    subtitle: count == 1
                        ? 'Create it with this song inside'
                        : 'Create it with these $count songs inside',
                    onTap: _busy
                        ? null
                        : () => setState(() => _creating = true),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: playlistsAsync.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.all(28),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (err, _) => Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Could not load playlists: $err',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            color: palette.inkSoft,
                          ),
                        ),
                      ),
                      data: (playlists) {
                        if (playlists.isEmpty) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                            child: Text(
                              'No playlists yet — create the first one above.',
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13.5,
                                color: palette.inkSoft,
                              ),
                            ),
                          );
                        }
                        return ListView.separated(
                          shrinkWrap: true,
                          itemCount: playlists.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final pl = playlists[i];
                            final already = widget.tracks
                                .where((t) => pl.trackIds.contains(t.id))
                                .length;
                            final songs = pl.trackIds.length;
                            final base =
                                '$songs ${songs == 1 ? 'song' : 'songs'}';
                            return _PickerRow(
                              palette: palette,
                              leading: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(21),
                                    topRight: Radius.circular(21),
                                    bottomRight: Radius.circular(21),
                                    bottomLeft: Radius.circular(13),
                                  ),
                                  border: Border.all(color: palette.border),
                                ),
                                child: Icon(
                                  Icons.queue_music_rounded,
                                  color: palette.ink,
                                  size: 20,
                                ),
                              ),
                              title: pl.name,
                              subtitle: already == 0
                                  ? base
                                  : '$base · $already already there',
                              subtitleAccent: already > 0,
                              onTap: _busy ? null : () => _addTo(pl),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      color: palette.accent,
                    ),
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: 14),
                  const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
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

class _PickerRow extends StatelessWidget {
  final BtFlowPalette palette;
  final Widget leading;
  final String title;
  final String subtitle;
  final bool subtitleAccent;
  final VoidCallback? onTap;

  const _PickerRow({
    required this.palette,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.subtitleAccent = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(24),
          topRight: Radius.circular(24),
          bottomRight: Radius.circular(24),
          bottomLeft: Radius.circular(14),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: palette.surface.withValues(alpha: 0.55),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
              bottomRight: Radius.circular(24),
              bottomLeft: Radius.circular(14),
            ),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12.5,
                        color: subtitleAccent
                            ? palette.accent
                            : palette.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: palette.inkSoft.withValues(alpha: 0.7),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
