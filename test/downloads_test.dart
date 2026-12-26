import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yfdm/core/backup.dart';
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/follows.dart';
import 'package:yfdm/core/history.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/naming.dart';
import 'package:yfdm/core/options.dart';
import 'package:yfdm/core/recipe.dart';
import 'package:yfdm/core/resolver.dart';
import 'package:yfdm/core/settings.dart';
import 'package:yfdm/core/sponsors.dart';
import 'package:yfdm/core/updates.dart';

import 'fakes.dart';

void main() {
  late Directory dir;
  late Rig rig;
  FakeEngine e() => rig.engine;
  Downloads d() => rig.downloads;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('yfdm-queue');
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

  List<String> running() => [
    for (final i in d().items)
      if (i.state == ItemState.running) i.title,
  ]..sort();

  test('runs as many as asked, in the order they came', () async {
    rig.settings.atOnce = 2;
    for (final t in ['a', 'b', 'c', 'd']) {
      add(t);
    }
    await settle();
    expect(running(), ['a', 'b']);
    d().moveInQueue(d().queue.last.id, 0);
    e().complete(d().items.firstWhere((i) => i.title == 'a').id);
    await settle();
    expect(running(), ['b', 'd'], reason: 'd was moved ahead of c');
    d().resume(d().items.firstWhere((i) => i.title == 'c').id, now: true);
    await settle();
    expect(running(), ['b', 'c', 'd'], reason: 'start now goes past the limit');
  });

  test('joins, names and files what arrives, and clears up', () async {
    rig.settings.fileName = '{artist} - {title} [{quality}]';
    final i = add('Harbour: dawn');
    await settle();
    expect(e().jobs[i.id]!.parts.length, 2);
    e().complete(i.id);
    await settle();
    expect(i.state, ItemState.done);
    expect(
      p.relative(i.path!, from: rig.out),
      'Field Notes - Harbour- dawn [1080p].mp4',
    );
    expect(i.done, 100);
    expect(e().cancelled, contains(i.id), reason: 'the parts are gone');
    expect(Directory(rig.out).listSync(recursive: true).length, 1);
    expect(
      d().isKnown(
        'https://www.x.example/Harbour: dawn/?utm_source=q',
        ChoiceKind.video,
      ),
      isTrue,
    );
    expect(
      d().isKnown('https://x.example/Harbour: dawn', ChoiceKind.audio),
      isFalse,
    );
  });

  test(
    'pausing everything, Wi-Fi only and the schedule hold and let go',
    () async {
      final i = add('a');
      await settle();
      d().pauseAll();
      await settle();
      expect((i.state, d().hold), (ItemState.queued, Hold.paused));
      d().resumeAll();
      await settle();
      expect(i.state, ItemState.running);
      d().setNetwork(online: true, metered: true);
      expect(i.state, ItemState.running);
      rig.settings.wifiOnly = true;
      await settle();
      expect((i.state, d().hold), (ItemState.queued, Hold.wifi));
      d().resume(i.id, now: true);
      await settle();
      expect(
        i.state,
        ItemState.running,
        reason: 'download now ignores the rule',
      );
      expect(e().started.length, 3);

      final s = rig.settings
        ..scheduled = true
        ..scheduleFrom = 23 * 60
        ..scheduleTo = 6 * 60;
      expect(s.inSchedule(DateTime(2026, 1, 1, 23, 30)), isTrue);
      expect(s.inSchedule(DateTime(2026, 1, 1, 5, 59)), isTrue);
      expect(s.inSchedule(DateTime(2026, 1, 1, 6)), isFalse);
    },
  );

  test('a lost connection waits and tries again by itself', () async {
    final i = add('a');
    await settle();
    e().fail(i.id, 'network');
    await settle();
    expect((i.state, i.isRetrying), (ItemState.queued, true));
    d().setNetwork(online: false, metered: false);
    d().setNetwork(online: true, metered: false);
    await settle();
    expect(i.state, ItemState.running, reason: 'the network is back');
    e().fail(i.id, 'protected');
    await settle();
    expect((i.state, i.errorKind), (ItemState.failed, 'protected'));
  });

  test('expired links are looked up again', () async {
    rig.resolver.results['https://x.example/a'] = media(
      'https://x.example/a',
      'a',
    );
    final i = add('a');
    await settle();
    e().fail(i.id, 'expired');
    await settle();
    expect(rig.resolver.asked, ['https://x.example/a']);
    expect(i.state, ItemState.running);
  });

  test('refused again and again, a video comes as a stream', () async {
    Map<String, Object?> f(String id, String proto) => {
      'format_id': id,
      'url': 'https://cdn.example/$id',
      'ext': 'mp4',
      'protocol': proto,
      'vcodec': 'avc1',
      'acodec': 'mp4a',
      'height': 1080,
    };
    const url = 'https://x.example/v';
    rig.resolver.results[url] = buildMediaResult({
      'webpage_url': url,
      'title': 'v',
      'formats': [f('file', 'https'), f('stream', 'm3u8_native')],
    });
    d().addLinks([const PlaylistEntry(title: 'v', url: url)]);
    await settle();
    final i = d().items.single;
    String part() => e().jobs[i.id]!.parts.first.url.split('/').last;
    expect(part(), 'file');
    e().fail(i.id, 'expired');
    await settle();
    expect(part(), 'file', reason: 'the address may just have been old');
    e().fail(i.id, 'expired');
    await settle();
    expect(part(), 'stream');
  });

  test('pause, resume and remove while running', () async {
    final i = add('a');
    await settle();
    d().pause(i.id);
    d().resume(i.id);
    await settle();
    expect(i.state, ItemState.running);
    expect(
      e().started.length,
      2,
      reason: 'started again only after it stopped',
    );
    d().remove([i.id]);
    await settle();
    expect(d().items, isEmpty);
    expect(e().active, isEmpty);
  });

  test('says so before the disk is full', () async {
    e().free = 1000;
    final i = add('a');
    await settle();
    expect((i.state, i.errorKind), (ItemState.failed, 'disk'));
    e().free = null;
    d().resume(i.id);
    await settle();
    expect(i.state, ItemState.running);
  });

  test('a playlist: folder, numbers, known ones left out', () async {
    rig.settings.atOnce = 1;
    LinkResult r(int n) => media('https://x.example/$n', 'Song $n');
    for (var n = 1; n < 13; n++) {
      rig.resolver.results['https://x.example/$n'] = r(n);
    }
    rig.history.add(
      HistoryEntry(
        url: 'https://x.example/2',
        title: '',
        kind: ChoiceKind.video,
        at: DateTime.now(),
      ),
    );
    final n = d().addLinks(
      [
        for (var n = 1; n < 13; n++)
          PlaylistEntry(title: 'Song $n', url: 'https://x.example/$n'),
      ],
      playlist: 'Mix/Tape',
      numbers: [for (var n = 1; n < 13; n++) n],
      count: 12,
      key: 'v:480',
      skipKnown: true,
    );
    expect(n, 11);
    await settle();
    final first = d().items.last;
    expect(first.state, ItemState.running);
    expect(e().jobs[first.id]!.parts.first.url, 'https://x.example/1/v');
    e().complete(first.id);
    await settle();
    expect(
      p.relative(first.path!, from: rig.out),
      p.join('Mix-Tape', '01 Song 1.mp4'),
    );
    // "Song 3" runs next.
    expect(running(), ['Song 3']);
  });

  test('a pasted link that is a file, a list or nothing', () async {
    rig.resolver.results.addAll({
      'https://x.example/f.zip': LinkResult(
        url: 'https://x.example/f.zip',
        kind: LinkKind.file,
        title: 'f.zip',
        files: const [
          Choice(
            key: 'file',
            kind: ChoiceKind.file,
            label: 'f.zip',
            detail: 'ZIP',
            name: 'f',
            plan: EnginePlan(
              parts: [PartData(kind: PartKindData.http, url: 'u')],
              ext: 'zip',
            ),
          ),
        ],
      ),
      'https://x.example/list': const LinkResult(
        url: '',
        kind: LinkKind.playlist,
        title: 'L',
        entries: [PlaylistEntry(title: 'one', url: 'https://x.example/one')],
      ),
      'https://x.example/one': media('https://x.example/one', 'one'),
    });
    final urls = extractUrls(
      'see https://x.example/f.zip, https://x.example/list\nx.example/nope https://x.example/list',
    );
    expect(urls, [
      'https://x.example/f.zip',
      'https://x.example/list',
      'https://x.example/nope',
    ]);
    d().addLinks([for (final u in urls) PlaylistEntry(title: '', url: u)]);
    await settle();
    DownloadItem of(String url) =>
        d().items.firstWhere((i) => i.sourceUrl == url);
    final f = of('https://x.example/f.zip');
    expect(
      (f.kind, f.state, e().jobs[f.id]!.keep),
      (ChoiceKind.file, ItemState.running, false),
    );
    expect(of('https://x.example/one').about.playlist, 'L');
    final gone = of('https://x.example/nope');
    expect(
      (gone.state, gone.errorKind, gone.errorText),
      (ItemState.failed, 'gone', 'HTTP 404'),
    );
    expect(d().items.any((i) => i.sourceUrl.endsWith('/list')), isFalse);
  });

  test('one file per chapter lands in a folder; it can be renamed, moved and deleted', () async {
    final r = media('https://x.example/a', 'Concert');
    final i = d().add(
      LinkResult(
        url: r.url,
        kind: r.kind,
        title: r.title,
        video: r.video,
        audio: r.audio,
        chapters: const [Chapter('One', 0, 50), Chapter('Two', 50, 100)],
      ),
      r.audio.first,
      recipe: const Recipe(split: true, sound: SoundFormat.mp3),
    );
    await settle();
    e().complete(i.id);
    await settle();
    expect(i.files.map((f) => p.relative(f, from: rig.out)), [
      p.join('Concert', '01 One.mp3'),
      p.join('Concert', '02 Two.mp3'),
    ]);
    expect(d().rename(i.id, 'Live'), isTrue);
    expect(File(p.join(rig.out, 'Live', '01 One.mp3')).existsSync(), isTrue);
    final other = Directory(p.join(dir.path, 'other'))..createSync();
    expect(await d().move([i.id], other.path), 0);
    expect(
      i.files.every(
        (f) => f.startsWith(p.join(other.path, 'Live')) && File(f).existsSync(),
      ),
      isTrue,
    );
    d().remove([i.id], files: true);
    expect(other.listSync(), isEmpty);
    expect(rig.history.entries.length, 1, reason: 'history stays');
  });

  test('files can be converted without a link', () async {
    final src = File(p.join(dir.path, 'talk.webm'))..writeAsStringSync('v');
    d().pauseAll();
    d().convert(
      [src.path],
      ChoiceKind.audio,
      const Recipe(sound: SoundFormat.mp3),
    );
    await settle();
    final i = d().items.single;
    expect((i.state, p.basename(i.path ?? '')), (ItemState.done, 'talk.mp3'));
    expect(src.existsSync(), isTrue);
    expect(rig.history.entries, isEmpty);
  });

  test('the list survives a restart and carries on', () async {
    add('a');
    final b = add('b');
    d().pause(b.id);
    await settle();
    d().setItemLimit(b.id, 5000);
    await d().flush();
    d().dispose();
    e().active.clear();
    rig.downloads = rig.make();
    await d().load();
    await settle();
    expect(d().items.map((i) => (i.title, i.state)), [
      ('b', ItemState.paused),
      ('a', ItemState.running),
    ]);
    expect(d().items.first.speedLimit, 5000);
  });

  test('reads the list the first version wrote', () async {
    File(p.join(dir.path, 'downloads.json')).writeAsStringSync(
      jsonEncode([
        {
          'id': '1',
          'title': 'Old',
          'source': 'https://x.example/o',
          'kind': 'video',
          'label': '1080p',
          'detail': 'MP4',
          'dir': rig.out,
          'choice': 'v:1080',
          'plan': null,
          'site': 'Vimeo',
          'state': 'done',
          'done': 5,
          'total': 5,
          'path': '/x/Old.mp4',
          'created': '2026-12-19T17:00:00.000',
        },
        {'broken': true},
        {
          'id': '2',
          'title': 'Half',
          'source': 'https://x.example/h',
          'kind': 'audio',
          'dir': rig.out,
          'plan': {
            'type': 'engine',
            'parts': [
              {'kind': 'http', 'url': 'u', 'ext': 'm4a'},
            ],
            'mux': false,
            'ext': 'm4a',
          },
          'state': 'merging',
        },
      ]),
    );
    d().dispose();
    rig.downloads = rig.make();
    await d().load();
    await settle();
    expect(d().items.map((i) => (i.title, i.state, i.site)), [
      ('Old', ItemState.done, 'Vimeo'),
      ('Half', ItemState.running, null),
    ]);
    expect(d().items.first.files, ['/x/Old.mp4']);
  });

  test('following brings in only what is new', () async {
    PlaylistEntry v(int n) =>
        PlaylistEntry(title: 'v$n', url: 'https://www.youtube.com/watch?v=$n');
    LinkResult list(List<int> n) => LinkResult(
      url: 'https://www.youtube.com/@fieldnotes',
      kind: LinkKind.playlist,
      title: 'Field Notes',
      entries: n.map(v).toList(),
    );
    final follows = Follows(File(p.join(dir.path, 'follows.json')), d());
    final f = follows.add(list([2, 1]));
    expect(f.url, 'https://www.youtube.com/@fieldnotes/videos');
    expect(
      follows.isFollowed('https://m.youtube.com/@fieldnotes/videos'),
      isTrue,
    );
    rig.resolver.results[f.url] = list([4, 3, 2, 1]);
    expect(await follows.check(f), 2);
    expect(await follows.check(f), 0);
    expect(d().items.map((i) => i.sourceUrl).toSet(), {v(3).url, v(4).url});
    expect(p.basename(d().items.first.dir), 'Field Notes');
    final back = Follow.fromJson(
      (jsonDecode(jsonEncode(f.toJson())) as Map).cast(),
    );
    expect((back.title, back.seen.length, back.got), ('Field Notes', 4, 2));

    // A backup brings the same things to another device, but not its folders.
    rig.settings
      ..dir = '/home/me'
      ..atOnce = 5;
    final text = makeBackup(rig.settings, follows, rig.history, '1');
    final s2 = Settings(File(p.join(dir.path, 'p2.json')));
    final f2 = Follows(File(p.join(dir.path, 'f2.json')), d());
    expect(restoreBackup(text, s2, f2, rig.history), isTrue);
    expect((s2.dir, s2.atOnce, f2.list.single.title), (null, 5, 'Field Notes'));
    expect(restoreBackup('{"app":"other"}', s2, f2, rig.history), isFalse);
    await Future.wait([s2.flush(), f2.flush(), follows.flush()]);
  });

  test('small helpers', () async {
    expect(fillName('{artist} - {title}', const NameParts(title: 'T')), 'T');
    expect(
      fillName(
        '{number} {title} [{date}]',
        const NameParts(title: 'A/B', number: 3, count: 120),
      ),
      '003 A-B',
    );
    expect(
      fillName('{date} {title}', const NameParts(title: 'T', date: '20261222')),
      '2026-12-22 T',
    );
    expect(
      sameLink('https://youtu.be/abc?si=x'),
      sameLink('https://m.youtube.com/watch?v=abc&list=1&index=2'),
    );
    expect(
      sameLink('https://x.example/a?id=1'),
      isNot(sameLink('https://x.example/a?id=2')),
    );
    expect(isNewer('1.10.0', '1.9.3'), isTrue);
    expect(isNewer('2026.12.12', '2026.12.12'), isFalse);
    expect(
      pickSubtitles(
        const [
          Subtitle(lang: 'en', name: '', ext: 'vtt', url: 'auto', auto: true),
          Subtitle(lang: 'de-DE', name: '', ext: 'vtt', url: 'de'),
        ],
        ['en', 'de', '~en'],
      ).map((s) => s.url),
      ['de', 'auto'],
    );
    e().answers['skipSegments'] = '[{"videoID":"other","segments":[{"segment":[1,2]}]},{"videoID":"abc","segments":[{"segment":[10,20.5]}]}]';
    expect(await sponsorSpans(e(), 'abc', {'sponsor'}), const [Span(10, 20.5)]);
    e().answers['releases/latest'] = '{"tag_name":"v1.2.0","html_url":"u"}';
    expect((await findAppUpdate(e(), '1.1.0'))?.version, '1.2.0');
    e().answers.clear();
    expect(await findAppUpdate(e(), '1.1.0'), isNull);
  });
}
