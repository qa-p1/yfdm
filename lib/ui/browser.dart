import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/resolver.dart';
import 'link_sheet.dart';

/// A small browser that notices what a page plays.
class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.url});
  final String? url;

  /// Windows and Linux have no web view to build this on.
  static bool get available =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

/// Media the page has asked for so far: its players' sources, and every
/// stream or media file it fetched.
const _look = r'''
(function () {
  var out = [];
  var add = function (u) { if (u && /^https?:/.test(u) && out.indexOf(u) < 0) out.push(u); };
  document.querySelectorAll('video, audio, video source, audio source').forEach(function (e) { add(e.currentSrc || e.src); });
  performance.getEntriesByType('resource').forEach(function (e) {
    if (/\.(m3u8|mp4|webm|mov|m4a|mp3|ogg|opus|flac|wav)(\?|$)/i.test(e.name)) add(e.name);
  });
  return JSON.stringify(out);
})()''';

/// The list from [_look]. Android quotes a string once more than the others.
List<String> parseFound(Object? raw) {
  Object? v = raw;
  for (var i = 0; i < 3 && v is String; i++) {
    try {
      v = jsonDecode(v);
    } on FormatException {
      return const [];
    }
  }
  if (v is! List) return const [];
  final all = v.whereType<String>().toList();
  // One stream asks for a list per quality; the first is the one to keep.
  final streams = all.where((u) => u.contains('.m3u8')).toList();
  return [
    ...streams.take(3),
    ...all.where((u) => !u.contains('.m3u8')),
  ].take(12).toList();
}

class _BrowserPageState extends State<BrowserPage> {
  late final WebViewController _web;
  final _address = TextEditingController();
  Timer? _timer;
  double _progress = 1;
  String? _url;
  String? _title;
  List<String> _found = const [];

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) => _set(() => _progress = p / 100),
          onPageStarted: (u) => _set(() {
            _url = u;
            _address.text = u;
            _found = const [];
          }),
          onUrlChange: (c) => _set(() {
            if (c.url == null) return;
            _url = c.url;
            _address.text = c.url!;
          }),
          onNavigationRequest: (r) =>
              r.url.startsWith('http') || r.url.startsWith('about:')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      );
    if (widget.url != null) _go(widget.url!);
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _check());
  }

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _address.dispose();
    super.dispose();
  }

  void _go(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    final u =
        extractUrl(t) ??
        'https://duckduckgo.com/?q=${Uri.encodeQueryComponent(t)}';
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _url = u);
    _web.loadRequest(Uri.parse(u));
  }

  Future<void> _check() async {
    if (_url == null) return;
    try {
      final found = parseFound(await _web.runJavaScriptReturningResult(_look));
      final title = await _web.getTitle();
      if (mounted && (found.length != _found.length || title != _title)) {
        setState(() {
          _found = found;
          _title = title;
        });
      }
    } catch (_) {
      // Between two pages there is nothing to ask.
    }
  }

  void _open(String url, {bool spotted = false}) => showYfSheet<void>(
    context,
    scrolls: false,
    builder: (_) =>
        LinkSheet(url: url, page: spotted ? _url : null, title: _title),
  );

  void _pick() => showYfSheet<void>(
    context,
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.s,
      children: [
        Text(
          'Playing on this page',
          style: YfType.heading.copyWith(color: context.yf.ink),
        ),
        for (final u in _found)
          YfRow(
            icon: u.contains('.m3u8') ? Ph.broadcast : Ph.filmStrip,
            title: Uri.parse(u).pathSegments.lastOrNull ?? u,
            detail: hostLabel(u),
            onTap: () {
              Navigator.of(context).pop();
              _open(u, spotted: true);
            },
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final on = _url != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (on && await _web.canGoBack()) {
          await _web.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  spacing: YfSpace.s,
                  children: [
                    YfIconButton(
                      icon: Ph.x,
                      label: 'Close browser',
                      color: c.surface,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: YfField(
                        controller: _address,
                        hint: 'Search or type an address',
                        onPage: true,
                        keyboard: TextInputType.url,
                        autofocus: widget.url == null,
                        onSubmitted: _go,
                        trailing: on
                            ? YfIconButton(
                                icon: Ph.arrowClockwise,
                                label: 'Reload',
                                onTap: _web.reload,
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 2,
                child: _progress < 1
                    ? LinearProgressIndicator(value: _progress)
                    : null,
              ),
              Expanded(
                child: on
                    ? WebViewWidget(controller: _web)
                    : const YfEmpty(
                        icon: Ph.globe,
                        title: 'Find it, then save it',
                        detail: 'Open the page with the video, song or files you want. yfdm notices what plays.',
                      ),
              ),
              if (on)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Row(
                    spacing: YfSpace.s,
                    children: [
                      YfIconButton(
                        icon: Ph.arrowLeft,
                        label: 'Back',
                        color: c.surface,
                        onTap: _web.goBack,
                      ),
                      Expanded(
                        child: YfPrimaryButton(
                          label: 'Save from this page',
                          icon: PhBold.arrowDown,
                          onTap: () => _open(_url!),
                        ),
                      ),
                      if (_found.isNotEmpty)
                        YfQuietButton(
                          label: '${_found.length}',
                          icon: Ph.playCircle,
                          onPage: true,
                          expand: false,
                          onTap: _pick,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
