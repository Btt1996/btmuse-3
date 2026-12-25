import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import 'package:btmu/app/providers/app_providers.dart';

/// Stream-audio player for playlist-import entries (Btmus 4.0
/// Phase 3): a plain `just_audio` player over the btbg55 sea the
/// shell already paints — this scaffold is transparent, the sea is
/// not redrawn. It is deliberately not the library player: no
/// queue, no crossfade, nothing is added to the library.
///
/// Rules:
/// * Library music pauses first, before the stream opens, and is
///   not resumed on the way out.
/// * Artwork is the entry's logo when the playlist carries one,
///   poured into the liquid-island blob; any failure falls back to
///   the island itself. [logoUrl] and [url] arrive already
///   SafeUrl-checked by the caller — this screen fetches exactly
///   those two addresses and nothing else.
/// * Live means live: a LIVE badge and no seek bar. A finite
///   stream gets the seek line with position and duration.
/// * A stream that will not open is a plain error card with the
///   player's own words, and a way to try again.
/// * [previewOnly] renders the chrome with sample position and no
///   player or network at all (goldens / design checks). The real
///   path is default.
class StreamAudioPlayerScreen extends ConsumerStatefulWidget {
  final Uri url;
  final String title;
  final String? group;
  final Uri? logoUrl;
  final bool isLive;
  final bool previewOnly;

  const StreamAudioPlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.group,
    this.logoUrl,
    this.isLive = false,
    this.previewOnly = false,
  });

  @override
  ConsumerState<StreamAudioPlayerScreen> createState() =>
      _StreamAudioPlayerScreenState();
}

class _StreamAudioPlayerScreenState
    extends ConsumerState<StreamAudioPlayerScreen> {
  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool _opening = true;
  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration? _duration;
  String? _error;

  /// Seek position while the finger is on the bar; sent on release.
  double? _scrubMs;

  @override
  void initState() {
    super.initState();
    if (widget.previewOnly) {
      // Sample chrome only: mid-stream, playing, nothing fetched.
      _opening = false;
      _playing = true;
      _position = const Duration(seconds: 107);
      _duration = widget.isLive ? null : const Duration(seconds: 238);
      return;
    }
    unawaited(_start());
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    final player = _player;
    _player = null;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    // Library music first, same rule as the video player: only
    // pause when something is actually playing.
    try {
      final handler = ref.read(audioHandlerProvider);
      if (handler.playbackState.value.playing) {
        await handler.pause();
      }
    } catch (e) {
      debugPrint('Btmus stream audio: pausing music failed, '
          'continuing: $e');
    }
    if (!mounted) return;

    final player = AudioPlayer();
    _player = player;
    _subs.addAll([
      player.playerStateStream.listen((state) {
        if (!mounted) return;
        setState(() {
          _playing = state.playing;
          _buffering = state.processingState == ProcessingState.loading ||
              state.processingState == ProcessingState.buffering;
          if (state.processingState == ProcessingState.ready ||
              state.processingState == ProcessingState.completed) {
            _opening = false;
          }
          if (state.processingState == ProcessingState.completed) {
            _playing = false;
          }
        });
      }),
      player.positionStream.listen((position) {
        if (!mounted || _scrubMs != null) return;
        setState(() => _position = position);
      }),
      player.durationStream.listen((duration) {
        if (!mounted) return;
        setState(() => _duration = duration);
      }),
      // Mid-stream failures surface here; setUrl failures below.
      player.playbackEventStream.listen(
        (_) {},
        onError: (Object e) => _showError(e),
      ),
    ]);

    try {
      await player.setUrl(widget.url.toString());
    } catch (e) {
      _showError(e);
      return;
    }
    if (!mounted) return;
    setState(() => _opening = false);
    unawaited(player.play());
  }

  Future<void> _retry() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    final old = _player;
    _player = null;
    if (old != null) await old.dispose();
    if (!mounted) return;
    setState(() {
      _opening = true;
      _playing = false;
      _buffering = false;
      _position = Duration.zero;
      _duration = null;
      _error = null;
    });
    await _start();
  }

  void _showError(Object e) {
    if (!mounted) return;
    setState(() {
      _opening = false;
      _playing = false;
      _buffering = false;
      _error = e is PlayerException ? (e.message ?? e.toString()) : '$e';
    });
  }

  Future<void> _togglePlay() async {
    final player = _player;
    if (player == null || _opening) return;
    if (_playing) {
      await player.pause();
      return;
    }
    if (player.processingState == ProcessingState.completed && !widget.isLive) {
      await player.seek(Duration.zero);
    }
    unawaited(player.play());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _backButton(),
                  const Spacer(),
                  if (widget.isLive) _liveBadge(),
                ],
              ),
              const SizedBox(height: 22),
              Expanded(
                child: Center(
                  child: _error != null ? _errorCard() : _artwork(),
                ),
              ),
              const SizedBox(height: 24),
              _titleBlock(),
              const SizedBox(height: 20),
              _controlsCard(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Chrome pieces ──────────────────────────────────────────────

  Widget _backButton() {
    return Semantics(
      button: true,
      label: 'Back to playlist',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(
          side: BorderSide(color: Color(0x29FAF9F5)),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => Navigator.of(context).maybePop(),
          child: const SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 20,
              color: Color(0xFFFAF9F5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _liveBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF8B192E).withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: const Color(0xFF8B192E).withValues(alpha: 0.65),
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Color(0xFF8B192E),
              shape: BoxShape.circle,
            ),
            child: SizedBox(width: 8, height: 8),
          ),
          SizedBox(width: 7),
          Text(
            'LIVE',
            style: TextStyle(
              color: Color(0xFFFFD9CC),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
            ),
          ),
        ],
      ),
    );
  }

  /// The liquid island, large. The playlist logo pours into the
  /// same blob when there is one; a logo that fails to load is
  /// simply the island again — never a broken-image glyph.
  Widget _artwork() {
    const size = 248.0;
    // Blob radius 34% 66% 58% 42% / 44% 38% 62% 56%, as _IslandDisc.
    const blob = BorderRadius.only(
      topLeft: Radius.elliptical(size * 0.34, size * 0.44),
      topRight: Radius.elliptical(size * 0.66, size * 0.38),
      bottomRight: Radius.elliptical(size * 0.58, size * 0.62),
      bottomLeft: Radius.elliptical(size * 0.42, size * 0.56),
    );
    const island = _IslandDisc(
      kind: _IslandKind.blue,
      icon: Icons.graphic_eq_rounded,
      size: size,
    );
    final logo = widget.logoUrl;
    if (logo == null || widget.previewOnly) return island;
    return ClipRRect(
      borderRadius: blob,
      child: Image.network(
        logo.toString(),
        width: size,
        height: size,
        fit: BoxFit.cover,
        // Island behind while the logo travels, island again if
        // it never arrives.
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : island,
        errorBuilder: (context, error, stack) => island,
      ),
    );
  }

  Widget _titleBlock() {
    final eyebrow = (widget.group?.trim().isNotEmpty ?? false)
        ? widget.group!.trim()
        : 'Playlist stream';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0x9EFAF9F5),
            fontSize: 10.5,
            letterSpacing: 2.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          widget.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFFFAF9F5),
            fontSize: 30,
            height: 1.05,
            letterSpacing: -0.4,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _errorCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: _glass(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _IslandDisc(
            kind: _IslandKind.terra,
            icon: Icons.cloud_off_rounded,
            size: 64,
          ),
          const SizedBox(height: 20),
          const Text(
            'This stream cannot play here',
            style: TextStyle(
              color: Color(0xFFFAF9F5),
              fontSize: 26,
              height: 1.1,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'The address in the playlist did not open as audio. '
            'It may have expired, moved, or carry a format this '
            'phone cannot decode. Btmus changed nothing.',
            style: TextStyle(
              color: Color(0xA8FAF9F5),
              fontSize: 14.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'THE PLAYER SAID',
            style: TextStyle(
              color: Color(0x9EFAF9F5),
              fontSize: 10.5,
              letterSpacing: 2.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _error ?? '',
            style: const TextStyle(
              color: Color(0x8CFAF9F5),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _retry,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFAF9F5),
              foregroundColor: const Color(0xFF141413),
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            child: const Text(
              'Try again',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  // ── Controls ───────────────────────────────────────────────────

  Widget _playDisc() {
    final ready = !_opening && _error == null;
    return Semantics(
      button: true,
      label: _playing ? 'Pause' : 'Play',
      child: Material(
        color: const Color(0xFFFAF9F5),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: ready && !widget.previewOnly ? _togglePlay : null,
          child: SizedBox(
            width: 68,
            height: 68,
            child: _buffering || _opening
                ? const Padding(
                    padding: EdgeInsets.all(22),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: Color(0xFF141413),
                    ),
                  )
                : Icon(
                    _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 36,
                    color: const Color(0xFF141413),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _controlsCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: _glass(),
      child: widget.isLive ? _liveControls() : _vodControls(),
    );
  }

  Widget _liveControls() {
    // No seek bar: a live stream plays as it arrives. Position is
    // still shown — how long this listening has run.
    return Row(
      children: [
        _playDisc(),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Live now',
                style: TextStyle(
                  color: Color(0xFFFAF9F5),
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _opening
                    ? 'Opening stream…'
                    : 'Listening for ${_format(_position)} · '
                        'no rewinding a live stream',
                style: const TextStyle(
                  color: Color(0x9EFAF9F5),
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _vodControls() {
    final duration = _duration ?? Duration.zero;
    final durationMs = duration.inMilliseconds.toDouble();
    final positionMs = (_scrubMs ?? _position.inMilliseconds.toDouble())
        .clamp(0.0, durationMs > 0 ? durationMs : 0.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _seekBar(positionMs, durationMs),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _format(Duration(milliseconds: positionMs.round())),
              style: const TextStyle(
                color: Color(0xA8FAF9F5),
                fontSize: 12,
              ),
            ),
            Text(
              _opening ? 'Opening…' : _format(duration),
              style: const TextStyle(
                color: Color(0xA8FAF9F5),
                fontSize: 12,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _playDisc(),
      ],
    );
  }

  /// Plain ivory seek line: gradient fill under a transparent-track
  /// Slider with a simple round thumb. No bubble, no mascot.
  Widget _seekBar(double positionMs, double durationMs) {
    final progress =
        durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        const thumbRadius = 9.0;
        final trackWidth = (constraints.maxWidth - thumbRadius * 2)
            .clamp(0.0, double.infinity);
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              margin: const EdgeInsets.symmetric(horizontal: thumbRadius),
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0x29FAF9F5),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                margin: const EdgeInsets.only(left: thumbRadius),
                width: trackWidth * progress,
                height: 4,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF9B2D86), Color(0xFFC04D36)],
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: const Color(0xFFFAF9F5),
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: thumbRadius,
                ),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: positionMs,
                min: 0,
                max: durationMs > 0 ? durationMs : 1,
                onChanged:
                    durationMs > 0 ? (v) => setState(() => _scrubMs = v) : null,
                onChangeEnd: durationMs > 0
                    ? (v) async {
                        setState(() => _scrubMs = null);
                        await _player?.seek(
                          Duration(milliseconds: v.round()),
                        );
                      }
                    : null,
              ),
            ),
          ],
        );
      },
    );
  }

  static String _format(Duration duration) {
    final total = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$minutes:$ss';
  }
}

// ─── Design v2 pieces, lane-local copies ─────────────────────────
// Values identical to import_center_screen.dart's v2Glass /
// V2IslandDisc. Copied rather than imported: Import now routes to
// the playlist-import screen, which routes here, so importing
// import_center back would close a cycle and drag the whole import
// graph into these two players.

/// v2 `.glass` card decoration.
BoxDecoration _glass({double radius = 28}) => BoxDecoration(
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

enum _IslandKind { blue, terra, night }

/// v2 liquid island disc: blob radius, white glyph, gloss, the
/// 52/25/18/5 btbg55 pour (dominant / fixed neutral / accent /
/// crimson (#8B192E) rim).
class _IslandDisc extends StatelessWidget {
  final _IslandKind kind;
  final IconData icon;
  final double size;
  const _IslandDisc({
    required this.kind,
    required this.icon,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    final (dominant, accent) = switch (kind) {
      _IslandKind.blue => (const Color(0xFF6D2797), const Color(0xFFC04D36)),
      _IslandKind.terra => (const Color(0xFFC04D36), const Color(0xFF6D2797)),
      _IslandKind.night => (const Color(0xFF06384D), const Color(0xFFC04D36)),
    };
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
              child: Icon(icon, size: size * 0.42, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}
