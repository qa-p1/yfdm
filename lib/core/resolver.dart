/// Figures out what any link is and what can be saved from it. Every link
/// ends in something useful: media qualities, the file itself, what the page
/// holds, or at the very least the page.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../src/rust/api/engine.dart' as rust;
import '../src/rust/api/types.dart' as rt;
import 'engine.dart';
import 'extractor.dart';
import 'models.dart';
import 'options.dart';

/// Words to look for on YouTube, written as a link the extractor knows.
String searchFor(String words, [int most = 20]) =>
    'ytsearch$most:${words.trim()}';

/// The words again, or null when [url] is no search.
String? searchedWords(String url) =>
    RegExp(r'^ytsearch\d+:(.+)$', dotAll: true).firstMatch(url)?[1];

/// Words rather than a link: "node.js course", but not "example.com/a b".
bool isSearch(String text) {
  final t = text.trim();
  if (t.isEmpty || t.contains('://') || extractUrls(t).isNotEmpty) return false;
  return t.contains(RegExp(r'\s')) || extractUrl(t) == null;
}

final _counter = RegExp(r'\[(\d{1,9})-(\d{1,9})\]');

/// "https://a.b/[01-12].jpg" as twelve links. Anything else stays as it is.
List<String> countOut(String link, {int most = 1000}) {
  final m = _counter.firstMatch(link);
  if (m == null) return [link];
  final from = int.parse(m[1]!), to = int.parse(m[2]!);
  if (to < from) return [link];
  final width = m[1]!.startsWith('0') ? m[1]!.length : 0;
  final out = <String>[];
  for (var n = from; n <= to && out.length < most; n++) {
    out.addAll(
      countOut(
        link.replaceRange(m.start, m.end, '$n'.padLeft(width, '0')),
        most: most - out.length,
      ),
    );
  }
  return out;
}

/// Every link in a text or an imported file, each once, in order.
List<String> extractUrls(String text) {
  if (_counter.hasMatch(text)) {
    text = text
        .split(RegExp(r'\s+'))
        .expand((w) => w.contains('/') ? countOut(w) : [w])
        .join('\n');
  }
  final out = <String>{};
  for (final m in RegExp(
    r'''https?://[^\s<>"'`]+''',
    caseSensitive: false,
  ).allMatches(text)) {
    final u = extractUrl(m[0]!);
    if (u != null) out.add(u);
  }
  // A plain list may leave the https:// out.
  for (final line in text.split(RegExp(r'\s+'))) {
    if (line.contains('://') || !line.contains('/')) continue;
    final u = extractUrl(line);
    if (u != null) out.add(u);
  }
  return out.toList();
}

/// Pull the first link out of shared text ("look at this https://…").
String? extractUrl(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final m = RegExp(
    r'''https?://[^\s<>"'`]+''',
    caseSensitive: false,
  ).firstMatch(t);
  String? u = m?.group(0);
  if (u == null) {
    // Bare domains: "youtu.be/xyz", "www.example.com/file.zip"
    final bare = RegExp(
      r'^(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)+(?::\d+)?(?:/\S*)?$',
      caseSensitive: false,
    );
    final first = t.split(RegExp(r'\s+')).first;
    if (bare.hasMatch(first)) u = 'https://$first';
  }
  if (u == null) return null;
  // Trailing punctuation from sentences and markdown.
  while (u!.isNotEmpty && '.,;:!?)]}\'"'.contains(u[u.length - 1])) {
    if (u.endsWith(')') && u.contains('(')) break;
    u = u.substring(0, u.length - 1);
  }
  final parsed = Uri.tryParse(u);
  if (parsed == null ||
      parsed.host.isEmpty ||
      !parsed.host.contains('.') && parsed.host != 'localhost') {
    return null;
  }
  return u;
}

String hostLabel(String url) {
  if (searchedWords(url) != null) return 'YouTube';
  final h = Uri.tryParse(url)?.host ?? url;
  return h.startsWith('www.') ? h.substring(4) : h;
}

Issue issueFor(String code) => switch (code) {
  'login' => Issue.signIn,
  'busy' => Issue.busy,
  'geo' => Issue.region,
  'unavailable' => Issue.gone,
  'protected' => Issue.protected,
  'unsupported' => Issue.nothingFound,
  _ => Issue.unreachable,
};

String _extOf(String url, {String fallback = 'bin'}) {
  final path = Uri.tryParse(url)?.path ?? '';
  final i = path.lastIndexOf('.');
  if (i < 0 || i < path.lastIndexOf('/')) return fallback;
  final e = path.substring(i + 1).toLowerCase();
  return (e.isEmpty || e.length > 5) ? fallback : e;
}

String _nameOf(String url) {
  final segs =
      Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).toList() ?? [];
  return segs.isEmpty ? hostLabel(url) : segs.last;
}

bool isYouTube(String url) => RegExp(
  r'^https?://((www|m|music)\.)?(youtube(-nocookie)?\.com|youtu\.be)/',
  caseSensitive: false,
).hasMatch(url);

class Resolver {
  Resolver({this.useExtractor = true, Engine? engine})
    : engine = engine ?? RustEngine();
  final bool useExtractor;
  final Engine engine;

  final _found =
      <String, ({Future<LinkResult> result, DateTime at, int limit})>{};

  /// Media addresses run out, usually after hours. This is well before that.
  static const _keep = Duration(minutes: 20);

  /// Addresses found before no longer hold: another proxy, a new sign-in.
  void forget() => _found.clear();

  /// [limit] is how much of a list to read. An answer is kept for a while, so
  /// looking at a link and then downloading it asks the site once. [fresh]
  /// asks again, for when the last answer turned out to be no good.
  Future<LinkResult> resolve(
    String url, {
    int depth = 0,
    int? limit,
    bool fresh = false,
  }) async {
    final now = DateTime.now();
    final wanted = limit ?? 0;
    _found.removeWhere((_, f) => now.difference(f.at) > _keep);
    final known = _found[url];
    if (known != null && !fresh) {
      final r = await known.result;
      // A list that was only read in part is no use to whoever wants it all.
      final enough =
          r.kind != LinkKind.playlist || known.limit >= wanted || !r.more;
      if (r.kind != LinkKind.problem && !r.isLive && enough) return r;
    }
    if (_found.length > 200) _found.remove(_found.keys.first);
    final result = look(url, depth: depth, limit: limit, fresh: fresh);
    _found[url] = (result: result, at: now, limit: wanted);
    try {
      return await result;
    } catch (_) {
      if (identical(_found[url]?.result, result)) _found.remove(url);
      rethrow;
    }
  }

  /// The extractor's answer.
  @protected
  Future<Map<String, Object?>> ask(String url, int? limit) =>
      Extractor.instance.probe(url, limit: limit);

  /// The work behind [resolve], without its memory.
  @protected
  Future<LinkResult> look(
    String url, {
    required int depth,
    int? limit,
    bool fresh = false,
  }) async {
    // The page of a video there has nothing the extractor doesn't find, and
    // YouTube counts how often it is asked.
    final rustFuture = searchedWords(url) != null || isYouTube(url)
        ? Future<rt.LinkProbe?>.value()
        : rust
              .linkProbe(url: url)
              .then<rt.LinkProbe?>((v) => v, onError: (_) => null);
    final pyFuture = useExtractor
        ? ask(url, limit).then<Object>((v) => v, onError: (Object e) => e)
        : Future<Object>.value(ExtractorError('offline', 'off'));

    final probe = await rustFuture;
    if (probe != null &&
        probe.kind == rt.LinkKind.file &&
        (probe.status < 400)) {
      return fileResult(probe);
    }
    if (probe != null && probe.kind == rt.LinkKind.stream) {
      return streamResult(probe.finalUrl, title: _nameOf(probe.finalUrl));
    }

    final py = await pyFuture;
    if (py is Map<String, Object?>) {
      switch (py['kind']) {
        case 'playlist':
          return LinkResult(
            url: url,
            kind: LinkKind.playlist,
            title: py['title'] as String?,
            site: siteName(py['site'] as String?) ?? hostLabel(url),
            uploader: py['uploader'] as String?,
            thumbnail: py['thumbnail'] as String? ?? probe?.thumbnail,
            entries: (py['entries'] as List? ?? [])
                .map((e) => (e as Map).cast<String, Object?>())
                .map(
                  (e) => PlaylistEntry(
                    title: '${e['title']}',
                    url: '${e['url']}',
                    thumbnail: e['thumbnail'] as String?,
                    duration: (e['duration'] as num?)?.toDouble(),
                    uploader: e['uploader'] as String?,
                  ),
                )
                .toList(),
            more: py['more'] == true,
          );
        case 'redirect':
          // Not through [resolve]: a link that leads back to itself would wait
          // for its own answer.
          if (depth < 3) {
            return look(
              '${py['target']}',
              depth: depth + 1,
              limit: limit,
              fresh: fresh,
            );
          }
        case 'media':
          final r = buildMediaResult(py);
          if (r.hasMedia) {
            return probe == null ? r : _withPageExtras(r, probe);
          }
      }
    }

    final code = py is ExtractorError ? py.code : 'unsupported';
    final detail = py is ExtractorError && py.message.isNotEmpty
        ? py.message
        : null;
    if (probe != null && probe.status >= 400) {
      final issue = switch (probe.status) {
        401 || 403 => code == 'unsupported' ? Issue.signIn : issueFor(code),
        404 || 410 => Issue.gone,
        451 => Issue.region,
        _ => issueFor(code == 'unsupported' ? 'network' : code),
      };
      return LinkResult(
        url: url,
        kind: LinkKind.problem,
        issue: issue,
        detail: ['HTTP ${probe.status}', ?detail].join(', '),
      );
    }
    if (probe == null) {
      return LinkResult(
        url: url,
        kind: LinkKind.problem,
        issue: issueFor(code == 'unsupported' ? 'network' : code),
        detail: detail,
      );
    }
    return await pageResult(
      probe,
      issue: code == 'unsupported' ? null : issueFor(code),
      detail: detail,
    );
  }

  LinkResult fileResult(rt.LinkProbe p) {
    final name = p.fileName ?? _nameOf(p.finalUrl);
    final dot = name.lastIndexOf('.');
    final ext = dot > 0
        ? name.substring(dot + 1).toLowerCase()
        : _extOf(p.finalUrl);
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final size = p.size?.toInt();
    final choice = Choice(
      key: 'file',
      kind: ChoiceKind.file,
      label: name,
      detail: ext.toUpperCase(),
      size: size,
      url: p.finalUrl,
      name: stem,
      plan: EnginePlan(
        parts: [
          PartData(
            kind: PartKindData.http,
            url: p.finalUrl,
            ext: ext,
            sizeHint: size,
          ),
        ],
        ext: ext,
      ),
    );
    return LinkResult(
      url: p.finalUrl,
      kind: LinkKind.file,
      title: name,
      site: hostLabel(p.finalUrl),
      files: [choice],
    );
  }

  Future<LinkResult> streamResult(
    String url, {
    String? title,
    String? thumbnail,
    Map<String, String> headers = const {},
  }) async {
    final list = [for (final e in headers.entries) (e.key, e.value)];
    var variants = const <rt.StreamVariant>[];
    try {
      variants = await rust.streamVariants(url: url, headers: list);
    } catch (_) {
      // Still worth offering: the download itself says what is wrong.
    }
    final live = await _isLive(variants.isEmpty ? url : variants.first.url);
    PartData part(String u, PartRole role) => PartData(
      kind: PartKindData.hls,
      url: u,
      headers: headers,
      ext: 'ts',
      role: role,
      live: live,
    );
    final choices = <Choice>[];
    final seen = <int>{};
    for (final v in variants) {
      final h = v.height?.toInt();
      final rung = h == null ? null : rungFor(h);
      if (rung != null && !seen.add(rung)) continue;
      final sound = v.audioUrl;
      choices.add(
        Choice(
          key: rung == null ? 's:${v.bandwidth}' : 'v:$rung',
          kind: ChoiceKind.video,
          label: rung == null
              ? '${(v.bandwidth.toInt() / 1000).round()} kbps'
              : qualityLabel(rung),
          detail: live ? 'Live' : 'Stream',
          height: rung,
          plan: EnginePlan(
            parts: [
              part(v.url, sound == null ? PartRole.main : PartRole.video),
              if (sound != null) part(sound, PartRole.audio),
            ],
            mux: sound != null,
            ext: 'mp4',
          ),
        ),
      );
    }
    choices.sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
    if (choices.isEmpty) {
      choices.add(
        Choice(
          key: 'v:best',
          kind: ChoiceKind.video,
          label: 'Best',
          detail: live ? 'Live' : 'Stream',
          plan: EnginePlan(parts: [part(url, PartRole.main)], ext: 'mp4'),
        ),
      );
    }
    // Sound alone comes from the smallest stream.
    final low = (choices.last.plan as EnginePlan).parts;
    return LinkResult(
      url: url,
      kind: LinkKind.media,
      title: title,
      thumbnail: thumbnail,
      site: hostLabel(url),
      isLive: live,
      video: choices,
      audio: [
        Choice(
          key: 'a:best',
          kind: ChoiceKind.audio,
          label: 'Best audio',
          detail: low.length > 1 ? 'Stream' : 'Taken from the video',
          plan: EnginePlan(
            parts: [low.last.as(role: PartRole.main)],
            ext: 'm4a',
          ),
        ),
      ],
    );
  }

  /// Something [page] was playing in yfdm's browser.
  Future<LinkResult> spotted(
    String url, {
    required String page,
    String? title,
  }) async {
    final headers = {'Referer': page};
    final ext = _extOf(url, fallback: 'mp4');
    if (ext == 'm3u8') return streamResult(url, title: title, headers: headers);
    final sound = const {
      'mp3',
      'm4a',
      'aac',
      'ogg',
      'opus',
      'flac',
      'wav',
    }.contains(ext);
    final c = Choice(
      key: 'm:1',
      kind: sound ? ChoiceKind.audio : ChoiceKind.video,
      label: sound ? 'Audio' : 'Video',
      detail: ext.toUpperCase(),
      url: url,
      plan: EnginePlan(
        parts: [
          PartData(
            kind: PartKindData.http,
            url: url,
            ext: ext,
            headers: headers,
          ),
        ],
        ext: ext,
      ),
    );
    return LinkResult(
      url: url,
      kind: LinkKind.media,
      title: title ?? _nameOf(url),
      site: hostLabel(page),
      video: sound ? const [] : [c],
      audio: sound ? [c] : const [],
    );
  }

  /// A playlist that doesn't say where it ends is still going on.
  Future<bool> _isLive(String url) async {
    try {
      final t = utf8.decode(
        await engine.get(url, max: 8 << 20),
        allowMalformed: true,
      );
      return t.contains('#EXTINF') && !t.contains('#EXT-X-ENDLIST');
    } catch (_) {
      return false;
    }
  }

  LinkResult _withPageExtras(LinkResult r, rt.LinkProbe p) {
    final extras = pageChoices(p);
    return r.copyWith(
      images: extras.images,
      files: extras.files,
      page: extras.page,
      thumbnail: r.thumbnail ?? p.thumbnail,
    );
  }

  Future<LinkResult> pageResult(
    rt.LinkProbe p, {
    Issue? issue,
    String? detail,
  }) async {
    final extras = pageChoices(p);
    final video = <Choice>[];
    final audio = <Choice>[];
    var i = 0;
    for (final m in p.media) {
      i++;
      if (m.kind == 'stream') {
        final s = await streamResult(
          m.url,
          title: p.title,
          thumbnail: p.thumbnail,
          headers: {'Referer': p.finalUrl},
        );
        for (final c in s.video) {
          video.add(
            Choice(
              key: '${c.key}#$i',
              kind: c.kind,
              label: c.label,
              detail: c.detail,
              height: c.height,
              plan: c.plan,
            ),
          );
        }
        continue;
      }
      final ext = _extOf(m.url, fallback: m.kind == 'audio' ? 'mp3' : 'mp4');
      final c = Choice(
        key: 'm:$i',
        kind: m.kind == 'audio' ? ChoiceKind.audio : ChoiceKind.video,
        label: p.media.length == 1
            ? (m.kind == 'audio' ? 'Audio' : 'Video')
            : _nameOf(m.url),
        detail: ext.toUpperCase(),
        url: m.url,
        plan: EnginePlan(
          parts: [
            PartData(
              kind: PartKindData.http,
              url: m.url,
              ext: ext,
              headers: {'Referer': p.finalUrl},
            ),
          ],
          ext: ext,
        ),
      );
      (m.kind == 'audio' ? audio : video).add(c);
    }
    final hasMedia = video.isNotEmpty || audio.isNotEmpty;
    return LinkResult(
      url: p.finalUrl,
      kind: hasMedia ? LinkKind.media : LinkKind.page,
      title: p.title ?? hostLabel(p.finalUrl),
      site: p.siteName ?? hostLabel(p.finalUrl),
      thumbnail: p.thumbnail,
      video: video,
      audio: audio,
      images: extras.images,
      files: extras.files,
      page: extras.page,
      issue: hasMedia ? null : issue,
      detail: hasMedia ? null : detail,
    );
  }

  ({List<Choice> images, List<Choice> files, Choice page}) pageChoices(
    rt.LinkProbe p,
  ) {
    final images = <Choice>[];
    var n = 0;
    for (final u in p.images) {
      n++;
      final ext = _extOf(u, fallback: 'jpg');
      images.add(
        Choice(
          key: 'img:$n',
          kind: ChoiceKind.image,
          label: _nameOf(u),
          detail: ext.toUpperCase(),
          url: u,
          name: '${p.title ?? hostLabel(p.finalUrl)} $n',
          plan: EnginePlan(
            parts: [
              PartData(
                kind: PartKindData.http,
                url: u,
                ext: ext,
                headers: {'Referer': p.finalUrl},
              ),
            ],
            ext: ext,
          ),
        ),
      );
    }
    final files = p.files.map((f) {
      final ext = f.ext.isEmpty ? 'bin' : f.ext;
      final dot = f.name.lastIndexOf('.');
      return Choice(
        key: 'f:${f.url}',
        kind: ChoiceKind.file,
        label: f.name,
        detail: ext.toUpperCase(),
        url: f.url,
        name: dot > 0 ? f.name.substring(0, dot) : f.name,
        plan: EnginePlan(
          parts: [
            PartData(
              kind: PartKindData.http,
              url: f.url,
              ext: ext,
              headers: {'Referer': p.finalUrl},
            ),
          ],
          ext: ext,
        ),
      );
    }).toList();
    final page = Choice(
      key: 'page',
      kind: ChoiceKind.page,
      label: 'Save page',
      detail: 'With its pictures, in one file',
      url: p.finalUrl,
      name: p.title ?? hostLabel(p.finalUrl),
      plan: PagePlan(url: p.finalUrl),
    );
    return (images: images, files: files, page: page);
  }
}
