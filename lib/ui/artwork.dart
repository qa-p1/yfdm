import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:yf_kit/yf_kit.dart';

import '../core/downloads.dart';
import '../core/models.dart';
import 'pictures.dart';

/// Where artwork comes from (swapped out in previews and tests).
ImageProvider Function(String url) artworkImage = (url) =>
    url.startsWith('http')
    ? switch (Pictures.instance) {
        null => NetworkImage(url),
        final p => StoredImage(url, p),
      }
    : FileImage(
        File(
          url.startsWith(stillMark)
              ? p.join(stillsDir, url.substring(stillMark.length))
              : url,
        ),
      );

/// Pictures yfdm made itself are kept by name only: on iPhones the folder
/// they are in moves with every update.
const stillMark = 'still:';
String stillsDir = '';

const videoExts = {'mp4', 'mkv', 'mov', 'webm', 'm4v', 'avi', 'ts', '3gp'};
const audioExts = {'mp3', 'm4a', 'flac', 'wav', 'ogg', 'opus', 'aac', 'mka'};
const imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'avif', 'heic'};

/// The kind a finished file is by its ending, also for plain file links.
ChoiceKind kindOf(DownloadItem i) {
  final e = p.extension(i.path ?? i.title).replaceFirst('.', '').toLowerCase();
  // A clip turned into a GIF is a picture.
  if (e == 'gif') return ChoiceKind.image;
  if (i.kind != ChoiceKind.file) return i.kind;
  if (videoExts.contains(e)) return ChoiceKind.video;
  if (audioExts.contains(e)) return ChoiceKind.audio;
  if (imageExts.contains(e)) return ChoiceKind.image;
  return ChoiceKind.file;
}

IconData iconFor(ChoiceKind k, {String? ext}) => switch (k) {
  ChoiceKind.video || ChoiceKind.videoOnly => Ph.filmStrip,
  ChoiceKind.audio => Ph.waveform,
  ChoiceKind.image => Ph.image,
  ChoiceKind.page => Ph.browser,
  ChoiceKind.file => switch ((ext ?? '').toLowerCase()) {
    'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'xz' => Ph.fileZip,
    'pdf' => Ph.filePdf,
    'apk' ||
    'exe' ||
    'msi' ||
    'dmg' ||
    'deb' ||
    'rpm' ||
    'appimage' ||
    'ipa' => Ph.package,
    final e when videoExts.contains(e) => Ph.filmStrip,
    final e when audioExts.contains(e) => Ph.waveform,
    final e when imageExts.contains(e) => Ph.image,
    _ => Ph.file,
  },
};

/// The icon for a download, by the file it made or will make.
IconData iconOf(DownloadItem i) {
  final ext = p.extension(i.path ?? i.title).replaceFirst('.', '');
  return iconFor(kindOf(i), ext: ext.isEmpty ? i.detail : ext);
}

/// Artwork with a calm placeholder and a soft fade-in.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    this.url,
    required this.icon,
    this.radius = YfRadii.quiet,
    this.size,
    this.fit = BoxFit.cover,
  });
  final String? url;
  final IconData icon;
  final double radius;

  /// Null to fill the space it is given.
  final double? size;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final s = size;
    final placeholder = ColoredBox(
      color: c.accentSoft,
      child: Center(
        child: Icon(icon, size: s == null ? 34 : s * 0.44, color: c.accentText),
      ),
    );
    final u = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: s,
        height: s,
        child: u == null || u.isEmpty
            ? placeholder
            : Image(
                image: ResizeImage.resizeIfNeeded(
                  s == null ? 960 : (s * 3).round(),
                  null,
                  artworkImage(u),
                ),
                fit: fit,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
                frameBuilder: (context, child, frame, sync) => sync
                    ? child
                    : Stack(
                        fit: StackFit.passthrough,
                        children: [
                          Positioned.fill(child: placeholder),
                          AnimatedOpacity(
                            opacity: frame == null ? 0 : 1,
                            duration: YfMotion.standard,
                            child: child,
                          ),
                        ],
                      ),
              ),
      ),
    );
  }
}
