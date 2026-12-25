import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/sea/cover_colour.dart';
import 'package:btmu/data/models/track.dart';
import 'package:flutter/material.dart';

/// Depth gradient in the cover's own colour family, cross-fading on
/// track change, over the living sea (which now takes the same cover
/// colour as its dominant — this wash adds the top-light falloff,
/// it no longer has to carry the tint alone).
///
/// Colour comes from the shared [CoverColourCache]: extracted once
/// per track from the local artwork file, downscaled, cached.
/// Remote artwork is NEVER fetched just to tint the background
/// (the old implementation downloaded it via NetworkImage); a track
/// without local artwork gets the Btmus deep-sea family instead.
/// The family inverts with the system brightness — pale mode is the
/// muted in-between fluid, never bright white/paper. A gradient
/// only: no blur, and the liquid sea stays visible through it.
class CoverWash extends StatefulWidget {
  final Track? track;
  const CoverWash({super.key, required this.track});

  @override
  State<CoverWash> createState() => CoverWashState();
}

class CoverWashState extends State<CoverWash> {
  CoverRgb? _rgb;
  String? _key;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(CoverWash old) {
    super.didUpdateWidget(old);
    _resolve();
  }

  Future<void> _resolve() async {
    final Track? track = widget.track;
    final String? key = track == null
        ? null
        : CoverColourCache.keyFor(
            trackId: track.id,
            artworkPath: track.artworkPath,
            artworkUrl: track.artworkUrl,
          );
    if (key == _key) return;
    _key = key;
    if (track == null) {
      // No track: fall back to the deep-sea family (build derives it
      // from a null colour), cross-faded by the tween below.
      if (mounted) setState(() => _rgb = null);
      return;
    }
    final CoverRgb? rgb = await CoverColourCache.instance.colourFor(
      trackId: track.id,
      artworkPath: track.artworkPath,
      artworkUrl: track.artworkUrl,
    );
    // A newer track may have superseded this extraction meanwhile;
    // only the latest key may paint.
    if (mounted && _key == key) {
      setState(() => _rgb = rgb);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark =
        Theme.of(context).brightness == Brightness.dark;
    final CoverSeaFamily family = _rgb == null
        ? CoverSeaFamily.deepSea(dark: dark)
        : CoverSeaFamily.derive(_rgb!, dark: dark);
    Color colour(CoverRgb rgb) => Color.fromARGB(255, rgb.r, rgb.g, rgb.b);
    // Tween the whole family (deep/base/highlight) so a track change
    // is one smooth cross-fade, and a system brightness flip inverts
    // through the same fade instead of cutting.
    return IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: BtResourceMode.low,
        // Item 16: low-resources snaps the wash, no 700ms tween.
        builder: (_, low, __) => TweenAnimationBuilder<CoverSeaFamily>(
          tween: _FamilyTween(end: family),
          duration: low ? Duration.zero : const Duration(milliseconds: 700),
          curve: Curves.easeOutCubic,
          builder: (_, CoverSeaFamily current, __) => DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, 0.55, 1],
                colors: [
                  colour(current.highlight)
                      .withValues(alpha: dark ? 0.38 : 0.30),
                  colour(current.base).withValues(alpha: dark ? 0.30 : 0.24),
                  colour(current.deep).withValues(alpha: dark ? 0.42 : 0.18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lerps a [CoverSeaFamily] channel-wise for the wash cross-fade.
class _FamilyTween extends Tween<CoverSeaFamily> {
  _FamilyTween({required CoverSeaFamily end}) : super(end: end);

  @override
  CoverSeaFamily lerp(double t) {
    final CoverSeaFamily a = begin ?? end!;
    final CoverSeaFamily b = end!;
    return CoverSeaFamily(
      deep: a.deep.mix(b.deep, t),
      base: a.base.mix(b.base, t),
      highlight: a.highlight.mix(b.highlight, t),
      dark: b.dark,
    );
  }
}
