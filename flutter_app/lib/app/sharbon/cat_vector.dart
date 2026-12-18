import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Charbon vector cat — direct port of BT Dive's CatVector.cs
/// (0.9.3-charbon-smooth, v6 parametric). Ahmed 2026-12-18: "Use same
/// animations as bt dive" in Btmus.
///
/// Every mode is a continuous function of time returning the same pose
/// vector (16 body outline points, head, ears, eyes, nose, 5 tail
/// points, 4 leg joint chains) on a 112-unit canvas. A mode change
/// morphs the whole vector with cubic ease over 350ms from a snapshot
/// of what is on screen, so no joint, ear, eye or tail tip can jump.
/// Two master silhouettes (front seated + side), fixed head/neck/back
/// contour; only legs, tail, eyelid and whole translation move — no
/// bob, no squash-stretch, no jiggling neck, no icons. The bubble is
/// BT Dive only; in Btmus he roams free over the sea.
class CatVectorPose {
  List<Offset> body;
  List<double> head; // x, y, rx, ry, tiltDeg
  Offset earL, earR;
  List<double> eyeL; // x, y, open, alpha
  List<double> eyeR;
  List<double> nose; // x, y, alpha
  List<Offset> tail;
  double tailW;
  List<CatLeg> legs;
  double front, pawPad, breath;

  CatVectorPose({
    required this.body,
    required this.head,
    required this.earL,
    required this.earR,
    required this.eyeL,
    required this.eyeR,
    required this.nose,
    required this.tail,
    required this.tailW,
    required this.legs,
    required this.front,
    this.pawPad = 0,
    this.breath = 0,
  });

  CatVectorPose clone() => CatVectorPose(
        body: List.of(body),
        head: List.of(head),
        earL: earL,
        earR: earR,
        eyeL: List.of(eyeL),
        eyeR: List.of(eyeR),
        nose: List.of(nose),
        tail: List.of(tail),
        tailW: tailW,
        legs: legs.map((l) => l.clone()).toList(),
        front: front,
        pawPad: pawPad,
        breath: breath,
      );

  static double _l(double a, double b, double u) => a + (b - a) * u;
  static Offset _p(Offset a, Offset b, double u) =>
      Offset(_l(a.dx, b.dx, u), _l(a.dy, b.dy, u));

  static CatVectorPose blend(CatVectorPose a, CatVectorPose b, double u) {
    List<double> nums(List<double> x, List<double> y) =>
        [for (var i = 0; i < x.length; i++) _l(x[i], y[i], u)];
    return CatVectorPose(
      body: [for (var i = 0; i < 16; i++) _p(a.body[i], b.body[i], u)],
      head: nums(a.head, b.head),
      earL: _p(a.earL, b.earL, u),
      earR: _p(a.earR, b.earR, u),
      eyeL: nums(a.eyeL, b.eyeL),
      eyeR: nums(a.eyeR, b.eyeR),
      nose: nums(a.nose, b.nose),
      tail: [for (var i = 0; i < 5; i++) _p(a.tail[i], b.tail[i], u)],
      tailW: _l(a.tailW, b.tailW, u),
      legs: [
        for (var i = 0; i < 4; i++)
          CatLeg(
              _p(a.legs[i].hip, b.legs[i].hip, u),
              _p(a.legs[i].knee, b.legs[i].knee, u),
              _p(a.legs[i].foot, b.legs[i].foot, u),
              _l(a.legs[i].w, b.legs[i].w, u)),
      ],
      front: _l(a.front, b.front, u),
      pawPad: _l(a.pawPad, b.pawPad, u),
      breath: _l(a.breath, b.breath, u),
    );
  }

  /// Flat parameter vector, for smoothness measurement/tests.
  List<double> vector() {
    final v = <double>[];
    for (final p in body) {
      v
        ..add(p.dx)
        ..add(p.dy);
    }
    v
      ..addAll(head)
      ..add(earL.dx)
      ..add(earL.dy)
      ..add(earR.dx)
      ..add(earR.dy);
    v
      ..addAll(eyeL)
      ..addAll(eyeR)
      ..addAll(nose);
    for (final p in tail) {
      v
        ..add(p.dx)
        ..add(p.dy);
    }
    v.add(tailW);
    for (final l in legs) {
      v
        ..add(l.hip.dx)
        ..add(l.hip.dy)
        ..add(l.knee.dx)
        ..add(l.knee.dy)
        ..add(l.foot.dx)
        ..add(l.foot.dy)
        ..add(l.w);
    }
    v
      ..add(front)
      ..add(pawPad)
      ..add(breath);
    return v;
  }
}

class CatLeg {
  final Offset hip, knee, foot;
  final double w;
  const CatLeg(this.hip, this.knee, this.foot, this.w);
  CatLeg clone() => CatLeg(hip, knee, foot, w);
}

/// The 21 BT Dive modes, same names CatPoseMachine decides there.
abstract final class CatVector {
  static const double morphSeconds = 0.35;

  static const List<String> modes = [
    'sleep',
    'connect',
    'rest',
    'sit',
    'groom',
    'looking',
    'happy',
    'stretch',
    'thinking',
    'thinking2',
    'thinking3',
    'working',
    'working2',
    'working3',
    'waiting',
    'asking',
    'hearing',
    'paused',
    'watching',
    'waking',
    'leaving',
    'returning',
  ];

  static double cubic(double u) => u * u * (3 - 2 * u);
  static double _clamp01(double u) => math.max(0, math.min(1, u));
  static double _wave(double t, double period, [double phase = 0]) =>
      math.sin(2 * math.pi * (t / period + phase));
  static double _blink(double t) {
    final ph = (t % 3.7) / 3.7;
    if (ph > 0.045) return 1;
    final s = math.sin(math.pi * ph / 0.045);
    return 1 - 0.92 * s * s;
  }

  static Offset _o(double x, double y) => Offset(x, y);
  static List<Offset> _pts(List<(double, double)> raw) =>
      raw.map((p) => Offset(p.$1, p.$2)).toList();
  static CatLeg _leg(double hx, double hy, double kx, double ky, double fx,
          double fy, double w) =>
      CatLeg(_o(hx, hy), _o(kx, ky), _o(fx, fy), w);

  static CatVectorPose archetype(String name) => switch (name) {
        'stand' => CatVectorPose(
            body: _pts([
              (36, 52),
              (44, 46),
              (58, 44),
              (70, 45),
              (79, 50),
              (82, 58),
              (80, 66),
              (72, 70),
              (60, 71),
              (48, 70),
              (40, 67),
              (35, 62),
              (34, 57),
              (34, 54),
              (35, 52),
              (36, 52)
            ]),
            head: [86, 43, 10.5, 10, 8],
            earL: _o(-7, -16),
            earR: _o(4, -17),
            eyeL: [88, 42, 1, 0],
            eyeR: [90, 42, 1, 1],
            nose: [95, 47, 1],
            tail: _pts([(37, 54), (29, 46), (26, 34), (29, 24), (38, 20)]),
            tailW: 6.4,
            legs: [
              _leg(76, 64, 75, 79, 76, 93, 5.6),
              _leg(68, 65, 67, 79, 68, 93, 5.0),
              _leg(42, 63, 39, 78, 41, 93, 6.4),
              _leg(50, 65, 49, 79, 50, 93, 5.4)
            ],
            front: 0),
        'sideSit' => CatVectorPose(
            body: _pts([
              (66, 50),
              (72, 56),
              (74, 66),
              (73, 78),
              (70, 88),
              (62, 93),
              (48, 94),
              (38, 92),
              (33, 84),
              (34, 72),
              (40, 61),
              (49, 54),
              (57, 50),
              (62, 48),
              (65, 48),
              (66, 50)
            ]),
            head: [70, 39, 11, 10.5, 4],
            earL: _o(-8, -15),
            earR: _o(3, -17),
            eyeL: [72, 38, 1, 0],
            eyeR: [74, 38, 1, 1],
            nose: [80, 43, 1],
            tail: _pts([(40, 90), (31, 86), (28, 75), (31, 66), (39, 63)]),
            tailW: 6.2,
            legs: [
              _leg(68, 72, 68, 84, 69, 94, 5.4),
              _leg(61, 74, 61, 85, 62, 94, 4.8),
              _leg(45, 80, 43, 88, 46, 94, 6.0),
              _leg(54, 82, 53, 89, 55, 94, 5.2)
            ],
            front: 0),
        'frontSit' => CatVectorPose(
            body: _pts([
              (56, 47),
              (65, 49),
              (70, 56),
              (72, 68),
              (74, 81),
              (71, 91),
              (63, 96),
              (49, 96),
              (41, 91),
              (38, 81),
              (40, 68),
              (42, 56),
              (47, 49),
              (52, 47),
              (55, 47),
              (56, 47)
            ]),
            head: [56, 36, 12, 11, 0],
            earL: _o(-10, -16),
            earR: _o(10, -16),
            eyeL: [51.5, 36, 1, 1],
            eyeR: [60.5, 36, 1, 1],
            nose: [56, 40.5, 1],
            tail: _pts([(43, 90), (34, 87), (30, 77), (33, 67), (41, 64)]),
            tailW: 6.0,
            legs: [
              _leg(51, 66, 50, 82, 50, 94, 5.2),
              _leg(61, 66, 62, 82, 62, 94, 5.2),
              _leg(45, 84, 43, 90, 46, 95, 5.6),
              _leg(67, 84, 69, 90, 66, 95, 5.6)
            ],
            front: 1),
        'backSit' => _backSit(),
        'loaf' => CatVectorPose(
            body: _pts([
              (78, 64),
              (86, 70),
              (88, 80),
              (84, 89),
              (74, 93),
              (58, 94),
              (42, 93),
              (31, 88),
              (27, 79),
              (30, 70),
              (39, 64),
              (51, 61),
              (63, 61),
              (72, 62),
              (76, 63),
              (78, 64)
            ]),
            head: [80, 68, 11, 10, 14],
            earL: _o(-9, -14),
            earR: _o(2, -16),
            eyeL: [82, 67, 0.08, 0],
            eyeR: [84, 67, 0.08, 1],
            nose: [90, 72, 1],
            tail: _pts([(34, 88), (42, 93), (56, 94), (70, 93), (80, 90)]),
            tailW: 5.8,
            legs: [
              _leg(74, 84, 76, 90, 80, 93, 5.0),
              _leg(66, 86, 67, 91, 70, 94, 4.6),
              _leg(40, 86, 39, 91, 42, 94, 5.4),
              _leg(50, 88, 50, 92, 53, 94, 4.8)
            ],
            front: 0),
        'stretch' => CatVectorPose(
            body: _pts([
              (34, 50),
              (44, 52),
              (56, 58),
              (68, 66),
              (78, 74),
              (84, 82),
              (82, 88),
              (72, 88),
              (58, 84),
              (46, 78),
              (37, 71),
              (32, 62),
              (31, 55),
              (32, 51),
              (33, 50),
              (34, 50)
            ]),
            head: [83, 76, 10.5, 9.5, 26],
            earL: _o(-9, -14),
            earR: _o(1, -16),
            eyeL: [85, 75, 0.15, 0],
            eyeR: [87, 75, 0.15, 1],
            nose: [92, 80, 1],
            tail: _pts([(35, 52), (28, 44), (27, 33), (31, 24), (40, 22)]),
            tailW: 6.2,
            legs: [
              _leg(72, 78, 82, 86, 92, 90, 5.0),
              _leg(64, 80, 73, 87, 83, 91, 4.6),
              _leg(38, 66, 35, 80, 38, 93, 6.2),
              _leg(46, 70, 45, 82, 47, 93, 5.4)
            ],
            front: 0),
        _ => throw ArgumentError.value(name, 'name'),
      };

  static CatVectorPose _backSit() {
    final p = archetype('frontSit');
    p.eyeL[3] = 0;
    p.eyeR[3] = 0;
    p.nose[2] = 0;
    return p;
  }

  static CatVectorPose _shift(CatVectorPose src,
      {double dx = 0,
      double dy = 0,
      double headDx = 0,
      double headDy = 0,
      double headTilt = 0,
      double? eyeOpen,
      double eyeDx = 0,
      double eyeDy = 0,
      double ear = 0,
      double breath = 0}) {
    final p = src.clone();
    for (var i = 0; i < 16; i++) {
      p.body[i] = Offset(p.body[i].dx + dx,
          p.body[i].dy + dy + breath * math.max(0, 70 - p.body[i].dy) * 0.02);
    }
    p.head[0] += dx + headDx;
    p.head[1] += dy + headDy;
    p.head[4] += headTilt;
    p.earL = Offset(p.earL.dx - ear, p.earL.dy + ear * 0.6);
    p.earR = Offset(p.earR.dx + ear, p.earR.dy + ear * 0.6);
    for (final eye in [p.eyeL, p.eyeR]) {
      eye[0] += dx + headDx + eyeDx;
      eye[1] += dy + headDy + eyeDy;
      if (eyeOpen != null) eye[2] = eyeOpen;
    }
    p.nose[0] += dx + headDx;
    p.nose[1] += dy + headDy;
    for (var i = 0; i < 5; i++) {
      p.tail[i] = Offset(p.tail[i].dx + dx, p.tail[i].dy + dy);
    }
    for (var i = 0; i < 4; i++) {
      final l = p.legs[i];
      p.legs[i] = CatLeg(
          Offset(l.hip.dx + dx, l.hip.dy + dy),
          Offset(l.knee.dx + dx, l.knee.dy + dy),
          Offset(l.foot.dx + dx, l.foot.dy + dy),
          l.w);
    }
    p.breath = breath;
    return p;
  }

  static CatVectorPose _tailSway(CatVectorPose src, double t,
      [double amp = 2.2, double period = 2.6]) {
    final p = src.clone();
    for (var i = 0; i < 5; i++) {
      final f = math.pow(i / 4.0, 1.6).toDouble();
      p.tail[i] = Offset(p.tail[i].dx + amp * f * _wave(t, period),
          p.tail[i].dy + amp * 0.45 * f * _wave(t, period, 0.25));
    }
    return p;
  }

  static CatVectorPose _legLift(CatVectorPose src, int idx, double lift,
      [double swing = 0]) {
    final p = src.clone();
    final l = p.legs[idx];
    p.legs[idx] = CatLeg(
        l.hip,
        Offset(l.knee.dx + swing * 0.6, l.knee.dy - lift * 0.55),
        Offset(l.foot.dx + swing, l.foot.dy - lift),
        l.w);
    return p;
  }

  static CatVectorPose _walk(CatVectorPose p, double t, [double speed = 1]) {
    final ph = 2 * math.pi * t * speed / 0.9;
    for (final (idx, off) in [
      (0, 0.0),
      (3, 0.15),
      (1, math.pi),
      (2, math.pi + 0.15)
    ]) {
      final s = math.sin(ph + off);
      p = _legLift(p, idx, math.max(0, s) * 5.5, math.cos(ph + off) * 4.2);
    }
    return _shift(p,
        dy: math.sin(ph * 2) * 0.7, headDy: math.sin(ph * 2 + 0.6) * 0.5);
  }

  /// Continuous pose for a Dive mode at t seconds in the mode.
  static CatVectorPose poseAt(String mode, double t) {
    final br = _wave(t, 3.4);
    final bl = _blink(t);
    switch (mode) {
      case 'sleep':
        return _tailSway(
            _shift(archetype('loaf'),
                breath: br, eyeOpen: 0.06, headDy: br * 0.35),
            t,
            0.7,
            4.5);
      case 'paused':
        return archetype('loaf'); // frozen, no icons
      case 'connect':
        final sniff = _wave(t, 1.4);
        final p = _shift(archetype('stand'),
            headDx: 2.4 * (0.5 + 0.5 * sniff),
            headDy: 0.8 * _wave(t, 1.4, 0.25),
            eyeOpen: bl,
            ear: 0.6 * _wave(t, 2.8));
        return _tailSway(p, t, 1.6, 2.2);
      case 'rest':
        return _tailSway(
            _shift(archetype('sideSit'),
                breath: br, eyeOpen: bl, headTilt: 1.5 * _wave(t, 5.0)),
            t,
            1.8,
            3.0);
      case 'sit':
        return _tailSway(
            _shift(archetype('frontSit'),
                breath: br, eyeOpen: bl, headTilt: 2.0 * _wave(t, 4.6)),
            t,
            1.8,
            2.8);
      case 'groom':
        final cyc = (t % 2.5) / 2.5;
        final lift =
            math.pow(math.sin(math.pi * _clamp01(cyc / 0.8)), 1.5).toDouble();
        final p = _shift(archetype('sideSit'),
            headDy: 3.2 * lift,
            headDx: -1.6 * lift,
            headTilt: 9 * lift,
            eyeOpen: math.min(bl, 1 - 0.55 * lift));
        return _tailSway(_legLift(p, 0, 15 * lift, -6 * lift), t, 1.4, 3.2);
      case 'looking':
        final gaze = _wave(t, 3.5);
        final p = _shift(archetype('sideSit'),
            headDx: 2.0 * gaze,
            headDy: -2.2 * (0.5 + 0.5 * _wave(t, 3.5, 0.25)),
            headTilt: -7 + 5 * gaze,
            eyeOpen: bl,
            eyeDx: 1.6 * gaze,
            eyeDy: -1.0);
        return _tailSway(p, t, 1.7, 2.9);
      case 'happy':
        final relax = 0.5 + 0.5 * _wave(t, 2.5);
        return _tailSway(
            _shift(archetype('frontSit'),
                breath: br,
                eyeOpen: 0.12,
                headDy: -1.2 * relax,
                headTilt: 2.5 * _wave(t, 2.5)),
            t,
            2.4,
            2.0);
      case 'stretch':
        final cyc = (t % 2.8) / 2.8;
        final deep =
            math.pow(math.sin(math.pi * _clamp01(cyc)), 1.3).toDouble();
        final p = CatVectorPose.blend(
            archetype('sideSit'), archetype('stretch'), deep);
        return _tailSway(
            _shift(p, eyeOpen: 1 - 0.8 * deep, breath: br * 0.5), t, 1.5, 2.6);
      case 'thinking':
        final p = _shift(archetype('sideSit'),
            headTilt: -4 + 2 * _wave(t, 2.4), eyeOpen: bl, eyeDy: -1.2);
        final rub = 0.5 + 0.5 * _wave(t, 1.2);
        p.tail = _pts([
          (40, 90),
          (30, 84),
          (26, 68),
          (34, 50),
          (58 + 6 * rub, 34 + 3 * _wave(t, 1.2, 0.25))
        ]);
        return p;
      case 'thinking2':
        final lift = 0.5 + 0.5 * _wave(t, 2.6);
        final p = _shift(archetype('frontSit'),
            headTilt: 3 * _wave(t, 2.6),
            eyeOpen: bl,
            eyeDy: -1.2,
            eyeDx: 1.2 * _wave(t, 2.6));
        return _tailSway(
            _legLift(p, 1, 19 * (0.35 + 0.65 * lift), -4.5), t, 1.6, 2.7);
      case 'thinking3':
        final lift = 0.45 + 0.55 * (0.5 + 0.5 * _wave(t, 2.8));
        final p = _shift(archetype('sideSit'),
            headDy: 2.2 * lift - 1.2,
            headTilt: 6 * lift - 4,
            eyeOpen: bl,
            eyeDy: -1.4);
        return _tailSway(_legLift(p, 0, 13 * lift, -5 * lift), t, 1.4, 3.0);
      case 'working':
        return _tailSway(
            _walk(_shift(archetype('stand'), eyeOpen: bl), t, 1.15),
            t,
            1.8,
            1.8);
      case 'working2':
        final press = _wave(t, 1.4);
        var p = _shift(archetype('frontSit'),
            breath: br * 0.6,
            eyeOpen: bl,
            headDy: 1.4 * (0.5 + 0.5 * press),
            dx: 0.8 * press);
        p = _legLift(p, 0, 13 + 4 * press, -7);
        p = _legLift(p, 1, 13 - 4 * press, 7);
        p.pawPad = 1;
        return _tailSway(p, t, 2.0, 2.2);
      case 'working3':
        final lean = 0.5 + 0.5 * _wave(t, 2.0);
        final p = _shift(archetype('stand'),
            headDx: 4.5 * lean,
            headDy: 2.0 * lean,
            headTilt: 6 * lean,
            eyeOpen: 1 - 0.35 * lean);
        return _tailSway(p, t, 1.5, 2.4);
      case 'waiting':
        return _tailSway(
            _shift(archetype('frontSit'),
                breath: br, eyeOpen: bl, headDy: -0.8 + 0.5 * _wave(t, 5.0)),
            t,
            1.6,
            3.4);
      case 'hearing':
        return _tailSway(
            _shift(archetype('frontSit'),
                breath: br,
                eyeOpen: bl,
                headTilt: 6 + 2.5 * _wave(t, 2.2),
                headDy: -1.4,
                ear: 0.9),
            t,
            1.4,
            3.0);
      case 'asking':
        return _tailSway(
            _shift(archetype('frontSit'),
                breath: br,
                eyeOpen: bl,
                headTilt: 4.5 + 1.8 * _wave(t, 3.0),
                headDy: -1.0),
            t,
            1.7,
            3.0);
      case 'watching':
        final gaze = _wave(t, 4.2);
        final p = _shift(archetype('sideSit'),
            headDx: 1.8 * gaze,
            headTilt: 4 * gaze,
            eyeOpen: bl,
            eyeDx: 1.7 * gaze);
        return _tailSway(p, t, 1.2, 3.6);
      case 'waking':
        final u = cubic(_clamp01(t / 2.0));
        final p = CatVectorPose.blend(
            archetype('loaf'), _shift(archetype('sideSit'), eyeOpen: bl), u);
        return _tailSway(_shift(p, breath: br * (1 - u)), t, 1.2, 3.2);
      case 'leaving':
        return _tailSway(
            _walk(
                _shift(archetype('stand'),
                    eyeOpen: bl, dx: 3 * _clamp01(t / 1.2)),
                t,
                1.3),
            t,
            1.9,
            1.7);
      case 'returning':
        final u = cubic(_clamp01((t - 0.5) / 1.3));
        final p = CatVectorPose.blend(archetype('backSit'),
            _shift(archetype('frontSit'), eyeOpen: bl), u);
        return _tailSway(_shift(p, breath: br), t, 1.7, 2.9);
      default:
        throw ArgumentError.value(mode, 'mode');
    }
  }
}

/// Frame-synced presentation state: morphs the full pose vector on a
/// mode change (350ms cubic, from the on-screen snapshot — zero jump,
/// even mid-motion). Mirror of Dive's CatAnimator.
class CatAnimator {
  String _mode = 'sleep';
  double _modeT = 0;
  double _morphT = 1;
  CatVectorPose _from = CatVector.poseAt('sleep', 0);
  CatVectorPose current = CatVector.poseAt('sleep', 0);

  String get mode => _mode;
  double get modeT => _modeT;

  void setMode(String mode) {
    if (mode == _mode) return;
    _from = current.clone();
    _mode = mode;
    _modeT = 0;
    _morphT = 0;
  }

  CatVectorPose advance(double dtSeconds) {
    _modeT += dtSeconds;
    final target = CatVector.poseAt(_mode, _modeT);
    if (_morphT < 1) {
      _morphT = math.min(1, _morphT + dtSeconds / CatVector.morphSeconds);
      current = CatVectorPose.blend(_from, target, CatVector.cubic(_morphT));
    } else {
      current = target;
    }
    return current;
  }

  /// Reduced motion: settle on the mode's first pose, no morph.
  void freeze(String mode) {
    _mode = mode;
    _modeT = 0;
    _morphT = 1;
    current = CatVector.poseAt(mode, 0);
    _from = current.clone();
  }
}
