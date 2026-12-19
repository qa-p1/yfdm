import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import '../app/theme.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import 'fmt.dart' as fmt;
import 'kit.dart';
import 'tide.dart';
import 'tint.dart';

String errorText(String? kind) => switch (kind) {
  'expired' => 'The link expired. Tap to try again',
  'disk' => 'Not enough space on this device',
  'permission' => 'Can\'t write to the download folder',
  'protected' => 'Copy-protected, can\'t be saved',
  'resolve' => 'Couldn\'t get this one. Tap to try again',
  'login' => 'Needs a sign-in on the site',
  'http' => 'The site refused the download. Tap to retry',
  _ => 'Connection lost. Tap to resume',
};

String _of(int done, int total) {
  if (total <= 0) return fmt.bytes(done);
  // "128 of 212 MB" when both share a unit, else "980 MB of 1.2 GB".
  final a = fmt.bytes(done), b = fmt.bytes(total);
  final ua = a.split(' ').last, ub = b.split(' ').last;
  return ua == ub ? '${a.split(' ').first} of $b' : '$a of $b';
}

String statusLine(DownloadItem i) {
  final fileLike =
      i.kind == ChoiceKind.file ||
      i.kind == ChoiceKind.image ||
      i.kind == ChoiceKind.page;
  final quality = fileLike
      ? (i.plan?.ext ?? i.detail).toUpperCase()
      : [
          i.label,
          if (i.detail.isNotEmpty) i.detail.split(' · ').first,
        ].where((s) => s.isNotEmpty).join(' ');
  switch (i.state) {
    case ItemState.preparing:
      return 'Getting ready';
    case ItemState.queued:
      return 'Waiting for a free slot';
    case ItemState.merging:
      return 'Finishing up';
    case ItemState.running:
      return [
        _of(i.done, i.total),
        fmt.speed(i.speed),
      ].where((s) => s.isNotEmpty).join(' · ');
    case ItemState.paused:
      return ['Paused', if (i.total > 0) _of(i.done, i.total)].join(' · ');
    case ItemState.done:
      if (i.note == 'separate-audio') return '$quality · sound saved alongside';
      return [
        quality,
        fmt.bytes(i.total),
      ].where((s) => s.isNotEmpty).join(' · ');
    case ItemState.failed:
      return errorText(i.errorKind);
  }
}

class DownloadTile extends StatefulWidget {
  const DownloadTile({
    super.key,
    required this.item,
    required this.onTap,
    required this.onMenu,
    required this.onAction,
  });
  final DownloadItem item;
  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback onAction;

  @override
  State<DownloadTile> createState() => _DownloadTileState();
}

class _DownloadTileState extends State<DownloadTile> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _loadTint();
  }

  @override
  void didUpdateWidget(covariant DownloadTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.thumbnail != widget.item.thumbnail) _loadTint();
  }

  void _loadTint() {
    _tint = Tints.peek(widget.item.thumbnail);
    if (_tint == null) {
      Tints.of(widget.item.thumbnail).then((c) {
        if (mounted && c != null) setState(() => _tint = c);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final i = widget.item;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = _tint ?? p.accent;
    final showTide =
        i.state == ItemState.running ||
        i.state == ItemState.paused ||
        i.state == ItemState.merging ||
        i.state == ItemState.queued;
    final failed = i.state == ItemState.failed;

    final (IconData actionIcon, String actionLabel) = switch (i.state) {
      ItemState.running ||
      ItemState.queued ||
      ItemState.preparing ||
      ItemState.merging => (PhosphorIconsFill.pause, 'Pause'),
      ItemState.paused => (PhosphorIconsFill.play, 'Resume'),
      ItemState.failed => (PhosphorIconsBold.arrowClockwise, 'Try again'),
      ItemState.done => (PhosphorIconsBold.arrowUpRight, 'Open'),
    };

    final trailing = i.state == ItemState.running && i.fraction != null
        ? Text(
            '${(i.fraction! * 100).floor()}%',
            style: Type.number.copyWith(color: p.ink),
          )
        : const SizedBox.shrink();

    return Semantics(
      label: '${i.title}. ${statusLine(i)}',
      child: Press(
        onTap: widget.onTap,
        onLongPress: widget.onMenu,
        radius: 22,
        color: p.surface,
        child: Tide(
          fraction: i.state == ItemState.queued
              ? 0
              : (i.state == ItemState.merging ? 1 : i.fraction),
          active: i.state == ItemState.running || i.state == ItemState.merging,
          color: showTide
              ? tint.withValues(alpha: dark ? 0.22 : 0.16)
              : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Artwork(
                      url: i.thumbnail,
                      icon: iconFor(i.kind, ext: i.plan?.ext),
                      size: 56,
                      radius: 15,
                    ),
                    if (i.state == ItemState.done)
                      Positioned(
                        right: -5,
                        bottom: -5,
                        child: Container(
                          padding: const EdgeInsets.all(3.5),
                          decoration: BoxDecoration(
                            color: p.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.surface, width: 2.5),
                          ),
                          child: Icon(
                            PhosphorIconsBold.check,
                            size: 11,
                            color: p.onAccent,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        i.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.bodyStrong.copyWith(color: p.ink),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        statusLine(i),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.caption.copyWith(
                          color: failed ? p.warn : p.inkSoft,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                trailing,
                const SizedBox(width: 6),
                RoundIconButton(
                  icon: actionIcon,
                  tooltip: actionLabel,
                  onTap: widget.onAction,
                  size: 40,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
