import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/theme/font_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Btmus opening + permanent chrome header (Ahmed items 1/14/18,
/// 2026-12-25).
///
/// The BT lockup starts centred over a curtain, glides to the top-left
/// corner and STAYS: logo with "by Taboubi Ahmed ©" small beneath it,
/// inside the logo's own frame (beginning/end aligned), NO coloured
/// lines, no band, no separating line — it melts into the screen
/// (transparent, ink follows the effective brightness). Total height
/// stays well under 10% of the screen. The shell hides it only while
/// the fullscreen player sheet is up (see app.dart observer).
///
/// Top-right (item 18): a drawn sun/moon theme control (dark / light /
/// system, wired to [BtThemeChoice]) and, beside it, a drawn RAM chip
/// showing live memory use, refreshed every 3 s, paused in
/// light-on-resources mode; tapping it offers clear-cache.
class OpeningLockup extends StatefulWidget {
  const OpeningLockup(
      {super.key,
      this.glideDelay = const Duration(milliseconds: 350),
      this.curtain = true});
  final Duration glideDelay;

  /// The curtain that hides the app until the BT animation has
  /// played. Tests can pass false to render just the lockup.
  final bool curtain;
  @override
  State<OpeningLockup> createState() => _OpeningLockupState();
}

class _OpeningLockupState extends State<OpeningLockup> {
  bool _settled = false;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        FontScope.load(ProviderScope.containerOf(context));
      } on StateError {
        // No ProviderScope above (isolated widget tests): the saved
        // font scope simply stays at its default.
      }
    });
    _timer = Timer(widget.glideDelay, () {
      if (mounted) setState(() => _settled = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final settled = _settled || reduce;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final top = safe.top + 6;
    final cornerLeft = safe.left + 14;
    final light = Theme.of(context).brightness == Brightness.light;
    return Positioned.fill(
      child: Stack(
        children: [
          if (widget.curtain)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: settled ? 0.0 : 1.0,
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 800),
                  curve: Curves.easeOutCubic,
                  // Same ground as the sea behind the shell: the
                  // curtain melts away, it is not a separate band.
                  child: ColoredBox(
                    color: light
                        ? const Color(0xFF84A7C0)
                        : const Color(0xFF0A0A09),
                  ),
                ),
              ),
            ),
          AnimatedPositioned(
            duration:
                reduce ? Duration.zero : const Duration(milliseconds: 800),
            curve: Curves.easeOutCubic,
            left: settled ? cornerLeft : size.width / 2 - 130,
            top: settled ? top : size.height / 2 - 120,
            width: settled ? 270 : 260,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.topLeft,
                child: AnimatedSwitcher(
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 500),
                  child: KeyedSubtree(
                    key: ValueKey(settled),
                    child: _Lockup(compact: settled, light: light),
                  ),
                ),
              ),
            ),
          ),
          // Item 18 top-right controls, only once settled so the
          // opening composition stays clean.
          Positioned(
            top: top,
            right: safe.right + 10,
            child: AnimatedOpacity(
              opacity: settled ? 1.0 : 0.0,
              duration:
                  reduce ? Duration.zero : const Duration(milliseconds: 400),
              child: IgnorePointer(
                ignoring: !settled,
                child: _TopRightControls(light: light),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Lockup extends StatelessWidget {
  const _Lockup({required this.compact, required this.light});
  final bool compact;
  final bool light;

  Color get _ink => light ? const Color(0xFF052138) : const Color(0xFFFAF9F5);
  String get _logo => light
      ? 'assets/images/bt_logo_black.png'
      : 'assets/images/bt_logo_white.png';

  @override
  Widget build(BuildContext context) {
    if (compact) {
      // Item 1: logo, then "by Taboubi Ahmed ©" small under it INSIDE
      // the logo frame — 'by' on the beginning line, © on the end
      // line. No yellow line, no red line, no band: transparent.
      const logoHeight = 40.0;
      const frameWidth = logoHeight * 900 / 431; // asset aspect
      return Column(
        key: const ValueKey('bt-lockup-corner'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset(_logo, height: logoHeight, width: frameWidth),
          const SizedBox(height: 2),
          SizedBox(
            width: frameWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                          text: 'by ',
                          style: TextStyle(
                            fontWeight: FontWeight.w300,
                            color: _ink.withValues(alpha: 0.75),
                          ),
                        ),
                        const TextSpan(
                          text: 'Taboubi Ahmed',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ]),
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 9,
                        letterSpacing: 0.2,
                        color: _ink,
                      ),
                    ),
                  ),
                ),
                Text(
                  '©',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 9,
                    color: _ink.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      key: const ValueKey('bt-lockup-centre'),
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Image.asset('assets/images/btmus_icon.png',
              width: 104, height: 104),
        ),
        const SizedBox(height: 16),
        Text('by',
            style: TextStyle(fontFamily: 'Inter', color: _ink, fontSize: 15)),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(_logo, height: 34),
            const SizedBox(width: 10),
            Text('Taboubi Ahmed',
                style: TextStyle(
                    fontFamily: 'Inter',
                    color: _ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ],
    );
  }
}

/// Item 18: theme (sun/moon) + RAM, top-right, melted into the screen
/// (no container, no band). Drawn icons only.
class _TopRightControls extends StatefulWidget {
  const _TopRightControls({required this.light});
  final bool light;
  @override
  State<_TopRightControls> createState() => _TopRightControlsState();
}

class _TopRightControlsState extends State<_TopRightControls> {
  Timer? _ramTimer;
  int? _rssBytes;

  Color get _ink =>
      widget.light ? const Color(0xFF052138) : const Color(0xFFFAF9F5);

  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_syncRamTimer);
    _syncRamTimer();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_syncRamTimer);
    _ramTimer?.cancel();
    super.dispose();
  }

  /// Cheap readout: one RSS read every 3 s, paused entirely in
  /// light-on-resources mode (item 16/18).
  void _syncRamTimer() {
    _ramTimer?.cancel();
    _ramTimer = null;
    if (BtResourceMode.low.value) return;
    _readRss();
    _ramTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _readRss(),
    );
  }

  void _readRss() {
    try {
      final rss = ProcessInfo.currentRss;
      if (mounted && rss != _rssBytes) setState(() => _rssBytes = rss);
    } catch (_) {
      // Platform without RSS (tests/web): chip shows a dash, no crash.
    }
  }

  String get _ramLabel {
    final rss = _rssBytes;
    if (rss == null) return '— MB';
    return '${(rss / (1024 * 1024)).round()} MB';
  }

  Future<void> _openThemeMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final current = BtThemeChoice.choice.value;
    final picked = await showMenu<String>(
      context: context,
      position: position,
      items: [
        _themeItem('dark', 'Dark', _ChromeIconKind.moon, current),
        _themeItem('light', 'Light', _ChromeIconKind.sun, current),
        _themeItem('system', 'System', _ChromeIconKind.system, current),
      ],
    );
    if (picked != null) await BtThemeChoice.setChoice(picked);
  }

  PopupMenuItem<String> _themeItem(
      String value, String label, _ChromeIconKind kind, String current) {
    final selected = value == current;
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          CustomPaint(
            size: const Size(20, 20),
            painter: _ChromeIconPainter(kind: kind, color: _ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                )),
          ),
          if (selected)
            CustomPaint(
              size: const Size(16, 16),
              painter:
                  _ChromeIconPainter(kind: _ChromeIconKind.check, color: _ink),
            ),
        ],
      ),
    );
  }

  Future<void> _openRamSheet() async {
    _readRss();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _RamSheet(
        rssBytes: _rssBytes,
        light: widget.light,
      ),
    );
    _readRss();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: BtThemeChoice.choice,
      builder: (context, choice, _) {
        final kind = switch (choice) {
          'light' => _ChromeIconKind.sun,
          'system' => _ChromeIconKind.system,
          _ => _ChromeIconKind.moon,
        };
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: 'Theme: $choice. Tap to change',
              child: Builder(
                builder: (anchorContext) => InkWell(
                  onTap: () => _openThemeMenu(anchorContext),
                  borderRadius: BorderRadius.circular(999),
                  child: Padding(
                    padding: const EdgeInsets.all(9),
                    child: CustomPaint(
                      size: const Size(22, 22),
                      painter: _ChromeIconPainter(kind: kind, color: _ink),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 2),
            Semantics(
              button: true,
              label: 'Memory use $_ramLabel. Tap for cache options',
              child: InkWell(
                onTap: _openRamSheet,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomPaint(
                        size: const Size(20, 20),
                        painter: _ChromeIconPainter(
                            kind: _ChromeIconKind.ram, color: _ink),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _ramLabel,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _ink.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// RAM detail + clear cache. Clearing is real and safe: decoded
/// images leave the image cache, and temp cover/artwork/thumb files
/// are deleted. Library artwork files are NOT touched — they are the
/// user's covers, not cache.
class _RamSheet extends StatefulWidget {
  const _RamSheet({required this.rssBytes, required this.light});
  final int? rssBytes;
  final bool light;
  @override
  State<_RamSheet> createState() => _RamSheetState();
}

class _RamSheetState extends State<_RamSheet> {
  bool _clearing = false;
  String? _result;

  Future<void> _clearCache() async {
    setState(() {
      _clearing = true;
      _result = null;
    });
    var removed = 0;
    try {
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
      cache.clearLiveImages();
    } catch (_) {}
    try {
      final temp = await getTemporaryDirectory();
      await for (final entry in temp.list(followLinks: false)) {
        final name =
            entry.path.split(Platform.pathSeparator).last.toLowerCase();
        if (name.contains('cover') ||
            name.contains('artwork') ||
            name.contains('thumb')) {
          try {
            await entry.delete(recursive: true);
            removed++;
          } catch (_) {}
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _clearing = false;
      _result = removed == 0
          ? 'Image cache cleared.'
          : 'Image cache cleared, $removed temp cover file(s) removed.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final ink =
        widget.light ? const Color(0xFF052138) : const Color(0xFFFAF9F5);
    final rss = widget.rssBytes;
    final imageBytes = PaintingBinding.instance.imageCache.currentSizeBytes;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: widget.light ? const Color(0xFFF3EDDD) : const Color(0xFF052138),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: ink.withValues(alpha: 0.16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Memory',
              style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ink)),
          const SizedBox(height: 8),
          Text(
            rss == null
                ? 'Memory use is not available on this device.'
                : 'Btmus is using ${(rss / (1024 * 1024)).toStringAsFixed(0)} MB of RAM. '
                    'Decoded covers hold ${(imageBytes / (1024 * 1024)).toStringAsFixed(1)} MB of it.',
            style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13.5,
                height: 1.45,
                color: ink.withValues(alpha: 0.82)),
          ),
          if (_result != null) ...[
            const SizedBox(height: 10),
            Text(_result!,
                style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink)),
          ],
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _clearing ? null : _clearCache,
              child: Text(_clearing ? 'Clearing…' : 'Clear cache'),
            ),
          ),
        ],
      ),
    );
  }
}

enum _ChromeIconKind { sun, moon, system, ram, check }

/// Drawn chrome icons (Ahmed: real drawn icons, never glyphs/emoji).
class _ChromeIconPainter extends CustomPainter {
  const _ChromeIconPainter({required this.kind, required this.color});
  final _ChromeIconKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    switch (kind) {
      case _ChromeIconKind.sun:
        canvas.drawCircle(c, r * 0.42, stroke);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          canvas.drawLine(
            c + Offset(math.cos(a), math.sin(a)) * r * 0.62,
            c + Offset(math.cos(a), math.sin(a)) * r * 0.92,
            stroke,
          );
        }
      case _ChromeIconKind.moon:
        final path = Path()
          ..addArc(Rect.fromCircle(center: c, radius: r * 0.82),
              -math.pi * 0.42, math.pi * 1.55);
        canvas.drawPath(path, stroke);
        final inner = Path()
          ..addArc(
              Rect.fromCircle(
                  center: c + Offset(r * 0.42, -r * 0.28), radius: r * 0.66),
              math.pi * 0.62,
              math.pi * 1.1);
        canvas.drawPath(inner, stroke);
      case _ChromeIconKind.system:
        canvas.drawCircle(c, r * 0.8, stroke);
        canvas.drawArc(Rect.fromCircle(center: c, radius: r * 0.8),
            -math.pi / 2, math.pi, false, fill);
      case _ChromeIconKind.ram:
        final chip = RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: r * 1.25, height: r * 1.05),
          const Radius.circular(3),
        );
        canvas.drawRRect(chip, stroke);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c, width: r * 0.55, height: r * 0.42),
            const Radius.circular(2),
          ),
          fill,
        );
        for (final dx in [-0.42, 0.0, 0.42]) {
          canvas.drawLine(Offset(c.dx + dx * r, c.dy - r * 0.82),
              Offset(c.dx + dx * r, c.dy - r * 0.55), stroke);
          canvas.drawLine(Offset(c.dx + dx * r, c.dy + r * 0.55),
              Offset(c.dx + dx * r, c.dy + r * 0.82), stroke);
        }
      case _ChromeIconKind.check:
        final path = Path()
          ..moveTo(c.dx - r * 0.62, c.dy + r * 0.02)
          ..lineTo(c.dx - r * 0.18, c.dy + r * 0.5)
          ..lineTo(c.dx + r * 0.66, c.dy - r * 0.52);
        canvas.drawPath(path, stroke..strokeWidth = 2.2);
    }
  }

  @override
  bool shouldRepaint(_ChromeIconPainter old) =>
      old.kind != kind || old.color != color;
}
