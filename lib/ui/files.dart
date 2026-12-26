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

import '../app/core.dart';
import '../core/downloads.dart';
import '../core/models.dart';
import '../core/options.dart';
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

/// The name of a video's format when this device plays it without a picture.
Future<String?> unseen(BuildContext context, DownloadItem i) async {
  if (!appleDevice || kindOf(i) == ChoiceKind.audio) return null;
  try {
    final c = await context.core.downloads.finisher.tool.look(i.path!);
    return c.showsOnApple ? null : c.video!.toUpperCase();
  } catch (_) {
    return null;
  }
}

Future<void> saveToPhotos(BuildContext context, DownloadItem i) async {
  String say;
  try {
    final image = kindOf(i) == ChoiceKind.image;
    final format = image ? null : await unseen(context, i);
    // An album needs to read the whole library on iPhone. yfdm only adds.
    final album = Platform.isIOS ? null : 'yfdm';
    if (format != null) {
      say =
          'Photos doesn\'t take $format video. Download it again to get one it takes';
    } else if (!await Gal.requestPermission(toAlbum: album != null)) {
      say =
          'yfdm may not add to Photos. You can allow it in the system settings';
    } else {
      image
          ? await Gal.putImage(i.path!, album: album)
          : await Gal.putVideo(i.path!, album: album);
      say = 'Saved to Photos';
    }
  } on GalException catch (e) {
    say = switch (e.type) {
      GalExceptionType.permissionDenied =>
        'yfdm may not add to Photos. You can allow it in the system settings',
      GalExceptionType.notEnoughSpace => 'There isn\'t enough space for this',
      _ => 'Photos couldn\'t take this file',
    };
  } catch (_) {
    say = 'Photos couldn\'t take this file';
  }
  if (context.mounted) showYfToast(context, say);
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
