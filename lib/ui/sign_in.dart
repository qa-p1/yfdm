/// Getting signed in where a site asks for it.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/cookies.dart';
import '../core/extractor.dart';
import '../core/resolver.dart';

/// Ask the user to sign in to the site behind `url`. Returns true once yfdm
/// has a sign-in to try with.
Future<bool> signInFor(BuildContext context, String url) async {
  final core = context.core;
  if (SignIns.inAppBrowser) {
    final ok = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _SignInPage(url: url),
      ),
    );
    if (ok ?? false) {
      Extractor.instance.cookieFile = core.signIns.cookieFile;
      core.resolver.forget();
    }
    return ok ?? false;
  }
  final browser = await showYfSheet<String>(
    context,
    builder: (_) => BrowserPicker(host: hostLabel(url)),
  );
  if (browser == null) return false;
  useBrowser(core, browser);
  return true;
}

void useBrowser(YfdmCore core, String? browser) {
  core.settings.browser = browser;
  core.signIns.browser = browser;
  Extractor.instance.browser = browser;
  core.resolver.forget();
}

final browsers = [
  ('firefox', 'Firefox'),
  ('chrome', 'Chrome'),
  ('edge', 'Edge'),
  ('brave', 'Brave'),
  if (Platform.isMacOS) ('safari', 'Safari'),
  ('opera', 'Opera'),
  ('vivaldi', 'Vivaldi'),
  if (Platform.isLinux) ('chromium', 'Chromium'),
];

class BrowserPicker extends StatelessWidget {
  const BrowserPicker({super.key, this.host});
  final String? host;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text(
          'Which browser are you signed in with?',
          style: YfType.heading.copyWith(color: c.ink),
        ),
        Text(
          'yfdm reads that browser\'s sign-in for ${host == null ? 'the sites you download from' : '$host and similar sites'}. Firefox works best. Chrome and Edge often refuse, on Windows most of all, and must be closed first.',
          style: YfType.body.copyWith(color: c.inkSoft),
        ),
        YfChips<String>(
          inCard: true,
          choices: [for (final (id, name) in browsers) YfChoice(id, name)],
          value: context.core.settings.browser,
          onChanged: (id) => Navigator.of(context).pop(id),
        ),
      ],
    );
  }
}

class _SignInPage extends StatefulWidget {
  const _SignInPage({required this.url});
  final String url;

  @override
  State<_SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<_SignInPage> {
  late final WebViewController _web;
  double _progress = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100);
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  Future<void> _done() async {
    setState(() => _saving = true);
    final n = await context.core.signIns
        .captureFrom(widget.url)
        .catchError((_) => 0);
    if (!mounted) return;
    if (n == 0) {
      setState(() => _saving = false);
      showYfToast(context, 'No sign-in found yet');
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                spacing: YfSpace.m,
                children: [
                  YfIconButton(
                    icon: Ph.x,
                    label: 'Close',
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sign in, then tap Done',
                          style: YfType.strong.copyWith(color: c.ink),
                        ),
                        Text(
                          hostLabel(widget.url),
                          style: YfType.caption.copyWith(color: c.inkSoft),
                        ),
                      ],
                    ),
                  ),
                  YfQuietButton(
                    label: _saving ? 'Saving' : 'Done',
                    onPage: true,
                    expand: false,
                    onTap: _saving ? null : _done,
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
            Expanded(child: WebViewWidget(controller: _web)),
          ],
        ),
      ),
    );
  }
}
