import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where finished files go on each platform.
///  - Android: the shared Download/yfdm folder (visible in Files and galleries)
///  - iOS: the app's Documents (visible in the Files app under yfdm)
///  - Desktop: ~/Downloads/yfdm
Future<String> defaultDownloadDir() async {
  if (Platform.isAndroid) {
    for (final candidate in [
      '/storage/emulated/0/Download/yfdm',
      '/sdcard/Download/yfdm',
    ]) {
      try {
        final d = Directory(candidate);
        d.createSync(recursive: true);
        final probe = File(p.join(d.path, '.yfdm-write-test'));
        probe.writeAsStringSync('ok');
        probe.deleteSync();
        return d.path;
      } catch (_) {}
    }
    final ext = await getExternalStorageDirectory();
    final d = Directory(
      p.join(
        (ext ?? await getApplicationDocumentsDirectory()).path,
        'Download',
      ),
    )..createSync(recursive: true);
    return d.path;
  }
  if (Platform.isIOS) {
    return (await getApplicationDocumentsDirectory()).path;
  }
  final dl = await getDownloadsDirectory();
  final home =
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '.';
  final d = Directory(p.join(dl?.path ?? p.join(home, 'Downloads'), 'yfdm'))
    ..createSync(recursive: true);
  return d.path;
}

/// iPhones move the app's folder with every update: the part of [path] after
/// Documents stays, the part before it becomes [documents].
String inDocuments(String path, String documents) {
  const mark = '/Documents';
  final i = path.indexOf('$mark/');
  if (i >= 0) return '$documents${path.substring(i + mark.length)}';
  return path.endsWith(mark) ? documents : path;
}
