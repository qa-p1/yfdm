import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'downloads.dart';

/// On Android, keeps downloads going when yfdm is in the background by
/// running a foreground service with a quiet "Downloading" notification.
class Background {
  Background(this.downloads);
  final Downloads downloads;
  static const _channel = MethodChannel('yfdm/background');
  int _lastCount = 0;
  String _lastText = '';
  DateTime _lastSent = DateTime(0);

  void start() {
    if (!Platform.isAndroid) return;
    downloads.addListener(_sync);
  }

  void _sync() {
    final active = downloads.items.where((i) => i.isActive).toList();
    final count = active.length;
    var done = 0, total = 0;
    for (final i in active) {
      done += i.done;
      total += i.total;
    }
    final pct = total > 0 ? ' · ${(done * 100 / total).floor()}%' : '';
    final text = count == 0
        ? ''
        : (count == 1
              ? '${active.first.title}$pct'
              : 'Downloading $count files$pct');
    final now = DateTime.now();
    final changedCount = count != _lastCount;
    if (!changedCount &&
        (text == _lastText ||
            now.difference(_lastSent) < const Duration(seconds: 2))) {
      return;
    }
    _lastCount = count;
    _lastText = text;
    _lastSent = now;
    unawaited(
      _channel
          .invokeMethod('active', {'count': count, 'text': text})
          .catchError((_) => null),
    );
  }
}
