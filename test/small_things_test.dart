import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yfdm/core/intake.dart';
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/paths.dart';
import 'package:yfdm/platform/linux_links.dart';
import 'package:yfdm/platform/network.dart';
import 'package:yfdm/ui/browser.dart';
import 'package:yfdm/ui/library.dart';
import 'package:yfdm/ui/link_sheet.dart';
import 'package:yfdm/ui/recipe_editor.dart';
import 'package:yfdm/ui/settings_page.dart';

import 'fakes.dart';

void main() {
  test('parseRange', () {
    Set<int> r(String s) => parseRange(s, 10);
    expect(r('1-3, 5'), {0, 1, 2, 4});
    expect(r('9-'), {8, 9});
    expect(r('-2'), {0, 1});
    expect(r('8-99'), {7, 8, 9});
    expect(r('0, 11, 5-2'), isEmpty);
    expect(r('one, , 4'), {3});
    expect(r(''), isEmpty);
  });

  test('parseTime', () {
    expect(parseTime('90'), 90);
    expect(parseTime('1:30'), 90);
    expect(parseTime(' 1:02:03.5 '), 3723.5);
    for (final bad in ['', 'x', '1:2:3:4', '-5', '1:', 'NaN', 'Infinity']) {
      expect(parseTime(bad), isNull, reason: bad);
    }
  });

  test('cleanProxy', () {
    expect(cleanProxy(''), '');
    expect(cleanProxy(' host:8080 '), 'http://host:8080');
    expect(cleanProxy('socks5://127.0.0.1:1080'), 'socks5://127.0.0.1:1080');
    expect(cleanProxy('http://me:pass@host:1'), 'http://me:pass@host:1');
    expect(cleanProxy('ftp://host'), isNull);
    expect(cleanProxy('http://'), isNull);
    expect(cleanProxy('two words'), isNull);
  });

  test('parseFound reads what each web view returns', () {
    const list = '["https://a.b/x.m3u8","https://a.b/y.mp4"]';
    expect(parseFound(list), ['https://a.b/x.m3u8', 'https://a.b/y.mp4']);
    expect(
      parseFound('"${list.replaceAll('"', r'\"')}"'),
      hasLength(2),
      reason: 'Android quotes it again',
    );
    expect(parseFound('null'), isEmpty);
    expect(parseFound(null), isEmpty);
    expect(parseFound('<html>'), isEmpty);
    expect(
      parseFound(
        '[${[for (var i = 0; i < 9; i++) '"https://a.b/$i.m3u8"'].join(',')}]',
      ),
      hasLength(3),
    );
  });

  test('inDocuments follows the folder an iPhone moved', () {
    const now = '/var/mobile/Containers/Data/Application/NEW/Documents';
    expect(
      inDocuments(
        '/var/mobile/Containers/Data/Application/OLD/Documents/yfdm/a.mp4',
        now,
      ),
      '$now/yfdm/a.mp4',
    );
    expect(
      inDocuments('/var/mobile/Containers/Data/Application/OLD/Documents', now),
      now,
    );
    expect(inDocuments('/elsewhere/a.mp4', now), '/elsewhere/a.mp4');
  });

  test('only mobile data alone counts as metered', () {
    expect(isMetered([ConnectivityResult.mobile]), isTrue);
    expect(
      isMetered([ConnectivityResult.mobile, ConnectivityResult.wifi]),
      isFalse,
    );
    expect(isMetered([ConnectivityResult.ethernet]), isFalse);
    expect(isMetered([ConnectivityResult.none]), isFalse);
  });

  group('links from outside', () {
    test('plain text', () {
      expect(
        Intake.parse('look at this https://youtu.be/a')!.text,
        'https://youtu.be/a',
      );
      expect(
        Intake.parse('https://a.b/1 https://a.b/2')!.text,
        'https://a.b/1\nhttps://a.b/2',
      );
      expect(Intake.parse('nothing here'), isNull);
      expect(Intake.parse('yfdm://add'), isNull);
      expect(Intake.parse('yfdm://add?url='), isNull);
    });
    test('the browser extension', () {
      // Made by extension/send.js.
      final i = Intake.parse(
        'yfdm://add?url=https%3A%2F%2Fa.b%2Fx.m3u8%3Fy%3D1%26z%3D2&page=https%3A%2F%2Fp.q%2Fw&title=T%C3%ABst%20%26%20more',
      )!;
      expect(i.text, 'https://a.b/x.m3u8?y=1&z=2');
      expect(i.page, 'https://p.q/w');
      expect(i.title, 'Tëst & more');
      expect(
        Intake.parse(
          'yfdm://add?url=https%3A%2F%2Fa.b%2F1%0Ahttps%3A%2F%2Fa.b%2F2',
        )!.text.split('\n'),
        hasLength(2),
      );
      expect(
        Intake.parse('yfdm://add?url=file%3A%2F%2F%2Fetc%2Fpasswd'),
        isNull,
      );
    });
  });

  test('librarySelection', () {
    final dir = Directory.systemTemp.createTempSync('yfdm-lib');
    final rig = Rig(dir);
    addTearDown(() => dir.deleteSync(recursive: true));
    DownloadItem item(
      String t, {
      ItemState state = ItemState.done,
      int size = 1,
    }) {
      final r = media('https://x.example/$t', t);
      return rig.downloads.add(r, r.video.first)
        ..state = state
        ..done = size;
    }

    final all = [
      item('Beta song', size: 5),
      item('alpha', size: 9),
      item('Broken', state: ItemState.failed),
      item('Going', state: ItemState.running),
    ];
    List<String> titles(List<DownloadItem> l) => [for (final i in l) i.title];
    expect(titles(librarySelection(all, sort: LibrarySort.name)), [
      'alpha',
      'Beta song',
    ]);
    expect(titles(librarySelection(all, sort: LibrarySort.size)), [
      'alpha',
      'Beta song',
    ]);
    expect(titles(librarySelection(all, find: 'SONG beta')), ['Beta song']);
    expect(titles(librarySelection(all, filter: LibraryFilter.failed)), [
      'Broken',
    ]);
    expect(librarySelection(all, filter: LibraryFilter.audio), isEmpty);
  });

  test('the Linux menu entry', () async {
    expect(worthRegistering('/opt/yfdm/yfdm'), isFalse);
    expect(worthRegistering('/home/me/Apps/yfdm.AppImage'), isTrue);
    expect(
      desktopEntry('/home/me/50% off/yf"dm'),
      contains(r'Exec="/home/me/50%% off/yf\\"dm" %u'),
    );
    final home = Directory.systemTemp.createTempSync('yfdm-home');
    addTearDown(() => home.deleteSync(recursive: true));
    await registerOnLinux(
      environment: {'HOME': home.path, 'APPIMAGE': '/home/me/yfdm.AppImage'},
      iconPath: 'assets/icon/icon_rounded.png',
    );
    expect(
      File(
        p.join(
          home.path,
          '.local/share/applications/io.github.qap1.yfdm.desktop',
        ),
      ).readAsStringSync(),
      contains('Exec="/home/me/yfdm.AppImage" %u'),
    );
    expect(
      File(
        p.join(
          home.path,
          '.local/share/icons/hicolor/512x512/apps/io.github.qap1.yfdm.png',
        ),
      ).existsSync(),
      isTrue,
    );
  }, skip: Platform.isWindows);
}
