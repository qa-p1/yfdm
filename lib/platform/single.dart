import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// Makes sure one copy of yfdm runs. A second one hands its links to the first
/// and quits.
class SingleCopy {
  SingleCopy._(this._lock, this._server);
  final RandomAccessFile _lock;
  final ServerSocket _server;
  void Function(List<String> args)? _onArgs;
  final _early = <List<String>>[];

  /// What a later copy was started with; an empty list just means "come up".
  set onArgs(void Function(List<String> args) f) {
    _onArgs = f;
    _early
      ..forEach(f)
      ..clear();
  }

  /// Null when another copy is running and has taken [args].
  static Future<SingleCopy?> claim(String dir, List<String> args) async {
    Directory(dir).createSync(recursive: true);
    final lock = await File(p.join(dir, 'running.lock'))
        .open(mode: FileMode.append);
    final door = File(p.join(dir, 'running.json'));
    try {
      await lock.lock(FileLock.exclusive);
    } on FileSystemException {
      await lock.close();
      if (await _tell(door, args)) return null;
      // It holds the lock but doesn't answer: it is just closing. Its files
      // are still in use, so this copy leaves too.
      return null;
    }
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final rnd = Random.secure();
    final token = [
      for (var i = 0; i < 24; i++) rnd.nextInt(16).toRadixString(16),
    ].join();
    door.writeAsStringSync(jsonEncode({'port': server.port, 'token': token}));
    if (!Platform.isWindows) await Process.run('chmod', ['600', door.path]);
    final me = SingleCopy._(lock, server);
    server.listen((s) => me._listen(s, token));
    return me;
  }

  /// Lets the next copy in. The lock is also held only as long as something
  /// still uses it: a file nobody can reach gets closed, and the lock with it.
  Future<void> release() async {
    await _server.close();
    await _lock.close();
  }

  void _listen(Socket s, String token) {
    s
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .take(1)
        .timeout(const Duration(seconds: 3))
        .listen((line) async {
          try {
            final m = jsonDecode(line) as Map;
            if (m['token'] != token) return s.destroy();
            final args = (m['args'] as List).cast<String>();
            final f = _onArgs;
            f == null ? _early.add(args) : f(args);
            s.writeln('ok');
            await s.flush();
            await s.close();
          } catch (_) {
            s.destroy();
          }
        }, onError: (_) => s.destroy());
  }

  static Future<bool> _tell(File door, List<String> args) async {
    // The first copy may still be opening its door.
    for (var i = 0; i < 20; i++) {
      try {
        final m = jsonDecode(door.readAsStringSync()) as Map;
        final s = await Socket.connect(
          InternetAddress.loopbackIPv4,
          m['port'] as int,
          timeout: const Duration(seconds: 1),
        );
        s.writeln(jsonEncode({'token': m['token'], 'args': args}));
        await s.flush();
        final ok = await s
            .cast<List<int>>()
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 3));
        s.destroy();
        if (ok.trim() == 'ok') return true;
      } catch (_) {
        // Try again below.
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }
}
