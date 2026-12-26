import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/intake.dart';
import '../core/resolver.dart';
import 'batch.dart';
import 'convert.dart';
import 'files.dart';
import 'following.dart';
import 'fmt.dart' as fmt;
import 'home.dart';
import 'library.dart';
import 'link_sheet.dart';
import 'settings_page.dart';
import 'speed.dart';

/// The frame: a sidebar on wide windows, plain pages on phones.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  StreamSubscription<Incoming>? _links;
  final _inner = GlobalKey<NavigatorState>();

  static const _items = [
    YfNavItem(Ph.downloadSimple, 'Downloads'),
    YfNavItem(Ph.books, 'Library'),
    YfNavItem(Ph.bell, 'Following'),
    YfNavItem(Ph.arrowsClockwise, 'Convert'),
    YfNavItem(Ph.gearSix, 'Settings'),
  ];

  @override
  void initState() {
    super.initState();
    _links = Intake.instance.links.listen((i) {
      if (!mounted) return;
      if (extractUrls(i.text).length > 1) {
        pushPage(context, BatchPage(text: i.text));
      } else {
        openLink(context, i.text, page: i.page, title: i.title);
      }
    });
  }

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  void _go(int i) {
    setState(() => _index = i);
    _inner.currentState?.pushAndRemoveUntil(
      PageRouteBuilder<void>(
        transitionDuration: context.yfCalm ? Duration.zero : YfMotion.quick,
        pageBuilder: (_, _, _) => _place(i),
        transitionsBuilder: (_, a, _, child) =>
            FadeTransition(opacity: a, child: child),
      ),
      (_) => false,
    );
  }

  Widget _place(int i) => switch (i) {
    1 => const LibraryPage(),
    2 => const FollowingPage(),
    3 => const ConvertPage(),
    4 => const SettingsPage(),
    _ => Home(onLibrary: () => _go(1)),
  };

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    if (!context.yfWide)
      return isPhone ? const Home() : const DropLinks(child: Home());
    return Scaffold(
      body: DropLinks(
        child: CallbackShortcuts(
          bindings: {
            for (var i = 0; i < _items.length; i++)
              SingleActivator(
                LogicalKeyboardKey(0x31 + i),
                control: true,
              ): () =>
                  _go(i),
            const SingleActivator(
              LogicalKeyboardKey.comma,
              control: true,
            ): () =>
                _go(4),
            const SingleActivator(LogicalKeyboardKey.comma, meta: true): () =>
                _go(4),
          },
          child: ListenableBuilder(
            listenable: core.downloads,
            builder: (context, child) => YfShell(
              name: 'yfdm',
              live: core.downloads.items.any((i) => i.isWorking),
              items: _items,
              index: _index,
              onSelect: _go,
              footer: const _Footer(),
              child: child!,
            ),
            child: Navigator(
              key: _inner,
              onGenerateRoute: (_) =>
                  MaterialPageRoute<void>(builder: (_) => _place(_index)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Speed, the limit on it, and the space that is left.
class _Footer extends StatefulWidget {
  const _Footer();

  @override
  State<_Footer> createState() => _FooterState();
}

class _FooterState extends State<_Footer> {
  int? _free;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _measure();
    // Asking the disk takes a moment, and the answer changes slowly.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(_measure);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _measure() {
    final core = context.core;
    _free = core.engine.freeSpace(core.settings.dir ?? core.downloads.usualDir);
  }

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    final c = context.yf;
    final s = core.settings;
    final free = _free;
    Widget line(IconData icon, String title, String detail) => Row(
      spacing: YfSpace.m,
      children: [
        Icon(icon, size: 20, color: c.accentText),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                style: YfType.strong.copyWith(
                  color: c.ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YfType.caption.copyWith(color: c.inkSoft),
              ),
            ],
          ),
        ),
      ],
    );
    return ListenableBuilder(
      listenable: Listenable.merge([
        s,
        core.downloads,
        core.downloads.progress,
      ]),
      builder: (context, _) {
        final now = core.downloads.totalSpeed;
        return YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: YfSpace.m,
            children: [
              line(
                Ph.gauge,
                now > 0 ? fmt.speed(now) : 'Idle',
                s.speedLimit == 0
                    ? 'No speed limit'
                    : 'Limit ${fmt.speed(s.speedLimit)}',
              ),
              if (free != null)
                line(
                  Ph.hardDrives,
                  '${fmt.bytes(free)} free',
                  'On the download drive',
                ),
              YfQuietButton(
                label: 'Limit speed',
                onTap: () async {
                  final v = await askSpeed(context, s.speedLimit);
                  if (v != null) s.speedLimit = v;
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
