import 'package:material_ui/material_ui.dart';

import '../core/cookies.dart';
import '../core/downloads.dart';
import '../core/engine.dart';
import '../core/follows.dart';
import '../core/history.dart';
import '../core/resolver.dart';
import '../core/settings.dart';

/// Everything the screens talk to.
class YfdmCore {
  YfdmCore({
    required this.settings,
    required this.history,
    required this.downloads,
    required this.follows,
    required this.signIns,
    required this.version,
    required this.supportDir,
  });
  final Settings settings;
  final History history;
  final Downloads downloads;
  final Follows follows;
  final SignIns signIns;
  final String version;
  final String supportDir;

  Resolver get resolver => downloads.resolver;
  Engine get engine => downloads.engine;
}

class CoreScope extends InheritedWidget {
  const CoreScope({super.key, required this.core, required super.child});
  final YfdmCore core;

  @override
  bool updateShouldNotify(CoreScope old) => old.core != core;
}

extension CoreOf on BuildContext {
  YfdmCore get core => getInheritedWidgetOfExactType<CoreScope>()!.core;
}
