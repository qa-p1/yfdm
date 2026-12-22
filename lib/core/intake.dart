import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';

import 'resolver.dart';

/// One or more links from outside. The browser extension also says which page
/// a stream was playing on, because some sites want to know.
class Incoming {
  const Incoming(this.text, {this.page, this.title});
  final String text;
  final String? page;
  final String? title;
}

/// Links arriving from outside: the share sheet, yfdm:// links, drops.
class Intake {
  Intake._();
  static final instance = Intake._();

  final _links = StreamController<Incoming>.broadcast();
  final _early = <Incoming>[];
  bool _hasListener = false;
  static const _channel = MethodChannel('yfdm/intake');

  Stream<Incoming> get links {
    _hasListener = true;
    // Replay anything that arrived before the UI was ready.
    Future.microtask(() {
      _early
        ..forEach(_links.add)
        ..clear();
    });
    return _links.stream;
  }

  void push(String? text) {
    final i = text == null ? null : parse(text);
    if (i != null) _hasListener ? _links.add(i) : _early.add(i);
  }

  /// Null when there is no link in [text].
  static Incoming? parse(String text) {
    final u = Uri.tryParse(text.trim());
    if (u != null && u.scheme == 'yfdm') {
      final q = u.queryParameters;
      final links = _linksIn(q['url'] ?? q['text'] ?? '');
      final page = q['page'];
      return links == null
          ? null
          : Incoming(
              links,
              page: page == null ? null : extractUrl(page),
              title: q['title'],
            );
    }
    final links = _linksIn(text);
    return links == null ? null : Incoming(links);
  }

  /// Several links stay together: they open as a batch.
  static String? _linksIn(String text) {
    final all = extractUrls(text);
    return all.length > 1 ? all.join('\n') : extractUrl(text);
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
