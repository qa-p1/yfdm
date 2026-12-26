import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'downloads.dart';
import 'history.dart' show sameLink;
import 'models.dart';
import 'recipe.dart';
import 'store.dart';

/// A channel or playlist whose new items are downloaded by themselves.
class Follow {
  Follow({
    required this.url,
    required this.title,
    required this.kind,
    required this.key,
    required this.recipe,
    this.site,
    this.thumbnail,
    this.checked,
    this.paused = false,
    this.error,
    this.got = 0,
    Set<String>? seen,
  }) : seen = seen ?? {};

  final String url;
  String title;
  String? site;
  String? thumbnail;
  ChoiceKind kind;
  String key;
  Recipe recipe;
  DateTime? checked;
  bool paused;

  /// Why the last look failed.
  String? error;

  /// How many new items it has brought in.
  int got;

  /// Items that were there before, or are downloaded.
  final Set<String> seen;
  bool checking = false;

  Map<String, Object?> toJson() => {
    'url': url,
    'title': title,
    'site': site,
    'thumb': thumbnail,
    'kind': kind.name,
    'key': key,
    'recipe': recipe.toJson(),
    'checked': checked?.toIso8601String(),
    'paused': paused,
    'got': got,
    'seen': seen.toList(),
  };

  factory Follow.fromJson(Map<String, Object?> j) => Follow(
    url: '${j['url']}',
    title: '${j['title']}',
    site: j['site'] as String?,
    thumbnail: j['thumb'] as String?,
    kind: ChoiceKind.values.asNameMap()[j['kind']] ?? ChoiceKind.video,
    key: '${j['key']}',
    recipe: Recipe.fromJson((j['recipe'] as Map? ?? {}).cast()),
    checked: DateTime.tryParse('${j['checked']}'),
    paused: j['paused'] == true,
    got: (j['got'] as num?)?.toInt() ?? 0,
    seen: (j['seen'] as List? ?? []).cast<String>().toSet(),
  );
}

class Follows extends ChangeNotifier {
  Follows(File file, this.downloads) : _store = JsonFile(file);
  final JsonFile _store;
  final Downloads downloads;
  final List<Follow> list = [];
  Timer? _timer;

  Future<void> load() async {
    final j = await _store.read();
    if (j is List) merge(j);
  }

  /// Look now for what is due, and keep looking while the app is open.
  void start() {
    checkDue();
    _timer ??= Timer.periodic(const Duration(minutes: 10), (_) => checkDue());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void merge(List<Object?> j) {
    for (final e in j) {
      final f = Follow.fromJson((e as Map).cast());
      if (!isFollowed(f.url)) list.add(f);
    }
    _changed();
  }

  List<Object?> export() => list.map((f) => f.toJson()).toList();
  Future<void> flush() => _store.flush();

  void _changed() {
    _store.write(export);
    notifyListeners();
  }

  bool isFollowed(String url) =>
      list.any((f) => sameLink(f.url) == sameLink(url));

  /// Follow what [r] shows. What is there now counts as seen.
  Follow add(LinkResult r, {ChoiceKind? kind, String? key, Recipe? recipe}) {
    final s = downloads.settings;
    final f = Follow(
      url: followUrl(r.url),
      title: r.title ?? r.uploader ?? r.url,
      site: r.site,
      thumbnail: r.thumbnail ?? r.entries.firstOrNull?.thumbnail,
      kind: kind ?? s.defaultKind,
      key: key ?? s.defaultKey,
      recipe: recipe ?? s.recipe,
      checked: DateTime.now(),
      seen: {for (final e in r.entries) sameLink(e.url)},
    );
    list.insert(0, f);
    _changed();
    return f;
  }

  void remove(Follow f) {
    list.remove(f);
    _changed();
  }

  void change(Follow f, void Function(Follow f) edit) {
    edit(f);
    _changed();
  }

  Future<void> checkDue() async {
    final now = DateTime.now();
    final every = Duration(hours: downloads.settings.followHours);
    if (downloads.hold == Hold.offline) return;
    await _checkEach([
      for (final f in list)
        if (!f.paused &&
            (f.checked == null || now.difference(f.checked!) >= every))
          f,
    ]);
  }

  Future<void> checkAll() => _checkEach([
    for (final f in list)
      if (!f.paused) f,
  ]);

  /// Three at a time: quick, and still polite to the site.
  Future<void> _checkEach(List<Follow> due) async {
    final left = due.iterator;
    Future<void> lane() async {
      while (left.moveNext()) {
        await check(left.current);
      }
    }

    await Future.wait([lane(), lane(), lane()]);
  }

  /// Returns how many new items were queued.
  Future<int> check(Follow f) async {
    if (f.checking) return 0;
    f.checking = true;
    notifyListeners();
    var n = 0;
    try {
      final r = await downloads.resolver.resolve(f.url, limit: 50, fresh: true);
      if (r.kind != LinkKind.playlist) {
        f.error = r.issue?.name ?? 'nothingFound';
      } else {
        f.error = null;
        final fresh = [
          for (final e in r.entries)
            if (!f.seen.contains(sameLink(e.url))) e,
        ];
        n = downloads.addLinks(
          fresh,
          kind: f.kind,
          key: f.key,
          recipe: f.recipe,
          playlist: f.title,
          site: f.site ?? r.site,
          skipKnown: true,
        );
        f
          ..got += n
          ..thumbnail ??= r.thumbnail ?? r.entries.firstOrNull?.thumbnail
          ..seen.addAll(fresh.map((e) => sameLink(e.url)));
      }
      f.checked = DateTime.now();
    } catch (_) {
      f.error = 'unreachable';
    } finally {
      f.checking = false;
      _changed();
    }
    return n;
  }
}

/// A YouTube channel's front page is a mix of shelves; its videos tab is the
/// plain list, newest first.
String followUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.host.endsWith('youtube.com')) return url;
  final path = u.path.endsWith('/')
      ? u.path.substring(0, u.path.length - 1)
      : u.path;
  return RegExp(r'^/(@[^/]+|(channel|c|user)/[^/]+)(/featured)?$')
          .hasMatch(path)
      ? 'https://www.youtube.com${path.replaceFirst('/featured', '')}/videos'
      : url;
}
