// Btmus 4.0 — the track row: a liquid-island thumb (design v2), ivory
// title, muted artist line, a blue equaliser mark on the playing track.
// Transparent by design: Home and Library lay rows inside one glass
// list card with hairlines; Search and Playlists lay them on the ground.
import 'package:flutter/material.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/data/models/track.dart';

class TrackTile extends StatelessWidget {
  final Track track;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback? onFavoriteToggle;
  final VoidCallback? onMorePressed;

  const TrackTile({
    super.key,
    required this.track,
    required this.isCurrent,
    required this.onTap,
    this.onFavoriteToggle,
    this.onMorePressed,
  });

  @override
  Widget build(BuildContext context) {
    final duration = seaDuration(track.durationSeconds);
    final subtitle = [
      track.artist,
      if (track.album.isNotEmpty && track.album != 'Single') track.album,
    ].join('  ·  ');

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          child: Row(
            children: [
              // The song's liquid island, shadow following the blob.
              BttArtwork(
                artworkPath: track.artworkPath,
                artworkUrl: track.artworkUrl,
                seed: track.id,
                size: 56,
                shadow: true,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontSize: 15.5,
                            color: isCurrent
                                ? const Color(0xFFE0704F)
                                : BttColors.textPrimary,
                          ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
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
              if (duration.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  duration,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: BttColors.textMuted,
                    fontSize: 11.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (isCurrent) ...[
                const SizedBox(width: 10),
                const CustomPaint(
                  size: Size(18, 16),
                  painter: _EqualiserMarkPainter(Color(0xFF57B6D9)),
                ),
              ],
              if (onFavoriteToggle != null)
                IconButton(
                  constraints:
                      const BoxConstraints(minWidth: 40, minHeight: 44),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    track.isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: track.isFavorite
                        ? const Color(0xFFE0704F)
                        : BttColors.textMuted,
                    size: 19,
                  ),
                  onPressed: onFavoriteToggle,
                ),
              if (onMorePressed != null)
                IconButton(
                  constraints:
                      const BoxConstraints(minWidth: 40, minHeight: 44),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: BttColors.textMuted,
                    size: 20,
                  ),
                  onPressed: onMorePressed,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Four still BT-blue bars — "this one is playing", no animation cost in a list.
class _EqualiserMarkPainter extends CustomPainter {
  final Color color;

  const _EqualiserMarkPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    const heights = [0.45, 1.0, 0.65, 0.85];
    for (var i = 0; i < heights.length; i++) {
      final x = 2.0 + i * (size.width - 4) / (heights.length - 1);
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height * (1 - heights[i])),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_EqualiserMarkPainter old) => old.color != color;
}
