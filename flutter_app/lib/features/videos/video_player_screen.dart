import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/features/player/sharbon_cursor.dart';
import 'package:btmu/features/videos/video_formats.dart';
import 'package:btmu/features/videos/video_providers.dart';

/// Full-screen video player (Btmus 3.1): the official `video_player`
/// plugin (AVPlayer on iPhone, ExoPlayer on Android) with Btmus
/// controls — Sharbon on the gradient seek line, an ivory play disc,
/// ±10 seconds, position and duration in mono.
///
/// Rules kept here, deliberately small:
/// * Music pauses first, before the native player is even created.
///   It is not resumed on the way out; pressing play again is the
///   user's move, never a surprise.
/// * Landscape is allowed while this page is open, then the previous
///   orientations are restored. The app sets no preferred
///   orientations anywhere else (the iOS plist already allows
///   portrait and both landscapes), so "previous" is the empty,
///   unrestricted list.
/// * No picture-in-picture, no background video, no remote video.
///   `allowBackgroundPlayback: false` is the plugin's own lifecycle
///   pause. Keeping the screen awake needs no new dependency: this
///   plugin version carries `preventsDisplaySleepDuringVideoPlayback`.
/// * A container can hold a codec the phone cannot decode. That is
///   an honest error card, not a black rectangle.
/// * The duration learned on first open is written back to the row.
class VideoPlayerScreen extends ConsumerStatefulWidget {
  final VideoItem video;

  const VideoPlayerScreen({super.key, required this.video});

  @override
  ConsumerState<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends ConsumerState<VideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _ready = false;
  String? _errorTitle;
  String? _errorBody;
  String? _nativeError;

  /// Seek position while the finger is on the bar. The seek itself is
  /// sent on release, so scrubbing a large file does not flood the
  /// native player with seeks.
  double? _scrubMs;

  @override
  void initState() {
    super.initState();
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
    // Back to what the rest of the app has: no preferred orientations.
    unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  Future<void> _start() async {
    // Music first. Only when something is actually playing: pausing a
    // native engine that never started can report a pause error the
    // user did nothing to earn.
    try {
      final handler = ref.read(audioHandlerProvider);
      if (handler.playbackState.value.playing) {
        await handler.pause();
      }
    } catch (e) {
      debugPrint('Btmus video: pausing music failed, continuing: $e');
    }
    if (!mounted) return;

    final file = File(widget.video.localFilePath);
    if (!await file.exists()) {
      if (!mounted) return;
      setState(() {
        _errorTitle = 'This video file is gone';
        _errorBody = 'Btmus still has "${widget.video.title}" in its list, but '
            'the copied file is no longer on this phone. Delete the '
            'entry, or import the video again.';
      });
      return;
    }

    final controller = VideoPlayerController.file(
      file,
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
      _showCodecError('$e');
      return;
    }
    if (!mounted) return;
    if (controller.value.hasError) {
      _showCodecError(controller.value.errorDescription);
      return;
    }

    setState(() => _ready = true);

    // First open is when the duration becomes known; write it back so
    // the list can show it from now on. Failure here must not stop
    // playback.
    try {
      final changed = await ref
          .read(videoRepositoryProvider)
          .recordDuration(widget.video, controller.value.duration);
      if (changed && mounted) ref.invalidate(videosProvider);
    } catch (e) {
      debugPrint('Btmus video: recording duration failed: $e');
    }
    if (!mounted) return;
    await controller.play();
  }

  void _onControllerValue() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    if (controller.value.hasError && _errorTitle == null) {
      _showCodecError(controller.value.errorDescription);
    }
  }

  void _showCodecError(String? nativeError) {
    if (!mounted) return;
    setState(() {
      _ready = false;
      _errorTitle = 'This video cannot play on this phone';
      _errorBody = 'The file is a ${widget.video.format}, but a container can '
          'hold a codec this phone cannot decode, and that is what '
          'the player reported. Btmus keeps the file exactly as '
          'imported; converting it to MP4 with H.264 video and AAC '
          'audio is the reliable way to watch it here.';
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
    if (value.isCompleted ||
        (value.duration > Duration.zero && value.position >= value.duration)) {
      await controller.seekTo(Duration.zero);
    }
    await controller.play();
  }

  Future<void> _skipBy(Duration delta) async {
    final controller = _controller;
    if (controller == null || !_ready) return;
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
      backgroundColor: BttColors.bgObsidian,
      body: SafeArea(
        child: _errorTitle != null
            ? _buildError(context)
            : !_ready || _controller == null
                ? _buildLoading(context)
                : OrientationBuilder(
                    builder: (context, orientation) =>
                        orientation == Orientation.landscape
                            ? _buildLandscape(context)
                            : _buildPortrait(context),
                  ),
      ),
    );
  }

  Widget _backButton() {
    return Semantics(
      button: true,
      label: 'Back to videos',
      child: Material(
        color: Colors.transparent,
        shape: CircleBorder(side: BorderSide(color: BttColors.borderStrong)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => Navigator.of(context).maybePop(),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 20,
              color: BttColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoading(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(BttSpacing.s24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _backButton(),
          const Spacer(),
          Center(
            child: CircularProgressIndicator(color: BttColors.accentPink),
          ),
          const SizedBox(height: BttSpacing.s16),
          Center(
            child: Text(
              'Opening ${widget.video.title}…',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BttColors.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(BttSpacing.s24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _backButton(),
          const SizedBox(height: BttSpacing.s32),
          Container(
            width: 48,
            height: 3,
            decoration: BoxDecoration(
              gradient: BttColors.accentGradient,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: BttSpacing.s24),
          Text(_errorTitle!, style: theme.textTheme.headlineMedium),
          const SizedBox(height: BttSpacing.s16),
          Text(
            _errorBody ?? '',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: BttColors.textSecondary,
              height: 1.5,
            ),
          ),
          if (_nativeError != null && _nativeError!.isNotEmpty) ...[
            const SizedBox(height: BttSpacing.s24),
            Text(
              'THE PLAYER SAID',
              style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 2.4),
            ),
            const SizedBox(height: BttSpacing.s8),
            Text(
              _nativeError!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BttColors.textMuted,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _videoSurface({required double borderRadius}) {
    final controller = _controller!;
    return Semantics(
      button: true,
      label: 'Play or pause ${widget.video.title}',
      child: GestureDetector(
        onTap: _togglePlay,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: Stack(
              alignment: Alignment.center,
              children: [
                VideoPlayer(controller),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    if (value.isBuffering && value.isPlaying) {
                      return CircularProgressIndicator(
                        color: BttColors.textPrimary,
                      );
                    }
                    if (!value.isPlaying) {
                      return Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: BttColors.bgObsidian.withValues(alpha: 0.45),
                          border: Border.all(color: BttColors.borderStrong),
                        ),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 36,
                          color: BttColors.textPrimary,
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPortrait(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BttSpacing.s24,
        BttSpacing.s16,
        BttSpacing.s24,
        BttSpacing.s24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _backButton(),
          const SizedBox(height: BttSpacing.s24),
          // Flexible, not fixed: a vertical video must shrink to the
          // room left by the title and controls, never overflow it.
          Expanded(child: Center(child: _videoSurface(borderRadius: 20))),
          const SizedBox(height: BttSpacing.s24),
          Text(
            widget.video.title,
            style: theme.textTheme.headlineMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: BttSpacing.s8),
          Text(widget.video.format, style: theme.textTheme.labelSmall),
          const SizedBox(height: BttSpacing.s16),
          _buildControls(context),
        ],
      ),
    );
  }

  Widget _buildLandscape(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Center(child: _videoSurface(borderRadius: 0)),
        ),
        Positioned(
          top: BttSpacing.s12,
          left: BttSpacing.s24,
          child: _backButton(),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  BttColors.bgObsidian.withValues(alpha: 0),
                  BttColors.bgObsidian.withValues(alpha: 0.88),
                ],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                BttSpacing.s24,
                BttSpacing.s24,
                BttSpacing.s24,
                BttSpacing.s12,
              ),
              child: _buildControls(context, compact: true),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildControls(BuildContext context, {bool compact = false}) {
    final theme = Theme.of(context);
    final controller = _controller!;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final durationMs = value.duration.inMilliseconds.toDouble();
        final positionMs =
            (_scrubMs ?? value.position.inMilliseconds.toDouble())
                .clamp(0.0, durationMs > 0 ? durationMs : 0.0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSeekBar(context, positionMs, durationMs),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatVideoDuration(
                    Duration(milliseconds: positionMs.round()),
                  ),
                  style: theme.textTheme.labelSmall,
                ),
                Text(
                  formatVideoDuration(value.duration),
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
            SizedBox(height: compact ? BttSpacing.s4 : BttSpacing.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Back 10 seconds',
                  iconSize: 30,
                  color: BttColors.textPrimary,
                  icon: const Icon(Icons.replay_10_rounded),
                  onPressed: () => _skipBy(const Duration(seconds: -10)),
                ),
                const SizedBox(width: BttSpacing.s24),
                Semantics(
                  button: true,
                  label: value.isPlaying ? 'Pause' : 'Play',
                  child: Material(
                    color: BttColors.textPrimary,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _togglePlay,
                      child: SizedBox(
                        width: 64,
                        height: 64,
                        child: Icon(
                          value.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 34,
                          color: BttColors.bgObsidian,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: BttSpacing.s24),
                IconButton(
                  tooltip: 'Forward 10 seconds',
                  iconSize: 30,
                  color: BttColors.textPrimary,
                  icon: const Icon(Icons.forward_10_rounded),
                  onPressed: () => _skipBy(const Duration(seconds: 10)),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// The music player's seek geometry, reused: gradient fill painted
  /// under a transparent-track Slider, Sharbon as the thumb.
  Widget _buildSeekBar(
    BuildContext context,
    double positionMs,
    double durationMs,
  ) {
    final progress =
        durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        const thumbRadius = 10.0;
        final trackWidth = (constraints.maxWidth - thumbRadius * 2)
            .clamp(0.0, double.infinity);
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              margin: const EdgeInsets.symmetric(horizontal: thumbRadius),
              height: 4,
              decoration: BoxDecoration(
                color: BttColors.borderStrong,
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
                  gradient: BttColors.accentGradient,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbShape: const SharbonThumbShape(),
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
