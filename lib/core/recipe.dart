/// How a finished download should look: container, sound format, what goes
/// inside and which piece of it to keep.
library;

import 'dart:math' as math;

import 'models.dart';

enum VideoBox {
  mp4,
  mkv,
  webm,

  /// Moving pictures without sound, for a short clip.
  gif,
}

enum SoundFormat {
  original('Original', null),
  mp3('MP3', 'mp3'),
  m4a('M4A', 'm4a'),
  opus('Opus', 'opus'),
  flac('FLAC', 'flac'),
  wav('WAV', 'wav');

  const SoundFormat(this.label, this.ext);
  final String label;
  final String? ext;

  /// Bitrate only means something for these.
  bool get lossy => this == mp3 || this == m4a || this == opus;
}

class Recipe {
  const Recipe({
    this.box = VideoBox.mp4,
    this.sound = SoundFormat.original,
    this.kbps = 320,
    this.start,
    this.end,
    this.split = false,
    this.subtitles = const [],
    this.embedSubtitles = true,
    this.cover = true,
    this.tags = true,
    this.skipSponsors = false,
    this.even = false,
  });

  final VideoBox box;
  final SoundFormat sound;
  final int kbps;

  /// Seconds; null for the very beginning or end.
  final double? start;
  final double? end;

  /// One file per chapter.
  final bool split;

  /// Languages to fetch, a `~` in front for automatic ones.
  final List<String> subtitles;

  /// Inside the video, else an .srt next to it.
  final bool embedSubtitles;
  final bool cover;
  final bool tags;
  final bool skipSponsors;

  /// Everything equally loud. The sound is encoded again for it.
  final bool even;

  bool get trimmed => start != null || end != null;

  Recipe copyWith({
    VideoBox? box,
    SoundFormat? sound,
    int? kbps,
    double? Function()? start,
    double? Function()? end,
    bool? split,
    List<String>? subtitles,
    bool? embedSubtitles,
    bool? cover,
    bool? tags,
    bool? skipSponsors,
    bool? even,
  }) => Recipe(
    box: box ?? this.box,
    sound: sound ?? this.sound,
    kbps: kbps ?? this.kbps,
    start: start == null ? this.start : start(),
    end: end == null ? this.end : end(),
    split: split ?? this.split,
    subtitles: subtitles ?? this.subtitles,
    embedSubtitles: embedSubtitles ?? this.embedSubtitles,
    cover: cover ?? this.cover,
    tags: tags ?? this.tags,
    skipSponsors: skipSponsors ?? this.skipSponsors,
    even: even ?? this.even,
  );

  Map<String, Object?> toJson() => {
    'box': box.name,
    'sound': sound.name,
    'kbps': kbps,
    'start': start,
    'end': end,
    'split': split,
    'subs': subtitles,
    'embed': embedSubtitles,
    'cover': cover,
    'tags': tags,
    'sponsors': skipSponsors,
    'even': even,
  };

  factory Recipe.fromJson(Map<String, Object?> j) => Recipe(
    box: VideoBox.values.asNameMap()[j['box']] ?? VideoBox.mp4,
    sound: SoundFormat.values.asNameMap()[j['sound']] ?? SoundFormat.original,
    kbps: (j['kbps'] as num?)?.toInt() ?? 320,
    start: (j['start'] as num?)?.toDouble(),
    end: (j['end'] as num?)?.toDouble(),
    split: j['split'] == true,
    subtitles: (j['subs'] as List? ?? []).cast<String>(),
    embedSubtitles: j['embed'] != false,
    cover: j['cover'] != false,
    tags: j['tags'] != false,
    skipSponsors: j['sponsors'] == true,
    even: j['even'] == true,
  );
}

/// A piece of the timeline to keep, in seconds. `end` null runs to the end.
class Span {
  const Span(this.start, [this.end]);
  final double start;
  final double? end;

  @override
  bool operator ==(Object other) =>
      other is Span && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => '$start-${end ?? ''}';
}

/// What is left of [start]..[end] once [cuts] are taken out. Pieces shorter
/// than half a second are dropped.
List<Span> keep(double? start, double? end, List<Span> cuts) {
  var from = start ?? 0;
  final out = <Span>[];
  void add(double a, double? b) {
    if (b == null || b - a >= 0.5) out.add(Span(a, b));
  }

  final sorted = [...cuts]..sort((a, b) => a.start.compareTo(b.start));
  for (final c in sorted) {
    final stop = c.end;
    if (stop != null && stop <= from) continue;
    if (end != null && c.start >= end) break;
    if (c.start > from) add(from, c.start);
    if (stop == null) return out;
    from = math.max(from, stop);
  }
  if (end == null || end > from) add(from, end);
  return out;
}

/// Chapters as they fall in a file made of [kept] pieces only.
List<Chapter> moveChapters(List<Chapter> chapters, List<Span> kept) {
  final out = <Chapter>[];
  for (final c in chapters) {
    var offset = 0.0;
    double? start, end;
    for (final k in kept) {
      final stop = k.end ?? double.infinity;
      final a = math.max(c.start, k.start), b = math.min(c.end, stop);
      if (b > a) {
        start ??= offset + a - k.start;
        end = offset + b - k.start;
      }
      offset += stop - k.start;
      if (offset.isInfinite) break;
    }
    if (start != null && end! - start >= 0.5) {
      out.add(Chapter(c.title, start, end));
    }
  }
  return out;
}
