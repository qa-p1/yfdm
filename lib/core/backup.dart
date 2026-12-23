/// Settings, followed lists and history in one file. Sign-ins are left out on
/// purpose: they open accounts.
library;

import 'dart:convert';

import 'follows.dart';
import 'history.dart';
import 'settings.dart';

String makeBackup(Settings s, Follows f, History h, String version) =>
    const JsonEncoder.withIndent(' ').convert({
      'app': 'yfdm',
      'version': version,
      'made': DateTime.now().toIso8601String(),
      'settings': s.export(),
      'follows': f.export(),
      'history': h.export(),
    });

/// Returns false when the file is not a yfdm backup. What is here stays;
/// settings take the backup's values.
bool restoreBackup(String text, Settings s, Follows f, History h) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    return false;
  }
  if (j is! Map || j['app'] != 'yfdm') return false;
  s.import((j['settings'] as Map? ?? {}).cast());
  f.merge(j['follows'] as List? ?? []);
  h.merge(j['history'] as List? ?? []);
  return true;
}
