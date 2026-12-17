import 'dart:async';
import 'package:flutter/material.dart';

/// Btmus 4.0 opening glide (Ahmed): app logo centre, "by", BT Group logo
/// + Taboubi Ahmed; then the SAME lockup glides to the top corner and
/// stays always. Never unmounts, never disappears/reappears.
/// Reduce motion: appears directly in the corner.
///
/// Design v2 settled chrome: small BT logo + BY TABOUBI AHMED top-left
/// (screens.html `.lockup`: logo 21 px, 10.5 px letterspaced label),
/// BTMUS 4.0 top-right (`.status`: 11 px, .18em tracking). The tag
/// fades in only once the lockup has settled, so the opening centre
/// composition stays exactly as approved.
class OpeningLockup extends StatefulWidget {
  const OpeningLockup(
      {super.key, this.glideDelay = const Duration(milliseconds: 350)});
  final Duration glideDelay;
  @override
  State<OpeningLockup> createState() => _OpeningLockupState();
}

class _OpeningLockupState extends State<OpeningLockup> {
  bool _settled = false;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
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
    final top = MediaQuery.paddingOf(context).top + 10;
    // Centre start -> top-left corner end, transform/position only.
    final lockup = _Lockup(compact: settled);
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          children: [
            AnimatedPositioned(
              duration:
                  reduce ? Duration.zero : const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              left: settled ? 22 : size.width / 2 - 130,
              top: settled ? top : size.height / 2 - 120,
              width: settled ? 240 : 260,
              child: AnimatedSwitcher(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 500),
                child: KeyedSubtree(key: ValueKey(settled), child: lockup),
              ),
            ),
            // BTMUS 4.0, top-right, once settled (v2 status row).
            AnimatedPositioned(
              duration:
                  reduce ? Duration.zero : const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              right: 22,
              top: top + 4,
              child: AnimatedOpacity(
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 500),
                opacity: settled ? 1 : 0,
                child: const Text(
                  'BTMUS 4.0',
                  key: ValueKey('btmus-4-0-tag'),
                  style: TextStyle(
                    fontFamily: 'btsansfont',
                    color: Color(0xFFFAF9F5),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                  ),
                ),
              ),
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
      return Row(
        key: const ValueKey('bt-lockup-corner'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/images/bt_logo_white.png', height: 21),
          const SizedBox(width: 9),
          const Flexible(
            child: Text(
              'by Taboubi Ahmed',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'btsansfont',
                color: Color(0xD1FAF9F5),
                fontSize: 10.5,
                letterSpacing: 2.3,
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
                fontFamily: 'btsansfont',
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
                    fontFamily: 'btsansfont',
                    color: Color(0xFFFAF9F5),
                    fontSize: 17,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ],
    );
  }
}
