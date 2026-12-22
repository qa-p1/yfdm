/// Opening, showing, sharing and choosing files on every platform.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/downloads.dart';
import '../core/models.dart';
import 'artwork.dart';
import 'preview.dart';

bool get isPhone => Platform.isAndroid || Platform.isIOS;
bool get isDesktop => !isPhone;

/// The usual thing for a finished download: look at it.
Future<void> openItem(BuildContext context, DownloadItem i) async {
  final path = i.path;
  if (path == null ||
      FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
    showYfToast(context, 'The file was moved or deleted');
    return;
  }
  if (i.files.length == 1 && Preview.canShow(kindOf(i), path)) {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Preview(item: i),
      ),
    );
    return;
  }
  await openOutside(
    context,
    i.files.length > 1 && isPhone ? i.files.first : path,
  );
}

/// In the app the system uses for this kind of file.
Future<void> openOutside(BuildContext context, String path) async {
  final r = await OpenFilex.open(path);
  if (r.type != ResultType.done && context.mounted)
    showYfToast(context, 'No app here can open this file');
}

/// In the file manager, with the file selected where that is possible.
Future<void> reveal(String path) async {
  if (Platform.isMacOS) {
    await Process.run('open', ['-R', path]);
  } else if (Platform.isWindows) {
    await Process.run('explorer', ['/select,', path]);
  } else {
    // Most Linux file managers answer this and select the file.
    final r = await Process.run('dbus-send', [
      '--session',
      '--print-reply',
      '--dest=org.freedesktop.FileManager1',
      '/org/freedesktop/FileManager1', //
      'org.freedesktop.FileManager1.ShowItems',
      'array:string:${Uri.file(path)}',
      'string:',
    ]).catchError((_) => ProcessResult(0, 1, '', ''));
    if (r.exitCode != 0) await Process.run('xdg-open', [p.dirname(path)]);
  }
}

Future<void> shareItems(
  BuildContext context,
  Iterable<DownloadItem> items,
) async {
  final files = [
    for (final i in items)
      for (final f in i.files)
        if (File(f).existsSync()) XFile(f),
  ];
  if (files.isEmpty) {
    showYfToast(context, 'The file was moved or deleted');
    return;
  }
  // iPads need to know where the menu should point.
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(
    ShareParams(
      files: files,
      sharePositionOrigin: box == null || !box.hasSize
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
}

bool canSaveToPhotos(DownloadItem i) =>
    isPhone &&
    i.files.length == 1 &&
    switch (kindOf(i)) {
      ChoiceKind.image => true,
      ChoiceKind.video || ChoiceKind.videoOnly => const {
        '.mp4',
        '.mov',
        '.m4v',
      }.contains(p.extension(i.path!).toLowerCase()),
      _ => false,
    };

Future<void> saveToPhotos(BuildContext context, DownloadItem i) async {
  try {
    await Gal.requestPermission(toAlbum: true);
    if (kindOf(i) == ChoiceKind.image) {
      await Gal.putImage(i.path!, album: 'yfdm');
    } else {
      await Gal.putVideo(i.path!, album: 'yfdm');
    }
    if (context.mounted) showYfToast(context, 'Saved to Photos');
  } catch (_) {
    if (context.mounted)
      showYfToast(context, 'Photos couldn\'t take this file');
  }
}

/// iPhones only let an app write to its own folder.
bool get canChooseFolder => !Platform.isIOS;

/// Lets the user pick a folder yfdm can really write to; null when they don't.
Future<String?> chooseFolder(BuildContext context) async {
  final dir = await getDirectoryPath();
  if (dir == null) return null;
  try {
    final probe = File(p.join(dir, '.yfdm-write-test'))
      ..writeAsStringSync('ok');
    probe.deleteSync();
    return dir;
  } on FileSystemException {
    if (context.mounted) {
      showYfToast(
        context,
        Platform.isAndroid
            ? 'Android only allows folders inside Download'
            : 'yfdm can\'t write to that folder',
      );
    }
    return null;
  }
}

/// Saves a text file where the user wants it. Phones use the share menu.
Future<bool> exportText(BuildContext context, String name, String text) async {
  if (isPhone) {
    final f = File(p.join(Directory.systemTemp.path, name))
      ..writeAsStringSync(text);
    final r = await SharePlus.instance.share(
      ShareParams(files: [XFile(f.path)]),
    );
    return r.status != ShareResultStatus.dismissed;
  }
  final to = await getSaveLocation(suggestedName: name);
  if (to == null) return false;
  await File(to.path).writeAsString(text);
  return true;
}

Future<String?> importText(List<String> extensions) async {
  final f = await openFile(
    acceptedTypeGroups: [
      // iPhones want their own names for file types; everything is fine too.
      if (!Platform.isIOS)
        XTypeGroup(extensions: extensions)
      else
        const XTypeGroup(uniformTypeIdentifiers: ['public.data']),
    ],
  );
  return f?.readAsString();
}

Future<List<String>> chooseMedia() async {
  final files = await openFiles(
    acceptedTypeGroups: [
      XTypeGroup(
        label: 'Video and audio',
        extensions: [...videoExts, ...audioExts],
        mimeTypes: const ['video/*', 'audio/*'],
        uniformTypeIdentifiers: const ['public.audiovisual-content'],
      ),
    ],
  );
  return files.map((f) => f.path).toList();
}
