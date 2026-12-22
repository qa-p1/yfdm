import 'package:flutter_test/flutter_test.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/options.dart';

Map<String, Object?> f(
  String id,
  String ext, {
  String? v,
  String? a,
  int? h,
  double tbr = 1000,
  int? size,
  String proto = 'https',
  double fps = 30,
  String? note,
}) => {
  'format_id': id,
  'ext': ext,
  'url': 'https://cdn.example/$id',
  'protocol': proto,
  'vcodec': v,
  'acodec': a,
  'height': h,
  'tbr': tbr,
  'abr': a != null && a != 'none' ? 128 : null,
  'fps': fps,
  'filesize': size,
  'format_note': note,
  'headers': {'User-Agent': 'x'},
};

void main() {
  final youtube = {
    'title': 'Harbour at dawn',
    'site': 'Youtube',
    'webpage_url': 'https://www.youtube.com/watch?v=abc',
    'duration': 100,
    'formats': [
      f('18', 'mp4', v: 'avc1.42001E', a: 'mp4a.40.2', h: 360, size: 9000000),
      f(
        '140',
        'm4a',
        v: 'none',
        a: 'mp4a.40.2',
        size: 1600000,
        note: 'medium, original',
      ),
      f('251', 'webm', v: 'none', a: 'opus', size: 1500000),
      f('137', 'mp4', v: 'avc1.640028', a: 'none', h: 1080, size: 40000000),
      f('399', 'mp4', v: 'av01.0.08M.08', a: 'none', h: 1080, size: 30000000),
      f('248', 'webm', v: 'vp9', a: 'none', h: 1080, size: 35000000),
      f('313', 'webm', v: 'vp9', a: 'none', h: 2160, size: 200000000),
      f('401', 'mp4', v: 'av01.0.12M.08', a: 'none', h: 2160, size: 150000000),
      f('136', 'mp4', v: 'avc1.4d401f', a: 'none', h: 720, size: 20000000),
      f('sb0', 'mhtml', v: 'none', a: 'none', proto: 'mhtml'),
    ],
  };

  test('builds a ladder that joins MP4 video with AAC audio', () {
    final r = buildMediaResult(youtube);
    expect(r.site, 'YouTube');
    expect(r.video.map((c) => c.label), ['4K', '1080p', '720p', '360p']);
    final p1080 = r.video[1].plan as EnginePlan;
    expect(p1080.mux, isTrue);
    expect(p1080.parts.map((p) => p.url), [
      'https://cdn.example/137',
      'https://cdn.example/140',
    ]);
    expect(r.video[1].size, 41600000);
    // AV1 plays in more places than VP9.
    expect(
      (r.video[0].plan as EnginePlan).parts.first.url,
      'https://cdn.example/401',
    );
    // 360p muxed progressive file is a single part.
    expect((r.video[3].plan as EnginePlan).parts.length, 1);
  });

  test('sound prefers the original AAC and can give the richest', () {
    final r = buildMediaResult(youtube);
    expect(r.audio.single.key, 'a:best');
    expect(r.audio.single.detail, startsWith('AAC'));
    expect(r.audio.single.plan.ext, 'm4a');
  });

  test('every codec, frame rate and language can be picked', () {
    final m = buildMediaResult({
      ...youtube,
      'formats': [
        ...youtube['formats'] as List,
        f('299', 'mp4', v: 'avc1.64', a: 'none', h: 1080, fps: 60),
        {
          ...f('337', 'webm', v: 'vp9.2', a: 'none', h: 2160),
          'dynamic_range': 'HDR10',
        },
        {
          ...f('140-de', 'm4a', v: 'none', a: 'mp4a.40.2', note: 'dubbed'),
          'language': 'de',
        },
      ],
    }).formats!;
    expect(m.picks(1080).map((x) => x.label), [
      'H.264 60 fps',
      'H.264',
      'AV1',
      'VP9',
    ]);
    expect(m.picks(2160).map((x) => x.label), ['AV1', 'VP9', 'VP9 HDR']);
    expect(m.sounds.map((s) => s.lang), [null, 'de']);
    final c = m.video(2160, pick: 'VP9-HDR', lang: 'de')!;
    expect(c.key, 'v:2160:VP9-HDR:@de');
    expect((c.plan as EnginePlan).parts.map((p) => p.url), [
      'https://cdn.example/337',
      'https://cdn.example/140-de',
    ]);
  });

  test('stored keys find their choice again, or the closest one', () {
    final r = buildMediaResult(youtube);
    Plan plan(String k, ChoiceKind kind) => choiceByKey(r, k, kind)!.plan;
    expect(
      (plan('v:1080:VP9', ChoiceKind.video) as EnginePlan).parts.first.url,
      endsWith('/248'),
    );
    expect(choiceByKey(r, 'v:480', ChoiceKind.video)!.label, '360p');
    expect(choiceByKey(r, 'v:100', ChoiceKind.video)!.label, '360p');
    // Keys from the first version.
    expect(choiceByKey(r, 'a:mp3', ChoiceKind.audio)!.key, 'a:best');
    expect(choiceByKey(r, 'v:1080', ChoiceKind.video)!.label, '1080p');
  });

  test('video only lists each rung once, best first', () {
    final r = buildMediaResult(youtube);
    expect(r.videoOnly.map((c) => c.label), ['4K', '1080p', '720p']);
  });

  test('a lone generic file becomes a single Best choice', () {
    final r = buildMediaResult({
      'title': 'clip',
      'site': 'Generic',
      'webpage_url': 'https://x.example/clip',
      'formats': [f('0', 'mp4')],
    });
    expect(r.site, isNull);
    expect(r.video.single.label, 'Best');
  });

  test(
    'HLS variants map to the engine and dash fragments resolve against base',
    () {
      final hls = f(
        'hls-720',
        'mp4',
        v: 'avc1',
        a: 'mp4a',
        h: 720,
        proto: 'm3u8_native',
      );
      final dash =
          f(
              'dash-1080',
              'mp4',
              v: 'avc1',
              a: 'none',
              h: 1080,
              proto: 'http_dash_segments',
            )
            ..['fragment_base_url'] = 'https://cdn.example/v/'
            ..['fragments'] = [
              {'path': 'init.mp4'},
              {'path': 'seg-1.m4s'},
            ];
      final r = buildMediaResult({
        'webpage_url': 'https://v.example/1',
        'formats': [hls, dash, f('a', 'm4a', v: 'none', a: 'mp4a.40.2')],
      });
      final p720 =
          (r.video.firstWhere((c) => c.label == '720p').plan as EnginePlan)
              .parts
              .single;
      expect(p720.kind, PartKindData.hls);
      final p1080 =
          (r.video.firstWhere((c) => c.label == '1080p').plan as EnginePlan);
      expect(p1080.parts.first.kind, PartKindData.segments);
      expect(p1080.parts.first.segmentUrls, [
        'https://cdn.example/v/init.mp4',
        'https://cdn.example/v/seg-1.m4s',
      ]);
    },
  );

  test('separate stream sound is joined, not lost', () {
    final r = buildMediaResult({
      'webpage_url': 'https://v.example/1',
      'formats': [
        f('v', 'mp4', v: 'avc1', a: 'none', h: 720, proto: 'm3u8_native'),
        f('a', 'mp4', v: 'none', a: 'mp4a', proto: 'm3u8_native'),
      ],
    });
    final parts = (r.video.single.plan as EnginePlan).parts;
    expect(parts.map((p) => p.role), [PartRole.video, PartRole.audio]);
  });

  test('a list saved by the first version still loads', () {
    final old = Plan.fromJson({
      'type': 'ytdlp',
      'page': 'p',
      'format': '313+251',
      'ext': 'mkv',
      'audio': null,
    });
    expect((old as YtdlpPlan).formats, ['313', '251']);
  });

  test('plans survive a JSON round trip', () {
    final r = buildMediaResult(youtube);
    for (final c in r.allChoices) {
      final back = Plan.fromJson(c.plan.toJson());
      expect(back.toJson(), c.plan.toJson());
    }
  });
}
