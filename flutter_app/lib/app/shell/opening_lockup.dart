import 'dart:async';
import 'package:btmu/app/theme/font_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Btmus opening (4.2, Ahmed item 10): the BT group animation shows the
/// app mark, "by" and the BT Group logo + "Taboubi Ahmed" over a full
/// dark curtain — THEN the app starts: the curtain fades away and the
/// SAME lockup glides to the top corner and stays always. Never unmounts,
/// never disappears/reappears. Reduce motion: corner immediately, no
/// curtain.
///
/// Design v2 settled chrome: small BT logo + BY TABOUBI AHMED top-left
/// (screens.html `.lockup`: logo 21 px, 10.5 px letterspaced label),
/// BTMUS 4.0 top-right (`.status`: 11 px, .18em tracking). The tag
/// fades in only once the lockup has settled, so the opening centre
/// composition stays exactly as approved.
class OpeningLockup extends StatefulWidget {
  const OpeningLockup(
      {super.key,
      this.glideDelay = const Duration(milliseconds: 350),
      this.curtain = true});
  final Duration glideDelay;

  /// 4.2: the dark curtain that hides the app until the BT animation has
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
    // Ahmed: exactly under time/status/notch safe area (iOS+Android),
    // never hiding time. MediaQuery padding is status/cutout inset.
    final safe = MediaQuery.paddingOf(context);
    final top = safe.top + 6;
    final cornerLeft = safe.left + 14; // Ahmed: tiny space from screen edge, not extremely left
    // Centre start -> top-left corner end, transform/position only.
    final lockup = _Lockup(compact: settled);
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          children: [
            // 4.2 (item 10): the dark curtain covers the app while the BT
            // "by Taboubi Ahmed" animation plays; as the lockup glides to
            // the corner the curtain fades out and the app starts.
            if (widget.curtain)
              Positioned.fill(
                child: AnimatedOpacity(
                  opacity: settled ? 0.0 : 1.0,
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 800),
                  curve: Curves.easeOutCubic,
                  child: const ColoredBox(color: Color(0xFF0A0A09)),
                ),
              ),
            AnimatedPositioned(
              duration:
                  reduce ? Duration.zero : const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              left: settled ? cornerLeft : size.width / 2 - 130,
              top: settled ? top : size.height / 2 - 120,
              width: settled ? 270 : 260,
              child: Align(alignment: Alignment.topLeft, child: AnimatedSwitcher(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 500),
                child: KeyedSubtree(key: ValueKey(settled), child: lockup),
              )),
            ),
          ],
        ),
      ),
    );
  }
}

class _Lockup extends StatelessWidget {
  const _Lockup({required this.compact});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    if (compact) {
      // Large mark, signature stepped down and inset beneath it.
      return Column(
        key: const ValueKey('bt-lockup-corner'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset('assets/images/bt_logo_white.png', height: 44),
          Padding(
            padding: const EdgeInsets.only(left: 34, top: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 16,
                    height: 1.5,
                    color: const Color(0xFFD51240),
                  ),
                  const SizedBox(width: 6),
                  const Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: 'by  ',
                          style: TextStyle(
                              fontWeight: FontWeight.w300,
                              color: Color(0xB3FAF9F5))),
                      TextSpan(
                          text: 'Taboubi Ahmed',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFFAF9F5))),
                    ]),
                    style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11.5,
                        letterSpacing: 0.6),
                  ),
                ],
              ),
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
        const Text('by',
            style: TextStyle(
                fontFamily: 'Inter',
                color: Color(0xFFFAF9F5),
                fontSize: 15)),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/images/bt_logo_white.png', height: 34),
            const SizedBox(width: 10),
            const Text('Taboubi Ahmed',
                style: TextStyle(
                    fontFamily: 'Inter',
                    color: Color(0xFFFAF9F5),
                    fontSize: 17,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ],
    );
  }
}
