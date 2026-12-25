import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfdm/app/core.dart';
import 'package:yfdm/core/cookies.dart';
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/follows.dart';
import 'package:yfdm/ui/item_sheet.dart';

import 'fakes.dart';

void main() {
  testWidgets('the menu works when its row is gone meanwhile', (t) async {
    final rig = Rig(Directory.systemTemp.createTempSync('yfdm-sheet'));
    addTearDown(() => rig.dir.deleteSync(recursive: true));
    final d = rig.downloads;
    final r = media('https://a.b/1', 'Harbour');
    late DownloadItem item;
    await t.runAsync(() async {
      await d.load();
      item = d.add(r, r.video.first);
      await settle();
    });
    final core = YfdmCore(
      settings: rig.settings,
      history: rig.history,
      downloads: d,
      follows: Follows(File('${rig.dir.path}/f.json'), d),
      signIns: SignIns(File('${rig.dir.path}/s.json')),
      version: '1',
      supportDir: rig.dir.path,
    );
    final waiting = ValueNotifier(true);
    await t.pumpWidget(
      CoreScope(
        core: core,
        child: MaterialApp(
          theme: yfTheme(YfBrand.yfdm.light),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: waiting,
              builder: (_, on, _) => on
                  ? Builder(
                      builder: (row) => TextButton(
                        onPressed: () => showItemSheet(row, item),
                        child: const Text('the row'),
                      ),
                    )
                  : const Text('it runs now'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('the row'));
    await t.pumpAndSettle();
    waiting.value = false;
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Speed limit'));
    await t.tap(find.text('Speed limit'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    expect(find.text('No limit'), findsWidgets);
    d.dispose();
  });
}
