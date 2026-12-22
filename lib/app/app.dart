import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../ui/shell.dart';
import 'core.dart';

/// For toasts from outside the screens, such as a finished update.
final navigatorKey = GlobalKey<NavigatorState>();

class YfdmApp extends StatelessWidget {
  const YfdmApp({super.key, required this.core});
  final YfdmCore core;

  @override
  Widget build(BuildContext context) => CoreScope(
    core: core,
    child: ListenableBuilder(
      listenable: core.settings,
      builder: (context, child) => MaterialApp(
        title: 'yfdm',
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        themeMode: core.settings.theme,
        theme: yfTheme(YfBrand.yfdm.light),
        darkTheme: yfTheme(YfBrand.yfdm.dark),
        // The window buttons of a Mac sit on top of the page.
        builder: (context, child) => Platform.isMacOS
            ? MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(padding: const EdgeInsets.only(top: 22)),
                child: child!,
              )
            : child!,
        home: child,
      ),
      child: const AppShell(),
    ),
  );
}
