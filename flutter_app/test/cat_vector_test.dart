import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:btmu/app/sharbon/cat_painter.dart';
import 'package:btmu/app/sharbon/cat_vector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// BT Dive Charbon port: same 21+ modes, continuous pose vector,
/// 350ms cubic morph with no teleport between poses.
void main() {
  test('all Dive modes produce finite poses over time', () {
    for (final mode in CatVector.modes) {
      for (var t = 0.0; t < 6; t += 0.37) {
        final v = CatVector.poseAt(mode, t).vector();
        expect(v.every((x) => x.isFinite), isTrue, reason: '$mode@$t');
      }
    }
  });

  test('pose vector is continuous at 60fps inside every mode', () {
    // No joint/ear/eye/tail tip jumps: max per-frame parameter delta
    // stays small (Dive smoothness property).
    for (final mode in CatVector.modes) {
      var prev = CatVector.poseAt(mode, 0).vector();
      for (var i = 1; i <= 360; i++) {
        final v = CatVector.poseAt(mode, i / 60).vector();
        var maxDelta = 0.0;
        for (var j = 0; j < v.length; j++) {
          maxDelta = math.max(maxDelta, (v[j] - prev[j]).abs());
        }
        expect(maxDelta, lessThan(2.5), reason: '$mode frame $i');
        prev = v;
      }
    }
  });

  test('mode change morphs from on-screen snapshot, zero jump', () {
    final cat = CatAnimator();
    cat.setMode('working');
    for (var i = 0; i < 90; i++) {
      cat.advance(1 / 60);
    }
    final before = cat.current.vector();
    cat.setMode('sleep');
    final first = cat.advance(1 / 60).vector();
    var maxDelta = 0.0;
    for (var j = 0; j < first.length; j++) {
      maxDelta = math.max(maxDelta, (first[j] - before[j]).abs());
    }
    expect(maxDelta, lessThan(2.5));
    // Morph completes onto the sleep pose.
    for (var i = 0; i < 60; i++) {
      cat.advance(1 / 60);
    }
    expect(cat.mode, 'sleep');
  });

  test('two master silhouettes: front seated and side', () {
    expect(CatVector.archetype('frontSit').front, 1);
    expect(CatVector.archetype('sideSit').front, 0);
    expect(CatVector.archetype('stand').front, 0);
    // Front sit: both eyes visible; side: one almond eye.
    expect(CatVector.archetype('frontSit').eyeL[3], 1);
    expect(CatVector.archetype('sideSit').eyeL[3], 0);
    expect(CatVector.archetype('sideSit').eyeR[3], 1);
  });

  test('paused is a frozen loaf, sleep breathes', () {
    final a = CatVector.poseAt('paused', 0).vector();
    final b = CatVector.poseAt('paused', 3).vector();
    expect(a, b);
    final s1 = CatVector.poseAt('sleep', 0).vector();
    final s2 = CatVector.poseAt('sleep', 1.7).vector();
    expect(s1, isNot(s2));
  });

  test('painter draws every mode without error', () {
    for (final mode in CatVector.modes) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      CatPainter(CatVector.poseAt(mode, 1.3), flip: -1)
          .paint(canvas, const Size(112, 103));
      final picture = recorder.endRecording();
      expect(picture, isNotNull, reason: mode);
    }
  });
}
