/// Artwork from the web, kept on this device: it shows at once the next time,
/// also without a connection.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class Pictures {
  Pictures(this.dir, this.fetch, {this.most = 150 << 20});
  final String dir;
  final Future<Uint8List> Function(String url) fetch;

  /// Bytes to keep; the ones not seen for longest go first.
  final int most;

  /// Null until the app has set one up.
  static Pictures? instance;

  final _busy = <String, Future<Uint8List>>{};

  File fileFor(String url) =>
      File(p.join(dir, '${sha1.convert(utf8.encode(url))}'));

  Future<Uint8List> bytes(String url) =>
      _busy[url] ??= _bytes(url)
          .whenComplete(() => unawaited(Future.sync(() => _busy.remove(url))));

  Future<Uint8List> _bytes(String url) async {
    final f = fileFor(url);
    try {
      final b = await f.readAsBytes();
      if (b.isNotEmpty) {
        unawaited(f.setLastModified(DateTime.now()).catchError((_) {}));
        return b;
      }
    } on FileSystemException {
      // Not here yet.
    }
    final b = await fetch(url);
    try {
      await f.parent.create(recursive: true);
      // Under another name first: half a picture must never be found.
      final half = File('${f.path}.part');
      await half.writeAsBytes(b);
      await half.rename(f.path);
    } on FileSystemException {
      // It still shows, it just isn't kept.
    }
    return b;
  }

  Future<void> tidy() async {
    try {
      final files = <(File, FileStat)>[
        await for (final f in Directory(dir).list())
          if (f is File) (f, await f.stat()),
      ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var sum = 0;
      for (final (f, s) in files) {
        sum += s.size;
        if (sum > most) await f.delete();
      }
    } on FileSystemException {
      // Nothing kept yet, or somebody else is cleaning up.
    }
  }
}

class StoredImage extends ImageProvider<StoredImage> {
  const StoredImage(this.url, this.pictures);
  final String url;
  final Pictures pictures;

  @override
  Future<StoredImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    StoredImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(decode),
    scale: 1,
    debugLabel: url,
  );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final b = await pictures.bytes(url);
      return await decode(await ui.ImmutableBuffer.fromUint8List(b));
    } catch (_) {
      // Without this a failed picture would stay failed until a restart.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is StoredImage && other.url == url;
  @override
  int get hashCode => url.hashCode;
}
