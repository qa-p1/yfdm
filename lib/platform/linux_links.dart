import 'dart:io';

import 'package:path/path.dart' as p;

const _id = 'io.github.qap1.yfdm';

/// The `.deb` tells the system about yfdm. The AppImage and the plain folder
/// have nobody to do that, so the app itself adds the menu entry that also
/// makes yfdm:// links from the browser extension work.
Future<void> registerOnLinux({
  Map<String, String>? environment,
  String? executable,
  String? iconPath,
}) async {
  final env = environment ?? Platform.environment;
  final home = env['HOME'];
  final exe = env['APPIMAGE'] ?? executable ?? Platform.resolvedExecutable;
  if (home == null || home.isEmpty || !worthRegistering(exe)) return;
  final share = env['XDG_DATA_HOME']?.isNotEmpty == true
      ? env['XDG_DATA_HOME']!
      : p.join(home, '.local', 'share');
  final entry = File(p.join(share, 'applications', '$_id.desktop'));
  final text = desktopEntry(exe);
  try {
    if (entry.existsSync() && entry.readAsStringSync() == text) return;
    entry.parent.createSync(recursive: true);
    entry.writeAsStringSync(text);
    final icon = File(
      iconPath ??
          p.join(
            p.dirname(Platform.resolvedExecutable),
            'data',
            'flutter_assets',
            'assets',
            'icon',
            'icon_rounded.png',
          ),
    );
    final to = File(
      p.join(share, 'icons', 'hicolor', '512x512', 'apps', '$_id.png'),
    );
    if (icon.existsSync()) {
      to.parent.createSync(recursive: true);
      icon.copySync(to.path);
    }
    await Process.run('update-desktop-database', [entry.parent.path]);
  } catch (_) {
    // Nice to have: everything else works without it.
  }
}

/// Installed packages bring their own entry, and a build folder comes and goes.
bool worthRegistering(String exe) =>
    !exe.startsWith('/usr/') &&
    !exe.startsWith('/opt/') &&
    !exe.startsWith('/app/') &&
    !exe.contains('/build/linux/') &&
    !exe.startsWith('/tmp/');

String desktopEntry(String exe) {
  // Quoted the way the desktop entry rules ask for.
  final quoted = exe
      .replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\\\${m[0]}')
      .replaceAll('%', '%%');
  return '''
[Desktop Entry]
Type=Application
Name=yfdm
Comment=Download anything from any link
Keywords=download;video;music;youtube;
Exec="$quoted" %u
Icon=$_id
Terminal=false
Categories=Network;FileTransfer;
MimeType=x-scheme-handler/yfdm;
StartupWMClass=$_id
''';
}
