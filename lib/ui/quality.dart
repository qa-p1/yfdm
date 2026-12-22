import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/models.dart';
import '../core/options.dart';
import 'fmt.dart' as fmt;

/// Tiles with a quality and its size, the chosen one in the app's colour.
class QualityGrid extends StatelessWidget {
  const QualityGrid({
    super.key,
    required this.choices,
    required this.selected,
    required this.onSelect,
  });
  final List<Choice> choices;
  final Choice? selected;
  final ValueChanged<Choice> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = YfSpace.s;
        // Room for the text at any text size.
        final want = MediaQuery.textScalerOf(context).scale(78);
        var n = ((box.maxWidth + gap) / (want + gap)).floor().clamp(1, 6);
        // One tile alone on the last row looks lost.
        if (n > 3 && choices.length % n == 1) n--;
        final w = (box.maxWidth - gap * (n - 1)) / n;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final x in choices)
              SizedBox(
                width: w,
                child: YfPress(
                  radius: YfRadii.quiet,
                  selected: x == selected,
                  color: x == selected ? c.accent : c.raised,
                  onTap: () => onSelect(x),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          x.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YfType.strong.copyWith(
                            color: x == selected ? c.onAccent : c.ink,
                          ),
                        ),
                        Text(
                          x.size == null ? x.detail : fmt.bytes(x.size),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YfType.small.copyWith(
                            color: x == selected ? c.onAccent : c.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The heights to choose from when there is no link yet.
const heights = [0, 2160, 1440, 1080, 720, 480, 360];

class HeightChips extends StatelessWidget {
  const HeightChips({
    super.key,
    required this.value,
    required this.onChanged,
    this.inCard = true,
  });
  final int value;
  final ValueChanged<int> onChanged;
  final bool inCard;

  @override
  Widget build(BuildContext context) => YfChips<int>(
    inCard: inCard,
    choices: [
      for (final h in heights) YfChoice(h, h == 0 ? 'Best' : qualityLabel(h)),
    ],
    value: value,
    onChanged: onChanged,
  );
}

/// The stored key for a height: `v:1080`, or the very best for 0.
String keyForHeight(int h) => 'v:${h == 0 ? 99999 : h}';
