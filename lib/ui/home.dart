import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;

import 'icons.dart';

import 'package:share_plus/share_plus.dart';

import '../app/theme.dart';
import '../core/downloads.dart';
import '../core/intake.dart';
import '../core/models.dart';
import '../core/prefs.dart';
import '../core/resolver.dart';
import 'download_tile.dart';
import 'fmt.dart' as fmt;
import 'kit.dart';
import 'link_sheet.dart';
import 'settings_sheet.dart';

class Home extends StatefulWidget {
  const Home({
    super.key,
    required this.downloads,
    required this.prefs,
    required this.resolver,
  });
  final Downloads downloads;
  final Prefs prefs;
  final Resolver resolver;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final _field = TextEditingController();
  final _focus = FocusNode();
  String? _clipUrl;
  String? _dismissedClip;
  bool _dragging = false;
  StreamSubscription<String>? _intake;

  Downloads get dl => widget.downloads;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _field.addListener(() => setState(() {}));
    _intake = Intake.instance.links.listen(_open);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboard());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _intake?.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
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
      if (mounted &&
          url != null &&
          url != _dismissedClip &&
          dl.items.every((i) => i.sourceUrl != url)) {
        setState(() => _clipUrl = url);
      }
    } catch (_) {}
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final url = extractUrl(data?.text ?? '');
    if (url != null) {
      _open(url);
    } else if (mounted) {
      _toast('The clipboard has no link in it');
    }
  }

  void _submit() {
    final url = extractUrl(_field.text);
    if (url == null) {
      _toast('That doesn\'t look like a link');
      return;
    }
    _open(url);
  }

  void _open(String url) {
    _field.clear();
    _focus.unfocus();
    setState(() {
      _dismissedClip = url;
      _clipUrl = null;
    });
    showLinkSheet(
      context,
      url: url,
      downloads: dl,
      resolver: widget.resolver,
      prefs: widget.prefs,
    );
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _onDrop(DropDoneDetails d) async {
    setState(() => _dragging = false);
    for (final f in d.files) {
      try {
        final text = await File(f.path).readAsString();
        final m =
            RegExp(r'URL=(.+)').firstMatch(text)?.group(1) ??
            RegExp(r'<string>(https?://[^<]+)</string>')
                .firstMatch(text)
                ?.group(1) ??
            text;
        final url = extractUrl(m);
        if (url != null) {
          _open(url);
          return;
        }
      } catch (_) {}
    }
    _toast('Drop a link or a shortcut to one');
  }

  // ---- item actions -------------------------------------------------------

  Future<void> _openFile(DownloadItem i) async {
    if (!dl.fileExists(i)) {
      _toast('The file was moved or deleted');
      return;
    }
    final r = await OpenFilex.open(i.path!);
    if (r.type != ResultType.done && mounted) {
      _toast('No app here can open this file');
    }
  }

  Future<void> _reveal(DownloadItem i) async {
    final path = i.path!;
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else {
      await Process.run('xdg-open', [p.dirname(path)]);
    }
  }

  Future<void> _saveToPhotos(DownloadItem i) async {
    try {
      if (!await Gal.hasPermission(toAlbum: true)) {
        await Gal.requestPermission(toAlbum: true);
      }
      if (i.kind == ChoiceKind.image) {
        await Gal.putImage(i.path!, album: 'yfdm');
      } else {
        await Gal.putVideo(i.path!, album: 'yfdm');
      }
      _toast('Saved to Photos');
    } catch (_) {
      _toast('Photos couldn\'t take this file');
    }
  }

  void _primary(DownloadItem i) {
    switch (i.state) {
      case ItemState.running ||
          ItemState.queued ||
          ItemState.merging ||
          ItemState.preparing:
        dl.pause(i.id);
      case ItemState.paused:
        dl.resume(i.id);
      case ItemState.failed:
        dl.retry(i.id);
      case ItemState.done:
        _openFile(i);
    }
  }

  void _menu(DownloadItem i) {
    final mobile = Platform.isAndroid || Platform.isIOS;
    final done = i.state == ItemState.done && dl.fileExists(i);
    final canPhotos =
        mobile &&
        done &&
        (i.kind == ChoiceKind.image ||
            ((i.kind == ChoiceKind.video || i.kind == ChoiceKind.videoOnly) &&
                const [
                  'mp4',
                  'mov',
                  'm4v',
                ].contains(p.extension(i.path!).replaceFirst('.', ''))));
    final p0 = context.p;
    Widget sheet(BuildContext context) {
      Widget row(
        IconData icon,
        String label,
        VoidCallback onTap, {
        bool warn = false,
      }) => Press(
        onTap: () {
          Navigator.pop(context);
          onTap();
        },
        radius: 14,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 21, color: warn ? p0.warn : p0.ink),
              const SizedBox(width: 14),
              Text(
                label,
                style: Type.bodyStrong.copyWith(color: warn ? p0.warn : p0.ink),
              ),
            ],
          ),
        ),
      );
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Text(
                  i.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Type.title.copyWith(color: p0.ink),
                ),
              ),
              if (done)
                row(
                  PhosphorIconsRegular.arrowSquareOut,
                  'Open',
                  () => _openFile(i),
                ),
              if (done && !mobile)
                row(
                  PhosphorIconsRegular.folderOpen,
                  'Show in folder',
                  () => _reveal(i),
                ),
              if (canPhotos)
                row(
                  PhosphorIconsRegular.images,
                  'Save to Photos',
                  () => _saveToPhotos(i),
                ),
              if (done)
                row(
                  PhosphorIconsRegular.shareNetwork,
                  'Share',
                  () => SharePlus.instance.share(
                    ShareParams(files: [XFile(i.path!)]),
                  ),
                ),
              if (i.state == ItemState.paused || i.state == ItemState.failed)
                row(PhosphorIconsRegular.play, 'Resume', () => _primary(i)),
              if (i.isActive)
                row(PhosphorIconsRegular.pause, 'Pause', () => dl.pause(i.id)),
              row(PhosphorIconsRegular.link, 'Copy link', () {
                Clipboard.setData(ClipboardData(text: i.sourceUrl));
                _dismissedClip = i.sourceUrl;
                _toast('Link copied');
              }),
              row(
                i.state == ItemState.done
                    ? PhosphorIconsRegular.x
                    : PhosphorIconsRegular.trash,
                i.state == ItemState.done
                    ? 'Remove from list'
                    : 'Cancel download',
                () => dl.remove(i.id),
                warn: i.state != ItemState.done,
              ),
            ],
          ),
        ),
      );
    }

    if (isWide(context)) {
      showDialog(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: p0.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.only(top: 18),
              child: sheet(context),
            ),
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        backgroundColor: p0.surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: sheet,
      );
    }
  }

  // ---- build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final wide = isWide(context);
    final hPad = wide ? 32.0 : 20.0;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true): _paste,
      },
      child: DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: _onDrop,
        child: Scaffold(
          body: Stack(
            children: [
              SafeArea(
                bottom: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListenableBuilder(
                      listenable: dl,
                      builder: (context, _) => _content(context, hPad),
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _dragging ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Container(
                    color: p.accent.withValues(alpha: 0.12),
                    alignment: Alignment.center,
                    child: Text(
                      'Drop to download',
                      style: Type.headline.copyWith(color: p.accent),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, double hPad) {
    final p = context.p;
    final items = dl.items;
    final empty = items.isEmpty;
    final active = dl.activeCount;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            Platform.isMacOS ? 34 : 14,
            hPad - 6,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                const _Wordmark(),
                const Spacer(),
                RoundIconButton(
                  icon: PhosphorIconsRegular.slidersHorizontal,
                  tooltip: 'Settings',
                  onTap: () => showSettingsSheet(
                    context,
                    prefs: widget.prefs,
                    downloads: dl,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          sliver: SliverToBoxAdapter(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              child: empty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 44, bottom: 26),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Drop a link.\nTake it with you.',
                            style: Type.display.copyWith(color: p.ink),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Videos, songs, files and whole pages, from anywhere on the web.',
                            style: Type.body.copyWith(color: p.inkSoft),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox(height: 22, width: double.infinity),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          sliver: SliverToBoxAdapter(
            child: _LinkField(
              controller: _field,
              focus: _focus,
              onSubmit: _submit,
              onPaste: _paste,
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          sliver: SliverToBoxAdapter(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: _clipUrl == null
                  ? const SizedBox(height: 0, width: double.infinity)
                  : Padding(
                      key: ValueKey(_clipUrl),
                      padding: const EdgeInsets.only(top: 10),
                      child: _ClipSuggestion(
                        url: _clipUrl!,
                        onUse: () => _open(_clipUrl!),
                        onDismiss: () => setState(() {
                          _dismissedClip = _clipUrl;
                          _clipUrl = null;
                        }),
                      ),
                    ),
            ),
          ),
        ),
        if (!empty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 30, hPad, 12),
            sliver: SliverToBoxAdapter(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Downloads',
                    style: Type.headline.copyWith(color: p.ink, fontSize: 24),
                  ),
                  const Spacer(),
                  Text(
                    active > 0
                        ? [
                            '$active active',
                            fmt.speed(dl.totalSpeed),
                          ].where((s) => s.isNotEmpty).join('  ·  ')
                        : '${items.length} saved',
                    style: Type.numberSmall.copyWith(color: p.inkSoft),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            sliver: SliverList.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final i = items[index];
                return Dismissible(
                  key: ValueKey(i.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 24),
                    decoration: BoxDecoration(
                      color: p.warn.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Icon(PhosphorIconsRegular.trash, color: p.warn),
                  ),
                  onDismissed: (_) => dl.remove(i.id),
                  child: DownloadTile(
                    item: i,
                    onTap: () => _menu(i),
                    onMenu: () => _menu(i),
                    onAction: () => _primary(i),
                  ),
                );
              },
            ),
          ),
          if (items.any((i) => i.state == ItemState.done))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 0),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: TextButton(
                    onPressed: dl.clearFinished,
                    child: Text(
                      'Clear finished',
                      style: Type.bodyStrong.copyWith(color: p.inkSoft),
                    ),
                  ),
                ),
              ),
            ),
        ] else
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(hPad, 24, hPad, 30),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _Rings(),
                  const SizedBox(height: 18),
                  Text(
                    Platform.isAndroid || Platform.isIOS
                        ? 'Or share a link to yfdm from any app.'
                        : 'Or drop a link anywhere on this window.',
                    style: Type.caption.copyWith(color: p.inkFaint),
                  ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(height: 40 + MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Semantics(
      label: 'yfdm',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            'yfdm',
            style: Type.title.copyWith(
              color: p.ink,
              fontSize: 22,
              letterSpacing: -0.6,
              fontVariations: const [
                FontVariation('wght', 780),
                FontVariation('wdth', 76),
                FontVariation('opsz', 24),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: p.accent,
                shape: BoxShape.circle,
              ),
            ),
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
    final p = context.p;
    final hasText = controller.text.trim().isNotEmpty;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 64,
        padding: const EdgeInsets.only(left: 18, right: 8),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: focus.hasFocus ? p.accent : p.line,
            width: focus.hasFocus ? 1.6 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: p.ink.withValues(alpha: focus.hasFocus ? 0.08 : 0.04),
              blurRadius: 30,
              spreadRadius: -8,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              PhosphorIconsRegular.linkSimple,
              size: 22,
              color: focus.hasFocus ? p.accent : p.inkFaint,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focus,
                onSubmitted: (_) => onSubmit(),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                style: Type.body.copyWith(color: p.ink, fontSize: 16),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Paste a link',
                  hintStyle: Type.body.copyWith(
                    color: p.inkFaint,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (c, a) => ScaleTransition(
                scale: a,
                child: FadeTransition(opacity: a, child: c),
              ),
              child: hasText
                  ? RoundIconButton(
                      key: const ValueKey('go'),
                      icon: PhosphorIconsBold.arrowRight,
                      tooltip: 'Get it',
                      filled: true,
                      onTap: onSubmit,
                      size: 46,
                    )
                  : Press(
                      key: const ValueKey('paste'),
                      onTap: onPaste,
                      radius: 14,
                      color: p.accentSoft,
                      semanticLabel: 'Paste link',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Text(
                          'Paste',
                          style: Type.bodyStrong.copyWith(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? p.accent
                                : const Color(0xFF07665C),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClipSuggestion extends StatelessWidget {
  const _ClipSuggestion({
    required this.url,
    required this.onUse,
    required this.onDismiss,
  });
  final String url;
  final VoidCallback onUse;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Press(
      onTap: onUse,
      radius: 18,
      color: p.raised,
      semanticLabel: 'Use copied link',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
        child: Row(
          children: [
            Icon(PhosphorIconsRegular.clipboardText, size: 19, color: p.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Copied link  ',
                      style: Type.caption.copyWith(color: p.inkSoft),
                    ),
                    TextSpan(
                      text: url.replaceFirst(RegExp(r'^https?://(www\.)?'), ''),
                      style: Type.caption.copyWith(
                        color: p.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              onPressed: onDismiss,
              icon: Icon(PhosphorIconsRegular.x, size: 16, color: p.inkFaint),
            ),
          ],
        ),
      ),
    );
  }
}

/// Quiet concentric arcs: ripples where a link lands.
class _Rings extends StatelessWidget {
  const _Rings();

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return SizedBox(
      height: 120,
      width: double.infinity,
      child: CustomPaint(painter: _RingsPainter(p.accent, p.line)),
    );
  }
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.accent, this.line);
  final Color accent;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.12, size.height * 1.05);
    for (var i = 0; i < 6; i++) {
      final r = 26.0 + i * 24;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = i == 0 ? 2.5 : 1.2
        ..color = i == 0
            ? accent
            : Color.lerp(
                accent,
                line,
                (i / 5).clamp(0, 1),
              )!.withValues(alpha: 1 - i * 0.13);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        math.pi,
        math.pi,
        false,
        paint,
      );
    }
    canvas.drawCircle(c, 7, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _RingsPainter old) => old.accent != accent;
}
