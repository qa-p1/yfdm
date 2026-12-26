import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import 'app/app.dart';
import 'app/core.dart';
import 'core/cookies.dart';
import 'core/downloads.dart';
import 'core/engine.dart';
import 'core/extractor.dart';
import 'core/follows.dart';
import 'core/history.dart';
import 'core/intake.dart';
import 'core/media_tool.dart';
import 'core/paths.dart';
import 'core/self_test.dart';
import 'core/settings.dart';
import 'core/updates.dart';
import 'platform/background.dart';
import 'platform/desktop.dart';
import 'platform/linux_links.dart';
import 'platform/network.dart';
import 'platform/notices.dart';
import 'platform/power.dart';
import 'platform/single.dart';
import 'platform/stills.dart';
import 'src/rust/api/engine.dart' as rust;
import 'src/rust/frb_generated.dart';
import 'ui/count_down.dart';
import 'ui/files.dart';
import 'ui/pictures.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final selfTest = Platform.environment['YFDM_SELFTEST'];
  final links = args.where((a) => !a.startsWith('--')).toList();

  // Two copies would write the same files. The second one hands over and quits.
  SingleCopy? single;
  if (Desktop.supported && selfTest == null) {
    single = await SingleCopy.claim(support.path, links);
    if (single == null) exit(0);
  }

  // None of these needs another, so they all start now.
  final settings = Settings(File(p.join(support.path, 'prefs.json')));
  final history = History(File(p.join(support.path, 'history.json')));
  final info = PackageInfo.fromPlatform();
  final usualDir = defaultDownloadDir();
  final documentsDir = Platform.isIOS
      ? getApplicationDocumentsDirectory()
      : null;
  await Future.wait<void>([
    RustLib.init().then(
      (_) => rust.engineInit(dataDir: p.join(support.path, 'engine')),
    ),
    settings.load(),
    history.load(),
    info,
    usualDir,
    ?documentsDir,
  ]);
  final version = (await info).version;
  final signIns = SignIns.instance = SignIns(
    File(p.join(support.path, 'sign-ins.txt')),
  )..browser = settings.browser;
  Extractor.instance
    ..cookieFile = signIns.cookieFile
    ..browser = settings.browser
    ..proxy = settings.proxy.isEmpty ? null : settings.proxy;
  // It warms up on the side; links that arrive first wait for it.
  unawaited(
    Extractor.instance.start(support.path, version: version).catchError((
      Object e,
    ) {
      debugPrint('extractor failed to start: $e');
    }),
  );

  if (selfTest != null) {
    runApp(const SizedBox());
    await runSelfTest(selfTest, support.path);
    return;
  }

  final documents = (await documentsDir)?.path;
  final engine = RustEngine();
  final pictures = Pictures.instance = Pictures(
    p.join((await getApplicationCacheDirectory()).path, 'pictures'),
    (url) => engine.get(url, max: 16 << 20),
  );
  final downloads = Downloads(
    settings: settings,
    history: history,
    engine: engine,
    storeFile: File(p.join(support.path, 'downloads.json')),
    usualDir: await usualDir,
    workDir: p.join(support.path, 'work'),
    sameHome: documents == null ? null : (path) => inDocuments(path, documents),
  );
  final follows = Follows(
    File(p.join(support.path, 'follows.json')),
    downloads,
  );
  final core = YfdmCore(
    settings: settings,
    history: history,
    downloads: downloads,
    follows: follows,
    signIns: signIns,
    version: version,
    supportDir: support.path,
  );

  Desktop? desktop;
  final notices = Notices(
    downloads,
    onOpen: (id) {
      desktop?.show();
      final i = id == null ? null : downloads.byId(id);
      final context = navigatorKey.currentContext;
      if (i != null && i.state == ItemState.done && context != null)
        unawaited(openItem(context, i));
    },
  );
  unawaited(notices.start());
  final stills = Stills(p.join(support.path, 'stills'), BuiltInTool());
  final tell = downloads.onDone;
  downloads.onDone = (i) {
    Background.scan(i.files);
    unawaited(stills.add(i, downloads));
    tell?.call(i);
  };
  await Future.wait([downloads.load(), follows.load()]);
  Background(downloads).start();
  unawaited(watchNetwork(downloads));

  runApp(YfdmApp(core: core));
  links.forEach(Intake.instance.push);
  unawaited(Intake.instance.start());

  Future<void> saveAll() => Future.wait([
    settings.flush(),
    downloads.flush(),
    history.flush(),
    follows.flush(),
  ]);
  AppLifecycleListener(onPause: saveAll, onDetach: saveAll);
  if (Platform.isLinux) unawaited(registerOnLinux());
  if (Desktop.supported) {
    desktop = Desktop(
      settings,
      downloads,
      beforeExit: () async {
        await saveAll();
        await single?.release();
      },
    );
    Power(
      downloads,
      ask: (what) async {
        desktop!.show();
        final context = navigatorKey.currentState?.overlay?.context;
        return context != null && await countDown(context, what);
      },
      quit: desktop.quit,
    ).start();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => desktop!.start(hidden: args.contains(Desktop.hiddenFlag)),
    );
    single?.onArgs = (more) {
      desktop!.show();
      more.forEach(Intake.instance.push);
    };
    var login = settings.startAtLogin;
    settings.addListener(() {
      if (settings.startAtLogin == login) return;
      login = settings.startAtLogin;
      if (!Desktop.openAtLogin(login)) {
        _say('This system doesn\'t let yfdm change that');
        settings.startAtLogin = login = !login;
      }
    });
  }

  // Give the extractor a head start; everything here can wait.
  Timer(const Duration(seconds: 8), () {
    follows.start();
    stills.tidy(downloads);
    unawaited(pictures.tidy());
    unawaited(_lookForUpdates(core));
    Timer.periodic(const Duration(hours: 6), (_) => _lookForUpdates(core));
  });
}

void _say(String text, {String? action, VoidCallback? onAction}) {
  final context = navigatorKey.currentState?.overlay?.context;
  if (context != null)
    showYfToast(context, text, action: action, onAction: onAction);
}

Future<void> _lookForUpdates(YfdmCore core) async {
  final s = core.settings;
  final now = DateTime.now();
  if (!s.checkUpdates ||
      now.difference(s.lastUpdateCheck) < const Duration(days: 1))
    return;
  s.lastUpdateCheck = now;
  try {
    // Sites change all the time, so this one updates by itself.
    await updateExtractor(core.engine, core.version, Directory.systemTemp.path);
    final u = await findAppUpdate(core.engine, core.version);
    if (u != null) {
      _say(
        'yfdm ${u.version} is out',
        action: 'Get it',
        onAction: () =>
            launchUrl(Uri.parse(u.page), mode: LaunchMode.externalApplication),
      );
    }
  } catch (e) {
    debugPrint('update check failed: $e');
  }
}
