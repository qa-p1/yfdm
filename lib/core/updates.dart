/// Looks for a newer yfdm on GitHub and a newer yt-dlp on PyPI.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'engine.dart';
import 'extractor.dart';

const releasesPage = 'https://github.com/qa-p1/yfdm/releases/latest';

/// Is [a] a later version than [b]? "1.2.0" and "2026.12.12" both work.
bool isNewer(String a, String b) {
  List<int> parts(String s) =>
      RegExp(r'\d+')
          .allMatches(s.split('+').first)
          .map((m) => int.parse(m[0]!))
          .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

class AppUpdate {
  const AppUpdate(this.version, this.page, this.notes);
  final String version;
  final String page;
  final String notes;
}

/// A newer release, or null when this is the latest.
Future<AppUpdate?> findAppUpdate(Engine engine, String current) async {
  final Map j;
  try {
    j = jsonDecode(
      utf8.decode(
        await engine.get(
          'https://api.github.com/repos/qa-p1/yfdm/releases/latest',
        ),
      ),
    ) as Map;
  } catch (e) {
    // No release out yet looks like a missing page.
    if ('$e'.contains('404')) return null;
    rethrow;
  }
  final v = '${j['tag_name']}'.replaceFirst('v', '');
  return isNewer(v, current)
      ? AppUpdate(v, '${j['html_url'] ?? releasesPage}', '${j['body'] ?? ''}')
      : null;
}

class _Wheel {
  _Wheel(this.name, this.url, this.sha);
  final String name;
  final String url;
  final String sha;
}

/// Megabytes of JSON, so it is read off to the side.
Future<Map> _pypi(Engine e, String path) async {
  final body = await e.get('https://pypi.org/pypi/$path/json', max: 32 << 20);
  return Isolate.run(() => jsonDecode(utf8.decode(body)) as Map);
}

_Wheel _wheelOf(Map j) {
  final u = (j['urls'] as List).cast<Map>().firstWhere(
    (u) => '${u['filename']}'.endsWith('-py3-none-any.whl'),
  );
  return _Wheel(
    '${u['filename']}',
    '${u['url']}',
    '${(u['digests'] as Map)['sha256']}',
  );
}

/// Fetches the latest yt-dlp when it is newer than the one in use. Returns its
/// version, or null when there is nothing newer. It takes over at the next
/// start.
Future<String?> updateExtractor(
  Engine engine,
  String appVersion,
  String tempDir,
) async {
  final now = await Extractor.instance.version();
  final main = await _pypi(engine, 'yt-dlp');
  final version = '${(main['info'] as Map)['version']}';
  if (now != null && !isNewer(version, now)) return null;
  // The scripts that solve YouTube's checks must match this exact version.
  final needs = ((main['info'] as Map)['requires_dist'] as List? ?? [])
      .map((r) => RegExp(r'^yt-dlp-ejs==([\w.]+)').firstMatch('$r')?[1])
      .nonNulls
      .firstOrNull;
  final wheels = [
    _wheelOf(main),
    _wheelOf(
      await _pypi(engine, needs == null ? 'yt-dlp-ejs' : 'yt-dlp-ejs/$needs'),
    ),
  ];
  final dir = Directory(p.join(tempDir, 'yt-dlp-$version'))
    ..createSync(recursive: true);
  try {
    final paths = await Future.wait([
      for (final w in wheels)
        () async {
          final body = await engine.get(w.url, max: 64 << 20);
          if (await Isolate.run(() => '${sha256.convert(body)}') != w.sha) {
            throw StateError('${w.name} arrived damaged');
          }
          final f = File(p.join(dir.path, p.basename(w.name)));
          await f.writeAsBytes(body);
          return f.path;
        }(),
    ]);
    await Extractor.instance.installUpdate(version, paths, appVersion);
    return version;
  } finally {
    dir.deleteSync(recursive: true);
  }
}
