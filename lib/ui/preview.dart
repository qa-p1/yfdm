import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/downloads.dart';
import '../core/models.dart';
import 'artwork.dart';
import 'files.dart';
import 'fmt.dart' as fmt;

/// Plays or shows a finished file inside yfdm.
class Preview extends StatefulWidget {
  const Preview({super.key, required this.item});
  final DownloadItem item;

  /// Pictures everywhere; video and sound where the system has a player for
  /// apps. Windows and Linux use the default player instead.
  static bool canShow(ChoiceKind k, String path) {
    if (k == ChoiceKind.image)
      return !path.toLowerCase().endsWith('.avif') &&
          !path.toLowerCase().endsWith('.heic');
    final plays = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
    if (!plays ||
        (k != ChoiceKind.video &&
            k != ChoiceKind.videoOnly &&
            k != ChoiceKind.audio))
      return false;
    // Apple's player knows neither of these boxes.
    return Platform.isAndroid ||
        !RegExp(
          r'\.(mkv|webm|opus|ogg|mka|avi)$',
          caseSensitive: false,
        ).hasMatch(path);
  }

  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  VideoPlayerController? _player;
  bool _broken = false;

  /// The format's name when only the sound of this video would play.
  String? _unseen;
  bool _controls = true;
  Timer? _hide;
  double _speed = 1;
  bool _repeat = false;

  bool get _isImage => kindOf(widget.item) == ChoiceKind.image;
  bool get _isAudio => kindOf(widget.item) == ChoiceKind.audio;

  @override
  void initState() {
    super.initState();
    if (!_isImage) unawaited(_open());
  }

  Future<void> _open() async {
    final format = await unseen(context, widget.item);
    if (!mounted) return;
    if (format != null) {
      setState(() {
        _unseen = format;
        _broken = true;
      });
      return;
    }
    final c = VideoPlayerController.file(File(widget.item.path!));
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _player = c);
      await c.play();
      _autoHide();
    } catch (_) {
      await c.dispose();
      if (mounted) setState(() => _broken = true);
    }
  }

  void _skip(int seconds) {
    final v = _player;
    if (v == null) return;
    final to = v.value.position + Duration(seconds: seconds);
    v.seekTo(
      to < Duration.zero
          ? Duration.zero
          : to > v.value.duration
          ? v.value.duration
          : to,
    );
    _shown();
  }

  void _toggle() {
    final v = _player;
    if (v == null) return;
    v.value.isPlaying ? v.pause() : v.play();
    _shown();
  }

  static const _speeds = [1.0, 1.25, 1.5, 2.0, 0.5, 0.75];
  void _faster() {
    setState(
      () => _speed = _speeds[(_speeds.indexOf(_speed) + 1) % _speeds.length],
    );
    _player?.setPlaybackSpeed(_speed);
    _autoHide();
  }

  void _again() {
    setState(() => _repeat = !_repeat);
    _player?.setLooping(_repeat);
    _autoHide();
  }

  void _shown() {
    setState(() => _controls = true);
    _autoHide();
  }

  void _autoHide() {
    _hide?.cancel();
    if (_isAudio) return;
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && (_player?.value.isPlaying ?? false))
        setState(() => _controls = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Pictures and video look right on black, in light mode too.
    final dark = YfBrand.yfdm.dark;
    return Theme(
      data: yfTheme(dark),
      child: Builder(
        builder: (context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).pop(),
            const SingleActivator(LogicalKeyboardKey.space): _toggle,
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _skip(-10),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _skip(10),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: _isAudio ? dark.bg : Colors.black,
              body: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _controls = !_controls || _isAudio);
                  _autoHide();
                },
                child: Stack(
                  children: [
                    Positioned.fill(child: _content(context)),
                    AnimatedOpacity(
                      opacity: _controls ? 1 : 0,
                      duration: YfMotion.quick,
                      child: IgnorePointer(
                        ignoring: !_controls,
                        child: _bars(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final i = widget.item;
    if (_isImage) {
      return InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Image.file(
            File(i.path!),
            errorBuilder: (_, _, _) => _sorry(context),
          ),
        ),
      );
    }
    if (_broken) return _sorry(context);
    final v = _player;
    if (_isAudio) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(YfSpace.xxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340, maxHeight: 340),
            child: AspectRatio(
              aspectRatio: 1,
              child: Artwork(
                url: i.thumbnail,
                icon: Ph.musicNotes,
                radius: YfRadii.picture,
              ),
            ),
          ),
        ),
      );
    }
    if (v == null) return const Center(child: CircularProgressIndicator());
    return Center(
      child: AspectRatio(
        aspectRatio: v.value.aspectRatio,
        child: VideoPlayer(v),
      ),
    );
  }

  Widget _sorry(BuildContext context) => YfEmpty(
    icon: Ph.filmStrip,
    title: 'yfdm can\'t play this one',
    detail: _unseen == null
        ? 'Another app on this device probably can.'
        : 'It is a $_unseen video, and this device has no picture for those. '
              'Download it again to get one that plays everywhere, or open '
              'this one in an app like VLC.',
    action: YfQuietButton(
      label: 'Open in another app',
      icon: Ph.arrowSquareOut,
      onPage: true,
      expand: false,
      onTap: () => openOutside(context, widget.item.path!),
    ),
  );

  Widget _bars(BuildContext context) {
    final c = context.yf;
    final v = _player;
    final shade = c.bg.withValues(alpha: 0.72);
    return Column(
      children: [
        ColoredBox(
          color: _isAudio ? Colors.transparent : shade,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                spacing: YfSpace.s,
                children: [
                  YfIconButton(
                    icon: Ph.x,
                    label: 'Close',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      widget.item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YfType.strong.copyWith(color: c.ink),
                    ),
                  ),
                  Builder(
                    builder: (context) => YfIconButton(
                      icon: Ph.shareNetwork,
                      label: 'Share',
                      onTap: () => shareItems(context, [widget.item]),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        if (v != null)
          ColoredBox(
            color: _isAudio ? Colors.transparent : shade,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: ValueListenableBuilder(
                  valueListenable: v,
                  builder: (context, s, _) {
                    final at = s.position.inMilliseconds / 1000;
                    final end = s.duration.inMilliseconds / 1000;
                    final buttons = Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: YfSpace.s,
                      children: [
                        YfIconButton(
                          icon: Ph.repeat,
                          label: _repeat ? 'Stop repeating' : 'Repeat',
                          color: _repeat ? c.accentSoft : null,
                          onTap: _again,
                        ),
                        YfIconButton(
                          icon: Ph.arrowCounterClockwise,
                          label: 'Back 10 seconds',
                          onTap: () => _skip(-10),
                        ),
                        YfIconButton(
                          icon: s.isPlaying ? PhFill.pause : PhFill.play,
                          label: s.isPlaying ? 'Pause' : 'Play',
                          filled: true,
                          onTap: _toggle,
                        ),
                        YfIconButton(
                          icon: Ph.arrowClockwise,
                          label: 'Forward 10 seconds',
                          onTap: () => _skip(10),
                        ),
                        Semantics(
                          button: true,
                          label: 'Speed',
                          child: YfPress(
                            onTap: _faster,
                            radius: YfRadii.badge,
                            child: SizedBox(
                              width: 52,
                              height: YfSize.minTap,
                              child: Center(
                                child: Text(
                                  '${_speed.toString().replaceFirst(RegExp(r'\.0$'), '')}x',
                                  style: YfType.numberSmall.copyWith(
                                    color: _speed == 1
                                        ? c.inkSoft
                                        : c.accentText,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                    final line = Row(
                      children: [
                        Text(
                          at < 1 ? '0:00' : fmt.duration(at),
                          style: YfType.numberSmall.copyWith(color: c.ink),
                        ),
                        Expanded(
                          child: Slider(
                            value: end <= 0 ? 0 : (at / end).clamp(0, 1),
                            onChanged: (x) {
                              v.seekTo(s.duration * x);
                              _autoHide();
                            },
                          ),
                        ),
                        Text(
                          fmt.duration(end),
                          style: YfType.numberSmall.copyWith(color: c.inkSoft),
                        ),
                      ],
                    );
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [line, buttons],
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}
