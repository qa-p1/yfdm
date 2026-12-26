/// Everything one download can do.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import 'artwork.dart';
import 'files.dart';
import 'fmt.dart' as fmt;
import 'link_sheet.dart';
import 'sign_in.dart';
import 'speed.dart';
import 'words.dart';

void showItemSheet(BuildContext context, DownloadItem i) => showYfSheet<void>(
  context,
  builder: (_) => _ItemSheet(item: i, page: context),
);

/// What the round button on a tile does.
void primaryAction(BuildContext context, DownloadItem i) {
  final d = context.core.downloads;
  switch (i.state) {
    case ItemState.paused || ItemState.failed:
      d.resume(i.id);
    case ItemState.done:
      showItemSheet(context, i);
    case ItemState.running when i.isLive:
      d.stopRecording(i.id);
    case _:
      d.pause(i.id);
  }
}

Future<void> confirmDelete(
  BuildContext context,
  List<DownloadItem> items,
) async {
  final d = context.core.downloads;
  final n = items.length;
  final yes = await showYfSheet<bool>(
    context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text(
          n == 1 ? 'Delete this file?' : 'Delete $n downloads?',
          style: YfType.heading.copyWith(color: context.yf.ink),
        ),
        Text(
          'It\'s gone from this device for good.',
          style: YfType.body.copyWith(color: context.yf.inkSoft),
        ),
        YfQuietButton(
          label: 'Delete',
          icon: Ph.trash,
          danger: true,
          onTap: () => Navigator.of(context).pop(true),
        ),
        YfQuietButton(
          label: 'Keep',
          onTap: () => Navigator.of(context).pop(false),
        ),
      ],
    ),
  );
  if (yes ?? false) d.remove(items.map((i) => i.id), files: true);
}

/// Asks for a line of text. Null when the user backs out.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String button,
  String value = '',
  String hint = '',
}) async {
  final text = TextEditingController(text: value)
    ..selection = TextSelection(baseOffset: 0, extentOffset: value.length);
  final r = await showYfSheet<String>(
    context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text(title, style: YfType.heading.copyWith(color: context.yf.ink)),
        YfField(
          controller: text,
          hint: hint,
          autofocus: true,
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        YfPrimaryButton(
          label: button,
          onTap: () => Navigator.of(context).pop(text.text),
        ),
      ],
    ),
  );
  // The sheet still shows the text while it slides away.
  Future<void>.delayed(const Duration(seconds: 1), text.dispose);
  return r;
}

class _ItemSheet extends StatelessWidget {
  const _ItemSheet({required this.item, required this.page});
  final DownloadItem item;

  /// The page below, which stays when the sheet closes.
  final BuildContext page;

  @override
  Widget build(BuildContext context) {
    final core = context.core;
    final d = core.downloads;
    return ListenableBuilder(
      listenable: Listenable.merge([d, item.progress]),
      builder: (context, _) {
        final c = context.yf;
        final i = item;
        final done = i.state == ItemState.done;
        final there = done && d.fileExists(i);
        void go(void Function() f) {
          Navigator.of(context).pop();
          f();
        }

        Widget row(
          IconData icon,
          String title,
          VoidCallback f, {
          String? detail,
        }) => YfRow(
          icon: icon,
          title: title,
          detail: detail,
          trailing: const SizedBox(),
          onTap: () => go(f),
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: YfSpace.s,
          children: [
            Row(
              spacing: YfSpace.m,
              children: [
                Artwork(
                  url: i.thumbnail,
                  icon: iconOf(i),
                  size: 60,
                  radius: YfRadii.quiet,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        i.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: YfType.title.copyWith(color: c.ink),
                      ),
                      Text(
                        done
                            ? [?i.site, status(i, null)].join(', ')
                            : status(i, d.hold),
                        maxLines: 2,
                        style: YfType.caption.copyWith(
                          color: i.state == ItemState.failed
                              ? c.warn
                              : c.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: YfSpace.xs),
            if (i.state == ItemState.running && i.speeds.length > 1)
              SpeedGraph(i.speeds),
            if (there) ...[
              row(
                Ph.play,
                kindOf(i) == ChoiceKind.file
                    ? 'Open'
                    : kindOf(i) == ChoiceKind.image ||
                          kindOf(i) == ChoiceKind.file ||
                          kindOf(i) == ChoiceKind.page
                    ? 'Open'
                    : 'Play',
                () => openItem(page, i),
              ),
              if (isDesktop)
                row(Ph.folderOpen, 'Show in folder', () => reveal(i.path!)),
              if (canSaveToPhotos(i))
                row(Ph.images, 'Save to Photos', () => saveToPhotos(page, i)),
              row(Ph.shareNetwork, 'Share', () => shareItems(page, [i])),
              row(Ph.pencilSimple, 'Rename', () => _rename(page, i)),
              if (canChooseFolder)
                row(Ph.folder, 'Move', () => moveItems(page, [i])),
              if (i.files.length == 1 &&
                  p.extension(i.path!).toLowerCase() == '.zip')
                row(
                  Ph.fileZip,
                  'Unpack',
                  () => unawaited(unpack(page, i)),
                  detail: 'Into a new folder next to it',
                ),
              if (i.files.length == 1 && kindOf(i) == ChoiceKind.file)
                row(
                  Ph.fingerprint,
                  'Check the file',
                  () => unawaited(
                    showYfSheet<void>(page, builder: (_) => _Checksums(i)),
                  ),
                  detail: 'Compare its checksum with the one on the site',
                ),
            ],
            if (done && !there)
              Text(
                'The file was moved or deleted.',
                style: YfType.body.copyWith(color: c.inkSoft),
              ),
            if (i.state == ItemState.failed) ...[
              if (i.errorKind == 'login' || i.errorKind == 'signIn')
                row(Ph.userCircle, 'Sign in', () async {
                  if (await signInFor(page, i.sourceUrl)) d.resume(i.id);
                }),
              row(Ph.arrowClockwise, 'Try again', () => d.resume(i.id)),
              row(Ph.copy, 'Copy details', () {
                Clipboard.setData(
                  ClipboardData(
                    text:
                        'yfdm ${core.version}\n${i.sourceUrl}\n${i.errorKind}\n${i.errorText ?? ''}',
                  ),
                );
                showYfToast(page, 'Details copied');
              }, detail: i.errorText?.split('\n').first),
            ],
            if (i.state == ItemState.running && i.isLive)
              row(Ph.stop, 'Stop and save', () => d.stopRecording(i.id)),
            if (i.state == ItemState.paused)
              row(Ph.play, 'Resume', () => d.resume(i.id)),
            if (i.isActive)
              row(
                Ph.pause,
                'Pause',
                () => d.pause(i.id),
                detail: i.isLive
                    ? 'What is missed can\'t be recorded later'
                    : null,
              ),
            if (i.state == ItemState.queued || i.state == ItemState.paused) ...[
              row(
                Ph.lightning,
                'Download now',
                () => d.resume(i.id, now: true),
                detail: 'Ahead of the queue, the schedule and the Wi-Fi rule',
              ),
              if (i.state == ItemState.queued)
                row(
                  Ph.arrowLineUp,
                  'Move to the front',
                  () => d.moveInQueue(i.id, 0),
                ),
            ],
            if (!done)
              row(
                Ph.gauge,
                'Speed limit',
                () => _limit(page, i),
                detail: i.speedLimit == 0
                    ? 'None for this download'
                    : fmt.speed(i.speedLimit),
              ),
            if (i.sourceUrl.isNotEmpty) ...[
              row(Ph.copy, 'Copy link', () {
                Clipboard.setData(ClipboardData(text: i.sourceUrl));
                showYfToast(page, 'Link copied');
              }),
              if (done)
                row(
                  Ph.arrowClockwise,
                  'Download again',
                  () => openLink(page, i.sourceUrl),
                ),
            ],
            if (done)
              row(
                Ph.x,
                'Take off the list',
                () => takeOff(page, [i], 'The file itself stays'),
              )
            else
              YfQuietButton(
                label: i.state == ItemState.failed
                    ? 'Take off the list'
                    : 'Cancel download',
                icon: Ph.x,
                danger: true,
                onTap: () => go(
                  () => takeOff(page, [
                    i,
                  ], i.state == ItemState.failed ? 'Taken off' : 'Cancelled'),
                ),
              ),
            if (there)
              YfQuietButton(
                label: 'Delete file',
                icon: Ph.trash,
                danger: true,
                onTap: () => go(() => confirmDelete(page, [i])),
              ),
          ],
        );
      },
    );
  }

  static Future<void> _rename(BuildContext page, DownloadItem i) async {
    final name = await askText(
      page,
      title: 'Rename',
      button: 'Rename',
      value: i.files.length == 1
          ? p.basenameWithoutExtension(i.path!)
          : p.basename(i.path!),
    );
    if (name == null || name.trim().isEmpty || !page.mounted) return;
    if (!page.core.downloads.rename(i.id, name))
      showYfToast(page, 'The file couldn\'t be renamed');
  }

  static Future<void> _limit(BuildContext page, DownloadItem i) async {
    final v = await askSpeed(page, i.speedLimit);
    if (v != null && page.mounted) page.core.downloads.setItemLimit(i.id, v);
  }
}

/// Off the list, with a way back.
void takeOff(BuildContext context, List<DownloadItem> items, String say) {
  final d = context.core.downloads;
  final gone = d.remove(items.map((i) => i.id));
  showYfToast(context, say, action: 'Undo', onAction: () => d.putBack(gone));
}

Future<void> unpack(BuildContext context, DownloadItem i) async {
  final core = context.core;
  showYfToast(context, 'Unpacking');
  try {
    final (folder, files) = await core.engine.unzip(i.path!);
    if (!context.mounted) return;
    showYfToast(
      context,
      '${count(files.length, 'file')} in ${p.basename(folder)}',
      action: isDesktop ? 'Show' : null,
      onAction: () => reveal(folder),
    );
  } catch (_) {
    if (context.mounted) showYfToast(context, 'This zip couldn\'t be unpacked');
  }
}

/// The last minute of a download.
class SpeedGraph extends StatelessWidget {
  const SpeedGraph(this.speeds, {super.key});
  final List<double> speeds;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final top = speeds.reduce(math.max);
    return Semantics(
      label: 'Speed over the last minute, up to ${fmt.speed(top)}',
      child: YfCard(
        color: c.raised,
        radius: YfRadii.quiet,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: YfSpace.s,
          children: [
            SizedBox(
              height: 56,
              child: CustomPaint(
                painter: _SpeedPainter(List.of(speeds), top, c.accent),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'The last minute',
                    style: YfType.caption.copyWith(color: c.inkSoft),
                  ),
                ),
                Text(
                  'Fastest ${fmt.speed(top)}',
                  style: YfType.caption.copyWith(color: c.inkSoft),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedPainter extends CustomPainter {
  _SpeedPainter(this.speeds, this.top, this.color);
  final List<double> speeds;
  final double top;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (top <= 0) return;
    // A full minute fills the width; a young download starts at the left.
    final step = size.width / math.max(speeds.length - 1, 119);
    double y(double v) => size.height - 1 - v / top * (size.height - 3);
    final line = Path()..moveTo(0, y(speeds.first));
    for (var i = 1; i < speeds.length; i++) {
      line.lineTo(i * step, y(speeds[i]));
    }
    final area = Path.from(line)
      ..lineTo((speeds.length - 1) * step, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas
      ..drawPath(area, Paint()..color = color.withValues(alpha: 0.16))
      ..drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );
  }

  @override
  bool shouldRepaint(_SpeedPainter old) => true;
}

/// Which checksum [text] holds, if any: the one of ours it is equal to.
/// Sites write them in capitals, with spaces, or with the file's name behind.
String? matchingSum(Map<String, String> sums, String text) {
  final t = text.toLowerCase();
  for (final e in sums.entries) {
    if (RegExp('(^|[^0-9a-f])${e.value}([^0-9a-f]|\$)').hasMatch(t) ||
        t.replaceAll(RegExp(r'[\s:-]'), '') == e.value) {
      return e.key;
    }
  }
  return null;
}

class _Checksums extends StatefulWidget {
  const _Checksums(this.item);
  final DownloadItem item;

  @override
  State<_Checksums> createState() => _ChecksumsState();
}

class _ChecksumsState extends State<_Checksums> {
  Map<String, String>? _sums;
  bool _failed = false;
  String _given = '';

  @override
  void initState() {
    super.initState();
    context.core.engine
        .checksums(widget.item.path!)
        .then(
          (s) {
            if (mounted) setState(() => _sums = s);
          },
          onError: (_) {
            if (mounted) setState(() => _failed = true);
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final sums = _sums;
    final match = sums == null ? null : matchingSum(sums, _given);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.m,
      children: [
        Text('Check the file', style: YfType.heading.copyWith(color: c.ink)),
        YfField(
          hint: 'Paste the checksum from the site',
          onChanged: (v) => setState(() => _given = v.trim()),
        ),
        if (_failed)
          Text(
            'The file couldn\'t be read.',
            style: YfType.body.copyWith(color: c.warn),
          )
        else if (sums == null)
          Text(
            'Reading the file',
            style: YfType.body.copyWith(color: c.inkSoft),
          )
        else ...[
          if (_given.isNotEmpty)
            Text(
              match == null
                  ? 'It doesn\'t match. The file may be damaged or not the one you wanted.'
                  : 'It matches, by $match. The file is exactly what the site offers.',
              style: YfType.strong.copyWith(
                color: match == null ? c.warn : c.accentText,
              ),
            ),
          for (final e in sums.entries)
            YfRow(
              icon: Ph.copy,
              title: e.key,
              detail: e.value,
              trailing: const SizedBox(),
              onTap: () {
                Clipboard.setData(ClipboardData(text: e.value));
                showYfToast(context, '${e.key} copied');
              },
            ),
        ],
      ],
    );
  }
}

Future<void> moveItems(BuildContext context, List<DownloadItem> items) async {
  final dir = await chooseFolder(context);
  if (dir == null || !context.mounted) return;
  final failed = await context.core.downloads.move(items.map((i) => i.id), dir);
  if (context.mounted) {
    showYfToast(
      context,
      failed == 0
          ? 'Moved to ${p.basename(dir)}'
          : '${count(failed, 'file')} couldn\'t be moved',
    );
  }
}
