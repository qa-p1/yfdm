// Renders the main screens to PNGs for design review:
//   flutter test test/preview_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yfdm/app/theme.dart';
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/prefs.dart';
import 'package:yfdm/core/resolver.dart';
import 'package:yfdm/ui/home.dart';
import 'package:yfdm/ui/kit.dart';
import 'package:yfdm/ui/link_sheet.dart';

Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }

  await load('Bricolage', 'assets/fonts/BricolageGrotesque.ttf');
  await load('PhosphorRegular', 'assets/icons/Phosphor.ttf');
  await load('PhosphorBold', 'assets/icons/Phosphor-Bold.ttf');
  await load('PhosphorFill', 'assets/icons/Phosphor-Fill.ttf');
}

class _FakeResolver extends Resolver {
  _FakeResolver(this.result) : super(useExtractor: false);
  final LinkResult result;
  @override
  Future<LinkResult> resolve(String url, {int depth = 0}) async => result;
}

const _plan = EnginePlan(parts: [], ext: 'mp4');

Choice _v(int h, int size, {String label = ''}) => Choice(
  key: 'v:$h',
  kind: ChoiceKind.video,
  label: label.isEmpty ? (h == 2160 ? '4K' : '${h}p') : label,
  detail: h > 1080 ? 'MP4 · AV1 · 60 fps' : 'MP4 · H.264',
  size: size,
  height: h,
  plan: _plan,
);

final _media = LinkResult(
  url: 'https://www.youtube.com/watch?v=x',
  kind: LinkKind.media,
  title: 'Harbour at dawn: a slow film about boats, tides and first light',
  site: 'YouTube',
  uploader: 'Tidewater Films',
  thumbnail: 'fixture:harbour',
  duration: 1284,
  video: [
    _v(2160, 1210000000),
    _v(1440, 640000000),
    _v(1080, 212000000),
    _v(720, 98000000),
    _v(480, 51000000),
    _v(360, 30000000),
  ],
  audio: const [
    Choice(
      key: 'a:best',
      kind: ChoiceKind.audio,
      label: 'Best audio',
      detail: 'M4A · AAC · 129 kbps',
      size: 20700000,
      plan: _plan,
    ),
    Choice(
      key: 'a:opus',
      kind: ChoiceKind.audio,
      label: 'Opus',
      detail: 'WebM · Opus · 133 kbps',
      size: 21300000,
      plan: _plan,
    ),
  ],
  videoOnly: [_v(2160, 1180000000), _v(1080, 190000000)],
);

Downloads _downloads() {
  final d = Downloads(
    storeFile: File('${Directory.systemTemp.path}/yfdm-preview.json'),
    downloadDir: '/home/you/Downloads/yfdm',
  );
  DownloadItem it(
    String id,
    String title,
    String thumb,
    ItemState s,
    ChoiceKind k,
    String label,
    String detail,
    int done,
    int total,
    double speed, {
    String? err,
  }) => DownloadItem(
    id: id,
    title: title,
    sourceUrl: 'https://example.com/$id',
    kind: k,
    label: label,
    detail: detail,
    dir: '/tmp',
    thumbnail: thumb.isEmpty ? null : 'fixture:$thumb',
    state: s,
    done: done,
    total: total,
    speed: speed,
    errorKind: err,
    plan: EnginePlan(
      parts: const [],
      ext: k == ChoiceKind.file ? 'pdf' : 'mp4',
    ),
  );
  d.items.addAll([
    it(
      'a',
      'Harbour at dawn: a slow film about boats, tides and first light',
      'harbour',
      ItemState.running,
      ChoiceKind.video,
      '1080p',
      'MP4 · H.264',
      128400000,
      212000000,
      8400000,
    ),
    it(
      'b',
      'Night drive (synthwave mix)',
      'synth',
      ItemState.running,
      ChoiceKind.audio,
      'Best audio',
      'M4A · AAC',
      6100000,
      20700000,
      2100000,
    ),
    it(
      'c',
      'Field notes, episode 41',
      'vinyl',
      ItemState.paused,
      ChoiceKind.audio,
      'Best audio',
      'M4A',
      31000000,
      58000000,
      0,
    ),
    it(
      'd',
      'Old growth: walking the Hoh rainforest',
      'forest',
      ItemState.done,
      ChoiceKind.video,
      '4K',
      'MP4 · AV1',
      1210000000,
      1210000000,
      0,
    ),
    it(
      'e',
      'Coastal survey 2026.pdf',
      '',
      ItemState.done,
      ChoiceKind.file,
      'Coastal survey 2026.pdf',
      'PDF',
      4400000,
      4400000,
      0,
    ),
    it(
      'f',
      'Members-only stream',
      '',
      ItemState.failed,
      ChoiceKind.video,
      '720p',
      'MP4',
      0,
      0,
      0,
      err: 'expired',
    ),
  ]);
  return d;
}

Future<void> _shot(
  WidgetTester tester,
  String name,
  Widget child, {
  Brightness b = Brightness.light,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(b),
      home: child,
    ),
  );
  await tester.runAsync(
    () => Future.delayed(const Duration(milliseconds: 400)),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    final cache = <String, Uint8List>{};
    for (final n in ['harbour', 'synth', 'forest', 'vinyl']) {
      cache[n] = File('test_preview/fixtures/$n.png').readAsBytesSync();
    }
    artworkImage = (url) => MemoryImage(
      cache[url.replaceFirst('fixture:', '')] ?? cache['harbour']!,
    );
  });

  final prefs = Prefs(File('${Directory.systemTemp.path}/yfdm-prefs.json'));

  for (final b in Brightness.values) {
    final tag = b.name;
    testWidgets('home empty $tag', (t) async {
      final d = Downloads(
        storeFile: File('${Directory.systemTemp.path}/x.json'),
        downloadDir: '/tmp',
      );
      await _shot(
        t,
        'home_empty_$tag',
        Home(downloads: d, prefs: prefs, resolver: _FakeResolver(_media)),
        b: b,
      );
    });
    testWidgets('home list $tag', (t) async {
      await _shot(
        t,
        'home_list_$tag',
        Home(
          downloads: _downloads(),
          prefs: prefs,
          resolver: _FakeResolver(_media),
        ),
        b: b,
      );
    });
    testWidgets('sheet media $tag', (t) async {
      await _shot(
        t,
        'sheet_media_$tag',
        Builder(
          builder: (context) {
            return Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Material(
                  color: context.p.surface,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(30),
                    ),
                  ),
                  child: LinkSheet(
                    url: 'https://youtu.be/x',
                    downloads: _downloads(),
                    resolver: _FakeResolver(_media),
                    prefs: prefs,
                  ),
                ),
              ),
            );
          },
        ),
        b: b,
      );
    });
  }

  testWidgets('sheet problem', (t) async {
    await _shot(
      t,
      'sheet_page',
      Builder(
        builder: (context) {
          return Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                color: context.p.surface,
                child: LinkSheet(
                  url: 'https://www.instagram.com/p/x',
                  downloads: _downloads(),
                  resolver: _FakeResolver(
                    LinkResult(
                      url: 'https://www.instagram.com/p/x',
                      kind: LinkKind.page,
                      title: 'Tidewater on Instagram',
                      site: 'Instagram',
                      issue: Issue.signIn,
                      images: [
                        for (final n in [
                          'harbour',
                          'synth',
                          'forest',
                          'vinyl',
                          'harbour',
                          'forest',
                        ])
                          Choice(
                            key:
                                'img:$n${n.length}${DateTime.now().microsecond}',
                            kind: ChoiceKind.image,
                            label: n,
                            detail: 'JPG',
                            url: 'fixture:$n',
                            plan: _plan,
                          ),
                      ],
                      page: const Choice(
                        key: 'page',
                        kind: ChoiceKind.page,
                        label: 'Save page',
                        detail: 'HTML',
                        plan: _plan,
                      ),
                    ),
                  ),
                  prefs: prefs,
                ),
              ),
            ),
          );
        },
      ),
    );
  });

  testWidgets('desktop wide', (t) async {
    await _shot(
      t,
      'desktop_list_dark',
      Home(
        downloads: _downloads(),
        prefs: prefs,
        resolver: _FakeResolver(_media),
      ),
      b: Brightness.dark,
      size: const Size(1280, 800),
    );
  });
}
