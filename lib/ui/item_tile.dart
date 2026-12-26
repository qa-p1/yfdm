import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/downloads.dart';
import 'artwork.dart';
import 'tint.dart';
import 'words.dart';

/// One download as a card that fills with the tide in its artwork's colour.
class ItemTile extends StatefulWidget {
  const ItemTile({
    super.key,
    required this.item,
    required this.hold,
    required this.onTap,
    required this.onAction,
    this.onMenu,
    this.selected,
  });
  final DownloadItem item;
  final Hold? hold;
  final VoidCallback onTap;

  /// The round button: pause, resume, try again, or more for finished ones.
  final VoidCallback onAction;
  final VoidCallback? onMenu;

  /// Null when nothing is being selected.
  final bool? selected;

  @override
  State<ItemTile> createState() => _ItemTileState();
}

class _ItemTileState extends State<ItemTile> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ItemTile old) {
    super.didUpdateWidget(old);
    if (old.item.thumbnail != widget.item.thumbnail ||
        old.item.id != widget.item.id)
      _load();
  }

  void _load() {
    final url = widget.item.thumbnail;
    _tint = Tints.peek(url);
    if (_tint == null && url != null) {
      Tints.of(url).then((c) {
        if (mounted && widget.item.thumbnail == url && c != null)
          setState(() => _tint = c);
      });
    }
  }

  // Its own layer, and its own ear for progress: the page around it stays
  // as it is while the numbers move.
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ListenableBuilder(
      listenable: widget.item.progress,
      builder: (context, _) => _card(context),
    ),
  );

  Widget _card(BuildContext context) {
    final c = context.yf;
    final i = widget.item;
    final (icon, label) = switch (i.state) {
      ItemState.done => (Ph.dotsThree, 'More'),
      ItemState.failed => (PhBold.arrowClockwise, 'Try again'),
      ItemState.paused => (PhFill.play, 'Resume'),
      _ =>
        i.isLive && i.state == ItemState.running
            ? (PhFill.stop, 'Stop and save')
            : (PhFill.pause, 'Pause'),
    };
    final moving =
        i.state == ItemState.running || i.state == ItemState.finishing;
    final progress = switch (i.state) {
      ItemState.running ||
      ItemState.paused ||
      ItemState.finishing => i.isLive ? null : i.fraction,
      ItemState.queued when i.done > 0 => i.fraction,
      _ => null,
    };
    final failed = i.state == ItemState.failed;
    final selected = widget.selected;
    return YfCard(
      onTap: widget.onTap,
      onLongPress: widget.onMenu,
      color: selected ?? false ? c.accentSoft : null,
      progress: progress,
      tide: _tint?.withValues(alpha: c.isDark ? 0.24 : 0.15),
      active: moving,
      padding: const EdgeInsets.all(YfSpace.m),
      child: Row(
        children: [
          Artwork(
            url: i.thumbnail,
            icon: iconOf(i),
            size: 50,
            radius: YfRadii.badge,
          ),
          const SizedBox(width: YfSpace.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  i.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.strong.copyWith(color: c.ink),
                ),
                Text(
                  status(i, widget.hold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.caption.copyWith(
                    color: failed ? c.warn : c.inkSoft,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (progress != null && i.state != ItemState.queued)
            Padding(
              padding: const EdgeInsets.only(left: YfSpace.s),
              child: Text(
                '${(progress * 100).floor()}%',
                style: YfType.number.copyWith(color: c.ink),
              ),
            ),
          const SizedBox(width: YfSpace.s),
          if (selected != null)
            SizedBox.square(
              dimension: YfSize.minTap,
              child: Icon(
                selected ? PhFill.checkCircle : Ph.circle,
                size: 24,
                color: selected ? c.accentText : c.inkSoft,
              ),
            )
          else
            YfIconButton(
              icon: icon,
              label: label,
              color: c.raised,
              onTap: widget.onAction,
            ),
        ],
      ),
    );
  }
}
