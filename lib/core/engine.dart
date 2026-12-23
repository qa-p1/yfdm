/// The Rust engine behind a small interface, so the queue can be tested
/// without it.
library;

import 'dart:typed_data';

import '../src/rust/api/engine.dart' as rust;
import '../src/rust/api/types.dart';
import 'models.dart';

export '../src/rust/api/types.dart' show JobEvent, JobState;

abstract class Engine {
  Stream<JobEvent> events();
  void start({
    required String id,
    required String dir,
    required String stem,
    required String ext,
    required List<PartData> parts,
    required bool keepParts,
    required int connections,
    required int speedLimit,
  });
  void pause(String id);

  /// Stops the job and clears what it fetched.
  void cancel(String id);
  void setLimit(String id, int speedLimit);

  /// Ends a recording and keeps it.
  void finish(String id);
  void configure({required int speedLimit, required String proxy});
  String safeStem(String name);
  String freePath(String dir, String stem, String ext);
  int? freeSpace(String path);
  Future<(String, int)> savePage(String url, String dir, String stem);
  Future<Uint8List> get(String url, {int max = 4 << 20});
}

class RustEngine implements Engine {
  @override
  Stream<JobEvent> events() => rust.engineEvents();

  @override
  void start({
    required String id,
    required String dir,
    required String stem,
    required String ext,
    required List<PartData> parts,
    required bool keepParts,
    required int connections,
    required int speedLimit,
  }) => rust.jobStart(
    spec: JobSpec(
      id: id,
      dir: dir,
      stem: stem,
      ext: ext,
      mux: false,
      keepParts: keepParts,
      connections: connections,
      speedLimit: BigInt.from(speedLimit),
      parts: [
        for (final x in parts)
          PartSpec(
            kind: PartKind.values.byName(x.kind.name),
            url: x.url,
            headers: [for (final e in x.headers.entries) (e.key, e.value)],
            sizeHint: x.sizeHint == null ? null : BigInt.from(x.sizeHint!),
            ext: x.ext,
            initUrl: x.initUrl,
            segmentUrls: x.segmentUrls,
            optional: x.optional,
            live: x.live,
          ),
      ],
    ),
  );

  @override
  void pause(String id) => rust.jobPause(id: id);
  @override
  void cancel(String id) => rust.jobCancel(id: id);
  @override
  void setLimit(String id, int speedLimit) =>
      rust.jobSetLimit(id: id, speedLimit: BigInt.from(speedLimit));
  @override
  void finish(String id) => rust.jobFinish(id: id);
  @override
  void configure({required int speedLimit, required String proxy}) =>
      rust.engineConfigure(
        speedLimit: BigInt.from(speedLimit),
        proxy: proxy.isEmpty ? null : proxy,
      );
  @override
  String safeStem(String name) => rust.safeFileStem(name: name);
  @override
  String freePath(String dir, String stem, String ext) =>
      rust.freePath(dir: dir, stem: stem, ext: ext);
  @override
  int? freeSpace(String path) => rust.freeSpace(path: path)?.toInt();
  @override
  Future<(String, int)> savePage(String url, String dir, String stem) =>
      rust.savePage(url: url, dir: dir, stem: stem);
  @override
  Future<Uint8List> get(String url, {int max = 4 << 20}) =>
      rust.httpGet(url: url, max: max);
}
