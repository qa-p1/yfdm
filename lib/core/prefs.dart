import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// The handful of settings yfdm keeps.
class Prefs extends ChangeNotifier {
  Prefs(this.file);
  final File file;
  ThemeMode themeMode = ThemeMode.system;
  String? downloadDir;

  Future<void> load() async {
    try {
      final j = jsonDecode(await file.readAsString()) as Map;
      themeMode = ThemeMode.values.byName(j['theme'] as String? ?? 'system');
      downloadDir = j['dir'] as String?;
    } catch (_) {}
  }

  Future<void> _save() async {
    await file.writeAsString(
      jsonEncode({'theme': themeMode.name, 'dir': downloadDir}),
    );
  }

  void setTheme(ThemeMode m) {
    themeMode = m;
    notifyListeners();
    _save();
  }

  void setDir(String? d) {
    downloadDir = d;
    notifyListeners();
    _save();
  }
}
