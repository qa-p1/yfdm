import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';

import 'resolver.dart';

/// Links arriving from outside: the share sheet, yfdm:// links, drops.
class Intake {
  Intake._();
  static final instance = Intake._();

  final _links = StreamController<String>.broadcast();
  final _early = <String>[];
  bool _hasListener = false;
  static const _channel = MethodChannel('yfdm/intake');

  Stream<String> get links {
    _hasListener = true;
    // Replay anything that arrived before the UI was ready.
    Future.microtask(() {
      for (final u in _early) {
        _links.add(u);
      }
      _early.clear();
    });
    return _links.stream;
  }

  void push(String? text) {
    if (text == null) return;
    // Several links stay together: they open as a batch.
    final several = text.startsWith('yfdm:') ? const <String>[] : extractUrls(text);
    final url = several.length > 1
        ? several.join('\n')
        : _fromDeepLink(text) ?? extractUrl(text);
    if (url == null) return;
    if (_hasListener) {
      _links.add(url);
    } else {
      _early.add(url);
    }
  }

  static String? _fromDeepLink(String text) {
    final u = Uri.tryParse(text.trim());
    if (u == null || u.scheme != 'yfdm') return null;
    final q = u.queryParameters['url'] ?? u.queryParameters['text'];
    if (q == null) return null;
    final all = extractUrls(q);
    return all.length > 1 ? all.join('\n') : extractUrl(q);
  }

  Future<void> start() async {
    if (Platform.isAndroid || Platform.isIOS) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'shared') push(call.arguments as String?);
      });
      try {
        push(await _channel.invokeMethod<String>('initial'));
      } catch (_) {}
    }
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      try {
        final links = AppLinks();
        links.uriLinkStream.listen((u) => push(u.toString()));
      } catch (_) {}
    }
  }
}
