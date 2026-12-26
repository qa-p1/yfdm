/// Talks to the embedded extractor (yt-dlp in embedded Python) over a local
/// socket, and answers its requests to run JavaScript in the Rust engine.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:serious_python/serious_python.dart';

import '../src/rust/api/engine.dart' as rust;

class ExtractorError implements Exception {
  ExtractorError(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'ExtractorError($code): $message';
}

class Extractor {
  Extractor._();
  static final instance = Extractor._();

  Socket? _socket;
  final _pending = <String, Completer<Object?>>{};
  final _listeners = <String, void Function(Map<String, Object?>)>{};
  int _next = 0;
  Future<void>? _starting;
  String _token = '';
  late String _portFile;
  bool available = false;
  Map<String, Object?> info = const {};

  /// Start the Python service in the background. Safe to call more than once.
  Future<void> start(String dataDir, {String version = ''}) =>
      _starting ??= _start(dataDir, version);

  Future<void> _start(String dataDir, String version) async {
    final rnd = Random.secure();
    _token = List.generate(24, (_) => rnd.nextInt(16).toRadixString(16)).join();
    final dir = Directory(p.join(dataDir, 'extractor'))
      ..createSync(recursive: true);
    _portFile = p.join(dir.path, 'port');
    final pf = File(_portFile);
    if (pf.existsSync()) pf.deleteSync();
    await SeriousPython.run(
      appFileName: 'main.py',
      environmentVariables: {
        'YFDM_PORT_FILE': _portFile,
        'YFDM_TOKEN': _token,
        'YFDM_DATA_DIR': dir.path,
        'YFDM_APP_VERSION': version,
        'PYTHONIOENCODING': 'utf-8',
        'PYTHONUNBUFFERED': '1',
      },
    );
  }

  Future<void>? _connecting;

  /// Two links at once share one connection.
  Future<void> _connect() {
    if (_socket != null && available) return Future.value();
    return _connecting ??= _open().whenComplete(() => _connecting = null);
  }

  Future<void> _open() async {
    if (_socket != null) return;
    if (_starting == null) {
      throw ExtractorError('offline', 'Extractor not started');
    }
    await _starting;
    final deadline = DateTime.now().add(const Duration(seconds: 40));
    int? port;
    while (DateTime.now().isBefore(deadline)) {
      final f = File(_portFile);
      if (f.existsSync()) {
        port = int.tryParse(f.readAsStringSync().trim());
        if (port != null) break;
      }
      await Future.delayed(const Duration(milliseconds: 40));
    }
    if (port == null) {
      throw ExtractorError('offline', 'Extractor did not start');
    }
    final s = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 5),
    );
    _socket = s;
    s
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onDone: _onClosed,
          onError: (_) => _onClosed(),
          cancelOnError: true,
        );
    final hello = await _send({
      'op': 'hello',
      'token': _token,
    }, timeout: const Duration(seconds: 10));
    if (hello is Map) {
      info = hello.cast<String, Object?>();
    }
    available = true;
  }

  void _onClosed() {
    _socket = null;
    available = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(
          ExtractorError('offline', 'Extractor connection closed'),
        );
      }
    }
    _pending.clear();
  }

  Future<void> _onLine(String line) async {
    final Map<String, Object?> msg;
    try {
      // The answer for a long playlist takes long enough to stop an animation.
      final Object? j = line.length < 100000
          ? jsonDecode(line)
          : await Isolate.run(() => jsonDecode(line));
      msg = (j as Map).cast<String, Object?>();
    } catch (_) {
      return;
    }
    final re = msg['re'] as String?;
    if (re != null && msg.containsKey('event')) {
      _listeners[re]?.call(msg);
      return;
    }
    if (re != null) {
      final c = _pending.remove(re);
      if (c == null || c.isCompleted) return;
      if (msg['ok'] == true) {
        c.complete(msg['result']);
      } else {
        final e = (msg['error'] as Map?) ?? {};
        c.completeError(
          ExtractorError('${e['code'] ?? 'failed'}', '${e['message'] ?? ''}'),
        );
      }
      return;
    }
    if (msg['op'] == 'js') {
      _runJs(msg['id'] as String, msg['script'] as String);
    }
  }

  Future<void> _runJs(String id, String script) async {
    try {
      final out = await rust.jsEval(script: script);
      _write({'re': id, 'ok': true, 'result': out});
    } catch (e) {
      _write({
        're': id,
        'ok': false,
        'error': {'message': '$e'},
      });
    }
  }

  void _write(Map<String, Object?> m) {
    _socket?.add(utf8.encode('${jsonEncode(m)}\n'));
  }

  Future<Object?> _send(
    Map<String, Object?> m, {
    Duration timeout = const Duration(seconds: 60),
    void Function(Map<String, Object?>)? onEvent,
  }) {
    final id = 'd${_next++}';
    final c = Completer<Object?>();
    _pending[id] = c;
    if (onEvent != null) _listeners[id] = onEvent;
    _write({...m, 'id': id});
    return c.future
        .timeout(
          timeout,
          onTimeout: () {
            _pending.remove(id);
            throw ExtractorError('timeout', 'The site took too long to answer');
          },
        )
        .whenComplete(() => _listeners.remove(id));
  }

  /// Sign-in sources used for every request (see SignIns).
  String? cookieFile;
  String? browser;
  String? proxy;

  /// Newer extractor files, used from the next start on.
  Future<void> installUpdate(
    String version,
    List<String> wheels,
    String app,
  ) async {
    await _connect();
    await _send({
      'op': 'install_update',
      'version': version,
      'wheels': wheels,
      'app': app,
    });
  }

  /// The yt-dlp version in use, once it runs.
  Future<String?> version() async {
    await _connect();
    return info['ytdlp'] as String?;
  }

  Future<Map<String, Object?>> probe(String url, {int? limit}) async {
    await _connect();
    final r = await _send({
      'op': 'probe',
      'url': url,
      'cookies': cookieFile,
      'browser': browser,
      'proxy': proxy,
      'limit': limit,
    }, timeout: const Duration(seconds: 90));
    return (r as Map).cast<String, Object?>();
  }

  /// Fetch formats the engine can't, each into its own file in [dir].
  Future<List<String>> download({
    required String jobId,
    required String url,
    required List<String> formats,
    required String dir,
    required int connections,
    required int speedLimit,
    required void Function(int done, int total, double speed) onProgress,
  }) async {
    await _connect();
    final r = await _send(
      {
        'op': 'download',
        'url': url,
        'cookies': cookieFile,
        'browser': browser,
        'proxy': proxy,
        'formats': formats,
        'dir': dir,
        'connections': connections,
        'speed_limit': speedLimit > 0 ? speedLimit : null,
        'job': jobId,
      },
      timeout: const Duration(hours: 24),
      onEvent: (e) => onProgress(
        (e['done'] as num?)?.toInt() ?? 0,
        (e['total'] as num?)?.toInt() ?? 0,
        (e['speed'] as num?)?.toDouble() ?? 0,
      ),
    );
    return ((r as Map)['paths'] as List).cast<String>();
  }

  Future<void> cancelDownload(String jobId) async {
    if (_socket == null) return;
    await _send({
      'op': 'cancel',
      'target': jobId,
    }, timeout: const Duration(seconds: 5)).catchError((_) => null);
  }
}
