import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/models.dart';
import '../core/recipe.dart';
import 'artwork.dart';
import 'files.dart';
import 'recipe_editor.dart';
import 'words.dart';

/// Another format, a shorter cut or only the sound, from files already here.
class ConvertPage extends StatefulWidget {
  const ConvertPage({super.key, this.files = const []});
  final List<String> files;

  @override
  State<ConvertPage> createState() => _ConvertPageState();
}

class _ConvertPageState extends State<ConvertPage> {
  late final _files = widget.files.toList();
  late bool _audio = !_hasVideo || widget.files.isEmpty;
  Recipe _recipe = const Recipe(
    sound: SoundFormat.mp3,
    cover: false,
    tags: false,
  );

  static bool _isAudio(String f) =>
      audioExts.contains(p.extension(f).replaceFirst('.', '').toLowerCase());
  bool get _hasVideo => _files.any((f) => !_isAudio(f));

  Future<void> _choose() async {
    final more = await chooseMedia();
    if (!mounted || more.isEmpty) return;
    setState(() {
      _files.addAll(more.where((f) => !_files.contains(f)));
      if (!_hasVideo) _audio = true;
    });
  }

  void _start() {
    final n = _files.length;
    context.core.downloads.convert(
      _files,
      _audio ? ChoiceKind.audio : ChoiceKind.video,
      _recipe,
    );
    setState(_files.clear);
    showYfToast(context, 'Converting ${count(n, 'file')}');
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yf;
    final back = Navigator.of(context).canPop();
    return YfPage(
      title: 'Convert',
      back: back,
      bottom: _files.isEmpty
          ? null
          : YfPrimaryButton(
              label: 'Convert ${count(_files.length, 'file')}',
              icon: PhBold.arrowsClockwise,
              onTap: _start,
            ),
      children: [
        if (_files.isEmpty) ...[
          const SizedBox(height: 40),
          YfEmpty(
            icon: Ph.arrowsClockwise,
            title: 'Turn one file into another',
            detail: 'Take the song out of a video, cut a clip, or change the format. The original stays as it is.',
            action: YfPrimaryButton(
              label: 'Choose files',
              icon: Ph.folderOpen,
              onTap: _choose,
            ),
          ),
        ] else ...[
          YfCard.rows([
            for (final f in _files)
              YfRow(
                icon: _isAudio(f) ? Ph.waveform : Ph.filmStrip,
                title: p.basename(f),
                detail: isDesktop ? p.dirname(f) : null,
                trailing: YfIconButton(
                  icon: Ph.x,
                  label: 'Take off',
                  onTap: () => setState(() => _files.remove(f)),
                ),
              ),
          ]),
          YfQuietButton(
            label: 'Add more files',
            icon: Ph.plus,
            onPage: true,
            onTap: _choose,
          ),
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: YfSpace.l,
              children: [
                if (_hasVideo)
                  YfSegmented<bool>(
                    values: const [true, false],
                    labels: const ['Only the sound', 'Video'],
                    value: _audio,
                    onChanged: (v) => setState(() => _audio = v),
                  ),
                if (_audio)
                  SoundChooser(
                    recipe: _recipe,
                    onChanged: (r) => setState(() => _recipe = r),
                  ),
                RecipeEditor(
                  recipe: _recipe,
                  kind: _audio ? ChoiceKind.audio : ChoiceKind.video,
                  local: true,
                  onChanged: (r) => setState(() => _recipe = r),
                ),
              ],
            ),
          ),
          Text(
            'New files go to ${context.core.downloads.folderFor(_audio ? ChoiceKind.audio : ChoiceKind.video)}',
            style: YfType.caption.copyWith(color: c.inkSoft),
          ),
        ],
      ],
    );
  }
}
