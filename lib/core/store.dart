import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A JSON file written a moment after the last change, never half-written.
class JsonFile {
  JsonFile(this.file);
  final File file;
  Timer? _timer;
  String Function()? _pending;
  Future<void> _last = Future.value();

  Future<Object?> read() async {
    try {
      return jsonDecode(await file.readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      // Keep a damaged file for a look instead of writing over it.
      try {
        await file.copy('${file.path}.damaged');
      } catch (_) {}
      return null;
    }
  }

  void write(Object? Function() data) => writeText(() => jsonEncode(data()));

  /// For lists whose entries keep their own JSON, so that one change does not
  /// encode ten thousand others again.
  void writeText(String Function() json) {
    _pending = json;
    _timer ??= Timer(const Duration(milliseconds: 500), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    final make = _pending;
    _pending = null;
    if (make == null) return _last;
    final text = make();
    return _last = _last.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
      } on FileSystemException {
        // A full disk must not take the app down; the next change tries again.
      }
    });
  }
}
