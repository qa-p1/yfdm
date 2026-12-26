import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/downloads.dart';
import '../core/settings.dart';
import '../ui/fmt.dart' as fmt;

/// The window, the tray and opening at login.
class Desktop {
  Desktop(this.settings, this.downloads, {required this.beforeExit});
  final Settings settings;
  final Downloads downloads;

  /// Saves what is still unsaved.
  final Future<void> Function() beforeExit;

  static bool get supported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Started by the system at login: stay in the tray.
  static const hiddenFlag = '--hidden';

  Window? _window;
  TrayIcon? _tray;
  Menu? _menu;
  MenuItem? _pause;
  String _tip = '';

  void start({required bool hidden}) {
    _window = WindowManager.instance.getCurrent();
    _window?.addListener((event) {
      if (event is! WindowCloseRequestedEvent) return;
      event.request.cancel();
      if (settings.keepInTray && _tray != null) {
        _window?.hide();
      } else {
        unawaited(quit());
      }
    });
    _syncTray();
    settings.addListener(_syncTray);
    // Logging out sends these. The embedded Python swallows them otherwise.
    if (!Platform.isWindows) {
      for (final s in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
        s.watch().listen((_) => quit());
      }
    }
    downloads.addListener(_syncTip);
    downloads.progress.addListener(_syncTip);
    // A window that hides with no tray icon could never be opened again.
    if (hidden && _tray != null) _window?.hide();
  }

  void show() {
    final w = _window;
    if (w == null) return;
    if (w.isMinimized) w.restore();
    w
      ..show()
      ..focus();
  }

  Future<void> quit() async {
    try {
      await beforeExit().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Leaving matters more than the last half second of progress.
    }
    _tray?.dispose();
    exit(0);
  }

  void _syncTray() {
    if (!settings.keepInTray) {
      _tray?.dispose();
      _menu?.dispose();
      _tray = null;
      _menu = null;
      _pause = null;
      return;
    }
    if (_tray == null) _makeTray();
    _pause?.label = settings.queuePaused ? 'Resume all' : 'Pause all';
  }

  void _makeTray() {
    try {
      final t = TrayIcon.create();
      if (t == null) return;
      t
        ..icon = ImageAsset.fromAsset(
          Platform.isMacOS
              ? 'assets/icon/tray.png'
              : 'assets/icon/icon_rounded.png',
        )
        ..isIconTemplate = Platform.isMacOS
        ..setTooltip('yfdm');
      final menu = Menu.create()!;
      MenuItem item(String label, VoidCallback f) {
        final i = MenuItem.createWithLabelAndType(label, MenuItemType.normal)!;
        i.addListener((e) {
          if (e is MenuItemClickedEvent) f();
        });
        menu.addItem(i);
        return i;
      }

      item('Open yfdm', show);
      _pause = item(
        'Pause all',
        () =>
            settings.queuePaused ? downloads.resumeAll() : downloads.pauseAll(),
      );
      menu.addSeparator();
      item('Quit', () => unawaited(quit()));
      t
        ..setContextMenu(menu)
        ..setContextMenuTrigger(ContextMenuTrigger.rightClicked)
        ..addListener((e) {
          if (e is TrayIconClickedEvent) show();
        })
        ..setVisible(true);
      _tray = t;
      _menu = menu;
    } catch (e) {
      debugPrint('no tray here: $e');
    }
  }

  void _syncTip() {
    final t = _tray;
    if (t == null) return;
    final n = downloads.activeCount;
    final s = n == 0
        ? 'yfdm'
        : [
            'yfdm',
            '$n downloading',
            fmt.speed(downloads.totalSpeed),
          ].where((x) => x.isNotEmpty).join(', ');
    if (s != _tip) t.setTooltip(_tip = s);
  }

  /// Returns false when the system said no.
  static bool openAtLogin(bool on) {
    if (!LaunchAtLogin.isSupported()) return !on;
    final l = LaunchAtLogin.createWithIdAndDisplayName(
      'io.github.qap1.yfdm',
      'yfdm',
    );
    if (l == null) return !on;
    try {
      // An AppImage runs from a folder that is gone after it quits.
      final program =
          Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable;
      if (!Platform.isMacOS) l.setProgram(p.normalize(program), [hiddenFlag]);
      return on ? l.enable() : l.disable();
    } finally {
      l.dispose();
    }
  }
}
