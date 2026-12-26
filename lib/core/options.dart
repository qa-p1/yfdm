/// Turns an extractor's raw format list into a few clear choices:
/// a quality ladder for video, the best audio, and video without sound.
library;

import 'dart:io' show Platform;

import 'models.dart';

class Fmt {
  Fmt(this.j);
  final Map<String, Object?> j;

  String get id => '${j['format_id'] ?? ''}';
  String get ext => ('${j['ext'] ?? ''}').toLowerCase();
  String get protocol => '${j['protocol'] ?? 'https'}';
  String get url => '${j['url'] ?? ''}';
  String? get vcodec => j['vcodec'] as String?;
  String? get acodec => j['acodec'] as String?;
  int? get height => (j['height'] as num?)?.toInt();
  int? get width => (j['width'] as num?)?.toInt();

  /// What people call the quality: the short side, also of upright video.
  int? get side {
    final h = height, w = width;
    return h != null && w != null && w > 0 && w < h ? w : h;
  }

  double get fps => (j['fps'] as num?)?.toDouble() ?? 0;
  double get tbr => (j['tbr'] as num?)?.toDouble() ?? 0;
  double get abr => (j['abr'] as num?)?.toDouble() ?? tbr;
  String? get language => j['language'] as String?;
  String? get note => j['format_note'] as String?;
  bool get isHdr => (j['dynamic_range'] as String? ?? 'SDR') != 'SDR';
  Map<String, String> get headers =>
      (j['headers'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v'));

  static const _audioExts = {
    'm4a',
    'mp3',
    'aac',
    'opus',
    'ogg',
    'oga',
    'flac',
    'wav',
    'weba',
    'mka',
  };

  bool get hasVideo {
    final v = vcodec;
    if (v == 'none') return false;
    if (v == null && _audioExts.contains(ext)) return false;
    if (v == null &&
        (acodec != null && acodec != 'none') &&
        height == null &&
        width == null) {
      // Codec info only for audio: an audio-only stream.
      return false;
    }
    return true;
  }

  bool get hasAudio {
    final a = acodec;
    if (a == 'none') return false;
    if (a == null &&
        vcodec != null &&
        vcodec != 'none' &&
        (j['protocol'] == 'http_dash_segments')) {
      return false;
    }
    return true;
  }

  int? sizeFor(double? duration) {
    final s = (j['filesize'] as num?) ?? (j['filesize_approx'] as num?);
    if (s != null && s > 0) return s.toInt();
    if (duration != null && tbr > 0) return (tbr * 1000 / 8 * duration).round();
    return null;
  }

  bool get isMp4Family => const {'mp4', 'm4a', 'm4v', 'mov'}.contains(ext);
  bool get isHls => protocol.startsWith('m3u8');
  bool get isDashFragments =>
      protocol.startsWith('http_dash_segments') && j['fragments'] is List;

  /// Can the app's engine fetch this format by itself?
  bool get engineCanFetch {
    if (url.isEmpty) return false;
    if (isDashFragments) return true;
    return protocol == 'https' || protocol == 'http' || isHls;
  }

  bool get vIsAvc => (vcodec ?? '').startsWith('avc');
  bool get vIsHevc =>
      (vcodec ?? '').startsWith('hev') || (vcodec ?? '').startsWith('hvc');
  bool get vIsAv1 => (vcodec ?? '').startsWith('av01');

  /// iPhone, iPad and Mac show no picture for these, only play the sound, and
  /// Photos refuses them. Most plain files don't say what they are: those are
  /// the ones made for every player.
  bool get shows =>
      !appleDevice ||
      !hasVideo ||
      (vcodec == null
          ? ext != 'webm'
          : !RegExp('^(vp|av0?1|theora|bytevc2|vvc)').hasMatch(vcodec!));

  bool get aIsAac => (acodec ?? '').startsWith('mp4a');

  PartData toPart() {
    if (isDashFragments) {
      final base = j['fragment_base_url'] as String?;
      final frags = (j['fragments'] as List).cast<Map>();
      final urls = <String>[];
      for (final f in frags) {
        final u = f['url'] as String?;
        final p = f['path'] as String?;
        if (u != null) {
          urls.add(u);
        } else if (p != null) {
          urls.add(base == null ? p : Uri.parse(base).resolve(p).toString());
        }
      }
      return PartData(
        kind: PartKindData.segments,
        url: url,
        headers: headers,
        ext: ext,
        segmentUrls: urls,
      );
    }
    if (isHls) {
      return PartData(
        kind: PartKindData.hls,
        url: url,
        headers: headers,
        ext: ext == 'mp4' ? 'mp4' : 'ts',
      );
    }
    return PartData(
      kind: PartKindData.http,
      url: url,
      headers: headers,
      ext: ext,
      sizeHint: (j['filesize'] as num?)?.toInt(),
    );
  }
}

/// Standard rungs for the quality ladder.
const ladder = [4320, 2160, 1440, 1080, 720, 480, 360, 240, 144];

int rungFor(int h) {
  for (final r in ladder) {
    if (h >= r * 0.92) return r;
  }
  return h;
}

String qualityLabel(int rung) => switch (rung) {
  4320 => '8K',
  2160 => '4K',
  1440 => '1440p',
  _ => '${rung}p',
};

String _codecName(Fmt f) {
  if (f.vIsAv1) return 'AV1';
  if (f.vIsHevc) return 'HEVC';
  if (f.vIsAvc) return 'H.264';
  final v = f.vcodec ?? '';
  if (v.startsWith('vp09') || v.startsWith('vp9')) return 'VP9';
  return f.ext.toUpperCase();
}

String _audioName(Fmt f) {
  final a = f.acodec ?? '';
  if (a.startsWith('mp4a')) return 'AAC';
  if (a.startsWith('opus')) return 'Opus';
  if (a.startsWith('mp3')) return 'MP3';
  if (a.startsWith('vorbis')) return 'Vorbis';
  if (a.startsWith('flac')) return 'FLAC';
  return f.ext.toUpperCase();
}

/// How good a video stream is at its height (higher is better): what plays
/// everywhere first, then frame rate, then bitrate.
double _videoScore(Fmt f) {
  final codec = f.vIsAvc
      ? 4
      : f.vIsHevc && appleDevice
      ? 3
      : f.vIsAv1
      ? 2
      : 1;
  // Ordinary colours look right on every screen; HDR is there to be picked.
  return (f.shows ? 1e9 : 0) +
      (f.isHdr ? 0 : 1e7) +
      codec * 1e6 +
      f.fps * 1e3 +
      f.tbr;
}

double _audioScore(Fmt f) {
  final note = (f.note ?? '').toLowerCase();
  final original = note.contains('original') ? 1 : 0;
  final dub = note.contains('dubbed') ? 1 : 0;
  return original * 1e7 - dub * 1e7 + (f.aIsAac ? 1e6 : 0) + f.abr;
}

/// iPhone and Mac play H.264 and HEVC, but no VP9 and rarely AV1.
bool appleDevice = Platform.isIOS || Platform.isMacOS;

/// One way to get a height: a codec, a frame rate and a colour range.
class VideoPick {
  VideoPick(this.f);
  final Fmt f;
  String get codec => _codecName(f);
  bool get fast => f.fps >= 48;
  String get id => [
    codec,
    if (f.isHdr) 'HDR',
    if (fast) '${f.fps.round()}',
  ].join('-').replaceAll(':', '');
  String get label =>
      [codec, if (f.isHdr) 'HDR', if (fast) '${f.fps.round()} fps'].join(' ');
}

/// The sound in one language.
class SoundTrack {
  SoundTrack(this.lang, this.formats);

  /// Null when the site doesn't say.
  final String? lang;

  /// Best first.
  final List<Fmt> formats;
  Fmt get best => formats.first;

  /// The track with the most detail, whatever its format.
  Fmt get richest => formats.reduce((a, b) => b.abr > a.abr ? b : a);
  bool get original =>
      formats.any((f) => (f.note ?? '').toLowerCase().contains('original'));
}

/// Everything a site offers for one video, and how to get any mix of it.
class MediaFormats {
  MediaFormats(Map<String, Object?> info)
    : _info = info,
      page = '${info['webpage_url'] ?? ''}',
      duration = (info['duration'] as num?)?.toDouble(),
      live = info['is_live'] == true,
      all = (info['formats'] as List? ?? [])
          .map((f) => Fmt((f as Map).cast<String, Object?>()))
          .toList() {
    final audio = all.where((f) => !f.hasVideo && f.hasAudio);
    final byLang = <String?, List<Fmt>>{};
    for (final f in audio) {
      final l = f.language;
      (byLang[l == null || l.isEmpty || l == 'und' ? null : l] ??= []).add(f);
    }
    sounds = [
      for (final e in byLang.entries)
        SoundTrack(
          e.key,
          e.value..sort((a, b) => _audioScore(b).compareTo(_audioScore(a))),
        ),
    ]..sort((a, b) => _audioScore(b.best).compareTo(_audioScore(a.best)));
  }

  final Map<String, Object?> _info;
  final String page;
  final double? duration;
  final bool live;
  final List<Fmt> all;
  late final List<SoundTrack> sounds;

  static List<int> _heights(Iterable<Fmt> fs) => {
    for (final f in fs)
      if (f.hasVideo && f.side != null) rungFor(f.side!),
  }.toList()..sort((a, b) => b.compareTo(a));

  /// With sound of its own or from beside it, or of a video that has none.
  bool _complete(Fmt f) =>
      f.hasAudio || sounds.isNotEmpty || !all.any((f) => f.hasAudio);

  /// Heights on offer, highest first.
  late final List<int> rungs = _heights(all);
  late final List<int> _shownRungs = _heights(
    all.where((f) => f.shows && _complete(f)),
  );

  /// A whole file of unknown height, when it beats the heights that are known.
  Fmt? get plain {
    final list =
        all
            .where(
              (f) =>
                  f.hasVideo &&
                  f.side == null &&
                  f.shows &&
                  (f.hasAudio || !all.any((f) => f.hasAudio)),
            )
            .toList()
          ..sort((a, b) => b.tbr.compareTo(a.tbr));
    if (list.isEmpty) return null;
    final better = _shownRungs.isEmpty || _shownRungs.first < rungs.first;
    return better ? list.first : null;
  }

  /// The same video as streams only. Sites guard those less than whole files.
  LinkResult? streams() {
    final list = [
      for (final f in all)
        if (f.isHls) f.j,
    ];
    if (list.isEmpty) return null;
    final r = buildMediaResult({..._info, 'formats': list});
    return r.hasMedia ? r : null;
  }

  /// Different ways to get this height, the best choice for most people first.
  List<VideoPick> picks(int rung, {bool silentOnly = false}) {
    final best = <String, Fmt>{};
    double score(Fmt f) =>
        _videoScore(f) +
        // One file saves joining two.
        (f.hasAudio && f.isMp4Family ? 5e5 : 0) -
        (f.engineCanFetch ? 0 : 1e8);
    for (final f in all) {
      if (!f.hasVideo || f.side == null || rungFor(f.side!) != rung) {
        continue;
      }
      if (f.hasAudio && silentOnly) continue;
      if (!silentOnly && !_complete(f)) continue;
      final id = VideoPick(f).id;
      final old = best[id];
      if (old == null || score(f) > score(old)) best[id] = f;
    }
    final list = best.values.toList()
      ..sort((a, b) => score(b).compareTo(score(a)));
    return list.map(VideoPick.new).toList();
  }

  SoundTrack? sound(String? lang) {
    for (final s in sounds) {
      if (lang != null && s.lang == lang) return s;
    }
    return sounds.isEmpty ? null : sounds.first;
  }

  Choice? video(int rung, {String? pick, String? lang}) {
    final list = picks(rung);
    if (list.isEmpty) return null;
    var p = list.firstWhere((x) => x.id == pick, orElse: () => list.first);
    // Another language than the video's own needs the picture by itself.
    if (p.f.hasAudio && lang != null && sounds.any((s) => s.lang == lang)) {
      final silent = picks(rung, silentOnly: true);
      if (silent.isNotEmpty) {
        p = silent.firstWhere((x) => x.id == p.id, orElse: () => silent.first);
      }
    }
    final f = p.f;
    final a = f.hasAudio ? null : sound(lang)?.best;
    final size = a == null
        ? f.sizeFor(duration)
        : _sum(f.sizeFor(duration), a.sizeFor(duration));
    return Choice(
      key: [
        'v:$rung',
        // By height alone nobody gets one without a picture.
        ?pick ?? (f.shows ? null : p.id),
        if (lang != null) '@$lang',
      ].join(':'),
      kind: ChoiceKind.video,
      label: qualityLabel(rung),
      detail: _detail('MP4', p.codec, f.fps, hdr: f.isHdr),
      size: size,
      height: rung,
      shows: f.shows,
      plan: _plan([f, ?a], ext: 'mp4'),
    );
  }

  Choice? silent(int rung, {String? pick}) {
    final list = picks(rung, silentOnly: true);
    if (list.isEmpty) return null;
    final p = list.firstWhere((x) => x.id == pick, orElse: () => list.first);
    return Choice(
      key: ['vo:$rung', ?pick ?? (p.f.shows ? null : p.id)].join(':'),
      kind: ChoiceKind.videoOnly,
      label: qualityLabel(rung),
      detail: _detail('MP4', p.codec, p.f.fps, hdr: p.f.isHdr),
      size: p.f.sizeFor(duration),
      height: rung,
      shows: p.f.shows,
      plan: _plan([p.f], ext: 'mp4'),
    );
  }

  /// The best sound, or the sound of the smallest video when that is all there is.
  Choice? audio({String? lang, bool richest = false}) {
    final s = sound(lang);
    Fmt? f = richest ? s?.richest : s?.best;
    if (f == null) {
      final muxed = all.where((f) => f.hasVideo && f.hasAudio).toList()
        ..sort((a, b) => a.tbr.compareTo(b.tbr));
      if (muxed.isEmpty) return null;
      // Low qualities often have poor sound: take the middle one.
      f = muxed[muxed.length ~/ 2];
    }
    return Choice(
      key: ['a:best', if (lang != null) '@$lang'].join(':'),
      kind: ChoiceKind.audio,
      label: 'Best audio',
      detail: f.hasVideo ? 'Taken from the video' : _audioDetail(f),
      size: f.hasVideo ? null : f.sizeFor(duration),
      plan: _plan([f], ext: _soundExt(f)),
    );
  }

  Plan _plan(List<Fmt> fs, {required String ext}) {
    if (fs.every((f) => f.engineCanFetch)) {
      return EnginePlan(
        parts: [
          for (final f in fs)
            f.toPart().as(
              role: fs.length == 1
                  ? PartRole.main
                  : f.hasVideo
                  ? PartRole.video
                  : PartRole.audio,
              live: live && f.isHls,
            ),
        ],
        mux: fs.length > 1,
        ext: ext,
      );
    }
    return YtdlpPlan(
      pageUrl: page,
      formats: fs.map((f) => f.id).toList(),
      ext: ext,
    );
  }
}

String _soundExt(Fmt f) {
  final a = f.acodec ?? '';
  if (f.hasVideo || a.startsWith('mp4a')) return 'm4a';
  if (a.startsWith('opus')) return 'opus';
  if (a.startsWith('vorbis')) return 'ogg';
  return f.ext == 'webm' || f.isHls ? 'm4a' : f.ext;
}

LinkResult buildMediaResult(Map<String, Object?> info) {
  final m = MediaFormats(info);
  final page = m.page;
  final video = [for (final r in m.rungs) ?m.video(r)];
  final silent = [for (final r in m.rungs) ?m.silent(r)];

  final plain = m.plain;
  if (plain != null) {
    video.insert(
      0,
      Choice(
        key: 'v:best',
        kind: ChoiceKind.video,
        label: 'Best',
        detail: 'MP4',
        size: plain.sizeFor(m.duration),
        plan: m._plan([plain], ext: 'mp4'),
      ),
    );
  }
  final audio = [?m.audio()];

  // Nothing we can name: let the extractor choose.
  if (video.isEmpty && audio.isEmpty && m.all.isNotEmpty) {
    video.add(
      Choice(
        key: 'v:fallback',
        kind: ChoiceKind.video,
        label: 'Best',
        detail: 'Original format',
        plan: YtdlpPlan(pageUrl: page, formats: const ['best'], ext: 'mp4'),
      ),
    );
  }

  Iterable<Map<String, Object?>> maps(String key) =>
      (info[key] as List? ?? []).map((e) => (e as Map).cast<String, Object?>());

  return LinkResult(
    url: page,
    kind: LinkKind.media,
    title: info['title'] as String?,
    site: siteName(info['site'] as String?),
    uploader: info['uploader'] as String?,
    thumbnail: info['thumbnail'] as String?,
    duration: m.duration,
    isLive: m.live,
    video: video,
    audio: audio,
    videoOnly: silent,
    formats: m,
    id: info['id'] as String?,
    artist: info['artist'] as String?,
    track: info['track'] as String?,
    album: info['album'] as String?,
    date: info['date'] as String?,
    chapters: maps('chapters').map(Chapter.fromJson).toList(),
    subtitles: [
      for (final s in maps('subtitles'))
        Subtitle(
          lang: '${s['lang']}',
          name: '${s['name'] ?? s['lang']}',
          ext: '${s['ext']}',
          url: '${s['url']}',
          auto: s['auto'] == true,
        ),
    ],
  );
}

/// The choice a stored key stands for. When the exact one is gone, the closest
/// video at or below its height, else the lowest there is.
/// With [open] set, formats that fit in WebM are preferred.
Choice? choiceByKey(
  LinkResult r,
  String? key,
  ChoiceKind kind, {
  bool open = false,
}) {
  if (open && kind == ChoiceKind.video && r.formats != null) {
    final c = choiceByKey(r, key, kind);
    final h = c?.height;
    final p = h == null
        ? null
        : r.formats!
              .picks(h)
              .where((p) => p.codec == 'VP9' || p.codec == 'AV1')
              .firstOrNull;
    if (p != null && c!.key.split(':').length == 2) {
      return r.formats!.video(h!, pick: p.id);
    }
    return c;
  }
  for (final c in r.allChoices) {
    if (c.key == key) return c;
  }
  final bits = (key ?? '').split(':');
  final lang = bits.where((b) => b.startsWith('@')).firstOrNull?.substring(1);
  final m = r.formats;
  if (kind == ChoiceKind.audio) {
    return m?.audio(lang: lang) ?? r.audio.firstOrNull;
  }
  final want = bits.length > 1 ? int.tryParse(bits[1]) ?? 1080 : 1080;
  final pick = bits.length > 2 && !bits[2].startsWith('@') ? bits[2] : null;
  if (kind == ChoiceKind.video || kind == ChoiceKind.videoOnly) {
    final list = kind == ChoiceKind.video ? r.video : r.videoOnly;
    final near = nearest(list, want, any: pick != null);
    if (near?.height == null || m == null) return near;
    return kind == ChoiceKind.video
        ? m.video(near!.height!, pick: pick, lang: lang)
        : m.silent(near!.height!, pick: pick);
  }
  return null;
}

/// The video at or below a height, else the lowest there is. One that this
/// device shows, as long as there is any, or [any] of them.
Choice? nearest(List<Choice> list, int height, {bool any = false}) {
  final shown = list.where((c) => c.shows).toList();
  if (shown.isNotEmpty && !any) list = shown;
  return list.where((c) => (c.height ?? 0) <= height).firstOrNull ??
      list.lastOrNull;
}

int? _sum(int? a, int? b) => (a == null || b == null) ? null : a + b;

String _detail(String container, String codec, double fps, {bool hdr = false}) {
  final parts = <String>[container];
  if (codec != container) parts.add(codec);
  if (hdr) parts.add('HDR');
  if (fps >= 48) parts.add('${fps.round()} fps');
  return parts.join(', ');
}

String _audioDetail(Fmt f) =>
    [_audioName(f), if (f.abr > 0) '${f.abr.round()} kbps'].join(', ');

/// "Youtube" -> "YouTube" and friends; unknown names pass through.
String? siteName(String? key) {
  if (key == null) return null;
  const known = {
    'Youtube': 'YouTube',
    'YoutubeTab': 'YouTube',
    'YoutubeSearch': 'YouTube',
    'Instagram': 'Instagram',
    'TikTok': 'TikTok',
    'Twitter': 'X',
    'Facebook': 'Facebook',
    'Reddit': 'Reddit',
    'Vimeo': 'Vimeo',
    'SoundCloud': 'SoundCloud',
    'Twitch': 'Twitch',
    'TwitchVod': 'Twitch',
    'TwitchClips': 'Twitch',
    'Dailymotion': 'Dailymotion',
    'Bandcamp': 'Bandcamp',
    'Pinterest': 'Pinterest',
    'BiliBili': 'Bilibili',
    'Generic': null,
    'HTML5MediaEmbed': null,
  };
  if (known.containsKey(key)) return known[key];
  return key.replaceAll(RegExp(r'(IE|Tab|Video|Clip)$'), '');
}
