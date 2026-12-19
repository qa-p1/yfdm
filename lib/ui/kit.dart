/// Small building blocks shared by the screens.
library;

import 'package:material_ui/material_ui.dart';

import 'icons.dart';

import '../app/theme.dart';
import '../core/models.dart';

/// Anything tappable: a quick press-in, keyboard focus ring, and a ripple.
class Press extends StatefulWidget {
  const Press({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.radius = 18,
    this.semanticLabel,
    this.color,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final String? semanticLabel;
  final Color? color;

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: Material(
          color: widget.color ?? Colors.transparent,
          borderRadius: BorderRadius.circular(widget.radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTap: widget.onLongPress,
            onHighlightChanged: (v) => setState(() => _down = v),
            onFocusChange: (v) => setState(() => _focus = v),
            borderRadius: BorderRadius.circular(widget.radius),
            splashColor: p.accent.withValues(alpha: 0.10),
            highlightColor: p.ink.withValues(alpha: 0.03),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                border: Border.all(
                  color: _focus ? p.accent : Colors.transparent,
                  width: 2,
                ),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// The one loud button on a screen.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    this.trailing,
    this.onTap,
    this.icon,
  });
  final String label;
  final String? trailing;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final enabled = onTap != null;
    return Press(
      onTap: onTap,
      radius: 18,
      color: enabled ? p.accent : p.line,
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: p.onAccent),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  label,
                  style: Type.bodyStrong.copyWith(
                    color: enabled ? p.onAccent : p.inkFaint,
                    fontSize: 16,
                  ),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing!,
                  style: Type.numberSmall.copyWith(
                    color: (enabled ? p.onAccent : p.inkFaint).withValues(
                      alpha: 0.8,
                    ),
                    fontSize: 14,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class QuietButton extends StatelessWidget {
  const QuietButton({
    super.key,
    required this.label,
    this.onTap,
    this.icon,
    this.expand = true,
  });
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: p.ink),
          const SizedBox(width: 8),
        ],
        Text(label, style: Type.bodyStrong.copyWith(color: p.ink)),
      ],
    );
    return Press(
      onTap: onTap,
      radius: 16,
      color: p.raised,
      child: SizedBox(
        height: 50,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: content,
        ),
      ),
    );
  }
}

class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.filled = false,
    this.size = 40,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool filled;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Tooltip(
      message: tooltip,
      child: Press(
        onTap: onTap,
        radius: size / 2,
        semanticLabel: tooltip,
        color: filled ? p.accent : p.raised,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: size * 0.46,
            color: filled ? p.onAccent : p.ink,
          ),
        ),
      ),
    );
  }
}

/// A sliding segmented control (Video / Audio / Video only).
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.values,
    required this.labels,
    required this.value,
    required this.onChanged,
  });
  final List<T> values;
  final List<String> labels;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final index = values.indexOf(value).clamp(0, values.length - 1);
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(15),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth / values.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                left: w * index,
                top: 0,
                bottom: 0,
                width: w,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: [
                      BoxShadow(
                        color: p.ink.withValues(alpha: 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < values.length; i++)
                    Expanded(
                      child: Semantics(
                        selected: i == index,
                        button: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onChanged(values[i]),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 180),
                              style: Type.bodyStrong.copyWith(
                                fontSize: 14,
                                color: i == index ? p.ink : p.inkSoft,
                              ),
                              child: Text(labels[i]),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Icon for a kind of download when there's no artwork.
IconData iconFor(ChoiceKind k, {String? ext}) {
  switch (k) {
    case ChoiceKind.video:
    case ChoiceKind.videoOnly:
      return PhosphorIconsRegular.filmStrip;
    case ChoiceKind.audio:
      return PhosphorIconsRegular.waveform;
    case ChoiceKind.image:
      return PhosphorIconsRegular.image;
    case ChoiceKind.page:
      return PhosphorIconsRegular.browser;
    case ChoiceKind.file:
      final e = (ext ?? '').toLowerCase();
      if (const ['zip', 'rar', '7z', 'tar', 'gz', 'xz'].contains(e)) {
        return PhosphorIconsRegular.fileZip;
      }
      if (e == 'pdf') return PhosphorIconsRegular.filePdf;
      if (const ['mp4', 'mkv', 'mov', 'webm'].contains(e)) {
        return PhosphorIconsRegular.filmStrip;
      }
      if (const ['mp3', 'm4a', 'flac', 'wav', 'ogg', 'opus'].contains(e)) {
        return PhosphorIconsRegular.waveform;
      }
      if (const ['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(e)) {
        return PhosphorIconsRegular.image;
      }
      if (const [
        'apk',
        'exe',
        'msi',
        'dmg',
        'deb',
        'rpm',
        'appimage',
        'ipa',
      ].contains(e)) {
        return PhosphorIconsRegular.package;
      }
      return PhosphorIconsRegular.file;
  }
}

/// Artwork with a calm placeholder and a soft fade-in.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    this.url,
    required this.icon,
    this.radius = 16,
    this.size,
    this.iconSize = 22,
    this.fit = BoxFit.cover,
  });
  final String? url;
  final IconData icon;
  final double radius;
  final double? size;
  final double iconSize;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final placeholder = Container(
      width: size,
      height: size,
      color: p.accentSoft,
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: p.accent),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: url == null || url!.isEmpty
            ? placeholder
            : Image(
                image: ResizeImage.resizeIfNeeded(
                  size == null ? 960 : (size! * 3).round(),
                  null,
                  artworkImage(url!),
                ),
                fit: fit,
                width: size,
                height: size,
                errorBuilder: (context, e, s) => placeholder,
                frameBuilder: (context, child, frame, sync) => sync
                    ? child
                    : Stack(
                        fit: StackFit.passthrough,
                        children: [
                          placeholder,
                          AnimatedOpacity(
                            opacity: frame == null ? 0 : 1,
                            duration: const Duration(milliseconds: 280),
                            child: child,
                          ),
                        ],
                      ),
              ),
      ),
    );
  }
}

/// Where artwork comes from (swapped out in previews and tests).
ImageProvider Function(String url) artworkImage = (url) => NetworkImage(url);

bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 760;
