import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:yfdm/core/downloads.dart';
import 'package:yfdm/core/engine.dart';
import 'package:yfdm/core/history.dart';
import 'package:yfdm/core/media_tool.dart';
import 'package:yfdm/core/models.dart';
import 'package:yfdm/core/resolver.dart';
import 'package:yfdm/core/settings.dart';

/// Jobs move only when a test says so.
class FakeEngine implements Engine {
  FakeEngine(this.root);
  final String root;
  final _events = StreamController<JobEvent>.broadcast(sync: true);
  final started = <String>[];
  final active = <String>{};
  final jobs =
      <
        String,
        ({String dir, String stem, String ext, List<PartData> parts, bool keep})
      >{};
  final cancelled = <String>[];
  final limits = <String, int>{};
  final finishedLive = <String>[];
  int total = 0;
  String proxy = '';
  int? free;
  final answers = <String, String>{};

  @override
  Stream<JobEvent> events() => _events.stream;
  void emit(
    String id,
    JobState s, {
    int done = 0,
    int total = 0,
    String? path,
    String? kind,
  }) => _events.add(
    JobEvent(
      id: id,
      state: s,
      done: BigInt.from(done),
      total: BigInt.from(total),
      speed: BigInt.from(1000),
      path: path,
      errorKind: kind,
      error: kind,
    ),
  );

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
  }) {
    if (!active.add(id)) throw StateError('$id started twice');
    started.add(id);
    jobs[id] = (dir: dir, stem: stem, ext: ext, parts: parts, keep: keepParts);
  }

  /// The job's files arrive.
  void complete(String id) {
    final j = jobs[id]!;
    active.remove(id);
    if (j.keep) {
      final d = Directory(p.join(root, 'jobs', id))
        ..createSync(recursive: true);
      for (var i = 0; i < j.parts.length; i++) {
        File(p.join(d.path, 'part$i')).writeAsStringSync('x' * 100);
      }
      emit(id, JobState.done, done: 100, total: 100, path: d.path);
    } else {
      final f = File(freePath(j.dir, j.stem, j.ext))
        ..writeAsStringSync('x' * 100);
      emit(id, JobState.done, done: 100, total: 100, path: f.path);
    }
  }

  void fail(String id, String kind) {
    active.remove(id);
    emit(id, JobState.failed, kind: kind);
  }

  @override
  void pause(String id) => scheduleMicrotask(() {
    if (active.remove(id)) emit(id, JobState.paused);
  });
  @override
  void cancel(String id) {
    cancelled.add(id);
    if (active.remove(id))
      scheduleMicrotask(() => emit(id, JobState.cancelled));
  }

  @override
  void setLimit(String id, int speedLimit) => limits[id] = speedLimit;
  @override
  void finish(String id) => finishedLive.add(id);
  @override
  void configure({required int speedLimit, required String proxy}) {
    total = speedLimit;
    this.proxy = proxy;
  }

  @override
  String safeStem(String name) =>
      name.replaceAll(RegExp(r'[/\\:]'), '-').trim();
  @override
  String freePath(String dir, String stem, String ext) {
    final e = ext.replaceFirst('.', '');
    for (var n = 1; ; n++) {
      final f = p.join(
        dir,
        '${safeStem(stem)}${n > 1 ? ' ($n)' : ''}${e.isEmpty ? '' : '.$e'}',
      );
      if (FileSystemEntity.typeSync(f) == FileSystemEntityType.notFound)
        return f;
    }
  }

  @override
  int? freeSpace(String path) => free;
  @override
  Future<(String, int)> savePage(String url, String dir, String stem) async {
    final f = File(freePath(dir, stem, 'html'))..writeAsStringSync('<html>');
    return (f.path, 0);
  }

  @override
  Future<Uint8List> get(String url, {int max = 0}) async {
    for (final e in answers.entries) {
      if (url.contains(e.key)) return Uint8List.fromList(e.value.codeUnits);
    }
    throw StateError('HTTP 404');
  }

  @override
  Future<Map<String, String>> checksums(String path) async => {
    'SHA-256': 'aa' * 32,
    'SHA-1': 'bb' * 20,
    'MD5': 'cc' * 16,
  };
  @override
  Future<(String, List<String>)> unzip(String path) async =>
      (p.withoutExtension(path), [p.join(p.withoutExtension(path), 'a')]);
}

/// "Converts" by copying the first input.
class CopyTool implements MediaTool {
  final runs = <List<String>>[];
  @override
  Future<Contents> look(String path) async =>
      const Contents(duration: 100, video: 'h264', audio: 'aac');
  @override
  Future<void> run(
    List<String> args, {
    void Function(double)? onTime,
    Stopper? stopper,
  }) async {
    runs.add(args);
    File(args[args.indexOf('-i') + 1]).copySync(args.last);
  }
}

class FakeResolver extends Resolver {
  FakeResolver(this.results, FakeEngine e) : super(engine: e);
  final Map<String, LinkResult> results;
  final asked = <String>[];

  /// Holds the answer for a link back.
  final gates = <String, Completer<void>>{};

  /// Links that had to be looked at anew.
  final anew = <String>[];
  @override
  Future<LinkResult> resolve(
    String url, {
    int depth = 0,
    int? limit,
    bool fresh = false,
  }) async {
    asked.add(url);
    if (fresh) anew.add(url);
    await gates[url]?.future;
    return results[url] ??
        LinkResult(
          url: url,
          kind: LinkKind.problem,
          issue: Issue.gone,
          detail: 'HTTP 404',
        );
  }
}

Choice clip(String url, {int height = 1080, int size = 1000}) => Choice(
  key: 'v:$height',
  kind: ChoiceKind.video,
  label: '${height}p',
  detail: 'MP4',
  size: size,
  height: height,
  plan: EnginePlan(
    parts: [
      PartData(kind: PartKindData.http, url: '$url/v', role: PartRole.video),
      PartData(kind: PartKindData.http, url: '$url/a', role: PartRole.audio),
    ],
    mux: true,
    ext: 'mp4',
  ),
);

LinkResult media(String url, String title, {String? site, String? thumb}) =>
    LinkResult(
      url: url,
      kind: LinkKind.media,
      title: title,
      site: site,
      uploader: 'Field Notes - Topic',
      id: 'abc',
      thumbnail: thumb,
      video: [clip(url), clip(url, height: 720)],
      audio: [
        Choice(
          key: 'a:best',
          kind: ChoiceKind.audio,
          label: 'Best audio',
          detail: 'AAC',
          plan: EnginePlan(
            parts: [PartData(kind: PartKindData.http, url: '$url/a')],
            ext: 'm4a',
          ),
        ),
      ],
    );

class Rig {
  Rig(this.dir, {Map<String, LinkResult>? results}) {
    engine = FakeEngine(dir.path);
    settings = Settings(File(p.join(dir.path, 'prefs.json')));
    history = History(File(p.join(dir.path, 'history.json')));
    resolver = FakeResolver(results ?? {}, engine);
    downloads = make();
    _last = this;
  }
  static Rig? _last;
  final Directory dir;
  late final FakeEngine engine;
  late final Settings settings;
  late final History history;
  late final FakeResolver resolver;
  late Downloads downloads;
  final tool = CopyTool();
  String get out => p.join(dir.path, 'out');

  Downloads make() => Downloads(
    settings: settings,
    history: history,
    engine: engine,
    storeFile: File(p.join(dir.path, 'downloads.json')),
    usualDir: out,
    workDir: p.join(dir.path, 'work'),
    tool: tool,
    resolver: resolver,
    stopFetch: (_) {},
  );
}

/// Lets files, microtasks and short timers happen. A download that is being
/// finished writes real files, so it gets the time a busy machine needs.
Future<void> settle([int ms = 60]) async {
  await Future<void>.delayed(Duration(milliseconds: ms));
  final w = Stopwatch()..start();
  bool finishing() =>
      Rig._last?.downloads.items.any((i) => i.state == ItemState.finishing) ??
      false;
  while (finishing() && w.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // Once it is finished, the next one starts.
    if (!finishing()) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  }
}
