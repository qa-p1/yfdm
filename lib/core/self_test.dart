/// Release-build smoke test, used only by CI: with `YFDM_SELFTEST=<file>` set,
/// the app checks its own engine and extractor, writes a report and quits.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../src/rust/api/engine.dart' as rust;
import 'engine.dart';
import 'extractor.dart';
import 'finish.dart';
import 'media_tool.dart';
import 'models.dart';
import 'recipe.dart';
import 'resolver.dart';

Future<void> runSelfTest(String reportPath, String dataDir) async {
  final report = <String, Object?>{};
  Future<void> step(String name, Future<Object?> Function() f) async {
    final sw = Stopwatch()..start();
    try {
      report[name] = {
        'ok': true,
        'result': await f().timeout(const Duration(minutes: 3)),
        'ms': sw.elapsedMilliseconds,
      };
    } catch (e) {
      report[name] = {'ok': false, 'error': '$e', 'ms': sw.elapsedMilliseconds};
    }
  }

  await step(
    'js',
    () => rust.jsEval(script: 'console.log([1,2,3].map(x => x * 2).join(","))'),
  );
  await step('extractor', () async {
    await Extractor.instance
        .probe('https://www.w3schools.com/html/mov_bbb.mp4')
        .catchError((_) => <String, Object?>{});
    return Extractor.instance.info;
  });
  final engine = RustEngine();
  final resolver = Resolver(engine: engine);
  await step('page', () async {
    final r = await resolver.resolve(
      'https://www.ted.com/talks/dan_dennett_on_our_consciousness',
    );
    if (r.video.isEmpty) throw StateError('no video choices: ${r.kind.name}');
    return {
      'kind': r.kind.name,
      'title': r.title,
      'video': r.video.map((c) => c.label).toList(),
      'audio': r.audio.length,
    };
  });
  late String video;
  await step('download', () async {
    final r = await resolver.resolve(
      'https://www.w3schools.com/html/mov_bbb.mp4',
    );
    final plan = r.files.first.plan as EnginePlan;
    final done = Completer<String>();
    final sub = engine.events().listen((e) {
      if (e.id != 'selftest') return;
      if (e.state == JobState.done) done.complete(e.path);
      if (e.state == JobState.failed) done.completeError(e.error ?? 'failed');
    });
    engine.start(
      id: 'selftest',
      dir: '$dataDir/selftest',
      stem: 'selftest',
      ext: plan.ext,
      parts: plan.parts,
      keepParts: false,
      connections: 4,
      speedLimit: 0,
    );
    video = await done.future;
    await sub.cancel();
    return {'path': video, 'bytes': File(video).lengthSync()};
  });
  await step('ffmpeg', () async {
    final out = <String, int>{};
    for (final (kind, recipe) in const [
      (ChoiceKind.audio, Recipe(sound: SoundFormat.mp3)),
      (ChoiceKind.audio, Recipe(sound: SoundFormat.opus)),
      (ChoiceKind.audio, Recipe(sound: SoundFormat.flac)),
      (ChoiceKind.video, Recipe(box: VideoBox.mkv)),
      (ChoiceKind.audio, Recipe(even: true)),
      (ChoiceKind.video, Recipe(box: VideoBox.gif, start: 1, end: 3)),
    ]) {
      final f = await Finisher(BuiltInTool()).run(
        FinishJob(
          pieces: [Piece(video, PartRole.main)],
          recipe: recipe,
          work: '$dataDir/selftest/${recipe.sound.name}-${recipe.box.name}',
          kind: kind,
        ),
      );
      out[f.single.ext] = File(f.single.path).lengthSync();
    }
    return out;
  });
  File(reportPath)
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  exit(report.values.every((v) => (v as Map)['ok'] == true) ? 0 : 1);
}
