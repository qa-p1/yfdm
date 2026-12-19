import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'core/background.dart';
import 'core/cookies.dart';
import 'core/downloads.dart';
import 'core/extractor.dart';
import 'core/intake.dart';
import 'core/paths.dart';
import 'core/prefs.dart';
import 'core/resolver.dart';
import 'core/self_test.dart';
import 'src/rust/api/engine.dart' as rust;
import 'src/rust/frb_generated.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final support = await getApplicationSupportDirectory();
  await rust.engineInit(dataDir: p.join(support.path, 'engine'));

  // The extractor warms up in the background; links that arrive first wait for it.
  Extractor.instance.start(support.path).catchError((Object e) {
    debugPrint('extractor failed to start: $e');
  });

  final prefs = Prefs(File(p.join(support.path, 'prefs.json')));
  await prefs.load();
  final signIns = SignIns.instance = SignIns(
    File(p.join(support.path, 'sign-ins.txt')),
  )..browser = prefs.browser;
  Extractor.instance
    ..cookieFile = signIns.cookieFile
    ..browser = prefs.browser;
  final dir = prefs.downloadDir ?? await defaultDownloadDir();
  final downloads = Downloads(
    storeFile: File(p.join(support.path, 'downloads.json')),
    downloadDir: dir,
  );
  await downloads.load();
  Background(downloads).start();
  await Intake.instance.start();
  // `yfdm <link>` from a terminal or a browser's "open with".
  for (final a in args) {
    Intake.instance.push(a);
  }

  final selfTest = Platform.environment['YFDM_SELFTEST'];
  if (selfTest != null) {
    unawaited(runSelfTest(selfTest, support.path));
  }

  runApp(YfdmApp(downloads: downloads, prefs: prefs, resolver: Resolver()));
}
