/// Runs ffmpeg: the copy built into the app, or a program for tests.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_audio/signal.dart';

class ToolError implements Exception {
  ToolError(this.message, {this.cancelled = false});
  final String message;
  final bool cancelled;
  @override
  String toString() => message;
}

/// What is inside a media file.
class Contents {
  const Contents({
    this.duration,
    this.video,
    this.audio,
    this.subtitles = 0,
    this.height,
  });
  final double? duration;

  /// Codec names as ffmpeg gives them: h264, vp9, aac, opus...
  final String? video;
  final String? audio;
  final int subtitles;
  final int? height;

  /// iPhone, iPad and Mac show these. Of any other they only play the sound.
  bool get showsOnApple =>
      video == null ||
      const {'h264', 'hevc', 'mpeg4', 'mjpeg', 'prores'}.contains(video);

  factory Contents.fromStreams(double? duration, List<Map> streams) {
    String? codec(String type) {
      for (final s in streams) {
        if (s['codec_type'] != type) continue;
        // A cover counts as a video stream, but it isn't one.
        if ((s['disposition'] as Map?)?['attached_pic'] == 1) continue;
        return s['codec_name'] as String?;
      }
      return null;
    }

    return Contents(
      duration: duration,
      video: codec('video'),
      audio: codec('audio'),
      subtitles: streams.where((s) => s['codec_type'] == 'subtitle').length,
      height: streams
          .where((s) => s['codec_type'] == 'video')
          .map((s) => (s['height'] as num?)?.toInt())
          .firstOrNull,
    );
  }
}

/// Lets a caller stop what is running.
class Stopper {
  bool stopped = false;
  void Function()? _stop;
  void stop() {
    stopped = true;
    _stop?.call();
  }

  void _bind(void Function() f) {
    _stop = f;
    if (stopped) f();
  }
}

abstract class MediaTool {
  Future<Contents> look(String path);

  /// [onTime] gets the seconds of output written so far.
  Future<void> run(
    List<String> args, {
    void Function(double seconds)? onTime,
    Stopper? stopper,
  });
}

class BuiltInTool implements MediaTool {
  static Future<void>? _signals;

  /// ffmpeg takes over the signals that ask a program to quit, and the app
  /// around it would never hear them.
  static Future<void> _leaveSignals() => _signals ??= () async {
    if (!Platform.isLinux && !Platform.isMacOS) return;
    try {
      for (final s in [Signal.sigTerm, Signal.sigInt, Signal.sigQuit]) {
        await FFmpegKitConfig.ignoreSignal(s);
      }
    } catch (_) {}
  }();

  @override
  Future<Contents> look(String path) async {
    final s = await FFprobeKit.getMediaInformation(path);
    final info = s.getMediaInformation();
    if (info == null) {
      throw ToolError('Not a media file: ${await s.getOutput()}');
    }
    return Contents.fromStreams(
      double.tryParse(info.getDuration() ?? ''),
      info.getStreams().map((x) => x.getAllProperties() ?? {}).toList(),
    );
  }

  @override
  Future<void> run(
    List<String> args, {
    void Function(double seconds)? onTime,
    Stopper? stopper,
  }) async {
    if (stopper?.stopped ?? false) throw ToolError('Stopped', cancelled: true);
    await _leaveSignals();
    final done = Completer<void>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (s) async {
        final code = await s.getReturnCode();
        if (ReturnCode.isSuccess(code)) {
          done.complete();
        } else if (ReturnCode.isCancel(code)) {
          done.completeError(ToolError('Stopped', cancelled: true));
        } else {
          done.completeError(ToolError(_tail(await s.getOutput() ?? '')));
        }
      },
      null,
      (st) {
        if (st.getTime() > 0) onTime?.call(st.getTime() / 1000);
      },
    );
    stopper?._bind(() => FFmpegKit.cancel(session.getSessionId()));
    await done.future;
  }
}

/// ffmpeg and ffprobe as separate programs.
class ProgramTool implements MediaTool {
  ProgramTool({this.ffmpeg = 'ffmpeg', this.ffprobe = 'ffprobe'});
  final String ffmpeg;
  final String ffprobe;

  @override
  Future<Contents> look(String path) async {
    final r = await Process.run(ffprobe, [
      '-v',
      'error',
      '-show_streams',
      '-show_format',
      '-of',
      'json',
      path,
    ]);
    if (r.exitCode != 0) throw ToolError('Not a media file: ${r.stderr}');
    final j = jsonDecode(r.stdout as String) as Map;
    return Contents.fromStreams(
      double.tryParse('${(j['format'] as Map?)?['duration']}'),
      (j['streams'] as List).cast<Map>(),
    );
  }

  @override
  Future<void> run(
    List<String> args, {
    void Function(double seconds)? onTime,
    Stopper? stopper,
  }) async {
    final p = await Process.start(ffmpeg, ['-nostdin', ...args]);
    stopper?._bind(p.kill);
    final log = StringBuffer();
    await Future.wait([
      p.stdout.drain<void>(),
      p.stderr.transform(utf8.decoder).forEach((l) {
        log.write(l);
        final m = RegExp(r'time=(\d+):(\d+):([\d.]+)').firstMatch(l);
        if (m != null) {
          onTime?.call(
            int.parse(m[1]!) * 3600 +
                int.parse(m[2]!) * 60 +
                double.parse(m[3]!),
          );
        }
      }),
    ]);
    final code = await p.exitCode;
    if (stopper?.stopped ?? false) throw ToolError('Stopped', cancelled: true);
    if (code != 0) throw ToolError(_tail(log.toString()));
  }
}

String _tail(String log) {
  final lines = log.trim().split('\n');
  return lines.skip(lines.length > 6 ? lines.length - 6 : 0).join('\n');
}
