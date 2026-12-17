// Change icon: registry shape, channel contract (mocked), native
// asset/manifest/plist sync, Settings section UI + golden screenshot
// (../../screenshots/btmus-4.0-change-icon.png, --update-goldens).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/settings/app_icon_service.dart';
import 'package:btmu/features/settings/change_icon_section.dart';

const _channel = MethodChannel('btmu/app_icon');

String _pascal(String id) =>
    id.split('_').map((p) => p[0].toUpperCase() + p.substring(1)).join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('registry', () {
    test('12 icons, 6 dark + 6 bright, unique ids', () {
      expect(appIconOptions, hasLength(12));
      expect(darkAppIcons, hasLength(6));
      expect(brightAppIcons, hasLength(6));
      expect(appIconOptions.map((o) => o.id).toSet(), hasLength(12));
    });

    test('dominants are BT palette colours or their shades/tints', () {
      // Palette: ivory #FAF9F5, black #141413, blue #006491,
      // terracotta #C04D36, warm #E5E1D6, stone #9E9688, red
      // #E60012. Dark six use the colour or a dark shade, bright
      // six the colour or an ivory tint (tool/generate_app_icons.py).
      const expected = {
        'obsidian': '#141413',
        'deep_harbour': '#002A3D',
        'bt_blue': '#006491',
        'ember': '#773022',
        'crimson': '#85000A',
        'umber': '#4C4841',
        'ivory': '#FAF9F5',
        'warm_neutral': '#E5E1D6',
        'pale_harbour': '#C3D8DF',
        'pale_terracotta': '#ECD0C7',
        'pale_rose': '#F7D1D1',
        'stone_mist': '#CECAC1',
      };
      for (final o in appIconOptions) {
        expect(o.dominantHex, expected[o.id], reason: o.id);
      }
    });

    test('preview assets are bundled', () async {
      for (final o in appIconOptions) {
        final data = await rootBundle.load(o.previewAsset);
        expect(data.lengthInBytes, greaterThan(1000), reason: o.id);
      }
    });

    test('iOS sets, Android mipmaps, manifest aliases, plist in sync', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      // Exactly one enabled launcher alias: the default.
      expect('android:enabled="true"'.allMatches(manifest), hasLength(1));
      expect(manifest, contains('.MainActivityDefault'));
      for (final o in appIconOptions) {
        final setDir =
            'ios/Runner/Assets.xcassets/AppIcon${_pascal(o.id)}.appiconset';
        expect(File('$setDir/icon-1024.png').existsSync(), isTrue,
            reason: o.id);
        expect(File('$setDir/Contents.json').existsSync(), isTrue,
            reason: o.id);
        expect(plist, contains('AppIcon${_pascal(o.id)}'), reason: o.id);
        expect(manifest, contains('.MainActivity${_pascal(o.id)}'),
            reason: o.id);
        expect(manifest, contains('@mipmap/ic_launcher_${o.id}'), reason: o.id);
        for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
          // These PNGs are binary assets: they must be uploaded to the
          // repo (web UI / git), the text connector cannot push them.
          // CI run 23 failed here only because the 70 Android mipmaps
          // had not been uploaded to branch v4.0 yet.
          expect(
            File('android/app/src/main/res/mipmap-$d/'
                    'ic_launcher_${o.id}.png')
                .existsSync(),
            isTrue,
            reason:
                'missing android mipmap-$d/ic_launcher_${o.id}.png in repo',
          );
        }
      }
      // Night-qualified default + iOS dark/tinted variants.
      for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(
          File('android/app/src/main/res/mipmap-night-$d/ic_launcher.png')
              .existsSync(),
          isTrue,
          reason: 'night $d',
        );
      }
      final appIconContents =
          File('ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json')
              .readAsStringSync();
      expect(appIconContents, contains('"value": "dark"'));
      expect(appIconContents, contains('"value": "tinted"'));
    });
  });

  group('channel', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    test('getCurrent + setIcon success, default is null', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        return call.method == 'getCurrent' ? 'ember' : null;
      });
      final service = AppIconService();
      final current = await service.getCurrent();
      expect(current.isSuccess, isTrue);
      expect(current.currentId, 'ember');

      final applied = await service.setIcon('ivory');
      expect(applied.isSuccess, isTrue);
      expect(applied.currentId, 'ivory');
      expect(calls.last.method, 'setIcon');
      expect(calls.last.arguments, {'name': 'ivory'});

      final restored = await service.setIcon(null);
      expect(restored.isSuccess, isTrue);
      expect(restored.currentId, isNull);
      expect(calls.last.arguments, {'name': null});
    });

    test('platform refusal is an honest failure value', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        throw PlatformException(code: 'icon_failed', message: 'System said no');
      });
      final result = await AppIconService().setIcon('crimson');
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, 'System said no');
    });

    test('missing channel and unknown id fail without pretending', () async {
      messenger.setMockMethodCallHandler(_channel, null);
      final missing = await AppIconService().getCurrent();
      expect(missing.isSuccess, isFalse);
      expect(missing.errorMessage, contains('not available'));

      var called = false;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        called = true;
        return null;
      });
      final unknown = await AppIconService().setIcon('nope');
      expect(unknown.isSuccess, isFalse);
      expect(called, isFalse);
    });
  });

  group('settings UI', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    Future<void> pumpSection(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 1250);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BttTheme.buildDarkTheme(),
          home: const Scaffold(
            backgroundColor: Color(0xFF0A0A09),
            body: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(22, 24, 22, 24),
              child: ChangeIconSection(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets(
        'grid shows default + 6 dark + 6 bright, current marked, '
        'tap applies', (tester) async {
      String? applied;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'getCurrent') return 'bt_blue';
        applied = (call.arguments as Map)['name'] as String?;
        return null;
      });
      await pumpSection(tester);

      expect(find.text('Change icon'), findsOneWidget);
      expect(find.text('Default (system)'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);
      expect(find.text('Bright'), findsOneWidget);
      for (final o in appIconOptions) {
        expect(find.text(o.name), findsOneWidget, reason: o.id);
      }
      // BT Blue is current: exactly one check mark.
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.tap(find.text('Ivory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(applied, 'ivory');
      expect(find.text('App icon changed to Ivory.'), findsOneWidget);
    });

    testWidgets('refusal shows error, mark does not move', (tester) async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'getCurrent') return null;
        throw PlatformException(
            code: 'unsupported', message: 'Not supported here');
      });
      await pumpSection(tester);
      await tester.tap(find.text('Crimson'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Could not change the icon'), findsOneWidget);
      expect(find.textContaining('Not supported here'), findsWidgets);
    });

    testWidgets('golden change-icon screenshot', (tester) async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        return call.method == 'getCurrent' ? 'bt_blue' : null;
      });
      // Real btsansfont so the screenshot reads like the app.
      await tester.runAsync(() async {
        final loader = FontLoader('btsansfont')
          ..addFont(rootBundle.load('assets/fonts/btsansfont-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/btsansfont-Bold.ttf'));
        await loader.load();
        // MaterialIcons glyphs (check badge) from the SDK bundle.
        final root = Platform.environment['FLUTTER_ROOT'] ??
            File(Platform.resolvedExecutable)
                .parent
                .parent
                .parent
                .parent
                .path;
        final icons = File(
            '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
        if (icons.existsSync()) {
          final iconLoader = FontLoader('MaterialIcons')
            ..addFont(Future.value(
                ByteData.view(icons.readAsBytesSync().buffer)));
          await iconLoader.load();
        }
      });
      await pumpSection(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-change-icon.png'),
      );
    });
  });
}
