// Phase 4 provider goldens -> ../../screenshots/
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/provider/provider_screen.dart';
import 'package:btmu/features/provider/provider_service.dart';
import 'package:btmu/features/provider/provider_store.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('btsansfont')
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Bold.ttf'));
  await loader.load();
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    for (final p in [
      '${dir.path}/material_fonts/MaterialIcons-Regular.otf',
      '${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${dir.path}/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]) {
      final f = File(p);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.view(bytes.buffer))))
            .load();
        return;
      }
    }
    dir = dir.parent;
  }
}

Widget _wrap(Widget screen) => ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: BttTheme.buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(390, 844), disableAnimations: true),
          child: Scaffold(
            body: Stack(children: [
              const ColoredBox(color: Color(0xFF0A0A09)),
              const Positioned.fill(
                  child:
                      LivingSea(page: SeaPage.importPage, forceFallback: true)),
              Padding(padding: const EdgeInsets.only(top: 40), child: screen),
            ]),
          ),
        ),
      ),
    );

ConnectedProvider _provider(ProviderMode mode, String name) =>
    ConnectedProvider(
      id: '$name@provider.example',
      name: name,
      baseUrl: Uri.parse('https://provider.example'),
      manifest: ProviderManifest(id: name, name: name, mode: mode),
      createdAtMs: 1,
      lastUsedAtMs: 2,
    );

List<ProviderItem> _items() => [
      ProviderItem(
        id: '1',
        title: 'Midnight Sea',
        artist: 'Charbon',
        format: 'mp3',
        sizeBytes: 5 * 1024 * 1024,
        downloadUrl: Uri.parse('https://provider.example/midnight.mp3'),
      ),
      ProviderItem(
        id: '2',
        title: 'Terracotta Sky',
        artist: 'Sea Songs',
        format: 'flac',
        sizeBytes: 24 * 1024 * 1024,
        downloadUrl: Uri.parse('https://provider.example/sky.flac'),
      ),
    ];

class _StubService extends ProviderService {
  @override
  Future<File> downloadItem(
    ConnectedProvider provider,
    ProviderItem item, {
    String? credential,
    Set<String> approvedHosts = const {},
    void Function(int received, int? total)? onProgress,
    SafeCancelToken? cancelToken,
  }) async {
    final f = File(
        '${Directory.systemTemp.path}/btmus_stub_${item.id}.mp3');
    await f.writeAsBytes([1, 2, 3]);
    onProgress?.call(3, 3);
    return f;
  }
}

void main() {
  setUpAll(_loadFonts);

  Future<void> golden(WidgetTester tester, Widget screen, String name) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(screen));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/$name'));
  }

  testWidgets('connect + history golden', (tester) async {
    await golden(
      tester,
      ProviderScreen(
        store: InMemoryProviderStore(),
        initialHistory: [
          _provider(ProviderMode.search, 'Sea Search'),
          _provider(ProviderMode.files, 'Harbour Files'),
        ],
      ),
      'btmus-4.0-provider-connect.png',
    );
    expect(find.text('Previous providers'), findsOneWidget);
  });

  testWidgets('search mode golden + download reports library status',
      (tester) async {
    await golden(
      tester,
      ProviderScreen(
        service: _StubService(),
        store: InMemoryProviderStore(),
        importer: (p, item, f) async => 'In your library: ${item.title}',
        initialProvider: _provider(ProviderMode.search, 'Sea Search'),
        initialItems: _items(),
      ),
      'btmus-4.0-provider-search.png',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.download_rounded).first);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('In your library: Midnight Sea'),
        findsOneWidget);
  });

  testWidgets('files mode golden', (tester) async {
    await golden(
      tester,
      ProviderScreen(
        store: InMemoryProviderStore(),
        initialProvider: _provider(ProviderMode.files, 'Harbour Files'),
        initialItems: _items(),
      ),
      'btmus-4.0-provider-files.png',
    );
  });

  testWidgets('second-link mode golden', (tester) async {
    await golden(
      tester,
      ProviderScreen(
        store: InMemoryProviderStore(),
        initialProvider: _provider(ProviderMode.link, 'Sea Link'),
      ),
      'btmus-4.0-provider-second-link.png',
    );
    expect(find.text('Get files'), findsOneWidget);
  });
}
