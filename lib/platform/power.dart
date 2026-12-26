import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/downloads.dart';

/// What the computer does once the last download has finished.
enum Afterwards {
  nothing('Nothing'),
  quit('Quit yfdm'),
  sleep('Sleep'),
  shutDown('Shut down');

  const Afterwards(this.label);
  final String label;

  static List<Afterwards> get choices => [
    nothing,
    quit,
    sleep,
    // A Mac asks the user first, and nobody is there to answer.
    if (!Platform.isMacOS) shutDown,
  ];
}

/// Desktop: keeps the computer awake while something downloads, and does what
/// was asked for afterwards.
class Power {
  Power(this.downloads, {required this.ask, required this.quit});
  final Downloads downloads;

  /// Shows a countdown. True when nobody stopped it.
  final Future<bool> Function(Afterwards what) ask;
  final Future<void> Function() quit;

  /// Only for this once: it is back to nothing after it happened, and after a
  /// restart.
  static final afterwards = ValueNotifier(Afterwards.nothing);

  /// What has been under way since the choice was made.
  final _worked = <DownloadItem>{};
  bool _awake = false;
  bool _asking = false;
  Process? _guard;
  Timer? _again;

  void start() {
    downloads.addListener(sync);
    downloads.settings.addListener(sync);
    afterwards.addListener(sync);
    sync();
  }

  void sync() {
    final busy = downloads.items.any((i) => i.isWorking);
    final awake = busy && downloads.settings.stayAwake;
    if (awake != _awake) {
      _awake = awake;
      awake ? unawaited(_hold()) : _letGo();
    }
    if (afterwards.value == Afterwards.nothing) {
      _worked.clear();
      return;
    }
    _worked.addAll(downloads.items.where((i) => i.isWorking));
    if (!_asking && _allDone) unawaited(_finish());
  }

  /// Something has to have come to its end. Pausing or cancelling the last
  /// download means that somebody is there, and not that all is done.
  bool get _allDone {
    if (downloads.activeCount > 0) return false;
    final left = _worked.where((i) => downloads.byId(i.id) == i);
    return left.isNotEmpty && left.every((i) => i.state != ItemState.paused);
  }

  Future<void> _finish() async {
    _asking = true;
    final what = afterwards.value;
    final go = await ask(what);
    _asking = false;
    // Something new may have come in during the countdown.
    if (go && !_allDone) return;
    afterwards.value = Afterwards.nothing;
    if (go) await _do(what);
  }

  Future<void> _do(Afterwards what) async {
    try {
      switch (what) {
        case Afterwards.nothing:
          return;
        case Afterwards.quit:
          await quit();
        case Afterwards.sleep:
          final (cmd, args) = sleepCommand(Platform.operatingSystem);
          await Process.run(cmd, args);
        case Afterwards.shutDown:
          final (cmd, args) = shutDownCommand(Platform.operatingSystem);
          final r = await Process.run(cmd, args);
          if (r.exitCode == 0) await quit();
      }
    } on ProcessException catch (e) {
      debugPrint('could not ${what.name}: $e');
    }
  }

  static (String, List<String>) sleepCommand(String os) => switch (os) {
    'macos' => ('pmset', ['sleepnow']),
    'windows' => (
      'powershell',
      [
        '-NoProfile',
        '-Command',
        r"Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false)",
      ],
    ),
    _ => ('systemctl', ['suspend']),
  };

  static (String, List<String>) shutDownCommand(String os) => switch (os) {
    // Ten seconds, so that yfdm can put its things away.
    'windows' => ('shutdown', ['/s', '/t', '10']),
    _ => ('systemctl', ['poweroff']),
  };

  /// The program that holds sleep off. It ends with yfdm, however yfdm ends:
  /// on Linux because its input closes, on a Mac because it watches yfdm.
  Future<void> _hold() async {
    if (Platform.isWindows) {
      _again?.cancel();
      _again = Timer.periodic(const Duration(seconds: 30), (_) => _nudge());
      return _nudge();
    }
    try {
      final g = Platform.isMacOS
          ? await Process.start('caffeinate', ['-i', '-w', '$pid'])
          : await Process.start('systemd-inhibit', [
              '--what=idle:sleep',
              '--who=yfdm',
              '--why=Downloading',
              '--mode=block',
              'cat',
            ]);
      unawaited(g.stdout.drain<void>());
      unawaited(g.stderr.drain<void>());
      // It may all be over by the time it runs.
      _awake && _guard == null ? _guard = g : _end(g);
    } on ProcessException {
      // This system has no such program: it sleeps when it wants to.
    }
  }

  void _letGo() {
    _again?.cancel();
    _again = null;
    final g = _guard;
    _guard = null;
    if (g != null) _end(g);
  }

  static void _end(Process g) {
    unawaited(g.stdin.close().then<void>((_) {}, onError: (_) {}));
    g.kill();
  }

  /// Starts the idle clock of Windows again (ES_SYSTEM_REQUIRED).
  static void _nudge() {
    try {
      DynamicLibrary.open('kernel32.dll')
          .lookupFunction<Uint32 Function(Uint32), int Function(int)>(
            'SetThreadExecutionState',
          )(1);
    } catch (_) {}
  }
}
