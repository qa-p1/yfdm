import 'package:material_ui/material_ui.dart';

import '../core/downloads.dart';
import '../core/prefs.dart';
import '../core/resolver.dart';
import '../ui/home.dart';
import 'theme.dart';

class YfdmApp extends StatelessWidget {
  const YfdmApp({
    super.key,
    required this.downloads,
    required this.prefs,
    required this.resolver,
  });
  final Downloads downloads;
  final Prefs prefs;
  final Resolver resolver;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => MaterialApp(
        title: 'yfdm',
        debugShowCheckedModeBanner: false,
        themeMode: prefs.themeMode,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: Home(downloads: downloads, prefs: prefs, resolver: resolver),
      ),
    );
  }
}
