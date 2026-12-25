import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/features/videos/video_formats.dart';

/// Remote video / HLS player for playlist-import entries (Btmus 4.0
/// Phase 3): the official `video_player` plugin (AVPlayer on iPhone,
/// ExoPlayer on Android) over the btbg55 sea the shell already
/// paints — this scaffold is transparent, the sea is not redrawn.
///
/// Rules, mirroring the local video player:
/// * Library music pauses first, before the native player is even
///   created, and is not resumed on the way out.
/// * Landscape is allowed while this page is open, then restored to
///   the app's unrestricted default.
/// * Live means live: a LIVE badge and no seek bar, no ±10 s —
///   there is nothing honest to scrub. VOD gets the seek bar and
///   ±10 s.
/// * A stream this phone cannot decode, a DRM-protected stream, or
///   a dead network address is an honest error card, never a black
///   rectangle.
/// * [previewOnly] renders the chrome over a liquid-island
///   placeholder without creating a controller or touching the
///   network (goldens / design checks). The real path is default.
///
/// The caller has already SafeUrl-checked [url]; this screen plays
/// exactly the address it was handed and fetches nothing else.
class RemoteVideoPlayerScreen extends ConsumerStatefulWidget {
  final Uri url;
  final String title;
  final bool isLive;
  final String? group;
  final bool previewOnly;

  const RemoteVideoPlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.isLive = false,
    this.group,
    this.previewOnly = false,
  });

  @override
  ConsumerState<RemoteVideoPlayerScreen> createState() =>
      _RemoteVideoPlayerScreenState();
}

class _RemoteVideoPlayerScreenState
    extends ConsumerState<RemoteVideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _ready = false;
  String? _errorTitle;
  String? _errorBody;
  String? _nativeError;

  /// Seek position while the finger is on the bar; the seek itself
  /// is sent on release so scrubbing does not flood the player.
  double? _scrubMs;

  @override
  void initState() {
    super.initState();
    if (widget.previewOnly) return;
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(_start());
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerValue);
      unawaited(controller.dispose());
    }
    if (!widget.previewOnly) {
      // Back to what the rest of the app has: no preferred orientations.
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  Future<void> _start() async {
    // Music first. Only when something is actually playing: pausing
    // a native engine that never started can report a pause error
    // the user did nothing to earn.
    try {
      final handler = ref.read(audioHandlerProvider);
      if (handler.playbackState.value.playing) {
        await handler.pause();
      }
    } catch (e) {
      debugPrint('Btmus remote video: pausing music failed, '
          'continuing: $e');
    }
    if (!mounted) return;

    final controller = VideoPlayerController.networkUrl(
      widget.url,
      videoPlayerOptions: VideoPlayerOptions(
        mixWithOthers: false,
        allowBackgroundPlayback: false,
        preventsDisplaySleepDuringVideoPlayback: true,
      ),
    );
    _controller = controller;
    controller.addListener(_onControllerValue);
    try {
      await controller.initialize();
    } catch (e) {
      _showError('$e');
      return;
    }
    if (!mounted) return;
    if (controller.value.hasError) {
      _showError(controller.value.errorDescription);
      return;
    }
    setState(() => _ready = true);
    await controller.play();
  }

  Future<void> _retry() async {
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onControllerValue);
      await old.dispose();
    }
    if (!mounted) return;
    setState(() {
      _ready = false;
      _errorTitle = null;
      _errorBody = null;
      _nativeError = null;
    });
    await _start();
  }

  void _onControllerValue() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    if (controller.value.hasError && _errorTitle == null) {
      _showError(controller.value.errorDescription);
    }
  }

  /// Plain words for the three ways a remote stream fails: the
  /// phone cannot decode it, it is DRM-locked, or the address did
  /// not answer. The native message stays visible underneath.
  void _showError(String? nativeError) {
    if (!mounted) return;
    final raw = (nativeError ?? '').toLowerCase();
    final (title, body) = switch (raw) {
      _
          when raw.contains('drm') ||
              raw.contains('widevine') ||
              raw.contains('fairplay') ||
              raw.contains('protected') =>
        (
          'This stream is DRM-protected',
          'The playlist points at a protected stream, and Btmus '
              'holds no licence key for it. Protected streams only '
              'play in the service that sold them.',
        ),
      _
          when raw.contains('403') ||
              raw.contains('404') ||
              raw.contains('http') ||
              raw.contains('network') ||
              raw.contains('connection') ||
              raw.contains('timed out') ||
              raw.contains('timeout') ||
              raw.contains('host') =>
        (
          'This stream did not answer',
          'The address in the playlist could not be reached, or '
              'the server refused it. The link may have expired, '
              'moved, or be limited to another network. Btmus '
              'changed nothing — try again, or check the playlist.',
        ),
      _ => (
          'This stream cannot play on this phone',
          'The player could not decode what the playlist points '
              'at. A stream can carry a codec this phone has no '
              'decoder for, and that is what was reported.',
        ),
    };
    setState(() {
      _ready = false;
      _errorTitle = title;
      _errorBody = body;
      _nativeError = nativeError;
    });
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null || !_ready) return;
    final value = controller.value;
    if (value.isPlaying) {
      await controller.pause();
      return;
    }
    if (!widget.isLive &&
        (value.isCompleted ||
            (value.duration > Duration.zero &&
                value.position >= value.duration))) {
      await controller.seekTo(Duration.zero);
    }
    await controller.play();
  }

  Future<void> _skipBy(Duration delta) async {
    final controller = _controller;
    if (controller == null || !_ready || widget.isLive) return;
    final value = controller.value;
    var target = value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (value.duration > Duration.zero && target > value.duration) {
      target = value.duration;
    }
    await controller.seekTo(target);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: OrientationBuilder(
          builder: (context, orientation) =>
              orientation == Orientation.landscape && _ready
                  ? _buildLandscape(context)
                  : _buildPortrait(context),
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

  /// The ivory play/pause disc. [playing] null = not ready yet.
  Widget _playDisc({required bool? playing, double size = 68}) {
    return Semantics(
      button: true,
      label: playing == true ? 'Pause' : 'Play',
      child: Material(
        color: const Color(0xFFFAF9F5),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: playing == null ? null : _togglePlay,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              playing == true ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: size * 0.52,
              color: const Color(0xFF141413),
            ),
          ),
        ),
      ),
    );
  }

  /// Liquid-island placeholder: what the frame shows before the
  /// first picture arrives, and in preview. Never a black box.
  Widget _islandPlaceholder({required bool opening}) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 1.35,
          colors: [
            Color(0xFF9B2D86),
            Color(0xFF06384D),
            Color(0xFF0A0A09),
          ],
          stops: [0, 0.55, 1],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _IslandDisc(
              kind: _IslandKind.night,
              icon: Icons.smart_display_outlined,
              size: 116,
            ),
            if (opening) ...[
              const SizedBox(height: 18),
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Color(0xFFFAF9F5),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Opening stream…',
                style: TextStyle(
                  color: Color(0xA8FAF9F5),
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _videoFrame({required double radius}) {
    final controller = _controller;
    final aspect =
        _ready && controller != null ? controller.value.aspectRatio : 16 / 9;
    return Semantics(
      button: true,
      label: 'Play or pause ${widget.title}',
      child: GestureDetector(
        onTap: _ready ? _togglePlay : null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: const Color(0x29FAF9F5)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x73000000),
                blurRadius: 44,
                offset: Offset(0, 20),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: AspectRatio(
              aspectRatio: aspect <= 0 ? 16 / 9 : aspect,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_ready && controller != null)
                    VideoPlayer(controller)
                  else
                    _islandPlaceholder(opening: !widget.previewOnly),
                  if (_ready && controller != null)
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: controller,
                      builder: (context, value, _) {
                        if (value.isBuffering && value.isPlaying) {
                          return const CircularProgressIndicator(
                            color: Color(0xFFFAF9F5),
                          );
                        }
                        if (!value.isPlaying) {
                          return Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF0A0A09)
                                  .withValues(alpha: 0.45),
                              border: Border.all(
                                color: const Color(0x29FAF9F5),
                              ),
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              size: 36,
                              color: Color(0xFFFAF9F5),
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),
                  if (widget.isLive)
                    Positioned(top: 14, right: 14, child: _liveBadge()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBlock() {
    final eyebrow = (widget.group?.trim().isNotEmpty ?? false)
        ? widget.group!.trim()
        : 'Playlist video';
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

  // ── Layouts ────────────────────────────────────────────────────

  Widget _buildPortrait(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _backButton(),
          const SizedBox(height: 20),
          _titleBlock(),
          const SizedBox(height: 20),
          if (_errorTitle != null)
            Expanded(child: SingleChildScrollView(child: _errorCard()))
          else ...[
            // Flexible, not fixed: a vertical video shrinks to the
            // room left by title and controls, never overflows it.
            Expanded(child: Center(child: _videoFrame(radius: 28))),
            const SizedBox(height: 20),
            _controlsCard(),
          ],
        ],
      ),
    );
  }

  Widget _buildLandscape(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: Center(child: _videoFrame(radius: 0))),
        Positioned(top: 12, left: 22, child: _backButton()),
        Positioned(
          left: 22,
          right: 22,
          bottom: 14,
          child: _controlsCard(compact: true),
        ),
      ],
    );
  }

  Widget _errorCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: _glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _IslandDisc(
            kind: _IslandKind.terra,
            icon: Icons.cloud_off_rounded,
            size: 64,
          ),
          const SizedBox(height: 20),
          Text(
            _errorTitle!,
            style: const TextStyle(
              color: Color(0xFFFAF9F5),
              fontSize: 26,
              height: 1.1,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _errorBody ?? '',
            style: const TextStyle(
              color: Color(0xA8FAF9F5),
              fontSize: 14.5,
              height: 1.5,
            ),
          ),
          if (_nativeError != null && _nativeError!.isNotEmpty) ...[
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
              _nativeError!,
              style: const TextStyle(
                color: Color(0x8CFAF9F5),
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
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

  Widget _controlsCard({bool compact = false}) {
    final controller = _controller;
    final Widget inner;
    if (widget.previewOnly) {
      // Chrome only: a playing stream, no controller behind it.
      inner = _controlsInner(
        playing: true,
        position: widget.isLive ? Duration.zero : const Duration(seconds: 107),
        duration: widget.isLive ? Duration.zero : const Duration(seconds: 238),
        compact: compact,
      );
    } else if (!_ready || controller == null) {
      inner = _controlsInner(
        playing: null,
        position: Duration.zero,
        duration: Duration.zero,
        compact: compact,
      );
    } else {
      inner = ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) => _controlsInner(
          playing: value.isPlaying,
          position: value.position,
          duration: value.duration,
          compact: compact,
        ),
      );
    }
    return Container(
      padding:
          EdgeInsets.fromLTRB(20, compact ? 12 : 18, 20, compact ? 12 : 18),
      decoration: _glass(),
      child: inner,
    );
  }

  Widget _controlsInner({
    required bool? playing,
    required Duration position,
    required Duration duration,
    required bool compact,
  }) {
    if (widget.isLive) {
      // No seek bar, no ±10 s: a live stream plays as it arrives.
      return Row(
        children: [
          _playDisc(playing: playing),
          const SizedBox(width: 18),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live now',
                  style: TextStyle(
                    color: Color(0xFFFAF9F5),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'This stream plays as it arrives — '
                  'there is no rewinding it here.',
                  style: TextStyle(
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

    final durationMs = duration.inMilliseconds.toDouble();
    final positionMs = (_scrubMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, durationMs > 0 ? durationMs : 0.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _seekBar(positionMs, durationMs),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatVideoDuration(
                Duration(milliseconds: positionMs.round()),
              ),
              style: const TextStyle(
                color: Color(0xA8FAF9F5),
                fontSize: 12,
              ),
            ),
            Text(
              formatVideoDuration(duration),
              style: const TextStyle(
                color: Color(0xA8FAF9F5),
                fontSize: 12,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 4 : 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Back 10 seconds',
              iconSize: 30,
              color: const Color(0xFFFAF9F5),
              icon: const Icon(Icons.replay_10_rounded),
              onPressed: playing == null
                  ? null
                  : () => _skipBy(const Duration(seconds: -10)),
            ),
            const SizedBox(width: 24),
            _playDisc(playing: playing),
            const SizedBox(width: 24),
            IconButton(
              tooltip: 'Forward 10 seconds',
              iconSize: 30,
              color: const Color(0xFFFAF9F5),
              icon: const Icon(Icons.forward_10_rounded),
              onPressed: playing == null
                  ? null
                  : () => _skipBy(const Duration(seconds: 10)),
            ),
          ],
        ),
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
                        // Preview has no controller: the thumb
                        // simply settles back.
                        await _controller?.seekTo(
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
