// Renders the screens to PNGs for design review:
//   flutter test test_preview --update-goldens
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfdm/app/app.dart';
import 'package:yfdm/app/core.dart';
import 'package:yfdm/core/cookies.dart';
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/follows.dart';
import 'package:yfdm/core/history.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/options.dart';
import 'package:yfdm/core/resolver.dart';
import 'package:yfdm/core/settings.dart';
import 'package:yfdm/ui/artwork.dart';
import 'package:yfdm/ui/batch.dart';
import 'package:yfdm/ui/convert.dart';
import 'package:yfdm/ui/following.dart';
import 'package:yfdm/ui/item_sheet.dart';
import 'package:yfdm/ui/library.dart';
import 'package:yfdm/ui/link_sheet.dart';
import 'package:yfdm/ui/settings_page.dart';

import '../test/fakes.dart';

Future<void> _loadFonts() async {
  const files = {
    'Bricolage': 'BricolageGrotesque.ttf',
    'PhosphorRegular': 'Phosphor-Regular.ttf',
    'PhosphorBold': 'Phosphor-Bold.ttf',
    'PhosphorFill': 'Phosphor-Fill.ttf',
  };
  for (final e in files.entries) {
    final f = Directory('packages/yf_kit/fonts')
        .listSync()
        .whereType<File>()
        .firstWhere((f) => f.path.endsWith('/${e.value}'));
    final loader = FontLoader('packages/yf_kit/${e.key}')
      ..addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
    await loader.load();
  }
}

class _Fixed extends Resolver {
  _Fixed(this.result) : super(useExtractor: false, engine: FakeEngine('/tmp'));
  final LinkResult result;
  @override
  Future<LinkResult> resolve(
    String url, {
    int depth = 0,
    int? limit,
    bool fresh = false,
  }) async => result;
}

final _media = LinkResult(
  url: 'https://www.youtube.com/watch?v=x',
  kind: LinkKind.media,
  title: 'Harbour at dawn: a slow film about boats, tides and first light',
  site: 'YouTube',
  uploader: 'Tidewater Films',
  thumbnail: 'fixture:harbour',
  duration: 1284,
  chapters: const [
    Chapter('First light', 0, 300),
    Chapter('The boats leave', 300, 900),
    Chapter('Noon', 900, 1284),
  ],
  subtitles: const [
    Subtitle(lang: 'en', name: 'English', ext: 'vtt', url: 'x', auto: false),
    Subtitle(lang: 'de', name: 'German', ext: 'vtt', url: 'x', auto: false),
  ],
  video: [
    for (final (h, s) in const [
      (2160, 1210),
      (1440, 640),
      (1080, 212),
      (720, 98),
      (480, 51),
      (360, 30),
    ])
      _v(h, s),
  ],
  audio: const [
    Choice(
      key: 'a:best',
      kind: ChoiceKind.audio,
      label: 'Best audio',
      detail: 'AAC, 129 kbps',
      size: 20700000,
      plan: _plan,
    ),
  ],
  videoOnly: [_v(2160, 1180), _v(1080, 190)],
);

const _plan = EnginePlan(parts: [], ext: 'mp4');
Choice _v(int h, int mb) => Choice(
  key: 'v:$h',
  kind: ChoiceKind.video,
  label: qualityLabel(h),
  detail: h > 1080 ? 'AV1, 60 fps' : 'H.264, 30 fps',
  size: mb * 1000000,
  height: h,
  plan: _plan,
);

final _list = LinkResult(
  url: 'https://www.youtube.com/playlist?list=x',
  kind: LinkKind.playlist,
  title: 'Winter mix 2026',
  site: 'YouTube',
  uploader: 'Nordic Radio',
  entries: [
    for (final (i, t) in [
      'Night drive',
      'Harbour lights',
      'Slow river',
      'Old growth',
      'North wind',
      'Paper boats',
      'Last train home',
      'Low sun',
      'Frost',
    ].indexed)
      PlaylistEntry(
        title: t,
        url: 'https://youtu.be/$i',
        thumbnail: 'fixture:${['synth', 'harbour', 'vinyl', 'forest'][i % 4]}',
        duration: 180.0 + i * 17,
      ),
  ],
);

final _page = LinkResult(
  url: 'https://www.instagram.com/p/x',
  kind: LinkKind.page,
  title: 'Tidewater on Instagram',
  site: 'Instagram',
  issue: Issue.signIn,
  detail: 'login required',
  images: [
    for (final (i, n) in [
      'harbour',
      'synth',
      'forest',
      'vinyl',
      'harbour',
      'forest',
    ].indexed)
      Choice(
        key: 'img:$i',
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
    detail: 'With its pictures, in one file',
    plan: _plan,
  ),
);

const _gone = LinkResult(
  url: 'https://vimeo.com/1',
  kind: LinkKind.problem,
  issue: Issue.unreachable,
  detail: 'HTTP 503',
);

late Directory _tmp;
var _n = 0;

YfdmCore _core({
  bool full = false,
  LinkResult? result,
  ThemeMode theme = ThemeMode.light,
}) {
  final dir = Directory('${_tmp.path}/${_n++}')..createSync(recursive: true);
  final settings = Settings(File('${dir.path}/prefs.json'))..theme = theme;
  final history = History(File('${dir.path}/history.json'));
  final engine = FakeEngine(dir.path)..free = 184000000000;
  final downloads = Downloads(
    settings: settings,
    history: history,
    engine: engine,
    storeFile: File('${dir.path}/downloads.json'),
    usualDir: '/home/you/Downloads/yfdm',
    workDir: dir.path,
    tool: CopyTool(),
    resolver: _Fixed(result ?? _media),
  );
  final follows = Follows(File('${dir.path}/follows.json'), downloads);
  if (full) {
    var order = 0;
    DownloadItem it(
      String title,
      String? thumb,
      ItemState s,
      ChoiceKind k,
      String label,
      int done,
      int total, {
      double speed = 0,
      String? err,
      String ext = 'mp4',
      String site = 'YouTube',
    }) {
      final i = DownloadItem(
        id: '${order++}',
        title: title,
        sourceUrl: 'https://example.com/$order',
        kind: k,
        label: label,
        dir: '/home/you/Downloads/yfdm',
        thumbnail: thumb == null ? null : 'fixture:$thumb',
        state: s,
        done: done * 100000,
        total: total * 100000,
        order: order.toDouble(),
        errorKind: err,
        about: About(site: site),
        path: s == ItemState.done ? '/home/you/$title.$ext' : null,
        files: s == ItemState.done ? ['/home/you/$title.$ext'] : const [],
      )..speed = speed;
      if (speed > 0) {
        i.speeds.addAll([
          for (var n = 0; n < 90; n++)
            speed * (0.8 + 0.25 * math.sin(n / 9) * math.cos(n / 4)),
        ]);
      }
      return i;
    }

    downloads.items.addAll([
      it(
        'Harbour at dawn: a slow film about boats',
        'harbour',
        ItemState.running,
        ChoiceKind.video,
        '1080p',
        1284,
        2120,
        speed: 8400000,
      ),
      it(
        'Night drive (synthwave mix)',
        'synth',
        ItemState.running,
        ChoiceKind.audio,
        'Best audio',
        61,
        207,
        speed: 2100000,
      ),
      it(
        'Slow river',
        'vinyl',
        ItemState.queued,
        ChoiceKind.audio,
        'Best audio',
        0,
        0,
      ),
      it(
        'Paper boats',
        'harbour',
        ItemState.queued,
        ChoiceKind.video,
        '1080p',
        0,
        0,
      ),
      it(
        'Members-only stream',
        null,
        ItemState.failed,
        ChoiceKind.video,
        '720p',
        0,
        0,
        err: 'signIn',
      ),
      it(
        'Old growth: walking the Hoh rainforest',
        'forest',
        ItemState.done,
        ChoiceKind.video,
        '4K',
        12100,
        12100,
      ),
      it(
        'Field notes, episode 41',
        'vinyl',
        ItemState.done,
        ChoiceKind.audio,
        'Best audio',
        580,
        580,
        ext: 'mp3',
      ),
      it(
        'Coastal survey 2026',
        null,
        ItemState.done,
        ChoiceKind.file,
        'Coastal survey 2026.pdf',
        44,
        44,
        ext: 'pdf',
        site: 'coast.example',
      ),
      it(
        'Tide tables',
        null,
        ItemState.done,
        ChoiceKind.file,
        'tides.zip',
        310,
        310,
        ext: 'zip',
        site: 'coast.example',
      ),
    ]);
    final now = DateTime.now();
    history.entries.addAll([
      for (final (i, e)
          in downloads.items.where((i) => i.state == ItemState.done).indexed)
        HistoryEntry(
          url: e.sourceUrl,
          title: e.title,
          kind: e.kind,
          at: now.subtract(Duration(hours: i * 9)),
          site: e.site,
          thumbnail: e.thumbnail,
          size: e.done,
        ),
    ]);
    follows
      ..add(_list)
      ..list.first.got = 12;
  }
  return YfdmCore(
    settings: settings,
    history: history,
    downloads: downloads,
    follows: follows,
    signIns: SignIns(File('${dir.path}/cookies.txt')),
    version: '1.0.0',
    supportDir: dir.path,
  );
}

const _phone = Size(390, 844);
const _wide = Size(1280, 800);

Future<void> _shot(
  WidgetTester t,
  String name,
  YfdmCore core, {
  Size size = _phone,
  Future<void> Function(BuildContext context)? then,
}) async {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  Future<void> settle() async {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  await t.pumpWidget(YfdmApp(core: core));
  await settle();
  if (then != null) {
    await then(navigatorKey.currentState!.overlay!.context);
    await settle();
  }
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

Future<void> _push(BuildContext context, Widget page) async {
  navigatorKey.currentState!.push(
    MaterialPageRoute<void>(builder: (_) => page),
  );
}

void main() {
  setUpAll(() async {
    _tmp = Directory.systemTemp.createTempSync('yfdm-preview');
    await _loadFonts();
    final cache = {
      for (final n in ['harbour', 'synth', 'forest', 'vinyl'])
        n: File('test_preview/fixtures/$n.png').readAsBytesSync(),
    };
    artworkImage = (url) => MemoryImage(
      cache[url.replaceFirst('fixture:', '')] ?? cache['harbour']!,
    );
  });
  tearDownAll(() => _tmp.deleteSync(recursive: true));

  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    final tag = theme.name;
    testWidgets(
      'home empty $tag',
      (t) => _shot(t, 'home_empty_$tag', _core(theme: theme)),
    );
    testWidgets(
      'home list $tag',
      (t) => _shot(t, 'home_list_$tag', _core(full: true, theme: theme)),
    );
    testWidgets(
      'link $tag',
      (t) => _shot(t, 'link_$tag', _core(theme: theme), then: (c) => _open(c)),
    );
    testWidgets(
      'settings $tag',
      (t) => _shot(
        t,
        'settings_$tag',
        _core(full: true, theme: theme),
        then: (c) => _push(c, const SettingsPage()),
      ),
    );
    testWidgets(
      'desktop $tag',
      (t) => _shot(
        t,
        'desktop_$tag',
        _core(full: true, theme: theme),
        size: _wide,
      ),
    );
  }
  testWidgets(
    'link more',
    (t) => _shot(
      t,
      'link_more',
      _core(),
      size: const Size(390, 1900),
      then: (c) async {
        await _open(c);
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 120));
        }
        await t.tap(find.text('More choices'));
      },
    ),
  );
  testWidgets(
    'playlist',
    (t) => _shot(t, 'playlist', _core(result: _list), then: _open),
  );
  testWidgets(
    'search',
    (t) => _shot(
      t,
      'search',
      _core(result: _list),
      then: (c) async {
        // It only ends when the sheet closes.
        unawaited(openLink(c, searchFor('night drive')));
      },
    ),
  );
  testWidgets(
    'convert gif',
    (t) => _shot(
      t,
      'convert_gif',
      _core(),
      size: const Size(390, 1100),
      then: (c) async {
        await _push(c, const ConvertPage(files: ['/v/Harbour at dawn.mp4']));
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 120));
        }
        await t.tap(find.text('Video'));
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('GIF'));
      },
    ),
  );
  testWidgets(
    'page',
    (t) => _shot(t, 'page', _core(result: _page), then: _open),
  );
  testWidgets(
    'problem',
    (t) => _shot(t, 'problem', _core(result: _gone), then: _open),
  );
  testWidgets(
    'desktop link',
    (t) =>
        _shot(t, 'desktop_link', _core(full: true), size: _wide, then: _open),
  );
  testWidgets(
    'desktop empty',
    (t) => _shot(t, 'desktop_empty', _core(), size: _wide),
  );
  testWidgets(
    'desktop library',
    (t) => _shot(
      t,
      'desktop_library',
      _core(full: true),
      size: _wide,
      then: (_) => t.tap(find.text('Library')),
    ),
  );
  testWidgets(
    'desktop settings',
    (t) => _shot(
      t,
      'desktop_settings',
      _core(full: true),
      size: _wide,
      then: (_) => t.tap(find.text('Settings')),
    ),
  );
  testWidgets(
    'library',
    (t) => _shot(
      t,
      'library',
      _core(full: true),
      then: (c) => _push(c, const LibraryPage()),
    ),
  );
  testWidgets(
    'library select',
    (t) => _shot(
      t,
      'library_select',
      _core(full: true),
      then: (c) async {
        await _push(c, const LibraryPage());
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 120));
        }
        await t.longPress(find.text('Tide tables').last);
      },
    ),
  );
  testWidgets(
    'history',
    (t) => _shot(
      t,
      'history',
      _core(full: true),
      then: (c) => _push(c, const HistoryPage()),
    ),
  );
  testWidgets(
    'following',
    (t) => _shot(
      t,
      'following',
      _core(full: true),
      then: (c) => _push(c, const FollowingPage()),
    ),
  );
  testWidgets(
    'following empty',
    (t) => _shot(
      t,
      'following_empty',
      _core(),
      then: (c) => _push(c, const FollowingPage()),
    ),
  );
  testWidgets(
    'many links',
    (t) => _shot(
      t,
      'many_links',
      _core(),
      then: (c) => _push(
        c,
        const BatchPage(text: 'https://youtu.be/a\nhttps://vimeo.com/1'),
      ),
    ),
  );
  testWidgets(
    'convert',
    (t) => _shot(
      t,
      'convert',
      _core(),
      then: (c) => _push(
        c,
        const ConvertPage(
          files: [
            '/home/you/Videos/Harbour at dawn.mp4',
            '/home/you/Music/Night drive.flac',
          ],
        ),
      ),
    ),
  );
  testWidgets(
    'convert empty',
    (t) => _shot(
      t,
      'convert_empty',
      _core(),
      then: (c) => _push(c, const ConvertPage()),
    ),
  );
  testWidgets(
    'defaults',
    (t) => _shot(
      t,
      'defaults',
      _core(),
      size: const Size(390, 1300),
      then: (c) => _push(c, const DefaultsPage()),
    ),
  );
  testWidgets(
    'folders',
    (t) => _shot(
      t,
      'folders',
      _core(),
      size: const Size(390, 1300),
      then: (c) => _push(c, const FoldersPage()),
    ),
  );
  testWidgets('network', (t) {
    final c = _core();
    c.settings.scheduled = true;
    return _shot(
      t,
      'network',
      c,
      size: const Size(390, 1500),
      then: (c) => _push(c, const NetworkPage()),
    );
  });
  testWidgets(
    'sign-ins',
    (t) => _shot(
      t,
      'sign_ins',
      _core(),
      then: (c) => _push(c, const SignInsPage()),
    ),
  );
  testWidgets('item failed', (t) {
    final core = _core(full: true);
    return _shot(
      t,
      'item_failed',
      core,
      then: (c) async {
        showItemSheet(c, core.downloads.items[4]);
      },
    );
  });
  testWidgets('item running', (t) {
    final core = _core(full: true);
    return _shot(
      t,
      'item_running',
      core,
      then: (c) async {
        showItemSheet(c, core.downloads.items[0]);
      },
    );
  });
}

Future<void> _open(BuildContext context) async {
  showYfSheet<void>(
    context,
    scrolls: false,
    builder: (_) => const LinkSheet(url: 'https://youtu.be/x'),
  );
}
