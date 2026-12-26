/// What a link turned out to be, and what can be downloaded from it.
library;

import 'options.dart';

enum PartKindData { http, hls, segments }

/// What a part is for when the file is put together.
enum PartRole { main, video, audio, subtitle, cover }

class PartData {
  const PartData({
    required this.kind,
    required this.url,
    this.headers = const {},
    this.sizeHint,
    this.ext = 'bin',
    this.initUrl,
    this.segmentUrls = const [],
    this.role = PartRole.main,
    this.lang,
    this.live = false,
  });

  final PartKindData kind;
  final String url;
  final Map<String, String> headers;
  final int? sizeHint;
  final String ext;
  final String? initUrl;
  final List<String> segmentUrls;
  final PartRole role;

  /// Language of a subtitle or sound track.
  final String? lang;

  /// Record until the stream ends or the user stops it.
  final bool live;

  /// The download goes on without subtitles or a cover.
  bool get optional => role == PartRole.subtitle || role == PartRole.cover;

  PartData as({PartRole? role, bool? live}) => PartData(
    kind: kind,
    url: url,
    headers: headers,
    sizeHint: sizeHint,
    ext: ext,
    initUrl: initUrl,
    segmentUrls: segmentUrls,
    role: role ?? this.role,
    lang: lang,
    live: live ?? this.live,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'url': url,
    'headers': headers,
    'size': sizeHint,
    'ext': ext,
    'init': initUrl,
    'segments': segmentUrls,
    if (role != PartRole.main) 'role': role.name,
    if (lang != null) 'lang': lang,
    if (live) 'live': true,
  };

  factory PartData.fromJson(Map<String, Object?> j) => PartData(
    kind: PartKindData.values.byName(j['kind'] as String),
    url: j['url'] as String,
    headers: (j['headers'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')),
    sizeHint: (j['size'] as num?)?.toInt(),
    ext: j['ext'] as String? ?? 'bin',
    initUrl: j['init'] as String?,
    segmentUrls: (j['segments'] as List? ?? []).cast<String>(),
    role: PartRole.values.byName(j['role'] as String? ?? 'main'),
    lang: j['lang'] as String?,
    live: j['live'] == true,
  );
}

/// How a choice gets downloaded.
sealed class Plan {
  const Plan();
  String get ext;
  Map<String, Object?> toJson();

  static Plan fromJson(Map<String, Object?> j) => switch (j['type']) {
    'engine' => EnginePlan(
      parts: (j['parts'] as List)
          .map((p) => PartData.fromJson((p as Map).cast()))
          .toList(),
      mux: j['mux'] as bool? ?? false,
      ext: j['ext'] as String,
    ),
    'local' => LocalPlan(path: j['path'] as String, ext: j['ext'] as String),
    'page' => PagePlan(url: j['page'] as String),
    _ => YtdlpPlan(
      pageUrl: j['page'] as String,
      // Lists saved by the first version joined two formats with a plus.
      formats:
          (j['formats'] as List?)?.cast<String>() ??
          '${j['format'] ?? 'best'}'.split('+'),
      ext: j['ext'] as String,
      extras: (j['extras'] as List? ?? [])
          .map((p) => PartData.fromJson((p as Map).cast()))
          .toList(),
    ),
  };
}

/// Downloaded by the app's own engine (fast, resumable).
class EnginePlan extends Plan {
  const EnginePlan({required this.parts, required this.ext, this.mux = false});
  final List<PartData> parts;
  final bool mux;
  @override
  final String ext;

  @override
  Map<String, Object?> toJson() => {
    'type': 'engine',
    'parts': parts.map((p) => p.toJson()).toList(),
    'mux': mux,
    'ext': ext,
  };
}

/// Fetched by the extractor, for formats only it can fetch. One format is one
/// file: with two, the first is the picture and the second the sound.
class YtdlpPlan extends Plan {
  const YtdlpPlan({
    required this.pageUrl,
    required this.formats,
    required this.ext,
    this.extras = const [],
  });
  final String pageUrl;
  final List<String> formats;
  @override
  final String ext;

  /// Subtitles and cover, fetched by the engine.
  final List<PartData> extras;

  @override
  Map<String, Object?> toJson() => {
    'type': 'ytdlp',
    'page': pageUrl,
    'formats': formats,
    'ext': ext,
    'extras': extras.map((p) => p.toJson()).toList(),
  };
}

/// A file already on this device, to convert or cut.
class LocalPlan extends Plan {
  const LocalPlan({required this.path, required this.ext});
  final String path;
  @override
  final String ext;

  @override
  Map<String, Object?> toJson() => {'type': 'local', 'path': path, 'ext': ext};
}

/// A whole page with its styles and images in one HTML file.
class PagePlan extends Plan {
  const PagePlan({required this.url});
  final String url;
  @override
  String get ext => 'html';

  @override
  Map<String, Object?> toJson() => {'type': 'page', 'page': url};
}

enum ChoiceKind { video, audio, videoOnly, file, image, page }

class Choice {
  const Choice({
    required this.key,
    required this.kind,
    required this.label,
    required this.detail,
    required this.plan,
    this.size,
    this.height,
    this.url,
    this.name,
    this.shows = true,
  });

  /// Stable identity, e.g. `v:1080`, so a download can be re-resolved later.
  final String key;
  final ChoiceKind kind;

  /// Short, human: "1080p", "Best audio", "Field guide.pdf".
  final String label;

  /// Format line: "MP4", "M4A · 129 kbps".
  final String detail;
  final Plan plan;
  final int? size;
  final int? height;

  /// False for a kind of video this device plays without a picture.
  final bool shows;

  /// For images and files: the source address and suggested name.
  final String? url;
  final String? name;
}

class PlaylistEntry {
  const PlaylistEntry({
    required this.title,
    required this.url,
    this.thumbnail,
    this.duration,
    this.uploader,
  });
  final String title;
  final String url;
  final String? thumbnail;
  final double? duration;
  final String? uploader;
}

class Subtitle {
  const Subtitle({
    required this.lang,
    required this.name,
    required this.ext,
    required this.url,
    this.auto = false,
  });
  final String lang;
  final String name;
  final String ext;
  final String url;

  /// Written by the site's speech recognition.
  final bool auto;
}

class Chapter {
  const Chapter(this.title, this.start, this.end);
  final String title;
  final double start;
  final double end;

  Map<String, Object?> toJson() => {'title': title, 'start': start, 'end': end};
  factory Chapter.fromJson(Map<String, Object?> j) => Chapter(
    j['title'] as String? ?? '',
    (j['start'] as num).toDouble(),
    (j['end'] as num).toDouble(),
  );
}

enum LinkKind { media, file, page, playlist, problem }

/// Why a link could not give us media, in the user's terms.
enum Issue { signIn, region, gone, unreachable, nothingFound, protected, busy }

class LinkResult {
  const LinkResult({
    required this.url,
    required this.kind,
    this.title,
    this.site,
    this.uploader,
    this.thumbnail,
    this.duration,
    this.video = const [],
    this.audio = const [],
    this.videoOnly = const [],
    this.files = const [],
    this.images = const [],
    this.page,
    this.entries = const [],
    this.more = false,
    this.issue,
    this.detail,
    this.isLive = false,
    this.formats,
    this.subtitles = const [],
    this.chapters = const [],
    this.id,
    this.artist,
    this.track,
    this.album,
    this.date,
  });

  final String url;
  final LinkKind kind;
  final String? title;
  final String? site;
  final String? uploader;
  final String? thumbnail;
  final double? duration;
  final List<Choice> video;
  final List<Choice> audio;
  final List<Choice> videoOnly;
  final List<Choice> files;
  final List<Choice> images;
  final Choice? page;
  final List<PlaylistEntry> entries;

  /// The list goes on: only the first part was read.
  final bool more;
  final Issue? issue;

  /// What the site or the network said, for "copy details".
  final String? detail;
  final bool isLive;

  /// Everything on offer, for picking a codec, frame rate or language.
  final MediaFormats? formats;
  final List<Subtitle> subtitles;
  final List<Chapter> chapters;
  final String? id;
  final String? artist;
  final String? track;
  final String? album;

  /// As the site gives it: 20261222.
  final String? date;

  bool get hasMedia =>
      video.isNotEmpty || audio.isNotEmpty || videoOnly.isNotEmpty;

  /// Every choice, for re-matching a stored download by key.
  Iterable<Choice> get allChoices sync* {
    yield* video;
    yield* audio;
    yield* videoOnly;
    yield* files;
    yield* images;
    if (page != null) yield page!;
  }

  LinkResult copyWith({
    List<Choice>? files,
    List<Choice>? images,
    Choice? page,
    Issue? issue,
    String? thumbnail,
    String? title,
  }) => LinkResult(
    url: url,
    kind: kind,
    title: title ?? this.title,
    site: site,
    uploader: uploader,
    thumbnail: thumbnail ?? this.thumbnail,
    duration: duration,
    video: video,
    audio: audio,
    videoOnly: videoOnly,
    files: files ?? this.files,
    images: images ?? this.images,
    page: page ?? this.page,
    entries: entries,
    more: more,
    issue: issue ?? this.issue,
    detail: detail,
    isLive: isLive,
    formats: formats,
    subtitles: subtitles,
    chapters: chapters,
    id: id,
    artist: artist,
    track: track,
    album: album,
    date: date,
  );
}
