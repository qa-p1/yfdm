import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/downloads.dart';
import '../core/media_tool.dart';
import '../core/models.dart';
import '../ui/artwork.dart';

/// A picture for finished files whose site gave none: a frame of the video,
/// or the cover inside the song.
class Stills {
  Stills(this.dir, this.tool) {
    stillsDir = dir;
  }
  final String dir;
  final MediaTool tool;

  Future<void> add(DownloadItem i, Downloads downloads) async {
    final file = i.path;
    if (i.thumbnail != null || file == null || !File(file).existsSync()) return;
    final kind = kindOf(i);
    if (kind == ChoiceKind.image) return downloads.setThumbnail(i, file);
    final audio = kind == ChoiceKind.audio;
    if (!audio && kind != ChoiceKind.video && kind != ChoiceKind.videoOnly)
      return;
    try {
      Directory(dir).createSync(recursive: true);
      final to = p.join(dir, '${i.id}.jpg');
      // A tenth of the way in: past the black start, before the plot.
      final at = audio ? 0.0 : ((await tool.look(file)).duration ?? 0) / 10;
      await tool.run([
        '-ss',
        '$at',
        '-i',
        file,
        '-map',
        '0:v:0',
        '-frames:v',
        '1',
        '-vf',
        'scale=480:-2',
        '-q:v',
        '4',
        '-y',
        to,
      ]);
      if (File(to).existsSync())
        downloads.setThumbnail(i, '$stillMark${i.id}.jpg');
    } catch (_) {
      // No picture, then: the icon does.
    }
  }

  /// Pictures of downloads that are no longer listed.
  void tidy(Downloads downloads) {
    final d = Directory(dir);
    if (!d.existsSync()) return;
    for (final f in d.listSync().whereType<File>()) {
      if (downloads.byId(p.basenameWithoutExtension(f.path)) == null)
        f.deleteSync();
    }
  }
}
