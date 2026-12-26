import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/engine.dart';
import 'package:yfdm/core/extractor.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/recipe.dart';
import 'package:yfdm/core/resolver.dart';
import 'package:yfdm/platform/power.dart';
import 'package:yfdm/ui/item_sheet.dart';
import 'package:yfdm/ui/link_sheet.dart';
import 'package:yfdm/ui/pictures.dart';

import 'fakes.dart';

/// Answers from a list and counts how often it had to look.
class _Counting extends Resolver {
  _Counting(this.answer) : super(engine: FakeEngine('/tmp'));
  LinkResult Function(String url, int? limit) answer;
  int looks = 0;
  @override
  Future<LinkResult> look(
    String url, {
    required int depth,
    int? limit,
    bool fresh = false,
  }) async {
    looks++;
    await settle(5);
    return answer(url, limit);
  }
}

/// The extractor fails with an error of this kind.
class _Failing extends Resolver {
  _Failing(this.code) : super(engine: FakeEngine('/tmp'));
  String code;
  @override
  Future<Map<String, Object?>> ask(String url, int? limit) =>
      Future.error(ExtractorError(code, 'x'));
}

/// The extractor says of every link that it leads to itself.
class _Round extends Resolver {
  _Round() : super(engine: FakeEngine('/tmp'));
  int asked = 0;
  @override
  Future<Map<String, Object?>> ask(String url, int? limit) async {
    asked++;
    return {'kind': 'redirect', 'target': url};
  }
}

void main() {
  late Directory dir;
  late Rig rig;
  Downloads d() => rig.downloads;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('yfdm-new');
    rig = Rig(dir);
    await d().load();
  });
  tearDown(() async {
    await d().flush();
    d().dispose();
    await Future.wait([rig.settings.flush(), rig.history.flush()]);
    dir.deleteSync(recursive: true);
  });

  DownloadItem add(String t) {
    final r = media('https://x.example/$t', t);
    return d().add(r, r.video.first);
  }

  test('words are a search, links are not', () {
    for (final s in ['night drive', 'node.js course', 'lofi', 'what is a/b x'])
      expect(isSearch(s), isTrue, reason: s);
    for (final s in [
      '',
      '  ',
      'youtu.be/x',
      'example.com',
      'https://a.b/c',
      'look: https://a.b/c nice',
      'example.com/a example.com/b',
    ])
      expect(isSearch(s), isFalse, reason: s);
    expect(searchedWords(searchFor(' night: drive ')), 'night: drive');
    expect(searchedWords('https://a.b/ytsearch5:x'), isNull);
    expect(hostLabel(searchFor('x')), 'YouTube');
  });

  test('numbered links are counted out', () {
    expect(extractUrls('https://a.b/i[08-11].jpg'), [
      'https://a.b/i08.jpg',
      'https://a.b/i09.jpg',
      'https://a.b/i10.jpg',
      'https://a.b/i11.jpg',
    ]);
    expect(extractUrls('a.b/[1-2]/[1-2]'), hasLength(4));
    expect(extractUrls('https://a.b/i[1-3]'), hasLength(3));
    expect(countOut('https://a.b/[5-1]'), ['https://a.b/[5-1]']);
    expect(countOut('https://a.b/[1-999999999]'), hasLength(1000));
    expect(countOut('https://a.b/[1-9999]/[1-9999]'), hasLength(1000));
  });

  test('a link is looked at once', () async {
    final r = _Counting((u, _) => media(u, 't'));
    await Future.wait([r.resolve('u'), r.resolve('u')]);
    await r.resolve('u');
    expect(r.looks, 1);
    await r.resolve('u', fresh: true);
    expect(r.looks, 2);
    r.forget();
    await r.resolve('u');
    expect(r.looks, 3);
  });

  test('a link that leads back to itself comes to an end', () async {
    final r = _Round();
    final out = await r
        .resolve(searchFor('x'))
        .timeout(const Duration(seconds: 5));
    expect(out.kind, LinkKind.problem);
    expect(r.asked, 4);
  });

  test('turned away by YouTube is no reason to sign in', () async {
    const url = 'https://www.youtube.com/shorts/abc';
    final r = await _Failing('busy').resolve(url);
    expect((r.kind, r.issue), (LinkKind.problem, Issue.busy));
    // The page's own pictures are not what anyone came for.
    expect(r.images, isEmpty);
    expect((await _Failing('login').resolve(url)).issue, Issue.signIn);
    expect(isYouTube('https://youtu.be/a'), isTrue);
    expect(isYouTube('https://m.youtube.com/watch?v=a'), isTrue);
    expect(isYouTube('https://notyoutube.com/a'), isFalse);

    rig.resolver.results[url] = r;
    d().addLinks([const PlaylistEntry(title: 'a', url: url)]);
    await settle();
    expect(d().items.single.isRetrying, isTrue, reason: 'it passes by itself');
  });

  test('problems and half a list are looked at again', () async {
    final r = _Counting((u, _) => LinkResult(url: u, kind: LinkKind.problem));
    await r.resolve('u');
    await r.resolve('u');
    expect(r.looks, 2);
    r
      ..looks = 0
      ..answer = (u, limit) => LinkResult(
        url: u,
        kind: LinkKind.playlist,
        more: (limit ?? 0) < 1000,
      );
    await r.resolve('list');
    await r.resolve('list');
    expect(r.looks, 1);
    expect((await r.resolve('list', limit: 10000)).more, isFalse);
    expect(r.looks, 2);
    await r.resolve('list');
    expect(r.looks, 2, reason: 'the whole list answers for the start of it');
  });

  test('the next links are looked at before their turn', () async {
    final urls = [for (var i = 0; i < 5; i++) 'https://x.example/$i'];
    for (final u in urls) {
      rig.resolver.results[u] = media(u, u);
    }
    rig.settings.atOnce = 1;
    d().addLinks([for (final u in urls) PlaylistEntry(title: u, url: u)]);
    await settle();
    expect(rig.resolver.asked.toSet(), urls.take(3).toSet());
    rig.engine.complete(d().items.firstWhere((i) => i.isWorking).id);
    await settle();
    final now = d().items.firstWhere((i) => i.isWorking);
    expect(now.state, ItemState.running);
    expect(rig.resolver.asked, hasLength(4), reason: 'nothing asked twice');
  });

  test('links that are up come before those that wait', () async {
    final gates = <String, Completer<void>>{};
    final urls = [for (var i = 0; i < 6; i++) 'https://x.example/$i'];
    for (final u in urls) {
      rig.resolver.results[u] = media(u, u);
      gates[u] = rig.resolver.gates[u] = Completer<void>();
    }
    rig.settings.atOnce = 2;
    d().addLinks([for (final u in urls) PlaylistEntry(title: u, url: u)]);
    await settle();
    expect(rig.resolver.asked, urls.take(2), reason: 'only what is up');
    gates[urls[0]]!.complete();
    await settle();
    expect(rig.resolver.asked, hasLength(2), reason: 'one is still looked at');
    gates[urls[1]]!.complete();
    await settle();
    expect(rig.resolver.asked, urls.take(3), reason: 'then one at a time');
    gates[urls[2]]!.complete();
    await settle();
    expect(rig.resolver.asked, urls.take(4));
    gates[urls[3]]!.complete();
    await settle();
    expect(rig.resolver.asked, hasLength(4), reason: 'two are enough');
  });

  test('progress is told apart from the list', () async {
    final i = add('a');
    await settle();
    var list = 0, all = 0, one = 0;
    d().addListener(() => list++);
    d().progress.addListener(() => all++);
    i.progress.addListener(() => one++);
    for (var n = 1; n <= 5; n++) {
      rig.engine.emit(i.id, JobState.running, done: n * 10, total: 100);
    }
    expect((list, all, one), (0, 5, 5));
    expect((i.done, i.speeds.length), (50, 1));
    expect(d().totalProgress, (50, 100));
    rig.engine.complete(i.id);
    await settle();
    expect(list, greaterThan(0));
    expect(i.state, ItemState.done);
  });

  test('taking off can be undone', () async {
    final a = add('a'), b = add('b'), c = add('c');
    await settle();
    rig.engine.complete(b.id);
    await settle();
    final gone = d().remove([b.id, c.id]);
    await settle();
    expect(d().items, [a]);
    d().putBack(gone);
    d().putBack(gone);
    await settle();
    expect(d().items, [c, b, a]);
    expect(b.state, ItemState.done);
    expect(c.state, ItemState.running);
    expect(rig.engine.started.where((x) => x == c.id), hasLength(2));
  });

  test('tidying takes off only what is gone', () async {
    final a = add('a'), b = add('b');
    await settle();
    rig.engine
      ..complete(a.id)
      ..complete(b.id);
    await settle();
    File(a.path!).deleteSync();
    final path = b.path!;
    b.path = '/no-such-drive/films/b.mp4';
    expect(await d().tidy(), [a], reason: 'the drive of b is away');
    b.path = path;
    expect(d().items, [b]);
  });

  test('changes to a finished download are written down', () async {
    final a = add('a');
    await settle();
    rig.engine.complete(a.id);
    await settle();
    await d().flush();
    expect(d().rename(a.id, 'other'), isTrue);
    d().setThumbnail(a, 'pic');
    await d().flush();
    d().dispose();
    rig.downloads = rig.make();
    await d().load();
    expect(d().items.single.title, 'other');
    expect(d().items.single.thumbnail, 'pic');
  });

  test('slower instead of waiting outside the hours', () async {
    final now = DateTime.now();
    final m = now.hour * 60 + now.minute;
    rig.settings
      ..scheduleFrom = (m + 120) % 1440
      ..scheduleTo = (m + 180) % 1440
      ..scheduled = true;
    expect(d().hold, Hold.schedule);
    rig.settings.scheduleLimit = 500000;
    expect(d().hold, isNull);
    expect(rig.engine.total, 500000);
    rig.settings.speedLimit = 200000;
    expect(rig.engine.total, 200000, reason: 'the lower one wins');
    rig.settings
      ..speedLimit = 1000000
      ..scheduled = false;
    expect(rig.engine.total, 1000000);
  });

  test('a site starts with what was last chosen there', () {
    final s = rig.settings;
    expect(s.choiceFor('A'), (audio: false, height: 1080));
    s.rememberChoice('A', audio: true);
    s.rememberChoice('B', audio: false, height: 2160);
    expect(s.choiceFor('A'), (audio: true, height: 1080));
    expect(s.choiceFor('B'), (audio: false, height: 2160));
    s.rememberSites = false;
    expect(s.choiceFor('A'), (audio: false, height: 1080));
    s
      ..rememberSites = true
      ..height = 720;
    expect(s.choiceFor('B'), (audio: false, height: 720));
  });

  test('checksums are found however they are written', () {
    final sums = {'SHA-256': 'ab' * 32, 'MD5': 'cd' * 16};
    expect(matchingSum(sums, 'AB' * 32), 'SHA-256');
    expect(matchingSum(sums, '${'cd' * 16}  file.iso'), 'MD5');
    expect(matchingSum(sums, List.filled(16, 'CD').join(':')), 'MD5');
    expect(matchingSum(sums, 'ab' * 31), isNull);
    expect(matchingSum(sums, 'ab' * 33), isNull);
    expect(matchingSum(sums, ''), isNull);
  });

  test('only the cover or the subtitles', () async {
    final r = media('https://x.example/v', 'V', thumb: 'https://i.x/c?s=1');
    final cover = coverAlone(r);
    expect(cover.files.single.plan.ext, 'jpg');
    final s = subtitleAlone(
      r,
      const Subtitle(
        lang: 'de',
        name: 'German',
        ext: 'vtt',
        url: 'https://x/s',
      ),
    );
    final i = d().add(s, s.files.single);
    await settle();
    expect(rig.engine.jobs[i.id]!.stem, 'V.de');
    expect(rig.engine.jobs[i.id]!.ext, 'vtt');
    expect(d().isKnown(r.url, ChoiceKind.video), isFalse);
  });

  test('recipes keep the even volume', () {
    const r = Recipe(even: true, box: VideoBox.gif);
    final back = Recipe.fromJson(r.toJson());
    expect((back.even, back.box), (true, VideoBox.gif));
    expect(Recipe.fromJson(const {}).even, isFalse);
  });

  test('pictures are fetched once and the oldest go first', () async {
    var fetched = 0;
    final pics = Pictures(p.join(dir.path, 'pics'), (url) async {
      fetched++;
      await settle(5);
      if (url == 'bad') throw StateError('404');
      return Uint8List(100);
    }, most: 250);
    await Future.wait([pics.bytes('a'), pics.bytes('a')]);
    await pics.bytes('a');
    expect(fetched, 1);
    await expectLater(pics.bytes('bad'), throwsStateError);
    await expectLater(pics.bytes('bad'), throwsStateError);
    expect(fetched, 3);
    await pics.bytes('b');
    await pics.bytes('c');
    pics
        .fileFor('b')
        .setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
    await pics.tidy();
    expect(pics.fileFor('a').existsSync(), isTrue);
    expect(pics.fileFor('b').existsSync(), isFalse);
    expect(pics.fileFor('c').existsSync(), isTrue);
  });

  test('pausing or cancelling never turns the computer off', () async {
    rig.settings.stayAwake = false;
    var asked = 0;
    Power(
      d(),
      ask: (_) async {
        asked++;
        return false;
      },
      quit: () async {},
    ).start();
    Power.afterwards.value = Afterwards.quit;
    final a = add('a');
    await settle();
    d().pause(a.id);
    await settle();
    expect(asked, 0);
    d().resume(a.id);
    await settle();
    d().remove([a.id]);
    await settle();
    expect(asked, 0);
    final b = add('b');
    await settle();
    rig.engine.complete(b.id);
    await settle();
    expect(asked, 1);
  });

  test('what comes after the last download, once', () async {
    rig.settings.stayAwake = false;
    final asked = <Afterwards>[];
    var quits = 0;
    var answer = Completer<bool>();
    Power(
      d(),
      ask: (a) {
        asked.add(a);
        return answer.future;
      },
      quit: () async => quits++,
    ).start();
    Power.afterwards.value = Afterwards.quit;
    await settle();
    expect(asked, isEmpty, reason: 'nothing has been downloaded yet');
    final a = add('a'), b = add('b');
    await settle();
    rig.engine.complete(a.id);
    await settle();
    expect(asked, isEmpty);
    rig.engine.complete(b.id);
    await settle();
    expect(asked, [Afterwards.quit]);
    // Something new during the countdown: wait for that too.
    final c = add('c');
    await settle();
    answer.complete(true);
    await settle();
    expect(quits, 0);
    answer = Completer()..complete(true);
    rig.engine.complete(c.id);
    await settle();
    expect(quits, 1);
    expect(Power.afterwards.value, Afterwards.nothing);
  });
}
