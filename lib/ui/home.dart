import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/downloads.dart';
import '../core/intake.dart';
import '../core/resolver.dart';
import 'batch.dart';
import 'browser.dart';
import 'convert.dart';
import 'files.dart';
import 'fmt.dart' as fmt;
import 'following.dart';
import 'item_sheet.dart';
import 'item_tile.dart';
import 'library.dart';
import 'link_sheet.dart';
import 'settings_page.dart';
import 'words.dart';

void pushPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

class Home extends StatefulWidget {
  const Home({super.key, this.onLibrary});

  /// On desktop the library is a place in the sidebar, not a page on top.
  final VoidCallback? onLibrary;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final _field = TextEditingController();
  final _focus = FocusNode();
  String? _copied;
  String? _dismissed;
  Timer? _watch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _field.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboard());
    if (isDesktop)
      _watch = Timer.periodic(const Duration(seconds: 2), (_) => _onTick());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch?.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onTick() {
    if (context.core.settings.watchClipboard) _checkClipboard();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkClipboard();
  }

  /// Offer a copied link without being asked. Skipped on iOS, where reading
  /// the clipboard asks permission every time; the Paste button covers it.
  Future<void> _checkClipboard() async {
    if (Platform.isIOS) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final url = extractUrl(data?.text ?? '');
      if (!mounted || url == null || url == _dismissed || url == _copied)
        return;
      if (context.core.downloads.items.any((i) => i.sourceUrl == url)) return;
      setState(() => _copied = url);
    } catch (_) {
      // Something that isn't text.
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    _take(data?.text ?? '', 'The clipboard has no link in it');
  }

  void _submit() {
    final t = _field.text;
    if (t.trim().isEmpty) return;
    isSearch(t)
        ? _open(searchFor(t))
        : _take(t, 'That doesn\'t look like a link');
  }

  /// One link opens its sheet, several become a batch.
  void _take(String text, String otherwise) {
    final urls = extractUrls(text);
    if (urls.length > 1) {
      _field.clear();
      pushPage(context, BatchPage(text: urls.join('\n')));
      return;
    }
    final url = urls.firstOrNull ?? extractUrl(text);
    if (url == null) {
      showYfToast(context, otherwise);
      return;
    }
    _open(url);
  }

  void _open(String url) {
    _field.clear();
    _focus.unfocus();
    setState(() {
      _dismissed = url;
      _copied = null;
    });
    openLink(context, url);
  }

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.keyV,
          control: !Platform.isMacOS,
          meta: Platform.isMacOS,
        ): _paste,
        SingleActivator(
          LogicalKeyboardKey.keyL,
          control: !Platform.isMacOS,
          meta: Platform.isMacOS,
        ): _focus.requestFocus,
      },
      child: Focus(
        autofocus: isDesktop,
        child: ListenableBuilder(
          listenable: Listenable.merge([core.downloads, core.settings]),
          builder: (context, _) => _page(context, core),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, YfdmCore core) {
    final d = core.downloads;
    final wide = context.yfWide;
    final working = [
      for (final i in d.items)
        if (i.isWorking) i,
    ]..sort((a, b) => a.order.compareTo(b.order));
    final queue = d.queue;
    final stopped = [
      for (final i in d.items)
        if (i.state == ItemState.paused || i.state == ItemState.failed) i,
    ];
    final done =
        [
          for (final i in d.items)
            if (i.state == ItemState.done) i,
        ]..sort(
          (a, b) =>
              (b.finished ?? b.created).compareTo(a.finished ?? a.created),
        );
    final empty = d.items.isEmpty;
    final hold = d.hold;
    final active = d.activeCount;
    final failed = stopped.where((i) => i.state == ItemState.failed).length;
    return YfPage(
      back: false,
      maxWidth: wide ? 760 : YfSize.pageMax,
      children: [
        if (!wide)
          Row(
            children: [
              YfWordmark('yfdm', live: working.isNotEmpty),
              const Spacer(),
              ListenableBuilder(
                listenable: d.progress,
                builder: (_, _) => d.totalSpeed > 0
                    ? Padding(
                        padding: const EdgeInsets.only(right: YfSpace.s),
                        child: _SpeedPill(d.totalSpeed),
                      )
                    : const SizedBox(),
              ),
              YfIconButton(
                icon: Ph.books,
                label: 'Library',
                color: context.yf.surface,
                onTap: () => pushPage(context, const LibraryPage()),
              ),
              const SizedBox(width: YfSpace.s),
              YfIconButton(
                icon: Ph.gearSix,
                label: 'Settings',
                color: context.yf.surface,
                onTap: () => pushPage(context, const SettingsPage()),
              ),
            ],
          ),
        if (empty) ...[
          SizedBox(height: wide ? 28 : 18),
          Semantics(
            header: true,
            child: Text(
              'Drop a link.\nTake it with you.',
              style: YfType.display.copyWith(color: context.yf.ink),
            ),
          ),
          Text(
            'Videos, songs, files and whole pages, from anywhere on the web.',
            style: YfType.body.copyWith(color: context.yf.inkSoft),
          ),
          const SizedBox(height: YfSpace.xs),
        ] else if (wide)
          const YfTopBar(title: 'Downloads', back: false),
        _LinkField(
          controller: _field,
          focus: _focus,
          onSubmit: _submit,
          onPaste: _paste,
        ),
        if (_copied != null)
          _Copied(
            url: _copied!,
            onOpen: () => _open(_copied!),
            onClose: () => setState(() {
              _dismissed = _copied;
              _copied = null;
            }),
          ),
        _Shortcuts(wide: wide),
        if (hold != null && active > 0)
          YfCard(
            color: context.yf.accentSoft,
            child: Row(
              spacing: YfSpace.m,
              children: [
                Icon(
                  switch (hold) {
                    Hold.paused => Ph.pause,
                    Hold.offline => Ph.wifiSlash,
                    Hold.wifi => Ph.wifiHigh,
                    Hold.schedule => Ph.clock,
                  },
                  color: context.yf.accentText,
                  size: 21,
                ),
                Expanded(
                  child: Text(
                    hold == Hold.schedule
                        ? 'Starts at ${clock(core.settings.scheduleFrom)}'
                        : holdText(hold),
                    style: YfType.strong.copyWith(color: context.yf.accentText),
                  ),
                ),
                if (hold == Hold.paused)
                  YfQuietButton(
                    label: 'Resume',
                    expand: false,
                    onTap: d.resumeAll,
                  ),
              ],
            ),
          ),
        if (active > 0) ...[
          ListenableBuilder(
            listenable: d.progress,
            builder: (context, _) {
              final (at, of) = d.totalProgress;
              return YfSection(
                'Downloading',
                note: [
                  if (working.isNotEmpty) '${working.length} of $active',
                  if (wide) fmt.speed(d.totalSpeed),
                  // For what is under way: the queue behind it has no sizes.
                  if (working.length > 1) fmt.eta(at, of, d.totalSpeed),
                ].where((s) => s.isNotEmpty).join(', '),
                trailing: hold == Hold.paused
                    ? null
                    : YfQuietButton(
                        label: 'Pause all',
                        icon: Ph.pause,
                        expand: false,
                        onPage: true,
                        onTap: d.pauseAll,
                      ),
              );
            },
          ),
          _tiles(context, working, hold),
          if (queue.length == 1) _tiles(context, queue, hold),
          if (queue.length > 1) _Queue(items: queue, hold: hold),
        ],
        if (stopped.isNotEmpty) ...[
          YfSection(
            'Stopped',
            trailing: failed > 1
                ? YfQuietButton(
                    label: 'Try all again',
                    icon: Ph.arrowClockwise,
                    expand: false,
                    onPage: true,
                    onTap: d.retryFailed,
                  )
                : null,
          ),
          _tiles(context, stopped.take(30).toList(), hold),
          if (stopped.length > 30)
            Text(
              'And ${stopped.length - 30} more.',
              style: YfType.caption.copyWith(color: context.yf.inkSoft),
            ),
        ],
        if (done.isNotEmpty) ...[
          YfSection(
            'Finished',
            trailing: done.length > 6
                ? YfQuietButton(
                    label: 'All ${done.length}',
                    icon: Ph.books,
                    expand: false,
                    onPage: true,
                    onTap:
                        widget.onLibrary ??
                        () => pushPage(context, const LibraryPage()),
                  )
                : null,
          ),
          _tiles(context, done.take(6).toList(), hold),
        ],
        if (empty) ...[
          const SizedBox(height: 40),
          const _Rings(),
          Text(
            isPhone
                ? 'Or share a link from any app to yfdm.'
                : 'Or drop a link anywhere on this window.',
            style: YfType.caption.copyWith(color: context.yf.inkSoft),
          ),
        ],
      ],
    );
  }

  Widget _tiles(BuildContext context, List<DownloadItem> items, Hold? hold) =>
      Column(
        spacing: YfSpace.cards,
        children: [
          for (final i in items)
            ItemTile(
              key: ValueKey(i.id),
              item: i,
              hold: hold,
              onTap: () => i.state == ItemState.done
                  ? openItem(context, i)
                  : showItemSheet(context, i),
              onMenu: () => showItemSheet(context, i),
              onAction: () => primaryAction(context, i),
            ),
        ],
      );
}

/// Waiting downloads, in an order the user can drag.
class _Queue extends StatelessWidget {
  const _Queue({required this.items, required this.hold});
  final List<DownloadItem> items;
  final Hold? hold;

  @override
  Widget build(BuildContext context) {
    final d = context.core.downloads;
    // A long queue shows its start; the rest follows as it empties.
    final shown = items.take(100).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReorderableListView.builder(
          shrinkWrap: true,
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: shown.length,
          onReorderItem: (from, to) => d.moveInQueue(shown[from].id, to),
          proxyDecorator: (child, _, _) =>
              Material(color: Colors.transparent, child: child),
          itemBuilder: (context, n) {
            final i = shown[n];
            final tile = Padding(
              padding: const EdgeInsets.only(bottom: YfSpace.cards),
              child: ItemTile(
                item: i,
                hold: hold,
                onTap: () => showItemSheet(context, i),
                onAction: () => primaryAction(context, i),
              ),
            );
            return isPhone
                ? ReorderableDelayedDragStartListener(
                    key: ValueKey(i.id),
                    index: n,
                    child: tile,
                  )
                : ReorderableDragStartListener(
                    key: ValueKey(i.id),
                    index: n,
                    child: tile,
                  );
          },
        ),
        Text(
          items.length > shown.length
              ? 'And ${items.length - shown.length} more. '
              : (isPhone
                    ? 'Hold one to move it in the queue.'
                    : 'Drag to change the order.'),
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
      ],
    );
  }
}

class _SpeedPill extends StatelessWidget {
  const _SpeedPill(this.speed);
  final double speed;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return YfCard(
      radius: YfRadii.badge,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        spacing: YfSpace.s,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
          ),
          Text(
            fmt.speed(speed),
            style: YfType.numberSmall.copyWith(color: c.ink),
          ),
        ],
      ),
    );
  }
}

class _LinkField extends StatelessWidget {
  const _LinkField({
    required this.controller,
    required this.focus,
    required this.onSubmit,
    required this.onPaste,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onSubmit;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final typed = controller.text.trim().isNotEmpty;
    final search = typed && isSearch(controller.text);
    return YfField(
      controller: controller,
      focusNode: focus,
      hint: 'Paste a link or search',
      icon: search ? Ph.magnifyingGlass : Ph.linkSimple,
      onPage: true,
      keyboard: TextInputType.webSearch,
      onSubmitted: (_) => onSubmit(),
      trailing: YfPress(
        onTap: typed ? onSubmit : onPaste,
        radius: YfRadii.badge,
        color: typed ? c.accent : c.accentSoft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Text(
            search
                ? 'Search'
                : typed
                ? 'Get it'
                : 'Paste',
            style: YfType.strong.copyWith(
              color: typed ? c.onAccent : c.accentText,
            ),
          ),
        ),
      ),
    );
  }
}

class _Copied extends StatelessWidget {
  const _Copied({
    required this.url,
    required this.onOpen,
    required this.onClose,
  });
  final String url;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return YfCard(
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      child: Row(
        spacing: YfSpace.m,
        children: [
          const YfBadge(Ph.clipboardText),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You copied a link',
                  style: YfType.strong.copyWith(color: c.ink),
                ),
                Text(
                  hostLabel(url),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.caption.copyWith(color: c.inkSoft),
                ),
              ],
            ),
          ),
          YfIconButton(icon: Ph.x, label: 'Not this one', onTap: onClose),
        ],
      ),
    );
  }
}

/// The other ways in. On desktop most of them live in the sidebar.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) => YfChips<Widget Function()>(
    scroll: true,
    choices: [
      YfChoice(BatchPage.new, 'Many links', icon: Ph.listPlus),
      if (BrowserPage.available)
        YfChoice(BrowserPage.new, 'Browser', icon: Ph.globe),
      if (!wide) ...[
        YfChoice(FollowingPage.new, 'Following', icon: Ph.bell),
        YfChoice(ConvertPage.new, 'Convert', icon: Ph.arrowsClockwise),
      ],
    ],
    value: null,
    onChanged: (make) => pushPage(context, make()),
  );
}

class _Rings extends StatelessWidget {
  const _Rings();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 120,
      child: CustomPaint(
        painter: _RingsPainter(context.yf.accent, context.yf.line),
      ),
    ),
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.accent, this.line);
  final Color accent;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(38, size.height * 0.96);
    for (var i = 0; i < 6; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: 26.0 + i * 24),
        math.pi,
        math.pi,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = i == 0 ? 2.5 : 1.2
          ..color = i == 0
              ? accent
              : Color.lerp(
                  accent,
                  line,
                  i / 5,
                )!.withValues(alpha: 1 - i * 0.13),
      );
    }
    canvas.drawCircle(c, 7, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.accent != accent;
}

/// Links dropped on the window: text, or a shortcut file from a browser.
class DropLinks extends StatefulWidget {
  const DropLinks({super.key, required this.child});
  final Widget child;

  @override
  State<DropLinks> createState() => _DropLinksState();
}

class _DropLinksState extends State<DropLinks> {
  bool _over = false;

  Future<void> _drop(DropDoneDetails d) async {
    setState(() => _over = false);
    final media = <String>[];
    for (final f in d.files) {
      final ext = f.path.split('.').last.toLowerCase();
      if (const {
        'mp4',
        'mkv',
        'mov',
        'webm',
        'avi',
        'mp3',
        'm4a',
        'flac',
        'wav',
        'opus',
        'ogg',
      }.contains(ext)) {
        media.add(f.path);
        continue;
      }
      try {
        final file = File(f.path);
        if (file.lengthSync() > 1 << 20) continue;
        final text = await file.readAsString();
        final urls = extractUrls(text);
        if (urls.isNotEmpty) {
          Intake.instance.push(urls.length == 1 ? urls.first : urls.join('\n'));
          return;
        }
      } catch (_) {
        // Not a text file.
      }
    }
    if (!mounted) return;
    if (media.isNotEmpty) {
      pushPage(context, ConvertPage(files: media));
    } else {
      showYfToast(context, 'Drop a link, or a video or song to convert');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: _drop,
      child: Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _over ? 1 : 0,
                duration: YfMotion.quick,
                child: ColoredBox(
                  color: c.accentSoft,
                  child: Center(
                    child: Text(
                      'Drop it',
                      style: YfType.display.copyWith(color: c.accentText),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
