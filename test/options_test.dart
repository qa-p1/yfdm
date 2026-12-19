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
    final r = buildMediaResult(youtube, hasFfmpeg: false);
    expect(r.site, 'YouTube');
    expect(r.video.map((c) => c.label), ['4K', '1080p', '720p', '360p']);
    final p1080 = r.video[1].plan as EnginePlan;
    expect(p1080.mux, isTrue);
    expect(p1080.parts.map((p) => p.url), [
      'https://cdn.example/137',
      'https://cdn.example/140',
    ]);
    expect(r.video[1].size, 41600000);
    // 4K only exists as AV1 in MP4 (VP9 needs ffmpeg).
    expect(
      (r.video[0].plan as EnginePlan).parts.first.url,
      'https://cdn.example/401',
    );
    // 360p muxed progressive file is a single part.
    expect((r.video[3].plan as EnginePlan).parts.length, 1);
  });

  test('audio prefers original AAC, offers Opus, MP3 only with ffmpeg', () {
    final r = buildMediaResult(youtube, hasFfmpeg: false);
    expect(r.audio.map((c) => c.key), ['a:best', 'a:opus']);
    expect(r.audio.first.detail, startsWith('M4A · AAC'));
    final r2 = buildMediaResult(youtube, hasFfmpeg: true);
    expect(r2.audio.map((c) => c.key), contains('a:mp3'));
    expect(r2.audio.last.plan, isA<YtdlpPlan>());
  });

  test('video only lists each rung once, best first', () {
    final r = buildMediaResult(youtube, hasFfmpeg: false);
    expect(r.videoOnly.map((c) => c.label), ['4K', '1080p', '720p']);
  });

  test('a lone generic file becomes a single Best choice', () {
    final r = buildMediaResult({
      'title': 'clip',
      'site': 'Generic',
      'webpage_url': 'https://x.example/clip',
      'formats': [f('0', 'mp4')],
    }, hasFfmpeg: false);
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
      }, hasFfmpeg: false);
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

  test('plans survive a JSON round trip', () {
    final r = buildMediaResult(youtube, hasFfmpeg: true);
    for (final c in r.allChoices) {
      final back = Plan.fromJson(c.plan.toJson());
      expect(back.toJson(), c.plan.toJson());
    }
  });
}
