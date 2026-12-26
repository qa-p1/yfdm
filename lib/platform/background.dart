import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/downloads.dart';
import '../ui/words.dart' show holdText;

/// Keeps downloads going while another app is on screen.
///
/// Android runs a foreground service with a quiet notification that shows the
/// progress and a Pause button. iPhones suspend an app within seconds unless it
/// plays sound, so yfdm plays silence, mixed under whatever else is playing,
/// and only while something downloads.
class Background {
  Background(this.downloads);
  final Downloads downloads;
  static const _channel = MethodChannel('yfdm/background');
  int _lastCount = 0;
  String _lastText = '';
  DateTime _lastSent = DateTime(0);

  void start() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pause') downloads.pauseAll();
    });
    downloads.addListener(_sync);
    downloads.progress.addListener(_sync);
    _sync();
  }

  void _sync() {
    final (:count, :text, :percent) = summary(downloads);
    final now = DateTime.now();
    if (count == _lastCount &&
        (text == _lastText ||
            now.difference(_lastSent) < const Duration(seconds: 2)))
      return;
    _lastCount = count;
    _lastText = text;
    _lastSent = now;
    unawaited(
      _channel
          .invokeMethod<void>('active', {
            'count': count,
            'text': text,
            'percent': percent,
            'waiting': downloads.items.every((i) => !i.isWorking),
          })
          .catchError((_) {}),
    );
  }

  /// Lets galleries and players on Android find new files right away.
  static void scan(List<String> files) {
    if (Platform.isAndroid)
      unawaited(_channel.invokeMethod<void>('scan', files).catchError((_) {}));
  }

  static ({int count, String text, int percent}) summary(Downloads d) {
    final hold = d.hold;
    // A paused queue needs nothing kept alive; one that waits for Wi-Fi does.
    final active = d.items
        .where((i) => i.isWorking || i.isActive && hold != Hold.paused)
        .toList();
    if (active.isEmpty) return (count: 0, text: '', percent: -1);
    var done = 0, total = 0;
    for (final i in active) {
      if (i.total <= 0) continue;
      done += i.done;
      total += i.total;
    }
    final percent = total > 0 ? (done * 100 ~/ total).clamp(0, 100) : -1;
    final text = hold != null && active.every((i) => !i.isWorking)
        ? holdText(hold)
        : [
            active.length == 1
                ? active.first.title
                : '${active.length} downloads',
            if (percent >= 0) '$percent%',
          ].join(', ');
    return (count: active.length, text: text, percent: percent);
  }
}
