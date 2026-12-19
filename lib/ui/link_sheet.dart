import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import 'package:url_launcher/url_launcher.dart';

import '../app/theme.dart';
import '../core/cookies.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import '../core/prefs.dart';
import '../core/resolver.dart';
import 'fmt.dart' as fmt;
import 'kit.dart';
import 'sign_in.dart';

/// Open the sheet that turns a link into choices.
Future<void> showLinkSheet(
  BuildContext context, {
  required String url,
  required Downloads downloads,
  required Resolver resolver,
  required Prefs prefs,
}) {
  final child = LinkSheet(
    url: url,
    downloads: downloads,
    resolver: resolver,
    prefs: prefs,
  );
  if (isWide(context)) {
    return showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (context) => Dialog(
        backgroundColor: context.p.surface,
        insetPadding: const EdgeInsets.all(32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760),
          child: child,
        ),
      ),
    );
  }
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.p.surface,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
    ),
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.92,
      ),
      child: child,
    ),
  );
}

enum Mode { video, audio, videoOnly }

class LinkSheet extends StatefulWidget {
  const LinkSheet({
    super.key,
    required this.url,
    required this.downloads,
    required this.resolver,
    required this.prefs,
  });
  final String url;
  final Downloads downloads;
  final Resolver resolver;
  final Prefs prefs;

  @override
  State<LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<LinkSheet> {
  LinkResult? _result;
  Mode _mode = Mode.video;
  Choice? _choice;
  final Set<String> _images = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _result = null);
    LinkResult r;
    try {
      r = await widget.resolver.resolve(widget.url);
    } catch (_) {
      r = LinkResult(
        url: widget.url,
        kind: LinkKind.problem,
        issue: Issue.unreachable,
      );
    }
    if (!mounted) return;
    setState(() {
      _result = r;
      _mode = r.video.isNotEmpty
          ? Mode.video
          : (r.audio.isNotEmpty ? Mode.audio : Mode.videoOnly);
      _choice = _defaultFor(r, _mode);
    });
  }

  List<Choice> _list(LinkResult r, Mode m) => switch (m) {
    Mode.video => r.video,
    Mode.audio => r.audio,
    Mode.videoOnly => r.videoOnly,
  };

  Choice? _defaultFor(LinkResult r, Mode m) {
    final list = _list(r, m);
    if (list.isEmpty) return null;
    if (m == Mode.audio) return list.first;
    // 1080p is the sweet spot; otherwise the best available below it, else the top.
    final good = list.where((c) => (c.height ?? 0) <= 1080).toList();
    return good.isNotEmpty ? good.first : list.first;
  }

  Future<void> _signIn() async {
    final ok = await signInFor(
      context,
      _result!.url,
      signIns: SignIns.instance,
      prefs: widget.prefs,
    );
    if (ok && mounted) _load();
  }

  Widget _signInButton(LinkResult r) => PrimaryButton(
    icon: PhosphorIconsRegular.lockKey,
    label: SignIns.inAppBrowser
        ? 'Sign in to ${hostLabel(r.url)}'
        : 'Use my browser\'s sign-in',
    onTap: _signIn,
  );

  void _start(Choice c) {
    widget.downloads.add(_result!, c);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isWide(context))
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Container(
                width: 38,
                height: 4.5,
                decoration: BoxDecoration(
                  color: p.line,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          Flexible(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 340),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOut,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0, 0.02),
                      end: Offset.zero,
                    ).animate(a),
                    child: child,
                  ),
                ),
                child: _result == null
                    ? _Looking(url: widget.url)
                    : _content(_result!),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(LinkResult r) {
    final body = switch (r.kind) {
      LinkKind.media => _media(r),
      LinkKind.file => _file(r),
      LinkKind.page => _page(r),
      LinkKind.playlist => _playlist(r),
      LinkKind.problem => _problem(r),
    };
    return SingleChildScrollView(
      key: ValueKey(r.kind),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        20 + MediaQuery.paddingOf(context).bottom,
      ),
      child: body,
    );
  }

  // ---- media --------------------------------------------------------------

  Widget _media(LinkResult r) {
    final p = context.p;
    final modes = [
      if (r.video.isNotEmpty) Mode.video,
      if (r.audio.isNotEmpty) Mode.audio,
      if (r.videoOnly.isNotEmpty) Mode.videoOnly,
    ];
    final list = _list(r, _mode);
    final c = _choice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(result: r),
        const SizedBox(height: 20),
        if (modes.length > 1) ...[
          Segmented<Mode>(
            values: modes,
            labels: [
              for (final m in modes)
                switch (m) {
                  Mode.video => 'Video',
                  Mode.audio => 'Audio',
                  Mode.videoOnly => 'Video only',
                },
            ],
            value: _mode,
            onChanged: (m) => setState(() {
              _mode = m;
              _choice = _defaultFor(r, m);
            }),
          ),
          const SizedBox(height: 14),
        ],
        _QualityGrid(
          choices: list,
          selected: c,
          onSelect: (x) => setState(() => _choice = x),
        ),
        if (c != null) ...[
          const SizedBox(height: 12),
          Text(c.detail, style: Type.caption.copyWith(color: p.inkSoft)),
          const SizedBox(height: 18),
          PrimaryButton(
            icon: PhosphorIconsBold.arrowDown,
            label: switch (c.kind) {
              ChoiceKind.audio => 'Download audio',
              ChoiceKind.videoOnly => 'Download video only',
              _ => 'Download ${c.label == 'Best' ? 'video' : c.label}',
            },
            trailing: c.size == null ? null : fmt.bytes(c.size),
            onTap: () => _start(c),
          ),
        ],
        if (r.isLive) ...[
          const SizedBox(height: 12),
          _Note(
            icon: PhosphorIconsRegular.broadcast,
            text: 'This is live. You get what has aired up to now.',
          ),
        ],
        if (r.images.length > 1 || r.files.isNotEmpty) ...[
          const SizedBox(height: 26),
          _alsoOnPage(r),
        ],
      ],
    );
  }

  Widget _alsoOnPage(LinkResult r) {
    final p = context.p;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Also on this page',
          style: Type.title.copyWith(color: p.ink, fontSize: 17),
        ),
        const SizedBox(height: 12),
        if (r.images.isNotEmpty)
          _ImageGrid(
            images: r.images.take(9).toList(),
            selected: _images,
            onToggle: _toggleImage,
          ),
        if (_images.isNotEmpty) ...[
          const SizedBox(height: 12),
          QuietButton(
            label:
                'Download ${_images.length} ${_images.length == 1 ? 'image' : 'images'}',
            icon: PhosphorIconsBold.arrowDown,
            onTap: _downloadImages,
          ),
        ],
        for (final f in r.files.take(6))
          _FileRow(choice: f, onTap: () => _start(f)),
      ],
    );
  }

  void _toggleImage(String key) => setState(
    () => _images.contains(key) ? _images.remove(key) : _images.add(key),
  );

  void _downloadImages() {
    final r = _result!;
    for (final c in r.images.where((c) => _images.contains(c.key))) {
      widget.downloads.add(r, c);
    }
    Navigator.of(context).pop();
  }

  // ---- file ---------------------------------------------------------------

  Widget _file(LinkResult r) {
    final p = context.p;
    final c = r.files.first;
    final ext = c.plan.ext.toUpperCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              width: 76,
              height: 92,
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.bottomLeft,
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(
                    iconFor(ChoiceKind.file, ext: c.plan.ext),
                    color: p.accent,
                    size: 24,
                  ),
                  Text(
                    ext.length > 5 ? ext.substring(0, 5) : ext,
                    style: Type.title.copyWith(color: p.accent, fontSize: 16),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.label,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Type.title.copyWith(color: p.ink),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (c.size != null) fmt.bytes(c.size),
                      r.site ?? '',
                    ].where((s) => s.isNotEmpty).join('  ·  '),
                    style: Type.caption.copyWith(color: p.inkSoft),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        PrimaryButton(
          icon: PhosphorIconsBold.arrowDown,
          label: 'Download file',
          trailing: fmt.bytes(c.size),
          onTap: () => _start(c),
        ),
      ],
    );
  }

  // ---- page ---------------------------------------------------------------

  Widget _page(LinkResult r) {
    final p = context.p;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(result: r, compact: r.thumbnail == null),
        const SizedBox(height: 16),
        _IssueCard(issue: r.issue ?? Issue.nothingFound, url: r.url),
        if (r.issue == Issue.signIn) ...[
          const SizedBox(height: 12),
          _signInButton(r),
        ],
        if (r.images.isNotEmpty) ...[
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Images',
                  style: Type.title.copyWith(color: p.ink, fontSize: 17),
                ),
              ),
              Text(
                '${r.images.length}',
                style: Type.numberSmall.copyWith(color: p.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ImageGrid(
            images: r.images.take(30).toList(),
            selected: _images,
            onToggle: _toggleImage,
          ),
          if (_images.isNotEmpty) ...[
            const SizedBox(height: 12),
            PrimaryButton(
              icon: PhosphorIconsBold.arrowDown,
              label:
                  'Download ${_images.length} ${_images.length == 1 ? 'image' : 'images'}',
              onTap: _downloadImages,
            ),
          ],
        ],
        if (r.files.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text('Files', style: Type.title.copyWith(color: p.ink, fontSize: 17)),
          const SizedBox(height: 6),
          for (final f in r.files.take(20))
            _FileRow(choice: f, onTap: () => _start(f)),
        ],
        if (r.page != null) ...[
          const SizedBox(height: 22),
          QuietButton(
            label: 'Save the page',
            icon: PhosphorIconsRegular.browser,
            onTap: () => _start(r.page!),
          ),
        ],
      ],
    );
  }

  // ---- playlist -----------------------------------------------------------

  Widget _playlist(LinkResult r) {
    final p = context.p;
    final n = r.entries.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(result: r, subtitle: '$n ${n == 1 ? 'item' : 'items'}'),
        const SizedBox(height: 16),
        for (final e in r.entries.take(5))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Artwork(
                  url: e.thumbnail,
                  icon: PhosphorIconsRegular.filmStrip,
                  size: 44,
                  radius: 11,
                  iconSize: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.body.copyWith(color: p.ink),
                  ),
                ),
                if (e.duration != null)
                  Text(
                    fmt.duration(e.duration),
                    style: Type.numberSmall.copyWith(color: p.inkSoft),
                  ),
              ],
            ),
          ),
        if (n > 5)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'and ${n - 5} more',
              style: Type.caption.copyWith(color: p.inkSoft),
            ),
          ),
        const SizedBox(height: 20),
        PrimaryButton(
          icon: PhosphorIconsBold.arrowDown,
          label: 'Download all as video',
          onTap: () {
            widget.downloads.addPlaylist(r, audioOnly: false);
            Navigator.of(context).pop();
          },
        ),
        const SizedBox(height: 10),
        QuietButton(
          label: 'Download all as audio',
          icon: PhosphorIconsRegular.waveform,
          onTap: () {
            widget.downloads.addPlaylist(r, audioOnly: true);
            Navigator.of(context).pop();
          },
        ),
      ],
    );
  }

  // ---- problem ------------------------------------------------------------

  Widget _problem(LinkResult r) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        _IssueCard(
          issue: r.issue ?? Issue.unreachable,
          url: r.url,
          large: true,
        ),
        const SizedBox(height: 18),
        if (r.issue == Issue.signIn) ...[
          _signInButton(r),
          const SizedBox(height: 10),
          QuietButton(
            label: 'Try again',
            icon: PhosphorIconsBold.arrowClockwise,
            onTap: _load,
          ),
        ] else
          PrimaryButton(
            icon: PhosphorIconsBold.arrowClockwise,
            label: 'Try again',
            onTap: _load,
          ),
        const SizedBox(height: 10),
        QuietButton(
          label: 'Open in browser',
          icon: PhosphorIconsRegular.globe,
          onTap: () =>
              launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication),
        ),
      ],
    );
  }
}

class _Looking extends StatefulWidget {
  const _Looking({required this.url});
  final String url;

  @override
  State<_Looking> createState() => _LookingState();
}

class _LookingState extends State<_Looking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Padding(
      key: const ValueKey('looking'),
      padding: const EdgeInsets.fromLTRB(24, 30, 24, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Looking at', style: Type.caption.copyWith(color: p.inkSoft)),
          const SizedBox(height: 4),
          Text(
            hostLabel(widget.url),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Type.headline.copyWith(color: p.ink),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 26,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => CustomPaint(
                painter: _SwellPainter(_c.value, p.accent, p.line),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            widget.url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Type.caption.copyWith(color: p.inkFaint),
          ),
        ],
      ),
    );
  }
}

/// A calm swell travelling along a line while a link is read.
class _SwellPainter extends CustomPainter {
  _SwellPainter(this.t, this.accent, this.track);
  final double t;
  final Color accent;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()
        ..color = track
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    final center = t * (size.width + 160) - 80;
    final path = Path();
    var started = false;
    for (
      double x = math.max(0, center - 80);
      x <= math.min(size.width, center + 80);
      x += 2
    ) {
      final d = (x - center) / 80;
      final envelope = math.exp(-d * d * 3);
      final y = mid - math.sin(d * math.pi * 2.2) * 9 * envelope;
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_SwellPainter old) => old.t != t;
}

class _Header extends StatelessWidget {
  const _Header({required this.result, this.compact = false, this.subtitle});
  final LinkResult result;
  final bool compact;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final r = result;
    final meta = [
      r.site,
      r.uploader,
      subtitle ?? fmt.duration(r.duration),
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact && r.thumbnail != null) ...[
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Artwork(
                  url: r.thumbnail,
                  icon: PhosphorIconsRegular.filmStrip,
                  radius: 20,
                  iconSize: 34,
                ),
                if (r.duration != null)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        fmt.duration(r.duration),
                        style: Type.numberSmall.copyWith(
                          color: Colors.white,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(
          r.title ?? hostLabel(r.url),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Type.title.copyWith(color: p.ink),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            meta.join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Type.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }
}

class _QualityGrid extends StatelessWidget {
  const _QualityGrid({
    required this.choices,
    required this.selected,
    required this.onSelect,
  });
  final List<Choice> choices;
  final Choice? selected;
  final ValueChanged<Choice> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth > 460 ? 5 : 4;
        final w = (c.maxWidth - (cols - 1) * 8) / cols;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final ch in choices)
              SizedBox(
                width: choices.length <= 2 && ch.kind == ChoiceKind.audio
                    ? (c.maxWidth - 8) / 2
                    : w,
                child: _QualityChip(
                  choice: ch,
                  selected: identical(ch, selected) || ch.key == selected?.key,
                  onTap: () => onSelect(ch),
                  p: p,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip({
    required this.choice,
    required this.selected,
    required this.onTap,
    required this.p,
  });
  final Choice choice;
  final bool selected;
  final VoidCallback onTap;
  final Palette p;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? p.onAccent : p.ink;
    return Semantics(
      selected: selected,
      child: Press(
        onTap: onTap,
        radius: 16,
        semanticLabel: '${choice.label} ${fmt.bytes(choice.size)}',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? p.accent : p.raised,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                choice.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.bodyStrong.copyWith(color: fg, fontSize: 15.5),
              ),
              const SizedBox(height: 2),
              Text(
                choice.size == null
                    ? (choice.kind == ChoiceKind.audio
                          ? choice.detail.split(' · ').first
                          : ' ')
                    : fmt.bytes(choice.size),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.numberSmall.copyWith(
                  color: fg.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImageGrid extends StatelessWidget {
  const _ImageGrid({
    required this.images,
    required this.selected,
    required this.onToggle,
  });
  final List<Choice> images;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final c in images)
          Press(
            onTap: () => onToggle(c.key),
            radius: 14,
            semanticLabel: 'Image ${c.label}',
            child: Stack(
              fit: StackFit.expand,
              children: [
                Artwork(
                  url: c.url,
                  icon: PhosphorIconsRegular.image,
                  radius: 14,
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected.contains(c.key)
                          ? p.accent
                          : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                if (selected.contains(c.key))
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      decoration: BoxDecoration(
                        color: p.accent,
                        shape: BoxShape.circle,
                      ),
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        PhosphorIconsBold.check,
                        size: 14,
                        color: p.onAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.choice, required this.onTap});
  final Choice choice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Press(
      onTap: onTap,
      radius: 14,
      semanticLabel: 'Download ${choice.label}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                iconFor(ChoiceKind.file, ext: choice.plan.ext),
                size: 19,
                color: p.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                choice.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Type.body.copyWith(color: p.ink),
              ),
            ),
            Icon(PhosphorIconsRegular.arrowDown, size: 18, color: p.inkSoft),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Row(
      children: [
        Icon(icon, size: 16, color: p.inkSoft),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Type.caption.copyWith(color: p.inkSoft)),
        ),
      ],
    );
  }
}

class _IssueCard extends StatelessWidget {
  const _IssueCard({
    required this.issue,
    required this.url,
    this.large = false,
  });
  final Issue issue;
  final String url;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final host = hostLabel(url);
    final (IconData icon, String title, String body) = switch (issue) {
      Issue.signIn => (
        PhosphorIconsRegular.lockKey,
        'This one is behind a sign-in',
        '$host only shows it to signed-in accounts. Anything public on the page is below.',
      ),
      Issue.region => (
        PhosphorIconsRegular.globeHemisphereWest,
        'Not available in your region',
        '$host limits this to other countries. What the page shows publicly is below.',
      ),
      Issue.gone => (
        PhosphorIconsRegular.ghost,
        'This post is gone',
        'It was removed or made private on $host.',
      ),
      Issue.protected => (
        PhosphorIconsRegular.shieldCheck,
        'This stream is copy-protected',
        'Protected streams can\'t be saved. The page itself is still yours to keep.',
      ),
      Issue.unreachable => (
        PhosphorIconsRegular.wifiSlash,
        'Couldn\'t reach this link',
        'Check the address or your connection, then try again.',
      ),
      Issue.nothingFound => (
        PhosphorIconsRegular.magnifyingGlass,
        'No video or audio here',
        'You can still keep the page, its images and its files.',
      ),
    };
    return Container(
      padding: EdgeInsets.all(large ? 20 : 16),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: large ? 28 : 22, color: p.accent),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: (large ? Type.title : Type.bodyStrong).copyWith(
                    color: p.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(body, style: Type.caption.copyWith(color: p.inkSoft)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
