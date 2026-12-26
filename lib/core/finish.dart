/// Turns fetched parts into the file the user asked for: joins picture and
/// sound, converts, trims, cuts, adds subtitles, chapters, cover and tags.
/// The picture is never encoded again, so quality stays and it is quick.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'media_tool.dart';
import 'models.dart';
import 'recipe.dart';

class Tags {
  const Tags({
    this.title,
    this.artist,
    this.album,
    this.date,
    this.source,
    this.track,
    this.tracks,
  });
  final String? title;
  final String? artist;
  final String? album;
  final String? date;
  final String? source;
  final int? track;
  final int? tracks;

  Map<String, Object?> toJson() => {
    'title': title,
    'artist': artist,
    'album': album,
    'date': date,
    'source': source,
    'track': track,
    'tracks': tracks,
  };

  factory Tags.fromJson(Map<String, Object?> j) => Tags(
    title: j['title'] as String?,
    artist: j['artist'] as String?,
    album: j['album'] as String?,
    date: j['date'] as String?,
    source: j['source'] as String?,
    track: (j['track'] as num?)?.toInt(),
    tracks: (j['tracks'] as num?)?.toInt(),
  );
}

/// A fetched file and what it is for.
class Piece {
  const Piece(this.path, this.role, {this.lang});
  final String path;
  final PartRole role;
  final String? lang;
}

class FinishJob {
  const FinishJob({
    required this.pieces,
    required this.recipe,
    required this.work,
    required this.kind,
    this.tags = const Tags(),
    this.chapters = const [],
    this.cuts = const [],
  });
  final List<Piece> pieces;
  final Recipe recipe;

  /// A folder for temporary files.
  final String work;

  /// video, videoOnly or audio.
  final ChoiceKind kind;
  final Tags tags;
  final List<Chapter> chapters;

  /// Sponsor segments to take out.
  final List<Span> cuts;
}

class Finished {
  Finished(this.path, this.name, this.ext);
  final String path;

  /// Null for the file's own name, else what this piece is called.
  final String? name;
  final String ext;
}

class Finisher {
  Finisher(this.tool);
  final MediaTool tool;

  /// Files ready to be moved to their place: the video or song first (or one
  /// per chapter), then subtitles kept separately.
  Future<List<Finished>> run(
    FinishJob job, {
    void Function(double fraction)? onProgress,
    Stopper? stopper,
  }) async {
    Directory(job.work).createSync(recursive: true);
    final r = job.recipe;
    var main = job.pieces
        .where((x) => x.role == PartRole.main || x.role == PartRole.video)
        .first
        .path;
    String? audio = _first(job, PartRole.audio);
    var info = await tool.look(main);
    if (audio == null && job.kind == ChoiceKind.video && info.audio == null) {
      job = _withoutSound(job);
    }
    var subs = [
      for (final s in job.pieces)
        if (s.role == PartRole.subtitle && await _looksFine(s.path)) s,
    ];
    final cover = r.cover ? await _cover(job) : null;
    final length = info.duration;
    var chapters = job.chapters;
    var span = Span(r.start ?? 0, r.end);
    final kept = keep(r.start, r.end, job.cuts);
    final keepOutside = !r.embedSubtitles || job.kind == ChoiceKind.audio;

    // Subtitles next to the video follow the same cuts as the video.
    final outside = <Piece>[];
    if (keepOutside) {
      outside.addAll(subs);
      subs = [];
    }

    if (kept.length > 1) {
      // Several pieces: join everything first, then keep the pieces.
      final whole = p.join(job.work, 'whole.mkv');
      await tool.run([
        ..._quiet,
        '-i',
        main,
        if (audio != null) ...['-i', audio],
        for (final s in subs) ...['-i', s.path],
        if (job.kind != ChoiceKind.audio) ...['-map', '0:v:0'],
        if (job.kind != ChoiceKind.videoOnly) ...[
          '-map',
          audio == null ? '0:a:0?' : '1:a:0',
        ],
        for (var i = 0; i < subs.length; i++) ...[
          '-map',
          '${i + (audio == null ? 1 : 2)}:s:0',
        ],
        '-c',
        'copy',
        '-c:s',
        'srt',
        whole,
      ], stopper: stopper);
      final cut = p.join(job.work, 'cut.mkv');
      await _concat(whole, kept, cut, job.work, stopper);
      main = cut;
      audio = null;
      chapters = moveChapters(chapters, kept);
      span = const Span(0);
      info = await tool.look(cut);
    } else {
      span = kept.isEmpty ? span : kept.first;
      chapters = moveChapters(chapters, [span]);
    }
    final inside = kept.length > 1 ? subs.length : 0;
    if (inside > 0) subs = [];

    final sound = audio == null ? info.audio : (await tool.look(audio)).audio;
    final total = _length(span, length, kept);

    Future<Finished> one(
      Span s,
      Tags tags,
      List<Chapter> ch,
      String? name,
      int index,
      void Function(double)? onTime,
    ) async {
      final ext = outputExt(job.kind, r, info.video, sound);
      final out = p.join(job.work, 'done$index.$ext');
      final args = buildArgs(
        main: main,
        audio: audio,
        subtitles: subs,
        subtitlesInside: inside,
        cover: cover,
        kind: job.kind,
        recipe: r,
        videoCodec: info.video,
        audioCodec: sound,
        span: s,
        tags: r.tags ? tags : null,
        chapters: await _chapterFile(ch, job.work, index),
        out: out,
      );
      try {
        await tool.run(args, onTime: onTime, stopper: stopper);
      } on ToolError catch (e) {
        if (e.cancelled) rethrow;
        // Extras must never cost the user the video itself.
        await tool.run(
          buildArgs(
            main: main,
            audio: audio,
            subtitles: const [],
            subtitlesInside: 0,
            cover: null,
            kind: job.kind,
            recipe: r,
            videoCodec: info.video,
            audioCodec: sound,
            span: s,
            tags: null,
            chapters: null,
            out: out,
          ),
          onTime: onTime,
          stopper: stopper,
        );
      }
      return Finished(out, name, ext);
    }

    final out = <Finished>[];
    if (r.split && chapters.length > 1) {
      final n = chapters.length;
      for (var i = 0; i < n; i++) {
        final c = chapters[i];
        out.add(
          await one(
            Span(span.start + c.start, span.start + c.end),
            Tags(
              title: c.title,
              artist: job.tags.artist,
              album: job.tags.title,
              date: job.tags.date,
              source: job.tags.source,
              track: i + 1,
              tracks: n,
            ),
            const [],
            '${'${i + 1}'.padLeft('$n'.length < 2 ? 2 : '$n'.length, '0')} ${c.title}',
            i,
            null,
          ),
        );
        onProgress?.call((i + 1) / n);
      }
    } else {
      out.add(
        await one(
          span,
          job.tags,
          chapters,
          null,
          0,
          total == null || onProgress == null
              ? null
              : (t) => onProgress((t / total).clamp(0, 1)),
        ),
      );
    }
    for (var i = 0; i < outside.length; i++) {
      final s = outside[i];
      final srt = p.join(job.work, 'sub$i.srt');
      try {
        if (kept.length > 1) {
          await _concat(s.path, kept, srt, job.work, stopper);
        } else {
          await tool.run([
            ..._quiet,
            ..._range(span),
            '-i',
            s.path,
            '-c:s',
            'srt',
            srt,
          ], stopper: stopper);
        }
        out.add(Finished(srt, '.${s.lang ?? 'sub'}', 'srt'));
      } on ToolError catch (e) {
        if (e.cancelled) rethrow;
      }
    }
    return out;
  }

  static FinishJob _withoutSound(FinishJob j) => FinishJob(
    pieces: j.pieces,
    recipe: j.recipe,
    work: j.work,
    kind: ChoiceKind.videoOnly,
    tags: j.tags,
    chapters: j.chapters,
    cuts: j.cuts,
  );

  String? _first(FinishJob j, PartRole role) {
    for (final x in j.pieces) {
      if (x.role == role) return x.path;
    }
    return null;
  }

  Future<bool> _looksFine(String path) async {
    try {
      return (await tool.look(path)).subtitles > 0;
    } catch (_) {
      return false;
    }
  }

  double? _length(Span s, double? whole, List<Span> kept) {
    if (kept.length > 1) {
      var sum = 0.0;
      for (final k in kept) {
        final end = k.end ?? whole;
        if (end == null) return null;
        sum += end - k.start;
      }
      return sum;
    }
    final end = s.end ?? whole;
    return end == null || end <= s.start ? null : end - s.start;
  }

  /// Covers come as WebP or PNG as often as JPEG; players want JPEG, and a
  /// square one for music.
  Future<String?> _cover(FinishJob job) async {
    final src = _first(job, PartRole.cover);
    if (src == null || !File(src).existsSync()) return null;
    final out = p.join(job.work, 'cover.jpg');
    try {
      await tool.run([
        ..._quiet,
        '-i',
        src,
        '-frames:v',
        '1',
        '-vf',
        job.kind == ChoiceKind.audio
            ? r"crop='min(iw,ih)':'min(iw,ih)',scale='min(iw,1200)':-2"
            : "scale='min(iw,1280)':-2",
        '-pix_fmt',
        'yuvj420p',
        '-q:v',
        '3',
        '-f',
        'mjpeg',
        out,
      ]);
      return out;
    } on ToolError {
      return null;
    }
  }

  Future<void> _concat(
    String path,
    List<Span> kept,
    String out,
    String work,
    Stopper? stopper,
  ) async {
    final list = File(p.join(work, 'keep.txt'));
    final name = path.replaceAll(r'\', '/').replaceAll("'", r"'\''");
    await list.writeAsString(
      [
        'ffconcat version 1.0',
        for (final k in kept) ...[
          "file '$name'",
          'inpoint ${k.start}',
          if (k.end != null) 'outpoint ${k.end}',
        ],
      ].join('\n'),
    );
    await tool.run([
      ..._quiet,
      '-f',
      'concat',
      '-safe',
      '0',
      '-i',
      list.path,
      '-map',
      '0',
      '-c',
      'copy',
      out,
    ], stopper: stopper);
  }

  Future<String?> _chapterFile(List<Chapter> ch, String work, int i) async {
    if (ch.length < 2) return null;
    final f = File(p.join(work, 'chapters$i.txt'));
    String esc(String s) =>
        s.replaceAllMapped(RegExp(r'[=;#\\\n]'), (m) => '\\${m[0]}');
    await f.writeAsString(
      [
        ';FFMETADATA1',
        for (final c in ch) ...[
          '[CHAPTER]',
          'TIMEBASE=1/1000',
          'START=${(c.start * 1000).round()}',
          'END=${(c.end * 1000).round()}',
          'title=${esc(c.title)}',
        ],
        '',
      ].join('\n'),
    );
    return f.path;
  }
}

const _quiet = ['-hide_banner', '-y'];

List<String> _range(Span s) => [
  if (s.start > 0) ...['-ss', '${s.start}'],
  if (s.end != null) ...['-to', '${s.end}'],
];

/// The file type that comes out.
String outputExt(ChoiceKind kind, Recipe r, String? video, String? audio) {
  if (kind != ChoiceKind.audio) {
    // WebM only holds the open formats; anything else fits in MKV.
    return r.box == VideoBox.webm &&
            !const {'vp8', 'vp9', 'av1'}.contains(video)
        ? 'mkv'
        : r.box.name;
  }
  return r.sound.ext ??
      switch (audio) {
        'aac' || 'alac' => 'm4a',
        'opus' => 'opus',
        'vorbis' => 'ogg',
        'mp3' => 'mp3',
        'flac' => 'flac',
        null => 'm4a',
        final a when a.startsWith('pcm') => 'wav',
        _ => 'mka',
      };
}

/// The ffmpeg command for one output file.
List<String> buildArgs({
  required String main,
  required String? audio,
  required List<Piece> subtitles,
  required int subtitlesInside,
  required String? cover,
  required ChoiceKind kind,
  required Recipe recipe,
  required String? videoCodec,
  required String? audioCodec,
  required Span span,
  required Tags? tags,
  required String? chapters,
  required String out,
}) {
  final ext = p.extension(out).substring(1);
  if (ext == 'gif') {
    return [
      ..._quiet,
      ..._range(span),
      '-i',
      main,
      '-map_metadata',
      '-1',
      '-vf',
      // Its own 256 colours: with the usual ones a GIF looks like 1995.
      "fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=bayer:bayer_scale=4",
      '-an',
      '-sn',
      '-loop',
      '0',
      out,
    ];
  }
  final picture = kind != ChoiceKind.audio && videoCodec != null;
  final sound = kind != ChoiceKind.videoOnly && audioCodec != null;
  // Ogg and WAV files have no place for a picture.
  final hasCover =
      cover != null &&
      const {'mp4', 'm4a', 'mp3', 'flac', 'mkv'}.contains(ext) &&
      !(ext == 'mp4' && kind == ChoiceKind.audio);
  final args = [..._quiet];
  var next = 0;
  int input(String path, {bool cut = true, List<String> before = const []}) {
    args.addAll([...before, if (cut) ..._range(span), '-i', path]);
    return next++;
  }

  input(main);
  final a = audio == null ? 0 : input(audio);
  final subs = [for (final s in subtitles) input(s.path)];
  final ch = chapters == null
      ? null
      : input(chapters, cut: false, before: ['-f', 'ffmetadata']);
  final attach = hasCover && ext == 'mkv';
  final pic = hasCover && !attach ? input(cover, cut: false) : null;

  if (picture) args.addAll(['-map', '0:v:0']);
  if (sound) args.addAll(['-map', '$a:a:0']);
  if (picture) {
    for (final s in subs) {
      args.addAll(['-map', '$s:s:0']);
    }
    for (var i = 0; i < subtitlesInside; i++) {
      args.addAll(['-map', '0:s:$i']);
    }
  }
  if (pic != null) args.addAll(['-map', '$pic:v:0']);

  args.addAll(['-map_metadata', '0', '-map_chapters', '${ch ?? -1}']);
  if (picture) {
    args.addAll(['-c:v:0', 'copy']);
    // Apple players only open HEVC under this name.
    if (videoCodec == 'hevc' && ext == 'mp4') args.addAll(['-tag:v:0', 'hvc1']);
  }
  if (pic != null) {
    final n = picture ? 1 : 0;
    args.addAll(['-c:v:$n', 'copy', '-disposition:v:$n', 'attached_pic']);
  }
  if (sound) args.addAll(_soundArgs(kind, recipe, audioCodec, ext));
  if (picture && subs.length + subtitlesInside > 0) {
    args.addAll([
      '-c:s',
      switch (ext) {
        'mp4' => 'mov_text',
        'webm' => 'webvtt',
        _ => 'srt',
      },
    ]);
    for (var i = 0; i < subs.length; i++) {
      final lang = _lang3(subtitles[i].lang);
      if (lang != null) args.addAll(['-metadata:s:s:$i', 'language=$lang']);
    }
  }
  if (attach) {
    args.addAll([
      '-attach',
      cover,
      '-metadata:s:t:0',
      'mimetype=image/jpeg',
      '-metadata:s:t:0',
      'filename=cover.jpg',
    ]);
  }
  if (tags != null) {
    void tag(String k, String? v) {
      if (v != null && v.isNotEmpty) args.addAll(['-metadata', '$k=$v']);
    }

    tag('title', tags.title);
    tag('artist', tags.artist);
    tag('album', tags.album);
    final d = tags.date;
    tag(
      'date',
      d != null && d.length == 8
          ? '${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6)}'
          : d,
    );
    tag('comment', tags.source);
    if (tags.track != null) {
      tag(
        'track',
        tags.tracks == null ? '${tags.track}' : '${tags.track}/${tags.tracks}',
      );
    }
  }
  if (ext == 'mp4' || ext == 'm4a') args.addAll(['-movflags', '+faststart']);
  if (ext == 'mp3') args.addAll(['-id3v2_version', '3']);
  return args..add(out);
}

/// Around the loudness streaming services play at.
const _even = ['-af', 'loudnorm=I=-16:TP=-1.5:LRA=11', '-ar', '48000'];

List<String> _soundArgs(ChoiceKind kind, Recipe r, String codec, String ext) {
  if (r.even) {
    final lossy = kind == ChoiceKind.audio && r.sound.lossy;
    final rate = ['-b:a', lossy ? '${r.kbps}k' : '256k'];
    return [
      ..._even,
      ...switch (ext) {
        'mp3' => ['-c:a', 'libmp3lame', ...rate],
        'opus' || 'webm' => ['-c:a', 'libopus', ...rate],
        'ogg' => ['-c:a', 'libvorbis', '-q:a', '7'],
        'flac' => ['-c:a', 'flac'],
        'wav' => ['-c:a', 'pcm_s16le'],
        _ => ['-c:a', 'aac', ...rate],
      },
    ];
  }
  if (kind != ChoiceKind.audio) {
    if (ext == 'webm') {
      return codec == 'opus' || codec == 'vorbis'
          ? ['-c:a', 'copy']
          : ['-c:a', 'libopus', '-b:a', '160k'];
    }
    // MP4 is picked to play everywhere, and that means AAC.
    final fine = ext == 'mkv' || codec == 'aac' || codec == 'mp3';
    return fine ? ['-c:a', 'copy'] : ['-c:a', 'aac', '-b:a', '192k'];
  }
  final rate = ['-b:a', '${r.kbps}k'];
  return switch (r.sound) {
    SoundFormat.original =>
      ext == 'm4a' && codec != 'aac' && codec != 'alac'
          ? ['-c:a', 'aac', '-b:a', '192k']
          : ['-c:a', 'copy'],
    SoundFormat.mp3 =>
      codec == 'mp3' ? ['-c:a', 'copy'] : ['-c:a', 'libmp3lame', ...rate],
    SoundFormat.m4a =>
      codec == 'aac' ? ['-c:a', 'copy'] : ['-c:a', 'aac', ...rate],
    SoundFormat.opus =>
      codec == 'opus' ? ['-c:a', 'copy'] : ['-c:a', 'libopus', ...rate],
    SoundFormat.flac => codec == 'flac' ? ['-c:a', 'copy'] : ['-c:a', 'flac'],
    SoundFormat.wav => ['-c:a', 'pcm_s16le'],
  };
}

/// MP4 wants three-letter language codes.
String? _lang3(String? lang) {
  const codes = {
    'ar': 'ara', 'bn': 'ben', 'cs': 'ces', 'da': 'dan', 'de': 'deu',
    'el': 'ell', 'en': 'eng', 'es': 'spa', 'fa': 'fas', 'fi': 'fin',
    'fr': 'fra', 'gu': 'guj', 'he': 'heb', 'hi': 'hin', 'hu': 'hun',
    'id': 'ind', 'it': 'ita', 'ja': 'jpn', 'ko': 'kor', 'mr': 'mar',
    'ms': 'msa', 'nl': 'nld', 'no': 'nor', 'pa': 'pan', 'pl': 'pol',
    'pt': 'por', 'ro': 'ron', 'ru': 'rus', 'sv': 'swe', 'ta': 'tam',
    'te': 'tel', 'th': 'tha', 'tr': 'tur', 'uk': 'ukr', 'ur': 'urd',
    'vi': 'vie', 'zh': 'zho', //
  };
  if (lang == null) return null;
  final base = lang.split(RegExp('[-_]')).first.toLowerCase();
  return codes[base] ?? (base.length == 3 ? base : null);
}
