import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../platform/power.dart';

/// A minute to stop what comes next. True when it ran out, or was hurried on.
Future<bool> countDown(BuildContext context, Afterwards what) async =>
    await showYfSheet<bool>(context, builder: (_) => _CountDown(what)) ?? false;

class _CountDown extends StatefulWidget {
  const _CountDown(this.what);
  final Afterwards what;

  @override
  State<_CountDown> createState() => _CountDownState();
}

class _CountDownState extends State<_CountDown> {
  int _left = 60;
  late final Timer _timer = Timer.periodic(const Duration(seconds: 1), (_) {
    if (_left <= 1) {
      _timer.cancel();
      Navigator.of(context).pop(true);
      return;
    }
    setState(() => _left--);
  });

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text(
          'Everything is done',
          style: YfType.heading.copyWith(color: c.ink),
        ),
        Text(switch (widget.what) {
          Afterwards.sleep => 'The computer goes to sleep in $_left seconds.',
          Afterwards.shutDown => 'The computer shuts down in $_left seconds.',
          _ => 'yfdm quits in $_left seconds.',
        }, style: YfType.body.copyWith(color: c.inkSoft)),
        YfPrimaryButton(
          label: 'Stay on',
          onTap: () => Navigator.of(context).pop(false),
        ),
        YfQuietButton(
          label: '${widget.what.label} now',
          icon: Ph.power,
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}
