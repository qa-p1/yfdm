import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app/core.dart';
import '../core/models.dart';
import '../core/recipe.dart';
import '../core/resolver.dart';
import 'files.dart';
import 'quality.dart';
import 'recipe_editor.dart';
import 'words.dart';

/// Many links at once, from the clipboard or a text file.
class BatchPage extends StatefulWidget {
  const BatchPage({super.key, this.text = ''});
  final String text;

  @override
  State<BatchPage> createState() => _BatchPageState();
}

class _BatchPageState extends State<BatchPage> {
  late final _text = TextEditingController(text: widget.text);
  late bool _audio = context.core.settings.audioByDefault;
  late int _height = context.core.settings.height;
  late Recipe _recipe = context.core.settings.recipe;
  bool _skip = true;
  bool _more = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final t = await importText(const ['txt', 'csv', 'md', 'html']);
    if (t == null || !mounted) return;
    final found = extractUrls(t);
    if (found.isEmpty) {
      showYfToast(context, 'There are no links in that file');
      return;
    }
    setState(
      () => _text.text = [
        _text.text.trim(),
        ...found,
      ].where((s) => s.isNotEmpty).join('\n'),
    );
  }

  void _start(List<String> urls) {
    final n = context.core.downloads.addLinks(
      [for (final u in urls) PlaylistEntry(title: '', url: u)],
      kind: _audio ? ChoiceKind.audio : ChoiceKind.video,
      key: _audio ? 'a:best' : keyForHeight(_height),
      recipe: _recipe,
      skipKnown: _skip,
    );
    Navigator.of(context).pop();
    showYfToast(
      context,
      n == 0
          ? 'You already have all of these'
          : '${count(n, 'download')} added',
    );
  }

  @override
  Widget build(BuildContext context) {
    final urls = extractUrls(_text.text);
    return YfPage(
      title: 'Many links',
      bottom: YfPrimaryButton(
        label: urls.isEmpty
            ? 'Paste some links first'
            : 'Download ${count(urls.length, 'link')}',
        icon: PhBold.arrowDown,
        onTap: urls.isEmpty ? null : () => _start(urls),
      ),
      children: [
        YfField(
          controller: _text,
          hint: 'One link per line, or any text with links in it',
          onPage: true,
          lines: 8,
          onChanged: (_) => setState(() {}),
        ),
        YfQuietButton(
          label: 'Open a text file',
          icon: Ph.fileText,
          onPage: true,
          onTap: _import,
        ),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: YfSpace.l,
            children: [
              YfSegmented<bool>(
                values: const [false, true],
                labels: const ['Video', 'Audio'],
                value: _audio,
                onChanged: (v) => setState(() => _audio = v),
              ),
              if (_audio)
                SoundChooser(
                  recipe: _recipe,
                  onChanged: (r) => setState(() => _recipe = r),
                )
              else
                HeightChips(
                  value: _height,
                  onChanged: (h) => setState(() => _height = h),
                ),
              YfSwitchRow(
                icon: Ph.checks,
                title: 'Leave out what you have',
                value: _skip,
                onChanged: (v) => setState(() => _skip = v),
              ),
              if (_more)
                RecipeEditor(
                  recipe: _recipe,
                  kind: _audio ? ChoiceKind.audio : ChoiceKind.video,
                  defaults: true,
                  onChanged: (r) => setState(() => _recipe = r),
                )
              else
                YfQuietButton(
                  label: 'More choices',
                  icon: Ph.slidersHorizontal,
                  onTap: () => setState(() => _more = true),
                ),
            ],
          ),
        ),
        Text(
          'Plain files are saved as they are. A playlist link brings in the whole playlist. For numbered links write the numbers as [01-20], like photo[01-20].jpg.',
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
      ],
    );
  }
}
