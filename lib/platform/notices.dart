import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/downloads.dart';
import '../ui/words.dart' show count, problem;

/// "It's done" and "it failed", when yfdm isn't on screen.
class Notices {
  Notices(this.downloads, {required this.onOpen});
  final Downloads downloads;

  /// Called with a download's id, or null for several at once.
  final void Function(String? id) onOpen;

  final _plugin = FlutterLocalNotificationsPlugin();
  final _done = <DownloadItem>[];
  final _failed = <DownloadItem>[];
  Timer? _timer;
  bool _asked = false;

  Future<void> start() async {
    downloads
      ..onDone = _onDone
      ..onFailed = _onFailed
      ..addListener(_ask);
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_yfdm'),
          iOS: darwin,
          macOS: darwin,
          linux: LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: WindowsInitializationSettings(
            appName: 'yfdm',
            appUserModelId: 'io.github.qap1.yfdm',
            guid: '0d3c7e0e-6f1b-4b43-9a43-6c5f6f3b2a71',
          ),
        ),
        onDidReceiveNotificationResponse: (r) =>
            onOpen(r.payload == '' ? null : r.payload),
      );
    } catch (_) {
      // Some Linux desktops show no notifications. Downloads don't need them.
      return;
    }
    _ready = true;
    _ask();
  }

  bool _ready = false;

  /// Asks at the first download, when it is clear what it is for.
  void _ask() {
    if (!_ready ||
        _asked ||
        downloads.activeCount == 0 ||
        !downloads.settings.notify)
      return;
    _asked = true;
    unawaited(
      Future(() async {
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true);
        await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true);
      }).catchError((_) {}),
    );
  }

  bool get _wanted =>
      _ready &&
      downloads.settings.notify &&
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;

  void _onDone(DownloadItem i) {
    if (_wanted) _later(_done, i);
  }

  void _onFailed(DownloadItem i) {
    if (_wanted) _later(_failed, i);
  }

  /// A playlist finishing becomes one line, not forty.
  void _later(List<DownloadItem> list, DownloadItem i) {
    list.add(i);
    _timer ??= Timer(const Duration(seconds: 2), () {
      _timer = null;
      if (_done.isNotEmpty)
        _show(1, _done, 'Finished', (i) => 'Ready to open', 'finished');
      if (_failed.isNotEmpty)
        _show(2, _failed, 'Failed', (i) => problem(i.errorKind), 'failed');
      _done.clear();
      _failed.clear();
    });
  }

  void _show(
    int id,
    List<DownloadItem> items,
    String word,
    String Function(DownloadItem) line,
    String channel,
  ) {
    final one = items.length == 1 ? items.single : null;
    unawaited(
      _plugin
          .show(
            id: one == null ? id : one.id.hashCode & 0x3fffffff,
            title: one?.title ?? '$word: ${count(items.length, 'download')}',
            body: one == null
                ? items.take(4).map((i) => i.title).join('\n')
                : line(one),
            payload: one?.id ?? '',
            notificationDetails: NotificationDetails(
              android: AndroidNotificationDetails(
                channel,
                channel == 'finished'
                    ? 'Finished downloads'
                    : 'Failed downloads',
                color: const Color(0xFF0B7A72),
              ),
              iOS: const DarwinNotificationDetails(),
              macOS: const DarwinNotificationDetails(),
              linux: const LinuxNotificationDetails(),
              windows: const WindowsNotificationDetails(),
            ),
          )
          .catchError((_) {}),
    );
  }
}
