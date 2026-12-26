// Real files through a real ffmpeg. Needs ffmpeg and ffprobe on the PATH.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:path/path.dart' as p;
import 'package:yfdm/core/finish.dart';
import 'package:yfdm/core/media_tool.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/recipe.dart';

void main() {
  final tool = ProgramTool();
  final finisher = Finisher(tool);
  late Directory dir;
  var n = 0;

  String at(String name) => p.join(dir.path, name);
  String work() => (Directory(at('w${n++}'))..createSync(recursive: true)).path;
  Future<String> show(String path, String what) async =>
      ((await Process.run('ffprobe', [
                '-v',
                'error',
                '-show_entries',
                what,
                '-of',
                'default=nk=0:nw=1',
                path, //
              ])).stdout
              as String)
          .trim();

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('yfdm-finish');
    Future<void> make(List<String> a, String out) =>
        tool.run(['-y', '-v', 'error', ...a, at(out)]);
    await Future.wait([
      make([
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=320x240:rate=30',
        '-t',
        '20',
        '-c:v',
        'libx264',
        '-g',
        '30',
        '-an',
      ], 'v.mp4'),
      make([
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=320x240:rate=30',
        '-t',
        '20',
        '-c:v',
        'libvpx-vp9',
        '-deadline',
        'realtime',
        '-cpu-used',
        '8',
        '-g',
        '30',
        '-an',
      ], 'v.webm'),
      make([
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440',
        '-t',
        '20',
        '-c:a',
        'aac',
      ], 'a.m4a'),
      make([
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440',
        '-t',
        '20',
        '-c:a',
        'libopus',
      ], 'a.webm'),
      make([
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=640x360',
        '-frames:v',
        '1',
        '-c:v',
        'libwebp',
      ], 'cover.webp'),
      make([
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=320x240:rate=30',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=300',
        '-t',
        '10',
        '-c:v',
        'libx264',
        '-c:a',
        'aac',
        '-f',
        'mpegts',
      ], 's.ts'),
    ]);
    File(at('s.vtt')).writeAsStringSync(
      'WEBVTT\n\n00:01.000 --> 00:03.000\nHello\n\n00:12.000 --> 00:14.000\nThere\n',
    );
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  const tags = Tags(
    title: 'Harbour; at = dawn',
    artist: 'Tidewater',
    date: '20261222',
    source: 'https://x.example',
  );
  const chapters = [
    Chapter('Boats', 0, 5),
    Chapter('Tides = high', 5, 12),
    Chapter('Light', 12, 20),
  ];
  List<Piece> pieces(String v, String? a, {bool extras = true}) => [
    Piece(at(v), a == null ? PartRole.main : PartRole.video),
    if (a != null) Piece(at(a), PartRole.audio),
    if (extras) ...[
      Piece(at('s.vtt'), PartRole.subtitle, lang: 'de'),
      Piece(at('cover.webp'), PartRole.cover),
    ],
  ];

  test('joins with subtitles, chapters, cover and tags in one MP4', () async {
    final seen = <double>[];
    final out = await finisher.run(
      FinishJob(
        pieces: pieces('v.mp4', 'a.m4a'),
        recipe: const Recipe(),
        work: work(),
        kind: ChoiceKind.video,
        tags: tags,
        chapters: chapters,
      ),
      onProgress: seen.add,
    );
    expect(out.single.ext, 'mp4');
    final c = await tool.look(out.single.path);
    expect((c.video, c.audio, c.subtitles), ('h264', 'aac', 1));
    expect(c.duration, closeTo(20, 0.2));
    final s = await show(
      out.single.path,
      'stream=codec_name:stream_disposition=attached_pic:stream_tags=language:format_tags:chapter_tags=title',
    );
    expect(s, contains('title=Harbour; at = dawn'));
    expect(s, contains('artist=Tidewater'));
    expect(s, contains('language=deu'));
    expect(s, contains('mjpeg'));
    expect(s, contains('attached_pic=1'));
    expect(s, contains('title=Tides = high'));
  });

  test('VP9 with Opus becomes an MP4 with AAC, or an untouched MKV', () async {
    final mp4 = await finisher.run(
      FinishJob(
        pieces: pieces('v.webm', 'a.webm'),
        recipe: const Recipe(),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    final a = await tool.look(mp4.single.path);
    expect((a.video, a.audio, a.subtitles), ('vp9', 'aac', 1));
    final mkv = await finisher.run(
      FinishJob(
        pieces: pieces('v.webm', 'a.webm'),
        recipe: const Recipe(box: VideoBox.mkv),
        work: work(),
        kind: ChoiceKind.video,
        chapters: chapters,
      ),
    );
    final b = await tool.look(mkv.single.path);
    expect((b.video, b.audio, b.subtitles), ('vp9', 'opus', 1));
    expect(
      await show(mkv.single.path, 'stream_tags=filename,mimetype'),
      contains('cover.jpg'),
    );
    final webm = await finisher.run(
      FinishJob(
        pieces: pieces('v.webm', 'a.m4a'),
        recipe: const Recipe(box: VideoBox.webm),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    final c = await tool.look(webm.single.path);
    expect(
      (webm.single.ext, c.video, c.audio, c.subtitles),
      ('webm', 'vp9', 'opus', 1),
    );
    final not = await finisher.run(
      FinishJob(
        pieces: pieces('v.mp4', 'a.m4a'),
        recipe: const Recipe(box: VideoBox.webm),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    expect(not.single.ext, 'mkv', reason: 'H.264 has no place in WebM');
  });

  test('a stream becomes an MP4', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: [Piece(at('s.ts'), PartRole.main)],
        recipe: const Recipe(),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    final c = await tool.look(out.single.path);
    expect((c.video, c.audio), ('h264', 'aac'));
    expect(await show(out.single.path, 'format=format_name'), contains('mp4'));
  });

  test('every sound format, with a square cover where there is room', () async {
    Future<(String, Contents, String)> make(SoundFormat f, String src) async {
      final out = await finisher.run(
        FinishJob(
          pieces: [
            Piece(at(src), PartRole.main),
            Piece(at('cover.webp'), PartRole.cover),
          ],
          recipe: Recipe(sound: f, kbps: 192),
          work: work(),
          kind: ChoiceKind.audio,
          tags: tags,
        ),
      );
      final x = out.single;
      return (
        x.ext,
        await tool.look(x.path),
        await show(
          x.path,
          'stream=codec_name,width,height:format_tags:stream_tags',
        ),
      );
    }

    final got = await Future.wait([
      make(SoundFormat.original, 'a.m4a'),
      make(SoundFormat.original, 'a.webm'),
      make(SoundFormat.mp3, 'a.webm'),
      make(SoundFormat.m4a, 'a.webm'),
      make(SoundFormat.opus, 'a.m4a'),
      make(SoundFormat.flac, 'a.webm'),
      make(SoundFormat.wav, 'a.webm'),
      make(SoundFormat.mp3, 's.ts'),
    ]);
    expect(got.map((g) => g.$1), [
      'm4a',
      'opus',
      'mp3',
      'm4a',
      'opus',
      'flac',
      'wav',
      'mp3',
    ]);
    expect(got.map((g) => g.$2.audio), [
      'aac',
      'opus',
      'mp3',
      'aac',
      'opus',
      'flac',
      'pcm_s16le',
      'mp3',
    ]);
    for (final i in [0, 2, 3, 5, 7]) {
      expect(got[i].$3, contains('width=360'), reason: '$i');
      expect(got[i].$2.video, isNull, reason: 'a cover is not a video');
    }
    for (final g in got.take(6)) {
      expect(g.$3.toLowerCase(), contains('title=harbour; at = dawn'));
    }
  });

  test('a short clip becomes a GIF', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: [Piece(at('v.mp4'), PartRole.main)],
        recipe: const Recipe(box: VideoBox.gif, start: 1, end: 3),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    expect(out.single.ext, 'gif');
    final c = await show(out.single.path, 'stream=codec_name:format=duration');
    expect(c, contains('gif'));
    expect((await tool.look(out.single.path)).duration, closeTo(2, 0.3));
  });

  test('even volume brings a quiet song up', () async {
    Future<double> loud(String path) async {
      final r = await Process.run('ffmpeg', [
        '-hide_banner', '-i', path, '-af', 'volumedetect', '-f', 'null', '-', //
      ]);
      return double.parse(
        RegExp(r'mean_volume: (-?[\d.]+)').firstMatch('${r.stderr}')![1]!,
      );
    }

    await tool.run([
      '-y', '-i', at('a.m4a'), '-af', 'volume=-20dB', at('quiet.m4a'), //
    ]);
    for (final f in [SoundFormat.original, SoundFormat.mp3, SoundFormat.flac]) {
      final out = await finisher.run(
        FinishJob(
          pieces: [Piece(at('quiet.m4a'), PartRole.main)],
          recipe: Recipe(sound: f, even: true),
          work: work(),
          kind: ChoiceKind.audio,
        ),
      );
      expect(
        await loud(out.single.path),
        greaterThan(await loud(at('quiet.m4a')) + 5),
        reason: f.label,
      );
    }
  });

  test('trims to a start and an end', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: pieces('v.mp4', 'a.m4a'),
        recipe: const Recipe(start: 4, end: 13),
        work: work(),
        kind: ChoiceKind.video,
        chapters: chapters,
      ),
    );
    expect((await tool.look(out.single.path)).duration, closeTo(9, 1.1));
  });

  test('takes sponsor segments out and moves the chapters', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: pieces('v.mp4', 'a.m4a'),
        recipe: const Recipe(skipSponsors: true),
        work: work(),
        kind: ChoiceKind.video,
        chapters: chapters,
        cuts: const [Span(6, 10), Span(15, 17)],
      ),
    );
    final c = await tool.look(out.single.path);
    expect(c.duration, closeTo(14, 1.5));
    expect((c.video, c.audio, c.subtitles), ('h264', 'aac', 1));
    final s = await show(out.single.path, 'chapter=start_time');
    expect(s, contains('start_time=8.0'));
  });

  test('one numbered file per chapter', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: pieces('a.m4a', null),
        recipe: const Recipe(sound: SoundFormat.mp3, split: true),
        work: work(),
        kind: ChoiceKind.audio,
        tags: tags,
        chapters: chapters,
      ),
    );
    final songs = out.where((x) => x.ext == 'mp3').toList();
    expect(songs.map((x) => x.name), [
      '01 Boats',
      '02 Tides = high',
      '03 Light',
    ]);
    final lengths = await Future.wait(
      songs.map((x) async => (await tool.look(x.path)).duration!),
    );
    expect(lengths[1], closeTo(7, 0.2));
    final s = await show(songs[1].path, 'format_tags');
    expect(s, contains('track=2/3'));
    expect(s, contains('album=Harbour; at = dawn'));
  });

  test('subtitles next to the video', () async {
    final out = await finisher.run(
      FinishJob(
        pieces: pieces('v.mp4', 'a.m4a'),
        recipe: const Recipe(embedSubtitles: false),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    expect((await tool.look(out.first.path)).subtitles, 0);
    expect((out.last.name, out.last.ext), ('.de', 'srt'));
    expect(File(out.last.path).readAsStringSync(), contains('Hello'));
  });

  test('a broken cover and broken subtitles never cost the video', () async {
    File(at('bad')).writeAsStringSync('<html>no</html>');
    final out = await finisher.run(
      FinishJob(
        pieces: [
          ...pieces('v.mp4', 'a.m4a', extras: false),
          Piece(at('bad'), PartRole.cover),
          Piece(at('bad'), PartRole.subtitle, lang: 'en'),
        ],
        recipe: const Recipe(),
        work: work(),
        kind: ChoiceKind.video,
      ),
    );
    expect((await tool.look(out.single.path)).audio, 'aac');
  });

  test('keep and moveChapters', () {
    expect(keep(null, null, const []), const [Span(0)]);
    expect(keep(5, 60, const [Span(0, 10), Span(20, 30), Span(55, 70)]), const [
      Span(10, 20),
      Span(30, 55),
    ]);
    expect(keep(null, null, const [Span(0, 4), Span(3, 8)]), const [Span(8)]);
    final m = moveChapters(chapters, const [Span(0, 6), Span(10)]);
    expect(m.map((c) => (c.start, c.end)), [
      (0.0, 5.0),
      (5.0, 8.0),
      (8.0, 16.0),
    ]);
  });
}
