/// What the screens say about downloads and problems, in plain words.
library;

import 'package:path/path.dart' as p;

import '../core/downloads.dart';
import '../core/models.dart';
import 'fmt.dart' as fmt;

/// One line for a problem and what to do about it.
String problem(String? kind) => switch (kind) {
  'login' || 'signIn' => 'This needs a sign-in',
  'busy' => 'YouTube turned yfdm away for now',
  'geo' || 'region' => 'Not available in your country',
  'unavailable' || 'gone' => 'It was removed or is private',
  'protected' => 'It is copy-protected and can\'t be saved',
  'unsupported' || 'nothingFound' => 'Nothing to download was found there',
  'expired' => 'The link expired. Try again for a fresh one',
  'disk' => 'Not enough free space',
  'permission' => 'yfdm can\'t write to that folder',
  'missing' => 'The original file is gone',
  'finish' || 'merge' => 'The file couldn\'t be put together',
  'http' => 'The site refused the download',
  'timeout' => 'The site took too long to answer',
  'offline' => 'The extractor isn\'t running. Restart yfdm',
  _ => 'The connection was lost',
};

/// Longer help for the sheet of a failed link.
String problemHelp(Issue i) => switch (i) {
  Issue.signIn => 'The site only shows this to people who are signed in. Sign in and yfdm tries again.',
  Issue.busy => 'YouTube does this now and then, and it passes. Try again in a moment, or switch between Wi-Fi and mobile data.',
  Issue.region =>
    'The site blocks your country. A proxy in Settings, Network may help.',
  Issue.gone => 'The site says it was removed, or only some people can see it.',
  Issue.unreachable => 'Check your connection, then try again.',
  Issue.nothingFound => 'yfdm found no video, music or files on this page.',
  Issue.protected => 'Services like Netflix and Spotify lock their files. yfdm doesn\'t break locks.',
};

String issueTitle(Issue i) => switch (i) {
  Issue.signIn => 'Sign in to see this',
  Issue.busy => 'YouTube turned yfdm away',
  Issue.region => 'Not available in your country',
  Issue.gone => 'It isn\'t there any more',
  Issue.unreachable => 'The site can\'t be reached',
  Issue.nothingFound => 'Nothing to download here',
  Issue.protected => 'Copy-protected',
};

String holdText(Hold h) => switch (h) {
  Hold.paused => 'Everything is paused',
  Hold.offline => 'Waiting for a connection',
  Hold.wifi => 'Waiting for Wi-Fi',
  Hold.schedule => 'Waiting for the scheduled time',
};

String clock(int minutes) =>
    '${'${minutes ~/ 60}'.padLeft(2, '0')}:${'${minutes % 60}'.padLeft(2, '0')}';

/// The line under a title in the list.
String status(DownloadItem i, Hold? hold) {
  final kind = i.label;
  switch (i.state) {
    case ItemState.queued:
      if (i.isRetrying) return '${problem(i.errorKind)}. Trying again soon';
      return hold != null && !i.force ? holdText(hold) : 'Waiting, $kind';
    case ItemState.preparing:
      return 'Getting the link ready';
    case ItemState.running:
      if (i.isLive) {
        return [
          'Recording',
          fmt.bytes(i.done),
          fmt.speed(i.speed),
        ].where((s) => s.isNotEmpty).join(', ');
      }
      final size = i.total > 0
          ? '${fmt.bytes(i.done)} of ${fmt.bytes(i.total)}'
          : fmt.bytes(i.done);
      // The end is cut off on narrow screens, so what changes comes first.
      return [
        fmt.speed(i.speed),
        fmt.eta(i.done, i.total, i.speed),
        size,
      ].where((s) => s.isNotEmpty).join(', ');
    case ItemState.finishing:
      return 'Finishing the file';
    case ItemState.paused:
      return i.done > 0 && i.total > 0
          ? 'Paused at ${fmt.bytes(i.done)} of ${fmt.bytes(i.total)}'
          : 'Paused';
    case ItemState.failed:
      return problem(i.errorKind);
    case ItemState.done:
      final ext =
          i.files.length > 1 && i.files.map(p.extension).toSet().length == 1
          ? '${i.files.length} files'
          : p
                .extension(i.files.firstOrNull ?? '')
                .replaceFirst('.', '')
                .toUpperCase();
      final quality =
          i.kind == ChoiceKind.video || i.kind == ChoiceKind.videoOnly
          ? '$kind '
          : '';
      return [
        '$quality$ext'.trim(),
        fmt.bytes(i.done),
      ].where((s) => s.isNotEmpty).join(', ');
  }
}

String ago(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24)
    return d.inHours == 1 ? '1 hour ago' : '${d.inHours} hours ago';
  if (d.inDays < 14)
    return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
  return '${t.year}-${'${t.month}'.padLeft(2, '0')}-${'${t.day}'.padLeft(2, '0')}';
}

String count(int n, String one, [String? many]) =>
    n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';
