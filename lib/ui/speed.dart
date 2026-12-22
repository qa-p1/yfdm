import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import 'fmt.dart' as fmt;

/// Speeds people pick, in bytes per second. 0 is no limit.
const speeds = [0, 250000, 500000, 1000000, 2000000, 5000000, 10000000];

/// Asks for a speed limit. Null when nothing was chosen.
Future<int?> askSpeed(BuildContext context, int now) =>
    showYfSheet<int>(context, builder: (_) => _SpeedSheet(now: now));

class _SpeedSheet extends StatefulWidget {
  const _SpeedSheet({required this.now});
  final int now;

  @override
  State<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<_SpeedSheet> {
  final _own = TextEditingController();

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  void _use() {
    final v = double.tryParse(_own.text.replaceAll(',', '.'));
    if (v != null && v > 0) Navigator.of(context).pop((v * 1000000).round());
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text('Speed limit', style: YfType.heading.copyWith(color: c.ink)),
        YfChips<int>(
          inCard: true,
          choices: [
            for (final s in speeds)
              YfChoice(s, s == 0 ? 'No limit' : fmt.speed(s)),
          ],
          value: widget.now,
          onChanged: (s) => Navigator.of(context).pop(s),
        ),
        YfField(
          controller: _own,
          hint: 'Your own, in MB per second',
          keyboard: const TextInputType.numberWithOptions(decimal: true),
          onSubmitted: (_) => _use(),
          trailing: YfQuietButton(label: 'Set', expand: false, onTap: _use),
        ),
      ],
    );
  }
}
