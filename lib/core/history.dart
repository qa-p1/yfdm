import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'store.dart';

class HistoryEntry {
  HistoryEntry({
    required this.url,
    required this.title,
    required this.kind,
    required this.at,
    this.site,
    this.thumbnail,
    this.size = 0,
    this.key,
  });
  final String url;
  final String title;
  final ChoiceKind kind;
  final DateTime at;
  final String? site;
  final String? thumbnail;
  final int size;
  final String? key;

  /// Entries never change, so they are only encoded once.
  late final String json = jsonEncode(toJson());

  Map<String, Object?> toJson() => {
    'url': url,
    'title': title,
    'kind': kind.name,
    'at': at.toIso8601String(),
    'site': site,
    'thumb': thumbnail,
    'size': size,
    'key': key,
  };

  factory HistoryEntry.fromJson(Map<String, Object?> j) => HistoryEntry(
    url: '${j['url']}',
    title: '${j['title']}',
    kind: ChoiceKind.values.asNameMap()[j['kind']] ?? ChoiceKind.file,
    at: DateTime.tryParse('${j['at']}') ?? DateTime(2000),
    site: j['site'] as String?,
    thumbnail: j['thumb'] as String?,
    size: (j['size'] as num?)?.toInt() ?? 0,
    key: j['key'] as String?,
  );
}

/// Everything ever finished, also after it left the library.
class History extends ChangeNotifier {
  History(File file) : _store = JsonFile(file);
  final JsonFile _store;
  static const _max = 10000;

  /// Newest first.
  final List<HistoryEntry> entries = [];

  /// Made when first asked for: ten thousand links take a moment to compare.
  Set<String>? _seen;

  static String _id(String url, ChoiceKind kind) =>
      '${kind == ChoiceKind.audio} ${sameLink(url)}';

  Future<void> load() async {
    final j = await _store.read();
    if (j is List) replace(j);
  }

  void replace(List<Object?> list) {
    entries
      ..clear()
      ..addAll(list.map((e) => HistoryEntry.fromJson((e as Map).cast())));
    _index();
    notifyListeners();
  }

  /// Entries from a backup, next to the ones already here.
  void merge(List<Object?> list) {
    final have = {for (final e in entries) '${e.url} ${e.at}'};
    entries
      ..addAll(
        list
            .map((e) => HistoryEntry.fromJson((e as Map).cast()))
            .where((e) => !have.contains('${e.url} ${e.at}')),
      )
      ..sort((a, b) => b.at.compareTo(a.at));
    _index();
    _save();
  }

  void _index() => _seen = null;

  void add(HistoryEntry e) {
    entries.insert(0, e);
    if (entries.length > _max) {
      entries.removeLast();
      _index();
    }
    _seen?.add(_id(e.url, e.kind));
    _save();
  }

  bool has(String url, ChoiceKind kind) => (_seen ??= {
    for (final e in entries) _id(e.url, e.kind),
  }).contains(_id(url, kind));

  void remove(HistoryEntry e) {
    entries.remove(e);
    _index();
    _save();
  }

  void clear() {
    entries.clear();
    _index();
    _save();
  }

  List<Object?> export() => entries.map((e) => e.toJson()).toList();
  Future<void> flush() => _store.flush();

  void _save() {
    _store.writeText(() => '[${entries.map((e) => e.json).join(',')}]');
    notifyListeners();
  }
}

/// Two addresses of the same thing look alike: no tracking words, no `www.`,
/// and one form for YouTube's many.
String sameLink(String url) {
  // The same few links are compared over and over.
  final known = _sameLinks[url];
  if (known != null) return known;
  if (_sameLinks.length > 20000) _sameLinks.clear();
  return _sameLinks[url] = _sameLink(url);
}

final _sameLinks = <String, String>{};
final _wwwHost = RegExp(r'^(www|m|music)\.');
final _shortVideo = RegExp(r'^/(shorts|live|embed)/([\w-]+)');

String _sameLink(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url;
  var host = u.host.toLowerCase().replaceFirst(_wwwHost, '');
  final q = Map.of(u.queryParameters)
    ..removeWhere(
      (k, _) =>
          k.startsWith('utm_') ||
          const {
            'si',
            'feature',
            'fbclid',
            'igsh',
            'igshid',
            'gclid',
            'pp',
            't',
            'index',
          }.contains(k),
    );
  var path = u.path;
  if (host == 'youtu.be') {
    host = 'youtube.com';
    q['v'] = path.replaceFirst('/', '');
    path = '/watch';
  }
  if (host == 'youtube.com') {
    final short = _shortVideo.firstMatch(path);
    if (short != null) {
      path = '/watch';
      q['v'] = short[2]!;
    }
    if (path == '/watch') q.removeWhere((k, _) => k != 'v');
  }
  if (path.endsWith('/')) path = path.substring(0, path.length - 1);
  final keys = q.keys.toList()..sort();
  return '$host$path?${keys.map((k) => '$k=${q[k]}').join('&')}';
}
